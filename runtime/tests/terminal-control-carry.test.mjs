import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createFixture } from '../tools/terminal-tail-fixture.mjs';

const prefix = process.env.DSH_PREFIX;
const title = '\x1b]0;' + 'x'.repeat(40);
const end = '\x1b\\';
const visible = 'visible';

// Identical ordinary title output must preserve the same following text,
// including when a chunk boundary also crosses the pending-control budget.
for (const [name, chunks] of [
  ['complete control in one chunk', [title + end + visible]],
  ['split terminator on entry to discard mode', [title + end[0], end[1] + visible]],
  ['split terminator after entering discard mode', [title, end[0], end[1] + visible]],
]) {
  test(`actual backend keeps text after ${name}`, async () => {
    const fixture = await createFixture(prefix, chunks, 32);
    try {
      const result = fixture.session.read({ count: 1 });
      assert.equal(result.text, visible);
      assert.equal(result.truncated, false);
    } finally {
      await fixture.close();
    }
  });
}
