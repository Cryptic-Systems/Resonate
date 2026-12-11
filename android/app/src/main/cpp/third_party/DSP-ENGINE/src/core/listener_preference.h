/*
 * Psychic listener preference learning.
 * Deterministic host/control-thread component. Only explicit listener feedback
 * is learned; playback telemetry and EQ knob movement are never inferred.
 * The POD profile is intentionally serializable by the host application.
 */
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
namespace dsp {
struct ListenerPreferenceProfile {
    float bass_db = 0.f;
    float mids_db = 0.f;
    float treble_db = 0.f;
    float loudness_db = 0.f; // Desired host auto-gain bias, never direct gain.
    float confidence = 0.f;
    uint32_t observations = 0;
};
struct ListenerPreferenceFeedback {
    float bass_db = 0.f;
    float mids_db = 0.f;
    float treble_db = 0.f;
    float loudness_db = 0.f;
    float confidence = 1.f;
};
class ListenerPreferenceLearner {
public:
    static constexpr float kLearningRate = 0.15f;
    static constexpr float kMaximumStepDb = 0.25f;
    static constexpr float kMaximumPreferenceDb = 3.f;
    static bool valid(const ListenerPreferenceProfile& p) noexcept {
        return finite_range(p.bass_db, -3.f, 3.f) &&
               finite_range(p.mids_db, -3.f, 3.f) &&
               finite_range(p.treble_db, -3.f, 3.f) &&
               finite_range(p.loudness_db, -3.f, 3.f) &&
               finite_range(p.confidence, 0.f, 1.f);
    }
    static bool update(ListenerPreferenceProfile& p,
                       const ListenerPreferenceFeedback& f) noexcept {
        if (!valid(p) || !finite_range(f.bass_db, -3.f, 3.f) ||
            !finite_range(f.mids_db, -3.f, 3.f) ||
            !finite_range(f.treble_db, -3.f, 3.f) ||
            !finite_range(f.loudness_db, -3.f, 3.f) ||
            !finite_range(f.confidence, 0.f, 1.f) || f.confidence <= 0.f)
            return false;
        const float rate = kLearningRate * f.confidence;
        p.bass_db = approach(p.bass_db, f.bass_db, rate);
        p.mids_db = approach(p.mids_db, f.mids_db, rate);
        p.treble_db = approach(p.treble_db, f.treble_db, rate);
        p.loudness_db = approach(p.loudness_db, f.loudness_db, rate);
        p.observations = p.observations == UINT32_MAX ? UINT32_MAX : p.observations + 1u;
        const float n = static_cast<float>(p.observations);
        p.confidence = std::min(1.f, p.confidence +
            (f.confidence - p.confidence) / std::max(1.f, n));
        return true;
    }
    static void reset(ListenerPreferenceProfile& p) noexcept {
        p = ListenerPreferenceProfile{};
    }
private:
    static bool finite_range(float v, float lo, float hi) noexcept {
        volatile uint32_t bits = 0;
        std::memcpy(const_cast<uint32_t*>(&bits), &v, sizeof(bits));
        if ((bits & 0x7f800000u) == 0x7f800000u) return false;
        return v >= lo && v <= hi;
    }
    static float approach(float current, float target, float rate) noexcept {
        const float delta = std::max(-kMaximumStepDb,
            std::min(kMaximumStepDb, (target - current) * rate));
        return std::max(-kMaximumPreferenceDb,
            std::min(kMaximumPreferenceDb, current + delta));
    }
};
} // namespace dsp
