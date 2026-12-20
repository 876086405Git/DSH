// End-to-end tests for the local loopback multi-protocol channel gateway:
// real HTTP gateway + real local mock upstream servers covering auth,
// fast-path passthrough, cross-protocol streaming, LRU caches, count_tokens,
// official defaults, Magpie First-Byte Commit Gate & Failover, and probeChannel.
//   node --test runtime/tests/agent-host-gateway-server.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer, request as httpRequest } from 'node:http';
import {
  backendSlugFor,
  createChannelGateway,
  probeChannel,
} from '../agent-host/lib/agents/gateway.js';
import { createSseParser } from '../agent-host/lib/agents/gateway-translate.js';

function startMockServer(handler) {
  const srv = createServer((req, res) => void handler(req, res));
  return new Promise((resolve, reject) => {
    srv.once('error', reject).listen(0, '127.0.0.1', () => {
      const { port } = srv.address();
      resolve({
        url: `http://127.0.0.1:${port}`,
        close: () => new Promise(r => { srv.close(() => r()); srv.closeAllConnections?.(); }),
      });
    });
  });
}

async function readJson(req) {
  let raw = '';
  for await (const chunk of req) raw += chunk;
  return raw ? JSON.parse(raw) : null;
}

function parseSse(raw) {
  const frames = [];
  const parser = createSseParser(f => frames.push(f));
  parser.push(raw);
  parser.flush();
  return frames;
}

test('backendSlugFor produces deterministic short lowercase slugs (< 16 chars, Codex-safe)', () => {
  assert.equal(backendSlugFor('claude'), 'claude');
  assert.equal(backendSlugFor('codex'), 'codex');
  assert.equal(backendSlugFor('acp:agy'), 'agy');
  assert.equal(backendSlugFor('acp:pi'), 'pi');
  assert.equal(backendSlugFor('acp:gemini'), 'gemini');
  assert.equal(backendSlugFor('acp:opencode'), 'opencode');
  assert.equal(backendSlugFor('acp:qwen'), 'qwen');

  const custom1 = backendSlugFor('acp:custom-foo');
  const custom2 = backendSlugFor('acp:custom-foo');
  assert.equal(custom1, custom2);
  assert.match(custom1, /^c-[0-9a-f]{8}$/);
  assert.ok(custom1.length < 16);

  for (const id of ['claude', 'codex', 'acp:agy', 'acp:pi', 'acp:gemini', 'acp:opencode', 'acp:qwen', 'acp:custom-very-long-name-1234567890abcdef']) {
    const slug = backendSlugFor(id);
    assert.ok(slug.length < 16, `${id} -> ${slug} exceeds 15 chars`);
    assert.match(slug, /^[a-z0-9-]+$/);
  }
});

test('Gateway lifecycle, idempotent ensureStarted, and timing-safe loopback auth on all 4 carriers', async () => {
  let upstreamHits = 0;
  const upstream = await startMockServer(async (req, res) => {
    upstreamHits += 1;
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ object: 'list', data: [{ id: 'gpt-4o', object: 'model' }] }));
  });

  const gw = createChannelGateway({
    resolveRoute: slug => (slug === 'claude' ? {
      backendId: 'claude',
      nativeProtocol: 'anthropic',
      token: 'sk-real-secret',
      channel: { id: 'ch1', name: 'Primary', endpoints: { openai: `${upstream.url}/v1` }, models: ['gpt-4o'] },
      fallbacks: [],
    } : null),
  });

  try {
    assert.equal(gw.endpointFor('claude'), null);
    assert.equal(gw.status().running, false);

    const [s1, s2] = await Promise.all([gw.ensureStarted(), gw.ensureStarted()]);
    assert.equal(s1.host, '127.0.0.1');
    assert.equal(s1.port, s2.port);
    assert.equal(s1.token, s2.token);
    assert.match(s1.token, /^[0-9a-f]{32}$/);

    const ep = gw.endpointFor('claude');
    assert.deepEqual(ep, {
      slug: 'claude',
      token: s1.token,
      rootUrl: `http://127.0.0.1:${s1.port}/gw/claude`,
      v1Url: `http://127.0.0.1:${s1.port}/gw/claude/v1`,
    });

    // Missing or wrong token -> 401 without touching upstream
    const unauth1 = await fetch(`${ep.v1Url}/models`);
    assert.equal(unauth1.status, 401);
    const unauth2 = await fetch(`${ep.v1Url}/models`, { headers: { authorization: 'Bearer wrong-token' } });
    assert.equal(unauth2.status, 401);
    assert.equal(upstreamHits, 0);

    // All 4 loopback auth carriers accepted
    for (const reqInit of [
      [`${ep.v1Url}/models`, { headers: { authorization: `Bearer ${ep.token}` } }],
      [`${ep.v1Url}/models`, { headers: { 'x-api-key': ep.token } }],
      [`${ep.v1Url}/models`, { headers: { 'x-goog-api-key': ep.token } }],
      [`${ep.v1Url}/models?key=${ep.token}`, {}],
    ]) {
      const r = await fetch(reqInit[0], reqInit[1]);
      assert.equal(r.status, 200);
    }
    assert.equal(upstreamHits, 4);
  } finally {
    await gw.close();
    await upstream.close();
  }
  assert.equal(gw.endpointFor('claude'), null);
  assert.equal(gw.status().running, false);
});

