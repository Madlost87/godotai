"""Rilevatore "face": MediaPipe Face Landmarker → posizione e orientamento della testa,
espressioni.

Valori (protocollo: face.<nome>), pensati per i giochi:
- "yaw": testa girata, in gradi; positivo = verso destra **sullo schermo** (vista a specchio)
- "pitch": positivo = testa in su;  "roll": positivo = testa inclinata verso destra sullo schermo
- "mouth_open", "smile", "blink", "brows_up": 0..1 (blendshapes di MediaPipe)
x, y del pacchetto = punta del naso. Ogni faccia va alla persona con il naso (della pose)
più vicino (o al centro della persona); le facce senza nessuna persona vicina non si mandano.
È "a richiesta" (config on_demand): gira solo per i giochi che chiedono "face"."""
from __future__ import annotations

import math
from typing import Any, Sequence

import cv2
import numpy as np

from ..models import ensure_model
from ..structs import Face, Frame, FrameResult, Person, Point
from .base import DETECTORS, Detector

NOSE_TIP = 1
# blendshape di MediaPipe → valore del protocollo (media se più di una)
BLENDSHAPES: dict[str, tuple[str, ...]] = {
    "mouth_open": ("jawOpen",),
    "smile": ("mouthSmileLeft", "mouthSmileRight"),
    "blink": ("eyeBlinkLeft", "eyeBlinkRight"),
    "brows_up": ("browInnerUp",),
}


def head_angles(matrix: Any) -> dict[str, float]:
    """yaw, pitch, roll (gradi, convenzioni della vista a specchio del gioco) dalla matrice
    di trasformazione della faccia di MediaPipe (4×4; asse X a destra dell'immagine, Y in
    su, Z verso la camera)."""
    r = np.asarray(matrix, dtype=np.float64).reshape(4, 4)[:3, :3]
    # Angoli di Eulero (Z·Y·X) della rotazione della faccia, nello spazio della camera.
    rx = math.degrees(math.atan2(r[2, 1], r[2, 2]))  # > 0: la faccia punta verso -Y (in giù)
    ry = math.degrees(math.atan2(-r[2, 0], math.hypot(r[2, 1], r[2, 2])))  # > 0: verso +X camera
    rz = math.degrees(math.atan2(r[1, 0], r[0, 0]))  # > 0: antioraria nell'immagine della camera
    # Vista a specchio del gioco: +X della camera è la sinistra della persona = sinistra
    # sullo schermo; una rotazione antioraria nella camera è oraria sullo schermo, cioè
    # testa inclinata verso destra. Segni verificati su un ritratto ruotato e specchiato.
    return {"yaw": -ry, "pitch": -rx, "roll": rz}


def face_values(blendshapes: Sequence[Any]) -> dict[str, float]:
    scores = {b.category_name: float(b.score) for b in blendshapes}
    out = {}
    for name, keys in BLENDSHAPES.items():
        vals = [scores[k] for k in keys if k in scores]
        if vals:
            out[name] = sum(vals) / len(vals)
    return out


def attach_faces(persons: list[Person], faces: list[Face], aspect: float = 4 / 3, max_dist: float = 0.15) -> None:
    pairs = []
    for fi, face in enumerate(faces):
        for pi, person in enumerate(persons):
            ref = person.points.get("nose") or person.reference()
            if ref is not None:
                pairs.append((math.hypot((face.center.x - ref.x) * aspect, face.center.y - ref.y), fi, pi))
    pairs.sort()
    used_f: set[int] = set()
    used_p: set[int] = set()
    for dd, fi, pi in pairs:
        if dd > max_dist:
            break
        if fi in used_f or pi in used_p:
            continue
        used_f.add(fi)
        used_p.add(pi)
        persons[pi].face = faces[fi]


@DETECTORS.register("face")
class FaceDetector(Detector):
    accepts = ("image",)
    provides = ("face",)

    def __init__(self, params: dict[str, Any]) -> None:
        super().__init__(params)
        self.num_faces = int(params.get("num_faces", 2))
        self._landmarker: Any = None
        self._last_ts = -1

    def _create(self) -> Any:
        import mediapipe as mp
        from mediapipe.tasks.python import BaseOptions, vision

        self._mp = mp
        options = vision.FaceLandmarkerOptions(
            base_options=BaseOptions(model_asset_path=str(ensure_model("face_landmarker"))),
            running_mode=vision.RunningMode.VIDEO,
            num_faces=self.num_faces,
            output_face_blendshapes=True,
            output_facial_transformation_matrixes=True,
            min_face_detection_confidence=float(self.params.get("min_detection_confidence", 0.5)),
            min_face_presence_confidence=float(self.params.get("min_presence_confidence", 0.5)),
            min_tracking_confidence=float(self.params.get("min_tracking_confidence", 0.5)),
        )
        return vision.FaceLandmarker.create_from_options(options)

    def apply_session(self, session: dict[str, Any]) -> None:
        n = session.get("max_players")
        if isinstance(n, int) and n != self.num_faces:
            self.num_faces = n
            if self._landmarker is not None:
                self._landmarker.close()
                self._landmarker = None

    def detect_faces(self, img: np.ndarray, t: float) -> list[Face]:
        if self._landmarker is None:
            self._landmarker = self._create()
        image = self._mp.Image(image_format=self._mp.ImageFormat.SRGB, data=cv2.cvtColor(img, cv2.COLOR_BGR2RGB))
        ts = max(int(t * 1000), self._last_ts + 1)
        self._last_ts = ts
        out = self._landmarker.detect_for_video(image, ts)
        faces = []
        for i, lms in enumerate(out.face_landmarks):
            values: dict[str, float] = {}
            if i < len(out.facial_transformation_matrixes):
                values.update(head_angles(out.facial_transformation_matrixes[i]))
            if i < len(out.face_blendshapes):
                values.update(face_values(out.face_blendshapes[i]))
            nose = lms[NOSE_TIP]
            faces.append(Face(Point(nose.x, nose.y, 1.0), values))
        return faces

    def process(self, frame: Frame, result: FrameResult) -> None:
        h, w = frame.image.shape[:2]
        attach_faces(result.persons, self.detect_faces(frame.image, frame.t), w / h)

    def close(self) -> None:
        if self._landmarker is not None:
            self._landmarker.close()
