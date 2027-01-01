"""Summarize completed blocks only. Optionally revalidate archived solutions."""
from collections import defaultdict
import csv
import json
from statistics import median
import sys

from study import (BUDGETS, Edges, GRAPHS, HASH, OUT, PROBES, SEEDS, benchmark,
                   digest, executable, graph_path)


def report(check):
    writer = csv.writer(sys.stdout)
    writer.writerow(['study', 'seconds', 'graph', 'variant', 'target', 'hits', 'trials',
                     'median_size', 'max_elapsed_s'])
    for section in ['pilot', *map(str, BUDGETS)]:
        budget = 1 if section == 'pilot' else int(section)
        for folder in sorted((OUT / section).glob('*')):
            name = folder.name
            target = int(GRAPHS[name]['target'])
            blocks = defaultdict(dict)
            if check:
                path = graph_path(name)
                if digest(path) != HASH[name]:
                    raise ValueError(name)
                edges = Edges(path)
            for file in folder.glob('*.json'):
                r = json.loads(file.read_text())
                v, seed = r['variant'], r['seed']
                if (r['graph'] != name or r['budget'] != budget or r['sha256'] != HASH[name]
                        or seed in blocks[v] or file.stem != f'{v}-{seed}'):
                    raise ValueError(file)
                if check:
                    binary = OUT / executable(name, v)
                    if r['binary'] != digest(binary):
                        raise ValueError(file)
                    if r['value'] is None:
                        if v not in ('plus', 'rosin') or r['vertices'] or r['elapsed'] < budget:
                            raise ValueError(file)
                    elif benchmark.verify('clique', edges.n, edges, r['vertices']) != r['value']:
                        raise ValueError(file)
                blocks[v][seed] = r
            for v, block in sorted(blocks.items()):
                expected = range(2001, 2031) if v in PROBES else SEEDS
                study = 'probe' if v in PROBES else 'main'
                if section == 'pilot':
                    study, expected = 'pilot', range(3001, 3031)
                if set(block) != set(expected):
                    continue
                values = [r['value'] for r in block.values()]
                hits = sum(x is not None and x >= target for x in values)
                size = '' if v in ('plus', 'rosin') else median(values)
                elapsed = max(r['elapsed'] for r in block.values())
                writer.writerow([study, budget, name, v, target, hits, len(values), size, round(elapsed, 4)])


if __name__ == '__main__':
    report('--check' in sys.argv)
