// How old a train's position is, for the LIVE TRAINS list. The same rule as
// the app (mobile/lib/trains.dart), so the two cannot disagree:
//
//   age = (now - timestamp) + fix_age_ms
//
// timestamp is server time of the upload; fix_age_ms is how old the fix
// already was when the phone sent it (a duration, so no clock is trusted).
// A phone on an older build sends no fix_age_ms: its age is unknown, shown
// STALE and never LIVE, and dropped once the upload alone is over 5 minutes.

export const LIVE_MS = 60_000
export const DROP_MS = 300_000

/** Position age in ms, or null when unknown. */
export function positionAgeMs(tsMs, fixAgeMs, nowMs) {
  if (tsMs == null || fixAgeMs == null) return null
  return nowMs - tsMs + fixAgeMs
}

/** 'LIVE', 'STALE' or 'DROPPED'. */
export function freshness(tsMs, fixAgeMs, nowMs) {
  if (tsMs == null) return 'STALE'
  const age = positionAgeMs(tsMs, fixAgeMs, nowMs)
  if (age == null) return nowMs - tsMs > DROP_MS ? 'DROPPED' : 'STALE'
  if (age < LIVE_MS) return 'LIVE'
  if (age <= DROP_MS) return 'STALE'
  return 'DROPPED'
}

/** fix_age_ms from a train_position document: a non-negative number, else null. */
export function readFixAgeMs(d) {
  const v = d && d.fix_age_ms
  return typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null
}

function fmtMs(ms) {
  const s = Math.max(0, Math.floor(ms / 1000))
  if (s < 60) return `${s}s`
  const m = Math.floor(s / 60)
  if (m < 60) return `${m}m`
  return `${Math.floor(m / 60)}h ${m % 60}m`
}

/** e.g. "pos 12s old", or "upd 5s ago, age ?" when fix_age_ms was not sent. */
export function ageLabel(tsMs, fixAgeMs, nowMs) {
  if (tsMs == null) return 'time ?'
  const age = positionAgeMs(tsMs, fixAgeMs, nowMs)
  if (age == null) return `upd ${fmtMs(nowMs - tsMs)} ago, age ?`
  return `pos ${fmtMs(age)} old`
}
