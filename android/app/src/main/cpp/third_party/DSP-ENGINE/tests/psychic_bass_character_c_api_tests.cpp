#include "dsp_engine.h"
#include <cassert>
#include <cmath>

int main() {
    DspBassCharacterReport report{};
    DspTrackAnalysisSummary analysis{};

    assert(dsp_bass_character_classify(nullptr, &report) == DSP_ERR_INVALID_ARG);
    assert(dsp_bass_character_classify(&analysis, nullptr) == DSP_ERR_INVALID_ARG);

    analysis.duration_seconds = 180.0;
    analysis.active_seconds = 170.0;
    analysis.spectral_confidence = 0.95f;
    analysis.crest_p90_db = 8.0f;
    analysis.high_crest_seconds_ratio = 0.03f;
    const float deep[8] = {-8.f, -6.f, -18.f, -20.f, -24.f, -28.f, -30.f, -32.f};
    for (unsigned i = 0; i < 8; ++i) analysis.band_prominence_db[i] = deep[i];

    assert(dsp_bass_character_classify(&analysis, &report) == DSP_OK);
    assert(report.sufficient_data == 1);
    assert(report.character == DSP_BASS_CHARACTER_DEEP_SUB_DOMINANT);
    assert(report.confidence >= 0.6f);
    assert((report.evidence & 1u) != 0u);
    assert(std::isfinite(report.deep_band_prominence_db));

    // A low-confidence scan is reported as indeterminate, never forced into
    // a class simply because its numeric features happen to resemble one.
    analysis.spectral_confidence = 0.4f;
    assert(dsp_bass_character_classify(&analysis, &report) == DSP_OK);
    assert(report.character == DSP_BASS_CHARACTER_INDETERMINATE);
    assert(report.sufficient_data == 0);
    return 0;
}
