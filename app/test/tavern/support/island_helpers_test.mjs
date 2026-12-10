// Runs an island's own scripts (the bundled libraries and its story helpers,
// as tavernIslandDocument puts them in; tavern_islands_test.dart writes them
// to the file DSH_ISLAND_SCRIPTS names) on a bare global, and checks what a
// front end finds.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const scripts = JSON.parse(readFileSync(process.env.DSH_ISLAND_SCRIPTS, 'utf8'));

function island() {
  const posted = [];
  const window = {
    console,
    TavernIsland: { postMessage: (m) => posted.push(JSON.parse(m)) },
    // Enough of DOMParser for toastr's plain text.
    DOMParser: class {
      parseFromString(s) {
        return { body: { textContent: s.replace(/<[^>]*>/g, ''), querySelectorAll: () => [] } };
      }
    },
  };
  window.window = window;
  vm.createContext(window);
  for (const code of scripts) vm.runInContext(code, window);
  return { window, posted, run: (code) => vm.runInContext(code, window) };
}

/** [v] made of this realm's objects: the page's have their own prototypes. */
function plain(v) {
  return JSON.parse(JSON.stringify(v));
}

test('zod and YAML are there, and waitGlobalInitialized gives them', async () => {
  const { window, run } = island();
  assert.equal(typeof run("z.object({a: z.string().prefault('x')}).prefault({}).parse(undefined).a"), 'string');
  assert.deepEqual(plain(run("YAML.parse('a: [1]')").a), [1]);
  assert.equal(await run("waitGlobalInitialized('z')"), window.z);
  assert.equal(await run("waitGlobalInitialized('YAML')"), window.YAML);
  assert.equal(await run("waitGlobalInitialized('Mvu')"), window.Mvu);
  // Anything else waits until it is shared.
  const later = run("waitGlobalInitialized('Later')");
  run("initializeGlobal('Later', 7)");
  assert.equal(await later, 7);
});

for (const name of ['constructor', 'toString', 'hasOwnProperty']) {
  test('waitGlobalInitialized queues before sharing ' + name, async () => {
    const { run, window } = island();
    const key = JSON.stringify(name);
    run('var shared = {count: 1};');
    const outcomes = [];
    const done = run('waitGlobalInitialized(' + key + ')').then(
      (value) => outcomes.push({value}),
      (error) => outcomes.push({error}),
    );
    await Promise.resolve();
    assert.deepEqual(outcomes, []);
    assert.equal(run('initializeGlobal(' + key + ', shared)'), undefined);
    await done;
    assert.equal(outcomes.length, 1);
    assert.equal(outcomes[0].value, window.shared);
    assert.equal(window[name], window.shared);
    assert.equal(await run('waitGlobalInitialized(' + key + ')'), window.shared);
  });

  test('waitGlobalInitialized reads an already shared ' + name, async () => {
    const { run, window } = island();
    const key = JSON.stringify(name);
    run('var shared = {count: 1};');
    assert.equal(run('initializeGlobal(' + key + ', shared)'), undefined);
    assert.equal(await run('waitGlobalInitialized(' + key + ')'), window.shared);
    assert.equal(window[name], window.shared);
  });
}

test('global waiters share identities and later initialization replaces only future reads', async () => {
  const { run, window } = island();
  run('var first = {count: 1}, second = {count: 2};');
  const early = [
    run("waitGlobalInitialized('CardState')"),
    run("waitGlobalInitialized('CardState')"),
  ];
  const values = Promise.all(early);
  assert.equal(run("initializeGlobal('CardState', first)"), undefined);
  const resolved = await values;
  assert.equal(resolved[0], window.first);
  assert.equal(resolved[1], window.first);
  assert.equal(await run("waitGlobalInitialized('CardState')"), window.first);
  assert.equal(run("initializeGlobal('CardState', second)"), undefined);
  assert.equal(await run("waitGlobalInitialized('CardState')"), window.second);
  assert.equal(window.CardState, window.second);
  assert.equal(resolved[0], window.first);
  assert.equal(await early[1], window.first);
});

