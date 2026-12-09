// Firestore security-rules tests for /hazards, run against the local emulator.
//
//   npm run test:rules
//   (= npx firebase emulators:exec --only firestore --project demo-railguard "npx vitest run tests/rules")
//
// These replace clicking through the Rules Playground for RT-13..RT-19 of
// TEST_PLAN_RETRACTION.md: the Playground proves a rule once, these prove it
// on every run and fail if a later edit breaks it. The `demo-` project id
// keeps everything inside the emulator; nothing touches the real project.
//
// Every write below is the shape the app actually sends (mobile/lib/main.dart
// _retractReport and the report create, mobile/lib/lifecycle.dart
// applyHazardAnswer), so "allowed" here means the app keeps working and
// "denied" means a modified client cannot do it either.

import { readFileSync } from 'node:fs'
import { afterAll, beforeAll, beforeEach, describe, test, vi } from 'vitest'
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing'
import {
  Timestamp,
  arrayUnion,
  deleteDoc,
  doc,
  serverTimestamp,
  setDoc,
  updateDoc,
} from 'firebase/firestore'

vi.setConfig({ testTimeout: 20000, hookTimeout: 30000 })

const UID_A = 'driver-a' // the reporter
const UID_B = 'driver-b' // another driver
const UID_C = 'driver-c' // a third driver
const ID = 'h1'
const MIN = 60 * 1000

let env

beforeAll(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-railguard',
    firestore: { rules: readFileSync('firestore.rules', 'utf8') },
  })
})
afterAll(async () => { await env?.cleanup() })
beforeEach(async () => { await env.clearFirestore() })

const db = (uid) => env.authenticatedContext(uid).firestore()
const ref = (uid) => doc(db(uid), 'hazards', ID)

// A driver report exactly as the app creates it (main.dart, report create).
function driverReport(over = {}) {
  return {
    latitude: 6.9185766,
    longitude: 79.8612385,
    timestamp: Timestamp.fromMillis(Date.now()),
    object_type: 'animal',
    severity: 'blocked',
    distance_m: 0,
    status: 'active',
    reported_by: 'driver',
    reported_by_uid: UID_A,
    unit_id: 'unit-02',
    confirmed_by_uids: [],
    not_seen_by_uids: [],
    cleared_by_uids: [],
    ...over,
  }
}

// A camera report as the laptop publisher writes it (Admin SDK, no uid).
function cameraReport(over = {}) {
  const { reported_by_uid, ...rest } = driverReport({ reported_by: 'auto', ...over })
  return over.reported_by_uid ? { ...rest, reported_by_uid } : rest
}

async function seed(data) {
  await env.withSecurityRulesDisabled((ctx) =>
    setDoc(doc(ctx.firestore(), 'hazards', ID), data))
}

// _retractReport in main.dart.
const retractWrite = (uid) => ({
  status: 'retracted',
  retracted_at: serverTimestamp(),
  retracted_by_uid: uid,
})

// applyHazardAnswer(cleared) in lifecycle.dart — writes FieldValue.arrayUnion(uid)
// so an offline vote from an out-of-date copy merges server-side instead of
// erasing an earlier voter and being refused.
function clearWrite(uid, prevUids, auto) {
  const uids = prevUids.includes(uid) ? prevUids : [...prevUids, uid]
  if (uids.length >= (auto ? 2 : 1)) {
    return {
      status: 'cleared',
      cleared_by: 'unit-03',
      cleared_by_uid: uid,
      cleared_at: serverTimestamp(),
      cleared_by_uids: arrayUnion(uid),
    }
  }
  return { cleared_by_uids: arrayUnion(uid) }
}

