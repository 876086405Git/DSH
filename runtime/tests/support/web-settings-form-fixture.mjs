// Load the real 0.3 SettingsFormModel from the shipped primitives bundle.
// The observable snapshot store is a boundary adapter: no form save, draft,
// credential, or validation algorithm is copied into this fixture.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { runInNewContext } from 'node:vm';

export function createSnapshotStore(initial) {
  let current = initial;
  const listeners = new Set();
  return {
    getSnapshot: () => current,
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    set(next) {
      if (Object.is(current, next)) return;
      current = next;
      for (const listener of listeners) listener();
    },
  };
}

export function settingsFormFixture(packages) {
  const filename = join(packages, 'dsh-client-ui-primitives/lib/client.js');
  const source = readFileSync(filename, 'utf8');
  const start = 'function settingsNumberField(field)';
  const end = 'var ShikiError=class';
  const left = source.indexOf(start);
  const right = source.indexOf(end, left);
  assert(left >= 0 && right > left, 'expected 0.3 form model module');
  assert.equal(source.indexOf(start, left + start.length), -1, 'unique form module start');
  assert.equal(source.indexOf(end, right + end.length), -1, 'unique following module');
  const store = { createSnapshotStore };
  const forms = runInNewContext(source.slice(left, right)
    + ';({ SettingsFormModel, settingsTextField, settingsNumberField })',
    { _deepseek_ai_dsh_client_store: store }, { filename });
  return { ...forms, store };
}
