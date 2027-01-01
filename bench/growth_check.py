"""Compare the feasible baseline against fresh starts and varied growth at one second."""
from concurrent.futures import ProcessPoolExecutor
import csv
import json
import subprocess
from statistics import median

from mechanism import NAMES
from study import BASELINE, ROOT, OUT, GRAPHS, HASH, Edges, benchmark, digest, graph_path, lane


def check():
    source = (BASELINE / 'cliquefox.cpp').read_text()
    for before, after in [
        ('search.solve(profile, repair,', 'search.solve(profile, false,'),
        ('if (restarts > 1 && restarts % 3 == 0 && best_.size() > 2)', 'if (false)'),
        ('candidate_score = diversify_', 'candidate_score = true'),
        ('int score = diversify_', 'int score = false'),
    ]:
        if source.count(before) != 1:
            raise ValueError(before)
        source = source.replace(before, after)
    path = OUT / 'mechanism/growth.cpp'
    path.write_text(source)
    subprocess.run(['g++', '-I', BASELINE, '-O3', '-march=native', '-std=c++17',
                    '-pthread', path, '-o', OUT / 'growth'], check=True)
    jobs = [([16+i], NAMES[:6], 1, ('swap', 'growth'), range(7001+i, 7031, 8), 'growth_check')
            for i in range(8)]
    with ProcessPoolExecutor(8) as pool:
        list(pool.map(lane, jobs))


def report():
    with (ROOT / 'bench/growth_check.csv').open('w') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow(['graph', 'variant', 'trials', 'hits', 'median', 'max_elapsed'])
        for name in NAMES[:6]:
            edges = Edges(graph_path(name))
            target = int(GRAPHS[name]['target'])
            for v in ('swap', 'growth'):
                values, times = [], []
                for seed in range(7001, 7031):
                    path = OUT / 'growth_check' / name / f'{v}-{seed}.json'
                    r = json.loads(path.read_text())
                    size = benchmark.verify('clique', edges.n, edges, r['vertices'])
                    if (size != r['value'] or r['sha256'] != HASH[name]
                            or r['binary'] != digest(OUT / v) or r['seed'] != seed):
                        raise ValueError(path)
                    values.append(size)
                    times.append(r['elapsed'])
                writer.writerow([name, v, len(values), sum(x >= target for x in values),
                                 median(values), max(times)])


if __name__ == '__main__':
    check()
    report()
