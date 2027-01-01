"""Draw best-so-far curves and export the underlying improvement records."""
import csv
import json
from statistics import median

from frontier import BIN, FOCUS, SEEDS, WORK, graph
from study import ROOT, benchmark, digest

DOCS = ROOT / 'docs'


def plot():
    lines = ['<svg xmlns="http://www.w3.org/2000/svg" width="360" height="510" viewBox="0 0 360 510">',
             '<title>Median best clique size over time in five ten-second runs</title>',
             '<rect width="360" height="510" fill="white"/>',
             '<g font-family="serif" font-size="14">']
    rows, traces = [], []
    for panel, name in enumerate(FOCUS):
        path, edges = graph(name)
        runs = []
        for seed in SEEDS[:5]:
            file = WORK / 'trace/1t/10' / name / f'trace-{seed}.json'
            r = json.loads(file.read_text())
            if (r['graph'] != name or r['seed'] != seed or r['binary'] != digest(BIN / 'cliquefox')
                    or r['sha256'] != digest(path) or r['events'][-1][1] != r['value']
                    or benchmark.verify('clique', edges.n, edges, r['vertices']) != r['value']):
                raise ValueError(file)
            traces.append(r)
            runs.append(r['events'])
            rows.extend((name, seed, t, n) for t, n in r['events'])

        def score(t):
            return median(max((n for s, n in run if s <= t), default=0) for run in runs)

        # Show late improvements at their actual times. Start at one second
        # to avoid compressing the scale with the initial singleton.
        times = sorted({1, 10} | {t for run in runs for t, _ in run if 1 < t < 10})
        low, high = score(1) - 1, score(10) + 1
        lines.append(f'<g transform="translate(0,{panel * 170})"><text x="12" y="18">{name}</text>')
        for n in range(low, high + 1):
            y = 126 - 90 * (n - low) / (high - low)
            lines.append(f'<text x="8" y="{y+5:g}">{n}</text><path d="M32 {y:g}H338" stroke="#ccc"/>')
        for t in (1, 4, 7, 10):
            lines.append(f'<text x="{32+34*(t-1)}" y="148" text-anchor="middle">{t} s</text>')
        steps = f'M32 {126-90*(score(1)-low)/(high-low):g} ' + ' '.join(f'H{32+34*(t-1):.3f} V{126-90*(score(t)-low)/(high-low):g}' for t in times)
        lines.append(f'<path d="{steps}" stroke="#174d75" stroke-width="2" fill="none"/></g>')
    lines.append('</g></svg>')
    (DOCS / 'convergence.svg').write_text('\n'.join(lines) + '\n')
    with (DOCS / 'traces.jsonl').open('w') as f:
        for trace in traces:
            print(json.dumps(trace, separators=(',', ':')), file=f)
    with (DOCS / 'convergence.csv').open('w') as f:
        writer = csv.writer(f, lineterminator='\n')
        writer.writerow(['graph', 'seed', 'elapsed_s', 'size'])
        writer.writerows(rows)


if __name__ == '__main__':
    plot()
