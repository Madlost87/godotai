"""Taratura dei colori dei marker sulla camera vera, con la luce (e il proiettore) della stanza.
Uso: tracker/.venv/bin/python -m tracker.tools.tune_colors [--config file] [--device N]

Nella finestra:
  1 / 2 / 3   scegli il colore da tarare (rosso, blu, giallo)
  clic        sul marker: il colore si tara su quel punto (media di un quadratino)
  + / -       tolleranza della tinta più larga / più stretta
  d           torna ai colori di default per quel colore
  s           salva in tracker/config.json (detectors.colors.colors)
  q / Esc     esci
A destra la maschera del colore scelto: il marker deve essere bianco pieno e il resto nero.
I marker trovati sono cerchiati nell'immagine."""
from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path
from typing import Any

import numpy as np

COLOR_KEYS = {ord("1"): "red", ord("2"): "blue", ord("3"): "yellow"}
DRAW_BGR = {"red": (60, 60, 255), "blue": (255, 120, 60), "yellow": (40, 230, 255)}


def ranges_from_sample(hsv_pixels: np.ndarray, hue_tol: int = 10) -> list[list[list[int]]]:
    """Intervalli HSV (OpenCV: H 0..180) attorno ai pixel campionati. La tinta è circolare:
    media sul cerchio, e se l'intervallo passa lo zero (il rosso) diventa due intervalli."""
    px = np.asarray(hsv_pixels, dtype=np.float64).reshape(-1, 3)
    ang = px[:, 0] * (2.0 * math.pi / 180.0)
    h = (math.degrees(math.atan2(np.sin(ang).mean(), np.cos(ang).mean())) / 2.0) % 180.0
    s = float(np.median(px[:, 1]))
    v = float(np.median(px[:, 2]))
    s_lo = int(max(s * 0.5, 70))
    v_lo = int(max(v * 0.4, 50))
    lo, hi = int(round(h - hue_tol)), int(round(h + hue_tol))
    if lo < 0:
        return [[[0, s_lo, v_lo], [hi, 255, 255]], [[180 + lo, s_lo, v_lo], [180, 255, 255]]]
    if hi > 180:
        return [[[lo, s_lo, v_lo], [180, 255, 255]], [[0, s_lo, v_lo], [hi - 180, 255, 255]]]
    return [[[lo, s_lo, v_lo], [hi, 255, 255]]]


def save_colors(path: Path, colors: dict[str, Any]) -> None:
    """Scrive i colori in config.json (detectors.colors.colors), lasciando il resto com'è."""
    data: dict[str, Any] = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
    data.setdefault("detectors", {}).setdefault("colors", {})["colors"] = colors
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def main(argv: list[str] | None = None) -> int:
    import cv2

    from ..config import DEFAULT_CONFIG_PATH, load_config
    from ..detectors.colors import DEFAULT_COLORS, ColorMarkerDetector
    from ..sources import SOURCES

    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--config", type=Path, default=DEFAULT_CONFIG_PATH)
    ap.add_argument("--device", help="camera: indice /dev/videoN o 'auto'")
    args = ap.parse_args(argv)
    print(__doc__)
    cfg = load_config(args.config)
    if args.device is not None:
        cfg["source"]["device"] = args.device
    params = dict(cfg["detectors"].get("colors", {}))
    colors: dict[str, Any] = {k: v for k, v in (params.get("colors") or DEFAULT_COLORS).items()}
    for k, v in DEFAULT_COLORS.items():
        colors.setdefault(k, v)
    source = SOURCES.get("camera")(cfg["source"])
    state: dict[str, Any] = {"color": "red", "tol": 10, "click": None, "samples": {}}
    win = "tune_colors"
    cv2.namedWindow(win)
    cv2.setMouseCallback(win, lambda ev, x, y, *_: state.update(click=(x, y)) if ev == cv2.EVENT_LBUTTONDOWN else None)
    try:
        while True:
            frame = source.read()
            if frame is None:
                break
            img = cv2.flip(frame.image, 1)  # a specchio, come si vede nel debug
            if state["click"] is not None:
                x, y = state["click"]
                state["click"] = None
                if x < img.shape[1]:  # clic sull'immagine, non sulla maschera
                    hsv = cv2.cvtColor(img, cv2.COLOR_BGR2HSV)
                    patch = hsv[max(y - 4, 0):y + 5, max(x - 4, 0):x + 5]
                    state["samples"][state["color"]] = patch.copy()
                    colors[state["color"]] = ranges_from_sample(patch, state["tol"])
                    print(f"{state['color']}: {colors[state['color']]}")
            det = ColorMarkerDetector({**params, "colors": colors})
            markers = det.detect(img)
            mask = det.masks(img)[state["color"]]
            h, w = img.shape[:2]
            view = img.copy()
            for m in markers:
                r = max(int(math.sqrt(m.area * w * h / math.pi)), 6)
                cv2.circle(view, (int(m.x * w), int(m.y * h)), r + 6, DRAW_BGR.get(m.color, (255, 255, 255)), 3)
                cv2.putText(view, m.color, (int(m.x * w) + r + 8, int(m.y * h)), cv2.FONT_HERSHEY_SIMPLEX, 0.7,
                            DRAW_BGR.get(m.color, (255, 255, 255)), 2)
            text = f"colore: {state['color']} (1/2/3)  tolleranza: {state['tol']} (+/-)  clic = tara  s = salva  q = esci"
            cv2.putText(view, text, (10, 24), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (0, 0, 0), 4)
            cv2.putText(view, text, (10, 24), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 255, 255), 1)
            mask_big = cv2.cvtColor(cv2.resize(mask, (w // 2, h // 2), interpolation=cv2.INTER_NEAREST),
                                    cv2.COLOR_GRAY2BGR)
            side = np.zeros((h, w // 2, 3), np.uint8)
            side[: mask_big.shape[0], : mask_big.shape[1]] = mask_big
            cv2.imshow(win, np.hstack([view, side]))
            key = cv2.waitKey(1) & 0xFF
            if key in (ord("q"), 27):
                break
            if key in COLOR_KEYS:
                state["color"] = COLOR_KEYS[key]
            elif key in (ord("+"), ord("=")):
                state["tol"] = min(state["tol"] + 2, 40)
            elif key == ord("-"):
                state["tol"] = max(state["tol"] - 2, 2)
            elif key == ord("d"):
                colors[state["color"]] = DEFAULT_COLORS[state["color"]]
            elif key == ord("s"):
                save_colors(args.config, colors)
                print(f"salvato in {args.config}")
            if key in (ord("+"), ord("="), ord("-")) and state["color"] in state["samples"]:
                colors[state["color"]] = ranges_from_sample(state["samples"][state["color"]], state["tol"])
    finally:
        source.close()
        cv2.destroyAllWindows()
    return 0


if __name__ == "__main__":
    sys.exit(main())
