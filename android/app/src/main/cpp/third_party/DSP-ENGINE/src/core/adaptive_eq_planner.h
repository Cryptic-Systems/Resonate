/*
 * Psychic adaptive 31-band EQ planner.
 *
 * Host/control-thread only. Produces an adaptive layer separate from user EQ
 * settings; it does not mutate MultiBandEq or run in the audio callback.
 */
#pragma once

#include "core/eq_biquad.h"
#include "core/output_device_intelligence.h"
#include "core/track_analyzer.h"
#include "core/listener_preference.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>

namespace dsp {

enum class AdaptiveEqMode : uint8_t {
    Balanced = 0,
    MaximumBass,
    MaximumMids,
    MaximumTreble,
    MaximumLoudness,
    Custom
};

enum AdaptiveEqPlanStatus : uint32_t {
    kAdaptiveEqReady = 0,
    kAdaptiveEqInsufficientAnalysis = 1u << 0,
    kAdaptiveEqUnknownOutput = 1u << 1,
    kAdaptiveEqNoHeadroom = 1u << 2,
    kAdaptiveEqCalibrationRejected = 1u << 3,
    kAdaptiveEqPreferenceRejected = 1u << 4
};

struct AdaptiveEqRequest {
    TrackAnalysisSummary analysis{};
    OutputDeviceProfile device{};
    AdaptiveEqMode mode = AdaptiveEqMode::Balanced;
    // Supplied by the unified safety/headroom controller. Zero means no
    // positive adaptive boost is currently authorised.
    float available_headroom_db = 0.f;
    float safety_margin_db = 1.f;
    // Custom mode uses bass/mid/treble priority weights in [0, 1].
    std::array<float, 3> custom_priority{{0.5f, 0.5f, 0.5f}};
    ListenerPreferenceProfile listener_preferences{};
    bool enabled = true;
};

struct AdaptiveEqPlan {
    static constexpr std::size_t kBandCount = 31;
    std::array<float, kBandCount> center_hz{};
    std::array<float, kBandCount> gain_db{};
    std::size_t band_count = kBandCount;
    float confidence = 0.f;
    float positive_gain_sum_db = 0.f;
    float available_boost_budget_db = 0.f;
    uint32_t status = kAdaptiveEqInsufficientAnalysis;
    bool valid = false;
};

class AdaptiveEqPlanner {
public:
    static constexpr std::array<float, 8> kAnalysisCentersHz{{
        50.f, 100.f, 200.f, 400.f, 800.f, 1600.f, 3200.f, 6400.f
    }};

