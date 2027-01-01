# How CliqueFox found the brock400 cliques

We instrumented the feasible search from commit `e311c42` for this historical study.
The [dashboard](../docs/index.html) uses a later search algorithm.

CliqueFox can miss a hidden clique by repeatedly growing cliques around high-degree vertices.
On the four brock400 graphs, vertices in the target cliques have mean degrees between 299.25 and 299.28.
The graph means range from 298.4 to 298.9.
When we used degree scoring throughout the feasible search, the returned cliques had mean degrees between 304.2 and 305.4 across the four graphs.
All 120 runs missed the target.

## Which scores matter?

We ran the feasible phase for up to 2,000 restarts, stopping at the first verified target.
Each cell counts target hits across 30 seeds per graph.
The first column of counts pools four graphs.
A hit on gen400 means reaching the catalog lower bound of 55.

| Scoring schedule | brock400 | gen400_p0.9_55 | san400_0.7_3 |
|---|---:|---:|---:|
| Degree throughout | 0/120 | 0/30 | 12/30 |
| Diversify growth only | 37/120 | 3/30 | 24/30 |
| Diversify exchanges only | 0/120 | 3/30 | 23/30 |
| Diversify both throughout | 27/120 | 29/30 | 26/30 |
| Baseline mixed schedule | 25/120 | 27/30 | 30/30 |
| Random scores without penalties | 25/120 | 23/30 | 28/30 |

Growth adds vertices compatible with the current clique, including after swaps.
Degree scoring favors high degree during growth and high degree gain during exchanges, with random noise in both cases.
Diversified scoring favors vertices with lower penalties and breaks ties randomly.
The baseline schedule uses degree scoring every fourth restart, starting with the first.
The two-for-one move takes precedence over the one-for-one exchange score in every variant.
All variants retain tabu restrictions and the same restart rules.

On brock400, the 25 successful mixed runs all reached the target during a diversified restart.
At the end of initial growth on the winning restart, the median clique had 16 vertices and shared nine vertices with the final target.
The median number of subsequent exchanges was eight.
These medians describe successful runs and cannot predict success by themselves.

## Did early overlap predict success on fresh seeds?

We counted the target vertices present after initial growth on each restart using a previously verified clique for that graph.
The observer read the reference solely to count overlaps.
All hits matched the reference.
On fresh seeds the mixed schedule hit 24/120 targets, diversified growth alone hit 33/120, and diversified exchanges alone hit 0/120.

For growth-only diversification, 72 of 138,149 starts from a single vertex already contained at least nine target vertices after growth.
Of those 72 starts, 18 reached the target.
Only four of 137,179 starts with at most five target vertices reached it.
Restarts within a run share state, so these are descriptive counts.
They do not represent independent trials.

Across all six schedules, none of 443,437 restarts from part of the incumbent reached nine target vertices at the measured points.
We sampled after initial growth and after each exchange followed by growth.
Such restarts can still influence later search through penalties, tabu restrictions and changes to the incumbent.

## Does replacing partial restarts help?

On another 30 seeds per graph, replacing partial incumbent reuse with single-vertex starts raised the growth-only score from 29/120 to 49/120 on brock400.
For the baseline mixed schedule it changed the score from 28/120 to 29/120.
The restart budget controls the number of starts, while the number of swaps and elapsed time can differ.

## One-second check

On the four brock400 graphs, the baseline feasible search hit 87/120 targets and the variant with diversified growth, degree-based exchanges and fresh starts hit 96/120.
Both succeeded in 79 pairs, the variant alone in 17, the baseline alone in eight, and neither in 16.
On gen400_p0.9_55 the same change reduced hits from 30/30 to 16/30.
Both reached 30/30 on san400_0.7_3.
Neither variant ran weighted repair.
These results give us a reason to test a separate search profile before changing the default.
The four brock800 graphs were also difficult in the main one-second campaign, where the baseline feasible search reached only five targets in 120 trials.

## Reproduction

Use the [study setup](STUDY.md) and build the private swap executable before running these commands from the repository root.
Each experiment used eight efficiency cores and 30 seeds per graph and configuration.
The fixed-restart study used seeds 4001 through 4030, overlap used 5001 through 5030, reseeding used 6001 through 6030 and the timed check used 7001 through 7030.
The full solver campaign ran concurrently on the performance cores.
The experiment scripts compile instrumented copies and leave the production solver unchanged.

```sh
python3 bench/mechanism.py
python3 bench/overlap.py
python3 bench/reseed.py
python3 bench/mechanism_report.py
python3 bench/growth_check.py
```

The summaries are [scoring](mechanism.csv), [overlap](overlap.csv), [restarts](reseed.csv) and [timed checks](growth_check.csv).
The corresponding raw data live in `../npbench/build/foxstudy/mechanism/` and `../npbench/build/foxstudy/growth_check/`.
In the restart table, measure retains incumbent reuse and fresh disables it.
The overlap table counts the same 30 trials in each bin, with disjoint restart counts.
All experiments used selected graphs, so these results do not estimate performance across unseen graph families.
