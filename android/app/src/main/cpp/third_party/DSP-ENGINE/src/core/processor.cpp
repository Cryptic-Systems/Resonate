/**
 * Psychic — Core processor (`dsp_*` C ABI)
 *
 * Pipeline: user EQ → adaptive bass/VB/preamp → adaptive EQ → DVC → limiter
 * → independent true-peak safety → dither
 * Optional SRC via dsp_process_src then full pipeline.
 * Control mailbox applied at start of each process block.
 * v0.6.0: level meters, offline analyze/probe, online auto-bass, auto-DVC (RMS),
 * headroom budget, auto-preamp/VB, crest hint, silence hygiene.
 */

#include "dsp_engine.h"
#include "core/eq_biquad.h"
#include "core/dvc.h"
#include "core/adaptive_controller.h"
#include "core/adaptive_eq_runtime.h"
#include "core/listener_preference.h"
#include "core/acoustic_calibration.h"
#include "core/resampler.h"
#include "core/resonate_ext.h"
#include "utils/math_utils.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

#ifdef DSP_USE_DOUBLE
using sample_t = double;
#else
using sample_t = float;
#endif

namespace {

constexpr int kMaxChannels  = 8;
/* Public max is DSP_EQ_MAX_BANDS (dsp_engine.h); MultiBandEq uses dsp::kEqMaxBands. */
constexpr int kMaxEqBands   = DSP_EQ_MAX_BANDS;
constexpr int kMaxBlock     = 8192;
constexpr int kMaxLookahead = 2048;

} // anonymous

struct DspEngine {
    float sample_rate = 48000.f;
    int   channels    = 2;
    int   max_block   = 1024;

    bool eq_enabled         = false;
    bool limiter_enabled    = false;
    bool dither_enabled     = false;
    bool processing_enabled = true;
    bool speaker_enabled    = false;

    DspDitherMode  dither_mode  = DSP_DITHER_TPDF;
    DspLimiterMode limiter_mode = DSP_LIMITER_FAST;

    float limiter_threshold_db     = -1.0f;
    float limiter_release_ms       = 50.f;
    float limiter_ceiling_db       = -0.1f;
    float limiter_ceiling_low_db   = -0.2f;
    float limiter_knee_db          = 0.0f;
    float limiter_lookahead_ms     = 2.0f;
    float limiter_attack_ms        = 0.1f;
    float crossover_hz             = 120.f;
    float virtual_bass             = 0.55f;
    float preamp_linear            = 1.f;

    dsp::MultiBandEq eq;
    // Separate adaptive layer: never overwrites the user's manual EQ bank.
    dsp::AdaptiveEqRuntime adaptive_eq;
    int eq_band_count = 0;
    DspEqBand eq_bands[kMaxEqBands]{};

    dsp::Dvc dvc;
    dsp::ResamplerState src;
    dsp::resonate::SpeakerPath speaker;
    dsp::resonate::TwoBandLimiter twoband;

    /* Control mailbox: UI thread writes, audio thread applies at block start. */
    std::atomic<uint32_t> ctrl_seq{0};
    uint32_t applied_seq = 0;
    std::atomic<float> mb_dvc_db{0.f};
    std::atomic<float> mb_preamp_lin{1.f};
    std::atomic<float> mb_vb{0.55f};
    std::atomic<float> mb_xover{120.f};
    std::atomic<float> mb_ceil_hi{-0.5f};
    std::atomic<float> mb_ceil_lo{-0.2f};
    std::atomic<int>   mb_speaker{0};
    std::atomic<int>   mb_processing{1};
    std::atomic<int>   mb_flags{0}; /* bit0 dvc,1 preamp,2 speaker,3 vb,4 xover,5 ceil,6 proc */
    /* bit7 auto_bass enable, bit8 target, bit9 margin, bit10 freq */
    std::atomic<int>   mb_auto_bass_en{0};
    std::atomic<float> mb_auto_bass_target{0.f};
    std::atomic<float> mb_auto_bass_margin{1.f};
    std::atomic<float> mb_auto_bass_freq{75.f};
    /* bit11 auto_gain en, bit12 target, bit13 bias, bit14 max boost, bit15 max cut, bit16 window */
    std::atomic<int>   mb_auto_gain_en{0};
    std::atomic<float> mb_auto_gain_target{-18.f};
    std::atomic<float> mb_auto_gain_bias{0.f};
    std::atomic<float> mb_auto_gain_max_boost{6.f};
    std::atomic<float> mb_auto_gain_max_cut{3.f};
    std::atomic<float> mb_auto_gain_window_ms{400.f};
    /* bit17 analysis bass hint, bit18 crest hint, bit19 safe-bass value,
       bit20 safe-bass availability */
    std::atomic<float> mb_hint_bass_energy_db{-40.f};
    std::atomic<float> mb_hint_crest_db{0.f};
    std::atomic<float> mb_hint_max_safe_bass_db{24.f};
    std::atomic<int>   mb_hint_has_max_safe{0};
    /* bit21 whole-track peak reduction, bit22 confidence */
    std::atomic<float> mb_track_peak_reduction_db{0.f};
    std::atomic<float> mb_track_peak_confidence{0.f};

    int64_t stats_calls = 0;
    int64_t stats_total_ns = 0;
    int64_t stats_max_ns = 0;
    int64_t stats_overruns = 0;
    int32_t stats_last_frames = 0;

    /* Running level meters (peak-hold with decay). */
    float meter_in_peak_db = -120.f;
    float meter_in_tp_db = -120.f;
    float meter_post_eq_peak_db = -120.f;
    float meter_bass_peak_db = -120.f;
    float meter_headroom_db = 0.f;
    float meter_short_term_rms_db = -120.f;
    // Resonate's existing auto-gain peak-guard diagnostics remain ABI-visible.
    std::atomic<float> meter_auto_gain_pre_dvc_peak_db{-120.f};
    std::atomic<float> meter_auto_gain_target_rms_db{-18.f};
    std::atomic<float> meter_auto_gain_rms_error_db{0.f};
    std::atomic<float> meter_auto_gain_constrained_target_db{0.f};
    std::atomic<float> meter_auto_gain_peak_cap_db{0.f};
    std::atomic<float> meter_auto_gain_applied_db{0.f};
    std::atomic<int> meter_auto_gain_peak_limited{0};
    std::atomic<int> meter_auto_gain_silence_gate{0};
    // Independent final true-peak safety guard; never tied to creative limiter.
    sample_t safety_gain = sample_t(1);
    // Last two post-guard output samples per channel let the independent
    // safety stage inspect the interpolation interval crossing block edges.
    sample_t safety_tp_history[kMaxChannels][2]{};
    bool safety_tp_history_valid = false;
    std::atomic<float> safety_true_peak_db{-120.f};
    std::atomic<float> safety_reduction_db{0.f};
    float meter_control_rms_db = -120.f;
    double rms_control_env_ms = 0.0;
    double rms_control_bass_lp_z[kMaxChannels]{};
    double bass_lp_z = 0.0; /* mono one-pole for bass-band peak */
    double rms_env_ms = 0.0; /* mean-square envelope for short-term RMS */

    /* Online auto-bass: dedicated low-shelf after user EQ. */
    bool  auto_bass_enabled = false;
    float auto_bass_target_db = 0.f;
    float auto_bass_margin_db = 1.f;
    float auto_bass_freq_hz = 75.f;
    float auto_bass_applied_db = 0.f;
    dsp::BiquadCoeffs auto_bass_c{};
    dsp::BiquadState  auto_bass_st[kMaxChannels]{};
    float auto_bass_last_gain = 0.f;

    /* Online auto-DVC / auto-gain from short-term RMS. */
    bool  auto_gain_enabled = false;
    float auto_gain_target_rms_db = -18.f;
    float auto_gain_bias_db = 0.f;
    float auto_gain_max_boost_db = 6.f;
    float auto_gain_max_cut_db = 3.f;
    float auto_gain_window_ms = 400.f;
    float auto_gain_applied_db = 0.f;

    /* Shared headroom budget (normalized in process). */
    float budget_bass = 0.50f;
    float budget_preamp = 0.20f;
    float budget_gain = 0.30f;
    float budget_adaptive_eq = 0.15f;
    dsp::AdaptiveController adaptive_controller;
    dsp::AdaptiveDecisionTelemetry adaptive_telemetry;
    uint32_t adaptive_block_index = 0;

    /* Auto-preamp */
    bool  auto_preamp_enabled = false;
    float auto_preamp_target_db = 0.f;
    float auto_preamp_applied_db = 0.f;

    /* Content-aware VB */
    bool  auto_vb_enabled = false;
    float auto_vb_target = 0.55f;
    float auto_vb_applied = 0.55f;
    float hint_bass_energy_db = -40.f;
    float hint_max_safe_bass_db = 24.f;
    bool  hint_has_max_safe = false;
    float track_peak_reduction_hint_db = 0.f;
    float track_peak_hint_confidence = 0.f;

    /* Crest personality */
    float crest_hint_db = 0.f; /* 0 = off */
    float base_limiter_ceiling_db = -0.1f;
    float base_limiter_release_ms = 50.f;

    /* Silence hygiene */
    bool  silence_hygiene = true;
    float silence_thresh_db = -60.f;
    float silence_hold_ms = 300.f;
    float silence_hold_acc_ms = 0.f;
    // Stay in recovery for a full stable second after sustained source silence.
    bool silence_recovery_latched = false;
    float silence_resume_acc_ms = 0.f;

    sample_t lim_env[kMaxChannels]{};
    sample_t lim_gain[kMaxChannels]{};
    sample_t lim_attack  = sample_t(0.001);
    sample_t lim_release = sample_t(0.05);
    sample_t lim_thresh  = sample_t(0.89);
    sample_t lim_ceiling = sample_t(0.9886);
    sample_t lim_gr      = sample_t(1);
    float    lim_gr_peak_db = 0.f;

    int lim_L      = 0;
    int delay_wr   = 0;
    int delay_fill = 0;
    int det_wr     = 0;
    int det_fill   = 0;
    int det_dq[kMaxLookahead + 1]{};
    int det_dq_h   = 0;
    int det_dq_n   = 0;

    alignas(32) sample_t delay_buf[kMaxChannels][kMaxLookahead]{};
    alignas(32) sample_t det_ring[kMaxLookahead + 1]{};
    sample_t tp_hist[kMaxChannels][4]{};

    uint32_t dither_state[kMaxChannels]{};

    alignas(32) sample_t temp[kMaxChannels][kMaxBlock]{};
    alignas(32) sample_t work[kMaxBlock * kMaxChannels]{};

    double* eq_ptrs[kMaxChannels]{};

    DspEngine() {
        for (int c = 0; c < kMaxChannels; ++c) {
            lim_gain[c] = sample_t(1);
            lim_env[c]  = sample_t(0);
            dither_state[c] = 0x12345678u ^ static_cast<uint32_t>(c * 0x9E3779B9u);
            eq_ptrs[c] = reinterpret_cast<double*>(temp[c]);
        }
    }

    void clear_lookahead_state() {
        delay_wr = 0;
        delay_fill = 0;
        det_wr = 0;
        det_fill = 0;
        det_dq_h = 0;
        det_dq_n = 0;
        lim_gr = sample_t(1);
        lim_gr_peak_db = 0.f;
        std::memset(delay_buf, 0, sizeof(delay_buf));
        std::memset(det_ring, 0, sizeof(det_ring));
        std::memset(det_dq, 0, sizeof(det_dq));
        std::memset(tp_hist, 0, sizeof(tp_hist));
    }

    void update_limiter_coeffs() {
        const double atk_ms = limiter_attack_ms > 0.f
            ? static_cast<double>(limiter_attack_ms) : 0.05;
        lim_attack  = static_cast<sample_t>(
            1.0 - std::exp(-1.0 / (0.001 * atk_ms * sample_rate)));
        lim_release = static_cast<sample_t>(
            1.0 - std::exp(-1.0 / ((limiter_release_ms * 0.001) * sample_rate)));
        lim_thresh  = static_cast<sample_t>(dsp::db_to_linear(limiter_threshold_db));
        lim_ceiling = static_cast<sample_t>(dsp::db_to_linear(limiter_ceiling_db));

        if ((limiter_mode == DSP_LIMITER_LOOKAHEAD ||
             limiter_mode == DSP_LIMITER_TRUEPEAK) &&
            sample_rate > 0.f) {
            float ms = limiter_lookahead_ms > 0.f ? limiter_lookahead_ms : 2.0f;
            int L = static_cast<int>(std::lround(0.001 * static_cast<double>(ms) * sample_rate));
            if (L < 1) L = 1;
            if (L > kMaxLookahead) L = kMaxLookahead;
            lim_L = L;
        } else {
            lim_L = 0;
        }
    }

    void rebuild_eq() {
        eq.init(sample_rate, channels);
        eq.set_band_count(eq_band_count);
        for (int i = 0; i < eq_band_count && i < kMaxEqBands; ++i) {
            const DspEqBand& b = eq_bands[i];
            eq.set_band(i, b.freq_hz, b.gain_db, b.q > 0.f ? b.q : 1.0, b.type);
        }
        eq.set_enabled(eq_enabled);
    }

    void rebuild_auto_bass() {
        auto_bass_c = dsp::low_shelf_rbj(
            static_cast<double>(sample_rate),
            static_cast<double>(auto_bass_freq_hz > 20.f ? auto_bass_freq_hz : 75.f),
            static_cast<double>(auto_bass_applied_db),
            0.707);
        /* Filter state is preserved while AACE smooths coefficient targets. */
    }

    void reset_level_meters() {
        meter_in_peak_db = -120.f;
        meter_in_tp_db = -120.f;
        meter_post_eq_peak_db = -120.f;
        meter_bass_peak_db = -120.f;
        meter_headroom_db = limiter_ceiling_db + 120.f;
        meter_short_term_rms_db = -120.f;
        meter_auto_gain_pre_dvc_peak_db.store(-120.f, std::memory_order_relaxed);
        meter_auto_gain_target_rms_db.store(auto_gain_target_rms_db + auto_gain_bias_db, std::memory_order_relaxed);
        meter_auto_gain_rms_error_db.store(0.f, std::memory_order_relaxed);
        meter_auto_gain_constrained_target_db.store(0.f, std::memory_order_relaxed);
        meter_auto_gain_peak_cap_db.store(0.f, std::memory_order_relaxed);
        meter_auto_gain_applied_db.store(0.f, std::memory_order_relaxed);
        meter_auto_gain_peak_limited.store(0, std::memory_order_relaxed);
        meter_auto_gain_silence_gate.store(0, std::memory_order_relaxed);
        safety_reduction_db.store(safety_gain > sample_t(1e-12)
            ? -20.f * std::log10(static_cast<float>(safety_gain)) : 120.f,
            std::memory_order_relaxed);
        safety_true_peak_db.store(-120.f, std::memory_order_relaxed);
        meter_control_rms_db = -120.f;
        rms_control_env_ms = 0.0;
        std::memset(rms_control_bass_lp_z, 0, sizeof(rms_control_bass_lp_z));
        bass_lp_z = 0.0;
        rms_env_ms = 0.0;
    }

};

