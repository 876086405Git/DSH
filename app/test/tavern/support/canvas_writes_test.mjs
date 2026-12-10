import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const program = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
async function page() {
  const calls = [];
  const chat = { addEventListener() {} };
  const w = { setTimeout, clearTimeout, document: { getElementById: () => chat },
    customElements: { get: () => true }, IntersectionObserver: class {},
    DshTavern: { postMessage: raw => calls.push(JSON.parse(raw)) } };
  w.window = w;
  vm.runInNewContext(program, w);
  const messages = Array.from({length: 500}, (_, id) => ({
    messageId: id, ref: {chatId: 'chat', nodeId: 'node-' + id}, data: {count: id},
  }));
  const ready = w.dsh.scripts.ready();
  w.dsh.answer({id: calls.at(-1).id, ok: true, result: {messages, variables: [], lastSeq: 0, pathRevision: 'R'}});
  await ready;
  let seq = 0;
  const at = id => ({type: 'message', message_id: id});
  function write(id, count) {
    const promise = w.replaceVariables({count}, at(id));
    const call = calls.at(-1);
    assert.equal(call.method,'replaceVariables');
    return { promise,
      ok: () => w.dsh.answer({id: call.id, ok: true, result: {value: {count}, version: 'version-' + count}}),
      fail: () => w.dsh.answer({id: call.id, ok: false, error: {code: 'storage', message: 'refused'}}) };
  }
  function publish(id,count) {
    w.dsh.scripts.deliver({kind:'cache',seq:++seq,delta:{baseRevision:'R',newRevision:'R',variables:[
      {target:{scope:'message',messageRef: messages[id].ref},value:{count},version:'version-'+count},
    ]}});
  }
  function upsert(id, count, baseRevision, newRevision) {
    w.dsh.scripts.deliver({kind: 'cache', seq: ++seq, delta: {
      baseRevision, newRevision, upsertMessages: [{...messages[id], data: {count}}],
    }});
  }
  async function recover(id,count,otherRef) {
    const index = id < 0 ? messages.length + id : id;
    const fresh = structuredClone(messages);
    fresh[index].data = {count};
    if (otherRef) fresh[index].ref.nodeId = 'alternate-' + index;
    w.dsh.scripts.deliver({kind:'cache',seq:++seq,delta:{baseRevision:'missed',newRevision:'new'}});
    const call = calls.at(-1);
    assert.equal(call.method, 'snapshot');
    w.dsh.answer({id:call.id,ok:true,result:{messages:fresh,variables:[],lastSeq:seq,pathRevision:'new'}});
    await w.dsh.scripts.ready();
  }
  return { read:id=>w.getVariables(at(id)).count, write, publish, upsert, recover, calls };
}

test('500 floors keep the newest successful local write across both receipt orders',async()=>{
  for(const reversed of [false,true]){
    const { read,write,calls } = await page(), pairs=[];
    for(let id=0;id<500;id++){
      const a=write(id,1000+id),b=write(id,2000+id);
      assert.equal(read(id),2000+id);
      pairs.push([a,b]);
    }
    for(const [a,b] of pairs){for(const op of reversed?[b,a]:[a,b])op.ok();}
    const results=await Promise.all(pairs.map(async ([a,b])=>[(await a.promise).count,(await b.promise).count]));
    for(let id=0;id<500;id++){
      assert.deepEqual(results[id],[1000+id,2000+id]);
      assert.equal(read(id),2000+id,'floor '+id+', reversed='+reversed);
    }
    assert.equal(calls.filter(x=>x.method==='snapshot').length,1);
  }
});

test('a late receipt cannot overwrite a published value; a different floor never blocks the local receipt',async()=>{
  const {read,write,publish} = await page();
  const first=write(84,1001),second=write(84,1002),other=write(85,501);
  publish(84,1002);publish(84,1003);
  second.ok();first.ok();other.ok();
  assert.equal((await second.promise).count,1002);assert.equal((await first.promise).count,1001);
  await other.promise;
  assert.equal(read(84),1003);assert.equal(read(85),501);
});

test('a later failed write rolls back to an earlier success or a delivered commit',async()=>{
  for(const earlierFirst of [true,false])for(const delivered of [true,false]){
    const {read,write,publish} = await page();
    const a=write(111,601),b=write(111,602);
    const declined=assert.rejects(b.promise,/refused/);
    if(delivered)publish(111,603);
    if(earlierFirst){a.ok();await a.promise;assert.equal(read(111),602);b.fail();}
    else{b.fail();await declined;a.ok();}
    assert.equal((await a.promise).count,601);await declined;
    assert.equal(read(111),delivered?603:601);
  }
});

test('a recovery snapshot supersedes receipts underneath an outstanding write to the same physical floor', async()=>{
  for(const id of [42,-1])for(const succeeds of [true,false]){
    const {read,write,recover} = await page();
    const old=write(id,601);
    await recover(id,900,false);
    assert.equal(read(id),601,'the outstanding local value is still visible');
    if(succeeds){old.ok();assert.equal((await old.promise).count,601);}
    else{const declined=assert.rejects(old.promise,/refused/);old.fail();await declined;}
    assert.equal(read(id),900);
  }
});

test('an outstanding write does not follow a reused numeric or latest slot into a different node', async()=>{
  for(const id of [42,-1]){
    const {read,write,recover}=await page();
    const old=write(id,601);
    await recover(id,900,true);
    assert.equal(read(id),900,'the replacement floor has no outstanding write');
    const next=write(id,901);next.ok();await next.promise;
    old.ok();assert.equal((await old.promise).count,601);
    assert.equal(read(id),901);
  }
});

test('a latest edit without a variable snapshot still observes the physical final floor delivery',async()=>{
  const {read,write,publish,calls}=await page();
  const op=write(-1,601);
  assert.deepEqual(calls.at(-1).params.target,{scope:'message'});
  publish(498,1111);
  assert.equal(read(-1),601);
  publish(499,900);
  op.ok();assert.equal((await op.promise).count,601);
  assert.equal(read(-1),900);
  assert.equal(read(499),900);
});

test('earlier-floor upserts refresh the recovered fallback underneath a pending write', async () => {
  for (const newerCommit of [false, true]) {
    const {read, write, recover, upsert, calls} = await page();
    const edit = write(42, 11);
    await recover(42, 10, false);
    upsert(42, 11, 'new', 'saved');
    if (newerCommit) upsert(42, 12, 'saved', 'next');

    assert.equal(read(42), 11, 'the optimistic edit remains visible until its receipt');
    edit.ok();
    assert.equal((await edit.promise).count, 11);
    assert.equal(read(42), newerCommit ? 12 : 11);
    assert.equal(read(43), 43);
    assert.equal(calls.filter(call => call.method === 'snapshot').length, 2);
  }
});
