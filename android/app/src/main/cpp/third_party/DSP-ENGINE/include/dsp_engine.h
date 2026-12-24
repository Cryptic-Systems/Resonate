/**
 * Psychic — Public C ABI (`dsp_*`)
 *
 * Adaptive 64-bit audio DSP engine: Direct Volume Control (DVC), multi-band
 * parametric EQ, true-peak / two-band limiter, preamp, speaker-mode virtual bass,
 * dither, sample-rate conversion, intelligent headroom / auto-bass / auto-DVC,
 * and optional platform backends.
 *
 * Product: Psychic · Version 0.6.1 — Full intelligent stack
 * (budget, auto-VB, auto-preamp, crest, silence)
 *
 * C symbol prefix remains `dsp_*` for ABI stability with existing hosts (Resonate).
 *
 * THREAD SAFETY
 * -------------
 * dsp_process / dsp_process_pcm16 / dsp_process_src must run on a single audio
 * thread. Control calls may be issued from any thread: they write into a
 * lock-free mailbox that is applied at the start of the next process block.
 * Meter getters are best-effort snapshots (may tear slightly).
 * Offline analysis APIs (dsp_analyze_buffer / dsp_probe_max_bass_gain_db) are
 * pure and may run on any thread; they do not touch engine state.
 *
 * Pipeline (when processing enabled):
 *   EQ → auto-bass shelf → speaker/VB → preamp → DVC (auto-gain) → limiter → dither
 *
 * DVC gain changes use optional one-pole smoothing (default ~15 ms when DVC is
 * enabled at create). When auto-gain is enabled it drives DVC toward a short-term
 * RMS target (with bias / max boost / max cut and headroom clamp).
 *
 * INTELLIGENT BASS + LEVEL
 * -----------------------
 * Path A (offline): dsp_analyze_buffer / dsp_probe_max_bass_gain_db measure a
 * buffer's true-peak headroom and the max safe low-shelf gain under a ceiling.
 * Path B (online):  dsp_auto_bass_* servos a dedicated low-shelf so applied
 * boost stays under (ceiling - margin), using running level meters + GR.
 * Auto-DVC:         dsp_auto_gain_* matches short-term RMS to a target level.
 */

#ifndef DSP_ENGINE_H
#define DSP_ENGINE_H

#ifdef __cplusplus
extern "C" {
#endif

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32) || defined(__CYGWIN__)
  #if defined(DSP_ENGINE_STATIC)
    #define DSP_API
  #elif defined(DSP_ENGINE_EXPORTS)
    #define DSP_API __declspec(dllexport)
  #else
    #define DSP_API __declspec(dllimport)
  #endif
#else
  #define DSP_API __attribute__((visibility("default")))
#endif

typedef enum {
    DSP_OK = 0,
    DSP_ERR_INVALID_ARG = -1,
    DSP_ERR_NO_MEM = -2,
    DSP_ERR_DEVICE = -3,
    DSP_ERR_ALREADY_RUNNING = -4,
    DSP_ERR_NOT_RUNNING = -5,
    DSP_ERR_UNSUPPORTED = -6,
    DSP_ERR_OVERFLOW = -7,
    DSP_ERR_UNDERFLOW = -8
} DspError;

typedef enum {
    DSP_SRC_NONE = 0,
    DSP_SRC_LINEAR = 1,
    DSP_SRC_CUBIC = 2,
    DSP_SRC_HQ = 3
} DspSrcQuality;

typedef enum {
    DSP_DITHER_NONE = 0,
    DSP_DITHER_TPDF = 1,
    DSP_DITHER_SHAPED = 2
} DspDitherMode;

typedef enum {
    DSP_LIMITER_FAST = 0,
    DSP_LIMITER_LOOKAHEAD = 1,
    DSP_LIMITER_TRUEPEAK = 2,
    /** Linkwitz-Riley split + independent high/low brickwall ceilings. */
    DSP_LIMITER_TWOBAND = 3
} DspLimiterMode;

typedef struct DspEngine DspEngine;

/**
 * Host-serializable listener preference profile. Values are requests, not
 * gain grants. Keep one profile per host-selected context (genre/device).
 */
typedef struct {
    float bass_db;
    float mids_db;
    float treble_db;
    float loudness_db;
    float confidence;
    uint32_t observations;
} DspListenerPreferenceProfile;

typedef struct {
    float bass_db;
    float mids_db;
    float treble_db;
    float loudness_db;
    float confidence;
} DspListenerPreferenceFeedback;

/** Host-side measurement input for one acoustic calibration sweep. */
#define DSP_ACOUSTIC_CALIBRATION_BAND_COUNT 8
typedef struct DspAcousticCalibrationSession DspAcousticCalibrationSession;
typedef struct {
    float measured_band_db[DSP_ACOUSTIC_CALIBRATION_BAND_COUNT];
    float confidence;
    uint64_t route_identity;
} DspAcousticCalibrationMeasurement;

