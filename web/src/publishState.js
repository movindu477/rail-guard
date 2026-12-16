// Whether this laptop's camera hazards can reach other trains, and if not, why.
// The publisher (railguard/alerts/publisher.py) refuses rather than place a
// hazard from a position it cannot trust; this says so on the dashboard, loudly,
// so a refusal never looks like normal operation.
//
// Two sources, the first wins:
//  1. The publisher's own last refusal (status.publisher_refusal), after a
//     BRAKE NOW it did not send.
//  2. Ahead of any BRAKE NOW: the same checks on this unit's train_position,
//     so the operator knows before a hazard is lost. Only when signed in;
//     without Firestore the dashboard cannot see the position.

import { positionAgeMs } from './trainAge.js'

/** The publisher's limit, max_position_age_s. */
export const MAX_POSITION_AGE_MS = 120_000

/** Why a hazard published now would be refused, from this unit's train, or null. */
export function positionBlockReason(train, unitId, nowMs) {
  if (!train) return `no position from ${unitId}: is the phone app running?`
  if (train.tsMs == null || train.lat == null || train.lon == null) {
    return `position from ${unitId} has no time or place yet`
  }
  const age = positionAgeMs(train.tsMs, train.fixAgeMs, nowMs)
  if (age == null) return `position age unknown from ${unitId} (no fix_age_ms: the phone app needs updating)`
  if (age > MAX_POSITION_AGE_MS) {
    return `position ${Math.round(age / 1000)} s old from ${unitId} (limit 120 s: phone offline?)`
  }
  return null
}

/** The banner text, or null when publishing is off or nothing blocks it. */
export function publishBanner({ publishing, refusal, signedIn, trains, unitId, nowMs }) {
  if (!publishing) return null
  if (refusal && refusal.reason) return `NOT PUBLISHING — ${refusal.reason}`
  if (!signedIn) return null
  const own = (trains || []).find((t) => t.unitId === unitId) || null
  const why = positionBlockReason(own, unitId, nowMs)
  return why ? `NOT PUBLISHING — ${why}` : null
}
