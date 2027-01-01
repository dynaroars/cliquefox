# Learning when to change a grouped search move

CliqueFox normally considers the older endpoint of a conflict first.
After 512 steps without a larger clique, the experiment can reverse that order every 64 steps if the other endpoint was not the last group changed.
The search can still evaluate both endpoints.
The reward is one if the number of conflicts drops below its value at the decision within the next 16 moves.

The random control flips a coin at each eligible decision.
The online policy uses an upper confidence bound to choose between the two orders.
The contextual policy keeps separate counts for 16 combinations of graph density, current conflicts, recency of the second endpoint and relative group degree.
The offline policy uses the same contexts and freezes the choice before evaluation.

We generated 2,048 graphs with 44 to 68 groups, 20 to 29 vertices per group and a planted clique.
Random exploration for up to 8,192 moves per graph yielded 115,545 completed decisions.
We used the order with the higher empirical reward in each context with at least 100 observations per action.
We kept the standard order in the four contexts with fewer samples.
The resulting table selects the reverse order in six contexts.
The training code reads no benchmark data.

## Evaluation

The pilot uses the 14 FRB instances in the hard set from `bench/frontier.py`.
The replication uses ten fresh seeds per graph and adds seven FRB instances from the same size families.
Each solver ran with one worker for up to one second on a shared machine.
We randomized solver order within each graph and seed pair and pinned all five runs to the same logical CPU.
The solver receives the graph, seed, time limit and worker count.
Only the evaluation code reads the target.

Each summary counts wins and losses by clique size relative to the baseline.
The paired analysis counts target hits unique to either solver in a pair.
The two-sided sign tests treat graph and seed pairs as independent and do not adjust for multiple comparisons.
Interpret them as descriptive checks because seeds on the same graph can have similar outcomes.

## Results

| Policy | Pilot hits / 140 | Fresh seeds on original graphs / 140 | Additional graphs / 70 | Replication hits / 210 |
|---|---:|---:|---:|---:|
| Standard | 13 | 14 | 58 | 72 |
| Random | 17 | 15 | 64 | 79 |
| Online | 18 | 12 | 60 | 72 |
| Contextual | 15 | 15 | 61 | 76 |
| Offline | 19 | 16 | 66 | 82 |

The offline policy found larger cliques than standard CliqueFox in 27 replication pairs, tied in 168 and lost in 15.
Two graphs, `frb50-23-1` and `frb53-24-5`, account for eight of the ten additional target hits.
Offline learning reached the target alone in 22 pairs against standard CliqueFox and lost 12 pairs (p = 0.1214).
Against random perturbation it won 15 pairs and lost 12 (p = 0.7011).
These trials give little evidence that learning adds value beyond occasionally reversing the endpoint order.
We kept the standard policy.

## Reproduction

Use Linux with the normalized graphs in the sibling NPBench checkout.
Run the following commands in `bench/perturb` to build the variants, check the policy, reproduce training and verify the archived witnesses and summaries.

```sh
make all test train
./train | diff - training.csv
python3 report.py
python3 confirm.py
python3 paired.py
```

To rerun the trials in a separate directory, set `CPUS` to a comma-separated list of available logical CPUs and run the following command.
Elapsed time and solver outcomes may vary.

```sh
python3 - <<'PY'
from confirm import GRAPHS_CONFIRM, SEEDS_CONFIRM
from report import report
from run import GRAPHS_TESTED, SEEDS, SOLVERS, HERE, run

for name, graphs, seeds in [('pilot', GRAPHS_TESTED, SEEDS),
                            ('repeat', GRAPHS_CONFIRM, SEEDS_CONFIRM)]:
    folder = HERE / 'replication' / name
    run(folder, graphs, seeds, SOLVERS)
    report(folder, graphs, seeds, SOLVERS)
PY
```