test('Same-protocol Fast Path passthrough preserves headers, maps modelSlots, and strips loopback token', async () => {
  const seen = [];
  const mockAnth = await startMockServer(async (req, res) => {
    const body = await readJson(req);
    seen.push({ url: req.url, headers: req.headers, body });
    res.writeHead(200, { 'content-type': 'text/event-stream; charset=utf-8' });
    res.write('event: message_start\ndata: {"type":"message_start","message":{"id":"msg_fp"}}\n\n');
    res.write('event: message_stop\ndata: {"type":"message_stop"}\n\n');
    res.end();
  });

  const gw = createChannelGateway({
    resolveRoute: () => ({
      backendId: 'claude',
      nativeProtocol: 'anthropic',
      token: 'sk-ant-upstream-key',
      channel: {
        id: 'anth-ch',
        name: 'Anthropic Relay',
        endpoints: { anthropic: mockAnth.url },
        models: ['claude-sonnet-custom'],
        modelSlots: { sonnet: 'claude-sonnet-custom', default: 'claude-fallback' },
        authHeader: 'bearer',
        headers: { 'x-custom-tenant': 'acme' },
      },
      fallbacks: [],
    }),
  });

  try {
    await gw.ensureStarted();
    const ep = gw.endpointFor('claude');
    const r = await fetch(`${ep.v1Url}/messages`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'x-api-key': ep.token,
        'anthropic-beta': 'prompt-caching-2024-07-31',
      },
      body: JSON.stringify({
        model: 'claude-3-7-sonnet-20250219',
        max_tokens: 64,
        messages: [{ role: 'user', content: 'ping' }],
        stream: true,
      }),
    });
    assert.equal(r.status, 200);
    const raw = await r.text();
    assert.match(raw, /msg_fp/);

    assert.equal(seen.length, 1);
    assert.equal(seen[0].url, '/v1/messages');
    assert.equal(seen[0].headers.authorization, 'Bearer sk-ant-upstream-key');
    assert.equal(seen[0].headers['x-api-key'], undefined);
    assert.equal(seen[0].headers['anthropic-beta'], 'prompt-caching-2024-07-31');
    assert.equal(seen[0].headers['x-custom-tenant'], 'acme');
    assert.equal(seen[0].body.model, 'claude-sonnet-custom');

    const st = gw.status();
    assert.equal(st.routes[0].translated, false);
    assert.equal(st.routes[0].upstreamProtocol, 'anthropic');
    assert.equal(st.routes[0].requests, 1);
  } finally {
    await gw.close();
    await mockAnth.close();
  }
});

