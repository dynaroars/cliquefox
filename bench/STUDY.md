# Historical CliqueFox experiments

The runner pins CliqueFox to commit `e311c42` and builds each search variant from that revision.
The [initial results](initial.csv) contain the first completed 30-seed blocks, including the pilot and the component tests.
The full campaign was still running when we archived this subset.
The [dashboard](../docs/index.html) reports a later solver revision.

The study uses the 121 graph hashes and targets in the existing dashboard snapshot.
The experiment runner builds private copies of the solvers and leaves the production code unchanged.
Run the following commands from the repository root with the sibling NPBench checkout, its normalized graphs and complements, and its wall-clock NuMVC build.

```sh
python3 bench/study.py build
python3 bench/study.py ulsa
python3 bench/study.py probe
python3 bench/study.py pilot
python3 bench/study.py run
python3 bench/study_report.py --check > summary.csv
```

The runner stores per-trial JSON files under `../npbench/build/foxstudy`.
Use `python3 bench/study_report.py` during the run to see completed 30-seed blocks.
The check option revalidates the solver digests, input hashes and returned cliques, including partially completed blocks.
To resume an interrupted campaign with the same binaries, run only `python3 bench/study.py run`.
Use a fresh output directory for a new build and keep only one campaign running per directory.

## Main experiment

The main runs use the eight performance cores of the i7-13700, with one hardware thread per physical core.
Each graph has 30 starting seeds from 1001 to 1117 in steps of four, with randomized solver order within a seed.
Four-worker runs use the starting seed and the next three seeds.
Each budget of 1, 10, 60, 300 or 1800 seconds starts a fresh search because automatic mode changes its behavior at 30 seconds.
Reading the graph counts toward the budget, while preparing the complement and verifying the clique do not.
The two four-worker variants have the same wall time and four times the CPU allowance of serial variants.

| CSV name | Search |
| --- | --- |
| cliquefox | One worker in automatic mode |
| swap | Feasible search with weighted repair disabled |
| repair | Weighted repair from the initial singleton |
| numvc | NPBench's NuMVC on the complement |
| shared | Four workers in automatic mode |
| private | Same four worker profiles with incumbent exchange disabled |
| rosin | [Rosin's ULSA](https://chrisrosin.com/randomcsp/) on FRB graphs |
| plus | Independent implementation of the [ULSA+ operators](https://arxiv.org/html/2609.02804v1#S3.SS2) on Rosin's solver |

Both ULSA variants use the FRB variable groups and stop at a complete assignment.
They receive extra structure compared with the general graph solvers.
A timeout counts as a miss and has no clique size.
Use target hits for comparisons with these two variants.
The adapter fixes the printed vertex offsets for domains smaller than 40 and increases the conflict buffer for the 1,121 constraints of frb100-40.
The independent variant tests pairs every 512 updates and triples every 262,144 updates.
It selects the first strict minimum, retains the core update timestamps and tries eight endpoint samples before choosing a random third variable.
The original ULSA+ artifact was unavailable, so equivalence to that implementation remains unverified.

## Exploratory experiments

The probe and pilot use the eight efficiency cores with separate seed ranges.
Compare variants within each experiment.
The probe uses seeds 2001 through 2030 and the feasible search as its control.
Each variant disables one component on the two graphs selected for the largest earlier median gains.
The grow variant disables all swaps, no_pair disables two-for-one moves, and no_reseed disables restarting from part of the incumbent.
The no_penalty variant removes vertex penalties while preserving randomized restarts.
The no_diversify variant always uses the degree-based scoring rule for growth and swaps.
The pilot compares four solvers on frb45-21-2 with seeds 3001 through 3030.
The earlier five-seed experiment favored NuMVC on this graph.
These selected instances support exploratory comparisons only.
