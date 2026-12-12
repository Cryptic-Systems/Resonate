/*
 * Control-thread staged, click-smoothed adaptive EQ runtime.
 *
 * The producer prepares coefficients off the audio thread and publishes them
 * through atomic scalar mailboxes. The audio thread snapshots a coherent
 * generation at block boundaries, then crossfades old/new filter paths. No
 * locks, allocation, or coefficient design occurs in process().
 */
#pragma once

#include "eq_biquad.h"

#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <mutex>

namespace dsp {

class AdaptiveEqRuntime {
public:
    static constexpr int kTransitionDefaultMs = 25;
    static constexpr int kTransitionMaximumMs = 500;

    void init(double sample_rate, int channels) noexcept {
        sample_rate_ = sample_rate > 0.0 ? sample_rate : 48000.0;
        channels_ = std::max(1, std::min(channels, kEqMaxChannels));
        for (int i = 0; i < kEqMaxBands; ++i) {
            current_coeffs_[i] = BiquadCoeffs{};
            target_coeffs_[i] = BiquadCoeffs{};
            published_coeffs_[i * 5 + 0].store(1.0, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 1].store(0.0, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 2].store(0.0, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 3].store(0.0, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 4].store(0.0, std::memory_order_relaxed);
            published_active_[i].store(0, std::memory_order_relaxed);
        }
        current_active_.fill(false);
        target_active_.fill(false);
        for (auto& channel : current_state_) channel.fill(BiquadState{});
        for (auto& channel : target_state_) channel.fill(BiquadState{});
        published_gains_.fill(0.0);
        generation_.store(0, std::memory_order_relaxed);
        consumed_generation_ = 0;
        enabled_.store(false, std::memory_order_relaxed);
        transition_ms_.store(kTransitionDefaultMs, std::memory_order_relaxed);
        transition_total_frames_ = 0;
        transition_remaining_frames_ = 0;
        wet_mix_ = 0.0;
        wet_target_ = 0.0;
        wet_remaining_frames_ = 0;
    }

    bool set_gains(const double* gains_db, int count) noexcept {
        if (!gains_db || count != kEqMaxBands) return false;
        std::lock_guard<std::mutex> lock(writer_mutex_);
        std::array<BiquadCoeffs, kEqMaxBands> prepared{};
        std::array<bool, kEqMaxBands> active{};
        for (int i = 0; i < kEqMaxBands; ++i) {
            if (!std::isfinite(gains_db[i]) || gains_db[i] < -12.0 ||
                gains_db[i] > 12.0) return false;
            const double hz = centers_hz()[i];
            active[i] = std::fabs(gains_db[i]) >= 0.05;
            prepared[i] = active[i]
                ? peaking_rbj(sample_rate_, hz, gains_db[i],
                              MultiBandEq::q_for_freq(hz))
                : BiquadCoeffs{};
        }

        for (int i = 0; i < kEqMaxBands; ++i)
            published_gains_[i] = gains_db[i];
        generation_.fetch_add(1, std::memory_order_acq_rel); // odd: writing
        for (int i = 0; i < kEqMaxBands; ++i) {
            published_coeffs_[i * 5 + 0].store(prepared[i].b0, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 1].store(prepared[i].b1, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 2].store(prepared[i].b2, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 3].store(prepared[i].a1, std::memory_order_relaxed);
            published_coeffs_[i * 5 + 4].store(prepared[i].a2, std::memory_order_relaxed);
            published_active_[i].store(active[i] ? 1 : 0, std::memory_order_relaxed);
        }
        generation_.fetch_add(1, std::memory_order_release); // even: published
        return true;
    }

    void set_enabled(bool enabled) noexcept {
        enabled_.store(enabled, std::memory_order_release);
    }
    bool is_enabled() const noexcept {
        return enabled_.load(std::memory_order_acquire);
    }