test('Cross-protocol E2E: Codex Responses SSE -> OpenAI Chat upstream with 2-turn previous_response_id LRU', async () => {
  const upstreamCalls = [];
  const mockChat = await startMockServer(async (req, res) => {
    const body = await readJson(req);
    upstreamCalls.push({ url: req.url, headers: req.headers, body });
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    if (upstreamCalls.length === 1) {
      res.write(`data: ${JSON.stringify({ id: 'c1', model: body.model, choices: [{ index: 0, delta: { role: 'assistant', tool_calls: [{ index: 0, id: 'call_sum', type: 'function', function: { name: 'add', arguments: '{"a":1,"b":2}' } }] }, finish_reason: null }] })}\n\n`);
      res.write(`data: ${JSON.stringify({ id: 'c1', model: body.model, choices: [{ index: 0, delta: {}, finish_reason: 'tool_calls' }] })}\n\n`);
      res.write(`data: ${JSON.stringify({ id: 'c1', model: body.model, choices: [], usage: { prompt_tokens: 15, completion_tokens: 8, total_tokens: 23 } })}\n\n`);
      res.write('data: [DONE]\n\n');
    } else {
      res.write(`data: ${JSON.stringify({ id: 'c2', model: body.model, choices: [{ index: 0, delta: { role: 'assistant', content: 'The sum is 3.' }, finish_reason: null }] })}\n\n`);
      res.write(`data: ${JSON.stringify({ id: 'c2', model: body.model, choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] })}\n\n`);
      res.write(`data: ${JSON.stringify({ id: 'c2', model: body.model, choices: [], usage: { prompt_tokens: 30, completion_tokens: 6, total_tokens: 36 } })}\n\n`);
      res.write('data: [DONE]\n\n');
    }
    res.end();
  });

  const gw = createChannelGateway({
    resolveRoute: () => ({
      backendId: 'codex',
      nativeProtocol: 'responses',
      token: 'sk-deepseek-key',
      channel: {
        id: 'ds',
        name: 'DeepSeek',
        endpoints: { openai: `${mockChat.url}/v1` },
        models: ['deepseek-chat'],
        modelSlots: { default: 'deepseek-chat' },
      },
      fallbacks: [],
    }),
  });

  try {
    await gw.ensureStarted();
    const ep = gw.endpointFor('codex');

    // Turn 1
    const r1 = await fetch(`${ep.rootUrl}/responses`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${ep.token}` },
      body: JSON.stringify({
        model: 'gpt-5.4',
        instructions: 'Compute accurately.',
        input: 'Add 1 and 2',
        tools: [{ type: 'function', name: 'add', parameters: { type: 'object', properties: { a: { type: 'number' }, b: { type: 'number' } } } }],
        stream: true,
      }),
    });
    assert.equal(r1.status, 200);
    const frames1 = parseSse(await r1.text());
    const completed1 = JSON.parse(frames1[frames1.length - 1].data).response;
    assert.equal(completed1.output[0].type, 'function_call');
    assert.equal(completed1.output[0].call_id, 'call_sum');

    // Turn 2 using previous_response_id
    const r2 = await fetch(`${ep.rootUrl}/responses`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${ep.token}` },
      body: JSON.stringify({
        model: 'gpt-5.4',
        previous_response_id: completed1.id,
        input: [{ type: 'function_call_output', call_id: 'call_sum', output: '3' }],
        stream: true,
      }),
    });
    assert.equal(r2.status, 200);
    const frames2 = parseSse(await r2.text());
    const completed2 = JSON.parse(frames2[frames2.length - 1].data).response;
    assert.equal(completed2.output[0].content[0].text, 'The sum is 3.');
    // Upstream turn 2 received full expanded conversation history
    assert.equal(upstreamCalls[1].body.messages[0].role, 'system');
    assert.equal(upstreamCalls[1].body.messages[0].content, 'Compute accurately.');
    assert.equal(upstreamCalls[1].body.messages[3].role, 'tool');
    assert.equal(upstreamCalls[1].body.messages[3].content, '3');

    // Unknown previous_response_id -> explicit 400
    const r3 = await fetch(`${ep.rootUrl}/responses`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${ep.token}` },
      body: JSON.stringify({ model: 'gpt-5.4', previous_response_id: 'resp_unknown', input: 'hi', stream: false }),
    });
    assert.equal(r3.status, 400);
  } finally {
    await gw.close();
    await mockChat.close();
  }
});

test('Cross-protocol E2E: Claude Code Anthropic SSE -> Gemini upstream with 2-turn thoughtSignature + count_tokens', async () => {
  const gemCalls = [];
  const mockGem = await startMockServer(async (req, res) => {
    const body = await readJson(req);
    gemCalls.push({ url: req.url, headers: req.headers, body });
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    if (gemCalls.length === 1) {
      res.write(`data: ${JSON.stringify({ candidates: [{ content: { role: 'model', parts: [{ functionCall: { name: 'ls', args: { dir: '.' } }, thoughtSignature: 'gem_sig_abc' }] }, finishReason: 'STOP' }], usageMetadata: { promptTokenCount: 20, candidatesTokenCount: 5, totalTokenCount: 25 } })}\n\n`);
    } else {
      // Enforce Gemini's strict thoughtSignature check on turn 2!
      const modelTurn = body.contents.find(c => c.role === 'model');
      if (modelTurn?.parts?.[0]?.thoughtSignature !== 'gem_sig_abc') {
        res.writeHead(400, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: { message: 'MISSING_THOUGHT_SIGNATURE' } }));
        return;
      }
      res.write(`data: ${JSON.stringify({ candidates: [{ content: { role: 'model', parts: [{ text: 'Found README.md' }] }, finishReason: 'STOP' }], usageMetadata: { promptTokenCount: 35, candidatesTokenCount: 4, totalTokenCount: 39 } })}\n\n`);
    }
    res.end();
  });

  const gw = createChannelGateway({
    resolveRoute: () => ({
      backendId: 'claude',
      nativeProtocol: 'anthropic',
      token: 'AIza-test-key',
      channel: {
        id: 'gem-ch',
        name: 'Gemini',
        endpoints: { gemini: mockGem.url },
        models: ['gemini-2.5-pro'],
      },
      fallbacks: [],
    }),
  });

  try {
    await gw.ensureStarted();
    const ep = gw.endpointFor('claude');

    // /v1/messages/count_tokens against non-Anthropic upstream -> local heuristic 200 without hitting upstream
    const ct = await fetch(`${ep.v1Url}/messages/count_tokens`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': ep.token },
      body: JSON.stringify({ model: 'claude-sonnet-4-6', messages: [{ role: 'user', content: 'Hello Gemini!' }] }),
    });
    assert.equal(ct.status, 200);
    const ctJson = await ct.json();
    assert.ok(ctJson.input_tokens >= 1);
    assert.equal(gemCalls.length, 0);

    // Turn 1
    const r1 = await fetch(`${ep.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': ep.token, 'anthropic-beta': 'betas-must-strip' },
      body: JSON.stringify({
        model: 'claude-sonnet-4-6',
        max_tokens: 1024,
        messages: [{ role: 'user', content: 'List files' }],
        tools: [{ name: 'ls', input_schema: { type: 'object', properties: { dir: { type: 'string' } } } }],
        stream: true,
      }),
    });
    assert.equal(r1.status, 200);
    const evs1 = parseSse(await r1.text()).map(f => JSON.parse(f.data));
    const toolStart = evs1.find(e => e.type === 'content_block_start' && e.content_block.type === 'tool_use');
    assert.ok(toolStart && toolStart.content_block.id.startsWith('call_'));
    assert.equal(evs1.find(e => e.type === 'message_delta').delta.stop_reason, 'tool_use');
    assert.equal(gemCalls[0].headers['anthropic-beta'], undefined);
    assert.equal(gemCalls[0].headers['x-goog-api-key'], 'AIza-test-key');

    // Turn 2: Claude sends tool_result back; gateway auto-restores thoughtSignature
    const r2 = await fetch(`${ep.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': ep.token },
      body: JSON.stringify({
        model: 'claude-sonnet-4-6',
        max_tokens: 1024,
        messages: [
          { role: 'user', content: 'List files' },
          { role: 'assistant', content: [{ type: 'tool_use', id: toolStart.content_block.id, name: 'ls', input: { dir: '.' } }] },
          { role: 'user', content: [{ type: 'tool_result', tool_use_id: toolStart.content_block.id, content: 'README.md' }] },
        ],
        stream: true,
      }),
    });
    assert.equal(r2.status, 200);
    const evs2 = parseSse(await r2.text()).map(f => JSON.parse(f.data));
    assert.equal(evs2.find(e => e.type === 'content_block_delta')?.delta?.text, 'Found README.md');
    assert.equal(gemCalls[1].body.contents[1].parts[0].thoughtSignature, 'gem_sig_abc');
  } finally {
    await gw.close();
    await mockGem.close();
  }
});

test('Magpie Failover: pre-commit 503/429/quota-400/TTFB-timeout failover, cooldown + notifyRouteChange + all-cooling probe', async () => {
  let primaryMode = '503';
  let primaryHits = 0;
  let fallbackHits = 0;

  const primary = await startMockServer(async (req, res) => {
    primaryHits += 1;
    await readJson(req);
    if (primaryMode === '503') {
      res.writeHead(503, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'overloaded' } }));
    } else if (primaryMode === 'quota400') {
      res.writeHead(400, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: '余额不足，请充值' } }));
    } else if (primaryMode === 'semantic400') {
      res.writeHead(400, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'context_length_exceeded: prompt is too long' } }));
    } else if (primaryMode === 'stall') {
      // Never respond -> triggers TTFB timeout
      await new Promise(r => setTimeout(r, 2000));
      if (!res.writableEnded) res.end();
    } else if (primaryMode === 'ok') {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ id: 'p-ok', object: 'chat.completion', choices: [{ index: 0, message: { role: 'assistant', content: 'from primary' }, finish_reason: 'stop' }] }));
    }
  });

  let fallbackFail = false;
  const fallback = await startMockServer(async (req, res) => {
    fallbackHits += 1;
    await readJson(req);
    if (fallbackFail) {
      res.writeHead(502, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'bad gateway' } }));
      return;
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ id: 'fb-ok', object: 'chat.completion', choices: [{ index: 0, message: { role: 'assistant', content: 'from fallback' }, finish_reason: 'stop' }] }));
  });

  const gw = createChannelGateway({
    ttfbTimeoutMs: 120,
    resolveRoute: () => ({
      backendId: 'acp:qwen',
      nativeProtocol: 'openai',
      token: 'sk-primary',
      channel: { id: 'p1', name: 'Primary', endpoints: { openai: `${primary.url}/v1` }, models: ['qwen-coder'] },
      fallbacks: [
        { token: 'sk-fb', channel: { id: 'fb1', name: 'Fallback', endpoints: { openai: `${fallback.url}/v1` }, models: ['qwen-coder'] } },
      ],
    }),
  });

  try {
    await gw.ensureStarted();
    const ep = gw.endpointFor('acp:qwen');
    const post = () => fetch(`${ep.v1Url}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${ep.token}` },
      body: JSON.stringify({ model: 'qwen-coder', messages: [{ role: 'user', content: 'hi' }], stream: false }),
    });

    // 1) Pre-commit 503 fails over to fallback
    const r1 = await post();
    assert.equal(r1.status, 200);
    assert.equal((await r1.json()).choices[0].message.content, 'from fallback');
    assert.equal(primaryHits, 1);
    assert.equal(fallbackHits, 1);

    // 2) Primary is now cooling -> next request skips primary directly
    const r2 = await post();
    assert.equal(r2.status, 200);
    assert.equal(primaryHits, 1, 'primary should stay skipped while in cooldown');
    assert.equal(fallbackHits, 2);

    // 3) notifyRouteChange clears cooldown -> primary tried again immediately
    primaryMode = 'ok';
    gw.notifyRouteChange('acp:qwen');
    const r3 = await post();
    assert.equal(r3.status, 200);
    assert.equal((await r3.json()).choices[0].message.content, 'from primary');
    assert.equal(primaryHits, 2);

    // 4) Narrow quota 400 triggers failover
    primaryMode = 'quota400';
    const r4 = await post();
    assert.equal(r4.status, 200);
    assert.equal((await r4.json()).choices[0].message.content, 'from fallback');

    // 5) Semantic context_length_exceeded 400 MUST NOT failover
    gw.notifyRouteChange('acp:qwen');
    primaryMode = 'semantic400';
    const fbBefore = fallbackHits;
    const r5 = await post();
    assert.equal(r5.status, 400);
    assert.equal(fallbackHits, fbBefore, 'semantic 400 must never failover');

    // 6) Pre-commit TTFB timeout triggers failover
    gw.notifyRouteChange('acp:qwen');
    primaryMode = 'stall';
    const r6 = await post();
    assert.equal(r6.status, 200);
    assert.equal((await r6.json()).choices[0].message.content, 'from fallback');

    // 7) All candidates cooling -> probes oldest failed candidate instead of deadlocking
    gw.notifyRouteChange('acp:qwen');
    primaryMode = '503';
    fallbackFail = true;
    const r7 = await post(); // both fail and enter cooldown (primary failed first -> oldest)
    assert.equal(r7.status, 502);
    primaryMode = 'ok';
    const pBefore = primaryHits;
    const r8 = await post(); // probes primary (oldest failure) and recovers!
    assert.equal(r8.status, 200);
    assert.equal(primaryHits, pBefore + 1);
    assert.equal((await r8.json()).choices[0].message.content, 'from primary');
  } finally {
    await gw.close();
    await primary.close();
    await fallback.close();
  }
});

test('Magpie First-Byte Commit Gate: mid-stream drop after first byte NEVER triggers failover; downstream abort skips fallback', async () => {
  let fallbackHits = 0;

  const midDropPrimary = await startMockServer(async (req, res) => {
    await readJson(req);
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    res.write(`data: ${JSON.stringify({ id: 'c1', model: 'm', choices: [{ index: 0, delta: { role: 'assistant', content: 'partial ' }, finish_reason: null }] })}\n\n`);
    // Flush first byte, then abruptly drop the TCP connection mid-stream
    setTimeout(() => req.socket.destroy(), 30);
  });

  const slowPrimary = await startMockServer(async (req, res) => {
    await readJson(req);
    await new Promise(r => setTimeout(r, 1500));
    if (!res.writableEnded) res.end();
  });

  const fallback = await startMockServer(async (req, res) => {
    fallbackHits += 1;
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true }));
  });

  const gw = createChannelGateway({
    ttfbTimeoutMs: 5000,
    resolveRoute: slug => ({
      backendId: slug === 'claude' ? 'claude' : 'codex',
      nativeProtocol: slug === 'claude' ? 'anthropic' : 'responses',
      token: 'sk-p',
      channel: {
        id: 'p',
        name: 'Primary',
        endpoints: { openai: `${slug === 'claude' ? midDropPrimary.url : slowPrimary.url}/v1` },
        models: ['m'],
      },
      fallbacks: [{ token: 'sk-fb', channel: { id: 'fb', name: 'FB', endpoints: { openai: `${fallback.url}/v1` }, models: ['m'] } }],
    }),
  });

  try {
    await gw.ensureStarted();
    const claudeEp = gw.endpointFor('claude');

    // 1) Mid-stream drop after first byte committed: emits Anthropic SSE error frame & NEVER calls fallback
    const r1 = await fetch(`${claudeEp.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': claudeEp.token },
      body: JSON.stringify({ model: 'm', max_tokens: 64, messages: [{ role: 'user', content: 'hi' }], stream: true }),
    });
    assert.equal(r1.status, 200);
    const text1 = await r1.text();
    assert.match(text1, /partial /);
    assert.match(text1, /event: error/);
    assert.equal(fallbackHits, 0, 'MUST NEVER failover after first byte is committed');

    // 2) Downstream client aborts before first byte: NEVER calls fallback
    const codexEp = gw.endpointFor('codex');
    const ac = new AbortController();
    setTimeout(() => ac.abort(), 40);
    await assert.rejects(
      fetch(`${codexEp.rootUrl}/responses`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', authorization: `Bearer ${codexEp.token}` },
        body: JSON.stringify({ model: 'm', input: 'hi', stream: true }),
        signal: ac.signal,
      }),
    );
    await new Promise(r => setTimeout(r, 80));
    assert.equal(fallbackHits, 0, 'downstream abort must skip all fallbacks');
  } finally {
    await gw.close();
    await midDropPrimary.close();
    await slowPrimary.close();
    await fallback.close();
  }
});