/** Serializable measurement-derived correction profile. */
typedef struct {
    float correction_db[DSP_ACOUSTIC_CALIBRATION_BAND_COUNT];
    float confidence;
    uint32_t measurement_count;
    uint64_t route_identity;
    int valid;
} DspDeviceAcousticCalibration;

/** Opaque host/background-only whole-track scan session. */
typedef struct DspTrackScanSession DspTrackScanSession;

typedef enum {
    DSP_TRACK_SCAN_IDLE = 0,
    DSP_TRACK_SCAN_SCANNING = 1,
    DSP_TRACK_SCAN_COMPLETED = 2,
    DSP_TRACK_SCAN_CANCELLED = 3
} DspTrackScanState;

typedef struct {
    double duration_seconds;
    double active_seconds;
    double silence_seconds;
    float integrated_rms_db;
    float bass_rms_db;
    float bass_prominence_db;
    float band_rms_db[8];
    float band_prominence_db[8];
    float spectral_confidence;
    float sample_peak_db;
    float sample_peak_safety_ceiling_db;
    float required_sample_peak_reduction_db;
    float true_peak_db;
    float true_peak_safety_ceiling_db;
    float required_true_peak_reduction_db;
    float true_peak_confidence;
    float required_output_reduction_db;
    float mean_crest_db;
    float max_crest_db;
    float crest_p90_db;
    float high_crest_seconds_ratio;
    float loudness_p10_db;
    float loudness_p50_db;
    float loudness_p95_db;
    float loudness_range_db;
    double rising_seconds;
    double falling_seconds;
    double transition_seconds;
} DspTrackAnalysisSummary;

typedef enum {
    DSP_BASS_CHARACTER_INDETERMINATE = 0,
    DSP_BASS_CHARACTER_DEEP_SUB_DOMINANT = 1,
    DSP_BASS_CHARACTER_UPPER_BASS_DOMINANT = 2,
    DSP_BASS_CHARACTER_TRANSIENT_WEIGHTED = 3,
    DSP_BASS_CHARACTER_BROAD_OR_BALANCED = 4
} DspBassCharacter;

typedef struct {
    uint32_t character;
    float confidence;
    float deep_band_prominence_db;
    float upper_bass_prominence_db;
    float spectral_separation_db;
    float crest_p90_db;
    float high_crest_seconds_ratio;
    uint32_t evidence;
    int sufficient_data;
} DspBassCharacterReport;

/* Host/background-only classification from a completed track summary.
 * This reports spectral/dynamic bass character, not instrument identity.
 * Insufficient or invalid measurements return an indeterminate report.
 */
DSP_API DspError dsp_bass_character_classify(
    const DspTrackAnalysisSummary* analysis, DspBassCharacterReport* out);

typedef struct {
    uint32_t trait;
    float confidence;
    float primary_evidence;
    float secondary_evidence;
} DspTrackIntelligenceFinding;

typedef struct {
    uint32_t recommendation;
    float confidence;
    uint32_t supporting_trait;
} DspTrackIntelligenceAdvice;

typedef struct {
    int sufficient_data;
    uint32_t finding_count;
    uint32_t recommendation_count;
    DspTrackIntelligenceFinding findings[6];
    DspTrackIntelligenceAdvice recommendations[6];
} DspTrackIntelligenceReport;

typedef struct {
    uint32_t state;
    double expected_duration_seconds;
    double processed_duration_seconds;
    float progress;
    int report_ready;
    DspTrackAnalysisSummary analysis;
    DspTrackIntelligenceReport intelligence;
} DspTrackScanSnapshot;

/* Resonate compatibility telemetry for its existing auto-gain diagnostics. */
typedef struct {
    float pre_dvc_peak_db;
    float target_rms_db;
    float rms_error_db;
    float constrained_target_db;
    float peak_gain_cap_db;
    float applied_gain_db;
    int peak_limited;
    int silence_gate_active;
} DspAutoGainMeter;

typedef struct {
    float sample_rate;
    int channels;
    int max_block;
    int enable_eq;
    int enable_dvc;
    int enable_limiter;
    int enable_dither;
    DspDitherMode dither_mode;
    float limiter_threshold_db;
    float limiter_release_ms;
    DspLimiterMode limiter_mode;
    float limiter_ceiling_db;
    float limiter_knee_db;
    float limiter_attack_ms;
    float limiter_lookahead_ms;
    /** Optional create-time defaults (0 = use engine defaults). */
    float preamp_db;
    float crossover_hz;
    float limiter_ceiling_low_db;
    int   enable_speaker;
    float virtual_bass;
} DspConfig;

typedef struct {
    float freq_hz;
    float gain_db;
    float q;
    int type; /* 0=peak, 1=lowshelf, 2=highshelf, 3=lp, 4=hp */
} DspEqBand;