    // Continue processing during the wet/dry fade after disable is requested.
    // Called only on the audio thread; the ramp counters are audio-thread owned.
    bool needs_processing() const noexcept {
        return enabled_.load(std::memory_order_acquire) ||
            wet_mix_ > 0.0001 || wet_target_ > 0.0001 ||
            wet_remaining_frames_ > 0 || transition_remaining_frames_ > 0;
    }

    static bool finite_float(float value) noexcept {
        uint32_t bits = 0;
        std::memcpy(&bits, &value, sizeof(bits));
        return (bits & 0x7f800000u) != 0x7f800000u;
    }

    bool set_transition_ms(float milliseconds) noexcept {
        if (!finite_float(milliseconds) || milliseconds < 0.f ||
            milliseconds > static_cast<float>(kTransitionMaximumMs)) return false;
        transition_ms_.store(milliseconds, std::memory_order_release);
        return true;
    }
    float transition_ms() const noexcept {
        return transition_ms_.load(std::memory_order_acquire);
    }

    void reset_state() noexcept {
        for (auto& channel : current_state_) channel.fill(BiquadState{});
        for (auto& channel : target_state_) channel.fill(BiquadState{});
    }

    void configure(double sample_rate, int channels) noexcept {
        std::array<double, kEqMaxBands> gains{};
        {
            std::lock_guard<std::mutex> lock(writer_mutex_);
            sample_rate_ = sample_rate > 0.0 ? sample_rate : 48000.0;
            channels_ = std::max(1, std::min(channels, kEqMaxChannels));
            gains = published_gains_;
        }
        // Rebuild the published coefficients for the new Nyquist limit while
        // preserving the host's most recently selected 31-band gain plan.
        set_gains(gains.data(), kEqMaxBands);
        reset_state();
    }

    void process(double** channels, int frames) noexcept {
        if (!channels || frames <= 0) return;
        consume_published_plan();
        update_wet_target();

        // Advance transitions once per frame, not once per channel. All
        // channels therefore share an identical fade trajectory.
        for (int i = 0; i < frames; ++i) {
            const bool transitioning = transition_remaining_frames_ > 0;
            const double alpha = transitioning
                ? 1.0 - static_cast<double>(transition_remaining_frames_) /
                    static_cast<double>(transition_total_frames_)
                : 1.0;
            for (int ch = 0; ch < channels_; ++ch) {
                double* samples = channels[ch];
                if (!samples) continue;
                const double dry = samples[i];
                double filtered = dry;
                if (transitioning) {
                    const double old_value = process_chain(
                        dry, current_coeffs_, current_active_, current_state_[ch]);
                    const double new_value = process_chain(
                        dry, target_coeffs_, target_active_, target_state_[ch]);
                    filtered = old_value + (new_value - old_value) * alpha;
                } else {
                    filtered = process_chain(
                        dry, current_coeffs_, current_active_, current_state_[ch]);
                }
                samples[i] = dry + (filtered - dry) * wet_mix_;
            }

            if (transitioning) {
                --transition_remaining_frames_;
                if (transition_remaining_frames_ == 0) {
                    current_coeffs_ = target_coeffs_;
                    current_active_ = target_active_;
                    current_state_ = target_state_;
                }
            }
            if (wet_remaining_frames_ > 0) {
                wet_mix_ += (wet_target_ - wet_mix_) /
                    static_cast<double>(wet_remaining_frames_);
                --wet_remaining_frames_;
                if (wet_remaining_frames_ == 0) wet_mix_ = wet_target_;
            }
        }
    }

private:
    static const std::array<double, kEqMaxBands>& centers_hz() noexcept {
        static const std::array<double, kEqMaxBands> values{{
            20,25,32,40,50,63,80,100,125,160,200,250,315,400,500,630,
            800,1000,1250,1600,2000,2500,3150,4000,5000,6300,8000,10000,
            12500,16000,20000
        }};
        return values;
    }

