// Real hub and child processes with fake npm and a local agy release server; no downloads or agents.
import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdtempSync, mkdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { promisify } from 'node:util';
import { test } from 'node:test';

const run = promisify(execFile);
const hubUrl = new URL('../agent-host/lib/agents/hub.js', import.meta.url).href;
const bridgeHubUrl = new URL('../bridge/dsh-go-bridge/lib/agents/hub.js', import.meta.url).href;
const diagnosticLogUrl = new URL('../agent-host/lib/diagnostic-log.js', import.meta.url).href;
const WINDOWS = process.platform === 'win32';
// The system tar the installer runs; GNU tar also needs gzip on the fixture PATH.
const systemTools = WINDOWS ? [join(process.env.SystemRoot ?? 'C:\\Windows', 'System32', 'tar.exe')]
  : ['tar', 'gzip'].map(name => process.env.PATH.split(delimiter).map(dir => join(dir, name)).find(existsSync));
const fakeManager = `
const fs = require('node:fs');
const path = require('node:path');
const args = process.argv.slice(2);
const root = process.env.FIXTURE_ROOT;
const name = process.env.MANAGER_NAME || 'npm';
fs.appendFileSync(path.join(root, 'calls'), JSON.stringify({name,args}) + '\\n');
if (args[0] === 'config') {
  console.log(args.at(-1) === 'registry' ? 'https://registry.npmjs.org/' : 'undefined');
  return;
}
if (args[0] === 'root') { console.log(path.join(root, 'global', 'node_modules')); return; }
const packages = args.filter(arg => ['@openai/codex@', '@earendil-works/pi-coding-agent@', 'pi-acp@'].some(prefix => arg.startsWith(prefix)));
const id = packages.some(p => p.startsWith('@openai/')) ? 'codex' : 'pi';
if (process.env.STUBBORN) {
  process.on('SIGTERM', () => {});
  fs.writeFileSync(path.join(root, id + '.pid'), String(process.pid));
  console.log('ready:' + id);
  setInterval(() => {}, 1000);
  return;
}
console.log('package:' + id);
if (process.env.EXTRA_OUTPUT) console.log(process.env.EXTRA_OUTPUT);
for (const spec of packages) {
  const split = spec.lastIndexOf('@');
  const pkg = spec.slice(0, split), version = spec.slice(split + 1);
  if (process.env.SKIP_PACKAGE === pkg) continue;
  const dir = path.join(root, 'global', 'node_modules', pkg);
  fs.mkdirSync(dir, {recursive:true});
  fs.writeFileSync(path.join(dir, 'package.json'), JSON.stringify({name:pkg,version}));
  const command = pkg === '@openai/codex' ? 'codex' : pkg === 'pi-acp' ? 'pi-acp' : 'pi';
  if (process.env.SKIP_COMMAND === command) continue;
  fs.writeFileSync(path.join(root, 'bin', command + (process.platform === 'win32' ? '.cmd' : '')), '', {mode:0o755});
}
`;

