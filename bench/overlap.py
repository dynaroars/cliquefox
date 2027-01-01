"""Measure overlap with previously found brock400 cliques on fresh seeds."""
import csv
import json
import os
from concurrent.futures import ProcessPoolExecutor
import subprocess

from mechanism import WORK, NAMES, MODES, LIMIT, build
from study import BASELINE, GRAPHS, Edges, graph_path, benchmark


def compile_trace():
    build()
    source = (WORK / 'measure.cpp').read_text()
    source = source.replace('int peak_before = 0;', '''
        int peak_before = 0;
        std::vector<bool> reference(graph_.n, false);
        std::istringstream input(std::getenv("REFERENCE"));
        int id;
        while (input >> id) reference.at(id-1) = true;
        auto overlap = [&]() {
            int count = 0;
            for (int v : clique_) count += reference[v];
            return count;
        };
        long long stats[2][3][4] = {};
        int high = 0;''')
    source = source.replace('initial = clique_;', '''
            initial = clique_;
            high = overlap();
            auto& counters = stats[seeded][high < 6 ? 0 : high < 9 ? 1 : 2];
            ++counters[0];''')
    source = source.replace('stagnant = best_.size()', '''
                high = std::max(high, overlap());
                stagnant = best_.size()''')
    source = source.replace('if (best_.size() > previous)', '''
            counters[1] += high >= 9;
            counters[2] += high >= 12;
            counters[3] += (int)best_.size() >= target;
            if (best_.size() > previous)''')
    source = source.replace('std::cerr << "measure "', '''
        for (auto& group : stats) for (auto& bin : group)
            std::cerr << "bin " << bin[0] << ' ' << bin[1] << ' ' << bin[2] << ' ' << bin[3] << '\\n';
        std::cerr << "measure "''')
    path = WORK / 'overlap.cpp'
    path.write_text('#include <sstream>\n' + source)
    subprocess.run(['g++', '-I', BASELINE, '-O3', '-march=native', '-std=c++17',
                    '-pthread', path, '-o', WORK / 'overlap'], check=True)


def trace(i):
    os.sched_setaffinity(0, [16+i])
    rows = []
    with (WORK / 'trials.csv').open() as f:
        refs = {r['graph']: json.loads(r['final']) for r in csv.DictReader(f) if r['hit'] == '1'}
    for name in NAMES[:4]:
        path = graph_path(name)
        edges = Edges(path)
        target = int(GRAPHS[name]['target'])
        if benchmark.verify('clique', edges.n, edges, refs[name]) != target:
            raise ValueError(name)
        for seed in range(5001+i, 5031, 8):
            for mode, label in enumerate(MODES):
                env = dict(os.environ, REFERENCE=' '.join(map(str, refs[name])),
                           TARGET=str(target), SCORING=str(mode), RESTARTS=str(LIMIT))
                result = subprocess.run([WORK / 'overlap', path, '30', str(seed), '--mode', 'auto'],
                                        check=True, env=env, capture_output=True, text=True, timeout=35)
                data = json.loads(result.stdout)
                value = benchmark.verify('clique', edges.n, edges, data['vertices'])
                lines = result.stderr.splitlines()
                bins = [list(map(int, l.split()[1:])) for l in lines if l.startswith('bin ')]
                total = sum(b[0] for b in bins)
                hits = sum(b[3] for b in bins)
                if (len(bins) != 6 or hits != (value == target) or (not hits and total != LIMIT)
                        or (hits and data['vertices'] != refs[name])):
                    raise ValueError((name, seed, label))
                for j, b in enumerate(bins):
                    rows.append([name, label, seed, j//3, ['0-5','6-8','9+'][j%3], *b])
    return rows


if __name__ == '__main__':
    compile_trace()
    with ProcessPoolExecutor(8) as pool:
        rows = [r for batch in pool.map(trace, range(8)) for r in batch]
    with (WORK / 'overlap.csv').open('w') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow('graph mode seed reseeded starting_overlap restarts reached9 reached12 hits'.split())
        writer.writerows(rows)
