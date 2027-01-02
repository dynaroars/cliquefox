# Matched one-second replication on Taco

We repeated the [original comparison](../validation/) on the same Intel Core i9-12900KF using Rust `3b1504d` and C++ `e233438`.
The C++ binary matches the original archive byte for byte.
The Rust revision includes the storage and sparse-search fixes evaluated on [Prime](../prime/).
The [optional exact search](../diagnostics/) was added later.

## Target coverage

Rust reached the target in 2,185 of 2,420 trials and C++ in 2,187.
The solvers returned equal clique sizes at the cutoff in 2,390 pairs.
Rust found larger cliques in 12 pairs and C++ in 18.
The worker counts link to the per-graph summaries.
“Once” requires one hit in five seeds and “majority” requires at least three.

| Workers | C++ once | Rust once | C++ majority | Rust majority | C++ hits | Rust hits | Rust optima |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [1](w1/summary.csv) | 109 | 110 | 104 | 105 | 522 | 525 | 154 |
| [4](w4/summary.csv) | 113 | 112 | 108 | 108 | 543 | 540 | 169 |
| [8](w8/summary.csv) | 116 | 117 | 111 | 111 | 553 | 555 | 181 |
| [16](w16/summary.csv) | 117 | 117 | 114 | 112 | 569 | 565 | 191 |

At 16 workers both solvers missed the same four targets on all five seeds, `C2000.9`, `frb100-40`, `frb59-26-2` and `keller6`.
The [20-second follow-up](../diagnostics/) reached 59 on `keller6` in five of five trials on Prime.
We verified 103,051 improving cliques and all 4,840 final answers on Taco.
Rust proved optimality in 695 runs across 42 graphs.
We count proofs on final answers regardless of the cutoff.

## Time to target

| Workers | C++ mean (ms) | Rust mean (ms) | Both hit | Rust faster among shared hits | Median Rust/C++ |
| ---: | ---: | ---: | ---: | ---: | ---: |
| [1](w1/timed.jsonl.gz) | 186.595 | 181.746 | 521 | 465 | 0.865 |
| [4](w4/timed.jsonl.gz) | 145.331 | 143.882 | 540 | 495 | 0.855 |
| [8](w8/timed.jsonl.gz) | 121.377 | 118.628 | 553 | 480 | 0.874 |
| [16](w16/timed.jsonl.gz) | 105.380 | 103.776 | 565 | 488 | 0.877 |
| All | 139.671 | 137.008 | 2,179 | 1,928 | 0.868 |

The table links to the full trial records.
Among the 2,179 pairs where both reached the target, the median paired reduction in Rust time was 13.2%.
These times describe the first target hit, even when the solver continued searching.

## What the comparison measures

We ran 605 pairs at each worker count using the 121 [NPBench targets](../../../docs/results.csv) and base seeds 910001, 910033, 910065, 910097 and 910129.
The [runner](../run.py) randomized solver order within each pair.
It pinned the two solvers to the same cores and ran them sequentially.
Concurrent pairs used disjoint physical cores.
The one-second limit includes reading the graph.
Neither solver received a reference target.

A hit is the first trace event that reaches the target within one second.
Each miss contributes 1,000 ms to the mean time to target.
The median ratio divides the Rust time by the C++ time in each pair where both hit.
We verify all final answers and all improving cliques, even after the cutoff.
The [proof checker](../proof.py) separately verifies Rust optimality claims.
A solver can reach a reference target without proving it optimal.
All 121 graphs fit the bitset path, so these results do not measure sparse search.

The host was quiet before the run, with a one-minute load average of 0.23 at the initial check.
We pinned the workers without reserving the host exclusively.
The [load log](load.csv) records the one-minute system load and estimates CPU use by other processes every ten seconds.
We summed changes in user and system CPU ticks for processes present at both ends of an interval, excluding `cliquefox` and `cliquefox-cpp`.
This estimate misses short-lived processes.
Over 167 intervals the median was 0.051 of one CPU core and the maximum was 0.104.

## Reproduction

We used Rust 1.101.0 with the release profile and `-C target-cpu=native` and GCC 14.2.0 with `-O3 -march=native -std=c++23 -pthread`.

| Solver | SHA-256 |
| --- | --- |
| Rust | `f24fdb2df8c737615010e7b636ccd45630ac54c614dec7f34f6f8382d7e3b55c` |
| C++ | `66ae75ead01572efe9994854715c9aade07308b165dc7b0f79a9bdf2edd9cba7` |

Use the normalized DIMACS graphs in `../npbench/build/graphs` or set `GRAPHS` to their absolute directory.
Run these commands from the repository root to verify the archived measurements.

```sh
for w in 1 4 8 16; do
    BENCH_DIR="bench/rust/taco/w$w" python3 bench/rust/match.py "$w"
done
```

To collect a new comparison, use a separate checkout of `3b1504d` on a Linux host with the same CPU topology.

```sh
make all reference
out=$(mktemp -d)
for w in 16 8 4 1; do
    BENCH_DIR="$out/w$w" python3 bench/rust/match.py "$w" --run
done
```