struct DspAcousticCalibrationSession {
    dsp::AcousticCalibrationSession implementation;
};

static sample_t true_peak_pair(sample_t a, sample_t b) {
    sample_t peak = a >= 0 ? a : -a;
    sample_t ab = b >= 0 ? b : -b;
    if (ab > peak) peak = ab;
    sample_t m = sample_t(0.5) * (a + b);
    sample_t am = m >= 0 ? m : -m;
    if (am > peak) peak = am;
    sample_t q1 = a * sample_t(0.75) + b * sample_t(0.25);
    sample_t q3 = a * sample_t(0.25) + b * sample_t(0.75);
    sample_t aq1 = q1 >= 0 ? q1 : -q1;
    sample_t aq3 = q3 >= 0 ? q3 : -q3;
    if (aq1 > peak) peak = aq1;
    if (aq3 > peak) peak = aq3;
    return peak;
}

static sample_t limiter_gain_target(sample_t env, sample_t thresh, sample_t ceiling, float knee_db) {
    if (env <= sample_t(1e-12)) return sample_t(1);

    const float env_f = static_cast<float>(env);
    const float thr_f = static_cast<float>(thresh > sample_t(1e-12) ? thresh : sample_t(1e-12));
    const float ceil_f = static_cast<float>(ceiling > sample_t(1e-12) ? ceiling : sample_t(1e-12));

    const float env_db = 20.f * std::log10(env_f);
    const float thr_db = 20.f * std::log10(thr_f);
    float gr_db = 0.f;

    if (knee_db <= 0.f) {
        if (env_f > thr_f)
            gr_db = env_db - thr_db;
    } else {
        const float half = knee_db * 0.5f;
        const float x = env_db - thr_db;
        if (x <= -half) {
            gr_db = 0.f;
        } else if (x >= half) {
            gr_db = x;
        } else {
            const float t = x + half;
            gr_db = (t * t) / (2.f * knee_db);
        }
    }

    float g = std::pow(10.f, -gr_db * 0.05f);
    if (env_f * g > ceil_f)
        g = ceil_f / env_f;
    if (g > 1.f) g = 1.f;
    if (g < 0.f) g = 0.f;
    return static_cast<sample_t>(g);
}

static sample_t det_push_max(DspEngine* eng, sample_t peak, int cap) {
    if (cap < 1) cap = 1;
    if (cap > kMaxLookahead + 1) cap = kMaxLookahead + 1;

    if (eng->det_fill >= cap && eng->det_dq_n > 0) {
        if (eng->det_dq[eng->det_dq_h] == eng->det_wr) {
            eng->det_dq_h = (eng->det_dq_h + 1) % (kMaxLookahead + 1);
            eng->det_dq_n--;
        }
    }

    while (eng->det_dq_n > 0) {
        int back_pos = (eng->det_dq_h + eng->det_dq_n - 1) % (kMaxLookahead + 1);
        int back_idx = eng->det_dq[back_pos];
        if (eng->det_ring[back_idx] <= peak) {
            eng->det_dq_n--;
        } else {
            break;
        }
    }

    eng->det_ring[eng->det_wr] = peak;
    int push_pos = (eng->det_dq_h + eng->det_dq_n) % (kMaxLookahead + 1);
    eng->det_dq[push_pos] = eng->det_wr;
    eng->det_dq_n++;

    eng->det_wr = (eng->det_wr + 1) % cap;
    if (eng->det_fill < cap) eng->det_fill++;

    if (eng->det_dq_n <= 0) return sample_t(0);
    return eng->det_ring[eng->det_dq[eng->det_dq_h]];
}

static inline bool sample_finite(sample_t x) {
    return std::isfinite(static_cast<double>(x));
}

static void limiter_update_gr_meter(DspEngine* eng, sample_t gain_lin) {
    float g = static_cast<float>(gain_lin);
    float inst = 0.f;
    if (g <= 1e-12f) inst = 120.f;
    else if (g < 1.f) inst = -20.f * std::log10(g);

    eng->lim_gr = gain_lin;
    if (inst > eng->lim_gr_peak_db)
        eng->lim_gr_peak_db = inst;
    else {
        const float decay = 1.f - 1.f / (1.5f * eng->sample_rate);
        eng->lim_gr_peak_db *= (decay > 0.f ? decay : 0.999f);
        if (eng->lim_gr_peak_db < 0.01f)
            eng->lim_gr_peak_db = 0.f;
    }
}

static void limiter_fast(DspEngine* eng, int frames) {
    const int ch = eng->channels;
    const sample_t thr = eng->lim_thresh;
    const sample_t atk = eng->lim_attack;
    const sample_t rel = eng->lim_release;
    for (int i = 0; i < frames; ++i) {
        sample_t peak = sample_t(0);
        for (int c = 0; c < ch; ++c) {
            sample_t x = eng->temp[c][i];
            if (!sample_finite(x)) {
                eng->temp[c][i] = sample_t(0);
                continue;
            }
            sample_t ax = x >= 0 ? x : -x;
            if (ax > peak) peak = ax;
            if (i + 1 < frames) {
                sample_t tp = true_peak_pair(eng->temp[c][i], eng->temp[c][i + 1]);
                if (sample_finite(tp) && tp > peak) peak = tp;
            }
        }
        if (!sample_finite(peak)) peak = sample_t(0);
        sample_t env = eng->lim_env[0];
        sample_t gain = eng->lim_gain[0];
        if (peak > env) env += atk * (peak - env);
        else env += rel * (peak - env);

        sample_t target = limiter_gain_target(env, thr, eng->lim_ceiling, eng->limiter_knee_db);
        if (target < gain) gain += atk * (target - gain);
        else gain += rel * (target - gain);

        /*
         * Fast mode has no lookahead buffer, so attack smoothing alone cannot
         * catch a sudden transient before it reaches the output. Enforce an
         * immediate current-sample gain ceiling after the smoothed envelope
         * calculation. This is a gain correction (not post-gain hard clipping),
         * and the corrected value is retained for the next sample.
         */
        const sample_t ceiling = eng->lim_ceiling;
        if (peak > sample_t(1e-12) && peak * gain > ceiling) {
            gain = ceiling / peak;
        }
        if (!sample_finite(gain) || gain < sample_t(0)) gain = sample_t(0);

        eng->lim_env[0]  = env;
        eng->lim_gain[0] = gain;
        limiter_update_gr_meter(eng, gain);
        for (int c = 0; c < ch; ++c)
            eng->temp[c][i] *= gain;
    }
    for (int c = 1; c < ch; ++c) {
        eng->lim_env[c]  = eng->lim_env[0];
        eng->lim_gain[c] = eng->lim_gain[0];
    }
}

static void limiter_lookahead(DspEngine* eng, int frames) {
    const int ch = eng->channels;
    const int L  = eng->lim_L;
    const sample_t C   = eng->lim_ceiling;
    const sample_t atk = eng->lim_attack;
    const sample_t rel = eng->lim_release;
    const int det_cap  = L + 1;

    sample_t gain = eng->lim_gain[0];

    for (int i = 0; i < frames; ++i) {
        sample_t peak = sample_t(0);
        for (int c = 0; c < ch; ++c) {
            sample_t x = eng->temp[c][i];
            sample_t ax = x >= 0 ? x : -x;
            if (ax > peak) peak = ax;
            if (i + 1 < frames) {
                sample_t tp = true_peak_pair(eng->temp[c][i], eng->temp[c][i + 1]);
                if (tp > peak) peak = tp;
            }
        }

        if (!sample_finite(peak)) peak = sample_t(0);
        sample_t E = det_push_max(eng, peak, det_cap);

        sample_t g_tgt = limiter_gain_target(E, eng->lim_thresh, C, eng->limiter_knee_db);
        if (g_tgt < gain) gain += atk * (g_tgt - gain);
        else              gain += rel * (g_tgt - gain);

        limiter_update_gr_meter(eng, gain);

        const int wr = eng->delay_wr;
        for (int c = 0; c < ch; ++c) {
            sample_t delayed = sample_t(0);
            if (eng->delay_fill >= L) {
                int rd = wr - L;
                if (rd < 0) rd += kMaxLookahead;
                delayed = eng->delay_buf[c][rd];
            }
            eng->delay_buf[c][wr] = eng->temp[c][i];
            sample_t y = delayed * gain;
            if (y > C) y = C;
            if (y < -C) y = -C;
            eng->temp[c][i] = y;
        }
        eng->delay_wr = (wr + 1) % kMaxLookahead;
        if (eng->delay_fill < kMaxLookahead) eng->delay_fill++;
    }

    eng->lim_gain[0] = gain;
    for (int c = 1; c < ch; ++c)
        eng->lim_gain[c] = gain;
}

static sample_t cubic_tp(sample_t ym1, sample_t y0, sample_t y1, sample_t y2, sample_t t) {
    const sample_t t2 = t * t;
    const sample_t t3 = t2 * t;
    return sample_t(0.5) * (
        (sample_t(2) * y0) +
        (-ym1 + y1) * t +
        (sample_t(2) * ym1 - sample_t(5) * y0 + sample_t(4) * y1 - y2) * t2 +
        (-ym1 + sample_t(3) * y0 - sample_t(3) * y1 + y2) * t3);
}

static void meter_hold(float& held_db, float instant_db, float decay);

/*
 * Four-phase cubic inter-sample peak estimate for the final output block.
 * This estimator is independent of the creative limiter and is also used
 * when that limiter is disabled.
 */
static sample_t estimate_block_true_peak_4x(DspEngine* eng, int frames) {
    sample_t peak = sample_t(0);
    const int ch = eng->channels;
    for (int c = 0; c < ch; ++c) {
        for (int i = 0; i < frames; ++i) {
            sample_t y0 = eng->temp[c][i];
            if (!sample_finite(y0)) {
                y0 = sample_t(0);
                eng->temp[c][i] = y0;
            }
            const sample_t ym1 = i > 0 ? eng->temp[c][i - 1] : y0;
            const sample_t y1 = i + 1 < frames ? eng->temp[c][i + 1] : y0;
            const sample_t y2 = i + 2 < frames ? eng->temp[c][i + 2] : y1;
            for (int phase = 0; phase < 4; ++phase) {
                const sample_t t = static_cast<sample_t>(phase) * sample_t(0.25);
                const sample_t value = cubic_tp(ym1, y0, y1, y2, t);
                const sample_t magnitude = value >= 0 ? value : -value;
                if (sample_finite(magnitude) && magnitude > peak)
                    peak = magnitude;
            }
        }
    }
    return peak;
}

static void apply_independent_safety_guard(DspEngine* eng, int frames) {
    if (frames <= 0) return;
    constexpr float kSafetyReleaseMs = 50.f;
    constexpr float kSafetyCeilingLinear = 0.891250938f;

    const sample_t peak = estimate_block_true_peak_4x(eng, frames);
    const float peak_db = dsp::linear_to_db_f(static_cast<float>(
        peak > sample_t(1e-12) ? peak : sample_t(1e-12)));
    float held_true_peak_db =
        eng->safety_true_peak_db.load(std::memory_order_relaxed);
    meter_hold(held_true_peak_db, peak_db, 0.02f);
    eng->safety_true_peak_db.store(held_true_peak_db,
                                   std::memory_order_relaxed);

    sample_t target_gain = sample_t(1);
    if (peak > static_cast<sample_t>(kSafetyCeilingLinear))
        target_gain = static_cast<sample_t>(kSafetyCeilingLinear) / peak;

    // The within-block estimator cannot see the next block's first samples.
    // Use the previous block's final two output samples plus this block's first
    // two samples to constrain the boundary interpolation. Binary-search the
    // largest uniform gain for this block that keeps the crossing interval
    // below the independent safety ceiling.
    if (eng->safety_tp_history_valid && frames > 0) {
        const sample_t ceiling = static_cast<sample_t>(kSafetyCeilingLinear);
        for (int c = 0; c < eng->channels; ++c) {
            const sample_t ym1 = eng->safety_tp_history[c][0];
            const sample_t y0 = eng->safety_tp_history[c][1];
            const sample_t raw_y1 = eng->temp[c][0];
            const sample_t raw_y2 = frames > 1 ? eng->temp[c][1] : raw_y1;
            auto boundary_peak = [&](sample_t gain) {
                const sample_t y1 = raw_y1 * gain;
                const sample_t y2 = raw_y2 * gain;
                sample_t boundary = sample_t(0);
                for (int phase = 1; phase <= 4; ++phase) {
                    const sample_t t = static_cast<sample_t>(phase) * sample_t(0.25);
                    const sample_t value = cubic_tp(ym1, y0, y1, y2, t);
                    const sample_t magnitude = value >= 0 ? value : -value;
                    if (sample_finite(magnitude) && magnitude > boundary)
                        boundary = magnitude;
                }
                return boundary;
            };
            if (boundary_peak(target_gain) > ceiling) {
                if (boundary_peak(sample_t(0)) > ceiling) {
                    target_gain = sample_t(0);
                } else {
                    sample_t low = sample_t(0);
                    sample_t high = target_gain;
                    for (int iteration = 0; iteration < 20; ++iteration) {
                        const sample_t mid = (low + high) * sample_t(0.5);
                        if (boundary_peak(mid) <= ceiling) low = mid;
                        else high = mid;
                    }
                    target_gain = std::min(target_gain, low);
                }
            }
        }
    }

    // Immediate attack, smooth release. A block already over ceiling is
    // attenuated before output; a quieter block cannot release above unity.
    if (target_gain < eng->safety_gain) {
        eng->safety_gain = target_gain;
    } else {
        const float release_coeff = 1.f - std::exp(
            -static_cast<float>(frames) /
            (std::max(1.f, kSafetyReleaseMs * 0.001f * eng->sample_rate)));
        eng->safety_gain += static_cast<sample_t>(release_coeff) *
            (target_gain - eng->safety_gain);
    }
    if (eng->safety_gain < sample_t(0)) eng->safety_gain = sample_t(0);
    if (eng->safety_gain > sample_t(1)) eng->safety_gain = sample_t(1);

    for (int c = 0; c < eng->channels; ++c) {
        for (int i = 0; i < frames; ++i)
            eng->temp[c][i] *= eng->safety_gain;
        if (frames >= 2) {
            eng->safety_tp_history[c][0] = eng->temp[c][frames - 2];
            eng->safety_tp_history[c][1] = eng->temp[c][frames - 1];
        } else if (frames == 1) {
            eng->safety_tp_history[c][0] = eng->safety_tp_history[c][1];
            eng->safety_tp_history[c][1] = eng->temp[c][0];
        }
    }
    eng->safety_tp_history_valid = true;

    eng->safety_reduction_db.store(eng->safety_gain > sample_t(1e-12)
        ? -20.f * std::log10(static_cast<float>(eng->safety_gain)) : 120.f,
        std::memory_order_relaxed);
}

