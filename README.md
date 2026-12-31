# Maximum clique

[Benchmark website](docs/index.html) · [Median scores](docs/results.csv) · [Verified cliques](docs/trials.csv) · [Refresh the results](bench/README.md)

Open `docs/index.html` directly or serve `docs/` as a static site.
The dashboard compares CliqueFox, NuMVC, FastWClq, and AMC on NPBench graphs.
Select a graph to inspect the five seeds, reference status, and original data source.

## Survey draft

[The Maximum Clique Problem](survey/survey.pdf) reviews algorithms, benchmark collections, competitions, and the evidence behind published results.
The [source and reproduction notes](survey/) include an independent check of the published `frb100-40` certificate.

## AMC

**AMC** implements a parallel Ant-based algorithm to find a maximum clique from a given graph. It can be used with a compiler (e.g. GCC) that supports OpenMP for parallelism.

## [CliqueFox](cliquefox/)

CliqueFox searches for a maximum clique.
It reads an ASCII DIMACS graph and returns a feasible solution in JSON without proving optimality.

```sh
make -C cliquefox
cliquefox/cliquefox graph.dimacs --time 10 --seed 42 --threads 4
```

Use `cliquefox/cliquefox --help` for search options.

Use `--diagnostics` to write one JSON record per worker to standard error after the search.
Each record includes the zero-based worker ID, its final clique (one-based vertex IDs), and a list of local improvements and imports with elapsed seconds.
The initial singleton may have no event.
Use `--trace` for global improvements, or combine both flags and distinguish worker records by the `worker` field.
Standard error also includes plain text summaries.
The reader accepts both `p edge` and `p col` headers.

The `samples` array records a worker's current vertex set at up to nine points, from 10% through 90% of the time budget.
Each sample includes the decile, elapsed time, search phase, and one-based vertex IDs.
A worker can miss a sample while reading the graph or initializing a phase.
During `swap` the set is a clique.
During `repair` it may contain conflicting vertices.
Use the worker's `vertices` field for its final feasible solution.

## Requires
* C++ Compiler

## Compile and Run
```
$ cd src
$ make

# run the program ../examples/brock200_1.clq.b with seed 1
$ ./amc  ../examples/brock200_1.clq.b 1
nthreads: 1 cliq_siz: 19 vertices: 200 edges: 14834 clique: (58,7,102,57,31,143,121,61,126,103,187,21,56,37,45,9,124,106,42) seed: 1
```

## Miscs
You might also be interested in

* **Benchmark graphs**: [https://github.com/dynaroars/npbench/](https://github.com/dynaroars/npbench/)
* **[Converter](https://github.com/dynaroars/npbench/tree/master/instances/converter)**: convert from DIMACS binary to ASCII and vice versa

## Publications
   * Bui, T., T. Nguyen, and J. Rizzo, “Parallel Shared Memory Strategies for Ant-Based Optimization Algorithms”, Genetic and Evolutionary Computation Conference (GECCO), 2009
