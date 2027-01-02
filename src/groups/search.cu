// One warp owns a trajectory. Lane i keeps the choices for groups i, i+32, ...
using Mask = unsigned long long;
constexpr unsigned FULL = 0xffffffffu;

__device__ unsigned next_random(unsigned &x) {
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    return x;
}

extern "C" __global__ void search(const Mask *table, unsigned *results,
                                  int n, int width, unsigned seed, int steps,
                                  const unsigned *parents, int keep) {
    const int lane = threadIdx.x % 32;
    const int warp = (blockIdx.x * blockDim.x + threadIdx.x) / 32;
    extern __shared__ Mask scratch[];
    Mask *blocked = scratch + (threadIdx.x / 32) * 128;

    unsigned rng = seed + (warp * 32u + lane) * 0x9e3779b9u;
    rng = (rng ^ (rng >> 16)) * 0x85ebca6bu;
    if (!rng) rng = 1;
    int value[4] = {-1, -1, -1, -1};
    int degree[4] = {};
    int best[4] = {};
    int conflicts = 0, low = 0x7fffffff, last = -1;
    const int offset = __shfl_sync(FULL, next_random(rng), 0) % n;
    for (int step = 0; step < n + steps; ++step) {
        int selected = -1, prior = -1, delta = 0, next = 0;
        Mask saved[4] = {};
        // Try the opposite endpoint only if the first repair adds conflicts.
        for (int attempt = 0; attempt < 2; ++attempt) {
            int g;
            if (step < n) {
                g = (offset + step) % n;
            } else {
                // Sample conflicted groups, excluding the most recent move.
                unsigned key = 0xffffffffu;
                #pragma unroll
                for (int i = 0; i < 4; ++i) {
                    int h = i * 32 + lane;
                    unsigned noise = next_random(rng) & 0xffff;
                    if (h < n && degree[i] && h != last && (!attempt || (saved[i] >> prior & 1)))
                        key = min(key, (noise << 7) | h);
                }
                key = __reduce_min_sync(FULL, key);
                if (key == 0xffffffffu) break;
                g = key & 127;
            }
            int old = -1, before = 0;
            Mask rows[4];
            int size = 0;
            #pragma unroll
            for (int i = 0; i < 4; ++i) {
                int h = i * 32 + lane;
                if (h == g) {
                    old = value[i];
                    before = degree[i];
                }
                // Each mask marks the choices in g forbidden by h's current value.
                rows[i] = h >= n || value[i] < 0 ? 0 : table[(g * n + h) * width + value[i]];
            }
            // Pack only the active constraints. All lanes agree on size.
            #pragma unroll
            for (int i = 0; i < 4; ++i) {
                unsigned live = __ballot_sync(FULL, rows[i] != 0);
                if (rows[i]) blocked[size + __popc(live & ((1u << lane) - 1))] = rows[i];
                size += __popc(live);
            }
            old = __shfl_sync(FULL, old, g % 32);
            before = __shfl_sync(FULL, before, g % 32);
            __syncwarp();

            // Half the warps start fresh. Others inherit a cyclic segment
            // from one parent or two, then rebuild the remaining groups.
            int inherited = -1;
            if ((warp & 1) && step < keep) {
                int parent = (warp >> 1) & 7;
                if ((warp & 16) && step >= keep * 3 / 4)
                    parent = (parent + 1 + ((warp >> 5) % 7)) & 7;
                inherited = parents[parent * n + g];
            }
            unsigned key = 0xffffffffu;
            for (int v = lane; v < width; v += 32) {
                int cost = 0;
                #pragma unroll 4
                for (int h = 0; h < size; ++h)
                    cost += (blocked[h] >> v) & 1;
                unsigned noise = next_random(rng) & 0xffff;
                if (v != old && (inherited < 0 || v == inherited))
                    key = min(key, (unsigned(cost) << 22) | (noise << 6) | v);
            }
            __syncwarp();
            key = __reduce_min_sync(FULL, key);
            int chosen = key & 63, after = key >> 22;
            if (!attempt || after - before < delta) {
                selected = g;
                prior = old;
                next = chosen;
                delta = after - before;
                #pragma unroll
                for (int i = 0; i < 4; ++i) saved[i] = rows[i];
            }
            if (step < n || delta <= 0) break;
        }
        int g = selected, chosen = next, old = prior;
        conflicts += delta;
        last = g;
        #pragma unroll
        for (int i = 0; i < 4; ++i) {
            int h = i * 32 + lane;
            if (h == g) {
                value[i] = chosen;
                degree[i] += delta;
            } else if (h < n) {
                Mask row = saved[i];
                degree[i] += int((row >> chosen) & 1);
                if (old >= 0) degree[i] -= int((row >> old) & 1);
            }
        }
        if (step >= n - 1 && conflicts < low) {
            low = conflicts;
            #pragma unroll
            for (int i = 0; i < 4; ++i) best[i] = value[i];
            if (!low) break;
        }
    }
    unsigned *out = results + warp * (n + 1);
    if (lane == 0) out[0] = low;
    #pragma unroll
    for (int i = 0; i < 4; ++i) {
        int h = i * 32 + lane;
        if (h < n) out[1 + h] = best[i];
    }
}