for (const name of ['constructor', 'toString', 'hasOwnProperty', '__proto__']) {
  test('custom island events accept the name ' + name, async () => {
    const { run, posted } = island();
    const key = JSON.stringify(name);
    run('window.seen=[];window.listener=function(value){seen.push(value);};');
    run('eventRemoveListener(' + key + ', listener)');
    assert.equal(await run('eventEmit(' + key + ', "unknown")'), undefined);

    run('window.subscription=eventOn(' + key + ', listener)');
    await run('eventEmit(' + key + ', "first")');
    run('subscription.stop()');
    await run('eventEmit(' + key + ', "stopped")');
    assert.deepEqual(plain(run('seen')), ['first']);

    run('eventMakeFirst(' + key + ', listener)');
    run('eventOnce(' + key + ', function(value){seen.push("once:"+value);})');
    await run('eventEmit(' + key + ', "second")');
    await run('eventEmit(' + key + ', "third")');
    run('eventRemoveListener(' + key + ', listener)');
    await run('eventEmit(' + key + ', "removed")');
    assert.deepEqual(plain(run('seen')), ['first', 'second', 'once:second', 'third']);
    assert.deepEqual(posted, []);
  });
}
test('getAllVariables: global, character, chat, then this floor, each over the last', () => {
  const { run } = island();
  assert.deepEqual(plain(run('getAllVariables()')), {
    g: 1,
    c: 2,
    chat: 3,
    stat_data: { 世界: { 日期: '01月17日', 天气: '晴' } },
  });
});

test('getChatMessages: its own floor, the first, the latest, by number or range', () => {
  const { run } = island();
  assert.deepEqual(plain(run('getChatMessages(getCurrentMessageId())').map((m) => m.message)), ['她坐下。']);
  assert.deepEqual(plain(run("getChatMessages('0-{last}'.replace('{last}', getLastMessageId()))").map((m) => m.message_id)), [0, 2, 4]);
  assert.deepEqual(plain(run('getChatMessages(-1)').map((m) => m.message)), ['最新']);
  assert.deepEqual(plain(run("getChatMessages('0-4', {role: 'user'})").map((m) => m.message_id)), [4]);
  assert.equal(run('getChatMessages(3)').length, 0);
  assert.throws(() => run("getChatMessages('latest floor')"), /not a floor or a range/);
});

test('getChatMessages resolves the documented lastMessageId endpoint against the current story', () => {
  const { window, run } = island();
  const range = '0-{{lastMessageId}}';
  const latest = '{{lastMessageId}}';
  const ids = (query) => Array.from(window.getChatMessages(query), (row) => row.message_id);
  assert.deepEqual(ids(range), [0, 2, 4]);
  assert.deepEqual(ids('-2-{{lastMessageId}}'), [4]);
  assert.deepEqual(ids(latest), ids(-1));
  assert.deepEqual(ids('{{lastMessageId}}-{{lastMessageId}}'), ids('4'));
  assert.deepEqual(Array.from(window.getChatMessages(range, { role: 'user' }), (row) => row.message_id), [4]);
  assert.throws(() => window.getChatMessages('{{unknownFloor}}'), /not a floor or a range/);

  // The selected path now ends on a different reply at floor 2.
  run(`dshStoryUpdate({
    ...dshStory, last: 2, latest: {turn: 2},
    floors: {0: dshStory.floors[0], 2: {...dshStory.floors[2], message: '另一条回复', data: {turn: 2}}}
  })`);
  assert.deepEqual(ids(range), [0, 2]);
  const [reply] = window.getChatMessages(latest);
  assert.equal(reply.message, '另一条回复');
  assert.equal(reply.data.turn, 2);
  assert.deepEqual(ids('3'), []);
});

