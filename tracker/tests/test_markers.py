"""Marker colorati (fase 5): rilevatore "colors", identità "markers"/"mixed", taratura."""
import json

import cv2
import numpy as np

from tracker.detectors.colors import ColorMarkerDetector
from tracker.identity import IdentityResolver
from tracker.projection import CameraProjection
from tracker.structs import Frame, FrameResult, Marker, Person, Point
from tracker.tools.tune_colors import ranges_from_sample, save_colors

BGR = {"red": (30, 30, 220), "blue": (210, 60, 20), "yellow": (30, 220, 230)}


def scene(*blobs: tuple[str, float, float], size=(480, 640)) -> np.ndarray:
    """Stanza grigia un po' rumorosa con marker colorati (dischi) in (x, y) normalizzati."""
    rng = np.random.default_rng(1)
    img = np.clip(rng.normal(110, 12, (*size, 3)), 0, 255).astype(np.uint8)
    for color, x, y in blobs:
        cv2.circle(img, (int(x * size[1]), int(y * size[0])), 16, BGR[color], -1)
    return img


def test_detects_three_markers_at_the_right_place():
    det = ColorMarkerDetector({})
    found = {m.color: m for m in det.detect(scene(("red", 0.2, 0.3), ("blue", 0.5, 0.6), ("yellow", 0.8, 0.4)))}
    assert set(found) == {"red", "blue", "yellow"}
    for color, x, y in (("red", 0.2, 0.3), ("blue", 0.5, 0.6), ("yellow", 0.8, 0.4)):
        assert abs(found[color].x - x) < 0.01 and abs(found[color].y - y) < 0.01, (color, found[color])
        assert 0.0003 < found[color].area < 0.05


def test_ignores_specks_stripes_walls_and_grey():
    det = ColorMarkerDetector({})
    img = scene()
    cv2.circle(img, (100, 100), 2, BGR["red"], -1)  # puntino
    cv2.rectangle(img, (0, 300), (639, 304), BGR["blue"], -1)  # striscia sottile
    img[0:200, 400:640] = BGR["yellow"]  # parete gialla (troppo grande)
    assert det.detect(img) == []
    assert det.detect(scene()) == []


def test_picks_the_biggest_blob_per_color():
    det = ColorMarkerDetector({})
    img = scene(("red", 0.7, 0.7))
    cv2.circle(img, (100, 100), 8, BGR["red"], -1)  # più piccolo
    (m,) = det.detect(img)
    assert abs(m.x - 0.7) < 0.01


def test_custom_colors_from_config():
    det = ColorMarkerDetector({"colors": {"green": [[[50, 100, 60], [70, 255, 255]]]}})
    img = scene()
    cv2.circle(img, (320, 240), 16, (40, 200, 40), -1)
    (m,) = det.detect(img)
    assert m.color == "green" and set(det.colors) == {"green"}


def person(x: float, y: float = 0.4, hand_dx: float = -0.08) -> Person:
    p = Person()
    p.points["shoulder_c"] = Point(x, y)
    p.points["wrist_r"] = Point(x + hand_dx, y + 0.2, 0.9)
    return p


def resolve(ident: IdentityResolver, t: float, persons: list[Person], markers: list[Marker]) -> list[str | None]:
    r = FrameResult(Frame(None, t, 0, kind="none"))
    r.persons, r.markers = persons, markers
    ident.resolve(r)
    return [p.id for p in r.persons]


def identity(mode: str) -> IdentityResolver:
    return IdentityResolver({"mode": mode, "max_players": 2, "assign": "arrival"}, CameraProjection(mirror=False))


def test_mixed_marker_gives_color_and_it_sticks():
    ident = identity("mixed")
    ids = resolve(ident, 0.0, [person(0.3), person(0.7)], [Marker("red", 0.22, 0.6, 0.002)])
    assert ids == ["red", "p2"]
    # il marker sparisce per un attimo (coperto): il colore resta a quella persona
    assert resolve(ident, 0.1, [person(0.31), person(0.7)], []) == ["red", "p2"]
    # lo scheletro con il colore passa anche il punto "marker" nel pacchetto
    r = FrameResult(Frame(None, 0.2, 0, kind="none"))
    r.persons, r.markers = [person(0.31), person(0.7)], [Marker("red", 0.23, 0.6, 0.002)]
    ident.resolve(r)
    assert r.persons[0].marker is not None and r.persons[1].marker is None


