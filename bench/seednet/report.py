"""Recheck every witness and summarize paired one-second trials."""
import csv
from statistics import median
from trials import BINS, FIRST, HASH, HERE, NAMES, Edges, check, digest, graph_path


def save(path, rows):
    if path.exists():
        with path.open() as f:
            if list(csv.DictReader(f)) != [{k: str(v) for k, v in r.items()} for r in rows]:
                raise ValueError(path)
        return
    with path.open('x') as f:
        writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)


def paired(rows):
    data = {(r['graph'], int(r['seed']), r['solver']): r for r in rows}
    if len(rows) != len(data) or len(rows) != len(NAMES)*len(FIRST)*10*len(BINS):
        raise ValueError('duplicate or missing trials')
    for v in BINS:
        if len({r['binary'] for r in rows if r['solver'] == v}) != 1:
            raise ValueError(v)
    for name in NAMES:
        path = graph_path(name)
        edges = Edges(path)
        if digest(path) != HASH[name]:
            raise ValueError(name)
        for phase, first in FIRST.items():
            for seed in range(first, first+10):
                a, b = data[name, seed, 'baseline'], data[name, seed, 'guided']
                if a['cpu'] != b['cpu'] or int(b['inference_us']) <= 0:
                    raise ValueError((name, seed))
                for r in (a, b):
                    if r['phase'] != phase:
                        raise ValueError(r)
                    check(r, edges)
                yield a, b


def summary(pairs, name, phase):
    runs = [(a, b) for a, b in pairs if name in ('all', a['graph']) and phase in ('all', a['phase'])]
    hits = [(int(a['value']) >= int(a['target']), int(b['value']) >= int(b['target'])) for a,b in runs]
    gains = [int(b['value'])-int(a['value']) for a,b in runs]
    return dict(graph=name, phase=phase, pairs=len(runs),
                baseline_hits=sum(a for a,b in hits), guided_hits=sum(b for a,b in hits),
                guided_only=hits.count((False, True)), baseline_only=hits.count((True, False)),
                wins=sum(d>0 for d in gains), ties=gains.count(0), losses=sum(d<0 for d in gains),
                total_gain=sum(gains), median_us=median(int(b['inference_us']) for a,b in runs))


if __name__ == '__main__':
    path = HERE/'trials.csv'
    rows = []
    for file in ([path] if path.exists() else sorted((HERE/'raw').glob('*.csv'))):
        with file.open() as f:
            rows.extend(csv.DictReader(f))
    if not path.exists():
        binaries = {k: digest(v) for k,v in BINS.items()}
        if any(r['binary'] != binaries[r['solver']] for r in rows):
            raise ValueError('changed binary')
    pairs = list(paired(rows))
    save(path, rows)
    stats = [summary(pairs, name, 'all') for name in NAMES]
    stats += [summary(pairs, 'all', phase) for phase in [*FIRST, 'all']]
    save(HERE/'summary.csv', stats)
    for row in stats[-3:]:
        print(row)
