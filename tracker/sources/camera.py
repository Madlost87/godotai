"""Sorgente "camera": webcam V4L2 con un thread dedicato che tiene solo l'ultimo frame."""
from __future__ import annotations

import logging
import shutil
import subprocess
import threading
import time
from pathlib import Path
from typing import Any

import cv2

from ..structs import Frame
from .base import SOURCES, FrameSource

log = logging.getLogger(__name__)


def list_cameras(max_index: int = 10) -> list[dict[str, Any]]:
    """Nodi /dev/videoN che danno davvero immagini (le webcam UVC espongono anche un
    nodo di soli metadati, che qui viene escluso)."""
    found = []
    for i in range(max_index):
        if not Path(f"/dev/video{i}").exists():
            continue
        name_file = Path(f"/sys/class/video4linux/video{i}/name")
        name = name_file.read_text().strip() if name_file.exists() else "?"
        cap = cv2.VideoCapture(i, cv2.CAP_V4L2)
        ok = cap.isOpened() and cap.read()[0]
        cap.release()
        found.append({"index": i, "name": name, "capture": bool(ok)})
    return found


SYS_V4L = Path("/sys/class/video4linux")


def camera_name(raw: str) -> str:
    """"HP FHD Camera: HP FHD Camera" → "HP FHD Camera" (V4L2 ripete spesso il nome)."""
    a, sep, b = raw.partition(": ")
    return a if sep and a.strip() == b.strip() else raw.strip()


def list_cameras_fast(sys_dir: Path = SYS_V4L) -> list[dict[str, Any]]:
    """Camere collegate, senza aprirle (si può chiamare mentre una è in uso): i nodi
    /dev/videoN con "index" 0 in sysfs; gli altri (es. 1) sono nodi di soli metadati
    della stessa camera. Ogni voce: {"index": N, "name": "..."}."""
    out = []
    if not sys_dir.is_dir():
        return out
    for d in sorted(sys_dir.glob("video*"), key=lambda p: int(p.name[5:]) if p.name[5:].isdigit() else 999):
        if not d.name[5:].isdigit():
            continue
        idx_file = d / "index"
        if idx_file.exists() and idx_file.read_text().strip() not in ("", "0"):
            continue
        name_file = d / "name"
        out.append({"index": int(d.name[5:]), "name": camera_name(name_file.read_text()) if name_file.exists() else "?"})
    return out


def apply_v4l2_controls(device: str, controls: dict[str, Any]) -> None:
    """Imposta controlli della camera (esposizione, bilanciamento del bianco...) con v4l2-ctl."""
    if not controls:
        return
    if shutil.which("v4l2-ctl") is None:
        log.warning("v4l2-ctl non trovato: controlli della camera ignorati")
        return
    for key, value in controls.items():
        r = subprocess.run(["v4l2-ctl", "-d", device, "-c", f"{key}={value}"], capture_output=True, text=True)
        if r.returncode != 0:
            log.warning("controllo %s=%s non applicato: %s", key, value, r.stderr.strip())


@SOURCES.register("camera")
class CameraSource(FrameSource):
    def __init__(self, params: dict[str, Any]) -> None:
        super().__init__(params)
        device = params.get("device", "auto")
        if device == "auto":
            cams = [c for c in list_cameras() if c["capture"]]
            if not cams:
                raise RuntimeError("nessuna camera che dia immagini trovata in /dev/video*")
            index = cams[0]["index"]
            log.info("camera: /dev/video%d (%s)", index, cams[0]["name"])
        else:
            index = int(device)
        self.device_index = index
        self.device_name = next((c["name"] for c in list_cameras_fast() if c["index"] == index), f"/dev/video{index}")
        self._cap = cv2.VideoCapture(index, cv2.CAP_V4L2)
        if not self._cap.isOpened():
            raise RuntimeError(f"impossibile aprire /dev/video{index}")
        fourcc = params.get("fourcc")
        if fourcc:
            self._cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*fourcc))
        self._cap.set(cv2.CAP_PROP_FRAME_WIDTH, int(params.get("width", 1280)))
        self._cap.set(cv2.CAP_PROP_FRAME_HEIGHT, int(params.get("height", 720)))
        self._cap.set(cv2.CAP_PROP_FPS, int(params.get("fps", 30)))
        # 2 buffer: con 1 il driver perde frame (misurato: 20 fps invece di 30 sulla HP FHD).
        # La latenza non cresce perché il thread di cattura tiene solo l'ultimo frame.
        self._cap.set(cv2.CAP_PROP_BUFFERSIZE, int(params.get("buffers", 2)))
        apply_v4l2_controls(f"/dev/video{index}", params.get("controls", {}))

        self._cond = threading.Condition()
        self._latest: Frame | None = None
        self._index = 0
        self._running = True
        self._thread = threading.Thread(target=self._loop, name="camera", daemon=True)
        self._thread.start()

    def _loop(self) -> None:
        while self._running:
            ok, image = self._cap.read()
            t = time.monotonic()
            if not ok:
                time.sleep(0.01)
                continue
            with self._cond:
                self._latest = Frame(image, t, self._index)
                self._index += 1
                self._cond.notify_all()

    def read(self) -> Frame | None:
        with self._cond:
            if not self._cond.wait_for(lambda: self._latest is not None or not self._running, timeout=2.0):
                raise RuntimeError("la camera non manda frame da 2 s")
            frame, self._latest = self._latest, None
            return frame

    def close(self) -> None:
        self._running = False
        self._thread.join(timeout=1.0)
        self._cap.release()


