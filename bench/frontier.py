"""Resume the current-build study without touching historical trials."""
import argparse
import multiprocessing
import fcntl
import json
import os
from pathlib import Path
import random
import re
import subprocess
from concurrent.futures import ProcessPoolExecutor
from time import monotonic

from study import Edges, GRAPHS, HASH, NP, benchmark, digest, graph_path

GRAPHDATA = {}
WORK = NP / 'build/foxnext'
BIN = WORK / 'bin'
FOCUS = ['keller6', 'C2000.9', 'frb100-40']
HARD = FOCUS + [
    'C4000.5', 'frb50-23-2', 'frb50-23-3', 'frb53-24-1', 'frb53-24-2', 'frb53-24-4',
    'frb56-25-1', 'frb56-25-2', 'frb56-25-3', 'frb56-25-4',
    'frb59-26-1', 'frb59-26-2', 'frb59-26-3', 'frb59-26-4',
]
SEEDS = range(410001, 410241, 8)


def graph(name):
    path = graph_path(name)
    if digest(path) != HASH[name]:
        raise ValueError(name)
    edges = Edges(path)
    comp = Edges(path.with_suffix('.mis'))
    mask = (1 << (edges.n + 1)) - 2
    if comp.n != edges.n or any((comp.bits[i] ^ edges.bits[i]) != mask ^ (1 << i)
                                for i in range(1, edges.n + 1)):
        raise ValueError(f'wrong complement for {name}')
    return path, edges


def shuffled(name, path, edges, seed):
    # Five labelings per graph, with six solver seeds per labeling.
    permutation = SEEDS.index(seed) % 5
    labels = list(range(1, edges.n + 1))
    random.Random(81001 + permutation).shuffle(labels)
    labels.insert(0, 0)
    dest = WORK / 'permutations' / f'{name}-{permutation}.dimacs'
    dest.parent.mkdir(exist_ok=True)
    if not dest.exists():
        tmp = dest.with_suffix(f'.{os.getpid()}.tmp')
        with tmp.open('w') as f, path.open() as src:
            f.write(next(src))
            for line in src:
                _, u, v = line.split()
                f.write(f'e {labels[int(u)]} {labels[int(v)]}\n')
        tmp.replace(dest)
    inverse = [0] * len(labels)
    for i, j in enumerate(labels):
        inverse[j] = i
    return dest, inverse


def trial(root, name, seconds, seed, variant, cpus):
    folder = root / str(seconds) / name
    folder.mkdir(parents=True, exist_ok=True)
    dest = folder / f'{variant}-{seed}.json'
    path, edges = GRAPHDATA[name]
    inverse = None
    binary = BIN / variant
    width = len(cpus)
    if variant == 'libmvc':
        args = [path.with_suffix('.mis'), seconds, seed]
    elif variant in ('plus', 'rosin'):
        count, domain = map(int, name[3:].split('-')[:2])
        if count == 100:
            binary = BIN / (variant + '_100')
        args = [path.with_suffix('.mis'), seed, count, domain, 10**12, 1, 0, 0, -1]
    else:
        if variant == 'shuffle':
            path, inverse = shuffled(name, path, edges, seed)
        if variant in ('shuffle', 'trace', 'scale'):
            binary = BIN / 'cliquefox'
        args = [path, seconds, seed, '--threads', width, '--mode', 'auto']
        if variant == 'trace':
            args.append('--trace')
    if dest.exists():
        previous = json.loads(dest.read_text())
        if (previous['binary'] != digest(binary) or previous['sha256'] != HASH[name]
                or previous['input_sha256'] != digest(Path(args[0]))
                or previous['threads'] != width or previous['variant'] != variant
                or previous['seed'] != seed or previous['seconds'] != seconds or previous['graph'] != name):
            raise ValueError(f'incompatible cached trial {dest}')
        return
    record = dict(graph=name, variant=variant, seconds=seconds, seed=seed, cpus=cpus,
                  sha256=HASH[name], input_sha256=digest(Path(args[0])),
                  binary=digest(binary), threads=width)
    partial = variant in ('plus', 'rosin')
    start = monotonic()
    try:
        proc = subprocess.run([str(binary), *map(str, args)], text=True, capture_output=True,
                              timeout=seconds if partial else seconds + 15, check=True)
        elapsed = monotonic() - start
    except subprocess.TimeoutExpired:
        if not partial:
            raise
        elapsed = monotonic() - start
        vs = []
    else:
        if partial:
            line = proc.stdout.split('sol 0: ')[1].splitlines()[0]
            vs = list(map(int, line.split()))
            if len(vs) != count:
                raise ValueError('incomplete assignment')
        elif variant == 'libmvc':
            vs = list(map(int, proc.stdout.split()))
            init, *search = map(float, proc.stderr.split())
            if bool(vs) != bool(search):
                raise ValueError('inconsistent LibMVC timing')
            record.update(init_s=init, search_s=search[0] if search else None)
        else:
            profile = re.search(r'plan=(\S+).*profile_us=(\S+)', proc.stderr)
            if profile:
                record.update(plan=profile[1], profile_us=float(profile[2]))
            ans = json.loads(proc.stdout)
            vs = ans['vertices']
            if len(vs) != ans['value']:
                raise ValueError('inconsistent objective')
            if inverse:
                vs = [inverse[v] for v in vs]
            if variant == 'trace':
                events = []
                for line in proc.stderr.splitlines():
                    if line.startswith('{'):
                        e = json.loads(line)
                        if benchmark.verify('clique', edges.n, edges, e['witness']) != e['value']:
                            raise ValueError('bad trace')
                        events.append([e['elapsed_s'], e['value']])
                if events[-1][1] != len(vs):
                    raise ValueError('incomplete trace')
                record['events'] = events
        if vs or variant != 'libmvc':
            benchmark.verify('clique', edges.n, edges, vs)
    record.update(elapsed=round(elapsed, 6), value=len(vs) or None, vertices=vs)
    tmp = dest.with_suffix('.tmp')
    tmp.write_text(json.dumps(record) + '\n')
    tmp.replace(dest)


