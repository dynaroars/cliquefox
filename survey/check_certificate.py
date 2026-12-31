"""Check Uğurlu (2026), Appendix A, on both NPBench encodings of frb100-40."""
import argparse
import hashlib
from itertools import combinations
from pathlib import Path
import re
import subprocess

N = 4000
MIS_HASH = '1f94968e4506fa91674e5728ff2d0a54a006e44363302c2c83b188cb2c870066'


def graph(path):
    adj = [0] * N
    with path.open() as f:
        kind, fmt, n, m = next(f).split()
        if (kind, fmt, int(n)) != ('p', 'edge', N):
            raise ValueError(f'wrong header in {path}')
        count = 0
        for line in f:
            kind, a, b = line.split()
            i, j = int(a)-1, int(b)-1
            if kind != 'e' or not 0 <= i < N or not 0 <= j < N or i == j or adj[i] & (1 << j):
                raise ValueError(f'invalid or repeated edge in {path}')
            adj[i] |= 1 << j
            adj[j] |= 1 << i
            count += 1
        if count != int(m):
            raise ValueError(f'edge count mismatch in {path}')
    return adj


def check(pdf, instances):
    text = subprocess.check_output(['pdftotext', '-raw', pdf, '-'], text=True)
    block = re.search(r'INDEPENDENT-SET CERTIFICATE[^:]+:([\d\s]+)\.', text)
    if not block:
        raise ValueError('cannot locate Appendix A in the supplied paper')
    witness = [int(v)-1 for v in block[1].split()]
    if len(witness) != 100 or {v//40 for v in witness} != set(range(100)):
        raise ValueError('expected one vertex from each group')
    path = instances / 'vertex_cover/benchmarks/frb100-40.mis'
    if hashlib.sha256(path.read_bytes()).hexdigest() != MIS_HASH:
        raise ValueError('file differs from the paper')
    original = graph(path)
    clique = graph(instances / 'clique/benchmarks/frb100-40.clq')
    for i, (a, b) in enumerate(zip(original, clique)):
        if a ^ b != ((1 << N)-1) ^ (1 << i):
            raise ValueError(f'complement mismatch at {i+1}')
        if b & (((1 << 40)-1) << (i//40*40)):
            raise ValueError(f'edge within color class at {i+1}')
    if any(not clique[u] & (1 << v) for u, v in combinations(witness, 2)):
        raise ValueError('invalid clique')
    print('Verified complements, 100 color classes of size 40, and a 100-clique.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('paper', type=Path)
    parser.add_argument('--instances', type=Path,
                        default=Path(__file__).resolve().parents[2]/'npbench/instances')
    args = parser.parse_args()
    check(args.paper, args.instances)
