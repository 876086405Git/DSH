import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const fixture = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const tag = '<script nonce="n0nce">';
const start = fixture.page.lastIndexOf(tag) + tag.length;
const end = fixture.page.lastIndexOf('</script></body>');
const context = {
  document: { getElementById: () => ({ addEventListener() {} }) },
  setTimeout,
  clearTimeout,
  customElements: { get: () => true },
  IntersectionObserver: class {},
};
context.window = context;
vm.createContext(context);
const run = code => vm.runInContext(code, context);
run(fixture.page.slice(start, end));
for (const command of fixture.current) run(command);
assert.equal(context.getPersonaAvatarPath('current'), 'green');
for (const command of fixture.previous) {
  run(command);
  assert.equal(context.getPersonaAvatarPath('current'), 'green');
}
run(fixture.clear);
assert.equal(context.getPersonaAvatarPath('current'), null);

// Drop a persona while this document stays open. A late picture cannot
// populate its next appearance, even when it returns under the same id.
const p = { id: 'p', name: 'P', hasAvatar: true };
const q = { id: 'q', name: 'Q', hasAvatar: true };
context.dsh.setPersonas({ list: [p, q], current: 'p' });
context.dsh.setPersonaAvatar('p', 'kept');
context.dsh.setPersonaAvatar('q', 'retired');
context.dsh.setPersonas({ list: [p], current: 'p' });
context.dsh.setPersonaAvatar('q', 'late');
context.dsh.setPersonas({ list: [p, q], current: 'q' });
assert.equal(context.getPersonaAvatarPath('current'), null);
assert.equal(context.getPersonaAvatarPath('p'), 'kept');
context.dsh.setPersonaAvatar('q', 'fresh');
assert.equal(context.getPersonaAvatarPath('current'), 'fresh');

// The intermediate removal may have failed to reach this page. The next
// accepted roster is authoritative even before any separate picture write.
context.dsh.setPersonas({ list: [p, { id: 'q', name: 'Q' }], current: 'q' });
assert.equal(context.getPersonaAvatarPath('current'), null);
context.dsh.setPersonaAvatar('q', 'retired');
assert.equal(context.getPersonaAvatarPath('current'), null);
