/*
 * Psychic host-side incremental track scan session.
 *
 * Owns no decoded audio. A host decoder feeds measurements or decoded PCM
 * from a worker thread; snapshots may be read concurrently by host/UI code.
 * Never call this from the real-time DSP callback.
 */
#pragma once

#include "track_analyzer.h"
#include "track_intelligence.h"
#include "track_section_transition_detector.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <mutex>

namespace dsp {

enum class TrackScanState : uint32_t {
    Idle = 0,
    Scanning,
    Completed,
    Cancelled
};

struct TrackScanSnapshot {
    TrackScanState state = TrackScanState::Idle;
    double expected_duration_seconds = 0.0;
    double processed_duration_seconds = 0.0;
    float progress = 0.f;
    bool report_ready = false;
    TrackAnalysisSummary analysis{};
    TrackIntelligenceReport intelligence{};
};

/*
 * Background-only lifecycle:
 *   begin(expected_duration) -> add_block(...) OR add_audio_block(...)
 *   zero or more times -> finalize() OR cancel().
 *
 * add_audio_block accepts interleaved float PCM (1-8 channels, 8-384 kHz)
 * and calculates full-band RMS, sample peak, 120 Hz low-pass RMS, and eight
 * log-spaced band-pass RMS measurements. The decoder and worker scheduler
 * remain host-owned. No PCM is retained.
 *
 * A single producer should feed blocks; snapshots may be read concurrently.
 * The mutex is intentionally acceptable here because this API is not real-time.
 */
class AdaptiveTrackScanSession {
public:
    bool begin(double expected_duration_seconds = 0.0) noexcept {
        if (!std::isfinite(expected_duration_seconds) ||
            expected_duration_seconds < 0.0) return false;
        std::lock_guard<std::mutex> lock(mutex_);
        if (state_ == TrackScanState::Scanning) return false;
        analyzer_.reset();
        section_detector_.reset();
        bass_filter_state_.fill(0.0);
        for (auto& history : true_peak_history_) history.fill(0.0);
        true_peak_history_count_.fill(0);
        for (auto& band : band_filter_state_)
            for (auto& channel : band) channel = BiquadState{};
        filter_sample_rate_ = 0.0;
        expected_duration_seconds_ = expected_duration_seconds;
        processed_duration_seconds_ = 0.0;
        intelligence_ = TrackIntelligenceReport{};
        state_ = TrackScanState::Scanning;
        return true;
    }

    // Feed precomputed measurements when the host already has a validated
    // analysis path. dB values are sanitized by AdaptiveTrackAnalyzer.
    bool add_block(float rms_db, float peak_db, float bass_rms_db,
                   double duration_seconds, uint32_t transition = 0,
                   float transition_confidence = 0.f) noexcept {
        if (!std::isfinite(duration_seconds) || duration_seconds <= 0.0)
            return false;
        std::lock_guard<std::mutex> lock(mutex_);
        if (state_ != TrackScanState::Scanning) return false;
        analyzer_.add_block(rms_db, peak_db, bass_rms_db, duration_seconds,
                            transition, transition_confidence);
        processed_duration_seconds_ += duration_seconds;
        return true;
    }

    // Precomputed spectral measurements for the host's offline analysis path.
    bool add_spectral_block(float rms_db, float peak_db, float bass_rms_db,
                            const std::array<float, 8>& band_rms_db,
                            double duration_seconds) noexcept {
        if (!std::isfinite(duration_seconds) || duration_seconds <= 0.0)
            return false;
        std::lock_guard<std::mutex> lock(mutex_);
        if (state_ != TrackScanState::Scanning) return false;
        const TrackSectionCue cue =
            section_detector_.update(rms_db, band_rms_db, duration_seconds);
        analyzer_.add_spectral_block(
            rms_db, peak_db, bass_rms_db, band_rms_db, duration_seconds,
            cue.valid ? cue.transition : 0u,
            cue.valid ? cue.confidence : 0.f);
        processed_duration_seconds_ += duration_seconds;
        return true;
    }