/** Maximum parametric EQ bands accepted by dsp_eq_set_bands / dsp_eq_set_band.
 *  Matches the engine-side storage and MultiBandEq capacity. */
#define DSP_EQ_MAX_BANDS 32
#define DSP_ADAPTIVE_EQ_BAND_COUNT 31

/**
 * Gain-reduction metering for UI.
 * gr_db: instantaneous GR in dB (>= 0).
 * gr_peak_db: peak-hold GR in dB (slow decay, good for meters).
 * active: 1 if instantaneous GR > ~0.1 dB.
 */
typedef struct {
    float gr_db;
    float gr_peak_db;
    int   active;
} DspLimiterMeter;

/** Optional process / CPU diagnostics for host UIs. */
typedef struct {
    int64_t process_calls;
    int64_t total_ns;
    int64_t max_ns;
    int64_t overrun_count;
    int32_t last_frames;
    int32_t sample_rate;
    int32_t channels;
} DspStats;

/**
 * Offline / host-side buffer analysis (Path A).
 * Peaks in dBFS relative to full-scale 1.0. crest_db = sample_peak - rms.
 * bass_energy_db approximates energy below ~120 Hz (one-pole LP on mono).
 */
typedef struct {
    float sample_peak_db;
    float true_peak_db;
    float rms_db;
    float crest_db;
    float bass_energy_db;
} DspAnalysisResult;

/**
 * Running level meters updated every process block (Path B).
 * headroom_db = limiter_ceiling_db - post_eq_peak_db (before limiter).
 * Values are peak-hold with slow decay; suitable for UI and auto-bass.
 */
typedef struct {
    float in_peak_db;
    float in_true_peak_db;
    float post_eq_peak_db;
    float bass_band_peak_db;
    float headroom_db;
    /** Short-term RMS (dBFS), ~window set by auto-gain / default ~400 ms. */
    float short_term_rms_db;
} DspLevelMeter;

DSP_API const char* dsp_version(void);
DSP_API DspEngine* dsp_create(const DspConfig* cfg);
DSP_API void       dsp_destroy(DspEngine* eng);
DSP_API DspError   dsp_reset(DspEngine* eng);
DSP_API DspError   dsp_set_sample_rate(DspEngine* eng, float rate);
DSP_API DspError   dsp_set_channels(DspEngine* eng, int channels);

/** Master processing gate (bypass when 0). Default on. */
DSP_API DspError dsp_set_processing_enabled(DspEngine* eng, int enable);
DSP_API int      dsp_is_processing_enabled(const DspEngine* eng);

/**
 * Float interleaved process. in/out may alias.
 * Applies any pending control-mailbox changes at block start.
 */
DSP_API DspError dsp_process(DspEngine* eng, const float* in, float* out, int frames);

/**
 * In-place PCM16 interleaved process (Resonate / Media3 path).
 * Converts to float, runs the full pipeline, quantizes back to int16
 * (with engine dither settings when enabled).
 */
DSP_API DspError dsp_process_pcm16(DspEngine* eng, int16_t* interleaved, int frames);

/**
 * SRC then full DSP pipeline. *out_frames is capacity in; written count out.
 * Size out for at least ceil(in_frames / ratio) + 8 frames (more if upsampling).
 * Returns DSP_ERR_OVERFLOW if out is too small to consume all input (partial
 * written samples are still valid and are DSP-processed).
 */
DSP_API DspError dsp_process_src(DspEngine* eng,
                                 const float* in, int in_frames,
                                 float* out, int* out_frames,
                                 float ratio, DspSrcQuality quality);

DSP_API DspError dsp_eq_enable(DspEngine* eng, int enable);
/** Bulk-set up to DSP_EQ_MAX_BANDS bands. Full DspEqBand (freq, gain, q, type) is retained. */
DSP_API DspError dsp_eq_set_bands(DspEngine* eng, const DspEqBand* bands, int count);
DSP_API DspError dsp_eq_set_band(DspEngine* eng, int index, const DspEqBand* band);
DSP_API int      dsp_eq_band_count(const DspEngine* eng);
DSP_API int      dsp_eq_is_enabled(const DspEngine* eng);

/**
 * Independent adaptive EQ layer. Set exactly DSP_ADAPTIVE_EQ_BAND_COUNT (31) gains,
 * mapped to the engine's standard 20 Hz–20 kHz centers. This does not alter
 * the user's manual EQ settings. Supply a new plan from the host/control
 * thread; the audio callback only consumes the staged coefficient bank.
 * Gains are bounded to [-12, +12] dB per band. Adaptive layer defaults off.
 */
DSP_API DspError dsp_adaptive_eq_set_gains(DspEngine* eng,
                                           const float* gains_db, int count);
