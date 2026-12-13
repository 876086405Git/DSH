import assert from 'node:assert/strict';
import test from 'node:test';
import { readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fixture } from './git-owned-fixture.mjs';

// Native Git recorded byte outputs, independent of the OH formatting helper.
const oracle = JSON.parse(await readFile(new URL('./git-path-output-oracle.json', import.meta.url), 'utf8'));
for (const sample of oracle.cases) {
  test(`Git path fields preserve native quoting and NUL bytes: core.quotePath=${JSON.stringify(sample.quotePath)}`, async t => {
    const f = await fixture(t);
    await f.run(['init']);
    for (const name of oracle.names) await writeFile(join(f.dir, name), 'content\n');
    await f.run(['add', '--all']);
    if (sample.quotePath === '-1') {
      // The existing OH setter rejects dash-prefixed values. A repository may
      // nevertheless already contain Git's valid signed boolean integer.
      const config = join(f.dir, '.git/config');
      await writeFile(config, await readFile(config, 'utf8') + '\n[core]\n\tquotePath = -1\n');
    } else if (sample.quotePath !== null) await f.run(['config', 'core.quotePath', sample.quotePath]);
    for (const expected of sample.results) {
      const actual = await f.run(expected.args);
      assert.equal(actual.exitCode, expected.exitCode, expected.args.join(' '));
      assert.equal(actual.stderr, expected.stderr, expected.args.join(' '));
      assert.deepEqual(Buffer.from(actual.stdout), Buffer.from(expected.stdout), expected.args.join(' '));
    }
  });
}

// Native patch path headers, not hunk/index formatting, define this comparison.
const patchOracle = JSON.parse(await readFile(new URL('./git-patch-output-oracle.json', import.meta.url), 'utf8'));
for (const sample of patchOracle.cases) for (const cached of [false, true]) {
  test(`Git text patch path: ${JSON.stringify(sample.name)} cached=${cached} quotePath=${sample.quotePath}`, async t => {
    const f = await fixture(t);
    await f.run(['init']);
    await writeFile(join(f.dir, sample.name), patchOracle.old);
    await f.run(['add', '--all']); await f.run(['commit', '-m', 'base']);
    if (sample.quotePath !== null) await f.run(['config', 'core.quotePath', sample.quotePath]);
    await writeFile(join(f.dir, sample.name), patchOracle.new);
    if (cached) await f.run(['add', '--all']);
    const result = await f.run(['diff', ...(cached ? ['--cached'] : []), '--', sample.name]);
    const headers = result.stdout.split('\n').filter(line => /^(diff --git |--- |\+\+\+ )/.test(line));
    assert.equal(headers.length, 3);
    for (let index = 0; index < headers.length; index++) {
      // jsdiff permits an empty tab-delimited timestamp after a file header.
      assert(headers[index] === sample.headers[index] || (index > 0 && headers[index] === sample.headers[index] + '\t'),
        JSON.stringify({ actual: headers[index], expected: sample.headers[index] }));
    }
  });
}