    // Interleaved float PCM. This method is for host/background analysis only.
    bool add_audio_block(const float* interleaved, std::size_t frames,
                         uint32_t channels, double sample_rate,
                         uint32_t transition = 0,
                         float transition_confidence = 0.f) noexcept {
        if (!interleaved || frames == 0 || channels == 0 || channels > 8 ||
            !std::isfinite(sample_rate) || sample_rate < 8000.0 ||
            sample_rate > 384000.0 ||
            frames > static_cast<std::size_t>(-1) / channels)
            return false;

        const double duration = static_cast<double>(frames) / sample_rate;
        if (!std::isfinite(duration) || duration <= 0.0) return false;

        std::lock_guard<std::mutex> lock(mutex_);
        if (state_ != TrackScanState::Scanning) return false;

        // Reset filter history if the host changes stream sample rate.
        if (filter_sample_rate_ != sample_rate || filter_channels_ != channels) {
            bass_filter_state_.fill(0.0);
            for (auto& history : true_peak_history_) history.fill(0.0);
            true_peak_history_count_.fill(0);
            filter_channels_ = channels;
            for (auto& band : band_filter_state_)
                for (auto& channel : band) channel = BiquadState{};
            static constexpr double centers[8] =
                {50.0, 100.0, 200.0, 400.0, 800.0, 1600.0, 3200.0, 6400.0};
            constexpr double q = 0.7071067811865476;
            for (std::size_t band = 0; band < band_coefficients_.size(); ++band) {
                const double center = std::min(centers[band], sample_rate * 0.45);
                const double w = 2.0 * 3.14159265358979323846 * center / sample_rate;
                const double c = std::cos(w), alpha = std::sin(w) / (2.0 * q);
                const double a0 = 1.0 + alpha;
                band_coefficients_[band] = BiquadCoefficients{
                    (alpha / a0), 0.0, (-alpha / a0),
                    (-2.0 * c / a0), ((1.0 - alpha) / a0)};
            }
            filter_sample_rate_ = sample_rate;
        }

        constexpr double kBassCutoffHz = 120.0;
        const double alpha = std::exp(
            -2.0 * 3.14159265358979323846 * kBassCutoffHz / sample_rate);
        double sum_squares = 0.0;
        double bass_sum_squares = 0.0;
        std::array<double, 8> band_sum_squares{};
        double peak = 0.0;
        double true_peak = 0.0;
        const std::size_t sample_count = frames * channels;

        for (std::size_t frame = 0; frame < frames; ++frame) {
            for (uint32_t channel = 0; channel < channels; ++channel) {
                const std::size_t index = frame * channels + channel;
                const double raw = std::isfinite(interleaved[index])
                    ? static_cast<double>(interleaved[index]) : 0.0;
                const double magnitude = std::fabs(raw);
                peak = std::max(peak, magnitude);
                true_peak = std::max(true_peak, magnitude);
                auto& history = true_peak_history_[channel];
                auto& history_count = true_peak_history_count_[channel];
                if (history_count >= 3) {
                    // Four-point Catmull-Rom interpolation estimates the
                    // interval between history[1] and history[2]. Sampling
                    // four interior phases catches inter-sample overshoot;
                    // history persists across host block boundaries.
                    const double p0 = history[0], p1 = history[1];
                    const double p2 = history[2], p3 = raw;
                    for (int phase = 0; phase <= 4; ++phase) {
                        const double t = static_cast<double>(phase) * 0.25;
                        const double t2 = t * t, t3 = t2 * t;
                        const double y = 0.5 * (
                            (2.0 * p1) + (-p0 + p2) * t +
                            (2.0*p0 - 5.0*p1 + 4.0*p2 - p3) * t2 +
                            (-p0 + 3.0*p1 - 3.0*p2 + p3) * t3);
                        true_peak = std::max(true_peak, std::fabs(y));
                    }
                    history[0] = history[1];
                    history[1] = history[2];
                    history[2] = raw;
                } else {
                    history[history_count++] = raw;
                }
                sum_squares += raw * raw;

                double& low_state = bass_filter_state_[channel];
                low_state = (1.0 - alpha) * raw + alpha * low_state;
                bass_sum_squares += low_state * low_state;

                for (std::size_t band = 0; band < band_coefficients_.size(); ++band) {
                    const auto& coeff = band_coefficients_[band];
                    auto& state = band_filter_state_[band][channel];
                    const double y = coeff.b0 * raw + state.z1;
                    state.z1 = coeff.b1 * raw - coeff.a1 * y + state.z2;
                    state.z2 = coeff.b2 * raw - coeff.a2 * y;
                    band_sum_squares[band] += y * y;
                }
            }
        }

        const double mean_square = sum_squares /
                                   static_cast<double>(sample_count);
        const double bass_mean_square = bass_sum_squares /
                                        static_cast<double>(sample_count);
        const auto to_db = [](double power) noexcept {
            return power > 1.0e-24
                ? static_cast<float>(10.0 * std::log10(power)) : -120.0f;
        };
        const float rms_db = to_db(mean_square);
        const float bass_rms_db = to_db(bass_mean_square);
        const float peak_db = peak > 1.0e-12
            ? static_cast<float>(20.0 * std::log10(peak)) : -120.0f;
        std::array<float, 8> band_rms_db{};
        for (std::size_t band = 0; band < band_rms_db.size(); ++band)
            band_rms_db[band] = to_db(band_sum_squares[band] /
                                      static_cast<double>(sample_count));

        uint32_t detected_transition = transition;
        float detected_confidence = transition_confidence;
        if (detected_transition == 0u && detected_confidence <= 0.f) {
            const TrackSectionCue cue =
                section_detector_.update(rms_db, band_rms_db, duration);
            if (cue.valid) {
                detected_transition = cue.transition;
                detected_confidence = cue.confidence;
            }
        }
        analyzer_.add_spectral_block(rms_db, peak_db, bass_rms_db,
                                     band_rms_db, duration,
                                     detected_transition, detected_confidence);
        analyzer_.add_true_peak_linear(true_peak);
        processed_duration_seconds_ += duration;
        return true;
    }