    static AdaptiveEqPlan plan(const AdaptiveEqRequest& request) noexcept {
        AdaptiveEqPlan out{};
        for (std::size_t i = 0; i < kEqCentersHz.size(); ++i)
            out.center_hz[i] = kEqCentersHz[i];

        if (!request.enabled) {
            out.valid = true;
            out.status = kAdaptiveEqReady;
            return out;
        }

        if (!valid_analysis(request.analysis)) {
            out.status = kAdaptiveEqInsufficientAnalysis;
            return out;
        }

        out.confidence = request.analysis.spectral_confidence;
        if (out.confidence < kMinimumAnalysisConfidence) {
            out.status = kAdaptiveEqInsufficientAnalysis;
            return out;
        }
        out.status = kAdaptiveEqReady;
        const bool preferences_valid = ListenerPreferenceLearner::valid(request.listener_preferences);
        if (!preferences_valid) out.status |= kAdaptiveEqPreferenceRejected;

        const bool calibration_route_matches =
            request.device.route_identity != 0 &&
            request.device.calibration_route_identity != 0 &&
            request.device.route_identity == request.device.calibration_route_identity;
        const bool calibrated = request.device.acoustically_calibrated &&
            calibration_route_matches &&
            std::isfinite(request.device.calibration_confidence) &&
            request.device.calibration_confidence >= 0.5f &&
            request.device.calibration_confidence <= 1.f &&
            valid_corrections(request.device.acoustic_correction_db);
        if ((request.device.acoustically_calibrated && !calibrated) ||
            request.device.calibration_rejected)
            out.status |= kAdaptiveEqCalibrationRejected;

        if (request.device.kind == OutputDeviceKind::Unknown)
            out.status |= kAdaptiveEqUnknownOutput;

        const float headroom = finite_clamp(request.available_headroom_db,
                                             0.f, 24.f, 0.f);
        const float required_cut = finite_clamp(
            std::max(request.analysis.required_sample_peak_reduction_db,
                     request.analysis.required_true_peak_reduction_db),
            0.f, 48.f, 48.f);
        // The live controller's adaptive-EQ share is already net of its
        // global safety reserve. Subtract the track-specific peak requirement
        // here, but do not reserve the caller's safety margin a second time.
        const float safety_budget = std::max(0.f, headroom - required_cut);
        const float device_budget = finite_clamp(
            request.device.max_total_adaptive_boost_db, 0.f, 6.f, 0.f);
        out.available_boost_budget_db = std::min(safety_budget, device_budget);
        if (out.available_boost_budget_db <= 0.f)
            out.status |= kAdaptiveEqNoHeadroom;

        float mean_prominence = 0.f;
        for (float value : request.analysis.band_prominence_db)
            mean_prominence += value;
        mean_prominence /= static_cast<float>(request.analysis.band_prominence_db.size());

        std::array<float, AdaptiveEqPlan::kBandCount> raw{};
        float positive_sum = 0.f;
        const float bass_limit = finite_clamp(
            request.device.max_bass_enhancement_db, 0.f, 6.f, 0.f);
        const float bass_start = finite_clamp(
            request.device.bass_protection_start_hz, 20.f, 1000.f, 120.f);

        for (std::size_t i = 0; i < AdaptiveEqPlan::kBandCount; ++i) {
            const float hz = kEqCentersHz[i];
            const float source_prominence = interpolate_log(
                request.analysis.band_prominence_db, hz);
            const float deficit = finite_clamp(
                mean_prominence - source_prominence, -12.f, 12.f, 0.f);

            // Gentle source balancing: fill persistent spectral gaps without
            // turning a whole-track average into aggressive corrective EQ.
            float gain = finite_clamp(deficit * 0.12f, -1.5f, 1.5f, 0.f);

            const float priority = mode_priority(request, hz);
            gain += priority * mode_gain_shape(hz);

            if (preferences_valid) {
                if (hz <= 160.f) gain += request.listener_preferences.bass_db;
                else if (hz <= 4000.f) gain += request.listener_preferences.mids_db;
                else gain += request.listener_preferences.treble_db;
            }

            if (calibrated) {
                const float correction = interpolate_log(
                    request.device.acoustic_correction_db, hz);
                gain += correction * request.device.calibration_confidence;
            }

            // No device category is treated as a measured response. Category
            // templates only bound enhancement; measured correction is added
            // only when separately validated calibration is present.
            gain = finite_clamp(gain, -4.f, 3.f, 0.f);

            if (hz <= 160.f) {
                float bass_scale = bass_limit / 3.f;
                if (hz < bass_start) {
                    const float transition = finite_clamp(
                        hz / bass_start, 0.f, 1.f, 0.f);
                    bass_scale *= transition * transition;
                }
                if (gain > 0.f) gain *= bass_scale;
            }
            raw[i] = gain;
            if (gain > 0.f) positive_sum += gain;
        }

        // Reserve sample-peak reduction and the safety margin before allowing
        // any positive adaptive gain. Cuts remain available when boost budget
        // is exhausted. Sum-of-band gains is deliberately conservative.
        const float scale = positive_sum > out.available_boost_budget_db &&
                            positive_sum > 0.f
            ? out.available_boost_budget_db / positive_sum : 1.f;
        for (std::size_t i = 0; i < AdaptiveEqPlan::kBandCount; ++i) {
            out.gain_db[i] = raw[i] > 0.f ? raw[i] * scale : raw[i];
            if (out.gain_db[i] > 0.f)
                out.positive_gain_sum_db += out.gain_db[i];
        }

        out.valid = true;
        if (out.status == kAdaptiveEqInsufficientAnalysis)
            out.status = kAdaptiveEqReady;
        return out;
    }

private:
    static constexpr float kMinimumAnalysisConfidence = 0.5f;
    static constexpr std::array<float, AdaptiveEqPlan::kBandCount> kEqCentersHz{{
        20.f,25.f,32.f,40.f,50.f,63.f,80.f,100.f,125.f,160.f,
        200.f,250.f,315.f,400.f,500.f,630.f,800.f,1000.f,1250.f,1600.f,
        2000.f,2500.f,3150.f,4000.f,5000.f,6300.f,8000.f,10000.f,12500.f,16000.f,20000.f
    }};

