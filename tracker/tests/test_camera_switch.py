"""Scelta della camera al volo (pannello delle azioni di Godot): elenco delle camere da
sysfs, messaggio di stato, comando "set_camera" con ritorno alla camera precedente."""
from pathlib import Path

import numpy as np

from tracker.identity import IdentityResolver
from tracker.pipeline import Pipeline
from tracker.projection import CameraProjection
from tracker.protocol import validate_status
from tracker.sources.camera import camera_name, list_cameras_fast
from tracker.structs import Frame


def fake_sysfs(root: Path, nodes: dict[int, tuple[str, int]]) -> Path:
    for n, (name, index) in nodes.items():
        d = root / f"video{n}"
        d.mkdir(parents=True)
        (d / "name").write_text(name + "\n")
        (d / "index").write_text(f"{index}\n")
    return root


def test_list_cameras_fast_skips_metadata_nodes(tmp_path):
    sys_dir = fake_sysfs(tmp_path, {0: ("HP FHD Camera: HP FHD Camera", 0), 1: ("HP FHD Camera: HP FHD Camera", 1),
                                    2: ("USB2.0 Camera: USB2.0 Camera", 0), 3: ("USB2.0 Camera: USB2.0 Camera", 1),
                                    10: ("Altra", 0)})
    assert list_cameras_fast(sys_dir) == [{"index": 0, "name": "HP FHD Camera"}, {"index": 2, "name": "USB2.0 Camera"},
                                          {"index": 10, "name": "Altra"}]
    assert list_cameras_fast(tmp_path / "manca") == []
    assert camera_name("Integrated: Webcam") == "Integrated: Webcam"


class FakeCamera:
    opened: list[int] = []
    broken = {9}

    def __init__(self, params) -> None:
        self.device_index = int(params["device"])
        if self.device_index in self.broken:
            raise RuntimeError("non si apre")
        self.device_name = f"cam{self.device_index}"
        self.closed = False
        FakeCamera.opened.append(self.device_index)
        self.i = 0

    def read(self):
        self.i += 1
        return Frame(np.zeros((36, 64, 3), np.uint8), self.i / 30, self.i)

    def close(self) -> None:
        self.closed = True


class StatusSink:
    def __init__(self) -> None:
        self.statuses: list[dict] = []
        self.packets = 0

    def send(self, packet) -> None:
        self.packets += 1

    def send_status(self, status) -> None:
        self.statuses.append(status)


def pipeline(sink: StatusSink) -> Pipeline:
    FakeCamera.opened = []
    params = {"type": "camera", "device": 0, "width": 1280}
    proj = CameraProjection(mirror=False)
    return Pipeline(FakeCamera(params), [], proj, IdentityResolver({}, proj), [sink],
                    source_factory=FakeCamera, source_params=params)


def test_set_camera_switches_and_keeps_other_params():
    sink = StatusSink()
    pipe = pipeline(sink)
    old = pipe.source
    pipe.handle_control({"type": "set_camera", "device": 2})
    assert old.closed and pipe.source.device_index == 2 and pipe.source_params["width"] == 1280
    pipe.status_interval = 0.0
    pipe.step()
    pipe.step()  # lo stato parte prima di leggere il frame: al secondo passo c'è la dimensione
    st = sink.statuses[-1]
    assert validate_status(st) == [] and st["device"] == 2 and st["error"] == "" and st["size"] == [64, 36]


def test_camera_that_does_not_open_falls_back_with_error():
    sink = StatusSink()
    pipe = pipeline(sink)
    pipe.handle_control({"type": "set_camera", "device": 9})
    assert pipe.source.device_index == 0 and FakeCamera.opened == [0, 0]
    pipe.step()
    assert "video9" in sink.statuses[-1]["error"]
    pipe.handle_control({"type": "set_camera", "device": "due"})  # ignorato
    assert pipe.source.device_index == 0


def test_status_is_sent_about_once_per_second():
    sink = StatusSink()
    pipe = pipeline(sink)
    for _ in range(5):
        pipe.step()
    assert len(sink.statuses) == 1 and sink.packets == 5


def test_non_camera_source_cannot_switch():
    sink = StatusSink()
    proj = CameraProjection(mirror=False)
    pipe = Pipeline(FakeCamera({"device": 0}), [], proj, IdentityResolver({}, proj), [sink],
                    source_factory=FakeCamera, source_params={"type": "synthetic"})
    assert not pipe.switch_camera(2) and "non è una camera" in pipe.error
    assert pipe.status()["devices"] == []


def test_validate_status_rejects_bad_messages():
    assert validate_status({"v": 1, "type": "status", "source": "camera", "device": "0", "devices": [{}]})
    assert validate_status([]) == ["lo stato non è un oggetto JSON"]