test('Git rename path fields preserve quoting and NUL bytes', async t => {
  const [{ rename, lstat }, { createHash }, { executeGit }] = await Promise.all([
    import('node:fs/promises'),
    import('node:crypto'),
    import('./git-owned-fixture.mjs'),
  ]);
  const f = await fixture(t);
  const oldName = 'old\t左\n🙂.txt';
  const newName = 'new\t右\né.txt';
  const content = Buffer.from('same content\n');
  const pack = value => {
    const bytes = Buffer.from(value);
    return {
      bytes: bytes.length,
      hex: bytes.toString('hex'),
      sha256: createHash('sha256').update(bytes).digest('hex'),
    };
  };
  const setup = [];
  const setupRun = async args => {
    const result = await f.run(args);
    setup.push({
      args, exitCode: result.exitCode,
      stdout: pack(result.stdout), stderr: pack(result.stderr),
    });
  };
  const snapshot = async () => ({
    content: pack(await readFile(join(f.dir, newName))),
    oldMissing: await lstat(join(f.dir, oldName)).then(
      () => false,
      error => {
        if (error.code === 'ENOENT') return true;
        throw error;
      },
    ),
    index: pack(await readFile(join(f.dir, '.git/index'))),
    ownedRecords: Object.keys(await f.records()).length,
  });

  await setupRun(['init']);
  await writeFile(join(f.dir, oldName), content);
  await setupRun(['add', '--all']);
  await setupRun(['commit', '-m', 'base']);
  await rename(join(f.dir, oldName), join(f.dir, newName));
  await setupRun(['add', '--all']);
  const initial = await snapshot();

  // Independent literal expectations; no production quoting helper is used.
  const samples = [
    {
      quotePath: null,
      oldQuoted: '"old\\t\\345\\267\\246\\n\\360\\237\\231\\202.txt"',
      newQuoted: '"new\\t\\345\\217\\263\\n\\303\\251.txt"',
    },
    {
      quotePath: 'false',
      oldQuoted: '"old\\t左\\n🙂.txt"',
      newQuoted: '"new\\t右\\né.txt"',
    },
  ];
  const observations = [];
  for (const sample of samples) {
    if (sample.quotePath !== null)
      await setupRun(['config', 'core.quotePath', sample.quotePath]);
    for (const [kind, flags] of [
      ['patch', []],
      ['numstat', ['--numstat']],
      ['nul', ['--numstat', '-z']],
    ]) {
      const args = ['diff', '--cached', '-M', ...flags];
      const result = await executeGit(args, { ...f.ctx });
      observations.push({
        quotePath: sample.quotePath, kind, args,
        exitCode: result.exitCode,
        stdout: pack(result.stdout),
        stderr: pack(result.stderr),
        files: await snapshot(),
      });
    }
  }
  t.diagnostic(JSON.stringify({
    fixtureRoot: f.root, repository: f.dir,
    oldName, newName, input: pack(content),
    setup, initial, observations,
  }));

  assert.equal(observations.length, 6);
  const success = row => {
    assert.equal(row.exitCode, 0, JSON.stringify(row.args));
    assert.equal(row.stderr.hex, '', JSON.stringify(row.args));
  };
  const nulExpected = Buffer.from('0\t0\t\0' + oldName + '\0' + newName + '\0');
  for (const row of observations.filter(row => row.kind === 'nul')) {
    success(row);
    assert.deepEqual(Buffer.from(row.stdout.hex, 'hex'), nulExpected);
  }

  for (const row of observations) {
    assert.deepEqual(row.files.content, pack(content));
    assert.equal(row.files.oldMissing, true);
    assert.deepEqual(row.files.index, initial.index);
    assert.equal(row.files.ownedRecords, 0);
  }

  for (const row of observations.filter(row => row.kind !== 'nul')) {
    success(row);
    const sample = samples.find(value => value.quotePath === row.quotePath);
    const bytes = Buffer.from(row.stdout.hex, 'hex');
    if (row.kind === 'numstat') {
      const expected = Buffer.from('0\t0\t' + sample.oldQuoted + ' => ' + sample.newQuoted + '\n');
      assert.deepEqual(bytes, expected);
    } else {
      const lines = bytes.toString('utf8').split('\n')
        .filter(line => /^(rename from |rename to )/.test(line));
      assert.equal(lines.length, 2);
      const expected = Buffer.from('rename from ' + sample.oldQuoted + '\nrename to ' + sample.newQuoted + '\n');
      assert.deepEqual(Buffer.from(lines.join('\n') + '\n'), expected);
    }
  }
});

