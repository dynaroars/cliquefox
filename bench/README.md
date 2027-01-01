# Updating the CliqueFox results

The [static pages](../docs/) use the shared stylesheet at [ROARS](https://roars.dev/files/org.css).
See the [follow-up protocol](FRONTIER.md) for the 30-seed experiments and convergence plots.
The exporter generates `results.html` from the two verified CSV tables.
The [trial CSV](../docs/trials.csv) preserves the vertex IDs for all four solvers and the separate full-stage AMC comparison.

## Refresh CliqueFox on the same graphs

The 31 December dashboard uses CliqueFox commit `2d28777` with the original NuMVC, FastWClq, and AMC trials.
The selection, repeat, and worker tables describe the earlier build.
To refresh only CliqueFox, keep the original NPBench followup logs and run these commands from the repository root.

```sh
make -C cliquefox test
python3 bench/compare.py cliquefox
python3 bench/export.py --local-cliquefox
```

The default build now runs Rust.
To reproduce the published C++ runs, use the revision listed for each experiment in a separate checkout.
For the current Rust and frozen C++ comparison, use the [validation scripts](../rust/bench/validation/).

The runner pins each graph to its original CPU and stores the five trials under `../npbench/build/followup/cliquefox/<binary SHA-256>/`.
The exporter checks every witness and requires the same graph digest, seeds, and CPU for each solver.
Use `--local-cliquefox` again when rechecking this snapshot.
Without the flag, the exporter uses the original paired trials.

The [audit comparison](../docs/audit.csv) records a separate experiment with commits `e311c42` and `2d28777`.
Both builds used one worker and one second per trial.
The main comparison used seeds 92133, 92137, and 92141 on all 121 graphs.
We repeated the two graphs with a loss using 12 fresh seeds from 99441 through 99485 in steps of four.
The elapsed columns report wall time in seconds on a shared host.

## Collect a snapshot

Use Linux, Python 3, GCC, and a sibling checkout of [NPBench](https://github.com/dynaroars/npbench) with the portfolio and followup scripts.
The runner resumes completed graphs in `../npbench/build/followup`.
Move the previous run directory aside before collecting a new snapshot so cached scores do not mix builds.
The example uses the original machine's CPU assignments.
Choose disjoint physical cores available on the new host.

From the solver repository root, run the following commands.

```sh
make -C ../npbench/solvers cliquefox
python3 ../npbench/solvers/build_numvc.py
python3 ../npbench/solvers/followup.py paired --cpus 0,2,4,6,8,10,12,14
python3 ../npbench/solvers/followup.py workers --cpus 16,17,18,19,20,21,22,23
python3 ../npbench/solvers/followup.py summarize
python3 ../npbench/solvers/followup.py repeat --cpus 0,2,4,6,8,10,12,14
```

Review the new CSVs in NPBench's `build/followup/` and copy `selection.csv`, `workers.csv`, and `repeat.csv` to its `reports/` together when ready.
For the current snapshot, the first two groups ran concurrently on disjoint cores.

```sh
python3 bench/compare.py amc
python3 bench/compare.py fast
python3 bench/compare.py native
python3 bench/export.py
```

The AMC adapter compiles a temporary copy with solution output after initialization and each completed stage.
It converts the normalized graph to binary DIMACS and changes AMC's zero-based vertex IDs to one-based IDs in the results.
The native comparison runs the original source without checkpoints on six brock graphs.
It allows 60 seconds to finish all 25 stages.

The FastWClq adapter downloads [version 2.0](https://lcs.ios.ac.cn/~caisw/CLQ.html), checks its archive digest, and adds witness output to a private build.
It assigns weight one to each vertex and uses sampling limits 4 and 64 from [Cai and Lin](https://www.dcs.gla.ac.uk/~pat/maxWeightClique/papers/ijcai16-CR.pdf).
Both timed adapters retain the latest completed output within one second.
The native trials have a separate label and never enter the one-second medians.

## Verify and review

Run `python3 bench/export.py` again to recheck all vertex lists, normalized graph hashes, seeds, and CPU assignments against NPBench.
The exporter regenerates the downloadable tables and browser data.
It leaves the dated study text unchanged.
Update the date, machine, studies, and literature in `docs/index.html` when the underlying experiments change.
Review the diff of `docs/results.csv` to compare snapshots.

Open `docs/index.html` or run `python3 -m http.server 8000 --directory docs`.
Check the target counts, seed tables, and downloads at desktop and phone widths.
The pages use [org.css](https://roars.dev/files/org.css) and remain readable without a network connection.
