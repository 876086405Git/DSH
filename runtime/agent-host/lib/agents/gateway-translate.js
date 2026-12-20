// Bidirectional request, response, and SSE stream translation across
// Anthropic Messages, OpenAI Responses, OpenAI Chat Completions, and Gemini.
// Uses a hub-and-spoke Canonical IR so each protocol only needs one decoder
// and one encoder instead of 12 pairwise adapters.
import { randomBytes } from 'node:crypto';

export class TranslateError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export function createLruCache(maxSize = 500) {
  const map = new Map();
  return {
    get(key) {
      if (!map.has(key)) return undefined;
      const value = map.get(key);
      map.delete(key);
      map.set(key, value);
      return value;
    },
    set(key, value) {
      if (map.has(key)) map.delete(key);
      else if (map.size >= maxSize) {
        const oldest = map.keys().next().value;
        map.delete(oldest);
      }
      map.set(key, value);
    },
    has(key) { return map.has(key); },
    delete(key) { return map.delete(key); },
    clear() { map.clear(); },
    get size() { return map.size; },
  };
}

const isObj = v => typeof v === 'object' && v !== null && !Array.isArray(v);
const genId = prefix => `${prefix}_${randomBytes(8).toString('hex')}`;
const nowSec = () => Math.floor(Date.now() / 1000);

function safeParseJsonObj(raw) {
  if (isObj(raw)) return raw;
  if (typeof raw !== 'string' || !raw.trim()) return {};
  try {
    const parsed = JSON.parse(raw);
    return isObj(parsed) ? parsed : { value: parsed };
  } catch {
    return {};
  }
}

function stringifyArgs(args) {
  if (typeof args === 'string') return args.trim() ? args : '{}';
  if (args === undefined || args === null) return '{}';
  return JSON.stringify(args);
}

function parseDataUri(url) {
  if (typeof url !== 'string') return null;
  const match = /^data:([^;,]+);base64,(.*)$/is.exec(url);
  if (!match) return null;
  return { mimeType: match[1].trim() || 'image/png', data: match[2] };
}

function effortToBudget(effort) {
  switch (effort) {
    case 'minimal':
    case 'low': return 2048;
    case 'high':
    case 'xhigh': return 16384;
    default: return 8192;
  }
}

function budgetToEffort(budget) {
  if (typeof budget !== 'number' || !Number.isFinite(budget)) return 'medium';
  if (budget <= 4096) return 'low';
  if (budget <= 12288) return 'medium';
  return 'high';
}

function extractText(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return content == null ? '' : JSON.stringify(content);
  return content.map(part => {
    if (typeof part === 'string') return part;
    if (!isObj(part)) return '';
    if (typeof part.text === 'string') return part.text;
    if (typeof part.content === 'string') return part.content;
    return JSON.stringify(part);
  }).filter(Boolean).join('\n');
}

function pushMessage(messages, role, parts) {
  if (!parts || parts.length === 0) return;
  const prev = messages[messages.length - 1];
  if (prev && prev.role === role) {
    prev.parts.push(...parts);
  } else {
    messages.push({ role, parts: [...parts] });
  }
}

/** Heuristic token count for Anthropic `/v1/messages/count_tokens` when upstream cannot serve it. */
export function estimateAnthropicInputTokens(body) {
  const payload = JSON.stringify({
    system: body?.system ?? null,
    messages: body?.messages ?? [],
    tools: body?.tools ?? [],
  });
  let ascii = 0;
  let nonAscii = 0;
  for (let i = 0; i < payload.length; i += 1) {
    if (payload.charCodeAt(i) < 128) ascii += 1;
    else nonAscii += 1;
  }
  return Math.max(1, Math.ceil(ascii / 4 + nonAscii / 1.5));
}

const GEMINI_STRIP_KEYS = new Set([
  '$schema', '$id', '$comment', '$defs', 'definitions',
  'additionalProperties', 'const', 'default', 'examples',
  'exclusiveMinimum', 'exclusiveMaximum', 'propertyNames',
  'patternProperties', 'minProperties', 'maxProperties',
  'uniqueItems', 'contentMediaType', 'contentEncoding',
]);

/** Strips JSON Schema keywords rejected by Gemini REST API / older Gemini relays. */
export function sanitizeGeminiSchema(schema) {
  if (!isObj(schema)) return { type: 'object', properties: {} };
  const out = {};
  if (schema.const !== undefined && schema.enum === undefined
    && (typeof schema.const === 'string' || typeof schema.const === 'number' || typeof schema.const === 'boolean')) {
    out.enum = [schema.const];
  }
  for (const [key, value] of Object.entries(schema)) {
    if (GEMINI_STRIP_KEYS.has(key) || value === undefined) continue;
    if (key === 'type' && Array.isArray(value)) {
      const nonNull = value.filter(t => t !== 'null');
      out.type = nonNull[0] ?? 'string';
      if (value.includes('null')) out.nullable = true;
      continue;
    }
    if ((key === 'anyOf' || key === 'oneOf') && Array.isArray(value)) {
      const nonNull = value.filter(v => !(isObj(v) && v.type === 'null'));
      if (nonNull.length === 1 && value.length > 1) {
        Object.assign(out, sanitizeGeminiSchema(nonNull[0]), { nullable: true });
      } else {
        out[key] = nonNull.map(v => sanitizeGeminiSchema(v));
      }
      continue;
    }
    if (key === 'properties' && isObj(value)) {
      const props = {};
      for (const [pk, pv] of Object.entries(value)) props[pk] = sanitizeGeminiSchema(pv);
      out.properties = props;
      continue;
    }
    if (key === 'items') {
      out.items = Array.isArray(value) ? sanitizeGeminiSchema(value[0]) : sanitizeGeminiSchema(value);
      continue;
    }
    if (key === 'allOf' && Array.isArray(value)) {
      out.allOf = value.map(v => sanitizeGeminiSchema(v));
      continue;
    }
    out[key] = value;
  }
  if (out.required && Array.isArray(out.required) && isObj(out.properties)) {
    out.required = out.required.filter(k => Object.hasOwn(out.properties, k));
    if (out.required.length === 0) delete out.required;
  }
  if (!out.type && out.properties) out.type = 'object';
  return out;
}

// ---------------------------------------------------------------------------
// Request decoders -> Canonical IR
// ---------------------------------------------------------------------------

function normalizeResponsesInputItems(input) {
  if (typeof input === 'string') {
    return [{ type: 'message', role: 'user', content: input }];
  }
  return Array.isArray(input) ? [...input] : [];
}

function decodeResponsesRequest(body, opts = {}) {
  const rawItems = normalizeResponsesInputItems(body.input);
  let expandedItems = rawItems;
  let effectiveInstructions = typeof body.instructions === 'string' ? body.instructions : undefined;

  if (body.previous_response_id && opts.expandPreviousResponse !== false) {
    const prev = opts.responseStore?.get(body.previous_response_id);
    if (!prev) {
      throw new TranslateError(400, 'previous_response_not_found', `previous_response_id "${body.previous_response_id}" not found in gateway history`);
    }
    expandedItems = [...prev.items, ...rawItems];
    if (effectiveInstructions === undefined && prev.instructions !== undefined) {
      effectiveInstructions = prev.instructions;
    }
  }

  const system = [];
  if (effectiveInstructions) system.push(effectiveInstructions);

  const messages = [];
  const callIdToName = new Map();

  for (const item of expandedItems) {
    if (!isObj(item)) continue;
    const type = item.type ?? (item.role ? 'message' : undefined);

    if (type === 'message') {
      const role = item.role ?? 'user';
      if (role === 'system' || role === 'developer') {
        const text = extractText(item.content);
        if (text) system.push(text);
        continue;
      }
      const normRole = role === 'assistant' ? 'assistant' : 'user';
      const parts = [];
      if (typeof item.content === 'string') {
        parts.push({ type: 'text', text: item.content });
      } else if (Array.isArray(item.content)) {
        for (const block of item.content) {
          if (typeof block === 'string') {
            parts.push({ type: 'text', text: block });
          } else if (!isObj(block)) {
            continue;
          } else if (block.type === 'input_text' || block.type === 'output_text' || block.type === 'text') {
            parts.push({ type: 'text', text: block.text ?? '' });
          } else if (block.type === 'refusal') {
            parts.push({ type: 'text', text: block.refusal ?? '' });
          } else if (block.type === 'input_image') {
            const rawUrl = typeof block.image_url === 'string' ? block.image_url : block.image_url?.url;
            if (rawUrl) {
              const parsed = parseDataUri(rawUrl);
              parts.push(parsed
                ? { type: 'image', mimeType: parsed.mimeType, data: parsed.data, url: rawUrl }
                : { type: 'image', url: rawUrl });
            }
          }
        }
      }
      pushMessage(messages, normRole, parts);
      continue;
    }

    if (type === 'function_call') {
      const id = item.call_id || item.id || genId('call');
      const name = item.name || 'tool';
      const argsStr = stringifyArgs(item.arguments);
      callIdToName.set(id, name);
      pushMessage(messages, 'assistant', [{
        type: 'tool_call',
        id,
        name,
        arguments: argsStr,
        argsObj: safeParseJsonObj(argsStr),
      }]);
      continue;
    }

    if (type === 'function_call_output') {
      const id = item.call_id || item.id || '';
      const name = callIdToName.get(id);
      const output = extractText(item.output);
      pushMessage(messages, 'user', [{
        type: 'tool_result',
        id,
        name,
        content: output,
        isError: false,
      }]);
      continue;
    }

    // Reasoning items: encrypted_content is OpenAI-specific and must be stripped cross-protocol.
    if (type === 'reasoning') {
      const summaryText = Array.isArray(item.summary)
        ? item.summary.map(s => s?.text ?? '').filter(Boolean).join('\n')
        : '';
      if (summaryText) {
        pushMessage(messages, 'assistant', [{ type: 'thinking', text: summaryText }]);
      }
    }
  }

  // Filter to function tools only; strip Codex/OpenAI server-side tools (web_search, custom, etc.).
  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const t of body.tools) {
      if (!isObj(t)) continue;
      if (t.type === 'function') {
        const name = t.name || t.function?.name;
        if (!name) continue;
        tools.push({
          name,
          description: t.description ?? t.function?.description,
          parameters: t.parameters ?? t.function?.parameters ?? { type: 'object', properties: {} },
        });
      }
    }
  }

  let toolChoice;
  if (typeof body.tool_choice === 'string') {
    if (body.tool_choice === 'auto' || body.tool_choice === 'none' || body.tool_choice === 'required') {
      toolChoice = { type: body.tool_choice };
    }
  } else if (isObj(body.tool_choice) && body.tool_choice.type === 'function') {
    const name = body.tool_choice.name || body.tool_choice.function?.name;
    if (name) toolChoice = { type: 'tool', name };
  }

  let reasoning;
  if (isObj(body.reasoning) && typeof body.reasoning.effort === 'string') {
    reasoning = { effort: body.reasoning.effort, budgetTokens: effortToBudget(body.reasoning.effort) };
  }

  return {
    model: opts.model ?? body.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls: typeof body.parallel_tool_calls === 'boolean' ? body.parallel_tool_calls : undefined,
    maxTokens: typeof body.max_output_tokens === 'number' ? body.max_output_tokens : undefined,
    temperature: typeof body.temperature === 'number' ? body.temperature : undefined,
    topP: typeof body.top_p === 'number' ? body.top_p : undefined,
    stopSequences: undefined,
    reasoning,
    stream: Boolean(body.stream),
    _responsesHistory: { instructions: effectiveInstructions, items: expandedItems },
  };
}

