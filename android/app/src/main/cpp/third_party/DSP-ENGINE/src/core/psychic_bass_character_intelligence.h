#pragma once
/*
 * Evidence-limited bass-character classification from whole-track summaries.
 * Host/control-thread only. This classifies spectral/dynamic character, not
 * instrument identity; it never claims to identify 808s, kicks, or bass guitars.
 */
#include "track_analyzer.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace dsp {

enum class BassCharacter : uint32_t {
    Indeterminate = 0,
    DeepSubDominant,
    UpperBassDominant,
    TransientWeighted,
    BroadOrBalanced
};

enum BassCharacterEvidence : uint32_t {
    kBassEvidenceDeepBand = 1u << 0,
    kBassEvidenceUpperBand = 1u << 1,
    kBassEvidenceHighCrest = 1u << 2,
    kBassEvidenceRecurringCrests = 1u << 3,
    kBassEvidenceBroadSpectrum = 1u << 4
};

struct BassCharacterReport {
    BassCharacter character = BassCharacter::Indeterminate;
    float confidence = 0.f;
    float deep_band_prominence_db = -120.f;
    float upper_bass_prominence_db = -120.f;
    float spectral_separation_db = 0.f;
    float crest_p90_db = 0.f;
    float high_crest_seconds_ratio = 0.f;
    uint32_t evidence = 0;
    bool sufficient_data = false;
};

class BassCharacterIntelligence {
public:
    static BassCharacterReport classify(const TrackAnalysisSummary& s) noexcept {
        BassCharacterReport out{};
        if (!valid(s) || s.active_seconds < 5.0 ||
            s.duration_seconds < 8.0 || s.spectral_confidence < 0.70f)
            return out;

        // Bands are log-spaced 50 Hz through 6.4 kHz. Use energy-domain
        // averaging to avoid allowing one narrow band to dominate the label.
        const float deep = mean_db(s.band_prominence_db, 0, 2);
        const float upper = mean_db(s.band_prominence_db, 2, 4);
        const float broad = mean_db(s.band_prominence_db, 0, 8);
        out.deep_band_prominence_db = deep;
        out.upper_bass_prominence_db = upper;
        out.spectral_separation_db = deep - upper;
        out.crest_p90_db = s.crest_p90_db;
        out.high_crest_seconds_ratio = s.high_crest_seconds_ratio;
        out.sufficient_data = true;

        if (deep >= -10.f && out.spectral_separation_db >= 4.f) {
            out.character = BassCharacter::DeepSubDominant;
            out.evidence |= kBassEvidenceDeepBand;
            out.confidence = clamp01(0.55f + out.spectral_separation_db / 20.f);
        } else if (upper >= -10.f && -out.spectral_separation_db >= 3.5f) {
            out.character = BassCharacter::UpperBassDominant;
            out.evidence |= kBassEvidenceUpperBand;
            out.confidence = clamp01(0.55f - out.spectral_separation_db / 20.f);
        } else if (s.crest_p90_db >= 12.f &&
                   s.high_crest_seconds_ratio >= 0.12f) {
            out.character = BassCharacter::TransientWeighted;
            out.evidence |= kBassEvidenceHighCrest | kBassEvidenceRecurringCrests;
            const float crest_score = clamp01((s.crest_p90_db - 10.f) / 10.f);
            const float density_score = clamp01(s.high_crest_seconds_ratio / 0.30f);
            out.confidence = 0.50f + 0.25f * crest_score + 0.25f * density_score;
        } else if (std::fabs(out.spectral_separation_db) < 3.5f &&
                   broad >= -18.f) {
            out.character = BassCharacter::BroadOrBalanced;
            out.evidence |= kBassEvidenceBroadSpectrum;
            out.confidence = clamp01(0.55f +
                (3.5f - std::fabs(out.spectral_separation_db)) / 10.f);
        } else {
            // Mixed/weak evidence is deliberately not forced into a class.
            return out;
        }
        out.confidence = std::min(0.90f, out.confidence);
        return out;
    }

private:
    static bool valid(const TrackAnalysisSummary& s) noexcept {
        if (!std::isfinite(s.duration_seconds) ||
            !std::isfinite(s.active_seconds) ||
            !std::isfinite(s.spectral_confidence) ||
            !std::isfinite(s.crest_p90_db) ||
            !std::isfinite(s.high_crest_seconds_ratio) ||
            s.duration_seconds < 0.0 || s.active_seconds < 0.0 ||
            s.active_seconds > s.duration_seconds ||
            s.spectral_confidence < 0.f || s.spectral_confidence > 1.f ||
            s.crest_p90_db < 0.f || s.crest_p90_db > 36.f ||
            s.high_crest_seconds_ratio < 0.f ||
            s.high_crest_seconds_ratio > 1.f) return false;
        for (float v : s.band_prominence_db)
            if (!std::isfinite(v) || v < -144.f || v > 144.f) return false;
        return true;
    }
    static float mean_db(const std::array<float, 8>& bands,
                         std::size_t begin, std::size_t end) noexcept {
        double energy = 0.0;
        for (std::size_t i = begin; i < end; ++i)
            energy += std::pow(10.0, static_cast<double>(bands[i]) / 10.0);
        return static_cast<float>(10.0 * std::log10(
            std::max(1.0e-14, energy / static_cast<double>(end - begin))));
    }
    static float clamp01(float v) noexcept {
        return std::max(0.f, std::min(1.f, v));
    }
};

} // namespace dsp
