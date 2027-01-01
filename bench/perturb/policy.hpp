#pragma once

// Reward the decision if the search reaches fewer conflicts within 16 moves.
struct Perturb {
    struct Arm { unsigned trials = 0, wins = 0; };
    Arm arms[2];
    FastRng random;
    int action = 0, initial = 0, minimum = 0;
    std::uint64_t due = 0, improved = 0;
    std::size_t best = 0;

    explicit Perturb(FastRng rng) : random(rng) { random.next(); }

    void observe(std::uint64_t step, int conflicts, std::size_t size) {
        if (size > best) {
            improved = step;
            best = size;
        }
        if (!due) return;
        minimum = std::min(minimum, conflicts);
        if (step < due && conflicts) return;
        ++arms[action].trials;
        arms[action].wins += minimum < initial;
        due = 0;
    }

    bool reverse(std::uint64_t step, int conflicts) {
        if ((step & 63) || step - improved < 512) return false;
        initial = minimum = conflicts;
        due = step + 16;
        if (POLICY == 1) {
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
