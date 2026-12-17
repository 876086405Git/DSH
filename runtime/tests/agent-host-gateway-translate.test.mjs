// Unit tests for four-protocol request, response, and SSE stream translation.
//   node --test runtime/tests/agent-host-gateway-translate.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  TranslateError,
  createLruCache,
  createSseParser,
  createStreamTranslator,
  estimateAnthropicInputTokens,
  sanitizeGeminiSchema,
  translateRequest,
  translateResponse,
} from '../agent-host/lib/agents/gateway-translate.js';

function parseSseFrames(raw) {
  const frames = [];
  const parser = createSseParser(f => frames.push(f));
  parser.push(raw);
  parser.flush();
  return frames;
}

function runFragmentedStream(fromProtocol, toProtocol, rawSse, opts = {}, chunkSize = 7) {
  const translator = createStreamTranslator(fromProtocol, toProtocol, opts);
  const out = [];
  for (let i = 0; i < rawSse.length; i += chunkSize) {
    out.push(...translator.push(rawSse.slice(i, i + chunkSize)).frames);
  }
  out.push(...translator.finish().frames);
  return parseSseFrames(out.join(''));
}

test('Responses -> OpenAI Chat / Anthropic / Gemini request mapping covers tools, images, reasoning, and stripping', () => {
  const responsesReq = {
    model: 'gpt-5.4',
    instructions: 'You are concise.',
    store: false,
    include: ['reasoning.encrypted_content'],
    prompt_cache_key: 'cache-1',
    truncation: 'auto',
    max_output_tokens: 1024,
    temperature: 0.4,
    reasoning: { effort: 'high' },
    parallel_tool_calls: false,
    input: [
      { type: 'message', role: 'developer', content: 'Follow strict JSON.' },
      {
        type: 'message',
        role: 'user',
        content: [
          { type: 'input_text', text: 'Inspect this image and call tools.' },
          { type: 'input_image', image_url: 'data:image/png;base64,AAAA' },
        ],
      },
      { type: 'reasoning', summary: [{ type: 'summary_text', text: 'secret thought' }], encrypted_content: 'enc_blob_xyz' },
      { type: 'function_call', call_id: 'call_1', name: 'read_file', arguments: '{"path":"a.txt"}' },
      { type: 'function_call', call_id: 'call_2', name: 'list_dir', arguments: '{"dir":"."}' },
      { type: 'function_call_output', call_id: 'call_1', output: 'hello world' },
      { type: 'function_call_output', call_id: 'call_2', output: 'a.txt\nb.txt' },
    ],
    tools: [
      {
        type: 'function',
        name: 'read_file',
        description: 'Read a file',
        parameters: {
          $schema: 'https://json-schema.org/draft/2020-12/schema',
          type: 'object',
          additionalProperties: false,
          properties: {
            path: { type: ['string', 'null'], default: 'README.md' },
            mode: { const: 'utf8' },
          },
          required: ['path', 'missing_field'],
        },
      },
      { type: 'web_search', search_context_size: 'medium' },
      { type: 'custom', name: 'internal_patch' },
    ],
    tool_choice: { type: 'function', name: 'read_file' },
    stream: true,
  };

  // 1) To OpenAI Chat Completions
  const chat = translateRequest('responses', 'openai', responsesReq, { model: 'deepseek-chat' }).body;
  assert.equal(chat.model, 'deepseek-chat');
  assert.equal(chat.store, undefined);
  assert.equal(chat.include, undefined);
  assert.equal(chat.prompt_cache_key, undefined);
  assert.equal(chat.truncation, undefined);
  assert.equal(chat.reasoning_effort, undefined); // only forwarded with passReasoningEffort
  assert.deepEqual(chat.stream_options, { include_usage: true });
  assert.equal(chat.max_completion_tokens, 1024);
  assert.equal(chat.parallel_tool_calls, false);
  assert.equal(chat.tools.length, 1);
  assert.equal(chat.tools[0].function.name, 'read_file');
  assert.deepEqual(chat.tool_choice, { type: 'function', function: { name: 'read_file' } });
  assert.equal(chat.messages[0].role, 'system');
  assert.match(chat.messages[0].content, /You are concise\./);
  assert.match(chat.messages[0].content, /Follow strict JSON\./);
  assert.equal(chat.messages[2].role, 'assistant');
  assert.equal(chat.messages[2].tool_calls.length, 2);
  assert.equal(chat.messages[3].role, 'tool');
  assert.equal(chat.messages[3].tool_call_id, 'call_1');
  assert.equal(chat.messages[4].role, 'tool');
  assert.equal(chat.messages[4].tool_call_id, 'call_2');
  assert.equal(JSON.stringify(chat).includes('enc_blob_xyz'), false);

  const chatWithReasoning = translateRequest('responses', 'openai', responsesReq, {
    model: 'o3',
    passReasoningEffort: true,
    omitStreamOptions: true,
    legacyMaxTokens: true,
  }).body;
  assert.equal(chatWithReasoning.reasoning_effort, 'high');
  assert.equal(chatWithReasoning.stream_options, undefined);
  assert.equal(chatWithReasoning.max_tokens, 1024);

  // 2) To Anthropic Messages
  const anth = translateRequest('responses', 'anthropic', responsesReq, { model: 'claude-sonnet-4-6' }).body;
  assert.equal(anth.model, 'claude-sonnet-4-6');
  assert.match(anth.system, /You are concise\./);
  assert.match(anth.system, /Follow strict JSON\./);
  assert.deepEqual(anth.thinking, { type: 'enabled', budget_tokens: 16384 });
  assert.ok(anth.max_tokens > 16384, 'Anthropic max_tokens must exceed thinking budget_tokens');
  assert.equal(anth.temperature, undefined, 'temperature must be stripped when thinking is enabled');
  assert.deepEqual(anth.tool_choice, { type: 'tool', name: 'read_file', disable_parallel_tool_use: true });
  assert.equal(anth.tools.length, 1);
  assert.equal(anth.messages[0].content[1].source.type, 'base64');
  assert.equal(anth.messages[1].role, 'assistant');
  assert.equal(anth.messages[1].content.length, 2);
  assert.deepEqual(anth.messages[1].content[0].input, { path: 'a.txt' });
  // Consecutive tool results merged into a single user message.
  assert.equal(anth.messages[2].role, 'user');
  assert.equal(anth.messages[2].content.length, 2);
  assert.equal(anth.messages[2].content[0].type, 'tool_result');
  assert.equal(anth.messages[2].content[1].tool_use_id, 'call_2');

  // 3) To Gemini
  const gem = translateRequest('responses', 'gemini', responsesReq, { model: 'gemini-2.5-pro' }).body;
  assert.match(gem.systemInstruction.parts[0].text, /Follow strict JSON\./);
  assert.deepEqual(gem.generationConfig.thinkingConfig, { thinkingBudget: 16384, includeThoughts: true });
  assert.deepEqual(gem.toolConfig, { functionCallingConfig: { mode: 'ANY', allowedFunctionNames: ['read_file'] } });
  const decl = gem.tools[0].functionDeclarations[0];
  assert.equal(decl.parameters.$schema, undefined);
  assert.equal(decl.parameters.additionalProperties, undefined);
  assert.equal(decl.parameters.properties.path.type, 'string');
  assert.equal(decl.parameters.properties.path.nullable, true);
  assert.equal(decl.parameters.properties.path.default, undefined);
  assert.deepEqual(decl.parameters.properties.mode.enum, ['utf8']);
  assert.deepEqual(decl.parameters.required, ['path']);
  // functionResponse must reverse-lookup call_id -> function name and wrap response as JSON object.
  const frParts = gem.contents[2].parts;
  assert.equal(frParts[0].functionResponse.name, 'read_file');
  assert.deepEqual(frParts[0].functionResponse.response, { result: 'hello world' });
  assert.equal(frParts[1].functionResponse.name, 'list_dir');
});

