#include <cassert>
#define POLICY 3
#define main solver_main
#include "../../cliquefox/cliquefox.cpp"
#undef main

int main() {
    Graph g;
    g.n = 10;
    g.degree.assign(10, 9);
    Perturb p(FastRng(42), g);
    p.observe(64, 4, 3);
    assert(!p.reverse(512, 4, true, false) && !p.due);
    assert(!p.reverse(575, 4, true, false) && !p.due);
    assert(!p.reverse(576, 4, true, false) && p.due == 592);
    assert(p.state == 14);
    p.observe(577, 3, 3);
    p.observe(591, 5, 3);
    assert(!p.table[14][0].trials);
    p.observe(592, 4, 3);
    assert(p.table[14][0].trials == 1 && p.table[14][0].wins == 1);
    assert(p.reverse(640, 4, true, false));
    p.observe(656, 4, 3);
    assert(p.table[14][1].trials == 1 && !p.table[14][1].wins);
    assert(!p.reverse(704, 4, true, false));
    p.observe(705, 0, 4);
    assert(!p.due && p.table[14][0].wins == 2);
    assert(!p.reverse(768, 4, true, false) && !p.due);
    assert(!p.reverse(1280, 5, false, true) && p.state == 9);
    g.degree.assign(10, 4);
    Perturb sparse(FastRng(42), g);
    assert(!sparse.reverse(512, 5, false, true) && sparse.state == 1);
}
