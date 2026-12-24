#include "harmonicity.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

namespace dsp::psychoacoustic::research {
namespace {
struct Peak {
    std::size_t bin = 0u;
    double power = 0.0;
};

void insert_peak(std::array<Peak, kMaximumHarmonicityPeaks>& peaks,
                 std::size_t& count, Peak candidate) noexcept {
    std::size_t position = 0u;
    while (position < count && peaks[position].power >= candidate.power)
        ++position;
    if (position >= peaks.size()) return;
    const std::size_t new_count = std::min(count + 1u, peaks.size());
    for (std::size_t i = new_count - 1u; i > position; --i)
        peaks[i] = peaks[i - 1u];
    peaks[position] = candidate;
    count = new_count;
}
}

bool estimate_spectral_harmonicity(
    const HarmonicityPsdView& input,
    const HarmonicityConfig& config,
    HarmonicityEstimate& output) noexcept {
    output = HarmonicityEstimate{};
    if (input.psd_per_hz == nullptr || input.fft_size < 8u ||
        input.fft_size > kMaximumHarmonicityFftSize ||
        (input.fft_size & 1u) != 0u ||
        input.bin_count != input.fft_size / 2u + 1u ||
        !std::isfinite(input.sample_rate_hz) || input.sample_rate_hz <= 0.0 ||
        !std::isfinite(config.psd_floor) || config.psd_floor <= 0.0 ||
        !std::isfinite(config.minimum_fundamental_hz) ||
        !std::isfinite(config.maximum_fundamental_hz) ||
        config.minimum_fundamental_hz <= 0.0 ||
        config.maximum_fundamental_hz < config.minimum_fundamental_hz ||
        config.maximum_harmonics < 2u || config.maximum_harmonics > 64u ||
        config.peak_tolerance_bins == 0u || config.peak_tolerance_bins > 4u ||
        config.minimum_matched_harmonics < 2u ||
        config.minimum_matched_harmonics > config.maximum_harmonics) {
        output.status = HarmonicityStatus::invalid_input;
        return false;
    }

    double total_spectrum_power = 0.0;
    for (std::size_t i = 0; i < input.bin_count; ++i) {
        const double value = input.psd_per_hz[i];
        if (!std::isfinite(value) || value < 0.0) {
            output.status = HarmonicityStatus::invalid_input;
            return false;
        }
        total_spectrum_power += value;
        if (!std::isfinite(total_spectrum_power)) {
            output.status = HarmonicityStatus::numerical_failure;
            return false;
        }
    }
    if (!(total_spectrum_power > config.psd_floor)) {
        output.status = HarmonicityStatus::silence_or_below_floor;
        return true;
    }

    const double bin_width = input.sample_rate_hz /
                             static_cast<double>(input.fft_size);
    if (!std::isfinite(bin_width) || bin_width <= 0.0) {
        output.status = HarmonicityStatus::numerical_failure;
        return false;
    }

    std::array<Peak, kMaximumHarmonicityPeaks> peaks{};
    std::size_t peak_count = 0u;
    for (std::size_t bin = 1u; bin + 1u < input.bin_count; ++bin) {
        const double value = input.psd_per_hz[bin];
        if (!(value > config.psd_floor) ||
            value < input.psd_per_hz[bin - 1u] ||
            value < input.psd_per_hz[bin + 1u])
            continue;
        if (value == input.psd_per_hz[bin - 1u] &&
            value == input.psd_per_hz[bin + 1u])
            continue; // Flat plateaus are not assigned an arbitrary centre.
        insert_peak(peaks, peak_count, Peak{bin, value});
    }

    output.detected_peak_count = static_cast<std::uint16_t>(peak_count);
    if (peak_count < config.minimum_matched_harmonics) {
        output.status = peak_count == 0u
            ? HarmonicityStatus::silence_or_below_floor
            : HarmonicityStatus::insufficient_peaks;
        return true;
    }

    double total_peak_power = 0.0;
    for (std::size_t i = 0; i < peak_count; ++i)
        total_peak_power += peaks[i].power;
    if (!std::isfinite(total_peak_power) || total_peak_power <= 0.0) {
        output.status = HarmonicityStatus::numerical_failure;
        return false;
    }

    const double tolerance_hz =
        static_cast<double>(config.peak_tolerance_bins) * bin_width;
    double best_score = -1.0;
    double best_f0 = 0.0;
    std::size_t best_matches = 0u;
    std::size_t best_max_harmonic = 0u;

    // Every retained peak can represent any configured harmonic of a
    // candidate fundamental. The search is bounded by 128 * 64 candidates.
    for (std::size_t p = 0; p < peak_count; ++p) {
        const double peak_hz = static_cast<double>(peaks[p].bin) * bin_width;
        for (std::size_t divisor = 1u;
             divisor <= config.maximum_harmonics; ++divisor) {
            const double f0 = peak_hz / static_cast<double>(divisor);
            if (f0 < config.minimum_fundamental_hz ||
                f0 > config.maximum_fundamental_hz ||
                tolerance_hz >= 0.5 * f0)
                continue;

            double matched_power = 0.0;
            std::size_t matches = 0u;
            std::size_t highest = 0u;
            const double nyquist = input.sample_rate_hz * 0.5;
            for (std::size_t harmonic = 1u;
                 harmonic <= config.maximum_harmonics; ++harmonic) {
                const double expected_hz = f0 * static_cast<double>(harmonic);
                if (expected_hz > nyquist) break;
                std::size_t selected = peak_count;
                double selected_distance = std::numeric_limits<double>::infinity();
                for (std::size_t q = 0; q < peak_count; ++q) {
                    const double actual_hz =
                        static_cast<double>(peaks[q].bin) * bin_width;
                    const double distance = std::abs(actual_hz - expected_hz);
                    if (distance <= tolerance_hz &&
                        (distance < selected_distance ||
                         (distance == selected_distance && selected < peak_count &&
                          peaks[q].power > peaks[selected].power))) {
                        selected = q;
                        selected_distance = distance;
                    }
                }
                if (selected < peak_count) {
                    matched_power += peaks[selected].power;
                    ++matches;
                    highest = harmonic;
                }
            }
            if (matches < config.minimum_matched_harmonics) continue;
            const double energy_fraction = matched_power / total_peak_power;
            const double coverage = static_cast<double>(matches) /
                static_cast<double>(peak_count);
            const double score = energy_fraction * coverage;
            if (score > best_score ||
                (score == best_score && matches > best_matches) ||
                (score == best_score && matches == best_matches && f0 > best_f0)) {
                best_score = score;
                best_f0 = f0;
                best_matches = matches;
                best_max_harmonic = highest;
            }
        }
    }

    if (best_matches < config.minimum_matched_harmonics) {
        output.status = HarmonicityStatus::insufficient_harmonics;
        return true;
    }
    if (!std::isfinite(best_score) || best_score < 0.0 ||
        best_score > 1.0 || !std::isfinite(best_f0)) {
        output.status = HarmonicityStatus::numerical_failure;
        return false;
    }

    output.status = HarmonicityStatus::valid;
    output.candidate_fundamental_hz = best_f0;
    output.harmonic_peak_power_fraction = best_score;
    output.matched_harmonic_count =
        static_cast<std::uint16_t>(best_matches);
    output.maximum_harmonic_index =
        static_cast<std::uint16_t>(best_max_harmonic);
    return true;
}

} // namespace dsp::psychoacoustic::research