/** Set the adaptive EQ plan/enable transition time (0-500 ms; default 25 ms). */
DSP_API DspError dsp_adaptive_eq_set_transition_ms(DspEngine* eng,
                                                   float milliseconds);
DSP_API float dsp_adaptive_eq_get_transition_ms(const DspEngine* eng);
DSP_API DspError dsp_adaptive_eq_enable(DspEngine* eng, int enable);
DSP_API int      dsp_adaptive_eq_is_enabled(const DspEngine* eng);

DSP_API DspError dsp_dvc_set_gain_db(DspEngine* eng, float gain_db);
DSP_API float    dsp_dvc_get_gain_db(const DspEngine* eng);
DSP_API DspError dsp_dvc_enable(DspEngine* eng, int enable);
DSP_API int      dsp_dvc_is_enabled(const DspEngine* eng);
/**
 * One-pole smoothing on DVC gain changes (avoids zipper noise).
 * enable: non-zero on; time_ms: time constant (typical 10–30; <=0 disables).
 * Coeff is tied to the engine sample rate (recomputed on set_sample_rate).
 */
DSP_API DspError dsp_dvc_set_smoothing(DspEngine* eng, int enable, float time_ms);
DSP_API int      dsp_dvc_get_smoothing(const DspEngine* eng);
DSP_API float    dsp_dvc_get_smoothing_ms(const DspEngine* eng);

/** Separate preamp (linear or dB). Applied before DVC. */
DSP_API DspError dsp_preamp_set_linear(DspEngine* eng, float linear_gain);
DSP_API DspError dsp_preamp_set_db(DspEngine* eng, float gain_db);
DSP_API float    dsp_preamp_get_linear(const DspEngine* eng);
DSP_API float    dsp_preamp_get_db(const DspEngine* eng);

/**
 * Phone-speaker delivery: high-pass + optional virtual-bass harmonics.
 * virtual_bass amount in [0, 1]; ignored when speaker mode is off.
 */
DSP_API DspError dsp_speaker_set_enabled(DspEngine* eng, int enable);
DSP_API int      dsp_speaker_is_enabled(const DspEngine* eng);
DSP_API DspError dsp_speaker_set_virtual_bass(DspEngine* eng, float amount);
DSP_API float    dsp_speaker_get_virtual_bass(const DspEngine* eng);

DSP_API DspError dsp_limiter_enable(DspEngine* eng, int enable);
DSP_API DspError dsp_limiter_set_threshold(DspEngine* eng, float threshold_db);
DSP_API DspError dsp_limiter_set_release(DspEngine* eng, float release_ms);
DSP_API DspError dsp_limiter_set_mode(DspEngine* eng, DspLimiterMode mode);
DSP_API DspError dsp_limiter_set_ceiling(DspEngine* eng, float ceiling_db);
/** Independent high/low ceilings for DSP_LIMITER_TWOBAND (also updates single ceiling). */
DSP_API DspError dsp_limiter_set_ceiling_bands(DspEngine* eng, float high_db, float low_db);
DSP_API DspError dsp_limiter_set_knee_db(DspEngine* eng, float knee_db);
DSP_API DspError dsp_limiter_set_lookahead_ms(DspEngine* eng, float lookahead_ms);
DSP_API DspError dsp_limiter_set_attack_ms(DspEngine* eng, float attack_ms);
/** LR crossover frequency for two-band mode. Safe range [80, 200] Hz. */
DSP_API DspError dsp_limiter_set_crossover_hz(DspEngine* eng, float freq_hz);

DSP_API float    dsp_limiter_get_threshold(const DspEngine* eng);
DSP_API float    dsp_limiter_get_release(const DspEngine* eng);
DSP_API float    dsp_limiter_get_ceiling(const DspEngine* eng);
DSP_API float    dsp_limiter_get_ceiling_high(const DspEngine* eng);
DSP_API float    dsp_limiter_get_ceiling_low(const DspEngine* eng);
DSP_API float    dsp_limiter_get_knee_db(const DspEngine* eng);
DSP_API float    dsp_limiter_get_lookahead_ms(const DspEngine* eng);
DSP_API float    dsp_limiter_get_attack_ms(const DspEngine* eng);
DSP_API float    dsp_limiter_get_crossover_hz(const DspEngine* eng);
DSP_API DspLimiterMode dsp_limiter_get_mode(const DspEngine* eng);
DSP_API int      dsp_limiter_is_enabled(const DspEngine* eng);
DSP_API int      dsp_limiter_get_latency_samples(const DspEngine* eng);

DSP_API float    dsp_limiter_get_gr_db(const DspEngine* eng);
DSP_API float    dsp_limiter_get_gr_peak_db(const DspEngine* eng);
DSP_API DspError dsp_limiter_get_meter(const DspEngine* eng, DspLimiterMeter* out);
DSP_API DspError dsp_limiter_reset_meters(DspEngine* eng);

