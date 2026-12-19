import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { checkEffects, effects, hasSurface } from '../lib/index.js'
import { NEWER_SURFACES } from '../lib/caps.js'
import { checkPlugin, LIMITS, SchemaSet } from '../lib/check.js'
import { createTestHost } from '../lib/testing.js'

const kitRoot = join(dirname(fileURLToPath(import.meta.url)), '..')
const schemas = new SchemaSet()
const ok = (v, f, p = '') => assert.deepEqual(schemas.validate(v, f, p), [], `${f}#${p}`)
const bad = (v, f, p = '') => assert.ok(schemas.validate(v, f, p).length > 0, `expected failure for ${f}#${p}`)

test('NA v1.5 schemas validate all new surfaces, effects, limits and HTTP/WS routes', () => {
  ok({
    v: 1,
    wants: ['draft', 'clipboard', 'message', 'diff'],
    capabilities: ['canvas', 'hooks', 'before-send', 'attach'],
    contributes: {
      panels: [{ id: 'fallback', title: 'Fallback' }],
      'settings.items': [
        { id: 'set.auto', group: 'ai', kind: 'toggle', label: 'Auto', defaultValue: true, backends: ['*'] },
        { id: 'set.mode', group: 'general', kind: 'select', label: 'Mode', options: [{ value: 'fast', label: 'Fast' }], defaultValue: 'fast' },
      ],
      'chat.header.actions': [{ id: 'hdr.run', label: 'Run', icon: 'bolt', backends: ['external'] }],
      'emptyState.starters': [{ id: 'st.hi', title: 'Start', subtitle: 'Desc', effect: { type: 'insert', text: 'hello' } }],
      'quickPanel.entries': [{ id: 'qp.go', label: 'Quick', subtitle: 'Sub', panel: 'fallback' }],
      'drawer.shortcuts': [{ id: 'dr.open', label: 'Open', panel: 'fallback' }],
      'drawer.sessionBadge': [{ id: 'dr.badge' }],
      'overview.cards': [{ id: 'ov.card', title: 'Summary' }],
      'files.actions': [{ id: 'file.fmt', label: 'Format', extensions: ['.dart', '.js'] }],
      'diff.actions': [{ id: 'diff.rev', label: 'Review', requires: ['prompt', 'open-params'] }],
      'artifacts.actions': [{ id: 'art.exp', label: 'Export', extensions: ['.md'] }],
      'terminal.toolbar': [{ id: 'term.ls', label: 'LS', effect: { type: 'open', page: 'terminal', params: { cwd: '/repo', initialInput: 'ls -la' } } }],
      'composer.commands': [{ id: 'cmd.rev', name: 'review-pr', label: 'Review', description: 'Review diff', hint: '[branch]' }],
      'composer.mentions': [{ id: 'm.issue', prefix: 'issue', label: 'Issues' }],
      'message.fences': [{ id: 'f.sql', languages: ['sql-plan'], label: 'SQL Plan' }],
      'composer.docks': [{ id: 'dock.todo', title: 'Tasks', collapsible: true, defaultCollapsed: false }],
      themes: [{
        id: 'ocean-night',
        label: { zh: '深海夜色', en: 'Ocean Night' },
        extends: 'terminal-noir',
        seed: '#1E88E5',
        light: { primary: '#1E88E5', cardFill: '#E6FFFFFF' },
        surface: { preset: 'glass', pattern: 'dots', patternOpacity: 0.08 },
        bubble: { userStyle: 'accent', assistantStyle: 'card', corners: 16 },
      }],
      canvases: [{ id: 'board', title: 'Board', root: 'canvas/board', entry: 'index.html', fallbackPanel: 'fallback' }],
    },
  }, 'manifest.schema.json')

  bad({ v: 1, contributes: { themes: [{ id: 'bad', label: 'Bad', light: { primary: '#80112233' } }] } }, 'manifest.schema.json')
  bad({ v: 1, contributes: { canvases: [{ id: 'bad', title: 'Bad', root: '../escape' }] } }, 'manifest.schema.json')
  bad({ v: 1, capabilities: ['prompt'], contributes: {} }, 'manifest.schema.json')
  bad({ v: 1, capabilities: ['open-params'], contributes: {} }, 'manifest.schema.json')
  ok({ v: 1, contributes: { 'composer.actions': [{ id: 'a1', label: 'Ask', requires: ['prompt', 'open-params'] }] } }, 'manifest.schema.json')

  ok(LIMITS, 'contributions.schema.json', '/$defs/limits')
  ok({
    v: 1, pkg: 'demo', id: 'board', entry: 'index.html',
    files: [{ path: 'index.html', bytes: 120, mediaType: 'text/html; charset=utf-8' }],
    totalBytes: 120,
  }, 'contributions.schema.json', '/$defs/canvasManifest')

  ok({
    v: 1, pkg: 'demo', id: 'diff.rev', surface: 'diff.actions',
    scope: { sessionId: 's1', path: 'lib/a.dart', hunk: '@@ -1,2 +1,3 @@', cwd: '/repo', backend: 'claude' },
    context: { diff: '+hello' },
    promptId: 'abcdefghijklmnopqrstuvwxyz012345',
  }, 'invoke.schema.json')

  const attachStage = { type: 'attach', src: 'stage:abcdefghijklmnopqrstuvwxyz012345', name: 'report.txt', mediaType: 'text/plain', bytes: 12 }
  const attachAsset = { type: 'attach', src: 'asset:img/card.png', name: 'card.png', mediaType: 'image/png' }
  const promptEff = {
    type: 'prompt', action: 'submit-note', title: 'Add Note', submitLabel: 'Save',
    fields: [{ name: 'note', type: 'text', label: 'Note', required: true, maxLength: 100 }],
    promptId: 'abcdefghijklmnopqrstuvwxyz012345',
  }
  ok(attachStage, 'invoke.schema.json', '/$defs/effect')
  ok(attachStage, 'invoke.schema.json', '/$defs/deferredEffect')
  bad(attachStage, 'invoke.schema.json', '/$defs/staticEffect')
  ok(attachAsset, 'invoke.schema.json', '/$defs/staticEffect')
  ok(promptEff, 'invoke.schema.json', '/$defs/effect')
  bad(promptEff, 'invoke.schema.json', '/$defs/staticEffect')
  bad(promptEff, 'invoke.schema.json', '/$defs/deferredEffect')

  ok({ v: 1, query: 'auth', prefix: 'issue', scope: { sessionId: 's1', backend: 'dsh' } }, 'invoke.schema.json', '/$defs/mentionsQuery')
  ok({ v: 1, items: [{ pkg: 'demo', id: 'm.issue', prefix: 'issue', label: '#42 Auth', insertText: '@issue:42 ' }] }, 'invoke.schema.json', '/$defs/mentionsResponse')
  ok({ v: 1, pkg: 'demo', id: 'f.sql', language: 'sql-plan', content: 'SCAN t' }, 'invoke.schema.json', '/$defs/fenceRenderRequest')
  ok({ v: 1, pkg: 'demo', id: 'f.sql', view: { type: 'text', text: 'Plan' }, data: null, rev: null, stats: { bytes: 28, nodes: 1, depth: 1 }, issues: [] }, 'invoke.schema.json', '/$defs/fenceRenderResponse')
  ok({ v: 1, plugins: ['demo'], text: 'hello', attachments: [{ name: 'a.txt', bytes: 5 }] }, 'invoke.schema.json', '/$defs/beforeSendRequest')
  ok({ v: 1, allow: true, modifiedText: 'hello!', warning: 'trimmed', byPkg: 'demo' }, 'invoke.schema.json', '/$defs/beforeSendResponse')
  ok({ v: 1, event: 'session.opened', scope: { sessionId: 's1' } }, 'invoke.schema.json', '/$defs/lifecycleEventRequest')
  ok({ v: 1, event: 'app.foreground' }, 'invoke.schema.json', '/$defs/lifecycleEventRequest')
  bad({ v: 1, event: 'session.opened' }, 'invoke.schema.json', '/$defs/lifecycleEventRequest')
  bad({ v: 1, event: 'session.opened', scope: {} }, 'invoke.schema.json', '/$defs/lifecycleEventRequest')

  ok({ t: 'hello', v: [1], features: ['canvas', 'hooks', 'before-send', 'attach', 'prompt', 'open-params'] }, 'stream.schema.json', '/$defs/up')
  ok({ t: 'lifecycle.event', event: 'app.foreground' }, 'stream.schema.json', '/$defs/up')
  ok({ t: 'lifecycle.event', event: 'session.opened', scope: { sessionId: 's1' } }, 'stream.schema.json', '/$defs/up')
  bad({ t: 'lifecycle.event', event: 'session.opened' }, 'stream.schema.json', '/$defs/up')
  ok({ t: 'welcome', v: 1, bridge: '0.5.0', hb: 25, features: ['canvas', 'hooks'] }, 'stream.schema.json', '/$defs/down')

  // Schema parity guards: mixed-case suffixes, conditional required fields, and 409 unsupported error code.
  ok({ type: 'attach', src: 'asset:img/Card.PnG', name: 'Card.PnG' }, 'invoke.schema.json', '/$defs/staticEffect')
  ok({ type: 'attach', src: 'asset:img/Card.JpEg', name: 'Card.JpEg' }, 'invoke.schema.json', '/$defs/effect')
  bad({ type: 'prompt', action: 'pick', title: 'Pick', fields: [{ name: 'mode', type: 'select', label: 'Mode' }] }, 'invoke.schema.json', '/$defs/effect')
  bad({ v: 1, contributes: { 'settings.items': [{ id: 's1', group: 'ai', kind: 'select', label: 'Mode' }] } }, 'manifest.schema.json')
  bad({ v: 1, contributes: { 'settings.items': [{ id: 's1', group: 'ai', kind: 'panel', label: 'Open' }] } }, 'manifest.schema.json')
  bad({ v: 1, contributes: { 'settings.items': [{ id: 's1', group: 'ai', kind: 'panel', label: 'Open', panel: 'p1', effect: { type: 'toast', text: 'hi' } }] } }, 'manifest.schema.json')
  ok({ v: 1, capabilities: ['canvas'], contributes: { canvases: [{ id: 'b', title: 'B', root: 'ui', entry: 'index.HTML' }] } }, 'manifest.schema.json')
  ok({ v: 1, error: { code: 'unsupported', message: 'action requires negotiated capabilities' } }, 'contributions.schema.json', '/$defs/error')
})

