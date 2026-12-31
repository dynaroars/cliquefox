#include "parallel.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <numeric>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

struct Graph {
    int n = 0;
    int words = 0;
    std::vector<std::uint64_t> edges;
    std::vector<int> degree;

    bool adjacent(int u, int v) const {
        return (edges[static_cast<std::size_t>(u) * words + (v >> 6)] >> (v & 63)) & 1;
    }

    const std::uint64_t* neighbors(int u) const {
        return edges.data() + static_cast<std::size_t>(u) * words;
    }

    void add_edge(int u, int v) {
        auto& uv = edges[static_cast<std::size_t>(u) * words + (v >> 6)];
        const std::uint64_t mask = std::uint64_t{1} << (v & 63);
        if (uv & mask) return;
        uv |= mask;
        edges[static_cast<std::size_t>(v) * words + (u >> 6)] |=
            std::uint64_t{1} << (u & 63);
        ++degree[u];
        ++degree[v];
    }
};

static Graph read_graph(const std::string& path) {
    std::ifstream input(path);
    if (!input) throw std::runtime_error("cannot open graph");
    Graph graph;
    bool header = false;
    char kind;
    while (input >> kind) {
        if (kind == 'c' || kind == '%') {
            std::string comment;
            std::getline(input, comment);
            continue;
        }
        if (kind == 'p') {
            std::string format;
            int edge_count;
            if (header || !(input >> format >> graph.n >> edge_count) ||
                (format != "edge" && format != "col") || graph.n < 0 || edge_count < 0) {
                throw std::runtime_error("invalid DIMACS header");
            }
            graph.words = (graph.n + 63) / 64;
            graph.edges.assign(static_cast<std::size_t>(graph.n) * graph.words, 0);
            graph.degree.assign(graph.n, 0);
            header = true;
        } else if (kind == 'e') {
            int u, v;
            if (!header || !(input >> u >> v) || u < 1 || v < 1 ||
                u > graph.n || v > graph.n) {
                throw std::runtime_error("invalid DIMACS edge");
            }
            if (u != v) graph.add_edge(u - 1, v - 1);
        } else {
            throw std::runtime_error("unexpected DIMACS record");
        }
    }
    if (!header) throw std::runtime_error("missing DIMACS header");
    return graph;
}

class CliqueSearch {
public:
    CliqueSearch(const Graph& graph, Clock::time_point deadline, std::uint64_t seed, Exchange* shared)
        : graph_(graph), rng_(seed), deadline_(deadline), shared_(shared),
          log_(shared ? shared->diagnostics() : nullptr),
          member_(graph_.n, false), missing_(graph_.n, 0),
          position_(graph_.n, -1), tabu_until_(graph_.n, 0), blocker_(graph_.n), penalty_(graph_.n) {
        rank_.resize(graph_.n);
        std::iota(rank_.begin(), rank_.end(), 0);
        std::sort(rank_.begin(), rank_.end(), [&](int u, int v) {
            if (graph_.degree[u] != graph_.degree[v])
                return graph_.degree[u] > graph_.degree[v];
            return u < v;
        });
    }

    void solve(unsigned profile, bool try_repair, bool long_search) {
        if (graph_.n == 0) return;
        best_.push_back(rank_[0]);
        const auto now = std::chrono::steady_clock::now();
        const bool dense = try_repair && (long_search || profile % 4 != 3);
        auto phase_end = dense ? now + (deadline_ - now) / 4 : deadline_;
        // A 30-minute run need not spend its first 7.5 minutes on feasible swaps.
        if (long_search && dense && profile % 4 != 3)
            phase_end = std::min(phase_end, now + std::chrono::seconds(2));
        std::int64_t restarts = 0, last_gain = 0;
        while (!expired()) {
            if (std::chrono::steady_clock::now() >= phase_end) break;
            // Move some stalled searches into weighted repair early.
            if (dense && (profile % 4 == 1 || profile % 4 == 2) &&
                restarts - last_gain >= (profile % 4 == 1 ? 2 : 12)) break;
            const auto previous = best_.size();
            if (shared_ && restarts % 3 == 0) shared_->adopt(best_.size(), best_);
            diversify_ = restarts % 4 != 0;
            reset();
            if (restarts > 1 && restarts % 3 == 0 && best_.size() > 2) {
                std::vector<int> seed = best_;
                std::shuffle(seed.begin(), seed.end(), rng_);
                const int keep = std::max(1, static_cast<int>(seed.size() * 2 / 3));
                for (int i = 0; i < keep; ++i) add(seed[i]);
            } else {
                const int top = std::min(graph_.n, 64);
                int v;
                if (restarts == 0) v = rank_[0];
                else if (restarts % 4 == 1) v = rank_[random_index(top)];
                else v = random_index(graph_.n);
                add(v);
            }
            grow();
            int stagnant = 0;
            const int plateau_limit = std::max(40, 5 * static_cast<int>(best_.size()));
            while (stagnant < plateau_limit) {
                const auto tick = Clock::now();
                if (tick >= deadline_) break;
                if (log_) log_->sample(tick, deadline_, "swap", member_);
                if (!swap_vertex() && !(long_search && stagnant % 8 == 0 && displace_pair())) break;
                const std::size_t before = best_.size();
                grow();
                stagnant = best_.size() > before ? 0 : stagnant + 1;
            }
            for (int v : clique_) if (penalty_[v] < 1000000) ++penalty_[v];
            if (best_.size() > previous) last_gain = restarts + 1;
            if (++restarts % 4 == 0)
                for (auto& p : penalty_) p = std::max(0, p - 1);
        }
        if (dense && !expired()) {
            if (shared_) shared_->adopt(best_.size(), best_);
            repair(long_search && profile % 4 != 0 ? (profile % 4 == 1 ? 32768 : 131072) : 0);
        }
    }

