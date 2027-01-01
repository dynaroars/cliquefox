#pragma once

namespace policy {
using Features = std::array<float, 12>;

// Predict the value of moving the conflict to the neighbors blocked by v.
// Read all features before changing the assignment.
template<class Evaluate>
Features features(int g, int v, std::uint64_t step, int conflicts, const Groups& groups,
                  const std::vector<int>& choice, const std::vector<int>& cdeg,
                  const std::vector<std::uint64_t>& age, const std::vector<float>& scores,
                  const Evaluate& evaluate) {
    const int d = groups.width, degree = groups.neighbors[g].size();
    Features x{scores[g*d + v], float(conflicts), float(cdeg[g]), float(d)};
    int remaining = cdeg[g];  // Only neutral moves are considered.
    for (int j = 0; j < degree && remaining; ++j) {
        const int h = groups.neighbors[g][j];
        const auto forbidden = groups.forb_bits[g][v * degree + j];
        if (!(forbidden & (std::uint64_t{1} << choice[h]))) continue;
        --remaining;
        const auto old = groups.forb_bits[g][choice[g] * degree + j];
        const auto move = evaluate(h);
        x[4] += cdeg[h];
        x[5] += (old >> choice[h]) & 1;
        x[6] += std::min<std::uint64_t>(128, step - age[h]);
        x[7] += scores[h*d + choice[h]];
        x[8] += move.min_cost;
        x[9] += popcount(move.ties & ~forbidden);
        x[10] += popcount(move.ties & old & ~forbidden);
        x[11] += popcount(forbidden);
    }
    return x;
}

#ifdef COLLECT_REPAIRS
// Log an unbiased random ordering of a pair of tied moves. Execute the
// first, then let the normal solver continue for the rest of the horizon.
struct Sample {
    static constexpr unsigned horizon = 16;
    unsigned left = 0;
    Features chosen{}, other{};
    int start = 0, sum = 0, best = 0;

    std::uint64_t started = 0;

    void observe(std::uint64_t step, int cost) {
        if (!left) return;
        if (step - started != horizon - left + 1)
            throw std::logic_error("missing or repeated repair observation");
        sum += cost;
        best = std::min(best, cost);
        if (--left && cost) return;
        left = 0;  // Zero is absorbing for a solved assignment.
        const float reward = start - 0.5f * (best + float(sum) / horizon);
        if (std::fwrite(chosen.data(), sizeof(float), chosen.size(), stdout) != chosen.size() ||
            std::fwrite(other.data(), sizeof(float), other.size(), stdout) != other.size() ||
            std::fwrite(&reward, sizeof(float), 1, stdout) != 1)
            throw std::runtime_error("failed to write repair sample");
    }
};
#endif
} // namespace policy

#if !defined(COLLECT_REPAIRS) && !defined(PAIR_CONTROL)
namespace policy {
#include "model.hpp"

inline float value(const Features& x) {
    std::array<float, 16> hidden;
    std::copy_n(bias, 16, hidden.begin());
    for (int k = 0; k < 12; ++k)
        for (int j = 0; j < 16; ++j)
            hidden[j] += x[k] * weights[k * 16 + j];
    float result = intercept[0];
    for (int j = 0; j < 16; ++j)
        result += std::max(0.f, hidden[j]) * output[j];
    return result;
}
} // namespace policy
#endif