    bool finalize() noexcept {
        std::lock_guard<std::mutex> lock(mutex_);
        if (state_ != TrackScanState::Scanning) return false;
        intelligence_ = AdaptiveTrackIntelligence::analyze(analyzer_.summary());
        state_ = TrackScanState::Completed;
        return true;
    }

    bool cancel() noexcept {
        std::lock_guard<std::mutex> lock(mutex_);
        if (state_ != TrackScanState::Scanning) return false;
        state_ = TrackScanState::Cancelled;
        intelligence_ = TrackIntelligenceReport{};
        return true;
    }

    TrackScanSnapshot snapshot() const noexcept {
        std::lock_guard<std::mutex> lock(mutex_);
        TrackScanSnapshot out{};
        out.state = state_;
        out.expected_duration_seconds = expected_duration_seconds_;
        out.processed_duration_seconds = processed_duration_seconds_;
        if (expected_duration_seconds_ > 0.0) {
            const double ratio = processed_duration_seconds_ /
                                 expected_duration_seconds_;
            out.progress = state_ == TrackScanState::Completed ? 1.f :
                static_cast<float>(std::max(0.0, std::min(0.999, ratio)));
        } else if (state_ == TrackScanState::Completed) {
            out.progress = 1.f;
        }
        out.report_ready = state_ == TrackScanState::Completed;
        out.analysis = analyzer_.summary();
        if (out.report_ready) out.intelligence = intelligence_;
        return out;
    }

private:
    mutable std::mutex mutex_;
    AdaptiveTrackAnalyzer analyzer_{};
    TrackSectionTransitionDetector section_detector_{};
    TrackIntelligenceReport intelligence_{};
    std::array<double, 8> bass_filter_state_{};
    std::array<std::array<double, 3>, 8> true_peak_history_{};
    std::array<uint8_t, 8> true_peak_history_count_{};
    struct BiquadState { double z1 = 0.0, z2 = 0.0; };
    struct BiquadCoefficients { double b0=0.0, b1=0.0, b2=0.0, a1=0.0, a2=0.0; };
    std::array<std::array<BiquadState, 8>, 8> band_filter_state_{};
    std::array<BiquadCoefficients, 8> band_coefficients_{};
    double filter_sample_rate_ = 0.0;
    uint32_t filter_channels_ = 0;
    TrackScanState state_ = TrackScanState::Idle;
    double expected_duration_seconds_ = 0.0;
    double processed_duration_seconds_ = 0.0;
};

} // namespace dsp
