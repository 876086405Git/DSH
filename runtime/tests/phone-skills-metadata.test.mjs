import test from 'node:test';
import assert from 'node:assert/strict';
import { indexText, selectSkills, skillContent } from
  '../../app/android/app/src/main/assets/phone/skills.mjs';

const body = '## Entry\nOpen the app.\n\n## Steps\nSearch and verify.';
const item = overrides => ({
  name: 'phone-search', display: 'Search', description: 'Search a list', whenToUse: 'Find an item',
  apps: ['example.shop'], state: 'trial', updatedAt: 1,
  body: '---\nname: phone-search\n---\n\n' + body + '\n', ...overrides,
});
const scripted = overrides => item({ hasScript: true,
  scriptParameters: [{ name: 'query', label: 'Search text' }], needsRelearn: false, ...overrides });
const state = catalog => ({ enabled: true, catalog,
  selected: new Set(selectSkills(catalog, 'search').map(skill => skill.name)) });
const rows = text => text.split('\n').filter(line => line.startsWith('{')).map(line => JSON.parse(line));

test('the model index names parameters and sends scripted skills to run', () => {
  const text = indexText(state([scripted()]));
  const [row] = rows(text);
  assert.equal(row.hasScript, true);
  assert.deepEqual(row.parameterNames, ['query']);
  assert.equal(row.needsRelearn, undefined);
  assert.match(row.description, /\[可直接回放\]/);
  assert.match(text, /用 run 的 skill 形式直接回放/);
  assert.match(text, /params 按所列参数名传值/);
  assert(!text.includes('Search text'));
});

test('full content adds only script metadata and keeps the complete original procedure', () => {
  const text = skillContent(scripted({ script: { steps: [{ text: 'NOT_MODEL_METADATA' }] } }));
  assert.match(text, /^## 可直接回放\n/);
  assert.match(text, /参数名：\["query"\]/);
  assert.match(text, /用 run 的 skill 形式直接回放/);
  assert(!text.includes('Search text'));
  assert(text.endsWith('\n\n' + body));
  assert(!text.includes('NOT_MODEL_METADATA'));
});

test('legacy entries keep their original body and have no scripted run guidance', () => {
  const skill = item(), text = indexText(state([skill])), [row] = rows(text);
  assert.equal(skillContent(skill), body);
  assert.equal(row.hasScript, undefined);
  assert.equal(row.parameterNames, undefined);
  assert.equal(row.needsRelearn, undefined);
  assert(!row.description.includes('[可直接回放]'));
  assert(!text.includes('params'));
});

test('a relearn marker is visible without changing selection or the original procedure', () => {
  const skill = scripted({ needsRelearn: true, state: 'active' });
  const [row] = rows(indexText(state([skill])));
  assert.equal(row.name, skill.name);
  assert.equal(row.needsRelearn, true);
  assert.match(row.description, /\[需重新学习\]/);
  assert.match(skillContent(skill), /需要重新学习：是/);
  assert(skillContent(skill).endsWith(body));
});

test('suspended scripts and scopes without phone access remain absent from the index', () => {
  const active = scripted(), suspended = scripted({ name: 'phone-stopped', state: 'suspended' });
  assert.deepEqual(rows(indexText(state([active, suspended]))).map(row => row.name), [active.name]);
  assert.equal(indexText({ ...state([active]), enabled: false }), '');
});

test('the index follows selection order and uses the first catalog row for each name', () => {
  const first = item({ display: 'First' });
  const second = item({ name: 'phone-notes', display: 'Notes' });
  const duplicate = item({ display: 'Later' });
  const catalog = [first, item({ name: 'phone-other' }), second, duplicate];
  const selected = new Set([second.name, first.name]);
  assert.deepEqual(rows(indexText({ enabled: true, catalog, selected })).map(row => row.display),
    ['Notes', 'First']);
});

test('ranking counts matching apps independently and repeated hint words only once', () => {
  const row = (name, description, apps = []) => item({ name, display: '', description, whenToUse: '', apps });
  const oneWord = row('phone-first', 'orbit');
  const twoWords = row('phone-second', 'compass lantern');
  const oneApp = row('phone-third', 'compass lantern', ['org.example.alpha']);
  const twoApps = row('phone-fourth', '', ['org.example.alpha', 'org.example.beta']);
  const catalog = [oneWord, twoApps, twoWords, oneApp];
  const hint = 'orbit orbit orbit compass lantern org.example.alpha org.example.beta';
  assert.deepEqual(selectSkills(catalog, hint), [twoApps, oneApp, twoWords, oneWord]);
});
