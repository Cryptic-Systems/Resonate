#include "tonality_features.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace dsp::psychoacoustic::research {

bool extract_bark_tonality_features(
    const TonalityPsdView& input,
    const BarkBandMap& map,
    const TonalityFeatureConfig& config,
    TonalityFeatureFrame& output) noexcept {
    output = TonalityFeatureFrame{};
    if (input.psd_per_hz == nullptr || input.fft_size < 8u ||
        input.fft_size > kMaximumTonalityFftSize ||
        (input.fft_size & 1u) != 0u ||
        input.bin_count != input.fft_size / 2u + 1u ||
        !std::isfinite(input.sample_rate_hz) || input.sample_rate_hz <= 0.0 ||
        !std::isfinite(map.sample_rate_hz) ||
        map.sample_rate_hz != input.sample_rate_hz ||
        !std::isfinite(map.nyquist_hz) ||
        map.nyquist_hz != input.sample_rate_hz * 0.5 ||
        !std::isfinite(config.psd_floor) || config.psd_floor <= 0.0 ||
        config.minimum_bins < 3u ||
        config.minimum_bins > std::numeric_limits<std::uint16_t>::max() ||
        config.peak_neighborhood_radius == 0u ||
        config.peak_neighborhood_radius > kMaximumPeakNeighborhoodRadius) {
        return false;
    }

    // Validate the supplied map's ordered, contiguous geometry and mask.
    std::uint32_t expected_mask = 0u;
    double expected_lower = 0.0;
    for (std::size_t i = 0; i < kBarkBandCount; ++i) {
        const BarkBand& band = map.bands[i];
        if (!std::isfinite(band.lower_hz) || !std::isfinite(band.upper_hz) ||
            !std::isfinite(band.usable_upper_hz) ||
            band.lower_hz != expected_lower || band.upper_hz <= band.lower_hz ||
            band.usable_upper_hz != std::min(band.upper_hz, map.nyquist_hz))
            return false;
        const bool supported = band.lower_hz < map.nyquist_hz &&
                               band.usable_upper_hz > band.lower_hz;
        if (supported != band.supported_below_nyquist) return false;
        if (supported) expected_mask |= (std::uint32_t{1} << i);
        expected_lower = band.upper_hz;
    }
    if (expected_mask != map.valid_mask) return false;

    for (std::size_t bin = 0; bin < input.bin_count; ++bin) {
        if (!std::isfinite(input.psd_per_hz[bin]) ||
            input.psd_per_hz[bin] < 0.0) {
            return false;
        }
    }

    const double bin_width =
        input.sample_rate_hz / static_cast<double>(input.fft_size);
    if (!std::isfinite(bin_width) || bin_width <= 0.0) return false;

    for (std::size_t band_index = 0; band_index < kBarkBandCount; ++band_index) {
        BarkTonalityFeatures feature{};
        const BarkBand& band = map.bands[band_index];
        if (!band.supported_below_nyquist) {
            feature.status = TonalityFeatureStatus::not_observable;
            output.bands[band_index] = feature;
            continue;
        }

        std::size_t first = input.bin_count;
        std::size_t last = input.bin_count;
        std::size_t count = 0u;
        double sum_psd = 0.0;
        double sum_log_psd = 0.0;
        double peak_psd = -1.0;
        std::size_t peak_bin = 0u;

        for (std::size_t bin = 1u; bin < input.bin_count; ++bin) {
            const double frequency = static_cast<double>(bin) * bin_width;
            if (frequency < band.lower_hz || frequency >= band.usable_upper_hz)
                continue;
            if (first == input.bin_count) first = bin;
            last = bin;
            const double value = input.psd_per_hz[bin];
            const double floored = std::max(value, config.psd_floor);
            sum_psd += floored;
            sum_log_psd += std::log(floored);
            if (value > peak_psd) {
                peak_psd = value;
                peak_bin = bin;
            }
            ++count;
        }

        if (count > std::numeric_limits<std::uint16_t>::max()) {
            output = TonalityFeatureFrame{};
            return false;
        }
        feature.valid_bin_count = static_cast<std::uint16_t>(count);
        if (count < config.minimum_bins) {
            feature.status = TonalityFeatureStatus::insufficient_bins;
            output.bands[band_index] = feature;
            continue;
        }

        if (!(peak_psd > config.psd_floor)) {
            feature.status = TonalityFeatureStatus::silence_or_below_floor;
            output.bands[band_index] = feature;
            continue;
        }

        const double arithmetic_mean = sum_psd / static_cast<double>(count);
        const double geometric_mean =
            std::exp(sum_log_psd / static_cast<double>(count));
        if (!std::isfinite(arithmetic_mean) || arithmetic_mean <= 0.0 ||
            !std::isfinite(geometric_mean) || geometric_mean < 0.0) {
            output = TonalityFeatureFrame{};
            return false;
        }

        double neighbour_sum = 0.0;
        std::size_t neighbour_count = 0u;
        const std::size_t radius = config.peak_neighborhood_radius;
        const std::size_t begin = std::max(first, peak_bin > radius ? peak_bin - radius : first);
        const std::size_t end = std::min(last, peak_bin + radius);
        for (std::size_t bin = begin; bin <= end; ++bin) {
            if (bin == peak_bin) continue;
            const double value = input.psd_per_hz[bin];
            neighbour_sum += std::max(value, config.psd_floor);
            ++neighbour_count;
        }
        if (neighbour_count == 0u) {
            feature.status = TonalityFeatureStatus::insufficient_resolution;
            output.bands[band_index] = feature;
            continue;
        }

        const double neighbour_mean =
            neighbour_sum / static_cast<double>(neighbour_count);
        const double prominence =
            10.0 * std::log10(std::max(peak_psd, config.psd_floor) /
                              neighbour_mean);
        const double band_energy = sum_psd * bin_width;
        const double peak_energy = peak_psd * bin_width;
        const double concentration = peak_energy / band_energy;
        if (!std::isfinite(prominence) || !std::isfinite(concentration) ||
            concentration < 0.0) {
            output = TonalityFeatureFrame{};
            return false;
        }

        feature.partial_spectral_flatness =
            std::max(0.0, std::min(1.0, geometric_mean / arithmetic_mean));
        feature.peak_prominence_db = prominence;
        feature.peak_energy_concentration =
            std::max(0.0, std::min(1.0, concentration));
        feature.peak_frequency_hz =
            static_cast<double>(peak_bin) * bin_width;
        feature.status = TonalityFeatureStatus::valid;
        output.bands[band_index] = feature;
        output.valid_mask |= (std::uint32_t{1} << band_index);
    }
    return true;
}

} // namespace dsp::psychoacoustic::research
