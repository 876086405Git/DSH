// SPDX-License-Identifier: MIT

import { createRequire } from 'node:module'
import { resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { pathToFileURL } from 'node:url'

// The engine entry lives under the real rootfs path in Android Direct mode.
// CI runs the adapter outside the engine with an explicit locked prefix.
const testPrefix = process.env.DSH_TEST_PREFIX
const hostRequire = createRequire(testPrefix
  ? resolve(testPrefix, 'package.json')
  : resolve(process.argv[1] ?? '/opt/dsh/package.json'))
const llmPackage = pathToFileURL(hostRequire.resolve('@deepseek-ai/dsh-llm/package.json'))
const piAi = new URL('../../@earendil-works/pi-ai/dist/', llmPackage)
const [
  {
    CONTEXT_WINDOW_EXCEEDED_CODE, EMPTY_RESPONSE_CODE, LlmAdapter, LlmError,
    attributionHeaders, offloadedImageText, resolveRetryPolicy, textOnlyImageText,
  },
  { convertResponsesMessages, convertResponsesTools, cumulativeOpenAIUsage, processResponsesStream },
  { AssistantMessageEventStream },
] = await Promise.all([
  import(pathToFileURL(hostRequire.resolve('@deepseek-ai/dsh-llm')).href),
  import(new URL('api/openai-responses-shared.js', piAi).href),
  import(new URL('utils/event-stream.js', piAi).href),
])
const { _iterSSEMessages } = hostRequire('openai/streaming')

const PROVIDER = 'openai-siwc'
const BASE_URL = 'https://api.openai.com/v1'
const API = 'openai-responses'
// Let the combined catalog report this provider's failure without blocking other routes.
const MODEL_CATALOG_TIMEOUT_MS = 5_000
// models/catalog carries only a failure message per provider, not the error code.
const CATALOG_UNAVAILABLE = 'OpenAI model catalog temporarily unavailable.'
const RETRY_POLICY = resolveRetryPolicy({ mode: 'normal', maxRetries: 0 }, PROVIDER)
const ITEM_TYPES = new Set(['message', 'reasoning', 'function_call'])
const LOGIN_ERRORS = new Set(['siwc_sign_in_required', 'siwc_session_expired', 'siwc_plan_permission_missing', 'siwc_access_rejected'])

function argumentsObject(raw) {
  try {
    const value = JSON.parse(raw)
    if (value && typeof value === 'object' && !Array.isArray(value)) return value
  } catch {
    // Arguments may contain secrets.
  }
  throw new LlmError('A local function call has invalid JSON arguments.', 'INVALID_REQUEST')
}

async function piMessages(messages, model, scope, readImage) {
  const transcript = []
  for (const { role, content, source, toolCallId, isError } of messages) {
    const replay = source?.replayState
    const sameGrant = scope && source?.provider === PROVIDER && source.model === model.id &&
      replay?.response?.version === 1 && replay.response.scope === scope
    const blocks = []
    for (const [index, block] of content.entries()) {
      switch (block.type) {
        case 'text': {
          const phase = sameGrant && replay.blocks?.[index]
          blocks.push(isMessagePhase(phase) ? { ...block, textSignature: JSON.stringify(phase) } : block)
          break
        }
        case 'image': {
          if (role !== 'user' && role !== 'tool') throw new LlmError('Images require a user or tool message.', 'INVALID_REQUEST')
          const ref = block.attachment
          if (block.offloaded === true) blocks.push({ type: 'text', text: offloadedImageText(ref) })
          else if (!model.input.includes('image')) blocks.push({ type: 'text', text: textOnlyImageText(ref) })
          else blocks.push(await readImage(ref))
          break
        }
        case 'tool-call':
          blocks.push({ type: 'toolCall', id: block.id, name: block.name, arguments: argumentsObject(block.arguments) })
          break
        case 'reasoning': {
          const signature = encryptedReasoning(sameGrant && replay.blocks?.[index])
          if (signature) blocks.push({ type: 'thinking', thinking: '', thinkingSignature: JSON.stringify(signature) })
          break
        }
        case 'tool-addition':
        case 'tool-removal': break
        default: throw new LlmError('Unsupported SIWC message content.', 'INVALID_REQUEST')
      }
    }
    if (role === 'assistant') {
      transcript.push({ role, content: blocks, provider: source?.provider, model: source?.model, api: API, stopReason: 'stop' })
    } else if (role === 'tool') {
      transcript.push({ role: 'toolResult', content: blocks, toolCallId, isError })
    } else {
      transcript.push({ role: role === 'developer' ? 'system' : role, content: blocks })
    }
  }
  return transcript
}

async function responsesBody(model, options, scope, readImage) {
  const messages = await piMessages(options.messages, model, scope, readImage)
  const input = convertResponsesMessages(model, { messages }, new Set([PROVIDER]), {
    supportsMidConvoSystemMessages: true,
  }).map((item) => {
    // Developer instructions only; no server-stored output item references.
    if (item.role === 'system') return { ...item, role: 'developer' }
    if (item.type === 'message' || item.type === 'function_call') {
      const { id, ...stateless } = item
      return stateless
    }
    return item
  })
  if (options.system) {
    input.unshift({ type: 'message', role: 'developer', content: [{ type: 'input_text', text: options.system }] })
  }
  if (options.tools?.length) {
    // Keep the initial developer messages cacheable without moving tools past conversation turns.
    let toolIndex = 0
    while (input[toolIndex]?.role === 'developer') toolIndex++
    input.splice(toolIndex, 0, { type: 'additional_tools', role: 'developer', tools: convertResponsesTools(options.tools) })
  }
  return {
    model: model.id, input, store: false, stream: true,
    ...(options.reasoningEffort === undefined ? {} : { reasoning: { effort: options.reasoningEffort } }),
  }
}

function identifier(value) {
  return typeof value === 'string' && /^[a-zA-Z0-9_.-]{1,128}$/.test(value) ? value : undefined
}

function encryptedReasoning(item) {
  if (item?.type !== 'reasoning' || !identifier(item.id) || typeof item.encrypted_content !== 'string' || !item.encrypted_content) return undefined
  return { type: 'reasoning', id: item.id, summary: [], encrypted_content: item.encrypted_content }
}

function isMessagePhase(value) {
  return !!identifier(value?.id) && (value.phase === 'commentary' || value.phase === 'final_answer')
}

function responseReplay(content, scope) {
  if (!scope) return undefined
  const blocks = content.map((block) => {
    if (block.type === 'thinking' && block.thinkingSignature) {
      return encryptedReasoning(JSON.parse(block.thinkingSignature)) ?? null
    }
    if (block.type === 'text' && block.textSignature) {
      const phase = JSON.parse(block.textSignature)
      if (isMessagePhase(phase)) return { v: 1, id: phase.id, phase: phase.phase }
    }
    return null
  })
  if (blocks.some(Boolean)) return { response: { version: 1, scope }, blocks }
}

function inputModalities(value) {
  if (!Array.isArray(value)) return ['text']
  return [...new Set(value.filter((item) => item === 'text' || item === 'image'))]
}

function reasoningProfile(row) {
  if (!Array.isArray(row.supported_reasoning_levels)) return undefined
  const efforts = new Map()
  for (const level of row.supported_reasoning_levels) {
    const id = identifier(level?.effort)
    if (!id || efforts.has(id)) continue
    const description = typeof level.description === 'string' && level.description.trim()
    efforts.set(id, { id, name: id, ...(description ? { description } : {}) })
  }
  if (!efforts.size) return undefined
  const defaultEffort = row.default_reasoning_level
  return { efforts: [...efforts.values()], ...(efforts.has(defaultEffort) ? { defaultEffort } : {}) }
}

function responseError(response, payload, fallback, { code, status } = {}) {
  const upstreamCode = identifier(payload?.code)
  const errorCode = status === 401 || upstreamCode === 'subscription_sharing_invalid_user' ? 'SIWC_SIGN_IN_REQUIRED'
    : upstreamCode === 'context_length_exceeded' ? CONTEXT_WINDOW_EXCEEDED_CODE
    : upstreamCode === 'rate_limit_exceeded' || (status === 429 && !upstreamCode) ? 'RATE_LIMIT'
    : upstreamCode ?? code ?? 'SIWC_API_ERROR'
  const param = identifier(payload?.param)
  const requestId = identifier(response.headers.get('x-request-id'))
  const help = errorCode === 'subscription_sharing_usage_limit_exceeded' ? 'https://chatgpt.com/settings/usage' : undefined
  // Never forward upstream message/detail; either may quote request content or credentials.
  return new LlmError(
    [fallback, upstreamCode ?? errorCode, param && 'parameter: ' + param, help].filter(Boolean).join(': '),
    errorCode, { status, requestId },
  )
}

// Error receipts may contain fewer counters than a successful TokenUsage.
function reportedUsage(usage) {
  if (!usage || typeof usage !== 'object') return undefined
  const count = value => Number.isSafeInteger(value) && value >= 0 ? value : undefined
  const input = count(usage.input_tokens)
  const output = count(usage.output_tokens)
  const read = count(usage.input_tokens_details?.cached_tokens)
  const write = count(usage.input_tokens_details?.cache_write_tokens)
  const reasoning = count(usage.output_tokens_details?.reasoning_tokens)
  const total = count(usage.total_tokens)
  const result = {}
  const cached = (read ?? 0) + (write ?? 0)
  const details = usage.input_tokens_details
  const validSplit = details == null || typeof details === 'object' && !Array.isArray(details)
    && (!Object.hasOwn(details, 'cached_tokens') || read !== undefined)
    && (!Object.hasOwn(details, 'cache_write_tokens') || write !== undefined)
  if (input === undefined || cached <= input) {
    if (input !== undefined && validSplit) result.inputTokens = input - cached
    if (read !== undefined) result.cacheReadTokens = read
    if (write !== undefined) result.cacheWriteTokens = write
  }
  if (output !== undefined) result.outputTokens = output
  if (reasoning !== undefined && (output === undefined || reasoning <= output)) result.reasoningTokens = reasoning
  const minimum = Math.max(input ?? 0, cached) + Math.max(output ?? 0, reasoning ?? 0)
  if (total !== undefined && total >= minimum
      && (input === undefined || output === undefined || total === input + output)) result.totalTokens = total
  return Object.keys(result).length ? result : undefined
}

function readEvent(response, sse, observeUsage) {
  let event
  try {
    event = JSON.parse(sse.data)
  } catch {
    throw new LlmError('Malformed OpenAI Responses event.', 'MALFORMED_RESPONSE')
  }
  const type = event?.type ?? sse.event
  if (type === 'response.failed' || type === 'error' || sse.event === 'error') {
    throw responseError(response, event?.response?.error ?? event?.error ?? event, 'OpenAI Responses failed')
  }
  if (type === 'response.incomplete' || type === 'response.cancelled') {
    const reason = identifier(event?.response?.incomplete_details?.reason)
    const error = new LlmError(reason ? 'OpenAI response incomplete: ' + reason : 'OpenAI response did not complete.', 'SIWC_INCOMPLETE')
    if (type === 'response.incomplete' && event.response?.status === 'incomplete') {
      const usage = observeUsage(event.response)
      if (usage) error[Symbol.for('dsh-go.reportedResponseUsage')] = usage
    }
    throw error
  }
  if ((type === 'response.output_item.added' || type === 'response.output_item.done') && !ITEM_TYPES.has(event?.item?.type)) {
    throw new LlmError('Unsupported OpenAI Responses output item.', 'MALFORMED_RESPONSE')
  }
  if (type === 'response.completed') {
    const completed = event?.response
    if (!completed || typeof completed !== 'object' || Array.isArray(completed) ||
        (completed.status === undefined ? !Array.isArray(completed.output) : completed.status !== 'completed')) {
      throw new LlmError('Invalid OpenAI response terminal status.', 'MALFORMED_RESPONSE')
    }
  }
  return { ...event, type }
}

async function* responseFrames(response, control, disconnect) {
  try {
    yield* _iterSSEMessages(response, control)
  } catch (error) {
    if (control.signal.aborted) throw error
    throw disconnect('OpenAI request could not be completed.', 'TRANSPORT')
  }
}

async function* responsesEvents(response, requestSignal, observeUsage, disconnect) {
  const reader = new AbortController()
  const signal = AbortSignal.any([requestSignal, reader.signal])
  for await (const sse of responseFrames(response, { signal, abort: () => reader.abort() }, disconnect)) {
    if (sse.data === '[DONE]') {
      reader.abort()
      break
    }
    let event
    try {
      event = readEvent(response, sse, observeUsage)
    } catch (error) {
      reader.abort()
      throw error
    }
    const completed = event.type === 'response.completed'
    // A settled response must not wait for the remote stream's cancel/close handshake.
    if (completed) reader.abort()
    yield event
    if (completed) return
  }
  requestSignal.throwIfAborted()
  throw disconnect('OpenAI Responses stream ended without response.completed.', 'STREAM_CLOSED')
}

async function* decodeResponse(response, request, model) {
  const events = new AssistantMessageEventStream()
  const output = {
    content: [], stopReason: 'pending',
    usage: {
      input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0,
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
    },
  }
  let failure, observedUsage, completedUsage, emptyResponseCompleted = false
  const cumulative = cumulativeOpenAIUsage()
  const observeUsage = (snapshot, includeUsage = true) => reportedUsage(cumulative(snapshot?.id, includeUsage ? snapshot?.usage : undefined))
  const disconnect = (message, code) => {
    const error = new LlmError(message, code)
    if (observedUsage) error[Symbol.for('dsh-go.reportedResponseUsage')] = observedUsage
    return error
  }
  const decoded = processResponsesStream(responsesEvents(response, request.signal, observeUsage, disconnect), output, events, model, {
    onProviderStreamEvent(event) {
      if (event.type === 'response.created' || event.type === 'response.in_progress' || event.type === 'response.queued') {
        // A new response can be identified before it has published any usage.
        const inProgress = event.type !== 'response.queued' && event.response?.status === 'in_progress'
        observedUsage = observeUsage(event.response, inProgress)
      }
      if (event.type === 'response.completed') {
        completedUsage = observeUsage(event.response)
        // A terminal frame may list output items that the stream decoder never saw.
        emptyResponseCompleted = Array.isArray(event.response.output) && event.response.output.length === 0
      }
    },
  })
    .catch((error) => { failure = error })
    .finally(() => events.end(output))
  const tools = []
  for await (const event of events) {
    request.signal.throwIfAborted()
    const index = event.contentIndex
    switch (event.type) {
      case 'text_start': yield { type: 'block-start', index, blockType: 'text' }; break
      case 'text_delta': yield { type: 'text-delta', index, text: event.delta }; break
      case 'text_end': yield { type: 'block-end', index, block: { type: 'text', text: event.content } }; break
      case 'thinking_start': yield { type: 'block-start', index, blockType: 'reasoning' }; break
      case 'thinking_delta': yield { type: 'reasoning-delta', index, text: event.delta }; break
      case 'thinking_end': yield { type: 'block-end', index, block: { type: 'reasoning', text: event.content } }; break
      case 'toolcall_start': yield { type: 'block-start', index, blockType: 'tool-call' }; break
      case 'toolcall_delta': {
        const { id, name } = event.partial.content[index]
        yield { type: 'tool-call-delta', index, id: id.split('|')[0], name, argumentsDelta: event.delta }
        break
      }
      case 'toolcall_end': {
        const { id, name, arguments: args, argumentsError } = event.toolCall
        const callId = id.split('|')[0]
        if (argumentsError || !callId || !name) throw new LlmError('Invalid OpenAI function call.', 'MALFORMED_RESPONSE')
        tools.push({ type: 'block-end', index, block: { type: 'tool-call', id: callId, name, arguments: JSON.stringify(args) } })
        break
      }
    }
  }
  await decoded
  request.signal.throwIfAborted()
  if (failure) throw failure
  if (!output.content.length) {
    const error = new LlmError('OpenAI completed without any output.', EMPTY_RESPONSE_CODE)
    if (emptyResponseCompleted) error[Symbol.for('dsh-go.emptyResponseCompleted')] = true
    if (completedUsage) error[Symbol.for('dsh-go.reportedResponseUsage')] = completedUsage
    throw error
  }
  // An item-level done event is not enough to dispatch a local tool.
  for (const tool of tools) {
    request.signal.throwIfAborted()
    yield tool
  }
  request.signal.throwIfAborted()
  const { input, output: outputTokens, totalTokens, cacheRead, cacheWrite, reasoning } = output.usage
  yield { type: 'usage', usage: {
    inputTokens: input, outputTokens, totalTokens,
    ...(cacheRead ? { cacheReadTokens: cacheRead } : {}),
    ...(cacheWrite ? { cacheWriteTokens: cacheWrite } : {}),
    ...(reasoning ? { reasoningTokens: reasoning } : {}),
  } }
  request.signal.throwIfAborted()
  const replayState = responseReplay(output.content, request.scope)
  yield { type: 'finish', reason: { kind: tools.length ? 'tool-calls' : 'stop' }, ...(replayState ? { replayState } : {}) }
}

export function registerSiwcProvider({ llm, oauth, getAttachments = () => undefined, fetch = globalThis.fetch }) {
  let account = new AbortController()
  let catalog = new AbortController()
  let catalogModels
  let disposed = false

  async function readAccessToken(signal) {
    signal.throwIfAborted()
    let token
    try {
      token = await oauth.token(signal)
    } catch (error) {
      signal.throwIfAborted()
      if (LOGIN_ERRORS.has(error?.code)) {
        throw new LlmError('This provider needs a ChatGPT login with plan access.', 'SIWC_SIGN_IN_REQUIRED')
      }
      throw new LlmError('OpenAI authorization is temporarily unavailable.', 'SIWC_AUTH_UNAVAILABLE')
    }
    signal.throwIfAborted()
    if (typeof token !== 'string' || !token || /\s/.test(token) || token.startsWith('sk-')) {
      throw new LlmError('Sign in with ChatGPT to use this provider.', 'SIWC_SIGN_IN_REQUIRED')
    }
    return token
  }

  async function request(path, signal, body) {
    let token = await readAccessToken(signal)
    const scope = oauth.replayScope(token)
    const payload = body ? JSON.stringify(await body(scope)) : undefined
    for (let retried = false; ; retried = true) {
      signal.throwIfAborted()
      const response = await fetch(BASE_URL + path, {
        method: body ? 'POST' : 'GET', signal, redirect: 'error',
        headers: {
          ...attributionHeaders(),
          Authorization: 'Bearer ' + token,
          Accept: body ? 'text/event-stream' : 'application/json',
          ...(body ? { 'Content-Type': 'application/json' } : {}),
        },
        ...(body ? { body: payload } : {}),
      })
      if (response.ok) return { response, token, scope }

      const unauthorized = response.status === 401
      if (unauthorized) oauth.rejectAccess(token)
      const upstream = (await response.json().catch(() => null))?.error
      signal.throwIfAborted()
      const invalidUser = upstream?.code === 'subscription_sharing_invalid_user'
      if (!unauthorized && invalidUser) oauth.rejectAccess(token)
      // Retry only at HTTP admission, never after starting a stream. For a
      // chat POST, require an explicit token rejection and the same grant scope.
      if (!retried && scope && unauthorized && !invalidUser && (!body || upstream?.code === 'invalid_token')) {
        const next = await readAccessToken(signal)
        if (next !== token && oauth.replayScope(next) === scope) {
          token = next
          continue
        }
      }
      throw responseError(response, upstream, 'OpenAI HTTP ' + response.status, {
        code: 'SIWC_HTTP_ERROR', status: response.status,
      })
    }
  }

  class SiwcAdapter extends LlmAdapter {
    providerInfo() { return { id: PROVIDER, name: 'OpenAI (Sign in with ChatGPT)' } }
    providerRetryPolicy() { return RETRY_POLICY }

    async listModels(_provider, callerSignal) {
      const lifetime = catalog.signal
      const signal = callerSignal ? AbortSignal.any([lifetime, callerSignal]) : lifetime
      for (let attempt = 1; ; attempt++) {
        const start = performance.now()
        try {
          const models = await this.#readCatalog(signal)
          if (attempt > 1 && !signal.aborted) {
            console.info(`[dsh-app auth] SIWC catalog recovered attempt=${attempt} ms=${Math.round(performance.now() - start)}`)
          }
          return models
        } catch (error) {
          callerSignal?.throwIfAborted()
          if (lifetime.aborted) return []
          const status = error?.failure?.status
          const reason = error?.code === 'TIMEOUT' ? 'timeout'
            : error instanceof TypeError ? 'network'
            : error?.code === 'SIWC_AUTH_UNAVAILABLE' ? 'auth-unavailable'
            : [500, 502, 503, 504].includes(status) ? `http-${status}` : null
          if (!reason) throw error
          console.warn(`[dsh-app auth] SIWC catalog ${reason} attempt=${attempt} ms=${Math.round(performance.now() - start)}`)
          if (attempt === 2) {
            throw new LlmError(CATALOG_UNAVAILABLE, error.code ?? 'TRANSPORT', { status })
          }
          // Only this GET is retried. Never replay a turn or cross a grant change.
          try {
            await delay(400, undefined, { signal })
          } catch (cause) {
            callerSignal?.throwIfAborted()
            if (lifetime.aborted) return []
            throw cause
          }
        }
      }
    }

    async #readCatalog(callerSignal) {
      const catalogSignal = catalog.signal
      callerSignal?.throwIfAborted()
      const status = await oauth.status()
      callerSignal?.throwIfAborted()
      if (catalogSignal.aborted || !status.signedIn || status.planEnabled === false) return []
      const deadline = AbortSignal.timeout(MODEL_CATALOG_TIMEOUT_MS)
      const signal = AbortSignal.any([catalogSignal, deadline, ...(callerSignal ? [callerSignal] : [])])
      try {
        const { response } = await request('/models', signal)
        let result
        try {
          result = await response.json()
        } catch (error) {
          if (!(error instanceof SyntaxError)) throw error
        }
        signal.throwIfAborted()
        const models = result?.models
        if (!Array.isArray(models)) throw new LlmError('Invalid OpenAI model catalog.', 'INVALID_CATALOG')
        const listed = new Map()
        for (const row of models) {
          if (row?.visibility !== 'list' || typeof row.slug !== 'string' || !row.slug.trim() || listed.has(row.slug)) continue
          const id = row.slug
          const name = typeof row.display_name === 'string' && row.display_name.trim() ? row.display_name : id
          const reasoning = reasoningProfile(row)
          const contextWindow = row.context_window
          listed.set(id, {
            provider: PROVIDER, id, name, inputModalities: inputModalities(row.input_modalities),
            ...(reasoning ? { reasoning } : {}),
            ...(Number.isSafeInteger(contextWindow) && contextWindow > 0 ? { context: { contextWindow } } : {}),
          })
        }
        catalogModels = listed
        return [...listed.values()]
      } catch (error) {
        if (deadline.aborted && signal.reason === deadline.reason) {
          throw new LlmError('OpenAI model catalog request timed out.', 'TIMEOUT')
        }
        if (catalogSignal.aborted) return []
        throw error
      }
    }

    async resolveModel(provider, id, signal) {
      signal?.throwIfAborted()
      if (!catalogModels) {
        try {
          await this.#readCatalog(signal)
        } catch (error) {
          signal?.throwIfAborted()
          // A temporarily unavailable catalog must not prevent using a saved model without an explicit effort.
          if (!(error instanceof TypeError) && error?.code !== 'TIMEOUT' && error?.code !== 'INVALID_CATALOG' &&
              !(error?.failure?.status >= 500)) throw error
        }
      }
      return catalogModels?.get(id) ?? { provider, id, name: id, inputModalities: ['text'] }
    }

    async prepareCall(provider, id, signal) {
      const accountSignal = account.signal
      const model = await this.resolveModel(provider, id, signal)
      // DSH projects history with these same capabilities before dispatch.
      const input = [...model.inputModalities]
      return { model, stream: (options) => this.#stream(options, input, accountSignal) }
    }

    stream(options) {
      const input = catalogModels?.get(options.model)?.inputModalities ?? ['text']
      return this.#stream(options, input, account.signal)
    }

    async *#stream(options, input, accountSignal) {
      const transport = new AbortController()
      const signal = AbortSignal.any([accountSignal, transport.signal, ...(options.signal ? [options.signal] : [])])
      // Only the fields used by pi-ai's conversion and decoding, not model limits or prices.
      const model = { id: options.model, provider: PROVIDER, api: API, input,
        cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } }
      const images = new Map()
      const readImage = async (ref) => {
        if (images.has(ref.attachmentId)) return images.get(ref.attachmentId)
        signal.throwIfAborted()
        try {
          const target = this.imageRequestTarget(PROVIDER, model.id, ref)
          const version = await getAttachments()?.readImageRequest(ref, target, signal)
          const image = { type: 'image', data: Buffer.from(version.data).toString('base64'), mimeType: version.mediaType }
          images.set(ref.attachmentId, image)
          return image
        } catch {
          throw new LlmError('Unable to read the normalized image for OpenAI.', 'SIWC_IMAGE_UNAVAILABLE')
        }
      }
      let accessToken
      try {
        signal.throwIfAborted()
        const { response, token, scope } = await request('/responses', signal, (scope) => responsesBody(model, options, scope, readImage))
        accessToken = token
        const contentType = response.headers.get('content-type')?.split(';', 1)[0]?.trim().toLowerCase()
        // The direct subscription route can omit this header on otherwise valid SSE.
        if (!response.body || (contentType && contentType !== 'text/event-stream')) {
          throw new LlmError('Expected an OpenAI Responses event stream.', 'MALFORMED_RESPONSE')
        }
        yield* decodeResponse(response, { signal, scope }, model)
      } catch (error) {
        if (signal.aborted) throw new LlmError('OpenAI request cancelled.', 'ABORTED')
        if (accessToken && error?.code === 'SIWC_SIGN_IN_REQUIRED') oauth.rejectAccess(accessToken)
        if (error instanceof LlmError) throw error
        // Avoid SDK or network error text that might embed a credential.
        throw new LlmError('OpenAI request could not be completed.', 'TRANSPORT')
      } finally {
        transport.abort()
      }
    }
  }

  const unregister = llm.registerAdapter([PROVIDER], new SiwcAdapter())
  return {
    dispose() {
      if (disposed) return
      disposed = true
      catalog.abort()
      account.abort()
      catalogModels = undefined
      unregister()
    },
    invalidate({ stopRequests = true } = {}) {
      if (disposed) return
      catalog.abort()
      catalog = new AbortController()
      if (stopRequests) {
        account.abort()
        account = new AbortController()
      }
      catalogModels = undefined
      unregister.replace([PROVIDER])
    },
  }
}