DSP_API DspError      dsp_dither_enable(DspEngine* eng, int enable);
DSP_API DspError      dsp_dither_set_mode(DspEngine* eng, DspDitherMode mode);
DSP_API DspDitherMode dsp_dither_get_mode(const DspEngine* eng);
DSP_API int           dsp_dither_is_enabled(const DspEngine* eng);

DSP_API DspError dsp_get_stats(DspEngine* eng, DspStats* out);
DSP_API DspError dsp_reset_stats(DspEngine* eng);

/* ---------- Intelligent analysis + auto-bass (v0.5) ---------- */

/**
 * Analyze an interleaved float buffer without engine state.
 * channels in [1, 8]. sample_rate used for bass-energy filter only.
 */
DSP_API DspError dsp_analyze_buffer(const float* interleaved, int frames, int channels,
                                    float sample_rate, DspAnalysisResult* out);

/**
 * Binary-search the maximum low-shelf gain (dB) that keeps true-peak under
 * (ceiling_db - margin_db). shelf_freq_hz typical 60–100. Pure / offline.
 */
DSP_API DspError dsp_probe_max_bass_gain_db(const float* interleaved, int frames, int channels,
                                           float sample_rate, float shelf_freq_hz,
                                           float ceiling_db, float margin_db,
                                           float* out_max_gain_db);

DSP_API DspError dsp_get_level_meter(const DspEngine* eng, DspLevelMeter* out);
DSP_API DspError dsp_reset_level_meters(DspEngine* eng);

/**
 * Independent final true-peak safety stage. It remains active when the
 * creative limiter is disabled (unless the entire DSP pipeline is bypassed).
 * The fixed safety ceiling is -1 dBFS. These getters report current safety
 * gain reduction and the peak-hold true-peak estimate before safety attenuation.
 */
DSP_API float dsp_safety_get_reduction_db(const DspEngine* eng);
DSP_API float dsp_safety_get_true_peak_db(const DspEngine* eng);

/**
 * Online auto-bass: dedicated low-shelf after user EQ.
 * applied_db tracks min(target_db, headroom_db - margin_db), smoothed.
 * Does not disable the limiter — it remains the hard ceiling.
 */
DSP_API DspError dsp_auto_bass_enable(DspEngine* eng, int enable);
DSP_API int      dsp_auto_bass_is_enabled(const DspEngine* eng);
DSP_API DspError dsp_auto_bass_set_target_db(DspEngine* eng, float target_shelf_db);
DSP_API float    dsp_auto_bass_get_target_db(const DspEngine* eng);
DSP_API DspError dsp_auto_bass_set_margin_db(DspEngine* eng, float margin_db);
DSP_API float    dsp_auto_bass_get_margin_db(const DspEngine* eng);
DSP_API DspError dsp_auto_bass_set_freq_hz(DspEngine* eng, float freq_hz);
DSP_API float    dsp_auto_bass_get_freq_hz(const DspEngine* eng);
DSP_API float    dsp_auto_bass_get_applied_db(const DspEngine* eng);

/**
 * Online auto-DVC / auto-gain (item 5): drives DVC so short-term RMS approaches
 * target_rms_db + bias_db. Boost is further limited by headroom − margin so the
 * limiter is not forced into constant GR. When enabled, auto-gain owns DVC gain
 * (manual dsp_dvc_set_gain_db is treated as bias if you also set bias, or is
 * overwritten each block — prefer bias API while auto-gain is on).
 *
 * target_rms_db: typical −20 … −14 dBFS short-term
 * max_boost_db / max_cut_db: clamp on the correction (default max cut 3 dB;
 * max cut can be raised explicitly up to 24 dB)
 * window_ms: RMS integration time (200–3000; default 400)
 */
DSP_API DspError dsp_auto_gain_enable(DspEngine* eng, int enable);
DSP_API int      dsp_auto_gain_is_enabled(const DspEngine* eng);
DSP_API DspError dsp_auto_gain_set_target_rms_db(DspEngine* eng, float target_rms_db);
DSP_API float    dsp_auto_gain_get_target_rms_db(const DspEngine* eng);
DSP_API DspError dsp_auto_gain_set_bias_db(DspEngine* eng, float bias_db);
DSP_API float    dsp_auto_gain_get_bias_db(const DspEngine* eng);
DSP_API DspError dsp_auto_gain_set_max_boost_db(DspEngine* eng, float max_boost_db);
DSP_API float    dsp_auto_gain_get_max_boost_db(const DspEngine* eng);
DSP_API DspError dsp_auto_gain_set_max_cut_db(DspEngine* eng, float max_cut_db);
DSP_API float    dsp_auto_gain_get_max_cut_db(const DspEngine* eng);
DSP_API DspError dsp_auto_gain_set_window_ms(DspEngine* eng, float window_ms);
DSP_API float    dsp_auto_gain_get_window_ms(const DspEngine* eng);
DSP_API float    dsp_auto_gain_get_applied_db(const DspEngine* eng);
DSP_API DspError dsp_auto_gain_get_meter(const DspEngine* eng, DspAutoGainMeter* out);
DSP_API float    dsp_get_short_term_rms_db(const DspEngine* eng);


