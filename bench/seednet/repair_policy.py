"""Compare dynamic repair predictions with static scores and standard search."""
import csv
from compare_local import compare, usage
from report import report, save
from trials import BINS, HERE, run

FOLDER = HERE / 'policy'
SOLVERS = dict(baseline=BINS['baseline'], plateau=HERE/'plateau',
               pair=HERE/'pair', repairnet=HERE/'repairnet')
STARTS = {'pilot': 1591201, 'repeat': 1617101}

if __name__ == '__main__':
    if not (FOLDER/'trials.csv').exists() and not (FOLDER/'raw').exists():
        run(FOLDER/'raw', SOLVERS, STARTS)
    report(FOLDER, SOLVERS, STARTS)
    with (FOLDER/'trials.csv').open() as f:
        rows = list(csv.DictReader(f))
    pairs = [compare(rows, 'repairnet', c) for c in ('baseline', 'pair', 'plateau')]
    pairs += [compare(rows, c, 'baseline') for c in ('plateau', 'pair')]
    save(FOLDER/'comparisons.csv', pairs)
    save(FOLDER/'usage.csv', [usage(rows, name) for name in SOLVERS if name != 'baseline'])
