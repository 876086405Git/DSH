export { load, fixture, preparedData } from './session-reference-fixture.mjs';

export async function serializedDuring(action) {
  const original = JSON.stringify;
  const splice = Array.prototype.splice;
  const filter = Array.prototype.filter;
  const counts = { fullCalls: 0, fullBytes: 0, itemCalls: 0, itemBytes: 0, tailReferenceMoves: 0, retainedFilterCopies: 0 };
  JSON.stringify = function (value, ...args) {
    const result = Reflect.apply(original, this, [value, ...args]);
    if (value?.sessionId === 'reference-source' && Array.isArray(value.conversation)) {
      counts.fullCalls++;
      counts.fullBytes += Buffer.byteLength(result, 'utf8');
    } else if (value?.role === 'user' && typeof value.text === 'string' && Object.keys(value).length === 2) {
      counts.itemCalls++;
      counts.itemBytes += Buffer.byteLength(result, 'utf8');
    }
    return result;
  };
  const projected = items => typeof items[0]?.originalText === 'string' && typeof items[0]?.checkpoint === 'boolean';
  Array.prototype.splice = function (...args) {
    if (projected(this) && args.length === 2 && args[0] >= 0 && args[1] === 1) {
      counts.tailReferenceMoves += this.length - args[0] - 1;
    }
    return Reflect.apply(splice, this, args);
  };
  Array.prototype.filter = function (...args) {
    const result = Reflect.apply(filter, this, args);
    if (projected(this)) counts.retainedFilterCopies += result.length;
    return result;
  };
  try { return { result: await action(), counts }; }
  finally {
    JSON.stringify = original;
    Array.prototype.splice = splice;
    Array.prototype.filter = filter;
  }
}
