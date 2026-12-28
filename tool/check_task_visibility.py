"""Compare independent snapshots. Run with a UTF-8 JSON file or - for stdin.

{"expected":{"scope":"dayspark/open/all@1","complete":true,"ids":["a"]},
 "observed":{"scope":"dayspark/open/all@1","complete":true,"ids":["a"]}}
Scope must include the same space, filters, hierarchy mode and snapshot label.
"""
import json
import sys
from collections import Counter
from pathlib import Path


def snapshot(data, key):
    row = data[key]
    scope, ids = row["scope"], row["ids"]
    if not isinstance(scope, str) or not scope.strip() or row["complete"] is not True:
        raise ValueError
    if not isinstance(ids, list) or any(
        not isinstance(i, str) or not i or i != i.strip() for i in ids
    ):
        raise ValueError
    return scope, Counter(ids)


def main(args):
    try:
        path, = args
        raw = sys.stdin.buffer.read() if path == "-" else Path(path).read_bytes()
        data = json.loads(raw.decode("utf-8-sig"))
        scope, expected = snapshot(data, "expected")
        actual_scope, observed = snapshot(data, "observed")
        if scope != actual_scope or len(expected) != sum(expected.values()):
            raise ValueError
    except (OSError, ValueError, TypeError, KeyError):
        print("BLOCKED: check input, completeness, matching scope and unique baseline")
        return 2
    delta = {
        "missing": sorted(expected.keys() - observed.keys()),
        "unexpected": sorted(observed.keys() - expected.keys()),
        "duplicates": sorted(k for k, v in observed.items() if v > 1),
    }
    if expected != observed:
        print("FAIL", json.dumps(delta))
        return 1
    print(f"PASS: IDs only ({len(expected)})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
