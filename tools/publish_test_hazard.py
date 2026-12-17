"""Publish test hazards near a phone for the listen test, and delete them after.

    python tools/publish_test_hazard.py camera --near-unit unit-02 --distance 200
    python tools/publish_test_hazard.py near   --near-unit unit-02 --distance 700
    python tools/publish_test_hazard.py demo   --route mobile/assets/demo_route_corridor.json [--start-in 2]
    python tools/publish_test_hazard.py list
    python tools/publish_test_hazard.py delete <doc_id> [<doc_id> ...]
    python tools/publish_test_hazard.py delete --all

camera  The record the camera pipeline writes on BRAKE NOW, built by the
        pipeline's own hazard_record() (railguard/alerts/publisher.py):
        reported_by 'auto', severity 'blocked'. A blocked hazard is STOP within
        1 km and INFO beyond it, so the camera path never gives CAUTION.
near    The record the app's Report button writes for "near the line":
        reported_by 'driver', severity 'near'. The only source of CAUTION
        (400 m to 1 km).

demo    A camera record at a demo route's own "hazard" point, for the sim build
        (--dart-define=RAILGUARD_SIM=true). The sim never uploads
        train_position, so the hazard is placed from the route file, facing
        the way the route runs. File it before starting the drive.

        The app ignores a hazard 30 minutes after it was filed, so a demo
        hazard filed too early is gone before the drive reaches it (it cost a
        whole run on 2026-12-17). demo prints when to slide Start by, and
        refuses to file at all if --start-in (minutes until you slide Start)
        leaves less than DEMO_WATCH_S of BRAKE NOW before the hazard expires.
        list marks hazards the app already ignores.

The hazard is placed --distance metres from the phone's last train_position
(north by default, --bearing to change it). A phone standing still has no
heading, so the app counts every hazard as ahead. The phone must be on duty:
a position older than 60 s is refused rather than guessed.

Every record written here carries test_hazard: true and a unit id that is not
the phone's (a phone is never alerted by its own unit). delete refuses any
document without test_hazard: true, so this script cannot remove a real
hazard. tools/check_hazard.py stays read-only; this is the only writer.

Hazards go to the live `hazards` collection: every phone on duty within 3 km
is warned. Delete them when the test is over.

Key: $RAILGUARD_FIREBASE_KEY, else ~/.railguard/firebase-key.json (outside the
repository). The key itself is never printed.
"""

import argparse
import json
import datetime as dt
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import firebase_admin  # noqa: E402
from firebase_admin import credentials, firestore  # noqa: E402

from railguard.alerts.publisher import destination, find_key, hazard_record  # noqa: E402
from railguard.results import Detection  # noqa: E402

MARK = "test_hazard"
CAMERA_UNIT = "test-camera"
DRIVER_UNIT = "test-driver"
CAMERA_RANGE_M = 150.0  # how far ahead of its own train the pretend camera saw it
MAX_POSITION_AGE_S = 60

# The app's rules, copied here for the demo's timing; tests/test_publish_test_hazard.py
# checks them against mobile/lib/warning.dart and mobile/lib/sim.dart.
HAZARD_MAX_AGE_S = 30 * 60  # warning.dart hazardMaxAge: older reports are ignored
BLOCKED_STOP_M = 1000.0  # warning.dart cautionRangeM: a blocked hazard is STOP within it
SIM_CRUISE_MPS = 20.0  # sim.dart SimDrive.cruiseMps: the sim starts at this speed
DEMO_WATCH_S = 5 * 60  # BRAKE NOW stays up at least this long, to watch and then delete


def _db():
    firebase_admin.initialize_app(credentials.Certificate(find_key()))
    return firestore.client()


def _phone(db, unit):
    snap = db.collection("train_position").document(unit).get()
    if not snap.exists:
        sys.exit(f"No train_position for {unit}: is the app on duty?")
    pos = snap.to_dict()
    ts = pos.get("timestamp")
    if ts is None or pos.get("latitude") is None:
        sys.exit(f"train_position/{unit} has no time or position yet.")
    age = (dt.datetime.now(dt.timezone.utc) - ts).total_seconds()
    if age > MAX_POSITION_AGE_S:
        sys.exit(f"{unit}'s position is {age:.0f} s old. Is the app on duty with GPS live?")
    return float(pos["latitude"]), float(pos["longitude"]), age


def _camera_record(lat, lon, bearing):
    # A pretend camera train CAMERA_RANGE_M short of the spot, facing it, so
    # the pipeline's own placement puts the hazard on the spot.
    t_lat, t_lon = destination(lat, lon, (bearing + 180) % 360, CAMERA_RANGE_M)
    seen = Detection(0, 0, 0, 0, "elephant", 0.9, True, CAMERA_RANGE_M, 5, True)
    rec = hazard_record({"latitude": t_lat, "longitude": t_lon, "heading": bearing},
                        seen, CAMERA_UNIT, 1.0, firestore.SERVER_TIMESTAMP)
    return rec


def _near_record(lat, lon):
    # Field for field what the app's _report() writes (mobile/lib/main.dart).
    return {
        "latitude": lat,
        "longitude": lon,
        "timestamp": dt.datetime.now(dt.timezone.utc),
        "object_type": "animal",
        "severity": "near",
        "distance_m": 0,
        "status": "active",
        "reported_by": "driver",
        "reported_by_uid": "test-script",
        "unit_id": DRIVER_UNIT,
        "confirmed_by_uids": [],
        "not_seen_by_uids": [],
        "cleared_by_uids": [],
    }


