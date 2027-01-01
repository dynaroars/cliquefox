# CliqueFox follow-up experiments

The [summary](../docs/frontier.csv) and [trial records](../docs/frontier.jsonl) cover complete blocks of 30 seeds.
Each record includes the input and binary hashes, allowed CPUs, elapsed seconds, and the final clique in the original graph's one-based numbering when available.
The runner checks every returned vertex list and the reporter checks it again.
With the original normalized graphs and their complements installed, run `python3 bench/frontier_report.py verify --out docs` to check the published witnesses without building any solver.
The [five-seed curves](../docs/convergence.svg), [improvement times](../docs/convergence.csv), and [final witnesses](../docs/traces.jsonl) come from separate ten-second runs.
The plot shows the median of the five best sizes so far at each improvement time from one to ten seconds.

## One-second comparison

CliqueFox had a higher median than LibMVC-NuMVC on 15 of the 16 graphs with 30 scores from both solvers.
Both had median 55 on keller6.
LibMVC-NuMVC spent the full second initializing C4000.5 in all 30 trials, so we report no median there.
On the other graphs its longest observed end-to-end run was 1.020 seconds rounded to the nearest millisecond.

On the 14 selected FRB graphs, CliqueFox reached the target in 50 of 420 trials.
Rosin’s ULSA did so in 33, our implementation of the additional repair operators in 24, and LibMVC-NuMVC in zero.
These counts describe selected instances on a shared host.
Seeds repeat across solvers and graphs, and instances within a family share structure.

## What changed the result

On frb100-40, disabling group detection lowered the median from 95 to 89.
Disabling the AVX2/BMI2 path lowered it to 94.
On MANN_a81, disabling the triple reduction lowered the median from 1,100 to 1,097.
On brock400_1, removing overlap preprocessing changed the search plan and lowered the median from 27 to 25.
Clearing the ranking after choosing the plan kept the median at 27.
This distinction matters when attributing an improvement to the ranking.

The original labels and the shuffled labels each produced 50 target hits across the 420 FRB trials, with differences on individual graphs.
One shuffled frb100-40 trial (seed 410097, permutation 2) selected dense repair and returned a singleton.
We kept this result in the archive.
The measurements above, the paper and the 121-graph benchmark use revision `2d28777`.

## Deadline regression test

Revision `71308f6` adds a bounded greedy pass when a repair worker starts with no time left and no stored clique.
We forced this case with a zero-second limit on the same permutation.
The new solver returned 71 vertices and the old one returned one.
Across the 121 original inputs, the new solver returned a larger clique on 98 and tied on 23.
The [witnesses](../docs/deadline.jsonl) use the vertex numbering of each named input, including the permuted file.
To reproduce the check, build both revisions and run each with `INPUT 0 410097 --threads 1 --mode auto --trace`.
This test measures fallback behavior only.
The greedy pass can finish after the deadline.

## Design

We selected the 17 graphs where revision `2d28777` missed the target by median in the [five-seed benchmark](../docs/results.csv).
Fresh seeds on this subset measure performance on selected misses and cannot establish a gain across all 121 graphs.
The 30 base seeds start at 410001 and increase by eight so portfolios of up to eight workers have disjoint seed ranges across trials.
Budgets reuse these seeds.
The host was an Intel Core i7-13700 running other jobs.
Treat the measurements as exploratory.
The comparison and label experiments used CPUs 16–23, and the prototype and traces used logical siblings of occupied performance cores.
Compare variants within a suite.
File reading counts against the requested budget, while graph normalization and complement construction take place in advance.
Elapsed times include launching and collecting each process.

* `scale` changes both worker count and the mix of search strategies at a fixed wall-clock budget.
  The medians at 1, 2, 4 and 8 workers were 55, 55, 56 and 56 on keller6, 75 throughout on C2000.9, and 95, 95.5, 96 and 96 on frb100-40.
* `shuffle` assigns six solver seeds to each of five vertex permutations per graph.
  The runner inverts the permutation before checking the clique.
* `pilot` compares the frozen solver with an [experimental patch](candidate.patch) on four development graphs.
  The prototype tied the baseline median on keller6 and fell behind by one or two vertices on the other three graphs with both one and four workers.
  The patch combines adaptive switching between swaps and repair, conflict-directed group moves, worker exchange, and additional graph tests.
  The switches are `CAND_ADAPTIVE_METHOD`, `CAND_CONFLICT_GROUPED`, `CAND_PARALLEL_EXCHANGE`, and `CAND_STRUCT_DETECT`.
  A combined result cannot identify the contribution of each change.
