"""Compare the fixed cadence with plateau-triggered degree and SeedNet scores."""
from report import report
from trials import BINS, HERE, run

FOLDER = HERE/'local'
SOLVERS = dict(baseline=BINS['baseline'], repair16=HERE/'repair16',
               degree=HERE/'degree', plateau=HERE/'plateau')
STARTS = {'pilot': 1279501, 'repeat': 1381601}

if __name__ == '__main__':
    if not (FOLDER/'trials.csv').exists() and not (FOLDER/'raw').exists():
        run(FOLDER/'raw', SOLVERS, STARTS)
    report(FOLDER, SOLVERS, STARTS)
