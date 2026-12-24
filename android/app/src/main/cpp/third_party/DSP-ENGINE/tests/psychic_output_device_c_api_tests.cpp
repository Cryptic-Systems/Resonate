#include "dsp_engine.h"

#include <cassert>
#include <cmath>
#include <cstdint>

int main() {
    DspOutputRouteProfile profile{};

    // The public C boundary must reject missing arguments and out-of-range
    // enum values instead of silently classifying malformed platform data.
    assert(dsp_classify_output_route(nullptr, &profile) == DSP_ERR_INVALID_ARG);

    DspOutputRouteEvidence evidence{};
    assert(dsp_classify_output_route(&evidence, nullptr) == DSP_ERR_INVALID_ARG);

    evidence.host_form_factor = DSP_HOST_FORM_FACTOR_DESKTOP + 1u;
    assert(dsp_classify_output_route(&evidence, &profile) == DSP_ERR_INVALID_ARG);

    evidence = DspOutputRouteEvidence{};
    evidence.host_form_factor = DSP_HOST_FORM_FACTOR_PHONE;
    evidence.transport = DSP_ROUTE_TRANSPORT_BUILT_IN;
    evidence.usage = DSP_ROUTE_USAGE_MEDIA;
    evidence.output_is_sink = 1;
    evidence.has_media_capability = 1;
    evidence.route_identity = UINT64_C(0x1234ABCD);

    assert(dsp_classify_output_route(&evidence, &profile) == DSP_OK);
    assert(profile.kind == DSP_OUTPUT_DEVICE_PHONE_SPEAKER);
    assert(std::isfinite(profile.classification_confidence));
    assert(profile.classification_confidence >= 0.95f);
    assert(profile.route_identity == evidence.route_identity);

    evidence.transport = DSP_ROUTE_TRANSPORT_BLUETOOTH;
    evidence.usage = DSP_ROUTE_USAGE_MEDIA;
    assert(dsp_classify_output_route(&evidence, &profile) == DSP_OK);
    assert(profile.kind == DSP_OUTPUT_DEVICE_BLUETOOTH_HEADPHONES);
    assert(profile.route_identity == evidence.route_identity);

    evidence.output_is_sink = 0;
    assert(dsp_classify_output_route(&evidence, &profile) == DSP_OK);
    assert(profile.kind == DSP_OUTPUT_DEVICE_UNKNOWN);
    assert(profile.max_bass_enhancement_db == 0.0f);
    assert(profile.max_total_adaptive_boost_db == 0.0f);
    return 0;
}
