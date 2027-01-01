# Historical CliqueFox search experiments

These notes describe prototype builds from before the [dashboard revision](../docs/index.html) at `2d28777`.
Search schedules and stopping rules refer to the build under discussion.
The paths under `../npbench/build/` refer to local experiment files.
The repository includes the score tables and six example witnesses, but does not include the frozen binaries or the full trial logs.

I saved the initial working tree solver and new builds in `../npbench/build/foxlab`.
The initial working tree already differed from the last commit.
A concurrent development session added the faster reader, grouped search and partition recovery.
I kept that search and removed a duplicate prototype.
The search algorithms did not use target sizes or saved witnesses as inputs.
NPBench checked the returned vertex IDs against the original graph after each run.

These are wall-clock trials on a shared host.
Concurrent jobs sometimes competed for the same cores.
Reading the graph counts against the time budget.
Trials in which the reader used the full budget still count.
I used fresh seeds for validation and kept the exploratory runs separate.

## Search decisions

- I dropped growth biased toward the mean degree.
  Across six half-second seeds starting at 44001 it produced smaller mean cliques than the initial solver on three brock800 graphs and tied on one.
- I compared one-conflict bitsets against updating a counter for every non-neighbor.
  The new search keeps masks for zero and at most one missing edge.
  Their difference gives the swap candidates after excluding current members and tabu vertices.
  Intersecting both masks during growth returned the same witnesses as separate scans and the counter implementation in all 24 fixed-work trials.
  For 2,000 restarts, median elapsed times on brock800_1 were 36 ms with combined masks, 44 ms with separate scans and 93 ms with counters, including startup.
  The other five graphs also favored combined masks.
- I tested how much of the budget to give feasible swaps on four brock400 graphs.
  Across 12 seeds per graph starting at 51001, a 0.4-second trial reached the target 14/48 times with counters and a quarter of the budget for swaps, 23/48 with bitsets at the same allocation and 35/48 with bitsets throughout.
  The corresponding brock800 counts were 0, 0 and 1.
  Across 40 fresh four-worker half-second trials starting at 54001 on the eight graphs, the revised solver won 9, tied 31 and lost 0 against the earlier grouped build.
- The wider sweep showed two regressions.
  Diagnostics traced hamming10-4 to a loose independent-set bound and san1000 to the omission of weighted repair.
  The combined solver falls back to repair after 256 group moves if fewer than half the groups contribute to the best clique.
  It also retains repair on lower-degree graphs.
  Both graphs reached their targets on all six one-second seeds starting at 61001.
- On graphs with very sparse complements, starting weighted repair immediately raised the mean on MANN_a81 from 1080 to 1096.75 in four one-second trials starting at 53001.
  A later experiment duplicated edge weights for faster access during repair.
  Results on large graphs varied too much under load to justify the extra memory.
  I kept one weight per edge.
- In grouped search I tried changing both endpoints of a conflict together every 128 moves.
  The gains on eight FRB graphs were inconsistent across six seeds starting at 52001.
  I also tried leaving some groups empty and moving the vacancies when repairs would introduce more conflicts.
  This variant stalled as low as 45 on frb56-25-2 and 47 on frb59-26-2.
  I dropped both variants.
  In that build, all automatic workers search verified group assignments when available and stop once a worker attains the partition bound.

## Validation

The concurrent confirm campaign used the same binary as my frozen `currentfox` build (SHA-256 `11e2155e4d47b899c3d527fd34eb079e0a56013aa2192249618c7b3d71976b10`).
I rechecked the graph and binary hashes and every returned witness and saved the [paired scores](fox_pairs.csv).
Each solver ran for one second on one worker on seeds 14301 through 14303.
Wins count strictly larger cliques for the same graph and seed.

| Suite | Wins | Ties | Losses | CliqueFox target hits | NuMVC target hits |
| --- | ---: | ---: | ---: | ---: | ---: |
| DIMACS | 33 | 198 | 9 | 210/240 | 187/240 |
| BHOSLIB | 81 | 41 | 1 | 73/123 | 37/123 |

