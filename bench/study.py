"""Run from the repository root with the sibling NPBench checkout."""
import csv
import hashlib
import json
import os
from pathlib import Path
import random
import shutil
import subprocess
import sys
import tarfile
import time
import urllib.request
from concurrent.futures import ProcessPoolExecutor

ROOT = Path(__file__).resolve().parents[1]
NP = ROOT.parent / 'npbench'
sys.path.insert(0, str(NP / 'solvers'))
import benchmark
from portfolio import Edges, graph_path

OUT = NP / 'build/foxstudy'
# Keep the running campaign and its source-level ablations on the same revision.
REVISION = 'e311c42e0ad4085d34f5dce0c3c936688d96cfc4'
BASELINE = OUT / 'src/cliquefox'
BUDGETS = (1, 10, 60, 300, 1800)
SEEDS = range(1001, 1121, 4)
FOCUS = ['brock400_3', 'brock400_4']
with (ROOT / 'docs/results.csv').open() as f:
    GRAPHS = {r['name']: r for r in csv.DictReader(f)}
with (ROOT / 'docs/trials.csv').open() as f:
    HASH = {r['graph']: r['sha256'] for r in csv.DictReader(f)}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


PROBES = {
    'feasible': None,
    'grow': ('if (!swap_vertex()', 'if (true || !swap_vertex()'),
    'no_reseed': ('if (restarts > 1', 'if (false && restarts > 1'),
    'no_pair': ('if (blocker_[v] == r', 'if (false && blocker_[v] == r'),
    'no_penalty': ('++penalty_[v]', '(void)v'),
    'no_diversify': ('diversify_ = restarts % 4 != 0;', 'diversify_ = false;'),
}


