#include "core/track_section_transition_detector.h"

#include <array>
#include <cassert>

int main() {
    dsp::TrackSectionTransitionDetector detector;
    std::array<float, 8> bands{};
    bands.fill(-40.0f);

    const auto first = detector.update(-30.0f, bands, 0.5);
    assert(first.valid);
    assert(first.transition == 0u);

    // A sustained, broadband energy and spectral change is a structural cue,
    // not a semantic section label.
    bands.fill(-37.0f);
    const auto candidate = detector.update(-27.0f, bands, 0.5);
    assert(candidate.valid);
    const auto confirmed = detector.update(-27.0f, bands, 0.5);
    assert(confirmed.valid);
    assert(confirmed.transition == 1u);
    assert(confirmed.confidence > 0.0f);

    const auto invalid = detector.update(-27.0f, bands, 2.1);
    assert(!invalid.valid);

    detector.reset();
    const auto after_reset = detector.update(-30.0f, bands, 0.5);
    assert(after_reset.valid);
    assert(after_reset.transition == 0u);
    return 0;
}