// The tree entry metadata and blob ID come from the fixed file bytes.
// These expected path bytes are independent of the platform quoting helper.
test('Git ls-tree path fields preserve quoting and NUL bytes', async t => {
  const { createHash } = await import('node:crypto');
  const { lstat } = await import('node:fs/promises');
  const { executeGit } = await import('./git-owned-fixture.mjs');
  const name = 'a\tb\n中.txt';
  const content = Buffer.from('hello\n', 'utf8');
  const knownOid = 'ce013625030ba8dba906f756967f9e9ca394464a';
  const blob = Buffer.concat([Buffer.from('blob ' + content.length + '\0', 'ascii'), content]);
  assert.equal(content.length, 6);
  assert.equal(createHash('sha1').update(blob).digest('hex'), knownOid);

  const prefix = '100644 blob ' + knownOid;
  const ordinaryPrefix = prefix + '\t';
  // A field separator plus the seven-column decimal size field.
  const longPrefix = prefix + '       6\t';
  const defaultName = '"a\\tb\\n\\344\\270\\255.txt"';
  const falseName = '"a\\tb\\n中.txt"';
  const expected = {
    A: Buffer.from(ordinaryPrefix + defaultName + '\n', 'utf8'),
    B: Buffer.from(ordinaryPrefix + falseName + '\n', 'utf8'),
    C: Buffer.from(longPrefix + falseName + '\n', 'utf8'),
    D: Buffer.concat([Buffer.from(longPrefix, 'ascii'), Buffer.from(name, 'utf8'), Buffer.from([0])]),
  };
  const queries = [
    { id: 'A', quotePath: null, args: ['ls-tree', 'HEAD'], control: false },
    { id: 'B', quotePath: 'false', args: ['ls-tree', 'HEAD'], control: false },
    { id: 'C', quotePath: 'false', args: ['ls-tree', '-l', 'HEAD'], control: false },
    { id: 'D', quotePath: 'false', args: ['ls-tree', '-l', '-z', 'HEAD'], control: true },
  ];
  const pack = data => ({
    bytes: data.length, hex: data.toString('hex'),
    sha256: createHash('sha256').update(data).digest('hex'),
  });
  const f = await fixture(t);
  await f.run(['init']);
  const file = join(f.dir, name);
  await writeFile(file, content, { mode: 0o644 });
  await f.run(['add', '--all']);
  await f.run(['commit', '-m', 'base']);
  const snapshot = async () => {
    const stat = await lstat(file);
    return {
      userFile: {
        regular: stat.isFile(), mode: stat.mode, size: stat.size,
        dev: stat.dev, ino: stat.ino, nlink: stat.nlink, uid: stat.uid, gid: stat.gid,
        mtimeMs: stat.mtimeMs, ctimeMs: stat.ctimeMs,
        content: pack(await readFile(file)),
      },
      index: pack(await readFile(join(f.dir, '.git', 'index'))),
      ownedRecords: await f.records(),
    };
  };
  const initial = await snapshot();
  assert.equal(initial.userFile.regular, true, 'fixture must contain an ordinary file');
  assert.equal(initial.userFile.mode & 0o111, 0, 'fixture must have no execute bit');
  assert.equal(initial.userFile.size, content.length);
  assert.deepEqual(initial.userFile.content, pack(content));
  assert.equal(Object.keys(initial.ownedRecords).length, 0, 'setup releases index ownership');

  const observations = [];
  let currentQuotePath = null;
  for (const query of queries) {
    if (query.quotePath !== currentQuotePath) {
      await f.run(['config', 'core.quotePath', 'false']);
      currentQuotePath = query.quotePath;
    }
    // Do not use f.run here: a target result must not assert before all four queries.
    const result = await executeGit(query.args, { ...f.ctx });
    observations.push({
      ...query,
      result: { exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr },
      stdout: pack(Buffer.from(result.stdout, 'utf8')),
      files: await snapshot(),
    });
  }
  t.diagnostic(JSON.stringify({
    name, content: pack(content), knownOid, initial,
    expected: Object.fromEntries(Object.entries(expected).map(([id, value]) => [id, pack(value)])),
    observations,
  }));
  assert.equal(observations.length, 4);
  const assertOutput = observation => {
    const label = observation.id + ': ' + observation.args.join(' ');
    assert.equal(observation.result.exitCode, 0, label + ' exit');
    assert.equal(observation.result.stderr, '', label + ' stderr');
    assert.deepEqual(Buffer.from(observation.result.stdout, 'utf8'), expected[observation.id], label + ' bytes');
  };

  // Establish the unchanged NUL control before judging the three quoting targets.
  assertOutput(observations[3]);
  for (const observation of observations) {
    assert.deepEqual(observation.files, initial, observation.id + ': file/index/ownership unchanged');
    assert.equal(Object.keys(observation.files.ownedRecords).length, 0, observation.id + ': ownership released');
  }
  for (const observation of observations.slice(0, 3)) assertOutput(observation);
});

