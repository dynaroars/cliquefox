"""Separate growth and exchange scoring under a fixed restart budget."""
import csv
import json
import os
from concurrent.futures import ProcessPoolExecutor
from statistics import mean, median
import subprocess

from study import BASELINE, ROOT, OUT, GRAPHS, HASH, Edges, benchmark, digest, graph_path

WORK = OUT / 'mechanism'
NAMES = [f'brock400_{i}' for i in range(1, 5)] + [
    'gen400_p0.9_55', 'san400_0.7_3', 'sanr400_0.7', 'sanr400_0.5']
MODES = ['mixed', 'degree', 'growth', 'exchange', 'both', 'random']
LIMIT = 2000


def build():
    WORK.mkdir(parents=True, exist_ok=True)
    source = (BASELINE / 'cliquefox.cpp').read_text()

    def edit(before, after):
        nonlocal source
        if source.count(before) != 1:
            raise ValueError(before)
        source = source.replace(before, after)

    edit('bool diversify_ = false;', '''
    bool diversify_ = false;
    const int mode = std::atoi(std::getenv("SCORING"));
    bool varied(int phase) const {
        return mode == 0 ? diversify_ : mode == 5 || ((mode - 1) & phase);
    }''')
    edit('candidate_score = diversify_', 'candidate_score = varied(1)')
    edit('int score = diversify_', 'int score = varied(2)')
    edit('++penalty_[v];', 'penalty_[v] += mode != 5;')
    edit('search.solve(profile, repair, long_search);', 'search.solve(profile, false, false);')
    edit('std::int64_t restarts = 0, last_gain = 0;', '''
        std::int64_t restarts = 0, last_gain = 0;
        const int target = std::atoi(std::getenv("TARGET"));
        const int limit = std::atoi(std::getenv("RESTARTS"));
        std::vector<int> initial;
        std::int64_t start_moves = 0;
        int peak_before = 0;
        bool seeded = false;''')
    edit('const auto previous = best_.size();', '''
            const auto previous = best_.size();
            peak_before = previous;
            seeded = restarts > 1 && restarts % 3 == 0 && previous > 2;''')
    edit('int stagnant = 0;', '''
            initial = clique_;
            start_moves = moves_;
            int stagnant = 0;''')
    edit('while (stagnant < plateau_limit)', 'while (stagnant < plateau_limit && (int)best_.size() < target)')
    edit('if (dense && !expired()) {', '''
            // This marker is outside the restart loop.
            std::cerr << "measure " << restarts << ' ' << moves_ << ' ' << peak_before
                      << ' ' << seeded << ' ' << moves_ - start_moves << ' ' << diversify_;
            for (int v : initial) std::cerr << ' ' << v + 1;
            std::cerr << '\\n';
        if (dense && !expired()) {''')
    edit('if (std::chrono::steady_clock::now() >= phase_end) break;',
         'if (restarts >= limit || (int)best_.size() >= target) break;')
    path = WORK / 'measure.cpp'
    path.write_text(source)
    subprocess.run(['g++', '-I', BASELINE, '-O3', '-march=native', '-std=c++17',
                    '-pthread', path, '-o', WORK / 'measure'], check=True)


def run(i):
    os.sched_setaffinity(0, [16+i])
    rows = []
    for name in NAMES:
        path = graph_path(name)
        if digest(path) != HASH[name]:
            raise ValueError(name)
        edges = Edges(path)
        degree = [b.bit_count() for b in edges.bits]
        target = int(GRAPHS[name]['target'])
        for seed in range(4001+i, 4031, 8):
            for mode, label in enumerate(MODES):
                cmd = [WORK / 'measure', path, '30', str(seed), '--mode', 'auto']
                result = subprocess.run(cmd, capture_output=True, check=True, text=True, timeout=35,
                    env=dict(os.environ, SCORING=str(mode), TARGET=str(target), RESTARTS=str(LIMIT)))
                data = json.loads(result.stdout)
                final = data['vertices']
                value = benchmark.verify('clique', edges.n, edges, final)
                line, = [s for s in result.stderr.splitlines() if s.startswith('measure ')]
                n, moves, before, reused, last_moves, varied, *initial = map(int, line.split()[1:])
                benchmark.verify('clique', edges.n, edges, initial)
                hit = value >= target
                if value != data['value'] or not (1 <= n <= LIMIT) or (not hit and n != LIMIT):
                    raise ValueError((name, label, seed, n, value))
                rows.append(dict(graph=name, mode=label, seed=seed, hit=int(hit), size=value,
                                 restarts=n, moves=moves, previous=before, reseeded=reused,
                                 last_moves=last_moves, mixed_varied=varied if mode == 0 else '',
                                 initial_size=len(initial), overlap=len(set(initial) & set(final)),
                                 final_degree=round(mean(degree[v] for v in final), 3),
                                 initial=initial, final=final))
        print(i, name, flush=True)
    return rows


def main():
    build()
    with ProcessPoolExecutor(8) as pool:
        rows = [r for batch in pool.map(run, range(8)) for r in batch]
    with (WORK / 'trials.csv').open('w') as f:
        writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)
    with (ROOT / 'bench/mechanism.csv').open('w') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow(['graph', 'mode', 'hits', 'trials', 'median_size', 'median_restarts_capped',
                         'median_moves', 'hits_after_swaps', 'median_initial_overlap_on_hits'])
        for g in NAMES:
            for mode in MODES:
                group = [r for r in rows if r['graph'] == g and r['mode'] == mode]
                hits = [r for r in group if r['hit']]
                writer.writerow([g, mode, len(hits), len(group),
                                 *(median(r[k] for r in group) for k in ('size','restarts','moves')),
                                 sum(r['last_moves'] > 0 for r in hits),
                                 median(r['overlap'] for r in hits) if hits else ''])


if __name__ == '__main__':
    main()