test('Responses previous_response_id expands from LRU cache and throws 400 on cache miss', () => {
  const responseStore = createLruCache(10);
  responseStore.set('resp_turn1', {
    instructions: 'Be brief.',
    items: [
      { type: 'message', role: 'user', content: 'What is 2+2?' },
      { type: 'function_call', call_id: 'call_calc', name: 'calc', arguments: '{"expr":"2+2"}' },
    ],
  });

  const { body: gem } = translateRequest('responses', 'gemini', {
    model: 'gpt-5',
    previous_response_id: 'resp_turn1',
    input: [{ type: 'function_call_output', call_id: 'call_calc', output: '4' }],
  }, { model: 'gemini-2.5-pro', responseStore });

  assert.equal(gem.systemInstruction.parts[0].text, 'Be brief.');
  assert.equal(gem.contents.length, 3);
  assert.equal(gem.contents[2].parts[0].functionResponse.name, 'calc');
  assert.deepEqual(gem.contents[2].parts[0].functionResponse.response, { result: '4' });

  assert.throws(
    () => translateRequest('responses', 'openai', {
      model: 'gpt-5',
      previous_response_id: 'resp_missing',
      input: 'hello',
    }, { responseStore }),
    err => err instanceof TranslateError && err.status === 400 && err.code === 'previous_response_not_found',
  );
});

