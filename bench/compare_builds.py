"""Randomize build order per seed and verify every returned clique with NPBench."""
import argparse
from concurrent.futures import ProcessPoolExecutor
import csv
import json
import os
from pathlib import Path
import random
import statistics

from study import GRAPHS, HASH, OUT, Edges, benchmark, digest, graph_path, ulsa


def run(job):
    cpus, names, args = job
    os.sched_setaffinity(0, cpus)
    for name in names:
        path = graph_path(name)
        if digest(path) != HASH[name]:
            raise ValueError(name)
        edges = Edges(path)
        target = int(GRAPHS[name]['target'])
        with (args.out / (name + '.jsonl')).open('x') as f:
            for i in range(args.trials):
                seed = args.seed + i * args.threads
                builds = args.builds.copy()
                random.Random(f'{name}-{seed}').shuffle(builds)
                for binary in builds:
                    benchmark.BUILD = binary.parent
                    seconds = int(args.seconds) if binary.name == 'numvc' else args.seconds
                    if binary.name == 'rosin':
                        if not name.startswith('frb'):
                            continue
                        solver = 'rosin_100' if name == 'frb100-40' else 'rosin'
                        value, elapsed, vertices = ulsa((edges.n, edges, path), name, seconds, seed, solver)
                    else:
                        value, elapsed, vertices = benchmark.run(
                            'clique', (edges.n, edges, path), binary.name, seconds,
                            seed, threads=args.threads, mode=args.mode)
                    row = dict(graph=name, seed=seed, binary=binary.name, value=value, target=target,
                               elapsed=elapsed, vertices=vertices, cpus=cpus)
                    print(json.dumps(row), file=f, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('builds', type=lambda p: Path(p).resolve(), nargs='+')
    parser.add_argument('--graphs', nargs='+', required=True)
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--cpus', required=True, type=lambda s: list(map(int, s.split(','))))
    parser.add_argument('--seed', type=int, required=True)
    parser.add_argument('--trials', type=int, default=12)
    parser.add_argument('--seconds', type=float, default=1.0)
    parser.add_argument('--threads', type=int, default=1)
    parser.add_argument('--mode', default='auto')
    args = parser.parse_args()
    if (args.threads < 1 or len(args.cpus) % args.threads or len(set(args.cpus)) != len(args.cpus)
            or len({p.name for p in args.builds}) != len(args.builds)
            or len(set(args.graphs)) != len(args.graphs) or not set(args.graphs) <= GRAPHS.keys()):
        parser.error('provide disjoint CPU groups, distinct build names and known, distinct graphs')
    if args.trials < 1 or args.seconds <= 0 or args.seed < 0:
        parser.error('provide positive trial and time limits and a nonnegative seed')
    for binary in args.builds:
        if binary.name == 'numvc' and (not args.seconds.is_integer() or args.threads != 1):
            parser.error('NuMVC requires one worker and whole seconds')
        if binary.name == 'rosin' and (args.threads != 1 or binary.parent != OUT):
            parser.error("use the study's serial ULSA build")
    binaries = args.builds.copy()
    if OUT / 'rosin' in binaries and 'frb100-40' in args.graphs:
        binaries.append(OUT / 'rosin_100')
    hashes = {p.name: digest(p) for p in binaries}
    args.out.mkdir(parents=True, exist_ok=False)
    (args.out / 'run.json').write_text(json.dumps(dict(vars(args), hashes=hashes), default=str))
    count = len(args.cpus) // args.threads
    jobs = [(args.cpus[i*args.threads:(i+1)*args.threads], args.graphs[i::count], args)
            for i in range(count)]
    with ProcessPoolExecutor(count) as pool:
        list(pool.map(run, jobs))
    for binary in binaries:
        if digest(binary) != hashes[binary.name]:
            raise ValueError(f'changed binary: {binary}')
    with (args.out / 'summary.csv').open('w', newline='') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow(['graph', 'binary', 'hits', 'trials', 'median', 'mean', 'max', 'max_elapsed'])
        for graph in args.graphs:
            records = [json.loads(line) for line in (args.out / (graph + '.jsonl')).read_text().splitlines()]
            for binary in args.builds:
                rows = [r for r in records if r['binary'] == binary.name]
                if binary.name == 'rosin' and not graph.startswith('frb'):
                    continue
                scores = [r['value'] for r in rows if r['value'] is not None]
                if len(rows) != args.trials:
                    raise ValueError(binary)
                sizes = (statistics.median(scores), round(statistics.mean(scores), 3), max(scores)) \
                    if binary.name != 'rosin' else ('', '', '')
                writer.writerow([graph, binary.name, sum(x >= int(GRAPHS[graph]['target']) for x in scores),
                                 len(rows), *sizes, max(r['elapsed'] for r in rows)])


if __name__ == '__main__':
    main()