async function fixture(body, options = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-install-'));
  try {
    const bin = join(root, 'bin');
    const nodeBin = join(root, 'node', 'bin');
    const cli = join(root, 'node', 'lib', 'node_modules', 'npm', 'bin');
    mkdirSync(bin, { recursive: true });
    mkdirSync(nodeBin, { recursive: true });
    mkdirSync(cli, { recursive: true });
    writeFileSync(join(root, 'calls'), '');
    const node = join(nodeBin, WINDOWS ? 'node.exe' : 'node');
    symlinkSync(process.execPath, node);
    writeFileSync(join(cli, 'npm-cli.js'), fakeManager);
    if (options.agy) {
      for (const tool of systemTools) symlinkSync(tool, join(bin, tool.split(/[\\/]/).at(-1)));
      mkdirSync(join(root, 'tmp'));
    }
    const script = `
      process.execPath = ${JSON.stringify(node)};
      const fs = await import('node:fs');
      const {join} = await import('node:path');
      const {AgentHub} = await import(${JSON.stringify(options.bridge ? bridgeHubUrl : hubUrl)});
      const {createDiagnosticLog} = await import(${JSON.stringify(diagnosticLogUrl)});
      const root = ${JSON.stringify(root)}, bin = ${JSON.stringify(bin)}, agyDir = join(root,'install');
      ${options.agy ? `const {agyRelease} = await import(${JSON.stringify(new URL('agent-install.js', options.bridge ? bridgeHubUrl : hubUrl).href)});
        Object.assign(agyRelease,{manifests:${JSON.stringify(`${options.agy}/manifests`)},platform:'test',dir:agyDir});` : ''}
      const command = name => join(bin, name + (process.platform === 'win32' ? '.cmd' : ''));
      let releaseOld, enteredOld;
      const oldEntered = new Promise(resolve => { enteredOld = resolve; });
      let firstCodex = true;
      const backend = id => ({
        id, descriptor:{label:id},
        async detect() {
          if (id === 'codex' && process.env.OLD_DETECT && firstCodex) {
            firstCodex = false;
            return new Promise(resolve => { releaseOld = resolve; enteredOld(); });
          }
          const name = id.startsWith('acp:') ? id === 'acp:pi' ? 'pi-acp' : 'agy' : id;
          return {installed:fs.existsSync(name === 'agy' ? join(agyDir,'agy') : command(name)), ...(id === 'codex' ? {version:'0.177.4'} : {})};
        },
        async open() {throw new Error('installation must not open a session');},
      });
      const diagnostics = [];
      const dataRoot = join(root,'data');
      const diagnosticLog = createDiagnosticLog(dataRoot,{debug:line=>diagnostics.push(line),warn:line=>diagnostics.push(line)});
      const hub = new AgentHub({dataRoot,logger:diagnosticLog,load:async()=>({
        CLAUDE_SDK_VERSION:'0.3.346',claudeBackend:backend('claude'),codexBackend:backend('codex'),
        ACP_PRESETS:[{key:'pi',label:'Pi'},{key:'agy',label:'Antigravity'}],createAcpBackend:spec=>backend('acp:'+spec.key),
        useClaudeSdkModule(){},
      })});
      try {${body}} finally {await hub.dispose();await diagnosticLog.close();}
    `;
    const { stdout } = await run(process.execPath, ['--input-type=module', '-e', script], {
      timeout: 20_000,
      env: {
        ...Object.fromEntries(Object.entries(process.env).filter(([key]) => key.toUpperCase() !== 'PATH')),
        PATH: bin, FIXTURE_ROOT: root,
        SKIP_PACKAGE: options.skipPackage ?? '', SKIP_COMMAND: options.skipCommand ?? '',
        STUBBORN: options.stubborn ? '1' : '', OLD_DETECT: options.oldDetect ? '1' : '',
        EXTRA_OUTPUT: options.output ?? '',
        ...(options.agy ? Object.fromEntries(['TMPDIR', 'TMP', 'TEMP'].map(name => [name, join(root, 'tmp')])) : {}),
      },
    });
    const calls = readFileSync(join(root, 'calls'), 'utf8').trim().split('\n').filter(Boolean).map(line => JSON.parse(line));
    return { ...JSON.parse(stdout.trim()), calls };
  } finally { rmSync(root, { recursive: true, force: true }); }
}

test('missing Codex and Pi advertise their fixed installation versions', async () => {
  const { rows } = await fixture('console.log(JSON.stringify({rows:await hub.list()}));');
  assert.equal(rows.find(row => row.id === 'codex').install.version, '0.177.4');
  assert.equal(rows.find(row => row.id === 'acp:pi').install.version, '1.10.0');
});

test('per-backend installs coalesce requests and isolate progress while refreshing detection', async () => {
  const result = await fixture(`
    const before = await hub.list();
    const a=[],b=[],p=[];
    const results = await Promise.all([
      hub.install('codex',e=>a.push(e)),hub.install('codex',e=>b.push(e)),hub.install('acp:pi',e=>p.push(e)),
    ]);
    console.log(JSON.stringify({before,results,a,b,p,after:await hub.list()}));
  `);
  assert.ok(result.results.every(value => value.ok), JSON.stringify(result.results));
  const installs = result.calls.filter(call => call.args[0] === 'install');
  assert.equal(installs.length, 2);
  assert.ok(installs.every(call => call.args.includes('--global')));
  assert.ok(installs.some(call => call.args.includes('@openai/codex@0.177.4')));
  assert.ok(installs.some(call => call.args.includes('@earendil-works/pi-coding-agent@1.10.0') && call.args.includes('pi-acp@0.0.36')));
  assert.ok(installs.every(call => !call.args.includes('--omit=optional')));
  assert.ok(result.a.some(e => e.text === 'package:codex'));
  assert.ok(result.b.some(e => e.text === 'package:codex'));
  assert.ok(result.p.some(e => e.text === 'package:pi'));
  assert.ok(result.a.every(e => e.text !== 'package:pi'));
  assert.ok(result.p.every(e => e.text !== 'package:codex'));
  assert.ok([result.a, result.b, result.p].every(events => events.at(-1).stage === 'complete'));
  assert.ok(result.after.filter(row => ['codex', 'acp:pi'].includes(row.id)).every(row => row.installed && row.install === undefined));
});

