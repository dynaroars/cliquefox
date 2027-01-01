"""Run CliqueFox, AMC or FastWClq on NPBench's normalized graphs."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from time import monotonic
import tarfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
NP = ROOT.parent / 'npbench'
sys.path.insert(0, str(NP / 'solvers'))
from portfolio import Edges, graph_path
from benchmark import verify

OUT = NP / 'build/followup'
SEEDS = range(101, 106)


def compile_amc(build, native=False):
    # Only emit the existing result after initialization and each completed stage.
    src = ROOT / 'src'
    code = (src / 'maxclique.cc').read_text()
    marks = ('sol.push_back(theGreedyClique);',
             'parallelLocalOpt(sol,mVertices,iStage,iCycle,nVertices,nEdges);')
    for mark in (() if native else marks):
        if code.count(mark) != 1:
            raise ValueError('check AMC checkpoint locations')
        code = code.replace(mark, mark + '\n    printBestSol(sol,nVertices,nEdges);')
    subprocess.run(['g++', '-O3', '-march=native', '-std=c++11', '-I', src, '-x', 'c++',
                    '-', '-o', build / ('native' if native else 'amc')], input=code, text=True, check=True)


def compile_fast(build):
    archive = NP / 'build/fastwclq/fast.tar.gz'
    archive.parent.mkdir(exist_ok=True)
    if not archive.exists():
        urllib.request.urlretrieve('https://lcs.ios.ac.cn/~caisw/Code/graphs/fastwclq.tar.gz', archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != '20b8b03b47da48ae6a470ecb47df7b23229ff64f3056b428199f7e2eb55a3db5':
        raise ValueError('FastWClq archive changed')
    with tarfile.open(archive) as tar:
        for name in ['basic.h', 'upper_bound.h', 'fastwclq.cpp']:
            (build / name).write_bytes(tar.extractfile('fastwclq/'+name).read())
    code = (build / 'fastwclq.cpp').read_text()
    checkpoint = ' cout << "found"; for (int v : best_solution) cout << " " << v; cout << endl;'
    for mark in ('best_solution.swap(solution);', 'best_solution_try = tries;'):
        if code.count(mark) != 1:
            raise ValueError('check FastWClq checkpoint locations')
        code = code.replace(mark, mark + checkpoint)
    subprocess.run(['g++', '-O3', '-march=native', '-std=c++11', '-I', build, '-x', 'c++',
                    '-', '-o', build / 'fast'], input=code, text=True, check=True)


def binary_graph(path, edges):
    # The binary DIMACS triangle includes the diagonal, MSB first.
    n = edges.n
    m = sum(x.bit_count() for x in edges.bits) // 2
    header = f'p edge {n} {m}\n'.encode()
    reverse = bytes(int(f'{i:08b}'[::-1], 2) for i in range(256))
    with path.open('wb') as stream:
        stream.write(f'{len(header)}\n'.encode() + header)
        for i in range(n):
            row = (edges.bits[i+1] >> 1) & ((1 << i)-1)
            stream.write(row.to_bytes(i//8+1, 'little').translate(reverse))


def fox_build():
    binary = ROOT / 'target/release/cliquefox'
    return OUT / 'cliquefox' / hashlib.sha256(binary.read_bytes()).hexdigest()


def collect(job):
    name, digest, cpu, solver, build = job
    os.sched_setaffinity(0, {cpu})
    target = build / (name + '.jsonl')
    graph = graph_path(name)
    if hashlib.sha256(graph.read_bytes()).hexdigest() != digest:
        raise ValueError(name)
    if target.exists():
        return
    edges = Edges(graph)
    path = build / (name + '.input')
    if solver == 'cliquefox':
        path = graph
    elif solver != 'fast':
        binary_graph(path, edges)
    else:
        with path.open('w') as f, graph.open() as original:
            f.write(next(original))
            for i in range(1, edges.n+1):
                f.write(f'v {i} 1\n')
            f.writelines(original)
    rows = []
    for seed in SEEDS:
        cmd = [build / solver, path, str(seed)]
        if solver == 'cliquefox':
            cmd = [build / solver, path, '1', str(seed), '--mode', 'auto']
        elif solver == 'fast':
            cmd.extend(['1', '4', '64'])
        start = monotonic()
        try:
            proc = subprocess.run(cmd, capture_output=True,
                                  timeout={'native': 60, 'cliquefox': 5}.get(solver, 1), check=True)
            output, complete = proc.stdout, True
        except subprocess.TimeoutExpired as exc:
            if solver in ('native', 'cliquefox'):
                raise
            output, complete = exc.stdout or b'', False
        elapsed = monotonic() - start
        if solver == 'cliquefox':
            answer = json.loads(output)
            vertices, size, stages = answer['vertices'], answer['value'], None
        elif solver == 'fast':
            found = re.findall(rb'^found ([0-9 ]+)\n', output, re.M)
            if not found:
                raise ValueError(f'{name} seed {seed} had no checkpoint')
            vertices = list(map(int, found[-1].split()))
            size, stages = len(vertices), None
        else:
            checkpoints = re.findall(rb'cliq_siz: (\d+) .*?clique: \(([0-9,]+)\) seed: \d+\n', output)
            if not checkpoints:
                raise ValueError(f'{name} seed {seed} had no checkpoint')
            size, witness = checkpoints[-1]
            vertices = [int(v)+1 for v in witness.split(b',')]
            stages = 25 if complete else min(25, len(checkpoints)-1)
        if verify('clique', edges.n, edges, vertices) != int(size):
            raise ValueError(name)
        rows.append(dict(graph=name, sha256=digest, cpu=cpu, seed=seed, value=int(size),
                         vertices=vertices, complete=complete, elapsed=round(elapsed, 5),
                         stages=stages))
    if solver != 'cliquefox':
        path.unlink()
    tmp = target.with_suffix('.tmp')
    tmp.write_text(''.join(json.dumps(row)+'\n' for row in rows))
    tmp.replace(target)
    print(name, flush=True)


def lane(jobs):
    for job in jobs:
        collect(job)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('solver', choices=['cliquefox', 'fast', 'amc', 'native'])
    solver = parser.parse_args().solver
    build = fox_build() if solver == 'cliquefox' else OUT / solver
    build.mkdir(parents=True, exist_ok=True)
    if solver == 'cliquefox':
        binary = build / solver
        data = (ROOT / 'target/release/cliquefox').read_bytes()
        if hashlib.sha256(data).hexdigest() != build.name:
            raise RuntimeError('CliqueFox changed during setup')
        binary.write_bytes(data)
        binary.chmod(0o755)
    elif solver == 'fast':
        compile_fast(build)
    else:
        compile_amc(build, solver == 'native')
    jobs = {}
    with (NP/'reports/selection.csv').open() as f:
        for r in csv.DictReader(f):
            name = r['graph']
            if solver == 'native' and not re.fullmatch(r'brock(200|400|800)_[12]', name):
                continue
            with (OUT/'paired'/(name+'.jsonl')).open() as log:
                cpu = json.loads(next(log))['cpus'][0]
            jobs.setdefault(cpu, []).append((name, r['sha256'], cpu, solver, build))
    with ProcessPoolExecutor(len(jobs)) as pool:
        list(pool.map(lane, jobs.values()))
    missing = [g for batch in jobs.values() for g, *_ in batch if not (build/(g+'.jsonl')).exists()]
    if missing:
        raise RuntimeError(missing)