function decodeAnthropicRequest(body, opts = {}) {
  const system = [];
  if (typeof body.system === 'string' && body.system) {
    system.push(body.system);
  } else if (Array.isArray(body.system)) {
    for (const block of body.system) {
      if (typeof block === 'string' && block) system.push(block);
      else if (isObj(block) && block.type === 'text' && typeof block.text === 'string' && block.text) {
        system.push(block.text);
      }
    }
  }

  const messages = [];
  const callIdToName = new Map();

  for (const msg of Array.isArray(body.messages) ? body.messages : []) {
    if (!isObj(msg)) continue;
    const role = msg.role === 'assistant' ? 'assistant' : 'user';
    const parts = [];
    if (typeof msg.content === 'string') {
      parts.push({ type: 'text', text: msg.content });
    } else if (Array.isArray(msg.content)) {
      for (const block of msg.content) {
        if (typeof block === 'string') {
          parts.push({ type: 'text', text: block });
        } else if (!isObj(block)) {
          continue;
        } else if (block.type === 'text') {
          parts.push({ type: 'text', text: block.text ?? '' });
        } else if (block.type === 'image' && isObj(block.source)) {
          if (block.source.type === 'base64') {
            parts.push({ type: 'image', mimeType: block.source.media_type || 'image/png', data: block.source.data });
          } else if (block.source.type === 'url' && block.source.url) {
            parts.push({ type: 'image', url: block.source.url });
          }
        } else if (block.type === 'tool_use') {
          const id = block.id || genId('call');
          const name = block.name || 'tool';
          const argsObj = isObj(block.input) ? block.input : safeParseJsonObj(block.input);
          callIdToName.set(id, name);
          parts.push({ type: 'tool_call', id, name, arguments: JSON.stringify(argsObj), argsObj });
        } else if (block.type === 'tool_result') {
          const id = block.tool_use_id || '';
          const name = callIdToName.get(id);
          parts.push({
            type: 'tool_result',
            id,
            name,
            content: extractText(block.content),
            isError: Boolean(block.is_error),
          });
        }
        // thinking / redacted_thinking carry Anthropic-bound signatures; strip cross-protocol.
      }
    }
    pushMessage(messages, role, parts);
  }

  // Filter out Anthropic server-side tools (which lack `input_schema`).
  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const t of body.tools) {
      if (!isObj(t) || !t.name || !isObj(t.input_schema)) continue;
      tools.push({ name: t.name, description: t.description, parameters: t.input_schema });
    }
  }

  let toolChoice;
  let parallelToolCalls;
  if (isObj(body.tool_choice)) {
    const tc = body.tool_choice;
    if (tc.type === 'auto') toolChoice = { type: 'auto' };
    else if (tc.type === 'any') toolChoice = { type: 'required' };
    else if (tc.type === 'none') toolChoice = { type: 'none' };
    else if (tc.type === 'tool' && tc.name) toolChoice = { type: 'tool', name: tc.name };
    if (tc.disable_parallel_tool_use === true) parallelToolCalls = false;
  }

  let reasoning;
  if (isObj(body.thinking)) {
    if (body.thinking.type === 'enabled') {
      const budgetTokens = typeof body.thinking.budget_tokens === 'number' ? body.thinking.budget_tokens : 8192;
      reasoning = { budgetTokens, effort: budgetToEffort(budgetTokens) };
    } else if (body.thinking.type === 'adaptive') {
      reasoning = { effort: 'medium', budgetTokens: 8192 };
    }
  }

  return {
    model: opts.model ?? body.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls,
    maxTokens: typeof body.max_tokens === 'number' ? body.max_tokens : undefined,
    temperature: typeof body.temperature === 'number' ? body.temperature : undefined,
    topP: typeof body.top_p === 'number' ? body.top_p : undefined,
    stopSequences: Array.isArray(body.stop_sequences) ? body.stop_sequences : undefined,
    reasoning,
    stream: Boolean(body.stream),
  };
}

function decodeOpenAIChatRequest(body, opts = {}) {
  const system = [];
  const messages = [];
  const callIdToName = new Map();

  for (const msg of Array.isArray(body.messages) ? body.messages : []) {
    if (!isObj(msg)) continue;
    if (msg.role === 'system' || msg.role === 'developer') {
      const text = extractText(msg.content);
      if (text) system.push(text);
      continue;
    }
    if (msg.role === 'tool') {
      const id = msg.tool_call_id || '';
      const name = msg.name || callIdToName.get(id);
      pushMessage(messages, 'user', [{
        type: 'tool_result',
        id,
        name,
        content: extractText(msg.content),
        isError: false,
      }]);
      continue;
    }
    if (msg.role === 'assistant') {
      const parts = [];
      if (typeof msg.content === 'string' && msg.content) {
        parts.push({ type: 'text', text: msg.content });
      } else if (Array.isArray(msg.content)) {
        const text = extractText(msg.content);
        if (text) parts.push({ type: 'text', text });
      }
      if (Array.isArray(msg.tool_calls)) {
        for (const tc of msg.tool_calls) {
          if (!isObj(tc)) continue;
          const id = tc.id || genId('call');
          const name = tc.function?.name || tc.name || 'tool';
          const argsStr = stringifyArgs(tc.function?.arguments ?? tc.arguments);
          callIdToName.set(id, name);
          parts.push({ type: 'tool_call', id, name, arguments: argsStr, argsObj: safeParseJsonObj(argsStr) });
        }
      }
      pushMessage(messages, 'assistant', parts);
      continue;
    }

    // user
    const parts = [];
    if (typeof msg.content === 'string') {
      parts.push({ type: 'text', text: msg.content });
    } else if (Array.isArray(msg.content)) {
      for (const block of msg.content) {
        if (typeof block === 'string') {
          parts.push({ type: 'text', text: block });
        } else if (!isObj(block)) {
          continue;
        } else if (block.type === 'text') {
          parts.push({ type: 'text', text: block.text ?? '' });
        } else if (block.type === 'image_url') {
          const rawUrl = typeof block.image_url === 'string' ? block.image_url : block.image_url?.url;
          if (rawUrl) {
            const parsed = parseDataUri(rawUrl);
            parts.push(parsed
              ? { type: 'image', mimeType: parsed.mimeType, data: parsed.data, url: rawUrl }
              : { type: 'image', url: rawUrl });
          }
        }
      }
    }
    pushMessage(messages, 'user', parts);
  }

  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const t of body.tools) {
      if (!isObj(t) || t.type !== 'function' || !t.function?.name) continue;
      tools.push({
        name: t.function.name,
        description: t.function.description,
        parameters: t.function.parameters ?? { type: 'object', properties: {} },
      });
    }
  }

  let toolChoice;
  if (typeof body.tool_choice === 'string') {
    if (body.tool_choice === 'auto' || body.tool_choice === 'none' || body.tool_choice === 'required') {
      toolChoice = { type: body.tool_choice };
    }
  } else if (isObj(body.tool_choice) && body.tool_choice.type === 'function' && body.tool_choice.function?.name) {
    toolChoice = { type: 'tool', name: body.tool_choice.function.name };
  }

  let reasoning;
  if (typeof body.reasoning_effort === 'string') {
    reasoning = { effort: body.reasoning_effort, budgetTokens: effortToBudget(body.reasoning_effort) };
  }

  const stopSequences = typeof body.stop === 'string' ? [body.stop]
    : Array.isArray(body.stop) ? body.stop.filter(s => typeof s === 'string') : undefined;

  return {
    model: opts.model ?? body.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls: typeof body.parallel_tool_calls === 'boolean' ? body.parallel_tool_calls : undefined,
    maxTokens: typeof body.max_completion_tokens === 'number' ? body.max_completion_tokens
      : typeof body.max_tokens === 'number' ? body.max_tokens : undefined,
    temperature: typeof body.temperature === 'number' ? body.temperature : undefined,
    topP: typeof body.top_p === 'number' ? body.top_p : undefined,
    stopSequences,
    reasoning,
    stream: Boolean(body.stream),
  };
}

function decodeGeminiRequest(body, opts = {}) {
  const system = [];
  const sysInstr = body.systemInstruction ?? body.system_instruction;
  if (isObj(sysInstr) && Array.isArray(sysInstr.parts)) {
    const text = sysInstr.parts.map(p => (typeof p?.text === 'string' ? p.text : '')).filter(Boolean).join('\n');
    if (text) system.push(text);
  }

  const messages = [];
  const callQueueByName = new Map();

  for (const content of Array.isArray(body.contents) ? body.contents : []) {
    if (!isObj(content)) continue;
    const role = content.role === 'model' ? 'assistant' : 'user';
    const parts = [];
    for (const part of Array.isArray(content.parts) ? content.parts : []) {
      if (!isObj(part)) continue;
      if (part.thought === true) continue; // Strip foreign thinking blocks cross-protocol.
      if (typeof part.text === 'string') {
        parts.push({ type: 'text', text: part.text });
      } else if (isObj(part.inlineData ?? part.inline_data)) {
        const inline = part.inlineData ?? part.inline_data;
        parts.push({ type: 'image', mimeType: inline.mimeType ?? inline.mime_type ?? 'image/png', data: inline.data });
      } else if (isObj(part.functionCall)) {
        const fc = part.functionCall;
        const id = fc.id || genId('call');
        const name = fc.name || 'tool';
        const argsObj = isObj(fc.args) ? fc.args : {};
        const sig = part.thoughtSignature ?? part.thought_signature;
        const queue = callQueueByName.get(name) ?? [];
        queue.push(id);
        callQueueByName.set(name, queue);
        parts.push({
          type: 'tool_call',
          id,
          name,
          arguments: JSON.stringify(argsObj),
          argsObj,
          ...(sig ? { thoughtSignature: sig } : {}),
        });
      } else if (isObj(part.functionResponse)) {
        const fr = part.functionResponse;
        const name = fr.name || 'tool';
        let id = fr.id;
        if (!id) {
          const queue = callQueueByName.get(name);
          id = queue?.shift() || genId('call');
        }
        const resp = fr.response;
        let isError = false;
        let text = '';
        if (isObj(resp)) {
          if (resp.error !== undefined) {
            isError = true;
            text = typeof resp.error === 'string' ? resp.error : JSON.stringify(resp.error);
          } else if (resp.result !== undefined) {
            text = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
          } else {
            text = JSON.stringify(resp);
          }
        } else if (resp !== undefined) {
          text = String(resp);
        }
        parts.push({ type: 'tool_result', id, name, content: text, isError });
      }
    }
    pushMessage(messages, role, parts);
  }

  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const toolGroup of body.tools) {
      const decls = toolGroup?.functionDeclarations ?? toolGroup?.function_declarations;
      if (!Array.isArray(decls)) continue;
      for (const decl of decls) {
        if (!isObj(decl) || !decl.name) continue;
        tools.push({
          name: decl.name,
          description: decl.description,
          parameters: decl.parametersJsonSchema ?? decl.parameters ?? { type: 'object', properties: {} },
        });
      }
    }
  }

  let toolChoice;
  const fcc = body.toolConfig?.functionCallingConfig ?? body.tool_config?.function_calling_config;
  if (isObj(fcc)) {
    const mode = String(fcc.mode || '').toUpperCase();
    const allowed = fcc.allowedFunctionNames ?? fcc.allowed_function_names;
    if (mode === 'AUTO') toolChoice = { type: 'auto' };
    else if (mode === 'NONE') toolChoice = { type: 'none' };
    else if (mode === 'ANY') {
      toolChoice = Array.isArray(allowed) && allowed.length === 1
        ? { type: 'tool', name: allowed[0] }
        : { type: 'required' };
    }
  }

  const genCfg = body.generationConfig ?? body.generation_config ?? {};
  const thinkCfg = genCfg.thinkingConfig ?? genCfg.thinking_config;
  let reasoning;
  if (isObj(thinkCfg) && typeof thinkCfg.thinkingBudget === 'number' && thinkCfg.thinkingBudget > 0) {
    reasoning = { budgetTokens: thinkCfg.thinkingBudget, effort: budgetToEffort(thinkCfg.thinkingBudget) };
  }

  return {
    model: opts.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls: undefined,
    maxTokens: typeof genCfg.maxOutputTokens === 'number' ? genCfg.maxOutputTokens : undefined,
    temperature: typeof genCfg.temperature === 'number' ? genCfg.temperature : undefined,
    topP: typeof genCfg.topP === 'number' ? genCfg.topP : undefined,
    stopSequences: Array.isArray(genCfg.stopSequences) ? genCfg.stopSequences : undefined,
    reasoning,
    stream: Boolean(opts.stream),
  };
}

