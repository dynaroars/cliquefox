"""Aggregate the independent overlap and reseeding checks."""
import csv
from collections import Counter, defaultdict

from mechanism import WORK
from study import ROOT


def aggregate(source, keys, measures):
    totals = defaultdict(Counter)
    with (WORK / source).open() as f:
        for row in csv.DictReader(f):
            key = tuple(row[k] for k in keys)
            totals[key].update({k: int(row[k]) for k in measures})
            totals[key]['rows'] += 1
    with (ROOT / 'bench' / source).open('w') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow([*keys, 'trials', *measures])
        for key, block in sorted(totals.items()):
            if block['rows'] != 30:
                raise ValueError(key)
            writer.writerow([*key, block['rows'], *(block[k] for k in measures)])


if __name__ == '__main__':
    aggregate('overlap.csv', ['graph', 'mode', 'reseeded', 'starting_overlap'],
              ['restarts', 'reached9', 'reached12', 'hits'])
    aggregate('reseed.csv', ['graph', 'mode', 'variant'], ['hit'])
