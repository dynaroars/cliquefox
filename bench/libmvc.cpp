// Run LibMVC-NuMVC on the complement and retain only on-time improvements.
#include <fstream>
#include <string>
#include <LibMVC/numvc.hpp>

int main(int argc, char** argv) {
    if (argc != 4) return 2;
    using namespace std::chrono;
    const auto limit = seconds(std::stoi(argv[2]));
    const auto start = steady_clock::now();
    const auto end = start + limit;
    std::ifstream input(argv[1]);
    if (!input) return 2;
    libmvc::NuMVC solver(input, 0, limit, false, std::stoul(argv[3]));
    const auto ready = steady_clock::now();
    std::cerr << duration<double>(ready - start).count() << '\n';
    if (ready >= end) return 0;
    auto best = solver.get_independent_set();
    solver.cover_LS([&](const auto& state, bool improved) {
        if (steady_clock::now() >= end) return true;
        if (improved) best = state.get_independent_set();
        return false;
    });
    std::cerr << duration<double>(steady_clock::now() - ready).count() << '\n';
    for (int v : best) std::cout << v << ' ';
    std::cout << '\n';
}
