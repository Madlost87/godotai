"""Rilevatore "colors": marker colorati tenuti in mano (rosso, blu, giallo...), con OpenCV.

Per ogni colore (intervalli HSV in config, tarabili con `python -m tracker.tools.tune_colors`)
cerca la macchia più grande che sembra un marker:
- area tra min_area e max_area (frazione dell'immagine): niente puntini né pareti;
- abbastanza "piena" (area / cerchio che la contiene ≥ min_fill): niente strisce o bordi.
Lavora su un'immagine ridotta (work_width) per costare ~1 ms. Ogni marker va in
`result.markers`; l'identità (modalità "markers"/"mixed") lo associa allo scheletro con
il polso più vicino, o ne fa un giocatore da solo (docs/SPEC.md §5)."""
from __future__ import annotations

import math
from typing import Any

import cv2
import numpy as np

from ..structs import Frame, FrameResult, Marker
from .base import DETECTORS, Detector

HsvRange = tuple[tuple[int, int, int], tuple[int, int, int]]

# Intervalli HSV di OpenCV (H 0..180, S e V 0..255). Il rosso sta a cavallo dello zero.
DEFAULT_COLORS: dict[str, list[list[list[int]]]] = {
    "red": [[[0, 120, 80], [8, 255, 255]], [[170, 120, 80], [180, 255, 255]]],
    "blue": [[[100, 140, 60], [125, 255, 255]]],
    "yellow": [[[20, 120, 120], [34, 255, 255]]],
}


def parse_ranges(raw: Any) -> list[HsvRange]:
    """[[lo, hi], ...] con lo/hi = [h, s, v] → tuple; scarta le voci malformate."""
    out: list[HsvRange] = []
    for r in raw if isinstance(raw, list) else []:
        if (isinstance(r, list) and len(r) == 2 and all(isinstance(v, list) and len(v) == 3 for v in r)):
            lo, hi = r
            out.append((tuple(int(x) for x in lo), tuple(int(x) for x in hi)))  # type: ignore[arg-type]
    return out


def color_mask(hsv: np.ndarray, ranges: list[HsvRange]) -> np.ndarray:
    mask = np.zeros(hsv.shape[:2], np.uint8)
    for lo, hi in ranges:
        mask |= cv2.inRange(hsv, np.array(lo, np.uint8), np.array(hi, np.uint8))
    return mask


def find_blob(mask: np.ndarray, min_area: float, max_area: float, min_fill: float) -> tuple[float, float, float] | None:
    """Macchia più grande accettabile: (x, y, area) normalizzati, o None."""
    h, w = mask.shape[:2]
    total = float(w * h)
    contours, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    best: tuple[float, float, float] | None = None
    for c in contours:
        area = cv2.contourArea(c)
        frac = area / total
        if frac < min_area or frac > max_area:
            continue
        _, radius = cv2.minEnclosingCircle(c)
        if radius <= 0 or area / (math.pi * radius * radius) < min_fill:
            continue
        m = cv2.moments(c)
        if m["m00"] <= 0:
            continue
        if best is None or frac > best[2]:
            best = (m["m10"] / m["m00"] / w, m["m01"] / m["m00"] / h, frac)
    return best


@DETECTORS.register("colors")
class ColorMarkerDetector(Detector):
    accepts = ("image",)
    # Un marker è in mano: è anche un punto che tocca (in Godot sostituisce quella mano).
    provides = ("markers", "effectors")

    def __init__(self, params: dict[str, Any]) -> None:
        super().__init__(params)
        colors = params.get("colors") or DEFAULT_COLORS
        self.colors: dict[str, list[HsvRange]] = {
            name: rs for name, raw in colors.items() if (rs := parse_ranges(raw))
        }
        self.min_area = float(params.get("min_area", 0.0003))
        self.max_area = float(params.get("max_area", 0.05))
        self.min_fill = float(params.get("min_fill", 0.45))
        self.work_width = int(params.get("work_width", 320))
        self._kernel = np.ones((3, 3), np.uint8)

    def masks(self, image: np.ndarray) -> dict[str, np.ndarray]:
        """Maschera ripulita di ogni colore, sull'immagine ridotta (usata anche da tune_colors)."""
        h, w = image.shape[:2]
        if w > self.work_width:
            image = cv2.resize(image, (self.work_width, max(1, round(h * self.work_width / w))),
                               interpolation=cv2.INTER_AREA)
        hsv = cv2.cvtColor(cv2.GaussianBlur(image, (3, 3), 0), cv2.COLOR_BGR2HSV)
        out = {}
        for name, ranges in self.colors.items():
            m = color_mask(hsv, ranges)
            m = cv2.morphologyEx(m, cv2.MORPH_OPEN, self._kernel)
            out[name] = cv2.morphologyEx(m, cv2.MORPH_CLOSE, self._kernel)
        return out

    def detect(self, image: np.ndarray) -> list[Marker]:
        found = []
        for name, mask in self.masks(image).items():
            blob = find_blob(mask, self.min_area, self.max_area, self.min_fill)
            if blob is not None:
                found.append(Marker(name, blob[0], blob[1], blob[2]))
        return found

    def process(self, frame: Frame, result: FrameResult) -> None:
        result.markers.extend(self.detect(frame.image))
