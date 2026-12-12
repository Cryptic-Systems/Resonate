/*
 * Public C ABI adapter for the host-side whole-track scan lifecycle.
 * All scanning is background-only; the DSP callback never touches this object.
 */
#include "dsp_engine.h"
#include "core/track_scan_session.h"
#include "core/adaptive_eq_planner.h"

#include <algorithm>
#include <new>

struct DspTrackScanSession {
    dsp::AdaptiveTrackScanSession implementation;
};

namespace {
void copy_analysis(const dsp::TrackAnalysisSummary& in,
                   DspTrackAnalysisSummary& out) noexcept {
    out.duration_seconds = in.duration_seconds;
    out.active_seconds = in.active_seconds;
    out.silence_seconds = in.silence_seconds;
    out.integrated_rms_db = in.integrated_rms_db;
    out.bass_rms_db = in.bass_rms_db;
    out.bass_prominence_db = in.bass_prominence_db;
    for (std::size_t i = 0; i < 8; ++i) {
        out.band_rms_db[i] = in.band_rms_db[i];
        out.band_prominence_db[i] = in.band_prominence_db[i];
    }
    out.spectral_confidence = in.spectral_confidence;
    out.sample_peak_db = in.sample_peak_db;
    out.sample_peak_safety_ceiling_db = in.sample_peak_safety_ceiling_db;
    out.required_sample_peak_reduction_db = in.required_sample_peak_reduction_db;
    out.true_peak_db = in.true_peak_db;
    out.true_peak_safety_ceiling_db = in.true_peak_safety_ceiling_db;
    out.required_true_peak_reduction_db = in.required_true_peak_reduction_db;
    out.true_peak_confidence = in.true_peak_confidence;
    out.required_output_reduction_db = in.required_output_reduction_db;
    out.mean_crest_db = in.mean_crest_db;
    out.max_crest_db = in.max_crest_db;
    out.crest_p90_db = in.crest_p90_db;
    out.high_crest_seconds_ratio = in.high_crest_seconds_ratio;
    out.loudness_p10_db = in.loudness_p10_db;
    out.loudness_p50_db = in.loudness_p50_db;
    out.loudness_p95_db = in.loudness_p95_db;
    out.loudness_range_db = in.loudness_range_db;
    out.rising_seconds = in.rising_seconds;
    out.falling_seconds = in.falling_seconds;
    out.transition_seconds = in.transition_seconds;
}

void copy_intelligence(const dsp::TrackIntelligenceReport& in,
                       DspTrackIntelligenceReport& out) noexcept {
    out.sufficient_data = in.sufficient_data ? 1 : 0;
    out.finding_count = static_cast<uint32_t>(
        std::min<std::size_t>(in.finding_count, 6));
    out.recommendation_count = static_cast<uint32_t>(
        std::min<std::size_t>(in.recommendation_count, 6));
    for (uint32_t i = 0; i < out.finding_count; ++i) {
        out.findings[i].trait = static_cast<uint32_t>(in.findings[i].trait);
        out.findings[i].confidence = in.findings[i].confidence;
        out.findings[i].primary_evidence = in.findings[i].primary_evidence;
        out.findings[i].secondary_evidence = in.findings[i].secondary_evidence;
    }
    for (uint32_t i = 0; i < out.recommendation_count; ++i) {
        out.recommendations[i].recommendation =
            static_cast<uint32_t>(in.recommendations[i].recommendation);
        out.recommendations[i].confidence = in.recommendations[i].confidence;
        out.recommendations[i].supporting_trait =
            static_cast<uint32_t>(in.recommendations[i].supporting_trait);
    }
}
} // namespace

