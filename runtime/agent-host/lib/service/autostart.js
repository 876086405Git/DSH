// Starting at login, with the user's own rights only. The system's entry is the
// setting itself: nothing here remembers it a second time.
import { execFile } from 'node:child_process';
import { mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { homedir, userInfo } from 'node:os';
import { dirname, join } from 'node:path';

const NAME = 'dsh-go-agents';

const run = (file, args, input) => new Promise((resolve, reject) => {
  const child = execFile(file, args, { timeout: 15_000, windowsHide: true }, (failure, stdout, stderr) => {
    if (failure) reject(Object.assign(new Error(stderr.trim() || failure.message), { code: failure.code }));
    else resolve(stdout);
  });
  if (input !== undefined) child.stdin.end(input);
});
const works = (file, args) => run(file, args).then(() => true, () => false);
const has = async (file, text) => (await readFile(file, 'utf8').catch(() => '')) === text;
async function put(file, text) {
  if (await has(file, text)) return;
  await mkdir(dirname(file), { recursive: true });
  await writeFile(file, text, { mode: 0o600 });
}
const xml = text => text.replace(/[&<>]/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[char]);
// systemd reads %, $ and backslash itself; crontab reads %.
const unitArg = text => `"${text.replace(/["\\]/g, '\\$&').replaceAll('%', '%%').replaceAll('$', '$$$$')}"`;
const cronArg = text => `'${text.replaceAll("'", "'\\''").replaceAll('%', '\\%')}'`;

const systemd = node => {
  const file = join(process.env.XDG_CONFIG_HOME || join(homedir(), '.config'), 'systemd', 'user', `${NAME}.service`);
  const text = script => `[Unit]
Description=DSH Go agents

[Service]
ExecStart=${unitArg(node)} ${unitArg(script)}
KillMode=mixed

[Install]
WantedBy=default.target
`;
  return {
    on: () => works('systemctl', ['--user', 'is-enabled', '--quiet', NAME]),
    current: script => has(file, text(script)),
    async enable(script) {
      await put(file, text(script));
      await run('systemctl', ['--user', 'daemon-reload']);
      await run('systemctl', ['--user', 'enable', NAME]);
      // Allowed to everyone on most systems; where it is not, the service waits for a login.
      await run('loginctl', ['enable-linger']).catch(() => {});
    },
    async disable() {
      await run('systemctl', ['--user', 'disable', NAME]);
      await rm(file, { force: true });
      await run('systemctl', ['--user', 'daemon-reload']);
    },
    async needsLogin() {
      const linger = await run('loginctl', ['show-user', userInfo().username, '--property=Linger']).catch(() => '');
      return linger.trim() !== 'Linger=yes';
    },
  };
};

const cron = node => {
  const mark = `# ${NAME}`;
  const command = script => `@reboot ${cronArg(node)} ${cronArg(script)} >/dev/null 2>&1 ${mark}`;
  const others = async () => (await run('crontab', ['-l']).catch(() => '')).split('\n').filter(line => line && !line.endsWith(mark));
  const save = lines => run('crontab', ['-'], lines.map(line => `${line}\n`).join(''));
  return {
    on: async () => (await run('crontab', ['-l']).catch(() => '')).split('\n').some(line => line.endsWith(mark)),
    current: async script => (await run('crontab', ['-l']).catch(() => '')).split('\n').includes(command(script)),
    enable: async script => { await save([...await others(), command(script)]); },
    disable: async () => { await save(await others()); },
  };
};

const launchd = node => {
  const file = join(homedir(), 'Library', 'LaunchAgents', `io.github.ccch1mneyyy.${NAME}.plist`);
  const text = script => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>io.github.ccch1mneyyy.${NAME}</string>
  <key>ProgramArguments</key><array><string>${xml(node)}</string><string>${xml(script)}</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
`;
  return {
    on: () => readFile(file).then(() => true, () => false),
    current: script => has(file, text(script)),
    // Read at the next login; loading it now would only start a second one.
    enable: script => put(file, text(script)),
    disable: () => rm(file, { force: true }),
  };
};

const registry = node => {
  const key = 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run';
  const command = script => `conhost.exe --headless "${node}" "${script}"`;
  return {
    on: () => works('reg', ['query', key, '/v', NAME]),
    async current(script) {
      const result = await run('reg', ['query', key, '/v', NAME]).catch(() => '');
      return /\bREG_SZ\s+(.+)/.exec(result)?.[1].trim() === command(script);
    },
    // conhost keeps the console window of a login item away.
    enable: script => run('reg', ['add', key, '/v', NAME, '/t', 'REG_SZ', '/f', '/d', command(script)]),
    disable: () => run('reg', ['delete', key, '/v', NAME, '/f']),
  };
};

/** How this computer starts something at login, or undefined where nothing here can. */
async function mechanism(node) {
  if (process.platform === 'win32') return registry(node);
  if (process.platform === 'darwin') return launchd(node);
  if (await works('systemctl', ['--user', 'show-environment'])) return systemd(node);
  if (await run('crontab', ['-l']).then(() => true, failure => failure.code === 1)) return cron(node);
}

/** `{supported, on, needsLogin?}`; `needsLogin`: it waits for the user to sign in, and ends when they sign out. */
export async function readAutostart() {
  const entry = await mechanism(process.execPath);
  if (!entry) return { supported: false, on: false };
  const on = await entry.on();
  return { supported: true, on, ...(on && await entry.needsLogin?.() ? { needsLogin: true } : {}) };
}

/** A Node upgrade may have moved the executable the login item names. */
export async function refreshAutostart(script) {
  const entry = await mechanism(process.execPath);
  if (await entry?.on() && !await entry.current(script)) await entry.enable(script);
}

export async function setAutostart(on, script) {
  const entry = await mechanism(process.execPath);
  if (!entry) throw Object.assign(new Error('this computer has neither systemd nor cron for this user'), { code: 'unsupported' });
  if (on) await entry.enable(script);
  else if (await entry.on()) await entry.disable();
  return readAutostart();
}