test("SillyTavern.getContext(): the chat as ST keeps it, the names, the character, the chat's variables", () => {
  const { run } = island();
  const ctx = run('SillyTavern.getContext()');
  assert.equal(run('getContext()'), ctx);
  assert.equal(run('TavernHelper.getContext()'), ctx);
  assert.equal(run('TavernHelper.getCurrentMessageId()'), 2);
  assert.equal(run('TavernHelper.getAllVariables === getAllVariables'), true);
  assert.equal(ctx.chat.length, 5);
  assert.equal(ctx.chat[2].mes, '她坐下。');
  assert.equal(ctx.chat[4].is_user, true);
  assert.equal(ctx.chat[1], undefined);
  assert.equal(ctx.name1, '阿青');
  assert.equal(ctx.name2, '沈鹿笙');
  assert.equal(ctx.characterId, 'char-1');
  assert.deepEqual(plain(ctx.chatMetadata.variables), { chat: 3 });
  assert.equal(ctx.variables.local.get('chat'), 3);
  assert.throws(() => ctx.variables.local.set('chat', 4), /Read only in an island/);
});

for (const [store, scope] of [['local', 'chat'], ['global', 'global']]) {
  test(`context variable reads leave the ${scope} snapshot unchanged`, async () => {
    const { window, run } = island();
    const story = plain(window.dshStory);
    const roster = { names: ['Zoe', 'Ada'], scores: { Zoe: 3 } };
    story[scope] = { roster, empty: null, number: 2, text: '["Zoe","Ada"]' };
    const update = () => run(`dshStoryUpdate(${JSON.stringify(story)})`);
    const settle = () => new Promise(resolve => setImmediate(resolve));
    update();
    await settle();

    let ended = 0;
    window.eventOn(window.Mvu.events.VARIABLE_UPDATE_ENDED, () => { ended++; });
    const variables = window.SillyTavern.getContext().variables[store];
    const view = variables.get('roster');
    view.names.sort();
    view.scores.Zoe++;
    assert.deepEqual(plain(view.names), ['Ada', 'Zoe']);
    const nextRead = plain(variables.get('roster'));
    const scopedRead = plain(window.getVariables({ type: scope }).roster);
    const mergedRead = plain(window.getAllVariables().roster);
    assert.equal(variables.get('empty'), null);
    assert.equal(variables.get('missing'), undefined);
    assert.equal(variables.get('number'), 2);
    assert.equal(variables.get('text'), '["Zoe","Ada"]');

    story.floors[0].message = 'Edited opening';
    update();
    await settle();
    assert.equal(ended, 0);
    for (const value of [nextRead, scopedRead, mergedRead]) assert.deepEqual(value, roster);
    story[scope].roster.scores.Zoe = 4;
    update();
    await settle();
    assert.equal(ended, 1);
    assert.equal(variables.get('roster').scores.Zoe, 4);
  });
}

test('overlapping event emissions invoke a one-time island listener only once', async () => {
  const { window } = island();
  const once = [];
  const every = [];
  let release;
  const waiting = new Promise(resolve => { release = resolve; });
  window.eventOn('paint', value => value === 'first' ? waiting : undefined);
  window.eventOnce('paint', value => once.push(value));
  window.eventOn('paint', value => every.push(value));
  const first = window.eventEmit('paint', 'first');
  await window.eventEmit('paint', 'second');
  release();
  await first;
  await window.eventEmit('paint', 'third');
  assert.deepEqual(once, ['second']);
  assert.deepEqual(every, ['second', 'first', 'third']);
});