def probe():
    build(True)
    with ProcessPoolExecutor(8) as pool:
        jobs = [([16+i], [FOCUS[i % 2]], 1, tuple(PROBES), range(2001+i//2, 2031, 4))
                for i in range(8)]
        list(pool.map(lane, jobs))


def build(probes=False):
    OUT.mkdir(parents=True, exist_ok=True)
    if not probes:
        shutil.copy2(NP / 'build/numvc', OUT / 'numvc')
    src, header = (subprocess.check_output(
        ['git', 'show', f'{REVISION}:cliquefox/{filename}'], cwd=ROOT, text=True)
        for filename in ('cliquefox.cpp', 'parallel.hpp'))
    for name in PROBES if probes else ('cliquefox', 'swap', 'repair', 'private'):
        cpp, h = src, header
        if name == 'swap' or probes:
            cpp = cpp.replace('search.solve(profile, repair,', 'search.solve(profile, false,')
        if probes and PROBES[name]:
            before, after = PROBES[name]
            if cpp.count(before) != 1:
                raise ValueError(before)
            cpp = cpp.replace(before, after)
        if name == 'repair':
            # Start from the initial singleton, retaining the same weighted repair.
            cpp = cpp.replace('best_.push_back(rank_[0]);',
                              'best_.push_back(rank_[0]); repair(0); return;')
        if name == 'private':
            h = h.replace('const bool share = opts.threads', 'const bool share = false && opts.threads')
        if name != 'cliquefox' and (cpp, h) == (src, header):
            raise ValueError(name)
        d = OUT / 'src' / name
        d.mkdir(parents=True, exist_ok=True)
        (d / 'parallel.hpp').write_text(h)
        (d / 'cliquefox.cpp').write_text(cpp)
        subprocess.run(['g++', '-O3', '-march=native', '-std=c++17', '-pthread',
                        d / 'cliquefox.cpp', '-o', OUT / name], check=True)


def build_ulsa():
    OUT.mkdir(parents=True, exist_ok=True)
    archive = OUT / 'ulsa.tgz'
    if not archive.exists():
        urllib.request.urlretrieve('https://chrisrosin.com/randomcsp/ulsa.tgz', archive)
    if digest(archive) != 'de223402e0413757908fa38d060241819403b116838cd0daf7ec68ffa4b9db5d':
        raise ValueError('ULSA archive mismatch')
    with tarfile.open(archive) as tar:
        src = tar.extractfile('./ulsa/ulsa.c').read().decode()
    # Rosin's printer assumes domain 40 even for smaller BHOSLIB instances.
    src = src.replace('i*MAXDOMAIN+varval', 'i*domain+varval')
    def compile_variant(name, source):
        for suffix in ('', '_100'):
            # frb100-40 has 1,121 distinct inter-group constraints.
            if suffix:
                source = source.replace('MAXVIOLATIONS 1000', 'MAXVIOLATIONS 1121')
            path = OUT / (name + suffix + '.c')
            path.write_text(source)
            subprocess.run(['gcc', '-std=gnu99', '-mbmi', '-mavx2', '-m64', '-O3',
                            '-funroll-loops', '-fno-strict-aliasing', path, '-lm',
                            '-o', OUT / (name + suffix)], check=True)

    compile_variant('rosin', src)
    operators = (ROOT / 'bench/group_repair.h').read_text()
    src = src.replace('long long int sls(', operators + '\nlong long int sls(')
    src = src.replace('if(numviolations<bestviolations)', """
    if (numupdates % 512 == 0) group_repair(2);
    if (numupdates % 262144 == 0) group_repair(3);
    if(numviolations<bestviolations)""")
    compile_variant('plus', src)


def executable(name, variant):
    if variant == 'shared':
        return 'cliquefox'
    if variant in ('plus', 'rosin') and name == 'frb100-40':
        return variant + '_100'
    return variant


def ulsa(graph, name, seconds, seed, solver):
    n, edges, path = graph
    groups, domain = map(int, name[3:].split('-')[:2])
    if n != groups * domain or groups > 100 or domain > 40:
        raise ValueError(name)
    cmd = [OUT / solver, path.with_suffix('.mis'), str(seed), str(groups), str(domain),
           '1000000000000', '1', '0', '0', '-1']
    start = time.monotonic()
    try:
        result = subprocess.run(cmd, capture_output=True, check=True, text=True, timeout=seconds)
    except subprocess.TimeoutExpired:
        return None, time.monotonic() - start, []
    elapsed = time.monotonic() - start
    line = result.stdout.split('sol 0: ')[1].splitlines()[0]
    witness = list(map(int, line.split()))
    if benchmark.verify('clique', n, edges, witness) != groups:
        raise ValueError(name)
    return groups, elapsed, witness


def lane(job):
    cpus, names, seconds, variants, seeds, *section = job
    os.sched_setaffinity(0, cpus)
    benchmark.BUILD = OUT
    for name in names:
        path = graph_path(name)
        if digest(path) != HASH[name] or int(GRAPHS[name]['n']) > 4096:
            raise ValueError(name)
        edges = Edges(path)
        graph = edges.n, edges, path
        folder = OUT / (section[0] if section else str(seconds)) / name
        folder.mkdir(parents=True, exist_ok=True)
        for seed in seeds:
            order = list(variants)
            if name.startswith('frb') and 'numvc' in order:
                order.extend(('rosin', 'plus'))
            random.Random(name + str(seed)).shuffle(order)
            for variant in order:
                dest = folder / f'{variant}-{seed}.json'
                if dest.exists():
                    continue
                solver = executable(name, variant)
                if variant in ('rosin', 'plus'):
                    value, elapsed, vertices = ulsa(graph, name, seconds, seed, solver)
                else:
                    value, elapsed, vertices = benchmark.run(
                        'clique', graph, solver, seconds, seed, threads=len(cpus), mode='auto')
                row = dict(graph=name, seed=seed, variant=variant, budget=seconds, cpus=cpus,
                           elapsed=elapsed, value=value, vertices=vertices, sha256=HASH[name],
                           binary=digest(OUT / solver))
                tmp = dest.with_suffix('.tmp')
                tmp.write_text(json.dumps(row) + '\n')
                tmp.replace(dest)
        print(seconds, name, variants, len(seeds), flush=True)


def pilot():
    # Separate processor class and seed range from the main comparison.
    with ProcessPoolExecutor(8) as pool:
        jobs = [([16+i], ['frb45-21-2'], 1, ('cliquefox', 'numvc'), range(3001+i, 3031, 8), 'pilot')
                for i in range(8)]
        list(pool.map(lane, jobs))


def campaign():
    cpus = list(range(0, 16, 2))
    rest = sorted(set(GRAPHS) - set(FOCUS), key=lambda n: (not n.startswith('brock'), n))
    priority = ('frb30-15-1', 'frb50-23-3', 'frb100-40', 'frb59-26-3')
    rest[8:] = sorted(rest[8:], key=lambda n: n not in priority)
    with ProcessPoolExecutor(len(cpus)) as pool:
        for seconds in BUDGETS:
            for names in [FOCUS, rest]:
                for width, variants in [(1, ('cliquefox', 'swap', 'repair', 'numvc')),
                                    (4, ('shared', 'private'))]:
                    groups = [cpus[i:i+width] for i in range(0, len(cpus), width)]
                    jobs = []
                    for i, group in enumerate(groups):
                        if names == FOCUS:
                            subset = [names[i % 2]]
                            seeds = SEEDS[i//2::len(groups)//2]
                        else:
                            subset, seeds = names[i::len(groups)], SEEDS
                        jobs.append((group, subset, seconds, variants, seeds))
                    list(pool.map(lane, jobs))


if __name__ == '__main__':
    {'pilot': pilot, 'probe': probe, 'build': build, 'ulsa': build_ulsa, 'run': campaign}[sys.argv[1]]()
