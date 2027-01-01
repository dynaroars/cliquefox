#pragma once
#include <array>

namespace seednet {
#include "weights.hpp"

using Row = std::array<float, 32>;

// Only inter-group forbidden pairs are edges in the training representation.
std::vector<float> predict(const Groups& groups, Clock::time_point deadline) {
    const int d = groups.width, n = d * groups.count;
    std::vector<float> scores(n);
    float total = 0;
    for (int g = 0; g < groups.count; ++g) {
        const int degree = groups.neighbors[g].size();
        for (int i = 0; i < d; ++i) {
            int count = 0;
            for (int j = 0; j < degree; ++j)
                count += popcount(groups.forb_bits[g][i * degree + j]);
            scores[g * d + i] = count;
            total += count;
        }
    }
    const float norm = std::sqrt(std::max(1.f, total / n));
    std::vector<Row> x(n), centered(n);
    for (int base = 0; base < n; base += d) {
        const float mean = std::accumulate(scores.begin() + base, scores.begin() + base + d, 0.f) / d;
        for (int i = base; i < base + d; ++i) {
            const float z = (scores[i] - mean) / norm;
            for (int k = 0; k < 32; ++k)
                x[i][k] = std::tanh(z * encoder[k] + offset[k]);
        }
    }
    for (int layer = 0; layer < 3; ++layer) {
        for (int base = 0; base < n; base += d) {
            Row mean{};
            for (int i = base; i < base + d; ++i)
                for (int k = 0; k < 32; ++k) mean[k] += x[i][k];
            for (int i = base; i < base + d; ++i)
                for (int k = 0; k < 32; ++k) centered[i][k] = x[i][k] - mean[k] / d;
        }
        for (int g = 0; g < groups.count; ++g) {
            if (Clock::now() >= deadline) return {};
            const int degree = groups.neighbors[g].size();
            for (int i = 0; i < d; ++i) {
                Row message{};
                for (int j = 0; j < degree; ++j) {
                    const int base = groups.neighbors[g][j] * d;
                    for (auto bits = groups.forb_bits[g][i * degree + j]; bits; bits &= bits - 1) {
                        const Row& neighbor = centered[base + countr_zero(bits)];
                        for (int k = 0; k < 32; ++k) message[k] += neighbor[k];
                    }
                }
                Row out;
                std::copy_n(bias + layer * 32, 32, out.begin());
                Row& cur = x[g * d + i];
                for (int a = 0; a < 64; ++a) {
                    const float value = a < 32 ? cur[a] : message[a - 32] / norm;
                    const float* w = weights + (layer * 64 + a) * 32;
                    for (int k = 0; k < 32; ++k) out[k] += value * w[k];
                }
                for (int k = 0; k < 32; ++k) cur[k] = std::tanh(out[k]);
            }
        }
    }
    for (int i = 0; i < n; ++i)
        scores[i] = std::inner_product(x[i].begin(), x[i].end(), readout, intercept[0]);
    return scores;
}

#ifdef STALLED
struct Plateau {
    std::uint64_t last_progress = 0, eligible = 0, consultations = 0, changed = 0;

    void progress(std::uint64_t step) {
        last_progress = step;
        eligible = 0;
    }

    bool consult(std::uint64_t step, int delta, std::uint64_t ties) {
        if (step - last_progress < 512 || delta != 0 || !(ties & (ties - 1))) return false;
        if (++eligible % 8) return false;
        ++consultations;
        return true;
    }

    ~Plateau() {
        std::cerr << "consultations=" << consultations << " changed=" << changed << '\n';
    }
};
#endif

int choose(std::uint64_t ties, const float* scores, int pick) {
    for (; ties; ties &= ties - 1) {
        int alt = countr_zero(ties);
        if (scores[alt] > scores[pick]) pick = alt;
    }
    return pick;
}
} // namespace seednet
