"""Run against the local build with make test."""
from itertools import combinations
import json
import os
from pathlib import Path
import random
import subprocess
import tempfile
import unittest


BINARY = Path(os.environ.get('CLIQUEFOX_BINARY', Path(__file__).resolve().parents[1] / 'target/release/cliquefox')).resolve()
IS_REFERENCE = BINARY.name == 'cliquefox-cpp'


class CliqueFoxTests(unittest.TestCase):
    def solve(self, n, edges, mode, threads=1, plan=None, seconds=0.05, repair_worker=None, expected_status=None, expected_proof=None):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'graph.dimacs'
            path.write_text(f'p edge {n} {len(edges)}\n' +
                            ''.join(f'e {u} {v}\n' for u, v in sorted(edges)))
            flags = ['--mode', mode] if mode else []
            result = subprocess.run([BINARY, path, str(seconds), '42',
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
        if IS_REFERENCE:
            self.assertEqual(answer['status'], 'heuristic')
        else:
            self.assertIn(answer['status'], ('heuristic', 'optimal'))
            if expected_status is not None:
                self.assertEqual(answer['status'], expected_status)
            if expected_proof is not None:
                self.assertIn(f'proven={expected_proof}', result.stderr)
        workers = [json.loads(line) for line in result.stderr.splitlines() if line.startswith('{')]
        self.assertEqual(len(workers), threads)
        if repair_worker is not None:
            phases = {sample['phase'] for sample in workers[repair_worker]['samples']}
            self.assertIn('repair', phases)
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

    def test_option_bounds_and_trace(self):
        exe = BINARY
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'graph.dimacs'
            path.write_text('p edge 3 3\ne 1 2\ne 1 3\ne 2 3\n')
            for args in [('0', '--seed', str(2**64)), ('0', '--threads', '1x'),
                         ('0', '--seed', '+1'), ('0', '--seed', ''), ('0', '-1'),
                         ('nan',), ('inf',), ('1e20',)]:
                with self.subTest(args=args):
                    result = subprocess.run([exe, path, *args], capture_output=True, timeout=3)
                    self.assertEqual(result.returncode, 2)
            result = subprocess.run([exe, path, '0', str(2**64 - 1), '--trace'],
                                    capture_output=True, text=True, check=True, timeout=3)
            events = [json.loads(line) for line in result.stderr.splitlines() if line.startswith('{')]
            self.assertEqual(sorted(events[-1]['witness']), [1, 2, 3])
            self.assertEqual(events[-1]['value'], json.loads(result.stdout)['value'])

    def test_word_boundaries(self):
        for n in (0, 1, 63, 64, 65, 127, 128, 129):
            with self.subTest(n=n):
                # A unique maximum clique straddles the final word boundary.
                vertices = sorted({v for v in (1, 63, 64, 65, 127, 128, n) if 1 <= v <= n})
                edges = set(combinations(vertices, 2))
                size, roles = self.solve(n, edges, 'fresh')
                self.assertEqual(size, len(vertices))
                self.assertEqual(roles, [True])

    def test_expired_budget(self):
        # With no search time, complete the initial witness across word boundaries.
        vertices = list(range(1, 130))
        edges = set(combinations(vertices, 2))
        self.assertEqual(self.solve(129, edges, 'auto', seconds=0, expected_status='optimal', expected_proof='complete')[0], len(vertices))
        edges.remove((1, 129))
        self.assertEqual(self.solve(129, edges, 'auto', threads=2, seconds=0)[0], 128)
        self.assertEqual(self.solve(65, set(), 'auto', seconds=0, expected_status='optimal', expected_proof='edgeless')[0], 1)
        self.assertEqual(self.solve(0, set(), 'auto', seconds=0, expected_status='optimal', expected_proof='empty')[0], 0)

    def test_partition(self):
        # Each of eight groups is independent. Consecutive groups forbid
        # choosing equal offsets, so any alternating assignment is feasible.
        for width in (4, 15, 23, 32, 33, 40, 41, 64):
            n = 8 * width
            edges = {(u+1, v+1) for u, v in combinations(range(n), 2)
                     if u // width != v // width and v - u != width}
            size, _ = self.solve(n, edges, 'auto', plan='grouped', expected_status='optimal', expected_proof='partition')
            self.assertEqual(size, 8)

    def test_default_parallel_partition(self):
        edges = {(u+1, v+1) for u, v in combinations(range(64), 2)
                 if u // 8 != v // 8 and v - u != 8}
        size, roles = self.solve(64, edges, None, 2, plan='grouped', expected_status='optimal', expected_proof='partition')
        self.assertEqual((size, roles), (8, [False, False]))

    def test_shuffled_partition(self):
        rng = random.Random(915)
        n, width = 136, 17
        labels = list(range(1, n + 1))
        rng.shuffle(labels)
        edges = {tuple(sorted((labels[u], labels[v]))) for u, v in combinations(range(n), 2)
                 if u // width != v // width and v - u != width}
        size, _ = self.solve(n, edges, 'auto', plan='grouped', expected_status='optimal', expected_proof='partition')
        self.assertEqual(size, 8)

    def test_infeasible_assignment(self):
        # Three groups are mutually incompatible. The remaining five plus
        # any one of the three form a maximum clique.
        n = 40
        edges = {(u+1, v+1) for u, v in combinations(range(n), 2)
                 if u // 5 != v // 5 and v >= 15}
        size, _ = self.solve(n, edges, 'auto', plan='grouped', expected_status='heuristic')
        self.assertEqual(size, 6)
        edges.add((1, 2))
        self.solve(n, edges, 'auto', plan='dense-repair')

    def test_conflicts_across_group_layouts(self):
        # Force conflicts in the byte, packed six-bit and wide tables.
        # Only one of the first three groups can contribute to a clique.
        for width in (32, 33, 40, 41, 64):
            with self.subTest(width=width):
                n = width * 8
                edges = {(u+1, v+1) for u, v in combinations(range(n), 2)
                         if u // width != v // width and v >= 3 * width}
                size, _ = self.solve(n, edges, 'auto', plan='grouped')
                self.assertEqual(size, 6)

    def test_grouped_fallback(self):
        # Group search splits each independent part into four groups.
        # Its partial assignment is already optimal when it switches engines.
        edges = {(u+1, v+1) for u, v in combinations(range(48), 2)
                 if u // 16 != v // 16}
        for threads in (1, 4):
            size, _ = self.solve(48, edges, 'auto', threads, plan='grouped')
            self.assertEqual(size, 3)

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
        size, _ = self.solve(n, edges, 'auto', plan='triples', expected_status='heuristic')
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

    def test_bipartite_complement(self):
        # The double star has four independent leaves but only three vertices
        # on either side. The path requires undoing the greedy match (7, 8).
        missing = {(1, 2), (1, 3), (1, 4), (2, 5), (2, 6),
                   (7, 8), (7, 9), (8, 10)}
        edges = set(combinations(range(1, 66), 2)) - missing
        size, _ = self.solve(65, edges, 'auto', plan='dense-repair', expected_status='optimal', expected_proof='bipartite')
        self.assertEqual(size, 61)

    def test_sparse_odd_cycle(self):
        # Force the sparse block-minimum path after bipartite detection fails.
        missing = {(1, 2), (2, 513), (1, 513)}
        edges = set(combinations(range(1, 514), 2)) - missing
        size, _ = self.solve(513, edges, 'auto', seconds=0.1)
        self.assertEqual(size, 511)

    def test_single_writer_fifo(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'graph.pipe'
            os.mkfifo(path)
            with subprocess.Popen([BINARY, path, '0.05'],
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as proc:
                try:
                    fd = os.open(path, os.O_WRONLY)
                    try:
                        os.write(fd, b'p edge 2 1\ne 1 2\n')
                    finally:
                        os.close(fd)
                    out, _ = proc.communicate(timeout=5)
                finally:
                    if proc.poll() is None:
                        proc.kill()
                self.assertEqual(json.loads(out)['vertices'], [1, 2])

    def test_vertex_parser(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'edge.dimacs'
            for edge in ('0 1', '1 4', '1', '-1 2', '4294967297 2', '1 2x',
                         '1\n2', '1 2 e 2 3'):
                path.write_text('p edge 3 1\ne ' + edge)
                r = subprocess.run([BINARY, path, '0.01'],
                                   capture_output=True, timeout=5)
                self.assertEqual(r.returncode, 2, edge)

    def test_edge_count_warning(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'truncated.dimacs'
            path.write_bytes(b'p col 3 3\r\ne 1 2\r\n')
            result = subprocess.run([BINARY, path, '0.05'],
                                    capture_output=True, text=True, check=True, timeout=5)
            self.assertIn('declares 3 edges, read 1', result.stderr)
            self.assertEqual(json.loads(result.stdout)['vertices'], [1, 2])

    def test_degree_bound_without_diagnostics(self):
        # The degree bound proves optimality before the repair phase begins.
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'clique.dimacs'
            edges = list(combinations(range(1, 86), 2))
            path.write_text(f'p edge 100 {len(edges)}\n' +
                            ''.join(f'e {u} {v}\n' for u, v in edges))
            result = subprocess.run([BINARY, path, '10'],
                                    capture_output=True, text=True, check=True, timeout=3)
            out = json.loads(result.stdout)
            self.assertEqual(out['vertices'], list(range(1, 86)))
            if not IS_REFERENCE:
                self.assertEqual(out['status'], 'optimal')
                self.assertIn('proven=degree-bound', result.stderr)

    def test_sparse_core_peeling_optimal(self):
        if IS_REFERENCE:
            return
        n = 5000
        edges = set(combinations(range(4981, 4991), 2))
        edges.update((u, u + 1) for u in range(1, 4980))
        size, _ = self.solve(n, edges, 'auto', plan='sparse-peel', expected_status='optimal', expected_proof='core-peeling')
        self.assertEqual(size, 10)

    def test_sparse_dense_core_handoff(self):
        if IS_REFERENCE:
            return
        n = 5000
        rng = random.Random(314)
        edges = {p for p in combinations(range(4901, 4961), 2) if rng.random() < 0.7}
        edges.update((u, u + 1) for u in range(1, 4900))
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'sparse_core.dimacs'
            path.write_text(f'p edge {n} {len(edges)}\n' +
                            ''.join(f'e {u} {v}\n' for u, v in sorted(edges)))
            result = subprocess.run([BINARY, path, '0.2', '42', '--threads', '2', '--trace', '--diagnostics'],
                                    capture_output=True, text=True, check=True, timeout=5)
        self.assertIn('handoff=dense', result.stderr)
        ans = json.loads(result.stdout)
        self.assertTrue(all(4901 <= v <= 4960 for v in ans['vertices']))
        self.assertTrue(all(p in edges for p in combinations(sorted(ans['vertices']), 2)))
        last_val = 0
        for line in result.stderr.splitlines():
            if not line.startswith('{'):
                continue
            rec = json.loads(line)
            if 'witness' in rec:
                self.assertGreater(rec['value'], last_val)
                last_val = rec['value']
                self.assertTrue(all(p in edges for p in combinations(sorted(rec['witness']), 2)))
            else:
                self.assertTrue(all(p in edges for p in combinations(sorted(rec['vertices']), 2)))
                for s in rec['samples']:
                    if s['phase'] == 'swap':
                        self.assertTrue(all(p in edges for p in combinations(sorted(s['current']), 2)))

    def test_sparse_large_core_ls(self):
        if IS_REFERENCE:
            return
        n = 4200
        # 200 disjoint K_21 cliques: core remains 4200 > 4096, max_deg = 20.
        edges = set()
        for base in range(1, n + 1, 21):
            edges.update(combinations(range(base, base + 21), 2))
        size, _ = self.solve(n, edges, 'auto', threads=2, seconds=0.5, plan='sparse-peel', expected_status='optimal')
        self.assertEqual(size, 21)

    def test_sparse_malformed_inputs(self):
        if IS_REFERENCE:
            return
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'bad_sparse.dimacs'
            for edge in ('0 1', '1 10001', '1x 2'):
                path.write_text('p edge 10000 1\ne ' + edge + '\n')
                r = subprocess.run([BINARY, path, '0.01'], capture_output=True, timeout=5)
                self.assertEqual(r.returncode, 2, edge)

    def test_two_worker_hybrid(self):
        rng = random.Random(99)
        edges = {p for p in combinations(range(1, 101), 2) if rng.random() < .6}
        _, roles = self.solve(100, edges, 'auto', 2, plan='hybrid-repair',
                              seconds=0.2, repair_worker=0)
        self.assertEqual(roles, [False, True])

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
