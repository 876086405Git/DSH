// Run the complete installed PDF Worker in a separate Node VM realm. The port
// and data-only GetDocRequest are controlled boundary inputs, not a browser or
// real Worker transport. No UI factory, canvas rendering or device is executed.
// node --test runtime/tests/pdf-worker-compat.test.mjs
// Ordinary CI has no VM flag: only then, each same case uses a bounded child.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import vm from 'node:vm';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const options = { skip: !prefix, timeout: 10000 };
const hash = value => createHash('sha256').update(value).digest('hex');
const childCase = process.argv.find(arg => arg.startsWith('--pdf-worker-case='))?.split('=')[1];
if (childCase !== undefined) assert(['handshake', 'document'].includes(childCase));
const exec = promisify(execFile);

function pdfTest(id, name, body) {
  if (childCase !== undefined && childCase !== id) return;
  test(name, options, async t => {
    if (typeof vm.SourceTextModule === 'function') return body(t);
    assert.equal(childCase, undefined, 'VM-enabled child must not delegate again');
    const env = { ...process.env };
    delete env.NODE_TEST_CONTEXT;
    try {
      const { stdout, stderr } = await exec(process.execPath,
        ['--experimental-vm-modules', fileURLToPath(import.meta.url), `--pdf-worker-case=${id}`],
        { env, timeout: 8000, killSignal: 'SIGKILL', maxBuffer: 256 * 1024 });
      if (stdout.trim()) t.diagnostic(stdout.trim());
      if (stderr.trim()) t.diagnostic(stderr.trim());
    } catch (error) {
      if (error.stdout) t.diagnostic(String(error.stdout).trim());
      if (error.stderr) t.diagnostic(String(error.stderr).trim());
      throw error;
    }
  });
}

function workerSource() {
  const source = readFileSync(join(prefix,
    'node_modules/@deepseek-ai/dsh-client-ui-sidebar-documentpreview/lib/client.pdf.js'), 'utf8');
  const start = source.indexOf('var _dsh_pdf_worker_default=');
  assert(start >= 0);
  assert.equal(source.lastIndexOf('var _dsh_pdf_worker_default='), start);
  const end = source.indexOf(';function createPdfBinaryDataFactory', start);
  assert(end > start);
  const declaration = source.slice(start, end + 1);
  const raw = vm.runInNewContext(declaration + '\n_dsh_pdf_worker_default', {}, { timeout: 3000 });
  assert.equal(hash(raw), '8ab0e5e30031b4a06ecfddd5ae9562f0227f830ee7ec9ed1a968b134243d2386');
  // Execute the actual factory-tail reassignment as well as the original raw
  // declaration. Extracting only the literal would silently miss the patch.
  const marker = '\n// dsh-go: keep PDF compatibility inside this worker realm.\n';
  const added = source.indexOf(marker);
  let tail = '';
  if (added >= 0) {
    assert.equal(source.lastIndexOf(marker), added);
    const exported = source.indexOf('exports.PdfBody=PdfBody;return module.exports', added);
    assert(exported > added && added > end);
    tail = source.slice(added, exported);
    assert(tail.trimEnd().endsWith(' + _dsh_pdf_worker_default;'));
  }
  const result = vm.runInNewContext(declaration + tail + '\n_dsh_pdf_worker_default', {}, { timeout: 3000 });
  assert(result.endsWith(raw), 'complete original Worker body remains intact');
  return result;
}

