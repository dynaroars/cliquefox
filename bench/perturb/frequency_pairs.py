"""Compare fresh-seed target hits at the trial and graph levels."""
from collections import Counter
import csv
import sys
from pathlib import Path

from confirm import EXTRA
from frequency import CONTROLS, select
from paired import compare
from run import HERE


def graph_test(rows, solver, control):
    # Flip all seeds of a graph together under the null of exchangeable labels.
    gaps = Counter()
    for r in rows:
        if r['solver'] in (solver, control):
            hit = int(r['value']) >= int(r['target'])
            gaps[r['graph']] += hit if r['solver'] == solver else -hit
    counts = Counter({0: 1})
    for gap in gaps.values():
        updated = Counter()
        for total, ways in counts.items():
            updated[total + gap] += ways
            updated[total - gap] += ways
        counts = updated
    observed = abs(sum(gaps.values()))
    p = sum(n for x, n in counts.items() if abs(x) >= observed) / sum(counts.values())
    print(solver, control, sum(x > 0 for x in gaps.values()), sum(x == 0 for x in gaps.values()),
          sum(x < 0 for x in gaps.values()), f'{p:.4f}', sep=',')


if __name__ == '__main__':
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / 'frequency'
    winner = select(root / 'pilot')
    with (root / 'repeat/trials.csv').open() as f:
        rows = list(csv.DictReader(f))
    print('sample,solver,control,pairs,solver_only,control_only,sign_test_p')
    for label, sample in [('all', rows), ('original', [r for r in rows if r['graph'] not in EXTRA]),
                          ('additional', [r for r in rows if r['graph'] in EXTRA])]:
        compare(sample, label, (winner, 'random'), CONTROLS)
    print('solver,control,graphs_won,tied,lost,sign_flip_p')
    for control in CONTROLS:
        graph_test(rows, winner, control)
    graph_test(rows, 'random', 'baseline')
