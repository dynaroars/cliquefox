#include <cassert>
#define SEEDNET
#define STALLED
#define main cliquefox_main
#include "../../cliquefox/cliquefox.cpp"
#undef main

int main() {
    seednet::Plateau p;
    p.progress(100);
    for (int step = 101; step < 612; ++step) assert(!p.consult(step, 0, 3));
    assert(!p.consult(612, 0, 1));  // Unique best vertex.
    assert(!p.consult(613, -1, 3));
    assert(!p.consult(614, 1, 3));
    for (int i = 0; i < 7; ++i) assert(!p.consult(615+i, 0, 3));
    assert(p.consult(622, 0, 3));
    assert(!p.consult(623, 0, 3));
    p.progress(624);
    assert(!p.consult(1135, 0, 3));
    for (int i = 0; i < 7; ++i) assert(!p.consult(1136+i, 0, 3));
    assert(p.consult(1143, 0, 3));
    assert(p.consultations == 2);

    float scores[64]{};
    scores[0] = 1;
    scores[1] = 3;
    scores[63] = 2;
    const auto candidates = (std::uint64_t{1} << 63) | 1;
    assert(seednet::choose(candidates, scores, 0) == 63);
    scores[63] = 1;
    assert(seednet::choose(candidates, scores, 0) == 0);
    assert(seednet::choose(candidates, scores, 63) == 63);
}