async function fixture(t, missingTry) {
  assert.equal(typeof vm.SourceTextModule, 'function', 'run with --experimental-vm-modules');
  const context = vm.createContext({ AbortController, ReadableStream, TextDecoder, TextEncoder, URL, console });
  vm.runInContext('globalThis.originalTry = Promise.try; delete Uint8Array.prototype.toHex;', context);
  if (missingTry) vm.runInContext('delete Promise.try', context);
  else assert.equal(vm.runInContext('typeof Promise.try', context), 'function', 'native Promise.try control requires a supporting Node');
  const module = new vm.SourceTextModule(workerSource(), { context });
  await module.link(() => { throw new Error('unexpected Worker import'); });
  await module.evaluate({ timeout: 3000 });
  if (!missingTry) assert.equal(vm.runInContext('Promise.try === originalTry', context), true);
  const messages = [], listeners = new Set(), waiters = new Set();
  const port = {
    addEventListener(type, listener, config) {
      assert.equal(type, 'message');
      listeners.add(listener);
      config?.signal?.addEventListener('abort', () => listeners.delete(listener), { once: true });
    },
    removeEventListener(_type, listener) { listeners.delete(listener); },
    postMessage(message) {
      messages.push(message);
      for (const waiter of [...waiters]) if (waiter.match(message)) {
        waiters.delete(waiter); clearTimeout(waiter.timer); waiter.resolve(message);
      }
    },
  };
  const waitFor = match => {
    const existing = messages.find(match);
    if (existing) return { promise: Promise.resolve(existing), cancel() {} };
    let waiter;
    const promise = new Promise((resolve, reject) => {
      waiter = { match, resolve, reject, timer: setTimeout(() => {
        waiters.delete(waiter); reject(new Error('Worker response exceeded 3000 ms'));
      }, 3000) };
      waiters.add(waiter);
    });
    return { promise, cancel(error) { clearTimeout(waiter.timer); waiters.delete(waiter); waiter.reject(error); } };
  };
  const send = message => { for (const listener of [...listeners]) listener({ data: message }); };
  const request = async (sourceName, targetName, action, data, callbackId) => {
    const pending = waitFor(message => message.sourceName === targetName && message.targetName === sourceName && message.callbackId === callbackId);
    try { send({ sourceName, targetName, action, data, callbackId }); }
    catch (error) { pending.cancel(error); }
    const response = await pending.promise;
    assert.equal(response.callback, 1, response.reason?.message);
    return response.data;
  };
  t.after(() => { for (const waiter of waiters) clearTimeout(waiter.timer); waiters.clear(); listeners.clear(); });
  module.namespace.WorkerMessageHandler.initializeFromPort(port);
  return { context, messages, waitFor, send, request };
}

function minimalPdf() {
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << >> /Contents 4 0 R >>',
    '<< /Length 0 >>\nstream\n\nendstream',
    '<< /Title (Minimal document) /Producer (Synthetic DSH worker probe) >>',
  ];
  let text = '%PDF-1.4\n';
  const offsets = [0];
  for (let index = 0; index < objects.length; index++) {
    offsets.push(Buffer.byteLength(text));
    text += `${index + 1} 0 obj\n${objects[index]}\nendobj\n`;
  }
  const xref = Buffer.byteLength(text);
  text += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const offset of offsets.slice(1)) text += `${String(offset).padStart(10, '0')} 00000 n \n`;
  text += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R /Info 5 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  const pdf = Buffer.from(text, 'ascii');
  assert.equal(pdf.length, 549);
  assert.equal(hash(pdf), '729f9f62c6f9db6fa94c064f93f00dacfe157107d43fa274d520640cea4aa0bc');
  return pdf;
}

pdfTest('handshake', 'PDF Worker handles its ordinary handshake without native Promise.try', async t => {
  const f = await fixture(t, true);
  assert.equal(await f.request('main', 'worker', 'GetDocRequest', { docId: 'd0', apiVersion: '6.3.289' }, 1), 'd0_worker');
});

pdfTest('document', 'PDF Worker loads an ordinary PDF without native Uint8Array.toHex', async t => {
  const f = await fixture(t, false);
  const params = vm.runInContext(`({
    docId:'d0',apiVersion:'6.3.289',data:new Uint8Array(${JSON.stringify([...minimalPdf()])}),
    password:null,disableAutoFetch:false,rangeChunkSize:65536,docBaseUrl:null,enableXfa:false,
    evaluatorOptions:{maxImageSize:-1,disableFontFace:false,ignoreErrors:false,
      isOffscreenCanvasSupported:true,isImageDecoderSupported:true,canvasMaxAreaInBytes:-1,
      fontExtraProperties:false,useSystemFonts:true,useWasm:true,useWorkerFetch:false,
      cMapUrl:null,cMapPacked:true,iccUrl:null,standardFontDataUrl:null,wasmUrl:null,hasGPU:false}
  })`, f.context);
  const workerId = await f.request('main', 'worker', 'GetDocRequest', params, 1);
  assert.equal(workerId, 'd0_worker');
  const loaded = f.waitFor(message => message.sourceName === workerId && ['GetDoc', 'DocException'].includes(message.action));
  try { f.send({ sourceName: 'd0', targetName: workerId, action: 'Ready', data: null }); }
  catch (error) { loaded.cancel(error); }
  const result = await loaded.promise;
  assert.equal(result.action, 'GetDoc', result.data?.message);
  assert.equal(result.data.pdfInfo.numPages, 1);
  assert.match(result.data.pdfInfo.fingerprints[0], /^[0-9a-f]{32}$/);
  assert(f.messages.some(message => message.action === 'DataLoaded' && message.data.length === 549));
  const page = await f.request('d0', workerId, 'GetPage', { pageIndex: 0 }, 2);
  assert.deepEqual(Array.from(page.view), [0, 0, 200, 200]);
  await f.request('d0', workerId, 'Terminate', null, 3);
});