* `compare` runs CliqueFox and [LibMVC-NuMVC](https://github.com/fmoessbauer/LibMVC/tree/cbcbd53c434b0de096f26b9e91812439ae35f304) on all 17 graphs.
  On the 14 FRB graphs we also run [Rosin's ULSA](https://chrisrosin.com/randomcsp/ulsa.tgz) and `plus`, our implementation of the [published repair operators](https://arxiv.org/html/2609.02804v1).
  We have not tested the authors' ULSA+ executable.
  ULSA receives the domain layout and returns only complete assignments.
  CliqueFox infers groups and can return partial cliques.
  Compare target hits and check the elapsed times.
  A blank median means some trials returned no witness.
* `ablate` tests [individual changes](ablate.py) on graphs selected for each feature.
  Removing overlap preprocessing can change the selected algorithm, so `rankonly` computes the ranking and clears it after algorithm selection.
  The `scalar` build disables AVX2 and BMI2 and changes how costs are computed.
  The `nocover` variant changes partial solution extraction.

The LibMVC adapter requests a time check every 100 steps and at improvements.
It saves only solutions observed before the deadline and records initialization and search times separately.
If initialization exhausts the budget, the trial has no score.
We excluded the initial comparison with the upstream 100,000-step polling interval and the initial ablations on shared performance cores.
Only the newer runner records the selected search plan and profiling time.

## Reproduction

Use the [NPBench setup](README.md) with normalized DIMACS files and their complements in `../npbench/build/graphs`.
Run these commands from the repository root on Linux with a fresh output directory.
Adjust CPU IDs for the host.

```sh
D=../npbench/build/foxnext
mkdir -p "$D/bin" "$D/timed/LibMVC"
git show 2d28777:cliquefox/cliquefox.cpp > "$D/cliquefox.cpp"
git show 2d28777:cliquefox/parallel.hpp > "$D/parallel.hpp"
g++ -O3 -march=native -std=c++17 -pthread "$D/cliquefox.cpp" -o "$D/bin/cliquefox"
patch -s -o - "$D/cliquefox.cpp" < bench/candidate.patch > "$D/candidate.cpp"
g++ -O3 -march=native -std=c++17 -pthread "$D/candidate.cpp" -o "$D/bin/candidate"
git clone https://github.com/fmoessbauer/LibMVC "$D/LibMVC"
git -C "$D/LibMVC" checkout cbcbd53c434b0de096f26b9e91812439ae35f304
sed 's/try_step = 100000;/try_step = 100;/' "$D/LibMVC/LibMVC/numvc.hpp" > "$D/timed/LibMVC/numvc.hpp"
g++ -O3 -march=native -std=c++17 -I"$D/timed" -I"$D/LibMVC/LibMVC" bench/libmvc.cpp -o "$D/bin/libmvc"
PYTHONPATH=bench python3 -c 'import study; from frontier import BIN; study.OUT=BIN; study.build_ulsa()'
python3 bench/ablate.py
python3 bench/frontier.py trace --cpus 1,3,5 --seconds 10 --trials 5 --graphs keller6 C2000.9 frb100-40
python3 bench/convergence.py
python3 bench/frontier.py scale --graphs keller6 C2000.9 frb100-40
python3 bench/frontier.py shuffle
for w in 1 4; do
    python3 bench/frontier.py pilot --cpus 1,3,5,7,9,11,13,15 --threads "$w" --graphs keller6 C2000.9 frb100-40 frb50-23-2 --variants cliquefox candidate
done
python3 bench/frontier.py compare --seconds 1
sh bench/ablations.sh
python3 bench/frontier_report.py scale shuffle pilot compare ablate --seconds 1 --out docs
python3 bench/frontier.py compare --seconds 10 60 300 1800
python3 bench/frontier_report.py compare scale shuffle pilot ablate
```

The longer comparison can take days.
Rerun the same command to resume completed trials.
The last command writes all completed blocks to `../npbench/build/foxnext/reports`.
Review those files before updating the published snapshot.
