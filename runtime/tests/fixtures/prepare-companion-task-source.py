#!/usr/bin/env python3
"""Prepare companion tests from verified whole 0.3 runtime modules.

Supply a separately patched runtime prefix and the bridge's locked, already
installed PDF dependency prefix. No source slicing, fake engine classes,
downloads, dependency installation, or platform-completion claim is made here.
"""
import argparse
import importlib.util
import sys
from pathlib import Path

sys.dont_write_bytecode = True
here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('companion_storage_runtime', here / 'prepare-companion-task-storage-runtime.py')
storage_runtime = importlib.util.module_from_spec(spec)
spec.loader.exec_module(storage_runtime)
# Preserve the dependency identity helper used by the existing cross-platform
# path-order regression test; actual preparation uses the same implementation.
tree_sha = storage_runtime.tree_sha


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prefix', required=True, type=Path)
    parser.add_argument('--bridge-prefix', required=True, type=Path)
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    print(storage_runtime.prepare(args.prefix, args.out, companion=True, bridge_prefix=args.bridge_prefix.resolve()))


if __name__ == '__main__':
    main()