test('Anthropic -> OpenAI Chat / Responses / Gemini strips cache_control, thinking signatures, and splits mixed tool_result', () => {
  const anthReq = {
    model: 'claude-sonnet-4-6',
    max_tokens: 4096,
    system: [
      { type: 'text', text: 'System prompt.', cache_control: { type: 'ephemeral' } },
    ],
    messages: [
      { role: 'user', content: [{ type: 'text', text: 'Run bash', cache_control: { type: 'ephemeral' } }] },
      {
        role: 'assistant',
        content: [
          { type: 'thinking', thinking: 'hmm', signature: 'anth_sig_secret' },
          { type: 'redacted_thinking', data: 'opaque' },
          { type: 'tool_use', id: 'toolu_1', name: 'bash', input: { cmd: 'ls' } },
        ],
      },
      {
        role: 'user',
        content: [
          { type: 'tool_result', tool_use_id: 'toolu_1', content: 'permission denied', is_error: true },
          { type: 'text', text: 'Try another command' },
        ],
      },
    ],
    tools: [
      { name: 'bash', description: 'Run command', input_schema: { type: 'object', properties: { cmd: { type: 'string' } } } },
      { type: 'web_search_20250305', name: 'web_search' }, // server tool without input_schema
    ],
    tool_choice: { type: 'any', disable_parallel_tool_use: true },
    stream: true,
  };

  const chat = translateRequest('anthropic', 'openai', anthReq, { model: 'gpt-4o' }).body;
  assert.equal(JSON.stringify(chat).includes('cache_control'), false);
  assert.equal(JSON.stringify(chat).includes('anth_sig_secret'), false);
  assert.equal(chat.tools.length, 1);
  assert.equal(chat.tool_choice, 'required');
  assert.equal(chat.parallel_tool_calls, false);
  // Mixed user turn splits into role:tool ([Error] prefix) + role:user
  assert.equal(chat.messages[3].role, 'tool');
  assert.equal(chat.messages[3].tool_call_id, 'toolu_1');
  assert.equal(chat.messages[3].content, '[Error] permission denied');
  assert.equal(chat.messages[4].role, 'user');
  assert.equal(chat.messages[4].content, 'Try another command');

  const gem = translateRequest('anthropic', 'gemini', anthReq, { model: 'gemini-2.5-pro' }).body;
  assert.equal(gem.contents[2].parts[0].functionResponse.name, 'bash');
  assert.deepEqual(gem.contents[2].parts[0].functionResponse.response, { error: 'permission denied' });
  assert.equal(gem.contents[2].parts[1].text, 'Try another command');

  const resp = translateRequest('anthropic', 'responses', anthReq, { model: 'gpt-5.4' }).body;
  assert.equal(resp.instructions, 'System prompt.');
  assert.equal(resp.tool_choice, 'required');
  assert.equal(resp.input.some(i => i.type === 'function_call' && i.call_id === 'toolu_1'), true);
  assert.equal(resp.input.some(i => i.type === 'function_call_output' && i.output === '[Error] permission denied'), true);
});

