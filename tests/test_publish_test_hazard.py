"""tools/publish_test_hazard.py: the demo hazard's timing and the list marking.

A demo hazard filed more than 30 minutes before the drive reaches it is
already ignored by the app; that cost a whole demo run. Nothing here touches
Firestore: the database is a stand-in that records what would be written.
"""

import datetime as dt
import importlib.util
import json
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
ROUTE = ROOT / "mobile" / "assets" / "demo_route_corridor.json"

_spec = importlib.util.spec_from_file_location("publish_test_hazard", ROOT / "tools" / "publish_test_hazard.py")
tool = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tool)

T0 = dt.datetime(2026, 12, 17, 13, 0, tzinfo=dt.timezone.utc)


def _dart(path, pattern):
    m = re.search(pattern, (ROOT / "mobile" / "lib" / path).read_text(encoding="utf-8"))
    assert m, f"{pattern} not found in {path}"
    return float(m.group(1))


def test_the_tool_uses_the_apps_own_numbers():
    assert tool.HAZARD_MAX_AGE_S == _dart("warning.dart", r"hazardMaxAge = Duration\(minutes: (\d+)\)") * 60
    assert tool.BLOCKED_STOP_M == _dart("warning.dart", r"const double cautionRangeM = (\d+)")
    assert tool.SIM_CRUISE_MPS == _dart("sim.dart", r"static const cruiseMps = ([\d.]+)")


@pytest.fixture
def route():
    return json.loads(ROUTE.read_text(encoding="utf-8"))


def test_brake_now_comes_about_three_minutes_after_start(route):
    t = tool.demo_timing(route, T0)
    # 4.3 km to the hazard, STOP 1 km before it, at 20 m/s.
    assert t["to_stop_s"] == pytest.approx((4300 - 1000) / 20)
    assert t["expires"] == T0 + dt.timedelta(minutes=30)
    assert t["ok"]


def test_latest_start_leaves_five_minutes_of_brake_now(route):
    t = tool.demo_timing(route, T0)
    assert t["latest_start"] == T0 + dt.timedelta(minutes=30, seconds=-165 - 300)
    # Starting at the latest start is fine; a minute later is not.
    late = (t["latest_start"] - T0).total_seconds()
    assert tool.demo_timing(route, T0, late)["ok"]
    assert not tool.demo_timing(route, T0, late + 60)["ok"]


def test_the_case_that_cost_a_run_is_refused(route):
    # Filed at 12:25:32, drive started at 12:56: half an hour late.
    assert not tool.demo_timing(route, T0, 31 * 60)["ok"]


class _Db:
    def __init__(self):
        self.added = []

    def collection(self, name):
        db = self

        class _C:
            def add(self, rec):
                db.added.append((name, rec))
                return None, type("Ref", (), {"id": "fake"})()

        return _C()


def test_too_late_files_nothing_and_says_why(capsys):
    db = _Db()
    with pytest.raises(SystemExit) as e:
        tool.publish_demo(db, str(ROUTE), start_in_min=29)
    assert db.added == []
    assert "Not filed" in str(e.value) and "closer to the drive" in str(e.value)


def test_in_time_files_one_marked_record_and_says_when_to_start(capsys):
    db = _Db()
    tool.publish_demo(db, str(ROUTE), start_in_min=1)
    assert len(db.added) == 1
    name, rec = db.added[0]
    assert name == "hazards" and rec[tool.MARK] is True
    out = capsys.readouterr().out
    assert "Slide Start by" in out and "ignores this hazard from" in out


def test_list_marks_what_the_app_ignores():
    assert not tool.ignored_by_app(T0 - dt.timedelta(minutes=29), T0)
    assert tool.ignored_by_app(T0 - dt.timedelta(minutes=31), T0)
    assert not tool.ignored_by_app(None, T0)
