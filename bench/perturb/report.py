"""Check saved clique witnesses and compare paired outcomes with the baseline."""
import csv
import json
from statistics import median

from run import (HERE, HASH, GRAPHS, GRAPHS_TESTED, SOLVERS, SEEDS, Edges,
                 benchmark, digest, graph_path)


def verify(rows, graphs, seeds, solvers):
    data = {(r['graph'], int(r['seed']), r['solver']): r for r in rows}
    if len(data) != len(rows) or len(rows) != len(graphs)*len(seeds)*len(solvers):
        raise ValueError('incomplete or duplicate trials')
    for solver in solvers:
        if len({r['binary'] for r in rows if r['solver'] == solver}) != 1:
            raise ValueError(solver)
    for name in graphs:
        path = graph_path(name)
        edges = Edges(path)
        if digest(path) != HASH[name]:
            raise ValueError(name)
        for seed in seeds:
            for solver in solvers:
                r = data[name, seed, solver]
                vertices = json.loads(r['vertices'])
                size = benchmark.verify('clique', edges.n, edges, vertices)
                if (size != int(r['value']) or size != len(set(vertices))
                        or r['graph_hash'] != HASH[name]
                        or int(r['target']) != int(GRAPHS[name]['target'])
                        or r['cpu'] != data[name, seed, 'baseline']['cpu']):
                    raise ValueError((name, seed, solver))
    return data


def summarize(data, graphs, solvers):
    for graph in [*graphs, 'ALL']:
        for solver in solvers:
            runs = [r for (g, _, v), r in data.items()
                    if v == solver and graph in ('ALL', g)]
            gains = [int(r['value']) - int(data[r['graph'], int(r['seed']), 'baseline']['value'])
                     for r in runs]
            yield dict(graph=graph, solver=solver, trials=len(runs),
                       hits=sum(int(r['value']) >= int(r['target']) for r in runs),
                       wins=sum(x > 0 for x in gains), ties=gains.count(0),
                       losses=sum(x < 0 for x in gains), total_gain=sum(gains),
                       median_seconds=round(median(float(r['elapsed']) for r in runs), 5))


def save(path, rows):
    with path.open('x') as f:
        writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)


def report(folder, graphs, seeds, solvers):
    trials = folder / 'trials.csv'
    if trials.exists():
        with trials.open() as f:
            data = verify(list(csv.DictReader(f)), graphs, seeds, solvers)
    else:
        rows = [json.loads(p.read_text()) for p in sorted((folder / 'raw').glob('*.json'))]
        for r in rows:
            if r['binary'] != digest(HERE / r['solver']):
                raise ValueError(r['solver'])
        data = verify([{k: str(v) for k, v in r.items()} for r in rows], graphs, seeds, solvers)
        save(trials, rows)
    summary = list(summarize(data, graphs, solvers))
    summary_path = folder / 'summary.csv'
    if summary_path.exists():
        with summary_path.open() as f:
            if list(csv.DictReader(f)) != [{k: str(v) for k, v in r.items()} for r in summary]:
                raise ValueError('summary mismatch')
    else:
        save(summary_path, summary)
    for row in summary[-len(solvers):]:
        print(row)


if __name__ == '__main__':
    report(HERE, GRAPHS_TESTED, SEEDS, SOLVERS)
