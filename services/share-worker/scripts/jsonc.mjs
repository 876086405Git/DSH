// Keep strings intact in both passes, including URLs, escaped paths and ",}".
export function parseJsonc(source) {
  const text = source.replace(/"(?:\\.|[^"\\])*"|\/\/[^\r\n]*|\/\*[\s\S]*?\*\//g,
    token => token.startsWith('"') ? token : ' ');
  return JSON.parse(text.replace(/"(?:\\.|[^"\\])*"|,([\t\r\n ]*[}\]])/g,
    (token, closing) => closing ?? token));
}
