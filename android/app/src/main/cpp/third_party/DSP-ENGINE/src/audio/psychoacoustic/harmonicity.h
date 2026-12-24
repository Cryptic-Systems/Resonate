#ifndef PSYCHOACOUSTIC_HARMONICITY_H
#define PSYCHOACOUSTIC_HARMONICITY_H

#include <cstddef>
#include <cstdint>

namespace dsp::psychoacoustic::research {

enum class HarmonicityStatus : std::uint8_t {
    valid,
    insufficient_bins,
    insufficient_peaks,
    insufficient_harmonics,
    silence_or_below_floor,
    invalid_input,
    numerical_failure,
    not_observable
};

constexpr std::size_t kMaximumHarmonicityFftSize = 65536u;
constexpr std::size_t kMaximumHarmonicityPeaks = 128u;

struct HarmonicityPsdView {
    // One-sided PSD, power per Hz, with a consistent caller-declared scale.
    const double* psd_per_hz = nullptr;
    std::size_t bin_count = 0;
    std::size_t fft_size = 0;
    double sample_rate_hz = 0.0;
};

struct HarmonicityConfig {
    double psd_floor = 1.0e-24;
    double minimum_fundamental_hz = 40.0;
    double maximum_fundamental_hz = 2000.0;
    std::size_t maximum_harmonics = 16u;
    std::size_t peak_tolerance_bins = 1u;
    std::size_t minimum_matched_harmonics = 2u;
};

struct HarmonicityEstimate {
    HarmonicityStatus status = HarmonicityStatus::not_observable;
    double candidate_fundamental_hz = 0.0;
    // Fraction of detected local-peak power explained by the selected
    // harmonic series. This is a structural descriptor, not perceptual truth.
    double harmonic_peak_power_fraction = 0.0;
    std::uint16_t detected_peak_count = 0;
    std::uint16_t matched_harmonic_count = 0;
    std::uint16_t maximum_harmonic_index = 0;
};

// Bounded worker-side harmonic-comb evidence estimator. It detects a limited
// set of strongest local peaks, proposes fundamentals by dividing peak
// frequencies by integer harmonic indices, and scores unique harmonic matches.
// It does not classify perceptual tonality or alter masking strength.
bool estimate_spectral_harmonicity(
    const HarmonicityPsdView& input,
    const HarmonicityConfig& config,
    HarmonicityEstimate& output) noexcept;

} // namespace dsp::psychoacoustic::research

#endif