static void limiter_truepeak(DspEngine* eng, int frames) {
    const int ch = eng->channels;
    int L = eng->lim_L;
    if (L < 1) L = 1;
    const sample_t C   = eng->lim_ceiling;
    const sample_t atk = eng->lim_attack;
    const sample_t rel = eng->lim_release;
    const int det_cap  = L + 1;

    sample_t gain = eng->lim_gain[0];

    for (int i = 0; i < frames; ++i) {
        sample_t peak = sample_t(0);
        for (int c = 0; c < ch; ++c) {
            sample_t ym1, y0, y1, y2;
            if (i >= 1) ym1 = eng->temp[c][i - 1];
            else        ym1 = eng->tp_hist[c][2];
            y0 = eng->temp[c][i];
            if (i + 1 < frames) y1 = eng->temp[c][i + 1];
            else                y1 = y0;
            if (i + 2 < frames) y2 = eng->temp[c][i + 2];
            else                y2 = y1;

            for (int s = 0; s < 4; ++s) {
                sample_t t = static_cast<sample_t>(s) * sample_t(0.25);
                sample_t os = cubic_tp(ym1, y0, y1, y2, t);
                sample_t a = os >= 0 ? os : -os;
                if (a > peak) peak = a;
            }
            sample_t ax = y0 >= 0 ? y0 : -y0;
            if (ax > peak) peak = ax;
        }

        if (!sample_finite(peak)) peak = sample_t(0);
        sample_t E = det_push_max(eng, peak, det_cap);

        sample_t g_tgt = limiter_gain_target(E, eng->lim_thresh, C, eng->limiter_knee_db);
        if (g_tgt < gain) gain += atk * (g_tgt - gain);
        else              gain += rel * (g_tgt - gain);
        limiter_update_gr_meter(eng, gain);

        const int wr = eng->delay_wr;
        for (int c = 0; c < ch; ++c) {
            sample_t delayed = sample_t(0);
            if (eng->delay_fill >= L) {
                int rd = wr - L;
                if (rd < 0) rd += kMaxLookahead;
                delayed = eng->delay_buf[c][rd];
            }
            eng->delay_buf[c][wr] = eng->temp[c][i];
            sample_t y = delayed * gain;
            if (y > C) y = C;
            if (y < -C) y = -C;
            eng->temp[c][i] = y;
        }
        eng->delay_wr = (wr + 1) % kMaxLookahead;
        if (eng->delay_fill < kMaxLookahead) eng->delay_fill++;
    }

    for (int c = 0; c < ch; ++c) {
        for (int k = 0; k < 3; ++k) {
            int back = 3 - k;
            if (eng->delay_fill >= back) {
                int rd = eng->delay_wr - back;
                if (rd < 0) rd += kMaxLookahead;
                eng->tp_hist[c][k + 1] = eng->delay_buf[c][rd];
            }
        }
        eng->tp_hist[c][0] = eng->tp_hist[c][1];
    }

    eng->lim_gain[0] = gain;
    for (int c = 1; c < ch; ++c)
        eng->lim_gain[c] = gain;
}

static void apply_mailbox(DspEngine* eng) {
    const uint32_t seq = eng->ctrl_seq.load(std::memory_order_acquire);
    if (seq == eng->applied_seq) return;
    eng->applied_seq = seq;
    const int flags = eng->mb_flags.exchange(0, std::memory_order_acq_rel);
    if (flags & 1) eng->dvc.set_gain_db(eng->mb_dvc_db.load(std::memory_order_relaxed));
    if (flags & 2) eng->preamp_linear = eng->mb_preamp_lin.load(std::memory_order_relaxed);
    if (flags & 4) {
        eng->speaker_enabled = eng->mb_speaker.load(std::memory_order_relaxed) != 0;
        eng->speaker.configure(eng->sample_rate, eng->speaker_enabled, eng->virtual_bass);
    }
    if (flags & 8) {
        eng->virtual_bass = eng->mb_vb.load(std::memory_order_relaxed);
        eng->speaker.configure(eng->sample_rate, eng->speaker_enabled, eng->virtual_bass);
    }
    if (flags & 16) {
        eng->crossover_hz = eng->mb_xover.load(std::memory_order_relaxed);
        eng->twoband.configure(eng->sample_rate, eng->crossover_hz,
            eng->limiter_ceiling_db, eng->limiter_ceiling_low_db,
            eng->limiter_attack_ms, eng->limiter_release_ms);
    }
    if (flags & 32) {
        eng->limiter_ceiling_db = eng->mb_ceil_hi.load(std::memory_order_relaxed);
        eng->limiter_ceiling_low_db = eng->mb_ceil_lo.load(std::memory_order_relaxed);
        eng->update_limiter_coeffs();
        eng->twoband.configure(eng->sample_rate, eng->crossover_hz,
            eng->limiter_ceiling_db, eng->limiter_ceiling_low_db,
            eng->limiter_attack_ms, eng->limiter_release_ms);
    }
    if (flags & 64)
        eng->processing_enabled = eng->mb_processing.load(std::memory_order_relaxed) != 0;
    if (flags & 128)
        eng->auto_bass_enabled = eng->mb_auto_bass_en.load(std::memory_order_relaxed) != 0;
    if (flags & 256)
        eng->auto_bass_target_db = eng->mb_auto_bass_target.load(std::memory_order_relaxed);
    if (flags & 512)
        eng->auto_bass_margin_db = eng->mb_auto_bass_margin.load(std::memory_order_relaxed);
    if (flags & 1024) {
        eng->auto_bass_freq_hz = eng->mb_auto_bass_freq.load(std::memory_order_relaxed);
        eng->rebuild_auto_bass();
    }
    if (flags & 2048)
        eng->auto_gain_enabled = eng->mb_auto_gain_en.load(std::memory_order_relaxed) != 0;
    if (flags & 4096)
        eng->auto_gain_target_rms_db = eng->mb_auto_gain_target.load(std::memory_order_relaxed);
    if (flags & 8192)
        eng->auto_gain_bias_db = eng->mb_auto_gain_bias.load(std::memory_order_relaxed);
    if (flags & 16384)
        eng->auto_gain_max_boost_db = eng->mb_auto_gain_max_boost.load(std::memory_order_relaxed);
    if (flags & 32768)
        eng->auto_gain_max_cut_db = eng->mb_auto_gain_max_cut.load(std::memory_order_relaxed);
    if (flags & 65536) {
        eng->auto_gain_window_ms = eng->mb_auto_gain_window_ms.load(std::memory_order_relaxed);
    }
    if (flags & 131072)
        eng->hint_bass_energy_db = eng->mb_hint_bass_energy_db.load(std::memory_order_relaxed);
    if (flags & 262144) {
        const float crest = eng->mb_hint_crest_db.load(std::memory_order_relaxed);
        if (crest > 0.f) dsp_limiter_set_crest_hint(eng, crest);
    }
    if (flags & 524288)
        eng->hint_max_safe_bass_db = eng->mb_hint_max_safe_bass_db.load(std::memory_order_relaxed);
    if (flags & 1048576)
        eng->hint_has_max_safe = eng->mb_hint_has_max_safe.load(std::memory_order_relaxed) != 0;
    if (flags & 2097152)
        eng->track_peak_reduction_hint_db = eng->mb_track_peak_reduction_db.load(std::memory_order_relaxed);
    if (flags & 4194304)
        eng->track_peak_hint_confidence = eng->mb_track_peak_confidence.load(std::memory_order_relaxed);
}

static void meter_hold(float& held_db, float instant_db, float decay) {
    if (instant_db > held_db)
        held_db = instant_db;
    else {
        held_db = held_db + decay * (-120.f - held_db);
        if (held_db < -120.f) held_db = -120.f;
    }
}

