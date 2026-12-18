"""The pipeline runs on the ELP or not at all.

fx 1820 is the ELP's focal length. Opened on the laptop's webcam (index 0 on
the development laptop), every distance would be wrong and nothing on screen
would say so. These tests use no camera: the device list and the capture are
stand-ins built from what the development laptop reported on 18 Dec 2026.
"""

import time

import pytest

from railguard.camera import capture, devices

# What DirectShow printed on the development laptop, in its own order.
LAPTOP = (
    "0|USB2.0 HD UVC WebCam|\\\\?\\usb#vid_322e&pid_2233&mi_00#7&2d3bc0f3&0&0000#{65e8773d}\\global\n"
    "1|HD USB CAMERA|\\\\?\\usb#vid_32e4&pid_0317&mi_00#7&37ae7eb1&1&0000#{65e8773d}\\global\n"
    "2|OBS Virtual Camera|\n"
)


def test_the_device_list_is_read_by_usb_id():
    ds = devices.parse_device_list(LAPTOP)
    assert [(d["index"], d["usb_id"], d["elp"]) for d in ds] == [
        (0, "322e:2233", False), (1, "32e4:0317", True), (2, None, False)]
    assert ds[1]["name"] == "HD USB CAMERA"


def test_the_name_alone_does_not_make_a_camera_the_elp():
    # "HD USB CAMERA" is what many cheap cameras call themselves.
    ds = devices.parse_device_list("0|HD USB CAMERA|\\\\?\\usb#vid_1234&pid_5678&mi_00#x\n")
    assert ds[0]["elp"] is False


def test_the_webcam_is_refused_and_the_elp_is_named():
    with pytest.raises(RuntimeError) as e:
        devices.check_is_elp(0, devices.parse_device_list(LAPTOP))
    msg = str(e.value)
    assert "USB2.0 HD UVC WebCam" in msg and "not the ELP" in msg and "The ELP is camera 1." in msg


def test_a_missing_elp_and_a_missing_index_are_refused():
    only_webcam = devices.parse_device_list(LAPTOP.splitlines()[0])
    with pytest.raises(RuntimeError, match="not plugged in"):
        devices.check_is_elp(0, only_webcam)
    with pytest.raises(RuntimeError, match="there is no camera 5"):
        devices.check_is_elp(5, devices.parse_device_list(LAPTOP))


class FakeCap:
    """Reports MJPG at whatever size it was set to."""
    opened = []

    def __init__(self, index, backend):
        FakeCap.opened.append(index)
        self.props, self.released = {}, False

    def isOpened(self):
        return True

    def set(self, prop, value):
        self.props[prop] = value

    def get(self, prop):
        import cv2
        if prop == cv2.CAP_PROP_FOURCC:
            return capture.MJPG
        return self.props.get(prop, 0)

    def read(self):
        return False, None

    def release(self):
        self.released = True


@pytest.fixture
def laptop(monkeypatch):
    FakeCap.opened = []
    monkeypatch.setattr(capture.cv2, "VideoCapture", FakeCap)
    monkeypatch.setattr(devices, "list_video_devices", lambda *a, **k: devices.parse_device_list(LAPTOP))


def test_open_refuses_the_webcam_before_opening_it(laptop):
    with pytest.raises(RuntimeError, match="not the ELP"):
        capture.open_camera(0)
    assert FakeCap.opened == [], "the wrong camera must not even be opened"


def test_open_records_what_it_opened(laptop):
    cap, info = capture.open_camera_with_info(1, 1920, 1080)
    assert info == {"index": 1, "name": "HD USB CAMERA", "usb_id": "32e4:0317", "elp": True,
                    "width": 1920, "height": 1080, "fourcc": "MJPG"}


def test_an_unreadable_device_list_is_refused(monkeypatch):
    monkeypatch.setattr(capture.cv2, "VideoCapture", FakeCap)

    def broken(*a, **k):
        raise RuntimeError("cannot list cameras: powershell missing")
    monkeypatch.setattr(devices, "list_video_devices", broken)
    with pytest.raises(RuntimeError, match="cannot list cameras"):
        capture.open_camera(1)


def test_require_elp_off_opens_anything_and_still_says_what(laptop):
    cap, info = capture.open_camera_with_info(0, 1280, 720, require_elp=False)
    assert info["name"] == "USB2.0 HD UVC WebCam" and info["elp"] is False


def _run(monkeypatch, camera):
    from railguard.web import runner as runner_mod
    monkeypatch.setattr(runner_mod, "RailGuardPipeline", lambda cfg: object())
    r = runner_mod.Runner()
    r.start(camera=camera, width=1920, height=1080)
    deadline = time.time() + 10
    while r.state in ("idle", "loading") and time.time() < deadline:
        time.sleep(0.02)
    return r


def test_the_web_run_records_the_device_and_resolution(laptop, monkeypatch):
    r = _run(monkeypatch, camera=1)
    try:
        assert r.state == "running"
        dev = r.snapshot()["camera_device"]
        assert dev["name"] == "HD USB CAMERA" and dev["usb_id"] == "32e4:0317"
        assert (dev["width"], dev["height"], dev["fourcc"]) == (1920, 1080, "MJPG")
        assert any("HD USB CAMERA" in e["text"] and "1920x1080" in e["text"] for e in r.events_since(0)[0])
    finally:
        r.stop()


def test_the_web_run_refuses_the_webcam(laptop, monkeypatch):
    r = _run(monkeypatch, camera=0)
    try:
        assert r.state == "error"
        assert "not the ELP" in r.snapshot()["message"]
        assert r.snapshot()["camera_device"] is None
        assert FakeCap.opened == []
    finally:
        r.stop()


def test_the_camera_list_names_each_camera(laptop):
    from fastapi.testclient import TestClient
    from railguard.web import server
    server._cam_cache.update(cameras=None, at=0)
    cams = TestClient(server.app).get("/api/cameras?refresh=true").json()["cameras"]
    assert [(c["index"], c["name"], c["elp"]) for c in cams][:2] == [
        (0, "USB2.0 HD UVC WebCam", False), (1, "HD USB CAMERA", True)]
