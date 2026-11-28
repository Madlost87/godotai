"""Mani e faccia (fase 6): valori, associazione alle persone, angoli della testa,
rilevatori "a richiesta" accesi solo dai giochi che li chiedono."""
import math
from types import SimpleNamespace

import numpy as np
import pytest

from tracker.detectors.base import Detector
from tracker.detectors.face import attach_faces, face_values, head_angles
from tracker.detectors.hands import attach_hands, hand_values, make_hand
from tracker.identity import IdentityResolver
from tracker.models import MODELS_DIR
from tracker.pipeline import Pipeline
from tracker.projection import CameraProjection
from tracker.structs import Face, Frame, FrameResult, Person, Point

from .helpers import frame


def hand_points(spread: float, pinch: bool = False) -> list[tuple[float, float]]:
    """21 punti di una mano verticale: polso in basso, palmo lungo 0,1; le punte delle dita
    a `spread` palmi dal polso (1,9 aperta, 1,0 pugno)."""
    pts = [(0.5, 0.8)] * 21
    pts[9] = (0.5, 0.7)  # nocca del medio
    for i, tip in enumerate((8, 12, 16, 20)):
        pts[tip] = (0.47 + i * 0.02, 0.8 - 0.1 * spread)
    pts[4] = pts[8] if pinch else (0.4, 0.72)
    return pts


def test_open_hand_fist_and_pinch():
    assert hand_values(hand_points(1.9), aspect=1.0)["open"] > 0.9
    assert hand_values(hand_points(1.0), aspect=1.0)["open"] < 0.1
    assert hand_values(hand_points(1.9, pinch=True), aspect=1.0)["pinch"] > 0.9
    assert hand_values(hand_points(1.9), aspect=1.0)["pinch"] < 0.1


def test_hand_values_do_not_depend_on_distance_from_camera():
    near = hand_values(hand_points(1.5), aspect=1.0)
    far = hand_values([(0.5 + (x - 0.5) * 0.4, 0.5 + (y - 0.5) * 0.4) for x, y in hand_points(1.5)], aspect=1.0)
    assert abs(near["open"] - far["open"]) < 1e-6


def body(x: float) -> Person:
    p = Person()
    p.points = {"shoulder_c": Point(x, 0.4), "nose": Point(x, 0.3),
                "wrist_r": Point(x - 0.1, 0.6), "wrist_l": Point(x + 0.1, 0.6)}
    return p


def hand_at(x: float, y: float) -> object:
    pts = [(x + dx, y + dy) for dx, dy in ((px - 0.5, py - 0.8) for px, py in hand_points(1.9))]
    return make_hand(pts, 0.9, aspect=1.0)


def test_hands_go_to_the_nearest_wrist_and_its_side():
    a, b = body(0.3), body(0.7)
    attach_hands([a, b], [(hand_at(0.21, 0.6), "l"), (hand_at(0.79, 0.61), "r")], aspect=1.0)
    assert set(a.hands) == {"r"} and set(b.hands) == {"l"}  # vince il polso della pose, non la handedness
    assert a.hands["r"].values["open"] > 0.9 and "index_tip" in a.hands["r"].points


def test_hand_without_wrist_uses_handedness_and_far_hands_are_dropped():
    p = body(0.3)
    del p.points["wrist_l"]
    attach_hands([p], [(hand_at(0.45, 0.7), "l"), (hand_at(0.95, 0.05), "r")], aspect=1.0, max_wrist=0.05)
    assert set(p.hands) == {"l"}


def rot(axis: str, deg: float) -> np.ndarray:
    c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    r = {"x": [[1, 0, 0], [0, c, -s], [0, s, c]], "y": [[c, 0, s], [0, 1, 0], [-s, 0, c]],
         "z": [[c, -s, 0], [s, c, 0], [0, 0, 1]]}[axis]
    m = np.eye(4)
    m[:3, :3] = r
    return m


