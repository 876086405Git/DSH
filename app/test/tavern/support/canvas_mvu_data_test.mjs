// Run the generated canvas script with the host's snapshot, cache and lifecycle
// messages. Control their order without timing the native database or WebView.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_MVU_PAGE, 'utf8');
const script = html.match(/<script nonce="n0nce">([\s\S]*)<\/script><\/body>/)[1];
const turn = () => new Promise(resolve => setImmediate(resolve));
const floor = (messageId, value) => ({
  ref: { chatId: 'chat', nodeId: 'n' + messageId }, messageId, name: 'C',
  role: 'assistant', message: 'story', data: { stat_data: { value } },
});

function page() {
  const sent = [], reads = [];
  const w = { reads, setTimeout, clearTimeout, scrollTo() {}, customElements: { get: () => true },
    IntersectionObserver: class { observe() {} unobserve() {} }, DshTavern: { postMessage: raw => sent.push(JSON.parse(raw)) } };
  w.window = w;
  const context = vm.createContext(w);
  class Element {
    constructor(tag) { this.tag = tag; this.dataset = {}; this.children = []; this.attrs = {};
      this.classList = { contains: s => s === this.className, toggle() {} }; }
    get firstChild() { return this.children[0]; }
    get firstElementChild() { return this.firstChild; }
    get lastElementChild() { return this.children.at(-1); }
    get nextElementSibling() { const c = this.parentNode?.children ?? []; return c[c.indexOf(this) + 1]; }
    get isConnected() { return this === chat || !!this.parentNode?.isConnected; }
    get attributes() { return Object.entries(this.attrs).map(([name, value]) => ({name, value})); }
    setAttribute(k, v) { this.attrs[k] = v; }
    getAttribute(k) { return this.attrs[k] ?? null; }
    hasAttribute(k) { return k in this.attrs; }
    addEventListener() {}
    appendChild(e) { this.children.push(e); e.parentNode = this; }
    insertBefore(e) { this.appendChild(e); }
    remove() { const c = this.parentNode.children; c.splice(c.indexOf(this), 1); this.parentNode = null; }
    replaceChild(n, old) { old.remove(); this.appendChild(n); if (n.tag === 'script') vm.runInContext(n.text, context); }
    set innerHTML(markup) {
      if (markup.startsWith('<script>')) {
        const node = new Element('script'); node.text = markup.slice(8, -9); this.appendChild(node);
      }
    }
    querySelectorAll(s) {
      return this.children.flatMap(c => [...(s === c.tag || s === '.' + c.className ? [c] : []), ...c.querySelectorAll(s)]);
    }
    querySelector(s) { return this.querySelectorAll(s)[0]; }
  }
  const chat = new Element('div');
  w.document = { body: { scrollHeight: 0 }, getElementById: () => chat, querySelectorAll: () => [], createElement: tag => new Element(tag) };
  vm.runInContext(script, context);
  const answer = (call, result) => w.dsh.answer({ id: call.id, ok: true, result });
  const snapshot = (call, lastSeq, pathRevision, messages) => answer(call, { lastSeq, pathRevision, messages, variables: [] });
  const cache = (seq, baseRevision, newRevision, upsertMessages, more = {}) =>
    w.dsh.scripts.deliver({ kind: 'cache', seq, delta: { baseRevision, newRevision, upsertMessages, ...more } });
  const get = id => w.getVariables({ type: 'message', message_id: id }).stat_data.value;
  return { w, sent, reads, answer, snapshot, cache, get };
}

test('message scripts start after MVU initialization and its cache reload', async () => {
  const { w, sent, reads, answer, snapshot, cache } = page();
  w.dsh.render([{ mesid: 0, node: 'n0', name: 'C',
    html: '<script>reads.push(getVariables({type:"message",message_id:0}).stat_data.value)</script>' }]);
  snapshot(sent.at(-1), 0, 'r0', [floor(0, 'old')]);
  await turn();
  const enable = sent.find(c => c.method === 'setMvuEnabled');
  assert.ok(enable);
  assert.deepEqual(reads, []);
  cache(1, 'missed', 'r1', []);
  const reload = sent.at(-1);
  assert.equal(reload.method, 'snapshot');
  answer(enable, { issues: [] });
  await turn();
  assert.deepEqual(reads, []);
  snapshot(reload, 1, 'r1', [floor(0, 'committed')]);
  await turn();
  assert.deepEqual(reads, ['committed']);
});