extern "C" {

DspTrackScanSession* dsp_track_scan_create(void) {
    return new (std::nothrow) DspTrackScanSession{};
}

void dsp_track_scan_destroy(DspTrackScanSession* session) {
    delete session;
}

DspError dsp_track_scan_begin(DspTrackScanSession* session,
                              double expected_duration_seconds) {
    if (!session || !session->implementation.begin(expected_duration_seconds))
        return DSP_ERR_INVALID_ARG;
    return DSP_OK;
}

DspError dsp_track_scan_add_audio_block(
    DspTrackScanSession* session, const float* interleaved,
    size_t frames, uint32_t channels, double sample_rate) {
    if (!session || !session->implementation.add_audio_block(
            interleaved, frames, channels, sample_rate))
        return DSP_ERR_INVALID_ARG;
    return DSP_OK;
}

DspError dsp_track_scan_add_block(
    DspTrackScanSession* session, float rms_db, float peak_db,
    float bass_rms_db, double duration_seconds,
    uint32_t transition, float transition_confidence) {
    if (!session || !session->implementation.add_block(
            rms_db, peak_db, bass_rms_db, duration_seconds,
            transition, transition_confidence))
        return DSP_ERR_INVALID_ARG;
    return DSP_OK;
}

DspError dsp_track_scan_finalize(DspTrackScanSession* session) {
    if (!session || !session->implementation.finalize())
        return DSP_ERR_INVALID_ARG;
    return DSP_OK;
}

DspError dsp_track_scan_cancel(DspTrackScanSession* session) {
    if (!session || !session->implementation.cancel())
        return DSP_ERR_INVALID_ARG;
    return DSP_OK;
}

DspError dsp_track_scan_get_snapshot(
    const DspTrackScanSession* session, DspTrackScanSnapshot* out) {
    if (!session || !out) return DSP_ERR_INVALID_ARG;
    const dsp::TrackScanSnapshot snapshot = session->implementation.snapshot();
    DspTrackScanSnapshot result{};
    result.state = static_cast<uint32_t>(snapshot.state);
    result.expected_duration_seconds = snapshot.expected_duration_seconds;
    result.processed_duration_seconds = snapshot.processed_duration_seconds;
    result.progress = snapshot.progress;
    result.report_ready = snapshot.report_ready ? 1 : 0;
    copy_analysis(snapshot.analysis, result.analysis);
    if (snapshot.report_ready)
        copy_intelligence(snapshot.intelligence, result.intelligence);
    *out = result;
    return DSP_OK;
}


DspError dsp_track_scan_build_adaptive_eq_plan(
    const DspTrackScanSession* session,
    const DspAdaptiveEqRequest* request,
    DspAdaptiveEqPlan* out) {
    if (!session || !request || !out ||
        request->detected_device_kind > DSP_OUTPUT_DEVICE_CUSTOM ||
        request->manual_device_kind > DSP_OUTPUT_DEVICE_CUSTOM ||
        static_cast<uint32_t>(request->mode) >
            static_cast<uint32_t>(DSP_ADAPTIVE_EQ_CUSTOM) ||
        (request->has_manual_override != 0 &&
         request->has_manual_override != 1) ||
        (request->enabled != 0 && request->enabled != 1))
        return DSP_ERR_INVALID_ARG;

    const dsp::TrackScanSnapshot snapshot = session->implementation.snapshot();
    if (!snapshot.report_ready ||
        snapshot.state != dsp::TrackScanState::Completed)
        return DSP_ERR_INVALID_ARG;

    dsp::AdaptiveEqRequest planner_request{};
    const auto& a = snapshot.analysis;
    planner_request.analysis.duration_seconds = a.duration_seconds;
    planner_request.analysis.active_seconds = a.active_seconds;
    planner_request.analysis.integrated_rms_db = a.integrated_rms_db;
    planner_request.analysis.bass_rms_db = a.bass_rms_db;
    planner_request.analysis.bass_prominence_db = a.bass_prominence_db;
    for (std::size_t i = 0; i < 8; ++i)
        planner_request.analysis.band_prominence_db[i] = a.band_prominence_db[i];
    planner_request.analysis.spectral_confidence = a.spectral_confidence;
    planner_request.analysis.required_sample_peak_reduction_db =
        a.required_sample_peak_reduction_db;
    planner_request.analysis.required_true_peak_reduction_db =
        a.required_true_peak_reduction_db;

    dsp::OutputDeviceRequest device{};
    device.detected_kind = static_cast<dsp::OutputDeviceKind>(
        request->detected_device_kind);
    device.detection_confidence = request->detection_confidence;
    device.has_manual_override = request->has_manual_override != 0;
    device.manual_kind = static_cast<dsp::OutputDeviceKind>(
        request->manual_device_kind);
    device.route_identity = request->route_identity;
    device.calibration.valid = request->calibration.valid != 0;
    device.calibration.confidence = request->calibration.confidence;
    device.calibration.measurement_count = request->calibration.measurement_count;
    device.calibration.route_identity = request->calibration.route_identity;
    for (std::size_t i = 0; i < 8; ++i)
        device.calibration.correction_db[i] = request->calibration.correction_db[i];
    planner_request.device = dsp::OutputDeviceIntelligence::resolve(device);

    planner_request.mode = static_cast<dsp::AdaptiveEqMode>(request->mode);
    planner_request.available_headroom_db = request->available_headroom_db;
    planner_request.safety_margin_db = request->safety_margin_db;
    for (std::size_t i = 0; i < 3; ++i)
        planner_request.custom_priority[i] = request->custom_priority[i];
    planner_request.listener_preferences.bass_db =
        request->listener_preferences.bass_db;
    planner_request.listener_preferences.mids_db =
        request->listener_preferences.mids_db;
    planner_request.listener_preferences.treble_db =
        request->listener_preferences.treble_db;
    planner_request.listener_preferences.loudness_db =
        request->listener_preferences.loudness_db;
    planner_request.listener_preferences.confidence =
        request->listener_preferences.confidence;
    planner_request.listener_preferences.observations =
        request->listener_preferences.observations;
    planner_request.enabled = request->enabled != 0;

    const dsp::AdaptiveEqPlan plan =
        dsp::AdaptiveEqPlanner::plan(planner_request);
    DspAdaptiveEqPlan result{};
    result.band_count = static_cast<uint32_t>(plan.band_count);
    result.confidence = plan.confidence;
    result.positive_gain_sum_db = plan.positive_gain_sum_db;
    result.available_boost_budget_db = plan.available_boost_budget_db;
    result.status = plan.status;
    result.valid = plan.valid ? 1 : 0;
    for (std::size_t i = 0; i < plan.band_count; ++i) {
        result.center_hz[i] = plan.center_hz[i];
        result.gain_db[i] = plan.gain_db[i];
    }
    *out = result;
    return DSP_OK;
}

} // extern "C"
