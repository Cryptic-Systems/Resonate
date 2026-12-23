#include "core/psychic_output_device_intelligence.h"
#include <cassert>
#include <cmath>
#include <limits>

using namespace dsp;

int main() {
    // Route classification must use transport and host form factor, not a
    // Bluetooth device's display name. Car classification requires explicit
    // route usage evidence.
    OutputRouteEvidence route{};
    route.host = HostFormFactor::Phone;
    route.transport = RouteTransport::BuiltIn;
    auto built_in_phone = OutputDeviceIntelligence::classify_route(route);
    assert(built_in_phone.kind == OutputDeviceKind::PhoneSpeaker);
    assert(built_in_phone.classification_confidence >= 0.95f);

    route.transport = RouteTransport::Bluetooth;
    auto bluetooth = OutputDeviceIntelligence::classify_route(route);
    assert(bluetooth.kind == OutputDeviceKind::BluetoothHeadphones);

    route.usage = RouteUsage::ExplicitCarAudio;
    auto explicit_car = OutputDeviceIntelligence::classify_route(route);
    assert(explicit_car.kind == OutputDeviceKind::CarAudio);

    route.usage = RouteUsage::Media;
    route.transport = RouteTransport::BuiltIn;
    route.host = HostFormFactor::Phone;
    auto phone_never_laptop = OutputDeviceIntelligence::classify_route(route);
    assert(phone_never_laptop.kind != OutputDeviceKind::LaptopSpeaker);

    route.output_is_sink = false;
    auto invalid_route = OutputDeviceIntelligence::classify_route(route);
    assert(invalid_route.kind == OutputDeviceKind::Unknown);

    OutputDeviceRequest request{};
    auto unknown = OutputDeviceIntelligence::resolve(request);
    assert(unknown.kind == OutputDeviceKind::Unknown);
    assert(unknown.max_bass_enhancement_db == 0.f);
    assert(unknown.max_total_adaptive_boost_db == 0.f);

    request.detected_kind = OutputDeviceKind::PhoneSpeaker;
    request.detection_confidence = 0.9f;
    auto phone = OutputDeviceIntelligence::resolve(request);
    assert(phone.kind == OutputDeviceKind::PhoneSpeaker);
    assert(phone.classification_confidence == 0.9f);
    assert(phone.max_bass_enhancement_db < 1.f);
    assert(phone.bass_protection_start_hz > 100.f);

    // An uncertain automatic classification must fail closed.
    request.detection_confidence = 0.4f;
    auto uncertain = OutputDeviceIntelligence::resolve(request);
    assert(uncertain.kind == OutputDeviceKind::Unknown);
    assert(uncertain.max_total_adaptive_boost_db == 0.f);

    // Manual selection overrides uncertain route classification.
    request.has_manual_override = true;
    request.manual_kind = OutputDeviceKind::WiredHeadphones;
    auto manual = OutputDeviceIntelligence::resolve(request);
    assert(manual.kind == OutputDeviceKind::WiredHeadphones);
    assert(manual.manually_selected);
    assert(manual.classification_confidence == 1.f);
    assert(manual.max_bass_enhancement_db > phone.max_bass_enhancement_db);

    DeviceAcousticCalibration calibration{};
    calibration.valid = true;
    calibration.measurement_count = 5;
    calibration.confidence = 0.85f;
    calibration.correction_db = {{-2.f, -1.f, 0.f, 1.f, 2.f, 1.f, 0.f, -1.f}};
    request.route_identity = 0xA11CEu;
    calibration.route_identity = 0xA11CEu;
    request.calibration = calibration;
    auto calibrated = OutputDeviceIntelligence::resolve(request);
    assert(calibrated.acoustically_calibrated);
    assert(calibrated.calibration_confidence == 0.85f);
    assert(calibrated.acoustic_correction_db[0] == -2.f);

    // A calibration measured on a different route is rejected, not reused.
    request.route_identity = 0; // missing identity must fail closed too
    auto unbound_route = OutputDeviceIntelligence::resolve(request);
    assert(!unbound_route.acoustically_calibrated);
    assert(unbound_route.calibration_rejected);
    request.route_identity = 0xBEEFu;
    auto stale_route = OutputDeviceIntelligence::resolve(request);
    assert(!stale_route.acoustically_calibrated);
    assert(stale_route.calibration_rejected);
    assert(stale_route.acoustic_correction_db[0] == 0.f);
    request.route_identity = 0xA11CEu;

    // Bad measurements are rejected as a whole; no partial calibration leaks.
    request.calibration.correction_db[3] =
        std::numeric_limits<float>::quiet_NaN();
    auto rejected = OutputDeviceIntelligence::resolve(request);
    assert(!rejected.acoustically_calibrated);
    assert(rejected.acoustic_correction_db[0] == 0.f);

    request.calibration = calibration;
    request.calibration.measurement_count = 2;
    assert(!OutputDeviceIntelligence::valid_calibration(request.calibration));

    // Partially populated calibration data is reported as rejected too.
    request.calibration = DeviceAcousticCalibration{};
    request.calibration.route_identity = 0xA11CEu;
    auto partial_calibration = OutputDeviceIntelligence::resolve(request);
    assert(!partial_calibration.acoustically_calibrated);
    assert(partial_calibration.calibration_rejected);

    assert(std::isfinite(calibrated.max_total_adaptive_boost_db));
    return 0;
}