export function decodeRequest(protocol, body, opts = {}) {
  switch (protocol) {
    case 'responses': return decodeResponsesRequest(body, opts);
    case 'anthropic': return decodeAnthropicRequest(body, opts);
    case 'openai': return decodeOpenAIChatRequest(body, opts);
    case 'gemini': return decodeGeminiRequest(body, opts);
    default: throw new TranslateError(400, 'unsupported_protocol', `unsupported inbound protocol: ${protocol}`);
  }
}

// ---------------------------------------------------------------------------
// Request encoders: Canonical IR -> Target Protocol
// ---------------------------------------------------------------------------

function encodeOpenAIChatRequest(ir, opts = {}) {
  const messages = [];
  if (ir.system.length > 0) {
    messages.push({ role: 'system', content: ir.system.join('\n\n') });
  }

  for (const msg of ir.messages) {
    if (msg.role === 'user') {
      const toolResults = msg.parts.filter(p => p.type === 'tool_result');
      const otherParts = msg.parts.filter(p => p.type === 'text' || p.type === 'image');
      for (const tr of toolResults) {
        messages.push({
          role: 'tool',
          tool_call_id: tr.id,
          content: tr.isError ? `[Error] ${tr.content}` : tr.content,
        });
      }
      if (otherParts.length > 0) {
        const hasImage = otherParts.some(p => p.type === 'image');
        if (!hasImage) {
          messages.push({ role: 'user', content: otherParts.map(p => p.text).join('\n') });
        } else {
          messages.push({
            role: 'user',
            content: otherParts.map(p => (p.type === 'image'
              ? { type: 'image_url', image_url: { url: p.url || `data:${p.mimeType || 'image/png'};base64,${p.data}` } }
              : { type: 'text', text: p.text })),
          });
        }
      }
    } else {
      const textParts = msg.parts.filter(p => p.type === 'text' && p.text);
      const toolCalls = msg.parts.filter(p => p.type === 'tool_call');
      if (textParts.length === 0 && toolCalls.length === 0) continue;
      const entry = {
        role: 'assistant',
        content: textParts.length > 0 ? textParts.map(p => p.text).join('') : null,
      };
      if (toolCalls.length > 0) {
        entry.tool_calls = toolCalls.map(tc => ({
          id: tc.id,
          type: 'function',
          function: { name: tc.name, arguments: tc.arguments || '{}' },
        }));
      }
      messages.push(entry);
    }
  }

  const out = {
    model: opts.model ?? ir.model,
    messages,
    stream: Boolean(ir.stream),
  };

  if (ir.stream && !opts.omitStreamOptions) {
    out.stream_options = { include_usage: true };
  }
  if (ir.tools.length > 0) {
    out.tools = ir.tools.map(t => ({
      type: 'function',
      function: {
        name: t.name,
        ...(t.description ? { description: t.description } : {}),
        parameters: t.parameters ?? { type: 'object', properties: {} },
      },
    }));
  }
  if (ir.toolChoice) {
    if (ir.toolChoice.type === 'tool') {
      out.tool_choice = { type: 'function', function: { name: ir.toolChoice.name } };
    } else {
      out.tool_choice = ir.toolChoice.type;
    }
  }
  if (ir.parallelToolCalls !== undefined) out.parallel_tool_calls = ir.parallelToolCalls;
  if (ir.maxTokens !== undefined) {
    if (opts.legacyMaxTokens) out.max_tokens = ir.maxTokens;
    else out.max_completion_tokens = ir.maxTokens;
  }
  if (ir.temperature !== undefined) out.temperature = ir.temperature;
  if (ir.topP !== undefined) out.top_p = ir.topP;
  if (ir.stopSequences?.length) out.stop = ir.stopSequences;
  if (ir.reasoning?.effort && opts.passReasoningEffort) {
    out.reasoning_effort = ir.reasoning.effort;
  }
  return out;
}

function encodeAnthropicRequest(ir, opts = {}) {
  const messages = [];
  for (const msg of ir.messages) {
    const blocks = [];
    if (msg.role === 'user') {
      // Anthropic expects tool_result blocks ahead of trailing text/image blocks in a user message.
      for (const p of msg.parts) {
        if (p.type === 'tool_result') {
          blocks.push({
            type: 'tool_result',
            tool_use_id: p.id,
            content: p.content ?? '',
            ...(p.isError ? { is_error: true } : {}),
          });
        }
      }
      for (const p of msg.parts) {
        if (p.type === 'text' && (p.text || blocks.length === 0 && msg.parts.length === 1)) {
          blocks.push({ type: 'text', text: p.text || ' ' });
        } else if (p.type === 'image') {
          if (p.data) {
            blocks.push({ type: 'image', source: { type: 'base64', media_type: p.mimeType || 'image/png', data: p.data } });
          } else if (p.url) {
            blocks.push({ type: 'image', source: { type: 'url', url: p.url } });
          }
        }
      }
    } else {
      for (const p of msg.parts) {
        if (p.type === 'text' && p.text) {
          blocks.push({ type: 'text', text: p.text });
        } else if (p.type === 'tool_call') {
          blocks.push({
            type: 'tool_use',
            id: p.id,
            name: p.name,
            input: isObj(p.argsObj) ? p.argsObj : safeParseJsonObj(p.arguments),
          });
        }
      }
    }
    if (blocks.length === 0) continue;
    const prev = messages[messages.length - 1];
    if (prev && prev.role === msg.role) prev.content.push(...blocks);
    else messages.push({ role: msg.role, content: blocks });
  }

  let maxTokens = ir.maxTokens ?? 8192;
  const out = {
    model: opts.model ?? ir.model,
    max_tokens: maxTokens,
    messages,
    stream: Boolean(ir.stream),
  };

  if (ir.system.length > 0) out.system = ir.system.join('\n\n');
  if (ir.tools.length > 0) {
    out.tools = ir.tools.map(t => ({
      name: t.name,
      ...(t.description ? { description: t.description } : {}),
      input_schema: isObj(t.parameters) ? t.parameters : { type: 'object', properties: {} },
    }));
  }
  if (ir.toolChoice) {
    let tc;
    if (ir.toolChoice.type === 'auto') tc = { type: 'auto' };
    else if (ir.toolChoice.type === 'none') tc = { type: 'none' };
    else if (ir.toolChoice.type === 'required') tc = { type: 'any' };
    else if (ir.toolChoice.type === 'tool') tc = { type: 'tool', name: ir.toolChoice.name };
    if (tc) {
      if (ir.parallelToolCalls === false && tc.type !== 'none') tc.disable_parallel_tool_use = true;
      out.tool_choice = tc;
    }
  } else if (ir.parallelToolCalls === false && ir.tools.length > 0) {
    out.tool_choice = { type: 'auto', disable_parallel_tool_use: true };
  }

  if (ir.reasoning) {
    const budget = Math.max(1024, ir.reasoning.budgetTokens ?? effortToBudget(ir.reasoning.effort));
    if (maxTokens <= budget) maxTokens = budget + 4096;
    out.max_tokens = maxTokens;
    out.thinking = { type: 'enabled', budget_tokens: budget };
    // Anthropic rejects temperature/top_p when extended thinking is enabled.
  } else {
    if (ir.temperature !== undefined) out.temperature = ir.temperature;
    if (ir.topP !== undefined) out.top_p = ir.topP;
  }

  if (ir.stopSequences?.length) out.stop_sequences = ir.stopSequences;
  return out;
}

function encodeResponsesRequest(ir, opts = {}) {
  const input = [];
  for (const msg of ir.messages) {
    if (msg.role === 'user') {
      const toolResults = msg.parts.filter(p => p.type === 'tool_result');
      const otherParts = msg.parts.filter(p => p.type === 'text' || p.type === 'image');
      for (const tr of toolResults) {
        input.push({
          type: 'function_call_output',
          call_id: tr.id,
          output: tr.isError ? `[Error] ${tr.content}` : (tr.content ?? ''),
        });
      }
      if (otherParts.length > 0) {
        input.push({
          type: 'message',
          role: 'user',
          content: otherParts.map(p => (p.type === 'image'
            ? { type: 'input_image', image_url: p.url || `data:${p.mimeType || 'image/png'};base64,${p.data}` }
            : { type: 'input_text', text: p.text })),
        });
      }
    } else {
      const textParts = msg.parts.filter(p => p.type === 'text' && p.text);
      const toolCalls = msg.parts.filter(p => p.type === 'tool_call');
      if (textParts.length > 0) {
        input.push({
          type: 'message',
          role: 'assistant',
          content: textParts.map(p => ({ type: 'output_text', text: p.text })),
        });
      }
      for (const tc of toolCalls) {
        input.push({
          type: 'function_call',
          call_id: tc.id,
          name: tc.name,
          arguments: tc.arguments || '{}',
        });
      }
    }
  }

  const out = {
    model: opts.model ?? ir.model,
    input,
    stream: Boolean(ir.stream),
  };
  if (ir.system.length > 0) out.instructions = ir.system.join('\n\n');
  if (ir.tools.length > 0) {
    out.tools = ir.tools.map(t => ({
      type: 'function',
      name: t.name,
      ...(t.description ? { description: t.description } : {}),
      parameters: t.parameters ?? { type: 'object', properties: {} },
    }));
  }
  if (ir.toolChoice) {
    out.tool_choice = ir.toolChoice.type === 'tool'
      ? { type: 'function', name: ir.toolChoice.name }
      : ir.toolChoice.type;
  }
  if (ir.parallelToolCalls !== undefined) out.parallel_tool_calls = ir.parallelToolCalls;
  if (ir.maxTokens !== undefined) out.max_output_tokens = ir.maxTokens;
  if (ir.temperature !== undefined) out.temperature = ir.temperature;
  if (ir.topP !== undefined) out.top_p = ir.topP;
  if (ir.reasoning?.effort) out.reasoning = { effort: ir.reasoning.effort };
  return out;
}

