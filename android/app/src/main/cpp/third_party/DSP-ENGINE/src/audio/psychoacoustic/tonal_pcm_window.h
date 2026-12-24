#ifndef DSP_PSYCHOACOUSTIC_TONAL_PCM_WINDOW_H
#define DSP_PSYCHOACOUSTIC_TONAL_PCM_WINDOW_H

#include "audio/psychoacoustic/harmonicity.h"
#include "audio/psychoacoustic/tonality_features.h"

#include <complex>
#include <cstdint>
#include <cstddef>

namespace dsp::psychoacoustic::research {

constexpr std::size_t kMaximumTonalPcmWindowFrames = 65536u;

enum class TonalWindowFunction : std::uint8_t {
    hann_symmetric_n_minus_one = 1
};

enum class TonalPsdNormalization : std::uint8_t {
    one_sided_power_per_hz_window_energy = 1
};

struct TonalPcmWindowInput {
    const float* interleaved_pcm = nullptr;
    std::size_t frame_count = 0;
    std::size_t channel_count = 0;
    double sample_rate_hz = 0.0;
    double frame_start_seconds = 0.0;
    // Caller-supplied analysis metadata. The function analyzes exactly one
    // frame_count-sized window; hop_size is recorded, not used to bridge gaps.
    std::size_t hop_size = 0;
};

struct TonalPcmWindowWorkspace {
    std::complex<double>* fft = nullptr;
    std::size_t fft_capacity = 0;
    double* psd_per_hz = nullptr;
    std::size_t psd_capacity = 0;
};

struct TonalPcmWindowResult {
    bool valid = false;
    double frame_start_seconds = 0.0;
    double frame_end_seconds = 0.0;
    double sample_rate_hz = 0.0;
    std::size_t fft_size = 0;
    std::size_t hop_size = 0;
    std::size_t channel_count = 0;
    TonalWindowFunction window_function = TonalWindowFunction::hann_symmetric_n_minus_one;
    TonalPsdNormalization psd_normalization = TonalPsdNormalization::one_sided_power_per_hz_window_energy;
    bool channel_power_averaged = false;
    TonalityFeatureFrame tonality{};
    HarmonicityEstimate harmonicity{};
};

// Offline/background-only, single-window analysis. Uses caller-owned bounded
// scratch, no heap allocation, locks, I/O, or retained PCM. Each channel is
// transformed independently and channel PSDs are averaged (never waveforms),
// avoiding anti-phase cancellation. This is not binaural/spatial analysis.
// Returns false and resets output on invalid/numerically unsafe input.
bool analyze_tonal_pcm_window(
    const TonalPcmWindowInput& input,
    const TonalityFeatureConfig& tonality_config,
    const HarmonicityConfig& harmonicity_config,
    TonalPcmWindowWorkspace workspace,
    TonalPcmWindowResult& output) noexcept;

} // namespace dsp::psychoacoustic::research

#endif
