"""Measure starting conflicts separately from timed runs."""
from concurrent.futures import ProcessPoolExecutor
import csv
import re
import subprocess
from trials import HERE, NAMES, graph_path


def measure(name):
    results = []
    for seed in range(818101, 818106):
        row = dict(graph=name, seed=seed)
        for variant in ('control', 'probe'):
            budget = '2' if name == 'frb100-40' else '0.25'
            p = subprocess.run([HERE/variant, graph_path(name), budget, str(seed)],
                               capture_output=True, check=True, text=True)
            match = re.search(r'initial_conflicts=(\d+)', p.stderr)
            if not match or (variant == 'probe' and 'guided=1' not in p.stderr):
                raise ValueError((name, seed, p.stderr[:200]))
            row[variant] = int(match[1])
        results.append(row)
    return results


if __name__ == '__main__':
    with ProcessPoolExecutor(3) as pool:
        data = [row for batch in pool.map(measure, NAMES) for row in batch]
    with (HERE/'initial.csv').open('x') as f:
        writer = csv.DictWriter(f, fieldnames=data[0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(data)
    for key in ('control', 'probe'):
        print(key, sum(row[key] for row in data) / len(data))
