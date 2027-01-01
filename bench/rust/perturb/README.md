# Does a learned endpoint order improve grouped search?

Standard Rust reached the target more often than either perturbation policy in both experiments.
We kept standard search as the default and removed the `--perturb` CLI flag from `master`; the experimental implementation is archived at tag `archive/research/perturb-rust` (`450c5a3`).
Each count covers 21 FRB graphs with ten fresh seeds per graph.

| Policy | [One second](summary.csv) | Mean time to target (ms) | [Two million steps](fixed/summary.csv) |
| --- | ---: | ---: | ---: |
| Standard | 80 | 724.57 | 56 |
| Random | 76 | 747.82 | 52 |
| Offline | 77 | 753.75 | 48 |

At one second, offline search returned a larger clique than standard search in 17 pairs, tied in 177 and lost in 16.
At equal step limits, the counts were 22, 155 and 33.
On `frb59-26-5` alone, standard reached the target in nine fixed-step runs and offline in three.

The differences are too small to establish a winner across graphs.
For each comparison, we computed the exact two-sided probability of an absolute hit difference at least as large under random label swaps.
We swapped all ten seeds on a graph together.
For offline versus standard, the p-values were 0.654 at one second and 0.439 at equal step limits.
For offline versus random, they were 1.000 and 0.627.
These exploratory tests use the same graph set and seeds under both limits.

## Policies

Standard search usually tries the older endpoint of a conflicting pair first.
Every 64 steps, if the best clique has not grown for at least 512 steps and the second endpoint was not the last group changed, the experimental policies may reverse that order.
The random control flips a coin using a separate copy of the worker's random generator advanced once after initialization.
The offline policy uses the [frozen training table](https://github.com/dynaroars/cliquefox/blob/de121f759684f8713149b643d09f59bac5e625e8/bench/perturb/training.csv) from the C++ experiment.
Training rewarded a drop in conflicts within 16 moves.
We did not retrain on FRB graphs.

The table reverses the order in six of 16 contexts.
Below 0.89 density, it reverses when there are more than four conflicts.
At higher densities, it reverses when there are at most four conflicts and the second endpoint changed fewer than 16 steps ago.
Both values of the degree comparison give the same action in every context.

## Protocol and checks

We used Rust 1.100.1 with the native release build on a shared Intel Core i7-13700.
For each graph and seed from 963101 through 963110, we shuffled the three policies and ran them sequentially on the same logical CPU.
Four such sets ran concurrently on CPUs 3, 5, 7 and 11.
Other jobs shared the physical cores, so timings depend on machine load.
Each run used one worker in automatic mode and selected grouped search.

The [timed archive](timed.jsonl.gz) counts the first trace event reaching the target within one second, including input.
Each miss costs one second in the mean.
The [fixed-step archive](fixed/timed.jsonl.gz) uses the existing [instrumented build](../coverage/work.py) with a 15-second safety limit.
We required two million iterations or an earlier solution reaching the target.
The verifier checked all 1,260 answers and 14,707 improving cliques against the normalized graphs.
On seed 963101, both policies matched the C++ experiment on all 21 graphs through 8,192 steps or earlier termination.
We compared move fingerprints, final generator states, improving cliques and final answers.

## Reproduce

From the repository root, use the sibling NPBench checkout or set `GRAPHS` to the directory of normalized DIMACS files.
Verifying the archived results works directly on `master`.
Rerunning `perturb_replay.py` or collecting fresh runs requires checking out `archive/research/perturb-rust` (`450c5a3`), plus GCC and commit `de121f7` from `archive/research/perturb` for the replay.

```sh
python3 bench/rust/perturb.py
python3 bench/rust/perturb.py --fixed
```

To repeat the replay or collect fresh results on Linux with the CPU IDs above, check out `archive/research/perturb-rust` in a separate worktree and use separate output directories.

```sh
make
python3 bench/rust/perturb_replay.py
out=$(mktemp -d)
BENCH_DIR="$out/timed" python3 bench/rust/perturb.py --run
BENCH_DIR="$out/fixed" python3 bench/rust/perturb.py --run --fixed
```
