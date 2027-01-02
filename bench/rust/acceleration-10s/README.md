# Ten-second CUDA runs on all 41 BHOSLIB graphs

CUDA proved optimality in 200 of 205 runs.
It reached the target on all five seeds for 40 of the 41 graphs.
On `frb100-40`, the five cliques had sizes 96, 96, 96, 97 and 96 in seed order, short of the target of 100.
We verified all 205 final answers and 306 improvements.

| Elapsed time | Runs at the target |
| ---: | ---: |
| 1 s | 185/205 |
| 2 s | 196/205 |
| 5 s | 198/205 |
| 10 s | 200/205 |

Each row uses the same 205 traces.
The median time to the first clique was 282 ms.

## Protocol

We ran the optimized CUDA configuration from the [matched comparison](../acceleration/) on every `frb` graph in the [reference table](../../../docs/results.csv) with seeds 101 through 105.
This extends coverage beyond the 12 graphs used to develop the kernel.
The GPU was Taco's GeForce RTX 3080 Ti.
We pinned the single host thread to CPU 22, an efficiency core outside the ongoing CPU tournament.
Each process had ten seconds, including graph reading and CUDA initialization.
The [runner](../acceleration.py) checked for other GPU clients before and after each run and repeated any run with a client detected at the end.
The measurements describe this host and workload.

We scored improvements by their timestamps in the solver trace.
The [summary](summary.csv) reports each graph's median size and number of target hits.
The [archive](timed.jsonl.gz) contains vertex lists and proof labels.
The checker verifies every improving clique, checks each partition and compares the recomputed summary with the archive.

## Longer run on the remaining graph

We ran one [60-second hybrid trial](hybrid-60s.json) on `frb100-40` with seed 9001.
The solver reached 97 vertices after 198 ms, before CUDA setup finished at 535 ms.
The GPU completed 1,216 batches, and neither search found a larger clique.
We verified all 19 improvements.
The trial used one GPU host thread and seven CPU workers on efficiency cores 16 through 23 while the CPU tournament ran on separate cores.
We excluded this trial from the table above.

## Trying a cooldown on `frb100-40`

We tested whether avoiding recently changed groups helps the GPU escape local minima.
The current kernel excludes only the last group.
The experimental kernels also give lower priority to groups changed fewer than 3, 6, 10 or 16 steps ago.
Each lane recorded the last change step for its groups and set bit 23 of the random selection key for those still on cooldown.
The warp still considers those groups if all eligible groups are on cooldown.

We ran each variant for three seconds with CPU 22 driving the GPU and randomized the order within each seed.
The [trial data](cooldown.csv) use 1 for the current kernel.
The last three columns count trajectories whose best assignment had at most 5, 6 or 7 conflicts.
The checker verified every improving clique during the experiment.

On seeds 9201 through 9205, a ten-step cooldown reached 97 three times, more often than any other setting.
We compared it with the current kernel on ten fresh seeds, 9301 through 9310.
The cooldown reached 97 in three trials and the current kernel did so in one.
Both reached a median of 96 vertices.
The cooldown reduced the median number of batches from 52 to 48.
We kept the current kernel because the small sample on a single graph gives little evidence that the change would help across the suite.

## Reproduction

Set `GRAPHS` to the normalized NPBench directory if needed.
The first command verifies the archive without a GPU.
The remaining commands start a new experiment with the same CUDA build and CPU numbering as the [two-second comparison](../acceleration/).

```sh
CUDA_SWEEP=1 python3 bench/rust/acceleration.py
CLIQUEFOX_NVCC=nvcc RUSTFLAGS="-C target-cpu=native" cargo build --release --locked --features cuda
CUDA_SWEEP=1 python3 bench/rust/acceleration.py run
taskset -c 16-23 target/release/cliquefox "$GRAPHS/frb100-40.dimacs" 60 9001 --cuda --threads 8 --trace
```

The runner resumes complete trials under `target/acceleration-10s/raw/`.
Use a clean output directory when changing builds.