    Solution result() { return {static_cast<int>(best_.size()), std::move(best_)}; }

private:
    const Graph& graph_;
    std::mt19937_64 rng_;
    Clock::time_point deadline_;
    Exchange* shared_;
    WorkerLog* log_;
    std::vector<int> rank_;
    std::vector<unsigned char> member_;
    std::vector<int> missing_;
    std::vector<int> position_;
    std::vector<std::int64_t> tabu_until_;
    std::vector<int> clique_;
    std::vector<int> best_;
    std::vector<int> blocker_, penalty_, candidates_;
    std::int64_t moves_ = 0;
    bool diversify_ = false;

    bool expired() const { return std::chrono::steady_clock::now() >= deadline_; }

    int random_index(int count) {
        return static_cast<int>(rng_() % static_cast<std::uint64_t>(count));
    }

    void reset() {
        std::fill(member_.begin(), member_.end(), false);
        std::fill(missing_.begin(), missing_.end(), 0);
        std::fill(position_.begin(), position_.end(), -1);
        std::fill(blocker_.begin(), blocker_.end(), 0);
        clique_.clear();
    }

    void add(int u) {
        member_[u] = true;
        position_[u] = static_cast<int>(clique_.size());
        clique_.push_back(u);
        update_missing(u, 1);
        if (clique_.size() > best_.size()) {
            best_ = clique_;
            if (shared_) shared_->publish(best_.size(), best_);
        }
    }

    void remove(int u) {
        const int last = clique_.back();
        clique_[position_[u]] = last;
        position_[last] = position_[u];
        clique_.pop_back();
        position_[u] = -1;
        member_[u] = false;
        update_missing(u, -1);
    }

    void update_missing(int u, int delta) {
        const auto* neighbors = graph_.neighbors(u);
        for (int w = 0; w < graph_.words; ++w) {
            std::uint64_t bits = ~neighbors[w];
            if (w == graph_.words - 1 && (graph_.n & 63))
                bits &= (std::uint64_t{1} << (graph_.n & 63)) - 1;
            if (w == (u >> 6)) bits &= ~(std::uint64_t{1} << (u & 63));
            while (bits) {
                int v = 64 * w + __builtin_ctzll(bits);
                missing_[v] += delta;
                // XOR leaves exactly the blocking vertex when missing_[v] == 1.
                blocker_[v] ^= u;
                bits &= bits - 1;
            }
        }
    }

