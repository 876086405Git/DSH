// Real child process for the public SubprocessTerminalHandle contract.
let signals = 0;
let phase = 'idle';
let pending = '';
const prompt = () => process.stdout.write('\x1b]133;D;0\x07dsh> ');
process.on('SIGINT', () => {
  signals++;
  process.stdout.write('interrupt ' + signals + '\n');
  process.send({ type: 'signal', count: signals });
});
process.stdin.setEncoding('utf8');
process.stdin.on('data', data => {
  pending += data;
  for (;;) {
    const end = pending.indexOf('\r');
    if (end < 0) break;
    const text = pending.slice(0, end);
    pending = pending.slice(end + 1);
    phase = 'running';
    process.stdout.write('running ' + text + '\n');
    process.send({ type: 'command', text });
  }
});
process.on('message', message => {
  if (message.type === 'open') { prompt(); return; }
  if (message.type === 'release') { phase = 'idle'; prompt(); }
  process.send({ type: 'reply', request: message.request, signals, phase, pid: process.pid });
});
process.send({ type: 'ready', pid: process.pid });
