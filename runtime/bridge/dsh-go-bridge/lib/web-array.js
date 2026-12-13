// Model selection and session-panel animation use these before any user action.
// Keep copies dense without invoking an input array's iterator or species.
function installArrayCopies() {
  const methods = {
    toSorted(compareFn) {
      "use strict";
      if (compareFn !== undefined && typeof compareFn !== "function") {
        throw new TypeError("Array comparator must be callable");
      }
      if (this === null || this === undefined) throw new TypeError("Array receiver is required");
      const receiver = Object(this);
      return Array.from({ length: receiver.length }, (_, index) => receiver[index]).sort(compareFn);
    },
    toReversed() {
      "use strict";
      if (this === null || this === undefined) throw new TypeError("Array receiver is required");
      const receiver = Object(this);
      const result = Array.from({ length: receiver.length });
      for (let index = 0; index < result.length; index++) {
        result[index] = receiver[result.length - index - 1];
      }
      return result;
    },
  };
  for (const [name, value] of Object.entries(methods)) {
    if (typeof Array.prototype[name] === "function") continue;
    Object.defineProperty(Array.prototype, name, {
      configurable: true, enumerable: false, writable: true, value,
    });
    Array.prototype[Symbol.unscopables][name] = true;
  }
}

const bootstrap = `<script>(${installArrayCopies.toString()})();</script>`;

export function injectArrayCopies(html) {
  return html.replace(/<head(?:\s[^>]*)?>/i, open => `${open}${bootstrap}`);
}