// Compare the complete binary diagnostic suffix, not the unrelated patch index.
// Byte offsets preserve LF inside a currently unquoted pathname.
test('Git binary diff path diagnostics preserve quoting and NUL numstat', async t => {
  const { createHash } = await import('node:crypto');
  const { lstat } = await import('node:fs/promises');
  const { executeGit } = await import('./git-owned-fixture.mjs');
  const name = 'a\tb\n中.bin';
  const oldContent = Buffer.from('0041', 'hex');
  const newContent = Buffer.from('0042', 'hex');
  const expected = {
    A: Buffer.from('Binary files "a/a\\tb\\n\\344\\270\\255.bin" and "b/a\\tb\\n\\344\\270\\255.bin" differ\n', 'utf8'),
    B: Buffer.from('Binary files "a/a\\tb\\n中.bin" and "b/a\\tb\\n中.bin" differ\n', 'utf8'),
    C: Buffer.concat([Buffer.from('-\t-\t', 'ascii'), Buffer.from(name, 'utf8'), Buffer.from([0])]),
  };
  const queries = [
    { id: 'A', quotePath: null, args: ['diff'], control: false },
    { id: 'B', quotePath: 'false', args: ['diff'], control: false },
    { id: 'C', quotePath: 'false', args: ['diff', '--numstat', '-z'], control: true },
  ];
  const pack = data => ({
    bytes: data.length, hex: data.toString('hex'),
    sha256: createHash('sha256').update(data).digest('hex'),
  });
  const marker = Buffer.from('Binary files ', 'ascii');
  const diagnostic = data => {
    const start = data.indexOf(marker);
    const next = start < 0 ? -1 : data.indexOf(marker, start + marker.length);
    return { start, next, tail: start < 0 ? null : pack(data.subarray(start)) };
  };

  const f = await fixture(t);
  await f.run(['init']);
  const file = join(f.dir, name);
  await writeFile(file, oldContent, { mode: 0o644 });
  await f.run(['add', '--all']);
  await f.run(['commit', '-m', 'base']);
  await writeFile(file, newContent);
  const snapshot = async () => {
    const stat = await lstat(file);
    return {
      userFile: {
        regular: stat.isFile(), mode: stat.mode, size: stat.size,
        dev: stat.dev, ino: stat.ino, nlink: stat.nlink, uid: stat.uid, gid: stat.gid,
        mtimeMs: stat.mtimeMs, ctimeMs: stat.ctimeMs,
        content: pack(await readFile(file)),
      },
      index: pack(await readFile(join(f.dir, '.git', 'index'))),
      ownedRecords: await f.records(),
    };
  };
  // This baseline is after the worktree change to 0042, with 0041 still staged.
  const initial = await snapshot();
  assert.equal(initial.userFile.regular, true, 'fixture must contain an ordinary file');
  assert.equal(initial.userFile.mode & 0o111, 0, 'fixture must have no execute bit');
  assert.equal(initial.userFile.size, newContent.length);
  assert.deepEqual(initial.userFile.content, pack(newContent));
  assert.equal(Object.keys(initial.ownedRecords).length, 0, 'setup releases index ownership');

  const observations = [];
  let currentQuotePath = null;
  for (const query of queries) {
    if (query.quotePath !== currentQuotePath) {
      await f.run(['config', 'core.quotePath', 'false']);
      currentQuotePath = query.quotePath;
    }
    // Direct execution keeps output assertions after all three observations.
    const result = await executeGit(query.args, { ...f.ctx });
    const stdout = Buffer.from(result.stdout, 'utf8');
    observations.push({
      ...query,
      result: { exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr },
      stdout: pack(stdout),
      binaryDiagnostic: query.control ? null : diagnostic(stdout),
      files: await snapshot(),
    });
  }
  t.diagnostic(JSON.stringify({
    name, oldContent: pack(oldContent), newContent: pack(newContent), initial,
    expected: Object.fromEntries(Object.entries(expected).map(([id, value]) => [id, pack(value)])),
    observations,
  }));
  assert.equal(observations.length, 3);
  const assertSuccess = observation => {
    const label = observation.id + ': ' + observation.args.join(' ');
    assert.equal(observation.result.exitCode, 0, label + ' exit');
    assert.equal(observation.result.stderr, '', label + ' stderr');
  };

  const control = observations[2];
  assertSuccess(control);
  assert.deepEqual(Buffer.from(control.result.stdout, 'utf8'), expected.C, 'C: complete NUL numstat bytes');
  for (const observation of observations) {
    assert.deepEqual(observation.files, initial, observation.id + ': file/index/ownership unchanged');
    assert.equal(Object.keys(observation.files.ownedRecords).length, 0, observation.id + ': ownership released');
  }
  for (const observation of observations.slice(0, 2)) {
    assertSuccess(observation);
    const selection = observation.binaryDiagnostic;
    assert(selection.start >= 0, observation.id + ': binary diagnostic marker exists');
    assert.equal(selection.next, -1, observation.id + ': binary diagnostic marker is unique');
    const stdout = Buffer.from(observation.result.stdout, 'utf8');
    assert.deepEqual(stdout.subarray(selection.start), expected[observation.id],
      observation.id + ': complete binary diagnostic suffix including pathname LF');
  }
});