test('Gemini thoughtSignature LRU preserves opaque signature across tool-call turns for Anthropic/OpenAI clients', () => {
  const sigStore = createLruCache(32);

  // Turn 1: Gemini returns a functionCall without an id, carrying thoughtSignature
  const geminiResp = {
    candidates: [{
      content: {
        role: 'model',
        parts: [{
          functionCall: { name: 'get_weather', args: { city: 'Tokyo' } },
          thoughtSignature: 'opaque_gemini_sig_987',
        }],
      },
      finishReason: 'STOP',
    }],
    usageMetadata: { promptTokenCount: 12, candidatesTokenCount: 8, totalTokenCount: 20 },
  };

  const anthResp = translateResponse('gemini', 'anthropic', geminiResp, {
    model: 'claude-sonnet-4-6',
    thoughtSignatureStore: sigStore,
  });
  assert.equal(anthResp.stop_reason, 'tool_use');
  const toolBlock = anthResp.content.find(b => b.type === 'tool_use');
  assert.ok(toolBlock.id.startsWith('call_'));
  assert.equal(sigStore.get(toolBlock.id), 'opaque_gemini_sig_987');

  // Turn 2: Claude Code sends tool_use + tool_result back without knowing about thoughtSignature
  const turn2Gemini = translateRequest('anthropic', 'gemini', {
    model: 'claude-sonnet-4-6',
    messages: [
      { role: 'user', content: 'Weather in Tokyo?' },
      { role: 'assistant', content: [{ type: 'tool_use', id: toolBlock.id, name: 'get_weather', input: { city: 'Tokyo' } }] },
      { role: 'user', content: [{ type: 'tool_result', tool_use_id: toolBlock.id, content: '22C Sunny' }] },
    ],
  }, { model: 'gemini-2.5-pro', thoughtSignatureStore: sigStore }).body;

  assert.equal(turn2Gemini.contents[1].parts[0].thoughtSignature, 'opaque_gemini_sig_987');
  assert.equal(turn2Gemini.contents[2].parts[0].functionResponse.name, 'get_weather');
});

test('OpenAI Chat SSE -> Responses SSE emits exact Codex event sequence, monotonic sequence_number, and delayed usage', () => {
  const chatSse = [
    `data: ${JSON.stringify({ id: 'chatcmpl-1', model: 'deepseek-r1', choices: [{ index: 0, delta: { role: 'assistant', reasoning_content: 'Plan ' }, finish_reason: null }] })}\r\n\r\n`,
    `data: ${JSON.stringify({ id: 'chatcmpl-1', model: 'deepseek-r1', choices: [{ index: 0, delta: { reasoning_content: 'step.' }, finish_reason: null }] })}\r\n\r\n`,
    `data: ${JSON.stringify({ id: 'chatcmpl-1', model: 'deepseek-r1', choices: [{ index: 0, delta: { content: 'Hello ' }, finish_reason: null }] })}\r\n\r\n`,
    `data: ${JSON.stringify({ id: 'chatcmpl-1', model: 'deepseek-r1', choices: [{ index: 0, delta: { content: 'world' }, finish_reason: null }] })}\r\n\r\n`,
    `data: ${JSON.stringify({ id: 'chatcmpl-1', model: 'deepseek-r1', choices: [{ index: 0, delta: { tool_calls: [{ index: 0, id: 'call_a', type: 'function', function: { name: 'ping', arguments: '' } }] }, finish_reason: null }] })}\r\n\r\n`,
    `data: ${JSON.stringify({ id: 'chatcmpl-1', model: 'deepseek-r1', choices: [{ index: 0, delta: {}, finish_reason: 'tool_calls' }] })}\r\n\r\n`,
    // Delayed stream_options usage chunk arriving AFTER finish_reason
    `data: ${JSON.stringify({ id: 'chatcmpl-1', model: 'deepseek-r1', choices: [], usage: { prompt_tokens: 50, completion_tokens: 25, total_tokens: 75, prompt_tokens_details: { cached_tokens: 10 }, completion_tokens_details: { reasoning_tokens: 5 } } })}\r\n\r\n`,
    'data: [DONE]\r\n\r\n',
  ].join('');

  let completedMeta = null;
  const frames = runFragmentedStream('openai', 'responses', chatSse, {
    model: 'gpt-5.4',
    onResponsesCompleted: meta => { completedMeta = meta; },
  }, 5);

  const types = frames.map(f => f.event);
  assert.deepEqual(types, [
    'response.created',
    'response.in_progress',
    'response.output_item.added',
    'response.reasoning_summary_part.added',
    'response.reasoning_summary_text.delta',
    'response.reasoning_summary_text.delta',
    'response.reasoning_summary_text.done',
    'response.reasoning_summary_part.done',
    'response.output_item.done',
    'response.output_item.added',
    'response.content_part.added',
    'response.output_text.delta',
    'response.output_text.delta',
    'response.output_text.done',
    'response.content_part.done',
    'response.output_item.done',
    'response.output_item.added',
    'response.function_call_arguments.done',
    'response.output_item.done',
    'response.completed',
  ]);

  const payloads = frames.map(f => JSON.parse(f.data));
  payloads.forEach((p, idx) => assert.equal(p.sequence_number, idx));

  const completed = payloads[payloads.length - 1].response;
  assert.equal(completed.status, 'completed');
  assert.equal(completed.output.length, 3);
  assert.equal(completed.output[0].type, 'reasoning');
  assert.equal(completed.output[0].summary[0].text, 'Plan step.');
  assert.equal(completed.output[1].content[0].text, 'Hello world');
  assert.equal(completed.output[2].type, 'function_call');
  assert.equal(completed.output[2].arguments, '{}'); // empty args normalized to "{}"
  assert.deepEqual(completed.usage, {
    input_tokens: 50,
    output_tokens: 25,
    total_tokens: 75,
    input_tokens_details: { cached_tokens: 10 },
    output_tokens_details: { reasoning_tokens: 5 },
  });
  assert.ok(completedMeta && completedMeta.responseId === completed.id && completedMeta.outputItems.length === 3);
});

