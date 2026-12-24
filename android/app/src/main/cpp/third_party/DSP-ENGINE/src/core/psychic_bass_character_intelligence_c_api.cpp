#include "dsp_engine.h"
#include "core/psychic_bass_character_intelligence.h"

extern "C" DspError dsp_bass_character_classify(
    const DspTrackAnalysisSummary* input,
    DspBassCharacterReport* out) {
    if (!input || !out) return DSP_ERR_INVALID_ARG;

    dsp::TrackAnalysisSummary analysis{};
    analysis.duration_seconds = input->duration_seconds;
    analysis.active_seconds = input->active_seconds;
    analysis.spectral_confidence = input->spectral_confidence;
    analysis.crest_p90_db = input->crest_p90_db;
    analysis.high_crest_seconds_ratio = input->high_crest_seconds_ratio;
    for (unsigned i = 0; i < 8; ++i)
        analysis.band_prominence_db[i] = input->band_prominence_db[i];

    const dsp::BassCharacterReport report =
        dsp::BassCharacterIntelligence::classify(analysis);

    DspBassCharacterReport result{};
    result.character = static_cast<uint32_t>(report.character);
    result.confidence = report.confidence;
    result.deep_band_prominence_db = report.deep_band_prominence_db;
    result.upper_bass_prominence_db = report.upper_bass_prominence_db;
    result.spectral_separation_db = report.spectral_separation_db;
    result.crest_p90_db = report.crest_p90_db;
    result.high_crest_seconds_ratio = report.high_crest_seconds_ratio;
    result.evidence = report.evidence;
    result.sufficient_data = report.sufficient_data ? 1 : 0;
    *out = result;
    return DSP_OK;
}
