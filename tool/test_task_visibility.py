"""Run python -B tool/test_task_visibility.py."""
import json
import subprocess
import sys
import unittest
from pathlib import Path


class VisibilityTest(unittest.TestCase):
    def test_cli(self):
        base = dict(scope="dayspark/open/all@1", complete=True, ids=["a", "b", "c"])
        for changes, code, marker in [
            (dict(ids=["b", "c", "a"]), 0, "IDs only"),
            (dict(ids=["a", "b", "b"]), 1, '"missing": ["c"]'),
            (dict(ids=["a", "b", "c", "c"]), 1, '"duplicates": ["c"]'),
            (dict(ids=["a", "b", "d"]), 1, '"unexpected": ["d"]'),
            (dict(scope="personal"), 2, "BLOCKED"),
            (dict(complete=False), 2, "BLOCKED"),
            (dict(ids=[None]), 2, "BLOCKED"),
        ]:
            with self.subTest(changes=changes):
                proc = subprocess.run(
                    [sys.executable, "-B", Path(__file__).with_name("check_task_visibility.py"), "-"],
                    input=json.dumps(dict(expected=base, observed=base | changes)),
                    text=True, capture_output=True,
                )
                self.assertEqual(proc.returncode, code, proc.stderr)
                self.assertIn(marker, proc.stdout)


if __name__ == "__main__":
    unittest.main()