static void process_block(DspEngine* eng, sample_t* interleaved, int frames) {
    apply_mailbox(eng);
    const int ch = eng->channels;
    dsp::AdaptiveDecisionSnapshot decision{};
    decision.block_index = ++eng->adaptive_block_index;
    uint32_t bass_reasons = 0, preamp_reasons = 0;
    uint32_t gain_reasons = 0, vb_reasons = 0;
    bool silence_recovery_active = false;
    float bass_target_db = eng->auto_bass_applied_db;
    float preamp_target_db = eng->auto_preamp_applied_db;
    float gain_target_db = eng->auto_gain_applied_db;
    float vb_target = eng->auto_vb_applied;

    if (!eng->processing_enabled) {
        /* Pass-through (still sanitize non-finite). */
        for (int i = 0; i < frames; ++i) {
            for (int c = 0; c < ch; ++c) {
                sample_t x = interleaved[i * ch + c];
                interleaved[i * ch + c] = sample_finite(x) ? x : sample_t(0);
            }
        }
        decision.bass_applied_db = eng->auto_bass_applied_db;
        decision.preamp_applied_db = eng->auto_preamp_applied_db;
        decision.gain_applied_db = eng->auto_gain_applied_db;
        decision.virtual_bass_applied = eng->auto_vb_applied;
        eng->meter_auto_gain_pre_dvc_peak_db.store(eng->meter_in_peak_db, std::memory_order_relaxed);
        eng->meter_auto_gain_target_rms_db.store(
            eng->auto_gain_target_rms_db + eng->auto_gain_bias_db, std::memory_order_relaxed);
        eng->meter_auto_gain_rms_error_db.store(0.f, std::memory_order_relaxed);
        eng->meter_auto_gain_constrained_target_db.store(eng->auto_gain_applied_db, std::memory_order_relaxed);
        eng->meter_auto_gain_peak_cap_db.store(0.f, std::memory_order_relaxed);
        eng->meter_auto_gain_applied_db.store(eng->auto_gain_applied_db, std::memory_order_relaxed);
        eng->meter_auto_gain_peak_limited.store(0, std::memory_order_relaxed);
        eng->meter_auto_gain_silence_gate.store(0, std::memory_order_relaxed);
        eng->adaptive_telemetry.publish(decision);
        return;
    }

    sample_t block_in_peak = sample_t(0);
    sample_t block_in_tp = sample_t(0);
    /* Bass LP coeff ~120 Hz */
    const double bass_a = (eng->sample_rate > 0.f)
        ? std::exp(-2.0 * 3.14159265358979323846 * 120.0 / eng->sample_rate)
        : 0.0;
    sample_t block_bass_peak = sample_t(0);

    for (int i = 0; i < frames; ++i) {
        sample_t mono = sample_t(0);
        for (int c = 0; c < ch; ++c) {
            sample_t x = interleaved[i * ch + c];
            if (!sample_finite(x)) x = sample_t(0);
            eng->temp[c][i] = x;
            sample_t ax = x >= 0 ? x : -x;
            if (ax > block_in_peak) block_in_peak = ax;
            if (i + 1 < frames) {
                sample_t n = interleaved[(i + 1) * ch + c];
                if (!sample_finite(n)) n = sample_t(0);
                sample_t tp = true_peak_pair(x, n);
                if (tp > block_in_tp) block_in_tp = tp;
            } else if (ax > block_in_tp) {
                block_in_tp = ax;
            }
            mono = mono + x;
        }
        mono = mono * sample_t(1.0 / std::max(1, ch));
        eng->bass_lp_z = (1.0 - bass_a) * static_cast<double>(mono) + bass_a * eng->bass_lp_z;
        sample_t bp = static_cast<sample_t>(eng->bass_lp_z >= 0 ? eng->bass_lp_z : -eng->bass_lp_z);
        if (bp > block_bass_peak) block_bass_peak = bp;
    }

    {
        const float decay = 0.02f; /* slow release toward -120 */
        meter_hold(eng->meter_in_peak_db, dsp::linear_to_db_f(static_cast<float>(block_in_peak)), decay);
        meter_hold(eng->meter_in_tp_db, dsp::linear_to_db_f(static_cast<float>(block_in_tp)), decay);
        meter_hold(eng->meter_bass_peak_db, dsp::linear_to_db_f(static_cast<float>(block_bass_peak)), decay);
    }

#ifdef DSP_USE_DOUBLE
    if (eng->eq_enabled) {
        for (int c = 0; c < ch; ++c) eng->eq_ptrs[c] = eng->temp[c];
        eng->eq.process(eng->eq_ptrs, frames);
    }
#else
    if (eng->eq_enabled) {
        static thread_local double dbuf[kMaxChannels][kMaxBlock];
        double* ptrs[kMaxChannels];
        for (int c = 0; c < ch; ++c) {
            for (int i = 0; i < frames; ++i)
                dbuf[c][i] = static_cast<double>(eng->temp[c][i]);
            ptrs[c] = dbuf[c];
        }
        eng->eq.process(ptrs, frames);
        for (int c = 0; c < ch; ++c)
            for (int i = 0; i < frames; ++i)
                eng->temp[c][i] = static_cast<sample_t>(dbuf[c][i]);
    }
#endif

    /*
     * Control RMS is measured after user EQ but before adaptive bass,
     * virtual bass and auto-preamp. This prevents those enhancements from
     * making auto-gain counteract its own peers.
     */
    double control_bass_ms = 0.0;
    {
        double block_ms = 0.0;
        const int n = frames * ch;
        for (int c = 0; c < ch; ++c) {
            double& bass_lp = eng->rms_control_bass_lp_z[c];
            for (int i = 0; i < frames; ++i) {
                const double x = static_cast<double>(eng->temp[c][i]);
                bass_lp = (1.0 - bass_a) * x + bass_a * bass_lp;
                const double low = bass_lp;
                control_bass_ms += low * low;
                // Preserve most mid/high energy while de-emphasizing sub/bass
                // so a bass-heavy passage does not dominate global loudness gain.
                const double weighted = (x - low) + 0.35 * low;
                block_ms += weighted * weighted;
            }
        }
        block_ms /= std::max(1, n);
        control_bass_ms /= std::max(1, n);
        const double win_sec = std::max(0.05, eng->auto_gain_window_ms * 0.001);
        const double coeff = 1.0 - std::exp(
            -static_cast<double>(frames) / (win_sec * eng->sample_rate));
        eng->rms_control_env_ms += coeff * (block_ms - eng->rms_control_env_ms);
        const double control_rms = std::sqrt(std::max(1e-30, eng->rms_control_env_ms));
        eng->meter_control_rms_db = dsp::linear_to_db_f(static_cast<float>(control_rms));
    }

    /*
     * AACE: estimate headroom from this block's post-user-EQ source peak,
     * not the previous block's post-limiter meter. A transient-aware envelope
     * prevents one peak or the limiter's own GR from collapsing every boost.
     */
    float source_peak = 0.f;
    double source_ms = 0.0;
    for (int c = 0; c < ch; ++c) {
        for (int i = 0; i < frames; ++i) {
            const float x = static_cast<float>(eng->temp[c][i]);
            const float ax = x >= 0.f ? x : -x;
            if (ax > source_peak) source_peak = ax;
            source_ms += static_cast<double>(x) * static_cast<double>(x);
        }
    }
    source_ms /= std::max(1, frames * ch);
    const float source_peak_db = dsp::linear_to_db_f(source_peak);
    const float source_rms_db = dsp::linear_to_db_f(
        static_cast<float>(std::sqrt(std::max(1.0e-30, source_ms))));
    decision.source_peak_db = source_peak_db;
    decision.source_rms_db = source_rms_db;
    const dsp::AdaptiveTrackState track_state =
        eng->adaptive_controller.update_track_state(
            source_ms, control_bass_ms, eng->sample_rate, frames);
    decision.track_short_rms_db = track_state.short_rms_db;
    decision.track_long_rms_db = track_state.long_rms_db;
    decision.track_bass_rms_db = track_state.bass_rms_db;
    decision.track_loudness_trend_db = track_state.loudness_trend_db;
    decision.track_bass_prominence_db = track_state.bass_prominence_db;
    decision.section_transition = track_state.section_transition;
    decision.section_transition_confidence = track_state.section_transition_confidence;
    decision.anticipatory_gain_hint_db = track_state.anticipatory_gain_hint_db;
    decision.control_rms_db = eng->meter_control_rms_db;
    const float gain_cut_confidence =
        eng->adaptive_controller.update_gain_cut_confidence(
            eng->meter_control_rms_db, eng->auto_gain_target_rms_db +
                eng->auto_gain_bias_db, track_state.section_transition_confidence,
            eng->sample_rate, frames);
    const float gain_cut_limit_db =
        eng->auto_gain_max_cut_db * gain_cut_confidence;
    decision.gain_cut_confidence = gain_cut_confidence;
    decision.gain_cut_limit_db = gain_cut_limit_db;
    const dsp::AdaptiveHeadroomBudget adaptive_budget =
        eng->adaptive_controller.allocate_headroom(
            source_peak_db, source_rms_db, eng->limiter_ceiling_db, eng->auto_bass_margin_db,
            eng->budget_bass, eng->budget_preamp, eng->budget_gain,
            eng->budget_adaptive_eq, eng->auto_bass_target_db,
            eng->auto_preamp_target_db, eng->auto_gain_max_boost_db, 12.f,
            eng->track_peak_reduction_hint_db, eng->track_peak_hint_confidence,
            eng->sample_rate, frames);
    const float bass_share = adaptive_budget.bass_db;
    const float preamp_share = adaptive_budget.preamp_db;
    const float gain_share = adaptive_budget.gain_boost_db;
    const float adaptive_eq_share = adaptive_budget.adaptive_eq_db;
    decision.budget_peak_db = adaptive_budget.budget_peak_db;
    decision.available_headroom_db = adaptive_budget.available_db;
    decision.bass_budget_db = bass_share;
    decision.preamp_budget_db = preamp_share;
    decision.gain_budget_db = gain_share;
    decision.adaptive_eq_budget_db = adaptive_eq_share;
    decision.track_peak_hint_reduction_db = adaptive_budget.track_peak_hint_reserve_db;
    decision.track_peak_hint_confidence = eng->track_peak_hint_confidence;

    /* Auto-bass servo (budget-capped). */
    if (eng->auto_bass_enabled) {
        float desired = eng->auto_bass_target_db;
        bass_reasons |= dsp::kDecisionActive;
        if (eng->hint_has_max_safe && desired > eng->hint_max_safe_bass_db) {
            desired = eng->hint_max_safe_bass_db;
            bass_reasons |= dsp::kDecisionSafetyHint;
        }
        if (desired > bass_share) { desired = bass_share; bass_reasons |= dsp::kDecisionBudgetLimited; }
        if (desired < -12.f) { desired = -12.f; bass_reasons |= dsp::kDecisionTargetLimited; }
        if (desired > 24.f) { desired = 24.f; bass_reasons |= dsp::kDecisionTargetLimited; }
        bass_target_db = desired;
        eng->auto_bass_applied_db = eng->adaptive_controller.smooth_parameter(
            eng->auto_bass_applied_db, desired, eng->sample_rate, frames,
            0.35f, 0.18f);
        if (std::fabs(eng->auto_bass_applied_db - eng->auto_bass_last_gain) > 0.05f) {
            eng->rebuild_auto_bass();
            eng->auto_bass_last_gain = eng->auto_bass_applied_db;
        }
        if (std::fabs(eng->auto_bass_applied_db) > 0.01f) {
            for (int c = 0; c < ch; ++c) {
                for (int i = 0; i < frames; ++i) {
                    double y = dsp::process_biquad(
                        eng->auto_bass_c, eng->auto_bass_st[c],
                        static_cast<double>(eng->temp[c][i]));
                    eng->temp[c][i] = static_cast<sample_t>(y);
                }
            }
        }
    } else if (std::fabs(eng->auto_bass_applied_db) > 0.01f) {
        bass_reasons |= dsp::kDecisionDisabledFade;
        bass_target_db = 0.f;
        eng->auto_bass_applied_db = eng->adaptive_controller.smooth_parameter(
            eng->auto_bass_applied_db, 0.f, eng->sample_rate, frames,
            0.35f, 0.18f);
        if (std::fabs(eng->auto_bass_applied_db) < 0.01f) {
            eng->auto_bass_applied_db = 0.f;
            for (int c = 0; c < ch; ++c) eng->auto_bass_st[c] = dsp::BiquadState{};
        }
    }

    /* Content-aware virtual bass: reduce when track already has strong sub. */
    if (eng->auto_vb_enabled && eng->speaker_enabled) {
        // Use rolling bass energy rather than a peak-hold meter so one kick
        // cannot suppress virtual bass for the following passage.
        float content = track_state.bass_rms_db;
        if (eng->hint_bass_energy_db > content) content = eng->hint_bass_energy_db;
        /* Map content peak: quiet bass (-40) → full target; loud (-6) → ~0 */
        float t = (content + 40.f) / 34.f; /* -40..-6 → 0..1 */
        if (t < 0.f) t = 0.f;
        if (t > 1.f) t = 1.f;
        float desired_vb = eng->auto_vb_target * (1.f - 0.85f * t);
        vb_reasons |= dsp::kDecisionActive | dsp::kDecisionContentAware;
        if (desired_vb < 0.f) desired_vb = 0.f;
        if (desired_vb > 1.f) desired_vb = 1.f;
        vb_target = desired_vb;
        eng->auto_vb_applied = eng->adaptive_controller.smooth_parameter(
            eng->auto_vb_applied, desired_vb, eng->sample_rate, frames,
            0.45f, 0.25f);
        eng->virtual_bass = eng->auto_vb_applied;
        eng->speaker.configure(eng->sample_rate, eng->speaker_enabled, eng->virtual_bass);
    }

    if (eng->speaker_enabled) {
        sample_t* ptrs[kMaxChannels];
        for (int c = 0; c < ch; ++c) ptrs[c] = eng->temp[c];
        eng->speaker.process_planar(ptrs, frames, ch);
    }

    /* Auto-preamp (budget-capped) or manual preamp. */
    if (eng->auto_preamp_enabled) {
        float desired = eng->auto_preamp_target_db;
        preamp_reasons |= dsp::kDecisionActive;
        if (desired > preamp_share) { desired = preamp_share; preamp_reasons |= dsp::kDecisionBudgetLimited; }
        if (desired < -12.f) { desired = -12.f; preamp_reasons |= dsp::kDecisionTargetLimited; }
        if (desired > 12.f) { desired = 12.f; preamp_reasons |= dsp::kDecisionTargetLimited; }
        preamp_target_db = desired;
        eng->auto_preamp_applied_db = eng->adaptive_controller.smooth_parameter(
            eng->auto_preamp_applied_db, desired, eng->sample_rate, frames,
            0.35f, 0.18f);
        eng->preamp_linear = static_cast<float>(
            std::pow(10.0, eng->auto_preamp_applied_db * 0.05));
    } else if (std::fabs(eng->auto_preamp_applied_db) > 0.01f) {
        preamp_reasons |= dsp::kDecisionDisabledFade;
        preamp_target_db = 0.f;
        /* Fade out sticky auto-preamp when disabled (manual preamp can re-apply). */
        eng->auto_preamp_applied_db = eng->adaptive_controller.smooth_parameter(
            eng->auto_preamp_applied_db, 0.f, eng->sample_rate, frames,
            0.35f, 0.18f);
        if (std::fabs(eng->auto_preamp_applied_db) < 0.01f)
            eng->auto_preamp_applied_db = 0.f;
        eng->preamp_linear = static_cast<float>(
            std::pow(10.0, eng->auto_preamp_applied_db * 0.05));
    }
    if (eng->preamp_linear != 1.f && eng->preamp_linear > 0.f) {
        const sample_t g = static_cast<sample_t>(eng->preamp_linear);
        for (int c = 0; c < ch; ++c)
            for (int i = 0; i < frames; ++i)
                eng->temp[c][i] *= g;
    }

    /*
     * Apply the independent adaptive EQ after control-RMS/auto-gain decisions.
     * This prevents auto-gain from chasing the adaptive EQ's own tonal changes.
     * The post-EQ peak meter and limiter still observe the resulting signal.
     */
#ifdef DSP_USE_DOUBLE
    if (eng->adaptive_eq.needs_processing()) {
        for (int c = 0; c < ch; ++c) eng->eq_ptrs[c] = eng->temp[c];
        eng->adaptive_eq.process(eng->eq_ptrs, frames);
    }
#else
    if (eng->adaptive_eq.needs_processing()) {
        static thread_local double adaptive_dbuf[kMaxChannels][kMaxBlock];
        double* adaptive_ptrs[kMaxChannels];
        for (int c = 0; c < ch; ++c) {
            for (int i = 0; i < frames; ++i)
                adaptive_dbuf[c][i] = static_cast<double>(eng->temp[c][i]);
            adaptive_ptrs[c] = adaptive_dbuf[c];
        }
        eng->adaptive_eq.process(adaptive_ptrs, frames);
        for (int c = 0; c < ch; ++c)
            for (int i = 0; i < frames; ++i)
                eng->temp[c][i] = static_cast<sample_t>(adaptive_dbuf[c][i]);
    }
#endif

    /* Output-side RMS telemetry, after adaptive bass, preamp and adaptive EQ. */
    {
        double block_ms = 0.0;
        const int n = frames * ch;
        for (int c = 0; c < ch; ++c)
            for (int i = 0; i < frames; ++i) {
                const double x = static_cast<double>(eng->temp[c][i]);
                block_ms += x * x;
            }
        block_ms /= std::max(1, n);
        const double win_sec = std::max(0.05, eng->auto_gain_window_ms * 0.001);
        const double coeff = 1.0 - std::exp(
            -static_cast<double>(frames) / (win_sec * eng->sample_rate));
        eng->rms_env_ms += coeff * (block_ms - eng->rms_env_ms);
        const double rms = std::sqrt(std::max(1e-30, eng->rms_env_ms));
        eng->meter_short_term_rms_db = dsp::linear_to_db_f(static_cast<float>(rms));
    }

    /* Use the unprocessed source level so DVC cannot hide a silent input. */
    const bool source_silent = eng->silence_hygiene &&
        source_rms_db < eng->silence_thresh_db;
    if (eng->silence_hygiene) {
        const float block_ms_f = (eng->sample_rate > 0.f)
            ? (1000.f * static_cast<float>(frames) / eng->sample_rate) : 10.f;
        if (source_silent) {
            eng->silence_hold_acc_ms += block_ms_f;
            eng->silence_resume_acc_ms = 0.f;
            if (eng->silence_hold_acc_ms >= eng->silence_hold_ms) {
                eng->silence_recovery_latched = true;
                silence_recovery_active = true;
                bass_target_db = 0.f;
                preamp_target_db = 0.f;
                if (std::fabs(eng->auto_bass_applied_db) > 0.001f) bass_reasons |= dsp::kDecisionSilenceRecovery;
                if (std::fabs(eng->auto_preamp_applied_db) > 0.001f) preamp_reasons |= dsp::kDecisionSilenceRecovery;
                if (std::fabs(eng->auto_gain_applied_db) > 0.001f) gain_reasons |= dsp::kDecisionSilenceRecovery;
                eng->auto_bass_applied_db *= 0.9f;
                eng->auto_preamp_applied_db *= 0.9f;
                eng->auto_gain_applied_db *= 0.9f;
                eng->lim_gr_peak_db *= 0.85f;
            }
        } else {
            eng->silence_hold_acc_ms = 0.f;
            if (eng->silence_recovery_latched) {
                // Require a full second of stable source before resuming AGC.
                eng->silence_resume_acc_ms += block_ms_f;
                const float resume_stable_ms = std::max(1000.f, eng->silence_hold_ms);
                if (eng->silence_resume_acc_ms < resume_stable_ms) {
                    silence_recovery_active = true;
                } else {
                    eng->silence_recovery_latched = false;
                    eng->silence_resume_acc_ms = 0.f;
                }
            }
        }
    } else {
        eng->silence_recovery_latched = false;
        eng->silence_resume_acc_ms = 0.f;
    }

    /* Current-block peak guard is independent of the creative limiter. */
    const float peak_gain_cap_db = eng->limiter_ceiling_db - source_peak_db -
        eng->auto_bass_applied_db - eng->auto_preamp_applied_db - 1.0f;
    bool peak_guard_limited = false;
    if (eng->auto_gain_enabled) {
        float err = (silence_recovery_active || source_silent) ? 0.f :
            (eng->auto_gain_target_rms_db + eng->auto_gain_bias_db)
                - eng->meter_control_rms_db;
        gain_reasons |= dsp::kDecisionActive;
        if (silence_recovery_active || source_silent)
            gain_reasons |= dsp::kDecisionSilenceRecovery;
        if (err > eng->auto_gain_max_boost_db) { err = eng->auto_gain_max_boost_db; gain_reasons |= dsp::kDecisionTargetLimited; }
        if (err < -gain_cut_limit_db) {
            err = -gain_cut_limit_db;
            gain_reasons |= dsp::kDecisionTargetLimited;
            if (gain_cut_confidence < 0.999f)
                gain_reasons |= dsp::kDecisionContentAware;
        }
        if (err > gain_share) { err = gain_share; gain_reasons |= dsp::kDecisionBudgetLimited; }
        if (err > 24.f) err = 24.f;
        if (err < -24.f) { err = -24.f; gain_reasons |= dsp::kDecisionTargetLimited; }
        if (err > peak_gain_cap_db) {
            err = peak_gain_cap_db;
            peak_guard_limited = true;
            gain_reasons |= dsp::kDecisionTargetLimited;
        }
        gain_target_db = err;
        if (source_silent) {
            eng->auto_gain_applied_db *= 0.85f;
        } else {
            eng->auto_gain_applied_db = eng->adaptive_controller.smooth_gain(
                eng->auto_gain_applied_db, err, eng->sample_rate, frames);
        }
        if (eng->auto_gain_applied_db > peak_gain_cap_db) {
            eng->auto_gain_applied_db = peak_gain_cap_db;
            peak_guard_limited = true;
        }
        eng->dvc.set_enabled(true);
        eng->dvc.set_gain_db(eng->auto_gain_applied_db);
    }

    if (eng->dvc.enabled()) {
        sample_t* ptrs[kMaxChannels];
        for (int c = 0; c < ch; ++c)
            ptrs[c] = eng->temp[c];
        eng->dvc.process_planar(ptrs, frames, ch);
    }

    /* Post-EQ / post-gain peak for headroom (before limiter). */
    {
        sample_t post_peak = sample_t(0);
        for (int c = 0; c < ch; ++c) {
            for (int i = 0; i < frames; ++i) {
                sample_t x = eng->temp[c][i];
                sample_t ax = x >= 0 ? x : -x;
                if (ax > post_peak) post_peak = ax;
            }
        }
        meter_hold(eng->meter_post_eq_peak_db,
                   dsp::linear_to_db_f(static_cast<float>(post_peak)), 0.02f);
        eng->meter_headroom_db = eng->limiter_ceiling_db - eng->meter_post_eq_peak_db;
    }

    if (eng->limiter_enabled) {
        if (eng->limiter_mode == DSP_LIMITER_TWOBAND) {
            sample_t* ptrs[kMaxChannels];
            for (int c = 0; c < ch; ++c) ptrs[c] = eng->temp[c];
            float g = eng->twoband.process_planar(ptrs, frames, ch);
            limiter_update_gr_meter(eng, static_cast<sample_t>(g));
        } else if (eng->limiter_mode == DSP_LIMITER_TRUEPEAK)
            limiter_truepeak(eng, frames);
        else if (eng->limiter_mode == DSP_LIMITER_LOOKAHEAD && eng->lim_L > 0)
            limiter_lookahead(eng, frames);
        else
            limiter_fast(eng, frames);
    }

    // This final safety guard remains active with the creative limiter OFF.
    apply_independent_safety_guard(eng, frames);

    decision.bass_reasons = bass_reasons;
    decision.preamp_reasons = preamp_reasons;
    decision.gain_reasons = gain_reasons;
    decision.virtual_bass_reasons = vb_reasons;
    decision.bass_target_db = bass_target_db;
    decision.bass_applied_db = eng->auto_bass_applied_db;
    decision.preamp_target_db = preamp_target_db;
    decision.preamp_applied_db = eng->auto_preamp_applied_db;
    decision.gain_target_db = gain_target_db;
    decision.gain_applied_db = eng->auto_gain_applied_db;
    decision.virtual_bass_target = vb_target;
    decision.virtual_bass_applied = eng->auto_vb_applied;
    decision.output_rms_db = eng->meter_short_term_rms_db;
    decision.limiter_reduction_db = eng->lim_gr_peak_db;
    eng->meter_auto_gain_pre_dvc_peak_db.store(source_peak_db, std::memory_order_relaxed);
    eng->meter_auto_gain_target_rms_db.store(
        eng->auto_gain_target_rms_db + eng->auto_gain_bias_db, std::memory_order_relaxed);
    eng->meter_auto_gain_rms_error_db.store(
        (eng->auto_gain_target_rms_db + eng->auto_gain_bias_db) -
            eng->meter_control_rms_db, std::memory_order_relaxed);
    eng->meter_auto_gain_constrained_target_db.store(gain_target_db, std::memory_order_relaxed);
    eng->meter_auto_gain_peak_cap_db.store(peak_gain_cap_db, std::memory_order_relaxed);
    eng->meter_auto_gain_applied_db.store(eng->auto_gain_applied_db, std::memory_order_relaxed);
    eng->meter_auto_gain_peak_limited.store(peak_guard_limited ? 1 : 0, std::memory_order_relaxed);
    eng->meter_auto_gain_silence_gate.store(
        (silence_recovery_active || source_silent) ? 1 : 0, std::memory_order_relaxed);
    eng->adaptive_telemetry.publish(decision);

    if (eng->dither_enabled && eng->dither_mode != DSP_DITHER_NONE) {
        constexpr float kScale = 32768.f;
        constexpr float kInv = 1.f / 32768.f;
        for (int c = 0; c < ch; ++c) {
            uint32_t s = eng->dither_state[c];
            float err = 0.f;
            for (int i = 0; i < frames; ++i) {
                s ^= s << 13; s ^= s >> 17; s ^= s << 5;
                float r1 = (s & 0xFFFFFF) / float(0x1000000) - 0.5f;
                s ^= s << 13; s ^= s >> 17; s ^= s << 5;
                float r2 = (s & 0xFFFFFF) / float(0x1000000) - 0.5f;
                float noise = r1 + r2;
                float x = static_cast<float>(eng->temp[c][i]);
                if (eng->dither_mode == DSP_DITHER_SHAPED) x += err * kInv;
                float scaled = x * kScale + noise;
                float q = std::floor(scaled + 0.5f);
                if (q > 32767.f) q = 32767.f;
                if (q < -32768.f) q = -32768.f;
                if (eng->dither_mode == DSP_DITHER_SHAPED) err = (scaled - q) * 0.5f;
                eng->temp[c][i] = static_cast<sample_t>(q * kInv);
            }
            eng->dither_state[c] = s;
        }
    }

    for (int i = 0; i < frames; ++i)
        for (int c = 0; c < ch; ++c)
            interleaved[i * ch + c] = eng->temp[c][i];
}

