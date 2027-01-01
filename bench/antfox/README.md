# Ant-guided restarts and perturbations in CliqueFox

When CliqueFox reaches a local optimum, which vertex should it use to start over or perturb the current clique?
We tested whether pheromone trails accumulated during the current run help make that choice.
Rust maintains the trails and chooses between two vertices.
The C++ solver still constructs and verifies moves, maintains the clique and exchanges incumbents.
The experiment applies to the bitset local search.
It leaves the grouped repair, triple and weighted repair algorithms unchanged.

## Algorithm

We sample each ordinary restart or successful perturbation proposal with probability 1/4 using a separate random stream.
At a sampled decision, the solver compares the original proposal to a uniformly drawn vertex.
For perturbations it discards a challenger already in the clique or used for the last perturbation.
It keeps the original proposal on ties.
The comparison uses the trails from earlier samples, then the worker deposits on the clique it is leaving.

Each vertex receives four positive units if its clique matches the largest size reported to that table and one if the clique falls short by one vertex.
A gap of at least two adds one negative unit where negative trails are enabled.
The balanced score subtracts negative units from positive units.
Every 128 samples, the table halves all counters with integer rounding down.
No training data or benchmark targets enter the solver.

| Build | Change relative to the preceding row |
|---|---|
| A0 | Original CliqueFox at `e233438` |
| A1 | Use positive vertex scores to guide perturbations |
| A2 | Add negative vertex scores |
| A3 | Guide restarts as well |
| A4 | Share one table across workers |
| A5 | Assign different roles to workers |
| A6 | Add sparse vertex-pair scores for perturbations |
| A7 | Halve counters every 32 samples after 256 samples without a new best size |

With four workers, one keeps the original proposals, one avoids negative trails, one follows positive trails and one uses the balanced score.
With two workers, the first keeps the original proposals and the second rotates through the three guided roles every 32 table samples.
A single worker rotates through all four roles.
All roles contribute observations.
A3 and A4 have the same decision rule on one worker.

For A6 and A7, an eligible clique reinforces pairs between a rotating anchor and each other member.
The worker adds the sum of pair scores with the departing clique to the positive or balanced vertex score.
A bounded table stores the full unordered pair key in each slot and evicts on collision.
The `pair_changes` column counts decisions where pair scores changed the outcome of the vertex comparison.

## Measurement

We used the i9-12900KF on Taco with Linux CPU affinity, Rust 1.100.1 and GCC 14.2.
The timed binaries used the engine and Rust library from `41e3ca4` and the original baseline from `e233438`.
The later change to private tables for explicit independent and fresh modes leaves the automatic mode used here unchanged.
We shuffled the variants for each graph, seed and worker count and kept the same CPU set within each comparison.
The batches ran concurrently on disjoint cores of a shared host.
The CPU types differ between batches, so compare each variant to its paired baseline within a batch.

The solver logs each new best clique and runs to its deadline even if it has already found the target.
We report the time to first reach the known optimum, including input and setup, and charge the full budget for a miss.
The `capped_ms` column gives the mean of these times.
The `median_ratio` column gives the median paired time ratio on runs where both reached the target.
We exclude improvements logged after the time limit.
The verifier checks the graph hashes, CPU assignments, seed coverage, binary consistency and every reported clique.

The two main one-second batches each cover eight graphs and four seeds per graph with one and two workers.
The `pooled` rows combine these batches.
Separate trials cover four workers on three graphs, ten seconds on C2000.5 and C4000.5, and sixty seconds on C4000.5.
Each long comparison has one matched seed per variant and worker count.
Several variants share a baseline run.

We selected C4000.5 for a follow-up after it accounted for every miss in the first single-worker batch.
We tested A2 and A7, which gained hits in that batch, along with A6 to isolate adaptive decay.
The follow-up uses 128 fresh seeds with one worker and 32 with two workers, with disjoint worker seeds.
The `paired_p` column gives the exact two-sided binomial test on discordant hits against A0.
These exploratory comparisons concern one graph and have no correction for multiple tests.

## Results

We ran each variant on the same 64 graph and seed combinations for each worker count.
The times below are means in milliseconds, counting a miss as 1,000 ms.

| Variant | One worker hits | Mean ms | Two worker hits | Mean ms |
|---|---:|---:|---:|---:|
| A0 | 57 | 153.2 | 59 | 131.4 |
| A1 | 56 | 162.5 | 58 | 120.3 |
| A2 | 58 | 144.7 | 58 | 130.8 |
| A3 | 57 | 158.3 | 59 | 127.3 |
| A4 | 57 | 158.3 | 57 | 145.6 |
| A5 | 56 | 165.4 | 58 | 136.7 |
| A6 | 56 | 159.5 | 58 | 137.0 |
| A7 | 58 | 140.1 | 59 | 124.0 |

A0 and A7 reached the target at least once on all eight graphs with both worker counts.
With one worker A7 gained two hits in the first batch and lost one in the second.
On runs where both reached the target, the median A7 to A0 time ratio was 1.002 with one worker and 1.001 with two.
Every variant reached the optimum in each ten-second C2000.5 trial and each sixty-second C4000.5 trial.

### Fresh seeds on C4000.5

| Variant | One worker hits / 128 | Mean ms | Two worker hits / 32 | Mean ms |
|---|---:|---:|---:|---:|
| A0 | 25 | 915.0 | 10 | 878.0 |
| A2 | 17 | 926.5 | 8 | 903.9 |
| A6 | 25 | 901.3 | 9 | 875.4 |
| A7 | 22 | 916.6 | 7 | 892.9 |

A7 lost three hits relative to A0 with each worker count.
A6 and A0 each won 17 single-worker runs that the other missed.
Pair scores changed only 16 decisions across 1,535,050 sampled points in the single-worker A6 follow-up.
This count includes restarts and roles that ignore pair scores in the denominator.
We cannot attribute the difference in time to pair scores alone.

In the separate four-worker trials, A6 reached the target in 10 of 12 one-second runs and A0 in 9.
All eight variants reached the target on the one ten-second four-worker seed.
The complete archive covers 1,854 trials on ten graphs with 36,663 verified improvements.
The results give insufficient evidence to change the default solver.

## Reproduction

From `bench/antfox`, build the two binaries and run the Rust and CliqueFox tests on Linux with Cargo and a C++23 compiler.

```sh
make -j2
make test
ANTFOX=7 ./antfox ../../../npbench/build/graphs/C4000.5.dimacs 1 708801 --threads 2 --trace
```

The [summary](summary.csv) and [compressed trial records](trials.jsonl.gz) include both the baseline and the experimental variants.
To check the archive, install the sibling NPBench checkout with normalized graphs and run the following commands.

```sh
python3 -m unittest test_report.py
python3 report.py
```

For new measurements use a fresh worktree, move the archived summary and trial records aside and adjust CPU lists in `run.py` for your host.
The short batch also specifies CPU IDs directly.
The runner resumes from `raw/` and keeps the graph targets out of the solver.
Run the batches sequentially or use disjoint cores as in the original experiment.

```sh
for batch in short repeat medium long four focus
do
    python3 run.py "$batch" || exit 1
done
python3 report.py
```
