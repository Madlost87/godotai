"""Rilevatore "hands": MediaPipe Hand Landmarker (21 punti per mano) → dettaglio delle mani.

Per ogni mano manda alcuni punti (polso e punte delle dita) e due valori:
- "open": 0 = pugno, 1 = mano aperta (quanto le punte sono lontane dal polso, in
  rapporto al palmo: non dipende dalla distanza dalla camera);
- "pinch": 1 = pollice e indice che si toccano.
Ogni mano va alla persona con il polso (della pose) più vicino, che ne decide anche il lato
(l/r della persona). Senza polso vicino: la persona più vicina, lato dalla "handedness" di
MediaPipe. Le mani senza nessuna persona vicina non si mandano.
È "a richiesta" (config on_demand): gira solo per i giochi che chiedono "hands"; il modello
si carica alla prima richiesta."""
from __future__ import annotations

import math
from typing import Any, Sequence

import cv2

from ..models import ensure_model
from ..structs import Frame, FrameResult, Hand, Person, Point
from .base import DETECTORS, Detector

# Indice MediaPipe → nome nel protocollo (hands.<lato>.<nome>); in più "palm", centro del palmo
HAND_POINTS: dict[int, str] = {0: "wrist", 4: "thumb_tip", 8: "index_tip", 12: "middle_tip", 16: "ring_tip", 20: "pinky_tip"}
WRIST, THUMB_TIP, INDEX_TIP, MIDDLE_MCP = 0, 4, 8, 9
PALM = (0, 5, 9, 13, 17)  # polso e nocche: la loro media è il centro del palmo
FINGER_TIPS = (8, 12, 16, 20)
# punta–polso / palmo: ~1,0 col pugno chiuso, ~1,9 con la mano aperta
OPEN_CLOSED, OPEN_OPEN = 1.1, 1.8
# pollice–indice / palmo: sotto PINCH_TOUCH si toccano, sopra PINCH_APART sono lontani
PINCH_TOUCH, PINCH_APART = 0.2, 0.6


def _clamp01(v: float) -> float:
    return min(max(v, 0.0), 1.0)


def hand_values(pts: Sequence[tuple[float, float]], aspect: float = 4 / 3) -> dict[str, float]:
    """open e pinch da 21 punti (x, y normalizzati sull'immagine)."""
    def d(a: int, b: int) -> float:
        return math.hypot((pts[a][0] - pts[b][0]) * aspect, pts[a][1] - pts[b][1])

    palm = d(WRIST, MIDDLE_MCP)
    if palm <= 1e-6:
        return {}
    ext = sum(d(t, WRIST) for t in FINGER_TIPS) / len(FINGER_TIPS) / palm
    pinch = d(THUMB_TIP, INDEX_TIP) / palm
    return {
        "open": _clamp01((ext - OPEN_CLOSED) / (OPEN_OPEN - OPEN_CLOSED)),
        "pinch": _clamp01(1.0 - (pinch - PINCH_TOUCH) / (PINCH_APART - PINCH_TOUCH)),
    }


def make_hand(pts: Sequence[tuple[float, float]], score: float, aspect: float = 4 / 3) -> Hand:
    points = {name: Point(pts[i][0], pts[i][1], score) for i, name in HAND_POINTS.items()}
    points["palm"] = Point(sum(pts[i][0] for i in PALM) / len(PALM), sum(pts[i][1] for i in PALM) / len(PALM), score)
    return Hand(points, hand_values(pts, aspect))


