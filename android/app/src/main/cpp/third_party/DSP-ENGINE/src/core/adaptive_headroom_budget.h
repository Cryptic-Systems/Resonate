/*
 * Shared positive-gain allowance for Psychic's independent enhancement stages.
 * Host/control-thread only. Safety reserve is removed before any stage receives
 * budget; weighted allocation prevents bass, EQ, preamp and auto-gain from
 * independently spending the same headroom.
 */
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>

namespace dsp {
enum class HeadroomConsumer : std::size_t {
    AdaptiveEq = 0, BassEnhancement, AutoPreamp, AutoGain, Count
};
struct HeadroomDemand {
    std::array<float, static_cast<std::size_t>(HeadroomConsumer::Count)> requested_db{};
    std::array<float, static_cast<std::size_t>(HeadroomConsumer::Count)> weight{{1.f,1.f,1.f,1.f}};
    float available_headroom_db = 0.f;
    float required_peak_reduction_db = 0.f;
    float safety_margin_db = 1.f;
};
struct HeadroomAllocation {
    std::array<float, static_cast<std::size_t>(HeadroomConsumer::Count)> granted_db{};
    float total_available_db = 0.f;
    float reserved_peak_reduction_db = 0.f;
    float reserved_safety_margin_db = 0.f;
    float remaining_db = 0.f;
    float total_granted_db = 0.f;
};
class UnifiedHeadroomAllocator {
public:
    static HeadroomAllocation allocate(const HeadroomDemand& d) noexcept {
        HeadroomAllocation out{};
        const auto clamp = [](float v, float lo, float hi) {
            return std::isfinite(v) ? std::max(lo, std::min(hi, v)) : lo;
        };
        out.total_available_db = clamp(d.available_headroom_db, 0.f, 48.f);
        out.reserved_peak_reduction_db = clamp(d.required_peak_reduction_db, 0.f, 48.f);
        out.reserved_safety_margin_db = clamp(d.safety_margin_db, 0.f, 12.f);
        float pool = std::max(0.f, out.total_available_db -
            out.reserved_peak_reduction_db - out.reserved_safety_margin_db);
        out.remaining_db = pool;
        std::array<float, static_cast<std::size_t>(HeadroomConsumer::Count)> demand{};
        std::array<float, static_cast<std::size_t>(HeadroomConsumer::Count)> weights{};
        std::array<bool, static_cast<std::size_t>(HeadroomConsumer::Count)> active{};
        for (std::size_t i=0; i<demand.size(); ++i) {
            demand[i] = clamp(d.requested_db[i], 0.f, 24.f);
            weights[i] = clamp(d.weight[i], 0.f, 100.f);
            active[i] = demand[i] > 0.f && weights[i] > 0.f;
        }
        // Weighted water filling redistributes unused shares when a consumer
        // reaches its requested cap. A fixed iteration bound keeps this cheap.
        for (std::size_t pass=0; pass<demand.size() && pool>1.0e-5f; ++pass) {
            float weight_sum=0.f;
            for (std::size_t i=0; i<demand.size(); ++i)
                if (active[i]) weight_sum += weights[i];
            if (weight_sum <= 0.f) break;
            const float pass_pool=pool;
            float granted_this_pass=0.f;
            for (std::size_t i=0; i<demand.size(); ++i) {
                if (!active[i]) continue;
                const float share=pass_pool * weights[i] / weight_sum;
                const float grant=std::min(share, demand[i]-out.granted_db[i]);
                if (grant>0.f) {
                    out.granted_db[i]+=grant;
                    granted_this_pass+=grant;
                }
                if (out.granted_db[i]+1.0e-5f>=demand[i]) active[i]=false;
            }
            pool=std::max(0.f,pool-granted_this_pass);
            if (granted_this_pass<=1.0e-6f) break;
        }
        out.remaining_db=pool;
        for (float grant : out.granted_db) out.total_granted_db+=grant;
        return out;
    }
};
} // namespace dsp
