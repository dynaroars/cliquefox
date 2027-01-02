# Search trajectories, sparse networks and optional exact search

We ran three checks on Prime, a shared Intel Core i7-13700.
Each run used four workers pinned to CPUs 0, 2, 4 and 6.
We used Rust 1.100.1 with the release profile and `-C target-cpu=native`.
Concurrent jobs used the host, so the timing results describe these runs only.

## Does exact search certify more answers?

We paired the default and `--exact` configurations of Rust `62c7c81` on each input in randomized order with seed 940001.
The solver had one second on each of the 121 NPBench clique graphs and two seconds on each of seven networks.
Both configurations logged every improvement and sampled worker states.

| Inputs | Graphs | Default optima | With `--exact` | Same final size |
| --- | ---: | ---: | ---: | ---: |
| NPBench clique | 121 | 30 | 59 | 119 |
| Sparse networks | 7 | 1 | 6 | 7 |

On the clique suite the default reached 102 reference targets and `--exact` reached 104.
The two differences were `frb45-21-5` (44 versus 45) and `frb53-24-3` (52 versus 53).
The grouped search proved both by partition.
Branch and bound accounted for 27 of the 59 proofs.
The remaining 32 comprised 29 partitions and three matchings.
One seed cannot establish a systematic gain in clique size.

On the networks, both configurations proved `ca-GrQc` by peeling.
Branch and bound additionally proved `email-Enron`, `p2p-Gnutella31`, `soc-Epinions1`, `web-Stanford` and `soc-brightkite`.
Both configurations found a clique of size 44 on `socfb-Penn94` without proving optimality.
The checker verified the [256 runs](exact.jsonl.gz) and recomputed the [summary](exact.csv).
It independently excluded a larger clique for each branch-and-bound claim, restricting the check to the residual core on sparse inputs.

## Where do the hard runs stall?

We ran Rust `3b1504d` in automatic mode with seeds 930001, 930033, 930065, 930097 and 930129.
The [five-second trials](diagnostics.jsonl.gz) missed all four targets on every seed.
The first three size columns below show medians at the indicated cutoffs.
The last two columns give the median time of the last improvement and the median number of distinct final cliques across four workers.

| Graph | 0.5 s | 1 s | 5 s | Target | Last gain (s) | Distinct |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| C2000.9 | 73 | 74 | 76 | 80 | 4.136 | 3 |
| frb100-40 | 95 | 96 | 96 | 100 | 0.810 | 4 |
| frb59-26-2 | 58 | 58 | 58 | 59 | 0.174 | 4 |
| keller6 | 55 | 55 | 56 | 59 | 0.733 | 3 |

On `frb59-26-2`, each run ended one group short.
For each unused group, we counted how many selected vertices were nonadjacent to each candidate.
The minimum over all candidates was 2, 2, 1, 1 and 2 in seed order.
In three runs, replacing a single selected vertex could not make the missing group compatible with all the remaining choices.
On `frb100-40`, four groups were missing and the minimum was one on every seed.
The workers produced four distinct final cliques at the median on both graphs.
The grouped search publishes incumbents and does not import them.
These observations describe the returned cliques, which can differ from a worker's internal assignment.

### What changes at 20 seconds?

We repeated all four graphs with the same five seeds and four workers.
In the [20-second runs](long.jsonl.gz), only `keller6` reached its target.
Each row shows median sizes from the [same trajectories](long.csv) at three cutoffs.

| Graph | 1 s | 5 s | 20 s | Target | Hits | Median last gain (s) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| C2000.9 | 73 | 76 | 77 | 80 | 0/5 | 8.492 |
| frb100-40 | 96 | 96 | 97 | 100 | 0/5 | 8.781 |
| frb59-26-2 | 58 | 58 | 58 | 59 | 0/5 | 0.225 |
| keller6 | 56 | 56 | 59 | 59 | 5/5 | 9.208 |

All five `keller6` runs reached 59 between 6.294 and 10.770 seconds.
This matches the recorded lower bound without establishing optimality.
On `frb59-26-2`, the five minima over the missing group were again 2, 2, 1, 1 and 2.
The longer budget left the median at 58 while `C2000.9` and `frb100-40` each gained one vertex between five and 20 seconds.
For a run on this host with these settings, extending the budget looks most useful on `keller6`.

