"""Compare the same graph and seed pairs with a fixed repair budget."""
import csv
from statistics import median
from compare_local import compare
from repair_policy import FOLDER, STARTS
from report import report, save
from trials import run

ROOT = FOLDER / 'steps'
BINS = {s: FOLDER / f'fixed-{s}' for s in ('baseline', 'repairnet')}
LIMIT = 1_000_000


if __name__ == '__main__':
    if not (ROOT/'trials.csv').exists() and not (ROOT/'raw').exists():
        run(ROOT/'raw', BINS, STARTS, LIMIT)
    report(ROOT, BINS, STARTS)
    with (ROOT/'trials.csv').open() as f:
        rows = list(csv.DictReader(f))
    full = {}
    for r in rows:
        capped = int(r['capped'])
        if int(r['step_limit']) != LIMIT or capped != int(int(r['value']) < int(r['target'])):
            raise ValueError(r)
        if capped:
            full.setdefault((r['graph'], r['seed']), {})[r['solver']] = float(r['elapsed'])
    ratios = [v['repairnet'] / v['baseline'] for v in full.values() if len(v) == 2]
    stats = compare(rows, 'repairnet', 'baseline')
    stats.update(both_capped=len(ratios), median_time_ratio=round(median(ratios), 4))
    save(ROOT/'comparison.csv', [stats])
    print(stats)
