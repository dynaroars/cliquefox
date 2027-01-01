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

All benchmark tables evaluate frozen commit `2d28777` (a subsequent commit `71308f6` adds a zero-budget greedy fallback and a 17th unit test without changing any evaluated table).
Inspect `docs/results.csv`, `docs/trials.csv`, `docs/frontier.csv`, `bench/FRONTIER.md`, and `paper/data/compare.csv` (124 summary rows covering 1 s and 10 s 30-seed comparisons) to verify every reported figure.
Raw trial records for the 1 s `compare` suite reside in `docs/frontier.jsonl`, raw trial records for the 10 s `compare` suite reside in `paper/data/compare-10s.jsonl`, and both summaries reside in `paper/data/compare.csv`.
Run `make test-reference` from the repository root to test the C++ reference at `e233438`.
Run `make test` to test the current Rust solver.
For the measurements in the paper, build `2d28777` in a separate checkout.
To independently verify published witnesses in `docs/frontier.jsonl` once normalized graphs are installed, run `python3 bench/frontier_report.py verify --out docs`.