for (const bridge of [false, true]) test(`${bridge ? 'bridge' : 'host'} coalesced installation output reaches the diagnostic logger once without credentials`, async () => {
  const output = 'install detail: Bearer synthetic-install-token; npm_synthetic_key; https://example.invalid/private?token=synthetic-url-token';
  const result = await fixture(`
    const first=[],second=[];
    const results=await Promise.all([
      hub.install('codex',event=>first.push(event)),hub.install('codex',event=>second.push(event)),
    ]);
    await diagnosticLog.close();
    const disk=fs.readFileSync(join(dataRoot,'logs','agent-host.log'),'utf8');
    console.log(JSON.stringify({results,first,second,diagnostics,disk}));
  `, { output, bridge });
  assert.ok(result.results.every(value => value.ok));
  const lines = result.diagnostics.filter(line => line.includes('install detail:'));
  assert.equal(lines.length, 1, 'one install job emits each output line once, regardless of observers');
  assert.equal(result.disk.match(/install detail:/g)?.length, 1);
  for (const line of [...lines, result.disk, ...result.first.map(event => event.text ?? ''), ...result.second.map(event => event.text ?? '')]) {
    for (const secret of ['synthetic-install-token', 'npm_synthetic_key', 'synthetic-url-token', '/private']) {
      assert.equal(line.includes(secret), false);
    }
  }
  assert.match(lines[0], /https:\/\/example\.invalid/);
});

test('disposing settles every backend install after its child exits', async () => {
  const { outcomes, alive } = await fixture(`
    let ready, count=0;
    const started=new Promise(resolve=>{ready=resolve;});
    const progress=e=>{if(e.text?.startsWith('ready:')&&++count===2)ready();};
    const jobs=[hub.install('codex',progress),hub.install('acp:pi',progress)];
    await started;
    await hub.dispose();
    const outcomes=await Promise.all(jobs);
    const alive=['codex','pi'].map(id=>{
      const pid=Number(fs.readFileSync(join(root,id+'.pid'),'utf8'));
      try {process.kill(pid,0);return true;} catch(error) {if(error.code==='ESRCH')return false;throw error;}
    });
    console.log(JSON.stringify({outcomes,alive}));
  `, { stubborn: true });
  assert.deepEqual(alive, [false, false]);
  assert.ok(outcomes.every(result => result.ok === false));
});

for (const bridge of [false, true]) {
  test(`${bridge ? 'bridge' : 'host'}: cancellation during final detection cannot report installation success`, async () => {
    const { result, stages } = await fixture(`
      const stages=[];
      const installing=hub.install('codex',event=>stages.push(event.stage));
      await oldEntered;
      const disposed=hub.dispose();
      releaseOld({installed:true});
      const result=await installing;
      await disposed;
      console.log(JSON.stringify({result,stages}));
    `, { oldDetect: true, bridge });
    assert.deepEqual({ok:result.ok,stage:stages.at(-1)}, {ok:false,stage:'failed'});
    assert.match(result.tail.join('\n'), /cancelled/);
  });
}

for (const bridge of [false, true]) {
  test(`${bridge ? 'bridge' : 'host'}: a successful install still fails when detection cannot find the command`, async () => {
    const { result, stages } = await fixture(`
      const stages=[];
      const result=await hub.install('codex',event=>stages.push(event.stage));
      console.log(JSON.stringify({result,stages}));
    `, { skipCommand: 'codex', bridge });
    assert.equal(result.ok, false);
    assert.equal(stages.at(-1), 'failed');
    assert.match(result.tail.join('\n'), /not found/i);
  });
}

