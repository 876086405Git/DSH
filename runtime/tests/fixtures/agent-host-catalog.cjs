// A local ACP catalog peer. Only the test releases a session/list reply.
const { readFileSync, renameSync, writeFileSync } = require('node:fs');
const { join } = require('node:path');
const { createInterface } = require('node:readline');

const root = process.argv[2];
// One file per phase: Windows refuses to rename over a file the test is reading.
const mark = value => {
  const record = join(root, `${process.pid}.${value.phase}.json`);
  writeFileSync(`${record}.tmp`, JSON.stringify({ pid: process.pid, ...value }));
  renameSync(`${record}.tmp`, record);
};
const reply = message => process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', ...message })}\n`);

createInterface({ input: process.stdin }).on('line', line => {
  const message = JSON.parse(line);
  if (message.method === 'initialize') {
    mark({ phase: 'initialize' });
    reply({ id: message.id, result: { protocolVersion: 1,
      agentCapabilities: { sessionCapabilities: { list: {} } } } });
  } else if (message.method === 'session/list') {
    mark({ phase: 'listing', cwd: message.params?.cwd });
    const timer = setInterval(() => {
      let release;
      try { release = JSON.parse(readFileSync(join(root, `${process.pid}.release.json`), 'utf8')); }
      catch (error) { if (error.code === 'ENOENT') return; throw error; }
      clearInterval(timer);
      reply(release.error
        ? { id: message.id, error: { code: -32000, message: release.error } }
        : { id: message.id, result: { sessions: [] } });
    }, 5);
  } else {
    reply({ id: message.id, error: { code: -32601, message: 'unsupported fixture method' } });
  }
});