On frb100-40 the three CliqueFox sizes were 96, 95 and 95.
NuMVC found 90, 90 and 89.
The largest remaining shortfalls were on MANN_a81.
These results precede the subsequent sparse-complement minimum cache.

The four-worker validation used the same frozen solver on seeds 67001, 67005 and 67009 with eight seconds per graph.
It reached the four brock800 targets 2/3, 1/3, 3/3 and 3/3 times respectively.
All four hit on seed 67001.
The [witnesses](fox_witnesses.jsonl) use one-based vertex IDs.

Recheck the local campaign from the repository root with the following command.

```sh
python3 bench/check_pairs.py ../npbench/build/foxdev/confirm verified numvc
```

The working tree subsequently gained a cache of 64-vertex block minima for sparse complements.
On fresh one-second seeds 68001 through 68005, the cache tied the frozen solver at a mean of 1097.2 on MANN_a81.
It raised the MANN_a45 mean from 344 to 344.4 and hit 345 twice.
NuMVC averaged 1096.8 and 343.6 respectively.
I ran the eight solver tests on the updated code with GCC and again with Clang under AddressSanitizer and UndefinedBehaviorSanitizer.

## Challenge search

The earlier grouped build reached 97 on frb100-40 with four workers in 120 seconds on seed 48001.
The frozen confirm build reached 98 in 180 seconds on seed 65001.
Both witnesses passed a second independent check against the original graph.

I started a low-priority transient user service named `cliquefox-frb100` with the updated build.
It runs four workers for up to 1,800 seconds per trial and advances the seed by four after each verified result.
It stops on a verified target hit, a failed check or a service interruption.
It does not restart on reboot.
The following command resumes a stopped run from the last complete record.

```sh
lab=../npbench/build/foxlab
python3 bench/challenge.py "$lab/latestfox" frb100-40 "$lab/challenge.jsonl" --threads 4 --seconds 1800 --seed 74001
```

## Structural search and renumbering checks

I tested the independent group detector on all 41 FRB inputs and five random vertex permutations per input.
The first recovery pass found equal independent groups on 179 of 205 permutations.
Retrying with different pivots increased that count to 196/205.
Every recovered group passed a pairwise independence check.
I mapped the returned clique back to the original graph and checked all edges.
The search can use the general solver when recovery fails.

The grouped search counts violations for up to 64 possible replacements in parallel.
When all moves introduce more than two conflicts, seven bit planes can represent any conflict count across the other 127 groups.
On frb100-40, 300,000 moves took a median of 0.110 CPU seconds with this change versus 0.435 with a scalar fallback over three seeds.
This comparison excludes parsing and initialization.

## Triangle reduction

In the complement, a triangle with one external neighbor per vertex contributes one vertex to an independent set unless all three neighbors are selected.
Dropping one selected neighbor in that case lets us add a vertex from the triangle without reducing the size.
When the graph consists of disjoint triangles attached to an independent core, we can therefore restrict the search to core subsets that contain no full anchor triple.
The solver checks this structure from the input edges and reconstructs a clique in the original graph.
On MANN_a81 this reduces 3,321 vertices to 81 core choices and 1,080 triples.

All four MANN graphs reached the catalog optimum on each one-second trial with seeds 17101 through 17110.
On four random renumberings per graph, the search reached the target in 15/16 trials with a 250 ms search budget, excluding input and detection.
The remaining trial on MANN_a81 reached 1,098.
All 16 reconstructed cliques passed pairwise verification on the original graphs.

## Audit after adding triangle reduction

I rechecked the 121 graphs and the witnesses from the release campaign on seeds 18301, 18302 and 18303.
The [paired scores](fox_release.csv) correspond to the binary with SHA-256 `aa9b75bcd8a6f16cb279f169fdda572d80efa8c12b48a9acd3c3bb71fae3ff99`.
Each solver used one worker and a one-second budget.

