// Type-level tests for NA v1.5 surfaces, effects, hooks, storage, themes and canvases.
import {
  effects,
  type Capability,
  type DshGoService,
  type Feature,
  type Manifest,
  type Surface,
  type InvokeEffect,
  type DeferredEffect,
} from '../../types/index.js'
import { createTestHost } from '../../types/testing.js'

const surface: Surface = 'composer.mentions'
void surface

const appFeature: Feature = 'prompt'
// @ts-expect-error prompt is a negotiated app feature, not a manifest capability
const notManifestCap: Capability = 'prompt'
void appFeature; void notManifestCap

const manifest: Manifest = {
  v: 1,
  wants: ['diff'],
  capabilities: ['canvas', 'hooks', 'before-send', 'attach'],
  contributes: {
    'settings.items': [{ id: 'auto', group: 'ai', kind: 'toggle', label: 'Auto', backends: ['*'] }],
    'chat.header.actions': [{ id: 'hdr', label: 'Run', icon: 'bolt', requires: ['prompt', 'open-params'] }],
    'composer.commands': [{ id: 'cmd', name: 'check', label: 'Check', description: 'Run check' }],
    'composer.mentions': [{ id: 'm1', prefix: 'issue', label: 'Issues' }],
    'message.fences': [{ id: 'f1', languages: ['sql-plan'], label: 'SQL' }],
    themes: [{ id: 'ocean', label: 'Ocean', extends: 'paper', seed: '#1E88E5', surface: { preset: 'glass' } }],
    canvases: [{ id: 'board', title: 'Board', root: 'canvas/board' }],
  },
}
void manifest

const e1: InvokeEffect = effects.open('terminal', { cwd: '/repo', initialInput: 'git status' })
const e2: InvokeEffect = effects.openCanvas('board', { zoom: 1 })
const e3: DeferredEffect = effects.attach('stage:abcdefghijklmnopqrstuvwxyz012345', 'a.txt', 'text/plain')
const e4: InvokeEffect = effects.prompt({
  action: 'save',
  title: 'Note',
  fields: [{ name: 'text', type: 'text', label: 'Body', required: true }],
})
// @ts-expect-error prompt is not a deferred effect
const badDeferredPrompt: DeferredEffect = e4
void e1; void e2; void e3; void e4; void badDeferredPrompt

declare const dshGo: DshGoService
dshGo.settings((_s, emit) => emit({ auto: { checked: true } }))
dshGo.sessionBadge('b', (_s, emit) => emit({ s1: { text: 'ok', tone: 'good' } }))
dshGo.overviewCard('ov', { view: { type: 'text', text: 'hi' } })
dshGo.dock('dk', { view: { type: 'text', text: 'hi' } })
dshGo.canvas('board', { data: (_s, emit) => emit({ a: 1 }), actions: { tap: () => ({ toast: 'ok' }) } })
dshGo.mention('m1', () => [{ label: '#1', insertText: '@issue:1 ' }])
dshGo.fence('f1', ({ content }) => ({ type: 'text', text: content }))
dshGo.onEvent('turn.completed', (payload) => { void payload.reason })
dshGo.onBeforeSend(({ text }) => ({ allow: true, modifiedText: text }))
const src: string = dshGo.stageAttachment({ name: 'a.txt', body: new Uint8Array([1]) })
void src
void dshGo.storage.session('s1').get('k')

const host = createTestHost({ pkg: { name: 'demo', version: '1.0.0', dshGo: manifest } })
void host.queryMentions('q').then((r) => r.items)
void host.renderFence('f1', { language: 'sql-plan', content: 'SELECT 1' })
void host.beforeSend({ text: 'hi' }).then((r) => r.allow)
void host.triggerLifecycleEvent('app.foreground')