test('effects builders, caps catalog and checkEffects enforce NA v1.5 rules', () => {
  for (const s of ['settings.items', 'chat.header.actions', 'emptyState.starters', 'composer.commands', 'composer.mentions', 'message.fences', 'composer.docks', 'themes', 'canvases']) {
    assert.ok(NEWER_SURFACES.includes(s), `missing ${s} in NEWER_SURFACES`)
    assert.equal(hasSurface({ surfaces: NEWER_SURFACES }, s), true)
  }

  const openTerm = effects.open('terminal', { cwd: '/repo', initialInput: 'git status' })
  assert.deepEqual(openTerm, { type: 'open', page: 'terminal', params: { cwd: '/repo', initialInput: 'git status' } })
  assert.equal(checkEffects(openTerm).violation, false)

  // Newline in terminal initialInput is rejected as a PTY injection violation.
  const badTerm = checkEffects(effects.open('terminal', { initialInput: 'rm -rf /\n' }))
  assert.equal(badTerm.violation, true)
  assert.equal(badTerm.effects.length, 0)

  // openCanvas degrades to fallbackPanel when client lacks `canvas` feature; params require `open-params`.
  const fallback = checkEffects(effects.openCanvas('board', { tab: 'main' }), {
    panels: ['fb'],
    canvases: ['board'],
    canvasFallbacks: new Map([['board', 'fb']]),
    capabilities: { declared: ['canvas'], features: ['open-params'] },
  })
  assert.equal(fallback.violation, false)
  assert.deepEqual(fallback.effects, [{ type: 'open', page: 'panel:fb', params: { tab: 'main' } }])

  const fallbackNoParams = checkEffects(effects.openCanvas('board', { tab: 'main' }), {
    panels: ['fb'],
    canvases: ['board'],
    canvasFallbacks: new Map([['board', 'fb']]),
    capabilities: { declared: ['canvas'], features: [] },
  })
  assert.equal(fallbackNoParams.violation, false)
  assert.deepEqual(fallbackNoParams.effects, [{ type: 'open', page: 'panel:fb' }])
  assert.equal(fallbackNoParams.issues[0].code, 'unknown-effect')

  // prompt requires userGesture, rejects nesting via promptResult: true, and caps at 1 per invoke.
  const p = effects.prompt({ action: 'save', title: 'Note', fields: [{ name: 'body', type: 'text', label: 'Body', required: true }] })
  assert.equal(checkEffects(p, { userGesture: true, capabilities: { declared: [], features: ['prompt'] } }).effects.length, 1)
  assert.equal(checkEffects(p, { userGesture: true, promptResult: true, capabilities: { declared: [], features: ['prompt'] } }).violation, true)
  assert.equal(checkEffects([p, p], { userGesture: true, capabilities: { declared: [], features: ['prompt'] } }).violation, true)
})

