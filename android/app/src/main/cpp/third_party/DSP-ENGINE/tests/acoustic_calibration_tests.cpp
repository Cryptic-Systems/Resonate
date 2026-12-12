#include "core/acoustic_calibration.h"

#include <array>
#include <cmath>
#include <cstdint>
#include <limits>

int main() {
    dsp::AcousticCalibrationSession session;
    dsp::AcousticCalibrationMeasurement measurement{};
    measurement.measured_band_db.fill(-10.f);
    measurement.confidence = 0.9f;

    // A route identity is mandatory.
    measurement.route_identity = 0;
    if (session.add_measurement(measurement)) return 1;
    if (session.measurement_count() != 0) return 2;

    // NaN must be rejected under strict floating-point semantics.
    measurement.route_identity = 7;
    measurement.measured_band_db[2] = std::numeric_limits<float>::quiet_NaN();
    if (session.add_measurement(measurement)) return 3;
    if (session.measurement_count() != 0) return 4;

    // Restore valid bands, then reject insufficient confidence.
    measurement.measured_band_db.fill(-10.f);
    measurement.confidence = 0.49f;
    if (session.add_measurement(measurement)) return 5;
    if (session.measurement_count() != 0) return 6;

    // A valid measurement is accepted, while a route change is not.
    measurement.confidence = 0.9f;
    if (!session.add_measurement(measurement)) return 7;
    measurement.route_identity = 8;
    if (session.add_measurement(measurement)) return 8;
    if (session.measurement_count() != 1) return 9;

    dsp::DeviceAcousticCalibration output{};
    const std::array<float, 8> target{};
    if (session.finalize(target, 8, output)) return 10;
    return 0;
}
