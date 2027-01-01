"""Compare target hits with both controls, swapping all seeds of a graph together."""
from collections import Counter
import csv
from statistics import median
from local import FOLDER, SOLVERS
from report import save


def sign_flip(gaps):
    distribution = Counter({0: 1})
    for gap in gaps:
        updated = Counter()
        for total, ways in distribution.items():
            updated[total + gap] += ways
            updated[total - gap] += ways
        distribution = updated
    observed = abs(sum(gaps))
    return sum(v for x, v in distribution.items() if abs(x) >= observed) / sum(distribution.values())


def compare(rows, candidate, control):
    score = {(r['graph'], r['seed'], r['solver']): int(r['value']) >= int(r['target']) for r in rows}
    gaps = Counter()
    wins = losses = 0
    for (g, seed, solver), value in score.items():
        if solver == candidate:
            diff = value - score[g, seed, control]
            gaps[g] += diff
            wins += diff > 0
            losses += diff < 0
    return dict(candidate=candidate, control=control, candidate_only=wins, control_only=losses,
                graphs_won=sum(d > 0 for d in gaps.values()), graphs_tied=sum(d == 0 for d in gaps.values()), graphs_lost=sum(d < 0 for d in gaps.values()),
                p=round(sign_flip(list(gaps.values())), 5))


def usage(rows, solver):
    runs = [r for r in rows if r['solver'] == solver]
    calls = [int(r['consultations']) for r in runs]
    changed = [int(r['changed']) for r in runs]
    if any(not 0 <= d <= c for c, d in zip(calls, changed)):
        raise ValueError(solver)
    return dict(solver=solver, runs=len(runs), active=sum(c > 0 for c in calls),
                median_lookups=median(calls), lookups=sum(calls), changed=sum(changed),
                change_pct=round(100 * sum(changed) / sum(calls), 2))


if __name__ == '__main__':
    with (FOLDER/'trials.csv').open() as f:
        rows = list(csv.DictReader(f))
    pairs = [compare(rows, name, 'baseline') for name in SOLVERS if name != 'baseline']
    pairs.extend(compare(rows, 'plateau', name) for name in ('degree', 'repair16'))
    activity = [usage(rows, name) for name in ('plateau', 'degree')]
    save(FOLDER/'pairs.csv', pairs)
    save(FOLDER/'usage.csv', activity)
    for line in pairs + activity:
        print(line)