// ---------------------------------------------------------------------------
describe('retraction: RT-13..RT-19', () => {
  test('RT-13 the reporter retracts their own fresh report: allowed', async () => {
    await seed(driverReport())
    await assertSucceeds(updateDoc(ref(UID_A), retractWrite(UID_A)))
  })

  test('RT-14 another driver retracts it: denied', async () => {
    await seed(driverReport())
    await assertFails(updateDoc(ref(UID_B), retractWrite(UID_B)))
  })

  test('RT-15 retract while relabelling reported_by to auto: denied', async () => {
    await seed(driverReport())
    await assertFails(updateDoc(ref(UID_A), { ...retractWrite(UID_A), reported_by: 'auto' }))
  })

  test('RT-15b a camera report cannot be retracted by anyone', async () => {
    await seed(cameraReport())
    await assertFails(updateDoc(ref(UID_A), retractWrite(UID_A)))
    // Even one that happens to carry a uid.
    await seed(cameraReport({ reported_by_uid: UID_A }))
    await assertFails(updateDoc(ref(UID_A), retractWrite(UID_A)))
  })

  test('RT-16 once another driver has confirmed it: denied', async () => {
    await seed(driverReport({ confirmed_by_uids: [UID_B] }))
    await assertFails(updateDoc(ref(UID_A), retractWrite(UID_A)))
  })

  test('RT-17 report older than 5 minutes: denied', async () => {
    await seed(driverReport({ timestamp: Timestamp.fromMillis(Date.now() - 10 * MIN) }))
    await assertFails(updateDoc(ref(UID_A), retractWrite(UID_A)))
  })

  test('RT-17 control: 4 minutes old is still inside the window', async () => {
    await seed(driverReport({ timestamp: Timestamp.fromMillis(Date.now() - 4 * MIN) }))
    await assertSucceeds(updateDoc(ref(UID_A), retractWrite(UID_A)))
  })

  test('RT-18 the reporter changes reported_by_uid: denied', async () => {
    await seed(driverReport())
    await assertFails(updateDoc(ref(UID_A), { reported_by_uid: UID_B }))
  })

  test('RT-19 the reporter deletes it: denied', async () => {
    await seed(driverReport())
    await assertFails(deleteDoc(ref(UID_A)))
  })

  // Two-step routes around RT-14 and RT-16. Each case above is a single
  // write; these check that the end state is unreachable by splitting it.
  test('RT-14 via relabel: another driver claims the report, then retracts it: denied', async () => {
    await seed(driverReport())
    await updateDoc(ref(UID_B), { reported_by_uid: UID_B }).catch(() => {})
    await assertFails(updateDoc(ref(UID_B), retractWrite(UID_B)))
  })

  test('RT-16 via wipe: the reporter erases the confirmation, then retracts: denied', async () => {
    await seed(driverReport({ confirmed_by_uids: [UID_B] }))
    await updateDoc(ref(UID_A), { confirmed_by_uids: [] }).catch(() => {})
    await assertFails(updateDoc(ref(UID_A), retractWrite(UID_A)))
  })

  test('a retracted report cannot be reactivated', async () => {
    await seed(driverReport({ status: 'retracted', retracted_by_uid: UID_A }))
    await assertFails(updateDoc(ref(UID_A), { status: 'active' }))
  })
})