| Suite | Wins | Ties | Losses | CliqueFox target hits | NuMVC target hits |
| --- | ---: | ---: | ---: | ---: | ---: |
| DIMACS | 31 | 202 | 7 | 214/240 | 191/240 |
| BHOSLIB | 81 | 42 | 0 | 71/123 | 35/123 |

NuMVC won one trial each on C1000.9, C2000.9 and san1000, and two each on keller6 and san400_0.7_1.
The three CliqueFox trials on frb100-40 all reached 95.
The nine regression tests passed in the optimized build and under both Clang sanitizers.

```sh
python3 bench/check_pairs.py ../npbench/build/foxdev/release/validation cliquefox numvc
```

On fresh seed 82001, four workers with eight seconds per graph reached 23, 24, 25 and 26 on the four brock800 graphs.
They reached 59 on frb59-26-3 and 97 on frb100-40.
The six independently checked outputs are in `../npbench/build/foxlab/parallel_check`.

## Ranking hidden clique candidates by neighborhood overlap

For each nonisolated vertex $u$, average $|N(u) \cap N(v)| - d(u)d(v)/n$ over its neighbors $v$.
The second term approximates the overlap of two random sets of the given sizes.
A small score means that the neighbors of $u$ share fewer edges than their degrees suggest.
On brock800, many vertices in a hidden clique have this property even though their degrees are ordinary.
In the first target witness for each of the four graphs, the lowest quarter by score contained 18, 19, 19 and 21 clique vertices out of 23, 24, 25 and 26.
The highest quarter by degree contained 3, 5, 6 and 4.
These counts describe the witnesses found and do not establish the same pattern for other graph generators.

Automatic mode computes one shared ranking on eligible graphs and abandons the calculation if it uses an eighth of the remaining time.
It skips the bias if the mean score is positive.
One restart in four uses the rank with random noise during initial growth.
The solver never sees a target or a witness.

The [paired comparison](fox_overlap.csv) used one worker, 300 ms per run and seeds 21001 through 21012.
The control is the build before adding the ranking.
All solutions were checked against the original edges.

| Family | Control target hits | With overlap |
| --- | ---: | ---: |
| brock200 | 48/48 | 48/48 |
| brock400 | 29/48 | 48/48 |
| brock800 | 0/48 | 48/48 |
| san1000 and three san400_0.7 graphs | 31/48 | 31/48 |

In a separate test, I shuffled labels five times on each brock400 and brock800 graph with seeds 22001 through 22005.
All 40 one-worker runs hit the target in 200 ms, including input time.
I inverted each permutation and checked every clique against the original graph.
The script and witnesses are in `../npbench/build/foxdev/overlap/shuffle.py` and `shuffle.jsonl`.

## Validation after adding overlap ranking

The [paired scores](fox_validation.csv) cover all 121 graphs with one worker per run, one second requested and seeds 23101 through 23103.
The local solver, NPBench solver and frozen validation executable had the same SHA-256 digest, `fa8fb1505a43ddf5579100acccd603f98cd942dc7ce8600a49c3e734af5717e6`.
Graphs overlap with development experiments, so fresh seeds test repeatability on familiar instances.
The host was shared and external elapsed times differed.
In particular, NuMVC took 1.80 to 1.93 seconds on C4000.5.

| Suite | Median wins / ties / losses vs NuMVC | Paired trial wins / ties / losses | CliqueFox hits | NuMVC hits |
| --- | --- | --- | --- | --- |
| DIMACS | 14 / 66 / 0 | 44 / 193 / 3 | 230/240 | 191/240 |
| BHOSLIB | 28 / 13 / 0 | 80 / 43 / 0 | 75/123 | 36/123 |

NuMVC won one trial each on C1000.9, C2000.9 and keller6.
The separate ULSA comparison used explicit group information and counted only full target hits.
ULSA reached 79/123 on BHOSLIB.
Both it and CliqueFox hit the target on at least two seeds for 25 of the 41 graphs.
These comparisons do not establish an overall state-of-the-art result.

```sh
python3 bench/check_pairs.py ../npbench/build/foxdev/overlap/validation cliquefox numvc
```
