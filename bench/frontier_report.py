"""Verify finished 30-seed blocks and export cliques and timing data."""
import argparse
from collections import defaultdict
import csv
from functools import lru_cache
import json
from pathlib import Path
from statistics import median

from frontier import BIN, GRAPHS, HASH, SEEDS, WORK, benchmark, digest, graph


@lru_cache(maxsize=None)
def checked(name):
    path, edges = graph(name)
    return edges, digest(path.with_suffix('.mis'))


@lru_cache(maxsize=None)
def permutation_hash(name, index):
    return digest(WORK / 'permutations' / f'{name}-{index}.dimacs')


def verify_record(r):
    name = r['graph']
    if r['sha256'] != HASH[name]:
        raise ValueError(name)
    if r['value'] is None:
        late_init = (r['variant'] == 'libmvc' and r['search_s'] is None
                     and r['init_s'] >= r['seconds'])
        if (not (r['variant'] in ('rosin', 'plus') or late_init)
                or r['vertices'] or r['elapsed'] < r['seconds']):
            raise ValueError(r)
    else:
        edges, _ = checked(name)
        if benchmark.verify('clique', edges.n, edges, r['vertices']) != r['value']:
            raise ValueError(r)


def verify_archive(dest):
    # A reader only needs the original graphs, not the matching build directory.
    count = 0
    for filename in ('frontier.jsonl', 'traces.jsonl'):
        with (dest / filename).open() as archive:
            for line in archive:
                verify_record(json.loads(line))
                count += 1
    print('Verified', count, 'records')


def summarize(suites, dest, budget):
    blocks = defaultdict(dict)
    hashes = {}
    for suite in suites:
        for file in sorted((WORK / suite).glob('*t/*/*/*.json')):
            r = json.loads(file.read_text())
            v, seed, name = r['variant'], r['seed'], r['graph']
            w, seconds = r['threads'], r['seconds']
            if budget and seconds != budget:
                continue
            if (file != WORK / suite / f'{w}t' / str(seconds) / name / f'{v}-{seed}.json'
                    or seed not in SEEDS or len(set(r['cpus'])) != w or r['sha256'] != HASH[name]):
                raise ValueError(file)
            key = suite, seconds, name, w, v
            blocks[key][seed] = r
    rows, records = [], []
    for (suite, seconds, name, w, v), block in sorted(blocks.items()):
        if set(block) != set(SEEDS):
            continue
        _, complement = checked(name)
        ulsa = v in ('rosin', 'plus')
        binary = 'cliquefox' if v in ('scale', 'shuffle') else v
        if ulsa and name == 'frb100-40':
            binary += '_100'
        if binary not in hashes:
            hashes[binary] = digest(BIN / binary)
        target = int(GRAPHS[name]['target'])
        values, times = [], []
        for seed in SEEDS:
            r = block[seed]
            expected = complement if ulsa or v == 'libmvc' else HASH[name]
            if v == 'shuffle':
                expected = permutation_hash(name, SEEDS.index(seed) % 5)
            if r['input_sha256'] != expected or r['binary'] != hashes[binary]:
                raise ValueError((name, seed, v))
            verify_record(r)
            if r['value'] is not None:
                values.append(r['value'])
            times.append(r['elapsed'])
            records.append(dict(suite=suite, **r))
        rows.append(dict(suite=suite, seconds=seconds, graph=name, workers=w, variant=v,
                         target=target, trials=len(block), hits=sum(x >= target for x in values),
                         returned=len(values), median_size=median(values) if len(values) == len(block) else '',
                         median_elapsed=round(median(times), 4), max_elapsed=max(times)))
    if not rows:
        raise ValueError('no complete blocks')
    dest.mkdir(exist_ok=True, parents=True)
    with (dest / 'frontier.csv').open('w') as f:
        writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)
    with (dest / 'frontier.jsonl').open('w') as f:
        for record in records:
            print(json.dumps(record, separators=(',', ':')), file=f)
    print(len(rows), 'complete blocks,', len(records), 'trials')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('suites', nargs='+', choices=['compare', 'scale', 'shuffle', 'ablate', 'pilot', 'verify'])
    parser.add_argument('--out', type=Path, default=WORK / 'reports')
    parser.add_argument('--seconds', type=int)
    opts = parser.parse_args()
    if opts.suites == ['verify']:
        verify_archive(opts.out)
    elif 'verify' in opts.suites:
        parser.error('verify takes no suite names')
    else:
        summarize(opts.suites, opts.out, opts.seconds)
