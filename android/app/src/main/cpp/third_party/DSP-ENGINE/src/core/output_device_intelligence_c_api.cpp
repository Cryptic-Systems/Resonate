#include "dsp_engine.h"
#include "core/psychic_output_device_intelligence.h"

extern "C" DspError dsp_classify_output_route(
    const DspOutputRouteEvidence* input,
    DspOutputRouteProfile* out) {
    if (!input || !out) return DSP_ERR_INVALID_ARG;
    if (input->host_form_factor > DSP_HOST_FORM_FACTOR_DESKTOP ||
        input->transport > DSP_ROUTE_TRANSPORT_NETWORK ||
        input->usage > DSP_ROUTE_USAGE_EXPLICIT_CAR_AUDIO)
        return DSP_ERR_INVALID_ARG;

    dsp::OutputRouteEvidence evidence{};
    evidence.host = static_cast<dsp::HostFormFactor>(input->host_form_factor);
    evidence.transport = static_cast<dsp::RouteTransport>(input->transport);
    evidence.usage = static_cast<dsp::RouteUsage>(input->usage);
    evidence.output_is_sink = input->output_is_sink != 0;
    evidence.has_media_capability = input->has_media_capability != 0;

    const auto profile = dsp::OutputDeviceIntelligence::classify_route(evidence);
    out->kind = static_cast<uint32_t>(profile.kind);
    out->classification_confidence = profile.classification_confidence;
    out->max_bass_enhancement_db = profile.max_bass_enhancement_db;
    out->max_total_adaptive_boost_db = profile.max_total_adaptive_boost_db;
    out->bass_protection_start_hz = profile.bass_protection_start_hz;
    out->route_identity = input->route_identity;
    return DSP_OK;
}