def test_head_angle_conventions():
    """Convenzioni del protocollo, nella vista a specchio del gioco (verificate su un
    ritratto vero ruotato e specchiato): la faccia che punta verso +X della camera (la
    sinistra della persona) è girata a sinistra sullo schermo; verso +Y (in su) guarda in
    su; una rotazione antioraria nella camera è un'inclinazione a destra sullo schermo."""
    assert head_angles(rot("y", 20))["yaw"] == pytest.approx(-20)
    assert head_angles(rot("x", -15))["pitch"] == pytest.approx(15)  # (0,0,1) → (0,+s,c): in su
    assert head_angles(rot("z", 10))["roll"] == pytest.approx(10)
    front = head_angles(np.eye(4))
    assert all(abs(v) < 1e-9 for v in front.values())


def test_face_values_from_blendshapes():
    b = [SimpleNamespace(category_name=n, score=s) for n, s in
         (("jawOpen", 0.8), ("mouthSmileLeft", 0.2), ("mouthSmileRight", 0.4), ("eyeBlinkLeft", 1.0),
          ("eyeBlinkRight", 0.0), ("browInnerUp", 0.5))]
    v = face_values(b)
    assert v == pytest.approx({"mouth_open": 0.8, "smile": 0.3, "blink": 0.5, "brows_up": 0.5})


def test_faces_go_to_the_nearest_nose():
    a, b = body(0.3), body(0.7)
    f1, f2 = Face(Point(0.69, 0.31), {"yaw": 5.0}), Face(Point(0.31, 0.3), {"yaw": -5.0})
    attach_faces([a, b], [f1, f2], aspect=1.0)
    assert a.face is f2 and b.face is f1
    lonely = Face(Point(0.5, 0.95))
    c = body(0.1)
    attach_faces([c], [lonely], aspect=1.0)
    assert c.face is None


class Source:
    def __init__(self, n: int) -> None:
        self.n, self.i = n, 0

    def read(self):
        if self.i >= self.n:
            return None
        self.i += 1
        return frame(self.i / 30, self.i)

    def close(self) -> None:
        pass


class Skeleton(Detector):
    provides = ("pose", "effectors")

    def process(self, f, result) -> None:
        result.persons.append(body(0.5))


class FakeHands(Detector):
    provides = ("hands",)

    def __init__(self, params) -> None:
        super().__init__(params)
        self.calls = 0

    def process(self, f, result) -> None:
        self.calls += 1


def test_on_demand_detector_runs_only_when_the_game_asks():
    hands = FakeHands({"on_demand": True})
    proj = CameraProjection(mirror=False)
    pipe = Pipeline(Source(30), [Skeleton({}), hands], proj, IdentityResolver({"max_players": 2}, proj), [])
    assert "hands" in pipe.capabilities  # annunciata comunque: il menu non la segnala mancante
    for _ in range(3):
        pipe.step()
    assert hands.calls == 0
    pipe.apply_session({"max_players": 1, "requires": ["effectors"], "optional": ["hands"], "game": "g"})
    for _ in range(3):
        pipe.step()
    assert hands.calls == 3
    pipe.apply_session({"max_players": 1, "game": "launcher"})  # tornati al menu: spento
    for _ in range(3):
        pipe.step()
    assert hands.calls == 3
    always = FakeHands({})
    assert always.wanted(set())


models = pytest.mark.skipif(
    not ((MODELS_DIR / "hand_landmarker.task").exists() and (MODELS_DIR / "face_landmarker.task").exists()),
    reason="modelli di mani e faccia non scaricati",
)


@models
def test_real_hand_and_face_models_run_on_empty_frames():
    from tracker.detectors import DETECTORS

    for name in ("hands", "face"):
        det = DETECTORS.get(name)({"on_demand": True})
        try:
            for i in range(2):
                r = FrameResult(Frame(np.full((240, 320, 3), 40, dtype=np.uint8), i / 30, i))
                r.persons = [body(0.5)]
                det.process(r.frame, r)
                assert not r.persons[0].hands and r.persons[0].face is None
            det.apply_session({"max_players": 1})  # ricreato al frame dopo
            r = FrameResult(Frame(np.full((240, 320, 3), 40, dtype=np.uint8), 1.0, 5))
            det.process(r.frame, r)
        finally:
            det.close()
