# Learning a starting assignment for grouped search

Run `python train.py` and then `python evaluate.py` with CUDA PyTorch.
We used PyTorch 2.11.0+cu128 on an RTX 3080 Ti.
Training used 1,600 batches of 64 independently generated grouped graphs, each with 32 groups of 12 vertices.
The policy samples one vertex per group and minimizes the number of conflicting pairs using a second rollout as a baseline.
The three conflict counts in results.jsonl correspond to the first vertex per group, minimum forbidden degree and direct network predictions.

On 1,024 new graphs with 53 groups of 24 vertices, direct predictions averaged 50.73 conflicts and a randomized minimum-conflict greedy constructor averaged 33.79.
Using network scores only to break greedy ties averaged 24.38 conflicts.
The evaluation uses a Python implementation of the initialization rule on synthetic data.
It does not measure end-to-end clique size, inference overhead or a speedup in CliqueFox.

## Timed CliqueFox evaluation

We used the frozen 1,600-step checkpoint to break ties in the greedy initialization of grouped search.
The native C++ implementation reads the forbidden pairs from CliqueFox, computes the network scores once and keeps the random draw for each group.
This keeps the same group order and random stream through initialization.
Feature extraction and inference count against the solver deadline.
The timed solver embeds the weights and requires no GPU or PyTorch installation.

We compared the guided build with the unmodified solver at `6bdc4d8` on 21 FRB graphs, using a single worker and a one-second limit.
We used two sets of ten seeds per graph on a shared machine.
We shuffled execution order within each pair and pinned both processes to the same logical CPU.
Both seed sets used the same frozen model and search parameters.

| Seed set | Pairs | Standard hits | Guided hits | Larger | Equal | Smaller |
|---|---:|---:|---:|---:|---:|---:|
| 818101–818110 | 210 | 78 | 75 | 20 | 166 | 24 |
| 934201–934210 | 210 | 72 | 73 | 25 | 161 | 24 |
| Total | 420 | 150 | 148 | 45 | 327 | 48 |

The final three columns compare the guided clique size with the standard clique size.
The guided solver alone reached the target in 34 pairs and the standard solver alone reached it in 36.
Median CPU inference took 4.196 ms of wall time.
The guided solver did not improve target hits or total clique size in this sample.

We measured initial conflicts separately on the first five seeds for each graph.
The guided start had fewer conflicts in 99 of 105 pairs, with three ties and three losses.
Mean conflicts fell from 34.02 to 24.87.
This early advantage did not persist through one second of local search.
The experiment does not isolate how much of the difference comes from inference cost.

## Reproduction

Run the following commands in `bench/seednet` with CPU PyTorch and NumPy for export and score checks, a C++23 compiler and the sibling NPBench checkout with normalized graphs.

```sh
make all PYTHON=python3
python3 parity.py
python3 report.py
```

The report checks the archived cliques, input hashes, pairings and summary.
To collect a new sample, use a fresh worktree and move the archived `trials.csv`, `initial.csv` and `summary.csv` out of the working directory first.
Run `python3 trials.py`, `python3 report.py`, then `python3 initial.py`.
Set `CPUS` to a comma-separated list of available logical CPU numbers if needed.

## Cached scores during repair

We kept the standard random greedy initialization and used the same frozen scores to break ties among minimum-cost replacement vertices in the selected group.
The model runs once per graph within the one-second limit.
The first variant uses scores on every tied repair move.
The second uses them only when the search step is divisible by 16 and the move has a tie.
Both retain the original random draw to preserve the random stream up to the first changed move.

We ran the three builds in shuffled order on the same CPU for each of 21 FRB graphs and 20 fresh seeds.
The reference build used the source at `6bdc4d8`, before the follow-up SIMD cleanup.
We checked all 1,260 cliques against their input graphs.

| Target hits | Standard | Every tie | Every 16 steps |
|---|---:|---:|---:|
| Seeds 1058301–1058310 | 82 | 52 | 75 |
| Seeds 1069401–1069410 | 70 | 53 | 85 |
| Both sets, 420 runs each | 152 | 105 | 160 |

The 16-step variant reached the target alone in 40 pairs and lost 32 pairs.
It found larger cliques in 50 pairs, tied in 323 and lost in 47.
Its target hit advantage changed direction between seed sets.
The results do not justify changing the default search.

Run `make repair` and `python3 repair.py` in this directory to build the variants and verify the archived comparisons.
For new measurements, use a fresh worktree and move the archived `repair` directory out of the way before running the script.

## Repair after a stall

The [cached-score experiment](local/README.md) compares a fixed schedule with a rule that waits for search to stall.
The [repair model experiment](policy/README.md) trains a separate predictor for tied moves, checks it on independently generated graphs and compares search under equal time and step limits.