test('Official empty-URL defaults and failover max attempts cap (min(candidates, 3))', async () => {
  const seenUrls = [];
  const gw = createChannelGateway({
    fetchImpl: async url => {
      seenUrls.push(String(url));
      return new Response(JSON.stringify({ error: { message: 'down' } }), { status: 503 });
    },
    resolveRoute: slug => {
      if (slug === 'claude') {
        return {
          backendId: 'claude',
          nativeProtocol: 'anthropic',
          token: 'sk-a',
          channel: { id: 'a', name: 'Official Anthropic', endpoints: { anthropic: '' }, models: ['claude-sonnet-4-6'] },
          fallbacks: [
            { token: 'sk-o', channel: { id: 'o', name: 'Official OpenAI', endpoints: { openai: '' }, models: ['gpt-4o'] } },
            { token: 'sk-g', channel: { id: 'g', name: 'Official Gemini', endpoints: { gemini: '' }, models: ['gemini-2.5-pro'] } },
            { token: 'sk-4', channel: { id: 'c4', name: 'Fourth', endpoints: { openai: '' }, models: ['gpt-4o'] } },
            { token: 'sk-5', channel: { id: 'c5', name: 'Fifth', endpoints: { openai: '' }, models: ['gpt-4o'] } },
          ],
        };
      }
      return null;
    },
  });

  try {
    await gw.ensureStarted();
    const ep = gw.endpointFor('claude');
    const r = await fetch(`${ep.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': ep.token },
      body: JSON.stringify({ model: 'claude-sonnet-4-6', max_tokens: 32, messages: [{ role: 'user', content: 'hi' }], stream: false }),
    });
    assert.equal(r.status, 503);
    assert.equal(seenUrls.length, 3, 'max attempts must be capped at min(candidates, 3)');
    assert.equal(seenUrls[0], 'https://api.anthropic.com/v1/messages');
    assert.equal(seenUrls[1], 'https://api.openai.com/v1/chat/completions');
    assert.equal(seenUrls[2], 'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-pro:generateContent');
  } finally {
    await gw.close();
  }
});

test('probeChannel tests /models, auto-falls back to 1-token chat on 404/501, and never leaks apiKey', async () => {
  const secretKey = 'sk-super-secret-do-not-leak-9999';
  const srv = await startMockServer(async (req, res) => {
    if (req.url === '/ok/models') {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ data: [{ id: 'z-model' }, { id: 'a-model' }, { id: 'a-model' }] }));
      return;
    }
    if (req.url === '/no-models/models') {
      res.writeHead(404, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'models endpoint unsupported' } }));
      return;
    }
    if (req.url === '/no-models/chat/completions') {
      const body = await readJson(req);
      assert.equal(body.max_tokens, 1);
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ id: 'ok', choices: [{ message: { role: 'assistant', content: 'hi' } }] }));
      return;
    }
    if (req.url === '/leak/models') {
      res.writeHead(401, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: `Invalid api key: ${secretKey}` } }));
      return;
    }
    if (req.url === '/redir/models') {
      res.writeHead(302, { location: 'https://evil.example/steal' });
      res.end();
      return;
    }
    res.writeHead(404).end();
  });

  try {
    const okRes = await probeChannel({ protocol: 'openai', baseUrl: `${srv.url}/ok`, apiKey: secretKey });
    assert.equal(okRes.ok, true);
    assert.equal(okRes.status, 200);
    assert.equal(okRes.method, 'models');
    assert.equal(okRes.modelCount, 2);
    assert.deepEqual(okRes.models, ['a-model', 'z-model']);
    assert.equal(typeof okRes.latencyMs, 'number');

    const autoChat = await probeChannel({
      protocol: 'openai',
      baseUrl: `${srv.url}/no-models`,
      apiKey: secretKey,
      model: 'custom-1',
      probe: 'auto',
    });
    assert.equal(autoChat.ok, true);
    assert.equal(autoChat.method, 'chat');
    assert.equal(autoChat.status, 200);

    const leakRes = await probeChannel({ protocol: 'openai', baseUrl: `${srv.url}/leak`, apiKey: secretKey });
    assert.equal(leakRes.ok, false);
    assert.equal(leakRes.status, 401);
    assert.equal(JSON.stringify(leakRes).includes(secretKey), false, 'apiKey must never appear in probe output');
    assert.match(leakRes.error, /\[REDACTED\]/);
    assert.ok(leakRes.hint);

    const redirRes = await probeChannel({ protocol: 'openai', baseUrl: `${srv.url}/redir`, apiKey: secretKey });
    assert.equal(redirRes.ok, false);
    assert.equal(redirRes.status, 302);
    assert.match(redirRes.hint, /redirect/i);
  } finally {
    await srv.close();
  }
});

test('Anthropic count_tokens passthrough/404-fallback, Chat stream_options 400 downgrade, /models fallback, 413 body limit, and Anthropic/Gemini probeChannel', async () => {
  let anthCountTokens404 = false;
  let chatAttempts = 0;
  let anthProbeAuthSeen = [];

  const mockSrv = await startMockServer(async (req, res) => {
    if (req.url === '/anth/v1/messages/count_tokens') {
      await readJson(req);
      if (anthCountTokens404) {
        res.writeHead(404, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: { message: 'not implemented' } }));
      } else {
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ input_tokens: 777 }));
      }
      return;
    }
    if (req.url === '/anth/v1/models?limit=1000') {
      anthProbeAuthSeen.push({ apiKey: req.headers['x-api-key'], auth: req.headers.authorization });
      if (req.headers.authorization === 'Bearer sk-bearer-anth') {
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ data: [{ id: 'claude-sonnet-4-6' }] }));
      } else {
        res.writeHead(401, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: { message: 'use bearer' } }));
      }
      return;
    }
    if (req.url === '/chat/v1/chat/completions') {
      chatAttempts += 1;
      const body = await readJson(req);
      if (body.stream_options) {
        res.writeHead(400, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: { message: 'Unknown parameter: stream_options' } }));
        return;
      }
      res.writeHead(200, { 'content-type': 'text/event-stream' });
      res.write(`data: ${JSON.stringify({ id: 'c-down', model: body.model, choices: [{ index: 0, delta: { role: 'assistant', content: 'downgraded ok' }, finish_reason: null }] })}\n\n`);
      res.write(`data: ${JSON.stringify({ id: 'c-down', model: body.model, choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] })}\n\n`);
      res.write('data: [DONE]\n\n');
      res.end();
      return;
    }
    if (req.url === '/chat/v1/models') {
      res.writeHead(404).end();
      return;
    }
    if (req.url === '/gem/v1beta/models?pageSize=1000') {
      res.writeHead(501).end();
      return;
    }
    if (req.url === '/gem/v1beta/models/gemini-2.5-flash:generateContent') {
      const body = await readJson(req);
      assert.equal(body.generationConfig.maxOutputTokens, 1);
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ candidates: [{ content: { role: 'model', parts: [{ text: 'ok' }] }, finishReason: 'STOP' }] }));
      return;
    }
    res.writeHead(404).end();
  });

  const gw = createChannelGateway({
    resolveRoute: slug => {
      if (slug === 'claude') {
        return {
          backendId: 'claude',
          nativeProtocol: 'anthropic',
          token: 'sk-a',
          channel: { id: 'a1', name: 'Anth', endpoints: { anthropic: `${mockSrv.url}/anth` }, models: ['claude-sonnet-4-6'] },
          fallbacks: [],
        };
      }
      if (slug === 'codex') {
        return {
          backendId: 'codex',
          nativeProtocol: 'responses',
          token: 'sk-c',
          channel: { id: 'c1', name: 'LegacyChat', endpoints: { openai: `${mockSrv.url}/chat/v1` }, models: ['legacy-model'] },
          fallbacks: [],
        };
      }
      return null;
    },
  });

  try {
    await gw.ensureStarted();
    const claudeEp = gw.endpointFor('claude');
    const codexEp = gw.endpointFor('codex');

    // 1) Anthropic count_tokens 200 passthrough
    const ct1 = await fetch(`${claudeEp.v1Url}/messages/count_tokens`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': claudeEp.token },
      body: JSON.stringify({ model: 'claude-sonnet-4-6', messages: [{ role: 'user', content: 'hi' }] }),
    });
    assert.equal(ct1.status, 200);
    assert.deepEqual(await ct1.json(), { input_tokens: 777 });

    // 2) Anthropic count_tokens 404 -> local heuristic fallback 200
    anthCountTokens404 = true;
    const ct2 = await fetch(`${claudeEp.v1Url}/messages/count_tokens`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': claudeEp.token },
      body: JSON.stringify({ model: 'claude-sonnet-4-6', messages: [{ role: 'user', content: 'hi' }] }),
    });
    assert.equal(ct2.status, 200);
    assert.ok((await ct2.json()).input_tokens >= 1);

    // 3) OpenAI Chat stream_options 400 auto-downgrades on same candidate without incrementing failovers
    const rDown = await fetch(`${codexEp.rootUrl}/responses`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${codexEp.token}` },
      body: JSON.stringify({ model: 'gpt-5.4', input: 'hi', stream: true }),
    });
    assert.equal(rDown.status, 200);
    assert.match(await rDown.text(), /downgraded ok/);
    assert.equal(chatAttempts, 2);
    assert.equal(gw.status().routes.find(r => r.backend === 'codex').failovers, 0);

    // 4) GET /v1beta/models falls back to configured channel.models in Gemini format when upstream returns 404
    const mRes = await fetch(`${codexEp.rootUrl}/v1beta/models`, {
      headers: { 'x-goog-api-key': codexEp.token },
    });
    assert.equal(mRes.status, 200);
    const mJson = await mRes.json();
    assert.equal(mJson.models[0].name, 'models/legacy-model');

    // 5) Oversized body (> 32MB) rejected with 413 immediately via Content-Length
    const status413 = await new Promise((resolve, reject) => {
      const parsed = new URL(`${claudeEp.v1Url}/messages`);
      const req = httpRequest({
        hostname: parsed.hostname,
        port: parsed.port,
        path: parsed.pathname,
        method: 'POST',
        headers: { 'x-api-key': claudeEp.token, 'content-length': String(33 * 1024 * 1024) },
      }, res => {
        res.resume();
        resolve(res.statusCode);
      });
      req.on('error', reject);
      req.end();
    });
    assert.equal(status413, 413);

    // 6) probeChannel: Anthropic auto auth falls back from x-api-key to Bearer on 401
    const anthProbe = await probeChannel({ protocol: 'anthropic', baseUrl: `${mockSrv.url}/anth`, apiKey: 'sk-bearer-anth' });
    assert.equal(anthProbe.ok, true);
    assert.equal(anthProbe.method, 'models');
    assert.equal(anthProbeAuthSeen.length, 2);
    assert.equal(anthProbeAuthSeen[0].apiKey, 'sk-bearer-anth');
    assert.equal(anthProbeAuthSeen[1].auth, 'Bearer sk-bearer-anth');

    // 7) probeChannel: Gemini auto falls back to 1-token generateContent on 501
    const gemProbe = await probeChannel({
      protocol: 'gemini',
      baseUrl: `${mockSrv.url}/gem`,
      apiKey: 'AIza-key',
      model: 'gemini-2.5-flash',
      probe: 'auto',
    });
    assert.equal(gemProbe.ok, true);
    assert.equal(gemProbe.method, 'chat');
    assert.equal(gemProbe.protocol, 'gemini');
  } finally {
    await gw.close();
    await mockSrv.close();
  }
});

