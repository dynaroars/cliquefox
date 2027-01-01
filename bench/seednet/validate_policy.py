"""Regenerate the independent graph sample and recheck all matching witnesses."""
import csv
import json
from statistics import median
from policy.validation import BINS, HERE, SEEDS, instance, graph_hash, verify
from compare_local import compare
from report import save


def recheck(rows):
    data = {(int(r['graph']), int(r['seed']), r['solver']): r for r in rows}
    if len(data) != len(rows) or len(rows) != len(BINS) * len(SEEDS) * 96:
        raise ValueError('missing or duplicate trials')
    for solver in BINS:
        if len({r['binary'] for r in rows if r['solver'] == solver}) != 1:
            raise ValueError('binary changed')
    for i in range(96):
        graph, target = instance(i)
        digest = graph_hash(graph)
        for seed in SEEDS:
            for solver in BINS:
                r = data[i, seed, solver]
                if (r['sha256'] != digest or target != int(r['target']) or
                        data[i, seed, 'baseline']['cpu'] != r['cpu']):
                    raise ValueError(r)
                verify(graph, json.loads(r['vertices']), int(r['value']))
    return data


def summarize(data, solver):
    rows = [r for r in data.values() if r['solver'] == solver]
    gains = [int(r['value']) - int(data[int(r['graph']), int(r['seed']), 'baseline']['value'])
             for r in rows]
    return dict(solver=solver, runs=len(rows), hits=sum(r['value'] == r['target'] for r in rows),
                wins=sum(g > 0 for g in gains), ties=gains.count(0), losses=sum(g < 0 for g in gains),
                gain=sum(gains), median_seconds=median(float(r['elapsed']) for r in rows))


if __name__ == '__main__':
    with (HERE/'validation.csv').open() as f:
        rows = list(csv.DictReader(f))
    data = recheck(rows)
    stats = [summarize(data, solver) for solver in BINS]
    save(HERE/'synthetic.csv', stats)
    pairs = [compare(rows, 'repairnet', c) for c in ('baseline', 'pair', 'plateau')]
    pairs += [compare(rows, c, 'baseline') for c in ('plateau', 'pair')]
    save(HERE/'synthetic_pairs.csv', pairs)
    for row in stats + pairs:
        print(row)