const AGY_BODY = '#!/bin/sh\necho agy\n';
let agyArchive;
/** A .tar.gz holding `antigravity`, as the release archives do. */
function agyFixtureArchive() {
  if (agyArchive) return agyArchive;
  const dir = mkdtempSync(join(tmpdir(), 'agy-archive-'));
  try {
    writeFileSync(join(dir, 'antigravity'), AGY_BODY);
    execFileSync(systemTools[0], ['-czf', 'agy.tar.gz', 'antigravity'], { cwd: dir });
    return agyArchive = readFileSync(join(dir, 'agy.tar.gz'));
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

/** Serves the test platform's manifest; `archive` answers the download. */
async function agyServer(t, { sha512, archive = (response, bytes) => response.end(bytes) } = {}) {
  const bytes = agyFixtureArchive();
  const server = createServer((request, response) => {
    if (request.url === '/manifests/test.json') {
      response.end(JSON.stringify({ version: '9.9.9', url: `${base}/cli_test.tar.gz`, sha512: sha512 ?? createHash('sha512').update(bytes).digest('hex') }));
    } else if (request.url === '/cli_test.tar.gz') archive(response, bytes);
    else response.writeHead(404).end();
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  t.after(() => { server.closeAllConnections(); server.close(); });
  return base;
}

const installAgy = `
  const stages=[], lines=[];
  const result=await hub.install('acp:agy',event=>{stages.push(event.stage);if(event.text)lines.push(event.text);});
  const installed=fs.existsSync(agyDir)?fs.readdirSync(agyDir):[];
  const file=installed.includes('agy')?{body:fs.readFileSync(join(agyDir,'agy'),'utf8'),mode:fs.statSync(join(agyDir,'agy')).mode&0o777}:undefined;
  const row=(await hub.list()).find(row=>row.id==='acp:agy');
  console.log(JSON.stringify({result,stages,lines,installed,file,row,temp:fs.readdirSync(join(root,'tmp'))}));
`;

for (const bridge of [false, true]) {
  const name = bridge ? 'bridge' : 'host';

  test(`${name} agy installs the checked release binary and detection finds it`, async t => {
    const r = await fixture(installAgy, { bridge, agy: await agyServer(t) });
    assert.deepEqual(r.result, { ok: true });
    assert.equal(r.stages.at(-1), 'complete');
    assert.match(r.lines[0], /^Downloading agy 9\.9\.9 /);
    assert.deepEqual(r.installed, ['agy']);
    assert.equal(r.file.body, AGY_BODY);
    if (!WINDOWS) assert.equal(r.file.mode, 0o755);
    assert.deepEqual(r.temp, []);
    assert.equal(r.row.installed, true);
  });

  test(`${name} agy installs nothing when the download does not match the manifest checksum`, async t => {
    const r = await fixture(installAgy, { bridge, agy: await agyServer(t, { sha512: '0'.repeat(128) }) });
    assert.equal(r.result.ok, false);
    assert.equal(r.stages.at(-1), 'failed');
    assert.match(r.result.tail.join('\n'), /checksum/);
    assert.deepEqual([r.installed, r.temp], [[], []]);
  });

  test(`${name} agy download HTTP error fails with its status`, async t => {
    const r = await fixture(installAgy, { bridge, agy: await agyServer(t, { archive: response => response.writeHead(503).end() }) });
    assert.equal(r.result.ok, false);
    assert.equal(r.stages.at(-1), 'failed');
    assert.match(r.result.tail.at(-1), /^Download failed: HTTP 503 from 127\.0\.0\.1:\d+$/);
    assert.deepEqual([r.installed, r.temp], [[], []]);
  });

  test(`${name} agy cancelled mid-download installs nothing and removes the download`, async t => {
    const agy = await agyServer(t, { archive: (response, bytes) => {
      response.writeHead(200, { 'content-length': bytes.length }).write(bytes.subarray(0, 16));
    } });
    const r = await fixture(`
      let downloading; const started=new Promise(resolve=>{downloading=resolve;});
      const stages=[];
      const installing=hub.install('acp:agy',event=>{stages.push(event.stage);if(event.text?.startsWith('Downloading'))downloading();});
      await started;
      await hub.dispose();
      const result=await installing;
      console.log(JSON.stringify({result,stages,installed:fs.existsSync(agyDir),temp:fs.readdirSync(join(root,'tmp'))}));
    `, { bridge, agy });
    assert.equal(r.result.ok, false);
    assert.equal(r.stages.at(-1), 'failed');
    assert.match(r.result.tail.join('\n'), /cancelled/);
    assert.deepEqual([r.installed, r.temp], [false, []]);
  });
}
