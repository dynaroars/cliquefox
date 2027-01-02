# CliqueFox Paper

This directory holds the Typst source, bibliography, archived comparison data, and compiled PDF for ThanhVu Nguyen’s research draft *CliqueFox: Structure-Aware Local Search for Maximum Clique* (January 2027).
The project repository is hosted at https://github.com/dynaroars/cliquefox and the benchmark dashboard is published at https://roars.dev/cliquefox/.

## Requirements

- Typst 0.15 or later (built with `typst 0.15.1`).
- `@preview/cetz:0.4.2` (resolved automatically by Typst from the preview registry or local cache).
- `Liberation Serif`, `Liberation Sans`, and `Liberation Mono` fonts.

## Build

Run the following command from the repository root to rebuild the PDF.

```sh
typst compile paper/cliquefox.typ paper/cliquefox.pdf
```

## Verification and Archived Data

External baseline comparisons and single-change ablations (RQ1–RQ3) evaluate frozen C++ commit `2d28777` (a subsequent commit `71308f6` adds a zero-budget greedy fallback without changing those tables).
Inspect `docs/results.csv`, `docs/trials.csv`, `docs/frontier.csv`, `bench/FRONTIER.md`, and `paper/data/compare.csv` (124 summary rows covering 1 s and 10 s 30-seed comparisons) to verify those figures.
Raw trial records for the 1 s `compare` suite reside in `docs/frontier.jsonl`, raw trial records for the 10 s `compare` suite reside in `paper/data/compare-10s.jsonl`, and both summaries reside in `paper/data/compare.csv`.
The Rust-versus-C++ multi-worker validation (RQ4) uses archived matched runs in `bench/rust/validation/w{1,4,8,16}/`, step-level replay logs in `bench/rust/replay.csv`, and negative grouped-search experiments in `bench/rust/coverage/neighborhood.csv` and `bench/rust/perturb/`.
The [Prime](../bench/rust/prime/) and [Taco](../bench/rust/taco/) replications use Rust `3b1504d` and record the proof reason for each optimal answer.
The [four-worker studies](../bench/rust/diagnostics/) cover the four hard inputs, seven additional networks and the optional exact search in `62c7c81`.
The [one-second](../bench/rust/external/) and [ten-second](../bench/rust/external/10s/) single-core comparisons use Rust `1dd2338` and six external configurations.
Run `python3 bench/rust/contest_report.py` and `CONTEST_SECONDS=10 python3 bench/rust/contest_report.py` to reproduce both tables and verify the cliques.
The [CUDA study](../bench/rust/portfolio/) compares three configurations across the suite and a fourth on the 41 BHOSLIB graphs.
Run `python3 bench/rust/portfolio.py` to verify these archives with the normalized graphs on a CPU.
The 121 graphs have at most 4,000 vertices, so the CLI tests separately exercise larger inputs, core peeling and sparse search.
Run `make test` from the repository root for the Rust unit tests and CLI tests.
Run `make test-reference` to test the frozen C++23 reference at `e233438`.
For the frozen `2d28777` C++ tables, build `2d28777` in a separate checkout.
To independently verify published witnesses once normalized graphs are installed, run `python3 bench/frontier_report.py verify --out docs` and the following checks.

```sh
for study in validation prime taco; do
    for w in 1 4 8 16; do
        BENCH_DIR="bench/rust/$study/w$w" python3 bench/rust/match.py "$w"
    done
done
```