// Each bit represents one vertex. The twelve planes store the number of
// nonneighbors in the clique, including the vertex itself for a member.
// An outside vertex has at most 4095 nonneighbors and a member has one.
struct Candidates {
    Mask valid, members, best;
    Mask count[12];

    __device__ void update(Mask delta, bool add) {
        #pragma unroll
        for (int i = 0; i < 12; ++i) {
            Mask carry = add ? count[i] : ~count[i];
            count[i] ^= delta;
            delta &= carry;
        }
    }
    // Choose an extension, a one-for-one swap, or a random deletion.
    // A tie is broken by a random bit position and a random word priority.
    __device__ unsigned proposal(int word, int taboo, bool shake, unsigned &rng) {
        Mask many = 0;
        #pragma unroll
        for (int i = 1; i < 12; ++i) many |= count[i];
        Mask eligible = valid & ~members & ~many;
        if (taboo / 64 == word) eligible &= ~(1ull << (taboo % 64));
        Mask extend = eligible & ~count[0];
        unsigned type = extend ? 0 : (eligible && !shake ? 1 : 2);
        Mask choices = type == 0 ? extend : (type == 1 ? eligible : members);
        unsigned r = next_random(rng);
        if (!choices) return FULL;
        int offset = r & 63;
        Mask rotated = (choices >> offset) | (choices << ((64 - offset) & 63));
        int bit = (__ffsll(rotated) - 1 + offset) & 63;
        return (type << 30) | ((r >> 14) << 12) | (word * 64 + bit);
    }
};

extern "C" __global__ void dense(const Mask *edges, Mask *results, int n,
                                 unsigned seed, int steps) {
    int lane = threadIdx.x % 32;
    int warp = (blockIdx.x * blockDim.x + threadIdx.x) / 32;
    int words = (n + 63) / 64;
    unsigned rng = (seed + (warp * 32u + lane) * 0x9e3779b9u) | 1u;
    Candidates c[2] = {};
    #pragma unroll
    for (int i = 0; i < 2; ++i) {
        int remaining = n - (lane + 32 * i) * 64;
        c[i].valid = remaining <= 0 ? 0 : remaining >= 64 ? ~0ull : (1ull << remaining) - 1;
    }
    int size = 0, high = 0, taboo = n;
    for (int step = 0; step < steps; ++step) {
        unsigned key = FULL;
        #pragma unroll
        for (int i = 0; i < 2; ++i) {
            int w = lane + 32 * i;
            key = min(key, c[i].proposal(w, taboo, step % 64 == 63, rng));
        }
        key = __reduce_min_sync(FULL, key);
        if (key == FULL) break;
        int v = key & 4095, type = key >> 30;
        int drop = n;
        if (type == 2) drop = v;
        if (type == 1) {
            // Exactly one member blocks v. Locate it before adding v.
            #pragma unroll
            for (int i = 0; i < 2; ++i) {
                int w = lane + 32 * i;
                if (w < words) {
                    Mask missing = c[i].members & ~edges[v * words + w];
                    if (missing) drop = w * 64 + __ffsll(missing) - 1;
                }
            }
            drop = __reduce_min_sync(FULL, drop);
        }
        #pragma unroll
        for (int i = 0; i < 2; ++i) {
            int w = lane + 32 * i;
            if (w >= words) continue;
            if (drop < n) {
                if (w == drop / 64) c[i].members &= ~(1ull << (drop % 64));
                c[i].update(~edges[drop * words + w], false);
            }
            if (type != 2) {
                if (w == v / 64) c[i].members |= 1ull << (v % 64);
                c[i].update(~edges[v * words + w], true);
            }
        }
        taboo = drop;
        size += (type != 2) - (drop < n);
        if (size > high) {
            high = size;
            c[0].best = c[0].members;
            c[1].best = c[1].members;
            if (high == n) break;
        }
    }
    #pragma unroll
    for (int i = 0; i < 2; ++i) {
        int w = lane + 32 * i;
        if (w < words) results[warp * words + w] = c[i].best;
    }
}
