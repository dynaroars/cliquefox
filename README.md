# CliqueFox

[CliqueFox](src/) searches an ASCII DIMACS graph for a maximum clique and returns a feasible clique in JSON.
It reports `"status":"optimal"` (with `proven=<reason>` on standard error) when it proves optimality via a trivial graph case, a degree bound, bipartite matching on the complement, an independent-set partition, core peeling or optional branch and bound.
Otherwise it reports `"status":"heuristic"`.
A declared edge count that differs from the number of edge records triggers a warning and suppresses the optimality claim.
The count includes self-loops and duplicates, which the search ignores.
The default solver uses Rust 2024 and the standard library.
Build with Cargo and Make from the repository root.

```sh
make
target/release/cliquefox graph.dimacs --time 10 --seed 42 --threads 4
```

You can also run `cargo build --release` from the repository root.
By default the Makefile optimizes for the local CPU.
Use `make RUSTFLAGS=` for a portable build or `make test` to run the Rust and Python tests.
See the [matched comparison and stability tests](bench/rust/validation/) for the measurements behind the switch.

Use `target/release/cliquefox --help` for search options.
The time limit includes reading the input and is approximate.
If reading exhausts the budget, bitset workers can still make a descending-degree greedy pass.
Sparse initialization tries a greedy start and checks the deadline every 32 selected vertices.
Reading, initialization and the first peeling pass can finish after the deadline.

### CUDA and hybrid search

Use `--cuda` on graphs with at most 4,096 vertices.
This optional build requires the NVIDIA driver and a GPU with compute capability 8.0 or higher.
The default build keeps using the CPU.
Set `CLIQUEFOX_NVCC` at build time to compile the kernel once and embed PTX in the executable.
If you omit it, the executable compiles the kernel on startup using CUDA 12 NVRTC on the shared library path.

```sh
export CLIQUEFOX_NVCC=nvcc
RUSTFLAGS="-C target-cpu=native" cargo build --locked --release --features cuda
target/release/cliquefox frb59-26-2.dimacs 2 7001 --cuda --trace
target/release/cliquefox frb59-26-2.dimacs 2 7001 --cuda --threads 16 --trace
target/release/cliquefox frb100-40.dimacs 10 7001 --cuda --mode cooperative
target/release/cliquefox C2000.9.dimacs 10 7001 --cuda --threads 16
```

The [CUDA kernels](src/groups/search.cu) run 2,048 searches per batch on device 0.
When CliqueFox detects independent groups, each warp tries to select one vertex per group.
With `--mode cooperative`, half the warps can reuse parts of the previous batch's eight assignments with the fewest conflicts.
The other half start fresh.
This experimental mode requires groups.

For other nontrivial graphs, each warp grows a clique, exchanges a vertex with its only blocker, or drops a vertex and tries again.
Rust checks GPU improvements against the original graph before publication.
Empty, edgeless and complete graphs use their CPU proofs.
The time limit includes input, CUDA setup and any runtime compilation.
If no worker produces a clique before the budget expires, CUDA search reports an error.
Use `--cuda` without `--exact` or `--diagnostics`.

With `--cuda --threads 16`, one thread drives the GPU and 15 CPU workers search concurrently.
All workers share the best clique and stop when a worker proves optimality.
In a [one-second comparison across 121 graphs](bench/rust/portfolio/), hybrid search hit the target on at least two of three seeds for 116 graphs.
CPU16 did so for 113 graphs and CUDA alone for 107.
On BHOSLIB, sharing assignments tied independent GPU search in 120 pairs and lost three.

