import assert from 'node:assert/strict'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { Ledger } from '../lib/ledger.js'
import { dayKey, emptyTotals, usageOf } from '../lib/tally.js'

const call = (input, time, seq) => ({
  type: 'assistant/message', time, seq,
  data: { usage: { inputTokens: input }, message: { source: { model: 'example-model' } } },
})

test('a v1 migration keeps its historical cutoff after saving and restarting', () => {
  const home = mkdtempSync(join(tmpdir(), 'usage-migration-'))
  const path = join(home, 'days.json')
  const now = new Date(2026, 11, 12, 12).getTime()
  const day = dayKey(now)
  const ledgers = []
  const open = time => {
    const ledger = new Ledger({ path, now: () => time })
    ledgers.push(ledger)
    return ledger
  }
  try {
    writeFileSync(path, JSON.stringify({ v: 1, days: {
      [day]: { totals: { ...emptyTotals(), input: 100, calls: 1 }, models: { 'example-model': 100 } },
    } }))
    const historical = call(100, now - 1_000, 0)
    const migrated = open(now)
    migrated.backfill('old-chat', [historical])
    assert.equal(migrated.day(day).totals.input, 100)

    const live = call(7, now + 1_000, 0)
    migrated.add(live.time, usageOf(live).totals, 'example-model', 'new-chat', live.seq)
    migrated.dispose()

    const restarted = open(now + 2_000)
    restarted.backfill('old-chat', [historical])
    assert.equal(restarted.day(day).totals.input, 107, 'the unmarked old chat was already included in v1')

    const later = call(11, now + 1_500, 1)
    restarted.backfill('old-chat', [historical, later])
    assert.equal(restarted.day(day).totals.input, 118, 'calls after the original cutoff still backfill')
    assert.equal(restarted.day(day).totals.calls, 3)
    restarted.dispose()

    const again = open(now + 3_000)
    again.backfill('old-chat', [historical, later])
    again.backfill('new-chat', [live])
    assert.equal(again.day(day).totals.input, 118)
    assert.equal(again.day(day).totals.calls, 3)
  } finally {
    for (const ledger of ledgers) ledger.dispose()
    rmSync(home, { recursive: true, force: true })
  }
})

test('an existing v2 ledger without a migration cutoff still backfills unseen history', () => {
  const home = mkdtempSync(join(tmpdir(), 'usage-v2-'))
  const path = join(home, 'days.json')
  const now = new Date(2026, 11, 12, 12).getTime()
  const day = dayKey(now)
  let ledger, restarted
  try {
    writeFileSync(path, JSON.stringify({ v: 2, days: {
      [day]: { totals: { ...emptyTotals(), input: 10, calls: 1 }, models: { 'example-model': 10 } },
    }, marks: { counted: { seq: 0, day } } }))
    const unseen = call(5, now - 1_000, 0)
    ledger = new Ledger({ path, now: () => now })
    ledger.backfill('unseen', [unseen])
    assert.equal(ledger.day(day).totals.input, 15)
    ledger.dispose()
    restarted = new Ledger({ path, now: () => now + 1_000 })
    restarted.backfill('unseen', [unseen])
    assert.equal(restarted.day(day).totals.input, 15)
    assert.equal(restarted.day(day).totals.calls, 2)
  } finally {
    ledger?.dispose()
    restarted?.dispose()
    rmSync(home, { recursive: true, force: true })
  }
})
