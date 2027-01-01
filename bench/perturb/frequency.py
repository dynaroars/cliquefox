"""Select one fixed interval by pilot hits, then test it against both controls."""
import csv
from pathlib import Path
import sys

from confirm import GRAPHS_CONFIRM
from report import report
from run import HERE, GRAPHS_TESTED, run

CONTROLS = ('baseline', 'random')
CANDIDATES = ('every8', 'every32', 'every128', 'every512')


def evaluate(folder, graphs, seeds, solvers):
    if not (folder / 'trials.csv').exists() and not (folder / 'raw').exists():
        run(folder, graphs, seeds, solvers)
    report(folder, graphs, seeds, solvers)


def select(folder):
    with (folder / 'summary.csv').open() as f:
        scores = {r['solver']: (int(r['hits']), int(r['total_gain']))
                  for r in csv.DictReader(f) if r['graph'] == 'ALL'}
    # Break remaining ties in favor of the least frequent intervention.
    return max(reversed(CANDIDATES), key=scores.__getitem__)


if __name__ == '__main__':
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / 'frequency'
    pilot = root / 'pilot'
    evaluate(pilot, GRAPHS_TESTED, range(571301, 571309), CONTROLS + CANDIDATES)
    selected = select(pilot)
    print('Selected', selected, flush=True)
    evaluate(root / 'repeat', GRAPHS_CONFIRM, range(687401, 687421), CONTROLS + (selected,))