In [two separate ten-minute hybrid runs](bench/rust/portfolio/#longer-runs-on-the-two-hardest-graphs), CliqueFox found a clique of size 80 on `C2000.9` and 98 on `frb100-40`.
Both answers are lower bounds.

On [12 hard BHOSLIB graphs](bench/rust/acceleration/), hybrid search proved optimality in 54 of 60 two-second runs, compared with 45 for 16 CPU workers.
With [ten seconds per run on all 41 BHOSLIB graphs](bench/rust/acceleration-10s/), CUDA alone proved optimality in 200 of 205 runs.
All five misses were on `frb100-40`.

### Optional exact search

Use `--exact` to try to prove the best clique optimal within the same time budget.

```sh
target/release/cliquefox graph.dimacs --time 10 --threads 4 --exact --trace
```

Worker zero spends half its remaining budget on the heuristic, then switches to branch and bound.
Other workers continue heuristic search and share improvements.
The [exact search](src/exact.rs) greedily colors the candidates at each branch.
A clique can contain at most one vertex of each color, so a branch can stop when its color count rules out an improvement.
On large sparse cores the worker repeats peeling and searches the later neighbors of each surviving vertex.

Completing the search yields `proven=branch-bound`.
If the deadline or the 64 MiB limit on stacked candidate lists interrupts the search, the solver keeps its best clique and reports `heuristic` unless another method proves optimality.
The limit covers those lists alone.

### Heuristic search

CliqueFox defaults to `--mode auto`.
To detect a partition, CliqueFox first checks consecutive vertices for equal-sized independent groups, then tries to recover them from the edges if the vertex order has changed.
When it finds such a partition with few constraints between groups, each worker searches for a compatible choice from every group.
This search follows [Rosin’s ULSA](https://arxiv.org/abs/1411.7480) and maintains conflict counts for candidate vertices as assignments change.
A worker reports only conflict-free subsets and can stop the portfolio when it finds a clique with one vertex per group.

For very dense graphs, CliqueFox also checks whether the complement consists of disjoint triangles linked to an independent set of core vertices.
When every triangle has three distinct anchors and each triangle vertex has exactly one external neighbor, CliqueFox searches the core for subsets that contain no full anchor triple.
It adds one compatible vertex per triangle to reconstruct a clique.

On fairly regular graphs of moderate density, automatic mode can rank vertices by how few neighbors they share with adjacent vertices relative to their degrees.
When the ranking is available, the search alternates between growth based on low overlap, degree, and penalties.
The ranking uses only the graph and takes at most about one eighth of the remaining search budget.
On dense graphs, CliqueFox can repair conflicts between selected vertices using a complement graph shared across repair workers.
Repair workers check the complement once per search.
If the complement is bipartite with at most six times as many edges as vertices, maximum matching recovers a maximum clique when time permits.
Before repair starts on graphs below 0.85 density, it spends at most 50 ms (or a fifth of the remaining budget) in feasible swap search, then initializes repair with a minimum-residual-complement-degree greedy pass when starting from a small clique.

### Large graphs

Through 4,096 vertices CliqueFox stores the graph as bitsets.
Above that threshold it compares the bitset matrix size (`8 * n * ceil(n / 64)` bytes) with the storage for two 32-bit neighbors per declared edge.
It uses bitsets if the matrix fits in 128 MiB and takes at most as much space as those neighbors.
This cap applies only to the matrix.
Large bitset graphs start with a greedy clique and use bitset swaps.
When the missing edges form a matching, the greedy pass takes one endpoint per pair and every unpaired vertex, proving optimality.

For other large graphs, CliqueFox uses compressed sparse row (CSR) storage, computes an initial greedy clique, and iteratively peels vertices with residual degree below its size.
If the residual core is empty, the clique is optimal (`proven=core-peeling`).
If the residual core has at most 4,096 vertices, CliqueFox hands it off to the dense solver while mapping all vertex IDs back to the original graph.
Larger cores use multi-worker sparse local search with periodic peeling checks.
A cooperative or adaptive worker that imports a larger clique drops one member and grows from the remaining vertices.
An improvement over the initial clique must lie entirely in the core.

### Workers and diagnostics

Outside the two structural searches, automatic mode reserves the last worker for fresh starts when at least two workers are available.
This worker runs the swap search without weighted repair.
It shares improvements without importing other workers' cliques.
Use `--mode fresh` to run this strategy alone or on multiple independent workers.
Use `--mode cooperative` to select the previous default.

Use `--diagnostics` to write one JSON record per worker to standard error after the search.
Each record includes the zero-based worker ID, a `fresh` flag, its final clique (one-based vertex IDs), and a list of local improvements and imports with elapsed seconds.
On sparse inputs, each worker starts its history with the initial greedy clique, including when a smaller core goes to the bitset solver.
Use `--trace` for global improvements, or combine both flags and distinguish worker records by the `worker` field.
Each improvement includes a zero-based `publisher` and a `source`.
The CPU portfolio uses `cpu`, and sparse preprocessing uses `preprocess` with a null publisher.
In CUDA runs thread zero publishes `cuda-dense`, `cuda-grouped` or `cuda-rescue`.
Grouped results include host extraction, and `cuda-rescue` means the host's two-move repair succeeded.
These fields identify the publishing path, which may have used information shared by other workers.
Standard error also includes plain text summaries.
The reader accepts both `p edge` and `p col` headers.

The `samples` array records a worker's current vertex set at up to nine points, from 10% through 90% of the time budget.
Each sample includes the decile, elapsed time, search phase, and one-based vertex IDs.
A worker can miss a sample while reading the graph or initializing a phase.
During `swap` the set is a clique.
During `repair` it may contain conflicting vertices.
Use the worker's `vertices` field for its final feasible solution.

## Frozen C++ reference

We keep the [C++ sources](legacy/cliquefox/) at `e233438` for regression tests and comparisons.
Run `make reference` to build `legacy/cliquefox/cliquefox-cpp` and `make test-reference` to run its CLI tests.
These commands use C++23 and leave the Rust executable in place.
For a portable reference build, run `make -B reference CXXFLAGS="-O3 -std=c++23 -Wall -Wextra"`.
NPBench builds the [Rust solver](src/) with Cargo.

## Benchmarks

The [one-second comparison](bench/rust/external/) evaluates the default Rust solver against NuMVC, CHILS, StableSolver, FastWClq and AMC on 121 NPBench graphs.
The dashboard below preserves the earlier C++ results.

[Benchmark website](https://roars.dev/cliquefox/) · [Results](https://roars.dev/cliquefox/results.html) · [Median scores](docs/results.csv) · [Verified cliques](docs/trials.csv) · [Refresh the results](bench/README.md)

Open `docs/index.html` directly or serve `docs/` as a static site.
The results page compares CliqueFox, NuMVC, FastWClq, and AMC on NPBench graphs.
Open a graph on the results page to inspect the five seeds, reference status, and original data source.

## CliqueFox paper

[Structure-Aware Local Search for Maximum Clique](paper/cliquefox.pdf) describes the search procedures and the paired audit of the two solver revisions.
See the [Typst source](paper/) and [follow-up experiments](bench/FRONTIER.md).

## Survey draft

[The Maximum Clique Problem](survey/survey.pdf) reviews algorithms, benchmark collections, competitions, and the evidence behind published results.
The [source and reproduction notes](survey/) include an independent check of the published `frb100-40` certificate.

## Research archive

The [original Rust comparison](bench/rust/validation/) uses Rust `0d34968` and C++ `e233438`.
The [replication on Prime](bench/rust/prime/) checks the updated solver against the same C++ reference.
The [Taco replication](bench/rust/taco/) repeats the matched comparison on the original host.
The [four-worker trials](bench/rust/diagnostics/) examine the remaining misses, sparse cooperation and optional exact search.
The [dashboard](docs/index.html) reports results for CliqueFox at `2d28777`.
The [paired audit](docs/audit.csv) compares that revision with `e311c42`.

The [multi-budget study](bench/STUDY.md) and [brock400 experiments](bench/MECHANISM.md) use `e311c42` and variants built from it.
The [development log](bench/FOXLOG.md) describes intermediate builds, including the experiments on shuffled vertex labels.
These historical results use different builds and budgets from the dashboard.

## Legacy AMC solver

[AMC](legacy/amc/) uses an ant-based algorithm for maximum clique and reads binary DIMACS graphs.
Run the included example from the repository root.

```sh
make -C legacy/amc
legacy/amc/amc legacy/amc/examples/brock200_1.clq.b 1
```

## Related resources
You might also be interested in

* **Benchmark graphs**: [https://github.com/dynaroars/npbench/](https://github.com/dynaroars/npbench/)
* **[Converter](https://github.com/dynaroars/npbench/tree/master/instances/converter)**: convert from DIMACS binary to ASCII and vice versa

## Publications
   * Bui, T., T. Nguyen, and J. Rizzo, “Parallel Shared Memory Strategies for Ant-Based Optimization Algorithms”, Genetic and Evolutionary Computation Conference (GECCO), 2009
