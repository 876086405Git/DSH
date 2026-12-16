// Backend diagnostics and package-manager output meet the same log boundary.
// Keep useful failures without credentials, URL paths/query or terminal color.
export function cleanAgentDiagnostic(line) {
  return line.replace(/\x1b\[[0-9;]*m/g, '')
    .replace(/https?:\/\/\S+/gi, value => { try { return new URL(value).origin; } catch { return '[url]'; } })
    .replace(/\b(Bearer|Basic)\s+[^\s,;"'<>]+/gi, '$1 [redacted]')
    .replace(/((?:_auth(?:Token)?|authorization|api[_-]?key|access[_-]?token)["']?\s*[=:]\s*["']?)[^\s,;"'<>]+/gi, '$1[redacted]')
    .replace(/\b(?:sk-|npm_)[A-Za-z0-9_-]+/g, '[redacted]');
}