function encodeGeminiRequest(ir, opts = {}) {
  const sigStore = opts.thoughtSignatureStore;
  const callIdToName = new Map();
  for (const msg of ir.messages) {
    for (const p of msg.parts) {
      if (p.type === 'tool_call' && p.id && p.name) callIdToName.set(p.id, p.name);
    }
  }

  const contents = [];
  for (const msg of ir.messages) {
    const role = msg.role === 'assistant' ? 'model' : 'user';
    const parts = [];
    for (const p of msg.parts) {
      if (p.type === 'text' && p.text) {
        parts.push({ text: p.text });
      } else if (p.type === 'image') {
        if (p.data) {
          parts.push({ inlineData: { mimeType: p.mimeType || 'image/png', data: p.data } });
        } else if (p.url) {
          parts.push({ text: `[image: ${p.url}]` });
        }
      } else if (p.type === 'tool_call') {
        const sig = p.thoughtSignature ?? sigStore?.get(p.id);
        parts.push({
          functionCall: {
            ...(p.id ? { id: p.id } : {}),
            name: p.name,
            args: isObj(p.argsObj) ? p.argsObj : safeParseJsonObj(p.arguments),
          },
          ...(sig ? { thoughtSignature: sig } : {}),
        });
      } else if (p.type === 'tool_result') {
        const name = p.name || callIdToName.get(p.id) || 'tool';
        parts.push({
          functionResponse: {
            ...(p.id ? { id: p.id } : {}),
            name,
            response: p.isError ? { error: p.content ?? '' } : { result: p.content ?? '' },
          },
        });
      }
    }
    if (parts.length === 0) continue;
    const prev = contents[contents.length - 1];
    if (prev && prev.role === role) prev.parts.push(...parts);
    else contents.push({ role, parts });
  }

  const out = { contents };
  if (ir.system.length > 0) {
    out.systemInstruction = { parts: [{ text: ir.system.join('\n\n') }] };
  }
  if (ir.tools.length > 0) {
    out.tools = [{
      functionDeclarations: ir.tools.map(t => ({
        name: t.name,
        ...(t.description ? { description: t.description } : {}),
        parameters: sanitizeGeminiSchema(t.parameters),
      })),
    }];
  }
  if (ir.toolChoice) {
    const cfg = {};
    if (ir.toolChoice.type === 'auto') cfg.mode = 'AUTO';
    else if (ir.toolChoice.type === 'none') cfg.mode = 'NONE';
    else if (ir.toolChoice.type === 'required') cfg.mode = 'ANY';
    else if (ir.toolChoice.type === 'tool') {
      cfg.mode = 'ANY';
      cfg.allowedFunctionNames = [ir.toolChoice.name];
    }
    out.toolConfig = { functionCallingConfig: cfg };
  }

  const genCfg = {};
  if (ir.maxTokens !== undefined) genCfg.maxOutputTokens = ir.maxTokens;
  if (ir.temperature !== undefined) genCfg.temperature = ir.temperature;
  if (ir.topP !== undefined) genCfg.topP = ir.topP;
  if (ir.stopSequences?.length) genCfg.stopSequences = ir.stopSequences;
  if (ir.reasoning) {
    genCfg.thinkingConfig = {
      thinkingBudget: ir.reasoning.budgetTokens ?? effortToBudget(ir.reasoning.effort),
      includeThoughts: true,
    };
  }
  if (Object.keys(genCfg).length > 0) out.generationConfig = genCfg;
  return out;
}

export function encodeRequest(protocol, ir, opts = {}) {
  switch (protocol) {
    case 'openai': return encodeOpenAIChatRequest(ir, opts);
    case 'anthropic': return encodeAnthropicRequest(ir, opts);
    case 'responses': return encodeResponsesRequest(ir, opts);
    case 'gemini': return encodeGeminiRequest(ir, opts);
    default: throw new TranslateError(400, 'unsupported_protocol', `unsupported upstream protocol: ${protocol}`);
  }
}

export function translateRequest(fromProtocol, toProtocol, body, opts = {}) {
  const ir = decodeRequest(fromProtocol, body, opts);
  const encoded = encodeRequest(toProtocol, ir, opts);
  return { ir, body: encoded };
}

// ---------------------------------------------------------------------------
// Non-streaming response decode -> CanonicalResponse -> encode
// ---------------------------------------------------------------------------

function normalizeFinishReason(reason, hasToolCalls) {
  if (hasToolCalls) return 'tool_calls';
  const r = String(reason || '').toLowerCase();
  if (r === 'length' || r === 'max_tokens' || r === 'incomplete') return 'length';
  if (r === 'tool_calls' || r === 'tool_use' || r === 'function_call') return 'tool_calls';
  if (r === 'content_filter' || r === 'safety' || r === 'recitation') return 'content_filter';
  return 'stop';
}

function decodeResponse(protocol, body, opts = {}) {
  const sigStore = opts.thoughtSignatureStore;
  const out = {
    id: genId('resp'),
    model: opts.model ?? body?.model ?? '',
    thinking: '',
    thinkingSignature: '',
    text: '',
    toolCalls: [],
    finishReason: 'stop',
    usage: { inputTokens: 0, outputTokens: 0, cachedTokens: 0, reasoningTokens: 0 },
  };

  if (protocol === 'openai') {
    out.id = body.id || out.id;
    out.model = body.model || out.model;
    const choice = body.choices?.[0];
    const msg = choice?.message ?? {};
    out.thinking = msg.reasoning_content ?? msg.reasoning ?? '';
    out.text = typeof msg.content === 'string' ? msg.content : extractText(msg.content);
    for (const tc of Array.isArray(msg.tool_calls) ? msg.tool_calls : []) {
      const id = tc.id || genId('call');
      const name = tc.function?.name || 'tool';
      const argsStr = stringifyArgs(tc.function?.arguments);
      out.toolCalls.push({ id, name, arguments: argsStr, argsObj: safeParseJsonObj(argsStr) });
    }
    out.finishReason = normalizeFinishReason(choice?.finish_reason, out.toolCalls.length > 0);
    if (isObj(body.usage)) {
      out.usage.inputTokens = body.usage.prompt_tokens ?? 0;
      out.usage.outputTokens = body.usage.completion_tokens ?? 0;
      out.usage.cachedTokens = body.usage.prompt_tokens_details?.cached_tokens ?? 0;
      out.usage.reasoningTokens = body.usage.completion_tokens_details?.reasoning_tokens ?? 0;
    }
    return out;
  }

  if (protocol === 'anthropic') {
    out.id = body.id || out.id;
    out.model = body.model || out.model;
    for (const block of Array.isArray(body.content) ? body.content : []) {
      if (!isObj(block)) continue;
      if (block.type === 'thinking') {
        out.thinking += block.thinking ?? '';
        if (block.signature) out.thinkingSignature = block.signature;
      } else if (block.type === 'text') {
        out.text += block.text ?? '';
      } else if (block.type === 'tool_use') {
        const id = block.id || genId('call');
        const argsObj = isObj(block.input) ? block.input : safeParseJsonObj(block.input);
        out.toolCalls.push({ id, name: block.name || 'tool', arguments: JSON.stringify(argsObj), argsObj });
      }
    }
    out.finishReason = normalizeFinishReason(body.stop_reason, out.toolCalls.length > 0);
    if (isObj(body.usage)) {
      out.usage.inputTokens = body.usage.input_tokens ?? 0;
      out.usage.outputTokens = body.usage.output_tokens ?? 0;
      out.usage.cachedTokens = body.usage.cache_read_input_tokens ?? 0;
    }
    return out;
  }

  if (protocol === 'responses') {
    out.id = body.id || out.id;
    out.model = body.model || out.model;
    for (const item of Array.isArray(body.output) ? body.output : []) {
      if (!isObj(item)) continue;
      if (item.type === 'reasoning') {
        const s = Array.isArray(item.summary) ? item.summary.map(x => x?.text ?? '').join('') : '';
        out.thinking += s;
      } else if (item.type === 'message') {
        for (const c of Array.isArray(item.content) ? item.content : []) {
          if (c?.type === 'output_text' || c?.type === 'text') out.text += c.text ?? '';
        }
      } else if (item.type === 'function_call') {
        const id = item.call_id || item.id || genId('call');
        const argsStr = stringifyArgs(item.arguments);
        out.toolCalls.push({ id, name: item.name || 'tool', arguments: argsStr, argsObj: safeParseJsonObj(argsStr) });
      }
    }
    out.finishReason = normalizeFinishReason(body.status === 'incomplete' ? 'length' : 'stop', out.toolCalls.length > 0);
    if (isObj(body.usage)) {
      out.usage.inputTokens = body.usage.input_tokens ?? 0;
      out.usage.outputTokens = body.usage.output_tokens ?? 0;
      out.usage.cachedTokens = body.usage.input_tokens_details?.cached_tokens ?? 0;
      out.usage.reasoningTokens = body.usage.output_tokens_details?.reasoning_tokens ?? 0;
    }
    return out;
  }

  if (protocol === 'gemini') {
    out.id = body.responseId || out.id;
    out.model = body.modelVersion || out.model;
    const cand = body.candidates?.[0];
    for (const part of Array.isArray(cand?.content?.parts) ? cand.content.parts : []) {
      if (!isObj(part)) continue;
      const sig = part.thoughtSignature ?? part.thought_signature;
      if (part.thought === true) {
        out.thinking += part.text ?? '';
        if (sig) out.thinkingSignature = sig;
      } else if (typeof part.text === 'string') {
        out.text += part.text;
      } else if (isObj(part.functionCall)) {
        const id = part.functionCall.id || genId('call');
        const argsObj = isObj(part.functionCall.args) ? part.functionCall.args : {};
        if (sig && sigStore) sigStore.set(id, sig);
        out.toolCalls.push({
          id,
          name: part.functionCall.name || 'tool',
          arguments: JSON.stringify(argsObj),
          argsObj,
          ...(sig ? { thoughtSignature: sig } : {}),
        });
      }
    }
    out.finishReason = normalizeFinishReason(cand?.finishReason, out.toolCalls.length > 0);
    const u = body.usageMetadata;
    if (isObj(u)) {
      out.usage.inputTokens = u.promptTokenCount ?? 0;
      out.usage.outputTokens = u.candidatesTokenCount ?? Math.max(0, (u.totalTokenCount ?? 0) - (u.promptTokenCount ?? 0));
      out.usage.cachedTokens = u.cachedContentTokenCount ?? 0;
      out.usage.reasoningTokens = u.thoughtsTokenCount ?? 0;
    }
    return out;
  }

  throw new TranslateError(500, 'unsupported_protocol', `unsupported response protocol: ${protocol}`);
}

