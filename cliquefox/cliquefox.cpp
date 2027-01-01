#include "parallel.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <iostream>
#include <numeric>
#include <stdexcept>
#include <string>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

#if defined(__AVX2__) || defined(__BMI2__)
#include <immintrin.h>
#endif

struct FastRng {
    std::uint64_t s[4];

    static std::uint64_t splitmix64(std::uint64_t& x) {
        std::uint64_t z = (x += 0x9e3779b97f4a7c15ULL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        return z ^ (z >> 31);
    }

    explicit FastRng(std::uint64_t seed) {
        for (int i = 0; i < 4; ++i) s[i] = splitmix64(seed);
    }

    static inline std::uint64_t rotl(std::uint64_t x, int k) {
        return (x << k) | (x >> (64 - k));
    }

    inline std::uint64_t next() {
        const std::uint64_t result = rotl(s[1] * 5, 7) * 9;
        const std::uint64_t t = s[1] << 17;
        s[2] ^= s[0];
        s[3] ^= s[1];
        s[1] ^= s[2];
        s[0] ^= s[3];
        s[2] ^= t;
        s[3] = rotl(s[3], 45);
        return result;
    }

    inline int index(int count) {
        return static_cast<int>((static_cast<std::uint64_t>(static_cast<std::uint32_t>(next())) *
                                 static_cast<std::uint32_t>(count)) >> 32);
    }
};

static inline int pick_nth_bit(std::uint64_t mask, int n) {
#if defined(__BMI2__)
    return __builtin_ctzll(_pdep_u64(std::uint64_t{1} << n, mask));
#else
    while (n--) mask &= mask - 1;
    return __builtin_ctzll(mask);
#endif
}

struct Graph {
    int n = 0;
    int words = 0;
    std::uint64_t last_mask = ~std::uint64_t{0};
    std::vector<std::uint64_t> edges;
    std::vector<int> degree;

    inline bool adjacent(int u, int v) const {
        return (edges[static_cast<std::size_t>(u) * words + (v >> 6)] >> (v & 63)) & 1;
    }

    inline const std::uint64_t* neighbors(int u) const {
        return edges.data() + static_cast<std::size_t>(u) * words;
    }

