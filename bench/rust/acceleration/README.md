# CUDA and hybrid search on Taco

Hybrid search proved optimality in 54 of 60 runs.
It found a larger clique than CPU16 in 12 pairs, tied in 46 and lost two.
Against optimized CUDA alone it won seven pairs and tied 53.
We independently verified all 240 final answers, 1,886 improving cliques and 195 partition proofs.

| Configuration | Hits by 1 s | Hits by 2 s | Graphs with at least 3 hits in 5 | Median first clique | Mean time to target |
| --- | ---: | ---: | ---: | ---: | ---: |
| CPU16 | 30/60 | 45/60 | 9/12 | 18 ms | 1,011 ms |
| Pilot | 36/60 | 46/60 | 10/12 | 327 ms | 1,078 ms |
| CUDA | 36/60 | 50/60 | 11/12 | 235 ms | 917 ms |
| Hybrid | 43/60 | 54/60 | 11/12 | 18 ms | 727 ms |

Optimized CUDA beat the pilot on four pairs and tied it on 56.
On `frb100-40`, CUDA ran a median of 35 batches per trial, up from 16 for the pilot.
Both had a median clique size of 96 on this graph.
Hybrid search reached a median of 97, three short of the optimum.
Its only other miss was one seed on `frb50-23-3`.
The [ten-second follow-up](../acceleration-10s/) tests optimized CUDA alone on all 41 BHOSLIB graphs.

## What changed

The [kernel](../../../src/groups/search.cu) keeps each lane's conflict masks in registers.
A warp votes on which masks are nonzero and writes just those masks to a shared array.
Each lane scans that shorter array to score replacement vertices.
The kernel uses one shared row per warp, half the scratch space of the [pilot](../cuda/).
We compiled the kernel to PTX at build time to avoid invoking NVRTC in each new process.

The [host](../../../src/groups/cuda.rs) reconstructs eight assignments per batch and checks the GPU conflict counts.
If an assignment has one or two conflicts, the host tries the CPU solver's two-move repair before extracting a clique.
Every GPU improvement passes an adjacency check on the original graph.
In hybrid mode, the device thread and the CPU workers share the best clique and stop on a partition proof.
The searches run independently, so the GPU can start while CPU workers are already publishing improvements.

## Protocol

We reused the 12 BHOSLIB graphs selected for the [pilot](../cuda/).
This is a development set of hard grouped instances.
The results do not establish performance on general graphs.
We used fresh seeds 8101 through 8105 and randomized the order of graphs, seeds and configurations.
Each of the 60 matches ran all four configurations sequentially on Taco's i9-12900KF and GeForce RTX 3080 Ti.
We paused the separate ten-second tournament for the duration of this experiment.
The [runner](../acceleration.py) checked for other GPU clients before and after each match and repeated matches with contention detected at the end.
These checks can miss shorter jobs.

| Configuration | Host allocation | GPU |
| --- | --- | --- |
| Pilot | One performance core | Original kernel, runtime compilation |
| CUDA | One performance core | Optimized kernel, embedded PTX |
| CPU16 | Eight performance and eight efficiency cores | None |
| Hybrid | One GPU host thread and 15 CPU search workers on the same 16 cores | Optimized kernel, embedded PTX |

We used a two-second wall-clock budget from the start of the solver, including graph input, group detection and any CUDA setup.
We counted the largest clique with a solver trace timestamp at or before the cutoff.
A hit means the clique reached the reference target.
One-second results use prefixes of those same traces.
The mean time to target charges two seconds for each miss.
The [summary](summary.csv) reports median clique sizes and target hits per graph.
The [archive](timed.jsonl.gz) contains the binary and graph hashes, CPU assignments, flags, improving vertex lists and final answers.

## External CUDA check

We ran the exact [mcp-gpu solver](https://github.com/salvatore-dimartino/mcp-gpu/tree/62708c588219cc4d176ef55bbce9e5a21ad8c6d2) once per graph using its default block search and San Segundo coloring.
It completed the `brock200_1` control and reported 21.
It launched its search kernel and timed out on all 12 hard graphs and on `frb30-15-1`.
The [completion log](mcp.csv) records the input hashes and outcomes.
An unfinished exact search can find cliques before it reports the optimum.
The solver prints final vertex IDs in its reduced graph, so these observations measure completion only and do not enter the verified comparison.

We used the upstream converter on each normalized edge list with zero-based endpoints and no header.
Conversion preceded timing.
We ran the executable on CPU 22 with `OMP_NUM_THREADS=1` and a two-second external timeout, including launch and binary input.
This separate check ran after the 16-core window, when the ten-second tournament had resumed.
We compiled with CUDA 12.8, C++20, `-O3 -arch=sm_86 -Xcompiler -fopenmp -lgomp -include cstdint`.
To build against Debian 13's math headers we added `noexcept` to the four `sinpi`, `cospi`, `sinpif` and `cospif` declarations in a private copy of the toolkit.

```sh
awk '$1 == "e" {print $2-1, $3-1}' graph.dimacs >graph.txt
./mcp -m convert -g graph.txt -r graph.bel
OMP_NUM_THREADS=1 timeout 2 taskset -c 22 stdbuf -oL ./mcp -m mcp-eval -d 0 -g graph.bel -c psanse
```

## Reproduction

Use the normalized NPBench graphs in `../npbench/build/graphs` or set `GRAPHS`.
To verify the archived data, run the following command from the repository root.

```sh
python3 bench/rust/acceleration.py
```

For fresh measurements, use the same CPU numbering, CUDA device 0 and a separate copy of the original pilot binary.
The original pilot needs CUDA 12 NVRTC on the shared library path.
The optimized build used Rust 1.101.0 and CUDA 12.8.
The runner resumes matches from `target/acceleration/raw/`, so start with a clean directory for a different build.

```sh
CLIQUEFOX_NVCC=nvcc RUSTFLAGS="-C target-cpu=native" cargo build --release --locked --features cuda
CUDA_PILOT="$HOME/cliquefox-rust/cuda-pilot/target/release/cliquefox" python3 bench/rust/acceleration.py run
```