def publish(db, kind, unit, distance, bearing):
    p_lat, p_lon, age = _phone(db, unit)
    lat, lon = destination(p_lat, p_lon, bearing, distance)
    rec = _camera_record(lat, lon, bearing) if kind == "camera" else _near_record(lat, lon)
    rec[MARK] = True
    _, ref = db.collection("hazards").add(rec)
    print(f"{ref.id}: {kind} ({rec['reported_by']}, {rec['severity']}) {distance:.0f} m "
          f"from {unit} (position {age:.0f} s old), bearing {bearing:.0f}")


def demo_timing(route, filed_at, start_in_s=0.0):
    """When a demo hazard filed at [filed_at] expires in the app, when the drive
    reaches BRAKE NOW if Start is slid [start_in_s] later, and the latest Start
    that still leaves DEMO_WATCH_S of BRAKE NOW. ok is False if it does not."""
    expires = filed_at + dt.timedelta(seconds=HAZARD_MAX_AGE_S)
    to_stop_s = max(0.0, route["hazard_distance_m"] - BLOCKED_STOP_M) / SIM_CRUISE_MPS
    stop_at = filed_at + dt.timedelta(seconds=start_in_s + to_stop_s)
    latest_start = expires - dt.timedelta(seconds=to_stop_s + DEMO_WATCH_S)
    ok = stop_at + dt.timedelta(seconds=DEMO_WATCH_S) <= expires
    return {"expires": expires, "to_stop_s": to_stop_s, "stop_at": stop_at,
            "latest_start": latest_start, "ok": ok}


def publish_demo(db, route_path, start_in_min=0.0):
    with open(route_path, encoding="utf-8") as f:
        r = json.load(f)
    now = dt.datetime.now().astimezone()
    timing = demo_timing(r, now, start_in_min * 60)
    hhmm = lambda t: t.strftime("%H:%M")  # noqa: E731
    if not timing["ok"]:
        sys.exit(f"Not filed: sliding Start in {start_in_min:g} min reaches BRAKE NOW at "
                 f"{hhmm(timing['stop_at'])}, but a hazard filed now is ignored by the app from "
                 f"{hhmm(timing['expires'])}, leaving under {DEMO_WATCH_S // 60} min to watch it. "
                 f"File it closer to the drive.")
    lat, lon = r["hazard"]
    rec = _camera_record(lat, lon, r["hazard_bearing"])
    rec[MARK] = True
    _, ref = db.collection("hazards").add(rec)
    print(f"{ref.id}: camera ({rec['reported_by']}, {rec['severity']}) on the demo route "
          f"{r.get('corridor', '')}, {r['hazard_distance_m']:.0f} m from its start, "
          f"at {lat:.6f}, {lon:.6f}")
    print(f"Slide Start by {hhmm(timing['latest_start'])}. BRAKE NOW comes about "
          f"{timing['to_stop_s'] / 60:.0f} min after Start; the app ignores this hazard from "
          f"{hhmm(timing['expires'])} (30 min after filing). Delete it once the train has "
          f"stopped and it drives on.")


def _tests(db):
    return list(db.collection("hazards").where(filter=firestore.FieldFilter(MARK, "==", True)).stream())


def ignored_by_app(timestamp, now):
    """True if the app no longer shows a hazard filed at [timestamp]."""
    return timestamp is not None and (now - timestamp).total_seconds() > HAZARD_MAX_AGE_S


def list_tests(db):
    docs = _tests(db)
    now = dt.datetime.now(dt.timezone.utc)
    for d in docs:
        h = d.to_dict()
        old = "  (older than 30 min: the app ignores it)" if ignored_by_app(h.get("timestamp"), now) else ""
        print(d.id, h.get("reported_by"), h.get("severity"), h.get("object_type"),
              h.get("status"), h.get("timestamp"), old)
    print(f"{len(docs)} test hazard(s)")


def delete(db, ids, every):
    refs = [d.reference for d in _tests(db)] if every else \
        [db.collection("hazards").document(i) for i in ids]
    for ref in refs:
        snap = ref.get()
        if not snap.exists:
            print(f"{ref.id}: not found")
        elif snap.to_dict().get(MARK) is not True:
            print(f"{ref.id}: REFUSED, not a test hazard")
        else:
            ref.delete()
            print(f"{ref.id}: deleted")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    for kind in ("camera", "near"):
        p = sub.add_parser(kind)
        p.add_argument("--near-unit", required=True, help="the phone's unit id")
        p.add_argument("--distance", type=float, required=True, help="metres from the phone")
        p.add_argument("--bearing", type=float, default=0.0, help="degrees from north")
    dm = sub.add_parser("demo")
    dm.add_argument("--route", required=True, help="a demo route file with a hazard point")
    dm.add_argument("--start-in", type=float, default=0.0,
                    help="minutes until you slide Start; refuses if the hazard would expire too soon")
    sub.add_parser("list")
    d = sub.add_parser("delete")
    d.add_argument("ids", nargs="*")
    d.add_argument("--all", action="store_true", help="every document with test_hazard: true")
    a = ap.parse_args()
    if a.cmd == "delete" and not (a.ids or a.all):
        ap.error("delete needs document ids or --all")

    db = _db()
    if a.cmd in ("camera", "near"):
        publish(db, a.cmd, a.near_unit, a.distance, a.bearing)
    elif a.cmd == "demo":
        publish_demo(db, a.route, a.start_in)
    elif a.cmd == "list":
        list_tests(db)
    else:
        delete(db, a.ids, a.all)


if __name__ == "__main__":
    main()
