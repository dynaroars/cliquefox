#pragma once

// Reward the decision if the search reaches fewer conflicts within 16 moves.
struct Perturb {
    struct Arm { unsigned trials = 0, wins = 0; };
#if POLICY == 5
    static Arm samples[16][2];
    ~Perturb() {
        for (int i = 0; i < 16; ++i)
            for (int j = 0; j < 2; ++j) {
                samples[i][j].trials += table[i][j].trials;
                samples[i][j].wins += table[i][j].wins;
            }
    }
#endif
    Arm table[16][2];
    int state = 0;
    bool dense;
    FastRng random;
    int action = 0, initial = 0, minimum = 0;
    std::uint64_t due = 0, improved = 0;
    std::size_t best = 0;

    Perturb(FastRng rng, const Graph& graph) : random(rng) {
        random.next();
        const auto edges2 = std::accumulate(graph.degree.begin(), graph.degree.end(), 0LL);
        dense = edges2 >= .89 * graph.n * (graph.n - 1);
    }

    void observe(std::uint64_t step, int conflicts, std::size_t size) {
        if (size > best) {
            improved = step;
            best = size;
        }
#ifdef PERIOD
        return;
#endif
        if (POLICY == 4) return;
        if (!due) return;
        minimum = std::min(minimum, conflicts);
        if (step < due && conflicts) return;
        auto& arms = table[state];
        ++arms[action].trials;
        arms[action].wins += minimum < initial;
        due = 0;
    }

    bool reverse(std::uint64_t step, int conflicts, bool recent, bool busier) {
#ifdef PERIOD
        static_assert(PERIOD > 0);
        return step % PERIOD == 0 && step - improved >= 512;
#endif
        if ((step & 63) || step - improved < 512) return false;
        initial = minimum = conflicts;
        due = step + 16;
        if (POLICY >= 3)
            state = 8 * dense + 4 * (conflicts <= 4) + 2 * recent + busier;
        auto& arms = table[state];
#if POLICY == 4
        static constexpr bool actions[] = {
#include "actions.hpp"
        };
        static_assert(sizeof(actions) / sizeof(bool) == 16);
        return actions[state];
#endif
        if (POLICY == 1 || POLICY == 5) {
            action = random.index(2);
        } else {
            const double bonus = 0.5 * std::log(2.0 + arms[0].trials + arms[1].trials);
            auto score = [&](const Arm& a) {
                return a.trials ? double(a.wins) / a.trials + std::sqrt(bonus / a.trials) : 2e9;
            };
            action = score(arms[1]) > score(arms[0]);
        }
        return action;
    }
};

#if POLICY == 5
Perturb::Arm Perturb::samples[16][2];
#endif
