"""Independent planted-graph test. Each group contributes at most one vertex."""
import csv
from concurrent.futures import ProcessPoolExecutor
from hashlib import sha256
import json
import os
from pathlib import Path
import random
import subprocess
import tempfile
from time import monotonic

import numpy as np

HERE = Path(__file__).resolve().parent
BINS = dict(baseline=HERE.parent/'reference/cliquefox', plateau=HERE.parent/'plateau',
            pair=HERE.parent/'pair', repairnet=HERE.parent/'repairnet')
SEEDS = [1786401, 1786402]


def instance(index):
    rng = np.random.default_rng(42008400 + index)
    count, width = [(50, 23), (54, 25), (58, 26)][index % 3]
    n = count * width
    links = np.triu(rng.random((count, count)) < .38, 1)
    prob = [.26, .28][(index // 3) % 2]
    forbidden = rng.random((n, n)) < prob
    forbidden.reshape(count, width, count, width)[:] &= links[:, None, :, None]
    planted = np.arange(count) * width + rng.integers(width, size=count)
    forbidden[np.ix_(planted, planted)] = False
    labels = np.arange(n) // width
    edges = ~(forbidden | forbidden.T) & (labels[:, None] != labels[None, :])
    assert edges[np.ix_(planted, planted)].sum() == count * (count - 1)
    return edges, count


def verify(edges, vertices, size):
    if (not vertices or any(type(x) != int or not 1 <= x <= len(edges) for x in vertices)
            or len(set(vertices)) != len(vertices) or len(vertices) != size):
        raise ValueError(vertices)
    ids = np.array(vertices) - 1
    if edges[np.ix_(ids, ids)].sum() != size * (size - 1):
        raise ValueError('invalid clique')


def graph_hash(edges):
    return sha256(edges.tobytes()).hexdigest()


def lane(cpu, indices):
    os.sched_setaffinity(0, {cpu})
    rows = []
    binaries = {s: sha256(BINS[s].read_bytes()).hexdigest() for s in BINS}
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory)/'input.dimacs'
        for index in indices:
            edges, target = instance(index)
            digest = graph_hash(edges)
            u, v = np.nonzero(np.triu(edges, 1))
            with path.open('w') as f:
                print('p edge', len(edges), len(u), file=f)
                f.writelines(f'e {a} {b}\n' for a,b in zip((u+1).tolist(), (v+1).tolist()))
            for seed in SEEDS:
                order = list(BINS)
                random.Random(f'{seed}/{index}').shuffle(order)
                for solver in order:
                    start = monotonic()
                    p = subprocess.run([BINS[solver], path, '1', str(seed), '--threads', '1'],
                                       check=True, text=True, capture_output=True, timeout=10)
                    elapsed = monotonic()-start
                    if 'plan=grouped ' not in p.stderr or ('guided=1' in p.stderr) != (solver != 'baseline'):
                        raise ValueError((index, p.stderr))
                    result = json.loads(p.stdout)
                    verify(edges, result['vertices'], result['value'])
                    rows.append(dict(graph=index, seed=seed, solver=solver, cpu=cpu, value=result['value'],
                                     target=target, vertices=json.dumps(result['vertices']), elapsed=round(elapsed,6),
                                     sha256=digest, binary=binaries[solver]))
            print(index, flush=True)
    return rows


if __name__ == '__main__':
    cpus = list(map(int, os.getenv('CPUS', '0,2,4,6,8,10,12,14').split(',')))
    with ProcessPoolExecutor(len(cpus)) as pool:
        jobs = [pool.submit(lane, c, range(i, 96, len(cpus))) for i, c in enumerate(cpus)]
        rows = [r for j in jobs for r in j.result()]
    with (HERE/'validation.csv').open('x') as f:
        writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)
