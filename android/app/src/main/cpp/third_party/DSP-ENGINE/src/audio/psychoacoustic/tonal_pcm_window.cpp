#include "tonal_pcm_window.h"

#include "bark_bands.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>

namespace dsp::psychoacoustic::research {
namespace {
constexpr double kPi = 3.1415926535897932384626433832795;

bool is_power_of_two(std::size_t n) noexcept {
    return n >= 2u && (n & (n - 1u)) == 0u;
}

void radix2_fft(std::complex<double>* values, std::size_t n) noexcept {
    for (std::size_t i = 1u, j = 0u; i < n; ++i) {
        std::size_t bit = n >> 1u;
        for (; (j & bit) != 0u; bit >>= 1u) j ^= bit;
        j ^= bit;
        if (i < j) std::swap(values[i], values[j]);
    }
    for (std::size_t length = 2u; length <= n; length <<= 1u) {
        const double angle = -2.0 * kPi / static_cast<double>(length);
        const std::complex<double> root(std::cos(angle), std::sin(angle));
        for (std::size_t start = 0u; start < n; start += length) {
            std::complex<double> factor(1.0, 0.0);
            for (std::size_t offset = 0u; offset < length / 2u; ++offset) {
                const auto even = values[start + offset];
                const auto odd = values[start + offset + length / 2u] * factor;
                values[start + offset] = even + odd;
                values[start + offset + length / 2u] = even - odd;
                factor *= root;
            }
        }
    }
}
}

bool analyze_tonal_pcm_window(
    const TonalPcmWindowInput& input,
    const TonalityFeatureConfig& tonality_config,
    const HarmonicityConfig& harmonicity_config,
    TonalPcmWindowWorkspace workspace,
    TonalPcmWindowResult& output) noexcept {
    output = TonalPcmWindowResult{};
    const std::size_t n = input.frame_count;
    if (input.interleaved_pcm == nullptr || input.channel_count == 0u ||
        input.channel_count > 8u || !is_power_of_two(n) ||
        n < 256u || n > kMaximumTonalPcmWindowFrames ||
        input.hop_size == 0u || input.hop_size > n ||
        !std::isfinite(input.sample_rate_hz) ||
        input.sample_rate_hz < 8000.0 || input.sample_rate_hz > 384000.0 ||
        !std::isfinite(input.frame_start_seconds) ||
        input.frame_start_seconds < 0.0 ||
        n > std::numeric_limits<std::size_t>::max() / input.channel_count ||
        workspace.fft == nullptr || workspace.fft_capacity < n ||
        workspace.psd_per_hz == nullptr ||
        workspace.psd_capacity < n / 2u + 1u) {
        return false;
    }
    const double duration = static_cast<double>(n) / input.sample_rate_hz;
    const double end_seconds = input.frame_start_seconds + duration;
    if (!std::isfinite(duration) || !std::isfinite(end_seconds) ||
        end_seconds <= input.frame_start_seconds) return false;

    const std::size_t bins = n / 2u + 1u;
    std::fill(workspace.psd_per_hz, workspace.psd_per_hz + bins, 0.0);
    double window_energy = 0.0;
    for (std::size_t i = 0; i < n; ++i) {
        const double w = 0.5 - 0.5 * std::cos(
            2.0 * kPi * static_cast<double>(i) / static_cast<double>(n - 1u));
        window_energy += w * w;
    }
    if (!std::isfinite(window_energy) || window_energy <= 0.0) return false;

    for (std::size_t channel = 0; channel < input.channel_count; ++channel) {
        for (std::size_t i = 0; i < n; ++i) {
            const float sample = input.interleaved_pcm[i * input.channel_count + channel];
            if (!std::isfinite(sample)) {
                std::fill(workspace.psd_per_hz, workspace.psd_per_hz + bins, 0.0);
                return false;
            }
            const double window = 0.5 - 0.5 * std::cos(
                2.0 * kPi * static_cast<double>(i) / static_cast<double>(n - 1u));
            workspace.fft[i] = std::complex<double>(
                static_cast<double>(sample) * window, 0.0);
        }
        radix2_fft(workspace.fft, n);
        for (std::size_t bin = 0; bin < bins; ++bin) {
            const double one_sided = (bin == 0u || bin == n / 2u) ? 1.0 : 2.0;
            const double power = one_sided * std::norm(workspace.fft[bin]) /
                (input.sample_rate_hz * window_energy *
                 static_cast<double>(input.channel_count));
            if (!std::isfinite(power) || power < 0.0) {
                std::fill(workspace.psd_per_hz, workspace.psd_per_hz + bins, 0.0);
                return false;
            }
            workspace.psd_per_hz[bin] += power;
        }
    }

    BarkBandMap map{};
    if (!make_bark_band_map(input.sample_rate_hz, map)) {
        std::fill(workspace.psd_per_hz, workspace.psd_per_hz + bins, 0.0);
        return false;
    }
    const TonalityPsdView psd{workspace.psd_per_hz, bins, n, input.sample_rate_hz};
    TonalityFeatureFrame tonality{};
    if (!extract_bark_tonality_features(psd, map, tonality_config, tonality)) {
        std::fill(workspace.psd_per_hz, workspace.psd_per_hz + bins, 0.0);
        return false;
    }
    const HarmonicityPsdView harmonic_psd{
        workspace.psd_per_hz, bins, n, input.sample_rate_hz};
    HarmonicityEstimate harmonicity{};
    if (!estimate_spectral_harmonicity(
            harmonic_psd, harmonicity_config, harmonicity)) {
        std::fill(workspace.psd_per_hz, workspace.psd_per_hz + bins, 0.0);
        return false;
    }

    output.valid = true;
    output.frame_start_seconds = input.frame_start_seconds;
    output.frame_end_seconds = end_seconds;
    output.sample_rate_hz = input.sample_rate_hz;
    output.fft_size = n;
    output.hop_size = input.hop_size;
    output.channel_count = input.channel_count;
    output.channel_power_averaged = true;
    output.tonality = tonality;
    output.harmonicity = harmonicity;
    return true;
}

} // namespace dsp::psychoacoustic::research
