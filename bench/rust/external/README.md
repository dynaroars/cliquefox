# One-second comparison on 121 NPBench graphs

CliqueFox reached the target on at least three of five seeds for 106 graphs.
NuMVC came second with 81.
CliqueFox found a larger median clique than every competitor on 35 graphs and tied for the largest median on the other 86.
Across the 605 individual matches, CliqueFox beat NuMVC 184 times, tied 419 times and lost twice.
NuMVC found one more vertex on `C2000.9` with seed 105 and `keller6` with seed 101.

The [per-graph results](summary.csv) give median clique sizes, target hits and missing reports.
The table counts graphs that reached the target at least once, on a majority of seeds or on all five seeds.
The last column restricts majority coverage to the 73 graphs with proven optima.

| Configuration | Majority / 121 | Once / 121 | All five / 121 | Hits / 605 | Known optima matched / 73 |
| --- | ---: | ---: | ---: | ---: | ---: |
| CliqueFox | 106 | 112 | 103 | 531 | 71 |
| LibMVC-NuMVC | 81 | 86 | 72 | 399 | 60 |
| CHILS | 61 | 70 | 58 | 316 | 55 |
| CHILS local | 61 | 69 | 50 | 297 | 56 |
| FastWClq | 49 | 53 | 47 | 248 | 48 |
| StableSolver | 38 | 38 | 38 | 190 | 38 |
| AMC | 21 | 28 | 20 | 112 | 21 |

The `frb` and `brock` families account for 22 of the 25 additional targets that CliqueFox reached over NuMVC.
CliqueFox reached 29 of 41 `frb` targets and all 12 `brock` targets, compared with 15 and four for NuMVC.
The `frb` family also accounts for 12 of CliqueFox's 15 misses.
In 11 of those 12 cases the median fell one vertex short.
On `frb100-40`, CliqueFox reached a median of 96 against the proven optimum of 100.
Its other misses were `C2000.9` (76 of 80), `C4000.5` (17 of 18) and `keller6` (56 of 59).

We verified 4,215 cliques from 4,235 trials.
StableSolver produced no complete report within one second on any seed for `C4000.5`, `MANN_a81`, `frb100-40` and `keller6`.
In a separate check with seed 101 and the external cutoff removed, StableSolver returned valid cliques on all four graphs after 1.52 to 2.82 seconds.
Excluding the four graphs leaves the ranking unchanged, with CliqueFox reaching 105 of 117 targets and NuMVC reaching 81.
These results cover the tested one-core configurations and time limit.
They do not measure longer searches, parallel scaling or how often a solver proves optimality.

## What we measured

We ran [CliqueFox](../../../src/) at `1dd2338` in default mode with one worker, tracing enabled and optional exact search off.
Each match used one graph, one seed and one physical core.
We ran the seven configurations sequentially in randomized order within each match, using seeds 101 through 105.
We used the [same reference targets](../../../docs/results.csv) as the dashboard.
Of the 121 targets, 73 are proven optima, 40 are author-reported optima and eight are lower bounds.
No solver received the target.

The [runner](../compete.py) starts a monotonic clock before launching each executable.
It scores the largest clique whose complete vertex list reaches the parent within one second, including startup, graph reading and output.
We converted inputs before timing.
This measures end-to-end performance with each solver's input format and reporting costs.
The [earlier Taco comparison](../taco/) used the solver's own timestamps, different seeds and both types of CPU cores.

