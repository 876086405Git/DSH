"""Check planner-family coverage using two isolated runs of the public script bridge.

Run from packages/dsh_tavern with its test dependencies installed:
    python3 test/support/check_patch_siblings_coverage.py
"""

import json
from pathlib import Path
import subprocess
import tempfile


SOURCE = Path("lib/src/engine_scripts_messages.dart")
TEST = "test/p2_script_messages_test.dart"
CASES = (
    ("scalar message patches keep each physical row and its own data", False),
    ("swipe columns follow planned siblings and reject stale column lengths atomically", True),
)


def covered_lines(directory):
    lines = set()
    found = False
    for report in directory.rglob("*.json"):
        for script in json.loads(report.read_text(encoding="utf-8")).get("coverage", []):
            if not script["source"].endswith("/engine_scripts_messages.dart"):
                continue
            found = True
            hits = script["hits"]
            for location, count in zip(hits[::2], hits[1::2]):
                if count and isinstance(location, int):
                    lines.add(location)
                elif count:
                    first, last = map(int, location.split("-"))
                    lines.update(range(first, last + 1))
    if not found:
        raise RuntimeError("No coverage for the engine's script message implementation")
    return lines


def main():
    source = SOURCE.read_text(encoding="utf-8").splitlines()
    start = next(i for i, line in enumerate(source, 1) if line.startswith("  List<String> children("))
    end = next(i for i in range(start + 1, len(source) + 1) if source[i - 1] == "  }")
    body = set(range(start + 1, end))
    errors = []
    with tempfile.TemporaryDirectory() as tmp:
        for index, (name, expected) in enumerate(CASES):
            directory = Path(tmp) / str(index)
            subprocess.run(["dart", "test", "--coverage=" + str(directory), "--name", name, TEST], check=True)
            hit = sorted(body & covered_lines(directory))
            print(f"{name}: executed planner-family lines {hit}")
            if bool(hit) != expected:
                errors.append(name)
    if errors:
        raise SystemExit("Unexpected sibling coverage in: " + ", ".join(errors))


if __name__ == "__main__":
    main()
