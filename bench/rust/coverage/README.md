# One-second coverage on Taco

We count a graph once if CliqueFox reaches its target in at least one of five one-second runs.
We also report how many graphs reach the target in at least three runs and how many of the 605 runs reach the target.
The [targets](../../../docs/results.csv) include 73 proven optima, 40 author-reported optima and eight lower bounds.
CliqueFox reads only the graph, seed, budget and search options.
The verifier reads the targets after the run.

## Results

With 16 workers both builds reached 117 targets, including all 109 graphs from the original serial benchmark.
With one worker the updated build reached 109 on the original seeds and 108 on fresh seeds.
Parallelism accounted for the increase in coverage.

| Rust build | Seeds | Workers | At least once | At least three times | Hits out of 605 | Mean ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| [Original](../summary.csv) | Original | 1 | 109 | 107 | 525 | 187.3 |
| [Updated](original/scores.csv) | Original | 1 | 109 | 107 | 527 | 182.8 |
| [Original](reference/scores.csv) | Fresh | 1 | 108 | 105 | 521 | 189.8 |
| [Updated](single/scores.csv) | Fresh | 1 | 108 | 106 | 523 | 185.6 |
| [Original](parallel/scores.csv) | Fresh | 16 | 117 | 112 | 565 | 97.6 |
| [Updated](final16/scores.csv) | Fresh | 16 | 117 | 113 | 570 | 91.3 |

On each serial seed set, the two builds hit the same set of graphs.
The updated solver recorded two additional hits per 605 trials in each set.
We measured each build in a separate block, so small differences in timing can reflect machine load.

With 16 workers, the original build reached 111, 115, 116, 110 and 113 targets on the five fresh seeds, respectively.
Pooling them gave 117 graphs, including all 108 that one worker reached on those seeds.
We saved the [largest verified cliques](parallel/witnesses.csv) with their one-based vertex IDs.
For example, the best run on `keller6` reached 59 vertices in 0.274 seconds.

With the updated build the corresponding counts were 113, 115, 116, 112 and 114.
Across the 605 pairs, 16 workers found a larger clique than one worker in 56 runs and the same size in 549.
The [updated witnesses](final16/witnesses.csv) include a clique for each graph.
Both parallel builds missed the same four targets.

| Graph | Best size with 16 workers after the update | Target |
| --- | ---: | ---: |
| C2000.9 | 78 | 80 |
| frb100-40 | 97 | 100 |
| frb59-26-1 | 58 | 59 |
| frb59-26-4 | 58 | 59 |

## Protocol

We ran the Rust solver on Taco, an Intel Core i9-12900KF with eight performance cores and eight efficiency cores.
One-worker trials ran concurrently on separate physical cores.
Each 16-worker trial had the same 16 physical cores to itself within our experiment.
The parallel configuration can spend up to 16 times as much CPU time per graph.

We set the five new base seeds to 850001, 850033, 850065, 850097 and 850129 before measuring either build.
Workers add their index to the base seed, so no two runs on a graph overlap in worker seeds.
We also repeated the [original serial test](../summary.csv) on seeds 731001 through 731005.

The clock starts before reading and analyzing the graph.
We ignore improvements after one second even if a worker reports them before exiting.
The mean time charges a full second for every miss.
CliqueFox can continue searching after hitting a benchmark target, so time to target can be shorter than process runtime.
The [checker](check.py) verifies the graph hashes, CPU assignments, seeds, trial counts, clique vertices and every edge of every improving clique.

## Grouped search

The [original Rust port](../README.md) at `13021b5` checks the neighbors of a group in order to find conflicts after each move.
The update at `868ecca` uses a 32-bit mask for each group when there are at most 64 groups of at most 32 values and the processor supports AVX2 and BMI2.
We intersect the masks for a proposed value with the current assignment, then list the conflicts in the same order as the original solver.
The table uses at most 512 KiB shared by the workers.
A two-group repair skips a proposed group if every alternative creates at least two conflicts, since a second change can remove at most one of them.

We also tested [bounded backtracking](neighborhood.csv) on the 20 FRB instances with 50 to 59 groups.
We chose groups incident to conflicts, expanded the neighborhood to include groups blocking a low-cost alternative and tried to complete the resulting partial assignment.
We cycled through limits of 5, 10 and 15 groups and stopped after 128 candidate assignments.
On seeds 812001 through 812010 with a 0.8-second budget, the control reached 76 of 200 targets.
Three schedules reached 70, 75 and 72.
We removed this change and kept the prototype at `79813c2`.

## Same moves, less time

We [instrumented temporary copies](work.py) of the two Rust builds on the same 20 graphs with seeds 830001 through 830008.
We timed only the grouped search loop, starting after initialization and stopping at a complete assignment or two million iterations.
Each pair ran in randomized order on the same core.
The number of assignments and the 64-bit fingerprint of the ordered group and value choices matched in all [160 pairs](work.csv).
Of the 124 pairs that took the full two million iterations, 122 were faster with the update.
The median ratio of updated to original loop time was 0.878.

## Reproduce the experiment

Run these commands from the repository root.
Set `GRAPHS` to the directory containing the 121 normalized DIMACS graphs if the sibling NPBench checkout is unavailable.
We used Rust 1.101.0 with the native CPU flags on Taco.
The CPU numbers in the benchmark scripts reflect its topology.

To run one graph with 16 workers, use the following command on a machine with at least 16 available CPUs.

```sh
RUSTFLAGS="-C target-cpu=native" cargo build --release
target/release/cliquefox graph.dimacs 1 850001 --threads 16 --trace
```

To recheck the archived cliques, omit the binary argument.
Each command checks one archive against the graph files and its score table.

```sh
BENCH_DIR=bench/rust/coverage/original python3 bench/rust/coverage/check.py 1 --original
for run in single reference; do
    BENCH_DIR=bench/rust/coverage/$run python3 bench/rust/coverage/check.py 1
done
for run in parallel final16; do
    BENCH_DIR=bench/rust/coverage/$run python3 bench/rust/coverage/check.py 16
done
```

To rerun a full experiment, supply the binary and choose a new directory.
The checker exports the largest clique found within the deadline for each graph, breaking ties by the earliest time.

```sh
export BENCH_DIR="$(mktemp -d)"
python3 bench/rust/coverage/check.py 16 target/release/cliquefox --witnesses "$BENCH_DIR/witnesses.csv"
```

To repeat the fixed-work test, extract the original Rust source to a temporary directory.

```sh
before="$(mktemp -d)"
git archive 13021b5:rust src Cargo.toml Cargo.lock | tar xf - -C "$before"
python3 bench/rust/coverage/work.py "$before" "$before/work.csv"
```
