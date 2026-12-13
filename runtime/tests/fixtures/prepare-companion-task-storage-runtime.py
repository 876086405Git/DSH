#!/usr/bin/env python3
"""Expose verified whole 0.3 storage modules and unchanged bridge files to tests.

No source extraction, engine emulation, dependency installation, or downloads.
The small fixture forwards package exports to a separately prepared prefix.
"""
import argparse
import hashlib
import importlib.util
import json
import shutil
import sys
from pathlib import Path

sys.dont_write_bytecode = True


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tree_sha(directory):
    rows = [[p.relative_to(directory).as_posix(), sha(p)]
            for p in sorted(directory.rglob('*'), key=lambda p: p.relative_to(directory).parts)
            if p.is_file() and 'node_modules' not in p.relative_to(directory).parts]
    return hashlib.sha256(json.dumps(rows, separators=(',', ':'), ensure_ascii=True).encode()).hexdigest()


def prepare(prefix, out, *, companion=False, bridge_prefix=None):
    prefix, out = prefix.resolve(), out.resolve()
    here = Path(__file__).resolve().parent
    runtime = here.parents[1]
    engine = json.loads((here / 'companion-task-source-pins.json').read_text())['engine030']
    storage = ['dsh-storage', 'dsh-storage-domain', 'dsh-storage-json', 'dsh-atomic-write']
    sources = engine['sources'] if companion else {
        path: expected for path, expected in engine['sources'].items()
        if path.split('/')[1] in [*storage, 'cordis']
    }
    for path, expected in sources.items():
        if sha(prefix / 'node_modules' / path) != expected:
            raise ValueError('Source pin mismatch: ' + path)
    dependencies = engine['dependencies']
    for name, expected in dependencies.items():
        package = prefix / 'node_modules' / name
        if json.loads((package / 'package.json').read_text())['version'] != expected['version'] \
                or tree_sha(package) != expected['tree_sha256']:
            raise ValueError('Dependency pin mismatch: ' + name)
    # Verify the locked PDF test resource before creating any output.
    # The preparer never downloads packages or installs native canvas.
    pdf_module = None
    if companion:
        spec = importlib.util.spec_from_file_location('bridge_dependencies', runtime / 'lib/bridge_dependencies.py')
        pdf_module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(pdf_module)
        pdf_module.pdf_files(bridge_prefix)
    out.mkdir(parents=True, exist_ok=False)
    (out / 'package.json').write_text('{"type":"module"}\n')
    for name in storage:
        package = out / 'node_modules/@deepseek-ai' / name
        package.mkdir(parents=True)
        (package / 'package.json').write_text(json.dumps({'type': 'module', 'main': 'index.js'}) + '\n')
        source = prefix / 'node_modules/@deepseek-ai' / name / 'lib/index.js'
        (package / 'index.js').write_text('export * from ' + json.dumps(source.as_uri()) + ';\n')
    if companion:
        for child in (prefix / 'node_modules').iterdir():
            if child.name in ('@deepseek-ai', 'pdfjs-dist'):
                continue
            (out / 'node_modules' / child.name).symlink_to(child, target_is_directory=child.is_dir())
        for child in (prefix / 'node_modules/@deepseek-ai').iterdir():
            if child.name not in storage:
                (out / 'node_modules/@deepseek-ai' / child.name).symlink_to(child, target_is_directory=child.is_dir())
    else:
        for name in dependencies:
            destination = out / 'node_modules' / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.symlink_to(prefix / 'node_modules' / name, target_is_directory=True)
    bridge = runtime / 'bridge/dsh-go-bridge/lib/companion'
    if companion:
        shutil.copytree(bridge, out / 'companion')
    else:
        (out / 'companion').mkdir()
        for name in ['task-store.js', 'task-schema.js', 'schema.js', 'state.js']:
            shutil.copyfile(bridge / name, out / 'companion' / name)
    bridge_hashes = {p.relative_to(out / 'companion').as_posix(): sha(p)
                     for p in sorted((out / 'companion').rglob('*')) if p.is_file()}
    evidence = {
        'scope': 'whole real 0.3 storage modules; unchanged bridge; no source extraction' if not companion
                 else 'whole real 0.3 modules; unchanged complete companion bridge; no Agent/Approval/model source extraction',
        'prefix': str(prefix), 'sources': sources, 'dependencies': dependencies, 'bridge': bridge_hashes,
    }
    if companion:
        vendor = bridge.parent / 'vendor'
        shutil.copytree(vendor, out / 'vendor')
        for version in [1, 2]:
            shutil.copytree(here / f'companion-task-v{version}-original', out / f'legacy-v{version}')
        pdf = pdf_module.copy_pdf(bridge_prefix, out / 'node_modules')
        evidence['pdf_dependency'] = {p.relative_to(pdf).as_posix(): sha(p) for p in sorted(pdf.rglob('*')) if p.is_file()}
        evidence['vendor'] = {p.relative_to(vendor).as_posix(): sha(p) for p in sorted(vendor.rglob('*')) if p.is_file()}
        evidence['source_extraction'] = False
        evidence['historical_schema_fixtures'] = ['legacy-v1', 'legacy-v2']
    (out / 'source-evidence.json').write_text(json.dumps(evidence, indent=2) + '\n')
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prefix', required=True, type=Path)
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    print(prepare(args.prefix, args.out))


if __name__ == '__main__':
    main()