function encodeResponse(protocol, resp, opts = {}) {
  const model = opts.model ?? resp.model;
  const created = nowSec();
  const u = resp.usage;

  if (protocol === 'openai') {
    const message = {
      role: 'assistant',
      content: resp.text || (resp.toolCalls.length > 0 ? null : ''),
      ...(resp.thinking ? { reasoning_content: resp.thinking } : {}),
      ...(resp.toolCalls.length > 0 ? {
        tool_calls: resp.toolCalls.map(tc => ({
          id: tc.id,
          type: 'function',
          function: { name: tc.name, arguments: tc.arguments || '{}' },
        })),
      } : {}),
    };
    return {
      id: resp.id.startsWith('chatcmpl-') ? resp.id : `chatcmpl-${randomBytes(8).toString('hex')}`,
      object: 'chat.completion',
      created,
      model,
      choices: [{ index: 0, message, finish_reason: resp.finishReason }],
      usage: {
        prompt_tokens: u.inputTokens,
        completion_tokens: u.outputTokens,
        total_tokens: u.inputTokens + u.outputTokens,
        prompt_tokens_details: { cached_tokens: u.cachedTokens },
        completion_tokens_details: { reasoning_tokens: u.reasoningTokens },
      },
    };
  }

  if (protocol === 'anthropic') {
    const content = [];
    if (resp.thinking) {
      content.push({ type: 'thinking', thinking: resp.thinking, signature: resp.thinkingSignature || '' });
    }
    if (resp.text || (content.length === 0 && resp.toolCalls.length === 0)) {
      content.push({ type: 'text', text: resp.text });
    }
    for (const tc of resp.toolCalls) {
      content.push({ type: 'tool_use', id: tc.id, name: tc.name, input: tc.argsObj });
    }
    const stopReason = resp.toolCalls.length > 0 ? 'tool_use'
      : resp.finishReason === 'length' ? 'max_tokens' : 'end_turn';
    return {
      id: resp.id.startsWith('msg_') ? resp.id : genId('msg'),
      type: 'message',
      role: 'assistant',
      model,
      content,
      stop_reason: stopReason,
      stop_sequence: null,
      usage: {
        input_tokens: u.inputTokens,
        output_tokens: u.outputTokens,
        cache_creation_input_tokens: 0,
        cache_read_input_tokens: u.cachedTokens,
      },
    };
  }

  if (protocol === 'responses') {
    const respId = resp.id.startsWith('resp_') ? resp.id : genId('resp');
    const output = [];
    if (resp.thinking) {
      output.push({
        id: genId('rs'),
        type: 'reasoning',
        status: 'completed',
        summary: [{ type: 'summary_text', text: resp.thinking }],
      });
    }
    if (resp.text || (output.length === 0 && resp.toolCalls.length === 0)) {
      output.push({
        id: genId('msg'),
        type: 'message',
        status: 'completed',
        role: 'assistant',
        content: [{ type: 'output_text', text: resp.text, annotations: [] }],
      });
    }
    for (const tc of resp.toolCalls) {
      output.push({
        id: genId('fc'),
        type: 'function_call',
        status: 'completed',
        call_id: tc.id,
        name: tc.name,
        arguments: tc.arguments || '{}',
      });
    }
    opts.onResponsesCompleted?.({ responseId: respId, outputItems: output });
    return {
      id: respId,
      object: 'response',
      created_at: created,
      completed_at: created,
      status: resp.finishReason === 'length' ? 'incomplete' : 'completed',
      model,
      output,
      usage: {
        input_tokens: u.inputTokens,
        output_tokens: u.outputTokens,
        total_tokens: u.inputTokens + u.outputTokens,
        input_tokens_details: { cached_tokens: u.cachedTokens },
        output_tokens_details: { reasoning_tokens: u.reasoningTokens },
      },
    };
  }

  if (protocol === 'gemini') {
    const parts = [];
    if (resp.thinking) {
      parts.push({ text: resp.thinking, thought: true, ...(resp.thinkingSignature ? { thoughtSignature: resp.thinkingSignature } : {}) });
    }
    if (resp.text) parts.push({ text: resp.text });
    for (const tc of resp.toolCalls) {
      parts.push({
        functionCall: { id: tc.id, name: tc.name, args: tc.argsObj },
        ...(tc.thoughtSignature ? { thoughtSignature: tc.thoughtSignature } : {}),
      });
    }
    if (parts.length === 0) parts.push({ text: '' });
    const finishReason = resp.finishReason === 'length' ? 'MAX_TOKENS'
      : resp.finishReason === 'content_filter' ? 'SAFETY' : 'STOP';
    return {
      candidates: [{ index: 0, content: { role: 'model', parts }, finishReason }],
      usageMetadata: {
        promptTokenCount: u.inputTokens,
        candidatesTokenCount: u.outputTokens,
        totalTokenCount: u.inputTokens + u.outputTokens,
        ...(u.reasoningTokens ? { thoughtsTokenCount: u.reasoningTokens } : {}),
      },
      modelVersion: model,
    };
  }

  throw new TranslateError(500, 'unsupported_protocol', `unsupported downstream protocol: ${protocol}`);
}

export function translateResponse(fromProtocol, toProtocol, body, opts = {}) {
  const canonical = decodeResponse(fromProtocol, body, opts);
  return encodeResponse(toProtocol, canonical, opts);
}

// ---------------------------------------------------------------------------
// SSE frame parser
// ---------------------------------------------------------------------------

export function createSseParser(onFrame) {
  let buffer = '';
  let eventName = null;
  let dataLines = [];

  const dispatch = () => {
    if (dataLines.length === 0 && eventName === null) return;
    const frame = { event: eventName, data: dataLines.join('\n') };
    eventName = null;
    dataLines = [];
    if (frame.data !== '' || frame.event !== null) onFrame(frame);
  };

  const processLine = rawLine => {
    const line = rawLine.endsWith('\r') ? rawLine.slice(0, -1) : rawLine;
    if (line === '') {
      dispatch();
      return;
    }
    if (line.startsWith(':')) return;
    const colon = line.indexOf(':');
    const field = colon === -1 ? line : line.slice(0, colon);
    let value = colon === -1 ? '' : line.slice(colon + 1);
    if (value.startsWith(' ')) value = value.slice(1);
    if (field === 'event') eventName = value;
    else if (field === 'data') dataLines.push(value);
  };

  return {
    push(chunk) {
      buffer += chunk;
      let idx;
      while ((idx = buffer.indexOf('\n')) !== -1) {
        processLine(buffer.slice(0, idx));
        buffer = buffer.slice(idx + 1);
      }
    },
    flush() {
      if (buffer.length > 0) {
        processLine(buffer);
        buffer = '';
      }
      dispatch();
    },
  };
}

// ---------------------------------------------------------------------------
// Upstream SSE decoders -> CanonicalEvent[]
// ---------------------------------------------------------------------------

