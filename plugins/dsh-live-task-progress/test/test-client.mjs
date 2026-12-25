import vm from 'node:vm'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

const here = path.dirname(fileURLToPath(import.meta.url))
const clientPath = path.join(here, '..', 'lib', 'client.js')
const source = readFileSync(clientPath, 'utf8')

let registration
vm.runInNewContext(source, {
  window: {
    matchMedia: () => ({ matches: false, addEventListener() {}, removeEventListener() {} }),
    __ModuleLoader__: {
      load(value) {
        registration = value
      },
    },
  },
})

const results = []
function check(name, condition, detail = '') {
  results.push({ name, ok: Boolean(condition) })
  console.log(`${condition ? 'PASS' : 'FAIL'} ${name}${detail ? ` — ${detail}` : ''}`)
}

check('module registers under the package id', registration?.id === 'dsh-live-task-progress')
let capturedView
const ReactStub = {
  createElement: (type, props, ...children) => {
    if (props?.view) capturedView = props.view
    if (typeof type === 'function') {
      const element = { type, props }
      type(props)
      return element
    }
    return { type, props, children }
  },
  useEffect: () => {},
  useLayoutEffect: () => {},
  useMemo: fn => fn(),
  useState: init => [typeof init === 'function' ? init() : init, () => {}],
  useRef: value => ({ current: value }),
  useCallback: fn => fn,
}
const mod = registration.factory((name) => {
  if (name === 'react') return ReactStub
  throw new Error(`unexpected module request: ${name}`)
})
const internals = mod.__test
check('module exposes inject list', Array.isArray(mod.inject) && ['slots', 'jobs', 'sessions', 'locale'].every(name => mod.inject.includes(name)))
check('zh and en dictionaries have identical keys', JSON.stringify(Object.keys(internals.zh)) === JSON.stringify(Object.keys(internals.en)))

const { reconcileRows } = internals
const itemA = { key: 'job-a' }
const itemB = { key: 'job-b' }
const panel = { key: 'tp-output-b' }
const initial = reconcileRows([], [itemA, itemB, panel], false)
check('motion: a new row is live', initial.length === 3 && initial.every(row => !row.leaving))
const partial = reconcileRows(initial, [itemB, panel], false)
check('motion: a departing row holds its position and last content',
  partial[0].leaving && partial[0].item === itemA && partial[1].item === itemB && !partial[1].leaving)
const latestB = { key: 'job-b', detail: 'updated' }
const refreshed = reconcileRows(partial, [latestB, panel], false)
check('motion: progress updates preserve the exit timer and refresh the live row',
  refreshed[0] === partial[0] && refreshed[1].item === latestB)
const closing = reconcileRows(refreshed, [], false)
check('motion: last task and open output leave together', closing.length === 3 && closing.every(row => row.leaving)
  && closing[1].item === latestB && closing[2].item === panel)
const back = reconcileRows(closing, [itemB], false)
check('motion: reappearing job cancels exit without duplicate or stale removal',
  back.filter(row => row.key === itemB.key).length === 1
  && back.some(row => !row.leaving && row.item === itemB) && !back.includes(closing[1]))
check('motion: reduced motion immediately discards exits', reconcileRows(closing, [], true).length === 0)
check('motion: empty dock retains nothing', reconcileRows([], [], false).length === 0)

