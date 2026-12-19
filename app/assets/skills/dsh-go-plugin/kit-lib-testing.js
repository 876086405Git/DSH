// A stand-in for DSH + the dsh-go bridge, for unit tests of a plugin's host
// half and for `check --load`. It runs your `apply(ctx)` against a fake
// cordis context, records what you register through `ctx.dshGo`, and answers
// like the bridge: the same manifest parse, the same `ready` / `no-handler` /
// `undeclared` issues and the same effect normalization (lib/bridge/ is the
// bridge's own code). Zero dependencies.
//
//   const host = createTestHost({ dir })            // reads <dir>/package.json
//   plugin.apply(host.ctx)
//   host.contributions()                            // the row the app would get
//   await host.invoke('translate', { context: { clipboard: '你好' } })
//   await host.view('usage', { sessionId: 's1' })   // { view, stats, issues }
//   const feed = host.subscribe('usage', { sessionId: 's1' })  // feed.data, feed.history
import { randomBytes } from 'node:crypto'
import { AUDIO_TYPES, CAP_LIMITS, FEATURES, microModel } from './bridge/capabilities.js'
import { readFileSync, realpathSync, statSync } from 'node:fs'
import { isAbsolute, join, relative, resolve } from 'node:path'
import { normalize as normalizeEffects, splitPending } from './bridge/effects.js'
import { ICON, ID, LIFECYCLE_EVENTS, LIMITS, PLACEMENTS, PROTOCOL, SURFACES, TONES } from './bridge/limits.js'
import { insidePackage, parseManifest, renderPlugin } from './bridge/manifest.js'
import {
  chars, cleanBlock, cleanLine, isPlainObject, matchesBackend, sanitizeNotes,
  sanitizeSessionBadges, sanitizeSettingsState, toJson, truncateChars, utf8Bytes, viewStats, withoutNulls,
} from './bridge/util.js'