    static bool valid_analysis(const TrackAnalysisSummary& a) noexcept {
        // Match the whole-track intelligence minimums. Spectral confidence
        // alone can be high for a tiny or mostly silent sample and is not
        // sufficient evidence for an adaptive plan.
        if (!std::isfinite(a.duration_seconds) ||
            !std::isfinite(a.active_seconds) ||
            a.duration_seconds < 5.0 ||
            a.active_seconds < 3.0)
            return false;
        if (!std::isfinite(a.spectral_confidence) ||
            a.spectral_confidence < 0.f || a.spectral_confidence > 1.f ||
            !std::isfinite(a.required_sample_peak_reduction_db) ||
            a.required_sample_peak_reduction_db < 0.f ||
            a.required_sample_peak_reduction_db > 48.f ||
            !std::isfinite(a.required_true_peak_reduction_db) ||
            a.required_true_peak_reduction_db < 0.f ||
            a.required_true_peak_reduction_db > 48.f)
            return false;
        for (float v : a.band_prominence_db)
            if (!std::isfinite(v) || v < -144.f || v > 144.f) return false;
        return true;
    }

    static bool valid_corrections(const std::array<float, 8>& values) noexcept {
        for (float v : values)
            if (!std::isfinite(v) || v < -12.f || v > 12.f) return false;
        return true;
    }

    static float finite_clamp(float v, float lo, float hi,
                              float fallback) noexcept {
        if (!std::isfinite(v)) return fallback;
        return std::max(lo, std::min(hi, v));
    }

    template <std::size_t N>
    static float interpolate_log(const std::array<float, N>& values,
                                 float hz) noexcept {
        if (hz <= kAnalysisCentersHz[0]) return values[0];
        if (hz >= kAnalysisCentersHz[N - 1]) return values[N - 1];
        for (std::size_t i = 1; i < N; ++i) {
            if (hz <= kAnalysisCentersHz[i]) {
                const float lo = std::log(kAnalysisCentersHz[i - 1]);
                const float hi = std::log(kAnalysisCentersHz[i]);
                const float x = std::log(std::max(1.f, hz));
                const float t = (x - lo) / (hi - lo);
                return values[i - 1] + (values[i] - values[i - 1]) * t;
            }
        }
        return values[N - 1];
    }

    static float mode_priority(const AdaptiveEqRequest& r, float hz) noexcept {
        float bass = 0.f, mids = 0.f, treble = 0.f;
        if (hz <= 160.f) bass = 1.f;
        else if (hz <= 4000.f) mids = 1.f;
        else treble = 1.f;
        switch (r.mode) {
        case AdaptiveEqMode::MaximumBass: return bass;
        case AdaptiveEqMode::MaximumMids: return mids;
        case AdaptiveEqMode::MaximumTreble: return treble;
        case AdaptiveEqMode::MaximumLoudness:
            return hz <= 160.f ? 0.65f : (hz <= 4000.f ? 0.35f : 0.2f);
        case AdaptiveEqMode::Custom:
            return bass * finite_clamp(r.custom_priority[0], 0.f, 1.f, 0.f) +
                   mids * finite_clamp(r.custom_priority[1], 0.f, 1.f, 0.f) +
                   treble * finite_clamp(r.custom_priority[2], 0.f, 1.f, 0.f);
        case AdaptiveEqMode::Balanced:
        default: return 0.f;
        }
    }

    static float mode_gain_shape(float hz) noexcept {
        // A small preference bias, not a fixed preset curve.
        if (hz <= 160.f) return 0.65f;
        if (hz <= 4000.f) return 0.45f;
        return 0.35f;
    }
};

} // namespace dsp
