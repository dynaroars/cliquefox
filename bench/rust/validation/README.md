# Rust and C++ on 121 maximum clique benchmarks

We selected Rust as the default solver because it reached targets sooner with similar clique sizes and passed the stability tests.
C++ remains available as a frozen reference with `make reference`.

## Target coverage

Each row gives the number of graphs where each solver reached the target at least once or on at least three of five seeds.
The last two columns count individual successes out of 605 runs per solver.
The worker counts link to results for each graph.

| Workers | C++ once | Rust once | C++ majority | Rust majority | C++ hits | Rust hits |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [1](w1/summary.csv) | 109 | 110 | 104 | 104 | 521 | 523 |
| [4](w4/summary.csv) | 112 | 112 | 108 | 108 | 542 | 541 |
| [8](w8/summary.csv) | 117 | 117 | 111 | 111 | 554 | 556 |
| [16](w16/summary.csv) | 118 | 118 | 113 | 112 | 567 | 568 |

At 16 workers both solvers missed the same three targets, `C2000.9`, `frb100-40` and `frb59-26-2`.
On `frb56-25-1`, C++ reached the target on three seeds and Rust on two.
That accounts for the difference in majority counts.
Rust had 2,188 hits and C++ had 2,184 across 2,420 pairs.
The solvers returned equal clique sizes at the cutoff in 2,401 pairs.
Rust found larger cliques in ten pairs and C++ in nine.
The small differences in coverage depend on the seeds and budget.

## Time to target

| Workers | C++ mean (ms) | Rust mean (ms) | Both hit | Rust faster among shared hits | Median Rust/C++ |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 186.893 | 183.372 | 521 | 480 | 0.833 |
| 4 | 146.805 | 144.722 | 541 | 517 | 0.806 |
| 8 | 121.816 | 118.191 | 554 | 508 | 0.831 |
| 16 | 106.272 | 101.456 | 565 | 507 | 0.824 |

Rust reached the target sooner in 2,012 of the 2,181 pairs where both succeeded.
The median paired reduction was 17.7%.
Charging each miss the full second, mean time to target fell from 140.45 ms to 136.94 ms, a 2.5% reduction.
We checked 103,634 improving cliques and all 4,840 final answers.

## What the measurements cover

We compared the [C++ reference](../../../legacy/cliquefox/) at `e233438` with [Rust](../../../src/) at `0d34968` on Taco, an Intel Core i9-12900KF with eight performance cores and eight efficiency cores.
We used GCC 14.2.0 with `-O3 -march=native -std=c++23 -pthread` and Rust 1.101.0 with the release profile and `-C target-cpu=native`.
Both solvers used automatic mode and logged each improvement.

Each worker count has 605 pairs from 121 graphs and five base seeds, 910001, 910033, 910065, 910097 and 910129.
Worker `i` starts with seed `base + i`, counting from zero.
The [runner](../run.py) varied the order of the two solvers within each pair and ran them sequentially on the same cores.
Concurrent pairs used disjoint cores.
The [targets](../../../docs/results.csv) include 73 proven optima, 40 author-reported optima and eight lower bounds.
Reaching a target does not in general prove optimality.

The one-second budget includes reading the graph.
We count the first trace event that reaches the target within that second.
We charge each miss one second when computing mean time to target.
The median ratio divides Rust time by C++ time in each pair where both hit.
These times measure when a solver found the clique.
A solver can continue searching after reaching a target.
Neither solver receives the target.
The [verifier](../report.py) checks the graph hashes, schedules, binary identities, every improving clique and each final answer, including improvements after the cutoff.

## Stability

Both implementations passed the same 19 CLI tests and [stress tests](../stress.py) on 1,000 random graphs and 1,000 malformed inputs.
We used all five search modes and ran 200 valid cases per worker count at 1, 2, 4, 8 and 16 workers.
We checked each final answer, worker solution, improvement and sampled swap clique against the input.
Malformed inputs produced an error on standard error, exit code 2 and no answer.
On an empty graph both solvers returned the empty clique.
C++ logged an empty witness and Rust logged no improvement.

We ran the Rust tests on an Intel Core i7-13700 with Rust 1.100.1.
We tested three builds, one for the local CPU, one portable and one for the local CPU with assertions and overflow checks enabled.
Each passed the stress tests and eight unit tests.
We also checked the native solver against [1,536 optima](../small.py) by enumeration.
The longer runs for [Rust](endurance-rust.jsonl.gz) and [C++](endurance-cpp.jsonl.gz) covered all five search plans on six graphs with budgets from 60 to 300 seconds.
The [endurance checker](../endurance.py) verified the final cliques, all trace events, worker solutions and feasible swap samples.
We used a shared host for these runs, so we draw no timing conclusions from them.
Neither solver failed these tests.
They returned the same clique size on five of six graphs.
On `C2000.9`, C++ found a clique of size 79 and Rust found 78 in 120 seconds.

Valgrind 3.28.1 could not decode a GFNI instruction in the native build.
We repeated the memory checks with `-C target-cpu=x86-64-v3`, which retains AVX2 and BMI2.
Memcheck reported no memory errors or definite or indirect leaks in five four-worker runs.
It flagged a possible 64-byte leak in Rust thread initialization.
A small program that only spawned and joined three threads under `std::thread::scope` reproduced the same report.

## Reproduction

From the repository root, use the normalized DIMACS files in the sibling directory `../npbench/build/graphs` or set `GRAPHS` to their absolute directory.
Run the following commands to verify the archived results.

```sh
for w in 1 4 8 16; do
    BENCH_DIR="bench/rust/validation/w$w" python3 bench/rust/match.py "$w"
done
python3 bench/rust/endurance.py bench/rust/validation/endurance-rust.jsonl.gz
python3 bench/rust/endurance.py bench/rust/validation/endurance-cpp.jsonl.gz
```

To repeat the tests on Linux, start at the repository root.

```sh
make test-reference
python3 bench/rust/stress.py legacy/cliquefox/cliquefox-cpp
for flags in "" "-C target-cpu=native -C debug-assertions=yes -C overflow-checks=yes" "-C target-cpu=native"; do
    RUSTFLAGS="$flags" make test
    python3 bench/rust/stress.py target/release/cliquefox
done
python3 bench/rust/small.py
out=$(mktemp -d)
python3 bench/rust/endurance.py "$out/endurance-rust.jsonl.gz" target/release/cliquefox
python3 bench/rust/endurance.py "$out/endurance-cpp.jsonl.gz" legacy/cliquefox/cliquefox-cpp
```

The CPU assignments in [run.py](../run.py) assume Taco's topology.
On Taco, continue in the same shell to collect a new comparison in the temporary directory.

```sh
for w in 1 4 8 16; do
    BENCH_DIR="$out/w$w" python3 bench/rust/match.py "$w" --run
done
```
