"""Run paired one-second trials on the hard grouped instances."""
import csv
import json
import os
import random
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from time import monotonic

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from frontier import HARD
from study import GRAPHS, HASH, Edges, benchmark, digest, graph_path

GRAPHS_TESTED = [g for g in HARD if g.startswith('frb')]
SEEDS = range(387101, 387111)
SOLVERS = ('baseline', 'random', 'online', 'context', 'offline')


def lane(cpu, names, folder, seeds, solvers):
    os.sched_setaffinity(0, {cpu})
    binaries = {v: digest(HERE / v) for v in solvers}
    for name in names:
        path = graph_path(name)
        if digest(path) != HASH[name]:
            raise ValueError(name)
        edges = Edges(path)
        for seed in seeds:
            order = list(solvers)
            random.Random(f'{name}/{seed}').shuffle(order)
            for solver in order:
                start = monotonic()
                output = subprocess.check_output(
                    [HERE / solver, path, '1', str(seed), '--threads', '1'], timeout=10)
                elapsed = monotonic() - start
                result = json.loads(output)
                vertices = result['vertices']
                size = benchmark.verify('clique', edges.n, edges, vertices)
                if size != result['value'] or len(set(vertices)) != size:
                    raise ValueError((name, solver, seed))
                row = dict(graph=name, seed=seed, solver=solver, cpu=cpu, value=size,
                           target=int(GRAPHS[name]['target']), elapsed=round(elapsed, 5),
                           vertices=vertices, graph_hash=HASH[name], binary=binaries[solver])
                (folder / 'raw' / f'{name}_{seed}_{solver}.json').write_text(json.dumps(row))
        print(name, flush=True)


def run(folder, graphs, seeds, solvers):
    cpus = list(map(int, os.getenv('CPUS', '1,3,5,7,9,11,13').split(',')))
    (folder / 'raw').mkdir(parents=True)
    with ProcessPoolExecutor(len(cpus)) as pool:
        jobs = [pool.submit(lane, c, graphs[i::len(cpus)], folder, seeds, solvers) for i, c in enumerate(cpus)]
        for job in jobs:
            job.result()


if __name__ == '__main__':
    run(HERE, GRAPHS_TESTED, SEEDS, SOLVERS)