    // Search one vertex above the incumbent. Unlike a feasible swap, this
    // permits several incompatible pairs until a sequence of moves repairs them.
    void repair(unsigned restart_interval) {
        const int n = graph_.n;
        struct Link { int other, id; };
        struct Conflict { int u, v, weight = 1, slot = -1; };
        std::vector<std::vector<Link>> links(n);
        std::vector<Conflict> pairs;
        for (int u = 0; u < n; ++u) {
            if (expired()) return;
            for (int v = 0; v < u; ++v) if (!graph_.adjacent(u, v)) {
                const int id = static_cast<int>(pairs.size());
                links[u].push_back({v, id});
                links[v].push_back({u, id});
                pairs.push_back({u, v});
            }
        }
        // In unsigned order the top bit excludes selected vertices, the next
        // 31 bits minimize weighted conflicts, then 20 bits order by age.
        // The bottom 12 bits identify the vertex without a second linear scan.
        constexpr std::uint64_t inside = 1ULL << 63, unit = 1ULL << 32;
        constexpr unsigned id_bits = 12, id_mask = (1u << id_bits) - 1;
        std::vector<std::uint64_t> key(n);
        std::vector<int> active;
        std::vector<unsigned char> selected(n), changed(n, true);
        auto flip = [&](int u, unsigned step) {
            key[u] = ((key[u] ^ inside) & ~(unit - 1)) | (step << id_bits) | u;
            selected[u] ^= 1;
            changed[u] = false;
            const int sign = selected[u] ? 1 : -1;
            for (auto [v, id] : links[u]) {
                Conflict& edge = pairs[id];
                key[v] += unit * (sign * edge.weight);
                changed[v] = true;
                if (!selected[v]) continue;
                if (selected[u]) {
                    edge.slot = static_cast<int>(active.size());
                    active.push_back(id);
                } else {
                    active[edge.slot] = active.back();
                    pairs[active.back()].slot = edge.slot;
                    active.pop_back();
                }
            }
        };
        for (int v = 0; v < n; ++v) key[v] = (random_index(n) << id_bits) | v;
        for (int u : best_) flip(u, 0);
        int dropped = -1;
        std::uint64_t next_restart = n + restart_interval;
        for (std::uint64_t iteration = n; ; ++iteration) {
            const auto tick = Clock::now();
            if (tick >= deadline_) break;
            if (log_) log_->sample(tick, deadline_, "repair", selected);
            const auto step = static_cast<unsigned>(iteration);
            if ((step << id_bits) == 0)
                for (auto& k : key) k &= ~(unit - 1 - id_mask);
            const bool expand = active.empty();
            if (expand) {
                if (iteration > static_cast<unsigned>(n)) {
                    best_.clear();
                    for (int v = 0; v < n; ++v) if (selected[v]) best_.push_back(v);
                }
                if (shared_) shared_->publish(best_.size(), best_);
                if (static_cast<int>(best_.size()) == n) return;
                dropped = -1;
                next_restart = iteration + restart_interval;
            }
            // Keep local edge penalties but restart from a larger peer clique.
            if (shared_ && (step & 4095u) == 0 && shared_->adopt(best_.size(), best_)) {
                for (int v = 0; v < n; ++v) if (selected[v]) flip(v, step);
                for (int v : best_) flip(v, step);
                dropped = -1;
                continue;
            }
            // On a plateau keep the learned penalties and try a different
            // extension of the incumbent. The candidate still has size k+1.
            if (!expand && restart_interval && iteration >= next_restart) {
                for (int v = 0; v < n; ++v) if (selected[v]) flip(v, step);
                for (int v : best_) flip(v, step);
                int extra = random_index(n);
                while (selected[extra]) extra = (extra + 1) % n;
                flip(extra, step);
                dropped = -1;
                next_restart = iteration + restart_interval;
                continue;
            }
            if (dropped >= 0) key[dropped] |= inside;
            auto minimum = key.front();
            for (auto k : key) minimum = std::min(minimum, k);
            if (dropped >= 0) key[dropped] &= ~inside;
            if (minimum & inside) return;
            int add_v = minimum & id_mask;
            flip(add_v, step);
            if (expand || active.empty()) continue;
            const auto& conflict = pairs[active[random_index(active.size())]];
            int u = conflict.u, v = conflict.v;
            // Prefer the older endpoint if both repairs have the same cost.
            if (!changed[u]) dropped = v;
            else if (!changed[v]) dropped = u;
            else dropped = (key[u] ^ (unit - 1)) > (key[v] ^ (unit - 1)) ? u : v;
            flip(dropped, step);
            // Penalize persistent conflicts. Periodically reduce old penalties.
            for (int id : active) {
                auto& edge = pairs[id];
                ++edge.weight;
                key[edge.u] += unit;
                key[edge.v] += unit;
            }
            if (iteration % 1000000 == 0) {
                for (auto& edge : pairs) {
                    int decrease = edge.weight / 2;
                    edge.weight -= decrease;
                    if (selected[edge.u]) key[edge.v] -= unit * decrease;
                    if (selected[edge.v]) key[edge.u] -= unit * decrease;
                }
            }
        }
    }