/**
 * Explicit-feedback preference learning. Feedback values are desired offsets
 * in [-3,+3] dB and confidence in (0,1]. Updates are bounded to 0.25 dB per
 * event. These pure host/control-thread helpers do not access audio state.
 */
DSP_API DspError dsp_listener_preference_update(
    DspListenerPreferenceProfile* profile,
    const DspListenerPreferenceFeedback* feedback);
DSP_API DspError dsp_listener_preference_validate(
    const DspListenerPreferenceProfile* profile);
DSP_API void dsp_listener_preference_reset(
    DspListenerPreferenceProfile* profile);

/**
 * Host/control-thread acoustic calibration session. Requires at least three
 * consistent eight-band sweeps. No microphone I/O or audio callback work.
 */
DSP_API DspAcousticCalibrationSession* dsp_acoustic_calibration_create(void);
DSP_API void dsp_acoustic_calibration_destroy(DspAcousticCalibrationSession* session);
DSP_API DspError dsp_acoustic_calibration_reset(DspAcousticCalibrationSession* session);
DSP_API DspError dsp_acoustic_calibration_add_measurement(
    DspAcousticCalibrationSession* session,
    const DspAcousticCalibrationMeasurement* measurement);
DSP_API DspError dsp_acoustic_calibration_finalize(
    const DspAcousticCalibrationSession* session,
    const float target_band_db[DSP_ACOUSTIC_CALIBRATION_BAND_COUNT],
    uint64_t route_identity,
    DspDeviceAcousticCalibration* out);
DSP_API DspError dsp_device_acoustic_calibration_validate(
    const DspDeviceAcousticCalibration* calibration,
    uint64_t current_route_identity);


/** Device categories accepted by the advisory adaptive-EQ planner. */
typedef enum {
    DSP_OUTPUT_DEVICE_UNKNOWN = 0,
    DSP_OUTPUT_DEVICE_PHONE_SPEAKER = 1,
    DSP_OUTPUT_DEVICE_TABLET_SPEAKER = 2,
    DSP_OUTPUT_DEVICE_LAPTOP_SPEAKER = 3,
    DSP_OUTPUT_DEVICE_HEADPHONES = 4,
    DSP_OUTPUT_DEVICE_WIRED_HEADPHONES = 5,
    DSP_OUTPUT_DEVICE_BLUETOOTH_HEADPHONES = 6,
    DSP_OUTPUT_DEVICE_USB_DAC = 7,
    DSP_OUTPUT_DEVICE_CAR_AUDIO = 8,
    DSP_OUTPUT_DEVICE_HOME_STEREO = 9,
    DSP_OUTPUT_DEVICE_CUSTOM = 10
} DspOutputDeviceKind;
/** Platform route evidence used by Psychic's conservative route classifier. */
typedef enum {
    DSP_HOST_FORM_FACTOR_UNKNOWN = 0, DSP_HOST_FORM_FACTOR_PHONE = 1,
    DSP_HOST_FORM_FACTOR_TABLET = 2, DSP_HOST_FORM_FACTOR_LAPTOP = 3,
    DSP_HOST_FORM_FACTOR_DESKTOP = 4
} DspHostFormFactor;
typedef enum {
    DSP_ROUTE_TRANSPORT_UNKNOWN = 0, DSP_ROUTE_TRANSPORT_BUILT_IN = 1,
    DSP_ROUTE_TRANSPORT_WIRED = 2, DSP_ROUTE_TRANSPORT_BLUETOOTH = 3,
    DSP_ROUTE_TRANSPORT_USB = 4, DSP_ROUTE_TRANSPORT_NETWORK = 5
} DspRouteTransport;
typedef enum {
    DSP_ROUTE_USAGE_MEDIA = 0, DSP_ROUTE_USAGE_COMMUNICATIONS = 1,
    DSP_ROUTE_USAGE_EXPLICIT_CAR_AUDIO = 2
} DspRouteUsage;
typedef struct {
    uint32_t host_form_factor, transport, usage;
    int output_is_sink, has_media_capability;
    uint64_t route_identity;
} DspOutputRouteEvidence;
typedef struct {
    uint32_t kind;
    float classification_confidence, max_bass_enhancement_db;
    float max_total_adaptive_boost_db, bass_protection_start_hz;
    uint64_t route_identity;
} DspOutputRouteProfile;
DSP_API DspError dsp_classify_output_route(
    const DspOutputRouteEvidence* evidence, DspOutputRouteProfile* out);