test('a visible sibling keeps its own variables while latest reads the selected reply', async () => {
  const { window: w } = island();
  const message = { type: 'message' };
  const read = id => w.getVariables({ ...message, message_id: id });
  const events = [];
  const own = { weather: 'sun' };
  const selected = { weather: 'rain' };
  const floor = { ...w.dshStory.floors[2], data: own };
  const previous = { ...w.dshStory, messageId: 2, last: 2, data: own, latest: own, floors: { 2: floor } };
  w.dshStoryUpdate(previous);
  await new Promise(done => setImmediate(done));
  w.eventOn(w.Mvu.events.VARIABLE_UPDATE_ENDED, after => {
    events.push([after.weather, read('latest').weather]);
  });
  w.dshStoryUpdate({ ...previous, latest: selected });
  await new Promise(done => setImmediate(done));
  assert.deepEqual(events, [['rain', 'rain']]);
  assert.deepEqual(plain(w.getVariables(message)), selected);
  assert.deepEqual(plain(read(-1)), selected);
  assert.deepEqual(plain(w.Mvu.getMvuData({ ...message, message_id: 'latest' })), selected);
  assert.deepEqual(plain(w.Mvu.getCurrentMvuData()), own);
  assert.deepEqual(plain(read(w.getCurrentMessageId())), own);
  assert.deepEqual(plain(w.getChatMessages(2)[0].data), own);
  assert.equal(w.getAllVariables().weather, 'sun');
  assert.equal(w.Mvu.getMvuData().chat, 3);
  read('latest').weather = 'edited copy';
  assert.deepEqual(plain(read('latest')), selected);
});

test('registering and moving an island listener keeps a single call in order', async () => {
  const { window } = island();
  const calls = [];
  const a = () => calls.push('A');
  const b = () => calls.push('B');
  window.eventOn('paint', a);
  window.eventOn('paint', b);
  window.eventOn('paint', a);
  await window.eventEmit('paint');
  window.eventMakeLast('paint', a);
  await window.eventEmit('paint');
  const handle = window.eventMakeFirst('paint', a);
  await window.eventEmit('paint');
  handle.stop();
  handle.stop();
  await window.eventEmit('paint');
  assert.deepEqual(calls, ['A', 'B', 'B', 'A', 'A', 'B', 'B']);
});

test('moving or registering an existing listener preserves its lifetime', async () => {
  const { window } = island();
  const calls = [];
  const once = () => calls.push('once');
  const every = () => calls.push('every');
  window.eventOnce('paint', once);
  window.eventOn('paint', every);
  window.eventOnce('paint', every);
  window.eventOnce('paint', once);
  window.eventMakeLast('paint', once);
  await window.eventEmit('paint');
  await window.eventEmit('paint');
  assert.deepEqual(calls, ['every', 'once', 'every']);
});

test('a removed listener handle leaves a later registration of the same function alone', async () => {
  const { window } = island();
  const calls = [];
  const listener = value => calls.push(value);
  const old = window.eventOnce('paint', listener);
  window.eventOn('resize', listener);
  window.eventRemoveListener('paint', listener);
  await window.eventEmit('paint', 'removed');
  window.eventOn('paint', listener);
  old.stop();
  await window.eventEmit('paint', 'new');
  await window.eventEmit('resize', 'other');
  assert.deepEqual(calls, ['new', 'other']);
});

test("MVU's update events fire when the app says the story moved, not when it did not", async () => {
  const { run } = island();
  run("window.seen=[];eventOn(Mvu.events.VARIABLE_UPDATE_ENDED,function(v,before){seen.push([v.n,before.n]);});");
  run('eventOn(tavern_events.MESSAGE_RECEIVED, function(){ throw new Error("never"); })');
  run('dshStoryUpdate(Object.assign({}, dshStory))');
  run("dshStoryUpdate(Object.assign({}, dshStory, {latest: {n: 2}}))");
  await new Promise((done) => setTimeout(done, 0));
  assert.deepEqual(plain(run('seen')), [[2, 1]]);
  // Read from now on.
  assert.deepEqual(plain(run("getVariables({type: 'message', message_id: 'latest'})")), { n: 2 });
});

