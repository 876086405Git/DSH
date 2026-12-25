import path from 'node:path'
import { randomUUID } from 'node:crypto'
import { readFile, stat, writeFile } from 'node:fs/promises'
import { fileURLToPath, pathToFileURL } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const hostPath = path.join(here, '..', 'lib', 'host.js')
const mod = await import(pathToFileURL(hostPath).href)

const results = []
function check(name, condition, detail = '') {
  results.push(Boolean(condition))
  console.log(`${condition ? 'PASS' : 'FAIL'} ${name}${detail ? ` — ${detail}` : ''}`)
}

check('host module imports', typeof mod.apply === 'function')
check('host inject list', Array.isArray(mod.inject) && mod.inject.includes('tools') && mod.inject.includes('jobs'))
check('Config export exists', mod.Config !== undefined)

function setup(config = {}) {
  const tools = [], guards = [], sections = [], commands = []
  const ctx = {
    effect: fn => fn(),
    tools: {
      register(tool) { tools.push(tool) },
      guard(fn) { guards.push(fn) },
    },
    commands: { register(command) { commands.push(command) } },
    systemPrompt: {
      getSectionOrder: name => name === 'TOOL_PWSH' ? 1010 : 0,
      section(section) { sections.push(section) },
    },
    jobs: {},
    workingDirectory: {},
  }
  mod.apply(ctx, config)
  return { ctx, tools, guards, sections, commands }
}

const defaults = setup()
check('schema defaults to optional ETA and enabled downloads',
  mod.Config.dict.requireEstimate.meta.default === false
  && mod.Config.dict.suggestEstimate.meta.default === true
  && mod.Config.dict.enableDownload.meta.default === true)
check('no shell guard by default', defaults.guards.length === 0)
check('default prompt is short and optional', defaults.sections.length === 1
  && defaults.sections[0].text.includes('optionally') && defaults.sections[0].text.length <= 150)
const probe = { name: 'pwsh', arguments: { description: 'Measure plugin prompt and tool schema size', timeoutMs: 30000 } }
for (const { name, arguments: args } of [probe, { name: 'bash', arguments: { run_in_background: true } }]) {
  check(`default never blocks ${name} without ETA`, !defaults.guards.some(fn => fn({ name, arguments: args })?.reason))
}
const { tools, sections, guards } = setup({ requireEstimate: true })
check('registers download_file', tools.length === 1 && tools[0].name === 'download_file')
const tool = defaults.tools[0]
check('tool has plain JSON-schema parameters', tool?.parameters?.type === 'object' && Array.isArray(tool.parameters.required))
check('tool requires url and path', JSON.stringify(tool.parameters.required) === JSON.stringify(['url', 'path']))
check('tool has a renderable output', typeof tool.output?.render === 'function' && tool.output.schema?.type === 'object')
check('download schema keeps the connection limit and overwrite warning',
  /1-256/.test(tool.parameters.properties.connections.description)
  && /explicit request/.test(tool.parameters.properties.overwrite.description))
check('compact tool definition', JSON.stringify({ name: tool.name, description: tool.description, parameters: tool.parameters }).length < 1100)
check('default download command registered', defaults.commands[0]?.name === 'tp-download')
check('tool output gives the job ID and destination', tool.output.render({}, { jobId: 'DL1', path: 'model.bin' })[0].text.includes('job_output(DL1)')
  && tool.output.render({}, { jobId: 'DL1', path: 'model.bin' })[0].text.includes('model.bin'))
