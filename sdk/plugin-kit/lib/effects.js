// Effect constructors for handler results (native-plugins-protocol.md §5).
// Handlers may also return the shorthand ({ insert: '…' }); these exist for
// readability and types. The app runs effects only within 3 s of the tap.

/** Put text into the composer at the cursor (1–2000 characters). Never sends. */
export const insert = (text) => ({ type: 'insert', text })
/** Run a slash command in the current chat: command('compact'), command('goal', 'ship it'). */
export const command = (name, args) => (args === undefined ? { type: 'command', name } : { type: 'command', name, args })
/** Open an app page id (feature catalog), `panel:<id>` or `canvas:<id>`, optionally with structured params. */
export const open = (page, params) => (params === undefined ? { type: 'open', page } : { type: 'open', page, params })
/** Open one of this plugin's panels, optionally with scalar params. */
export const openPanel = (id, params) => open(`panel:${id}`, params)
/** Open one of this plugin's offline canvases (falls back to fallbackPanel on older apps). */
export const openCanvas = (id, params) => open(`canvas:${id}`, params)
/** Open an https URL in the browser after the person confirms. */
export const link = (url) => ({ type: 'link', url })
/** One-line notice (≤ 40 characters). */
export const toast = (text) => ({ type: 'toast', text })
/** Copy text to the clipboard (1–8000 characters). */
export const copy = (text) => ({ type: 'copy', text })
/** Re-fetch a panel's view (default: the panel the tap came from). */
export const refresh = (id) => (id === undefined ? { type: 'refresh' } : { type: 'refresh', id })
/** Merge into a panel's data now (JSON Merge Patch, ≤ 16 KiB). */
export const patch = (data, id) => (id === undefined ? { type: 'patch', data } : { type: 'patch', data, id })

/** System file chooser after a direct tap; callback receives event.value { status, files }. */
export const pickFile = (action, { maxFiles = 1 } = {}) => ({ type: 'pickFile', action, maxFiles })
/** System gallery chooser; the same read-only snapshot and callback lifetime as pickFile. */
export const pickImage = (action, { maxFiles = 1 } = {}) => ({ type: 'pickImage', action, maxFiles })
/** Open an app-owned host-root UI flow (authorize, terminal or settings) after a direct tap. */
export const hostRoot = (op) => ({ type: 'hostRoot', op })
/** Attach a declared asset (`asset:<path>`) or staged buffer (`stage:<token>`) to the composer draft. Never sends. */
export const attach = (src, name, mediaType) => (mediaType === undefined ? { type: 'attach', src, name } : { type: 'attach', src, name, mediaType })
/** Collect 1–3 lightweight inputs after a direct tap and continue via invoke(action) with promptId. */
export const prompt = ({ action, title, fields, description, submitLabel }) => ({
  type: 'prompt',
  action,
  title,
  fields,
  ...(description === undefined ? {} : { description }),
  ...(submitLabel === undefined ? {} : { submitLabel }),
})

/**
 * A deferred result (protocol §4.7): the tap answers at once (the app shows a
 * pending state with `label`), `work` finishes later, within `timeoutMs`
 * (1–60 s, default 30 s). `work` gets an AbortSignal that fires when the person
 * cancels, time runs out or the app disconnects. Its result may only carry
 * insert, copy, toast and patch. At most 2 pending per plugin.
 *
 *   ctx.dshGo.on('translate', (scope) => effects.deferred(async (signal) => ({ insert: await translate(scope.clipboard, signal) }), { label: '正在翻译' }))
 */
export const deferred = (work, { label, timeoutMs } = {}) => ({
  pending: label === undefined && timeoutMs === undefined ? true : { ...(label === undefined ? {} : { label }), ...(timeoutMs === undefined ? {} : { timeoutMs }) },
  result: work,
})
