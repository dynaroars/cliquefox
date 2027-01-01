# CliqueFox cleanup check

The baseline is `b91d373` built with GCC 16.2.1 in C++17 mode.
The candidate is `8d04267` built in C++23 mode with the same compiler.
Both used `-O3 -march=native -pthread`.
The paired harness in `../perturb/run.py` shuffled solver order for each graph and seed and used the same logical CPU for each pair.
We used one worker for one second on a shared host and seeds 799301 through 799305.
Both binaries reached 26 targets in 60 trials.
The candidate found two larger and two smaller cliques, with 56 ties.
This sample checks for regressions and cannot establish a speedup.

Run this check from `bench/cleanup` with NPBench in a sibling checkout to verify the archived cliques, graph hashes and summary.

```sh
PYTHONPATH=../perturb python3 - <<'PY'
from report import report
from pathlib import Path
graphs = ('frb53-24-1 frb56-25-3 frb59-26-4 frb100-40 C2000.9 C4000.5 '
          'MANN_a27 MANN_a45 brock400_3 keller6 p_hat1000-1 san1000').split()
report(Path.cwd(), graphs, range(799301, 799306), ['baseline', 'clean'])
PY
```
