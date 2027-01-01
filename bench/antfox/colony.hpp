#pragma once
#include <cstdlib>

namespace antfox {
struct Colony;
struct Decision {
    unsigned worker, original, alternative, best;
    bool restart;
};

static_assert(sizeof(unsigned) == 4 && sizeof(bool) == 1);
extern "C" Colony* ant_new(unsigned n, unsigned workers, unsigned mode, bool share);
extern "C" unsigned ant_choose(const Colony*, const Decision*, const int*, std::size_t);
extern "C" void ant_free(Colony*, bool);

inline unsigned variant() {
    const char* value = std::getenv("ANTFOX");
    if (!value || value[0] < '1' || value[0] > '7' || value[1] != '\0')
        throw std::invalid_argument("set ANTFOX to a variant from 1 to 7");
    return value[0] - '0';
}

struct Delete {
    bool trace;
    void operator()(Colony* p) const { ant_free(p, trace); }
};
using Owner = std::unique_ptr<Colony, Delete>;
} // namespace antfox
