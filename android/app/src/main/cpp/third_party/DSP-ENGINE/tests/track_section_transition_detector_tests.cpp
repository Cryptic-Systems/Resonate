#include "core/track_section_transition_detector.h"
#include <array>
using namespace dsp;
int main(){
 TrackSectionTransitionDetector d;std::array<float,8> a{{-30,-28,-25,-24,-25,-28,-30,-32}};
 auto first=d.update(-20.f,a,.1);if(!first.valid||first.transition!=0)return 1;
 auto quiet=d.update(-20.f,a,.1);if(!quiet.valid||quiet.transition!=0)return 2;
 auto changed=a;for(auto& v:changed)v+=5.f;
 auto one=d.update(-16.f,changed,.1);if(!one.valid||one.transition!=0)return 3;
 auto two=d.update(-16.f,changed,.1);if(!two.valid||two.transition!=1||two.confidence<=0.f)return 4;
 auto held=d.update(-16.f,changed,.1);if(!held.valid||held.transition!=1)return 5;
 // A falling section is detected after cooldown and two consistent cues.
 for(int i=0;i<20;++i)d.update(-16.f,changed,.1);
 auto lower=changed;for(auto& v:lower)v-=5.f;
 d.update(-20.f,lower,.1);
 auto falling=d.update(-20.f,lower,.1);
 if(!falling.valid||falling.transition!=2||falling.confidence<=0.f)return 6;
 auto invalid=d.update(-20.f,lower,-.1);if(invalid.valid)return 7;
 lower[0]=NAN;if(d.update(-20.f,lower,.1).valid)return 8;
 d.reset();auto reset=d.update(-20.f,a,.1);if(!reset.valid||reset.transition!=0)return 9;
 return 0;
}