    static double process_chain(
        double input,
        const std::array<BiquadCoeffs, kEqMaxBands>& coeffs,
        const std::array<bool, kEqMaxBands>& active,
        std::array<BiquadState, kEqMaxBands>& states) noexcept {
        double value = input;
        for (int band = 0; band < kEqMaxBands; ++band) {
            if (active[band]) value = process_biquad(coeffs[band], states[band], value);
        }
        return value;
    }

    void consume_published_plan() noexcept {
        if (transition_remaining_frames_ > 0) return;
        const uint64_t before = generation_.load(std::memory_order_acquire);
        if ((before & 1u) != 0u || before == consumed_generation_) return;

        std::array<BiquadCoeffs, kEqMaxBands> snapshot{};
        std::array<bool, kEqMaxBands> active{};
        for (int i = 0; i < kEqMaxBands; ++i) {
            snapshot[i].b0 = published_coeffs_[i * 5 + 0].load(std::memory_order_relaxed);
            snapshot[i].b1 = published_coeffs_[i * 5 + 1].load(std::memory_order_relaxed);
            snapshot[i].b2 = published_coeffs_[i * 5 + 2].load(std::memory_order_relaxed);
            snapshot[i].a1 = published_coeffs_[i * 5 + 3].load(std::memory_order_relaxed);
            snapshot[i].a2 = published_coeffs_[i * 5 + 4].load(std::memory_order_relaxed);
            active[i] = published_active_[i].load(std::memory_order_relaxed) != 0;
        }
        const uint64_t after = generation_.load(std::memory_order_acquire);
        if (before != after || (after & 1u) != 0u) return;

        target_coeffs_ = snapshot;
        target_active_ = active;
        target_state_ = current_state_;
        consumed_generation_ = after;
        const float ms = transition_ms_.load(std::memory_order_acquire);
        transition_total_frames_ = static_cast<uint32_t>(
            std::max(1.0, std::round(sample_rate_ * ms * 0.001)));
        transition_remaining_frames_ = ms <= 0.f ? 0u : transition_total_frames_;
        if (transition_remaining_frames_ == 0) {
            current_coeffs_ = target_coeffs_;
            current_active_ = target_active_;
            current_state_ = target_state_;
        }
    }

    void update_wet_target() noexcept {
        const double target = enabled_.load(std::memory_order_acquire) ? 1.0 : 0.0;
        if (target == wet_target_) return;
        wet_target_ = target;
        const float ms = transition_ms_.load(std::memory_order_acquire);
        wet_remaining_frames_ = ms <= 0.f ? 0u : static_cast<uint32_t>(
            std::max(1.0, std::round(sample_rate_ * ms * 0.001)));
        if (wet_remaining_frames_ == 0) wet_mix_ = wet_target_;
    }

    double sample_rate_ = 48000.0;
    int channels_ = 2;
    std::array<BiquadCoeffs, kEqMaxBands> current_coeffs_{};
    std::array<BiquadCoeffs, kEqMaxBands> target_coeffs_{};
    std::array<bool, kEqMaxBands> current_active_{};
    std::array<bool, kEqMaxBands> target_active_{};
    std::array<std::array<BiquadState, kEqMaxBands>, kEqMaxChannels> current_state_{};
    std::array<std::array<BiquadState, kEqMaxBands>, kEqMaxChannels> target_state_{};
    std::array<std::atomic<double>, kEqMaxBands * 5> published_coeffs_{};
    std::array<double, kEqMaxBands> published_gains_{};
    std::array<std::atomic<uint32_t>, kEqMaxBands> published_active_{};
    std::atomic<uint64_t> generation_{0};
    std::atomic<bool> enabled_{false};
    std::atomic<float> transition_ms_{kTransitionDefaultMs};
    std::mutex writer_mutex_;
    uint64_t consumed_generation_ = 0;
    uint32_t transition_total_frames_ = 0;
    uint32_t transition_remaining_frames_ = 0;
    double wet_mix_ = 0.0;
    double wet_target_ = 0.0;
    uint32_t wet_remaining_frames_ = 0;
};

} // namespace dsp