typedef enum {
    DSP_ADAPTIVE_EQ_BALANCED = 0,
    DSP_ADAPTIVE_EQ_MAXIMUM_BASS = 1,
    DSP_ADAPTIVE_EQ_MAXIMUM_MIDS = 2,
    DSP_ADAPTIVE_EQ_MAXIMUM_TREBLE = 3,
    DSP_ADAPTIVE_EQ_MAXIMUM_LOUDNESS = 4,
    DSP_ADAPTIVE_EQ_CUSTOM = 5
} DspAdaptiveEqMode;

enum {
    DSP_ADAPTIVE_EQ_READY = 0,
    DSP_ADAPTIVE_EQ_INSUFFICIENT_ANALYSIS = 1u << 0,
    DSP_ADAPTIVE_EQ_UNKNOWN_OUTPUT = 1u << 1,
    DSP_ADAPTIVE_EQ_NO_HEADROOM = 1u << 2,
    DSP_ADAPTIVE_EQ_CALIBRATION_REJECTED = 1u << 3,
    DSP_ADAPTIVE_EQ_PREFERENCE_REJECTED = 1u << 4
};

/**
 * Inputs for a host-requested plan. Device ceilings are selected by Psychic's
 * conservative device policy; they are not hardware/SPL safety guarantees.
 * A manual kind overrides detection. Calibration is accepted only when its
 * opaque route identity matches route_identity.
 */
typedef struct {
    uint32_t detected_device_kind;
    float detection_confidence;
    int has_manual_override;
    uint32_t manual_device_kind;
    uint64_t route_identity;
    DspDeviceAcousticCalibration calibration;
    DspAdaptiveEqMode mode;
    float available_headroom_db;
    float safety_margin_db;
    float custom_priority[3];
    DspListenerPreferenceProfile listener_preferences;
    int enabled;
} DspAdaptiveEqRequest;

/** Advisory 31-band result. It is not applied to the engine automatically. */
typedef struct {
    float center_hz[DSP_ADAPTIVE_EQ_BAND_COUNT];
    float gain_db[DSP_ADAPTIVE_EQ_BAND_COUNT];
    uint32_t band_count;
    float confidence;
    float positive_gain_sum_db;
    float available_boost_budget_db;
    uint32_t status;
    int valid;
} DspAdaptiveEqPlan;

/**
 * Host/background-only incremental whole-track scan. The host owns decoding,
 * worker scheduling, file access, and cancellation policy. Never call these
 * functions from the real-time audio callback. PCM is consumed synchronously
 * and not retained. A completed report is valid only after finalize succeeds.
 */
DSP_API DspTrackScanSession* dsp_track_scan_create(void);
DSP_API void dsp_track_scan_destroy(DspTrackScanSession* session);
DSP_API DspError dsp_track_scan_begin(DspTrackScanSession* session,
                                      double expected_duration_seconds);
DSP_API DspError dsp_track_scan_add_audio_block(
    DspTrackScanSession* session, const float* interleaved,
    size_t frames, uint32_t channels, double sample_rate);
DSP_API DspError dsp_track_scan_add_block(
    DspTrackScanSession* session, float rms_db, float peak_db,
    float bass_rms_db, double duration_seconds,
    uint32_t transition, float transition_confidence);
DSP_API DspError dsp_track_scan_finalize(DspTrackScanSession* session);
DSP_API DspError dsp_track_scan_cancel(DspTrackScanSession* session);
DSP_API DspError dsp_track_scan_get_snapshot(
    const DspTrackScanSession* session, DspTrackScanSnapshot* out);

/**
 * Build an advisory 31-band plan from a completed scan. This is a host/control
 * thread operation: it never changes manual EQ, adaptive EQ, or engine state.
 * The host must explicitly review and apply the returned gains using
 * dsp_adaptive_eq_set_gains / dsp_adaptive_eq_enable. A scan must be completed.
 */
DSP_API DspError dsp_track_scan_build_adaptive_eq_plan(
    const DspTrackScanSession* session,
    const DspAdaptiveEqRequest* request,
    DspAdaptiveEqPlan* out);

/* ---------- Extended intelligence (v0.6) ---------- */

/**
 * Legacy three-consumer headroom weights (normalized with the adaptive-EQ
 * weight). Bass / preamp / gain / adaptive EQ share one available pool.
 * Defaults: 0.50 / 0.20 / 0.30 / 0.15.
 */
DSP_API DspError dsp_headroom_budget_set(DspEngine* eng,
                                         float bass_weight,
                                         float preamp_weight,
                                         float gain_weight);
DSP_API DspError dsp_headroom_budget_get(const DspEngine* eng,
                                         float* bass_weight,
                                         float* preamp_weight,
                                         float* gain_weight);
/**
 * Extended four-way shared headroom weights. Existing three-way API remains
 * unchanged; this additive form includes adaptive EQ as a fourth consumer.
 * Weights are normalized internally by the live allocator.
 */
