"""Compare fresh starts with partial incumbent reuse on disjoint seeds."""
import csv
import json
import os
import subprocess
from concurrent.futures import ProcessPoolExecutor

from mechanism import WORK, NAMES, MODES, LIMIT, build
from study import BASELINE, GRAPHS, Edges, graph_path, benchmark


def compare(i):
    os.sched_setaffinity(0, [16+i])
    rows = []
    for name in NAMES[:6]:
        path = graph_path(name)
        edges = Edges(path)
        target = int(GRAPHS[name]['target'])
        for seed in range(6001+i, 6031, 8):
            for mode in ['mixed', 'growth']:
                for variant in ['measure', 'fresh']:
                    env = dict(os.environ, TARGET=str(target), SCORING=str(MODES.index(mode)),
                               RESTARTS=str(LIMIT))
                    r = subprocess.run([WORK / variant, path, '30', str(seed), '--mode', 'auto'],
                                       check=True, env=env, capture_output=True, text=True, timeout=35)
                    vertices = json.loads(r.stdout)['vertices']
                    value = benchmark.verify('clique', edges.n, edges, vertices)
                    n, = [int(l.split()[1]) for l in r.stderr.splitlines() if l.startswith('measure ')]
                    if value < target and n != LIMIT:
                        raise ValueError(name)
                    rows.append([name, seed, mode, variant, n, int(value >= target), value, vertices])
    return rows


if __name__ == '__main__':
    build()
    src = (WORK / 'measure.cpp').read_text()
    key = 'if (restarts > 1 && restarts % 3 == 0 && best_.size() > 2)'
    if src.count(key) != 1:
        raise ValueError('reseed branch changed')
    path = WORK / 'fresh.cpp'
    path.write_text(src.replace(key, 'if (false)'))
    subprocess.run(['g++', '-I', BASELINE, '-O3', '-march=native', '-std=c++17',
                    '-pthread', path, '-o', WORK / 'fresh'], check=True)
    with ProcessPoolExecutor(8) as pool:
        rows = [r for batch in pool.map(compare, range(8)) for r in batch]
    with (WORK / 'reseed.csv').open('w') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow('graph seed mode variant restarts hit size vertices'.split())
        writer.writerows(rows)
