#include "core/psychic_bass_character_intelligence.h"
#include <cmath>
using namespace dsp;

static TrackAnalysisSummary base() {
    TrackAnalysisSummary s{};
    s.duration_seconds=180.0; s.active_seconds=170.0;
    s.spectral_confidence=.95f; s.crest_p90_db=8.f;
    s.high_crest_seconds_ratio=.03f;
    s.band_prominence_db={{-8.f,-6.f,-18.f,-20.f,-24.f,-28.f,-30.f,-32.f}};
    return s;
}
int main() {
    auto s=base();
    auto r=BassCharacterIntelligence::classify(s);
    if(!r.sufficient_data || r.character!=BassCharacter::DeepSubDominant ||
       r.confidence<.6f || !(r.evidence&kBassEvidenceDeepBand)) return 1;

    s=base(); s.band_prominence_db={{-24.f,-22.f,-7.f,-5.f,-16.f,-20.f,-24.f,-28.f}};
    r=BassCharacterIntelligence::classify(s);
    if(r.character!=BassCharacter::UpperBassDominant ||
       !(r.evidence&kBassEvidenceUpperBand)) return 2;

    s=base(); s.band_prominence_db={{-18.f,-17.f,-17.f,-18.f,-19.f,-20.f,-21.f,-22.f}};
    s.crest_p90_db=16.f; s.high_crest_seconds_ratio=.24f;
    r=BassCharacterIntelligence::classify(s);
    if(r.character!=BassCharacter::TransientWeighted ||
       (r.evidence&(kBassEvidenceHighCrest|kBassEvidenceRecurringCrests)) !=
       (kBassEvidenceHighCrest|kBassEvidenceRecurringCrests)) return 3;

    s=base(); s.band_prominence_db={{-8.f,-8.f,-9.f,-9.f,-10.f,-10.f,-11.f,-11.f}};
    r=BassCharacterIntelligence::classify(s);
    if(r.character!=BassCharacter::BroadOrBalanced) return 4;

    s=base(); s.spectral_confidence=.4f;
    if(BassCharacterIntelligence::classify(s).character!=BassCharacter::Indeterminate) return 5;
    s=base(); s.duration_seconds=4.0;
    if(BassCharacterIntelligence::classify(s).sufficient_data) return 6;
    s=base(); s.band_prominence_db[0]=NAN;
    if(BassCharacterIntelligence::classify(s).sufficient_data) return 7;
    s=base(); s.crest_p90_db=13.f; s.high_crest_seconds_ratio=.02f;
    s.band_prominence_db={{-16.f,-15.f,-16.f,-15.f,-16.f,-15.f,-16.f,-15.f}};
    r=BassCharacterIntelligence::classify(s);
    if(r.character==BassCharacter::TransientWeighted) return 8;
    return 0;
}