const estimateCases = [
  ['Install deps (预计约 2 分钟)', 120],
  ['Build (ETA ~90s)', 90],
  ['Build (ETA 1h 30m 5s)', 5405],
  ['预计 1 小时 30 分钟', 5400],
  ['ETA 0.1s', 0.1],
  ['ETA 0s', undefined],
  ['等待（预计 1-3 分钟）', 180],
  ['等待（预计 1 分 30 秒）', 90],
  ['预计约 1.5 分钟', 90],
  ['Fast (预计 5 秒)', 5],
  ['Build something (2 minutes)', undefined],
]
for (const [text, expected] of estimateCases) {
  const actual = internals.parseEstimateSeconds(text)
  check(`estimate parses ${JSON.stringify(text)}`, actual === expected, String(actual))
}
const waitCases = [
  ['wait 5000ms', 5],
  ['wait 15 s', 15],
  ['wait 3 minutes', 180],
  ['等待 30 秒', 30],
  ['等待 750 毫秒', 0.75],
  ['等待 2 分钟', 120],
  ['Start-Sleep -Milliseconds 2500', 2.5],
  ['Start-Sleep -Seconds 5', 5],
  ['Start-Sleep 5', 5],
  ['sleep 45', 45],
  ['build 5s', undefined],
  ['wait 5s then run tests', undefined],
]
for (const [text, expected] of waitCases) {
  const actual = internals.parseWaitSeconds(text)
  check(`wait parses ${JSON.stringify(text)}`, actual === expected, String(actual))
}

const p1 = internals.parseDownloadProgress('42% · 12.8/20.7 MB · 8.4 MB/s · ETA 0:06 · 8 conn')
check('download line percent', p1.percent === 42)
check('download line has no estimate when measured', p1.estimateTotal === undefined)
const p2 = internals.parseDownloadProgress('Connecting… · est. total 2:00')
check('download line estimate', p2.estimateTotal === 120 && p2.percent === undefined && p2.connecting === true)
const p3 = internals.parseDownloadProgress('42% · 12.8/20.7 MB · 0 B/s · 8 conn · no data 12s')
check('download line stall', p3.stalled === 12 && p3.percent === 42)
check('formatClock', internals.formatClock(3661) === '1:01:01' && internals.formatClock(75) === '1:15')

const t = (key, params = {}) => (internals.zh[key] ?? key).replace(/\{(\w+)\}/g, (_, name) => String(params[name] ?? ''))
check('duration label', internals.formatDurationLabel(120, t) === '2 分钟' && internals.formatDurationLabel(90, t) === '1 分 30 秒')

function argsOf(record) {
  return {
    text(key) {
      return typeof record[key] === 'string' ? record[key] : undefined
    },
    value(key) {
      return typeof record[key] === 'string' ? undefined : record[key]
    },
  }
}

const now = Date.now()
const shellJob = { id: 'pwsh-1', kind: 'pwsh', label: 'npm install', status: 'running', startedAt: now - 20000 }
const waitCall = { name: 'job_output', phase: 'start', args: argsOf({ job_id: 'pwsh-1', wait: true }) }
const lookup1 = internals.buildLookup(
  [shellJob],
  [{ name: 'pwsh', phase: 'start', args: argsOf({ command: 'npm install', description: 'Install deps (预计约 2 分钟)' }) }, waitCall],
  [],
)
const entry1 = lookup1.get('pwsh-1')
check('lookup: running shell description+estimate', entry1.description === 'Install deps (预计约 2 分钟)' && entry1.estimate === 120)
check('lookup: job_output wait marker', entry1.waiting === true)

const backgroundJob = { id: 'pwsh-2', kind: 'pwsh', label: 'npm test', status: 'running', startedAt: now - 20000 }
const lookup2 = internals.buildLookup(
  [backgroundJob],
  [],
  [{
    kind: 'tool-result',
    name: 'pwsh',
    content: [{ type: 'text', text: 'started background job pwsh-2' }],
    args: argsOf({ command: 'npm test', description: 'Run tests (预计 45 秒)' }),
  }],
)
check('lookup: background result estimate', lookup2.get('pwsh-2').description === 'Run tests (预计 45 秒)' && lookup2.get('pwsh-2').estimate === 45)

const running = { name: 'pwsh', phase: 'start', args: argsOf({ command: 'npm test', description: 'New ETA 15s' }) }
const promoted = {
  kind: 'tool-result', name: 'pwsh',
  content: [{ type: 'text', text: 'log\n[still running after 5000ms; moved to background job pwsh-2]' }],
  args: argsOf({ command: 'npm test', description: 'Original ETA 180s' }),
}
const otherJob = { ...backgroundJob, id: 'pwsh-3' }
const concurrent = internals.buildLookup([backgroundJob, otherJob], [running], [promoted])
check('lookup: background id wins over a repeated foreground command', concurrent.get('pwsh-2').estimate === 180
  && concurrent.get('pwsh-3').estimate === 15)