def lane(job):
    root, cpus, jobs = job
    os.sched_setaffinity(0, cpus)
    for name, seconds, seed, variants in jobs:
        order = list(variants)
        random.Random(f'{name}-{seed}-{seconds}').shuffle(order)
        for variant in order:
            trial(root, name, seconds, seed, variant, cpus)


def run(args):
    root = WORK / args.suite
    root.mkdir(exist_ok=True)
    lock = (root / 'lock').open('w')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    cpus = args.cpus
    if not set(cpus) <= os.sched_getaffinity(0) or len(set(cpus)) != len(cpus):
        raise ValueError('invalid CPU set')
    widths = (1, 2, 4, 8) if args.suite == 'scale' else (args.threads,)
    # Load each graph once and share its read-only bitsets with forked workers.
    with ProcessPoolExecutor(min(4, len(cpus))) as pool:
        for name, data in zip(args.graphs, pool.map(graph, args.graphs)):
            GRAPHDATA[name] = data
    for seconds in args.seconds:
        for width in widths:
            if len(cpus) % width:
                raise ValueError('incomplete worker group')
            groups = [cpus[i:i+width] for i in range(0, len(cpus), width)]
            jobs = []
            for seed in list(SEEDS)[:args.trials]:
                for name in args.graphs:
                    variants = args.variants or [args.suite]
                    if args.suite == 'compare':
                        variants = ['cliquefox', 'libmvc']
                        if name.startswith('frb'):
                            variants += ['rosin', 'plus']
                    jobs.append((name, seconds, seed, variants))
            path = root / f'{width}t'
            with ProcessPoolExecutor(len(groups), mp_context=multiprocessing.get_context('fork')) as pool:
                list(pool.map(lane, [(path, group, jobs[i::len(groups)])
                                     for i, group in enumerate(groups)]))
            print(args.suite, seconds, width, 'complete', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('suite', choices=['compare', 'trace', 'scale', 'shuffle', 'ablate', 'pilot'])
    parser.add_argument('--cpus', type=lambda x: list(map(int, x.split(','))), default=list(range(16, 24)))
    parser.add_argument('--graphs', nargs='+', choices=list(GRAPHS), default=HARD)
    parser.add_argument('--trials', type=int, choices=range(1, 31), default=30)
    parser.add_argument('--seconds', type=int, nargs='+', default=[1])
    parser.add_argument('--threads', type=int, default=1)
    parser.add_argument('--variants', nargs='+')
    args = parser.parse_args()
    if bool(args.variants) != (args.suite in ('ablate', 'pilot')):
        parser.error('specify --variants for ablate or pilot only')
    if min(args.seconds) < 1 or not 1 <= args.threads <= 8:
        parser.error('use positive budgets and one to eight workers')
    run(args)