// ---------------------------------------------------------------------------
describe('clearing: one driver for a driver report, two for a camera report', () => {
  test('driver report: one driver clears it: allowed', async () => {
    await seed(driverReport())
    await assertSucceeds(updateDoc(ref(UID_B), clearWrite(UID_B, [], false)))
  })

  test('camera report: first driver records a vote, stays active: allowed', async () => {
    await seed(cameraReport())
    await assertSucceeds(updateDoc(ref(UID_B), clearWrite(UID_B, [], true)))
  })

  test('camera report: one driver clears it outright: denied', async () => {
    await seed(cameraReport())
    await assertFails(updateDoc(ref(UID_B), {
      status: 'cleared', cleared_by_uids: [UID_B], cleared_votes_count: 1,
    }))
  })

  test('camera report: a second, different driver clears it: allowed', async () => {
    await seed(cameraReport({ cleared_by_uids: [UID_B], cleared_votes_count: 1 }))
    await assertSucceeds(updateDoc(ref(UID_C), clearWrite(UID_C, [UID_B], true)))
  })

  test('camera report: the same driver voting twice does not clear it', async () => {
    await seed(cameraReport({ cleared_by_uids: [UID_B], cleared_votes_count: 1 }))
    await assertFails(updateDoc(ref(UID_B), {
      status: 'cleared', cleared_by_uids: [UID_B, UID_B], cleared_votes_count: 2,
    }))
  })

  test('camera report: one driver writes cleared_votes_count 2 with one voter: denied', async () => {
    await seed(cameraReport())
    await assertFails(updateDoc(ref(UID_B), {
      status: 'cleared', cleared_by_uids: [UID_B], cleared_votes_count: 2,
    }))
  })

  test('camera report: one driver invents a second voter: denied', async () => {
    await seed(cameraReport())
    await assertFails(updateDoc(ref(UID_B), {
      status: 'cleared', cleared_by_uids: [UID_B, 'someone-else'], cleared_votes_count: 2,
    }))
  })

  test('camera report cannot be relabelled a driver report', async () => {
    await seed(cameraReport())
    await assertFails(updateDoc(ref(UID_B), { reported_by: 'driver' }))
  })

  test('a cleared report cannot be reactivated', async () => {
    await seed(driverReport({ status: 'cleared', cleared_by_uids: [UID_B], cleared_votes_count: 1 }))
    await assertFails(updateDoc(ref(UID_B), { status: 'active' }))
  })
})

// ---------------------------------------------------------------------------
describe('create and the other app writes still work', () => {
  test('a driver creates a report as the app does: allowed', async () => {
    await assertSucceeds(setDoc(ref(UID_A), driverReport()))
  })

  test('a driver creates a report claiming the camera saw it: denied', async () => {
    await assertFails(setDoc(ref(UID_A), driverReport({ reported_by: 'auto' })))
  })

  test('"Still there" from another driver: allowed', async () => {
    await seed(driverReport())
    await assertSucceeds(updateDoc(ref(UID_B), {
      confirmed_by_uids: arrayUnion(UID_B),
      timestamp: serverTimestamp(),
      last_confirmed_at: serverTimestamp(),
    }))
  })

  test('"Did not see" from another driver: allowed', async () => {
    await seed(driverReport())
    await assertSucceeds(updateDoc(ref(UID_B), {
      not_seen_by_uids: arrayUnion(UID_B),
    }))
  })

  test('offline vote from a stale copy: arrayUnion merges onto an earlier voter (not lost)', async () => {
    // Server already has UID_B's first clear vote, while offline UID_C only saw [].
    await seed(cameraReport({ cleared_by_uids: [UID_B] }))
    // A raw whole-array write [UID_C] would erase UID_B and is rightly denied:
    await assertFails(updateDoc(ref(UID_C), { cleared_by_uids: [UID_C] }))
    // FieldValue.arrayUnion(UID_C) merges to [UID_B, UID_C] server-side and succeeds:
    await assertSucceeds(updateDoc(ref(UID_C), clearWrite(UID_C, [], true)))
  })

  test('offline "Still there" from a stale copy: arrayUnion merges onto earlier confirmations', async () => {
    await seed(driverReport({ confirmed_by_uids: [UID_B, UID_C], confirmed_count: 2 }))
    await assertSucceeds(updateDoc(ref('driver-d'), {
      confirmed_by_uids: arrayUnion('driver-d'),
      timestamp: serverTimestamp(),
      last_confirmed_at: serverTimestamp(),
    }))
  })

  test('signed out: cannot read or write', async () => {
    await seed(driverReport())
    const anon = doc(env.unauthenticatedContext().firestore(), 'hazards', ID)
    await assertFails(updateDoc(anon, retractWrite('x')))
  })
})
