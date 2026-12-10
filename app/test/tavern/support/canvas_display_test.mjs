// Run the generated canvas script with the host's snapshot, cache and lifecycle
// messages. Control their order without timing the native database or WebView.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_DISPLAY_PAGE, 'utf8');
const script = html.match(/<script nonce="n0nce">([\s\S]*)<\/script><\/body>/)[1];
const turn = () => new Promise(resolve => setImmediate(resolve));
const floor = (messageId, value) => ({
  ref: { chatId: 'chat', nodeId: 'n' + messageId }, messageId, name: 'C',
  role: 'assistant', message: 'story', data: { stat_data: { value } },
});

function page() {
  const sent = [], reads = [];
  const frames = [];
  const w = { reads, setTimeout, clearTimeout, scrollTo() {}, MutationObserver: class { observe() {} }, customElements: { get: () => true },
    IntersectionObserver: class { observe() {} unobserve() {} }, DshTavern: { postMessage: raw => sent.push(JSON.parse(raw)) } };
  w.window = w;
  const context = vm.createContext(w);
  class Element {
    constructor(tag) { this.tag = tag; this.dataset = {}; this.children = []; this.attrs = {};
      this.style = { setProperty() {} }; this.classList = { contains: s => s === this.className, toggle() {} }; }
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
  const chat = new Element('div'), body = new Element('body');
  function makeElement(tag) {
    const e = new Element(tag);
    if(tag === 'iframe') {
      const child = {seen:[]}; child.window=child;
      const realm = vm.createContext(child);
      child.document = {createElement: name => new Element(name), head:{appendChild(script){ vm.runInContext(script.textContent,realm); }}};
      e.contentWindow = child; frames.push(child);
      queueMicrotask(()=>e.onload());
    }
    return e;
  }
  w.document = { body, getElementById: () => chat, querySelectorAll: () => [], createElement: makeElement };
  // The normal text and simple markup paths also work on earlier WebViews.
  vm.runInContext('String.prototype.matchAll=undefined', context);
  vm.runInContext(script, context);
  const answer = (call, result) => w.dsh.answer({ id: call.id, ok: true, result });
  const snapshot = (call, lastSeq, pathRevision, messages) => answer(call, { lastSeq, pathRevision, messages, variables: [] });
  return { w, sent, frames, chat, answer, snapshot };
}


test('selected role and depth choose the display regex and message variables before synchronous rendering', async () => {
  const {w, sent, answer}=page(), ready=w.dsh.scripts.ready();
  const messages=[{...floor(0,'甲'),role:'user'},floor(1,'乙'),{...floor(2,'丙'),role:'user'}];
  answer(sent.at(-1),{lastSeq:0,pathRevision:'r',messages,variables:[],resourceRefs:{regex:{rules:[
    {effective:true,raw:{placement:[2],markdownOnly:true,minDepth:1,maxDepth:1,findRegex:'/乙/g',replaceString:'**命中**'}},
    {effective:true,raw:{placement:[1],markdownOnly:true,maxDepth:0,findRegex:'/丙/g',replaceString:'<span class="status">尾楼</span>'}},
  ]}}});
  await ready;
  const helper=w.TavernHelper, input='{{get_message_variable::stat_data.value}} / {{lastMessageId}}';
  assert.equal(helper.formatAsDisplayedMessage(input,{message_id:'last_char'}),'<p><strong>命中</strong> / 2</p>');
  assert.equal(helper.formatAsDisplayedMessage(input,{message_id:0}),'<p>甲 / 2</p>');
  assert.equal(helper.formatAsDisplayedMessage('# 标题\n\n“好” 和 `<x>`',{message_id:1}),'<h1>标题</h1>\n<p><q>“好”</q> 和 <code>&lt;x&gt;</code></p>');
  assert.throws(()=>helper.formatAsDisplayedMessage('A',{message_id:3}),/No such display floor/);
  for(const [text,expected] of [
    ['<span><b>天气</b>，<i>晴</i></span>','<p><span><b>天气</b>，<i>晴</i></span></p>'],
    ['<pre>`<b>A&amp;B</b>`</pre>','<pre>`<b>A&amp;B</b>`</pre>'],
    ['<UL><li>一</li><li>二</li></UL>','<ul><li>一</li><li>二</li></ul>'],
    ['<table><tr><td>1 < 2</td></tr></table>','<table><tr><td>1 &lt; 2</td></tr></table>'],
  ])assert.equal(helper.formatAsDisplayedMessage(text,{message_id:0}),expected);
  const create=w.document.createElement, raw=[];
  w.document.createElement=tag=>tag==='div'?{setHTML(s){raw.push(s);this.innerHTML='<p>sanitized</p>';}}:create(tag);
  assert.equal(helper.formatAsDisplayedMessage(input,{message_id:'last_user'}),'<p>sanitized</p>');
  assert.deepEqual(raw,['<p><span class="status">尾楼</span> / 2</p>']);
  w.document.createElement=create;
  assert.throws(()=>helper.formatAsDisplayedMessage(input),e=>e.code==='unsupportedCapability');
  assert.equal(w.getChatMessages(1)[0].data.stat_data.value,'乙');
});

test('TavernHelper event constants subscribe to the same events as the canvas', async () => {
  const {w} = page();
  const seen = [];
  w.TavernHelper.eventOn(w.TavernHelper.tavern_events.MESSAGE_RECEIVED, id => seen.push(id));
  await w.eventEmit(w.tavern_events.MESSAGE_RECEIVED, 7);
  assert.deepEqual(seen, [7]);
});

test('relative floors count hidden messages, while role selectors skip them', async () => {
  const {w, sent, snapshot} = page(), ready = w.dsh.scripts.ready();
  snapshot(sent.at(-1), 0, 'r', [
    floor(0, '旧回复'), {...floor(1, '旧输入'), role: 'user'},
    {...floor(2, '新输入'), role: 'user', hidden: true}, {...floor(3, '新回复'), hidden: true},
  ]);
  await ready;
  const read = message_id => w.formatAsDisplayedMessage('{{get_message_variable::stat_data.value}}', {message_id});
  assert.equal(read('last_char'), '<p>旧回复</p>');
  assert.equal(read('last_user'), '<p>旧输入</p>');
  assert.equal(read(-1), '<p>新回复</p>');
  assert.equal(read(-4), '<p>旧回复</p>');
  assert.throws(() => read(-5), /No such display floor/);
});

test('role selectors fail when every matching floor is hidden', async () => {
  const {w, sent, snapshot} = page(), ready = w.dsh.scripts.ready();
  snapshot(sent.at(-1), 0, 'r', [{...floor(0, '隐藏'), hidden: true}]);
  await ready;
  for (const message_id of ['last_char', 'last_user']) {
    assert.throws(() => w.formatAsDisplayedMessage('A', {message_id}), /No such display floor/);
  }
});

test('refresh uses the real display entry point and absent floors do not call the bridge', async () => {
  const {w,sent,chat,snapshot}=page();
  w.dsh.render([{mesid:0,node:'n0',name:'C',html:'正文'}]);
  const ready=w.dsh.scripts.ready(); snapshot(sent.find(c=>c.method==='snapshot'),0,'r',[floor(0,'old')]); await ready;
  const old=chat.firstChild, count=sent.length;
  await w.TavernHelper.refreshOneMessage(0);
  assert.notEqual(chat.firstChild,old);
  assert.equal(chat.firstChild.getAttribute('mesid'),'0');
  const current=chat.firstChild;
  await w.TavernHelper.refreshOneMessage(123);
  assert.equal(chat.firstChild,current);assert.equal(sent.length,count);
});

test('only the owning embedded script receives its button press, and its listener is removed with the script', async () => {
  const {w,sent,answer,snapshot,frames}=page();
  assert.throws(()=>w.getButtonEvent('推进'),e=>e.code==='unsupportedCapability');
  const own={kind:'character',assetId:'c'};
  const scripts=['a','b'].map(id=>({key:id,id,name:id,owner:{...own,scriptId:id},
    content:'TavernHelper.eventOnButton("推进",()=>seen.push(getScriptId()));'}));
  w.dsh.setScripts(scripts); w.dsh.render([]);
  snapshot(sent.find(c=>c.method==='snapshot'),0,'r',[]);
  await turn();
  const enable=sent.find(c=>c.method==='setMvuEnabled');if(enable){answer(enable,{issues:[]});await turn();}
  sent.filter(c=>c.method==='getVariables').forEach(c=>answer(c,{target:c.params.target,value:{}}));
  await turn();
  w.dsh.scripts.deliver({kind:'button',key:'b',name:'推进'});await turn();
  assert.deepEqual(frames.map(f=>[...f.seen]),[[],['b']]);
  w.dsh.setScripts([scripts[0]]);await turn();
  w.dsh.scripts.deliver({kind:'button',key:'b',name:'推进'});await turn();
  assert.deepEqual(frames.map(f=>[...f.seen]),[[],['b']]);
});
