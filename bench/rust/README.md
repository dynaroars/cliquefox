# CliqueFox in Rust

This directory contains benchmarks for the [Rust solver](../../src/).
The [one-second comparison](external/) runs Rust and six competing configurations on the same cores and verifies their cliques.
The [ten-second comparison](external/10s/) repeats the same 4,235 trials with a longer deadline.
The [full GPU comparison](portfolio/) tests 16 CPU workers, CUDA and hybrid search on all 121 graphs, plus cooperative CUDA on BHOSLIB.
The [CUDA pilot](cuda/) compares the optional GPU search with one CPU worker on 12 hard grouped graphs.
The [follow-up](acceleration/) compares the pilot, optimized CUDA, 16 CPU workers and hybrid search on fresh seeds.
The [ten-second CUDA runs](acceleration-10s/) cover all 41 BHOSLIB graphs.
The [C++ reference](../../legacy/cliquefox/) is frozen at `e233438`.
The [original validation report](validation/) compares Rust `0d34968` with the reference at 1, 4, 8 and 16 workers.
The [replication](prime/) uses the updated solver on a shared Intel Core i7-13700.
The [Taco replication](taco/) repeats the matched comparison on the original host.
The [four-worker trials](diagnostics/) examine the remaining misses, sparse cooperation and optional exact search.
CliqueFox reads DIMACS graphs using only the Rust standard library.
The solver prints a clique with one-based vertex numbers as JSON.
A clique gives a lower bound on the maximum size.

[One-second coverage on Taco](coverage/) compares one worker with 16 workers and reports the effect of the grouped search optimization.

## Run it

From the repository root, build for the local CPU and run with a one-second budget, seed 42 and four workers.

```sh
export RUSTFLAGS="-C target-cpu=native"
cargo build --release
target/release/cliquefox graph.dimacs 1 42 --threads 4 --trace
```

Omit `RUSTFLAGS` for a portable build.
On x86-64 the native build uses AVX2 and BMI2 when available.
The budget includes reading the graph and choosing a search method.
Use `--trace` to record each larger clique and its elapsed time on standard error.
Use `--diagnostics` for worker histories and samples.

The default mode chooses among bitset local search, weighted repair on the complement, grouped search and search on triples.
Large sparse inputs use CSR storage and core peeling.
See the [storage rule and fallbacks](../../README.md#large-graphs).
Workers use consecutive seeds starting at the specified seed.
The other modes are `independent`, `cooperative`, `adaptive` and `fresh`.

## Test the solver

```sh
make test
RUSTFLAGS="" make test
python3 bench/rust/small.py
python3 bench/rust/stress.py target/release/cliquefox
python3 bench/rust/stress.py target/release/cliquefox --exact
```

Each build runs the Rust unit tests and the [CLI tests](../../tests/test_cliquefox.py).
The frozen C++ reference shares 19 CLI tests.
The [proof checker](proof.py) checks upper bounds without using reference targets.
For example, it checks the independent groups on FRB graphs and reconstructs disjoint pairs of nonadjacent vertices on Hamming graphs.
If it cannot reconstruct a bound, it rejects the claim.
For `proven=branch-bound` it separately searches for a clique one vertex larger using Python integer masks.
It stops with a verification error after one million search nodes.
[Enumeration](small.py) checks every labeled graph on five vertices and all 512 ways to remove edges between two disjoint triples in a complete graph on 12 vertices.
The six remaining vertices are universal, so we can check the optimum by enumerating subsets of the first six vertices.
This second family exercises matching on the complement.

The replay and timing scripts expect the graphs in a sibling checkout of `npbench` under `build/graphs`.
Set `GRAPHS` to use another directory.

[Replay](replay.py) is an experiment on the original port.
To reproduce it, run `python3 bench/rust/replay.py` in a separate checkout at `0740ada`.
The current Rust solver uses a different initialization and repair schedule.
The script instruments temporary copies of both solvers and runs one worker on all 121 graphs with seeds 720001 and 720002.
It limits each search to 64 swap iterations, 4,096 repair steps, 8,192 grouped steps or 2,048 triple steps.
Early exits and a 15-second time limit still apply.
The [242 comparisons](replay.csv) check the selected method, a 64-bit fingerprint of the ordered vertex changes, the final generator state, every improving clique and the final result.
The order of equal scores matters because it changes which vertex a random choice selects.
The port follows the tie order observed with GCC on this suite.
Parallel workers and time limits can change the search path.

## Original port results on Taco

These measurements cover the original port through `13021b5`.

We count a hit when a trace first reaches the target in [results.csv](../../docs/results.csv) within the time limit.
The 121 targets include 73 proven optima, 40 author-reported optima and eight lower bounds.
We report mean time to target, charging each miss the full budget.
The median ratio uses only pairs in which both solvers reached the target and divides Rust time by C++ time for each pair.

We ran five seeds on all graphs at one second with one worker.
For the other two settings, we used the same 16 graphs, with four seeds at one second and one seed at ten seconds.
All times include trace output up to the first hit.
Each pair uses the same graph, seed, worker count and budget.

We verified 29,045 improving cliques in the final [1,370 trials](timed.jsonl.gz).
The [summary](summary.csv) gives the counts and times for each graph.

| Workers | Seconds | Pairs | C++ hits | Rust hits | C++ mean (ms) | Rust mean (ms) | Median Rust/C++ |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | 605 | 525 | 525 | 184.7 | 187.3 | 0.860 |
| 4 | 1 | 64 | 33 | 33 | 569.2 | 572.5 | 0.876 |
| 1 | 10 | 16 | 9 | 9 | 5,496.9 | 5,483.9 | 0.956 |

With one worker and one second, both solvers reached the same 525 targets across 605 pairs.
They hit a target at least once on 109 of 121 graphs and on at least three seeds on 107 graphs.
Rust reached the target first in 411 of the 525 pairs, with a median time ratio of 0.860.
The two solvers returned equal clique sizes at the cutoff in 600 pairs.
C++ found larger cliques in the remaining five.

Grouped search accounts for most of the difference in mean time.
Across the 210 pairs that used it, C++ averaged 426.8 ms and Rust averaged 436.5 ms.
On the 195 pairs that used bitset local search, C++ averaged 26.7 ms and Rust averaged 25.3 ms.

The one-second, single-worker median ratio went from 1.221 in the [initial port](initial/summary.csv) to 1.094 with [buffered input and trace output](buffered/summary.csv) and 0.856 after [faster edge parsing](decimal/summary.csv).
The final build also vectorizes the minimum-cost scan in weighted repair.
Each round used the same seeds and reran the C++ baseline, so these comparisons measure tuning on this suite.

## Reproduce the timing comparison

Taco has an Intel Core i9-12900KF with eight performance cores and eight efficiency cores.
We used GCC 14.2.0 with `-O3 -march=native -std=c++23` and Rust 1.101.0 with the release profile and `-C target-cpu=native`.
The [runner](run.py) pins each pair to the same cores, varies the order of the two solvers and runs other pairs on disjoint cores.
The CPU numbers in the script are specific to Taco.

To check archived results, run the following commands.
The verifier checks the graph hashes, the trial schedule, every pair of vertices in every logged clique, the final answers and the summaries.

```sh
python3 bench/rust/report.py
for run in initial buffered decimal; do
    BENCH_DIR=bench/rust/$run python3 bench/rust/report.py
done
```

To repeat the measurements on Taco, choose an empty directory for the new results.

```sh
make reference
RUSTFLAGS="-C target-cpu=native" cargo build --release
export BENCH_DIR="$(mktemp -d)"
python3 bench/rust/run.py
python3 bench/rust/report.py
```
