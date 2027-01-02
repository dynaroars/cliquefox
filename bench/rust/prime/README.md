# Matched one-second comparison on Prime

Rust reached the target in 2,089 of 2,420 runs and C++ in 2,086.
The cliques had equal size at the cutoff in 2,373 pairs.
Rust found a larger clique in 24 pairs and C++ in 23.
Across all pairs, the sum of cutoff sizes favored C++ by 20 vertices.

## Coverage and optimality

Each worker count links to the results by graph.
“Once” counts graphs with a hit on at least one seed and “majority” requires at least three of five.
The last column counts Rust runs with a verified optimum in the final answer, regardless of the time of the last improvement.

| Workers | C++ once | Rust once | C++ majority | Rust majority | C++ hits | Rust hits | Rust optima |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [1](w1/summary.csv) | 108 | 107 | 99 | 99 | 500 | 497 | 135 |
| [4](w4/summary.csv) | 108 | 108 | 104 | 105 | 517 | 521 | 154 |
| [8](w8/summary.csv) | 112 | 111 | 106 | 106 | 533 | 534 | 163 |
| [16](w16/summary.csv) | 112 | 113 | 106 | 106 | 536 | 537 | 167 |

At 16 workers both solvers missed `C2000.9`, `frb100-40`, `frb50-23-3`, `frb53-24-1`, `frb56-25-1`, `frb56-25-2`, `frb59-26-2` and `keller6` on all five seeds.
C++ also missed `frb53-24-2`.
We verified 97,319 improving cliques and 4,840 final answers.
Rust proved optimality in 619 runs on 39 distinct graphs, using 559 independent-set partitions and 60 complement matchings.

## Time to target

| Workers | C++ mean (ms) | Rust mean (ms) | Both hit | Rust faster among shared hits | Median Rust/C++ |
| ---: | ---: | ---: | ---: | ---: | ---: |
| [1](w1/timed.jsonl.gz) | 245.494 | 237.134 | 495 | 400 | 0.786 |
| [4](w4/timed.jsonl.gz) | 210.173 | 200.653 | 515 | 421 | 0.733 |
| [8](w8/timed.jsonl.gz) | 187.862 | 179.228 | 531 | 401 | 0.763 |
| [16](w16/timed.jsonl.gz) | 189.102 | 179.742 | 534 | 378 | 0.795 |
| All | 208.158 | 199.189 | 2,075 | 1,600 | 0.765 |

The links in this table give the complete traces.
Among the 2,075 pairs where both solvers succeeded, the median paired reduction in time to target was 23.5%.

## Scope and protocol

We compared the [updated Rust solver](../../../src/) with the [C++ reference](../../../legacy/cliquefox/) at `e233438` on Prime, an Intel Core i7-13700.
Other jobs shared the machine throughout the study.
The [original comparison](../validation/) used a different processor and an earlier Rust solver.
Differences between the two studies cannot isolate the effect of the code changes.

We used Rust 1.100.1 with the release profile and `-C target-cpu=native` and GCC 16.2.1 with `-O3 -march=native -std=c++23 -pthread`.
Both solvers ran in automatic mode with tracing enabled.
For each worker count we paired the solvers on 121 graphs and five base seeds (910001, 910033, 910065, 910097 and 910129).
The [runner](../run.py) ran the solvers in each pair sequentially on the same cores in randomized order.
Concurrent pairs used disjoint cores.

The budget includes input time.
We score the first trace event that reaches the [target](../../../docs/results.csv) within one second.
Each miss contributes 1,000 ms to the mean.
The median time ratio uses the Rust time divided by the C++ time for each pair where both hit.
The [verifier](../report.py) checks the graph hashes, schedules, binary identities, improving cliques and final answers, including those after the cutoff.
It checks each optimality claim against an [upper bound](../proof.py) derived from the graph independently of the target.

## Larger inputs

All 121 graphs in the paired comparison have at most 4,000 vertices.
We tested the storage change separately on two graphs with 4,097 vertices.
One graph is complete and the other lacks the 2,048 disjoint edges (1, 2), (3, 4), …, (4095, 4096).
In [five runs per graph](boundary.csv) at 0.5 seconds, Rust `d2a48cf` returned a singleton every time.
The updated solver proved the optimum every time, finding 4,097 and 2,049 vertices respectively.
Median peak resident memory fell from about 131 MiB to 4.6 MiB on both graphs.
The revisions ran in separate batches on a shared host.
Two updated runs on the second graph took 0.53 and 0.54 seconds.
The time limit is approximate.

We also checked four larger NPBench coloring graphs with one and four workers, seeds 1, 33 and 65, and a one-second budget.
We normalized `p edges` to `p edge` where necessary.
All 24 runs returned feasible cliques with heuristic status.
On `4-FullIns_5` and `qg.order100` the solver used sparse search and returned sizes 6 and 100.
On `wap03a` and `wap04a` it switched to bitsets after peeling and returned size 40 on both.
The initial clique already attained those sizes in each run, so these cases provide no evidence about the benefit of cooperation.
The [tests](../../../tests/test_cliquefox.py) also cover sparse improvements and the [worker test](../../../src/parallel.rs) forces an import after peeling.

## Reproduction

Use the normalized DIMACS files in `../npbench/build/graphs` or point `GRAPHS` at their absolute directory.
Verify the archived data from the repository root.

```sh
for w in 1 4 8 16; do
    BENCH_DIR="bench/rust/prime/w$w" python3 bench/rust/match.py "$w"
done
```

The SHA-256 digests identify the binaries in every trace.

| Solver | SHA-256 |
| --- | --- |
| Rust | `e55f20e2e2e98387a25e5af7d27378506214562d9fec36450480dfeef489a608` |
| C++ | `40e83e73eaec13449267a2b16b81d0c39ed3c904795d2b661ff7c6986fd24429` |

The following command gives `b275f876aee146885df5c353b801915d2e456ef548717bfe80f95ad4f33ae470` for the Rust source and build files.

```sh
sha256sum Cargo.toml Cargo.lock Makefile $(find src -name '*.rs' | LC_ALL=C sort) | sha256sum
```

To collect new runs on Linux, check that the CPU assignments in [run.py](../run.py) match the host topology.

```sh
make all reference
out=$(mktemp -d)
for w in 16 8 4 1; do
    BENCH_DIR="$out/w$w" python3 bench/rust/match.py "$w" --run
done
```