export function createUpstreamStreamDecoder(protocol, opts = {}) {
  const sigStore = opts.thoughtSignatureStore;
  let started = false;
  let finished = false;
  let hadToolCalls = false;
  let pendingFinishReason = null;

  const ensureStart = (events, id, model, usage) => {
    if (started) return;
    started = true;
    events.push({ type: 'start', id, model: model || opts.model || '', ...(usage ? { usage } : {}) });
  };

  if (protocol === 'openai') {
    const openTools = new Map(); // tcIndex -> { id, name }
    return {
      push(frame) {
        const events = [];
        const raw = frame.data.trim();
        if (!raw) return events;
        if (raw === '[DONE]') return this.finish();
        let chunk;
        try { chunk = JSON.parse(raw); } catch { return events; }
        if (isObj(chunk.error)) {
          finished = true;
          events.push({ type: 'error', message: chunk.error.message || JSON.stringify(chunk.error), code: chunk.error.code || chunk.error.type });
          return events;
        }
        ensureStart(events, chunk.id, chunk.model);
        if (isObj(chunk.usage)) {
          events.push({
            type: 'usage',
            inputTokens: chunk.usage.prompt_tokens,
            outputTokens: chunk.usage.completion_tokens,
            cachedTokens: chunk.usage.prompt_tokens_details?.cached_tokens ?? 0,
            reasoningTokens: chunk.usage.completion_tokens_details?.reasoning_tokens ?? 0,
          });
        }
        const choice = chunk.choices?.[0];
        if (choice) {
          const delta = choice.delta ?? {};
          const thinking = delta.reasoning_content ?? delta.reasoning;
          if (typeof thinking === 'string' && thinking.length > 0) {
            events.push({ type: 'thinking_delta', text: thinking });
          }
          if (typeof delta.content === 'string' && delta.content.length > 0) {
            events.push({ type: 'text_delta', text: delta.content });
          }
          if (Array.isArray(delta.tool_calls)) {
            for (const tc of delta.tool_calls) {
              const idx = tc.index ?? 0;
              let state = openTools.get(idx);
              if (!state) {
                const id = tc.id || genId('call');
                const name = tc.function?.name || 'tool';
                state = { id, name };
                openTools.set(idx, state);
                hadToolCalls = true;
                events.push({ type: 'tool_call_start', index: idx, id, name });
              }
              const argDelta = tc.function?.arguments;
              if (typeof argDelta === 'string' && argDelta.length > 0) {
                events.push({ type: 'tool_call_delta', index: idx, id: state.id, argumentsDelta: argDelta });
              }
            }
          }
          if (choice.finish_reason) {
            // Defer terminal finish until [DONE]/EOF so trailing stream_options usage chunk is captured.
            for (const [idx, state] of openTools) {
              events.push({ type: 'tool_call_end', index: idx, id: state.id });
            }
            openTools.clear();
            pendingFinishReason = normalizeFinishReason(choice.finish_reason, hadToolCalls);
          }
        }
        return events;
      },
      finish() {
        if (finished || !started) return [];
        finished = true;
        const events = [];
        for (const [idx, state] of openTools) {
          events.push({ type: 'tool_call_end', index: idx, id: state.id });
        }
        openTools.clear();
        events.push({ type: 'finish', reason: normalizeFinishReason(pendingFinishReason ?? 'stop', hadToolCalls) });
        return events;
      },
    };
  }

  if (protocol === 'anthropic') {
    const blocks = new Map(); // blockIndex -> { type, id }
    return {
      push(frame) {
        const events = [];
        const raw = frame.data.trim();
        if (!raw) return events;
        let ev;
        try { ev = JSON.parse(raw); } catch { return events; }
        const type = ev.type || frame.event;
        if (type === 'ping') return events;
        if (type === 'error') {
          finished = true;
          events.push({ type: 'error', message: ev.error?.message || 'anthropic stream error', code: ev.error?.type });
          return events;
        }
        if (type === 'message_start') {
          const msg = ev.message ?? {};
          const u = msg.usage ?? {};
          ensureStart(events, msg.id, msg.model, {
            inputTokens: u.input_tokens ?? 0,
            cachedTokens: u.cache_read_input_tokens ?? 0,
          });
          if (u.input_tokens !== undefined) {
            events.push({ type: 'usage', inputTokens: u.input_tokens, cachedTokens: u.cache_read_input_tokens ?? 0 });
          }
          return events;
        }
        ensureStart(events, undefined, opts.model);
        if (type === 'content_block_start') {
          const idx = ev.index ?? 0;
          const blk = ev.content_block ?? {};
          if (blk.type === 'tool_use') {
            const id = blk.id || genId('call');
            blocks.set(idx, { type: 'tool_use', id });
            hadToolCalls = true;
            events.push({ type: 'tool_call_start', index: idx, id, name: blk.name || 'tool' });
            if (isObj(blk.input) && Object.keys(blk.input).length > 0) {
              events.push({ type: 'tool_call_delta', index: idx, id, argumentsDelta: JSON.stringify(blk.input) });
            }
          } else if (blk.type === 'thinking') {
            blocks.set(idx, { type: 'thinking' });
            if (blk.thinking) events.push({ type: 'thinking_delta', text: blk.thinking });
          } else if (blk.type === 'text') {
            blocks.set(idx, { type: 'text' });
            if (blk.text) events.push({ type: 'text_delta', text: blk.text });
          }
        } else if (type === 'content_block_delta') {
          const idx = ev.index ?? 0;
          const delta = ev.delta ?? {};
          if (delta.type === 'text_delta' && delta.text) {
            events.push({ type: 'text_delta', text: delta.text });
          } else if (delta.type === 'thinking_delta' && delta.thinking) {
            events.push({ type: 'thinking_delta', text: delta.thinking });
          } else if (delta.type === 'signature_delta' && delta.signature) {
            events.push({ type: 'thinking_delta', text: '', signature: delta.signature });
          } else if (delta.type === 'input_json_delta' && delta.partial_json !== undefined) {
            const blk = blocks.get(idx);
            events.push({ type: 'tool_call_delta', index: idx, id: blk?.id, argumentsDelta: delta.partial_json });
          }
        } else if (type === 'content_block_stop') {
          const idx = ev.index ?? 0;
          const blk = blocks.get(idx);
          if (blk?.type === 'tool_use') {
            events.push({ type: 'tool_call_end', index: idx, id: blk.id });
          }
          blocks.delete(idx);
        } else if (type === 'message_delta') {
          if (isObj(ev.usage)) {
            events.push({
              type: 'usage',
              ...(ev.usage.input_tokens !== undefined ? { inputTokens: ev.usage.input_tokens } : {}),
              outputTokens: ev.usage.output_tokens,
            });
          }
          if (ev.delta?.stop_reason) {
            pendingFinishReason = normalizeFinishReason(ev.delta.stop_reason, hadToolCalls);
          }
        } else if (type === 'message_stop') {
          return this.finish();
        }
        return events;
      },
      finish() {
        if (finished || !started) return [];
        finished = true;
        return [{ type: 'finish', reason: normalizeFinishReason(pendingFinishReason ?? 'stop', hadToolCalls) }];
      },
    };
  }

  if (protocol === 'responses') {
    const openCalls = new Map(); // output_index/item_id -> { id, index, sawDelta }
    return {
      push(frame) {
        const events = [];
        const raw = frame.data.trim();
        if (!raw) return events;
        let ev;
        try { ev = JSON.parse(raw); } catch { return events; }
        const type = ev.type || frame.event;

        if (type === 'response.created' || type === 'response.in_progress') {
          ensureStart(events, ev.response?.id, ev.response?.model);
          return events;
        }
        if (type === 'response.failed' || type === 'error') {
          finished = true;
          const err = ev.response?.error ?? ev.error ?? ev;
          events.push({ type: 'error', message: err.message || 'responses stream failed', code: err.code });
          return events;
        }
        ensureStart(events, ev.response?.id, ev.response?.model);

        if (type === 'response.reasoning_summary_text.delta' && ev.delta) {
          events.push({ type: 'thinking_delta', text: ev.delta });
        } else if (type === 'response.output_text.delta' && ev.delta) {
          events.push({ type: 'text_delta', text: ev.delta });
        } else if (type === 'response.output_item.added' && ev.item?.type === 'function_call') {
          const idx = ev.output_index ?? 0;
          const id = ev.item.call_id || ev.item.id || genId('call');
          hadToolCalls = true;
          openCalls.set(idx, { id, index: idx, sawDelta: false });
          events.push({ type: 'tool_call_start', index: idx, id, name: ev.item.name || 'tool' });
        } else if (type === 'response.function_call_arguments.delta') {
          const idx = ev.output_index ?? 0;
          const state = openCalls.get(idx);
          if (state) state.sawDelta = true;
          events.push({ type: 'tool_call_delta', index: idx, id: state?.id ?? ev.call_id, argumentsDelta: ev.delta ?? '' });
        } else if (type === 'response.output_item.done' && ev.item?.type === 'function_call') {
          const idx = ev.output_index ?? 0;
          const state = openCalls.get(idx);
          const id = state?.id ?? ev.item.call_id ?? ev.item.id ?? genId('call');
          if (!state) {
            hadToolCalls = true;
            events.push({ type: 'tool_call_start', index: idx, id, name: ev.item.name || 'tool' });
          }
          if (!state?.sawDelta && ev.item.arguments) {
            events.push({ type: 'tool_call_delta', index: idx, id, argumentsDelta: ev.item.arguments });
          }
          events.push({ type: 'tool_call_end', index: idx, id });
          openCalls.delete(idx);
        } else if (type === 'response.completed' || type === 'response.incomplete') {
          const u = ev.response?.usage;
          if (isObj(u)) {
            events.push({
              type: 'usage',
              inputTokens: u.input_tokens,
              outputTokens: u.output_tokens,
              cachedTokens: u.input_tokens_details?.cached_tokens ?? 0,
              reasoningTokens: u.output_tokens_details?.reasoning_tokens ?? 0,
            });
          }
          pendingFinishReason = type === 'response.incomplete' ? 'length' : (hadToolCalls ? 'tool_calls' : 'stop');
          events.push(...this.finish());
        }
        return events;
      },
      finish() {
        if (finished || !started) return [];
        finished = true;
        const events = [];
        for (const state of openCalls.values()) {
          events.push({ type: 'tool_call_end', index: state.index, id: state.id });
        }
        openCalls.clear();
        events.push({ type: 'finish', reason: normalizeFinishReason(pendingFinishReason ?? 'stop', hadToolCalls) });
        return events;
      },
    };
  }

  if (protocol === 'gemini') {
    let toolSeq = 0;
    return {
      push(frame) {
        const events = [];
        const raw = frame.data.trim();
        if (!raw) return events;
        let chunk;
        try { chunk = JSON.parse(raw); } catch { return events; }
        if (isObj(chunk.error)) {
          finished = true;
          events.push({ type: 'error', message: chunk.error.message || JSON.stringify(chunk.error), code: String(chunk.error.status || chunk.error.code || 'gemini_error') });
          return events;
        }
        ensureStart(events, chunk.responseId, chunk.modelVersion || opts.model);
        if (isObj(chunk.usageMetadata)) {
          const u = chunk.usageMetadata;
          events.push({
            type: 'usage',
            inputTokens: u.promptTokenCount,
            outputTokens: u.candidatesTokenCount ?? Math.max(0, (u.totalTokenCount ?? 0) - (u.promptTokenCount ?? 0)),
            cachedTokens: u.cachedContentTokenCount ?? 0,
            reasoningTokens: u.thoughtsTokenCount ?? 0,
          });
        }
        const cand = chunk.candidates?.[0];
        if (cand) {
          for (const part of Array.isArray(cand.content?.parts) ? cand.content.parts : []) {
            if (!isObj(part)) continue;
            const sig = part.thoughtSignature ?? part.thought_signature;
            if (part.thought === true) {
              if (part.text || sig) events.push({ type: 'thinking_delta', text: part.text ?? '', ...(sig ? { signature: sig } : {}) });
            } else if (typeof part.text === 'string' && part.text.length > 0) {
              events.push({ type: 'text_delta', text: part.text });
            } else if (isObj(part.functionCall)) {
              const id = part.functionCall.id || genId('call');
              if (sig && sigStore) sigStore.set(id, sig);
              const idx = toolSeq++;
              hadToolCalls = true;
              events.push({ type: 'tool_call_start', index: idx, id, name: part.functionCall.name || 'tool', ...(sig ? { thoughtSignature: sig } : {}) });
              events.push({ type: 'tool_call_delta', index: idx, id, argumentsDelta: JSON.stringify(part.functionCall.args ?? {}) });
              events.push({ type: 'tool_call_end', index: idx, id });
            }
          }
          if (cand.finishReason) {
            pendingFinishReason = normalizeFinishReason(cand.finishReason, hadToolCalls);
          }
        }
        return events;
      },
      finish() {
        if (finished || !started) return [];
        finished = true;
        return [{ type: 'finish', reason: normalizeFinishReason(pendingFinishReason ?? 'stop', hadToolCalls) }];
      },
    };
  }

  throw new TranslateError(500, 'unsupported_protocol', `unsupported upstream stream protocol: ${protocol}`);
}

// ---------------------------------------------------------------------------
// Downstream SSE encoders: CanonicalEvent -> SSE frames[]
// ---------------------------------------------------------------------------