check('lookup: command from another shell is ignored', internals.buildLookup([backgroundJob],
  [{ ...running, name: 'bash' }], []).get('pwsh-2').estimate === undefined)
check('lookup: ambiguous commands get no invented estimate', internals.buildLookup([backgroundJob, otherJob],
  [running], []).get('pwsh-3').estimate === undefined)
check('lookup: partial id does not match', internals.buildLookup([{ ...backgroundJob, id: 'pwsh-' }],
  [], [promoted]).get('pwsh-').description === undefined)

const downloadJob = { id: 'download-1', kind: 'download', label: 'model.bin', status: 'running', startedAt: now - 20000, progress: '42% · 12.8/20.7 MB · 8.4 MB/s · ETA 0:06 · 8 conn' }
const downloadView = internals.buildView(downloadJob, undefined, now, t)
const pausedView = internals.buildView({ ...downloadJob, progress: 'Paused · 42% · 42 MB/100 MB · 0 B/s · 2 conn · no data 30s' }, undefined, now, t)
check('paused downloads show measured bytes without a stale stall warning', pausedView.tone === 'normal'
  && pausedView.fill === 0.42 && pausedView.detail === '已暂停 · 42% · 42 MB/100 MB')
check('view: measured download', downloadView.variant === 'measured' && Math.abs(downloadView.fill - 0.42) < 0.0001 && downloadView.title === '下载 model.bin')
const shellView = internals.buildView({ ...shellJob, startedAt: now - 48000 }, entry1, now, t)
check('view: estimated shell', shellView.variant === 'estimated' && shellView.estimated === true && shellView.detail === '预计约 2 分钟 · 已用 0:48 · 剩余 1:12', shellView.detail)
check('view: waiting shell exposes skip wait', shellView.canSkip === true)
const noEta = internals.buildView(shellJob, { description: 'Install packages', waiting: true }, now, t)
check('view: no ETA still tracks elapsed time and allows skipping a wait',
  noEta.variant === 'indeterminate' && !noEta.estimated && noEta.detail === '已用 0:20' && noEta.canSkip, noEta.detail)
const overrunView = internals.buildView({ ...shellJob, startedAt: now - 150000 }, entry1, now, t)
check('view: overrun warning', overrunView.tone === 'warn' && overrunView.fill === 0.95 && overrunView.detail === '已用 2:30 · 已超预计 0:30', overrunView.detail)
const connectingJob = { id: 'download-2', kind: 'download', label: 'slow.bin', status: 'running', startedAt: now - 48000, progress: 'Connecting… · est. total 2:00' }
const connectingView = internals.buildView(connectingJob, undefined, now, t)
const zeroView = internals.buildView({ ...connectingJob, startedAt: now, progress: 'Connecting… · est. total 0:00' }, undefined, now, t)
check('view: zero download estimate never produces NaN', zeroView.variant === 'indeterminate' && Number.isFinite(zeroView.fill))
check('view: estimated download while connecting', connectingView.variant === 'estimated' && connectingView.estimated === true && Math.abs(connectingView.fill - 0.4) < 0.0001)
const stalledJob = { ...downloadJob, progress: '42% · 12.8/20.7 MB · 0 B/s · 8 conn · no data 12s' }
const stalledView = internals.buildView(stalledJob, undefined, now, t)
check('view: stall warns without hiding measured value', stalledView.tone === 'warn' && stalledView.variant === 'measured' && Math.abs(stalledView.fill - 0.42) < 0.0001)
const waitingDownloadView = internals.buildView(downloadJob, { description: undefined, estimate: undefined, waiting: true }, now, t)
check('view: waiting download never exposes skip wait', waitingDownloadView.canSkip === false)
const waitJob = { id: 'wait-1', kind: 'wait', label: 'wait 20000ms', status: 'running', startedAt: now - 11000 }
const waitView = internals.buildView(waitJob, undefined, now, t)
check('view: standalone wait never exposes skip', !internals.buildView(waitJob, { waiting: true }, now, t).canSkip)
check('view: a wait background job gets a timed estimate', waitView.variant === 'estimated' && waitView.estimated === true && waitView.title === 'wait 20000ms' && waitView.detail === '预计约 20 秒 · 已用 0:11 · 剩余 0:09', waitView.detail)
const sleepJob = { id: 'pwsh-sleep', kind: 'pwsh', label: 'Start-Sleep -Milliseconds 30000', status: 'running', startedAt: now - 12000 }
const sleepView = internals.buildView(sleepJob, { description: undefined, estimate: undefined, waiting: false }, now, t)
check('view: a shell sleep label gets a timed estimate', sleepView.variant === 'estimated' && sleepView.estimated === true && sleepView.detail === '预计约 30 秒 · 已用 0:12 · 剩余 0:18', sleepView.detail)
const waitShellJob = { id: 'pwsh-wait', kind: 'pwsh', label: 'Start-Sleep -Milliseconds 180000', status: 'running', startedAt: now - 10000 }
const waitLookup = internals.buildLookup(
  [waitShellJob],
  [{ name: 'pwsh', phase: 'start', args: argsOf({ command: 'Start-Sleep -Milliseconds 180000', description: 'wait 180000ms' }) }],
  [],
)
check('lookup: a wait description becomes an estimate', waitLookup.get('pwsh-wait').estimate === 180)

