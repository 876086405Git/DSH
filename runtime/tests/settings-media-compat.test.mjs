// Read the actual published module metadata; this does not render a browser.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import test from 'node:test';
import vm from 'node:vm';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;

test('settings root emits its narrow layout with a classic max-width query', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的引擎',
}, async () => {
  const registrations = [];
  const filename = join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-client-ui-settings-general/lib/client.js');
  vm.runInNewContext(await readFile(filename, 'utf8'), {
    window: { __ModuleLoader__: { load(record) { registrations.push(record); } } },
  }, { filename, timeout: 3000 });
  const record = registrations.find(row => row.id === '@deepseek-ai/dsh-client-ui-settings-general');
  const css = record.meta().stylesheets['src/client/SettingsRoot.module.css'].text({
    asset() { throw new Error('unexpected asset in settings root CSS'); },
  });
  assert.match(css, /@media\s*\(max-width:\s*767px\)/);
  assert.doesNotMatch(css, /@media\s*\(width\s*<=\s*767px\)/);
  // The normal narrow layout still excludes desktop titlebars and keeps the
  // three rows and horizontally scrollable navigation from the source CSS.
  const narrow = css.slice(css.indexOf('@media (max-width:767px)'));
  assert.match(narrow, /html:not\(\[data-windows-titlebar\]\):not\(\[data-platform=darwin\]\)/);
  assert.match(narrow, /grid-template:[^;}]*minmax\(0,1fr\)\/minmax\(0,1fr\) auto/);
  assert.match(narrow, /overflow:auto hidden|overflow-x:auto/);
});