export function createDownstreamStreamEncoder(protocol, opts = {}) {
  const model = opts.model || '';
  const usage = { inputTokens: 0, outputTokens: 0, cachedTokens: 0, reasoningTokens: 0 };
  const mergeUsage = ev => {
    if (ev.inputTokens !== undefined) usage.inputTokens = ev.inputTokens;
    if (ev.outputTokens !== undefined) usage.outputTokens = ev.outputTokens;
    if (ev.cachedTokens !== undefined) usage.cachedTokens = ev.cachedTokens;
    if (ev.reasoningTokens !== undefined) usage.reasoningTokens = ev.reasoningTokens;
  };

  if (protocol === 'responses') {
    let seq = 0;
    const respId = opts.responseId || genId('resp');
    const createdAt = nowSec();
    let started = false;
    let done = false;
    let outputIndex = 0;
    const completedItems = [];
    let activeText = null; // { kind: 'reasoning' | 'message', outputIndex, itemId, text }
    const openTools = new Map(); // key -> { outputIndex, itemId, callId, name, arguments }

    const emit = (type, payload) => `event: ${type}\ndata: ${JSON.stringify({ type, sequence_number: seq++, ...payload })}\n\n`;

    const ensureStarted = out => {
      if (started) return;
      started = true;
      const shell = { id: respId, object: 'response', created_at: createdAt, status: 'in_progress', model, output: [], usage: null };
      out.push(emit('response.created', { response: shell }));
      out.push(emit('response.in_progress', { response: shell }));
    };

    const closeActiveText = out => {
      if (!activeText) return;
      const blk = activeText;
      activeText = null;
      if (blk.kind === 'reasoning') {
        const part = { type: 'summary_text', text: blk.text };
        const item = { id: blk.itemId, type: 'reasoning', status: 'completed', summary: [part] };
        out.push(emit('response.reasoning_summary_text.done', { item_id: blk.itemId, output_index: blk.outputIndex, summary_index: 0, text: blk.text }));
        out.push(emit('response.reasoning_summary_part.done', { item_id: blk.itemId, output_index: blk.outputIndex, summary_index: 0, part }));
        out.push(emit('response.output_item.done', { output_index: blk.outputIndex, item }));
        completedItems.push(item);
      } else {
        const part = { type: 'output_text', text: blk.text, annotations: [] };
        const item = { id: blk.itemId, type: 'message', status: 'completed', role: 'assistant', content: [part] };
        out.push(emit('response.output_text.done', { item_id: blk.itemId, output_index: blk.outputIndex, content_index: 0, text: blk.text }));
        out.push(emit('response.content_part.done', { item_id: blk.itemId, output_index: blk.outputIndex, content_index: 0, part }));
        out.push(emit('response.output_item.done', { output_index: blk.outputIndex, item }));
        completedItems.push(item);
      }
    };

    const closeTool = (key, out) => {
      const tool = openTools.get(key);
      if (!tool) return;
      openTools.delete(key);
      const finalArgs = tool.arguments.trim() ? tool.arguments : '{}';
      const item = {
        id: tool.itemId,
        type: 'function_call',
        status: 'completed',
        call_id: tool.callId,
        name: tool.name,
        arguments: finalArgs,
      };
      out.push(emit('response.function_call_arguments.done', {
        item_id: tool.itemId,
        output_index: tool.outputIndex,
        call_id: tool.callId,
        name: tool.name,
        arguments: finalArgs,
      }));
      out.push(emit('response.output_item.done', { output_index: tool.outputIndex, item }));
      completedItems.push(item);
    };

    const toolKey = ev => (ev.index !== undefined ? `i:${ev.index}` : `id:${ev.id}`);

    return {
      push(ev) {
        const out = [];
        if (done) return out;
        if (ev.type === 'start') {
          if (ev.usage) mergeUsage(ev.usage);
          ensureStarted(out);
        } else if (ev.type === 'usage') {
          mergeUsage(ev);
        } else if (ev.type === 'thinking_delta') {
          ensureStarted(out);
          if (activeText?.kind !== 'reasoning') {
            closeActiveText(out);
            const itemId = genId('rs');
            const idx = outputIndex++;
            activeText = { kind: 'reasoning', outputIndex: idx, itemId, text: '' };
            out.push(emit('response.output_item.added', { output_index: idx, item: { id: itemId, type: 'reasoning', status: 'in_progress', summary: [] } }));
            out.push(emit('response.reasoning_summary_part.added', { item_id: itemId, output_index: idx, summary_index: 0, part: { type: 'summary_text', text: '' } }));
          }
          if (ev.text) {
            activeText.text += ev.text;
            out.push(emit('response.reasoning_summary_text.delta', { item_id: activeText.itemId, output_index: activeText.outputIndex, summary_index: 0, delta: ev.text }));
          }
        } else if (ev.type === 'text_delta') {
          ensureStarted(out);
          if (activeText?.kind !== 'message') {
            closeActiveText(out);
            const itemId = genId('msg');
            const idx = outputIndex++;
            activeText = { kind: 'message', outputIndex: idx, itemId, text: '' };
            out.push(emit('response.output_item.added', { output_index: idx, item: { id: itemId, type: 'message', status: 'in_progress', role: 'assistant', content: [] } }));
            out.push(emit('response.content_part.added', { item_id: itemId, output_index: idx, content_index: 0, part: { type: 'output_text', text: '', annotations: [] } }));
          }
          activeText.text += ev.text;
          out.push(emit('response.output_text.delta', { item_id: activeText.itemId, output_index: activeText.outputIndex, content_index: 0, delta: ev.text }));
        } else if (ev.type === 'tool_call_start') {
          ensureStarted(out);
          closeActiveText(out);
          const key = toolKey(ev);
          const itemId = genId('fc');
          const callId = ev.id || genId('call');
          const idx = outputIndex++;
          const tool = { outputIndex: idx, itemId, callId, name: ev.name || 'tool', arguments: '' };
          openTools.set(key, tool);
          out.push(emit('response.output_item.added', {
            output_index: idx,
            item: { id: itemId, type: 'function_call', status: 'in_progress', call_id: callId, name: tool.name, arguments: '' },
          }));
        } else if (ev.type === 'tool_call_delta') {
          const key = toolKey(ev);
          const tool = openTools.get(key) ?? [...openTools.values()].find(t => t.callId === ev.id);
          if (tool && ev.argumentsDelta) {
            tool.arguments += ev.argumentsDelta;
            out.push(emit('response.function_call_arguments.delta', {
              item_id: tool.itemId,
              output_index: tool.outputIndex,
              call_id: tool.callId,
              delta: ev.argumentsDelta,
            }));
          }
        } else if (ev.type === 'tool_call_end') {
          closeTool(toolKey(ev), out);
        } else if (ev.type === 'finish') {
          done = true;
          ensureStarted(out);
          closeActiveText(out);
          for (const key of [...openTools.keys()]) closeTool(key, out);
          const incomplete = ev.reason === 'length';
          opts.onResponsesCompleted?.({ responseId: respId, outputItems: completedItems });
          out.push(emit(incomplete ? 'response.incomplete' : 'response.completed', {
            response: {
              id: respId,
              object: 'response',
              created_at: createdAt,
              completed_at: nowSec(),
              status: incomplete ? 'incomplete' : 'completed',
              model,
              output: completedItems,
              usage: {
                input_tokens: usage.inputTokens,
                output_tokens: usage.outputTokens,
                total_tokens: usage.inputTokens + usage.outputTokens,
                input_tokens_details: { cached_tokens: usage.cachedTokens },
                output_tokens_details: { reasoning_tokens: usage.reasoningTokens },
              },
            },
          }));
        } else if (ev.type === 'error') {
          done = true;
          ensureStarted(out);
          out.push(emit('response.failed', {
            response: {
              id: respId,
              object: 'response',
              created_at: createdAt,
              status: 'failed',
              error: { code: ev.code || 'upstream_error', message: ev.message },
              model,
              output: completedItems,
              usage: null,
            },
          }));
        }
        return out;
      },
      finish() {
        return done ? [] : this.push({ type: 'finish', reason: 'stop' });
      },
    };
  }

  if (protocol === 'anthropic') {
    const msgId = genId('msg');
    let started = false;
    let done = false;
    let blockIndex = 0;
    let activeBlock = null; // { kind: 'thinking'|'text'|'tool_use', index, key?, id?, name?, signature?, sawArgs? }
    let hasToolUse = false;
    // OpenAI Chat can interleave parallel tool_calls; Anthropic requires strictly sequential blocks.
    const pendingTools = new Map(); // key -> { id, name, chunks: string[], ended: boolean }

    const emit = (type, payload) => `event: ${type}\ndata: ${JSON.stringify({ type, ...payload })}\n\n`;

    const ensureStarted = out => {
      if (started) return;
      started = true;
      out.push(emit('message_start', {
        message: {
          id: msgId,
          type: 'message',
          role: 'assistant',
          model,
          content: [],
          stop_reason: null,
          stop_sequence: null,
          usage: {
            input_tokens: usage.inputTokens,
            output_tokens: 0,
            cache_creation_input_tokens: 0,
            cache_read_input_tokens: usage.cachedTokens,
          },
        },
      }));
    };

    const flushPendingTools = out => {
      if (activeBlock !== null) return;
      for (const [key, queued] of [...pendingTools]) {
        if (!queued.ended) continue;
        pendingTools.delete(key);
        const idx = blockIndex++;
        out.push(emit('content_block_start', { index: idx, content_block: { type: 'tool_use', id: queued.id, name: queued.name, input: {} } }));
        const joined = queued.chunks.join('');
        out.push(emit('content_block_delta', { index: idx, delta: { type: 'input_json_delta', partial_json: joined || '{}' } }));
        out.push(emit('content_block_stop', { index: idx }));
      }
    };

    const closeActive = out => {
      if (!activeBlock) return;
      const blk = activeBlock;
      activeBlock = null;
      if (blk.kind === 'thinking') {
        out.push(emit('content_block_delta', { index: blk.index, delta: { type: 'signature_delta', signature: blk.signature || '' } }));
      } else if (blk.kind === 'tool_use' && !blk.sawArgs) {
        out.push(emit('content_block_delta', { index: blk.index, delta: { type: 'input_json_delta', partial_json: '{}' } }));
      }
      out.push(emit('content_block_stop', { index: blk.index }));
    };

    const toolKey = ev => (ev.index !== undefined ? `i:${ev.index}` : `id:${ev.id}`);

    return {
      push(ev) {
        const out = [];
        if (done) return out;
        if (ev.type === 'start') {
          if (ev.usage) mergeUsage(ev.usage);
          ensureStarted(out);
        } else if (ev.type === 'usage') {
          mergeUsage(ev);
        } else if (ev.type === 'thinking_delta') {
          ensureStarted(out);
          if (activeBlock?.kind !== 'thinking') {
            closeActive(out);
            flushPendingTools(out);
            const idx = blockIndex++;
            activeBlock = { kind: 'thinking', index: idx, signature: '' };
            out.push(emit('content_block_start', { index: idx, content_block: { type: 'thinking', thinking: '' } }));
          }
          if (ev.signature) activeBlock.signature = ev.signature;
          if (ev.text) {
            out.push(emit('content_block_delta', { index: activeBlock.index, delta: { type: 'thinking_delta', thinking: ev.text } }));
          }
        } else if (ev.type === 'text_delta') {
          ensureStarted(out);
          if (activeBlock?.kind !== 'text') {
            closeActive(out);
            flushPendingTools(out);
            const idx = blockIndex++;
            activeBlock = { kind: 'text', index: idx };
            out.push(emit('content_block_start', { index: idx, content_block: { type: 'text', text: '' } }));
          }
          out.push(emit('content_block_delta', { index: activeBlock.index, delta: { type: 'text_delta', text: ev.text } }));
        } else if (ev.type === 'tool_call_start') {
          ensureStarted(out);
          hasToolUse = true;
          const key = toolKey(ev);
          const id = ev.id || genId('toolu');
          const name = ev.name || 'tool';
          if (activeBlock?.kind === 'tool_use') {
            pendingTools.set(key, { id, name, chunks: [], ended: false });
          } else {
            closeActive(out);
            flushPendingTools(out);
            const idx = blockIndex++;
            activeBlock = { kind: 'tool_use', index: idx, key, id, name, sawArgs: false };
            out.push(emit('content_block_start', { index: idx, content_block: { type: 'tool_use', id, name, input: {} } }));
          }
        } else if (ev.type === 'tool_call_delta') {
          const key = toolKey(ev);
          if (activeBlock?.kind === 'tool_use' && (activeBlock.key === key || activeBlock.id === ev.id)) {
            if (ev.argumentsDelta) {
              activeBlock.sawArgs = true;
              out.push(emit('content_block_delta', { index: activeBlock.index, delta: { type: 'input_json_delta', partial_json: ev.argumentsDelta } }));
            }
          } else if (pendingTools.has(key)) {
            if (ev.argumentsDelta) pendingTools.get(key).chunks.push(ev.argumentsDelta);
          }
        } else if (ev.type === 'tool_call_end') {
          const key = toolKey(ev);
          if (activeBlock?.kind === 'tool_use' && (activeBlock.key === key || activeBlock.id === ev.id)) {
            closeActive(out);
            flushPendingTools(out);
          } else if (pendingTools.has(key)) {
            pendingTools.get(key).ended = true;
            flushPendingTools(out);
          }
        } else if (ev.type === 'finish') {
          done = true;
          ensureStarted(out);
          closeActive(out);
          for (const pq of pendingTools.values()) pq.ended = true;
          flushPendingTools(out);
          // Force tool_use whenever any tool_use block was emitted (guards relays returning finish_reason:"stop").
          const stopReason = hasToolUse ? 'tool_use'
            : ev.reason === 'length' ? 'max_tokens' : 'end_turn';
          out.push(emit('message_delta', { delta: { stop_reason: stopReason, stop_sequence: null }, usage: { output_tokens: usage.outputTokens } }));
          out.push(emit('message_stop', {}));
        } else if (ev.type === 'error') {
          done = true;
          out.push(emit('error', { error: { type: ev.code || 'api_error', message: ev.message } }));
        }
        return out;
      },
      finish() {
        return done ? [] : this.push({ type: 'finish', reason: 'stop' });
      },
    };
  }

  if (protocol === 'openai') {
    const chatId = `chatcmpl-${randomBytes(8).toString('hex')}`;
    const created = nowSec();
    let sentRole = false;
    let done = false;
    let hasToolCalls = false;
    let nextToolIdx = 0;
    const toolIndices = new Map();

    const chunk = (choices, extra) => `data: ${JSON.stringify({ id: chatId, object: 'chat.completion.chunk', created, model, choices, ...extra })}\n\n`;
    const roleDelta = () => {
      if (sentRole) return {};
      sentRole = true;
      return { role: 'assistant' };
    };
    const toolKey = ev => (ev.index !== undefined ? `i:${ev.index}` : `id:${ev.id}`);

    return {
      push(ev) {
        const out = [];
        if (done) return out;
        if (ev.type === 'start') {
          if (ev.usage) mergeUsage(ev.usage);
        } else if (ev.type === 'usage') {
          mergeUsage(ev);
        } else if (ev.type === 'thinking_delta' && ev.text) {
          out.push(chunk([{ index: 0, delta: { ...roleDelta(), reasoning_content: ev.text }, finish_reason: null }]));
        } else if (ev.type === 'text_delta' && ev.text) {
          out.push(chunk([{ index: 0, delta: { ...roleDelta(), content: ev.text }, finish_reason: null }]));
        } else if (ev.type === 'tool_call_start') {
          hasToolCalls = true;
          const idx = nextToolIdx++;
          toolIndices.set(toolKey(ev), idx);
          out.push(chunk([{
            index: 0,
            delta: {
              ...roleDelta(),
              tool_calls: [{ index: idx, id: ev.id || genId('call'), type: 'function', function: { name: ev.name || 'tool', arguments: '' } }],
            },
            finish_reason: null,
          }]));
        } else if (ev.type === 'tool_call_delta' && ev.argumentsDelta) {
          const idx = toolIndices.get(toolKey(ev)) ?? 0;
          out.push(chunk([{
            index: 0,
            delta: { tool_calls: [{ index: idx, function: { arguments: ev.argumentsDelta } }] },
            finish_reason: null,
          }]));
        } else if (ev.type === 'finish') {
          done = true;
          const reason = hasToolCalls ? 'tool_calls'
            : ev.reason === 'length' ? 'length'
              : ev.reason === 'content_filter' ? 'content_filter' : 'stop';
          out.push(chunk([{ index: 0, delta: {}, finish_reason: reason }]));
          out.push(chunk([], {
            usage: {
              prompt_tokens: usage.inputTokens,
              completion_tokens: usage.outputTokens,
              total_tokens: usage.inputTokens + usage.outputTokens,
              prompt_tokens_details: { cached_tokens: usage.cachedTokens },
              completion_tokens_details: { reasoning_tokens: usage.reasoningTokens },
            },
          }));
          out.push('data: [DONE]\n\n');
        } else if (ev.type === 'error') {
          done = true;
          out.push(`data: ${JSON.stringify({ error: { message: ev.message, type: ev.code || 'upstream_error' } })}\n\n`);
          out.push('data: [DONE]\n\n');
        }
        return out;
      },
      finish() {
        return done ? [] : this.push({ type: 'finish', reason: 'stop' });
      },
    };
  }

  if (protocol === 'gemini') {
    let done = false;
    const openTools = new Map();
    const toolKey = ev => (ev.index !== undefined ? `i:${ev.index}` : `id:${ev.id}`);
    const frame = obj => `data: ${JSON.stringify(obj)}\n\n`;

    const flushTool = (key, out) => {
      const t = openTools.get(key);
      if (!t) return;
      openTools.delete(key);
      out.push(frame({
        candidates: [{
          index: 0,
          content: {
            role: 'model',
            parts: [{
              functionCall: { id: t.id, name: t.name, args: safeParseJsonObj(t.arguments) },
              ...(t.thoughtSignature ? { thoughtSignature: t.thoughtSignature } : {}),
            }],
          },
        }],
        modelVersion: model,
      }));
    };

    return {
      push(ev) {
        const out = [];
        if (done) return out;
        if (ev.type === 'start') {
          if (ev.usage) mergeUsage(ev.usage);
        } else if (ev.type === 'usage') {
          mergeUsage(ev);
        } else if (ev.type === 'thinking_delta' && ev.text) {
          out.push(frame({
            candidates: [{
              index: 0,
              content: {
                role: 'model',
                parts: [{ text: ev.text, thought: true, ...(ev.signature ? { thoughtSignature: ev.signature } : {}) }],
              },
            }],
            modelVersion: model,
          }));
        } else if (ev.type === 'text_delta' && ev.text) {
          out.push(frame({
            candidates: [{ index: 0, content: { role: 'model', parts: [{ text: ev.text }] } }],
            modelVersion: model,
          }));
        } else if (ev.type === 'tool_call_start') {
          openTools.set(toolKey(ev), { id: ev.id || genId('call'), name: ev.name || 'tool', arguments: '', thoughtSignature: ev.thoughtSignature });
        } else if (ev.type === 'tool_call_delta') {
          const t = openTools.get(toolKey(ev));
          if (t && ev.argumentsDelta) t.arguments += ev.argumentsDelta;
        } else if (ev.type === 'tool_call_end') {
          flushTool(toolKey(ev), out);
        } else if (ev.type === 'finish') {
          done = true;
          for (const key of [...openTools.keys()]) flushTool(key, out);
          const finishReason = ev.reason === 'length' ? 'MAX_TOKENS'
            : ev.reason === 'content_filter' ? 'SAFETY' : 'STOP';
          out.push(frame({
            candidates: [{ index: 0, content: { role: 'model', parts: [] }, finishReason }],
            usageMetadata: {
              promptTokenCount: usage.inputTokens,
              candidatesTokenCount: usage.outputTokens,
              totalTokenCount: usage.inputTokens + usage.outputTokens,
              ...(usage.reasoningTokens ? { thoughtsTokenCount: usage.reasoningTokens } : {}),
            },
            modelVersion: model,
          }));
        } else if (ev.type === 'error') {
          done = true;
          out.push(frame({ error: { code: 502, message: ev.message, status: 'INTERNAL' } }));
        }
        return out;
      },
      finish() {
        return done ? [] : this.push({ type: 'finish', reason: 'stop' });
      },
    };
  }

  throw new TranslateError(500, 'unsupported_protocol', `unsupported downstream stream protocol: ${protocol}`);
}