// Equal binary contents retain mode headers without a content-change diagnostic.
// Each query starts after its own intentional mutation; collect both before assertions.
test('Git binary mode-only patch preserves content equality', async t => {
  const { createHash } = await import('node:crypto');
  const { chmod, lstat } = await import('node:fs/promises');
  const { executeGit } = await import('./git-owned-fixture.mjs');
  const name = 'binary.bin';
  const oldContent = Buffer.from('0041', 'hex');
  const newContent = Buffer.from('0042', 'hex');
  const expected = {
    A: Buffer.from('diff --git a/binary.bin b/binary.bin\nold mode 100644\nnew mode 100755\n', 'utf8'),
    B: Buffer.from('Binary files a/binary.bin and b/binary.bin differ\n', 'utf8'),
  };
  const pack = data => ({
    bytes: data.length, hex: data.toString('hex'),
    sha256: createHash('sha256').update(data).digest('hex'),
  });
  const marker = Buffer.from('Binary files ', 'ascii');
  const diagnostic = data => {
    const start = data.indexOf(marker);
    const next = start < 0 ? -1 : data.indexOf(marker, start + marker.length);
    return { start, next, tail: start < 0 ? null : pack(data.subarray(start)) };
  };

  const f = await fixture(t);
  const file = join(f.dir, name);
  const userFile = async () => {
    const stat = await lstat(file);
    return {
      regular: stat.isFile(), mode: stat.mode, size: stat.size,
      dev: stat.dev, ino: stat.ino, nlink: stat.nlink, uid: stat.uid, gid: stat.gid,
      mtimeMs: stat.mtimeMs, ctimeMs: stat.ctimeMs,
      content: pack(await readFile(file)),
    };
  };
  const snapshot = async () => ({
    userFile: await userFile(),
    index: pack(await readFile(join(f.dir, '.git', 'index'))),
    ownedRecords: await f.records(),
  });
  const setups = [];
  const setup = async args => {
    const result = await f.run(args);
    setups.push({ args, result });
  };
  await setup(['init']);
  await setup(['config', 'core.filemode', 'true']);
  await writeFile(file, oldContent, { mode: 0o644 });
  await chmod(file, 0o644);
  const stagedFile = await userFile();
  await setup(['add', '--all']);
  await setup(['commit', '-m', 'base']);
  await chmod(file, 0o755);

  const observations = [];
  for (const query of [{ id: 'A', args: ['diff'] }, { id: 'B', args: ['diff'] }]) {
    if (query.id === 'B') await writeFile(file, newContent);
    // A starts after chmod; B starts after the 0042 overwrite, still executable.
    const initial = await snapshot();
    const result = await executeGit(query.args, { ...f.ctx });
    const stdout = Buffer.from(result.stdout, 'utf8');
    observations.push({
      ...query, initial,
      result: { exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr },
      stdout: pack(stdout), binaryDiagnostic: diagnostic(stdout),
      files: await snapshot(),
    });
  }
  t.diagnostic(JSON.stringify({
    kind: 'binary-mode-only', name, oldContent: pack(oldContent), newContent: pack(newContent),
    setups, stagedFile,
    expected: Object.fromEntries(Object.entries(expected).map(([id, value]) => [id, pack(value)])),
    observations,
  }));
  assert.equal(observations.length, 2);
  assert.equal(setups.length, 4);
  assert.equal(expected.A.length, 69);
  assert.equal(expected.B.length, 50);
  const assertSuccess = observation => {
    assert.equal(observation.result.exitCode, 0, observation.id + ': diff exit');
    assert.equal(observation.result.stderr, '', observation.id + ': diff stderr');
  };

  // The content-change control and every invariant precede the mode-only target.
  const control = observations[1];
  assertSuccess(control);
  assert(control.binaryDiagnostic.start >= 0, 'B: binary diagnostic marker exists');
  assert.equal(control.binaryDiagnostic.next, -1, 'B: binary diagnostic marker is unique');
  assert.deepEqual(Buffer.from(control.result.stdout, 'utf8').subarray(control.binaryDiagnostic.start),
    expected.B, 'B: complete binary-content diagnostic suffix');
  assert.equal(stagedFile.regular, true, 'SETUP_ERROR: initial ordinary file');
  assert.equal(stagedFile.mode & 0o7777, 0o644, 'SETUP_ERROR: explicit 0644 before add/commit');
  assert.deepEqual(stagedFile.content, pack(oldContent), 'SETUP_ERROR: committed 0041 bytes');
  for (const observation of observations) {
    assertSuccess(observation);
    assert.equal(observation.initial.userFile.regular, true, observation.id + ': ordinary file');
    assert.equal(observation.initial.userFile.mode & 0o7777, 0o755, observation.id + ': executable phase');
    assert.equal(observation.initial.userFile.size, 2, observation.id + ': two content bytes');
    assert.deepEqual(observation.initial.userFile.content,
      pack(observation.id === 'A' ? oldContent : newContent), observation.id + ': phase input bytes');
    assert.deepEqual(observation.initial.ownedRecords, [], observation.id + ': ownership initially empty');
    assert.deepEqual(observation.files.ownedRecords, [], observation.id + ': ownership remains empty');
    assert.deepEqual(observation.files, observation.initial,
      observation.id + ': own phase file metadata/content/index/ledger unchanged');
  }
  assert.deepEqual(observations[1].initial.index, observations[0].initial.index,
    'intentional worktree mutation does not stage or change index bytes');
  assert.deepEqual(Buffer.from(observations[0].result.stdout, 'utf8'), expected.A,
    'A: whole mode-only patch preserves content equality');
});