    inline void add_edge(int u, int v) {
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

static Graph parse_dimacs_buffer(const unsigned char* data, std::size_t size) {
    const unsigned char* p = data;
    const unsigned char* end = data + size;

    auto skip_ws = [&]() { while (p < end && *p <= ' ') ++p; };
    auto skip_horizontal = [&]() {
        while (p < end && (*p == ' ' || *p == '\t')) ++p;
    };
    auto record_end = [&]() {
        skip_horizontal();
        return p == end || *p == '\r' || *p == '\n';
    };
    auto skip_line = [&]() {
        while (p < end && *p != '\n') ++p;
        if (p < end) ++p;
    };
    auto parse_int = [&](int& out) -> bool {
        skip_horizontal();
        if (p < end && *p == '+') ++p;
        if (p >= end || static_cast<unsigned>(*p - '0') >= 10u) return false;
        int val = 0;
        while (p < end) {
            unsigned d = static_cast<unsigned>(*p - '0');
            if (d >= 10u) break;
            if (val > (INT_MAX - static_cast<int>(d)) / 10) return false;
            val = val * 10 + static_cast<int>(d);
            ++p;
        }
        // Reject trailing non-whitespace characters (e.g. "2x").
        if (p < end && *p > ' ') return false;
        out = val;
        return true;
    };

    Graph graph;
    int declared = -1;
    std::size_t records = 0;
    while (true) {
        skip_ws();
        if (p >= end) break;
        const unsigned char kind = *p++;
        if (p < end && *p > ' ' && kind != 'c' && kind != '%')
            throw std::runtime_error("unexpected DIMACS record");
        if (kind == 'e') {
            if (declared < 0) throw std::runtime_error("invalid DIMACS edge");
            int u = 0, v = 0;
            if (!parse_int(u) || !parse_int(v) || !record_end() ||
                u < 1 || u > graph.n || v < 1 || v > graph.n)
                throw std::runtime_error("invalid DIMACS edge");
            ++records;
            if (u != v) graph.add_edge(u - 1, v - 1);
        } else if (kind == 'c' || kind == '%') {
            skip_line();
        } else if (kind == 'p') {
            skip_horizontal();
            const unsigned char* fmt_start = p;
            while (p < end && *p > ' ') ++p;
            const std::size_t fmt_len = static_cast<std::size_t>(p - fmt_start);
            bool ok_fmt = (fmt_len == 4 && std::memcmp(fmt_start, "edge", 4) == 0) ||
                          (fmt_len == 3 && std::memcmp(fmt_start, "col", 3) == 0);
            int n_val = -1;
            if (declared >= 0 || !ok_fmt || !parse_int(n_val) || !parse_int(declared) || !record_end())
                throw std::runtime_error("invalid DIMACS header");
            graph.n = n_val;
            graph.words = graph.n / 64 + (graph.n % 64 != 0);
            graph.last_mask = (graph.n & 63)
                ? ((std::uint64_t{1} << (graph.n & 63)) - 1)
                : ~std::uint64_t{0};
            graph.edges.assign(static_cast<std::size_t>(graph.n) * graph.words, 0);
            graph.degree.assign(graph.n, 0);
        } else {
            throw std::runtime_error("unexpected DIMACS record");
        }
    }
    if (declared < 0) throw std::runtime_error("missing DIMACS header");
    if (records != static_cast<std::size_t>(declared))
        std::cerr << "warning: DIMACS header declares " << declared << " edges, read " << records << '\n';
    return graph;
}

static Graph read_graph(const std::string& path) {
    std::unique_ptr<std::FILE, int (*)(std::FILE*)> in(std::fopen(path.c_str(), "rb"), &std::fclose);
    if (!in) throw std::runtime_error("cannot open graph");
    const int fd = ::fileno(in.get());
    struct stat st;
    if (::fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0) {
        const std::size_t sz = static_cast<std::size_t>(st.st_size);
        void* mapped = ::mmap(nullptr, sz, PROT_READ, MAP_PRIVATE, fd, 0);
        if (mapped != MAP_FAILED) {
            ::madvise(mapped, sz, MADV_SEQUENTIAL);
            try {
                Graph g = parse_dimacs_buffer(static_cast<const unsigned char*>(mapped), sz);
                ::munmap(mapped, sz);
                return g;
            } catch (...) {
                ::munmap(mapped, sz);
                throw;
            }
        }
    }
    // A FIFO may have only one writer. Keep the original stream open.
    std::vector<unsigned char> data;
    unsigned char buffer[16384];
    while (const auto count = std::fread(buffer, 1, sizeof(buffer), in.get()))
        data.insert(data.end(), buffer, buffer + count);
    if (std::ferror(in.get())) throw std::runtime_error("cannot read graph");
    if (data.empty()) throw std::runtime_error("missing DIMACS header");
    return parse_dimacs_buffer(data.data(), data.size());
}

// A clique can contain at most one vertex per independent set. Group search
// uses dense local IDs translated back to graph IDs by vertex[], with
// cache-aligned AVX2+BMI2 tables for fast min-conflicts search.
struct Groups {
    int width = 0;
    int count = 0;
    int max_deg = 0;
    int vec_mode = 0; // 0: 8-bit 32B (d<=32), 1: 6-bit packed 32B (32<d<=40), 2: 8-bit 64B (40<d<=64)
    int stride = 32;
    std::vector<int> vertex;
    std::vector<std::vector<int>> neighbors;
    std::vector<std::vector<int>> rev_index;
    std::vector<std::vector<std::uint64_t>> forb_bits;
    std::vector<std::uint8_t> vec_storage;
    std::size_t vec_align_base = 0;
    std::vector<std::vector<std::size_t>> vec_offset;

    const std::uint8_t* vec_ptr(int g, int j) const {
        return vec_storage.data() + vec_align_base + vec_offset[g][j];
    }

    // Grow one maximal independent set at a time, supporting permuted graphs.
    int recover(const Graph& graph, Clock::time_point deadline, int start) {
        using Word = std::uint64_t;
        std::vector<Word> pool(graph.words, ~Word{0}), candidates;
        if (graph.n % 64) pool.back() >>= 64 - graph.n % 64;
        int d = 0;
        while (static_cast<int>(vertex.size()) < graph.n) {
            if (Clock::now() >= deadline) return 0;
            candidates = pool;
            int size = 0;
            while (true) {
                int best = -1, minimum = INT_MAX;
                for (int k = 0; k < graph.words && minimum; ++k) {
                    const int w = (start + k) % graph.words;
                    for (auto bits = candidates[w]; bits && minimum; bits &= bits - 1) {
                        const int v = w * 64 + __builtin_ctzll(bits);
                        const auto* row = graph.neighbors(v);
                        int deg_in = 0;
                        if (size) {
                            for (int j = 0; j < graph.words; ++j)
                                deg_in += __builtin_popcountll(row[j] & candidates[j]);
                        }
                        if (deg_in < minimum) { minimum = deg_in; best = v; }
                    }
                }
                if (best < 0) break;
                if (++size > (d ? d : 64)) return 0;
                vertex.push_back(best);
                const auto bit = Word{1} << (best & 63);
                pool[best >> 6] &= ~bit;
                candidates[best >> 6] &= ~bit;
                const auto* row = graph.neighbors(best);
                for (int j = 0; j < graph.words; ++j) candidates[j] &= ~row[j];
            }
            if (!d) d = size;
            if (size != d || d < 4 || graph.n % d || graph.n / d > 128 || graph.n / d < 8)
                return 0;
        }
        return d;
    }

    void detect(const Graph& graph, Clock::time_point deadline) {
        const int n = graph.n;
        if (n < 32 || n > 4096) return;
        int d = std::min(64, n / 8);
        for (; d >= 4; --d) {
            if (n % d || n / d > 128) continue;
            const int cnt = n / d;
            const std::uint64_t full = (d == 64) ? ~std::uint64_t{0} : ((std::uint64_t{1} << d) - 1);
            bool valid = true;
            for (int g = 0; valid && g < cnt; ++g) {
                const int base = g * d;
                const int w = base >> 6, off = base & 63;
                for (int i = 0; i < d; ++i) {
                    const auto* row = graph.neighbors(base + i);
                    std::uint64_t bits = row[w] >> off;
                    if (off + d > 64) bits |= row[w + 1] << (64 - off);
                    if (bits & full) { valid = false; break; }
                }
            }
            if (valid) break;
        }
        const bool ordered = d >= 4;
        if (ordered) {
            vertex.resize(n);
            std::iota(vertex.begin(), vertex.end(), 0);
        } else {
            for (int attempt = 0; attempt < 5; ++attempt) {
                vertex.clear();
                d = recover(graph, deadline, attempt * graph.words / 5);
                if (d || vertex.size() < 32 || Clock::now() >= deadline) break;
            }
            if (!d) return;
        }

        const int cnt = n / d;
        const std::uint64_t full = (d == 64) ? ~std::uint64_t{0} : ((std::uint64_t{1} << d) - 1);
        std::vector<std::vector<int>> nbrs(cnt);
        std::vector<std::uint64_t> allowed_tmp(static_cast<std::size_t>(cnt) * n);
        int links = 0;
        for (int g = 0; g < cnt; ++g) {
            if (Clock::now() >= deadline) return;
            const int w = (g * d) >> 6, off = (g * d) & 63;
            for (int h = 0; h < cnt; ++h) {
                if (h == g) continue;
                bool constrained = false;
                for (int v = h * d; v < (h + 1) * d; ++v) {
                    std::uint64_t bits = 0;
                    if (ordered) {
                        const auto* row = graph.neighbors(v);
                        bits = row[w] >> off;
                        if (off + d > 64) bits |= row[w + 1] << (64 - off);
                    } else {
                        for (int i = 0; i < d; ++i)
                            if (graph.adjacent(vertex[v], vertex[g * d + i])) bits |= std::uint64_t{1} << i;
                    }
                    bits &= full;
                    allowed_tmp[static_cast<std::size_t>(g) * n + v] = bits;
                    constrained |= (bits != full);
                }
                if (constrained) {
                    nbrs[g].push_back(h);
                    ++links;
                }
            }
        }
        if (!links || 3 * links > 2 * cnt * (cnt - 1)) return;

        width = d;
        count = cnt;
        neighbors = std::move(nbrs);
        rev_index.resize(cnt);
        max_deg = 0;
        for (int g = 0; g < cnt; ++g) {
            max_deg = std::max(max_deg, static_cast<int>(neighbors[g].size()));
            rev_index[g].resize(neighbors[g].size());
            for (std::size_t j = 0; j < neighbors[g].size(); ++j) {
                const int h = neighbors[g][j];
                auto it = std::find(neighbors[h].begin(), neighbors[h].end(), g);
                rev_index[g][j] = static_cast<int>(it - neighbors[h].begin());
            }
        }
#if defined(__AVX2__) && defined(__BMI2__)
        if (d <= 32) { vec_mode = 0; stride = 32; }
        else if (d <= 40 && max_deg <= 62) { vec_mode = 1; stride = 32; }
        else { vec_mode = 2; stride = 64; }
#else
        vec_mode = (d <= 32) ? 0 : 2;
        stride = (d <= 32) ? 32 : 64;
#endif
        forb_bits.resize(cnt);
        vec_offset.resize(cnt);
        std::size_t total_bytes = 0;
        for (int g = 0; g < cnt; ++g) {
            const int dg = static_cast<int>(neighbors[g].size());
            forb_bits[g].assign(static_cast<std::size_t>(d) * dg, 0);
            vec_offset[g].resize(1);
            vec_offset[g][0] = total_bytes;
            total_bytes += static_cast<std::size_t>(d) * dg * stride;
        }
        vec_storage.assign(total_bytes + 64, 0);
        const auto addr = reinterpret_cast<std::uintptr_t>(vec_storage.data());
        vec_align_base = (32 - (addr & 31)) & 31;

        for (int g = 0; g < cnt; ++g) {
            if (Clock::now() >= deadline) { width = 0; return; }
            const int dg = static_cast<int>(neighbors[g].size());
            std::uint8_t* gbase = vec_storage.data() + vec_align_base + vec_offset[g][0];
            for (int vg = 0; vg < d; ++vg) {
                const int v_idx = g * d + vg;
                std::uint8_t* vrow = gbase + static_cast<std::size_t>(vg) * dg * stride;
                std::uint64_t* frow = forb_bits[g].data() + static_cast<std::size_t>(vg) * dg;
                for (int j = 0; j < dg; ++j) {
                    const int h = neighbors[g][j];
                    const std::uint64_t forb_in_h = full & ~allowed_tmp[static_cast<std::size_t>(h) * n + v_idx];
                    frow[j] = forb_in_h;
                    std::uint8_t* vec = vrow + static_cast<std::size_t>(j) * stride;
                    if (vec_mode == 1) {
                        std::uint64_t lanes[4] = {0, 0, 0, 0};
                        for (std::uint64_t bits = forb_in_h; bits; bits &= bits - 1) {
                            const int vh = __builtin_ctzll(bits);
                            lanes[vh / 10] |= std::uint64_t{1} << ((vh % 10) * 6);
                        }
                        std::memcpy(vec, lanes, 32);
                    } else {
                        for (std::uint64_t bits = forb_in_h; bits; bits &= bits - 1) {
                            const int vh = __builtin_ctzll(bits);
                            vec[vh] = 1;
                        }
                    }
                }
            }
        }
    }
};

// In the complement, look for disjoint triangles whose three vertices each
// have one external neighbor in an independent core (e.g. Steiner triple systems).
struct TripleSystem {
    struct Triangle { int leaf[3], anchor[3]; };
    std::vector<int> core;
    std::vector<Triangle> triangles;
    std::vector<std::vector<std::pair<int, int>>> opposite;

    bool detect(const Graph& graph) {
        const int n = graph.n;
        std::vector<int> index(n, -1);
        for (int v = 0; v < n; ++v) {
            if (n - 1 - graph.degree[v] == 3) continue;
            if (core.size() == 256) return false;
            index[v] = static_cast<int>(core.size());
            core.push_back(v);
        }
        if (core.size() < 3 || core.size() == static_cast<std::size_t>(n)) return false;
        for (int u : core) for (int v : core)
            if (u < v && !graph.adjacent(u, v)) return false;
        opposite.resize(core.size());
        std::vector<unsigned char> seen(n, 0);
        for (int v = 0; v < n; ++v) {
            if (index[v] >= 0 || seen[v]) continue;
            Triangle t{};
            t.leaf[0] = v;
            int size = 1;
            const auto* row = graph.neighbors(v);
            const int words = graph.words;
            for (int w = 0; w < words; ++w) {
                std::uint64_t bits = ~row[w];
                if (w == words - 1) bits &= graph.last_mask;
                while (bits) {
                    const int u = (w << 6) + __builtin_ctzll(bits);
                    bits &= bits - 1;
                    if (u <= v || index[u] >= 0) continue;
                    if (seen[u] || size == 3) return false;
                    t.leaf[size++] = u;
                }
            }
            if (size != 3 || graph.adjacent(t.leaf[1], t.leaf[2])) return false;
            for (int i = 0; i < 3; ++i) {
                const int u = t.leaf[i];
                seen[u] = 1;
                int a = -1;
                for (int w : core) if (!graph.adjacent(u, w)) a = index[w];
                if (a < 0) return false;
                for (int j = 0; j < i; ++j) if (t.anchor[j] == a) return false;
                t.anchor[i] = a;
            }
            triangles.push_back(t);
            for (int i = 0; i < 3; ++i)
                opposite[t.anchor[i]].emplace_back(t.anchor[(i + 1) % 3], t.anchor[(i + 2) % 3]);
        }
        return true;
    }
};

// Rank vertices by how few triangles they participate in relative to their
// neighbors' degrees. Hidden camouflaged cliques have anomalously low external overlap.
static std::vector<int> overlap_rank(const Graph& graph, Clock::time_point cutoff) {
    const int n = graph.n;
    const int words = graph.words;
    std::vector<double> score(n);
    for (int u = 0; u < n; ++u) {
        if ((u & 15) == 0 && Clock::now() >= cutoff) return {};
        std::int64_t common = 0, degrees = 0;
        const auto* row = graph.neighbors(u);
        for (int w = 0; w < words; ++w) {
            for (std::uint64_t bits = row[w]; bits; bits &= bits - 1) {
                const int v = (w << 6) + __builtin_ctzll(bits);
                degrees += graph.degree[v];
                const auto* other = graph.neighbors(v);
                for (int j = 0; j < words; ++j)
                    common += __builtin_popcountll(row[j] & other[j]);
            }
        }
        score[u] = static_cast<double>(common) / std::max(1, graph.degree[u]) -
                   static_cast<double>(degrees) / n;
    }
    if (std::accumulate(score.begin(), score.end(), 0.0) > 0) return {};
    std::vector<int> order(n), rank(n);
    std::iota(order.begin(), order.end(), 0);
    std::sort(order.begin(), order.end(), [&](int u, int v) { return score[u] < score[v]; });
    for (int i = 0; i < n; ++i) rank[order[i]] = i;
    return rank;
}

#ifdef POLICY
#include "../bench/perturb/policy.hpp"
#endif

class CliqueSearch {
public:
    CliqueSearch(const Graph& graph, Clock::time_point deadline, std::uint64_t seed, Exchange* shared)
        : graph_(graph), rng_(seed), deadline_(deadline), shared_(shared),
          log_(shared ? shared->diagnostics() : nullptr),
          member_(graph_.n, 0), position_(graph_.n, -1),
          clique_bits_(graph_.words, 0),
          available_(graph_.words, 0), zero_pen_bits_(graph_.words, ~std::uint64_t{0}),
          penalty_(graph_.n, 0),
          plateau_visit_(graph_.n, 0), blocker_cnt_(graph_.n, 0) {
        if (graph_.words > 0) zero_pen_bits_[graph_.words - 1] = graph_.last_mask;
        clique_.reserve(graph_.n);
        penalized_.reserve(graph_.n);
        ties_.reserve(graph_.n);
        c1_.reserve(graph_.n);
        rank_.resize(graph_.n);
        std::iota(rank_.begin(), rank_.end(), 0);
        std::sort(rank_.begin(), rank_.end(), [&](int u, int v) {
            if (graph_.degree[u] != graph_.degree[v])
                return graph_.degree[u] > graph_.degree[v];
            return u < v;
        });
    }

    void solve(unsigned profile, bool use_repair, bool long_search, bool fresh, double density,
               const std::vector<int>& overlap) {
        if (log_) log_->fresh = fresh;
        if (graph_.n == 0) return;
        // Group search may already have published a feasible partial assignment.
        if (best_.empty()) {
            // Parsing or group detection can consume the entire budget.
            // Bound the fallback to one pass over at most 4096 adjacency rows.
            if (use_repair && !fresh && graph_.n <= 4096 && Clock::now() >= deadline_) {
                std::fill(available_.begin(), available_.end(), ~std::uint64_t{0});
                for (int v : rank_) {
                    if (!(available_[v >> 6] & (std::uint64_t{1} << (v & 63)))) continue;
                    best_.push_back(v);
                    const auto* row = graph_.neighbors(v);
                    for (int w = 0; w < graph_.words; ++w) available_[w] &= row[w];
                }
                if (shared_) shared_->publish(static_cast<int>(best_.size()), best_);
                return;
            }
            best_.push_back(rank_[0]);
            if (shared_) shared_->publish(1, best_);
        }

        const bool dense = !fresh && use_repair;
        if (!dense) {
            bit_pls(profile, fresh, deadline_, overlap);
            return;
        }

        const auto now = Clock::now();
        if (density < 0.85 && graph_.degree[rank_.back()] <= 0.98 * graph_.n) {
            const auto phase_end = now + std::min((deadline_ - now) / 5,
                std::chrono::duration_cast<Clock::duration>(std::chrono::milliseconds(200)));
            if (Clock::now() < phase_end && bit_pls(profile, false, phase_end, overlap)) return;
        }
        if (!stopped()) {
            if (shared_) shared_->adopt(static_cast<int>(best_.size()), best_);
            const unsigned r_int = long_search && (profile % 4 != 0)
                ? (profile % 4 == 1 ? 65536u : 262144u)
                : (profile % 4 == 2 ? 131072u : 0u);
            repair_csr(profile, r_int);
        }
    }

    // Incremental L1-resident pre-packed SIMD grouped min-conflicts search with exact-MVC extraction.
    // Maintains cost32[count][32] (<= 4KB in L1) incrementally via 2x-unrolled sequential vector streams,
    // making evaluate(g) O(1) and avoiding random cache misses.
    bool grouped(const Groups& groups) {
        const int d = groups.width;
        const int count = groups.count;
        const int vec_mode = groups.vec_mode;
        const int stride = groups.stride;
        const std::uint64_t full = (d == 64) ? ~std::uint64_t{0} : ((std::uint64_t{1} << d) - 1);
        const bool use_mask = (groups.max_deg <= 64);

        std::vector<int> deg(count);
        std::vector<const int*> nbr_ptr(count), rev_ptr(count);
        std::vector<const std::uint64_t*> fb_ptr(count);
        std::vector<const std::uint8_t*> ov_ptr(count);
        for (int g = 0; g < count; ++g) {
            deg[g] = static_cast<int>(groups.neighbors[g].size());
            nbr_ptr[g] = groups.neighbors[g].data();
            rev_ptr[g] = groups.rev_index[g].data();
            fb_ptr[g] = groups.forb_bits[g].data();
            ov_ptr[g] = groups.vec_ptr(g, 0);
        }

        // Compact 32B-strided table (4 KB for count<=128) for vec_mode<=1, 64B-strided for vec_mode==2.
        alignas(64) std::uint8_t cost32[128][32];
        alignas(64) std::uint8_t cost64[128][64];
        std::memset(cost32, 0, sizeof(cost32));
        std::memset(cost64, 0, sizeof(cost64));

        alignas(32) std::uint8_t excl_masks[65][64];
        std::memset(excl_masks, 0, sizeof(excl_masks));
        for (int c = 0; c <= d; ++c) {
            for (int b = d; b < 64; ++b) excl_masks[c][b] = 0xFF;
            if (c < d) excl_masks[c][c] = 0xFF;
        }

#if defined(__AVX2__) && defined(__BMI2__)
        alignas(32) std::uint64_t hb6[4] = {}, lb6[4] = {};
        alignas(32) std::uint64_t ex6[41][4] = {};
        for (int b = 0; b < d && b < 40; ++b) {
            hb6[b / 10] |= std::uint64_t{1} << ((b % 10) * 6 + 5);
            lb6[b / 10] |= std::uint64_t{1} << ((b % 10) * 6);
        }
        for (int c = 0; c < d && c < 40; ++c) {
            ex6[c][c / 10] = std::uint64_t{0x1F} << ((c % 10) * 6);
        }
        const __m256i v_hb6 = _mm256_load_si256(reinterpret_cast<const __m256i*>(hb6));
        const __m256i v_lb6 = _mm256_load_si256(reinterpret_cast<const __m256i*>(lb6));
        std::uint8_t lane_idx[40];
        std::uint64_t lane_bit[40];
        for (int b = 0; b < 40; ++b) {
            lane_idx[b] = static_cast<std::uint8_t>(b / 10);
            lane_bit[b] = std::uint64_t{1} << ((b % 10) * 6);
        }
#endif
        (void)vec_mode;
        (void)stride;
        (void)full;
        (void)ov_ptr;

        struct ConfEdge { std::uint16_t a, b, ja, jb; };
        std::vector<int> choice(count, -1);
        std::vector<int> cdeg(count, 0);
        std::vector<std::uint64_t> age(count, 0);
        std::vector<std::uint64_t> conf_mask(count, 0);
        std::vector<std::vector<std::int16_t>> edge_slot(count);
        for (int g = 0; g < count; ++g) edge_slot[g].assign(deg[g], -1);
        std::vector<ConfEdge> conflicts;
        conflicts.reserve(count * groups.max_deg / 2 + 16);
        std::vector<unsigned char> selected(log_ ? graph_.n : 0, 0);

        struct Move { int group, min_cost, delta; std::uint64_t ties; };

        auto evaluate_scalar = [&](int g, int excl) -> Move {
            const int dg = deg[g];
            const int* ng = nbr_ptr[g];
            const std::uint64_t* fb = fb_ptr[g];
            int min_v = 255;
            std::uint64_t ties = 0;
            for (int b = 0; b < d; ++b) {
                if (b == excl) continue;
                int cnt = 0;
                const std::uint64_t* frow = fb + static_cast<std::size_t>(b) * dg;
                for (int j = 0; j < dg; ++j) {
                    const int ch = choice[ng[j]];
                    if (ch >= 0) cnt += static_cast<int>((frow[j] >> ch) & 1ULL);
                }
                if (cnt < min_v) { min_v = cnt; ties = std::uint64_t{1} << b; }
                else if (cnt == min_v) { ties |= std::uint64_t{1} << b; }
            }
            return {g, min_v, min_v - cdeg[g], ties};
        };

        (void)evaluate_scalar;
        auto evaluate = [&](int g) -> Move {
            const int cur = choice[g];
            const int ex_idx = (cur < 0) ? d : cur;
#if defined(__AVX2__)
            if (vec_mode == 0) {
                const __m256i masked = _mm256_or_si256(
                    _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[g])),
                    _mm256_load_si256(reinterpret_cast<const __m256i*>(excl_masks[ex_idx])));
                __m128i m = _mm_min_epu8(_mm256_castsi256_si128(masked), _mm256_extracti128_si256(masked, 1));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 8));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 4));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 2));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 1));
                const int min_v = _mm_cvtsi128_si32(m) & 0xFF;
                const __m256i vmin = _mm256_set1_epi8(static_cast<char>(min_v));
                const std::uint64_t ties = static_cast<std::uint32_t>(
                    _mm256_movemask_epi8(_mm256_cmpeq_epi8(masked, vmin)));
                return {g, min_v, min_v - cdeg[g], ties};
            }
