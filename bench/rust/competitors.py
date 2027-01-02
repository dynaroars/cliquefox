"""Prepare disposable competitor builds and graph formats for compete.py."""

import shutil
import subprocess
import sys
import tarfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from report import GRAPHS, ROOT, TARGET, digest, read_graph

WORK = ROOT / "target/contest"
INPUT = WORK / "inputs"
REVERSE = bytes(int(f"{i:08b}"[::-1], 2) for i in range(256))


def vertices(bits):
    while bits:
        low = bits & -bits
        yield low.bit_length() - 1
        bits ^= low


def prepare(name):
    adj = read_graph(name)
    n = len(adj) - 1
    m = sum(row.bit_count() for row in adj) // 2
    header = f"p edge {n} {m}\n".encode()
    with (INPUT / (name + ".b")).open("wb") as out:
        out.write(f"{len(header)}\n".encode() + header)
        for i in range(n):
            row = (adj[i + 1] >> 1) & ((1 << i) - 1)
            out.write(row.to_bytes(i // 8 + 1, "little").translate(REVERSE))
    with (INPUT / (name + ".w")).open("wb") as out, (GRAPHS / (name + ".dimacs")).open("rb") as src:
        out.write(next(src))
        for i in range(1, n + 1):
            out.write(f"v {i} 1\n".encode())
        shutil.copyfileobj(src, out)
    missing = n * (n - 1) // 2 - m
    with (INPUT / (name + ".mis")).open("w") as mis, (INPUT / (name + ".graph")).open("w") as metis:
        mis.write(f"p edge {n} {missing}\n")
        metis.write(f"{n} {missing}\n")
        for i in range(1, n + 1):
            row = ((1 << (n + 1)) - 2) ^ adj[i] ^ (1 << i)
            neighbors = list(vertices(row))
            metis.write(" ".join(map(str, neighbors)) + "\n")
            mis.writelines(f"e {i} {j}\n" for j in neighbors if i < j)


def inputs():
    INPUT.mkdir(parents=True, exist_ok=True)
    with ProcessPoolExecutor(8) as pool:
        list(pool.map(prepare, TARGET))


def after(path, marker, statement, count=1):
    text = path.read_text()
    if text.count(marker) != count:
        raise ValueError(f"Check {marker} in {path}")
    path.write_text(text.replace(marker, marker + "\n" + statement))


def build(sources):
    """Use fresh, disposable checkouts. Only change how incumbents are reported."""
    WORK.mkdir(parents=True, exist_ok=True)

    def run(*args):
        subprocess.run(args, check=True)

    def compile_cpp(name, src, include):
        run("g++", "-O3", "-march=native", "-std=c++17", "-I", include, src, "-o", WORK / name)

    amc = WORK / "maxclique.cc"
    shutil.copyfile(ROOT / "legacy/amc/maxclique.cc", amc)
    for marker in (
        "sol.push_back(theGreedyClique);",
        "parallelLocalOpt(sol,mVertices,iStage,iCycle,nVertices,nEdges);",
    ):
        after(amc, marker, "printBestSol(sol,nVertices,nEdges); fflush(stdout);")
    compile_cpp("amc", amc, ROOT / "legacy/amc")

    archive = sources / "fast.tar.gz"
    if digest(archive) != "20b8b03b47da48ae6a470ecb47df7b23229ff64f3056b428199f7e2eb55a3db5":
        raise ValueError(archive)
    with tarfile.open(archive) as tar:
        for file in ("basic.h", "upper_bound.h", "fastwclq.cpp"):
            (WORK / file).write_bytes(tar.extractfile("fastwclq/" + file).read())
    for marker in ("best_solution.swap(solution);", "best_solution_try = tries;"):
        after(
            WORK / "fastwclq.cpp",
            marker,
            'cout << "found"; for (int v : best_solution) cout << " " << v; cout << endl;',
        )
    compile_cpp("fast", WORK / "fastwclq.cpp", WORK)

    mvc = WORK / "numvc.cpp"
    shutil.copyfile(ROOT / "bench/libmvc.cpp", mvc)
    report = 'std::cout << "found"; for (int v : best) std::cout << " " << v; std::cout << std::endl;'
    after(mvc, "auto best = solver.get_independent_set();", report)
    after(mvc, "if (improved) best = state.get_independent_set();", "if (improved) {" + report + "}")
    compile_cpp("numvc", mvc, sources / "LibMVC")

    chils = sources / "CHILS"
    # Only emit full-graph IDs. Local searches on the difference core use their own IDs.
    main = chils / "src/main.c"
    after(main, "graph *g = graph_parse(f);", "extern graph *original; original = g;")
    local = chils / "src/local_search.c"
    after(
        local,
        '#include "local_search.h"',
        r"""
#include <stdio.h>
graph *original;
void checkpoint(graph *g, local_search *ls) {
    static long long best = 0;
    if (g != original || ls->cost <= best) return;
    best = ls->cost;
    printf("found");
    for (int i = 0; i < g->n; ++i)
        if (ls->independent_set[i]) printf(" %d", i + 1);
    puts("");
    fflush(stdout);
}""",
    )
    after(local, "ls->time = omp_get_wtime() - ls->time_ref;", "checkpoint(g, ls);", 2)
    after(
        chils / "src/chils_internal.c",
        "chils_update_best(c);",
        "extern void checkpoint(graph *, local_search *); checkpoint(g, c->LS[chils_find_overall_best(c)]);",
        3,
    )
    run("make", "-C", chils, "-j4", "CHILS")
    shutil.copy2(chils / "CHILS", WORK / "chils")

    stable = sources / "stablesolver"
    after(
        stable / "src/clique/main.cpp",
        "output.solution.write(certificate_path);",
        'std::cout << "found"; for (auto v : output.solution.vertices()) std::cout << " " << v+1; std::cout << std::endl;',
        2,
    )
    cmake = sources / "cmake"
    run(
        "cmake",
        "-S",
        stable,
        "-B",
        cmake,
        "-DCMAKE_BUILD_TYPE=Release",
        "-DCMAKE_CXX_FLAGS=-march=native",
        "-DSTABLESOLVER_BUILD_TEST=OFF",
        "-DSTABLESOLVER_USE_CBC=OFF",
        "-DSTABLESOLVER_USE_HIGHS=OFF",
    )
    run("cmake", "--build", cmake, "--target", "StableSolver_clique_main", "-j6")
    shutil.copy2(cmake / "src/clique/stablesolver_clique", WORK / "stable")


if __name__ == "__main__":
    if sys.argv[1:] == ["inputs"]:
        inputs()
    elif len(sys.argv) == 3 and sys.argv[1] == "build":
        build(Path(sys.argv[2]).resolve())
    else:
        sys.exit("usage: competitors.py inputs | build DISPOSABLE_SOURCE_DIR")
