"""Repeat all comparisons with fresh seeds and seven additional graphs."""
from report import report
from run import GRAPHS, GRAPHS_TESTED, HERE, SOLVERS, run

EXTRA = sorted(g for g in GRAPHS if g.startswith(('frb50-', 'frb53-', 'frb56-', 'frb59-'))
               and g not in GRAPHS_TESTED)
GRAPHS_CONFIRM = GRAPHS_TESTED + EXTRA
SEEDS_CONFIRM = range(497201, 497211)
FOLDER = HERE / 'confirm'

if __name__ == '__main__':
    if not (FOLDER / 'trials.csv').exists() and not (FOLDER / 'raw').exists():
        run(FOLDER, GRAPHS_CONFIRM, SEEDS_CONFIRM, SOLVERS)
    report(FOLDER, GRAPHS_CONFIRM, SEEDS_CONFIRM, SOLVERS)
