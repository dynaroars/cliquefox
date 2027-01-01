# Learning which tied move to take during clique repair

CliqueFox can often replace a vertex in several ways that leave the number of conflicts unchanged.
We trained a small network to predict which of two such moves will reduce conflicts over the next 16 steps.
We kept the standard randomized greedy start and the [stall rule](../local/README.md).
After 512 steps without a new minimum conflict count or a larger clique, the solver consults the model on every eighth tied, neutral move.

## Training

We generated 4,096 graphs with 44–68 groups of 20–29 vertices each and planted a clique with one vertex per group.
The training generator uses seeds 5190017 through 5194112.
Each graph contributes up to 16,384 steps of ordinary CliqueFox search.
At each sampled decision, we kept the solver's random choice and drew a distinct alternative uniformly from the same tie using a separate random stream.
We recorded the features of both moves and executed the original draw.
The 16-step observation windows do not overlap.

The reward is the initial conflict count minus the average of the lowest and mean conflict counts during the window.
A solved instance contributes zeros for the remaining steps.
We discarded incomplete windows at the step limit and checked for repeated or skipped observations.
The collector reproduced all 32 sample files byte for byte on a second run.

We fit a contextual bandit model by regressing the observed reward on the chosen move's 12 features.
These include the cached SeedNet score, the current conflict count, and the ages and available replacements of neighbors the move would block.
We used a single hidden layer of 16 ReLU units and trained for 20 epochs on an RTX 3080 Ti.
The first 3,584 graphs supplied 467,675 training decisions.
We held out the remaining 512 graphs with 69,659 decisions.

We estimated the expected reward of each rule under the logged search states.
We doubled the reward when the rule preferred the executed move, counted zero when it preferred the alternative and kept the observed reward on ties.
The mean was 1.0621 for the original draw, 1.0600 for the higher cached score and 1.1493 for the learned rule.
The 8.2% estimated gain over the original draw covers one decision followed by ordinary search.
Repeated use of the rule can change which states the solver visits.

## Evaluation

The timed runs compare standard CliqueFox at `e233438`, the highest cached score among all tied candidates (`plateau`), the higher cached score in a random pair (`pair`) and the new model on a random pair (`repairnet`).
All three experimental solvers compute SeedNet scores once and reuse them throughout search.
Their one-second budget includes input, scoring and search with one worker.
The `inference_us` column covers the initial computation of cached scores.
The learned rule also computes two predictions per consultation inside the search loop.

We used 21 FRB graphs with seeds 1591201–1591210 and 1617101–1617110.
We separately tested 96 new planted graphs, with generator seeds 42008400–42008495 and solver seeds 1786401 and 1786402.
Each planted graph has 50, 54 or 58 independent groups and a clique that includes one vertex per group, so the number of groups is the optimum.
For each graph and solver seed we shuffled the builds and pinned them to the same logical CPU on a shared host.
We verified each clique against its input graph.
The two-sided tests swap all seeds of a graph together and use the absolute difference in target hits.
The comparisons are exploratory and have no adjustment for multiple tests.

### One-second results

| Rule | FRB first 210 | FRB next 210 | FRB total / 420 | Planted / 192 |
|---|---:|---:|---:|---:|
| Standard | 75 | 77 | 152 | 134 |
| Highest cached score | 77 | 78 | 155 | 128 |
| Cached score in a pair | 76 | 79 | 155 | 125 |
| Learned repair | 68 | 74 | 142 | 122 |

The learned rule reached the target on 26 FRB runs where standard search missed it and missed on 36 where standard search succeeded (graph-level p = 0.270).
It returned larger cliques on 37 runs, equal cliques on 332 and smaller cliques on 51.
The initial cache took a median of 4.232 ms to compute.
The learned rule changed 15,887,653 of 31,766,188 draws (50.01%).

On the planted graphs, the learned rule alone succeeded in 11 pairs and standard search alone in 23 (graph-level p = 0.081).
The two cached-score rules each gained three hits on FRB but lost six and nine hits on planted graphs.
We kept standard search as the default.

### Equal search budgets

We also ran standard CliqueFox and the learned rule on the same 420 FRB graph and seed pairs for up to one million repair steps each.
Both builds stopped early only when they found the optimum.
We checked that every unsuccessful run reached the step limit before the eight-second safety timeout.

The learned rule reached the target 68 times and standard search reached it 67 times.
The learned rule alone succeeded in 31 pairs and standard search alone in 30 (graph-level p = 1.00).
By clique size, the learned rule won 86 pairs, tied 253 and lost 81.
For the 322 pairs where both builds used the full step budget, the median ratio of learned to standard elapsed time was 1.138.
This includes input, scoring and differences in the search paths taken by the two solvers.
The equal-step comparison gives little evidence of an advantage even when the learned rule has more time to finish its steps.

## Reproduction

Run these commands from `bench/seednet` with C++23, NumPy, PyTorch and the sibling NPBench checkout.
The scripts check archived graph hashes, run pairings, cliques and summaries.
The native test checks the reward calculation, the move features and 128 scores exported from PyTorch.

```sh
make evaluate-repairs fixed test-policy PYTHON=python3
python3 repair_policy.py
python3 fixed_policy.py
python3 validate_policy.py
```

To collect new measurements, use a fresh worktree and move the archived results aside before running the scripts.
Set `CPUS` to a comma-separated list of available logical CPUs.

```sh
archive=$(mktemp -d)
mv policy/{trials,comparisons,usage,repairnet,plateau,pair,validation,synthetic,synthetic_pairs}.csv policy/steps "$archive/"
python3 repair_policy.py
python3 fixed_policy.py
python3 policy/validation.py
python3 validate_policy.py
```

To regenerate the model separately, run the following commands with CUDA PyTorch in a fresh worktree.
We used PyTorch 2.11.0+cu128.
The training and export scripts overwrite the model and its evaluation files.

```sh
make weights.hpp PYTHON=python3
cd policy
bash collect.sh
sha256sum -c samples.sha256
python3 fit.py > metrics.json
cd ..
make evaluate-repairs fixed test-policy PYTHON=python3
```
