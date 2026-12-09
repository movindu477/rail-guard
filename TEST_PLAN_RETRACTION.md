# Test plan — "Remove my report" (hazard retraction)

Covers the retraction feature end to end, plus a regression pass over the
floating bubble, which shares the duty and hazard paths.

**Who does what.** Claude Code drives everything that can be automated:
`flutter`, `adb`, logcat capture, and Firestore assertions through the Admin
SDK. A human drives the screen taps and the Firebase Rules Playground. Each
case below says which.

**Record a result for every case.** PASS, FAIL, or BLOCKED with the reason.
A case that was not run is not a pass.

---

## 0. Why retraction and clearing are separate

Read this before judging any result, because several cases look wrong
otherwise.

- **Clear** asserts *the line is clear*. That is a claim about the world, so
  it keeps its vote requirement: one other driver for a driver report, two
  for a camera report.
- **Retract** withdraws *a claim its author made*. It needs nobody else — but
  only while the claim is still theirs alone. Once another driver has
  confirmed it, it is corroborated and no longer one person's to undo.
- A camera (`auto`) report can never be retracted. Nobody made it, so there
  is nobody to withdraw it.
- Nothing is ever deleted. A retracted report is evidence about the reporting
  interface, and keeping it out of `cleared` is what stops a report that was
  never a hazard from distorting the false-alarm figures.

---

## 1. Environment

### S-01 Devices (human + Claude Code)
Two devices, signed in as **two different drivers** with different Firebase
uids. Different unit ids are not enough — the rule checks the uid.

- Device A: Samsung SM-G965F, serial `225333cf38027ece`
- Device B: Android emulator

```
adb devices
```

Both must be listed. Record each device's uid from the app (or from a
report it writes) as `UID_A` and `UID_B`.

### S-02 Rules are deployed (human)
Firebase Console → Firestore → Rules. Confirm the **published** text
contains `'retracted'` in the `allow update` block.

Until this is true every retract returns `permission-denied` and every case
below fails for the wrong reason. **Do not start without it.**

### S-03 Verification helper (Claude Code)
Write `tools/check_hazard.py` using the Admin SDK key at
`C:\Users\USER\.railguard\firebase-key.json`.

It takes a document id and prints every field, or takes `--status retracted`
and lists matching documents with their ids and times.

**Read only.** It must contain no delete or write path. The point of this
feature is that the record survives; a test helper that can erase records
is the wrong tool in the wrong place.

---

## 2. Retraction — happy path

### RT-01 The report reaches both devices (human)
Report an `animal` hazard from A.
**Expect:** marker on A, and on B within a few seconds.

### RT-02 Both actions are offered and look different (human)
Open the report on A.
**Expect:** `Mark as cleared` as a dark filled button; `Remove my report —
Reported by mistake` as quieter grey text below a divider.
**FAIL if they read as equivalent.** One asserts the line is safe and the
other admits an error; a driver in a hurry must not be able to confuse them.

### RT-03 The dialog says what it does not mean (human)
Tap `Remove my report`.
**Expect:** a confirm dialog stating this does **not** mean the line is
clear, with `Keep report` as the safe option.

### RT-04 Cancel keeps the report (human)
Choose `Keep report`, then dismiss the dialog by tapping outside.
**Expect:** the report is still active both times.

### RT-05 Confirm removes it locally (human)
Remove it.
**Expect:** marker gone from A's map; status card returns to no active report.

### RT-06 It leaves the other device (human)
**Expect:** marker gone from B within a few seconds, with no action on B.

### RT-07 The record survives (Claude Code)
Run the helper on that document id.
**Expect:**
- document exists
- `status == "retracted"`
- `retracted_at` set, within a minute of the tap
- `retracted_by_uid == reported_by_uid == UID_A`
- `confirmed_by_uids` empty
- `latitude`, `longitude`, `object_type`, `severity` unchanged

### RT-08 The dashboard drops it (human)
Open the web dashboard.
**Expect:** the report is gone. It filters on `status === "active"`.

---

## 3. Eligibility — the button must disappear

### RT-09 After five minutes (human)
Report from A, wait **six minutes**, open it.
**Expect:** no remove option. `Mark as cleared` still present.

### RT-10 After another driver confirms (human)
Report from A. On B, answer the pass prompt with `Still there`. Open it on A.
**Expect:** no remove option.

### RT-11 A camera report (human)
Open any hazard with `reported_by: "auto"`.
**Expect:** no remove option.

### RT-12 Another driver's report (human)
Report from B, open it on A.
**Expect:** no remove option on A.

---

## 4. The rules themselves — Rules Playground (human)

**Do not test this in the Data tab.** The console writes as project owner and
bypasses rules entirely, so an edit there succeeds whatever the rules say and
proves nothing.