// Numstat counts raw file lines; distinct invalid UTF-8 bytes must remain distinct.
test('Git numstat preserves byte identity for non-UTF8 text', async t => {
  const { createHash } = await import('node:crypto');
  const { chmod, lstat } = await import('node:fs/promises');
  const { executeGit } = await import('./git-owned-fixture.mjs');
  const inputs = [
    { name: 'bad.txt', old: Buffer.from('ff0a', 'hex'), next: Buffer.from('fe0a', 'hex') },
    { name: 'utf8.txt', old: Buffer.from('甲\n', 'utf8'), next: Buffer.from('乙\n', 'utf8') },
  ];
  const args = ['diff', '--numstat', '-z'];
  const expected = Buffer.from('1\t1\tbad.txt\0' + '1\t1\tutf8.txt\0', 'ascii');
  const controlName = Buffer.from('utf8.txt', 'ascii');
  const controlExpected = Buffer.from('1\t1\tutf8.txt\0', 'ascii');
  const pack = data => ({
    bytes: data.length, hex: data.toString('hex'),
    sha256: createHash('sha256').update(data).digest('hex'),
  });
  const recordsOf = data => {
    const records = [];
    let start = 0;
    for (;;) {
      const end = data.indexOf(0, start);
      if (end < 0) break;
      const record = data.subarray(start, end + 1);
      const first = record.indexOf(9);
      const second = first < 0 ? -1 : record.indexOf(9, first + 1);
      records.push({ start, end, first, second,
        pathHex: second < 0 ? null : record.subarray(second + 1, record.length - 1).toString('hex'),
        record: pack(record) });
      start = end + 1;
    }
    return { records, trailing: pack(data.subarray(start)) };
  };

  const f = await fixture(t);
  const userFile = async name => {
    const file = join(f.dir, name);
    const stat = await lstat(file);
    return {
      regular: stat.isFile(), mode: stat.mode, size: stat.size,
      dev: stat.dev, ino: stat.ino, nlink: stat.nlink, uid: stat.uid, gid: stat.gid,
      mtimeMs: stat.mtimeMs, ctimeMs: stat.ctimeMs,
      content: pack(await readFile(file)),
    };
  };
  const snapshot = async () => ({
    userFiles: Object.fromEntries(await Promise.all(inputs.map(async input =>
      [input.name, await userFile(input.name)]))),
    index: pack(await readFile(join(f.dir, '.git', 'index'))),
    ownedRecords: await f.records(),
  });
  const setups = [];
  const setup = async setupArgs => {
    const result = await f.run(setupArgs);
    setups.push({ args: setupArgs, result });
  };
  await setup(['init']);
  const stagedFiles = {};
  for (const input of inputs) {
    const file = join(f.dir, input.name);
    await writeFile(file, input.old, { mode: 0o644 });
    await chmod(file, 0o644);
    stagedFiles[input.name] = await userFile(input.name);
  }
  await setup(['add', '--all']);
  await setup(['commit', '-m', 'base']);
  for (const input of inputs) await writeFile(join(f.dir, input.name), input.next);
  // One baseline, after both intended worktree writes and before the only query.
  const initial = await snapshot();
  const result = await executeGit(args, { ...f.ctx });
  const stdout = Buffer.from(result.stdout, 'utf8');
  const parsed = recordsOf(stdout);
  const observation = {
    args, result: { exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr },
    stdout: pack(stdout), parsed, files: await snapshot(),
  };
  t.diagnostic(JSON.stringify({
    kind: 'numstat-byte-identity',
    inputs: inputs.map(input => ({ name: input.name, old: pack(input.old), next: pack(input.next) })),
    setups, stagedFiles, initial,
    expected: pack(expected), controlExpected: pack(controlExpected), observation,
  }));
  assert.equal(setups.length, 3);
  assert.equal(expected.length, 25);
  assert.equal(controlExpected.length, 13);
  assert.equal(result.exitCode, 0, 'numstat exit');
  assert.equal(result.stderr, '', 'numstat stderr');

  // Assert the real UTF-8 control and all invariants before the complete target.
  const control = parsed.records.filter(record => record.pathHex === controlName.toString('hex'));
  assert.equal(control.length, 1, 'one UTF-8 control record');
  assert.deepEqual(stdout.subarray(control[0].start, control[0].end + 1), controlExpected,
    'UTF-8 control: complete 1/1 record with NUL');
  for (const input of inputs) {
    const staged = stagedFiles[input.name];
    assert.equal(staged.regular, true, input.name + ': SETUP_ERROR: initial ordinary file');
    assert.equal(staged.mode & 0o7777, 0o644, input.name + ': SETUP_ERROR: initial 0644');
    assert.deepEqual(staged.content, pack(input.old), input.name + ': SETUP_ERROR: staged old bytes');
    const before = initial.userFiles[input.name];
    assert.equal(before.regular, true, input.name + ': ordinary query input');
    assert.equal(before.mode & 0o7777, 0o644, input.name + ': query mode');
    assert.equal(before.size, input.next.length, input.name + ': query size');
    assert.deepEqual(before.content, pack(input.next), input.name + ': query bytes');
  }
  assert.deepEqual(initial.ownedRecords, [], 'ownership initially empty');
  assert.deepEqual(observation.files.ownedRecords, [], 'ownership remains empty');
  assert.deepEqual(observation.files, initial, 'both files/index/ledger unchanged by numstat');
  assert.equal(parsed.trailing.bytes, 0, 'complete NUL-terminated output');
  assert.deepEqual(stdout, expected, 'whole numstat preserves both byte-distinct line changes');
});

