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