| Configuration | Input and settings |
| --- | --- |
| CliqueFox | Normalized DIMACS, `--threads 1 --trace` |
| [LibMVC-NuMVC](https://github.com/fmoessbauer/LibMVC) | DIMACS complement via the [NuMVC driver](../../libmvc.cpp) |
| [CHILS](https://github.com/KarlsruheMIS/CHILS) | METIS complement, four solutions sharing one thread, 50 ms full-graph search steps (`-p 4 -c 1 -s 0.05`) |
| CHILS local | Same binary and complement, baseline local search (`-p 1 -c 1`) |
| [StableSolver](https://github.com/fontanf/stablesolver) | Normalized DIMACS, unweighted clique local search |
| [FastWClq](https://lcs.ios.ac.cn/~caisw/CLQ.html) | Unit vertex weights, BMS limits 4 and 64 |
| [AMC](../../../legacy/amc/) | Binary DIMACS, greedy solution and completed stages |

The [build script](../competitors.py) adds flushed vertex lists at incumbent updates or stage boundaries in disposable copies of the other solvers.
CHILS reports full-graph vertex numbers, including solutions transferred back from the difference core.
A clique in the original graph is an independent set in its complement.
The [checker](../contest_report.py) verifies the best reported set against the original graph for every trial, including those using complements.
It also checks the input hashes, solver binary consistency, seed coverage, order, CPU assignments and improvement times.
The [archive](timed.jsonl.gz) stores a sequence of elapsed nanoseconds and clique sizes in `times`, along with the best one-based vertex list in `vertices`.
An empty list scores zero and indicates no complete clique report before the cutoff.

We used Taco, an Intel Core i9-12900KF running Debian 13 with Rust 1.101.0, GCC 14.2, CMake 3.31.6 and Python 3.13.5.
We compiled release builds for the host CPU.
A separate job shared CPU 8 during the first pass.
We discarded all 76 matches assigned to CPU 8 and reran every configuration in each match on CPUs 0, 2, 4, 6, 10, 12 and 14 after the first pass.
The other matches kept their original assignments on those seven performance cores.

## Reproduce the comparison

From the repository root, set `GRAPHS` to the directory of normalized NPBench files if it differs from `../npbench/build/graphs`.
To check the archived trials and reproduce the [per-graph medians and hit counts](summary.csv), run the following command.

```sh
python3 bench/rust/contest_report.py
```

For new timings, start from a clean build directory on Linux with the same core numbering or adapt the assignments in the runner.
Use fresh source directories because the build script inserts output statements in place.
The runner resumes complete matches under `target/contest/raw`.
Keep separate runs in separate worktrees to avoid mixing builds.

```sh
make
sources=$(mktemp -d)
git clone https://github.com/KarlsruheMIS/CHILS.git "$sources/CHILS"
git -C "$sources/CHILS" checkout 515952724cd3dcc6c4365a340ecf0f1da782119a
git clone https://github.com/fontanf/stablesolver.git "$sources/stablesolver"
git -C "$sources/stablesolver" checkout 27153f1424eed8809cd226de9fb135905cbfcfc1
git clone https://github.com/fmoessbauer/LibMVC.git "$sources/LibMVC"
git -C "$sources/LibMVC" checkout cbcbd53c434b0de096f26b9e91812439ae35f304
curl -fL https://lcs.ios.ac.cn/~caisw/Code/graphs/fastwclq.tar.gz -o "$sources/fast.tar.gz"
python3 bench/rust/competitors.py build "$sources"
python3 bench/rust/competitors.py inputs
python3 bench/rust/compete.py smoke
python3 bench/rust/compete.py run
python3 bench/rust/contest_report.py collect
```

The collector verifies the fresh trials against the local binaries and writes `summary.csv` and `timed.jsonl.gz` under `target/contest/`.
Wall-clock results vary across runs.

## Longer budgets

In the [ten-second comparison](10s/), CliqueFox reached 117 targets by majority and LibMVC-NuMVC reached 91.

Set `CONTEST_SECONDS` to a positive integer to repeat the same graph, seed, CPU and solver schedule with a longer wall-clock limit.
For example, these commands reuse the prepared binaries and inputs and store a separate ten-second run under `target/contest/10s/`.

```sh
CONTEST_SECONDS=10 python3 bench/rust/compete.py smoke
CONTEST_SECONDS=10 python3 bench/rust/compete.py run
CONTEST_SECONDS=10 python3 bench/rust/contest_report.py collect
```

Use `CONTEST_SECONDS=10 python3 bench/rust/contest_report.py` to verify an archived run under `bench/rust/external/10s/`.
At ten seconds CliqueFox uses the same automatic search policy as at one second.
At 30 seconds and above, [automatic mode](../../../src/main.rs) switches a single worker to adaptive search.
