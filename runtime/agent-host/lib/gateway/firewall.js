// What the Windows firewall says about this host's program (docs/design/desktop.md, "Windows 防火墙"):
// read only, no elevation. `allowed`: an enabled inbound allow rule for the program on private networks;
// `blocked`: an enabled inbound block rule (it wins); `missing`: neither; null: not Windows or not known.
import { execFile } from 'node:child_process';

const STATES = new Set(['allowed', 'blocked', 'missing']);

export const FIREWALL_QUERY_SCRIPT = `
$ErrorActionPreference = 'Stop'
$program = [WildcardPattern]::Escape($env:DSH_GO_PROGRAM)
try { $filters = Get-NetFirewallApplicationFilter -Program $program -ErrorAction Stop }
catch {
  if ($_.FullyQualifiedErrorId -eq 'CmdletizationQuery_NotFound_AppPath,Get-NetFirewallApplicationFilter') { 'missing'; exit 0 }
  throw
}
$rules = $filters | Get-NetFirewallRule -ErrorAction Stop |
  Where-Object { $_.Enabled -eq 'True' -and $_.Direction -eq 'Inbound' -and "$($_.Profile)" -match 'Any|Private' }
if ($rules | Where-Object { $_.Action -eq 'Block' }) { 'blocked' }
elseif ($rules | Where-Object { $_.Action -eq 'Allow' }) { 'allowed' }
else { 'missing' }`;

/** Windows firewall filters compare backslashes literally; forward slashes match nothing. */
export function normalizeFirewallProgram(program) {
  if (typeof program !== 'string') return null;
  const trimmed = program.trim();
  return trimmed ? trimmed.replaceAll('/', '\\') : null;
}

export function parseFirewallState(stdout, failure = null) {
  if (failure) return null;
  const answer = String(stdout ?? '').trim();
  return STATES.has(answer) ? answer : null;
}

export function firewallState(program = process.execPath, { platform = process.platform, timeoutMs = 10_000, run = execFile } = {}) {
  if (platform !== 'win32') return Promise.resolve(null);
  const normalized = normalizeFirewallProgram(program);
  if (!normalized) return Promise.resolve(null);
  return new Promise(resolve => {
    run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', FIREWALL_QUERY_SCRIPT], {
      env: { ...process.env, DSH_GO_PROGRAM: normalized }, timeout: timeoutMs, windowsHide: true,
    }, (failure, stdout) => {
      resolve(parseFirewallState(stdout, failure));
    });
  });
}
