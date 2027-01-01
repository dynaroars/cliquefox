"""Run against the local build with make test."""
from itertools import combinations
import json
from pathlib import Path
import random
import subprocess
import tempfile
import unittest


class CliqueFoxTests(unittest.TestCase):
    def solve(self, n, edges, mode, threads=1, plan=None, seconds=0.05):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'graph.dimacs'
            path.write_text(f'p edge {n} {len(edges)}\n' +
                            ''.join(f'e {u} {v}\n' for u, v in sorted(edges)))
            flags = ['--mode', mode] if mode else []
            result = subprocess.run([Path(__file__).with_name('cliquefox'), path, str(seconds), '42',
                                     '--threads', str(threads), *flags, '--diagnostics'],
                                    check=True, capture_output=True, text=True, timeout=5)

        if plan:
            self.assertIn(f'plan={plan} ', result.stderr)

        def verify(vertices):
            self.assertEqual(len(vertices), len(set(vertices)))
            self.assertTrue(all(1 <= v <= n for v in vertices))
            self.assertTrue(all(pair in edges for pair in combinations(sorted(vertices), 2)))

        answer = json.loads(result.stdout)
        verify(answer['vertices'])
        self.assertEqual(answer['value'], len(answer['vertices']))
        workers = [json.loads(line) for line in result.stderr.splitlines() if line.startswith('{')]
        self.assertEqual(len(workers), threads)
        for worker in workers:
            verify(worker['vertices'])
            if worker['fresh']:
                self.assertTrue(all(e['kind'] == 'local' for e in worker['events']))
                self.assertTrue(all(s['phase'] == 'swap' for s in worker['samples']))
            for sample in worker['samples']:
                if sample['phase'] == 'swap':
                    verify(sample['current'])
        self.assertEqual(answer['value'], max(len(w['vertices']) for w in workers))
        return answer['value'], [w['fresh'] for w in workers]

    def test_word_boundaries(self):
        for n in (0, 1, 63, 64, 65, 127, 128, 129):
            with self.subTest(n=n):
                # A unique maximum clique straddles the final word boundary.
                vertices = sorted({v for v in (1, 63, 64, 65, 127, 128, n) if 1 <= v <= n})
                edges = set(combinations(vertices, 2))
                size, roles = self.solve(n, edges, 'fresh')
                self.assertEqual(size, len(vertices))
                self.assertEqual(roles, [True])

    def test_partition(self):
        # Each of eight groups is independent. Consecutive groups forbid
        # choosing equal offsets, so any alternating assignment is feasible.
        for width in (4, 15, 23, 64):
            n = 8 * width
            edges = {(u+1, v+1) for u, v in combinations(range(n), 2)
                     if u // width != v // width and v - u != width}
            size, _ = self.solve(n, edges, 'auto', plan='grouped')
            self.assertEqual(size, 8)

    def test_default_parallel_partition(self):
        edges = {(u+1, v+1) for u, v in combinations(range(64), 2)
                 if u // 8 != v // 8 and v - u != 8}
        size, roles = self.solve(64, edges, None, 2, plan='grouped')
        self.assertEqual((size, roles), (8, [False, False]))

    def test_shuffled_partition(self):
        rng = random.Random(915)
        n, width = 136, 17
        labels = list(range(1, n + 1))
        rng.shuffle(labels)
        edges = {tuple(sorted((labels[u], labels[v]))) for u, v in combinations(range(n), 2)
                 if u // width != v // width and v - u != width}
        size, _ = self.solve(n, edges, 'auto', plan='grouped')
        self.assertEqual(size, 8)

    def test_infeasible_assignment(self):
        # Three groups are mutually incompatible. The remaining five plus
        # any one of the three form a maximum clique.
        n = 40
        edges = {(u+1, v+1) for u, v in combinations(range(n), 2)
                 if u // 5 != v // 5 and v >= 15}
        size, _ = self.solve(n, edges, 'auto', plan='grouped')
        self.assertEqual(size, 6)
        edges.add((1, 2))
        self.solve(n, edges, 'auto', plan='dense-repair')

    def test_triangle_reduction(self):
        # All four triples of a four-vertex core occur four times. Any
        # two core vertices are compatible with all 16 triangles.
        n = 52
        labels = list(range(1, n + 1))
        random.Random(843).shuffle(labels)
        edges = set(combinations(range(1, n + 1), 2))
        for i, anchors in enumerate(list(combinations(labels[:4], 3)) * 4):
            leaves = labels[4+3*i:7+3*i]
            for u, v in [*combinations(leaves, 2), *zip(leaves, anchors)]:
                edges.remove(tuple(sorted((u, v))))
        size, _ = self.solve(n, edges, 'auto', plan='triples')
        self.assertEqual(size, 18)
        # An extra nonedge between triangles violates the reduction.
        edges.remove(tuple(sorted((labels[4], labels[7]))))
        self.solve(n, edges, 'auto', plan='dense-repair')

    def test_sparse_conflicts(self):
        # In a complete graph minus disjoint pairs, the last partial word
        # contains an unpaired vertex and the optimum includes it.
        n = 513
        edges = {(u, v) for u, v in combinations(range(1, n + 1), 2)
                 if not (u % 2 and v == u + 1)}
        size, _ = self.solve(n, edges, 'auto', seconds=0.3)
        self.assertEqual(size, 257)

    def test_vertex_parser(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'edge.dimacs'
            for edge in ('0 1', '1 4', '1', '-1 2', '4294967297 2', '1 2x'):
                path.write_text('p edge 3 1\ne ' + edge)
                r = subprocess.run([Path(__file__).with_name('cliquefox'), path, '0.01'],
                                   capture_output=True, timeout=5)
                self.assertEqual(r.returncode, 2, edge)

    def test_roles(self):
        rng = random.Random(851)
        edges = {p for p in combinations(range(1, 130), 2) if rng.random() < .75}
        for mode, roles in [('auto', [False]), ('auto', [False, True]),
                            ('fresh', [True, True]), ('cooperative', [False, False]),
                            ('adaptive', [False, False]), ('independent', [False, False])]:
            with self.subTest(mode=mode, roles=roles):
                size, actual = self.solve(129, edges, mode, len(roles))
                self.assertGreater(size, 1)
                self.assertEqual(actual, roles)


if __name__ == '__main__':
    unittest.main()