extern "C" {

const char* dsp_version(void) { return "0.6.1"; }

DspEngine* dsp_create(const DspConfig* cfg) {
    if (!cfg || cfg->channels < 1 || cfg->channels > kMaxChannels ||
        cfg->max_block < 16 || cfg->max_block > kMaxBlock)
        return nullptr;
    auto* eng = new (std::nothrow) DspEngine();
    if (!eng) return nullptr;
    eng->sample_rate = cfg->sample_rate > 0 ? cfg->sample_rate : 48000.f;
    eng->channels    = cfg->channels;
    eng->max_block   = cfg->max_block;
    eng->eq_enabled      = cfg->enable_eq != 0;
    eng->dvc.set_enabled(cfg->enable_dvc != 0);
    eng->dvc.set_smoothing(cfg->enable_dvc != 0, 15.f, eng->sample_rate);
    eng->limiter_enabled = cfg->enable_limiter != 0;
    eng->dither_enabled  = cfg->enable_dither != 0;
    eng->dither_mode     = cfg->dither_mode;
    eng->limiter_threshold_db = cfg->limiter_threshold_db;
    eng->limiter_release_ms   = cfg->limiter_release_ms > 0 ? cfg->limiter_release_ms : 50.f;
    eng->limiter_mode         = cfg->limiter_mode;
    if (eng->limiter_mode != DSP_LIMITER_FAST &&
        eng->limiter_mode != DSP_LIMITER_LOOKAHEAD &&
        eng->limiter_mode != DSP_LIMITER_TRUEPEAK &&
        eng->limiter_mode != DSP_LIMITER_TWOBAND)
        eng->limiter_mode = DSP_LIMITER_FAST;
    eng->limiter_ceiling_db   = (cfg->limiter_ceiling_db != 0.f)
        ? cfg->limiter_ceiling_db : -0.1f;
    eng->base_limiter_ceiling_db = eng->limiter_ceiling_db;
    eng->base_limiter_release_ms = eng->limiter_release_ms;
    eng->limiter_knee_db      = cfg->limiter_knee_db >= 0.f ? cfg->limiter_knee_db : 0.f;
    eng->limiter_attack_ms    = cfg->limiter_attack_ms > 0.f ? cfg->limiter_attack_ms : 0.1f;
    eng->limiter_lookahead_ms = cfg->limiter_lookahead_ms >= 0.f ? cfg->limiter_lookahead_ms : 2.0f;
    eng->limiter_ceiling_low_db = (cfg->limiter_ceiling_low_db != 0.f)
        ? cfg->limiter_ceiling_low_db : -0.2f;
    eng->crossover_hz = cfg->crossover_hz > 0.f ? cfg->crossover_hz : 120.f;
    eng->virtual_bass = cfg->virtual_bass > 0.f ? cfg->virtual_bass : 0.55f;
    eng->speaker_enabled = cfg->enable_speaker != 0;
    if (cfg->preamp_db != 0.f)
        eng->preamp_linear = static_cast<float>(std::pow(10.0, cfg->preamp_db * 0.05));
    eng->update_limiter_coeffs();
    eng->speaker.configure(eng->sample_rate, eng->speaker_enabled, eng->virtual_bass);
    eng->twoband.configure(eng->sample_rate, eng->crossover_hz,
        eng->limiter_ceiling_db, eng->limiter_ceiling_low_db,
        eng->limiter_attack_ms, eng->limiter_release_ms);
    eng->eq.init(eng->sample_rate, eng->channels);
    eng->eq.set_enabled(eng->eq_enabled);
    eng->adaptive_eq.init(eng->sample_rate, eng->channels);
    eng->adaptive_eq.set_enabled(false);
    eng->reset_level_meters();
    eng->rebuild_auto_bass();
    return eng;
}

void dsp_destroy(DspEngine* eng) { delete eng; }

DspError dsp_reset(DspEngine* eng) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->eq.reset_state();
    eng->adaptive_eq.reset_state();
    eng->safety_gain = sample_t(1);
    eng->safety_tp_history_valid = false;
    std::memset(eng->safety_tp_history, 0, sizeof(eng->safety_tp_history));
    eng->safety_reduction_db.store(0.f, std::memory_order_relaxed);
    for (int c = 0; c < eng->channels; ++c) {
        eng->lim_env[c]  = sample_t(0);
        eng->lim_gain[c] = sample_t(1);
        eng->auto_bass_st[c] = dsp::BiquadState{};
    }
    eng->src.reset();
    eng->dvc.reset();
    eng->clear_lookahead_state();
    eng->speaker.reset();
    eng->twoband.reset();
    eng->reset_level_meters();
    eng->auto_bass_applied_db = 0.f;
    eng->auto_bass_last_gain = 0.f;
    eng->auto_gain_applied_db = 0.f;
    eng->adaptive_controller.reset();
    eng->rms_control_env_ms = 0.0;
    eng->meter_control_rms_db = -120.f;
    eng->auto_preamp_applied_db = 0.f;
    eng->silence_hold_acc_ms = 0.f;
    eng->silence_recovery_latched = false;
    eng->silence_resume_acc_ms = 0.f;
    eng->rebuild_auto_bass();
    
    return DSP_OK;
}

DspError dsp_set_sample_rate(DspEngine* eng, float rate) {
    if (!eng || rate < 8000.f || rate > 384000.f) return DSP_ERR_INVALID_ARG;
    eng->sample_rate = rate;
    eng->safety_tp_history_valid = false;
    eng->adaptive_eq.configure(rate, eng->channels);
    eng->adaptive_controller.reset();
    eng->rms_control_env_ms = 0.0;
    std::memset(eng->rms_control_bass_lp_z, 0, sizeof(eng->rms_control_bass_lp_z));
    eng->meter_control_rms_db = -120.f;
    eng->update_limiter_coeffs();
    eng->clear_lookahead_state();
    eng->dvc.set_sample_rate(rate);
    eng->rebuild_eq();
    eng->rebuild_auto_bass();
    eng->speaker.configure(rate, eng->speaker_enabled, eng->virtual_bass);
    eng->twoband.configure(rate, eng->crossover_hz,
        eng->limiter_ceiling_db, eng->limiter_ceiling_low_db,
        eng->limiter_attack_ms, eng->limiter_release_ms);
    eng->speaker.reset();
    eng->twoband.reset();
    return DSP_OK;
}

DspError dsp_set_channels(DspEngine* eng, int channels) {
    if (!eng || channels < 1 || channels > kMaxChannels) return DSP_ERR_INVALID_ARG;
    eng->channels = channels;
    eng->safety_tp_history_valid = false;
    eng->adaptive_eq.configure(eng->sample_rate, channels);
    eng->adaptive_controller.reset();
    eng->rms_control_env_ms = 0.0;
    std::memset(eng->rms_control_bass_lp_z, 0, sizeof(eng->rms_control_bass_lp_z));
    eng->meter_control_rms_db = -120.f;
    eng->clear_lookahead_state();
    eng->rebuild_eq();
    return DSP_OK;
}