#if defined(__BMI2__)
            if (vec_mode == 1) {
                __m256i sum = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[g]));
                if (__builtin_expect(!_mm256_testz_si256(sum, v_hb6), 0))
                    return evaluate_scalar(g, cur);
                sum = _mm256_or_si256(sum, _mm256_load_si256(reinterpret_cast<const __m256i*>(ex6[ex_idx])));
                __m256i diff = _mm256_sub_epi64(v_hb6, sum);
                int min_v = 0;
                while (_mm256_testz_si256(diff, v_hb6)) {
                    diff = _mm256_add_epi64(diff, v_lb6);
                    ++min_v;
                }
                alignas(32) std::uint64_t lanes[4];
                _mm256_store_si256(reinterpret_cast<__m256i*>(lanes), diff);
                constexpr std::uint64_t HMASK = 0x0820820820820820ULL;
                std::uint64_t ties = _pext_u64(lanes[0], HMASK)
                                   | (_pext_u64(lanes[1], HMASK) << 10)
                                   | (_pext_u64(lanes[2], HMASK) << 20)
                                   | (_pext_u64(lanes[3], HMASK) << 30);
                ties &= full & (cur >= 0 ? ~(std::uint64_t{1} << cur) : ~std::uint64_t{0});
                return {g, min_v, min_v - cdeg[g], ties};
            }
#endif
            {
                const __m256i m0 = _mm256_or_si256(
                    _mm256_load_si256(reinterpret_cast<const __m256i*>(cost64[g])),
                    _mm256_load_si256(reinterpret_cast<const __m256i*>(excl_masks[ex_idx])));
                const __m256i m1 = _mm256_or_si256(
                    _mm256_load_si256(reinterpret_cast<const __m256i*>(cost64[g] + 32)),
                    _mm256_load_si256(reinterpret_cast<const __m256i*>(excl_masks[ex_idx] + 32)));
                const __m256i m01 = _mm256_min_epu8(m0, m1);
                __m128i m = _mm_min_epu8(_mm256_castsi256_si128(m01), _mm256_extracti128_si256(m01, 1));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 8));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 4));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 2));
                m = _mm_min_epu8(m, _mm_srli_si128(m, 1));
                const int min_v = _mm_cvtsi128_si32(m) & 0xFF;
                const __m256i vmin = _mm256_set1_epi8(static_cast<char>(min_v));
                const std::uint32_t t0 = static_cast<std::uint32_t>(_mm256_movemask_epi8(_mm256_cmpeq_epi8(m0, vmin)));
                const std::uint32_t t1 = static_cast<std::uint32_t>(_mm256_movemask_epi8(_mm256_cmpeq_epi8(m1, vmin)));
                const std::uint64_t ties = static_cast<std::uint64_t>(t0) | (static_cast<std::uint64_t>(t1) << 32);
                return {g, min_v, min_v - cdeg[g], ties};
            }
#else
            (void)ex_idx;
            return evaluate_scalar(g, cur);
