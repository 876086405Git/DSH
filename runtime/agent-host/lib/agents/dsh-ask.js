// ask_dsh for agents this host runs: DSH's bridge publishes its loopback
// endpoint in ask.json, read each time an agent process opens.
import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const MCP_SCRIPT = fileURLToPath(new URL('./dsh-ask-mcp.js', import.meta.url));

/** The `dsh` MCP server for a session opened in `cwd`, or none while DSH is not running. */
export async function dshMcpServers(cwd, key) {
  const file = join(process.env.DSH_HOME?.trim() || join(homedir(), '.dsh'), 'dsh-go', 'ask.json');
  let discovery;
  try { discovery = JSON.parse(await readFile(file, 'utf8')); } catch { return []; }
  const { url, token } = discovery ?? {};
  if (typeof url !== 'string' || !url || typeof token !== 'string' || !token) return [];
  return [{ name: 'dsh', command: process.execPath, args: [MCP_SCRIPT, file, key, cwd] }];
}
