#ifndef PSYCHOACOUSTIC_TONALITY_FEATURES_H
#define PSYCHOACOUSTIC_TONALITY_FEATURES_H

#include "bark_bands.h"

#include <array>
#include <cstddef>
#include <cstdint>

namespace dsp::psychoacoustic::research {

enum class TonalityFeatureStatus : std::uint8_t {
    valid,
    insufficient_resolution,
    insufficient_bins,
    silence_or_below_floor,
    invalid_input,
    numerical_failure,
    not_observable
};

constexpr std::size_t kMaximumTonalityFftSize = 65536u;
constexpr std::size_t kMaximumPeakNeighborhoodRadius = 64u;

struct TonalityPsdView {
    // One-sided power spectral density, in a caller-declared consistent
    // power-per-Hz unit. DC and Nyquist follow the one-sided convention.
    const double* psd_per_hz = nullptr;
    std::size_t bin_count = 0;
    std::size_t fft_size = 0;
    double sample_rate_hz = 0.0;
};

struct TonalityFeatureConfig {
    // Explicit PSD floor in the same units as psd_per_hz. It is a numerical
    // estimator floor, not an auditory threshold or calibrated noise floor.
    double psd_floor = 1.0e-24;
    std::size_t minimum_bins = 4;
    std::size_t peak_neighborhood_radius = 2;
};

struct BarkTonalityFeatures {
    TonalityFeatureStatus status = TonalityFeatureStatus::not_observable;
    std::uint16_t valid_bin_count = 0;
    double partial_spectral_flatness = 0.0;
    double peak_prominence_db = 0.0;
    double peak_energy_concentration = 0.0;
    double peak_frequency_hz = 0.0;
};

struct TonalityFeatureFrame {
    std::array<BarkTonalityFeatures, kBarkBandCount> bands{};
    std::uint32_t valid_mask = 0;
};

// Diagnostic-only, bounded 24-band feature extraction. The caller supplies
// the original resolved PSD; integrated Bark-band power is insufficient for
// flatness and peak analysis. No allocation, I/O, or global state.
//
// SFM is geometric_mean(PSD)/arithmetic_mean(PSD), with an explicit floor.
// Peak prominence is the strongest bin relative to the mean of its local
// neighbours (excluding the peak). Concentration is peak-bin power divided
// by integrated in-band power. These are signal descriptors, not perceptual
// labels and must not directly change masking strength.
bool extract_bark_tonality_features(
    const TonalityPsdView& input,
    const BarkBandMap& map,
    const TonalityFeatureConfig& config,
    TonalityFeatureFrame& output) noexcept;

} // namespace dsp::psychoacoustic::research

#endif
