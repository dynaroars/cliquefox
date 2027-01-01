"""Compare target hits in matched trials, counting each graph and seed once."""
import csv
from math import comb

from confirm import EXTRA
from run import HERE, SOLVERS


def compare(rows, group, solvers=SOLVERS[2:], controls=("baseline", "random")):
    hits = {(r['graph'], r['seed'], r['solver']): int(r['value']) >= int(r['target'])
            for r in rows}
    pairs = {(g, s) for g, s, _ in hits}
    for control in controls:
        for solver in solvers:
            if solver == control:
                continue
            diffs = [hits[g, s, solver] - hits[g, s, control] for g, s in pairs]
            wins, losses = diffs.count(1), diffs.count(-1)
            n = wins + losses
            tail = sum(comb(n, i) for i in range(min(wins, losses) + 1))
            p = min(1., 2 * tail / 2**n)
            print(f'{group},{solver},{control},{len(pairs)},{wins},{losses},{p:.4f}')


if __name__ == '__main__':
    print('sample,solver,control,pairs,solver_only,control_only,sign_test_p')
    with (HERE / 'trials.csv').open() as f:
        compare(list(csv.DictReader(f)), 'pilot')
    with (HERE / 'confirm/trials.csv').open() as f:
        rows = list(csv.DictReader(f))
    compare(rows, 'confirmation')
    compare([r for r in rows if r['graph'] not in EXTRA], 'repeat')
    compare([r for r in rows if r['graph'] in EXTRA], 'additional')