DspError dsp_process(DspEngine* eng, const float* in, float* out, int frames) {
    if (!eng || !in || !out || frames < 1)
        return DSP_ERR_INVALID_ARG;

    const auto t0 = std::chrono::steady_clock::now();
    const int ch = eng->channels;
    const int maxb = eng->max_block;
    int done = 0;
    while (done < frames) {
        int n = frames - done;
        if (n > maxb) n = maxb;
        const int samples = n * ch;
        const int base = done * ch;
        for (int i = 0; i < samples; ++i)
            eng->work[i] = static_cast<sample_t>(in[base + i]);
        process_block(eng, eng->work, n);
        for (int i = 0; i < samples; ++i)
            out[base + i] = static_cast<float>(eng->work[i]);
        done += n;
    }
    const auto t1 = std::chrono::steady_clock::now();
    const int64_t ns = std::chrono::duration_cast<std::chrono::nanoseconds>(t1 - t0).count();
    eng->stats_calls++;
    eng->stats_total_ns += ns;
    if (ns > eng->stats_max_ns) eng->stats_max_ns = ns;
    eng->stats_last_frames = frames;
    /* Rough realtime budget: frames / sample_rate seconds. */
    if (eng->sample_rate > 0.f) {
        const double budget = (static_cast<double>(frames) / eng->sample_rate) * 1e9;
        if (ns > static_cast<int64_t>(budget)) eng->stats_overruns++;
    }
    return DSP_OK;
}

DspError dsp_process_pcm16(DspEngine* eng, int16_t* interleaved, int frames) {
    if (!eng || !interleaved || frames < 1) return DSP_ERR_INVALID_ARG;
    if (frames > eng->max_block) {
        /* Process in max_block chunks in-place. */
        int done = 0;
        while (done < frames) {
            int n = frames - done;
            if (n > eng->max_block) n = eng->max_block;
            DspError e = dsp_process_pcm16(eng, interleaved + done * eng->channels, n);
            if (e != DSP_OK) return e;
            done += n;
        }
        return DSP_OK;
    }
    const int ch = eng->channels;
    const int samples = frames * ch;
    constexpr float kScale = 1.f / 32768.f;
    for (int i = 0; i < samples; ++i)
        eng->work[i] = static_cast<sample_t>(interleaved[i] * kScale);
    process_block(eng, eng->work, frames);
    /* Quantize back; honor dither path already applied inside process_block when enabled. */
    for (int i = 0; i < samples; ++i) {
        float x = static_cast<float>(eng->work[i]) * 32768.f;
        if (x > 32767.f) x = 32767.f;
        if (x < -32768.f) x = -32768.f;
        interleaved[i] = static_cast<int16_t>(x >= 0.f ? x + 0.5f : x - 0.5f);
    }
    eng->stats_calls++;
    eng->stats_last_frames = frames;
    return DSP_OK;
}

DspError dsp_process_src(DspEngine* eng, const float* in, int in_frames,
                         float* out, int* out_frames, float ratio, DspSrcQuality quality) {
    if (!eng || !in || !out || !out_frames || in_frames < 1 || ratio <= 0.f)
        return DSP_ERR_INVALID_ARG;

    const int ch = eng->channels;
    DspError err = dsp::resample_interleaved(
        eng->src, in, in_frames, out, out_frames, ch, ratio, quality);
    if (err != DSP_OK && err != DSP_ERR_OVERFLOW) return err;

    const int written = *out_frames;
    int done = 0;
    while (done < written) {
        int n = written - done;
        if (n > eng->max_block) n = eng->max_block;
        const int samples = n * ch;
        for (int i = 0; i < samples; ++i)
            eng->work[i] = static_cast<sample_t>(out[done * ch + i]);
        process_block(eng, eng->work, n);
        for (int i = 0; i < samples; ++i)
            out[done * ch + i] = static_cast<float>(eng->work[i]);
        done += n;
    }
    return err;
}

DspError dsp_eq_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->eq_enabled = enable != 0;
    eng->eq.set_enabled(eng->eq_enabled);
    return DSP_OK;
}

DspError dsp_eq_set_bands(DspEngine* eng, const DspEqBand* bands, int count) {
    if (!eng || (!bands && count > 0) || count < 0 || count > kMaxEqBands)
        return DSP_ERR_INVALID_ARG;
    eng->eq_band_count = count;
    if (count > 0)
        std::memcpy(eng->eq_bands, bands, static_cast<size_t>(count) * sizeof(DspEqBand));
    eng->rebuild_eq();
    return DSP_OK;
}

DspError dsp_eq_set_band(DspEngine* eng, int index, const DspEqBand* band) {
    if (!eng || !band || index < 0 || index >= kMaxEqBands) return DSP_ERR_INVALID_ARG;
    if (index >= eng->eq_band_count) eng->eq_band_count = index + 1;
    eng->eq_bands[index] = *band;
    eng->rebuild_eq();
    return DSP_OK;
}

int dsp_eq_band_count(const DspEngine* eng) { return eng ? eng->eq_band_count : 0; }

/*
 * Independent adaptive EQ bank. Exactly 31 gains are accepted, aligned with
 * the engine's standard 20 Hz–20 kHz centers. User EQ parameters are untouched.
 */
DspError dsp_adaptive_eq_set_gains(DspEngine* eng, const float* gains_db, int count) {
    if (!eng || !gains_db || count != DSP_ADAPTIVE_EQ_BAND_COUNT)
        return DSP_ERR_INVALID_ARG;
    // Psychic's planner intentionally exposes 31 standard 20 Hz–20 kHz bands.
    // The internal EQ runtime retains the engine's 32-slot storage; the final
    // unused slot is explicitly neutral rather than rejecting a valid plan.
    double gains[DSP_EQ_MAX_BANDS]{};
    for (int i = 0; i < DSP_ADAPTIVE_EQ_BAND_COUNT; ++i) {
        if (!dsp::AdaptiveEqRuntime::finite_float(gains_db[i]) ||
            gains_db[i] < -12.f || gains_db[i] > 12.f)
            return DSP_ERR_INVALID_ARG;
        gains[i] = static_cast<double>(gains_db[i]);
    }
    if (!eng->adaptive_eq.set_gains(gains, DSP_EQ_MAX_BANDS))
        return DSP_ERR_INVALID_ARG;
    return DSP_OK;
}

DspError dsp_adaptive_eq_set_transition_ms(DspEngine* eng, float milliseconds) {
    if (!eng || !eng->adaptive_eq.set_transition_ms(milliseconds))
        return DSP_ERR_INVALID_ARG;
    return DSP_OK;
}

float dsp_adaptive_eq_get_transition_ms(const DspEngine* eng) {
    return eng ? eng->adaptive_eq.transition_ms()
               : static_cast<float>(dsp::AdaptiveEqRuntime::kTransitionDefaultMs);
}

DspError dsp_adaptive_eq_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->adaptive_eq.set_enabled(enable != 0);
    return DSP_OK;
}

int dsp_adaptive_eq_is_enabled(const DspEngine* eng) {
    return eng && eng->adaptive_eq.is_enabled() ? 1 : 0;
}

DspError dsp_dvc_set_gain_db(DspEngine* eng, float gain_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->mb_dvc_db.store(gain_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(1, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    /* Also apply immediately when not mid-process (UI-only path). */
    eng->dvc.set_gain_db(gain_db);
    return DSP_OK;
}

float dsp_dvc_get_gain_db(const DspEngine* eng) {
    return eng ? eng->dvc.gain_db() : 0.f;
}

DspError dsp_dvc_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->dvc.set_enabled(enable != 0);
    return DSP_OK;
}

DspError dsp_dvc_set_smoothing(DspEngine* eng, int enable, float time_ms) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (enable && time_ms < 0.f) return DSP_ERR_INVALID_ARG;
    eng->dvc.set_smoothing(enable != 0, time_ms, eng->sample_rate);
    return DSP_OK;
}

int dsp_dvc_get_smoothing(const DspEngine* eng) {
    return eng && eng->dvc.smoothing() ? 1 : 0;
}

float dsp_dvc_get_smoothing_ms(const DspEngine* eng) {
    return eng ? eng->dvc.smoothing_ms() : 0.f;
}

DspError dsp_limiter_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->limiter_enabled = enable != 0;
    return DSP_OK;
}

DspError dsp_limiter_set_threshold(DspEngine* eng, float threshold_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->limiter_threshold_db = threshold_db;
    eng->update_limiter_coeffs();
    return DSP_OK;
}

DspError dsp_limiter_set_release(DspEngine* eng, float release_ms) {
    if (!eng || release_ms <= 0.f) return DSP_ERR_INVALID_ARG;
    eng->limiter_release_ms = release_ms;
    eng->base_limiter_release_ms = release_ms;
    eng->update_limiter_coeffs();
    if (eng->limiter_mode == DSP_LIMITER_TWOBAND) {
        eng->twoband.configure(eng->sample_rate, eng->crossover_hz,
            eng->limiter_ceiling_db, eng->limiter_ceiling_low_db,
            eng->limiter_attack_ms, eng->limiter_release_ms);
    }
    return DSP_OK;
}

DspError dsp_limiter_set_mode(DspEngine* eng, DspLimiterMode mode) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (mode != DSP_LIMITER_FAST && mode != DSP_LIMITER_LOOKAHEAD &&
        mode != DSP_LIMITER_TRUEPEAK && mode != DSP_LIMITER_TWOBAND)
        return DSP_ERR_INVALID_ARG;
    eng->limiter_mode = mode;
    eng->update_limiter_coeffs();
    eng->clear_lookahead_state();
    return DSP_OK;
}

DspError dsp_limiter_set_ceiling(DspEngine* eng, float ceiling_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->limiter_ceiling_db = ceiling_db;
    eng->base_limiter_ceiling_db = ceiling_db;
    eng->update_limiter_coeffs();
    return DSP_OK;
}

DspError dsp_limiter_set_knee_db(DspEngine* eng, float knee_db) {
    if (!eng || knee_db < 0.f) return DSP_ERR_INVALID_ARG;
    eng->limiter_knee_db = knee_db;
    return DSP_OK;
}

DspError dsp_limiter_set_lookahead_ms(DspEngine* eng, float lookahead_ms) {
    if (!eng || lookahead_ms < 0.f) return DSP_ERR_INVALID_ARG;
    eng->limiter_lookahead_ms = lookahead_ms;
    eng->update_limiter_coeffs();
    eng->clear_lookahead_state();
    return DSP_OK;
}

DspError dsp_limiter_set_attack_ms(DspEngine* eng, float attack_ms) {
    if (!eng || attack_ms <= 0.f) return DSP_ERR_INVALID_ARG;
    eng->limiter_attack_ms = attack_ms;
    eng->update_limiter_coeffs();
    if (eng->limiter_mode == DSP_LIMITER_TWOBAND) {
        eng->twoband.configure(eng->sample_rate, eng->crossover_hz,
            eng->limiter_ceiling_db, eng->limiter_ceiling_low_db,
            eng->limiter_attack_ms, eng->limiter_release_ms);
    }
    return DSP_OK;
}

float dsp_limiter_get_threshold(const DspEngine* eng) {
    return eng ? eng->limiter_threshold_db : 0.f;
}

float dsp_limiter_get_release(const DspEngine* eng) {
    return eng ? eng->limiter_release_ms : 0.f;
}

float dsp_limiter_get_ceiling(const DspEngine* eng) {
    return eng ? eng->limiter_ceiling_db : 0.f;
}

float dsp_limiter_get_knee_db(const DspEngine* eng) {
    return eng ? eng->limiter_knee_db : 0.f;
}

float dsp_limiter_get_lookahead_ms(const DspEngine* eng) {
    return eng ? eng->limiter_lookahead_ms : 0.f;
}

float dsp_limiter_get_attack_ms(const DspEngine* eng) {
    return eng ? eng->limiter_attack_ms : 0.f;
}

DspLimiterMode dsp_limiter_get_mode(const DspEngine* eng) {
    return eng ? eng->limiter_mode : DSP_LIMITER_FAST;
}

int dsp_limiter_is_enabled(const DspEngine* eng) {
    return eng && eng->limiter_enabled ? 1 : 0;
}

int dsp_limiter_get_latency_samples(const DspEngine* eng) {
    if (!eng || !eng->limiter_enabled) return 0;
    if (eng->limiter_mode != DSP_LIMITER_LOOKAHEAD &&
        eng->limiter_mode != DSP_LIMITER_TRUEPEAK)
        return 0;
    return eng->lim_L > 0 ? eng->lim_L : 0;
}

float dsp_limiter_get_gr_db(const DspEngine* eng) {
    if (!eng) return 0.f;
    float g = static_cast<float>(eng->lim_gr);
    if (g <= 1e-12f) return 120.f;
    if (g >= 1.f) return 0.f;
    return -20.f * std::log10(g);
}

float dsp_limiter_get_gr_peak_db(const DspEngine* eng) {
    return eng ? eng->lim_gr_peak_db : 0.f;
}

DspError dsp_limiter_get_meter(const DspEngine* eng, DspLimiterMeter* out) {
    if (!eng || !out) return DSP_ERR_INVALID_ARG;
    out->gr_db = dsp_limiter_get_gr_db(eng);
    out->gr_peak_db = eng->lim_gr_peak_db;
    out->active = (out->gr_db > 0.1f) ? 1 : 0;
    return DSP_OK;
}

DspError dsp_limiter_reset_meters(DspEngine* eng) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->lim_gr_peak_db = 0.f;
    eng->lim_gr = sample_t(1);
    return DSP_OK;
}

DspError dsp_dither_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->dither_enabled = enable != 0;
    return DSP_OK;
}

DspError dsp_dither_set_mode(DspEngine* eng, DspDitherMode mode) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->dither_mode = mode;
    return DSP_OK;
}

DspDitherMode dsp_dither_get_mode(const DspEngine* eng) {
    return eng ? eng->dither_mode : DSP_DITHER_NONE;
}

int dsp_dither_is_enabled(const DspEngine* eng) {
    return eng && eng->dither_enabled ? 1 : 0;
}