test('post-commit message events see both getters at the same revision without replaying MVU phases', async () => {
  const { w, sent, snapshot, cache, get } = page();
  const ready = w.dsh.scripts.ready();
  snapshot(sent.at(-1), 0, 'r0', [floor(0, 'old'), floor(1, 'last')]);
  await ready;
  assert.equal(get(0), 'old');
  let ended = 0;
  w.eventOn('mag_variable_update_ended', candidate => { ended++; candidate.stat_data.value = 'edited candidate'; });
  const after = [];
  w.eventOn('MESSAGE_RECEIVED', () => { after.push([get(0), w.getChatMessages(0)[0].data.stat_data.value, get(1)]); });
  w.dsh.scripts.deliver({ kind: 'lifecycle', eventId: 'phase', name: 'mag_variable_update_ended',
    nodeRef: floor(0).ref, args: [{ stat_data: { value: 'candidate' } }, {stat_data: {value: 'old'}}] });
  await turn();
  assert.equal(sent.find(e => e.eventId === 'phase').mvu.data.stat_data.value, 'edited candidate');
  assert.equal(get(0), 'old');
  for (const [seq, before, rev] of [[2, 'r0', 'r0'], [4, 'r0', 'r1']]) {
    cache(seq, before, rev, [floor(0, 'committed' + seq)]);
    w.dsh.scripts.deliver({ kind: 'lifecycle', eventId: 'received' + seq, name: 'MESSAGE_RECEIVED', args: [0] });
    await turn();
  }
  assert.deepEqual(after, [['committed2', 'committed2', 'last'], ['committed4', 'committed4', 'last']]);
  assert.equal(ended, 1);
  assert.equal(sent.filter(e => e.type === 'ack').length, 3);
  assert.equal(sent.filter(e => e.method === 'snapshot').length, 1);
});

test('an ended-only card reads its own candidate and learns later committed changes without a message event', async () => {
  const { w, sent, reads, answer, snapshot, cache } = page();
  const card = '<script>eventOn("mag_variable_update_ended", (next, before) => {' +
    'const id = getCurrentMessageId(); reads.push([id, getVariables({type:"message", message_id:id}).stat_data.value,' +
    'getChatMessages(id, {include_swipes:true})[0].swipes_data[0].stat_data.value, next.stat_data.value, before.stat_data.value]); });</script>';
  w.dsh.render([0, 1].map(mesid => ({ mesid, node: 'n' + mesid, name: 'C', html: card })));
  snapshot(sent.at(-1), 0, 'r0', [floor(0, 'left'), floor(1, 'right')]);
  await turn();
  answer(sent.find(c => c.method === 'setMvuEnabled'), { issues: [] });
  await turn();
  let edits = 0;
  w.eventOn('mag_variable_update_ended', candidate => { edits++; candidate.stat_data.value = 'editable'; });
  w.dsh.scripts.deliver({ kind: 'lifecycle', eventId: 'ended', name: 'mag_variable_update_ended',
    nodeRef: floor(0).ref, args: [{ stat_data: { value: 'candidate' } }, {stat_data: {value: 'old'}}] });
  await turn();
  assert.equal(edits, 1);
  assert.deepEqual(structuredClone(reads), [[0, 'candidate', 'candidate', 'candidate', 'old'],
    [1, 'right', 'right', 'candidate', 'old']]);
  assert.equal(w.getVariables({type:'message', message_id:0}).stat_data.value, 'left');
  assert.equal(sent.find(c => c.eventId === 'ended').mvu.data.stat_data.value, 'editable');
  const adopted = floor(0, 'adopted');
  const variable = { target: { scope: 'message', messageRef: adopted.ref }, value: adopted.data, version: 'v2' };
  cache(2, 'r0', 'r0', [], { variables: [variable] });
  cache(2, 'r0', 'r0', [], { variables: [variable] }); // repeated seq
  cache(3, 'r0', 'r0', [floor(0, 'adopted')]); // same data in an upsert
  assert.deepEqual(structuredClone(reads), [[0,'candidate','candidate','candidate','old'],
    [1,'right','right','candidate','old'],[0,'adopted','adopted','adopted','left']]);
  assert.equal(w.getChatMessages(0)[0].data.stat_data.value, 'adopted');
  assert.equal(edits, 1);
  cache(4, 'missed', 'r2', []); // adoption discovered by a recovery snapshot
  snapshot(sent.at(-1), 4, 'r2', [floor(0, 'adopted'), floor(1, 'restored')]);
  await turn();
  assert.deepEqual(structuredClone(reads.at(-1)), [1, 'restored', 'restored', 'restored', 'right']);
  assert.equal(reads.length, 4);
});