#endif
        };

        auto assign_fast = [&](int g, int new_val, int new_cost) {
            const int dg = deg[g];
            const int* ng = nbr_ptr[g];
            const int* rg = rev_ptr[g];
            const int old_val = choice[g];
            if (old_val >= 0) {
                if (log_) selected[groups.vertex[g * d + old_val]] = 0;
                if (use_mask) {
                    std::uint64_t cm = conf_mask[g];
                    conf_mask[g] = 0;
                    while (cm) {
                        const int j = __builtin_ctzll(cm);
                        cm &= cm - 1;
                        const int s = edge_slot[g][j];
                        edge_slot[g][j] = -1;
                        const int h = ng[j];
                        const int rk = rg[j];
                        conf_mask[h] &= ~(std::uint64_t{1} << rk);
                        edge_slot[h][rk] = -1;
                        --cdeg[h];
                        const ConfEdge last = conflicts.back();
                        conflicts.pop_back();
                        if (s < static_cast<int>(conflicts.size())) {
                            conflicts[s] = last;
                            edge_slot[last.a][last.ja] = static_cast<std::int16_t>(s);
                            edge_slot[last.b][last.jb] = static_cast<std::int16_t>(s);
                        }
                    }
                } else {
                    for (std::size_t i = 0; cdeg[g] > 0;) {
                        auto e = conflicts[i];
                        if (e.a != g && e.b != g) { ++i; continue; }
                        --cdeg[e.a];
                        --cdeg[e.b];
                        conflicts[i] = conflicts.back();
                        conflicts.pop_back();
                    }
                }
            }
            choice[g] = new_val;
            if (log_) selected[groups.vertex[g * d + new_val]] = 1;
            cdeg[g] = new_cost;

#if defined(__AVX2__)
            const std::uint8_t* new_v = ov_ptr[g] + static_cast<std::size_t>(new_val) * dg * stride;
            const std::uint8_t* old_v = (old_val >= 0) ? (ov_ptr[g] + static_cast<std::size_t>(old_val) * dg * stride) : nullptr;
            if (vec_mode == 0) {
                if (old_v) {
                    int j = 0;
                    for (; j + 1 < dg; j += 2) {
                        const int h0 = ng[j], h1 = ng[j + 1];
                        const std::size_t o0 = static_cast<std::size_t>(j) * 32;
                        const std::size_t o1 = o0 + 32;
                        __m256i c0 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h0]));
                        __m256i c1 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h1]));
                        c0 = _mm256_add_epi8(c0, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + o0)));
                        c1 = _mm256_add_epi8(c1, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + o1)));
                        c0 = _mm256_sub_epi8(c0, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + o0)));
                        c1 = _mm256_sub_epi8(c1, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + o1)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h0]), c0);
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h1]), c1);
                    }
                    if (j < dg) {
                        const int h = ng[j];
                        const std::size_t off = static_cast<std::size_t>(j) * 32;
                        __m256i c = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h]));
                        c = _mm256_add_epi8(c, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + off)));
                        c = _mm256_sub_epi8(c, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + off)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h]), c);
                    }
                } else {
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        __m256i c = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h]));
                        c = _mm256_add_epi8(c, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + static_cast<std::size_t>(j) * 32)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h]), c);
                    }
                }
                } else if (vec_mode == 1) {
                if (old_v) {
                    int j = 0;
                    for (; j + 1 < dg; j += 2) {
                        const int h0 = ng[j], h1 = ng[j + 1];
                        const std::size_t o0 = static_cast<std::size_t>(j) * 32;
                        const std::size_t o1 = o0 + 32;
                        __m256i c0 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h0]));
                        __m256i c1 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h1]));
                        c0 = _mm256_add_epi64(c0, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + o0)));
                        c1 = _mm256_add_epi64(c1, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + o1)));
                        c0 = _mm256_sub_epi64(c0, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + o0)));
                        c1 = _mm256_sub_epi64(c1, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + o1)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h0]), c0);
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h1]), c1);
                    }
                    if (j < dg) {
                        const int h = ng[j];
                        const std::size_t off = static_cast<std::size_t>(j) * 32;
                        __m256i c = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h]));
                        c = _mm256_add_epi64(c, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + off)));
                        c = _mm256_sub_epi64(c, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + off)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h]), c);
                    }
                } else {
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        __m256i c = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost32[h]));
                        c = _mm256_add_epi64(c, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + static_cast<std::size_t>(j) * 32)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost32[h]), c);
                    }
                }
            } else {
                if (old_v) {
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        const std::size_t off = static_cast<std::size_t>(j) * 64;
                        __m256i c0 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost64[h]));
                        c0 = _mm256_add_epi8(c0, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + off)));
                        c0 = _mm256_sub_epi8(c0, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + off)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost64[h]), c0);
                        __m256i c1 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost64[h] + 32));
                        c1 = _mm256_add_epi8(c1, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + off + 32)));
                        c1 = _mm256_sub_epi8(c1, _mm256_load_si256(reinterpret_cast<const __m256i*>(old_v + off + 32)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost64[h] + 32), c1);
                    }
                } else {
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        const std::size_t off = static_cast<std::size_t>(j) * 64;
                        __m256i c0 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost64[h]));
                        c0 = _mm256_add_epi8(c0, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + off)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost64[h]), c0);
                        __m256i c1 = _mm256_load_si256(reinterpret_cast<const __m256i*>(cost64[h] + 32));
                        c1 = _mm256_add_epi8(c1, _mm256_load_si256(reinterpret_cast<const __m256i*>(new_v + off + 32)));
                        _mm256_store_si256(reinterpret_cast<__m256i*>(cost64[h] + 32), c1);
                    }
                }
            }
#endif
            if (new_cost > 0) {
                int added = 0;
#if defined(__AVX2__)
                if (vec_mode == 0) {
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        const int ch = choice[h];
                        if (ch >= 0 && new_v[static_cast<std::size_t>(j) * 32 + ch]) {
                            const int rk = rg[j];
                            const int s = static_cast<int>(conflicts.size());
                            conflicts.push_back({static_cast<std::uint16_t>(g), static_cast<std::uint16_t>(h),
                                                 static_cast<std::uint16_t>(j), static_cast<std::uint16_t>(rk)});
                            if (use_mask) {
                                conf_mask[g] |= std::uint64_t{1} << j;
                                conf_mask[h] |= std::uint64_t{1} << rk;
                                edge_slot[g][j] = static_cast<std::int16_t>(s);
                                edge_slot[h][rk] = static_cast<std::int16_t>(s);
                            }
                            ++cdeg[h];
                            if (++added == new_cost) break;
                        }
                    }
#if defined(__BMI2__)
                } else if (vec_mode == 1) {
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        const int ch = choice[h];
                        if (ch >= 0) {
                            const auto* w64 = reinterpret_cast<const std::uint64_t*>(new_v + static_cast<std::size_t>(j) * 32);
                            if (w64[lane_idx[ch]] & lane_bit[ch]) {
                                const int rk = rg[j];
                                const int s = static_cast<int>(conflicts.size());
                                conflicts.push_back({static_cast<std::uint16_t>(g), static_cast<std::uint16_t>(h),
                                                     static_cast<std::uint16_t>(j), static_cast<std::uint16_t>(rk)});
                                if (use_mask) {
                                    conf_mask[g] |= std::uint64_t{1} << j;
                                    conf_mask[h] |= std::uint64_t{1} << rk;
                                    edge_slot[g][j] = static_cast<std::int16_t>(s);
                                    edge_slot[h][rk] = static_cast<std::int16_t>(s);
                                }
                                ++cdeg[h];
                                if (++added == new_cost) break;
                            }
                        }
                    }
#endif
                } else
#endif
                {
                    const std::uint64_t* frow = fb_ptr[g] + static_cast<std::size_t>(new_val) * dg;
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        const int ch = choice[h];
                        if (ch >= 0 && ((frow[j] >> ch) & 1ULL)) {
                            const int rk = rg[j];
                            const int s = static_cast<int>(conflicts.size());
                            conflicts.push_back({static_cast<std::uint16_t>(g), static_cast<std::uint16_t>(h),
                                                 static_cast<std::uint16_t>(j), static_cast<std::uint16_t>(rk)});
                            if (use_mask) {
                                conf_mask[g] |= std::uint64_t{1} << j;
                                conf_mask[h] |= std::uint64_t{1} << rk;
                                edge_slot[g][j] = static_cast<std::int16_t>(s);
                                edge_slot[h][rk] = static_cast<std::int16_t>(s);
                            }
                            ++cdeg[h];
                            if (++added == new_cost) break;
                        }
                    }
                }
            }
        };

        std::vector<int> order(count);
        std::iota(order.begin(), order.end(), 0);
        for (int i = count - 1; i > 0; --i) std::swap(order[i], order[rng_.index(i + 1)]);
        for (int g : order) {
            Move mv = evaluate(g);
            const int pick = pick_nth_bit(mv.ties, rng_.index(__builtin_popcountll(mv.ties)));
            assign_fast(g, pick, mv.min_cost);
        }

        // Exact MVC (for <= 24 conflicts) + re-augmenting clique extraction.
        std::vector<int> remaining(count), dropped_groups, clique;
        std::vector<int> vmap(count, -1);
        clique.reserve(count);
        dropped_groups.reserve(count);
        auto extract = [&]() {
            remaining = cdeg;
            dropped_groups.clear();
            if (conflicts.size() <= 24 && !conflicts.empty()) {
                std::vector<int> active_v;
                std::fill(vmap.begin(), vmap.end(), -1);
                std::uint64_t adj_c[48] = {};
                for (const auto& e : conflicts) {
                    if (vmap[e.a] < 0) { vmap[e.a] = static_cast<int>(active_v.size()); active_v.push_back(e.a); }
                    if (vmap[e.b] < 0) { vmap[e.b] = static_cast<int>(active_v.size()); active_v.push_back(e.b); }
                    const int ua = vmap[e.a], ub = vmap[e.b];
                    adj_c[ua] |= std::uint64_t{1} << ub;
                    adj_c[ub] |= std::uint64_t{1} << ua;
                }
                const int nv = static_cast<int>(active_v.size());
                int best_k = nv + 1;
                std::uint64_t best_cov = (std::uint64_t{1} << nv) - 1;
                auto dfs = [&](auto& self, std::uint64_t rem_mask, std::uint64_t cov_mask, int k) -> void {
                    if (k >= best_k) return;
                    int pick = -1, pick_d = 0;
                    for (std::uint64_t m = rem_mask; m; m &= m - 1) {
                        const int u = __builtin_ctzll(m);
                        const int du = __builtin_popcountll(adj_c[u] & rem_mask);
                        if (du > pick_d) { pick_d = du; pick = u; }
                    }
                    if (pick < 0) {
                        best_k = k;
                        best_cov = cov_mask;
                        return;
                    }
                    const std::uint64_t nbrs = adj_c[pick] & rem_mask;
                    self(self, rem_mask & ~(std::uint64_t{1} << pick),
                         cov_mask | (std::uint64_t{1} << pick), k + 1);
                    if (pick_d > 1) {
                        const int add_k = __builtin_popcountll(nbrs);
                        if (k + add_k < best_k) {
                            self(self, rem_mask & ~((std::uint64_t{1} << pick) | nbrs),
                                 cov_mask | nbrs, k + add_k);
                        }
                    }
                };
                dfs(dfs, (std::uint64_t{1} << nv) - 1, 0ULL, 0);
                for (int i = 0; i < nv; ++i) {
                    if ((best_cov >> i) & 1ULL) {
                        const int g = active_v[i];
                        remaining[g] = -1;
                        dropped_groups.push_back(g);
                    }
                }
            } else {
                while (true) {
                    int u = -1, best_d = 0;
                    for (int g = 0; g < count; ++g) {
                        if (remaining[g] > best_d) { best_d = remaining[g]; u = g; }
                    }
                    if (u < 0) break;
                    remaining[u] = -1;
                    dropped_groups.push_back(u);
                    for (const auto& e : conflicts) {
                        if (e.a == u && remaining[e.b] > 0) --remaining[e.b];
                        if (e.b == u && remaining[e.a] > 0) --remaining[e.a];
                    }
                }
            }
            std::vector<int> ext_choice = choice;
            for (int g : dropped_groups) {
                const int dg = deg[g];
                const int* ng = nbr_ptr[g];
                const std::uint64_t* fb = fb_ptr[g];
                for (int b = 0; b < d; ++b) {
                    const std::uint64_t* frow = fb + static_cast<std::size_t>(b) * dg;
                    bool ok = true;
                    for (int j = 0; j < dg; ++j) {
                        const int h = ng[j];
                        if (remaining[h] >= 0 && ((frow[j] >> ext_choice[h]) & 1ULL)) {
                            ok = false;
                            break;
                        }
                    }
                    if (ok) {
                        ext_choice[g] = b;
                        remaining[g] = 0;
                        break;
                    }
                }
            }
            clique.clear();
            for (int g = 0; g < count; ++g)
                if (remaining[g] >= 0) clique.push_back(groups.vertex[g * d + ext_choice[g]]);
            if (clique.size() > best_.size()) {
                best_ = clique;
                if (shared_) shared_->publish(static_cast<int>(best_.size()), best_);
            }
        };

        int last = -1;
#ifdef POLICY
        Perturb perturb(rng_, graph_);
