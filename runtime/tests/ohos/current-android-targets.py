#!/usr/bin/env python3
"""Compare current Android outputs; each target starts from an independent prefix.

This calls the real patcher and compares every installed path, mode and byte.
The old target-patches-live helpers supply only filesystem comparison, not its
historical afb baseline or Android-to-OH transition assumptions.
"""
import argparse
import datetime
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys


def utc():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()



def composition(root):
    return json.loads((root / 'runtime/ohos/package/composition.json').read_text())


def android_inputs(root):
    """Use each tree's real patch selector and identity calculation."""
    runtime = root / 'runtime'
    pins = json.loads((runtime / 'patches/pins.json').read_text())
    spec = importlib.util.spec_from_file_location('target_rtbuild', runtime / 'lib/rtbuild.py')
    patcher = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(patcher)
    names, _ = patcher.select_dsh_patches(pins, str(runtime / 'patches'), 'android')
    inputs, identity = patcher.dsh_patch_inputs(pins, str(runtime / 'patches'), names,
                                               'android', composition(root)['dshVersion'])
    return pins, names, inputs, identity


def patch_argv(root, prefix, target, patches_out, target_out):
    return [sys.executable, '-I', '-B', str(root / 'runtime/lib/rtbuild.py'),
            'patch-dsh', '--prefix', str(prefix), '--patches', str(root / 'runtime/patches'),
            '--dsh-version', composition(root)['dshVersion'], '--out', str(patches_out),
            '--target', target, '--target-report', str(target_out)]


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--baseline', type=Path, required=True)
    ap.add_argument('--candidate', type=Path, required=True)
    ap.add_argument('--pristine-prefix', type=Path, required=True)
    ap.add_argument('--out', type=Path, required=True)
    a = ap.parse_args()
    base, candidate, pristine, out = [x.resolve() for x in
                                    (a.baseline, a.candidate, a.pristine_prefix, a.out)]
    out.mkdir(parents=True, exist_ok=False)
    spec = importlib.util.spec_from_file_location('target_tree_helpers',
        candidate / 'runtime/tests/ohos/target-patches-live.py')
    helper = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)
    report = {'schema': 1, 'startedUTC': utc(), 'status': 'RUNNING', 'commands': [],
              'scope': 'Installed Linux prefix Android bytes/modes/links and target selection; no APK or device.',
              'baseline': str(base), 'candidate': str(candidate), 'pristine': str(pristine)}

    def save(name, value):
        (out / name).write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')

    def run(label, root, prefix, target, expected=0):
        argv = patch_argv(root, prefix, target, out / (label + '-patches.json'),
                          out / (label + '-target.json'))
        row = {'label': label, 'argv': argv, 'cwd': str(root), 'startedUTC': utc(), 'expected': expected}
        with (out / (label + '.stdout')).open('xb') as stdout, (out / (label + '.stderr')).open('xb') as stderr:
            result = subprocess.run(argv, cwd=root, stdout=stdout, stderr=stderr, timeout=180)
        row.update(exitCode=result.returncode, endedUTC=utc())
        report['commands'].append(row)
        save('report.json', report)
        assert (result.returncode == 0 if expected == 0 else result.returncode != 0), row
        if expected == 0 and target == 'android':
            _, names, _, identity = android_inputs(root)
            assert json.loads((out / (label + '-patches.json')).read_text()) == names
            assert json.loads((out / (label + '-target.json')).read_text())['inputSha256'] == identity

    try:
        for name in ('package.json', 'package-lock.json'):
            for root in (base, candidate):
                version = composition(root)['dshVersion']
                assert (pristine / name).read_bytes() == (root / 'runtime/locks' / ('dsh-' + version) / name).read_bytes()
        base_catalog, candidate_catalog = android_inputs(base), android_inputs(candidate)
        assert base_catalog[1] == candidate_catalog[1]
        assert base_catalog[2] == candidate_catalog[2], 'Actual Android diff/pin/companion inputs differ'
        report['selectedAndroid'] = base_catalog[1]
        report['dshVersion'] = composition(candidate)['dshVersion']
        spec = importlib.util.spec_from_file_location('actual_recipe_contract',
            candidate / 'runtime/tests/ohos/android-recipe-compat.test.py')
        recipe = importlib.util.module_from_spec(spec); spec.loader.exec_module(recipe)
        fixtures = out / 'recipe-fixtures'; fixtures.mkdir()
        for name in ('base', 'node', 'python', 'proot', 'talloc', 'shmem', 'extra1', 'extra2'):
            (fixtures / name).write_bytes(('identical external fixture ' + name + '\n').encode())
        report['recipes'] = []
        for abi in ('x86_64', 'arm64-v8a'):
            results = {}
            for label, root in [('base', base), ('candidate', candidate)]:
                for stream in (True, False):
                    proc = recipe.run_recipe(root / 'runtime', fixtures, abi, stream=stream,
                                             engine=composition(root))
                    kind = 'stream' if stream else 'suffix'
                    (out / (label + '-' + abi + '-' + kind + '.stdout')).write_bytes(proc.stdout)
                    (out / (label + '-' + abi + '-' + kind + '.stderr')).write_bytes(proc.stderr)
                    report['commands'].append({'label': label + '-recipe-' + abi + '-' + kind,
                                               'runner': 'actual shell recipe block', 'exitCode': proc.returncode})
                    proc.check_returncode(); results[label, stream] = proc.stdout
            assert results['base', True] == results['candidate', True]
            assert results['base', False] == results['candidate', False]
            digest = hashlib.sha256(results['candidate', True]).hexdigest()
            assert results['candidate', False].decode().strip() == digest[:12]
            report['recipes'].append({'abi': abi, 'inputSHA256': digest})
        report['recipeSha256'] = report['recipes'][0]['inputSHA256']
        initial = helper.tree_manifest(pristine)
        save('pristine-before.json', initial)
        trees = {}
        report['temporaryCopies'] = []
        def clone(label, source):
            prefix = out / (label + '-prefix')
            assert not prefix.exists()
            shutil.copytree(source, prefix, symlinks=True, copy_function=shutil.copy2)
            report['temporaryCopies'].append({'action': 'independent-copy', 'path': str(prefix),
                                              'source': str(source), 'timeUTC': utc()})
            save('report.json', report)
            return prefix
        def retire(label):
            prefix = out / (label + '-prefix')
            assert label in ('base', 'upgraded') and prefix.parent == out and not prefix.is_symlink()
            assert (out / (label + '-tree.json')).is_file(), 'Save full manifest before retirement'
            shutil.rmtree(prefix)
            report['temporaryCopies'].append({'action': 'remove-completed-copy', 'path': str(prefix),
                                              'manifestSHA256': sha(out / (label + '-tree.json')), 'timeUTC': utc()})
            save('report.json', report)
        # First keep both independent Android trees for the original byte-by-byte comparison.
        for label, root in [('base', base), ('candidate', candidate)]:
            prefix = clone(label, pristine)
            assert helper.tree_manifest(prefix) == initial
            run(label, root, prefix, 'android')
            trees[label] = helper.tree_manifest(prefix)
            save(label + '-tree.json', trees[label])
            run(label + '-again', root, prefix, 'android')
            assert helper.tree_manifest(prefix) == trees[label], 'idempotence changed bytes'
        changes = helper.compare_trees(out / 'base-prefix', out / 'candidate-prefix', trees['base'], trees['candidate'])
        report['androidDifferences'] = changes
        assert not changes, changes
        retire('base')
        # Upgrade an independent candidate copy, save its whole-tree evidence, then release it.
        upgraded = clone('upgraded', out / 'candidate-prefix')
        assert helper.tree_manifest(upgraded) == trees['candidate']
        run('candidate-upgraded', candidate, upgraded, 'ohos')
        trees['upgraded'] = helper.tree_manifest(upgraded)
        save('upgraded-tree.json', trees['upgraded'])
        retire('upgraded')
        # Fresh OH is separately copied from pristine; keep it and Android for downstream full gates.
        prefix = clone('ohos', pristine)
        assert helper.tree_manifest(prefix) == initial
        run('ohos', candidate, prefix, 'ohos')
        trees['ohos'] = helper.tree_manifest(prefix)
        save('ohos-tree.json', trees['ohos'])
        run('ohos-again', candidate, prefix, 'ohos')
        assert helper.tree_manifest(prefix) == trees['ohos'], 'idempotence changed bytes'
        run('ohos-wrong-target', candidate, prefix, 'android', expected=1)
        assert helper.tree_manifest(prefix) == trees['ohos']
        assert not (out / 'ohos-wrong-target-target.json').exists()
        assert trees['upgraded'] == trees['ohos'], 'upgrade differs from a fresh OHOS tree'
        assert helper.tree_manifest(pristine) == initial
        report.update(status='PASS', endedUTC=utc(), actualAndroidEntries=len(trees['base']),
                      actualOhosEntries=len(trees['ohos']), pristineUnchanged=True,
                      ohosRejectedForAndroidWithoutWrites=True, androidUpgradesToOhos=True, idempotent=True)
        save('report.json', report)
        print(json.dumps({k: report[k] for k in ('status', 'actualAndroidEntries', 'actualOhosEntries', 'recipeSha256')}))
    except BaseException as error:
        report.update(status='FAIL', endedUTC=utc(), error=repr(error))
        save('report.json', report)
        raise


if __name__ == '__main__':
    main()