const CONTEXT_FOR = {
  'composer.actions': ['draft', 'clipboard'],
  'composer.tools': ['draft', 'clipboard'],
  'composer.commands': ['draft', 'clipboard'],
  'message.actions': ['message'],
  'diff.actions': ['diff'],
}
const SURFACE_OF = {
  'composer.actions': 'composer.actions',
  'message.actions': 'message.actions',
  'composer.strip': 'composer.strip',
  panel: 'panels',
  'composer.tools': 'composer.tools',
  'session.actions': 'session.actions',
  'settings.items': 'settings.items',
  'chat.header.actions': 'chat.header.actions',
  'emptyState.starters': 'emptyState.starters',
  'quickPanel.entries': 'quickPanel.entries',
  'drawer.shortcuts': 'drawer.shortcuts',
  'overview.cards': 'overview.cards',
  'files.actions': 'files.actions',
  'diff.actions': 'diff.actions',
  'artifacts.actions': 'artifacts.actions',
  'terminal.toolbar': 'terminal.toolbar',
  'composer.commands': 'composer.commands',
  'message.fences': 'message.fences',
  'composer.docks': 'composer.docks',
  canvas: 'canvases',
}
const VIEW_REG_BY_SURFACE = { panel: 'panels', 'overview.cards': 'overviewCards', 'composer.docks': 'docks', canvas: 'canvases' }
const MCP_ID = /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,39}$/
const RESERVED_MCP_NAMES = new Set(['phone', 'peers', 'dsh', 'ask_dsh', 'dsh-go'])
const KV_KEY = /^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$/
const SESSION_ID = /^[^\u0000-\u001f\u007f]{1,256}$/
const FORBIDDEN_KEYS = new Set(['__proto__', 'prototype', 'constructor'])
const MIME = /^[a-z0-9][a-z0-9!#$&^_.+-]{0,63}\/[a-z0-9][a-z0-9!#$&^_.+-]{0,63}$/i

function resolvePackageScript(pkgDir, entryPath) {
  if (typeof entryPath !== 'string' || entryPath === '' || entryPath.includes('\0')) return undefined
  const candidate = isAbsolute(entryPath) ? resolve(entryPath) : insidePackage(pkgDir, entryPath)
  if (candidate === undefined) return undefined
  try {
    const realDir = realpathSync(pkgDir)
    const realFile = realpathSync(candidate)
    const rel = relative(realDir, realFile)
    if (rel === '' || rel.startsWith('..') || isAbsolute(rel)) return undefined
    return statSync(realFile).isFile() ? realFile : undefined
  } catch {
    return undefined
  }
}

/** The caps an up-to-date app sends (protocol §3.1). */
export function defaultCaps(overrides = {}) {
  return {
    protocol: PROTOCOL,
    app: '99.0.0',
    locale: 'zh-CN',
    surfaces: [...SURFACES, ...PLACEMENTS],
    components: JSON.parse(readFileSync(new URL('../schema/view.schema.json', import.meta.url), 'utf8')).$defs.node.properties.type.enum,
    ...overrides,
  }
}

function stripValue(d) {
  if (d === null) return { text: null }
  if (!isPlainObject(d)) return undefined
  const text = typeof d.text === 'string' ? cleanLine(d.text) : ''
  const out = { text: text === '' ? null : chars(text) > LIMITS.textChars.stripText ? truncateChars(text, LIMITS.textChars.stripText) : text }
  if (typeof d.icon === 'string' && ICON.test(d.icon)) out.icon = d.icon
  if (TONES.includes(d.tone)) out.tone = d.tone
  return out
}

const recordFailure = (feed) => (error) => { feed.errors.push(String(error?.message ?? error)) }

/** A feed's cleanup as the bridge runs it: it may be async, and no failure of it escapes. */
function runCleanup(fn, failed) {
  try {
    Promise.resolve(fn()).catch(failed)
  } catch (error) {
    failed(error)
  }
}

class HostError extends Error {
  constructor(status, code, message) {
    super(`${status} ${code}: ${message}`)
    this.status = status
    this.code = code
  }
}

function createMemoryStorage() {
  const globalEntries = Object.create(null)
  const sessions = new Map() // sessionId -> entries object

  const storageError = (code, message) => Object.assign(new Error(message), { code })
  const validateKey = (key) => {
    if (typeof key !== 'string' || !KV_KEY.test(key) || FORBIDDEN_KEYS.has(key)) {
      throw storageError('invalid-key', 'storage key must match ^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$')
    }
  }
  const validateSession = (sessionId) => {
    if (typeof sessionId !== 'string' || !SESSION_ID.test(sessionId)) {
      throw storageError('invalid-session', 'sessionId must be a 1-256 character string')
    }
  }
  const totalBytes = () => {
    let bytes = Buffer.byteLength(JSON.stringify(globalEntries), 'utf8')
    for (const map of sessions.values()) bytes += Buffer.byteLength(JSON.stringify(map), 'utf8')
    return bytes
  }
  const makeScope = (getMap, ensureMap, dropEmpty) => ({
    async get(key) {
      validateKey(key)
      const map = getMap()
      return map && Object.hasOwn(map, key) ? structuredClone(map[key]) : undefined
    },
    async set(key, value) {
      validateKey(key)
      const json = toJson(value)
      if (json === undefined) throw storageError('invalid-value', 'storage value must be JSON-serializable')
      if (json.bytes > LIMITS.storageValueBytes) throw storageError('value-too-large', `storage value exceeds ${LIMITS.storageValueBytes} bytes`)
      const map = ensureMap()
      if (!Object.hasOwn(map, key) && Object.keys(map).length >= LIMITS.storageKeysPerScope) {
        throw storageError('quota-exceeded', `scope exceeds ${LIMITS.storageKeysPerScope} keys`)
      }
      const had = Object.hasOwn(map, key)
      const prev = map[key]
      map[key] = json.value
      if (totalBytes() > LIMITS.storagePluginBytes) {
        if (had) map[key] = prev
        else delete map[key]
        dropEmpty()
        throw storageError('quota-exceeded', `plugin storage exceeds ${LIMITS.storagePluginBytes} bytes`)
      }
    },
    async delete(key) {
      validateKey(key)
      const map = getMap()
      if (!map || !Object.hasOwn(map, key)) return false
      delete map[key]
      dropEmpty()
      return true
    },
    async list(prefix = '') {
      if (typeof prefix !== 'string' || prefix.length > 128) throw storageError('invalid-key', 'list prefix must be a string up to 128 characters')
      const map = getMap()
      return map ? Object.keys(map).filter((k) => k.startsWith(prefix)).sort() : []
    },
    async clear() {
      const map = getMap()
      if (!map) return
      for (const k of Object.keys(map)) delete map[k]
      dropEmpty()
    },
  })

  const root = makeScope(() => globalEntries, () => globalEntries, () => {})
  return {
    ...root,
    session(sessionId) {
      validateSession(sessionId)
      return makeScope(
        () => sessions.get(sessionId),
        () => {
          let map = sessions.get(sessionId)
          if (!map) {
            if (sessions.size >= LIMITS.storageSessionsPerPlugin) sessions.delete(sessions.keys().next().value)
            map = Object.create(null)
            sessions.set(sessionId, map)
          }
          return map
        },
        () => {
          const map = sessions.get(sessionId)
          if (map && Object.keys(map).length === 0) sessions.delete(sessionId)
        },
      )
    },
  }
}

/**
 * @param {{ dir?: string, pkg?: object, services?: Record<string, unknown>, caps?: object, bridge?: boolean, config?: unknown }} [options]
 *   dir: plugin directory (package.json is read from it); pkg: package.json object instead;
 *   services: other cordis services by name (e.g. { sessions }); bridge: false simulates a host
 *   without dsh-go-bridge (the dshGo service never appears).
 */
export function createTestHost(options = {}) {
  const dir = resolve(options.dir ?? '.')
  const pkgJson = options.pkg ?? JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'))
  const parsed = parseManifest(pkgJson, dir)
  const caps = defaultCaps(options.caps)
  const services = { ...(options.services ?? {}) }
  const listeners = new Map()
  const disposers = []
  const logs = []
  const pending = []
  const runtimeIssues = new Map()
  const regs = {
    panels: new Map(),
    strips: new Map(),
    notes: new Map(),
    handlers: new Map(),
    media: new Map(),
    micro: new Map(),
    capability: new Map(),
    mcpServers: new Map(),
    settings: new Map(),
    sessionBadges: new Map(),
    overviewCards: new Map(),
    docks: new Map(),
    canvases: new Map(),
    mentions: new Map(),
    fences: new Map(),
    events: new Map(),
    beforeSend: undefined,
  }
  const staged = new Map() // stage:<token> -> { name, mediaType, body, bytes }
  const storage = createMemoryStorage()
  const feeds = new Set()
  const violations = []
  let eventSeq = 0

  const undeclared = (kind, id) => {
    const declared = parsed.ids.get(id)
    const ok = kind === 'media' || kind === 'micro' ? declared === kind
      : kind === 'handlers' ? declared !== undefined
      : kind === 'panels' ? declared === 'panels'
      : kind === 'notes' ? declared === 'turn.note'
      : kind === 'strips' ? declared === 'composer.strip'
      : kind === 'sessionBadges' ? declared === 'drawer.sessionBadge'
      : kind === 'overviewCards' ? declared === 'overview.cards'
      : kind === 'docks' ? declared === 'composer.docks'
      : kind === 'canvases' ? declared === 'canvases'
      : kind === 'mentions' ? declared === 'composer.mentions'
      : kind === 'fences' ? declared === 'message.fences'
      : kind === 'settings' ? (parsed.items['settings.items']?.length ?? 0) > 0
      : false
    if (!ok) {
      const name = {
        panels: 'panel', strips: 'strip', notes: 'turnNote', handlers: 'on',
        sessionBadges: 'sessionBadge', overviewCards: 'overviewCard', docks: 'dock',
        canvases: 'canvas', mentions: 'mention', fences: 'fence', settings: 'settings',
        media: 'media', micro: 'micro',
      }[kind] ?? kind
      runtimeIssues.set(`undeclared:${kind}:${id}`, { path: `/runtime/${id}`, code: 'undeclared', severity: 'warn', message: `${name}("${id}") is not declared in dshGo.contributes; ignored` })
    }
  }

  const stopFeeds = (id) => {
    for (const feed of [...feeds]) {
      if (feed.id !== id) continue
      feed.stop()
      feeds.delete(feed)
    }
  }

  // As the bridge does: replacing or removing a registration ends its feeds, and the disposer of
  // one that was replaced leaves its successor alone.
  const addFeedSource = (map, id, reg) => {
    if (map.has(id)) stopFeeds(id)
    map.set(id, reg)
    return () => {
      if (map.get(id) !== reg) return
      map.delete(id)
      stopFeeds(id)
    }
  }

  const validateViewDef = (name, id, def) => {
    if (typeof id !== 'string' || !ID.test(id)) throw new TypeError(`dshGo.${name}: id must match ${ID}`)
    if (!isPlainObject(def) || !(isPlainObject(def.view) || typeof def.view === 'function')) throw new TypeError(`dshGo.${name}: { view } is required (an object or a function)`)
    if (def.data !== undefined && typeof def.data !== 'function') throw new TypeError(`dshGo.${name}: data must be a function (scope, emit) => cancel`)
    if (def.actions !== undefined && (!isPlainObject(def.actions) || Object.values(def.actions).some((f) => typeof f !== 'function'))) throw new TypeError(`dshGo.${name}: actions must map names to functions`)
  }

  const dshGo = {
    v: PROTOCOL,
    bridge: 'test-host',
    panel(id, def) {
      validateViewDef('panel', id, def)
      const dispose = addFeedSource(regs.panels, id, { view: def.view, data: def.data, actions: def.actions })
      undeclared('panels', id)
      return dispose
    },
    overviewCard(id, def) {
      validateViewDef('overviewCard', id, def)
      const dispose = addFeedSource(regs.overviewCards, id, { view: def.view, data: def.data, actions: def.actions })
      undeclared('overviewCards', id)
      return dispose
    },
    dock(id, def) {
      validateViewDef('dock', id, def)
      const dispose = addFeedSource(regs.docks, id, { view: def.view, data: def.data, actions: def.actions })
      undeclared('docks', id)
      return dispose
    },
    canvas(id, def = {}) {
      if (typeof id !== 'string' || !ID.test(id)) throw new TypeError(`dshGo.canvas: id must match ${ID}`)
      if (!isPlainObject(def)) throw new TypeError('dshGo.canvas: def must be an object')
      if (def.data !== undefined && typeof def.data !== 'function') throw new TypeError('dshGo.canvas: data must be a function')
      if (def.actions !== undefined && (!isPlainObject(def.actions) || Object.values(def.actions).some((f) => typeof f !== 'function'))) throw new TypeError('dshGo.canvas: actions must map names to functions')
      const dispose = addFeedSource(regs.canvases, id, { data: def.data, actions: def.actions })
      undeclared('canvases', id)
      return dispose
    },
    settings(def) {
      const data = typeof def === 'function' ? def : def?.data
      if (typeof data !== 'function') throw new TypeError('dshGo.settings: pass (scope, emit) => cancel or { data }')
      const dispose = addFeedSource(regs.settings, 'settings.items', { data })
      undeclared('settings', 'settings.items')
      return dispose
    },
    sessionBadge(id, def) {
      if (typeof id !== 'string' || !ID.test(id)) throw new TypeError(`dshGo.sessionBadge: id must match ${ID}`)
      const data = typeof def === 'function' ? def : def?.data
      if (typeof data !== 'function') throw new TypeError('dshGo.sessionBadge: pass (scope, emit) => cancel or { data }')
      const dispose = addFeedSource(regs.sessionBadges, id, { data })
      undeclared('sessionBadges', id)
      return dispose
    },
    turnNote(id, def) {
      if (typeof id !== 'string' || !ID.test(id)) throw new TypeError(`dshGo.turnNote: id must match ${ID}`)
      const data = typeof def === 'function' ? def : def?.data
      if (typeof data !== 'function') throw new TypeError('dshGo.turnNote: pass (scope, emit) => cancel or { data }')
      const dispose = addFeedSource(regs.notes, id, { data })
      undeclared('notes', id)
      return dispose
    },
    strip(id, def) {
      if (typeof id !== 'string' || !ID.test(id)) throw new TypeError(`dshGo.strips: id must match ${ID}`)
      const data = typeof def === 'function' ? def : def?.data
      if (typeof data !== 'function') throw new TypeError('dshGo.strip: pass (scope, emit) => cancel or { data }')
      const dispose = addFeedSource(regs.strips, id, { data })
      undeclared('strips', id)
      return dispose
    },
    mention(id, handler) {
      if (typeof id !== 'string' || !ID.test(id) || typeof handler !== 'function') throw new TypeError('dshGo.mention: id and handler are required')
      regs.mentions.set(id, handler)
      undeclared('mentions', id)
      return () => { if (regs.mentions.get(id) === handler) regs.mentions.delete(id) }
    },
    fence(id, handler) {
      if (typeof id !== 'string' || !ID.test(id) || typeof handler !== 'function') throw new TypeError('dshGo.fence: id and handler are required')
      regs.fences.set(id, handler)
      undeclared('fences', id)
      return () => { if (regs.fences.get(id) === handler) regs.fences.delete(id) }
    },
    onEvent(event, handler) {
      if (!LIFECYCLE_EVENTS.includes(event) || typeof handler !== 'function') throw new TypeError(`dshGo.onEvent: event must be one of ${LIFECYCLE_EVENTS.join(', ')}`)
      const existing = [...regs.events.values()].filter((e) => e.event === event).length
      if (existing >= LIMITS.eventListenersPerEvent) throw new RangeError(`at most ${LIMITS.eventListenersPerEvent} listeners per event`)
      const key = `${event}:${++eventSeq}`
      regs.events.set(key, { event, fn: handler })
      return () => regs.events.delete(key)
    },
    onBeforeSend(handler) {
      if (typeof handler !== 'function') throw new TypeError('dshGo.onBeforeSend: handler must be a function')
      regs.beforeSend = handler
      return () => { if (regs.beforeSend === handler) regs.beforeSend = undefined }
    },
    media(id, handler) {
      if (typeof id !== 'string' || !ID.test(id) || typeof handler !== 'function') throw new TypeError('invalid media registration')
      regs.media.set(id, handler)
      undeclared('media', id)
      return () => regs.media.delete(id)
    },
    micro(id, def) {
      if (typeof id !== 'string' || !ID.test(id) || typeof def?.data !== 'function') throw new TypeError('invalid micro registration')
      regs.micro.set(id, def)
      undeclared('micro', id)
      return () => regs.micro.delete(id)
    },
    onCapability(handler) {
      if (typeof handler !== 'function') throw new TypeError('invalid capability handler')
      regs.capability.set('events', handler)
      return () => regs.capability.delete('events')
    },
    on(id, handler) {
      if (typeof id !== 'string' || !ID.test(id)) throw new TypeError(`dshGo.handlers: id must match ${ID}`)
      if (typeof handler !== 'function') throw new TypeError('dshGo.on: handler must be a function')
      regs.handlers.set(id, handler)
      undeclared('handlers', id)
      return () => regs.handlers.delete(id)
    },
    refresh(id) {
      for (const feed of feeds) if (feed.id === id) feed.stale++
    },
    stageAttachment(spec) {
      if (!parsed.capabilities?.includes('attach')) throw new Error('dshGo.stageAttachment: plugin must declare the attach capability')
      if (!isPlainObject(spec)) throw new TypeError('dshGo.stageAttachment: spec must be an object')
      if (typeof spec.name !== 'string') throw new TypeError('dshGo.stageAttachment: name must be a string')
      const name = truncateChars(cleanLine(spec.name.split(/[\\/]/).at(-1) ?? '').replace(/[\u0000-\u001f\u007f]/g, ''), LIMITS.attachmentNameChars)
      if (!name) throw new TypeError('dshGo.stageAttachment: name is empty')
      if (!(spec.body instanceof Uint8Array)) throw new TypeError('dshGo.stageAttachment: body must be a Uint8Array or Buffer')
      const bytes = spec.body.byteLength
      if (bytes < 1 || bytes > LIMITS.attachmentBytes) throw new RangeError(`dshGo.stageAttachment: body must be 1..${LIMITS.attachmentBytes} bytes`)
      const mediaType = spec.mediaType === undefined ? 'application/octet-stream' : spec.mediaType
      if (typeof mediaType !== 'string' || !MIME.test(mediaType)) throw new TypeError('dshGo.stageAttachment: invalid mediaType')
      if (staged.size >= LIMITS.attachmentPerPlugin) throw new Error(`dshGo.stageAttachment: at most ${LIMITS.attachmentPerPlugin} staged attachments per plugin`)
      const token = randomBytes(24).toString('base64url')
      const src = `stage:${token}`
      staged.set(src, { name, mediaType, body: new Uint8Array(spec.body), bytes })
      return src
    },
    mcpServer(id, spec) {
      const safeId = typeof id === 'string' && MCP_ID.test(id) ? id : 'invalid'
      const reject = (reason, message) => {
        runtimeIssues.set(`mcpServer:${safeId}:${reason}`, { path: `/runtime/mcpServer/${safeId}`, code: 'invalid-field', severity: 'warn', message })
        return () => {}
      }
      if (typeof id !== 'string' || !MCP_ID.test(id)) return reject('id', `mcpServer id must match ${MCP_ID}`)
      if (!isPlainObject(spec)) return reject('spec', 'mcpServer spec must be an object')
      if (spec.env !== undefined) return reject('env', 'mcpServer spec.env is forbidden')
      if (typeof spec.name !== 'string' || !MCP_ID.test(spec.name)) return reject('name', `mcpServer name must match ${MCP_ID}`)
      if (RESERVED_MCP_NAMES.has(spec.name.toLowerCase())) return reject('reserved', `mcpServer name ${spec.name} is reserved`)
      const command = spec.command === undefined ? process.execPath : spec.command
      if (command !== process.execPath) return reject('command', 'mcpServer command must be process.execPath')
      if (!Array.isArray(spec.args) || spec.args.length === 0 || spec.args.some((a) => typeof a !== 'string' || a.includes('\0'))) {
        return reject('args', 'mcpServer args must be a non-empty array of strings')
      }
      const script = resolvePackageScript(dir, spec.args[0])
      if (script === undefined) return reject('entry', 'mcpServer args[0] must resolve to a file inside the plugin package')
      if (spec.capability !== undefined) {
        if (typeof spec.capability !== 'string' || !FEATURES.includes(spec.capability)) {
          return reject('capability', `unknown mcpServer capability ${String(spec.capability).slice(0, 40)}`)
        }
        if (!parsed.capabilities?.includes(spec.capability)) {
          return reject('capability', `mcpServer("${id}") requires declared capability ${spec.capability}`)
        }
      }
      if (spec.available !== undefined && typeof spec.available !== 'function') {
        return reject('available', 'mcpServer available must be a function')
      }
      const token = {}
      regs.mcpServers.set(id, {
        token,
        def: {
          name: spec.name,
          command,
          args: [script, ...spec.args.slice(1)],
          trusted: false,
          capability: spec.capability,
          available: spec.available,
        },
      })
      const dispose = () => {
        if (regs.mcpServers.get(id)?.token === token) regs.mcpServers.delete(id)
      }
      disposers.push(dispose)
      return dispose
    },
    readPickedFile() {
      throw new HostError(409, 'unsupported', 'selected-file byte delivery requires the production bridge upload routes')
    },
    get storage() {
      return storage
    },
  }

  const has = (name) => (name === 'dshGo' ? options.bridge !== false : name in services)

  /** A minimal cordis-like context. */
  function makeCtx(extra = {}) {
    const ctx = {
      ...services,
      ...extra,
      get: (name) => (name === 'dshGo' && options.bridge !== false ? dshGo : services[name]),
      inject(deps, callback) {
        const names = Array.isArray(deps) ? deps : Object.keys(deps ?? {})
        const missing = names.filter((n) => !has(n))
        if (missing.length > 0) {
          pending.push({ missing, callback })
          return () => {}
        }
        const child = makeCtx(names.includes('dshGo') ? { dshGo } : {})
        callback(child)
        return () => {}
      },
      on(name, fn) {
        const set = listeners.get(name) ?? new Set()
        set.add(fn)
        listeners.set(name, set)
        const dispose = () => set.delete(fn)
        disposers.push(dispose)
        return dispose
      },
      effect(fn) {
        const dispose = fn()
        if (typeof dispose === 'function') disposers.push(dispose)
        return dispose
      },
      logger: {
        info: (...a) => logs.push(['info', ...a]),
        warn: (...a) => logs.push(['warn', ...a]),
        error: (...a) => logs.push(['error', ...a]),
        debug: (...a) => logs.push(['debug', ...a]),
      },
    }
    return ctx
  }

  const ctx = makeCtx()

  function live() {
    const mapData = (m) => new Map([...m].map(([id, r]) => [id, { data: typeof r.data === 'function' }]))
    return {
      panels: mapData(regs.panels),
      overviewCards: mapData(regs.overviewCards),
      docks: mapData(regs.docks),
      canvases: mapData(regs.canvases),
      strips: new Set(regs.strips.keys()),
      notes: new Set(regs.notes.keys()),
      sessionBadges: new Set(regs.sessionBadges.keys()),
      mentions: new Set(regs.mentions.keys()),
      fences: new Set(regs.fences.keys()),
      settings: regs.settings.has('settings.items'),
      handlers: new Set(regs.handlers.keys()),
      degraded: false,
      runtimeIssues: [...runtimeIssues.values()],
    }
  }

  const surfaceItem = (surface, id) => parsed.items[SURFACE_OF[surface]]?.find((x) => x.id === id)

  function findSurface(id) {
    for (const surface of Object.keys(SURFACE_OF)) {
      if (surface === 'panel' || surface === 'canvas') continue
      if (surfaceItem(surface, id)) return surface
    }
    if (surfaceItem('panel', id)) return 'panel'
    if (surfaceItem('canvas', id)) return 'canvas'
    return undefined
  }

  const viewIds = () => new Set([
    ...parsed.items.panels.map((p) => p.id),
    ...(parsed.items['overview.cards'] ?? []).map((p) => p.id),
    ...(parsed.items['composer.docks'] ?? []).map((p) => p.id),
  ])

  const canvasMeta = () => {
    const canvases = new Set((parsed.items.canvases ?? []).map((c) => c.id))
    const canvasFallbacks = new Map()
    for (const c of parsed.items.canvases ?? []) if (c.fallbackPanel !== undefined) canvasFallbacks.set(c.id, c.fallbackPanel)
    return { canvases, canvasFallbacks }
  }

  const withTimeout = (promise, ms, what) => new Promise((ok, fail) => {
    const timer = setTimeout(() => fail(new HostError(504, 'timeout', `${what} took longer than ${ms} ms`)), ms)
    timer.unref?.()
    Promise.resolve(promise).then((v) => { clearTimeout(timer); ok(v) }, (e) => { clearTimeout(timer); fail(e) })
  })

  const pendings = new Map()
  let pendingSeq = 0

  /**
   * A deferred result (protocol §4.7) like the bridge runs it: the invoke answers at once with
   * `pending`; `settled` resolves with { t: 'done', effects, issues } or { t: 'void', reason }.
   * Only insert / copy / toast / patch / attach are allowed in the result; the work gets an AbortSignal
   * that fires on timeout or cancel.
   */
  function startPending(id, deferred, panels, source) {
    if (!deferred.ok) {
      violations.push({ id, issues: deferred.issues })
      return { effects: [], issues: deferred.issues }
    }
    const active = [...pendings.values()].length
    if (active >= LIMITS.pendingPerPlugin) throw new HostError(429, 'too-many-pending', `at most ${LIMITS.pendingPerPlugin} pending results per plugin`)
    const controller = new AbortController()
    const pid = `p${++pendingSeq}`
    let settle
    const settled = new Promise((resolve) => { settle = resolve })
    const entry = { id: pid, done: false, controller }
    const finish = (msg, abort = true) => {
      if (entry.done) return
      entry.done = true
      clearTimeout(entry.timer)
      pendings.delete(pid)
      if (abort) controller.abort()
      settle(msg)
    }
    entry.cancel = () => finish({ t: 'void', reason: 'cancelled' })
    entry.timer = setTimeout(() => finish({ t: 'void', reason: 'timeout' }), deferred.timeoutMs)
    pendings.set(pid, entry)
    let work
    try {
      work = Promise.resolve(typeof deferred.work === 'function' ? deferred.work(controller.signal) : deferred.work)
    } catch (error) {
      work = Promise.reject(error)
    }
    const { canvases, canvasFallbacks } = canvasMeta()
    work.then((value) => {
      if (entry.done) return
      const norm = normalizeEffects(value, { panels, canvases, canvasFallbacks, source, deferred: true, capabilities: { declared: parsed.capabilities ?? [], features: caps.features ?? [], media: (parsed.items.media ?? []).map(x => x.id), overlays: (parsed.items.overlays ?? []).map(x => x.id) } })
      if (norm.violation) violations.push({ id, issues: norm.issues })
      finish({ t: 'done', effects: norm.effects, ...(norm.issues.length > 0 ? { issues: norm.issues } : {}) }, false)
    }, (error) => {
      if (entry.done) return
      violations.push({ id, error })
      finish({ t: 'void', reason: 'error' })
    })
    const pending = { id: pid, timeoutMs: deferred.timeoutMs }
    if (deferred.label !== undefined) pending.label = deferred.label
    return { effects: [], issues: deferred.issues, pending, settled, cancel: entry.cancel }
  }

  return {
    ctx,
    dshGo,
    parsed,
    caps,
    logs,
    violations,
    /** Callbacks waiting for services the host does not provide. */
    pending,
    /** What the host half registered: ids by kind (for checkManifest's `handlers` etc.). */
    registrations() {
      const dataIds = (m) => [...m].filter(([, r]) => typeof r.data === 'function').map(([id]) => id)
      return {
        panels: [...regs.panels.keys()],
        strips: [...regs.strips.keys()],
        notes: [...regs.notes.keys()],
        handlers: [...regs.handlers.keys()],
        dataPanels: [...dataIds(regs.panels), ...dataIds(regs.overviewCards), ...dataIds(regs.docks), ...dataIds(regs.canvases)],
        overviewCards: [...regs.overviewCards.keys()],
        docks: [...regs.docks.keys()],
        canvases: [...regs.canvases.keys()],
        sessionBadges: [...regs.sessionBadges.keys()],
        mentions: [...regs.mentions.keys()],
        fences: [...regs.fences.keys()],
        settings: regs.settings.has('settings.items'),
      }
    },
    /** Active stdio MCP servers registered via ctx.dshGo.mcpServer (env-free, trusted: false). */
    mcpServers() {
      const out = []
      const seen = new Set()
      for (const [id, { def }] of regs.mcpServers) {
        if (def.capability !== undefined && !parsed.capabilities?.includes(def.capability)) continue
        if (def.available !== undefined) {
          let ok = false
          try { ok = def.available() !== false } catch { ok = false }
          if (!ok) continue
        }
        if (seen.has(def.name)) continue
        seen.add(def.name)
        out.push({ pkg: parsed.pkg, id, name: def.name, command: def.command, args: [...def.args], trusted: false })
      }
      return out
    },
    /** The plugin's row in GET /dsh-go/v1/contributions for `caps`. */
    contributions(capsOverride = {}) {
      const c = { ...caps, ...capsOverride }
      return renderPlugin(parsed, { versions: [c.protocol ?? PROTOCOL], app: c.app, locale: c.locale, surfaces: c.surfaces, features: c.features }, live())
    },
    /**
     * POST /dsh-go/v1/invoke. Resolves { effects, issues } like the bridge; rejects with
     * { status, code } where the bridge would answer an error.
     */
    async invoke(id, request = {}) {
      const surface = request.surface ?? findSurface(id)
      if (surface === undefined) throw new HostError(404, 'not-found', `${parsed.pkg} declares no contribution ${id}`)
      const item = surfaceItem(surface, id)
      if (item === undefined) throw new HostError(404, 'not-found', `${parsed.pkg} declares no ${surface} ${id}`)
      if (!(item.requires ?? []).every(x => caps.features?.includes(x))) throw new HostError(409, 'unsupported', 'action requires capabilities')
      if (item.effect !== undefined) throw new HostError(409, 'no-handler', `${id} has a static effect; the app runs it without invoke`)
      let fn
      const viewKind = VIEW_REG_BY_SURFACE[surface]
      if (viewKind !== undefined && request.action !== undefined) fn = regs[viewKind].get(id)?.actions?.[request.action]
      fn ??= regs.handlers.get(id)
      if (typeof fn !== 'function') throw new HostError(409, 'no-handler', `no handler for ${id}${request.action ? `/${request.action}` : ''}`)
      const arg = { ...(request.scope ?? {}) }
      for (const k of (CONTEXT_FOR[surface] ?? []).filter((k) => parsed.wants.includes(k))) {
        if (typeof request.context?.[k] === 'string') arg[k] = request.context[k]
      }
      const event = { surface, id, locale: request.locale ?? caps.locale }
      if (request.action !== undefined) event.action = request.action
      if (request.value !== undefined) event.value = request.value
      let result
      try {
        result = await withTimeout(fn(arg, event), LIMITS.handlerTimeoutMs, `on(${id})`)
      } catch (error) {
        violations.push({ id, error })
        if (error instanceof HostError) throw error
        throw Object.assign(new HostError(500, 'plugin-error', `handler failed: ${error?.message ?? error}`), { cause: error })
      }
      const panels = viewIds()
      const { canvases, canvasFallbacks } = canvasMeta()
      const source = viewKind !== undefined ? id : undefined
      const deferred = splitPending(result)
      if (deferred !== undefined) return startPending(id, deferred, panels, source)
      const norm = normalizeEffects(result, {
        panels,
        canvases,
        canvasFallbacks,
        source,
        userGesture: request.userGesture === true,
        promptResult: request.promptResult === true,
        capabilities: { declared: parsed.capabilities ?? [], features: caps.features ?? [], media: (parsed.items.media ?? []).map(x => x.id), overlays: (parsed.items.overlays ?? []).map(x => x.id) },
      })
      if (norm.violation) violations.push({ id, issues: norm.issues })
      return { effects: norm.effects, issues: norm.issues }
    },
    /** POST /dsh-go/v1/mentions/query against this plugin's declared composer.mentions. */
    async queryMentions(query, { prefix, scope = {}, locale } = {}) {
      const items = []
      for (const it of parsed.items['composer.mentions'] ?? []) {
        if (prefix !== undefined && it.prefix !== prefix) continue
        if (!matchesBackend(it.backends, scope.backend)) continue
        const fn = regs.mentions.get(it.id)
        if (typeof fn !== 'function') continue
        const raw = await withTimeout(fn(query, { ...scope }, { surface: 'composer.mentions', id: it.id, prefix: it.prefix, locale: locale ?? caps.locale, signal: new AbortController().signal }), LIMITS.mentionTimeoutMs, `mention(${it.id})`)
        if (!Array.isArray(raw)) throw new HostError(500, 'plugin-error', `mention(${it.id}) must return an array`)
        for (const entry of raw.slice(0, LIMITS.mentionItemsPerSource)) {
          if (!isPlainObject(entry) || typeof entry.label !== 'string' || typeof entry.insertText !== 'string') continue
          const label = cleanLine(entry.label)
          const insertText = cleanBlock(entry.insertText)
          if (!label || !insertText || chars(insertText) > LIMITS.mentionInsertChars) continue
          const clean = {
            pkg: parsed.pkg,
            id: it.id,
            prefix: it.prefix,
            label: chars(label) > LIMITS.textChars.mentionItemLabel ? truncateChars(label, LIMITS.textChars.mentionItemLabel) : label,
            insertText,
          }
          if (typeof entry.detail === 'string') {
            const detail = cleanLine(entry.detail)
            if (detail) clean.detail = chars(detail) > LIMITS.textChars.mentionDetail ? truncateChars(detail, LIMITS.textChars.mentionDetail) : detail
          }
          if (typeof entry.icon === 'string' && ICON.test(entry.icon)) clean.icon = entry.icon
          items.push(clean)
        }
      }
      return { items }
    },
    /** POST /dsh-go/v1/fence/render against one declared message.fences renderer. */
    async renderFence(id, { language, content }, scope = {}, { locale } = {}) {
      const item = parsed.items['message.fences']?.find((f) => f.id === id)
      if (!item || !item.languages.includes(language)) throw new HostError(404, 'not-found', `${parsed.pkg} declares no fence ${id} for ${language}`)
      if (utf8Bytes(content) > LIMITS.fenceContentBytes) throw new HostError(413, 'too-large', `fence content exceeds ${LIMITS.fenceContentBytes} bytes`)
      const fn = regs.fences.get(id)
      if (typeof fn !== 'function') throw new HostError(409, 'no-handler', `no fence("${id}") registration`)
      const result = await withTimeout(fn({ language, content }, { ...scope }, { surface: 'message.fences', id, locale: locale ?? caps.locale, signal: new AbortController().signal }), LIMITS.fenceTimeoutMs, `fence(${id})`)
      const rawView = isPlainObject(result) && isPlainObject(result.view) ? result.view : result
      const viewJson = isPlainObject(rawView) ? toJson(rawView) : undefined
      if (viewJson === undefined || viewJson.bytes > LIMITS.fenceBytes) throw new HostError(500, 'invalid-view', `fence(${id}) returned an invalid or oversized view`)
      const data = isPlainObject(result) && result.view !== undefined && isPlainObject(result.data) ? withoutNulls(toJson(result.data).value) : null
      return { view: viewJson.value, data, stats: { bytes: viewJson.bytes, ...viewStats(viewJson.value) } }
    },
    /** POST /dsh-go/v1/hooks/before-send with 300ms fail-open timeout and slash-rewrite guard. */
    async beforeSend({ text, scope = {}, attachments = [], locale, timeoutMs = LIMITS.beforeSendTimeoutMs }) {
      if (!parsed.capabilities?.includes('before-send') || typeof regs.beforeSend !== 'function') return { allow: true }
      const originalStartsWithSlash = text.trimStart().startsWith('/')
      const controller = new AbortController()
      let res
      try {
        res = await withTimeout(regs.beforeSend({ text, scope: { ...scope }, attachments: attachments.map((a) => ({ ...a })), locale: locale ?? caps.locale }, { signal: controller.signal }), timeoutMs, 'onBeforeSend')
      } catch (error) {
        controller.abort()
        violations.push({ id: 'beforeSend', error })
        return error?.code === 'timeout' ? { allow: true, timedOut: [parsed.pkg] } : { allow: true }
      }
      if (res === undefined || res === null) return { allow: true }
      if (!isPlainObject(res) || typeof res.allow !== 'boolean') {
        violations.push({ id: 'beforeSend', error: new Error('invalid beforeSend result') })
        return { allow: true }
      }
      const out = { allow: res.allow }
      if (res.modifiedText !== undefined) {
        const cleaned = typeof res.modifiedText === 'string' ? cleanBlock(res.modifiedText) : ''
        if (!cleaned || utf8Bytes(cleaned) > LIMITS.beforeSendTextBytes || (!originalStartsWithSlash && cleaned.trimStart().startsWith('/'))) {
          violations.push({ id: 'beforeSend', error: new Error('invalid beforeSend modifiedText') })
          return { allow: true }
        }
        out.modifiedText = cleaned
      }
      if (typeof res.warning === 'string' && cleanLine(res.warning)) out.warning = truncateChars(cleanLine(res.warning), LIMITS.beforeSendWarningChars)
      if (typeof res.confirmPrompt === 'string' && cleanLine(res.confirmPrompt)) out.confirmPrompt = truncateChars(cleanLine(res.confirmPrompt), LIMITS.beforeSendConfirmChars)
      return out
    },
    /** Dispatches one read-only NA v1.5 lifecycle event to matching ctx.dshGo.onEvent listeners. */
    async triggerLifecycleEvent(event, payload = {}) {
      if (!LIFECYCLE_EVENTS.includes(event)) throw new TypeError(`unknown lifecycle event ${event}`)
      if (!parsed.capabilities?.includes('hooks')) return
      const full = { ...payload, type: event, scope: payload.scope ? { ...payload.scope } : {}, at: payload.at ?? Date.now() }
      for (const { event: name, fn } of regs.events.values()) {
        if (name !== event) continue
        await withTimeout(fn(full, { signal: new AbortController().signal }), LIMITS.eventTimeoutMs, `onEvent(${event})`)
      }
    },
    /** Inspects bytes staged by ctx.dshGo.stageAttachment(spec). */
    stagedAttachment(src) {
      return staged.get(src)
    },
    // Direct callback probes, not HTTP authorization/lease or scheduling simulations.
    async media(id, scope = {}, options = {}) {
      const fn = regs.media.get(id)
      if (!parsed.capabilities?.includes('audio') || !(parsed.items.media ?? []).some(x => x.id === id) || !fn) throw new HostError(404, 'not-found', 'no media')
      const result = await withTimeout(fn({ ...scope }, { locale: caps.locale, signal: new AbortController().signal, ...options }), CAP_LIMITS.mediaMs, 'media')
      if (!(result?.body instanceof Uint8Array) || !AUDIO_TYPES.has(result.contentType) || result.body.byteLength < 1 || result.body.byteLength > CAP_LIMITS.mediaBytes) throw new HostError(502, 'invalid-media', 'invalid audio result')
      return result
    },
    subscribeMicro(id, scope = {}) {
      const def = regs.micro.get(id)
      if (!caps.features?.includes('micro') || !parsed.capabilities?.includes('micro') || !(parsed.items.micro ?? []).some(x => x.id === id) || !def) throw new HostError(404, 'not-found', 'no micro')
      let closed = false, cancel
      const feed = { id, scope, data: undefined, history: [], errors: [], stale: 0, settled: Promise.resolve(), stop() { if (closed) return; closed = true; if (cancel) runCleanup(cancel, failed) } }
      const failed = recordFailure(feed)
      const emit = value => { if (closed) return; const model = microModel(value); if (!model) { feed.errors.push('invalid micro model'); return } feed.data = model; feed.history.push(model) }
      feed.settled = new Promise(resolve => resolve(def.data({ ...scope }, emit, { protocol: 1, locale: caps.locale }))).then(fn => {
        if (typeof fn !== 'function') return
        if (closed) runCleanup(fn, failed)
        else cancel = fn
      }).catch(failed)
      feeds.add(feed)
      return feed
    },
    async capabilityEvent(scope, event) {
      // Explicit test injection only; callback returns never become effects.
      // This probe has no lease lifecycle; its standalone signal does not model terminal revocation.
      await regs.capability.get('events')?.({ ...scope }, { signal: new AbortController().signal, ...event })
    },
    /** Deferred results still running (each settles once: done, timeout, cancelled or error). */
    pendings,
    /** GET /dsh-go/v1/views/<pkg>/<id>: the view your panel / overviewCard / dock returns for `scope`, with stats. */
    async view(id, scope = {}, capsOverride = {}) {
      let item = parsed.items.panels.find((p) => p.id === id)
      let reg = regs.panels.get(id)
      let maxBytes = LIMITS.viewBytes
      if (item === undefined) {
        item = parsed.items['overview.cards']?.find((p) => p.id === id)
        if (item !== undefined) { reg = regs.overviewCards.get(id); maxBytes = LIMITS.cardBytes }
      }
      if (item === undefined) {
        item = parsed.items['composer.docks']?.find((p) => p.id === id)
        if (item !== undefined) { reg = regs.docks.get(id); maxBytes = LIMITS.dockBytes }
      }
      if (item === undefined) throw new HostError(404, 'not-found', `${parsed.pkg} declares no view ${id}`)
      let view
      if (reg !== undefined) {
        view = typeof reg.view === 'function' ? await withTimeout(reg.view({ ...scope }, { ...caps, ...capsOverride }), LIMITS.viewTimeoutMs, `view(${id})`) : reg.view
      } else if (item.viewFile !== undefined) {
        view = JSON.parse(readFileSync(item.viewFile, 'utf8'))
      } else {
        throw new HostError(409, 'no-handler', `${parsed.pkg} has neither registration nor static view for ${id}`)
      }
      const json = isPlainObject(view) ? toJson(view) : undefined
      if (json === undefined) throw new HostError(500, 'invalid-view', `view(${id}) is not a JSON object`)
      if (json.bytes > maxBytes) throw new HostError(500, 'invalid-view', `view(${id}) exceeds ${maxBytes} bytes`)
      return { view: json.value, stats: { bytes: json.bytes, ...viewStats(json.value) }, source: reg !== undefined ? 'registered' : 'file' }
    },
    /**
     * Start the data function of a panel, strip, turn note, session badge, overview card, dock,
     * canvas or settings feed for `scope`. Removing or replacing the registration stops the feed.
     */
    subscribe(id, scope = {}) {
      const kind = id === 'settings.items' ? 'settings.items' : parsed.ids.get(id)
      const reg = {
        'composer.strip': regs.strips,
        'turn.note': regs.notes,
        panels: regs.panels,
        'drawer.sessionBadge': regs.sessionBadges,
        'overview.cards': regs.overviewCards,
        'composer.docks': regs.docks,
        canvases: regs.canvases,
        'settings.items': regs.settings,
      }[kind]?.get(id)
      const dataFn = reg?.data
      let stopped = false
      let cancel
      const feed = {
        id, scope, data: undefined, history: [], stale: 0, errors: [], settled: Promise.resolve(),
        stop: () => {
          stopped = true
          const fn = cancel
          cancel = undefined
          if (typeof fn === 'function') runCleanup(fn, failed)
        },
      }
      const failed = recordFailure(feed)
      if (typeof dataFn !== 'function') {
        feed.data = null
        return feed
      }
      const settingsIds = new Set((parsed.items['settings.items'] ?? []).map((x) => x.id))
      const emit = (d) => {
        if (stopped) return
        let value
        if (kind === 'composer.strip') {
          value = stripValue(d)
          if (value === undefined) return feed.errors.push(`strip(${id}) emitted a non-object`)
        } else if (kind === 'turn.note') {
          value = sanitizeNotes(d)
          if (value === undefined) return feed.errors.push(`turnNote(${id}) emitted a non-object`)
        } else if (kind === 'drawer.sessionBadge') {
          value = sanitizeSessionBadges(d)
          if (value === undefined) return feed.errors.push(`sessionBadge(${id}) emitted invalid data`)
        } else if (kind === 'settings.items') {
          value = sanitizeSettingsState(d, settingsIds)
          if (value === undefined) return feed.errors.push('settings emitted invalid data')
        } else {
          if (d !== null && !isPlainObject(d)) return feed.errors.push(`data(${id}) emitted a non-object`)
          const json = toJson(d)
          if (json === undefined) return feed.errors.push(`data(${id}) emitted a value that is not JSON`)
          if (json.bytes > LIMITS.dataBytes) return feed.errors.push(`data(${id}) is ${json.bytes} bytes (max ${LIMITS.dataBytes})`)
          value = json.value === null ? null : withoutNulls(json.value)
        }
        feed.data = value
        feed.history.push(value)
      }
      try {
        const result = dataFn({ ...scope }, emit, { protocol: caps.protocol, locale: caps.locale })
        if (typeof result === 'function') cancel = result
        // A cleanup that arrives after stop() still has to run.
        else feed.settled = Promise.resolve(result).then((fn) => {
          if (typeof fn !== 'function') return
          if (stopped) runCleanup(fn, failed)
          else cancel = fn
        }).catch(failed)
      } catch (error) {
        failed(error)
      }
      feeds.add(feed)
      return feed
    },
    /** Fire a host event to the plugin's ctx.on listeners, e.g. emitEvent('session/event', session, event). */
    emitEvent(name, ...args) {
      for (const fn of listeners.get(name) ?? []) fn(...args)
    },
    /** Run the plugin's effect disposers. */
    dispose() {
      for (const p of [...pendings.values()]) p.cancel()
      for (const feed of feeds) feed.stop()
      while (disposers.length > 0) disposers.pop()()
    },
  }
}

export { HostError }
