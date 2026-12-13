// Exercise real recurrence APIs with fixed UTC windows, without a Host or timers.
// DSH_PREFIX=<isolated patched prefix> node --test runtime/tests/rrule-year-boundary.test.mjs
import assert from 'node:assert/strict';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

const prefix = process.env.DSH_PREFIX;
if (!prefix) throw Error('Set DSH_PREFIX to an isolated patched candidate, not a live Host');
const root = resolve(prefix);
const { default: rrule } = await import(pathToFileURL(join(
  root, 'node_modules/rrule/dist/es5/rrule.js',
)));
const { RRule } = await import(pathToFileURL(join(
  root, 'node_modules/@deepseek-ai/dsh-util-time/lib/index.js',
)));

// RFC 5545 sections 3.3.10 and 3.8.5.3: week 1 contains at least four
// days of its year, and DTSTART must match its rule. Each start below is an
// earlier matching occurrence; explicit BYDAY avoids a default from DTSTART.
const cases = [
  {
    name: 'week 52 includes the Saturday that spills into the next year',
    // 2037-12-26 is in week 52. The non-leap year 2038 starts on Friday,
    // so its final week is 52, from December 27 through January 2.
    expression: 'DTSTART:20371226T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=52;BYDAY=SA;UNTIL=20390101T090000Z',
    from: '2038-12-31T00:00:00.000Z',
    to: '2039-01-02T23:59:59.999Z',
    expected: ['2039-01-01T09:00:00.000Z'],
  },
  {
    name: 'week 53 does not invent an occurrence after a 52-week year',
    // 2033-01-01 is in the genuine week 53 of 2032; 2039-01-01 is in
    // week 52 of 2038 and must not match this otherwise valid rule.
    expression: 'DTSTART:20330101T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=SA;UNTIL=20390101T090000Z',
    from: '2038-12-31T00:00:00.000Z',
    to: '2039-01-02T23:59:59.999Z',
    expected: [],
  },
  {
    name: 'a genuine week 53 still reaches the following January',
    // 2037 starts on Thursday, so its week 53 includes 2038-01-02.
    expression: 'DTSTART:20330101T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=SA;UNTIL=20380102T090000Z',
    from: '2038-01-01T00:00:00.000Z',
    to: '2038-01-03T23:59:59.999Z',
    expected: ['2038-01-02T09:00:00.000Z'],
  },
  {
    name: 'the previous year week count follows a Sunday week start',
    // For WKST=SU, 2025-12-26 is in week 52 and the last week of 2026
    // is 52, from December 27 through January 2.
    expression: 'DTSTART:20251226T090000Z\n' +
      'RRULE:FREQ=YEARLY;WKST=SU;BYWEEKNO=52;BYDAY=FR;UNTIL=20270101T090000Z',
    from: '2026-12-31T00:00:00.000Z',
    to: '2027-01-02T23:59:59.999Z',
    expected: ['2027-01-01T09:00:00.000Z'],
  },
  {
    name: 'a leap destination year retains the preceding year week 52',
    // 2026-12-26 is in week 52. The destination 2028 is leap, but the
    // January 1 occurrence belongs to the last week of non-leap 2027.
    expression: 'DTSTART:20261226T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=52;BYDAY=SA;UNTIL=20280101T090000Z',
    from: '2027-12-31T00:00:00.000Z',
    to: '2028-01-02T23:59:59.999Z',
    expected: ['2028-01-01T09:00:00.000Z'],
  },
];

for (const { name, expression, from, to, expected } of cases) {
  test(name, () => {
    const parsed = RRule.parse(expression, { rejectIneffectiveSetPositions: true });
    assert.equal(parsed.kind, 'accepted', parsed.detail);
    assert.equal(parsed.rule.expression, expression);
    const between = rrule.rrulestr(expression)
      .between(new Date(from), new Date(to), true)
      .map((date) => date.toISOString());
    const next = parsed.rule.next(Date.parse(from));
    assert.deepEqual({ between, next }, { between: expected, next: expected[0] });
  });
}