DSP_API DspError dsp_headroom_budget_set_extended(DspEngine* eng,
                                                  float bass_weight,
                                                  float preamp_weight,
                                                  float gain_weight,
                                                  float adaptive_eq_weight);
/** Current adaptive-EQ share (dB) from the latest live decision snapshot. */
DSP_API float dsp_adaptive_eq_get_headroom_budget_db(const DspEngine* eng);

/**
 * Clip-aware auto-preamp: servos preamp dB toward target, capped by its
 * share of headroom. Independent of user preamp when disabled.
 */
DSP_API DspError dsp_auto_preamp_enable(DspEngine* eng, int enable);
DSP_API int      dsp_auto_preamp_is_enabled(const DspEngine* eng);
DSP_API DspError dsp_auto_preamp_set_target_db(DspEngine* eng, float target_db);
DSP_API float    dsp_auto_preamp_get_target_db(const DspEngine* eng);
DSP_API float    dsp_auto_preamp_get_applied_db(const DspEngine* eng);

/**
 * Content-aware virtual bass: scales speaker VB amount from bass-band energy.
 * When track already has strong sub energy, applied VB is reduced.
 * target_amount in [0,1] is the maximum when content is bass-light.
 */
DSP_API DspError dsp_auto_vb_enable(DspEngine* eng, int enable);
DSP_API int      dsp_auto_vb_is_enabled(const DspEngine* eng);
DSP_API DspError dsp_auto_vb_set_target(DspEngine* eng, float target_amount);
DSP_API float    dsp_auto_vb_get_target(const DspEngine* eng);
DSP_API float    dsp_auto_vb_get_applied(const DspEngine* eng);

/**
 * Crest-based limiter personality from offline analysis (or live estimate).
 * High crest (dynamic) → slightly higher ceiling / slower release.
 * Low crest (dense) → tighter ceiling / faster release.
 * Pass crest_db from DspAnalysisResult.crest_db; 0 disables override.
 */
DSP_API DspError dsp_limiter_set_crest_hint(DspEngine* eng, float crest_db);
DSP_API float    dsp_limiter_get_crest_hint(const DspEngine* eng);

/**
 * Feed offline analysis into the live engine (bass energy, crest, optional
 * max safe bass). Safe to call from UI thread; applied next process block.
 */
DSP_API DspError dsp_apply_analysis_hint(DspEngine* eng, const DspAnalysisResult* analysis,
                                         float max_safe_bass_db);
/**
 * Apply a whole-track peak requirement to the live shared headroom controller.
 * required_reduction_db is the measured reduction needed against the track
 * safety ceiling; confidence [0,1] scales the reserved amount. Pass (0,0) to
 * clear a previous track hint when changing tracks or disabling prediction.
 * The update is queued and takes effect at the next process block.
 */
DSP_API DspError dsp_apply_track_headroom_hint(DspEngine* eng,
                                               float required_reduction_db,
                                               float confidence);

/**
 * Silence hygiene: when short-term RMS stays below threshold for hold_ms,
 * decay auto-applied gains and ease limiter GR peak-hold. Reduces “stuck”
 * meters and gain across gaps / track changes.
 */
DSP_API DspError dsp_silence_hygiene_enable(DspEngine* eng, int enable);
DSP_API int      dsp_silence_hygiene_is_enabled(const DspEngine* eng);
DSP_API DspError dsp_silence_hygiene_set_threshold_db(DspEngine* eng, float rms_db);
DSP_API DspError dsp_silence_hygiene_set_hold_ms(DspEngine* eng, float hold_ms);

DSP_API int dsp_set_realtime_priority(DspEngine* eng, int priority);

typedef struct DspBackend DspBackend;
typedef struct {
    int sample_rate;
    int channels;
    int buffer_frames;
    int exclusive;
    int device_id;
} DspBackendConfig;
typedef void (*DspRenderCallback)(void* user, float* out, int frames);

DSP_API DspBackend* dsp_backend_create(void);
DSP_API void        dsp_backend_destroy(DspBackend* be);
DSP_API DspError dsp_backend_open(DspBackend* be, const DspBackendConfig* cfg);
DSP_API void     dsp_backend_close(DspBackend* be);
DSP_API DspError dsp_backend_start(DspBackend* be, DspRenderCallback cb, void* user);
DSP_API DspError dsp_backend_stop(DspBackend* be);
DSP_API int  dsp_backend_is_running(const DspBackend* be);
DSP_API int  dsp_backend_xrun_count(const DspBackend* be);
DSP_API int  dsp_backend_actual_rate(const DspBackend* be);
DSP_API int  dsp_backend_actual_channels(const DspBackend* be);
DSP_API int  dsp_backend_actual_buffer_frames(const DspBackend* be);

#ifdef __cplusplus
}
#endif

#endif /* DSP_ENGINE_H */
