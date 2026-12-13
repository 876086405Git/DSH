#!/usr/bin/env python3
"""Unit tests for `rtbuild.py patch-dsh` (strict unified-diff application, per-version pins).

    python3 -I runtime/tests/test_patch_dsh.py
"""
import errno
import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.dont_write_bytecode = True   # runtime/lib/__pycache__ is tracked; do not rewrite it
HERE = os.path.dirname(os.path.abspath(__file__))
RTBUILD = os.path.join(HERE, "..", "lib", "rtbuild.py")
spec = importlib.util.spec_from_file_location("rtbuild", RTBUILD)
rtbuild = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rtbuild)

REL = "node_modules/@x/web/lib/index.js"
ORIGINAL = "".join("line %d\n" % i for i in range(1, 41)).replace("line 20\n", "\tif (route) {\n\t\tawait route.handler(req, res);\n\t}\n")
DIFF = """# comment lines before the first header are ignored
--- a/%s
+++ b/%s
@@ -19,4 +19,5 @@
 line 19
 \tif (route) {
+\t\tif (await guard(req, res)) return;
 \t\tawait route.handler(req, res);
 \t}
@@ -40,1 +41,2 @@
 line 40
+-- a removed-looking added line
""" % (REL, REL)
sha = lambda text: hashlib.sha256(text.encode()).hexdigest()


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def load(path):
    with open(path) as f:
        return json.load(f)


