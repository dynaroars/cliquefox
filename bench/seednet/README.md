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