check('registers one prompt section', sections.length === 1 && /ETA ~90s/.test(sections[0].text))
check('prompt section retires cleanly', typeof sections[0].retirement === 'string' && sections[0].retirement.length > 0)
check('registers one estimate guard', guards.length === 1 && typeof guards[0] === 'function')
const guard = guards[0]
const longWithoutEstimate = guard({
  name: 'pwsh',
  arguments: { description: '拉取 clashmi 源码查找系统代理清理实现', command: 'git clone ...', timeoutMs: 180000 },
})
check('guard rejects an estimate-less long command', typeof longWithoutEstimate?.reason === 'string' && longWithoutEstimate.reason.includes('预计约'), longWithoutEstimate?.reason)
check('guard accepts a Chinese estimate', guard({
  name: 'pwsh',
  arguments: { description: '拉取源码（预计约 1 分钟）', command: 'git clone ...', timeoutMs: 180000 },
}) === undefined)
check('guard accepts an English estimate', guard({
  name: 'pwsh',
  arguments: { description: 'Build project (ETA ~90s)', command: 'build', run_in_background: true },
}) === undefined)
check('guard accepts a pure wait description', guard({
  name: 'pwsh',
  arguments: { description: 'wait 30000ms', command: 'Start-Sleep -Milliseconds 30000', timeoutMs: 60000 },
}) === undefined)
check('guard ignores a short command without an estimate', guard({
  name: 'pwsh',
  arguments: { description: 'List files', command: 'Get-ChildItem', timeoutMs: 5000 },
}) === undefined)
check('guard rejects a background command without an estimate', typeof guard({
  name: 'pwsh',
  arguments: { description: 'Index files', command: 'node index.mjs', run_in_background: true },
})?.reason === 'string')
check('guard covers bash too', typeof guard({
  name: 'bash',
  arguments: { description: 'Run tests', command: 'npm test', timeoutMs: 300000 },
})?.reason === 'string')
check('guard ignores other tools', guard({
  name: 'read_file',
  arguments: { description: 'Read a file', timeoutMs: 180000 },
}) === undefined)
const presentMissing = tool.presentCall({})
check('presentCall tolerates missing arguments', presentMissing?.title === 'Download file' && Array.isArray(presentMissing.content) && presentMissing.content.length === 0)
const presentNormal = tool.presentCall({ path: 'dir/file.bin', url: 'https://example.com/file.bin' })
check('presentCall shows filename and URL', presentNormal?.title === 'Download file.bin' && presentNormal.content?.[0]?.text === 'https://example.com/file.bin')
const signed = tool.presentCall({ url: 'https://user:password@example.com/file.bin?token=secret#private' })
check('presentCall hides credentials, query and fragment', signed.content[0].text === 'https://example.com/file.bin')

let rejected
try {
  await tool.execute({ url: 'ftp://example.com/x', path: 'x.bin' }, { signal: new AbortController().signal })
} catch (error) {
  rejected = error
}
check('rejects non-HTTP(S) URLs', rejected instanceof Error && /invalid arguments: invalid url/.test(rejected.message), rejected?.message)

const off = setup({ requireEstimate: false })
check('explicit false leaves only the optional hint', !off.guards.length && off.sections[0].text === defaults.sections[0].text)
const quiet = setup({ suggestEstimate: false })
check('no hint keeps download controls', !quiet.guards.length && !quiet.sections.length
  && quiet.tools.length === 1 && quiet.commands.length === 1)
const noDownload = setup({ enableDownload: false })
check('no download tool or command when disabled', !noDownload.tools.length && !noDownload.commands.length
  && noDownload.sections.length === 1 && !noDownload.guards.length)
const panel = setup({ suggestEstimate: false, enableDownload: false })
check('panel only registers no model tools, controls, prompts or guards',
  !panel.sections.length && !panel.guards.length && !panel.commands.length && !panel.tools.length)
const strict = setup({ requireEstimate: true, suggestEstimate: false, enableDownload: false })
check('strict mode always explains its rule', strict.sections[0].text.includes('timeoutMs') && strict.guards[0](probe)?.reason)
check('strict refusal omits potentially sensitive descriptions', !guard(probe).reason.includes(probe.arguments.description))
check('strict timeout threshold is exclusive', !guard({ name: 'bash', arguments: { timeoutMs: 10000 } }))

for (const description of ['ETA 0s', 'wait 0s', 'Start-Sleep 0']) {
  check(`guard rejects zero duration: ${description}`, guard({ name: 'bash', arguments: { description, run_in_background: true } })?.reason)
}
check('guard accepts bare sleep seconds', !guard({ name: 'bash', arguments: { description: 'sleep 30', timeoutMs: 60000 } }))
const fractional = setup({ requireEstimate: true, appearAfterMs: 2500 })
check('guard and prompt agree on fractional threshold', fractional.sections[0].text.includes('2.5 seconds')
  && fractional.sections[0].text.includes('2500') && !fractional.sections[0].text.includes('short timeoutMs')
  && fractional.guards[0]({ name: 'bash', arguments: { timeoutMs: 2501 } }).reason.includes('2.5'))
