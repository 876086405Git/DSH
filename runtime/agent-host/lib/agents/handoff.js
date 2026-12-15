// A deterministic projection of retained facts, not a generated summary.
// Only the neutral event/presentation contract gives a field its meaning;
// prose, tool names and opaque native data never decide a category here.
const sourceOf = (event, eventIndex, extra = {}) => ({ eventIndex, type: event.type,
  ...(event.seq === undefined ? {} : { seq: event.seq }), ...extra });
const toolKey = event => JSON.stringify([event.parentCallId ?? null, event.turn, event.step, event.callId]);
const optional = (object, keys) => Object.fromEntries(keys.filter(key => object[key] !== undefined).map(key => [key, object[key]]));

export function createHandoff(log, source) {
  const packet = {
    v: 1,
    scope: 'retained-session-log',
    source: { ...source, eventCount: log.length },
    goals: [], completed: [], decisions: [], constraints: [], files: [], changes: [], todo: [], verifications: [], userLimits: [], userMessages: [],
  };
  const calls = new Map();
  let goal;
  let todo;

  log.forEach((event, eventIndex) => {
    const provenance = sourceOf(event, eventIndex);
    switch (event.type) {
      case 'session.reset':
        goal = undefined;
        todo = undefined;
        calls.clear();
        break;
      case 'goal.change':
        if (event.operation === 'clear') goal = undefined;
        else if (event.operation !== 'round' && event.goal !== undefined) {
          goal = { id: event.goal.id, objective: event.goal.objective, phase: event.goal.phase,
            ...(event.goal.blockedReason === undefined ? {} : { blockedReason: {
              code: event.goal.blockedReason.code, message: event.goal.blockedReason.message,
            } }), source: provenance };
        }
        break;
      case 'todo.write':
        todo = { items: event.items, source: provenance };
        break;
      case 'user.message':
        if (event.source === 'user') packet.userMessages.push({ text: event.text, source: provenance });
        break;
      case 'tool.call':
        calls.set(toolKey(event), { event, source: provenance });
        break;
      case 'tool.result': {
        const key = toolKey(event);
        const call = calls.get(key);
        calls.delete(key);
        const presentation = event.presentation;
        if (presentation === undefined) break;
        if (presentation.card === 'terminal') {
          const callView = call?.event.presentation;
          // This records a process outcome, including failed/unknown exits.
          // Even exitCode 0 is not evidence that any test assertion passed.
          packet.verifications.push({ kind: 'terminal-result',
            title: presentation.title ?? (callView?.card === 'terminal' ? callView.title : null),
            cwd: callView?.card === 'terminal' ? callView.cwd ?? null : null,
            exitCode: presentation.exitCode ?? null, signal: presentation.signal ?? null,
            isError: event.isError, output: presentation.output ?? null,
            source: provenance, callSource: call?.source ?? null });
        }
        if (event.isError) break;
        switch (presentation.card) {
          case 'diff':
            presentation.diffs.forEach((diff, itemIndex) => {
              const source = sourceOf(event, eventIndex, { itemIndex });
              // null before-image means unknown, never an empty old file.
              const value = 'patch' in diff
                ? { path: diff.path, patch: diff.patch, ...optional(diff, ['change', 'movePath']) }
                : { path: diff.path, oldText: diff.oldText, newText: diff.newText, ...optional(diff, ['oldStart', 'newStart']) };
              packet.changes.push({ diff: value, source });
              packet.files.push({ path: diff.path, kind: 'changed', source });
              if (diff.movePath !== undefined) packet.files.push({ path: diff.movePath, kind: 'move-target', source });
            });
            break;
          case 'read':
            if (presentation.path !== undefined) packet.files.push({ path: presentation.path, kind: 'read', source: provenance });
            break;
          case 'files':
            presentation.files.forEach((file, itemIndex) => packet.files.push({ path: file.path, kind: 'deliverable',
              ...optional(file, ['target', 'description', 'size', 'mtimeMs']), source: sourceOf(event, eventIndex, { itemIndex }) }));
            break;
          case 'search': {
            const paths = presentation.shape === 'paths' ? presentation.paths : presentation.files.map(file => file.path);
            paths.forEach((path, itemIndex) => packet.files.push({ path, kind: 'search', resultTruncated: presentation.truncated,
              source: sourceOf(event, eventIndex, { itemIndex }) }));
            break;
          }
        }
        break;
      }
    }
  });
  if (goal !== undefined) packet.goals.push(goal);
  todo?.items.forEach((item, itemIndex) => {
    const row = { kind: 'todo-status', text: item.content, status: item.status, source: { ...todo.source, itemIndex } };
    (item.status === 'completed' ? packet.completed : packet.todo).push(row);
  });
  return packet;
}