test('Malformed percent-encoded Gemini path never throws unhandledRejection (401 unauth / 400 auth) and colon/slash model names route cleanly', async () => {
  const seenModels = [];
  const mockChat = await startMockServer(async (req, res) => {
    const body = await readJson(req);
    seenModels.push(body.model);
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({
      id: 'chat-m',
      object: 'chat.completion',
      model: body.model,
      choices: [{ index: 0, message: { role: 'assistant', content: `ok:${body.model}` }, finish_reason: 'stop' }],
    }));
  });

  const gw = createChannelGateway({
    resolveRoute: () => ({
      backendId: 'acp:gemini',
      nativeProtocol: 'gemini',
      token: 'sk-openrouter',
      channel: { id: 'or', name: 'OpenRouter', endpoints: { openai: `${mockChat.url}/v1` }, models: [] },
      fallbacks: [],
    }),
  });

  const unhandled = [];
  const onUnhandled = err => unhandled.push(err);
  process.on('unhandledRejection', onUnhandled);

  try {
    await gw.ensureStarted();
    const ep = gw.endpointFor('acp:gemini');

    // 1) Unauthenticated malformed %ZZ path -> 401 (no crash, no hang)
    const rUnauth = await fetch(`${ep.rootUrl}/v1beta/models/%ZZ:generateContent`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ contents: [{ role: 'user', parts: [{ text: 'hi' }] }] }),
    });
    assert.equal(rUnauth.status, 401);

    // 2) Authenticated malformed %ZZ path -> 400 cleanly
    const rBad = await fetch(`${ep.rootUrl}/v1beta/models/%ZZ:generateContent`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-goog-api-key': ep.token },
      body: JSON.stringify({ contents: [{ role: 'user', parts: [{ text: 'hi' }] }] }),
    });
    assert.equal(rBad.status, 400);

    // 3) Model names containing ":" (Ollama) and "/" (OpenRouter) route cleanly
    for (const modelName of ['qwen3:32b', 'deepseek/deepseek-chat']) {
      const r = await fetch(`${ep.rootUrl}/v1beta/models/${modelName}:generateContent`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-goog-api-key': ep.token },
        body: JSON.stringify({ contents: [{ role: 'user', parts: [{ text: 'ping' }] }] }),
      });
      assert.equal(r.status, 200, `expected 200 for model ${modelName}`);
      const json = await r.json();
      assert.equal(json.candidates[0].content.parts[0].text, `ok:${modelName}`);
    }
    assert.deepEqual(seenModels, ['qwen3:32b', 'deepseek/deepseek-chat']);
    assert.equal(unhandled.length, 0);
  } finally {
    process.off('unhandledRejection', onUnhandled);
    await gw.close();
    await mockChat.close();
  }
});

