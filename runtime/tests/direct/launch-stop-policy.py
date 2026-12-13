#!/usr/bin/env python3
"""Run real LaunchStart and exact Controller stop/decision methods on a bounded JVM fixture.

Android's Handler, preferences and start-service boundary are controlled here.
This does not run DSH, an Android Service, device probes, or process cleanup.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

here = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source', type=Path, default=here.parents[2])
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--kotlinc', default=os.environ.get('KOTLINC', 'kotlinc'))
parser.add_argument('--stdlib', type=Path, help='kotlin-stdlib.jar, if not beside the compiler distribution')
parser.add_argument('--case', action='append', choices=[
    'pending-stop', 'stop-before-activity', 'rejected-stop', 'completed-decision',
])
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=False)
runtime = args.source.resolve() / 'app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime'
fixture = here / 'launch-stop-probe'
controller = (runtime / 'RuntimeController.kt').read_text()
sections = {}


def extract(name, begin, end):
    if controller.count(begin) != 1:
        raise ValueError(f'{name}: expected one production method boundary')
    start = controller.index(begin)
    stop = controller.index(end, start)
    text = controller[start:stop].rstrip()
    sections[name] = {
        'beginLine': controller[:start].count('\n') + 1,
        'endLine': controller[:start + len(text)].count('\n') + 1,
        'sha256': hashlib.sha256(text.encode()).hexdigest(),
    }
    return text


bindings = {
    '@@PHASE@@': extract('Phase', '    enum class Phase(', '\n\n    fun interface EventSink'),
    '@@AUTO_START@@': extract('shouldAutoStart', '    internal fun shouldAutoStart(', '\n    fun status()'),
    '@@STOP@@': extract('stopProcess', '    @Synchronized internal fun stopProcess(', '\n    /** The default network changed'),
}
template = (fixture / 'RuntimeController.kt.in').read_text()
for marker, source in bindings.items():
    if template.count(marker) != 1:
        raise ValueError(f'expected one fixture binding: {marker}')
    template = template.replace(marker, source)
generated = out / 'RuntimeController.kt'
generated.write_text(template)
(out / 'method-source.json').write_text(json.dumps(sections, indent=2) + '\n')
sources = [runtime / 'LaunchStart.kt', runtime / 'RuntimeServiceRecovery.kt', generated]
sources += sorted(fixture.glob('*.kt'))
inputs = [runtime / 'RuntimeController.kt', fixture / 'RuntimeController.kt.in', Path(__file__).resolve(), *sources]
(out / 'inputs.json').write_text(json.dumps([
    {'path': str(p), 'bytes': p.stat().st_size, 'sha256': hashlib.sha256(p.read_bytes()).hexdigest()}
    for p in inputs
], indent=2) + '\n')
compiler = shutil.which(args.kotlinc)
if compiler is None:
    raise SystemExit(f'Kotlin compiler unavailable: {args.kotlinc}')
stdlib = args.stdlib or Path(compiler).resolve().parents[1] / 'lib/kotlin-stdlib.jar'
if not stdlib.is_file():
    raise SystemExit(f'Kotlin runtime unavailable; pass --stdlib: {stdlib}')
jar = out / 'launch-stop.jar'
command = [compiler, '-jvm-target', '17', '-no-stdlib', '-no-reflect', '-classpath', str(stdlib),
           *map(str, sources), '-d', str(jar)]
compiled = subprocess.run(command, text=True, capture_output=True, timeout=60)
(out / 'compile.stdout.log').write_text(compiled.stdout)
(out / 'compile.stderr.log').write_text(compiled.stderr)
(out / 'compile-command.json').write_text(json.dumps({'argv': command, 'exit': compiled.returncode}, indent=2) + '\n')
if compiled.returncode != 0:
    print(compiled.stderr)
    raise SystemExit(2)
records = []
for case in args.case or ['pending-stop', 'stop-before-activity', 'rejected-stop', 'completed-decision']:
    command = ['java', '-cp', str(jar) + os.pathsep + str(stdlib),
               'io.github.ccch1mneyyy.dsh_app.runtime.LaunchStopProbeKt', case]
    result = subprocess.run(command, text=True, capture_output=True, timeout=10)
    (out / f'{case}.stdout.log').write_text(result.stdout)
    (out / f'{case}.stderr.log').write_text(result.stderr)
    records.append({'case': case, 'argv': command, 'exit': result.returncode})
    print(result.stdout, end='')
(out / 'commands.json').write_text(json.dumps(records, indent=2) + '\n')
summary = {
    'scope': 'real LaunchStart, RuntimeServiceRecovery and exact extracted Controller methods; controlled Android edges',
    'compiled': True,
    'passed': sum(r['exit'] == 0 for r in records),
    'failed': sum(r['exit'] != 0 for r in records),
}
(out / 'summary.json').write_text(json.dumps(summary, indent=2) + '\n')
print(json.dumps(summary))
raise SystemExit(0 if summary['failed'] == 0 else 1)
