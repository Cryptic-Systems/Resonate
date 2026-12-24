#include "audio/psychoacoustic/bark_bands.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace dsp::psychoacoustic {
namespace {
constexpr double kInverseSearchUpperHz = 1000000.0;
constexpr int kBisectionIterations = 80;
}

double hz_to_bark(double frequency_hz) noexcept {
    if (!std::isfinite(frequency_hz) || frequency_hz < 0.0) {
        return std::numeric_limits<double>::quiet_NaN();
    }
    const double ratio = frequency_hz / 7500.0;
    return 13.0 * std::atan(0.00076 * frequency_hz)
         + 3.5 * std::atan(ratio * ratio);
}

double bark_to_hz(double bark) noexcept {
    if (!std::isfinite(bark) || bark < 0.0 || bark > 24.0) {
        return std::numeric_limits<double>::quiet_NaN();
    }
    if (bark == 0.0) return 0.0;

    double low = 0.0;
    double high = kInverseSearchUpperHz;
    if (hz_to_bark(high) < bark) {
        return std::numeric_limits<double>::quiet_NaN();
    }

    for (int i = 0; i < kBisectionIterations; ++i) {
        const double mid = low + (high - low) * 0.5;
        if (hz_to_bark(mid) < bark) low = mid;
        else high = mid;
    }
    return low + (high - low) * 0.5;
}

bool make_bark_band_map(double sample_rate_hz, BarkBandMap& output) noexcept {
    output = BarkBandMap{};
    if (!std::isfinite(sample_rate_hz) || sample_rate_hz <= 0.0) return false;

    output.sample_rate_hz = sample_rate_hz;
    output.nyquist_hz = sample_rate_hz * 0.5;
    if (!std::isfinite(output.nyquist_hz) || output.nyquist_hz <= 0.0) {
        output = BarkBandMap{};
        return false;
    }

    for (std::size_t i = 0; i < kBarkBandCount; ++i) {
        BarkBand& band = output.bands[i];
        band.lower_hz = bark_to_hz(static_cast<double>(i));
        band.upper_hz = bark_to_hz(static_cast<double>(i + 1));
        band.usable_upper_hz = std::min(band.upper_hz, output.nyquist_hz);
        band.supported_below_nyquist =
            std::isfinite(band.lower_hz) &&
            std::isfinite(band.upper_hz) &&
            band.lower_hz < output.nyquist_hz &&
            band.usable_upper_hz > band.lower_hz;
        if (band.supported_below_nyquist) {
            output.valid_mask |= (std::uint32_t{1} << i);
        }
    }
    return true;
}

bool aggregate_bark_band_power(const double* one_sided_bin_power,
                               std::size_t bin_count,
                               std::size_t fft_size,
                               double sample_rate_hz,
                               const BarkBandMap& map,
                               BarkBandPower& output) noexcept {
    output = BarkBandPower{};
    if (one_sided_bin_power == nullptr || fft_size < 2 || (fft_size & 1u) != 0u ||
        bin_count != fft_size / 2u + 1u ||
        !std::isfinite(sample_rate_hz) || sample_rate_hz <= 0.0 ||
        !std::isfinite(map.sample_rate_hz) || !std::isfinite(map.nyquist_hz) ||
        map.sample_rate_hz != sample_rate_hz ||
        map.nyquist_hz != sample_rate_hz * 0.5) {
        return false;
    }

    const double bin_width = sample_rate_hz / static_cast<double>(fft_size);
    if (!std::isfinite(bin_width) || bin_width <= 0.0) return false;

    // Validate caller-owned map geometry and its Nyquist support flags.
    double expected_lower = 0.0;
    std::uint32_t expected_mask = 0u;
    for (std::size_t i = 0; i < kBarkBandCount; ++i) {
        const BarkBand& band = map.bands[i];
        if (!std::isfinite(band.lower_hz) || !std::isfinite(band.upper_hz) ||
            !std::isfinite(band.usable_upper_hz) ||
            band.lower_hz != expected_lower || band.upper_hz <= band.lower_hz ||
            band.usable_upper_hz != std::min(band.upper_hz, map.nyquist_hz)) {
            return false;
        }
        const bool supported = band.lower_hz < map.nyquist_hz &&
                               band.usable_upper_hz > band.lower_hz;
        if (supported) expected_mask |= (std::uint32_t{1} << i);
        if (supported != band.supported_below_nyquist) return false;
        expected_lower = band.upper_hz;
    }
    if (expected_mask != map.valid_mask) return false;

    for (std::size_t bin = 0; bin < bin_count; ++bin) {
        if (!std::isfinite(one_sided_bin_power[bin]) || one_sided_bin_power[bin] < 0.0) {
            output = BarkBandPower{};
            return false;
        }
    }

    for (std::size_t bin = 0; bin < bin_count; ++bin) {
        // Voronoi cells around DFT sample frequencies. DC and Nyquist cells
        // have half-width; interior cells have full width.
        const double cell_lower = bin == 0u
            ? 0.0 : (static_cast<double>(bin) - 0.5) * bin_width;
        const double cell_upper = bin + 1u == bin_count
            ? map.nyquist_hz : (static_cast<double>(bin) + 0.5) * bin_width;
        const double cell_width = cell_upper - cell_lower;
        const double bin_power = one_sided_bin_power[bin];
        if (!(cell_width > 0.0)) {
            output = BarkBandPower{};
            return false;
        }

        double assigned_fraction = 0.0;
        for (std::size_t band_index = 0; band_index < kBarkBandCount; ++band_index) {
            const BarkBand& band = map.bands[band_index];
            if (!band.supported_below_nyquist) continue;
            const double overlap_lower = std::max(cell_lower, band.lower_hz);
            const double overlap_upper = std::min(cell_upper, band.usable_upper_hz);
            if (overlap_upper <= overlap_lower) continue;

            const double fraction = (overlap_upper - overlap_lower) / cell_width;
            output.power[band_index] += bin_power * fraction;
            assigned_fraction += fraction;
            output.valid_mask |= (std::uint32_t{1} << band_index);
        }

        // The 24-band map ends at Bark 24. Preserve all energy outside it.
        const double remainder = std::max(0.0, 1.0 - assigned_fraction);
        output.unmapped_power += bin_power * remainder;
    }
    return true;
}

} // namespace dsp::psychoacoustic
