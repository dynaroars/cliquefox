"""Audit a compare_builds.py run and summarize paired solution sizes."""
import argparse
from collections import Counter
import csv
import json
from pathlib import Path

from study import GRAPHS, HASH, Edges, benchmark, digest, graph_path


def check(folder, left, right):
    config = json.loads((folder / 'run.json').read_text())
    names = {Path(p).name for p in config['builds']}
    if left == right or not {left, right} <= names:
        raise ValueError('select two different builds from run.json')
    for path in map(Path, config['builds']):
        if digest(path) != config['hashes'][path.name]:
            raise ValueError(f'changed binary {path}')
        if path.name == 'rosin' and 'rosin_100' in config['hashes']:
            if digest(path.with_name('rosin_100')) != config['hashes']['rosin_100']:
                raise ValueError('changed rosin_100 binary')
    seeds = {config['seed'] + i * config['threads'] for i in range(config['trials'])}
    for name in config['graphs']:
        path = graph_path(name)
        if digest(path) != HASH[name]:
            raise ValueError(f'changed graph {name}')
        edges = Edges(path)
        scores = {}
        with (folder / f'{name}.jsonl').open() as records:
            for record in records:
                row = json.loads(record)
                key = row['binary'], row['seed']
                if (key in scores or row['graph'] != name or key[0] not in names
                        or key[1] not in seeds or row['target'] != int(GRAPHS[name]['target'])):
                    raise ValueError(f'unexpected trial {name} {key}')
                vertices = row['vertices']
                if row['value'] is None and key[0] == 'rosin' and not vertices:
                    scores[key] = None
                    continue
                size = benchmark.verify('clique', edges.n, edges, vertices)
                if size != row['value'] or len(set(vertices)) != size:
                    raise ValueError(f'invalid score {name} {key}')
                scores[key] = size
        for seed in sorted(seeds):
            a, b = scores[left, seed], scores[right, seed]
            if a is None or b is None:
                raise ValueError(f'no paired witness on {name} seed {seed}')
            yield name, seed, a, b


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path)
    parser.add_argument('left')
    parser.add_argument('right')
    parser.add_argument('--csv', type=Path)
    args = parser.parse_args()
    rows = list(check(args.folder, args.left, args.right))
    if args.csv:
        with args.csv.open('x', newline='') as f:
            writer = csv.writer(f, lineterminator='\n')
            writer.writerow(['graph', 'seed', args.left, args.right])
            writer.writerows(rows)
    for suite in ('DIMACS', 'BHOSLIB'):
        pairs = [(a, b) for name, _, a, b in rows
                 if (GRAPHS[name]['family'] == 'frb') == (suite == 'BHOSLIB')]
        counts = Counter((a > b) - (a < b) for a, b in pairs)
        print(suite, args.left, 'wins', counts[1], 'ties', counts[0], 'losses', counts[-1])


if __name__ == '__main__':
    main()
