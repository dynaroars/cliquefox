# How often should CliqueFox perturb grouped search?

After 512 moves without a larger clique, CliqueFox can change which endpoint of a conflict it evaluates first.
The fixed schedules reverse the order on multiples of 8, 32, 128 or 512 steps when the alternate endpoint was not the last group changed.
Other search rules, including the rescue procedure, still apply.
The random control flips a coin on eligible multiples of 64, giving it roughly the same expected frequency as the 128-step schedule.
The baseline keeps the original endpoint order.

We committed the selection rule in `9a4f38a` before benchmarking.
We selected the fixed schedule with the most target hits, breaking ties by total clique size and then by the longest interval.
The pilot used 14 difficult FRB graphs with eight seeds each.
The replication compared the selected schedule with both controls on the original graphs and seven additional FRB graphs using 20 new seeds per graph.

All runs used one worker with a one-second limit on a shared host.
Each graph and seed pair used one logical CPU with the solver order shuffled.
The benchmark harness checked every clique against its input graph.
It also checked input hashes, executable hashes, pairing and completeness.

## Pilot

| Schedule | Hits in 112 runs | Larger cliques than baseline | Smaller cliques than baseline |
|---|---:|---:|---:|
| Standard | 8 | 0 | 0 |
| Random | 11 | 14 | 11 |
| Every 8 steps | 8 | 11 | 12 |
| Every 32 steps | 9 | 16 | 9 |
| Every 128 steps | 14 | 15 | 10 |
| Every 512 steps | 12 | 14 | 7 |

We selected the 128-step schedule.
The 32-step schedule had the largest total gain in clique size, nine vertices across 112 runs.

## Replication

| Schedule | Original 14 graphs / 280 | Additional 7 graphs / 140 | All hits / 420 |
|---|---:|---:|---:|
| Standard | 28 | 123 | 151 |
| Random | 32 | 124 | 156 |
| Every 128 steps | 32 | 120 | 152 |

The selected schedule reached the target alone in 36 pairs against the baseline and lost 35 pairs.
Random perturbation reached the target alone in 33 pairs against the baseline and lost 28 pairs.
The fixed schedule found a larger clique than the baseline 51 times, tied 322 times and lost 47 times.

The paired sign test compares hits unique to either solver for each graph and seed.
We also computed a two-sided test that swaps the solver labels for all seeds of a graph together.
It compares the observed difference in total hits with the distribution over all graph-level swaps, assuming the labels are exchangeable under the null.

The graph-level test gave p = 1.0000 for the fixed schedule and p = 0.7212 for the random schedule against standard CliqueFox.
Neither schedule showed a reliable improvement at one second on these FRB instances.
We kept standard CliqueFox unchanged.

## Reproduction

Run the following commands from `bench/perturb` on Linux with the sibling NPBench checkout and normalized graphs.
The scripts check the archived witnesses and summaries, then report paired comparisons.

```sh
make sweep test
python3 frequency.py
python3 frequency_pairs.py
```

To collect new trials, pass the same unused directory to both Python commands, e.g., `python3 frequency.py replication/frequency` followed by `python3 frequency_pairs.py replication/frequency`.
Set `CPUS` to a comma-separated list of available logical CPU numbers.
Wall time and results can vary across runs.