test('successive own and latest floor changes retain their event order and payloads', async () => {
  const { run } = island();
  run(`
    window.seen=[];
    for (const [name, label] of [[Mvu.events.VARIABLE_UPDATE_STARTED,'start'],[Mvu.events.VARIABLE_UPDATE_ENDED,'end']])
      eventOn(name, (after, before) => { seen.push([label,after.n,before.n]); });
    dshStoryUpdate({...dshStory, data:{n:7}});
    dshStoryUpdate({...dshStory, data:{n:7}, latest:{n:2}});
    dshStoryUpdate({...dshStory, data:{n:7}, latest:{n:2}});
  `);
  await new Promise((done) => setTimeout(done, 0));
  assert.deepEqual(plain(run('seen')), [['start',7,null],['end',7,null],['start',2,1],['end',2,1]]);
  assert.deepEqual(plain(run('TavernHelper.Mvu.getCurrentMvuData()')), {n:7});
});

test("toastr is the app's notice, its text only", () => {
  const { run, posted } = island();
  run("toastr.success('<b>存好了</b>', '变量')");
  run('toastr.clear()');
  assert.deepEqual(plain(posted), [
    { type: 'toast', level: 'success', title: '变量', message: '存好了', id: 1 },
    { type: 'toastClear', id: null },
  ]);
});

test('a status card reads only its available floors over a long range', () => {
  const { window } = island();
  const book = (role, message, hidden = false) => ({ role, message, name: '茶客', is_hidden: hidden, data: { line: message } });
  let reads = 0;
  function update(last, own, rows) {
    const floors = new Proxy(rows, {
      get(target, key) {
        if (typeof key === 'string' && /^\d+$/.test(key)) reads++;
        return Reflect.get(target, key);
      },
    });
    window.dshStoryUpdate({ ...window.dshStory, last, messageId: own, floors });
  }
  for (const total of [100, 300, 500]) {
    const last = total - 1, own = Math.floor(last / 2);
    update(last, own, { [last]: book('user', '后记'), [own]: book('assistant', '茶凉了', true), 0: book('assistant', '初见') });
    reads = 0;
    const actual = window.getChatMessages(`${last}-0`, { include_swipes: true });
    const rows = plain(actual);
    assert.deepEqual(rows.map(row => row.message_id), [0, own, last]);
    assert.equal(reads, 3, `numeric floor reads in ${total} messages`);
    for (const zero of [-0, '-0', '-0-0']) {
      assert.equal(window.getChatMessages(zero)[0].message_id, 0);
    }
    assert.equal(rows[1].message, '茶凉了');
    assert.deepEqual(rows[1].swipes, ['茶凉了']);
    assert.deepEqual(rows[1].swipes_data, [{ line: '茶凉了' }]);
    actual[1].data.line = '副本';
    actual[1].swipes_data[0].line = '备选副本';
    const hidden = plain(window.getChatMessages(`-${total}--1`, { role: 'assistant', hide_state: 'hidden' }));
    assert.deepEqual(hidden.map(row => [row.message_id, row.data.line]), [[own, '茶凉了']]);
    assert.deepEqual(plain(window.getChatMessages('1-5')), []);
    assert.deepEqual(plain(window.getChatMessages(-1)).map(row => row.message), ['后记']);
    update(last - 1, own, { [own]: book('assistant', '茶又热了'), [last - 1]: book('user', '新后记') });
    const refreshed = plain(window.getChatMessages(`0-${last}`, { hide_state: 'unhidden' }));
    assert.deepEqual(refreshed.map(row => row.message), ['茶又热了', '新后记']);
  }
});

