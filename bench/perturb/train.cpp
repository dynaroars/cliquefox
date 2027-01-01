#define POLICY 5
#define main solver_main
#include "../../cliquefox/cliquefox.cpp"
#undef main

// A random subset of group pairs has incompatible assignments.
// One random assignment per group forms a planted clique.
Graph generate(FastRng& rng) {
    const int count = 44 + rng.index(25), d = 20 + rng.index(10);
    const int link = 26 + rng.index(19), forbid = 21 + rng.index(16);
    Graph g;
    g.n = count * d;
    g.words = (g.n + 63) / 64;
    if (g.n % 64) g.last_mask >>= 64 - g.n % 64;
    g.edges.resize(g.n * g.words);
    g.degree.resize(g.n);
    std::vector<int> planted(count);
    for (int& v : planted) v = rng.index(d);
    for (int i = 0; i < count; ++i) {
        for (int j = 0; j < i; ++j) {
            const bool constrained = rng.index(100) < link;
            for (int a = 0; a < d; ++a)
                for (int b = 0; b < d; ++b)
                    if (!constrained || rng.index(100) >= forbid ||
                        (a == planted[i] && b == planted[j]))
                        g.add_edge(i*d + a, j*d + b);
        }
    }
    return g;
}

int main() {
    FastRng rng(734921);
    for (int i = 0; i < 2048; ++i) {
        auto g = generate(rng);
        Groups groups;
        groups.detect(g, Clock::time_point::max());
        if (!groups.width) return 1;
        CliqueSearch search(g, Clock::time_point::max(), rng.next(), nullptr);
        search.grouped(groups);
        const auto answer = search.result();
        for (int u : answer.witness)
            for (int v : answer.witness)
                if (u != v && !g.adjacent(u, v)) return 2;
    }
    std::cout << "state,standard_trials,standard_wins,reverse_trials,reverse_wins,action\n";
    for (int i = 0; i < 16; ++i) {
        auto& a = Perturb::samples[i][0];
        auto& b = Perturb::samples[i][1];
        if (!a.trials || !b.trials) return 3;
        std::cout << i << ',' << a.trials << ',' << a.wins << ',' << b.trials << ','
                  << b.wins << ',' << (std::min(a.trials, b.trials) >= 100 && double(b.wins)*a.trials > double(a.wins)*b.trials) << '\n';
    }
}
