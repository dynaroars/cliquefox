"""Generate the static results page from the verified snapshot."""
import csv
from collections import defaultdict
from html import escape
from pathlib import Path

DOCS = Path(__file__).resolve().parents[1] / 'docs'
SOLVERS = dict(cliquefox='CliqueFox', numvc='NuMVC', fast='FastWClq', amc='AMC')
STATUS = {'lower-bound': 'lower bound', 'proven-optimum': 'proven optimum',
          'author-reported-optimum': 'author-reported optimum'}


def render():
    with (DOCS / 'results.csv').open() as f:
        graphs = list(csv.DictReader(f))
    trials = defaultdict(dict)
    with (DOCS / 'trials.csv').open() as f:
        for row in csv.DictReader(f):
            trials[row['graph'], row['solver']][int(row['seed'])] = int(row['value'])
    yield '''<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>CliqueFox results</title>
<link rel="stylesheet" href="https://roars.dev/files/org.css">
<h1>CliqueFox results</h1>
<p><a href="index.html">CliqueFox</a> · <a href="results.csv">Medians</a> · <a href="trials.csv">Trials and cliques</a></p>
<p>Each score is the median clique size over five seeds, with one worker and one second per run.
Wins, ties and losses compare CliqueFox with the solver in each row.
A hit means the median reached the NPBench target.</p>
<table>
<tr><th>Solver</th><th>Hits</th><th>Wins</th><th>Ties</th><th>Losses</th></tr>'''
    for key, label in SOLVERS.items():
        hits = sum(int(g[key]) >= int(g['target']) for g in graphs)
        diff = [int(g['cliquefox']) - int(g[key]) for g in graphs]
        scores = [sum(d > 0 for d in diff), diff.count(0), sum(d < 0 for d in diff)]
        if key == 'cliquefox':
            scores = ['–'] * 3
        yield f'<tr><th>{label}</th><td>{hits}/{len(graphs)}</td>' + ''.join(
            f'<td>{n}</td>' for n in scores) + '</tr>'
    yield '''</table>
<h2>Per graph</h2>
<p>Open a graph to see the five runs.
The numbers beside its name give the CliqueFox median and the target.
A lower bound can improve.</p>'''
    for met, title in [(False, 'Below target'), (True, 'Target reached')]:
        yield f'<h3>{title}</h3>'
        for g in graphs:
            if (int(g['cliquefox']) >= int(g['target'])) != met:
                continue
            name = g['name']
            yield f'''<details id="{escape(name)}">
<summary>{escape(name)} · {g['cliquefox']} / {g['target']}</summary>
<p>{g['n']} vertices, {g['m']} edges.
<a href="{escape(g['url'])}">NPBench</a> lists {g['target']} as a {STATUS[g['status']]}.</p>
<table><tr><th>Seed</th><th>101</th><th>102</th><th>103</th><th>104</th><th>105</th><th>Median</th></tr>'''
            for key, label in SOLVERS.items():
                values = trials[name, key]
                yield f'<tr><th>{label}</th>' + ''.join(
                    f'<td>{values[i]}</td>' for i in range(101, 106)) + f"<td>{g[key]}</td></tr>"
            yield '</table></details>'
    yield '</html>'


if __name__ == '__main__':
    (DOCS / 'results.html').write_text('\n'.join(render()) + '\n')
