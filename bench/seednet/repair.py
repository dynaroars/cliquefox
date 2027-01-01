"""Use a random greedy start and consult cached scores only for repair ties."""
from trials import HERE, BINS, run
from report import report

FOLDER = HERE/'repair'
SOLVERS = dict(baseline=BINS['baseline'], repair1=HERE/'repair1', repair16=HERE/'repair16')
STARTS = {'pilot': 1058301, 'repeat': 1069401}

if __name__ == '__main__':
    if not (FOLDER/'trials.csv').exists() and not (FOLDER/'raw').exists():
        run(FOLDER/'raw', SOLVERS, STARTS)
    report(FOLDER, SOLVERS, STARTS)
