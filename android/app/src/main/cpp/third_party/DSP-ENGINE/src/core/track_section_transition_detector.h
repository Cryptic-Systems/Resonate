#pragma once
/*
 * Fixed-memory structural transition cue detector.
 * Host/background scan only. Detects sustained section-like changes, not
 * musical labels (verse/chorus/drop); never runs in the real-time callback.
 */
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
namespace dsp {
struct TrackSectionCue {
 bool valid=false;
 uint32_t transition=0; // 0 steady, 1 rising, 2 falling
 float confidence=0.f;
 float spectral_novelty_db=0.f;
 float energy_delta_db=0.f;
};
class TrackSectionTransitionDetector {
public:
 void reset() noexcept {
  previous_bands_.fill(-120.f); previous_rms_db_=-120.f;
  initialized_=false; candidate_direction_=0; candidate_streak_=0; candidate_reference_rms_db_=-120.f;
  active_direction_=0; active_remaining_seconds_=0.f; active_confidence_=0.f;
  cooldown_seconds_=0.f;
 }
 TrackSectionCue update(float rms_db,const std::array<float,8>& bands,
                        double duration_seconds) noexcept {
  TrackSectionCue out{};
  if(!std::isfinite(rms_db)||rms_db < -120.f||rms_db>24.f||
     !std::isfinite(duration_seconds)||duration_seconds<=0.0||
     duration_seconds>2.0) return out;
  for(float v:bands) if(!std::isfinite(v)||v < -120.f||v>24.f) return out;
  out.valid=true;
  if(!initialized_) {
   previous_rms_db_=rms_db; previous_bands_=bands; initialized_=true;
   return out;
  }
  float novelty=0.f;
  for(std::size_t i=0;i<bands.size();++i)
   novelty+=std::fabs(bands[i]-previous_bands_[i]);
  novelty/=static_cast<float>(bands.size());
  const float energy_delta=rms_db-previous_rms_db_;
  previous_rms_db_=rms_db; previous_bands_=bands;
  out.spectral_novelty_db=novelty; out.energy_delta_db=energy_delta;

  cooldown_seconds_=std::max(0.f,cooldown_seconds_-static_cast<float>(duration_seconds));
  uint32_t direction=energy_delta>=1.5f?1u:(energy_delta<=-1.5f?2u:0u);
  const bool novel=novelty>=1.75f;
  if(cooldown_seconds_<=0.f) {
   if(candidate_streak_==0u && direction!=0u && novel) {
    candidate_direction_=direction; candidate_streak_=1u;
    candidate_reference_rms_db_=previous_rms_db_ - energy_delta;
   } else if(candidate_streak_>0u) {
    const float sustained_delta=rms_db-candidate_reference_rms_db_;
    const uint32_t sustained_direction=sustained_delta>=1.5f?1u:
                                       (sustained_delta<=-1.5f?2u:0u);
    if(sustained_direction==candidate_direction_ && candidate_direction_!=0u) {
     if(candidate_streak_<3u) ++candidate_streak_;
     if(candidate_streak_>=2u) {
      active_direction_=candidate_direction_;
      active_remaining_seconds_=1.5f;
      active_confidence_=clamp01((novelty+1.75f)/6.f)*
                         clamp01(std::fabs(sustained_delta)/6.f);
      cooldown_seconds_=1.5f;
      candidate_streak_=0u; candidate_direction_=0u;
     }
    } else {
     candidate_streak_=0u; candidate_direction_=0u;
    }
   }
  } else {
   candidate_streak_=0u; candidate_direction_=0u;
  }
  if(active_remaining_seconds_>0.f) {
   out.transition=active_direction_;
   out.confidence=active_confidence_;
   active_remaining_seconds_=std::max(0.f,active_remaining_seconds_-
      static_cast<float>(duration_seconds));
   if(active_remaining_seconds_<=0.f) active_direction_=0u;
  }
  return out;
 }
private:
 static float clamp01(float v) noexcept {return std::max(0.f,std::min(1.f,v));}
 std::array<float,8> previous_bands_{};
 float previous_rms_db_=-120.f,candidate_reference_rms_db_=-120.f;
 bool initialized_=false;
 uint32_t candidate_direction_=0,candidate_streak_=0,active_direction_=0;
 float active_remaining_seconds_=0.f,active_confidence_=0.f,cooldown_seconds_=0.f;
};
} // namespace dsp
