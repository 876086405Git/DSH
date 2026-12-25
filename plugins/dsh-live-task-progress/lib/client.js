window.__ModuleLoader__.load({
  id: 'dsh-live-task-progress',
  factory(require) {
    const React = require('react')
    const h = React.createElement
    const { useEffect, useMemo, useState, useRef } = React
    const EMPTY = []
    const NS = 'taskProgress'

    const zh = {
      'strip.aria': '运行中的任务',
      'kind.download': '下载 {name}',
      'action.view': '查看',
      'action.hide': '收起',
      'action.stop': '停止',
      'action.pause': '暂停',
      'action.resume': '继续',
      'action.copy': '复制输出',
      'action.copied': '已复制',
      'action.copyFailed': '复制失败，请手动选择',
      'action.follow': '跟随输出',
      'detail.paused': '已暂停',
      'action.confirmStop': '确认停止',
      'action.skipWait': '跳过等待',
      'aria.view': '查看 {title} 的实时输出',
      'aria.hide': '收起 {title} 的输出',
      'aria.stop': '停止 {title}',
      'aria.confirmStop': '确认停止 {title}',
      'aria.skip': '跳过对 {title} 的等待',
      'output.aria': '{title} 的实时输出',
      'output.empty': '（暂无输出）',
      'output.gap': '较早的输出已丢弃',
      'output.error': '实时输出中断：{error}',
      'tag.estimate': '估算',
      'tag.more': '还有 {n} 个任务',
      'detail.estimate': '预计约 {estimate} · 已用 {elapsed} · 剩余 {remaining}',
      'detail.overrun': '已用 {elapsed} · 已超预计 {over}',
      'detail.overEstimate': '已超预计 {over}',
      'detail.elapsed': '已用 {elapsed}',
      'detail.stopping': '正在停止',
      'bar.aria': '{title} 的进度',
      'duration.seconds': '{n} 秒',
      'duration.minutes': '{m} 分钟',
      'duration.minutesSeconds': '{m} 分 {s} 秒',
      'duration.hours': '{h} 小时 {m} 分钟',
      'error.stop': '停止失败：{message}',
      'error.skip': '跳过等待失败：{message}',
      'skip.message': '（用户点了“跳过等待”）先别等这个后台任务，继续做别的事；它还在后台运行，完成后会通知你。',
    }

    const en = {
      'strip.aria': 'Running tasks',
      'kind.download': 'Download {name}',
      'action.view': 'View',
      'action.hide': 'Hide',
      'action.stop': 'Stop',
      'action.pause': 'Pause',
      'action.resume': 'Resume',
      'action.copy': 'Copy output',
      'action.copied': 'Copied',
      'action.copyFailed': 'Copy failed, select text manually',
      'action.follow': 'Follow output',
      'detail.paused': 'Paused',
      'action.confirmStop': 'Confirm stop',
      'action.skipWait': 'Skip wait',
      'aria.view': 'View live output for {title}',
      'aria.hide': 'Hide output for {title}',
      'aria.stop': 'Stop {title}',
      'aria.confirmStop': 'Confirm stopping {title}',
      'aria.skip': 'Skip waiting for {title}',
      'output.aria': 'Live output for {title}',
      'output.empty': '(no output yet)',
      'output.gap': 'Earlier output was dropped',
      'output.error': 'Live output interrupted: {error}',
      'tag.estimate': 'estimated',
      'tag.more': '{n} more',
      'detail.estimate': '~{estimate} estimated · {elapsed} elapsed · {remaining} left',
      'detail.overrun': '{elapsed} elapsed · {over} past estimate',
      'detail.overEstimate': '{over} past estimate',
      'detail.elapsed': '{elapsed} elapsed',
      'detail.stopping': 'stopping',
      'bar.aria': '{title} progress',
      'duration.seconds': '{n}s',
      'duration.minutes': '{m}m',
      'duration.minutesSeconds': '{m}m {s}s',
      'duration.hours': '{h}h {m}m',
      'error.stop': 'Could not stop: {message}',
      'error.skip': 'Could not skip wait: {message}',
      'skip.message': '(The user clicked "Skip wait".) Do not wait for this background job; continue with other work. It keeps running and you will be notified when it finishes.',
    }

    const CSS = `
.tp-root {
  box-sizing: border-box;
  flex: none;
  margin: 0 auto;
  width: calc(
    100% -
    var(--dsh-composer-side-clearance) -
    var(--dsh-composer-side-clearance) -
    var(--dsh-composer-dock-inset) -
    var(--dsh-composer-dock-inset) -
    var(--dsh-composer-dock-inset) -
    var(--dsh-composer-dock-inset)
  );
  max-width: calc(
    var(--dsh-composer-card-max-width) -
    var(--dsh-composer-dock-inset) -
    var(--dsh-composer-dock-inset) -
    var(--dsh-composer-dock-inset) -
    var(--dsh-composer-dock-inset)
  );
  border: 0;
  --dsw-elevation-stroke-color: var(--dsw-alias-border-l1);
  border-radius: var(--dsw-radius-lg);
  background: var(--dsw-specific-menu);
  backdrop-filter: var(--dsw-menu-backdrop-filter);
  box-shadow: var(--dsw-elevation-panel);
  --dsh-scrollbar-thumb: var(--dsw-alias-scrollbar-bg-l2);
  --dsh-scrollbar-thumb-hover: var(--dsw-alias-scrollbar-hover-l2);
  color: var(--dsw-alias-label-secondary);
  font-family: inherit;
  font-size: 13px;
  line-height: calc(20px + var(--dsh-content-font-delta-secondary, 0px));
  font-variant-numeric: tabular-nums;
  overflow: hidden;
}
.tp-motion {
  display: grid;
  grid-template-rows: 1fr;
  transition: grid-template-rows 260ms cubic-bezier(.2,.8,.2,1),
    opacity 190ms ease-out, transform 260ms cubic-bezier(.2,.8,.2,1);
}
.tp-motion-clip {
  min-height: 0;
  min-width: 0;
  overflow: hidden;
}
@starting-style {
  .tp-motion {
    grid-template-rows: 0fr;
    opacity: 0;
    transform: translateY(5px);
  }
}
.tp-motion.tp-leaving {
  pointer-events: none;
  grid-template-rows: 0fr;
  opacity: 0;
  transform: translateY(-3px);
  transition: grid-template-rows 240ms cubic-bezier(.4,0,.2,1) 60ms,
    opacity 180ms ease-in 30ms, transform 240ms ease-in;
}
.tp-task {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
  padding: 8px 12px;
}
.tp-motion + .tp-motion .tp-task {
  box-shadow: inset 0 1px var(--dsw-alias-border-l1);
}
.tp-main {
  display: flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
}
.tp-title {
  flex: 0 1 auto;
  max-width: 34%;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--dsw-alias-label-primary);
  font-size: 13px;
  line-height: 20px;
  font-weight: 500;
}
.tp-tag {
  flex: none;
  color: var(--dsw-alias-label-tertiary);
  font-size: 12px;
  line-height: 20px;
  white-space: nowrap;
}
.tp-bar {
  flex: 0 1 200px;
  min-width: 96px;
  height: 6px;
  border-radius: 99px;
  background: var(--dsw-alias-border-l2);
  overflow: hidden;
  position: relative;
}
.tp-fill {
  height: 100%;
  min-width: 0;
  border-radius: inherit;
  background: var(--dsw-alias-state-business-primary, var(--dsw-alias-brand-primary));
  transition: width 300ms ease;
}
.tp-fill-est {
  background: repeating-linear-gradient(135deg, var(--dsw-alias-state-business-primary, var(--dsw-alias-brand-primary)) 0 4px, transparent 4px 8px);
  opacity: .85;
}
.tp-fill-warn { background: var(--dsw-alias-state-warn-primary); }
.tp-fill-warn.tp-fill-est {
  background: repeating-linear-gradient(135deg, var(--dsw-alias-state-warn-primary) 0 4px, transparent 4px 8px);
}
.tp-indeterminate {
  width: 35%;
  animation: tp-indeterminate 1.4s ease-in-out infinite;
}
@keyframes tp-indeterminate {
  0% { transform: translateX(-120%); }
  100% { transform: translateX(320%); }
}
@media (prefers-reduced-motion: reduce) {
  .tp-indeterminate { animation: none; width: 60%; transform: none; opacity: .55; }
  .tp-fill, .tp-motion, .tp-motion.tp-leaving { transition: none; }
}
.tp-detail {
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--dsw-alias-label-tertiary);
  font-size: 13px;
  line-height: 20px;
  font-variant-numeric: tabular-nums;
}
.tp-warn .tp-detail { color: var(--dsw-alias-state-warn-primary); }
.tp-actions {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  flex: none;
  margin-left: auto;
}
.tp-action {
  appearance: none;
  border: 0;
  border-radius: var(--dsw-radius-sm, 6px);
  background: transparent;
  color: var(--dsw-alias-label-tertiary);
  font: inherit;
  font-size: 12px;
  line-height: 20px;
  padding: 0 6px;
  cursor: pointer;
  white-space: nowrap;
}
@media (hover: hover) {
  .tp-action:hover:not(:disabled) {
    background: var(--dsw-alias-interactive-bg-hover);
    color: var(--dsw-alias-label-secondary);
  }
}
.tp-action:focus-visible {
  outline: 2px solid var(--dsw-focus-ring-color, var(--dsw-alias-state-business-primary));
  outline-offset: -1px;
}
.tp-action:disabled { opacity: .5; cursor: default; }
.tp-action-danger { color: var(--dsw-alias-state-error-primary); }
.tp-error {
  color: var(--dsw-alias-state-error-primary);
  font-size: 12px;
  line-height: 18px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.tp-more {
  color: var(--dsw-alias-label-tertiary);
  font-size: 12px;
  line-height: 20px;
  padding: 2px 12px 8px;
  white-space: nowrap;
}
.tp-output {
  box-sizing: border-box;
  width: 100%;
  max-height: 220px;
  overflow: auto;
  padding: 8px 12px;
  border-top: 1px solid var(--dsw-alias-border-l1);
  background: var(--dsw-alias-bg-base);
  color: var(--dsw-alias-label-secondary);
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 12px;
  line-height: 18px;
  white-space: pre-wrap;
  word-break: break-word;
  overscroll-behavior: contain;
}
.tp-output-title {
  display: flex;
  align-items: center;
  gap: 8px;
  color: var(--dsw-alias-label-tertiary);
  margin-bottom: 4px;
  font-family: inherit;
}
.tp-output-title > span { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.tp-output-title label { white-space: nowrap; cursor: pointer; }
.tp-scroll { max-height: 164px; overflow: auto; overflow-anchor: none; }
.tp-output pre {
  margin: 0;
  font: inherit;
  white-space: pre-wrap;
  word-break: break-word;
}
.tp-notice { color: var(--dsw-alias-label-tertiary); }
.tp-notice-error { color: var(--dsw-alias-state-error-primary); }
`

    const UNITS = '小时|分钟|分|秒钟|秒|hours?|minutes?|mins?|min|seconds?|secs?|sec|hrs?|h|m|s'
    const CHINESE_ETA = new RegExp(
      `(?:预计|预估|估计)(?:耗时|时间|需要)?\\s*[约大概大约~≈:]?\\s*(\\d+(?:\\.\\d+)?)\\s*(?:(?:-|–|—|~|到|至)\\s*(\\d+(?:\\.\\d+)?)\\s*)?(${UNITS})(?![a-z])`,
      'i',
    )
    const ENGLISH_ETA = new RegExp(
      `(?:^|[^a-z])(?:eta|est\\.?|estimate)\\s*[~≈:]?\\s*(?:about\\s+|around\\s+)?(\\d+(?:\\.\\d+)?)\\s*(?:(?:-|–|—|~|to)\\s*(\\d+(?:\\.\\d+)?)\\s*)?(${UNITS})(?![a-z])`,
      'i',
    )
    const TAIL_SECONDS = /^\s*(\d+(?:\.\d+)?)\s*(秒钟|秒|seconds?|secs?|sec|s)(?![a-z])/i
    const TAIL_MINUTES = /^\s*(\d+(?:\.\d+)?)\s*(分钟|分|minutes?|mins?|m)(?![a-z])/i

    function unitSeconds(unit) {
      const value = String(unit).toLowerCase()
      if (value === '小时' || value === 'h' || value === 'hr' || value === 'hrs' || value === 'hour' || value === 'hours') return 3600
      if (value === '分钟' || value === '分' || value === 'm' || value === 'min' || value === 'mins' || value === 'minute' || value === 'minutes') return 60
      if (value === '秒钟' || value === '秒' || value === 's' || value === 'sec' || value === 'secs' || value === 'second' || value === 'seconds') return 1
      return undefined
    }

    function parseEstimateSeconds(text) {
      if (typeof text !== 'string' || text === '') return undefined
      let match = CHINESE_ETA.exec(text)
      if (match === null) match = ENGLISH_ETA.exec(text)
      if (match === null) return undefined
      const multiplier = unitSeconds(match[3])
      if (multiplier === undefined) return undefined
      const first = Number(match[1])
      const second = match[2] !== undefined ? Number(match[2]) : first
      if (!Number.isFinite(first) || !Number.isFinite(second)) return undefined
      let seconds = Math.max(first, second) * multiplier
      let rest = text.slice(match.index + match[0].length)
      const minutes = multiplier === 3600 ? TAIL_MINUTES.exec(rest) : null
      if (minutes !== null) {
        seconds += Number(minutes[1]) * 60
        rest = rest.slice(minutes[0].length)
      }
      const tail = TAIL_SECONDS.exec(rest)
      if (tail !== null) {
        const extra = Number(tail[1])
        if (Number.isFinite(extra)) seconds += extra
      }
      if (!Number.isFinite(seconds) || seconds <= 0) return undefined
      return seconds
    }

    function waitSeconds(amount, unit) {
      const value = Number(amount)
      if (!Number.isFinite(value) || value <= 0) return undefined
      const key = String(unit).toLowerCase()
      if (key === 'ms' || key === '毫秒' || key === 'millisecond' || key === 'milliseconds') return value / 1000
      if (key === 's' || key === 'sec' || key === 'secs' || key === 'second' || key === 'seconds' || key === '秒') return value
      if (key === 'm' || key === 'min' || key === 'mins' || key === 'minute' || key === 'minutes' || key === '分钟') return value * 60
      return undefined
    }

    function parseWaitSeconds(text) {
      if (typeof text !== 'string') return undefined
      const trimmed = text.trim()
      if (trimmed === '') return undefined
      const sleep = /^sleep\s+(\d+(?:\.\d+)?)$/i.exec(trimmed)
      if (sleep !== null) return waitSeconds(sleep[1], 's')
      let match = /^(?:wait|等待|sleep)(?:\s+for)?[\s:：]*(\d+(?:\.\d+)?)\s*(milliseconds?|毫秒|ms|seconds?|secs?|sec|s|minutes?|mins?|min|m|秒|分钟)\s*[。.!！]?$/i.exec(trimmed)
      if (match !== null) {
        const seconds = waitSeconds(match[1], match[2])
        if (seconds !== undefined) return seconds
      }
      match = /^Start-Sleep(?:\s+-(milliseconds?|ms|seconds?|sec|s))?\s+(\d+(?:\.\d+)?)\s*$/i.exec(trimmed)
      if (match !== null) {
        const seconds = waitSeconds(match[2], match[1] ?? 's')
        if (seconds !== undefined) return seconds
      }
      return undefined
    }

    function parseDownloadProgress(line) {
      const result = { percent: undefined, estimateTotal: undefined, stalled: undefined, connecting: false }
      if (typeof line !== 'string' || line === '') return result
      result.connecting = /^Connecting/i.test(line)
      const percent = /(?:^|[^\d])(\d{1,3})%/.exec(line)
      if (percent !== null) result.percent = Math.max(0, Math.min(100, Number(percent[1])))
      const clock = /est\. total (\d+):(\d{2})(?::(\d{2}))?/.exec(line)
      if (clock !== null) {
        result.estimateTotal = clock[3] !== undefined
          ? Number(clock[1]) * 3600 + Number(clock[2]) * 60 + Number(clock[3])
          : Number(clock[1]) * 60 + Number(clock[2])
      }
      const stalled = /no data (\d+)s/i.exec(line)
      if (stalled !== null) result.stalled = Number(stalled[1])
      return result
    }

    function formatClock(seconds) {
      const total = Math.max(0, Math.floor(Number.isFinite(Number(seconds)) ? Number(seconds) : 0))
      const hours = Math.floor(total / 3600)
      const minutes = Math.floor((total % 3600) / 60)
      const secs = total % 60
      if (hours > 0) return `${hours}:${String(minutes).padStart(2, '0')}:${String(secs).padStart(2, '0')}`
      return `${minutes}:${String(secs).padStart(2, '0')}`
    }

    function formatDurationLabel(seconds, t) {
      const total = Math.max(1, Math.round(Number(seconds) || 0))
      if (total < 60) return t('duration.seconds', { n: total })
      const hours = Math.floor(total / 3600)
      const minutes = Math.floor((total % 3600) / 60)
      const secs = total % 60
      if (hours > 0) return t('duration.hours', { h: hours, m: minutes })
      if (secs > 0) return t('duration.minutesSeconds', { m: minutes, s: secs })
      return t('duration.minutes', { m: minutes })
    }

    function normalizeAppear(value) {
      return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : 10000
    }

    function isLive(job) {
      return job !== null && typeof job === 'object' && (job.status === 'running' || job.status === 'stopping')
    }

    function isShellName(name) {
      return name === 'pwsh' || name === 'bash'
    }

    function contentText(content) {
      if (!Array.isArray(content)) return ''
      let text = ''
      for (const block of content) {
        if (block !== null && typeof block === 'object' && block.type === 'text' && typeof block.text === 'string') text += block.text
      }
      return text
    }

    function readText(args, key) {
      if (args === null || args === undefined || typeof args.text !== 'function') return undefined
      try {
        return args.text(key)
      } catch {
        return undefined
      }
    }

    function readValue(args, key) {
      if (args === null || args === undefined || typeof args.value !== 'function') return undefined
      try {
        return args.value(key)
      } catch {
        return undefined
      }
    }

    const EMPTY_CHAT_DATA = { runningCalls: EMPTY, nodes: EMPTY }

    function sameList(left, right) {
      if (left === right) return true
      if (left.length !== right.length) return false
      for (let index = 0; index < left.length; index += 1) {
        if (left[index] !== right[index]) return false
      }
      return true
    }

    function sameChatToolData(left, right) {
      return left === right || (sameList(left.runningCalls, right.runningCalls) && sameList(left.nodes, right.nodes))
    }

    // DSH 0.4 exposes projected tool calls on snapshot.nodes: each tool-call
    // node owns a root ToolCallBlock whose subCalls recursively hold nested
    // calls and their tool-result blocks. Keep the legacy shape for 0.3 hosts.
    function extractChatToolData(state) {
      const legacy = state?.legacy
      if (legacy !== null && legacy !== undefined) {
        const runningCalls = legacy.runningCalls ?? EMPTY
        const nodes = legacy.nodes ?? EMPTY
        if (runningCalls.length === 0 && nodes.length === 0) return EMPTY_CHAT_DATA
        return { runningCalls, nodes }
      }
      const store = state?.nodes
      if (store === null || store === undefined || typeof store.values !== 'function') return EMPTY_CHAT_DATA
      const runningCalls = []
      const nodes = []
      const seen = new Set()
      const stack = []
      for (const node of store.values()) {
        if (node?.kind !== 'tool-call') continue
        const root = node.data?.root
        if (root !== null && root !== undefined && typeof root === 'object') stack.push(root)
      }
      stack.reverse()
      while (stack.length > 0) {
        const block = stack.pop()
        if (block === null || block === undefined || typeof block !== 'object' || seen.has(block)) continue
        seen.add(block)
        if (block.kind === 'tool-result') nodes.push(block)
        else if (block.phase === 'start') runningCalls.push(block)
        if (Array.isArray(block.subCalls)) {
          for (let index = block.subCalls.length - 1; index >= 0; index -= 1) {
            const child = block.subCalls[index]
            if (child !== null && child !== undefined && typeof child === 'object') stack.push(child)
          }
        }
      }
      if (runningCalls.length === 0 && nodes.length === 0) return EMPTY_CHAT_DATA
      return {
        runningCalls: runningCalls.length === 0 ? EMPTY : runningCalls,
        nodes: nodes.length === 0 ? EMPTY : nodes,
      }
    }

    function buildLookup(jobs, runningCalls, nodes) {
      const lookup = new Map()
      const ids = new Set()
      for (const job of jobs) {
        const id = String(job.id)
        ids.add(id)
        lookup.set(id, { description: undefined, estimate: undefined, waiting: false })
      }
      for (const call of runningCalls) {
        if (call === null || call === undefined || call.name !== 'job_output' || call.phase !== 'start') continue
        const jobId = readText(call.args, 'job_id')
        if (typeof jobId !== 'string' || !ids.has(jobId)) continue
        const wait = readValue(call.args, 'wait')
        if (wait === true) lookup.get(jobId).waiting = true
      }
      const unmatched = []
      for (const job of jobs) {
        if (!isShellName(job.kind)) continue
        const entry = lookup.get(String(job.id))
        // DSH emits the job id in both background and promoted results.
        // An exact id takes precedence over another live call of the same command.
        const result = nodes.find(node => {
          if (node?.kind !== 'tool-result' || node.name !== job.kind) return false
          const command = readText(node.args, 'command')
          if (command !== undefined && command !== job.label) return false
          const match = /\bbackground job ([\w-]+)\]?\s*$/.exec(contentText(node.content))
          return match?.[1] === String(job.id)
        })
        if (result === undefined) unmatched.push(job)
        else entry.description = readText(result.args, 'description')
      }
      for (const job of unmatched) {
        if (unmatched.some(other => other !== job && other.kind === job.kind && other.label === job.label)) continue
        const calls = runningCalls.filter(call => call?.phase === 'start' && call.name === job.kind
          && readText(call.args, 'command') === job.label)
        if (calls.length === 1) {
          lookup.get(String(job.id)).description = readText(calls[0].args, 'description')
        }
      }
      for (const entry of lookup.values()) {
        const { description } = entry
        if (typeof description === 'string') {
          entry.estimate = parseEstimateSeconds(description) ?? parseWaitSeconds(description)
        }
      }
      return lookup
    }

    function buildView(job, entry, now, t) {
      const elapsedSeconds = Math.max(0, (now - job.startedAt) / 1000)
      const elapsed = formatClock(elapsedSeconds)
      const info = entry ?? { description: undefined, estimate: undefined, waiting: false }
      const labelWait = parseWaitSeconds(job.label)
      const estimate = Number.isFinite(info.estimate) && info.estimate > 0 ? info.estimate : labelWait
      let title = job.label
      let fullTitle = job.label
      let detail = ''
      let variant = 'indeterminate'
      let fill = 0
      let tone = 'normal'
      let estimated = false

      if (job.kind === 'download') {
        const progress = typeof job.progress === 'string' ? job.progress : ''
        const parsed = parseDownloadProgress(progress)
        title = t('kind.download', { name: job.label })
        fullTitle = job.label
        detail = progress !== '' ? progress : t('detail.elapsed', { elapsed })
        if (parsed.percent !== undefined) {
          variant = 'measured'
          fill = Math.min(0.99, parsed.percent / 100)
        } else if (Number.isFinite(parsed.estimateTotal) && parsed.estimateTotal > 0) {
          variant = 'estimated'
          estimated = true
          fill = Math.min(0.95, elapsedSeconds / parsed.estimateTotal)
          if (elapsedSeconds > parsed.estimateTotal) {
            tone = 'warn'
            fill = 0.95
            detail = `${detail} · ${t('detail.overEstimate', { over: formatClock(elapsedSeconds - parsed.estimateTotal) })}`
          }
        }
        if (parsed.stalled !== undefined) tone = 'warn'
        if (progress.startsWith('Paused · ')) {
          detail = t('detail.paused') + ' · ' + progress.slice(9).split(' · 0 B/s')[0]
          tone = 'normal'
        }
        if (job.status === 'stopping') detail = `${t('detail.stopping')} · ${detail}`
      } else {
        if (isShellName(job.kind) && typeof info.description === 'string' && info.description.trim() !== '') {
          title = info.description
          fullTitle = `${info.description}\n${job.label}`
        }
        if (typeof job.progress === 'string' && job.progress !== '') {
          detail = job.progress
        } else if (estimate !== undefined && estimate > 0) {
          variant = 'estimated'
          estimated = true
          fill = Math.min(0.95, elapsedSeconds / estimate)
          if (elapsedSeconds > estimate) {
            tone = 'warn'
            fill = 0.95
            detail = t('detail.overrun', { elapsed, over: formatClock(elapsedSeconds - estimate) })
          } else {
            const remaining = formatClock(Math.max(0, Math.ceil(estimate - elapsedSeconds)))
            detail = t('detail.estimate', { estimate: formatDurationLabel(estimate, t), elapsed, remaining })
          }
        } else {
          detail = t('detail.elapsed', { elapsed })
        }
        if (job.status === 'stopping') detail = `${t('detail.stopping')} · ${detail}`
      }

      return {
        id: String(job.id),
        job,
        title,
        fullTitle,
        detail,
        variant,
        fill,
        tone,
        estimated,
        // A download is meant to finish on its own; "skip wait" is only for command jobs
        // the agent is blocking on. Downloads offer view and stop.
        canSkip: isShellName(job.kind) && info.waiting === true,
      }
    }

    function shorten(text) {
      const flat = String(text ?? 'failed').replace(/\s+/g, ' ').trim()
      return flat.length > 120 ? `${flat.slice(0, 119)}…` : flat
    }

    function TaskPill(props) {
      const {
        view, expanded, armed, pendingStop, pendingSkip,
        canStop, canSkip, errorText, canPause, onPause,
        onToggle, onStop, onSkip, onDisarm, t,
      } = props
      const { job, title, fullTitle, detail, variant, fill, tone, estimated } = view
      const percentValue = variant === 'indeterminate' ? undefined : Math.round(fill * 100)
      const fillClass = [
        'tp-fill',
        variant === 'estimated' ? 'tp-fill-est' : '',
        variant === 'indeterminate' ? 'tp-indeterminate' : '',
        tone === 'warn' ? 'tp-fill-warn' : '',
      ].filter(Boolean).join(' ')
      const barProps = {
        className: 'tp-bar',
        role: 'progressbar',
        'aria-label': t('bar.aria', { title }),
        'aria-valuemin': 0,
        'aria-valuemax': 100,
      }
      if (percentValue !== undefined) {
        barProps['aria-valuenow'] = percentValue
        barProps['aria-valuetext'] = detail
      }
      const stopLabel = armed ? t('action.confirmStop') : t('action.stop')
      return h('div', {
        className: `tp-task${tone === 'warn' ? ' tp-warn' : ''}`,
        onMouseLeave: () => {
          if (armed) onDisarm()
        },
      },
        h('div', { className: 'tp-main' },
          h('span', { className: 'tp-title', title: fullTitle }, title),
          estimated ? h('span', { className: 'tp-tag' }, t('tag.estimate')) : null,
          h('div', barProps,
            h('div', {
              className: fillClass,
              style: variant === 'indeterminate' ? undefined : { width: `${Math.round(fill * 1000) / 10}%` },
            }),
          ),
          h('span', { className: 'tp-detail', title: detail }, detail),
          h('span', { className: 'tp-actions' },
            h('button', {
              type: 'button',
              className: 'tp-action',
              'aria-expanded': expanded,
              'aria-label': expanded ? t('aria.hide', { title }) : t('aria.view', { title }),
              title: expanded ? t('action.hide') : t('action.view'),
              disabled: pendingStop || pendingSkip,
              onClick: onToggle,
            }, expanded ? t('action.hide') : t('action.view')),
            canSkip ? h('button', {
              type: 'button',
              className: 'tp-action',
              'aria-label': t('aria.skip', { title }),
              title: t('action.skipWait'),
              disabled: pendingStop || pendingSkip,
              onClick: onSkip,
            }, pendingSkip ? `${t('action.skipWait')}…` : t('action.skipWait')) : null,
            canPause ? h('button', {
              type: 'button', className: 'tp-action', disabled: pendingStop || pendingSkip,
              onClick: onPause,
            }, t(job.progress?.startsWith('Paused · ') ? 'action.resume' : 'action.pause')) : null,
            canStop ? h('button', {
              type: 'button',
              className: `tp-action${armed ? ' tp-action-danger' : ''}`,
              'aria-label': armed ? t('aria.confirmStop', { title }) : t('aria.stop', { title }),
              title: stopLabel,
              disabled: pendingStop || pendingSkip,
              onClick: onStop,
            }, pendingStop ? `${t('action.stop')}…` : stopLabel) : null,
          ),
        ),
        errorText !== undefined
          ? h('div', { className: 'tp-error', role: 'status', title: errorText }, errorText)
          : null,
      )
    }

    function OutputPanel(props) {
      const { sessionId, job, title, t, useJobs, observe } = props
      const observed = useJobs(state => state.observed[String(job.id)])
      useEffect(() => {
        try {
          return observe(sessionId, job.id)
        } catch {
          return undefined
        }
      }, [observe, sessionId, job.id])
      const text = observed !== null && observed !== undefined && typeof observed.text === 'string' ? observed.text : ''
      const scroll = useRef(null)
      const [follow, setFollow] = useState(true)
      const [copyStatus, setCopyStatus] = useState('action.copy')
      useEffect(() => {
        const node = scroll.current
        if (follow && node) node.scrollTop = node.scrollHeight
      }, [text, follow])
      useEffect(() => {
        if (copyStatus === 'action.copy') return
        const timer = setTimeout(() => setCopyStatus('action.copy'), 2000)
        return () => clearTimeout(timer)
      }, [copyStatus])
      const copy = async () => {
        try {
          await navigator.clipboard.writeText(text)
          setCopyStatus('action.copied')
        } catch {
          setCopyStatus('action.copyFailed')
        }
      }
      return h('div', {
        className: 'tp-output',
        role: 'region',
        'aria-label': t('output.aria', { title }),
      },
        h('div', { className: 'tp-output-title' },
          h('span', { title }, title),
          h('label', null, h('input', {
            type: 'checkbox', checked: follow, onChange: event => setFollow(event.target.checked),
          }), t('action.follow')),
          h('button', { type: 'button', className: 'tp-action', onClick: copy, disabled: !text }, t(copyStatus)),
        ),
        observed !== null && observed !== undefined && observed.gapBefore === true
          ? h('div', { className: 'tp-notice' }, t('output.gap'))
          : null,
        observed !== null && observed !== undefined && observed.error !== undefined
          ? h('div', { className: 'tp-notice tp-notice-error' }, t('output.error', { error: observed.error }))
          : null,
        h('div', {
          className: 'tp-scroll', ref: scroll,
          onScroll: event => {
            const el = event.currentTarget
            if (el.scrollHeight - el.clientHeight - el.scrollTop > 8) setFollow(false)
          },
        }, text !== ''
          ? h('pre', null, text)
          : h('div', { className: 'tp-notice' }, t('output.empty'))),
      )
    }

    // Preserve the last rendered row while it collapses, even for the last job.
    // A key that returns mid-exit reuses its DOM and cancels its removal.
    function reconcileRows(previous, items, reduced) {
      const next = items.map(item => ({ key: item.key, item, leaving: false }))
      if (reduced) return next
      const active = new Set(next.map(row => row.key))
      previous.forEach((row, index) => {
        if (!active.has(row.key)) next.splice(index, 0, row.leaving ? row : { ...row, leaving: true })
      })
      return next
    }

    function MotionRow({ row, onExit }) {
      const ref = useRef(null)
      React.useLayoutEffect(() => {
        ref.current.inert = row.leaving
      }, [row.leaving])
      useEffect(() => {
        if (!row.leaving) return
        // A skipped transition (e.g. a hidden webview) fires no transitionend.
        const timer = setTimeout(() => onExit(row), 380)
        return () => clearTimeout(timer)
      }, [row, onExit])
      return h('div', {
        ref,
        className: row.leaving ? 'tp-motion tp-leaving' : 'tp-motion',
        'aria-hidden': row.leaving || undefined,
        onTransitionEnd: event => {
          if (row.leaving && event.target === event.currentTarget && event.propertyName === 'grid-template-rows') onExit(row)
        },
      }, h('div', { className: 'tp-motion-clip' }, row.item))
    }

    function MotionList({ items, label }) {
      const media = useMemo(() => window.matchMedia?.('(prefers-reduced-motion: reduce)'), [])
      const [reduced, setReduced] = useState(() => !!media?.matches)
      useEffect(() => {
        if (!media) return
        const change = () => setReduced(media.matches)
        media.addEventListener?.('change', change)
        return () => media.removeEventListener?.('change', change)
      }, [media])
      const [state, setState] = useState(() => ({ items, reduced, rows: reconcileRows([], items, reduced) }))
      if (items !== state.items || reduced !== state.reduced) {
        setState({ items, reduced, rows: reconcileRows(state.rows, items, reduced) })
      }
      const onExit = React.useCallback(row => {
        setState(current => current.rows.includes(row)
          ? { ...current, rows: current.rows.filter(entry => entry !== row) }
          : current)
      }, [])
      if (!state.rows.length) return null
      return h('div', { className: 'tp-root', role: 'region', 'aria-label': label },
        h('style', { key: 'tp-style' }, CSS),
        state.rows.map(row => h(MotionRow, { key: row.key, row, onExit })),
      )
    }

    function TaskProgressDock(props) {
      // Never animate the previous conversation into the next session.
      return h(SessionDock, { ...props, key: String(props.sessionId) })
    }

    function SessionDock(props) {
      const {
        sessionId, useJobs, useChat, useAppearAfterMs,
        useSessionAccess, t, watchRows, observe, kill, steer, controlDownload,
      } = props
      const appearAfterMs = useAppearAfterMs(normalizeAppear)
      const rows = useJobs(state => state.rows[String(sessionId)])
      // Treat a partially hydrated chat snapshot as empty instead of feeding
      // undefined into buildLookup (which iterates both lists).
      const chatTools = useChat(extractChatToolData, sameChatToolData)
      const runningCalls = chatTools?.runningCalls ?? EMPTY
      const nodes = chatTools?.nodes ?? EMPTY
      const canKill = useSessionAccess(sessionId, 'job/kill')
      const canPrompt = useSessionAccess(sessionId, 'session/prompt')
      const canCommand = useSessionAccess(sessionId, 'commands/execute')
      const [now, setNow] = useState(() => Date.now())
      const [expandedId, setExpandedId] = useState(null)
      const [armedId, setArmedId] = useState(null)
      const [pending, setPending] = useState(null)
      const [error, setError] = useState(null)

      useEffect(() => watchRows(sessionId), [watchRows, sessionId])

      const liveJobs = useMemo(() => (rows !== null && rows !== undefined ? rows.filter(isLive) : EMPTY), [rows])

      useEffect(() => {
        if (liveJobs.length === 0) return undefined
        setNow(Date.now())
        const timer = setInterval(() => setNow(Date.now()), 1000)
        return () => clearInterval(timer)
      }, [liveJobs.length])

      useEffect(() => {
        if (armedId === null) return undefined
        const timer = setTimeout(() => setArmedId(null), 4000)
        return () => clearTimeout(timer)
      }, [armedId])

      const visibleJobs = useMemo(() => {
        const list = liveJobs.filter(job => now - job.startedAt >= appearAfterMs)
        list.sort((left, right) => right.startedAt - left.startedAt)
        return list
      }, [liveJobs, now, appearAfterMs])

      const shownJobs = visibleJobs.slice(0, 4)
      const shownKey = JSON.stringify(shownJobs.map(job => [job.id, job.kind, job.label]))
      const lookup = useMemo(() => buildLookup(shownJobs, runningCalls, nodes), [shownKey, runningCalls, nodes])

      const views = shownJobs.map(job => buildView(job, lookup.get(String(job.id)), now, t))
      const expandedView = views.find(view => view.id === expandedId)

      const handleToggle = (job) => {
        const id = String(job.id)
        setExpandedId(current => (current === id ? null : id))
        setError(null)
      }

      const handleStop = async (job) => {
        const id = String(job.id)
        if (armedId !== id) {
          setArmedId(id)
          setError(null)
          return
        }
        setArmedId(null)
        setPending({ id, kind: 'stop' })
        setError(null)
        try {
          const result = await kill(sessionId, job.id)
          if (result === null || result === undefined || result.ok !== true) {
            const message = result !== null && result !== undefined && result.error !== undefined && result.error.message !== undefined
              ? result.error.message
              : 'failed'
            setError({ id, text: t('error.stop', { message: shorten(message) }) })
          }
        } catch (caught) {
          setError({ id, text: t('error.stop', { message: shorten(caught?.message ?? caught) }) })
        } finally {
          setPending(current => (current !== null && current.id === id && current.kind === 'stop' ? null : current))
        }
      }

      const handlePause = async (job) => {
        const id = String(job.id)
        setPending({ id, kind: 'control' })
        setError(null)
        try {
          await controlDownload(sessionId, id, job.progress.startsWith('Paused · ') ? 'resume' : 'pause')
        } catch (caught) {
          setError({ id, text: shorten(caught?.message ?? caught) })
        } finally {
          setPending(current => current?.id === id && current.kind === 'control' ? null : current)
        }
      }

      const handleSkip = async (job) => {
        const id = String(job.id)
        setPending({ id, kind: 'skip' })
        setError(null)
        try {
          await steer(sessionId, t('skip.message'))
        } catch (caught) {
          setError({ id, text: t('error.skip', { message: shorten(caught?.message ?? caught) }) })
        } finally {
          setPending(current => (current !== null && current.id === id && current.kind === 'skip' ? null : current))
        }
      }

      const items = views.map((view) => {
        const id = view.id
        const pendingHere = pending !== null && pending.id === id
        return h(TaskPill, {
          key: 'job-' + id,
          view,
          expanded: expandedId === id,
          armed: armedId === id,
          pendingStop: pendingHere && pending.kind === 'stop',
          pendingSkip: pendingHere && pending.kind !== 'stop',
          canPause: canCommand && view.job.kind === 'download' && view.job.status === 'running'
            && /^(Paused · |\d)/.test(view.job.progress),
          onPause: () => { void handlePause(view.job) },
          canStop: view.job.status === 'running' && canKill,
          canSkip: view.canSkip && canPrompt && view.job.status === 'running',
          errorText: error !== null && error.id === id ? error.text : undefined,
          onToggle: () => handleToggle(view.job),
          onStop: () => { void handleStop(view.job) },
          onSkip: () => { void handleSkip(view.job) },
          onDisarm: () => setArmedId(current => (current === id ? null : current)),
          t,
        })
      })
      if (visibleJobs.length > shownJobs.length) {
        items.push(h('div', { key: 'tp-more', className: 'tp-more' }, t('tag.more', { n: visibleJobs.length - shownJobs.length })))
      }
      if (expandedView) {
        items.push(h(OutputPanel, {
          key: 'tp-output-' + expandedView.id,
          sessionId,
          job: expandedView.job,
          title: expandedView.title,
          t,
          useJobs,
          observe,
        }))
      }
      return h(MotionList, { items, label: t('strip.aria') })
    }

    return {
      inject: ['slots', 'jobs', 'sessions', 'locale'],
      apply(ctx, config) {
        ctx.effect(() => ctx.locale.register(NS, { zh, en }), 'task-progress: dictionaries')
        const fallbackAppear = {
          get: () => 10000,
          getSnapshot: () => 10000,
          subscribe: () => () => {},
        }
        const appearSource = config !== null && config !== undefined
          && config.appearAfterMs !== null && config.appearAfterMs !== undefined
          && typeof config.appearAfterMs.getSnapshot === 'function'
          ? config.appearAfterMs
          : fallbackAppear
        const injected = {
          hooks: {
            jobs: ctx.jobs.state,
            appearAfterMs: appearSource,
          },
          watchRows: sessionId => ctx.jobs.watchRows(sessionId),
          observe: (sessionId, jobId) => ctx.jobs.observe(sessionId, jobId),
          kill: (sessionId, jobId) => ctx.jobs.kill(sessionId, jobId),
          controlDownload: async (sessionId, id, action) => {
            const result = await ctx.sessions.using(sessionId, { source: 'task-progress' }, async reference => {
              await reference.ready
              return reference.binding.session.command(`/tp-download ${action} ${id}`)
            })
            if (!result?.ok || !result.value?.matched) throw new Error(result?.error?.message ?? 'Download control unavailable')
          },
          steer: async (sessionId, text) => {
            const result = await ctx.sessions.using(
              sessionId,
              { source: 'task-progress' },
              async (reference) => {
                await reference.ready
                return reference.binding.session.prompt([{ type: 'text', text }], 'steer')
              },
            )
            if (result === null || result === undefined || result.ok !== true) {
              const message = result !== null && result !== undefined && result.error !== undefined && result.error.message !== undefined
                ? result.error.message
                : 'could not send the message'
              const failure = new Error(message)
              if (result !== null && result !== undefined && result.error !== undefined && result.error.code !== undefined) {
                failure.code = result.error.code
              }
              throw failure
            }
            return true
          },
        }
        ctx.slots.inject('conversation.input.dock', () => ctx.slots.register({
          name: 'conversation.input.dock',
          id: 'task-progress',
          order: -10,
          locale: NS,
          inject: () => injected,
        }, TaskProgressDock))
      },
      __test: {
        reconcileRows,
        extractChatToolData,
        sameChatToolData,
        parseEstimateSeconds,
        parseWaitSeconds,
        parseDownloadProgress,
        formatClock,
        formatDurationLabel,
        buildLookup,
        buildView,
        zh,
        en,
      },
    }
  },
})