test('the island story preload supports Markdown without lookbehind syntax', () => {
  // Pre-16.4 WebKit rejects an entire script containing a lookbehind literal.
  assert.doesNotMatch(scripts.at(-1), /\(\?<[=!]/);
  const {window} = island();
  const format = window.TavernHelper.formatAsDisplayedMessage;
  for (const [source, html] of [
    ['**甲** *乙*，_丙_。*丁*', '<p><strong>甲</strong> <em>乙</em>，<em>丙</em>。<em>丁</em></p>'],
    ['<pre>A\n\nB</pre>', '<pre>A\n\nB</pre>'],
    ['前\n\n<PRE> A\n \t\n**B** </PRE>\n\n后', '<p>前</p>\n<pre> A\n \t\n**B** </pre>\n<p>后</p>'],
    ['<div><div>A</div>\n\nB</div>\n\n尾', '<div><div>A</div>\n\nB</div>\n<p>尾</p>'],
    ['<div>前</div><pre>A\n\nB</pre>', '<div>前</div><pre>A\n\nB</pre>'],
    ['用 `<style>` 说明\n\n尾', '<p>用 <code>&lt;style&gt;</code> 说明</p>\n<p>尾</p>'],
    ['<hr>\n\n尾', '<hr>\n<p>尾</p>'],
    ['a*b*c a_b_c **a ** _b _', '<p>a*b*c a_b_c **a ** _b _</p>'],
    ['````js\nfoo\n```\nbar\n`````', '<pre><code class="language-js">foo\n```\nbar</code></pre>'],
    ['~~~txt\nfoo\n```\nbar\n~~~~', '<pre><code class="language-txt">foo\n```\nbar</code></pre>'],
  ]) assert.equal(format(source), html);
  window.document = { createElement: () => ({}) };
  assert.throws(() => format('<pre class="note">A\n\nB</pre>'), (e) => e.code === 'unsupportedCapability');
  let sanitizedInput;
  window.document.createElement = () => ({
    setHTML(value) { sanitizedInput = value; this.innerHTML = '<pre>filtered</pre>'; },
  });
  assert.equal(format('<pre class="note">A\n\nB</pre>'), '<pre>filtered</pre>');
  assert.equal(sanitizedInput, '<pre class="note">A\n\nB</pre>');
  for (const html of [
    '<pre title="甲\n\n乙">A\n\nB</pre>',
    '<div><!-- literal <div> -->A\n\nB</div>',
    '<div><!-- literal </div> -->A\n\nB</div>',
    '<div><style>.label:before{content:"<div>"}</style>A\n\nB</div>',
    '<div><script>var label="<div>";</script>A\n\nB</div>',
  ]) {
    format(html + '\n\n尾');
    assert.equal(sanitizedInput, html + '\n<p>尾</p>');
  }
  const literalFence = '<pre>A\n\n```txt\nB\n```\n\nC</pre>';
  assert.equal(format(literalFence + '\n\n尾'), literalFence + '\n<p>尾</p>');

});

test('the island formatter sees allowed floors and display rules without granting a script owner or story writes', async () => {
  const {run}=island();
  run('String.prototype.matchAll=undefined');
  assert.equal(run('TavernHelper.formatAsDisplayedMessage("{{get_message_variable::stat_data.世界.天气}}", {message_id:"last_char"})'),'<p><strong>晴朗</strong></p>');
  assert.equal(run('formatAsDisplayedMessage("{{user}} {{char}} {{lastMessageId}}")'),'<p>阿青 沈鹿笙 4</p>');
  assert.equal(run('formatAsDisplayedMessage("<span><b>天气</b>晴</span>")'),'<p><span><b>天气</b>晴</span></p>');
  assert.equal(run('formatAsDisplayedMessage("{{get_message_variable::n}}",{message_id:-1})'),'<p>1</p>');
  assert.throws(()=>run('formatAsDisplayedMessage("other",{message_id:"last_user"})'),e=>e.code==='unsupportedCapability');
  assert.throws(()=>run('formatAsDisplayedMessage("other",{message_id:-2})'),e=>e.code==='unsupportedCapability');
  assert.throws(()=>run('formatAsDisplayedMessage("other",{message_id:1})'),e=>e.code==='unsupportedCapability');
  assert.throws(()=>run('formatAsDisplayedMessage("missing",{message_id:8})'),/No such display floor/);
  assert.throws(()=>run('TavernHelper.getButtonEvent("推进")'),e=>e.code==='unsupportedCapability');
  assert.throws(()=>run('eventOnButton("推进",()=>{})'),e=>e.code==='unsupportedCapability');
  await assert.rejects(run('refreshOneMessage(2)'),e=>e.code==='unsupportedCapability');
});