let liveMs = 2500
const live = setup({ requireEstimate: true, appearAfterMs: { get: () => liveMs } })
const timed = { name: 'pwsh', arguments: { timeoutMs: 5000, description: 'Run tests' } }
check('DSH volatile threshold applies to prompt and guard', live.sections[0].text.includes('2.5 seconds') && live.guards[0](timed)?.reason)
liveMs = 6000
check('live threshold update reaches prompt and guard', live.sections[0].text.includes('6 seconds') && !live.guards[0](timed))

const dir = path.join(here, 'test-run', 'host-' + randomUUID())
const args = { url: 'http://127.0.0.1/model?token=secret', path: 'weights.bin' }
const exec = { signal: new AbortController().signal, agent: { id: 'session-1' }, callId: 'call-1', rootCallId: 'root-1' }
const { ctx, tools: [download], commands: [command] } = setup({ connections: 1, useSystemProxy: false })
const jobs = []
const log = []
let report
ctx.jobs.start = spec => {
  const hooks = spec.run({ id: String(jobs.length + 1), append: line => log.push(line), updateProgress(line) { report?.(line) } })
  jobs.push({ spec, ...hooks })
  return jobs.length
}
const controller = new AbortController()
ctx.workingDirectory.ensure = async () => { controller.abort(); return dir }
const early = await download.execute(args, { ...exec, signal: controller.signal }).catch(error => error)
check('abort during preparation starts no job', early.name === 'AbortError' && jobs.length === 0)

ctx.workingDirectory.ensure = async () => dir
const originalFetch = globalThis.fetch
try {
  let respond
  const ready = new Promise(resolve => {
    globalThis.fetch = async () => new Promise(done => { respond = done; resolve() })
  })
  const first = await download.execute(args, exec)
  await ready
  const second = await download.execute({ ...args, overwrite: true }, exec)
  const conflict = await jobs[Number(second.jobId) - 1].done
  check('active paths are protected even with overwrite', conflict.status === 'failed' && conflict.detail.includes('conflict'))
  await writeFile(first.path, 'created during fetch', { flag: 'wx' })
  respond(new Response('downloaded'))
  check('no overwrite if destination appears after preflight', (await jobs[0].done).status === 'failed'
    && await readFile(first.path, 'utf8') === 'created during fetch' && await readFile(first.path + '.part', 'utf8') === 'downloaded')
  check('job log omits query credentials', !log.join('').includes('secret'))
  globalThis.fetch = async () => new Response('replacement')
  await download.execute({ ...args, overwrite: true }, exec)
  check('overwrite works after failure releases reservation', (await jobs[2].done).status === 'completed'
    && await readFile(first.path, 'utf8') === 'replacement')
  const other = await download.execute({ ...args, path: 'other.bin' }, exec)
  check('ordinary job publishes atomically and removes part', (await jobs[3].done).status === 'completed'
    && await readFile(other.path, 'utf8') === 'replacement' && !(await stat(other.path + '.part').catch(() => null)))
  await download.execute({ ...args, path: 'cancel.bin' }, exec)
  jobs[4].cancel('stop')
  check('job cancellation settles as killed', (await jobs[4].done).status === 'killed')
  const invalid = await download.execute({ ...args, sha256: 'bad' }, exec).catch(error => error)
  check('invalid digest rejected before starting a job', invalid.code === 'INVALID_ARGS' && jobs.length === 5)
  let finish
  globalThis.fetch = async () => new Response(new ReadableStream({ start(stream) { finish = () => stream.close() } }))
  const progress = new Promise(resolve => { report = line => { if (line.includes('1 conn')) resolve() } })
  const started = await download.execute({ ...args, path: 'command.bin' }, exec)
  await progress
  const invoke = (action, agent = exec.agent) => command.handler({ agent, rawInput: action + ' ' + started.jobId })
  check('other sessions cannot pause downloads', invoke('pause', { id: 'other' }).kind === 'error')
  check('owner can pause and resume', invoke('pause').kind === 'success' && invoke('resume').kind === 'success')
  finish()
  await jobs[5].done
  check('completed job control removed', invoke('pause').kind === 'error')
} finally {
  globalThis.fetch = originalFetch
}

const failed = results.filter(value => !value)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exitCode = failed.length === 0 ? 0 : 1
