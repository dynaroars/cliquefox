# CPU, GPU and hybrid search on 121 graphs

Hybrid search reached the target on two or more seeds for 116 of 121 graphs, compared with 113 for 16 CPU workers and 107 for the GPU alone.
Against CPU16, hybrid search found a larger clique on nine graph-seed pairs, tied on 351 and lost on three.
We checked all 1,212 final answers, 15,230 improving cliques and 450 optimality proofs, counting the extra cooperative trials.

| Configuration | Majority / 121 | Hits / 363 | Proven / 363 | Median first clique | Mean time to target |
| --- | ---: | ---: | ---: | ---: | ---: |
| CPU16 | 113 | 340 | 115 | 2.7 ms | 95.7 ms |
| CUDA | 107 | 323 | 108 | 219.9 ms | 328.9 ms |
| Hybrid | 116 | 347 | 122 | 3.3 ms | 82.4 ms |

A hit means a clique reached the reference target within one second.
The mean charges one second per miss.
The proof count includes only answers with independently verified upper bounds.
The [summary](summary.csv) gives each graph's median clique sizes and hits.
The [archive](timed.jsonl.gz) includes the vertices and timestamps.

## Where the GPU helped

Seven hybrid wins came on BHOSLIB graphs.
The other two came on `C4000.5`, where hybrid and CUDA reached 18 on all three seeds while CPU16 reached 18 once.
CPU16 won twice on `keller6` and once on `C2000.9`.
Across the 80 graphs outside BHOSLIB, CPU16 and hybrid each recorded 234 hits in 240 trials.

The CPU workers found the final hybrid clique before GPU setup finished in at least 340 trials.
They proved optimality before the first batch in 107 trials.
In 233 other trials the last improvement preceded the recorded setup time.
All nine wins over CPU16 came after setup.
The trace does not identify the worker that published each improvement, so some wins could have come from CPU workers.

The grouped kernel ran on all 41 BHOSLIB graphs and on `hamming10-4`.
The dense kernel ran on the other 79 graphs.
On `hamming10-4`, the GPU returned 32 on every seed, whereas CPU16 and hybrid returned 40.
On the dense kernel, CUDA alone missed all three targets on each of `MANN_a45`, `MANN_a81` and `brock800_2` that CPU16 and hybrid reached on every seed.

## Does sharing assignments help?

We tested cooperative search separately on the 41 BHOSLIB graphs.
It reached 105 of 123 targets, compared with 108 for independent CUDA, 106 for CPU16 and 113 for hybrid search.
Against independent CUDA it tied 120 times and lost three times.
The losses occurred on `frb53-24-1`, `frb56-25-2` and `frb59-26-1`.
We kept independent restarts as the default.
Three seeds per graph give limited evidence about small differences.

## Longer runs on the two hardest graphs

We ran one 600-second hybrid search per graph and scored the same trace at each cutoff.
The [long traces](long.json) include the final vertex lists, all improvements, executable hashes and GPU batch counts.
The two processes used 16 physical cores each and ran separately.
We checked all 3,160 edges of the 80-vertex clique and all 4,753 edges of the 98-vertex clique.

| Graph | Seed | 1 s | 10 s | 60 s | 300 s | 600 s | Target |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `C2000.9` | 870201 | 77 | 78 | 79 | 79 | 80 | 80 |
| `frb100-40` | 870101 | 97 | 97 | 98 | 98 | 98 | 100 |

On `C2000.9`, the hybrid solver reached 79 in 20.19 s and 80 in 472.64 s.
The reference value of 80 is a lower bound.
The solver returned a heuristic answer and we have no proof that 80 is optimal.

On `frb100-40`, the cooperative hybrid solver reached 98 in 18.55 s.
The remaining 581 s produced no larger clique.
The GPU ran 11,447 batches.
This trial used the earlier cooperative prototype before integration of the dense kernel and the shared batch timer.
We compiled the integrated version on the same machine at low priority during part of this run.
The other long trial and all one-second comparisons used the integrated executable.
One seed per graph and no worker identifiers in the traces limit what we can infer about repeatability or the source of these gains.
The reproduction commands below use the integrated executable for both long trials.

## Search methods

[Both kernels](../../../src/groups/search.cu) assign one search to a 32-thread warp.
The GPU runs 2,048 searches in a batch, each with at most 8,192 local search steps.
The host checks candidate improvements against the original graph.
A full assignment in an independent-set partition gives a matching upper bound.
The dense GPU search reports feasible cliques without claiming a proof.

On grouped graphs the default kernel starts every search from scratch.
In cooperative mode, the host selects the eight assignments with the fewest conflicts in the latest batch and sends them back to the GPU.
Half the warps still start fresh.
A quarter inherit a cyclic segment of one parent and a quarter take the final fourth of that segment from a second parent.
Each warp rebuilds the remaining groups by minimizing conflicts before repairing the complete assignment.
After an improvement in the minimum conflict count, a warp retains up to 95% of its groups.
Each batch without improvement lowers that fraction by five percentage points.
After eight such batches all warps restart.

The dense kernel stores one membership bit and a 12-bit count per vertex.
For an outside vertex, the count gives the number of clique members that block its insertion.
Each GPU thread updates 64 counts at once by adding or subtracting a mask of nonneighbors across the 12 bit planes.
The search adds a vertex with count zero when possible.
Otherwise it exchanges a vertex with its only blocker or removes a member if no exchange is available.
Every 64th step, a search that cannot grow drops a member.
The vertex removed on the previous step is ineligible for immediate reinsertion.

## Protocol

We used Taco's i9-12900KF and GeForce RTX 3080 Ti.
Each match paired a graph with one of three new seeds, 871001, 871033 and 871065.
We spaced the seeds by 32 because each CPU worker adds its index to the seed.
We randomized graph order for each seed and configuration order within each match.
All configurations ran sequentially, with one second each including file input, graph analysis and GPU setup.
The runner checked for other GPU clients before and after each match.
A client that starts and stops during a match can escape these checks.

| Configuration | CPU allocation | Device search | Graphs |
| --- | --- | --- | ---: |
| CPU16 | 16 workers on 16 physical cores | None | 121 |
| CUDA | One host thread on core 0 | Independent | 121 |
| Hybrid | One host thread and 15 CPU workers on the same 16 cores | Independent | 121 |
| Cooperative | One host thread on core 0 | Shared assignments | 41 |

These allocations compare configurations with different hardware costs.
We score the largest clique with a solver timestamp at or before the cutoff.
The [external comparison](../external/) instead times complete reports at the parent process.
The hybrid configuration shares a clique and a stop signal across workers.
CPU workers can finish before CUDA setup ends.
A hybrid hit therefore does not establish which worker found the clique.

## Reproduction

Set `GRAPHS` to the normalized NPBench directory if it differs from `../npbench/build/graphs`.
The [checker](../portfolio.py) reconstructs the schedule and checks graph hashes, increasing clique sizes, every edge of each improving clique, final answers and proof labels.
Verify the archive on a CPU from the repository root.

```sh
python3 bench/rust/portfolio.py
```

To run new trials use an idle GPU, the same CPU numbering, and fresh output directories under `target/portfolio` and `target/long`.
The runner resumes complete matches.

```sh
CLIQUEFOX_NVCC=nvcc RUSTFLAGS="-C target-cpu=native" cargo build --locked --release --features cuda
python3 bench/rust/portfolio.py run
python3 bench/rust/portfolio.py long
```
