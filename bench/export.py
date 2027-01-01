"""Verify witnesses and produce a portable static snapshot of NPBench results."""
import argparse
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
import csv
import hashlib
import json
import re
import shutil
from statistics import median

from compare import ROOT, NP, OUT, SEEDS, Edges, fox_build, graph_path, verify

SITE = ROOT / 'docs'
SOLVERS = ('cliquefox', 'numvc', 'fast', 'amc')
COLLECTIONS = ('dimacs-ii-clique', 'bhoslib-clique', 'color-additional-cliques')


def load(job):
    record, family, fox_dir = job
    name = record['name']
    path = graph_path(name)
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    edges = Edges(path)
    if record['graph']['normalized_sha256'] != digest:
        raise ValueError(name)
    ref = record['solution']['results']['maximum-clique']
    row = dict(name=name, family=family, n=edges.n,
               m=sum(x.bit_count() for x in edges.bits)//2, target=ref['bks'],
               status=ref['status'], url='https://npbench.roars.dev/search/collection/' +
               record['collection']+'/#'+record['id'], sha256=digest)
    evidence = []
    replacements = {}
    if fox_dir:
        for line in (fox_dir / (name+'.jsonl')).read_text().splitlines():
            trial = json.loads(line)
            if trial['seed'] in replacements:
                raise ValueError(f'duplicate CliqueFox seed on {name}')
            replacements[trial['seed']] = trial
    native = bool(re.fullmatch(r'brock(200|400|800)_[12]', name))
    for group in ('paired', 'fast', 'amc', 'native'):
        log = OUT / group / (name+'.jsonl')
        if group == 'native' and not native:
            continue
        for line in log.read_text().splitlines():
            r = json.loads(line)
            if fox_dir and group == 'paired' and r['solver'] == 'cliquefox':
                r = dict(replacements.pop(r['seed']), solver='cliquefox')
            answer = r.get('answer', r)
            vs = answer['vertices']
            if (r['sha256'] != digest or r['graph'] != name or
                    verify('clique', edges.n, edges, vs) != answer['value']):
                raise ValueError(f'{group} {name}')
            evidence.append(dict(graph=name, sha256=digest, solver=r.get('solver', group),
                                 seed=r['seed'], value=len(vs), cpu=r['cpus'][0] if 'cpus' in r else r['cpu'],
                                 elapsed_s=r['elapsed'], stages=r.get('stages'), vertices=sorted(vs)))
    if replacements:
        raise ValueError(f'unexpected CliqueFox seeds on {name}')
    if len({r['cpu'] for r in evidence}) != 1:
        raise ValueError(f'CPU mismatch for {name}')
    for solver in SOLVERS + (('native',) if native else ()):
        runs = sorted((r for r in evidence if r['solver']==solver), key=lambda r:r['seed'])
        if [r['seed'] for r in runs] != list(SEEDS):
            raise ValueError(f'missing or duplicate trial for {name} {solver}')
        row[solver] = [r['value'] for r in runs]
        if solver == 'amc':
            row['stages'] = [r['stages'] for r in runs]
    return row, evidence


def save(name, rows):
    with (SITE/name).open('w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--local-cliquefox', action='store_true',
                        help='use the trials for the current local CliqueFox binary')
    fox_dir = fox_build() if parser.parse_args().local_cliquefox else None
    catalog = {}
    for p in sorted((NP/'search/api/instance').glob('*.json')):
        record = json.loads(p.read_text())
        if record['collection'] in COLLECTIONS:
            key = record['name'], record['graph']['normalized_sha256']
            catalog[key] = record
    with (NP/'reports/selection.csv').open() as f:
        jobs = [(catalog[r['graph'], r['sha256']], r['family'], fox_dir) for r in csv.DictReader(f)]
    with ProcessPoolExecutor(4) as pool:
        rows, trials = zip(*pool.map(load, jobs))
    if len({r['sha256'] for r in rows}) != len(rows):
        raise ValueError('duplicate instance')
    for file in ('selection.csv', 'workers.csv', 'repeat.csv'):
        shutil.copyfile(NP/'reports'/file, SITE/file)
    save('trials.csv', [t for group in trials for t in group])
    save('results.csv', [dict(**{k:r[k] for k in ('name','family','n','m','target','status')},
                               **{k:median(r[k]) for k in SOLVERS}, url=r['url']) for r in rows])
    (SITE/'data.js').write_text('const graphs = [\n' + ',\n'.join(
        json.dumps(r, separators=(',', ':')) for r in rows) + '\n];\n')
    for key in SOLVERS:
        print(key, Counter((median(r['cliquefox'])>median(r[key])) -
                           (median(r['cliquefox'])<median(r[key])) for r in rows),
              'targets', sum(median(r[key]) >= r['target'] for r in rows))
    for r in rows:
        if 'native' in r or r['name'] in ('frb100-40','C2000.9','keller6','MANN_a81'):
            print(r['name'], r['target'], [median(r[k]) for k in SOLVERS], r.get('native'))
    print('verified', sum(map(len,trials)))


if __name__ == '__main__':
    main()
