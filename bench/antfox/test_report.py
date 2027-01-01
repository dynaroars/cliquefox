"""Guard the stopping rule and checks for matched experiments."""

import unittest
from unittest.mock import patch

import report


class ReportTest(unittest.TestCase):
    def setUp(self):
        self.row = {
            "graph": "C4000.5",
            "sha256": report.HASH["C4000.5"],
            "plan": "bit-pls",
            "variant": 0,
            "stats": {},
            "limit": 1,
            "elapsed": 1.01,
            "trace": [
                {"elapsed_s": 0.2, "value": 1, "witness": [10]},
                {"elapsed_s": 1.001, "value": 2, "witness": [10, 30]},
            ],
            "final": {"value": 2, "vertices": [10, 30], "status": "heuristic"},
        }

        class Graph(set):
            n = 30

        graph = patch.object(report, "load_graph", return_value=Graph([(10, 30)]))
        catalog = patch.dict(report.CATALOG, {"C4000.5": {"target": 2}})
        for stub in (graph, catalog):
            stub.start()
            self.addCleanup(stub.stop)

    def test_deadline(self):
        result = report.check(self.row)
        self.assertEqual((result["size"], result["time"], result["hit"]), (1, 1, None))
        self.row["trace"][-1]["elapsed_s"] = 1.0
        self.assertEqual(report.check(self.row)["hit"], 1.0)

    def test_bad_witness(self):
        self.row["trace"][-1]["witness"] = [10, 20]
        self.row["final"]["vertices"] = [10, 20]
        with self.assertRaises(ValueError):
            report.check(self.row)

    def test_missing_runs(self):
        with self.assertRaises(ValueError):
            report.verify([], ["short"])

    def test_discordant_pairs(self):
        self.assertEqual(report.paired_p(0, 0), 1)
        self.assertEqual(report.paired_p(6, 0), 0.03125)
        self.assertEqual(report.paired_p(2, 3), 1)
