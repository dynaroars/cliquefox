#include <cassert>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

#define SEEDNET
#define STALLED
#define REPAIR_NET
#define main cliquefox_main
#include "../../../cliquefox/cliquefox.cpp"
#undef main

int main() {
    float largest = 0;
    for (int i = 0; i < 128; ++i) {
        policy::Features x;
        for (auto& v : x) {
            if (std::scanf("%f,", &v) != 1) return 1;
        }
        float target;
        if (std::scanf("%f", &target) != 1) return 1;
        const float error = std::abs(policy::value(x) - target);
        if (!(error < 0.0001f)) return 2;
        largest = std::max(largest, error);
    }
    std::cout << "Maximum score error: " << largest << '\n';

    // Only group 2 is newly blocked by vertex 1. Its tied replacements
    // include one that was previously blocked and now becomes available.
    Groups g;
    g.width = 4;
    g.neighbors = {{1, 2}, {0}, {0}};
    g.forb_bits = {{1, 2, 0, 5, 0, 0, 0, 0}, {}, {}};
    const std::vector<int> choice{0, 0, 0}, cdeg{1, 1, 0};
    const std::vector<std::uint64_t> age{0, 100, 190};
    std::vector<float> scores(12);
    scores[1] = 3;
    scores[8] = -4;
    struct Move { int min_cost; std::uint64_t ties; };
    auto x = policy::features(0, 1, 200, 7, g, choice, cdeg, age, scores,
                              [](int h) { assert(h == 2); return Move{1, 14}; });
    assert((x == policy::Features{3, 7, 1, 4, 0, 0, 10, -4, 1, 2, 1, 2}));
}
