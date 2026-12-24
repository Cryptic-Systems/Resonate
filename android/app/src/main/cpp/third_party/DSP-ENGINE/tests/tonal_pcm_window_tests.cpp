#include "audio/psychoacoustic/tonal_pcm_window.h"

#include <cassert>
#include <cmath>
#include <complex>
#include <limits>
#include <cstddef>
#include <vector>

using namespace dsp::psychoacoustic::research;

int main() {
    constexpr std::size_t n = 8192u;
    constexpr std::size_t channels = 2u;
    constexpr double rate = 48000.0;
    constexpr double f0 = 1000.0;
    std::vector<float> pcm(n * channels);
    for (std::size_t i = 0; i < n; ++i) {
        const double phase = 2.0 * 3.14159265358979323846 *
            f0 * static_cast<double>(i) / rate;
        const float sample = static_cast<float>(
            0.45 * std::sin(phase) + 0.20 * std::sin(2.0 * phase) +
            0.10 * std::sin(3.0 * phase));
        pcm[i * channels] = sample;
        pcm[i * channels + 1u] = -sample; // Anti-phase: waveform downmix would cancel.
    }
    std::vector<std::complex<double>> fft(n);
    std::vector<double> psd(n / 2u + 1u);
    TonalPcmWindowInput input{};
    input.interleaved_pcm = pcm.data();
    input.frame_count = n;
    input.channel_count = channels;
    input.sample_rate_hz = rate;
    input.frame_start_seconds = 12.5;
    input.hop_size = 4096u;
    TonalPcmWindowWorkspace workspace{fft.data(), fft.size(), psd.data(), psd.size()};
    TonalityFeatureConfig tonality_config{};
    HarmonicityConfig harmonicity_config{};
    TonalPcmWindowResult result{};
    assert(analyze_tonal_pcm_window(input, tonality_config, harmonicity_config,
                                    workspace, result));
    assert(result.valid);
    assert(result.frame_start_seconds == 12.5);
    assert(std::abs(result.frame_end_seconds - (12.5 + n / rate)) < 1.0e-12);
    assert(result.sample_rate_hz == rate && result.fft_size == n);
    assert(result.hop_size == 4096u && result.channel_count == channels);
    assert(result.channel_power_averaged);
    assert(result.window_function == TonalWindowFunction::hann_symmetric_n_minus_one);
    assert(result.psd_normalization ==
           TonalPsdNormalization::one_sided_power_per_hz_window_energy);
    assert(result.harmonicity.status == HarmonicityStatus::valid);
    assert(std::abs(result.harmonicity.candidate_fundamental_hz - f0) < 8.0);
    assert(result.harmonicity.matched_harmonic_count >= 3u);

    // Disjoint windows retain independent timestamps; no continuity is inferred.
    input.frame_start_seconds = 42.0;
    assert(analyze_tonal_pcm_window(input, tonality_config, harmonicity_config,
                                    workspace, result));
    assert(result.frame_start_seconds == 42.0);

    // Invalid samples fail closed and clear the result.
    pcm[10] = std::numeric_limits<float>::quiet_NaN();
    assert(!analyze_tonal_pcm_window(input, tonality_config, harmonicity_config,
                                     workspace, result));
    assert(!result.valid);
    assert(result.fft_size == 0u);

    // Invalid geometry and insufficient scratch are rejected.
    pcm[10] = 0.0f;
    input.hop_size = n + 1u;
    assert(!analyze_tonal_pcm_window(input, tonality_config, harmonicity_config,
                                     workspace, result));
    input.hop_size = 4096u;
    workspace.fft_capacity = n - 1u;
    assert(!analyze_tonal_pcm_window(input, tonality_config, harmonicity_config,
                                     workspace, result));
    return 0;
}