Firebase Console → Firestore → **Rules → Rules Playground**.
Report a fresh hazard from A first and use its id. Simulation type `update`,
location `/hazards/<id>`, Authenticated **on**.

| Case | UID | Document change | Expect |
|---|---|---|---|
| RT-13 | `UID_A` | `status: retracted` | **Allowed** |
| RT-14 | `other-driver` | `status: retracted` | **Denied** |
| RT-15 | `UID_A` | `status: retracted`, `reported_by: auto` | **Denied** |
| RT-16 | `UID_A` | `status: retracted`, `confirmed_by_uids: ["x"]` | **Denied** |
| RT-17 | `UID_A` | `status: retracted`, `timestamp` 10 min ago | **Denied** |
| RT-18 | `UID_A` | `reported_by_uid` changed | **Denied** |
| RT-19 | `UID_A` | simulation type `delete` | **Denied** |

RT-13 and RT-14 are the pair that matters: one variable, opposite results. If
both are allowed, the rule is not checking ownership. If both are denied, it
is broken. The app hiding a button is not a rule.

---

## 5. Offline and the refusal banner

### RT-20 Offline round trip within the window (human)
Aeroplane mode on A → report → remove → restore signal **within 5 minutes**.
**Expect:** both writes land; final state `retracted`; no banner.
Claude Code confirms with the helper.

### RT-21 Refused after the window, app open (human)
Aeroplane mode → report → remove → wait **over 6 minutes** → restore signal,
app in the foreground throughout.
**Expect:** the report returns to the map **and** a red banner appears:
*"Your report could not be removed. It is still showing to other drivers."*

The report returning is correct — a hazard staying up is the fail-safe
direction. The banner is the point: without it the driver believes they
withdrew a warning that every other phone is still showing.

### RT-22 Refused after the window, app restarted (human + Claude Code)
As RT-21, but force-stop the app before restoring signal:

```
adb -s 225333cf38027ece shell am force-stop com.example.railguard_app
```

Reopen the app after reconnecting.
**Expect:** the banner appears after the app reopens.

This case carries an untested assumption — that Firestore keeps its write
queue across a process restart. It does by default on Android, but it has
not been observed here.

### RT-23 The banner dismisses only by tap (human)
**Expect:** it survives scrolling and map interaction; tapping it dismisses
it.

### RT-24 The banner withdraws itself (human)
With the banner showing, have B clear that hazard, or let it expire.
**Expect:** the banner disappears on its own.
**BLOCKED if not yet implemented** — it is the open item from Step 6 and it
is the same fault pattern as everything else here: a message asserting
something that is no longer true.

---

## 6. Regression — the bubble shares these paths

### BUB-01 (human) On duty → Home → bubble appears, top-right.
### BUB-02 (human) Drag it, then tap it. Both work.
### BUB-03 (human) From Chrome → Home → tap. App comes forward.
### BUB-04 (human) Off duty → Home. No bubble.
### BUB-05 (human) Force-stop. **Bubble disappears** — this is expected, not a
failure. The overlay lives in the app's process and dies with it.
### BUB-06 (Claude Code + human) Run
`flutter run --dart-define=RG_PAUSE_PUSHES=true`, go on duty, Home, wait ~50 s.
**Expect:** grey `NO DATA — app not responding`.
This is the only way to reach that state, because the failure it guards
against is the app going mute while its process lives.

---

## 7. Language

### L-01 (human) Switch the app to Sinhala. The remove button, the confirm
dialog and the banner are all in Sinhala, none left in English.
### L-02 (human) Same in Tamil. Record as **PASS (unreviewed)** — the Tamil
was drafted without a native speaker and is a known limitation, not a
verified pass.

An English-only dialog about withdrawing a safety warning, shown to a driver
who reads neither, is worse than having no button.

---

## 8. What is deliberately not tested

- **NO DATA after the process is killed.** Unreachable. The overlay runs in
  the app's process. A vanished bubble is a visible failure; a lying bubble
  is not, and that is the case BUB-06 covers.
- **The 5-minute window as a security boundary.** `timestamp` is written by
  the client, so it can be backdated. That buys nothing: after the window the
  driver can still clear their own report through the normal path. The window
  stops a stale undo button appearing hours later, not an attacker.
- **Clock skew between phone and server.** The window compares a phone clock
  against the server's. A fast phone gets a longer window. Known, accepted.

---

## 9. Evidence to keep

For each FAIL: a screenshot, the logcat excerpt, and the Firestore document
as the helper printed it.

For RT-13 and RT-14: a screenshot of each Playground result.

For RT-07: the full document dump. It is the artefact that shows a retracted
report is distinguishable from a cleared one, which is what keeps the
false-alarm figures honest.
