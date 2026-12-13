#!/usr/bin/env python3
"""Package publication checks; real release and HTTP tests run separately."""
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
RUNTIME = Path(__file__).resolve().parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


generator = load('provider_discovery_generator', RUNTIME / 'provider-discovery/generate.py')
rtbuild = load('provider_discovery_rtbuild', RUNTIME / 'lib/rtbuild.py')


class ProviderDiscoveryGenerator(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.prefix = self.root / 'prefix'
        self.build = self.root / 'build'
        self.output = self.root / 'output'
        self.before = {}
        self.after = {}
        for index, (artifact, package_path) in enumerate(generator.FILES.items()):
            package = Path(package_path).parts[0]
            root = self.prefix / 'node_modules/@deepseek-ai' / package
            root.mkdir(parents=True, exist_ok=True)
            (root / 'package.json').write_text(json.dumps({'version': generator.DSH_VERSION}), encoding='utf-8')
            relative = 'node_modules/@deepseek-ai/' + package_path
            before = ('// fixture ' + str(index) + '\nexport const headers = undefined;\n').encode()
            after = before.replace(b'undefined', b'[]')
            for path, data in [
                (self.prefix / relative, before),
                (self.build / 'candidate' / artifact, after),
            ]:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
            self.before[relative], self.after[relative] = before, after

    def test_package_diffs_apply_strictly_to_the_checked_bytes(self):
        names = generator.publish_artifacts(self.prefix, self.build, self.output)
        self.assertEqual(names, ['dsh-api-remotes.diff', 'dsh-llm-pi-ai.diff', 'dsh-llm.diff'])
        pins = json.loads((self.output / 'pins.json').read_text(encoding='utf-8'))
        self.assertEqual(pins['schema'], 2)
        self.assertEqual(pins['targetSets'], {'android': names, 'ohos': names})
        seen = set()
        for name in names:
            self.assertEqual(list(pins['patches'][name]), [generator.DSH_VERSION])
            for relative, hunks in rtbuild.parse_unified_diff((self.output / name).read_text(encoding='utf-8')):
                after = rtbuild.apply_hunks(self.before[relative].decode(), hunks, relative).encode()
                self.assertEqual(after, self.after[relative])
                self.assertEqual(pins['patches'][name][generator.DSH_VERSION][relative], {
                    'before': hashlib.sha256(self.before[relative]).hexdigest(),
                    'after': hashlib.sha256(after).hexdigest(),
                })
                self.assertEqual((self.prefix / relative).read_bytes(), self.before[relative])
                seen.add(relative)
        self.assertEqual(seen, set(self.before))

    def test_late_missing_candidate_publishes_nothing(self):
        self.output.mkdir()
        prior = self.output / 'pins.json'
        prior.write_bytes(b'previous reviewed manifest\n')
        # An incomplete candidate must not publish earlier package diffs.
        last = list(generator.FILES)[-1]
        (self.build / 'candidate' / last).unlink()
        with self.assertRaises(FileNotFoundError):
            generator.publish_artifacts(self.prefix, self.build, self.output)
        self.assertEqual(list(self.output.iterdir()), [prior])
        self.assertEqual(prior.read_bytes(), b'previous reviewed manifest\n')

    def test_unicode_string_without_final_newline_has_a_valid_exact_patch(self):
        artifact = 'remotes-client.js'
        relative = 'node_modules/@deepseek-ai/' + generator.FILES[artifact]
        before = 'const text = "left\u2028right";'.encode('utf-8')
        after = 'const text = "left\u2028changed";'.encode('utf-8')
        (self.prefix / relative).write_bytes(before)
        (self.build / 'candidate' / artifact).write_bytes(after)
        names = generator.publish_artifacts(self.prefix, self.build, self.output)
        patch = ''.join((self.output / name).read_text(encoding='utf-8') for name in names)
        self.assertIn('\\ No newline at end of file\n', patch)
        subprocess.run(['git', 'apply', '--check', '-'], cwd=self.prefix, input=patch,
                       text=True, capture_output=True, check=True)
        subprocess.run(['git', 'apply', '-'], cwd=self.prefix, input=patch,
                       text=True, capture_output=True, check=True)
        self.assertEqual((self.prefix / relative).read_bytes(), after)

    def test_wrong_release_and_output_inside_inputs_are_refused(self):
        manifest = self.prefix / 'node_modules/@deepseek-ai/dsh-llm/package.json'
        manifest.write_text(json.dumps({'version': '0.2.2-rc.1'}), encoding='utf-8')
        with self.assertRaisesRegex(ValueError, 'expected untouched'):
            generator.publish_artifacts(self.prefix, self.build, self.output)
        self.assertFalse(self.output.exists())
        for source in [self.prefix, self.build]:
            for output in [source, source / 'patches']:
                with self.assertRaisesRegex(ValueError, 'outside each read-only input'):
                    generator.validate_output(output, self.prefix, self.build)


if __name__ == '__main__':
    unittest.main(verbosity=2)
