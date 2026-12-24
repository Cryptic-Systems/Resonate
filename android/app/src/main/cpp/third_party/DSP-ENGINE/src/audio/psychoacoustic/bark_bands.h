#ifndef DSP_PSYCHOACOUSTIC_BARK_BANDS_H
#define DSP_PSYCHOACOUSTIC_BARK_BANDS_H

#include <array>
#include <cstddef>
#include <cstdint>

namespace dsp::psychoacoustic {

constexpr std::size_t kBarkBandCount = 24;

struct BarkBand {
    double lower_hz = 0.0;
    double upper_hz = 0.0;
    double usable_upper_hz = 0.0;
    bool supported_below_nyquist = false;
};

struct BarkBandMap {
    std::array<BarkBand, kBarkBandCount> bands{};
    std::uint32_t valid_mask = 0;
    double sample_rate_hz = 0.0;
    double nyquist_hz = 0.0;
};

// Zwicker approximation. Invalid (negative or non-finite) input returns NaN.
double hz_to_bark(double frequency_hz) noexcept;

// Deterministic inverse by bounded bisection for Bark coordinates [0, 24].
// Invalid/out-of-range input returns NaN.
double bark_to_hz(double bark) noexcept;

// Builds nominal one-Bark bands [i, i+1). A bit is set when that band has
// non-zero frequency support below Nyquist. Partial bands remain marked valid;
// consumers must use usable_upper_hz and the mask rather than assume full bands.
bool make_bark_band_map(double sample_rate_hz, BarkBandMap& output) noexcept;

// Per-band outputs are integrated mean-square power, not power density or
// perceptual loudness. Unmapped power is the portion above Bark 24. Input bins
// must use the one-sided mean-square convention: DC and Nyquist are not doubled,
// interior bins are doubled, and the bin powers sum to the frame mean square.
struct BarkBandPower {
    std::array<double, kBarkBandCount> power{};
    std::uint32_t valid_mask = 0;
    double unmapped_power = 0.0;
};

// Integrates a one-sided spectrum into Bark bands. Each DFT bin is treated as
// piecewise-constant power density over its Voronoi frequency cell: endpoint
// cells have half-bin width; interior cells have full-bin width. This preserves
// total input power across bands plus unmapped_power, subject to roundoff.
// Fractional overlap is used at Bark boundaries. No allocation is performed.
// Returns false for invalid dimensions, map, or spectrum values; output is reset.
bool aggregate_bark_band_power(const double* one_sided_bin_power,
                               std::size_t bin_count,
                               std::size_t fft_size,
                               double sample_rate_hz,
                               const BarkBandMap& map,
                               BarkBandPower& output) noexcept;

} // namespace dsp::psychoacoustic

#endif
