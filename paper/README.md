# CliqueFox Paper

This directory holds the Typst source, bibliography, and compiled PDF for the anonymous research draft *CliqueFox: Structure-Aware Local Search for Maximum Clique*.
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

To verify that all numbers in the paper match the archived benchmark tables, inspect `docs/results.csv`, `docs/trials.csv`, and `docs/audit.csv` for commit `2d28777` against `e311c42` and the saved competitor trials.
To run the solver regression suite, execute `make -C cliquefox test`.