#endif
        std::size_t low = conflicts.size() + 1;
        for (std::uint64_t step = 1; ; ++step) {
#ifdef POLICY
            perturb.observe(step, conflicts.size(), best_.size());
#if POLICY == 5
            if (step > 8192) return true;
#endif
#endif
            if (conflicts.size() < low ||
                (conflicts.size() <= 2 && best_.size() < static_cast<std::size_t>(count - 1)) ||
                ((step & 4095u) == 0 && conflicts.size() <= low + 4)) {
                low = std::min(low, conflicts.size());
                extract();
            }
            if (best_.size() == static_cast<std::size_t>(count)) {
                if (shared_) shared_->mark_solved();
                return true;
            }
            if (step == 2048u && best_.size() * 2 < static_cast<std::size_t>(count)) {
                return false;
            }
            if ((step & 1023u) == 0) {
                if (shared_ && (shared_->is_solved() || shared_->reached(count))) return true;
                const auto now = Clock::now();
                if (now >= deadline_) return true;
                if (log_) log_->sample(now, deadline_, "repair", selected);
            }
            if (__builtin_expect(conflicts.size() <= 2, 0)) {
                int cand_g[2];
                int ncand = 0;
                if (conflicts.size() == 1) {
                    cand_g[ncand++] = conflicts[0].a;
                    cand_g[ncand++] = conflicts[0].b;
                } else {
                    const auto c0 = conflicts[0], c1 = conflicts[1];
                    if (c0.a == c1.a || c0.a == c1.b) cand_g[ncand++] = c0.a;
                    else if (c0.b == c1.a || c0.b == c1.b) cand_g[ncand++] = c0.b;
                }
                bool rescued = false;
                for (int ci = 0; ci < ncand && !rescued; ++ci) {
                    const int g = cand_g[ci];
                    const int dg = deg[g];
                    const int* ng = nbr_ptr[g];
                    const std::uint64_t* fb = fb_ptr[g];
                    const int old_v = choice[g];
                    for (int va = 0; va < d && !rescued; ++va) {
                        if (va == old_v) continue;
                        const std::uint64_t* new_row = fb + static_cast<std::size_t>(va) * dg;
                        int c_idx = -1, c_cnt = 0;
                        for (int j = 0; j < dg; ++j) {
                            const int h = ng[j];
                            if ((new_row[j] >> choice[h]) & 1ULL) {
                                c_idx = j;
                                if (++c_cnt > 1) break;
                            }
                        }
                        if (c_cnt == 0) {
                            assign_fast(g, va, 0);
                            rescued = true;
                            break;
                        }
                        if (c_cnt == 1) {
                            const int h = ng[c_idx];
                            const std::uint64_t nm = new_row[c_idx];
                            const int dh = deg[h];
                            const int* nh = nbr_ptr[h];
                            const std::uint64_t* fbh = fb_ptr[h];
                            for (int vh = 0; vh < d; ++vh) {
                                if (vh == choice[h] || ((nm >> vh) & 1ULL)) continue;
                                const std::uint64_t* frow_h = fbh + static_cast<std::size_t>(vh) * dh;
                                bool ok = true;
                                for (int k = 0; k < dh; ++k) {
                                    const int q = nh[k];
                                    if (q != g && ((frow_h[k] >> choice[q]) & 1ULL)) { ok = false; break; }
                                }
                                if (ok) {
                                    assign_fast(g, va, 1);
                                    assign_fast(h, vh, 0);
                                    rescued = true;
                                    break;
                                }
                            }
                        }
                    }
                }
                if (rescued) continue;
            }
            const auto ce = conflicts[rng_.index(static_cast<int>(conflicts.size()))];
            int a = ce.a, b = ce.b;
            if (a == last || (b != last && age[b] < age[a])) std::swap(a, b);
#ifdef POLICY
            if (b != last && perturb.reverse(step, conflicts.size(),
                    step - age[b] < 16, deg[b] > deg[a])) std::swap(a, b);
#endif
            Move mv = evaluate(a);
            if (mv.delta > 0 && b != last) {
                Move other = evaluate(b);
                const int x = __builtin_popcountll(mv.ties);
                const int y = __builtin_popcountll(other.ties);
                if (other.delta < mv.delta || (other.delta == mv.delta && rng_.index(x + y) < y))
                    mv = other;
            }
            const int pick = pick_nth_bit(mv.ties, rng_.index(__builtin_popcountll(mv.ties)));
            assign_fast(mv.group, pick, mv.min_cost);
            last = mv.group;
            age[last] = step;
        }
    }

    // Steiner-triple core search (e.g. MANN_a27/45/81).
    void triples(const TripleSystem& sys) {
        const int m = static_cast<int>(sys.core.size());
        std::vector<unsigned char> chosen(m, 0);
        std::vector<int> blocked(m, 0);
        std::vector<std::uint64_t> tabu(m, 0);
        int size = 0;
        auto flip = [&](int v) {
            chosen[v] ^= 1;
            const int change = chosen[v] ? 1 : -1;
            size += change;
            for (auto [x, y] : sys.opposite[v]) {
                if (chosen[x]) blocked[y] += change;
                if (chosen[y]) blocked[x] += change;
            }
        };
        for (std::uint64_t step = 1; ; ++step) {
            if ((step & 255u) == 0 && stopped()) return;
            int add = -1, best = INT_MAX, ties = 0;
            for (int i = 0; i < m; ++i) {
                if (chosen[i] || (blocked[i] && tabu[i] > step)) continue;
                if (blocked[i] < best) { best = blocked[i]; ties = 0; }
                if (blocked[i] == best && rng_.index(++ties) == 0) add = i;
            }
            if (add < 0) {
                if (size == m) return;
                std::fill(tabu.begin(), tabu.end(), 0);
                continue;
            }
            for (auto [x, y] : sys.opposite[add]) {
                if (!chosen[x] || !chosen[y]) continue;
                const int drop = rng_.index(2) ? x : y;
                flip(drop);
                tabu[drop] = step + 3 + rng_.index(5);
            }
            flip(add);
            if (sys.triangles.size() + static_cast<std::size_t>(size) <= best_.size()) continue;
            best_.clear();
            for (int i = 0; i < m; ++i) if (chosen[i]) best_.push_back(sys.core[i]);
            for (const auto& t : sys.triangles) {
                for (int i = 0; i < 3; ++i) if (!chosen[t.anchor[i]]) {
                    best_.push_back(t.leaf[i]);
                    break;
                }
            }
            if (shared_) shared_->publish(static_cast<int>(best_.size()), best_);
        }
    }

    Solution result() { return {static_cast<int>(best_.size()), std::move(best_)}; }

