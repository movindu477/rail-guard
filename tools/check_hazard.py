"""Read-only look at the Firestore `hazards` collection, for the retraction
test plan (TEST_PLAN_RETRACTION.md, S-03).

    python tools/check_hazard.py <doc_id>          every field of one hazard
    python tools/check_hazard.py --status retracted list hazards with that status
    python tools/check_hazard.py --recent 5         the newest hazards, any status

READ ONLY. There is deliberately no write, update or delete path here. The
point of retraction is that the record survives; a test helper able to erase
records is the wrong tool in the wrong place. The Admin SDK bypasses the
security rules, so this script must never be given one.

Key: $RAILGUARD_FIREBASE_KEY, else ~/.railguard/firebase-key.json (outside the
repository). The key itself is never printed.
"""

import argparse
import datetime as dt
import os
import sys

import firebase_admin
from firebase_admin import credentials, firestore

DEFAULT_KEY = os.path.join(os.path.expanduser("~"), ".railguard", "firebase-key.json")


def _db():
    key = os.environ.get("RAILGUARD_FIREBASE_KEY") or DEFAULT_KEY
    if not os.path.exists(key):
        sys.exit(f"No service-account key at {key}")
    if not firebase_admin._apps:
        firebase_admin.initialize_app(credentials.Certificate(key))
    return firestore.client()


def _fmt(v):
    """Timestamps as local time plus age; everything else as repr."""
    if isinstance(v, dt.datetime):
        now = dt.datetime.now(dt.timezone.utc)
        age = (now - v).total_seconds()
        return f"{v.astimezone().isoformat(timespec='seconds')}  ({age:.0f} s ago)"
    return repr(v)


def _when(d):
    t = d.get("timestamp")
    return t if isinstance(t, dt.datetime) else dt.datetime.min.replace(tzinfo=dt.timezone.utc)


def show(doc_id):
    snap = _db().collection("hazards").document(doc_id).get()
    if not snap.exists:
        print(f"hazards/{doc_id}: DOES NOT EXIST")
        return 1
    print(f"hazards/{doc_id}: exists")
    data = snap.to_dict()
    width = max(len(k) for k in data)
    for k in sorted(data):
        print(f"  {k:<{width}}  {_fmt(data[k])}")
    return 0


def listing(docs):
    rows = sorted(((s.id, s.to_dict()) for s in docs), key=lambda r: _when(r[1]), reverse=True)
    for doc_id, d in rows:
        print(
            f"{doc_id}  status={d.get('status')!r:<12} by={d.get('reported_by')!r:<9}"
            f" type={d.get('object_type')!r:<12} uid={d.get('reported_by_uid')!r}"
            f"\n    timestamp    {_fmt(d.get('timestamp'))}"
            + (f"\n    retracted_at {_fmt(d['retracted_at'])}" if "retracted_at" in d else "")
        )
    print(f"{len(rows)} document(s)")
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("doc_id", nargs="?", help="hazard document id")
    ap.add_argument("--status", help="list hazards whose status equals this")
    ap.add_argument("--recent", type=int, metavar="N", help="list the N newest hazards")
    a = ap.parse_args()

    if a.doc_id:
        return show(a.doc_id)
    col = _db().collection("hazards")
    if a.status:
        return listing(col.where(filter=firestore.FieldFilter("status", "==", a.status)).stream())
    if a.recent:
        q = col.order_by("timestamp", direction=firestore.Query.DESCENDING).limit(a.recent)
        return listing(q.stream())
    ap.print_help()
    return 2


if __name__ == "__main__":
    sys.exit(main())