## Do sparse workers benefit from cooperation?

We ran the same five seeds on each network with two seconds per run and randomized the order of the three modes within each seed.
All three modes returned the same median size on each graph.
The [summary](diagnostics.csv) includes the median residual core size, last improvement time, imported cliques, worker overlap and peak resident memory.
Import counts below are totals over five runs per mode.
Independent workers imported no cliques.
Peak memory is the largest of the three mode medians, measured by GNU time.

| Network | Vertices | Core | Median size | Cooperative imports | Adaptive imports | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ca-GrQc | 5,242 | 0 | 44 | 0 | 0 | 3.1 |
| email-Enron | 36,692 | 3,300 | 20 | 1 | 0 | 7.0 |
| p2p-Gnutella31 | 62,586 | 24,222 | 4 | 15 | 12 | 9.9 |
| soc-Epinions1 | 75,879 | 8,106 | 23 | 32 | 25 | 13.5 |
| web-Stanford | 281,903 | 9,576 | 61 | 34 | 25 | 39.6 |
| soc-brightkite | 56,739 | 360 | 37 | 0 | 0 | 7.1 |
| socfb-Penn94 | 41,536 | 27,628 | 44 | 63 | 38 | 36.2 |

Four networks retained more than 4,096 vertices and used sparse local search.
On Epinions, the median last improvement occurred at 0.085 seconds with cooperation and 0.920 seconds with independent workers.
The corresponding median numbers of distinct final cliques were one and four.
The median pairwise Jaccard similarity rose from 0.286 to 1.000.
We compute the median of the six worker pairs in each run and then the median over five seeds.
Workers shared improvements successfully, though we saw no gain in median clique size in this sample.

## Verification and reproduction

The first five networks (e.g., Enron and Epinions) come from [SNAP](https://snap.stanford.edu/data/).
We used the checksum-pinned exporter in NPBench `258af6d9`, which treats arcs as undirected edges, removes duplicates and loops, and renumbers vertices.
The two remaining networks come from Rossi and Ahmed's [Network Repository](https://networkrepository.com/) (AAAI 2015).
[Brightkite](https://networkrepository.com/soc-brightkite.php) is from Cho, Myers and Leskovec (KDD 2011).
[Penn94](https://networkrepository.com/socfb-Penn94.php) is from Traud, Mucha and Porter (Physica A 2012).
The [runner](../diagnose.py) checks both ZIP digests and converts their symmetric Matrix Market edge lists to DIMACS using the original vertex numbers.

From the repository root on Linux, supply the normalized clique graphs under `../npbench/build/graphs` or set `GRAPHS` to their absolute path.
Prepare the seven networks and verify the archives with the following commands.

```sh
python3 ../npbench/scripts/sparse_graphs.py all --cache target/study/cache --output-dir target/study/graphs
for g in soc-brightkite socfb-Penn94; do
    curl -fsSL "https://nrvis.com/download/data/${g%-*}/$g.zip" -o "target/study/cache/$g.zip"
done
for study in diagnostics long exact; do
    python3 bench/rust/diagnose.py bench/rust/diagnostics --study "$study"
done
```

The checker validates each schedule, graph digest, witness, final answer, worker clique and sampled swap clique.
It checks each optimality claim independently of the reference target.
The `min_blockers` field gives the minimum number of conflicts over outside candidates in each run, in seed order.
For FRB it considers only unused groups.
Each record identifies the executable by SHA-256.

To repeat the trials, build the indicated revisions in separate checkouts with `make`.
Set `BASELINE` to the absolute path of the `3b1504d` executable and `EXACT` to the `62c7c81` executable.
Use the current runner for both revisions.

```sh
out=$(mktemp -d)
python3 bench/rust/diagnose.py "$out" --run "$BASELINE"
python3 bench/rust/diagnose.py "$out" --run "$BASELINE" --study long
python3 bench/rust/diagnose.py "$out" --run "$EXACT" --study exact
```