private:
    const Graph& graph_;
    FastRng rng_;
    Clock::time_point deadline_;
    Exchange* shared_;
    WorkerLog* log_;
    std::vector<int> rank_;
    std::vector<unsigned char> member_;
    std::vector<int> position_;
    std::vector<std::uint64_t> clique_bits_;
    std::vector<int> clique_;
    std::vector<int> best_;
    std::vector<std::uint64_t> available_;
    std::vector<std::uint64_t> zero_pen_bits_;
    std::vector<int> penalty_, penalized_;
    std::vector<std::uint32_t> plateau_visit_;
    std::uint32_t plateau_id_ = 1;
    std::vector<int> ties_;
    std::vector<std::pair<int, int>> c1_;
    std::vector<int> blocker_cnt_;

    inline bool stopped() const {
        return (shared_ && shared_->is_solved()) || Clock::now() >= deadline_;
    }

    inline void clear_clique() {
        for (int u : clique_) {
            member_[u] = 0;
            position_[u] = -1;
            clique_bits_[u >> 6] &= ~(std::uint64_t{1} << (u & 63));
        }
        clique_.clear();
    }

    inline void add_fast(int u) {
        member_[u] = 1;
        position_[u] = static_cast<int>(clique_.size());
        clique_bits_[u >> 6] |= std::uint64_t{1} << (u & 63);
        clique_.push_back(u);
        if (clique_.size() > best_.size()) {
            best_ = clique_;
            if (shared_) shared_->publish(static_cast<int>(best_.size()), best_);
        }
    }

    inline void remove_fast(int u) {
        const int p = position_[u];
        const int last = clique_.back();
        clique_[p] = last;
        position_[last] = p;
        clique_.pop_back();
        position_[u] = -1;
        member_[u] = 0;
        clique_bits_[u >> 6] &= ~(std::uint64_t{1} << (u & 63));
    }

    void rebuild_available() {
        const int words = graph_.words;
        for (int w = 0; w < words; ++w) {
            std::uint64_t bits = (w == words - 1) ? graph_.last_mask : ~std::uint64_t{0};
            for (int u : clique_) {
                bits &= graph_.neighbors(u)[w];
                if (!bits) break;
            }
            available_[w] = bits;
        }
    }

    inline int pick_random_from_bits(const std::uint64_t* mask) {
        const int words = graph_.words;
        int total = 0;
        for (int w = 0; w < words; ++w) total += __builtin_popcountll(mask[w]);
        if (total == 0) return -1;
        int skip = rng_.index(total);
        for (int w = 0; w < words; ++w) {
            const std::uint64_t b = mask[w];
            const int cnt = __builtin_popcountll(b);
            if (skip < cnt) return (w << 6) + pick_nth_bit(b, skip);
            skip -= cnt;
        }
        return -1;
    }

    inline int pick_random_from_and(const std::uint64_t* a, const std::uint64_t* b) {
        const int words = graph_.words;
        int total = 0;
        for (int w = 0; w < words; ++w) total += __builtin_popcountll(a[w] & b[w]);
        if (total == 0) return -1;
        int skip = rng_.index(total);
        for (int w = 0; w < words; ++w) {
            const std::uint64_t m = a[w] & b[w];
            const int cnt = __builtin_popcountll(m);
            if (skip < cnt) return (w << 6) + pick_nth_bit(m, skip);
            skip -= cnt;
        }
        return -1;
    }

    enum class SelectMode { Penalty, Random, SubDegree, Overlap };

    void grow_bit(SelectMode mode, std::uint32_t pid, Clock::time_point phase_end,
                  const std::vector<int>& overlap) {
        const int words = graph_.words;
        const int n = graph_.n;
        const int ov_noise = std::max(1, n / 3);
        int adds = 0;
        while (true) {
            if ((++adds & 15) == 0 && Clock::now() >= phase_end) break;
            int chosen = -1;
            if (mode == SelectMode::Overlap && !overlap.empty()) {
                int best_sc = INT_MIN;
                for (int w = 0; w < words; ++w) {
                    for (auto bits = available_[w]; bits; bits &= bits - 1) {
                        const int v = (w << 6) + __builtin_ctzll(bits);
                        const int sc = rng_.index(ov_noise) - overlap[v];
                        if (sc > best_sc) { best_sc = sc; chosen = v; }
                    }
                }
            } else if (mode == SelectMode::Random) {
                chosen = pick_random_from_bits(available_.data());
            } else if (mode == SelectMode::Penalty) {
                chosen = pick_random_from_and(available_.data(), zero_pen_bits_.data());
                if (chosen < 0) {
                    int min_p = INT_MAX;
                    ties_.clear();
                    for (int w = 0; w < words; ++w) {
                        for (auto bits = available_[w]; bits; bits &= bits - 1) {
                            const int v = (w << 6) + __builtin_ctzll(bits);
                            const int p = penalty_[v];
                            if (p < min_p) { min_p = p; ties_.clear(); ties_.push_back(v); }
                            else if (p == min_p) { ties_.push_back(v); }
                        }
                    }
                    if (!ties_.empty())
                        chosen = ties_[rng_.index(static_cast<int>(ties_.size()))];
                }
            } else {
                ties_.clear();
                for (int w = 0; w < words; ++w) {
                    for (auto bits = available_[w]; bits; bits &= bits - 1)
                        ties_.push_back((w << 6) + __builtin_ctzll(bits));
                }
                const int sz = static_cast<int>(ties_.size());
                if (sz == 1) {
                    chosen = ties_[0];
                } else if (sz > 64) {
                    int best_sc = INT_MIN;
                    for (int v : ties_) {
                        const int sc = graph_.degree[v] * 8 + rng_.index(32);
                        if (sc > best_sc) { best_sc = sc; chosen = v; }
                    }
                } else if (sz > 1) {
                    int best_d = -1, best_cnt = 0;
                    for (int v : ties_) {
                        const auto* row = graph_.neighbors(v);
                        int d = 0;
                        for (int w = 0; w < words; ++w)
                            d += __builtin_popcountll(row[w] & available_[w]);
                        if (d > best_d) { best_d = d; chosen = v; best_cnt = 1; }
                        else if (d == best_d && rng_.index(++best_cnt) == 0) chosen = v;
                    }
                }
            }
            if (chosen < 0) break;
            add_fast(chosen);
            plateau_visit_[chosen] = pid;
            const auto* row = graph_.neighbors(chosen);
            for (int w = 0; w < words; ++w) available_[w] &= row[w];
        }
    }

    void collect_c1() {
        c1_.clear();
        const int words = graph_.words;
        const int* clq = clique_.data();
        const int csz = static_cast<int>(clique_.size());
        for (int w = 0; w < words; ++w) {
            std::uint64_t zero = (w == words - 1) ? graph_.last_mask : ~std::uint64_t{0};
            std::uint64_t one = zero;
            for (int i = 0; i < csz; ++i) {
                const auto row = graph_.neighbors(clq[i])[w];
                one = (one & row) | zero;
                zero &= row;
                if (!one) break;
            }
            std::uint64_t bits = (one & ~zero) & ~clique_bits_[w];
            while (bits) {
                const int v = (w << 6) + __builtin_ctzll(bits);
                bits &= bits - 1;
                for (int i = 0; i < csz; ++i) {
                    const int u = clq[i];
                    if (!graph_.adjacent(u, v)) {
                        c1_.emplace_back(v, u);
                        break;
                    }
                }
            }
        }
    }

    bool bit_pls(unsigned profile, bool fresh, Clock::time_point phase_end,
                 const std::vector<int>& overlap) {
        const int n = graph_.n;
        const bool has_ov = !overlap.empty();
        struct Phase { SelectMode mode; int pd; int iters; };
        const Phase sched_ov[] = {
            {SelectMode::Overlap,   10, 120},
            {SelectMode::SubDegree, 2,  24},
            {SelectMode::Penalty,   10, 100},
            {SelectMode::Overlap,   25, 120},
            {SelectMode::Penalty,   35, 100},
            {SelectMode::Random,    5,  60},
        };
        const Phase sched_std[] = {
            {SelectMode::SubDegree, 2,  32},
            {SelectMode::Penalty,   10, 120},
            {SelectMode::Penalty,   25, 120},
            {SelectMode::Penalty,   50, 120},
            {SelectMode::Random,    5,  60},
        };
        const Phase* schedule = has_ov ? sched_ov : sched_std;
        const int num_phases = has_ov ? 6 : 5;
        const std::uint64_t restart_mask = (profile % 4 == 1) ? 3u : (profile % 4 == 2 ? 15u : 7u);
        int phase_idx = has_ov ? static_cast<int>(profile % num_phases)
                               : ((profile == 0) ? 0 : static_cast<int>(1 + (profile % 4)));
        int phase_rem = schedule[phase_idx].iters;

        clear_clique();
        add_fast(profile == 0 ? rank_[0] : rng_.index(n));
        rebuild_available();

        std::uint64_t optima = 0;
        std::uint64_t step_ctr = 0;
        int last_pert = -1;
        const std::size_t deg_bound = static_cast<std::size_t>(graph_.degree[rank_[0]] + 1);

        while (true) {
            if ((++step_ctr & 31u) == 0) {
                if (shared_ && shared_->is_solved()) break;
                const auto tick = Clock::now();
                if (tick >= phase_end) break;
                if (log_) log_->sample(tick, deadline_, "swap", member_);
            }
            const Phase& ph = schedule[phase_idx];
            if (++plateau_id_ == 0) {
                std::fill(plateau_visit_.begin(), plateau_visit_.end(), 0);
                plateau_id_ = 1;
            }
            const std::uint32_t pid = plateau_id_;

            grow_bit(ph.mode, pid, phase_end, overlap);
            if (best_.size() == deg_bound) {
                if (shared_) shared_->mark_solved();
                return true;
            }

            int plateau_steps = 0;
            const int max_plateau = std::max(40, 2 * static_cast<int>(best_.size()));
            const bool big_clique = clique_.size() > 64;
            while (plateau_steps < max_plateau) {
                if (big_clique || (plateau_steps & 7) == 0) {
                    const auto tick = Clock::now();
                    if (tick >= phase_end || (shared_ && shared_->is_solved())) break;
                    if (log_) log_->sample(tick, deadline_, "swap", member_);
                }
                collect_c1();
                if (c1_.empty()) break;

                bool improved = false;
                const int c1sz = static_cast<int>(c1_.size());
                if (c1sz >= 2 && c1sz <= 96) {
                    for (auto [v, r] : c1_) ++blocker_cnt_[r];
                    for (int i = 0; i < c1sz && !improved; ++i) {
                        const int u = c1_[i].first;
                        const int r = c1_[i].second;
                        if (blocker_cnt_[r] < 2) continue;
                        for (int j = i + 1; j < c1sz; ++j) {
                            if (c1_[j].second == r && graph_.adjacent(u, c1_[j].first)) {
                                remove_fast(r);
                                add_fast(u);
                                add_fast(c1_[j].first);
                                plateau_visit_[u] = pid;
                                plateau_visit_[c1_[j].first] = pid;
                                rebuild_available();
                                grow_bit(ph.mode, pid, phase_end, overlap);
                                improved = true;
                                break;
                            }
                        }
                    }
                    for (auto [v, r] : c1_) blocker_cnt_[r] = 0;
                }
                if (improved) {
                    plateau_steps = 0;
                    continue;
                }

                int chosen_idx = -1;
                if (ph.mode == SelectMode::Random) {
                    ties_.clear();
                    for (int i = 0; i < c1sz; ++i)
                        if (plateau_visit_[c1_[i].first] != pid) ties_.push_back(i);
                    if (!ties_.empty())
                        chosen_idx = ties_[rng_.index(static_cast<int>(ties_.size()))];
                } else if (ph.mode == SelectMode::Penalty || ph.mode == SelectMode::Overlap) {
                    int min_p = INT_MAX;
                    ties_.clear();
                    for (int i = 0; i < c1sz; ++i) {
                        const int v = c1_[i].first;
                        if (plateau_visit_[v] == pid) continue;
                        const int p = penalty_[v];
                        if (p < min_p) { min_p = p; ties_.clear(); ties_.push_back(i); }
                        else if (p == min_p) { ties_.push_back(i); }
                    }
                    if (!ties_.empty())
                        chosen_idx = ties_[rng_.index(static_cast<int>(ties_.size()))];
                } else {
                    int best_sc = INT_MIN;
                    ties_.clear();
                    for (int i = 0; i < c1sz; ++i) {
                        const int v = c1_[i].first;
                        if (plateau_visit_[v] == pid) continue;
                        const int sc = (graph_.degree[v] - graph_.degree[c1_[i].second]) * 4 + rng_.index(64);
                        if (sc > best_sc) { best_sc = sc; ties_.clear(); ties_.push_back(i); }
                        else if (sc == best_sc) { ties_.push_back(i); }
                    }
                    if (!ties_.empty())
                        chosen_idx = ties_[rng_.index(static_cast<int>(ties_.size()))];
                }

                if (chosen_idx < 0) break;
                const int v = c1_[chosen_idx].first;
                const int r = c1_[chosen_idx].second;
                plateau_visit_[r] = pid;
                plateau_visit_[v] = pid;
                remove_fast(r);
                add_fast(v);
                if (c1sz > 96) {
                    rebuild_available();
                    grow_bit(ph.mode, pid, phase_end, overlap);
                }
                ++plateau_steps;
            }

            for (int u : clique_) {
                if (penalty_[u] == 0) {
                    penalized_.push_back(u);
                    zero_pen_bits_[u >> 6] &= ~(std::uint64_t{1} << (u & 63));
                }
                if (penalty_[u] < 1000000) ++penalty_[u];
            }
            ++optima;
            if (ph.pd > 0 && (optima % static_cast<std::uint64_t>(ph.pd)) == 0) {
                for (int i = static_cast<int>(penalized_.size()) - 1; i >= 0; --i) {
                    const int v = penalized_[i];
                    if (--penalty_[v] == 0) {
                        const int last = penalized_.back();
                        penalized_[i] = last;
                        penalized_.pop_back();
                        zero_pen_bits_[v >> 6] |= std::uint64_t{1} << (v & 63);
                    }
                }
            }

            if (--phase_rem <= 0) {
                phase_idx = (phase_idx + 1) % num_phases;
                phase_rem = schedule[phase_idx].iters;
            }

            if (!fresh && shared_ && (optima & 63u) == 0 &&
                shared_->adopt(static_cast<int>(best_.size()), best_)) {
                clear_clique();
                for (int v : best_) add_fast(v);
                // Import and restart periods coincide. Grow the imported clique first.
                rebuild_available();
                continue;
            }

            const std::uint64_t rmask = (ph.mode == SelectMode::SubDegree || ph.mode == SelectMode::Overlap)
                ? 3u : restart_mask;
            const bool do_restart = clique_.empty() || ((optima & rmask) == 0) || (plateau_steps == 0);
            if (do_restart) {
                clear_clique();
                int v = -1;
                if (ph.mode == SelectMode::SubDegree) {
                    v = rank_[rng_.index(std::min(n, 64))];
                } else {
                    v = pick_random_from_bits(zero_pen_bits_.data());
                }
                if (v < 0) v = rng_.index(n);
                add_fast(v);
                last_pert = v;
                rebuild_available();
            } else {
                int v = -1, best_p = INT_MAX;
                for (int t = 0; t < 8; ++t) {
                    const int cand = rng_.index(n);
                    if (!member_[cand] && cand != last_pert && penalty_[cand] < best_p) {
                        best_p = penalty_[cand];
                        v = cand;
                        if (best_p == 0) break;
                    }
                }
                if (v < 0) {
                    clear_clique();
                    v = rng_.index(n);
                    add_fast(v);
                } else {
                    for (int i = static_cast<int>(clique_.size()) - 1; i >= 0; --i) {
                        const int u = clique_[i];
                        if (!graph_.adjacent(u, v)) remove_fast(u);
                    }
                    add_fast(v);
                }
                last_pert = v;
                rebuild_available();
            }
        }
        return false;
    }

    // A maximum independent set in the complement is a maximum clique.
    bool solve_bipartite(const std::vector<int>& head, const std::vector<std::uint16_t>& nbr) {
        const int n = graph_.n;
        std::vector<int> side(n, -1), queue;
        queue.reserve(n);
        for (int root = 0; root < n; ++root) {
            if (side[root] >= 0) continue;
            side[root] = 0;
            queue.clear();
            queue.push_back(root);
            for (std::size_t i = 0; i < queue.size(); ++i) {
                const int u = queue[i];
                for (int k = head[u]; k < head[u + 1]; ++k) {
                    const int v = nbr[k];
                    if (side[v] == side[u]) return false;
                    if (side[v] >= 0) continue;
                    side[v] = 1 - side[u];
                    queue.push_back(v);
                }
            }
        }

        // Start with a maximal matching, then augment along alternating paths.
        std::vector<int> mate(n, -1), parent(n);
        for (int u = 0; u < n; ++u) {
            if (side[u]) continue;
            for (int k = head[u]; k < head[u + 1]; ++k) {
                const int v = nbr[k];
                if (mate[v] >= 0) continue;
                mate[u] = v;
                mate[v] = u;
                break;
            }
        }
        while (true) {
            std::fill(parent.begin(), parent.end(), -1);
            queue.clear();
            for (int u = 0; u < n; ++u) {
                if (!side[u] && mate[u] < 0) {
                    parent[u] = u;
                    queue.push_back(u);
                }
            }
            int end = -1;
            for (std::size_t i = 0; i < queue.size() && end < 0; ++i) {
                const int u = queue[i];
                for (int k = head[u]; k < head[u + 1]; ++k) {
                    const int v = nbr[k];
                    if (parent[v] >= 0) continue;
                    parent[v] = u;
                    if (mate[v] < 0) {
                        end = v;
                        break;
                    }
                    parent[mate[v]] = v;
                    queue.push_back(mate[v]);
                }
            }
            if (end < 0) break;
            while (end >= 0) {
                const int u = parent[end];
                mate[end] = u;
                std::swap(end, mate[u]);
            }
            if (stopped()) {
                // Keep a feasible color class if the matching budget expires.
                const int left = std::count(side.begin(), side.end(), 0);
                if (std::max(left, n - left) > static_cast<int>(best_.size())) {
                    best_.clear();
                    for (int v = 0; v < n; ++v)
                        if (side[v] == (left < n - left)) best_.push_back(v);
                }
                return true;
            }
        }

        // By König's theorem, reachable left and unreachable right vertices
        // form a maximum independent set when no augmenting path remains.
        best_.clear();
        for (int v = 0; v < n; ++v)
            if (side[v] ? parent[v] < 0 : parent[v] >= 0) best_.push_back(v);
        if (shared_) {
            shared_->publish(static_cast<int>(best_.size()), best_);
            shared_->mark_solved();
        }
        return true;
    }

    // Flat-CSR weighted repair with merged bit-31 eff_cost, packed VState,
    // NuMVC adaptive weight forgetting, and Generalized Star Unweighted Aspiration.
    void repair_csr(unsigned profile, unsigned restart_interval) {
        const int n = graph_.n;
        std::vector<int> head(n + 1, 0);
        for (int u = 0; u < n; ++u) head[u + 1] = head[u] + (n - 1 - graph_.degree[u]);
        const int total_dir = head[n];
        const int m_comp = total_dir / 2;

        if (m_comp == 0) {
            best_.resize(n);
            std::iota(best_.begin(), best_.end(), 0);
            if (shared_) {
                shared_->publish(n, best_);
                shared_->mark_solved();
            }
            return;
        }

        std::vector<std::uint16_t> nbr_v(total_dir);
        std::vector<int> nbr_e(total_dir);
        std::vector<std::uint16_t> edge_u(m_comp), edge_v(m_comp);
        std::vector<int> edge_slot(m_comp, -1);
        std::vector<std::int32_t> weight(m_comp, 1);

        std::vector<int> cursor(head.begin(), head.begin() + n);
        int eid = 0;
        for (int u = 0; u < n; ++u) {
            if ((u & 63) == 0 && stopped()) return;
            const auto* row = graph_.neighbors(u);
            const int max_w = u >> 6;
            for (int w = 0; w <= max_w; ++w) {
                std::uint64_t bits = ~row[w];
                if (w == max_w) {
                    const int rem = u & 63;
                    bits &= rem ? ((std::uint64_t{1} << rem) - 1) : 0ULL;
                }
                while (bits) {
                    const int v = (w << 6) + __builtin_ctzll(bits);
                    bits &= bits - 1;
                    edge_u[eid] = static_cast<std::uint16_t>(u);
                    edge_v[eid] = static_cast<std::uint16_t>(v);
                    const int pu = cursor[u]++;
                    const int pv = cursor[v]++;
                    nbr_v[pu] = static_cast<std::uint16_t>(v);
                    nbr_e[pu] = eid;
                    nbr_v[pv] = static_cast<std::uint16_t>(u);
                    nbr_e[pv] = eid;
                    ++eid;
                }
            }
        }

        constexpr std::uint32_t IN_BIT = 0x80000000u;
        constexpr std::uint32_t UNCH_BIT = 0x40000000u;
        constexpr std::uint32_t COST_MASK = 0x3FFFFFFFu;
        const std::uint32_t unch_mask = (profile % 4 == 2) ? UNCH_BIT : 0u;
        struct VState { std::uint16_t uconf = 0; std::uint8_t selected = 0; std::uint8_t changed = 1; };
        std::vector<std::uint32_t> eff_cost(n, 0);
        std::vector<VState> vst(n);
        std::vector<std::uint32_t> age(n, 0);
        std::vector<unsigned char> sel_log(log_ ? n : 0, 0);
        std::vector<int> active;
        active.reserve(std::min(m_comp, 4096));

        for (int v = 0; v < n; ++v) age[v] = static_cast<std::uint32_t>(rng_.index(n));

        const bool sparse = n >= 512 && m_comp <= 6 * n;
        if (m_comp <= 6 * n && solve_bipartite(head, nbr_v)) return;

        const int blocks = (n + 63) / 64;
        std::vector<std::uint64_t> affected;
        std::vector<std::uint32_t> block_min;
        const std::uint64_t all_blocks = (blocks >= 64) ? ~std::uint64_t{0} : ((std::uint64_t{1} << blocks) - 1);
        std::uint64_t dirty = all_blocks;
        if (sparse) {
            eff_cost.resize(blocks * 64, IN_BIT);
            block_min.assign(blocks, IN_BIT);
            affected.assign(n, 0);
            for (int v = 0; v < n; ++v) {
                affected[v] = std::uint64_t{1} << (v >> 6);
                for (int k = head[v], e = head[v + 1]; k < e; ++k)
                    affected[v] |= std::uint64_t{1} << (nbr_v[k] >> 6);
            }
        }

        auto flip = [&](int u, std::uint32_t step) {
            const std::uint8_t now_in = vst[u].selected ^ 1;
            vst[u].selected = now_in;
            vst[u].changed = 0;
            eff_cost[u] = (eff_cost[u] ^ IN_BIT) | unch_mask;
            if (sparse) dirty |= affected[u];
            age[u] = step;
            if (log_) sel_log[u] = now_in;
            const int begin = head[u], end = head[u + 1];
            const std::uint16_t* nv = nbr_v.data();
            const int* ne = nbr_e.data();
            const std::int32_t* wt = weight.data();
            std::uint32_t* ec = eff_cost.data();
            VState* vs = vst.data();
            if (now_in) {
                for (int k = begin; k < end; ++k) {
                    const int v = nv[k];
                    const int id = ne[k];
                    ec[v] = (ec[v] + static_cast<std::uint32_t>(wt[id])) & ~UNCH_BIT;
                    ++vs[v].uconf;
                    vs[v].changed = 1;
                    if (__builtin_expect(vs[v].selected, 0)) {
                        edge_slot[id] = static_cast<int>(active.size());
                        active.push_back(id);
                    }
                }
            } else {
                for (int k = begin; k < end; ++k) {
                    const int v = nv[k];
                    const int id = ne[k];
                    ec[v] = (ec[v] - static_cast<std::uint32_t>(wt[id])) & ~UNCH_BIT;
                    --vs[v].uconf;
                    vs[v].changed = 1;
                    if (__builtin_expect(vs[v].selected, 0)) {
                        const int slot = edge_slot[id];
                        const int back = active.back();
                        active[slot] = back;
                        edge_slot[back] = slot;
                        active.pop_back();
                        edge_slot[id] = -1;
                    }
                }
            }
        };

        if (!sparse && best_.size() <= 2) {
            std::vector<int> order(n);
            std::iota(order.begin(), order.end(), 0);
            if (profile % 4 == 2) {
                for (int i = n - 1; i > 0; --i) std::swap(order[i], order[rng_.index(i + 1)]);
            } else {
                std::sort(order.begin(), order.end(), [&](int a, int b) {
                    const int da = graph_.degree[a], db = graph_.degree[b];
                    if (da != db) return da > db;
                    return age[a] < age[b];
                });
            }
            best_.clear();
            for (int v : order) {
                if (vst[v].uconf == 0) {
                    flip(v, 0);
                    best_.push_back(v);
                }
            }
        } else {
            for (int u : best_) flip(u, 0);
        }
        if (shared_) shared_->publish(static_cast<int>(best_.size()), best_);
        if (static_cast<int>(best_.size()) == n) {
            if (shared_) shared_->mark_solved();
            return;
        }

        const std::int32_t min_weight = (profile % 4 == 1) ? 0 : 1;
        const std::int64_t threshold = std::max(1, (profile % 4 == 2) ? (n / 3) : (n / 2));
        std::int64_t delta_total_weight = 0;
        std::int64_t ave_weight = 1;

        int dropped = -1;
        std::uint64_t next_restart = static_cast<std::uint64_t>(n) + restart_interval;

        auto find_star_rescue = [&](int center, int forbid) -> int {
            int best_w = -1;
            std::uint32_t best_age = 0xFFFFFFFFu;
            for (int k = head[center], e = head[center + 1]; k < e; ++k) {
                const int w = nbr_v[k];
                if (w != forbid && !vst[w].selected && vst[w].uconf == 1 && (age[w] < best_age || best_w < 0)) {
                    best_age = age[w];
                    best_w = w;
                }
            }
            return best_w;
        };

        for (std::uint64_t iteration = n; ; ++iteration) {
            const auto step = static_cast<std::uint32_t>(iteration);
            const bool expand = active.empty();
            if (expand) {
                if (iteration > static_cast<std::uint64_t>(n)) {
                    best_.clear();
                    for (int v = 0; v < n; ++v) if (vst[v].selected) best_.push_back(v);
                }
                if (shared_) shared_->publish(static_cast<int>(best_.size()), best_);
                if (static_cast<int>(best_.size()) == n) {
                    if (shared_) shared_->mark_solved();
                    return;
                }
                dropped = -1;
                next_restart = iteration + restart_interval;
            }
            if ((iteration & 255u) == 0) {
                if (shared_ && shared_->is_solved()) break;
                const auto tick = Clock::now();
                if (tick >= deadline_) break;
                if (log_) log_->sample(tick, deadline_, "repair", sel_log);
            }
            if (shared_ && (step & 4095u) == 0 &&
                shared_->adopt(static_cast<int>(best_.size()), best_)) {
                for (int v = 0; v < n; ++v) if (vst[v].selected) flip(v, step);
                for (int v : best_) flip(v, step);
                dropped = -1;
                continue;
            }
            if (!expand && restart_interval && iteration >= next_restart) {
                for (int v = 0; v < n; ++v) if (vst[v].selected) flip(v, step);
                for (int v : best_) flip(v, step);
                int extra = rng_.index(n);
                while (vst[extra].selected) extra = (extra + 1) % n;
                flip(extra, step);
                dropped = -1;
                next_restart = iteration + restart_interval;
                continue;
            }

            // Generalized Star Unweighted Aspiration (active on denser complements).
            if (!expand && !sparse) {
                const int asz = static_cast<int>(active.size());
                const int cid0 = active[0];
                const int cu = edge_u[cid0], cv = edge_v[cid0];
                int rescue_drop = -1, rescue_add = -1;
                if (vst[cu].uconf == asz) {
                    rescue_add = find_star_rescue(cu, dropped);
                    if (rescue_add >= 0) rescue_drop = cu;
                }
                if (rescue_add < 0 && vst[cv].uconf == asz) {
                    rescue_add = find_star_rescue(cv, dropped);
                    if (rescue_add >= 0) rescue_drop = cv;
                }
                if (rescue_add >= 0) {
                    flip(rescue_drop, step);
                    flip(rescue_add, step);
                    dropped = rescue_drop;
                    continue;
                }
            } else if (expand && !sparse) {
                int free_v = -1;
                std::uint32_t best_age = 0xFFFFFFFFu;
                for (int v = 0; v < n; ++v) {
                    if (!vst[v].selected && vst[v].uconf == 0 && (age[v] < best_age || free_v < 0)) {
                        best_age = age[v];
                        free_v = v;
                    }
                }
                if (free_v >= 0) {
                    flip(free_v, step);
                    continue;
                }
            }

            if (dropped >= 0) {
                eff_cost[dropped] |= IN_BIT;
                if (sparse) dirty |= std::uint64_t{1} << (dropped >> 6);
            }
            const std::uint32_t* ec = eff_cost.data();
            std::uint32_t min_c = IN_BIT;
            int add_v = -1;
            if (sparse) {
                while (dirty) {
                    const int blk = __builtin_ctzll(dirty);
                    dirty &= dirty - 1;
                    const std::uint32_t* row = ec + (blk << 6);
                    std::uint32_t lm = row[0];
                    for (int i = 1; i < 64; ++i)
                        if (row[i] < lm) lm = row[i];
                    block_min[blk] = lm;
                }
                for (int blk = 0; blk < blocks; ++blk)
                    if (block_min[blk] < min_c) min_c = block_min[blk];
                if (min_c < IN_BIT) {
                    std::uint32_t best_age = 0xFFFFFFFFu;
                    for (int blk = 0; blk < blocks; ++blk) {
                        if (block_min[blk] != min_c) continue;
                        const int base = blk << 6;
                        const int lim = std::min(n, base + 64);
                        for (int v = base; v < lim; ++v) {
                            if (ec[v] == min_c) {
                                const std::uint32_t a = age[v];
                                if (a < best_age || add_v < 0) {
                                    best_age = a;
                                    add_v = v;
                                }
                            }
                        }
                    }
                }
                if (dropped >= 0) dirty |= std::uint64_t{1} << (dropped >> 6);
            } else {
#if defined(__AVX2__)
                int v = 0;
                __m256i m0 = _mm256_set1_epi32(static_cast<int>(IN_BIT));
                __m256i m1 = m0;
                for (; v + 15 < n; v += 16) {
                    m0 = _mm256_min_epu32(m0, _mm256_loadu_si256(reinterpret_cast<const __m256i*>(ec + v)));
                    m1 = _mm256_min_epu32(m1, _mm256_loadu_si256(reinterpret_cast<const __m256i*>(ec + v + 8)));
                }
                m0 = _mm256_min_epu32(m0, m1);
                __m128i lo = _mm_min_epu32(_mm256_castsi256_si128(m0), _mm256_extracti128_si256(m0, 1));
                lo = _mm_min_epu32(lo, _mm_srli_si128(lo, 8));
                lo = _mm_min_epu32(lo, _mm_srli_si128(lo, 4));
                min_c = static_cast<std::uint32_t>(_mm_cvtsi128_si32(lo));
                for (; v < n; ++v) if (ec[v] < min_c) min_c = ec[v];
                if (min_c < IN_BIT) {
                    std::uint32_t best_age = 0xFFFFFFFFu;
                    const __m256i vtarget = _mm256_set1_epi32(static_cast<int>(min_c));
                    int u = 0;
                    for (; u + 7 < n; u += 8) {
                        const __m256i eq = _mm256_cmpeq_epi32(
                            _mm256_loadu_si256(reinterpret_cast<const __m256i*>(ec + u)), vtarget);
                        int mask = _mm256_movemask_ps(_mm256_castsi256_ps(eq));
                        while (mask) {
                            const int idx = u + __builtin_ctz(mask);
                            mask &= mask - 1;
                            const std::uint32_t a = age[idx];
                            if (a < best_age || add_v < 0) { best_age = a; add_v = idx; }
                        }
                    }
                    for (; u < n; ++u) {
                        if (ec[u] == min_c) {
                            const std::uint32_t a = age[u];
                            if (a < best_age || add_v < 0) { best_age = a; add_v = u; }
                        }
                    }
                }
#else
                for (int v = 0; v < n; ++v) {
                    const std::uint32_t c = ec[v];
                    if (c < min_c) min_c = c;
                }
                if (min_c < IN_BIT) {
                    std::uint32_t best_age = 0xFFFFFFFFu;
                    for (int v = 0; v < n; ++v) {
                        if (ec[v] == min_c) {
                            const std::uint32_t a = age[v];
                            if (a < best_age || add_v < 0) {
                                best_age = a;
                                add_v = v;
                            }
                        }
                    }
                }
#endif
            }
            if (dropped >= 0) eff_cost[dropped] &= ~IN_BIT;
            if (add_v < 0) return;

            flip(add_v, step);
            if (expand || active.empty()) continue;

            const int cid = active[rng_.index(static_cast<int>(active.size()))];
            const int u = edge_u[cid], v = edge_v[cid];
            if (!vst[u].changed) dropped = v;
            else if (!vst[v].changed) dropped = u;
            else {
                const std::uint32_t cu = eff_cost[u] & COST_MASK;
                const std::uint32_t cv = eff_cost[v] & COST_MASK;
                if (cu != cv) dropped = cu > cv ? u : v;
                else dropped = age[u] < age[v] ? u : v;
            }
            flip(dropped, step);

            for (int id : active) {
                ++weight[id];
                ++eff_cost[edge_u[id]];
                ++eff_cost[edge_v[id]];
                if (sparse) dirty |= (std::uint64_t{1} << (edge_u[id] >> 6)) | (std::uint64_t{1} << (edge_v[id] >> 6));
            }

            delta_total_weight += static_cast<std::int64_t>(active.size());
            if (delta_total_weight >= m_comp) {
                ave_weight += delta_total_weight / m_comp;
                delta_total_weight %= m_comp;
                if (ave_weight >= threshold) {
                    std::int64_t new_total = 0;
                    for (int id = 0; id < m_comp; ++id) {
                        const std::int32_t nw = std::max(min_weight, (weight[id] * 3) / 10);
                        weight[id] = nw;
                        new_total += nw;
                    }
                    ave_weight = new_total / m_comp;
                    if (sparse) dirty = all_blocks;
                    for (int s = 0; s < n; ++s) eff_cost[s] = (vst[s].selected ? IN_BIT : 0u) | (vst[s].changed ? 0u : unch_mask);
                    const std::uint16_t* nv = nbr_v.data();
                    const int* ne = nbr_e.data();
                    const std::int32_t* wt = weight.data();
                    for (int s = 0; s < n; ++s) {
                        if (!vst[s].selected) continue;
                        for (int k = head[s], e = head[s + 1]; k < e; ++k)
                            eff_cost[nv[k]] += static_cast<std::uint32_t>(wt[ne[k]]);
                    }
                }
            }
        }
    }
};