const nestedResult = {
  kind: 'tool-result', name: 'pwsh',
  args: argsOf({ command: 'npm test', description: 'Run tests (预计 45 秒)' }),
  content: [{ type: 'text', text: 'log\n[still running after 5000ms; moved to background job pwsh-2]' }],
  subCalls: [],
}
const nestedWaitCall = { phase: 'start', name: 'job_output', args: argsOf({ job_id: 'pwsh-2', wait: true }), subCalls: [] }
const preparingRoot = { phase: 'preparing', name: 'pwsh', subCalls: [] }
const startedRoot = {
  phase: 'start', name: 'pwsh', args: argsOf({ command: 'npm test', description: 'wrapper' }),
  subCalls: [nestedResult, nestedWaitCall],
}
const settledRoot = {
  kind: 'tool-result', name: 'pwsh',
  args: argsOf({ command: 'npm run build', description: 'Build (预计 2 分钟)' }),
  content: [{ type: 'text', text: 'started background job pwsh-5' }],
  subCalls: [],
}
const newSnapshot = {
  order: ['msg-1', 'tool-1', 'tool-2', 'tool-3'],
  nodes: {
    values() {
      return [
        { key: 'msg-1', kind: 'message', data: {} },
        { key: 'tool-1', kind: 'tool-call', data: { root: preparingRoot } },
        { key: 'tool-2', kind: 'tool-call', data: { root: startedRoot } },
        { key: 'tool-3', kind: 'tool-call', data: { root: settledRoot } },
      ]
    },
  },
}
const extracted = internals.extractChatToolData(newSnapshot)
check('chat snapshot: extracts nested running calls and tool results',
  extracted.runningCalls.length === 2
  && extracted.runningCalls[0].name === 'pwsh' && extracted.runningCalls[1] === nestedWaitCall
  && extracted.nodes.length === 2 && extracted.nodes[0] === nestedResult && extracted.nodes[1] === settledRoot)
const snapshotLookup = internals.buildLookup([backgroundJob, { ...backgroundJob, id: 'pwsh-5', label: 'npm run build' }], extracted.runningCalls, extracted.nodes)
check('chat snapshot: nested result supplies description and wait marker',
  snapshotLookup.get('pwsh-2').description === 'Run tests (预计 45 秒)' && snapshotLookup.get('pwsh-2').estimate === 45
  && snapshotLookup.get('pwsh-2').waiting === true)
