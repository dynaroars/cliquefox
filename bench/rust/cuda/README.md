# CUDA pilot on 12 BHOSLIB graphs

The [follow-up comparison](../acceleration/) evaluates the optimized kernel, 16 CPU workers and hybrid search.
This page records the initial CUDA implementation.

CUDA found and certified a maximum clique in 45 of 60 runs, compared with seven for one CPU worker.
In the 60 matched pairs, CUDA found a larger clique 41 times, tied 14 times and lost five times.
We checked all 120 final answers, 834 improving cliques and 52 partition proofs on Taco and again on the local host.

| Result | One CPU worker | CUDA |
| --- | ---: | ---: |
| Target reached by one second in a two-second run | 3/60 | 23/60 |
| Target reached by two seconds | 7/60 | 45/60 |
| Graphs reaching the target on at least three seeds | 2/12 | 9/12 |
| Median time to first reported clique | 18 ms | 548 ms |

CUDA reached 59 on `frb59-26-2` in two runs and 58 in the other three.
On `frb100-40`, neither configuration reached 100.
The CPU median was 96 and the CUDA median was 95.
The median time to first clique includes startup, input and search through the first improvement.
The one-second counts use intermediate results from the same runs.

## Comparison

We selected the 12 `frb` graphs where single-worker CliqueFox missed the target on a majority of seeds in the [one-second comparison](../external/).
We used some of these graphs to develop the CUDA search, then ran five fresh seeds per graph, 7001 through 7005.
The [runner](../cuda.py) randomized the order of the 60 matches and the order of the two configurations within each match.
Each process had two seconds, including graph reading, group detection and any CUDA initialization and runtime compilation.
We scored the largest verified clique in the solver's trace at or before two seconds.
A hit means the clique reaches the reference target.
The [checker](../report.py) rechecks every improvement against the input graph and validates partition proofs independently.

We used one Rust release binary compiled for Taco's Intel Core i9-12900KF with Rust 1.101.0.
The CPU configuration used one grouped search worker.
The CUDA configuration used an NVIDIA GeForce RTX 3080 Ti with 12 GiB of memory and NVRTC 12.8.
We pinned both processes to logical CPU 22, an efficiency core, while the separate ten-second comparison ran on seven performance cores.
The configurations differ in search policy and hardware.
These selected instances and timings cannot establish a general speedup over multicore CliqueFox.

## Implementation

The [Rust host](../../../src/groups/cuda.rs) reuses the CPU solver's independent groups.
The [kernel](../../../src/groups/search.cu) assigns one warp of 32 threads to each search.
Each batch starts 2,048 searches with a randomized greedy assignment and allows up to 8,192 repair steps per search.
Threads evaluate replacement vertices in parallel.
When the first repair would increase the conflict count, the warp also tries the opposite endpoint of a conflict.
The host reconstructs the conflicts for the eight best assignments per batch, extracts cliques and checks every improving clique.
A clique with one vertex from each independent group certifies optimality.

## Reproduction

From the repository root, verify the [archived traces](timed.jsonl.gz) and [summary](summary.csv) using the normalized NPBench graphs.
Set `GRAPHS` if the files are outside `../npbench/build/graphs`.

```sh
python3 bench/rust/cuda.py
```

To repeat the experiment with current code on Taco, put CUDA 12 NVRTC on the shared library path.
The new kernel differs from the pilot.
The original executable remains at `~/cliquefox-rust/cuda-pilot/target/release/cliquefox` on Taco.
Use a clean `target/cuda-bench` directory for a new run.
The runner resumes completed matches and writes the new archive and summary there.

```sh
RUSTFLAGS="-C target-cpu=native" cargo build --locked --release --features cuda
cargo test --locked --features cuda cuda_group_boundaries -- --ignored
python3 bench/rust/cuda.py run
```
