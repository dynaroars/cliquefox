"""Repeat a frozen CliqueFox build with disjoint seeds until a verified target hit."""
import argparse
import fcntl
import json
from pathlib import Path

from study import GRAPHS, HASH, Edges, benchmark, digest, graph_path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('binary', type=Path)
    parser.add_argument('graph', choices=GRAPHS)
    parser.add_argument('log', type=Path)
    parser.add_argument('--threads', type=int, default=4)
    parser.add_argument('--seconds', type=int, default=1800)
    parser.add_argument('--seed', type=int, required=True)
    args = parser.parse_args()
    if min(args.threads, args.seconds, args.seed) < 1:
        parser.error('threads, seconds and seed must be positive')
    binary = args.binary.resolve()
    benchmark.BUILD = binary.parent
    path = graph_path(args.graph)
    target = int(GRAPHS[args.graph]['target'])
    identity = dict(graph=args.graph, sha256=HASH[args.graph], binary=digest(binary),
                    threads=args.threads, budget=args.seconds)
    with args.log.open('a+') as log:
        fcntl.flock(log, fcntl.LOCK_EX | fcntl.LOCK_NB)
        edges = Edges(path)
        seed = args.seed
        log.seek(0)
        for line in log:
            row = json.loads(line)
            if any(row[key] != value for key, value in identity.items()) or row['seed'] != seed:
                raise ValueError('incompatible campaign log')
            if benchmark.verify('clique', edges.n, edges, row['vertices']) != row['value']:
                raise ValueError('invalid saved result')
            if row['value'] >= target:
                return
            seed += args.threads
        while True:
            if digest(binary) != identity['binary'] or digest(path) != identity['sha256']:
                raise ValueError('changed solver or graph')
            # benchmark.run checks the reported size and each pair of vertices.
            value, elapsed, vertices = benchmark.run(
                'clique', (edges.n, edges, path), binary.name, args.seconds, seed,
                threads=args.threads, mode='auto')
            if len(set(vertices)) != value:
                raise ValueError('duplicate vertex')
            print(json.dumps(dict(identity, seed=seed, elapsed=elapsed, value=value,
                                  vertices=vertices)), file=log, flush=True)
            if value >= target:
                return
            seed += args.threads


if __name__ == '__main__':
    main()
