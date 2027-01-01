# The Maximum Clique Problem

[Read the draft](survey.pdf) · [Typst source](survey.typ) · [Bibliography](survey.bib)

This narrative survey covers work through December 2026.
It uses the original 31 December 2026 [benchmark snapshot](https://github.com/dynaroars/cliquefox/blob/e311c42/docs/index.html), where CliqueFox reached 81 of 121 targets.
The survey distinguishes published comparisons of exact solvers from our measurements of four heuristics.

## Build the draft

Run the following command in this directory.
We used Typst 0.15.1, CeTZ 0.4.2, and the Liberation Serif, Sans, and Mono fonts.
Typst fetches the pinned CeTZ package on the first build if needed.

```sh
typst compile survey.typ survey.pdf
```

## Check the published certificate

[Onur Uğurlu's preprint](https://arxiv.org/abs/2609.02804v1) gives the witness in Appendix A.
The checker reads that appendix with Poppler's `pdftotext` and uses Python 3's standard library.
It expects [NPBench](https://github.com/dynaroars/npbench) next to the solver repository.
Use `--instances /path/to/npbench/instances` for another location.

```sh
curl --fail --location https://arxiv.org/pdf/2609.02804v1 -o /tmp/frb100-40-paper.pdf
python3 check_certificate.py /tmp/frb100-40-paper.pdf
```

The script checks the original graph digest, both edge lists, complementation, the 100-vertex clique, and the matching 100-coloring.
The check establishes optimality on these inputs.
It does not repeat the stochastic search that discovered the witness.

## Trace the local results

| Section | Source | Interpretation |
|---|---|---|
| 15–16 | [Trials](https://github.com/dynaroars/cliquefox/blob/e311c42/docs/trials.csv) and [medians](https://github.com/dynaroars/cliquefox/blob/e311c42/docs/results.csv) | Use five seeds per graph and solver. Keep the 30 `native` AMC rows separate from the 2,420 timed rows. |
| 16 | [Longer searches](https://github.com/dynaroars/npbench/blob/HEAD/reports/endurance.md) | The 30-minute comparison used two CPUs per method. |
| 17 | [Selections](https://github.com/dynaroars/cliquefox/blob/e311c42/docs/selection.csv) and [new seeds](https://github.com/dynaroars/cliquefox/blob/e311c42/docs/repeat.csv) | A nonempty `holdout` identifies one of 93 held-out graphs. The repeat covers only the 12 disagreements. |
| 18 | [Worker measurements](https://github.com/dynaroars/cliquefox/blob/e311c42/docs/workers.csv) | Average the per-run `current` and `final` columns by mode. Each mode has 108 runs. |

The [benchmark guide](../bench/README.md) documents the builds and the witness checks.
The Typst tables capture a dated experiment and do not change when the website is refreshed.
For a new edition, update the tables, narrative, and figure together with the snapshot date.
