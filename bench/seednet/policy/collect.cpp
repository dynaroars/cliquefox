#define SEEDNET
#define STALLED
#define REPAIR_NET
#define COLLECT_REPAIRS
#define main solver_main
#include "../../../cliquefox/cliquefox.cpp"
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

int main(int argc, char** argv) {
    if (argc != 3) return 1;
    const unsigned first = std::stoul(argv[1]), count = std::stoul(argv[2]);
    for (unsigned i = first; i < first + count; ++i) {
        FastRng rng(5190017ULL + i);
        auto graph = generate(rng);
        Groups groups;
        groups.detect(graph, Clock::time_point::max());
        if (!groups.width) return 2;
        CliqueSearch search(graph, Clock::time_point::max(), rng.next(), nullptr);
        search.grouped(groups, 0);
        const auto answer = search.result();
        for (int u : answer.witness)
            for (int v : answer.witness)
                if (u != v && !graph.adjacent(u, v)) return 3;
    }
    return std::fflush(stdout) == 0 ? 0 : 4;
}