class PatchDsh(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.prefix = os.path.join(self.tmp.name, "prefix")
        self.patches = os.path.join(self.tmp.name, "patches")
        os.makedirs(os.path.join(self.prefix, os.path.dirname(REL)))
        os.makedirs(self.patches)
        self.target = os.path.join(self.prefix, REL)
        with open(self.target, "w", newline="\n") as f:
            f.write(ORIGINAL)
        with open(os.path.join(self.patches, "guard.diff"), "w") as f:
            f.write(DIFF)
        self.write_series(["guard.diff"])
        self.write_pins({"schema": 2, "patches": {},
                         "targetSets": {"android": ["guard.diff"], "ohos": ["guard.diff"]}})

    def write_pins(self, pins):
        with open(os.path.join(self.patches, "pins.json"), "w") as out:
            json.dump(pins, out)

    def write_series(self, names):
        with open(os.path.join(self.patches, "series"), "w") as f:
            f.write("\n".join(names) + "\n")

    def series(self):
        with open(os.path.join(self.patches, "series")) as f:
            return [line.strip() for line in f if line.strip() and not line.startswith("#")]

    def add_series(self, name):
        self.write_series(self.series() + [name])

    def tearDown(self):
        self.tmp.cleanup()

    def run_cli(self, *extra):
        return subprocess.run([sys.executable, "-I", RTBUILD, "patch-dsh", "--prefix", self.prefix,
                               "--patches", self.patches, *extra],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                              env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"})

    def test_parse_hunks(self):
        files = rtbuild.parse_unified_diff(DIFF)
        self.assertEqual([f[0] for f in files], [REL])
        (old1, new1), (old2, new2) = files[0][1]
        self.assertIn("\t\tif (await guard(req, res)) return;\n", new1)
        self.assertNotIn("guard", old1)
        self.assertEqual(new2, "line 40\n-- a removed-looking added line\n")

    def test_repeated_file_sections_record_one_complete_hash_transition(self):
        # Package consolidation keeps old sections in order, including a file revisited later.
        first = ORIGINAL.replace("\t\tawait route.handler(req, res);\n",
                                 "\t\tif (await guard(req, res)) return;\n\t\tawait route.handler(req, res);\n")
        first = first.replace("line 40\n", "line 40\n-- a removed-looking added line\n")
        final = first.replace("line 1\n", "first line\n", 1)
        second = "--- a/%s\n+++ b/%s\n@@ -1,1 +1,1 @@\n-line 1\n+first line\n" % (REL, REL)
        Path(self.patches, "guard.diff").write_text(DIFF + second)
        recorded = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
        self.assertEqual(recorded.returncode, 0, recorded.stdout)
        self.assertEqual(read(self.target), final)
        pin = load(Path(self.patches, "pins.json"))["patches"]["guard.diff"]["1.0.0"][REL]
        self.assertEqual(pin, {"before": sha(ORIGINAL), "after": sha(final)})
        Path(self.target).write_text(ORIGINAL)
        applied = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertEqual(applied.returncode, 0, applied.stdout)
        self.assertEqual(read(self.target), final)
        again = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertEqual(again.returncode, 0, again.stdout)
        self.assertEqual(read(self.target), final)

    def test_new_package_file_records_applies_and_rejects_existing_content(self):
        rel = "node_modules/@x/web/lib/helpers/new.js"
        body = "export const value = 1;\n"
        patch = "--- /dev/null\n+++ b/%s\n@@ -0,0 +1,1 @@\n+%s" % (rel, body)
        Path(self.patches, "guard.diff").write_text(patch)
        recorded = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
        self.assertEqual(recorded.returncode, 0, recorded.stdout)
        target = Path(self.prefix, rel)
        self.assertEqual(target.read_text(), body)
        pin = load(Path(self.patches, "pins.json"))["patches"]["guard.diff"]["1.0.0"][rel]
        self.assertEqual(pin, {"before": sha(""), "after": sha(body)})
        target.unlink()
        applied = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertEqual(applied.returncode, 0, applied.stdout)
        again = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertEqual(again.returncode, 0, again.stdout)
        target.write_text("existing user content\n")
        rejected = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertNotEqual(rejected.returncode, 0)
        self.assertEqual(target.read_text(), "existing user content\n")

    def test_git_diff_preserves_final_newline_and_text_bytes(self):
        cases = [
            ("value = 1", "value = 2"),
            ("value = 1", "value = 2\n"),
            ("value = 1\n", "value = 2"),
            ("before\nunchanged tail", "after\nunchanged tail"),
            ("before\r\nunchanged tail", "after\r\nunchanged tail"),
            ("before\r\ntail\r", "after\r\ntail\r"),
            ("const text = 'a\u2028b';\nold", "const text = 'a\u2028b';\nnew"),
        ]
        for before, after in cases:
            with self.subTest(before=before, after=after):
                left, right = Path(self.tmp.name, "before"), Path(self.tmp.name, "after")
                left.write_bytes(before.encode())
                right.write_bytes(after.encode())
                diff = subprocess.run(["git", "diff", "--no-index", "--", "before", "after"],
                                      cwd=self.tmp.name, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                self.assertEqual(diff.returncode, 1, diff.stderr.decode())
                text = diff.stdout.decode().replace("--- a/before\n", "--- a/" + REL + "\n")
                text = text.replace("+++ b/after\n", "+++ b/" + REL + "\n")
                # The ordinary git-produced patch must retain the exact upstream bytes.
                Path(self.patches, "guard.diff").write_bytes(text.encode())
                Path(self.target).write_bytes(before.encode())
                self.write_pins({"schema": 2, "patches": {},
                                 "targetSets": {"android": ["guard.diff"], "ohos": ["guard.diff"]}})
                recorded = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
                self.assertEqual(recorded.returncode, 0, recorded.stdout)
                self.assertEqual(Path(self.target).read_bytes(), after.encode())
                pin = load(Path(self.patches, "pins.json"))["patches"]["guard.diff"]["1.0.0"][REL]
                self.assertEqual(pin, {"before": sha(before), "after": sha(after)})
                Path(self.target).write_bytes(before.encode())
                applied = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
                self.assertEqual(applied.returncode, 0, applied.stdout)
                self.assertEqual(Path(self.target).read_bytes(), after.encode())
                repeated = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
                self.assertEqual(repeated.returncode, 0, repeated.stdout)
                self.assertEqual(Path(self.target).read_bytes(), after.encode())

    def test_record_then_apply_pinned(self):
        r = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
        self.assertEqual(r.returncode, 0, r.stdout)
        pins = load(os.path.join(self.patches, "pins.json"))
        pin = pins["patches"]["guard.diff"]["1.0.0"][REL]
        self.assertEqual(pin["before"], sha(ORIGINAL))
        patched = read(self.target)
        self.assertEqual(pin["after"], sha(patched))
        self.assertIn("guard(req, res)", patched)
        # idempotent on an already patched tree
        r = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("already patched", r.stdout)
        # a fresh original applies to exactly the pinned result, by replacing the file (hard links survive)
        with open(self.target + ".orig", "w", newline="\n") as f:
            f.write(ORIGINAL)
        os.replace(self.target + ".orig", self.target)
        link = self.target + ".link"
        os.link(self.target, link)
        r = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--out", os.path.join(self.tmp.name, "applied.json"))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(sha(read(self.target)), pin["after"])
        self.assertEqual(read(link), ORIGINAL)
        self.assertEqual(load(os.path.join(self.tmp.name, "applied.json")), ["guard.diff"])

    def test_unpinned_version_fails(self):
        self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
        with open(self.target, "w", newline="\n") as f:
            f.write(ORIGINAL)
        r = self.run_cli("--target", "android", "--dsh-version", "1.0.1")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("no pin for DSH 1.0.1", r.stdout)
        self.assertEqual(read(self.target), ORIGINAL)

    def test_interrupted_record_preserves_pins_for_a_fresh_prefix_retry(self):
        _, final = self.chain_fixture()
        pins_path = Path(self.patches, "pins.json")
        previous = pins_path.read_bytes()
        previous_pins = load(pins_path)
        args = SimpleNamespace(prefix=self.prefix, patches=self.patches, target="android",
                               dsh_version="2.0.0", record=True, out=None, target_report=None)

        def interrupted_dump(value, output, **options):
            # Fault injection after a real partial write; this does not fill the disk.
            output.write(json.dumps(value, **options)[:100])
            raise OSError(errno.ENOSPC, "injected pin recording write failure")

        with mock.patch.object(rtbuild.json, "dump", side_effect=interrupted_dump):
            with self.assertRaises(OSError) as failure:
                rtbuild.cmd_patch_dsh(args)
        self.assertEqual(failure.exception.errno, errno.ENOSPC)
        self.assertEqual(read(self.target), final)
        after_failure = pins_path.read_bytes()

        def fresh_prefix(name):
            self.prefix = os.path.join(self.tmp.name, name)
            target = Path(self.prefix, REL)
            target.parent.mkdir(parents=True)
            target.write_text(ORIGINAL, newline="\n")
            return target

        # Recording requires original input: never retry --record on the patched tree.
        retry_target = fresh_prefix("fresh-record")
        retry = self.run_cli("--target", "android", "--dsh-version", "2.0.0", "--record")
        self.assertEqual(retry.returncode, 0, retry.stdout)
        self.assertEqual(after_failure, previous)
        self.assertEqual(read(retry_target), final)
        recorded = load(pins_path)
        for name, versions in previous_pins["patches"].items():
            self.assertEqual(recorded["patches"][name]["1.0.0"], versions["1.0.0"])

        checked_target = fresh_prefix("fresh-normal")
        checked = self.run_cli("--target", "android", "--dsh-version", "2.0.0")
        self.assertEqual(checked.returncode, 0, checked.stdout)
        self.assertEqual(read(checked_target), final)

    def test_drifted_original_fails(self):
        self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
        with open(self.target, "w", newline="\n") as f:
            f.write(ORIGINAL + "// upstream change\n")
        r = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("differs from the vetted", r.stdout)

    def chain_fixture(self, broken=False):
        first = rtbuild.apply_hunks(ORIGINAL, rtbuild.parse_unified_diff(DIFF)[0][1], "first")
        second_diff = "--- a/%s\n+++ b/%s\n@@ -1,1 +1,1 @@\n-line 1\n+later reviewed patch\n" % (REL, REL)
        final = first.replace("line 1\n", "later reviewed patch\n", 1)
        with open(os.path.join(self.patches, "zz-later.diff"), "w") as out:
            out.write(second_diff)
        self.write_series(["guard.diff", "zz-later.diff"])
        pins = {"schema": 2, "targetSets": {
            "android": ["guard.diff", "zz-later.diff"], "ohos": ["guard.diff", "zz-later.diff"]}, "patches": {
            "guard.diff": {"1.0.0": {REL: {"before": sha(ORIGINAL), "after": sha(first)}}},
            "zz-later.diff": {"1.0.0": {REL: {"before": "0" * 64 if broken else sha(first), "after": sha(final)}}},
        }}
        with open(os.path.join(self.patches, "pins.json"), "w") as out:
            json.dump(pins, out)
        return first, final

    def test_ordered_hash_chain_is_idempotent_at_final_and_intermediate(self):
        first, final = self.chain_fixture()
        for starting in (ORIGINAL, first, final):
            with open(self.target, "w", newline="\n") as out:
                out.write(starting)
            result = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(read(self.target), final)

    def test_broken_hash_chain_fails_before_writing_any_file(self):
        self.chain_fixture(broken=True)
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("broken patch hash chain", result.stdout)
        self.assertEqual(read(self.target), ORIGINAL)

    def test_three_stage_chain_resumes_after_interrupted_third_replace(self):
        _, second = self.chain_fixture()
        final = second.replace("later reviewed patch\n", "final reviewed patch\n", 1)
        name = "zzz-final.diff"
        Path(self.patches, name).write_text(
            "--- a/%s\n+++ b/%s\n@@ -1,1 +1,1 @@\n-later reviewed patch\n+final reviewed patch\n" % (REL, REL))
        pins_path = Path(self.patches, "pins.json")
        pins = load(pins_path)
        pins["patches"][name] = {"1.0.0": {REL: {"before": sha(second), "after": sha(final)}}}
        for names in pins["targetSets"].values():
            names.append(name)
        pins_path.write_text(json.dumps(pins))
        self.write_series(["guard.diff", "zz-later.diff", name])
        replace = os.replace
        replacements = 0

        def interrupt_third(source, target):
            nonlocal replacements
            replacements += 1
            if replacements == 3:
                raise OSError("interrupted third patch replace")
            replace(source, target)

        args = SimpleNamespace(prefix=self.prefix, patches=self.patches, dsh_version="1.0.0", record=False, out=None,
                               target="android", target_report=None)
        with mock.patch.object(rtbuild.os, "replace", side_effect=interrupt_third):
            with self.assertRaisesRegex(OSError, "interrupted third patch replace"):
                rtbuild.cmd_patch_dsh(args)
        self.assertEqual(replacements, 3)
        self.assertEqual(read(self.target), second)
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(self.target), final)

    def test_unknown_hash_is_not_accepted_by_chain_idempotency(self):
        _, final = self.chain_fixture()
        with open(self.target, "w", newline="\n") as out:
            out.write(final + "unexpected modification\n")
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("differs from the vetted", result.stdout)

    def test_series_controls_order_even_when_filenames_disagree(self):
        _, final = self.chain_fixture()
        os.rename(os.path.join(self.patches, "zz-later.diff"),
                  os.path.join(self.patches, "aa-later.diff"))
        pins_path = os.path.join(self.patches, "pins.json")
        pins = load(pins_path)
        pins["patches"]["aa-later.diff"] = pins["patches"].pop("zz-later.diff")
        pins["targetSets"] = {target: ["guard.diff", "aa-later.diff"] for target in ("android", "ohos")}
        with open(pins_path, "w") as f:
            json.dump(pins, f)
        self.write_series(["# Explicit order", "guard.diff", "", "aa-later.diff"])
        applied = os.path.join(self.tmp.name, "applied.json")
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--out", applied)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(self.target), final)
        self.assertEqual(load(applied), ["guard.diff", "aa-later.diff"])

        # The host smoke consumes this recorded order, not the patch filenames.
        root = Path(self.tmp.name, "host-root")
        (root / "opt").mkdir(parents=True)
        os.rename(self.prefix, root / "opt/dsh")
        client = root / "opt/dsh-go/dsh-go-bridge/lib/client.js"
        client.parent.mkdir(parents=True)
        client.write_text("// layout fixture\n")
        overlay = root / "etc/dsh-app/dsh-web.patch.yml"
        overlay.parent.mkdir(parents=True)
        overlay.write_text("- insert:\n    - name: /opt/dsh-go/dsh-go-bridge/lib/index.js\n")
        manifest = root / "manifest.json"
        manifest.write_text(json.dumps({"dshVersion": "1.0.0", "dshPatches": load(applied)}))
        script = read(os.path.join(HERE, "..", "test-host.sh"))
        code = script.split('python3 -I - "$ROOT" "$HERE/patches/pins.json" "$MANIFEST" "$HERE" <<\'PY\'', 1)[1]
        code = code.split("\n", 1)[1].split("\nPY\n", 1)[0]
        verified = subprocess.run([sys.executable, "-I", "-c", code, str(root), pins_path, str(manifest), os.path.join(HERE, "..")],
                                  capture_output=True, text=True)
        self.assertEqual(verified.returncode, 0, verified.stdout + verified.stderr)

        # The final hash alone cannot reveal an omitted earlier patch.
        manifest.write_text(json.dumps({"dshVersion": "1.0.0", "dshPatches": ["aa-later.diff"]}))
        missing = subprocess.run([sys.executable, "-I", "-c", code, str(root), pins_path, str(manifest), os.path.join(HERE, "..")],
                                 capture_output=True, text=True)
        self.assertNotEqual(missing.returncode, 0)

    def test_invalid_series_fails_before_recording_or_writing(self):
        for names in ([], ["guard.diff", "guard.diff"], ["missing.diff"],
                      ["guard.diff", "missing.diff"]):
            with self.subTest(names=names):
                with open(self.target, "w", newline="\n") as f:
                    f.write(ORIGINAL)
                pins_path = os.path.join(self.patches, "pins.json")
                if os.path.exists(pins_path):
                    os.remove(pins_path)
                self.write_series(names)
                result = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("series", result.stdout)
                self.assertEqual(read(self.target), ORIGINAL)
                self.assertFalse(os.path.exists(os.path.join(self.patches, "pins.json")))

    def test_nested_package_patches_record_and_apply_in_series_order(self):
        _, android, rel, ohos = self.target_fixture()
        renamed = {"zz-later.diff": "companion/web.diff"}
        for old, new in renamed.items():
            target = Path(self.patches, new)
            target.parent.mkdir()
            Path(self.patches, old).rename(target)
        pins = load(os.path.join(self.patches, "pins.json"))
        pins["patches"] = {renamed.get(name, name): value for name, value in pins["patches"].items()}
        pins["targetSets"] = {
            target: [renamed.get(name, name) for name in names]
            for target, names in pins["targetSets"].items()
        }
        self.write_pins(pins)
        order = ["guard.diff", "companion/web.diff", "ohos/web.diff"]
        self.write_series(order)
        report = os.path.join(self.tmp.name, "target.json")
        recorded = self.run_cli("--target", "ohos", "--dsh-version", "1.0.0", "--record",
                                "--target-report", report)
        self.assertEqual(recorded.returncode, 0, recorded.stdout)
        self.assertEqual(read(self.target), ohos)
        self.assertEqual(load(report)["selected"], order)
        self.assertEqual(set(load(os.path.join(self.patches, "pins.json"))["patches"]), set(order))

        Path(self.target).write_text(ORIGINAL)
        common = self.run_cli("--target", "android", "--dsh-version", "1.0.0",
                              "--target-report", report)
        self.assertEqual(common.returncode, 0, common.stdout)
        self.assertEqual(read(self.target), android)
        self.assertEqual(load(report)["selected"], order[:2])
        self.assertEqual(load(report)["excluded"], order[2:])
        platform = self.run_cli("--target", "ohos", "--dsh-version", "1.0.0")
        self.assertEqual(platform.returncode, 0, platform.stdout)
        self.assertEqual(read(os.path.join(self.prefix, rel)), ohos)
        again = self.run_cli("--target", "ohos", "--dsh-version", "1.0.0")
        self.assertEqual(again.returncode, 0, again.stdout)
        self.assertIn("already patched", again.stdout)

    def test_unlisted_nested_patch_is_detected_before_writing(self):
        nested = Path(self.patches, "companion", "unregistered.diff")
        nested.parent.mkdir()
        nested.write_text(DIFF)
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("companion/unregistered.diff", result.stdout)
        self.assertEqual(read(self.target), ORIGINAL)

    def test_target_patch_paths_must_be_canonical_and_relative(self):
        initial = load(os.path.join(self.patches, "pins.json"))
        for name in ("../outside.diff", "/outside.diff", "companion/../guard.diff",
                     "companion//guard.diff", "companion\\guard.diff"):
            with self.subTest(name=name):
                pins = json.loads(json.dumps(initial))
                self.write_series([name])
                self.write_pins(pins)
                result = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("series", result.stdout)
                self.assertEqual(read(self.target), ORIGINAL)

    def test_unlisted_patch_fails_before_writing(self):
        self.chain_fixture()
        self.write_series(["guard.diff"])
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("zz-later.diff", result.stdout)
        self.assertEqual(read(self.target), ORIGINAL)

    def test_missing_series_has_no_filename_order_fallback(self):
        os.remove(os.path.join(self.patches, "series"))
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--record")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("series", result.stdout)
        self.assertEqual(read(self.target), ORIGINAL)

    def test_deletion_module_is_copied_with_its_package_and_fingerprinted(self):
        self.check_deletion_module("dsh-session-persistence-jsonl.diff")

    def test_companion_deletion_module_is_copied_with_its_package_and_fingerprinted(self):
        self.check_deletion_module("companion/dsh-session-persistence-jsonl.diff")

    def check_deletion_module(self, name):
        Path(self.patches, name).parent.mkdir(parents=True, exist_ok=True)
        Path(self.patches, "guard.diff").rename(Path(self.patches, name))
        self.write_series([name])
        self.write_pins({"schema": 2, "patches": {}})
        runtime = Path(self.tmp.name, "runtime")
        source = runtime / "session-deletion/core.mjs"
        source.parent.mkdir(parents=True)
        (runtime / "lib").mkdir()
        source.write_bytes(b"export const fixture = 1;\n")
        package = Path(self.prefix, "node_modules/@deepseek-ai/dsh-session-persistence-jsonl/lib")
        package.mkdir(parents=True)
        args = SimpleNamespace(prefix=self.prefix, patches=self.patches, target="android",
                               dsh_version="0.3.0-rc.1", record=True, out=None, target_report=None)
        with mock.patch.object(rtbuild, "__file__", str(runtime / "lib/rtbuild.py")):
            rtbuild.cmd_patch_dsh(args)
            self.assertEqual((package / "dsh-go-deletion.mjs").read_bytes(), source.read_bytes())
            pins = load(Path(self.patches, "pins.json"))
            inputs, first = rtbuild.dsh_patch_inputs(pins, self.patches, [name], "android", args.dsh_version)
            self.assertEqual(inputs["companionSha256"], hashlib.sha256(source.read_bytes()).hexdigest())
            source.write_bytes(b"export const fixture = 2;\n")
            _, second = rtbuild.dsh_patch_inputs(pins, self.patches, [name], "android", args.dsh_version)
            self.assertNotEqual(first, second)
            args.record = False
            rtbuild.cmd_patch_dsh(args)
            self.assertEqual((package / "dsh-go-deletion.mjs").read_bytes(), source.read_bytes())

    def test_record_refuses_ambiguous_or_missing_context(self):
        with open(self.target, "w", newline="\n") as f:
            f.write(ORIGINAL + ORIGINAL)          # every hunk matches twice
        r = self.run_cli("--target", "android", "--dsh-version", "2.0.0", "--record")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("matches 2 places", r.stdout)
        with open(self.target, "w", newline="\n") as f:
            f.write(ORIGINAL.replace("await route.handler", "await route.run"))
        r = self.run_cli("--target", "android", "--dsh-version", "2.0.0", "--record")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("matches 0 places", r.stdout)
        self.assertEqual(load(os.path.join(self.patches, "pins.json"))["patches"], {})

    def test_shipped_patch_parses_against_pins(self):
        shipped = os.path.join(HERE, "..", "patches")
        pins = load(os.path.join(shipped, "pins.json"))
        for name in rtbuild.patch_names(shipped):
            files = rtbuild.parse_unified_diff(read(os.path.join(shipped, name)))
            self.assertTrue(files and all(hunks for _, hunks in files), name)
            for version, by_file in pins["patches"][name].items():
                self.assertEqual(sorted(by_file), sorted(rel for rel, _ in files), (name, version))

    def test_shipped_android_chain_is_the_ohos_prefix(self):
        shipped = os.path.join(HERE, "..", "patches")
        pins = load(os.path.join(shipped, "pins.json"))
        android, _ = rtbuild.select_dsh_patches(pins, shipped, "android")
        ohos, everything = rtbuild.select_dsh_patches(pins, shipped, "ohos")
        self.assertEqual(ohos[:len(android)], android)
        self.assertEqual(sorted(ohos), everything)
        self.assertEqual(pins["targetSets"]["android"], android)
        self.assertEqual(pins["targetSets"]["ohos"], ohos)

    @unittest.skipUnless(os.environ.get("DSH_FILE_OPERATIONS_ORIGINAL_DIR"),
                         "set DSH_FILE_OPERATIONS_ORIGINAL_DIR to the unpatched npm file-operations lib directory")
    def test_shipped_exclusive_create_patch_applies_and_rejects_drift(self):
        shipped = os.path.join(HERE, "..", "patches")
        name = "dsh-util-file-operations.diff"
        rel = "node_modules/@deepseek-ai/dsh-util-file-operations/lib/index.js"
        pins = load(os.path.join(shipped, "pins.json"))
        pin = pins["patches"][name]["0.3.0-rc.1"][rel]
        for path in pins["patches"][name]["0.3.0-rc.1"]:
            target_file = Path(self.prefix, path)
            target_file.parent.mkdir(parents=True, exist_ok=True)
            source_rel = Path(path).relative_to("node_modules/@deepseek-ai/dsh-util-file-operations/lib")
            target_file.write_bytes((Path(os.environ["DSH_FILE_OPERATIONS_ORIGINAL_DIR"]) / source_rel).read_bytes())
        original = Path(self.prefix, rel).read_bytes()
        self.assertEqual(hashlib.sha256(original).hexdigest(), pin["before"])
        target = os.path.join(self.prefix, rel)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as out:
            out.write(original)
        os.remove(os.path.join(self.patches, "guard.diff"))
        with open(os.path.join(self.patches, name), "w") as out:
            out.write(read(os.path.join(shipped, name)))
        self.write_series([name])
        with open(os.path.join(self.patches, "pins.json"), "w") as out:
            json.dump({"schema": 2, "targetSets": {"android": [name], "ohos": [name]},
                       "patches": {name: pins["patches"][name]}}, out)

        result = self.run_cli("--target", "android", "--dsh-version", "0.3.0-rc.1")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(sha(read(target)), pin["after"])
        again = self.run_cli("--target", "android", "--dsh-version", "0.3.0-rc.1")
        self.assertEqual(again.returncode, 0, again.stdout)
        self.assertIn("already patched", again.stdout)
        with open(target, "wb") as out:
            out.write(original + b"// upstream drift\n")
        changed = self.run_cli("--target", "android", "--dsh-version", "0.3.0-rc.1")
        self.assertNotEqual(changed.returncode, 0)
        self.assertIn("differs from the vetted", changed.stdout)
        with open(target, "rb") as source:
            self.assertEqual(source.read(), original + b"// upstream drift\n")

    def target_fixture(self, same_file=True):
        first, second = self.chain_fixture()
        name = "ohos/web.diff"
        Path(self.patches, "ohos").mkdir(exist_ok=True)
        rel = REL if same_file else "node_modules/@x/other/lib/index.js"
        before = second if same_file else "feature off\n"
        after = before + "feature on\n"
        import difflib
        with open(os.path.join(self.patches, name), "w") as out:
            out.write("".join(difflib.unified_diff(before.splitlines(True), after.splitlines(True),
                                                  fromfile="a/" + rel, tofile="b/" + rel)))
        if not same_file:
            path = os.path.join(self.prefix, rel)
            os.makedirs(os.path.dirname(path))
            with open(path, "w") as out:
                out.write(before)
        pins = load(os.path.join(self.patches, "pins.json"))
        pins["targetSets"]["ohos"].append(name)
        pins["patches"][name] = {"1.0.0": {rel: {"before": sha(before), "after": sha(after)}}}
        self.write_pins(pins)
        self.add_series(name)
        return first, second, rel, after

    def fixture_state(self):
        """Capture payload, pins, reports, and any accidental temporary-file writes."""
        state = {}
        for parent, dirs, files in os.walk(self.tmp.name):
            for name in [".", *sorted(dirs), *sorted(files)]:
                path = os.path.normpath(os.path.join(parent, name))
                stat = os.lstat(path)
                item = [stat.st_mode, stat.st_dev, stat.st_ino, stat.st_mtime_ns]
                if os.path.isfile(path):
                    with open(path, "rb") as source:
                        item.append(hashlib.sha256(source.read()).hexdigest())
                state[os.path.relpath(path, self.tmp.name)] = item
        return state

    def test_missing_target_rejects_pinned_apply_before_any_write(self):
        self.target_fixture()
        out = os.path.join(self.tmp.name, "applied.json")
        report = os.path.join(self.tmp.name, "target.json")
        for path in (out, report):
            with open(path, "w") as stream:
                stream.write("existing report must not be replaced\n")
        before = self.fixture_state()
        result = self.run_cli("--dsh-version", "1.0.0", "--out", out, "--target-report", report)
        after = self.fixture_state()
        self.assertEqual(result.returncode, 2, result.stdout + "\nfixture changed: " + str(after != before))
        self.assertIn("required: --target", result.stdout)
        self.assertEqual(after, before)

    def test_missing_target_rejects_record_before_creating_outputs(self):
        # A valid, explicitly registered but not yet pinned set would otherwise be recorded.
        before = self.fixture_state()
        result = self.run_cli("--dsh-version", "1.0.0", "--record",
                              "--out", os.path.join(self.tmp.name, "new-applied.json"),
                              "--target-report", os.path.join(self.tmp.name, "new-target.json"))
        after = self.fixture_state()
        self.assertEqual(result.returncode, 2, result.stdout + "\nfixture changed: " + str(after != before))
        self.assertIn("required: --target", result.stdout)
        self.assertEqual(after, before)

    def test_invalid_or_valueless_target_rejects_before_any_write(self):
        self.target_fixture()
        before = self.fixture_state()
        for flags in (["--target", "linux"], ["--target"]):
            with self.subTest(flags=flags):
                result = self.run_cli("--dsh-version", "1.0.0", *flags)
                self.assertEqual(result.returncode, 2, result.stdout)
                self.assertIn("--target", result.stdout)
                self.assertEqual(self.fixture_state(), before)

    def test_explicit_android_uses_only_declared_common_set(self):
        _, android, rel, ohos = self.target_fixture()
        report = os.path.join(self.tmp.name, "target.json")
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0", "--target-report", report)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(self.target), android)
        value = load(report)
        self.assertEqual({key: value[key] for key in ['schema', 'target', 'dshVersion', 'selected', 'excluded']},
                         {"schema": 1, "target": "android", "dshVersion": "1.0.0",
                          "selected": ["guard.diff", "zz-later.diff"], "excluded": ["ohos/web.diff"]})
        self.assertRegex(value['inputSha256'], r'^[0-9a-f]{64}$')
        result = self.run_cli("--dsh-version", "1.0.0", "--target", "ohos")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(os.path.join(self.prefix, rel)), ohos)
        again = self.run_cli("--dsh-version", "1.0.0", "--target", "ohos")
        self.assertEqual(again.returncode, 0, again.stdout)
        self.assertIn("already patched", again.stdout)

    def test_every_known_intermediate_of_three_stage_chain_is_accepted(self):
        first, second, _, final = self.target_fixture()
        for initial in (ORIGINAL, first, second, final):
            with self.subTest(initial=sha(initial)):
                with open(self.target, "w") as out:
                    out.write(initial)
                result = self.run_cli("--dsh-version", "1.0.0", "--target", "ohos")
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertEqual(read(self.target), final)

    def test_ohos_declared_overlay_follows_android_even_if_name_sorts_first(self):
        _, android, _, final = self.target_fixture()
        os.rename(os.path.join(self.patches, "ohos/web.diff"),
                  os.path.join(self.patches, "ohos/aa-feature.diff"))
        pins = load(os.path.join(self.patches, "pins.json"))
        pins["patches"]["ohos/aa-feature.diff"] = pins["patches"].pop("ohos/web.diff")
        pins["targetSets"]["ohos"][-1] = "ohos/aa-feature.diff"
        self.write_pins(pins)
        self.write_series([name if name != "ohos/web.diff" else "ohos/aa-feature.diff" for name in self.series()])
        for initial in (ORIGINAL, android, final):
            with self.subTest(initial=sha(initial)):
                with open(self.target, "w") as out:
                    out.write(initial)
                result = self.run_cli("--dsh-version", "1.0.0", "--target", "ohos")
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertEqual(read(self.target), final)

    def test_targets_follow_series_order_if_declaration_is_reversed(self):
        _, final = self.chain_fixture()
        pins = load(os.path.join(self.patches, "pins.json"))
        pins["targetSets"]["android"].reverse()
        pins["targetSets"]["ohos"].reverse()
        self.write_pins(pins)
        result = self.run_cli("--dsh-version", "1.0.0", "--target", "android")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(self.target), final)
        with open(self.target, "w") as out:
            out.write(ORIGINAL)
        result = self.run_cli("--dsh-version", "1.0.0", "--target", "ohos")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(self.target), final)

    def test_android_checks_excluded_original_in_ohos_application_order(self):
        _, android, rel, intermediate = self.target_fixture(same_file=False)
        final = intermediate + "later feature\n"
        name = "ohos/aa-later-feature.diff"
        import difflib
        with open(os.path.join(self.patches, name), "w") as out:
            out.write("".join(difflib.unified_diff(intermediate.splitlines(True), final.splitlines(True),
                                                  fromfile="a/" + rel, tofile="b/" + rel)))
        pins = load(os.path.join(self.patches, "pins.json"))
        pins["targetSets"]["ohos"].append(name)
        pins["patches"][name] = {"1.0.0": {rel: {"before": sha(intermediate), "after": sha(final)}}}
        self.write_pins(pins)
        self.add_series(name)
        result = self.run_cli("--dsh-version", "1.0.0", "--target", "android")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(self.target), android)
        self.assertEqual(read(os.path.join(self.prefix, rel)), "feature off\n")
        for polluted in (intermediate, final):
            with self.subTest(polluted=sha(polluted)):
                with open(self.target, "w") as out:
                    out.write(ORIGINAL)
                with open(os.path.join(self.prefix, rel), "w") as out:
                    out.write(polluted)
                before = self.fixture_state()
                result = self.run_cli("--dsh-version", "1.0.0", "--target", "android")
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn("excludes changes", result.stdout)
                self.assertEqual(self.fixture_state(), before)

    def test_android_refuses_ohos_final_state_on_shared_file(self):
        _, _, _, final = self.target_fixture()
        with open(self.target, "w") as out:
            out.write(final)
        result = self.run_cli("--dsh-version", "1.0.0", "--target", "android")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("target android", result.stdout)
        self.assertEqual(read(self.target), final)

    def test_android_refuses_excluded_changes_before_any_selected_write(self):
        _, _, rel, final = self.target_fixture(same_file=False)
        with open(os.path.join(self.prefix, rel), "w") as out:
            out.write(final)
        result = self.run_cli("--dsh-version", "1.0.0", "--target", "android")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("excludes changes", result.stdout)
        self.assertEqual(read(self.target), ORIGINAL)
        self.assertEqual(read(os.path.join(self.prefix, rel)), final)

    def test_target_metadata_cannot_change_directory_selection(self):
        _, android, _, _ = self.target_fixture()
        pins = load(os.path.join(self.patches, "pins.json"))
        for metadata in ({"android": ["ohos/web.diff"], "ohos": []},
                         {"android": ["missing.diff", "guard.diff", "guard.diff"]}, None):
            with self.subTest(metadata=metadata):
                pins["targetSets"] = metadata
                self.write_pins(pins)
                Path(self.target).write_text(ORIGINAL)
                result = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertEqual(read(self.target), android)

    def test_record_generates_target_metadata_from_directories(self):
        _, _, _, final = self.target_fixture()
        pins = load(os.path.join(self.patches, "pins.json"))
        pins.pop("targetSets")
        self.write_pins(pins)
        result = self.run_cli("--target", "ohos", "--dsh-version", "1.0.0", "--record")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(read(self.target), final)
        self.assertEqual(load(Path(self.patches, "pins.json"))["targetSets"], {
            "android": ["guard.diff", "zz-later.diff"],
            "ohos": ["guard.diff", "zz-later.diff", "ohos/web.diff"],
        })

    def test_directory_order_rejects_platform_before_common(self):
        self.target_fixture()
        self.write_series(["guard.diff", "ohos/web.diff", "zz-later.diff"])
        result = self.run_cli("--target", "ohos", "--dsh-version", "1.0.0", "--record")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("series must order", result.stdout)
        self.assertEqual(read(self.target), ORIGINAL)

    def test_missing_later_pin_is_rejected_before_first_patch_changes_bytes(self):
        self.chain_fixture()
        pins = load(os.path.join(self.patches, "pins.json"))
        pins["patches"]["zz-later.diff"] = {}
        self.write_pins(pins)
        result = self.run_cli("--target", "android", "--dsh-version", "1.0.0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no pin for DSH 1.0.0", result.stdout)
        self.assertEqual(read(self.target), ORIGINAL)

    def test_android_input_fingerprint_excludes_unselected_patch_bytes(self):
        self.target_fixture()
        report = os.path.join(self.tmp.name, "fingerprint.json")

        def fingerprint():
            result = self.run_cli("--dsh-version", "1.0.0", "--target", "android", "--target-report", report)
            self.assertEqual(result.returncode, 0, result.stdout)
            return load(report)['inputSha256']

        original = fingerprint()
        feature = os.path.join(self.patches, "ohos/web.diff")
        with open(feature, "a") as out:
            out.write("# OHOS-only patch note changes; Android input fingerprint stays stable.\n")
        self.assertEqual(fingerprint(), original)
        common = os.path.join(self.patches, "guard.diff")
        with open(common, "a") as out:
            out.write("# Common patch source change is a new Android build input.\n")
        self.assertNotEqual(fingerprint(), original)


if __name__ == "__main__":
    unittest.main(verbosity=2)

