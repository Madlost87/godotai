"""Modalità tavolo (--table): camera dall'alto, ogni mano è un giocatore con un punto che tocca."""
import copy

import numpy as np

from tracker.config import DEFAULTS, apply_table_mode
from tracker.detectors.base import Detector
from tracker.detectors.hands import attach_hands, make_hand
from tracker.identity import IdentityResolver
from tracker.pipeline import Pipeline
from tracker.projection import CameraProjection
from tracker.structs import Frame, Person, Point


def hand_at(x: float, y: float):
    pts = [(x, y)] * 21
    for i, (dx, dy) in {5: (-0.02, -0.06), 9: (0.0, -0.065), 13: (0.02, -0.06), 17: (0.035, -0.05),
                        8: (-0.02, -0.15), 12: (0.0, -0.16), 16: (0.02, -0.15), 20: (0.04, -0.12), 4: (-0.06, -0.06)}.items():
        pts[i] = (x + dx, y + dy)
    return make_hand(pts, 0.9, aspect=1.0)


def test_standalone_hands_become_touch_points():
    persons: list[Person] = []
    attach_hands(persons, [(hand_at(0.3, 0.6), "r"), (hand_at(0.7, 0.5), "l")], aspect=1.0, standalone=True)
    assert len(persons) == 2
    palm = persons[0].effectors["hand"]
    assert abs(palm.x - 0.3) < 0.02 and 0.55 < palm.y < 0.6  # centro del palmo, sopra il polso
    assert "r" in persons[0].hands and persons[0].reference() is not None


def test_without_standalone_lonely_hands_are_dropped_and_body_hands_attach():
    persons: list[Person] = []
    attach_hands(persons, [(hand_at(0.3, 0.6), "r")], aspect=1.0)
    assert persons == []
    body = Person(points={"wrist_r": Point(0.3, 0.6), "shoulder_c": Point(0.4, 0.3)})
    attach_hands([body], [(hand_at(0.3, 0.6), "r")], aspect=1.0, standalone=True)
    assert "r" in body.hands and not body.effectors


class Source:
    def __init__(self) -> None:
        self.i = 0

    def read(self):
        if self.i >= 20:
            return None
        self.i += 1
        return Frame(np.zeros((48, 64, 3), np.uint8), self.i / 30, self.i)

    def close(self) -> None:
        pass


class MovingHands(Detector):
    """Due mani che si muovono sul tavolo, trovate in ordine diverso a ogni frame."""
    provides = ("hands", "effectors")

    def process(self, f, result) -> None:
        a = (hand_at(0.2 + f.index * 0.01, 0.6), "r")
        b = (hand_at(0.8 - f.index * 0.01, 0.5), "l")
        attach_hands(result.persons, [a, b] if f.index % 2 else [b, a], aspect=1.0, standalone=True)


def test_hands_keep_their_id_while_moving():
    cfg = copy.deepcopy(DEFAULTS)
    apply_table_mode(cfg)
    proj = CameraProjection(mirror=False)
    ident = IdentityResolver(cfg["identity"], proj)
    seen = []

    def record(result, packet):
        seen.append({pl["id"]: pl["effectors"]["hand"][0] for pl in packet["players"]})

    pipe = Pipeline(Source(), [MovingHands({})], proj, ident, [])
    pipe.run(record)
    left_id = min(seen[0], key=lambda k: seen[0][k])
    assert all(min(s, key=lambda k: s[k]) == left_id for s in seen), "la mano a sinistra ha sempre lo stesso id"
    pipe.apply_session({"max_players": 2, "game": "torna_mamma"})
    assert ident.max_players == 4  # 2 bambine = 4 mani


def test_table_mode_config_and_option():
    from tracker.__main__ import parse_args

    cfg = copy.deepcopy(DEFAULTS)
    apply_table_mode(cfg)
    assert cfg["detectors"]["pose"]["enabled"] is False
    hands = cfg["detectors"]["hands"]
    assert hands["enabled"] and not hands["on_demand"] and hands["standalone"] and hands["num_hands"] >= 4
    assert cfg["identity"]["units_per_player"] == 2 and cfg["identity"]["assign"] == "arrival"
    assert cfg["projection"]["uncalibrated"] == "mirror"
    assert parse_args(["--table"]).table
