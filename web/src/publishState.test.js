// npm test (node --test). No packages needed.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { publishBanner, positionBlockReason } from './publishState.js'

const now = 1_000_000_000
const s = 1000
const train = (over = {}) => ({ unitId: 'unit-02', lat: 6.9, lon: 79.8, tsMs: now - 5 * s, fixAgeMs: 100, ...over })
const base = { publishing: true, refusal: null, signedIn: true, unitId: 'unit-02', nowMs: now }

test('the example from the brief: unknown age from unit-02', () => {
  assert.equal(
    publishBanner({ ...base, trains: [train({ fixAgeMs: null })] }),
    'NOT PUBLISHING — position age unknown from unit-02 (no fix_age_ms: the phone app needs updating)',
  )
})

test('a good, fresh position: no banner', () => {
  assert.equal(publishBanner({ ...base, trains: [train()] }), null)
})

test('the publisher\'s own refusal is shown first, word for word', () => {
  const refusal = { reason: 'position 300 s old from unit-02 (limit 120 s: phone offline?)', at: 1 }
  assert.equal(publishBanner({ ...base, refusal, trains: [train()] }),
    'NOT PUBLISHING — position 300 s old from unit-02 (limit 120 s: phone offline?)')
})

test('same limit as the publisher: 120 s including fix_age_ms', () => {
  assert.equal(positionBlockReason(train({ tsMs: now - 100 * s, fixAgeMs: 20 * s }), 'unit-02', now), null)
  assert.match(positionBlockReason(train({ tsMs: now - 100 * s, fixAgeMs: 21 * s }), 'unit-02', now),
    /^position 121 s old from unit-02/)
})

test('no position at all, or one without time or place', () => {
  assert.match(publishBanner({ ...base, trains: [] }), /no position from unit-02/)
  assert.match(publishBanner({ ...base, trains: [train({ tsMs: null })] }), /has no time or place/)
})

test('publishing off: nothing to warn about', () => {
  assert.equal(publishBanner({ ...base, publishing: false, trains: [] }), null)
})

test('not signed in: only the publisher\'s own refusal can show', () => {
  assert.equal(publishBanner({ ...base, signedIn: false, trains: [] }), null)
  assert.match(publishBanner({ ...base, signedIn: false, refusal: { reason: 'x' }, trains: [] }), /NOT PUBLISHING — x/)
})
