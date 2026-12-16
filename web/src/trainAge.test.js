// npm test (node --test). No packages needed.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { ageLabel, freshness, positionAgeMs, readFixAgeMs } from './trainAge.js'

const now = 1_000_000_000
const s = 1000

test('age is server age plus fix_age_ms', () => {
  assert.equal(positionAgeMs(now - 30 * s, 40 * s, now), 70 * s)
  assert.equal(freshness(now - 30 * s, 40 * s, now), 'STALE')
  assert.equal(ageLabel(now - 30 * s, 40 * s, now), 'pos 1m old')
})

test('a fresh fix sent 10 s ago is LIVE', () => {
  assert.equal(freshness(now - 10 * s, 2 * s, now), 'LIVE')
  assert.equal(ageLabel(now - 10 * s, 2 * s, now), 'pos 12s old')
})

test('the fix age alone can make a just-uploaded train stale, then dropped', () => {
  assert.equal(freshness(now, 61 * s, now), 'STALE')
  assert.equal(freshness(now - 240 * s, 120 * s, now), 'DROPPED')
})

test('no fix_age_ms (older build): unknown, STALE, never LIVE', () => {
  assert.equal(positionAgeMs(now - 5 * s, null, now), null)
  assert.equal(freshness(now - 5 * s, null, now), 'STALE')
  assert.equal(ageLabel(now - 5 * s, null, now), 'upd 5s ago, age ?')
  assert.equal(freshness(now - 301 * s, null, now), 'DROPPED')
})

test('no timestamp is STALE', () => {
  assert.equal(freshness(null, 0, now), 'STALE')
})

test('fix_age_ms is read only when it is a non-negative number', () => {
  assert.equal(readFixAgeMs({ fix_age_ms: 2500 }), 2500)
  for (const bad of [undefined, null, -1, 'x', NaN]) assert.equal(readFixAgeMs({ fix_age_ms: bad }), null)
  assert.equal(readFixAgeMs({}), null)
})
