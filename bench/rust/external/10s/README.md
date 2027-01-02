# Ten seconds per solver on 121 NPBench graphs

CliqueFox reached the target on at least three of five seeds for 117 graphs.
Its median clique was larger than every competing median on 27 graphs and tied the largest on 94.
In 605 individual matches against LibMVC-NuMVC, CliqueFox won 127 and tied 478.
We checked all 4,235 returned cliques against the original graphs.

| Configuration | Majority / 121 | Once / 121 | All five / 121 | Hits / 605 | Known optima matched by majority / 73 |
| --- | ---: | ---: | ---: | ---: | ---: |
| CliqueFox | 117 | 119 | 110 | 576 | 72 |
| LibMVC-NuMVC | 91 | 99 | 85 | 459 | 63 |
| CHILS | 66 | 72 | 57 | 333 | 58 |
| CHILS local | 62 | 69 | 53 | 316 | 56 |
| FastWClq | 60 | 64 | 57 | 300 | 58 |
| StableSolver | 47 | 47 | 47 | 235 | 45 |
| AMC | 22 | 30 | 21 | 120 | 22 |

The [summary](summary.csv) shows four misses by majority.
On `frb53-24-2` and `frb56-25-1`, CliqueFox reached the target on two seeds and fell one vertex short on the other three.
On `C2000.9`, every seed returned 77 against a lower bound of 80.
On `frb100-40`, three seeds returned 96 and two returned 97 against the proven optimum of 100.
No configuration reached the target on either of these last two graphs.

## Protocol and verification

We repeated the [one-second experiment](../) with a ten-second external deadline.
The two archives have identical solver and graph hashes, graph order, seeds, core assignments and configuration order within each match.
Each process used one performance core on Taco's Core i9-12900KF.
Independent matches ran concurrently on seven cores.
We paused the tournament between matches for the [16-core experiment](../../acceleration/) and resumed from completed matches.
A separate [CUDA experiment](../../acceleration-10s/) used an efficiency core during part of the tournament.
These results include startup and output time and may reflect shared machine load.
Matching a reference value measures clique size and does not by itself certify optimality.

The [archive](timed.jsonl.gz) includes the improvement times and the best complete vertex list received before each deadline.
With the normalized inputs installed, verify all cliques and regenerate the table from the repository root.

```sh
CONTEST_SECONDS=10 python3 bench/rust/contest_report.py
```
