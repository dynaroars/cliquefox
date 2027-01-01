# Cached predictions during grouped local search

CliqueFox computes one score per vertex after recovering the groups.
The frozen network uses only inter-group conflicts and runs once on the CPU.
The solver keeps its standard randomized greedy start and draws a random minimum-cost replacement before consulting the scores.
The network can replace that draw only with another minimum-cost value in the same group.
The selected endpoint, rescue procedure and search deadline stay unchanged.

We compared four builds with the same graphs, seeds and one-second time limits.
The baseline binary matches the executable built at `e233438`.
The fixed schedule uses the highest neural score on tied moves at multiples of 16.
The two other builds wait until 512 steps have passed without a new lowest conflict count or a larger clique.
They consult the cache on every eighth tied move that leaves the conflict count unchanged.
Progress resets the waiting period and the counter.
One cache stores the neural scores and the other stores vertex degrees.
Both count how many consultations changed the initial draw.

## Evaluation

The two sets of ten fresh seeds each cover 21 FRB graphs.
Each set uses one worker per run on a shared machine.
The harness shuffles the four builds for each graph and seed and pins them to the same CPU.
The time limit includes input, feature computation, inference and local search.
The `inference_us` column measures just the scoring stage, including degree lookup for the degree control.
We verify all reported cliques using NPBench.

The graph-level comparison in `pairs.csv` swaps the solver labels for all seeds of each graph together.
The two-sided p-value counts swaps that yield at least the observed absolute difference in target hits, assuming the labels are exchangeable.
These comparisons are exploratory and do not adjust for multiple comparisons.

## Results

| Policy | Seeds 1279501–1279510 | Seeds 1381601–1381610 | Total hits / 420 |
|---|---:|---:|---:|
| Standard | 71 | 78 | 149 |
| Fixed 16-step neural | 83 | 78 | 161 |
| Stalled, degree | 76 | 76 | 152 |
| Stalled, neural | 80 | 83 | 163 |

The stall-triggered neural policy reached the target in 40 pairs where standard search missed it and missed in 26 where standard search succeeded.
It won on eight graphs, tied on nine and lost on four by target count (graph-level p = 0.17773).
The gains on `frb50-23-1` and `frb56-25-4` accounted for 11 of the 14 extra hits.
Compared with the fixed neural schedule, its net gain was two hits (p = 0.9375).
Compared with the degree control, its net gain was 11 hits (p = 0.1958).

By clique size, the stall-triggered neural policy won 48 pairs, tied 330 and lost 42 against standard search.
The sum of all 420 clique sizes increased by three vertices.
On `frb100-40` it won three pairs and lost 11, with a total deficit of 11 vertices.
Neither solver reached the target on that graph.

The neural cache took a median of 4.249 ms to compute and was used in all 420 runs.
Of 32,660,536 consultations, 18,555,408 changed the initial draw (56.81%).
These results support further testing on independent graphs before changing the default solver.

## Reproduction

Use the sibling NPBench checkout and run the following commands from `bench/seednet`.
PyTorch is needed to export the frozen weights for compilation.
The timed executables have no PyTorch dependency.

```sh
make local test-plateau PYTHON=python3
python3 local.py
python3 compare_local.py
```

With the archive present these commands check the stored trials and summaries.
For a new run use a separate worktree and move the archived `local` directory aside first.
Set `CPUS` to a comma-separated list of available logical CPU numbers if needed.
