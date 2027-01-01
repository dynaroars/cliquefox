"""Run and verify single-worker comparisons on NPBench's FRB graphs."""
import csv
from concurrent.futures import ProcessPoolExecutor
import json
import os
from pathlib import Path
import random
import re
import subprocess
import sys
from time import monotonic

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from study import GRAPHS, HASH, Edges, benchmark, digest, graph_path

NAMES = sorted(g for g in GRAPHS if g.startswith(('frb50-', 'frb53-', 'frb56-', 'frb59-', 'frb100-')))
BINS = {'baseline': HERE/'reference/cliquefox', 'guided': HERE/'guided'}
FIRST = {'pilot': 818101, 'repeat': 934201}


def check(r, edges):
    vertices = json.loads(r['vertices'])
    value = benchmark.verify('clique', edges.n, edges, vertices)
    if (value != int(r['value']) or len(set(vertices)) != value or
            r['sha256'] != HASH[r['graph']] or int(r['target']) != int(GRAPHS[r['graph']]['target'])):
        raise ValueError(r)


def lane(cpu, names, root, bins, starts, step_limit=None):
    os.sched_setaffinity(0, {cpu})
    hashes = {key: digest(binary) for key, binary in bins.items()}
    for name in names:
        path = graph_path(name)
        if digest(path) != HASH[name]:
            raise ValueError(name)
        edges = Edges(path)
        for phase, first in starts.items():
            rows = []
            for seed in range(first, first + 10):
                order = list(bins)
                random.Random(f'{name}/{seed}').shuffle(order)
                for solver in order:
                    start = monotonic()
                    budget = '8' if step_limit else '1'
                    proc = subprocess.run([bins[solver], path, budget, str(seed), '--threads', '1'],
                                          capture_output=True, timeout=10, check=True, text=True)
                    elapsed = monotonic() - start
                    result = json.loads(proc.stdout)
                    timing = re.search(r'scoring_us=(\d+) guided=1', proc.stderr)
                    if 'plan=grouped ' not in proc.stderr or bool(timing) != (solver != 'baseline'):
                        raise ValueError((name, proc.stderr))
                    row = dict(graph=name, phase=phase, seed=seed, cpu=cpu, solver=solver,
                               elapsed=round(elapsed, 6), inference_us=int(timing[1]) if timing else 0,
                               value=result['value'], target=GRAPHS[name]['target'],
                               vertices=json.dumps(result['vertices']), sha256=HASH[name], binary=hashes[solver])
                    if step_limit:
                        capped = f'repair_limit={step_limit}\n' in proc.stderr
                        if not capped and int(row['value']) != int(row['target']):
                            raise ValueError('search ended before the step limit')
                        row.update(step_limit=step_limit, capped=int(capped))
                    if 'plateau' in bins:
                        stats = re.search(r'consultations=(\d+) changed=(\d+)', proc.stderr)
                        if bool(stats) != (solver in ('plateau', 'degree', 'repairnet', 'pair')):
                            raise ValueError(proc.stderr)
                        row.update(consultations=int(stats[1]) if stats else '',
                                   changed=int(stats[2]) if stats else '')
                    check(row, edges)
                    rows.append(row)
            with (root/f'{name}-{phase}.csv').open('x') as f:
                writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
                writer.writeheader()
                writer.writerows(rows)
            print(name, phase, flush=True)


def run(root, bins, starts, step_limit=None):
    cpus = list(map(int, os.getenv('CPUS', '1,3,5,7,9,11,13').split(',')))
    root.mkdir(parents=True)
    with ProcessPoolExecutor(len(cpus)) as pool:
        jobs = [pool.submit(lane, cpu, NAMES[i::len(cpus)], root, bins, starts, step_limit) for i, cpu in enumerate(cpus)]
        for job in jobs:
            job.result()


if __name__ == '__main__':
    run(HERE/'raw', BINS, FIRST)