def attach_hands(persons: list[Person], hands: list[tuple[Hand, str]], aspect: float = 4 / 3,
                 max_wrist: float = 0.15, max_body: float = 0.6, standalone: bool = False) -> None:
    """Dà ogni mano (con la sua handedness "l"/"r" della persona) alla persona giusta.
    Con standalone (modalità tavolo: camera dall'alto, niente scheletro) ogni mano rimasta
    senza persona diventa una "persona" a sé, con l'effettore "hand" al centro del palmo:
    l'identità la segue tra i frame e i giochi la usano come un punto che tocca."""
    def dist(a: Point, b: Point) -> float:
        return math.hypot((a.x - b.x) * aspect, a.y - b.y)

    pairs = []
    for hi, (hand, _) in enumerate(hands):
        w = hand.points["wrist"]
        for pi, person in enumerate(persons):
            for side in ("l", "r"):
                pw = person.points.get(f"wrist_{side}")
                if pw is not None:
                    pairs.append((dist(w, pw), hi, pi, side))
    pairs.sort()
    used_h: set[int] = set()
    used_slot: set[tuple[int, str]] = set()
    for dd, hi, pi, side in pairs:
        if dd > max_wrist:
            break
        if hi in used_h or (pi, side) in used_slot:
            continue
        used_h.add(hi)
        used_slot.add((pi, side))
        persons[pi].hands[side] = hands[hi][0]
    bodies = list(persons)  # solo le persone vere, non le mani "a sé" aggiunte qui sotto
    for hi, (hand, side) in enumerate(hands):  # senza polso vicino: persona più vicina
        if hi in used_h:
            continue
        best = None
        for pi, person in enumerate(bodies):
            ref = person.reference()
            if ref is not None and (pi, side) not in used_slot:
                dd = dist(hand.points["wrist"], ref)
                if dd <= max_body and (best is None or dd < best[0]):
                    best = (dd, pi)
        if best is not None:
            used_slot.add((best[1], side))
            persons[best[1]].hands[side] = hand
        elif standalone:
            alone = Person()
            alone.hands[side] = hand
            alone.effectors["hand"] = hand.points["palm"]
            persons.append(alone)


@DETECTORS.register("hands")
class HandsDetector(Detector):
    accepts = ("image",)
    provides = ("hands",)

    def __init__(self, params: dict[str, Any]) -> None:
        super().__init__(params)
        self.num_hands = int(params.get("num_hands", 2))
        self.standalone = bool(params.get("standalone", False))
        self._landmarker: Any = None
        self._last_ts = -1

    def _create(self) -> Any:
        import mediapipe as mp
        from mediapipe.tasks.python import BaseOptions, vision

        self._mp = mp
        options = vision.HandLandmarkerOptions(
            base_options=BaseOptions(model_asset_path=str(ensure_model("hand_landmarker"))),
            running_mode=vision.RunningMode.VIDEO,
            num_hands=self.num_hands,
            min_hand_detection_confidence=float(self.params.get("min_detection_confidence", 0.5)),
            min_hand_presence_confidence=float(self.params.get("min_presence_confidence", 0.5)),
            min_tracking_confidence=float(self.params.get("min_tracking_confidence", 0.5)),
        )
        return vision.HandLandmarker.create_from_options(options)

    def apply_session(self, session: dict[str, Any]) -> None:
        n = session.get("max_players")
        if isinstance(n, int) and n * 2 != self.num_hands:
            self.num_hands = n * 2
            if self._landmarker is not None:
                self._landmarker.close()
                self._landmarker = None  # ricreato al prossimo frame

    def process(self, frame: Frame, result: FrameResult) -> None:
        if self._landmarker is None:
            self._landmarker = self._create()
        img = frame.image
        h, w = img.shape[:2]
        image = self._mp.Image(image_format=self._mp.ImageFormat.SRGB, data=cv2.cvtColor(img, cv2.COLOR_BGR2RGB))
        ts = max(int(frame.t * 1000), self._last_ts + 1)
        self._last_ts = ts
        out = self._landmarker.detect_for_video(image, ts)
        hands = []
        for lms, handed in zip(out.hand_landmarks, out.handedness):
            pts = [(lm.x, lm.y) for lm in lms]
            cat = handed[0] if handed else None
            # MediaPipe dà la handedness come se l'immagine fosse a specchio (selfie): la
            # camera qui non lo è, quindi "Left" è la mano destra della persona.
            side = "r" if cat is not None and cat.category_name == "Left" else "l"
            hands.append((make_hand(pts, float(cat.score) if cat is not None else 1.0, w / h), side))
        attach_hands(result.persons, hands, w / h, standalone=self.standalone)

    def close(self) -> None:
        if self._landmarker is not None:
            self._landmarker.close()