DspError dsp_set_processing_enabled(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->mb_processing.store(enable != 0 ? 1 : 0, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(64, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}

int dsp_is_processing_enabled(const DspEngine* eng) {
    return eng && eng->processing_enabled ? 1 : 0;
}

int dsp_eq_is_enabled(const DspEngine* eng) {
    return eng && eng->eq_enabled ? 1 : 0;
}

int dsp_dvc_is_enabled(const DspEngine* eng) {
    return eng && eng->dvc.enabled() ? 1 : 0;
}

DspError dsp_preamp_set_linear(DspEngine* eng, float linear_gain) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (linear_gain < 0.f) linear_gain = 0.f;
    if (linear_gain > 4.f) linear_gain = 4.f;
    eng->preamp_linear = linear_gain;
    eng->mb_preamp_lin.store(linear_gain, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(2, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}

DspError dsp_preamp_set_db(DspEngine* eng, float gain_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    float lin = static_cast<float>(std::pow(10.0, static_cast<double>(gain_db) * 0.05));
    return dsp_preamp_set_linear(eng, lin);
}

float dsp_preamp_get_linear(const DspEngine* eng) {
    return eng ? eng->preamp_linear : 1.f;
}

float dsp_preamp_get_db(const DspEngine* eng) {
    if (!eng || eng->preamp_linear <= 1e-12f) return -120.f;
    return 20.f * std::log10(eng->preamp_linear);
}

DspError dsp_speaker_set_enabled(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->speaker_enabled = enable != 0;
    eng->speaker.configure(eng->sample_rate, eng->speaker_enabled, eng->virtual_bass);
    eng->mb_speaker.store(enable != 0 ? 1 : 0, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(4, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}

int dsp_speaker_is_enabled(const DspEngine* eng) {
    return eng && eng->speaker_enabled ? 1 : 0;
}

DspError dsp_speaker_set_virtual_bass(DspEngine* eng, float amount) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (amount < 0.f) amount = 0.f;
    if (amount > 1.f) amount = 1.f;
    eng->virtual_bass = amount;
    eng->speaker.configure(eng->sample_rate, eng->speaker_enabled, eng->virtual_bass);
    eng->mb_vb.store(amount, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(8, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}

float dsp_speaker_get_virtual_bass(const DspEngine* eng) {
    return eng ? eng->virtual_bass : 0.f;
}

DspError dsp_limiter_set_ceiling_bands(DspEngine* eng, float high_db, float low_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (high_db > -0.05f) high_db = -0.05f;
    if (high_db < -12.f) high_db = -12.f;
    if (low_db > -0.05f) low_db = -0.05f;
    if (low_db < -12.f) low_db = -12.f;
    eng->mb_ceil_hi.store(high_db, std::memory_order_relaxed);
    eng->mb_ceil_lo.store(low_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(32, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}

DspError dsp_limiter_set_crossover_hz(DspEngine* eng, float freq_hz) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (freq_hz < 80.f) freq_hz = 80.f;
    if (freq_hz > 200.f) freq_hz = 200.f;
    eng->mb_xover.store(freq_hz, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(16, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}

float dsp_limiter_get_ceiling_high(const DspEngine* eng) {
    return eng ? eng->limiter_ceiling_db : 0.f;
}

float dsp_limiter_get_ceiling_low(const DspEngine* eng) {
    return eng ? eng->limiter_ceiling_low_db : 0.f;
}

float dsp_limiter_get_crossover_hz(const DspEngine* eng) {
    return eng ? eng->crossover_hz : 120.f;
}

DspError dsp_get_stats(DspEngine* eng, DspStats* out) {
    if (!eng || !out) return DSP_ERR_INVALID_ARG;
    out->process_calls = eng->stats_calls;
    out->total_ns = eng->stats_total_ns;
    out->max_ns = eng->stats_max_ns;
    out->overrun_count = eng->stats_overruns;
    out->last_frames = eng->stats_last_frames;
    out->sample_rate = static_cast<int32_t>(eng->sample_rate);
    out->channels = eng->channels;
    return DSP_OK;
}

DspError dsp_reset_stats(DspEngine* eng) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->stats_calls = 0;
    eng->stats_total_ns = 0;
    eng->stats_max_ns = 0;
    eng->stats_overruns = 0;
    eng->stats_last_frames = 0;
    return DSP_OK;
}

/* ---------- Offline analysis (Path A) ---------- */

DspError dsp_analyze_buffer(const float* interleaved, int frames, int channels,
                            float sample_rate, DspAnalysisResult* out) {
    if (!interleaved || !out || frames < 1 || channels < 1 || channels > kMaxChannels)
        return DSP_ERR_INVALID_ARG;
    if (sample_rate < 8000.f) sample_rate = 48000.f;

    double peak = 0.0;
    double tp = 0.0;
    double sum_sq = 0.0;
    double bass_z = 0.0;
    double bass_peak = 0.0;
    const double bass_a = std::exp(-2.0 * 3.14159265358979323846 * 120.0 / sample_rate);
    const int n = frames * channels;
    const int total = frames;

    for (int i = 0; i < frames; ++i) {
        double mono = 0.0;
        for (int c = 0; c < channels; ++c) {
            float x = interleaved[i * channels + c];
            if (!std::isfinite(x)) x = 0.f;
            double ax = std::fabs(static_cast<double>(x));
            if (ax > peak) peak = ax;
            if (i + 1 < frames) {
                float nsm = interleaved[(i + 1) * channels + c];
                if (!std::isfinite(nsm)) nsm = 0.f;
                double t = static_cast<double>(true_peak_pair(
                    static_cast<sample_t>(x), static_cast<sample_t>(nsm)));
                if (t > tp) tp = t;
            } else if (ax > tp) {
                tp = ax;
            }
            sum_sq += static_cast<double>(x) * static_cast<double>(x);
            mono += static_cast<double>(x);
        }
        mono /= channels;
        bass_z = (1.0 - bass_a) * mono + bass_a * bass_z;
        double bp = std::fabs(bass_z);
        if (bp > bass_peak) bass_peak = bp;
    }

    const double rms = std::sqrt(sum_sq / std::max(1, n));
    out->sample_peak_db = dsp::linear_to_db_f(static_cast<float>(peak > 1e-12 ? peak : 1e-12));
    out->true_peak_db   = dsp::linear_to_db_f(static_cast<float>(tp > 1e-12 ? tp : 1e-12));
    out->rms_db         = dsp::linear_to_db_f(static_cast<float>(rms > 1e-12 ? rms : 1e-12));
    out->crest_db       = out->sample_peak_db - out->rms_db;
    out->bass_energy_db = dsp::linear_to_db_f(static_cast<float>(bass_peak > 1e-12 ? bass_peak : 1e-12));
    (void)total;
    return DSP_OK;
}

DspError dsp_probe_max_bass_gain_db(const float* interleaved, int frames, int channels,
                                   float sample_rate, float shelf_freq_hz,
                                   float ceiling_db, float margin_db,
                                   float* out_max_gain_db) {
    if (!interleaved || !out_max_gain_db || frames < 1 || channels < 1 || channels > kMaxChannels)
        return DSP_ERR_INVALID_ARG;
    if (sample_rate < 8000.f) sample_rate = 48000.f;
    if (shelf_freq_hz < 20.f) shelf_freq_hz = 20.f;
    if (shelf_freq_hz > 300.f) shelf_freq_hz = 300.f;
    if (margin_db < 0.f) margin_db = 0.f;

    const float limit_db = ceiling_db - margin_db;
    const float limit_lin = dsp::db_to_linear_f(limit_db);

    auto measure_tp_with_gain = [&](float gain_db) -> float {
        dsp::BiquadCoeffs c = dsp::low_shelf_rbj(
            static_cast<double>(sample_rate),
            static_cast<double>(shelf_freq_hz),
            static_cast<double>(gain_db), 0.707);
        dsp::BiquadState st[kMaxChannels]{};
        double tp = 0.0;
        for (int i = 0; i < frames; ++i) {
            for (int ch = 0; ch < channels; ++ch) {
                float x = interleaved[i * channels + ch];
                if (!std::isfinite(x)) x = 0.f;
                double y = dsp::process_biquad(c, st[ch], static_cast<double>(x));
                double ay = std::fabs(y);
                if (ay > tp) tp = ay;
                if (i + 1 < frames) {
                    float nsm = interleaved[(i + 1) * channels + ch];
                    if (!std::isfinite(nsm)) nsm = 0.f;
                    double yn = dsp::process_biquad(c, st[ch], static_cast<double>(nsm));
                    /* restore state roughly: re-run is imperfect for probe; use pair on outputs */
                    (void)yn;
                }
            }
        }
        /* Second pass: true-peak on filtered buffer in chunks to avoid huge alloc */
        /* Re-filter sample peaks only (conservative). */
        for (int ch = 0; ch < channels; ++ch) st[ch] = dsp::BiquadState{};
        double prev[kMaxChannels]{};
        bool have_prev = false;
        for (int i = 0; i < frames; ++i) {
            for (int ch = 0; ch < channels; ++ch) {
                float x = interleaved[i * channels + ch];
                if (!std::isfinite(x)) x = 0.f;
                double y = dsp::process_biquad(c, st[ch], static_cast<double>(x));
                if (have_prev) {
                    double t = static_cast<double>(true_peak_pair(
                        static_cast<sample_t>(prev[ch]), static_cast<sample_t>(y)));
                    if (t > tp) tp = t;
                }
                double ay = std::fabs(y);
                if (ay > tp) tp = ay;
                prev[ch] = y;
            }
            have_prev = true;
        }
        return static_cast<float>(tp);
    };

    /* Dry peak: if already over limit, max gain is 0 or negative. */
    float lo = -6.f, hi = 18.f;
    float dry = measure_tp_with_gain(0.f);
    if (dry >= limit_lin) {
        /* Search negative gain */
        hi = 0.f;
        lo = -12.f;
    }
    for (int iter = 0; iter < 12; ++iter) {
        float mid = 0.5f * (lo + hi);
        float tp = measure_tp_with_gain(mid);
        if (tp <= limit_lin)
            lo = mid;
        else
            hi = mid;
    }
    *out_max_gain_db = lo;
    return DSP_OK;
}

DspError dsp_get_level_meter(const DspEngine* eng, DspLevelMeter* out) {
    if (!eng || !out) return DSP_ERR_INVALID_ARG;
    out->in_peak_db = eng->meter_in_peak_db;
    out->in_true_peak_db = eng->meter_in_tp_db;
    out->post_eq_peak_db = eng->meter_post_eq_peak_db;
    out->bass_band_peak_db = eng->meter_bass_peak_db;
    out->headroom_db = eng->meter_headroom_db;
    out->short_term_rms_db = eng->meter_short_term_rms_db;
    return DSP_OK;
}

DspError dsp_reset_level_meters(DspEngine* eng) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->reset_level_meters();
    return DSP_OK;
}

float dsp_safety_get_reduction_db(const DspEngine* eng) {
    return eng ? eng->safety_reduction_db.load(std::memory_order_relaxed) : 0.f;
}

float dsp_safety_get_true_peak_db(const DspEngine* eng) {
    return eng ? eng->safety_true_peak_db.load(std::memory_order_relaxed) : -120.f;
}

DspError dsp_auto_bass_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->mb_auto_bass_en.store(enable != 0 ? 1 : 0, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(128, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_bass_enabled = enable != 0;
    return DSP_OK;
}

int dsp_auto_bass_is_enabled(const DspEngine* eng) {
    return eng && eng->auto_bass_enabled ? 1 : 0;
}

DspError dsp_auto_bass_set_target_db(DspEngine* eng, float target_shelf_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (target_shelf_db > 24.f) target_shelf_db = 24.f;
    if (target_shelf_db < -12.f) target_shelf_db = -12.f;
    eng->mb_auto_bass_target.store(target_shelf_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(256, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_bass_target_db = target_shelf_db;
    return DSP_OK;
}

float dsp_auto_bass_get_target_db(const DspEngine* eng) {
    return eng ? eng->auto_bass_target_db : 0.f;
}

DspError dsp_auto_bass_set_margin_db(DspEngine* eng, float margin_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (margin_db < 0.f) margin_db = 0.f;
    if (margin_db > 6.f) margin_db = 6.f;
    eng->mb_auto_bass_margin.store(margin_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(512, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_bass_margin_db = margin_db;
    return DSP_OK;
}

float dsp_auto_bass_get_margin_db(const DspEngine* eng) {
    return eng ? eng->auto_bass_margin_db : 1.f;
}

DspError dsp_auto_bass_set_freq_hz(DspEngine* eng, float freq_hz) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (freq_hz < 20.f) freq_hz = 20.f;
    if (freq_hz > 250.f) freq_hz = 250.f;
    eng->mb_auto_bass_freq.store(freq_hz, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(1024, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_bass_freq_hz = freq_hz;
    eng->rebuild_auto_bass();
    return DSP_OK;
}

float dsp_auto_bass_get_freq_hz(const DspEngine* eng) {
    return eng ? eng->auto_bass_freq_hz : 75.f;
}

float dsp_auto_bass_get_applied_db(const DspEngine* eng) {
    return eng ? eng->auto_bass_applied_db : 0.f;
}

DspError dsp_auto_gain_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->mb_auto_gain_en.store(enable != 0 ? 1 : 0, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(2048, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_gain_enabled = enable != 0;
    if (enable) eng->dvc.set_enabled(true);
    return DSP_OK;
}

int dsp_auto_gain_is_enabled(const DspEngine* eng) {
    return eng && eng->auto_gain_enabled ? 1 : 0;
}

DspError dsp_auto_gain_set_target_rms_db(DspEngine* eng, float target_rms_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (target_rms_db > -1.f) target_rms_db = -1.f;
    if (target_rms_db < -60.f) target_rms_db = -60.f;
    eng->mb_auto_gain_target.store(target_rms_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(4096, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_gain_target_rms_db = target_rms_db;
    return DSP_OK;
}

float dsp_auto_gain_get_target_rms_db(const DspEngine* eng) {
    return eng ? eng->auto_gain_target_rms_db : -18.f;
}

DspError dsp_auto_gain_set_bias_db(DspEngine* eng, float bias_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (bias_db > 12.f) bias_db = 12.f;
    if (bias_db < -12.f) bias_db = -12.f;
    eng->mb_auto_gain_bias.store(bias_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(8192, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_gain_bias_db = bias_db;
    return DSP_OK;
}

float dsp_auto_gain_get_bias_db(const DspEngine* eng) {
    return eng ? eng->auto_gain_bias_db : 0.f;
}

DspError dsp_auto_gain_set_max_boost_db(DspEngine* eng, float max_boost_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (max_boost_db < 0.f) max_boost_db = 0.f;
    if (max_boost_db > 24.f) max_boost_db = 24.f;
    eng->mb_auto_gain_max_boost.store(max_boost_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(16384, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_gain_max_boost_db = max_boost_db;
    return DSP_OK;
}

float dsp_auto_gain_get_max_boost_db(const DspEngine* eng) {
    return eng ? eng->auto_gain_max_boost_db : 6.f;
}

DspError dsp_auto_gain_set_max_cut_db(DspEngine* eng, float max_cut_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (max_cut_db < 0.f) max_cut_db = 0.f;
    if (max_cut_db > 24.f) max_cut_db = 24.f;
    eng->mb_auto_gain_max_cut.store(max_cut_db, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(32768, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_gain_max_cut_db = max_cut_db;
    return DSP_OK;
}

float dsp_auto_gain_get_max_cut_db(const DspEngine* eng) {
    return eng ? eng->auto_gain_max_cut_db : 3.f;
}

DspError dsp_auto_gain_set_window_ms(DspEngine* eng, float window_ms) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (window_ms < 50.f) window_ms = 50.f;
    if (window_ms > 5000.f) window_ms = 5000.f;
    eng->mb_auto_gain_window_ms.store(window_ms, std::memory_order_relaxed);
    eng->mb_flags.fetch_or(65536, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    eng->auto_gain_window_ms = window_ms;
    
    return DSP_OK;
}

float dsp_auto_gain_get_window_ms(const DspEngine* eng) {
    return eng ? eng->auto_gain_window_ms : 400.f;
}

float dsp_auto_gain_get_applied_db(const DspEngine* eng) {
    return eng ? eng->auto_gain_applied_db : 0.f;
}

DspError dsp_auto_gain_get_meter(const DspEngine* eng, DspAutoGainMeter* out) {
    if (!eng || !out) return DSP_ERR_INVALID_ARG;
    out->pre_dvc_peak_db = eng->meter_auto_gain_pre_dvc_peak_db.load(std::memory_order_relaxed);
    out->target_rms_db = eng->meter_auto_gain_target_rms_db.load(std::memory_order_relaxed);
    out->rms_error_db = eng->meter_auto_gain_rms_error_db.load(std::memory_order_relaxed);
    out->constrained_target_db = eng->meter_auto_gain_constrained_target_db.load(std::memory_order_relaxed);
    out->peak_gain_cap_db = eng->meter_auto_gain_peak_cap_db.load(std::memory_order_relaxed);
    out->applied_gain_db = eng->meter_auto_gain_applied_db.load(std::memory_order_relaxed);
    out->peak_limited = eng->meter_auto_gain_peak_limited.load(std::memory_order_relaxed);
    out->silence_gate_active = eng->meter_auto_gain_silence_gate.load(std::memory_order_relaxed);
    return DSP_OK;
}

float dsp_get_short_term_rms_db(const DspEngine* eng) {
    return eng ? eng->meter_short_term_rms_db : -120.f;
}

DspError dsp_headroom_budget_set(DspEngine* eng, float bass_weight,
                                 float preamp_weight, float gain_weight) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (bass_weight < 0.f) bass_weight = 0.f;
    if (preamp_weight < 0.f) preamp_weight = 0.f;
    if (gain_weight < 0.f) gain_weight = 0.f;
    if (bass_weight + preamp_weight + gain_weight < 1e-6f) {
        bass_weight = 0.5f; preamp_weight = 0.2f; gain_weight = 0.3f;
    }
    eng->budget_bass = bass_weight;
    eng->budget_preamp = preamp_weight;
    eng->budget_gain = gain_weight;
    return DSP_OK;
}

DspError dsp_headroom_budget_get(const DspEngine* eng, float* bass_weight,
                                 float* preamp_weight, float* gain_weight) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (bass_weight) *bass_weight = eng->budget_bass;
    if (preamp_weight) *preamp_weight = eng->budget_preamp;
    if (gain_weight) *gain_weight = eng->budget_gain;
    return DSP_OK;
}

DspError dsp_headroom_budget_set_extended(DspEngine* eng, float bass_weight,
                                          float preamp_weight, float gain_weight,
                                          float adaptive_eq_weight) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    const float values[] = {bass_weight, preamp_weight, gain_weight,
                            adaptive_eq_weight};
    for (float value : values)
        if (!std::isfinite(value) || value < 0.f || value > 100.f)
            return DSP_ERR_INVALID_ARG;
    if (bass_weight + preamp_weight + gain_weight + adaptive_eq_weight < 1.0e-6f)
        return DSP_ERR_INVALID_ARG;
    eng->budget_bass = bass_weight;
    eng->budget_preamp = preamp_weight;
    eng->budget_gain = gain_weight;
    eng->budget_adaptive_eq = adaptive_eq_weight;
    return DSP_OK;
}

float dsp_adaptive_eq_get_headroom_budget_db(const DspEngine* eng) {
    if (!eng) return 0.f;
    dsp::AdaptiveDecisionSnapshot snapshot{};
    return eng->adaptive_telemetry.read(snapshot)
        ? snapshot.adaptive_eq_budget_db : 0.f;
}

DspError dsp_auto_preamp_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->auto_preamp_enabled = enable != 0;
    return DSP_OK;
}

int dsp_auto_preamp_is_enabled(const DspEngine* eng) {
    return eng && eng->auto_preamp_enabled ? 1 : 0;
}

DspError dsp_auto_preamp_set_target_db(DspEngine* eng, float target_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (target_db > 12.f) target_db = 12.f;
    if (target_db < -12.f) target_db = -12.f;
    eng->auto_preamp_target_db = target_db;
    return DSP_OK;
}

float dsp_auto_preamp_get_target_db(const DspEngine* eng) {
    return eng ? eng->auto_preamp_target_db : 0.f;
}

float dsp_auto_preamp_get_applied_db(const DspEngine* eng) {
    return eng ? eng->auto_preamp_applied_db : 0.f;
}

DspError dsp_auto_vb_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->auto_vb_enabled = enable != 0;
    return DSP_OK;
}

int dsp_auto_vb_is_enabled(const DspEngine* eng) {
    return eng && eng->auto_vb_enabled ? 1 : 0;
}

DspError dsp_auto_vb_set_target(DspEngine* eng, float target_amount) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (target_amount < 0.f) target_amount = 0.f;
    if (target_amount > 1.f) target_amount = 1.f;
    eng->auto_vb_target = target_amount;
    return DSP_OK;
}

float dsp_auto_vb_get_target(const DspEngine* eng) {
    return eng ? eng->auto_vb_target : 0.55f;
}

float dsp_auto_vb_get_applied(const DspEngine* eng) {
    return eng ? eng->auto_vb_applied : 0.f;
}

DspError dsp_limiter_set_crest_hint(DspEngine* eng, float crest_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->crest_hint_db = crest_db;
    if (crest_db <= 0.f) {
        eng->limiter_ceiling_db = eng->base_limiter_ceiling_db;
        eng->limiter_release_ms = eng->base_limiter_release_ms;
    } else {
        /* Map crest 6..18 dB → dense..dynamic */
        float t = (crest_db - 6.f) / 12.f;
        if (t < 0.f) t = 0.f;
        if (t > 1.f) t = 1.f;
        /* Dense: ceiling -0.3 more, release faster; dynamic: opposite */
        eng->limiter_ceiling_db = eng->base_limiter_ceiling_db - 0.3f * (1.f - t);
        eng->limiter_release_ms = eng->base_limiter_release_ms * (0.7f + 0.6f * t);
    }
    eng->update_limiter_coeffs();
    return DSP_OK;
}

float dsp_limiter_get_crest_hint(const DspEngine* eng) {
    if (!eng) return 0.f;
    const float pending = eng->mb_hint_crest_db.load(std::memory_order_relaxed);
    return pending > 0.f ? pending : eng->crest_hint_db;
}

DspError dsp_apply_analysis_hint(DspEngine* eng, const DspAnalysisResult* analysis,
                                 float max_safe_bass_db) {
    if (!eng || !analysis) return DSP_ERR_INVALID_ARG;
    eng->mb_hint_bass_energy_db.store(analysis->bass_energy_db, std::memory_order_relaxed);
    eng->mb_hint_crest_db.store(analysis->crest_db, std::memory_order_relaxed);
    eng->mb_hint_max_safe_bass_db.store(max_safe_bass_db, std::memory_order_relaxed);
    eng->mb_hint_has_max_safe.store(max_safe_bass_db < 24.f ? 1 : 0,
                                    std::memory_order_relaxed);
    eng->mb_flags.fetch_or(131072 | 262144 | 524288 | 1048576,
                           std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}

DspError dsp_apply_track_headroom_hint(DspEngine* eng,
                                       float required_reduction_db,
                                       float confidence) {
    if (!eng || !std::isfinite(required_reduction_db) ||
        !std::isfinite(confidence) || required_reduction_db < 0.f ||
        required_reduction_db > 48.f || confidence < 0.f || confidence > 1.f)
        return DSP_ERR_INVALID_ARG;
    eng->mb_track_peak_reduction_db.store(required_reduction_db,
                                           std::memory_order_relaxed);
    eng->mb_track_peak_confidence.store(confidence,
                                         std::memory_order_relaxed);
    eng->mb_flags.fetch_or(2097152 | 4194304, std::memory_order_acq_rel);
    eng->ctrl_seq.fetch_add(1, std::memory_order_release);
    return DSP_OK;
}


DspError dsp_listener_preference_update(
    DspListenerPreferenceProfile* profile,
    const DspListenerPreferenceFeedback* feedback) {
    if (!profile || !feedback) return DSP_ERR_INVALID_ARG;
    dsp::ListenerPreferenceProfile p{
        profile->bass_db, profile->mids_db, profile->treble_db,
        profile->loudness_db, profile->confidence, profile->observations
    };
    const dsp::ListenerPreferenceFeedback f{
        feedback->bass_db, feedback->mids_db, feedback->treble_db,
        feedback->loudness_db, feedback->confidence
    };
    if (!dsp::ListenerPreferenceLearner::update(p, f))
        return DSP_ERR_INVALID_ARG;
    profile->bass_db = p.bass_db;
    profile->mids_db = p.mids_db;
    profile->treble_db = p.treble_db;
    profile->loudness_db = p.loudness_db;
    profile->confidence = p.confidence;
    profile->observations = p.observations;
    return DSP_OK;
}

DspError dsp_listener_preference_validate(
    const DspListenerPreferenceProfile* profile) {
    if (!profile) return DSP_ERR_INVALID_ARG;
    const dsp::ListenerPreferenceProfile p{
        profile->bass_db, profile->mids_db, profile->treble_db,
        profile->loudness_db, profile->confidence, profile->observations
    };
    return dsp::ListenerPreferenceLearner::valid(p)
        ? DSP_OK : DSP_ERR_INVALID_ARG;
}

void dsp_listener_preference_reset(DspListenerPreferenceProfile* profile) {
    if (!profile) return;
    *profile = DspListenerPreferenceProfile{};
}

DspAcousticCalibrationSession* dsp_acoustic_calibration_create(void) {
    return new (std::nothrow) DspAcousticCalibrationSession{};
}

void dsp_acoustic_calibration_destroy(DspAcousticCalibrationSession* session) {
    delete session;
}

DspError dsp_acoustic_calibration_reset(DspAcousticCalibrationSession* session) {
    if (!session) return DSP_ERR_INVALID_ARG;
    session->implementation.reset();
    return DSP_OK;
}

DspError dsp_acoustic_calibration_add_measurement(
    DspAcousticCalibrationSession* session,
    const DspAcousticCalibrationMeasurement* measurement) {
    if (!session || !measurement) return DSP_ERR_INVALID_ARG;
    dsp::AcousticCalibrationMeasurement input{};
    for (std::size_t i = 0; i < dsp::AcousticCalibrationSession::kBandCount; ++i)
        input.measured_band_db[i] = measurement->measured_band_db[i];
    input.confidence = measurement->confidence;
    input.route_identity = measurement->route_identity;
    return session->implementation.add_measurement(input)
        ? DSP_OK : DSP_ERR_INVALID_ARG;
}

DspError dsp_acoustic_calibration_finalize(
    const DspAcousticCalibrationSession* session,
    const float target_band_db[DSP_ACOUSTIC_CALIBRATION_BAND_COUNT],
    uint64_t route_identity,
    DspDeviceAcousticCalibration* out) {
    if (!session || !target_band_db || !out) return DSP_ERR_INVALID_ARG;
    std::array<float, dsp::AcousticCalibrationSession::kBandCount> target{};
    for (std::size_t i = 0; i < target.size(); ++i)
        target[i] = target_band_db[i];
    dsp::DeviceAcousticCalibration candidate{};
    if (!session->implementation.finalize(target, route_identity, candidate))
        return DSP_ERR_INVALID_ARG;

    DspDeviceAcousticCalibration result{};
    for (std::size_t i = 0; i < target.size(); ++i)
        result.correction_db[i] = candidate.correction_db[i];
    result.confidence = candidate.confidence;
    result.measurement_count = candidate.measurement_count;
    result.route_identity = candidate.route_identity;
    result.valid = candidate.valid ? 1 : 0;
    *out = result;
    return DSP_OK;
}

DspError dsp_device_acoustic_calibration_validate(
    const DspDeviceAcousticCalibration* calibration,
    uint64_t current_route_identity) {
    if (!calibration || current_route_identity == 0) return DSP_ERR_INVALID_ARG;
    dsp::DeviceAcousticCalibration candidate{};
    for (std::size_t i = 0; i < dsp::AcousticCalibrationSession::kBandCount; ++i)
        candidate.correction_db[i] = calibration->correction_db[i];
    candidate.confidence = calibration->confidence;
    candidate.measurement_count = calibration->measurement_count;
    candidate.route_identity = calibration->route_identity;
    candidate.valid = calibration->valid == 1;
    return dsp::OutputDeviceIntelligence::valid_calibration(candidate) &&
           candidate.route_identity == current_route_identity
        ? DSP_OK : DSP_ERR_INVALID_ARG;
}

DspError dsp_silence_hygiene_enable(DspEngine* eng, int enable) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->silence_hygiene = enable != 0;
    return DSP_OK;
}

int dsp_silence_hygiene_is_enabled(const DspEngine* eng) {
    return eng && eng->silence_hygiene ? 1 : 0;
}

DspError dsp_silence_hygiene_set_threshold_db(DspEngine* eng, float rms_db) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    eng->silence_thresh_db = rms_db;
    return DSP_OK;
}

DspError dsp_silence_hygiene_set_hold_ms(DspEngine* eng, float hold_ms) {
    if (!eng) return DSP_ERR_INVALID_ARG;
    if (hold_ms < 50.f) hold_ms = 50.f;
    if (hold_ms > 5000.f) hold_ms = 5000.f;
    eng->silence_hold_ms = hold_ms;
    return DSP_OK;
}

} // extern "C"


// Internal offline-evaluation hook. Deliberately not part of the public C ABI.
bool dsp_internal_read_adaptive_telemetry(
    DspEngine* eng, dsp::AdaptiveDecisionSnapshot* out) noexcept {
    return eng && out && eng->adaptive_telemetry.read(*out);
}