/** Convenience pipeline wiring SSE parser -> upstream decoder -> downstream encoder. */
export function createStreamTranslator(fromProtocol, toProtocol, opts = {}) {
  const decoder = createUpstreamStreamDecoder(fromProtocol, opts);
  const encoder = createDownstreamStreamEncoder(toProtocol, opts);
  const redactError = typeof opts.redactError === 'function' ? opts.redactError : null;
  const pendingOut = [];
  let streamError = null;
  let receivedUpstreamEvent = false;

  const emitEvent = ev => {
    const safeEv = ev.type === 'error' && redactError
      ? { ...ev, message: redactError(ev.message), ...(ev.code ? { code: redactError(ev.code) } : {}) }
      : ev;
    if (safeEv.type === 'error') streamError = safeEv;
    pendingOut.push(...encoder.push(safeEv));
  };

  const parser = createSseParser(frame => {
    const events = decoder.push(frame);
    if (events.length > 0) receivedUpstreamEvent = true;
    for (const ev of events) emitEvent(ev);
  });

  return {
    get receivedUpstreamEvent() {
      return receivedUpstreamEvent;
    },
    push(chunk) {
      pendingOut.length = 0;
      streamError = null;
      parser.push(chunk);
      return { frames: [...pendingOut], error: streamError, receivedUpstreamEvent };
    },
    finish() {
      pendingOut.length = 0;
      streamError = null;
      parser.flush();
      if (!receivedUpstreamEvent) {
        return { frames: [], error: streamError, receivedUpstreamEvent: false };
      }
      for (const ev of decoder.finish()) emitEvent(ev);
      pendingOut.push(...encoder.finish());
      return { frames: [...pendingOut], error: streamError, receivedUpstreamEvent: true };
    },
    encodeError(message, code = 'upstream_error') {
      const safeMessage = redactError ? redactError(message) : message;
      const safeCode = redactError ? redactError(code) : code;
      return encoder.push({ type: 'error', message: safeMessage, code: safeCode });
    },
  };
}
