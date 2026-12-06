import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const api = {};
vm.runInNewContext(readFileSync(process.env.DSH_FONT_STYLES, 'utf8'), api);

function card() {
  let links;
  function element(tag, attrs = {}) {
    return {
      localName: tag, namespaceURI: 'http://www.w3.org/1999/xhtml', attrs,
      getAttribute: (k) => attrs[k], hasAttribute: (k) => Object.hasOwn(attrs, k),
      setAttribute: (k, v) => { attrs[k] = v; }, removeAttribute: (k) => { delete attrs[k]; }, closest: () => null,
      remove() { links.splice(links.indexOf(this), 1); },
    };
  }
  const regular = element('link', { rel: 'stylesheet', href: 'https://cards.example/layout.css' });
  const attrs = { rel: 'stylesheet', href: '//fonts.googleapis.com/css2?family=Inter', integrity: 'sha384-example', crossorigin: 'anonymous' };
  const originals = [
    element('link', { ...attrs, blocking: 'render' }), regular, element('link', { ...attrs, href: 'https://fonts.bunny.net/css?family=Inter' }),
    element('link', { ...attrs, media: 'print' }), element('link', { ...attrs, disabled: '' }),
    element('link', { ...attrs, rel: 'alternate stylesheet', title: 'Alternative' }),
  ];
  links = originals.slice();
  const win = new EventTarget();
  const doc = {
    defaultView: win, readyState: 'interactive',
    querySelectorAll: (selector) => links.filter((el) => selector === 'link[href]' || el.hasAttribute('data-dsh-font')),
  };
  return { doc, links, originals };
}

test('card scripts can attach listeners to the original links before fonts activate', () => {
  const { doc, links, originals } = card();
  api.dshPrepareFontStyles(doc, false);
  const cardLink = doc.querySelectorAll('link[href]').find(el => el.attrs.href.includes('googleapis'));
  assert.equal(cardLink, originals[0]);
  assert.equal(cardLink.attrs.rel, 'stylesheet');
  let calls = 0;
  cardLink.onload = () => calls++;
  links[2].setAttribute('href', '/assets/card-font.css');
  for (const i of [0, 2]) assert.ok(links[i].hasAttribute('disabled'));
  api.dshLoadFontStyles(doc, false);
  assert.ok(cardLink.hasAttribute('disabled'));
  doc.readyState = 'complete';
  doc.defaultView.dispatchEvent(new Event('load'));
  for (const i of [0, 2]) {
    assert.equal(links[i], originals[i]);
    assert.equal(links[i].hasAttribute('disabled'), false);
    assert.equal(links[i].hasAttribute('data-dsh-font'), false);
  }
  links[0].onload();
  assert.equal(calls, 1);
  assert.equal(links[0].attrs.integrity, 'sha384-example');
  assert.equal(links[0].attrs.crossorigin, 'anonymous');
  assert.ok(links[4].hasAttribute('disabled')); // Originally disabled by the card.
  api.dshLoadFontStyles(doc, false);
  assert.deepEqual(links, originals);
});

test('a sandboxed frame can activate its original font link from the parent load callback', () => {
  const { doc, links, originals } = card();
  api.dshPrepareFontStyles(doc, false);
  assert.equal(links[0], originals[0]);
  assert.ok(originals[0].hasAttribute('disabled'));
  doc.readyState = 'complete';
  api.dshLoadFontStyles(doc, false);
  assert.equal(originals[0].hasAttribute('disabled'), false);
});

test('offline preparation and activation leave zero external font links', () => {
  for (const initiallyOffline of [true, false]) {
    const { doc, links, originals } = card();
    api.dshPrepareFontStyles(doc, initiallyOffline);
    if (!initiallyOffline) api.dshPrepareFontStyles(doc, true);
    api.dshLoadFontStyles(doc, true);
    assert.deepEqual(links, [originals[1]]);
  }
});
