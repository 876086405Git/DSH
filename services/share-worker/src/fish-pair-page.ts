import { PAGE_HEADERS } from './download-page';

const script = `const link = document.getElementById('open');
const missing = document.getElementById('missing');
function updateInvite() {
  const valid = /^#v1\\.[a-f0-9]{20}\\.[A-Za-z0-9_-]{43}\\.[A-Za-z0-9_-]{43}\\.[A-Za-z0-9_-]{22}$/.test(location.hash);
  if (valid) link.href = 'dshgo://go.chimneys.ai/f' + location.hash;
  else link.removeAttribute('href');
  link.hidden = !valid;
  missing.hidden = valid;
}
updateInvite();
window.addEventListener('hashchange', updateInvite);`;

const html = `<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>小屋邀请 · DSH Go</title>
<style>
:root{color-scheme:light dark;--paper:#f6f5ef;--ink:#233e48;--accent:#245869;--btn:#fff;--line:#bececc}
@media(prefers-color-scheme:dark){:root{--paper:#192429;--ink:#e4ecea;--accent:#b4d8db;--btn:#192429;--line:#52676b}}
*{box-sizing:border-box}body{margin:0;min-height:100svh;display:grid;place-items:center;padding:1.5rem;background:var(--paper);color:var(--ink);font:1rem/1.6 system-ui,sans-serif}
main{width:min(100%,28rem);border-block:1px solid var(--line);padding:2.5rem 0}
h1{margin:0;font:500 clamp(1.9rem,7vw,2.65rem)/1.3 Georgia,serif}p{margin:1rem 0}small{display:block;font-size:.9rem}
a{color:var(--accent);text-underline-offset:.2em}#open{display:inline-block;margin:.5rem 0;padding:.8rem 1rem;border-radius:.65rem;color:var(--btn);background:var(--accent);text-decoration:none;font-weight:650}
#open[hidden],[hidden]{display:none}a:focus-visible{outline:3px solid var(--accent);outline-offset:3px}
</style></head><body><main>
<h1>来自邻居的小屋邀请</h1><small lang="en">A neighbor has invited you to their room.</small>
<p>在 DSH Go 中打开邀请，与对方结为邻居。<small lang="en">Open the invitation in DSH Go to become neighbors.</small></p>
<a id="open" hidden>在 DSH Go 里打开 <span lang="en">· Open in DSH Go</span></a>
<p id="missing">请从朋友分享的完整邀请链接进入。<small lang="en">Use the full invitation link your friend shared.</small></p>
<p><a href="/download">下载 DSH Go <span lang="en">· Download</span></a></p>
</main><script>${script}</script></body></html>`;

let scriptHash: Promise<string> | undefined;
export async function fishPairPage(request: Request): Promise<Response> {
  scriptHash ??= crypto.subtle.digest('SHA-256', new TextEncoder().encode(script))
    .then(hash => btoa(String.fromCharCode(...new Uint8Array(hash))));
  return new Response(request.method === 'HEAD' ? null : html, { headers: {
    ...PAGE_HEADERS,
    'Content-Security-Policy': `default-src 'none'; script-src 'sha256-${await scriptHash}'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
  } });
}