// A default tree listing is shallow; explicit recursion and nested lookup remain available.
test('Git ls-tree preserves default depth and explicit nested lookup', async t => {
  const { createHash } = await import('node:crypto');
  const { mkdir, chmod, lstat } = await import('node:fs/promises');
  const { executeGit } = await import('./git-owned-fixture.mjs');
  const inputs = [
    { name: 'a.txt', content: Buffer.from('root\n', 'ascii') },
    { name: 'a/child.txt', content: Buffer.from('child\n', 'ascii') },
  ];
  // Independent Git object encoding of this fixed two-file tree, not a runtime tree helper.
  const objectId = (type, bytes) => createHash('sha1').update(`${type} ${bytes.length}\0`).update(bytes).digest('hex');
  const rootBlob = objectId('blob', inputs[0].content);
  const childBlob = objectId('blob', inputs[1].content);
  const childTreeBytes = Buffer.concat([Buffer.from('100644 child.txt\0', 'ascii'), Buffer.from(childBlob, 'hex')]);
  const childTree = objectId('tree', childTreeBytes);
  // Git orders a.txt before directory a because the directory compares as a/.
  const rootTreeBytes = Buffer.concat([
    Buffer.from('100644 a.txt\0', 'ascii'), Buffer.from(rootBlob, 'hex'),
    Buffer.from('40000 a\0', 'ascii'), Buffer.from(childTree, 'hex'),
  ]);
  const rootTree = objectId('tree', rootTreeBytes);
  const rootLine = `100644 blob ${rootBlob}       5\ta.txt\0`;
  const treeLine = `040000 tree ${childTree}       -\ta\0`;
  const childLine = `100644 blob ${childBlob}       6\ta/child.txt\0`;
  const queries = [
    { id: 'A', args: ['ls-tree', '-z', '-l', rootTree], expected: Buffer.from(rootLine + treeLine, 'ascii') },
    { id: 'B', args: ['ls-tree', '-r', '-z', '-l', rootTree], expected: Buffer.from(rootLine + childLine, 'ascii') },
    { id: 'C', args: ['ls-tree', '-z', '-l', rootTree, '--', 'a/child.txt'],
      environmentExtra: { GIT_LITERAL_PATHSPECS: '1' }, expected: Buffer.from(childLine, 'ascii') },
  ];
  const pack = bytes => ({
    bytes: bytes.length, hex: bytes.toString('hex'),
    sha256: createHash('sha256').update(bytes).digest('hex'),
  });
  const metadata = stat => ({
    mode: stat.mode, size: stat.size, dev: stat.dev, ino: stat.ino,
    nlink: stat.nlink, uid: stat.uid, gid: stat.gid,
    mtimeMs: stat.mtimeMs, ctimeMs: stat.ctimeMs,
  });
  const f = await fixture(t);
  const userFile = async name => {
    const file = join(f.dir, name), stat = await lstat(file);
    return { regular: stat.isFile(), ...metadata(stat), content: pack(await readFile(file)) };
  };
  const snapshot = async () => {
    const directory = await lstat(join(f.dir, 'a'));
    return {
      userFiles: Object.fromEntries(await Promise.all(inputs.map(async input =>
        [input.name, await userFile(input.name)]))),
      directory: { isDirectory: directory.isDirectory(), ...metadata(directory) },
      index: pack(await readFile(join(f.dir, '.git', 'index'))),
      ownedRecords: await f.records(),
    };
  };
  const setups = [];
  const setup = async args => {
    const result = await f.run(args);
    setups.push({ args, result });
  };
  await setup(['init']);
  await mkdir(join(f.dir, 'a'));
  const stagedFiles = {};
  for (const input of inputs) {
    const file = join(f.dir, input.name);
    await writeFile(file, input.content, { mode: 0o644 });
    await chmod(file, 0o644);
    stagedFiles[input.name] = await userFile(input.name);
  }
  await setup(['add', '--all']);
  await setup(['commit', '-m', 'base']);
  const initial = await snapshot();
  const observations = [];
  for (const query of queries) {
    const ctx = query.environmentExtra
      ? { ...f.ctx, env: { ...f.ctx.env, ...query.environmentExtra } } : { ...f.ctx };
    const result = await executeGit(query.args, ctx);
    const stdout = Buffer.from(result.stdout, 'utf8');
    observations.push({ id: query.id, args: query.args, environmentExtra: query.environmentExtra ?? {},
      result: { exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr },
      stdout: pack(stdout), expected: pack(query.expected), files: await snapshot() });
  }
  t.diagnostic(JSON.stringify({
    kind: 'ls-tree-depth', inputs: inputs.map(input => ({ name: input.name, content: pack(input.content) })),
    objects: { rootBlob, childBlob, childTree, rootTree,
      childTreeBytes: pack(childTreeBytes), rootTreeBytes: pack(rootTreeBytes) },
    setups, stagedFiles, initial, observations,
  }));

  // Both preservation controls precede every target assertion.
  for (const id of ['B', 'C']) {
    const observed = observations.find(item => item.id === id), query = queries.find(item => item.id === id);
    assert.equal(observed.result.exitCode, 0, id + ': control exit');
    assert.equal(observed.result.stderr, '', id + ': control stderr');
    assert.deepEqual(Buffer.from(observed.result.stdout, 'utf8'), query.expected, id + ': complete control output');
  }
  assert.equal(setups.length, 3);
  assert.equal(observations.length, 3);
  for (const input of inputs) {
    const staged = stagedFiles[input.name], current = initial.userFiles[input.name];
    assert.equal(staged.regular, true, input.name + ': SETUP_ERROR: ordinary staged file');
    assert.equal(staged.mode & 0o7777, 0o644, input.name + ': SETUP_ERROR: staged mode');
    assert.deepEqual(staged.content, pack(input.content), input.name + ': SETUP_ERROR: staged bytes');
    assert.equal(current.regular, true, input.name + ': ordinary query input');
    assert.equal(current.mode & 0o7777, 0o644, input.name + ': query mode');
    assert.deepEqual(current.content, pack(input.content), input.name + ': query bytes');
  }
  assert.equal(initial.directory.isDirectory, true, 'ordinary nested directory');
  assert.deepEqual(initial.ownedRecords, [], 'ownership initially empty');
  for (const observed of observations) {
    assert.deepEqual(observed.files.ownedRecords, [], observed.id + ': ownership remains empty');
    assert.deepEqual(observed.files, initial, observed.id + ': files/directory/index/ledger unchanged');
  }
  const target = observations[0];
  assert.equal(target.result.exitCode, 0, 'default listing exit');
  assert.equal(target.result.stderr, '', 'default listing stderr');
  assert.deepEqual(Buffer.from(target.result.stdout, 'utf8'), queries[0].expected,
    'default listing contains only direct entries in Git tree order');
});