int main(int argc, char** argv) {
    return solver_main(argc, argv, "CliqueFox (maximum clique heuristic)", "cliquefox", Mode::Auto,
                       [](Options opts, Clock::time_point deadline) {
        const Graph graph = read_graph(opts.path);
        const int n = graph.n;
        const bool automatic = opts.mode == Mode::Auto;
        const bool long_search = opts.long_search();
        GraphProfile stats(n, [&](int v) { return graph.degree[v]; });
        const double avg_deg_comp = n > 1 ? (n - 1) * (1.0 - stats.density) : 0.0;
        const bool repair_primary = n <= 4096 && (
            stats.density >= 0.85 ||
            (stats.density >= 0.70 && stats.degree_cv >= 0.15) ||
            (stats.density >= 0.80 && avg_deg_comp <= 400.0));
        bool hybrid_dense = !repair_primary && n <= 4096 && stats.density >= 0.80;
        const std::int64_t m_comp_total = static_cast<std::int64_t>(n) * (n - 1) / 2 - stats.edges;
        Groups groups;
        TripleSystem triples;
        std::vector<int> overlap;
        bool reduced = false;
        if (automatic) {
            opts.mode = (opts.threads > 1 || long_search) ? Mode::Adaptive : Mode::Cooperative;
            reduced = n <= 4096 && stats.density > 0.9 && triples.detect(graph);
            if (!reduced && stats.density >= 0.50 && n <= 4096) groups.detect(graph, deadline);
            if (!reduced && !groups.width && n >= 128 && n <= 2048 &&
                stats.density >= 0.4 && stats.density <= 0.8 && stats.degree_cv < 0.2) {
                const auto now = Clock::now();
                overlap = overlap_rank(graph, now + (deadline - now) / 8);
            }
            if (!reduced && !groups.width && !repair_primary && !hybrid_dense &&
                overlap.empty() && n <= 4096 && stats.density >= 0.40 &&
                stats.degree_cv < 0.20 && m_comp_total <= 300000) {
                hybrid_dense = true;
            }
            if (reduced) stats.report("triples");
            else if (groups.width) stats.report("grouped");
            else if (repair_primary) stats.report("dense-repair");
            else if (hybrid_dense) stats.report("hybrid-repair");
            else stats.report("bit-pls");
        }
        auto result = portfolio(opts, false, [&](unsigned index, Exchange* shared) {
            CliqueSearch search(graph, deadline, opts.seed + index, shared);
            if (reduced) {
                search.triples(triples);
            } else if (!groups.width || !search.grouped(groups)) {
                const bool fresh = opts.mode == Mode::Fresh ||
                    (automatic && !groups.width && index > 0 && index + 1 == opts.threads);
                // In a two-worker auto portfolio the second worker only runs swaps.
                const bool repair_worker = opts.threads == 1 || (automatic && opts.threads == 2)
                    || index == 1 || index % 4 == 2;
                search.solve(index, repair_primary || (hybrid_dense && repair_worker),
                             long_search, fresh, stats.density, overlap);
            }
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