test('Same-protocol hot-switch and failover remap stale models to candidate models[0] when no default slot exists, while keeping steady-state custom models', async () => {
  const seenA = [];
  const seenB = [];
  const mockA = await startMockServer(async (req, res) => {
    const body = await readJson(req);
    seenA.push(body.model);
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ id: 'msg_a', type: 'message', role: 'assistant', model: body.model, content: [{ type: 'text', text: `A:${body.model}` }], stop_reason: 'end_turn', usage: { input_tokens: 1, output_tokens: 1 } }));
  });
  const mockB = await startMockServer(async (req, res) => {
    const body = await readJson(req);
    seenB.push(body.model);
    if (body.model === 'model-a') {
      res.writeHead(404, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ type: 'error', error: { type: 'not_found_error', message: 'model-a not found' } }));
      return;
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ id: 'msg_b', type: 'message', role: 'assistant', model: body.model, content: [{ type: 'text', text: `B:${body.model}` }], stop_reason: 'end_turn', usage: { input_tokens: 1, output_tokens: 1 } }));
  });

  const seenFb = [];
  const mockPrimaryFail = await startMockServer(async (req, res) => {
    await readJson(req);
    res.writeHead(503, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: { message: 'overloaded' } }));
  });
  const mockFallbackOk = await startMockServer(async (req, res) => {
    const body = await readJson(req);
    seenFb.push(body.model);
    if (body.model !== 'fb-model-1') {
      res.writeHead(404, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: `unknown model ${body.model}` } }));
      return;
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ id: 'c-fb', object: 'chat.completion', model: body.model, choices: [{ index: 0, message: { role: 'assistant', content: `FB:${body.model}` }, finish_reason: 'stop' }] }));
  });

  let activeClaude = 'a';
  const gw = createChannelGateway({
    resolveRoute: slug => {
      if (slug === 'claude') {
        return activeClaude === 'a'
          ? {
              backendId: 'claude',
              nativeProtocol: 'anthropic',
              token: 'sk-a',
              channel: { id: 'ch-a', name: 'Ch A', endpoints: { anthropic: mockA.url }, models: ['model-a'] },
              fallbacks: [],
            }
          : {
              backendId: 'claude',
              nativeProtocol: 'anthropic',
              token: 'sk-b',
              channel: { id: 'ch-b', name: 'Ch B', endpoints: { anthropic: mockB.url }, models: ['model-b-1', 'model-b-2'] },
              fallbacks: [],
            };
      }
      if (slug === 'qwen') {
        return {
          backendId: 'acp:qwen',
          nativeProtocol: 'openai',
          token: 'sk-p',
          channel: { id: 'p-oa', name: 'Primary OA', endpoints: { openai: `${mockPrimaryFail.url}/v1` }, models: ['primary-model'] },
          fallbacks: [
            { token: 'sk-fb', channel: { id: 'fb-oa', name: 'Fallback OA', endpoints: { openai: `${mockFallbackOk.url}/v1` }, models: ['fb-model-1', 'fb-model-2'] } },
          ],
        };
      }
      return null;
    },
  });

  try {
    await gw.ensureStarted();
    const claudeEp = gw.endpointFor('claude');
    const postClaude = model => fetch(`${claudeEp.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': claudeEp.token },
      body: JSON.stringify({ model, max_tokens: 32, messages: [{ role: 'user', content: 'hi' }], stream: false }),
    });

    // 1) Steady-state primary channel preserves unlisted custom model passthrough.
    const rCustom = await postClaude('custom-unlisted-model');
    assert.equal(rCustom.status, 200);
    assert.equal((await rCustom.json()).content[0].text, 'A:custom-unlisted-model');

    // Normal request on channel A.
    const rA = await postClaude('model-a');
    assert.equal(rA.status, 200);
    assert.deepEqual(seenA, ['custom-unlisted-model', 'model-a']);

    // 2) Same-protocol hot-switch to channel B (disjoint models, no modelSlots.default): old model remaps to model-b-1 across subsequent turns.
    activeClaude = 'b';
    gw.notifyRouteChange('claude');
    const rB1 = await postClaude('model-a');
    assert.equal(rB1.status, 200);
    assert.equal((await rB1.json()).content[0].text, 'B:model-b-1');

    const rB2 = await postClaude('model-a');
    assert.equal(rB2.status, 200);
    assert.equal((await rB2.json()).content[0].text, 'B:model-b-1');

    // A brand-new unlisted custom model chosen on channel B still passes through untouched.
    const rBCustom = await postClaude('custom-on-b');
    assert.equal(rBCustom.status, 200);
    assert.equal((await rBCustom.json()).content[0].text, 'B:custom-on-b');
    assert.deepEqual(seenB, ['model-b-1', 'model-b-1', 'custom-on-b']);

    // 3) Same-protocol failover with disjoint models and no default slot remaps old model both on failover and while primary is cooling down.
    const qwenEp = gw.endpointFor('acp:qwen');
    const postQwen = () => fetch(`${qwenEp.v1Url}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${qwenEp.token}` },
      body: JSON.stringify({ model: 'primary-model', messages: [{ role: 'user', content: 'hi' }], stream: false }),
    });
    const f1 = await postQwen();
    assert.equal(f1.status, 200);
    assert.equal((await f1.json()).choices[0].message.content, 'FB:fb-model-1');
    const f2 = await postQwen();
    assert.equal(f2.status, 200);
    assert.equal((await f2.json()).choices[0].message.content, 'FB:fb-model-1');
    assert.deepEqual(seenFb, ['fb-model-1', 'fb-model-1']);
  } finally {
    await gw.close();
    await mockA.close();
    await mockB.close();
    await mockPrimaryFail.close();
    await mockFallbackOk.close();
  }
});

test('Cross-protocol empty HTTP 200 stream fails over to healthy fallback instead of synthesizing empty completion', async () => {
  let emptyMode = 'zero-bytes';
  let fallbackHits = 0;

  const emptyPrimary = await startMockServer(async (req, res) => {
    await readJson(req);
    res.writeHead(200, { 'content-type': 'text/event-stream; charset=utf-8' });
    if (emptyMode === 'comment-only') {
      res.write(': keep-alive\n\n');
    } else if (emptyMode === 'bare-done') {
      res.write('data: [DONE]\n\n');
    }
    res.end();
  });

  let fallbackEmpty = false;
  const healthyFallback = await startMockServer(async (req, res) => {
    fallbackHits += 1;
    const body = await readJson(req);
    res.writeHead(200, { 'content-type': 'text/event-stream; charset=utf-8' });
    if (!fallbackEmpty) {
      res.write(`data: ${JSON.stringify({ id: 'fb1', model: body.model, choices: [{ index: 0, delta: { role: 'assistant', content: 'healthy fallback reply' }, finish_reason: null }] })}\n\n`);
      res.write(`data: ${JSON.stringify({ id: 'fb1', model: body.model, choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] })}\n\n`);
      res.write('data: [DONE]\n\n');
    }
    res.end();
  });

  const gw = createChannelGateway({
    resolveRoute: () => ({
      backendId: 'claude',
      nativeProtocol: 'anthropic',
      token: 'sk-empty-primary',
      channel: { id: 'p-empty', name: 'Empty Primary', endpoints: { openai: `${emptyPrimary.url}/v1` }, models: ['m1'] },
      fallbacks: [
        { token: 'sk-healthy-fb', channel: { id: 'fb-ok', name: 'Healthy FB', endpoints: { openai: `${healthyFallback.url}/v1` }, models: ['m2'] } },
      ],
    }),
  });

  try {
    await gw.ensureStarted();
    const ep = gw.endpointFor('claude');
    const postStream = () => fetch(`${ep.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': ep.token },
      body: JSON.stringify({ model: 'claude-sonnet-4-6', max_tokens: 64, messages: [{ role: 'user', content: 'hi' }], stream: true }),
    });

    for (const mode of ['zero-bytes', 'comment-only', 'bare-done']) {
      emptyMode = mode;
      gw.notifyRouteChange('claude');
      const hitsBefore = fallbackHits;
      const r = await postStream();
      assert.equal(r.status, 200, mode);
      const events = parseSse(await r.text()).map(f => JSON.parse(f.data));
      assert.equal(events.find(e => e.type === 'content_block_delta')?.delta?.text, 'healthy fallback reply', mode);
      assert.equal(fallbackHits, hitsBefore + 1, `${mode} must fail over to healthy fallback`);
    }

    // When every candidate closes empty before any valid event, return 502 empty_stream (never fake 200).
    emptyMode = 'zero-bytes';
    fallbackEmpty = true;
    gw.notifyRouteChange('claude');
    const allEmpty = await postStream();
    assert.equal(allEmpty.status, 502);
    const errJson = await allEmpty.json();
    assert.equal(errJson.error.type, 'empty_stream');
  } finally {
    await gw.close();
    await emptyPrimary.close();
    await healthyFallback.close();
  }
});

