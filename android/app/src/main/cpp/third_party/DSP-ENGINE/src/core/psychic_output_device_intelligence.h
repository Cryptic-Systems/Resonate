#pragma once
/*
 * Host-side output-device policy model.
 *
 * This header does not probe hardware or claim that a device name describes
 * its acoustic response. Hosts supply a route classification and confidence;
 * an explicit user selection always takes precedence. Calibration is accepted
 * only as measured, bounded data. No callback or public C ABI dependency.
 */
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace dsp {

// Host-supplied route evidence. A display/product name is deliberately not
// sufficient to classify a route: Android can report car-branded Bluetooth
// devices, speakers, headsets and generic A2DP endpoints under similar names.
enum class HostFormFactor : uint8_t { Unknown = 0, Phone, Tablet, Laptop, Desktop };
enum class RouteTransport : uint8_t { Unknown = 0, BuiltIn, Wired, Bluetooth, Usb, Network };
enum class RouteUsage : uint8_t { Media = 0, Communications, ExplicitCarAudio };

struct OutputRouteEvidence {
    HostFormFactor host = HostFormFactor::Unknown;
    RouteTransport transport = RouteTransport::Unknown;
    RouteUsage usage = RouteUsage::Media;
    bool output_is_sink = true;
    bool has_media_capability = true;
};

enum class OutputDeviceKind : uint8_t {
    Unknown = 0,
    PhoneSpeaker,
    TabletSpeaker,
    LaptopSpeaker,
    Headphones,
    WiredHeadphones,
    BluetoothHeadphones,
    UsbDac,
    CarAudio,
    HomeStereo,
    Custom
};

struct DeviceAcousticCalibration {
    // Measured per-band correction in dB for the same eight bands used by the
    // track scanner. These are measurement-derived corrections, not presets.
    std::array<float, 8> correction_db{};
    float confidence = 0.f;
    uint32_t measurement_count = 0;
    // Opaque host-owned identity for the output route measured. Zero is invalid
    // for application: it cannot prove that a calibration belongs to a route.
    uint64_t route_identity = 0;
    bool valid = false;
};

struct OutputDeviceRequest {
    OutputDeviceKind detected_kind = OutputDeviceKind::Unknown;
    float detection_confidence = 0.f;
    bool has_manual_override = false;
    OutputDeviceKind manual_kind = OutputDeviceKind::Unknown;
    DeviceAcousticCalibration calibration{};
    // Stable, opaque identity for the currently selected output route.
    uint64_t route_identity = 0;
};

struct OutputDeviceProfile {
    OutputDeviceKind kind = OutputDeviceKind::Unknown;
    float classification_confidence = 0.f;
    // Conservative policy ceilings, not measured speaker specifications.
    float max_bass_enhancement_db = 0.f;
    float max_total_adaptive_boost_db = 0.f;
    float bass_protection_start_hz = 120.f;
    bool manually_selected = false;
    bool acoustically_calibrated = false;
    float calibration_confidence = 0.f;
    std::array<float, 8> acoustic_correction_db{};
    uint64_t route_identity = 0;
    uint64_t calibration_route_identity = 0;
    bool calibration_rejected = false;
};

class OutputDeviceIntelligence {
public:
    // Convert platform route metadata into the portable policy model. Product
    // names are intentionally excluded: Bluetooth transport alone is never
    // evidence that a route is a car system.
    static OutputDeviceProfile classify_route(
        const OutputRouteEvidence& evidence) noexcept {
        OutputDeviceRequest request{};
        if (!evidence.output_is_sink || !evidence.has_media_capability)
            return resolve(request);

        OutputDeviceKind kind = OutputDeviceKind::Unknown;
        float confidence = 0.f;

        if (evidence.usage == RouteUsage::ExplicitCarAudio) {
            kind = OutputDeviceKind::CarAudio;
            confidence = 0.98f;
        } else if (evidence.usage == RouteUsage::Communications) {
            // Communication routes can be earpieces/headsets; do not infer
            // a media speaker profile from them.
            return resolve(request);
        } else {
            switch (evidence.transport) {
            case RouteTransport::BuiltIn:
                switch (evidence.host) {
                case HostFormFactor::Phone:
                    kind = OutputDeviceKind::PhoneSpeaker;
                    confidence = 0.99f;
                    break;
                case HostFormFactor::Tablet:
                    kind = OutputDeviceKind::TabletSpeaker;
                    confidence = 0.98f;
                    break;
                case HostFormFactor::Laptop:
                case HostFormFactor::Desktop:
                    kind = OutputDeviceKind::LaptopSpeaker;
                    confidence = 0.95f;
                    break;
                case HostFormFactor::Unknown:
                default:
                    return resolve(request);
                }
                break;
            case RouteTransport::Wired:
                kind = OutputDeviceKind::WiredHeadphones;
                confidence = 0.98f;
                break;
            case RouteTransport::Bluetooth:
                kind = OutputDeviceKind::BluetoothHeadphones;
                confidence = 0.90f;
                break;
            case RouteTransport::Usb:
                kind = OutputDeviceKind::UsbDac;
                confidence = 0.95f;
                break;
            case RouteTransport::Network:
            case RouteTransport::Unknown:
            default:
                return resolve(request);
            }
        }

        request.detected_kind = kind;
        request.detection_confidence = confidence;
        return resolve(request);
    }

    static OutputDeviceProfile resolve(
        const OutputDeviceRequest& request) noexcept {
        const bool manual = request.has_manual_override &&
                            request.manual_kind != OutputDeviceKind::Unknown;
        const OutputDeviceKind kind = manual ? request.manual_kind
                                             : request.detected_kind;
        OutputDeviceProfile out = policy_for(kind);
        out.manually_selected = manual;
        out.classification_confidence = manual ? 1.f
            : clamp_finite(request.detection_confidence, 0.f, 1.f, 0.f);

        // Low-confidence or unknown route classification falls back to the
        // conservative unknown policy rather than guessing from device names.
        if (!manual && (kind == OutputDeviceKind::Unknown ||
                        out.classification_confidence < kMinimumRouteConfidence)) {
            out = policy_for(OutputDeviceKind::Unknown);
            out.classification_confidence = 0.f;
        }
        out.manually_selected = manual;
        out.route_identity = request.route_identity;

        bool calibration_supplied = request.calibration.valid ||
            request.calibration.measurement_count != 0 ||
            request.calibration.confidence != 0.f ||
            request.calibration.route_identity != 0;
        for (float correction : request.calibration.correction_db)
            calibration_supplied = calibration_supplied || correction != 0.f;
        out.calibration_route_identity = request.calibration.route_identity;
        const bool calibration_matches_route =
            request.route_identity != 0 &&
            request.calibration.route_identity == request.route_identity;
        if (valid_calibration(request.calibration) && calibration_matches_route) {
            out.acoustically_calibrated = true;
            out.calibration_confidence = request.calibration.confidence;
            out.acoustic_correction_db = request.calibration.correction_db;
        } else if (calibration_supplied) {
            // Stale, unbound, or malformed calibration is ignored as a whole.
            out.calibration_rejected = true;
        }
        return out;
    }

    static bool valid_calibration(
        const DeviceAcousticCalibration& calibration) noexcept {
        if (!calibration.valid || calibration.measurement_count < 3 ||
            !std::isfinite(calibration.confidence) ||
            calibration.confidence < 0.5f || calibration.confidence > 1.f)
            return false;
        for (float correction : calibration.correction_db) {
            if (!std::isfinite(correction) || correction < -12.f ||
                correction > 12.f) return false;
        }
        return true;
    }

    static const char* kind_name(OutputDeviceKind kind) noexcept {
        switch (kind) {
        case OutputDeviceKind::Unknown: return "unknown";
        case OutputDeviceKind::PhoneSpeaker: return "phone_speaker";
        case OutputDeviceKind::TabletSpeaker: return "tablet_speaker";
        case OutputDeviceKind::LaptopSpeaker: return "laptop_speaker";
        case OutputDeviceKind::Headphones: return "headphones";
        case OutputDeviceKind::WiredHeadphones: return "wired_headphones";
        case OutputDeviceKind::BluetoothHeadphones: return "bluetooth_headphones";
        case OutputDeviceKind::UsbDac: return "usb_dac";
        case OutputDeviceKind::CarAudio: return "car_audio";
        case OutputDeviceKind::HomeStereo: return "home_stereo";
        case OutputDeviceKind::Custom: return "custom";
        }
        return "unknown";
    }

private:
    static constexpr float kMinimumRouteConfidence = 0.65f;

    static float clamp_finite(float value, float low, float high,
                              float fallback) noexcept {
        if (!std::isfinite(value)) return fallback;
        return std::max(low, std::min(high, value));
    }

    static OutputDeviceProfile policy_for(OutputDeviceKind kind) noexcept {
        OutputDeviceProfile p{};
        p.kind = kind;
        // Values are conservative enhancement-policy ceilings only. They do
        // not represent frequency-response measurements or safe SPL limits.
        switch (kind) {
        case OutputDeviceKind::PhoneSpeaker:
            p.max_bass_enhancement_db = 0.5f;
            p.max_total_adaptive_boost_db = 1.f;
            p.bass_protection_start_hz = 150.f;
            break;
        case OutputDeviceKind::TabletSpeaker:
            p.max_bass_enhancement_db = 1.f;
            p.max_total_adaptive_boost_db = 1.5f;
            p.bass_protection_start_hz = 120.f;
            break;
        case OutputDeviceKind::LaptopSpeaker:
            p.max_bass_enhancement_db = 1.f;
            p.max_total_adaptive_boost_db = 1.5f;
            p.bass_protection_start_hz = 110.f;
            break;
        case OutputDeviceKind::Headphones:
        case OutputDeviceKind::WiredHeadphones:
        case OutputDeviceKind::BluetoothHeadphones:
            p.max_bass_enhancement_db = 3.f;
            p.max_total_adaptive_boost_db = 3.f;
            p.bass_protection_start_hz = 45.f;
            break;
        case OutputDeviceKind::UsbDac:
            p.max_bass_enhancement_db = 2.f;
            p.max_total_adaptive_boost_db = 2.f;
            p.bass_protection_start_hz = 45.f;
            break;
        case OutputDeviceKind::CarAudio:
            p.max_bass_enhancement_db = 2.f;
            p.max_total_adaptive_boost_db = 2.f;
            p.bass_protection_start_hz = 55.f;
            break;
        case OutputDeviceKind::HomeStereo:
            p.max_bass_enhancement_db = 2.f;
            p.max_total_adaptive_boost_db = 2.f;
            p.bass_protection_start_hz = 40.f;
            break;
        case OutputDeviceKind::Custom:
            p.max_bass_enhancement_db = 0.f;
            p.max_total_adaptive_boost_db = 0.f;
            p.bass_protection_start_hz = 120.f;
            break;
        case OutputDeviceKind::Unknown:
        default:
            p.kind = OutputDeviceKind::Unknown;
            p.max_bass_enhancement_db = 0.f;
            p.max_total_adaptive_boost_db = 0.f;
            p.bass_protection_start_hz = 120.f;
            break;
        }
        return p;
    }
};

} // namespace dsp
