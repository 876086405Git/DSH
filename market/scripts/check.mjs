import { readFile, readdir, mkdir, writeFile, stat } from 'node:fs/promises';
import { resolve, basename } from 'node:path';
import { pathToFileURL } from 'node:url';
import { inspect, filename } from './core.mjs';

async function checkFile(filePath, options = {}) {
  const file = basename(filePath);
  const entry = JSON.parse(await readFile(resolve(filePath), 'utf8'));
  const report = await inspect(entry, options);
  if (file !== filename(entry.name ?? '')) report.denials.push('filename-mismatch');
  report.status = report.denials.length ? 'denied' : 'passed';
  return { entry, report };
}

export async function checkDirectory(directory = 'plugins', options = {}) {
  const rows = [];
  const names = new Set();
  for (const file of (await readdir(directory)).filter((f) => f.endsWith('.json')).sort()) {
    const { entry, report } = await checkFile(resolve(directory, file), options);
    if (names.has(entry.name)) report.denials.push('duplicate-package');
    names.add(entry.name);
    report.status = report.denials.length ? 'denied' : 'passed';
    rows.push({ entry, report });
  }
  return rows;
}

export async function checkTarget(target = 'plugins', options = {}) {
  const info = await stat(target);
  if (info.isFile()) return [await checkFile(target, options)];
  return checkDirectory(target, options);
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const rows = await checkTarget(process.argv[2] ?? 'plugins');
    await mkdir('reports', { recursive: true });
    for (const { entry, report } of rows) {
      const name = typeof entry?.name === 'string' && entry.name ? entry.name : 'invalid';
      await writeFile(resolve('reports', basename(filename(name))), JSON.stringify(report, null, 2) + '\n');
    }
    console.log(
      JSON.stringify(
        { passed: rows.every((r) => r.report.status === 'passed'), results: rows.map((r) => r.report) },
        null,
        2,
      ),
    );
    if (rows.some((r) => r.report.status !== 'passed')) process.exitCode = 1;
  } catch (e) {
    console.error(JSON.stringify({ passed: false, error: e.message }));
    process.exitCode = 1;
  }
}