test('OpenAI Chat interleaved parallel tool calls -> Anthropic SSE emits strictly sequential blocks and forces stop_reason=tool_use', () => {
  // Upstream returns interleaved deltas for 2 tool calls AND buggy finish_reason:"stop"
  const chatSse = [
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [{ index: 0, delta: { role: 'assistant', reasoning_content: 'think' }, finish_reason: null }] })}\n\n`,
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [{ index: 0, delta: { content: 'Calling tools' }, finish_reason: null }] })}\n\n`,
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [{ index: 0, delta: { tool_calls: [{ index: 0, id: 'call_1', type: 'function', function: { name: 'alpha', arguments: '{"a":' } }] }, finish_reason: null }] })}\n\n`,
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [{ index: 0, delta: { tool_calls: [{ index: 1, id: 'call_2', type: 'function', function: { name: 'beta', arguments: '{"b":' } }] }, finish_reason: null }] })}\n\n`,
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [{ index: 0, delta: { tool_calls: [{ index: 0, function: { arguments: '1}' } }] }, finish_reason: null }] })}\n\n`,
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [{ index: 0, delta: { tool_calls: [{ index: 1, function: { arguments: '2}' } }] }, finish_reason: null }] })}\n\n`,
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] })}\n\n`,
    `data: ${JSON.stringify({ id: 'c1', model: 'gpt-4o', choices: [], usage: { prompt_tokens: 20, completion_tokens: 15, total_tokens: 35 } })}\n\n`,
    'data: [DONE]\n\n',
  ].join('');

  const frames = runFragmentedStream('openai', 'anthropic', chatSse, { model: 'claude-sonnet-4-6' }, 11);
  const events = frames.map(f => JSON.parse(f.data));

  // Verify strict non-overlapping block lifecycle: start(0)..stop(0), start(1)..stop(1), start(2)..stop(2), start(3)..stop(3)
  let openIdx = null;
  const startedIndices = [];
  for (const ev of events) {
    if (ev.type === 'content_block_start') {
      assert.equal(openIdx, null, `overlapping block start at index ${ev.index}`);
      openIdx = ev.index;
      startedIndices.push(ev.index);
    } else if (ev.type === 'content_block_stop') {
      assert.equal(ev.index, openIdx);
      openIdx = null;
    }
  }
  assert.deepEqual(startedIndices, [0, 1, 2, 3]);
  assert.equal(openIdx, null);

  // Thinking block emits signature_delta before stop
  const sigDelta = events.find(e => e.type === 'content_block_delta' && e.delta.type === 'signature_delta');
  assert.ok(sigDelta && sigDelta.index === 0);

  // Forced stop_reason: tool_use even though upstream sent finish_reason: stop
  const msgDelta = events.find(e => e.type === 'message_delta');
  assert.equal(msgDelta.delta.stop_reason, 'tool_use');
  assert.equal(msgDelta.usage.output_tokens, 15);
  assert.equal(events[events.length - 1].type, 'message_stop');
});

test('Anthropic SSE -> Gemini SSE & OpenAI Chat SSE preserve thinking, text, tool calls, and usage', () => {
  const anthSse = [
    `event: message_start\ndata: ${JSON.stringify({ type: 'message_start', message: { id: 'msg_1', model: 'claude-sonnet-4-6', usage: { input_tokens: 30, cache_read_input_tokens: 5 } } })}\n\n`,
    `event: content_block_start\ndata: ${JSON.stringify({ type: 'content_block_start', index: 0, content_block: { type: 'thinking', thinking: '' } })}\n\n`,
    `event: content_block_delta\ndata: ${JSON.stringify({ type: 'content_block_delta', index: 0, delta: { type: 'thinking_delta', thinking: 'pondering' } })}\n\n`,
    `event: content_block_stop\ndata: ${JSON.stringify({ type: 'content_block_stop', index: 0 })}\n\n`,
    `event: content_block_start\ndata: ${JSON.stringify({ type: 'content_block_start', index: 1, content_block: { type: 'text', text: '' } })}\n\n`,
    `event: content_block_delta\ndata: ${JSON.stringify({ type: 'content_block_delta', index: 1, delta: { type: 'text_delta', text: 'Done!' } })}\n\n`,
    `event: content_block_stop\ndata: ${JSON.stringify({ type: 'content_block_stop', index: 1 })}\n\n`,
    `event: content_block_start\ndata: ${JSON.stringify({ type: 'content_block_start', index: 2, content_block: { type: 'tool_use', id: 'toolu_9', name: 'finish', input: {} } })}\n\n`,
    `event: content_block_delta\ndata: ${JSON.stringify({ type: 'content_block_delta', index: 2, delta: { type: 'input_json_delta', partial_json: '{"ok":true}' } })}\n\n`,
    `event: content_block_stop\ndata: ${JSON.stringify({ type: 'content_block_stop', index: 2 })}\n\n`,
    `event: message_delta\ndata: ${JSON.stringify({ type: 'message_delta', delta: { stop_reason: 'tool_use' }, usage: { output_tokens: 12 } })}\n\n`,
    `event: message_stop\ndata: ${JSON.stringify({ type: 'message_stop' })}\n\n`,
  ].join('');

  // To Gemini SSE (data-only frames, no event: line)
  const gemFrames = runFragmentedStream('anthropic', 'gemini', anthSse, { model: 'gemini-2.5-pro' }, 13);
  assert.ok(gemFrames.every(f => f.event === null));
  const gemChunks = gemFrames.map(f => JSON.parse(f.data));
  assert.equal(gemChunks.some(c => c.candidates?.[0]?.content?.parts?.[0]?.thought === true), true);
  assert.equal(gemChunks.some(c => c.candidates?.[0]?.content?.parts?.[0]?.text === 'Done!'), true);
  const fcChunk = gemChunks.find(c => c.candidates?.[0]?.content?.parts?.[0]?.functionCall);
  assert.deepEqual(fcChunk.candidates[0].content.parts[0].functionCall, { id: 'toolu_9', name: 'finish', args: { ok: true } });
  const lastGem = gemChunks[gemChunks.length - 1];
  assert.equal(lastGem.usageMetadata.promptTokenCount, 30);
  assert.equal(lastGem.usageMetadata.candidatesTokenCount, 12);

  // To OpenAI Chat SSE
  const chatFrames = runFragmentedStream('anthropic', 'openai', anthSse, { model: 'gpt-4o' }, 9);
  assert.equal(chatFrames[chatFrames.length - 1].data, '[DONE]');
  const chatChunks = chatFrames.slice(0, -1).map(f => JSON.parse(f.data));
  assert.equal(chatChunks.some(c => c.choices?.[0]?.delta?.reasoning_content === 'pondering'), true);
  assert.equal(chatChunks.some(c => c.choices?.[0]?.delta?.content === 'Done!'), true);
  assert.equal(chatChunks.some(c => c.choices?.[0]?.finish_reason === 'tool_calls'), true);
  assert.equal(chatChunks[chatChunks.length - 1].usage.prompt_tokens, 30);
});

test('Gemini SSE -> Responses SSE stores thoughtSignature and generates missing call_id', () => {
  const sigStore = createLruCache(16);
  const gemSse = [
    `data: ${JSON.stringify({ candidates: [{ content: { role: 'model', parts: [{ text: 'checking', thought: true }] } }] })}\n\n`,
    `data: ${JSON.stringify({ candidates: [{ content: { role: 'model', parts: [{ functionCall: { name: 'lookup', args: { q: 'hi' } }, thoughtSignature: 'sig_stream_1' }] }, finishReason: 'STOP' }], usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 4, totalTokenCount: 14 } })}\n\n`,
  ].join('');

  const frames = runFragmentedStream('gemini', 'responses', gemSse, {
    model: 'gpt-5.4',
    thoughtSignatureStore: sigStore,
  }, 10);
  const completed = JSON.parse(frames[frames.length - 1].data).response;
  const fc = completed.output.find(item => item.type === 'function_call');
  assert.ok(fc && fc.call_id.startsWith('call_'));
  assert.equal(fc.arguments, '{"q":"hi"}');
  assert.equal(sigStore.get(fc.call_id), 'sig_stream_1');
});

test('Responses SSE -> Anthropic SSE and sanitizeGeminiSchema + token estimation helpers', () => {
  const respSse = [
    `event: response.created\ndata: ${JSON.stringify({ type: 'response.created', sequence_number: 0, response: { id: 'resp_9', model: 'gpt-5.4' } })}\n\n`,
    `event: response.output_text.delta\ndata: ${JSON.stringify({ type: 'response.output_text.delta', sequence_number: 1, delta: 'Hi there' })}\n\n`,
    `event: response.completed\ndata: ${JSON.stringify({ type: 'response.completed', sequence_number: 2, response: { id: 'resp_9', status: 'completed', usage: { input_tokens: 9, output_tokens: 3, total_tokens: 12 } } })}\n\n`,
  ].join('');

  const anthFrames = runFragmentedStream('responses', 'anthropic', respSse, { model: 'claude-sonnet-4-6' });
  const events = anthFrames.map(f => JSON.parse(f.data));
  assert.equal(events[0].type, 'message_start');
  assert.equal(events.find(e => e.type === 'content_block_delta').delta.text, 'Hi there');
  assert.equal(events.find(e => e.type === 'message_delta').delta.stop_reason, 'end_turn');
  assert.equal(events[events.length - 1].type, 'message_stop');

  const cleaned = sanitizeGeminiSchema({
    $schema: 'http://json-schema.org/draft-07/schema#',
    type: 'object',
    additionalProperties: false,
    properties: {
      opt: { anyOf: [{ type: 'string' }, { type: 'null' }], default: 'x' },
    },
  });
  assert.equal(cleaned.properties.opt.type, 'string');
  assert.equal(cleaned.properties.opt.nullable, true);
  assert.equal(cleaned.properties.opt.default, undefined);

  const asciiCount = estimateAnthropicInputTokens({ messages: [{ role: 'user', content: 'hello world' }] });
  const cjkCount = estimateAnthropicInputTokens({ messages: [{ role: 'user', content: '你好世界这是一段更长的中文输入测试内容' }] });
  assert.ok(asciiCount >= 1 && cjkCount > asciiCount);
});

test('Anthropic SSE encoder preserves complete JSON when 3 parallel tools finish out of order (t0 -> t2 -> t1)', () => {
  const sse = [
    `event: response.created\ndata: ${JSON.stringify({ type: 'response.created', sequence_number: 0, response: { id: 'resp_par', model: 'gpt-5.4' } })}\n\n`,
    `event: response.output_item.added\ndata: ${JSON.stringify({ type: 'response.output_item.added', sequence_number: 1, output_index: 0, item: { id: 'fc_0', type: 'function_call', call_id: 'call_0', name: 't0', arguments: '' } })}\n\n`,
    `event: response.output_item.added\ndata: ${JSON.stringify({ type: 'response.output_item.added', sequence_number: 2, output_index: 1, item: { id: 'fc_1', type: 'function_call', call_id: 'call_1', name: 't1', arguments: '' } })}\n\n`,
    `event: response.output_item.added\ndata: ${JSON.stringify({ type: 'response.output_item.added', sequence_number: 3, output_index: 2, item: { id: 'fc_2', type: 'function_call', call_id: 'call_2', name: 't2', arguments: '' } })}\n\n`,
    `event: response.function_call_arguments.delta\ndata: ${JSON.stringify({ type: 'response.function_call_arguments.delta', sequence_number: 4, output_index: 0, call_id: 'call_0', delta: '{"k":0}' })}\n\n`,
    `event: response.function_call_arguments.delta\ndata: ${JSON.stringify({ type: 'response.function_call_arguments.delta', sequence_number: 5, output_index: 1, call_id: 'call_1', delta: '{"partial":' })}\n\n`,
    `event: response.function_call_arguments.delta\ndata: ${JSON.stringify({ type: 'response.function_call_arguments.delta', sequence_number: 6, output_index: 2, call_id: 'call_2', delta: '{"k":2}' })}\n\n`,
    // t0 finishes first -> activeBlock becomes null
    `event: response.output_item.done\ndata: ${JSON.stringify({ type: 'response.output_item.done', sequence_number: 7, output_index: 0, item: { id: 'fc_0', type: 'function_call', status: 'completed', call_id: 'call_0', name: 't0', arguments: '{"k":0}' } })}\n\n`,
    // t2 finishes BEFORE t1 receives its final delta -> must NOT flush un-ended t1
    `event: response.output_item.done\ndata: ${JSON.stringify({ type: 'response.output_item.done', sequence_number: 8, output_index: 2, item: { id: 'fc_2', type: 'function_call', status: 'completed', call_id: 'call_2', name: 't2', arguments: '{"k":2}' } })}\n\n`,
    // t1 now sends remaining JSON delta and finishes
    `event: response.function_call_arguments.delta\ndata: ${JSON.stringify({ type: 'response.function_call_arguments.delta', sequence_number: 9, output_index: 1, call_id: 'call_1', delta: '1}' })}\n\n`,
    `event: response.output_item.done\ndata: ${JSON.stringify({ type: 'response.output_item.done', sequence_number: 10, output_index: 1, item: { id: 'fc_1', type: 'function_call', status: 'completed', call_id: 'call_1', name: 't1', arguments: '{"partial":1}' } })}\n\n`,
    `event: response.completed\ndata: ${JSON.stringify({ type: 'response.completed', sequence_number: 11, response: { id: 'resp_par', status: 'completed', usage: { input_tokens: 10, output_tokens: 20, total_tokens: 30 } } })}\n\n`,
  ].join('');

  const frames = runFragmentedStream('responses', 'anthropic', sse, { model: 'claude-sonnet-4-6' }, 17);
  const events = frames.map(f => JSON.parse(f.data));

  let openIdx = null;
  const tools = new Map();
  for (const ev of events) {
    if (ev.type === 'content_block_start') {
      assert.equal(openIdx, null, `overlapping block start at index ${ev.index}`);
      openIdx = ev.index;
      tools.set(ev.index, { id: ev.content_block.id, name: ev.content_block.name, json: '' });
    } else if (ev.type === 'content_block_delta' && ev.delta.type === 'input_json_delta') {
      tools.get(ev.index).json += ev.delta.partial_json;
    } else if (ev.type === 'content_block_stop') {
      assert.equal(ev.index, openIdx);
      openIdx = null;
    }
  }
  assert.equal(openIdx, null);
  assert.equal(tools.size, 3);

  const byName = Object.fromEntries([...tools.values()].map(t => [t.name, JSON.parse(t.json)]));
  assert.deepEqual(byName, { t0: { k: 0 }, t1: { partial: 1 }, t2: { k: 2 } });
  assert.equal(events.find(e => e.type === 'message_delta').delta.stop_reason, 'tool_use');
});
