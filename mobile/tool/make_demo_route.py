"""Build the app's simulated-GPS demo routes.

    python tool/make_demo_route.py                       (from mobile/)
    python tool/make_demo_route.py --corridor welikanda  -> demo_route_corridor.json

The corridor route is described at make_corridor_route() below.

assets/demo_route.json:

A 3.6 km southbound run on the Coastal Line out of Colombo (Kollupitiya
towards Wellawatte), taken from assets/railway_line.json and resampled every
5 m, plus a hazard point on the track 3.1 km from the start. The app's demo
build (--dart-define=RAILGUARD_SIM=true) drives along it; the hazard is added
to Firestore separately (it must be a real report, so the real alert path runs).
"""

import argparse
import json
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = os.path.join(HERE, "..", "assets")
R = 6371008.8

START_FROM_FORT_M = 2300   # start near Kollupitiya
RUN_M = 3600
HAZARD_AT_M = 3100
STEP_M = 5.0


def dist(a, b):
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    h = (math.sin((p2 - p1) / 2) ** 2
         + math.cos(p1) * math.cos(p2) * math.sin(math.radians(b[1] - a[1]) / 2) ** 2)
    return 2 * R * math.asin(math.sqrt(h))


def point_at(line, s):
    """Point s metres along the polyline."""
    for a, b in zip(line, line[1:]):
        seg = dist(a, b)
        if s <= seg:
            t = s / seg if seg else 0
            return [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]
        s -= seg
    return line[-1]


# Corridor demo: lengths along the track, in metres.
APPROACH_M = 2300          # start this far before the corridor: "approaching" begins at 2 km
HAZARD_INSIDE_M = 2000     # the scripted hazard, this far inside
PAST_HAZARD_M = 300        # keep driving this far past it before the cut
BEFORE_END_M = 1000        # after the cut, resume this far before the far end
AFTER_END_M = 800          # and run out this far past it ("left" at 100 m, gone at 500 m)


def bearing(a, b):
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dl = math.radians(b[1] - a[1])
    y = math.sin(dl) * math.cos(p2)
    x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl)
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def at_chainage(points, m):
    """(lat, lon) at chainage m on a route from railway_routes.json."""
    for a, b in zip(points, points[1:]):
        if a[2] <= m <= b[2]:
            t = (m - a[2]) / (b[2] - a[2]) if b[2] > a[2] else 0
            return [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]
    raise ValueError(f"chainage {m} is off the route")


def make_corridor_route(corridor_id):
    """A drive into, through and out of one elephant corridor, on the same
    track and chainage the app's corridor tracker uses, so they cannot disagree.

    Approach, enter, and meet a scripted hazard HAZARD_INSIDE_M inside: the
    camera's "blocked" report gives BRAKE NOW 1 km before it, inside the
    corridor, so the band must give way to it. The sim brakes and waits until
    the hazard is cleared. Then the middle of the corridor is cut, so a run
    takes minutes rather than a quarter of an hour: one step jumps from just
    past the hazard to BEFORE_END_M before the far end. Both sides of the jump
    are inside the corridor, so no phase is skipped. The file and the screen
    say the route is cut. Then out onto plain track.
    """
    corridors = json.load(open(os.path.join(ASSETS, "elephant_corridors.json"), encoding="utf-8"))
    c = next(c for c in corridors["corridors"] if c["id"] == corridor_id)
    routes = json.load(open(os.path.join(ASSETS, "railway_routes.json"), encoding="utf-8"))["routes"]
    points = next(r for r in routes if r["id"] == c["route_id"])["points"]
    start, end = sorted([c["from"]["chainage_m"], c["to"]["chainage_m"]])
    hazard_m = start + HAZARD_INSIDE_M
    legs = [(start - APPROACH_M, hazard_m + PAST_HAZARD_M), (end - BEFORE_END_M, end + AFTER_END_M)]
    assert legs[0][0] >= 0 and legs[1][1] <= points[-1][2], "the run must stay on the route"
    assert legs[0][1] < legs[1][0], "the cut must go forward"

    route, cut_index = [], None
    for i, (a, b) in enumerate(legs):
        if i == 1:
            cut_index = len(route)  # route[cut_index - 1] -> route[cut_index] is the jump
        n = int(round((b - a) / STEP_M))
        route += [at_chainage(points, a + k * STEP_M) for k in range(n + 1)]
    hazard = at_chainage(points, hazard_m)
    ahead = at_chainage(points, hazard_m + 10)
    skipped = legs[1][0] - legs[0][1]
    out = {
        "note": f"Simulated drive for the demo build only: into, through and out of the "
                f"{c['name']} elephant corridor ({c['route_id']}, rising chainage). The middle "
                f"is cut: one step jumps {skipped / 1000:.1f} km, inside the corridor. "
                "Track (c) OpenStreetMap contributors, ODbL. Made by tool/make_demo_route.py.",
        "step_m": STEP_M,
        "corridor": corridor_id,
        "route_id": c["route_id"],
        "chainage_m": {"start": legs[0][0], "corridor_start": start, "hazard": hazard_m,
                       "cut_from": legs[0][1], "cut_to": legs[1][0], "corridor_end": end,
                       "finish": legs[1][1]},
        "cut": {"after_index": cut_index - 1, "skipped_m": round(skipped, 1)},
        "hazard": [round(hazard[0], 6), round(hazard[1], 6)],
        "hazard_bearing": round(bearing(hazard, ahead), 1),
        "hazard_distance_m": round(hazard_m - legs[0][0], 1),
        "route": [[round(p[0], 6), round(p[1], 6)] for p in route],
    }
    with open(os.path.join(ASSETS, "demo_route_corridor.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, separators=(",", ":"))
    print(f"{corridor_id}: {len(route)} points, {legs[0][1] - legs[0][0] + legs[1][1] - legs[1][0]:.0f} m "
          f"driven, {skipped:.0f} m cut, hazard {out['hazard']} heading {out['hazard_bearing']}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--corridor", help="build demo_route_corridor.json through this corridor id")
    args = ap.parse_args()
    if args.corridor:
        make_corridor_route(args.corridor)
        return
    lines = json.load(open(os.path.join(ASSETS, "railway_line.json"), encoding="utf-8"))["lines"]
    fort = (6.9336, 79.8485)
    # The coastal line: the longest line ending at Colombo Fort; run it southbound.
    line = max((l for l in lines if min(dist(p, fort) for p in (l[0], l[-1])) < 300),
               key=lambda l: sum(dist(a, b) for a, b in zip(l, l[1:])))
    if dist(line[0], fort) > dist(line[-1], fort):
        line = line[::-1]
    route = [point_at(line, START_FROM_FORT_M + k * STEP_M) for k in range(int(RUN_M / STEP_M) + 1)]
    hazard = point_at(line, START_FROM_FORT_M + HAZARD_AT_M)
    out = {
        "note": "Simulated drive for the demo build only. Coastal Line, southbound. "
                "(c) OpenStreetMap contributors, ODbL.",
        "step_m": STEP_M,
        "hazard": [round(hazard[0], 6), round(hazard[1], 6)],
        "hazard_distance_m": HAZARD_AT_M,
        "route": [[round(p[0], 6), round(p[1], 6)] for p in route],
    }
    with open(os.path.join(ASSETS, "demo_route.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, separators=(",", ":"))
    print(f"route {len(route)} points, start {route[0]}, hazard {out['hazard']} "
          f"({HAZARD_AT_M} m along)")


if __name__ == "__main__":
    main()