test('the existing floor can edit its native candidate and reordered maps do not replay it', async () => {
  const { w, sent, reads, answer, snapshot, cache } = page();
  const card = '<script>eventOn("mag_variable_update_ended", next => {' +
    'reads.push(getCurrentMessageId()); next.stat_data.value = "writer"; });</script>';
  w.dsh.render([0,1].map(mesid => ({mesid, node: 'n'+mesid, name:'C', html:card})));
  snapshot(sent.at(-1), 0, 'r', [floor(0,'old'),floor(1,'control')]);
  await turn();
  answer(sent.find(c => c.method === 'setMvuEnabled'), {issues:[]});
  await turn();
  const candidate = {stat_data:{value:'value',extra:{x:1,y:2}}};
  w.dsh.scripts.deliver({kind:'lifecycle',eventId:'edit',name:'mag_variable_update_ended',
    nodeRef:floor(0).ref,args:[candidate,floor(0,'old').data]});
  await turn();
  const ack = sent.find(m => m.eventId === 'edit');
  assert.equal(ack.mvu.data.stat_data.value, 'writer');
  assert.deepEqual(structuredClone(reads), [0, 1]);
  const adopted = floor(0,'writer');
  adopted.data.stat_data.extra = {y:2,x:1};
  cache(2,'r','r',[adopted]);
  cache(3,'r','r',[{...adopted, data:ack.mvu.data}]);
  assert.deepEqual(structuredClone(reads), [0, 1]);
  assert.equal(w.getVariables({type:'message', message_id:0}).stat_data.value, 'writer');
});

test('a settled async reader and a rejected speculative change converge on the committed floor', async () => {
  const { w, sent, reads, answer, snapshot, cache } = page();
  const scripts = [
    'eventOn("mag_variable_update_ended", async ()=>{await Promise.resolve(); reads.push([0, Mvu.getCurrentMvuData().stat_data.value]);});',
    'eventOn("mag_variable_update_ended", ()=>{reads.push([1,Mvu.getCurrentMvuData().stat_data.value]);});',
  ];
  w.dsh.render(scripts.map((script,mesid)=>({mesid,node:'n'+mesid,name:'C',html:'<script>'+script+'</script>'})));
  snapshot(sent.at(-1),0,'r',[floor(0,'old'),floor(1,'old')]);
  await turn();
  answer(sent.find(c=>c.method==='setMvuEnabled'), {issues:[]});
  await turn();
  for(const id of [0,1]){
    w.dsh.scripts.deliver({kind:'lifecycle',eventId:'phase'+id,name:'mag_variable_update_ended',
      nodeRef:floor(id).ref,args:[floor(id,'candidate').data,floor(id,'old').data]});
    await turn();
  }
  assert.deepEqual(structuredClone(reads),[[1,'old'],[0,'old'],[1,'candidate'],[0,'old']]);
  cache(3,'r','r',[floor(0,'candidate')]);
  await turn();
  assert.deepEqual(structuredClone(reads),[[1,'old'],[0,'old'],[1,'candidate'],[0,'old'],[0,'candidate']]);
  cache(4,'r','r',[floor(1,'old')]);
  assert.deepEqual(structuredClone(reads.at(-1)),[1,'old']);
  assert.equal(reads.length,6);
});

