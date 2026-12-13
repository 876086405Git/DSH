"""Verify deletion package artifacts against the untouched, read-only 0.3 source.

DSH_DELETION_SOURCE=<npm prefix> python runtime/tests/test_session_deletion_generator.py
"""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

RUNTIME = Path(__file__).resolve().parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


generator = load('deletion_generate', RUNTIME / 'session-deletion/generate.py')
rtbuild = load('deletion_rtbuild', RUNTIME / 'lib/rtbuild.py')
REL = 'node_modules/@deepseek-ai/dsh-session-store/lib/index.js'


class GeneratorContract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='deletion-generator-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root / 'source'
        self.target = self.source / REL
        self.target.parent.mkdir(parents=True)
        self.target.write_text('original\n', encoding='utf-8')
        self.package = self.target.parent.parent / 'package.json'
        self.package.write_text(json.dumps({'version': generator.DSH_VERSION}), encoding='utf-8')

    def test_output_is_explicit_and_cannot_touch_the_input_prefix(self):
        for output in [self.source, self.source / 'generated']:
            with self.assertRaisesRegex(ValueError, 'outside'):
                generator.generate(self.source, output)
        self.assertEqual(self.target.read_text(encoding='utf-8'), 'original\n')
        result = subprocess.run(
            [sys.executable, str(RUNTIME / 'session-deletion/generate.py'), '--source', str(self.source)],
            capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('--output', result.stderr)

    def test_wrong_release_and_already_modified_sources_fail_before_output(self):
        output = self.root / 'generated'
        with mock.patch.object(generator, 'transforms', return_value={REL: [('original', 'generated')]}):
            self.package.write_text('{"version":"0.2.2-rc.1"}', encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'untouched 0.3.0-rc.1'):
                generator.generate(self.source, output)
            self.package.write_text(json.dumps({'version': generator.DSH_VERSION}), encoding='utf-8')
            for content in ['changed\n', 'original\noriginal\n']:
                self.target.write_text(content, encoding='utf-8')
                with self.assertRaisesRegex(ValueError, 'exactly one'):
                    generator.generate(self.source, output)
            self.assertFalse(output.exists())

    def test_raw_source_is_the_only_patch_preimage(self):
        output = self.root / 'generated'
        with mock.patch.object(generator, 'transforms', return_value={REL: [('original', 'generated')]}):
            names = generator.generate(self.source, output)
        self.assertEqual(names, ['dsh-session-store.diff'])
        self.assertEqual(self.target.read_text(encoding='utf-8'), 'original\n')
        pins = json.loads((output / 'pins.json').read_text(encoding='utf-8'))
        patch = rtbuild.parse_unified_diff((output / names[0]).read_text(encoding='utf-8'))
        self.assertEqual(len(patch), 1)
        rel, hunks = patch[0]
        self.assertEqual(rel, REL)
        self.assertEqual(rtbuild.apply_hunks('original\n', hunks, rel), 'generated\n')
        self.assertEqual(pins['patches'][names[0]][generator.DSH_VERSION][rel], {
            'before': hashlib.sha256(b'original\n').hexdigest(),
            'after': hashlib.sha256(b'generated\n').hexdigest(),
        })


class EngineArtifacts(unittest.TestCase):
    def test_all_real_packages_apply_strictly_match_pins_and_parse(self):
        source = Path(os.environ.get('DSH_DELETION_SOURCE',
                      RUNTIME.parent / '.engine' / ('dsh-' + generator.DSH_VERSION)))
        if not (source / REL).is_file():
            self.skipTest('Set DSH_DELETION_SOURCE to the untouched 0.3 npm prefix')
        source = source.resolve()
        before = {rel: (source / rel).read_bytes() for rel in generator.transforms()}
        with tempfile.TemporaryDirectory(prefix='deletion-package-artifacts-') as temporary:
            output = Path(temporary)
            names = generator.generate(source, output)
            pins = json.loads((output / 'pins.json').read_text(encoding='utf-8'))
            self.assertEqual(pins['targetSets'], {'android': names, 'ohos': names})
            visited = set()
            for name in names:
                by_version = pins['patches'][name]
                self.assertEqual(list(by_version), [generator.DSH_VERSION])
                for rel, hunks in rtbuild.parse_unified_diff((output / name).read_text(encoding='utf-8')):
                    self.assertEqual(name, Path(rel).parts[2] + '.diff')
                    self.assertNotIn(rel, visited)
                    visited.add(rel)
                    after = rtbuild.apply_hunks(before[rel].decode('utf-8'), hunks, rel).encode('utf-8')
                    self.assertEqual(by_version[generator.DSH_VERSION][rel], {
                        'before': hashlib.sha256(before[rel]).hexdigest(),
                        'after': hashlib.sha256(after).hexdigest(),
                    })
                    module = output / (name + '.mjs')
                    module.write_bytes(after)
                    result = subprocess.run(['node', '--check', str(module)], capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(visited, set(before))
            self.assertEqual({rel: (source / rel).read_bytes() for rel in before}, before)


if __name__ == '__main__':
    unittest.main()
