// Discover commands in an isolated Node/PATH layout; nothing found is executed.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtempSync, mkdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { promisify } from 'node:util';
import { test } from 'node:test';

const run = promisify(execFile);
const installers = [
  ['host', new URL('../agent-host/lib/agents/package-install.js', import.meta.url).href],
  ['bridge', new URL('../bridge/dsh-go-bridge/lib/agents/package-install.js', import.meta.url).href],
];
const posix = { skip: process.platform === 'win32' && 'POSIX executable-directory fixture; Windows is not simulated' };

/** An executable `npm` directory comes first on PATH; a valid npm comes after it. */
async function discover(t, installer, { javascript = false } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-manager-command-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const nodeBin = join(root, 'node', 'bin'), earlier = join(root, 'earlier'), later = join(root, 'later');
  for (const directory of [nodeBin, earlier, later]) mkdirSync(directory, { recursive: true });
  const node = join(nodeBin, 'node');
  symlinkSync(process.execPath, node);
  mkdirSync(join(earlier, 'npm'), { mode: 0o755 });
  const command = join(later, 'npm'), scriptFile = javascript ? join(later, 'npm fixture.cjs') : command;
  writeFileSync(scriptFile, `#!${process.execPath}\n`, { mode: 0o755 });
  if (javascript) symlinkSync(scriptFile, command);
  const script = `
    process.execPath = ${JSON.stringify(node)};
    const {managerCommand} = await import(${JSON.stringify(installer)});
    console.log(JSON.stringify(managerCommand('npm')));
  `;
  const { stdout } = await run(process.execPath, ['--input-type=module', '-e', script], {
    timeout: 5000,
    env: {
      ...Object.fromEntries(Object.entries(process.env).filter(([name]) => name.toUpperCase() !== 'PATH')),
      PATH: [earlier, later].join(delimiter),
    },
  });
  return { found: JSON.parse(stdout.trim()), command, scriptFile, node };
}

for (const [name, installer] of installers) {
  test(`${name}: PATH discovery skips a same-name directory before a valid package manager`, posix, async t => {
    const { found, command } = await discover(t, installer);
    assert.deepEqual(found, { name: 'npm', file: command, args: [] });
  });

  test(`${name}: a symlinked JavaScript entry after it still runs through Node`, posix, async t => {
    const { found, scriptFile, node } = await discover(t, installer, { javascript: true });
    assert.deepEqual(found, { name: 'npm', file: node, args: [scriptFile] });
  });
}