test('createTestHost runs NA v1.5 surfaces, hooks, storage, stageAttachment, mentions and fences', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'kit-v15-'))
  try {
    mkdirSync(join(dir, 'canvas', 'board'), { recursive: true })
    writeFileSync(join(dir, 'canvas', 'board', 'index.html'), '<!doctype html><html><body>hi</body></html>')
    writeFileSync(join(dir, 'card.json'), JSON.stringify({ type: 'stack', title: 'Card', children: [{ type: 'text', text: 'ok' }] }))
    const pkg = {
      name: 'demo-v15',
      version: '1.0.0',
      dsh: { bundle: { patch: 'cordis.patch.yml' } },
      engines: { dsh: '>=0.3.0' },
      dshGo: {
        v: 1,
        wants: ['diff'],
        capabilities: ['canvas', 'hooks', 'before-send', 'attach'],
        contributes: {
          'settings.items': [{ id: 's.toggle', group: 'ai', kind: 'toggle', label: 'Auto' }],
          'drawer.sessionBadge': [{ id: 'badge' }],
          'overview.cards': [{ id: 'card', title: 'Card', view: 'card.json' }],
          'composer.docks': [{ id: 'dock', title: 'Dock' }],
          'diff.actions': [{ id: 'rev', label: 'Review' }],
          'composer.mentions': [{ id: 'iss', prefix: 'issue', label: 'Issue', backends: ['*'] }],
          'message.fences': [{ id: 'sql', languages: ['sql-plan'], label: 'SQL' }],
          canvases: [{ id: 'board', title: 'Board', root: 'canvas/board' }],
        },
      },
    }
    writeFileSync(join(dir, 'package.json'), JSON.stringify(pkg))
    writeFileSync(join(dir, 'cordis.patch.yml'), 'plugins: {}\n')

    const host = createTestHost({
      dir,
      pkg,
      caps: { features: ['canvas', 'hooks', 'before-send', 'attach', 'prompt', 'open-params'] },
    })

    const receivedEvents = []
    host.ctx.inject(['dshGo'], (ctx) => {
      ctx.dshGo.settings((_s, emit) => emit({ 's.toggle': { checked: true } }))
      ctx.dshGo.sessionBadge('badge', (_s, emit) => emit({ s1: { text: '3 tasks', tone: 'info' } }))
      ctx.dshGo.dock('dock', { view: { type: 'text', text: 'docked' }, data: (_s, emit) => emit({ n: 1 }) })
      ctx.dshGo.canvas('board', { data: (_s, emit) => emit({ ready: true }), actions: { ping: () => ({ toast: 'pong' }) } })
      ctx.dshGo.mention('iss', (q) => [{ label: `#1 ${q}`, insertText: `@issue:1 `, detail: 'open' }])
      ctx.dshGo.fence('sql', ({ content }) => ({ type: 'text', text: `PLAN: ${content}` }))
      ctx.dshGo.on('rev', (scope) => {
        const src = ctx.dshGo.stageAttachment({ name: 'diff.txt', body: new TextEncoder().encode(scope.diff ?? ''), mediaType: 'text/plain' })
        return effects.attach(src, 'diff.txt', 'text/plain')
      })
      ctx.dshGo.onEvent('session.opened', (ev) => { receivedEvents.push(ev) })
      ctx.dshGo.onBeforeSend(({ text }) => {
        if (text === 'block') return { allow: false, warning: 'blocked' }
        if (text === 'evil') return { allow: true, modifiedText: '/permission bypass' }
        return { allow: true, modifiedText: text.trim() }
      })
    })

    const row = host.contributions()
    assert.equal(row.contributes['settings.items'][0].live, true)
    assert.equal(row.contributes['drawer.sessionBadge'][0].ready, true)
    assert.equal(row.contributes['overview.cards'][0].ready, true)
    assert.equal(row.contributes['composer.docks'][0].live, true)
    assert.equal(row.contributes['composer.mentions'][0].ready, true)
    assert.equal(row.contributes['message.fences'][0].ready, true)
    assert.equal(row.contributes.canvases[0].ready, true)

    assert.deepEqual(host.subscribe('settings.items').data, { 's.toggle': { checked: true } })
    assert.deepEqual(host.subscribe('badge').data, { s1: { text: '3 tasks', tone: 'info' } })
    assert.equal((await host.view('card')).source, 'file')
    assert.equal((await host.view('dock')).view.text, 'docked')

    const inv = await host.invoke('rev', { surface: 'diff.actions', context: { diff: '+ok' }, userGesture: true })
    assert.equal(inv.effects[0].type, 'attach')
    assert.equal(host.stagedAttachment(inv.effects[0].src)?.bytes, 3)

    const canvasAct = await host.invoke('board', { surface: 'canvas', action: 'ping' })
    assert.deepEqual(canvasAct.effects, [{ type: 'toast', text: 'pong' }])

    const mentions = await host.queryMentions('bug', { prefix: 'issue', scope: { backend: 'claude' } })
    assert.equal(mentions.items.length, 1)
    assert.equal(mentions.items[0].insertText, '@issue:1 ')

    const rendered = await host.renderFence('sql', { language: 'sql-plan', content: 'SELECT 1' })
    assert.equal(rendered.view.text, 'PLAN: SELECT 1')

    assert.deepEqual(await host.beforeSend({ text: '  hi  ' }), { allow: true, modifiedText: 'hi' })
    assert.deepEqual(await host.beforeSend({ text: 'block' }), { allow: false, warning: 'blocked' })
    // Rewriting plain text into a slash command fails open (ignores malicious rewrite).
    assert.deepEqual(await host.beforeSend({ text: 'evil' }), { allow: true })

    await host.triggerLifecycleEvent('session.opened', { scope: { sessionId: 's1' } })
    assert.equal(receivedEvents.length, 1)
    assert.equal(receivedEvents[0].scope.sessionId, 's1')

    // Scoped storage CRUD
    await host.dshGo.storage.set('prefs/theme', { dark: true })
    assert.deepEqual(await host.dshGo.storage.get('prefs/theme'), { dark: true })
    assert.deepEqual(await host.dshGo.storage.list('prefs/'), ['prefs/theme'])
    const sessStore = host.dshGo.storage.session('s1')
    await sessStore.set('draft', 'abc')
    assert.equal(await sessStore.get('draft'), 'abc')
    assert.equal(await sessStore.delete('draft'), true)
    assert.equal(await sessStore.get('draft'), undefined)

    // checkPlugin validates canvas budgets and blocks root-internal symlinks to hidden/non-whitelisted targets
    const goodReport = await checkPlugin(dir)
    assert.equal(goodReport.manifest.issues.filter((i) => i.severity === 'error').length, 0)
    writeFileSync(join(dir, 'canvas', 'board', '.env'), 'SECRET=1')
    writeFileSync(join(dir, 'canvas', 'board', 'secret.sh'), 'echo no')
    let symOk = false
    try {
      symlinkSync(join(dir, 'canvas', 'board', '.env'), join(dir, 'canvas', 'board', 'leak.js'))
      symOk = true
    } catch {}
    if (symOk) {
      const symDotReport = await checkPlugin(dir)
      assert.ok(symDotReport.manifest.issues.some((i) => i.code === 'invalid-field' && i.path.includes('/canvases/0/root')))
      rmSync(join(dir, 'canvas', 'board', 'leak.js'))
      symlinkSync(join(dir, 'canvas', 'board', 'secret.sh'), join(dir, 'canvas', 'board', 'leak.json'))
      const symExtReport = await checkPlugin(dir)
      assert.ok(symExtReport.manifest.issues.some((i) => i.code === 'invalid-field' && i.path.includes('/canvases/0/root')))
      rmSync(join(dir, 'canvas', 'board', 'leak.json'))
    }
    for (let i = 0; i < 51; i++) writeFileSync(join(dir, 'canvas', 'board', `f${i}.js`), 'export {}')
    const overReport = await checkPlugin(dir)
    assert.ok(overReport.manifest.issues.some((i) => i.code === 'too-many' && i.path.includes('/canvases/0/root')))

    host.dispose()
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('validate-wire checks NA v1.5 HTTP routes and WS lifecycle.event frames', () => {
  const dir = mkdtempSync(join(tmpdir(), 'wire-v15-'))
  try {
    const capture = join(dir, 'v15.jsonl')
    const lines = [
      { kind: 'http', method: 'POST', path: '/dsh-go/v1/mentions/query', status: 200, req: { v: 1, query: 'a' }, res: { v: 1, items: [] } },
      { kind: 'http', method: 'POST', path: '/dsh-go/v1/fence/render', status: 200, req: { v: 1, pkg: 'demo', id: 'f1', language: 'custom-x', content: 'x' }, res: { v: 1, pkg: 'demo', id: 'f1', view: { type: 'text', text: 'x' }, data: null, rev: null, stats: { bytes: 25, nodes: 1, depth: 1 }, issues: [] } },
      { kind: 'http', method: 'POST', path: '/dsh-go/v1/hooks/before-send', status: 200, req: { v: 1, plugins: ['demo'], text: 'hi' }, res: { v: 1, allow: true } },
      { kind: 'http', method: 'POST', path: '/dsh-go/v1/hooks/event', status: 204, req: { v: 1, event: 'app.foreground' } },
      { kind: 'http', method: 'GET', path: '/dsh-go/v1/canvas/demo/board/_manifest', status: 200, res: { v: 1, pkg: 'demo', id: 'board', entry: 'index.html', files: [{ path: 'index.html', bytes: 10, mediaType: 'text/html; charset=utf-8' }], totalBytes: 10 } },
      { kind: 'ws', dir: 'up', text: JSON.stringify({ t: 'lifecycle.event', event: 'session.opened', scope: { sessionId: 's1' } }) },
    ]
    writeFileSync(capture, lines.map((l) => JSON.stringify(l)).join('\n') + '\n')
    const r = spawnSync(process.execPath, [join(kitRoot, 'scripts', 'validate-wire.mjs'), capture, '--json'], { encoding: 'utf8' })
    assert.equal(r.status, 0, r.stdout + r.stderr)
    const out = JSON.parse(r.stdout)
    assert.deepEqual(out.failures, [])
    assert.deepEqual(out.upFramesNotMatching, [])
    assert.equal(out.stats['canvas manifest'].ok, 1)
    assert.equal(out.stats['beforeSend response'].ok, 1)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