    void grow() {
        while (!expired()) {
            int chosen = -1;
            int score = -2147483647;
            for (int v = 0; v < graph_.n; ++v) {
                if (member_[v] || missing_[v] != 0) continue;
                const int candidate_score = diversify_
                    ? random_index(256) - 256 * penalty_[v]
                    : graph_.degree[v] * 8 + random_index(32);
                if (candidate_score > score) {
                    score = candidate_score;
                    chosen = v;
                }
            }
            if (chosen < 0) break;
            add(chosen);
        }
    }

    // Step down by one vertex to leave a maximal clique with no single swap.
    bool displace_pair() {
        int chosen = -1, ties = 0;
        for (int v = 0; v < graph_.n; ++v)
            if (missing_[v] == 2 && tabu_until_[v] <= moves_ && random_index(++ties) == 0)
                chosen = v;
        if (chosen < 0) return false;
        for (int i = static_cast<int>(clique_.size()) - 1; i >= 0; --i) {
            const int u = clique_[i];
            if (!graph_.adjacent(u, chosen)) {
                remove(u);
                tabu_until_[u] = moves_ + 4 + random_index(7);
            }
        }
        add(chosen);
        ++moves_;
        return true;
    }

    bool swap_vertex() {
        // Two outside vertices blocked only by the same member can replace
        // that member together if they are adjacent.
        candidates_.clear();
        for (int v = 0; v < graph_.n; ++v)
            if (missing_[v] == 1 && tabu_until_[v] <= moves_) candidates_.push_back(v);
        if (candidates_.empty()) return false;
        int chosen = -1, removed = -1, best_score = -2147483647;
        int trials = std::min(32, static_cast<int>(candidates_.size()));
        for (int i = 0; i < trials; ++i) {
            int j = i + random_index(static_cast<int>(candidates_.size()) - i);
            std::swap(candidates_[i], candidates_[j]);
            int u = candidates_[i], r = blocker_[u];
            int score = diversify_ ? random_index(256) - 256 * penalty_[u]
                                   : graph_.degree[u] - graph_.degree[r] + random_index(64);
            for (int v : candidates_) {
                if (blocker_[v] == r && graph_.adjacent(u, v)) {
                    remove(r);
                    add(u);
                    add(v);
                    ++moves_;
                    tabu_until_[r] = moves_ + 3 + random_index(7);
                    return true;
                }
            }
            if (score > best_score) {
                best_score = score;
                chosen = u;
                removed = r;
            }
        }
        if (chosen < 0) return false;
        remove(removed);
        add(chosen);
        ++moves_;
        tabu_until_[removed] = moves_ + 3 + random_index(7);
        return true;
    }
};

int main(int argc, char** argv) {
    return solver_main(argc, argv, "CliqueFox (maximum clique heuristic)", "cliquefox", Mode::Cooperative,
                       [](Options opts, Clock::time_point deadline) {
        const Graph graph = read_graph(opts.path);
        const int n = graph.n;
        const bool long_search = opts.long_search();
        bool repair = n <= 4096 && std::accumulate(graph.degree.begin(), graph.degree.end(), 0LL)
                                   > 0.55 * n * n;
        if (opts.mode == Mode::Auto) {
            GraphProfile stats(n, [&](int v) { return graph.degree[v]; });
            // Try weighted repair on fairly regular medium-density graphs
            // when the complement is small enough for private conflict tables.
            const bool extend = !repair && n <= 4096 && stats.density >= 0.4 &&
                stats.degree_cv < 0.2 && 1LL * n * (n - 1) / 2 - stats.edges <= 1000000;
            repair |= extend;
            opts.mode = extend || long_search ? Mode::Adaptive : Mode::Cooperative;
            if (long_search) stats.report(repair ? "extended-repair" : "pair-swaps");
            else stats.report(extend ? "mixed-repair" : repair ? "dense-repair" : "swaps");
        }
        auto result = portfolio(opts, false, [&](std::uint64_t seed, Exchange* shared, unsigned profile) {
            CliqueSearch search(graph, deadline, seed, shared);
            search.solve(profile, repair, long_search);
            return search.result();
        });
        auto& answer = result.witness;
        for (int& v : answer) ++v;
        std::sort(answer.begin(), answer.end());
        std::cout << "{\"status\":\"heuristic\",\"value\":" << answer.size()
                  << ",\"vertices\":[";
        for (std::size_t i = 0; i < answer.size(); ++i) {
            if (i) std::cout << ',';
            std::cout << answer[i];
        }
        std::cout << "]}\n";
        return 0;
    });
}
