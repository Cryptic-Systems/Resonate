#pragma once
/*
 * Host-side acoustic calibration accumulator.
 *
 * The host owns microphone capture, sweep playback, microphone calibration,
 * and route identity. This class consumes already measured eight-band response
 * snapshots. It performs no I/O, allocation, locking, or audio-callback work.
 */
#include "core/output_device_intelligence.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace dsp {

struct AcousticCalibrationMeasurement {
    std::array<float, 8> measured_band_db{};
    float confidence = 0.f;
    uint64_t route_identity = 0;
};

class AcousticCalibrationSession {
public:
    static constexpr std::size_t kBandCount = 8;
    static constexpr std::size_t kMinimumMeasurements = 3;
    static constexpr std::size_t kMaximumMeasurements = 16;
    static constexpr float kMaximumCorrectionDb = 6.f;

    void reset() noexcept {
        measurements_ = {};
        confidence_sum_ = 0.f;
        route_identity_ = 0;
        count_ = 0;
    }

    bool add_measurement(const AcousticCalibrationMeasurement& measurement) noexcept {
        if (count_ >= kMaximumMeasurements ||
            !std::isfinite(measurement.confidence) ||
            measurement.confidence < 0.5f || measurement.confidence > 1.f ||
            measurement.route_identity == 0 ||
            (count_ != 0 && measurement.route_identity != route_identity_))
            return false;
        for (float value : measurement.measured_band_db) {
            if (!std::isfinite(value) || value < -120.f || value > 24.f)
                return false;
        }
        // Validate the entire sweep before mutating session state.
        for (std::size_t band = 0; band < kBandCount; ++band)
            measurements_[band][count_] = measurement.measured_band_db[band];
        if (count_ == 0) route_identity_ = measurement.route_identity;
        confidence_sum_ += measurement.confidence;
        ++count_;
        return true;
    }

    std::size_t measurement_count() const noexcept { return count_; }

    bool finalize(const std::array<float, kBandCount>& target_band_db,
                  uint64_t route_identity,
                  DeviceAcousticCalibration& output) const noexcept {
        // A calibration without a stable route identity cannot be safely
        // associated with the output on which it was measured.
        if (count_ < kMinimumMeasurements || route_identity == 0 ||
            route_identity != route_identity_) return false;
        for (float value : target_band_db) {
            if (!std::isfinite(value) || value < -120.f || value > 24.f)
                return false;
        }

        DeviceAcousticCalibration candidate{};
        float consistency_sum = 0.f;
        for (std::size_t band = 0; band < kBandCount; ++band) {
            std::array<float, kMaximumMeasurements> sorted{};
            for (std::size_t i = 0; i < count_; ++i)
                sorted[i] = measurements_[band][i];
            std::sort(sorted.begin(), sorted.begin() + count_);
            const float median = median_of_sorted(sorted, count_);

            std::array<float, kMaximumMeasurements> deviations{};
            for (std::size_t i = 0; i < count_; ++i)
                deviations[i] = std::fabs(measurements_[band][i] - median);
            std::sort(deviations.begin(), deviations.begin() + count_);
            const float mad = median_of_sorted(deviations, count_);
            const float consistency = clamp01(1.f - mad / 4.f);
            consistency_sum += consistency;
            candidate.correction_db[band] = std::max(
                -kMaximumCorrectionDb, std::min(kMaximumCorrectionDb,
                    target_band_db[band] - median));
        }

        candidate.measurement_count = static_cast<uint32_t>(count_);
        candidate.route_identity = route_identity;
        candidate.confidence = clamp01(
            (confidence_sum_ / static_cast<float>(count_)) *
            (consistency_sum / static_cast<float>(kBandCount)));
        candidate.valid = candidate.confidence >= 0.5f;
        if (!candidate.valid) return false;
        output = candidate;
        return true;
    }

private:
    static float clamp01(float value) noexcept {
        return std::max(0.f, std::min(1.f, value));
    }

    static float median_of_sorted(
        const std::array<float, kMaximumMeasurements>& values,
        std::size_t count) noexcept {
        if ((count & 1u) != 0u) return values[count / 2];
        return 0.5f * (values[count / 2 - 1] + values[count / 2]);
    }

    std::array<std::array<float, kMaximumMeasurements>, kBandCount> measurements_{};
    float confidence_sum_ = 0.f;
    uint64_t route_identity_ = 0;
    std::size_t count_ = 0;
};

} // namespace dsp