def test_marker_handed_over_moves_the_color():
    ident = identity("mixed")
    resolve(ident, 0.0, [person(0.3), person(0.7)], [Marker("red", 0.22, 0.6, 0.002)])
    assert resolve(ident, 0.1, [person(0.3), person(0.7)], [Marker("red", 0.62, 0.6, 0.002)]) == ["p1", "red"]


def test_markers_mode_only_people_with_a_marker_play():
    ident = identity("markers")
    assert resolve(ident, 0.0, [person(0.3), person(0.7)], [Marker("blue", 0.62, 0.6, 0.002)]) == [None, "blue"]


def test_marker_without_skeleton_is_a_player_by_itself():
    ident = identity("mixed")
    r = FrameResult(Frame(None, 0.0, 0, kind="none"))
    r.persons, r.markers = [person(0.3)], [Marker("yellow", 0.9, 0.1, 0.002)]
    ident.resolve(r)
    assert [p.id for p in r.persons] == ["p1", "yellow"]
    assert r.persons[1].marker is not None and not r.persons[1].points
    off = IdentityResolver({"mode": "mixed", "marker_players": False}, CameraProjection(mirror=False))
    assert resolve(off, 0.0, [person(0.3)], [Marker("yellow", 0.9, 0.1, 0.002)]) == ["p1"]


def test_markerless_ignores_markers():
    assert resolve(identity("markerless"), 0.0, [person(0.3)], [Marker("red", 0.22, 0.6, 0.002)]) == ["p1"]


def test_unknown_mode_is_an_error():
    import pytest

    with pytest.raises(ValueError):
        identity("colori")


def test_ranges_from_sample_handles_red_wrapping():
    red = np.array([[178, 200, 180], [2, 210, 170], [179, 190, 175], [1, 205, 185]])
    ranges = ranges_from_sample(red, hue_tol=10)
    assert len(ranges) == 2  # a cavallo dello zero
    flat = [(lo[0], hi[0]) for lo, hi in ranges]
    assert (0, 10) in flat and any(lo >= 168 and hi == 180 for lo, hi in flat), flat
    blue = ranges_from_sample(np.array([[110, 200, 150]] * 9))
    assert blue == [[[100, 100, 60], [120, 255, 255]]]


def test_tuned_ranges_detect_the_marker_and_are_saved(tmp_path):
    img = scene(("blue", 0.5, 0.5))
    hsv = cv2.cvtColor(img, cv2.COLOR_BGR2HSV)
    ranges = ranges_from_sample(hsv[236:245, 316:325])
    (m,) = ColorMarkerDetector({"colors": {"blue": ranges}}).detect(img)
    assert m.color == "blue"
    path = tmp_path / "config.json"
    path.write_text(json.dumps({"source": {"width": 1280}}))
    save_colors(path, {"blue": ranges})
    data = json.loads(path.read_text())
    assert data["source"]["width"] == 1280 and data["detectors"]["colors"]["colors"]["blue"] == ranges


def test_markers_option_enables_detector_and_mode():
    from tracker.__main__ import parse_args

    assert parse_args(["--markers"]).markers == "mixed"
    assert parse_args(["--markers", "markers"]).markers == "markers"


def test_pipeline_with_markers_end_to_end():
    """Immagine con un marker rosso vicino al polso di uno scheletro finto: nel pacchetto
    il giocatore è "red", ha il campo marker e il pacchetto rispetta il protocollo."""
    from tracker.detectors.base import Detector
    from tracker.pipeline import Pipeline
    from tracker.protocol import validate_packet

    class Source:
        def __init__(self) -> None:
            self.i = 0

        def read(self):
            if self.i >= 5:
                return None
            self.i += 1
            return Frame(scene(("red", 0.3, 0.6)), self.i / 30, self.i)

        def close(self) -> None:
            pass

    class Skeletons(Detector):
        def process(self, f, result) -> None:
            result.persons += [person(0.38), person(0.8)]  # polso del primo in (0.30, 0.60)

    proj = CameraProjection(mirror=False)
    packets = []
    pipe = Pipeline(Source(), [Skeletons({}), ColorMarkerDetector({})], proj,
                    IdentityResolver({"mode": "mixed", "max_players": 2, "assign": "arrival"}, proj), [])
    pipe.run(lambda r, p: packets.append(p))
    last = packets[-1]
    assert validate_packet(last) == []
    assert "markers" in last["caps"]
    by_id = {pl["id"]: pl for pl in last["players"]}
    assert set(by_id) == {"red", "p2"} and abs(by_id["red"]["marker"]["x"] - 0.3) < 0.01