test('a native parse without a node ref retains its existing global writable hook contract', async () => {
  const {w,sent,answer,snapshot,reads}=page();
  const html='<script>eventOn("mag_variable_update_ended", next=>{reads.push(Mvu.getCurrentMvuData().stat_data.value);next.stat_data.value="edited";});</script>';
  w.dsh.render([{mesid:0,node:'n0',name:'C',html}]);
  snapshot(sent.at(-1),0,'r',[floor(0,'old')]);
  await turn();
  answer(sent.find(c=>c.method==='setMvuEnabled'),{issues:[]});
  await turn();
  w.dsh.scripts.deliver({kind:'lifecycle',eventId:'parse',name:'mag_variable_update_ended',
    args:[floor(0,'candidate').data,floor(0,'old').data]});
  await turn();
  assert.deepEqual(structuredClone(reads),['old']);
  assert.equal(sent.find(d=>d.eventId==='parse').mvu.data.stat_data.value,'edited');
});

test('a prior floor can still contribute to the native phase of a newly created reply', async () => {
  const { w, sent, reads, answer, snapshot } = page();
  const listener = '<script>eventOn("mag_variable_update_ended", next => {' +
    'reads.push(Mvu.getCurrentMvuData().stat_data.value); next.stat_data.value = "contributed"; });</script>';
  w.dsh.render([{ mesid: 0, node: 'n0', name: 'C', html: listener }]);
  snapshot(sent.at(-1), 0, 'r', [floor(0, 'original')]);
  await turn();
  answer(sent.find(call => call.method === 'setMvuEnabled'), { issues: [] });
  await turn();
  w.dsh.scripts.deliver({ kind: 'lifecycle', eventId: 'new-floor', name: 'mag_variable_update_ended',
    nodeRef: floor(1).ref, args: [floor(1, 'candidate').data, {}] });
  await turn();
  assert.deepEqual(structuredClone(reads), ['original']);
  assert.equal(sent.find(call => call.eventId === 'new-floor').mvu.data.stat_data.value, 'contributed');
});

test('explicit null message and swipe data are distinct from absent data', async () => {
  const { w, sent, snapshot } = page();
  const ready = w.dsh.scripts.ready();
  const first = { ...floor(0), data: null, swipes: [{ text: '一', data: null }, { text: '二' }] };
  const second = floor(1);
  delete second.data;
  snapshot(sent.at(-1), 0, 'r', [first, second]);
  await ready;
  assert.equal(w.getChatMessages(0)[0].data, null);
  assert.deepEqual(structuredClone(w.getChatMessages(1)[0].data), {});
  assert.deepEqual(structuredClone(w.getChatMessages(0, { include_swipes: true })[0].swipes_data), [null, {}]);
});

test('a parse reaches live hooks only after a message is removed', async () => {
  const { w, sent, reads, answer, snapshot } = page();
  const html = '<script>eventOn("mag_variable_update_ended", next => {' +
    'reads.push(1); next.stat_data.value = "retired"; });</script>';
  w.dsh.render([{ mesid: 0, node: 'n0', name: 'C', html }]);
  snapshot(sent.at(-1), 0, 'r', [floor(0, 'old')]);
  await turn();
  answer(sent.find(call => call.method === 'setMvuEnabled'), { issues: [] });
  await turn();
  w.dsh.render([]);
  w.dsh.scripts.deliver({ kind: 'lifecycle', eventId: 'parse', name: 'mag_variable_update_ended',
    args: [floor(0, 'candidate').data, {}] });
  await turn();
  assert.deepEqual(structuredClone(reads), []);
  assert.equal(sent.find(call => call.eventId === 'parse').mvu.data.stat_data.value, 'candidate');
});