check('chat snapshot: settled tool-call root supplies background ETA',
  snapshotLookup.get('pwsh-5').description === 'Build (预计 2 分钟)' && snapshotLookup.get('pwsh-5').estimate === 120)
check('chat snapshot: extractor results compare equal across snapshots with the same nodes',
  internals.sameChatToolData(extracted, internals.extractChatToolData(newSnapshot)))
check('chat snapshot: partial new snapshot yields empty safe lists',
  (() => { const partial = internals.extractChatToolData({ order: [] }); return partial.runningCalls.length === 0 && partial.nodes.length === 0 })())
const legacySnapshot = { legacy: { runningCalls: [waitCall], nodes: [promoted] } }
const extractedLegacy = internals.extractChatToolData(legacySnapshot)
check('chat snapshot: legacy fields remain supported',
  extractedLegacy.runningCalls === legacySnapshot.legacy.runningCalls && extractedLegacy.nodes === legacySnapshot.legacy.nodes)

const effects = []
const locales = []
const slots = []
const appearRef = { get: () => 2500, getSnapshot: () => 2500, subscribe: () => () => {} }
const ctx = {
  effect(fn, label) {
    effects.push(label)
    return fn()
  },
  locale: {
    register(namespace, dicts) {
      locales.push({ namespace, dicts })
      return () => {}
    },
  },
  slots: {
    inject(slot, callback) {
      return callback()
    },
    register(options, component) {
      slots.push({ options, component })
      return () => {}
    },
  },
  jobs: {
    state: { getSnapshot: () => ({ rows: {}, observed: {} }), subscribe: () => () => {} },
    watchRows: () => () => {},
    observe: () => () => {},
    kill: async () => ({ ok: true, value: { outcome: 'requested' } }),
  },
  sessions: { using: async () => ({ ok: true, value: { accepted: true } }) },
}
mod.apply(ctx, { appearAfterMs: appearRef })
check('apply registers the locale namespace', locales.length === 1 && locales[0].namespace === 'taskProgress' && locales[0].dicts.zh && locales[0].dicts.en)
check('apply registers the input dock entry', slots.length === 1 && slots[0].options.name === 'conversation.input.dock' && slots[0].options.id === 'task-progress' && slots[0].options.order === -10)
const renderNow = Date.now()
const renderJob = { id: 'pwsh-2', kind: 'pwsh', label: 'npm test', status: 'running', startedAt: renderNow - 20000 }
capturedView = undefined
slots[0].component({
  sessionId: 'session-1',
  useJobs: selector => selector({ rows: { 'session-1': [renderJob] } }),
  useChat: selector => selector(newSnapshot),
  useAppearAfterMs: () => 10000,
  useSessionAccess: () => true,
  t: (key, params = {}) => (internals.zh[key] ?? key).replace(/\{(\w+)\}/g, (_, name) => String(params[name] ?? '')),
  watchRows: () => () => {}, observe: () => () => {}, kill: async () => ({ ok: true }), steer: async () => {},
  controlDownload: async () => {},
})
check('dock renders the new ChatSnapshot estimate instead of an empty lookup',
  capturedView?.variant === 'estimated' && capturedView?.estimated === true && capturedView?.detail.includes('预计约 45 秒'), capturedView?.detail)
const injected = slots[0].options.inject()
let sent
ctx.sessions.using = async (sessionId, _source, run) => run({ binding: { session: {
  async command(line) { sent = { sessionId, line }; return { ok: true, value: { matched: true } } },
} } })
await injected.controlDownload('session-1', 'download-1', 'pause')
check('pause goes through the owning session command', sent.sessionId === 'session-1' && sent.line === '/tp-download pause download-1')
check('injected appearAfterMs source is the synced config field', injected.hooks.appearAfterMs === appearRef)
check('injected functions exist', ['watchRows', 'observe', 'kill', 'steer'].every(name => typeof injected[name] === 'function'))

const failed = results.filter(result => !result.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exitCode = failed.length === 0 ? 0 : 1