test('Upstream SSE error and non-2xx responses strictly redact candidate.token before forwarding downstream', async () => {
  const UPSTREAM_SECRET = 'sk-upstream-super-secret-xyz987';
  let mode = 'translated-sse-error';

  const leakyUpstream = await startMockServer(async (req, res) => {
    await readJson(req);
    if (mode === 'translated-sse-error') {
      res.writeHead(200, { 'content-type': 'text/event-stream; charset=utf-8' });
      res.write(`data: ${JSON.stringify({ error: { type: 'authentication_error', message: `Invalid key ${UPSTREAM_SECRET} rejected` } })}\n\n`);
      res.end();
      return;
    }
    if (mode === 'passthrough-sse-split-secret') {
      res.writeHead(200, { 'content-type': 'text/event-stream; charset=utf-8' });
      res.write('event: error\ndata: {"type":"error","error":{"type":"api_error","message":"Bad token sk-upstream-super-');
      await new Promise(r => setTimeout(r, 15));
      res.write('secret-xyz987"}}\n\n');
      res.end();
      return;
    }
    res.writeHead(401, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: { message: `Unauthorized api key: ${UPSTREAM_SECRET}` } }));
  });

  const gw = createChannelGateway({
    resolveRoute: slug => {
      if (slug === 'claude') {
        return {
          backendId: 'claude',
          nativeProtocol: 'anthropic',
          token: UPSTREAM_SECRET,
          channel: { id: 'tr-err', name: 'TranslatedErr', endpoints: { openai: `${leakyUpstream.url}/v1` }, models: ['m1'] },
          fallbacks: [],
        };
      }
      if (slug === 'codex') {
        return {
          backendId: 'codex',
          nativeProtocol: 'responses',
          token: UPSTREAM_SECRET,
          channel: { id: 'pt-err', name: 'PassthroughErr', endpoints: { anthropic: leakyUpstream.url }, models: ['m1'] },
          fallbacks: [],
        };
      }
      return null;
    },
  });

  try {
    await gw.ensureStarted();
    const claudeEp = gw.endpointFor('claude');

    // 1) Cross-protocol SSE error (OpenAI -> Anthropic) redacts candidate.token.
    mode = 'translated-sse-error';
    const r1 = await fetch(`${claudeEp.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': claudeEp.token },
      body: JSON.stringify({ model: 'm1', max_tokens: 32, messages: [{ role: 'user', content: 'hi' }], stream: true }),
    });
    assert.equal(r1.status, 200);
    const body1 = await r1.text();
    assert.equal(body1.includes(UPSTREAM_SECRET), false, 'translated SSE error must never leak candidate.token');
    assert.match(body1, /\[REDACTED\]/);
    const errFrame1 = parseSse(body1).find(f => f.event === 'error');
    assert.ok(errFrame1);
    assert.match(JSON.parse(errFrame1.data).error.message, /\[REDACTED\]/);

    // 2) Same-protocol passthrough SSE error (even split across TCP chunks) redacts candidate.token.
    const codexEp = gw.endpointFor('codex');
    mode = 'passthrough-sse-split-secret';
    const r2 = await fetch(`${codexEp.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': codexEp.token },
      body: JSON.stringify({ model: 'm1', max_tokens: 32, messages: [{ role: 'user', content: 'hi' }], stream: true }),
    });
    assert.equal(r2.status, 200);
    const body2 = await r2.text();
    assert.equal(body2.includes(UPSTREAM_SECRET), false, 'passthrough SSE error must never leak candidate.token');
    assert.match(body2, /\[REDACTED\]/);

    // 3) Non-2xx upstream error body redacts candidate.token.
    mode = 'http-401';
    const r3 = await fetch(`${claudeEp.v1Url}/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': claudeEp.token },
      body: JSON.stringify({ model: 'm1', max_tokens: 32, messages: [{ role: 'user', content: 'hi' }], stream: false }),
    });
    assert.equal(r3.status, 401);
    const body3 = await r3.text();
    assert.equal(body3.includes(UPSTREAM_SECRET), false, 'non-2xx error body must never leak candidate.token');
    assert.match(body3, /\[REDACTED\]/);
  } finally {
    await gw.close();
    await leakyUpstream.close();
  }
});
