"""Assemblaggio ed esecuzione della pipeline:
sorgente → rilevatori → identità → stabilizzatore → mappatura → protocollo → uscite."""
from __future__ import annotations

import logging
import time
from typing import Any, Callable

from .sources import SOURCES, FrameSource
from .control import ControlChannel
from .detectors import DETECTORS, Detector
from .identity import IdentityResolver
from .projection import Projection, load_projection
from .protocol import build_packet, build_status
from .sinks import SINKS, Sink
from .stabilizer import Stabilizer
from .structs import FrameResult

log = logging.getLogger(__name__)

# Chiamata dopo ogni frame; restituire False ferma la pipeline.
ResultCallback = Callable[[FrameResult, dict[str, Any]], bool | None]


class Pipeline:
    def __init__(
        self,
        source: FrameSource,
        detectors: list[Detector],
        projection: Projection,
        identity: IdentityResolver,
        sinks: list[Sink],
        control: ControlChannel | None = None,
        stabilizer: Stabilizer | None = None,
        source_factory: Callable[[dict[str, Any]], FrameSource] | None = None,
        source_params: dict[str, Any] | None = None,
    ) -> None:
        self.source = source
        self.detectors = detectors
        self.projection = projection
        self.identity = identity
        self.sinks = sinks
        self.control = control
        self.stabilizer = stabilizer
        # Per cambiare camera al volo (messaggio "set_camera" dal pannello delle azioni).
        self.source_factory = source_factory
        self.source_params = dict(source_params or {})
        self.error = ""
        self._frame_size: tuple[int, int] | None = None
        self.status_interval = 1.0
        self._last_status = -1e9
        self.session: dict[str, Any] = {}
        # Capacità chieste dal gioco aperto (requires + optional): accendono i rilevatori
        # a richiesta. Le capacità annunciate restano tutte, così il menu non le segnala mancanti.
        self.requested: set[str] = set()
        self._running: dict[int, bool] = {}
        self.fps = 0.0
        self._last_t: float | None = None
        check_compatibility(source, detectors)
        # Capacità annunciate ai giochi (campo "caps" dei pacchetti).
        self.capabilities: list[str] = sorted({c for d in detectors for c in d.provides})

    def apply_session(self, session: dict[str, Any]) -> bool:
        """Richiesta del gioco (messaggio "session" sul canale di controllo), es.
        {"max_players": 1, "screen": [1152, 648]}. Restituisce True se qualcosa è cambiato."""
        changed = False
        scr = session.get("screen")
        if (isinstance(scr, list) and len(scr) == 2 and all(isinstance(v, (int, float)) for v in scr)
                and scr[0] > 0 and scr[1] > 0):
            aspect = float(scr[0]) / float(scr[1])
            if abs(aspect - self.projection.screen_aspect) > 1e-3:
                self.projection.set_screen_aspect(aspect)
                log.info("proporzioni dello schermo dal gioco: %.0f×%.0f (%.2f)", scr[0], scr[1], aspect)
                changed = True
        wants = {c for key in ("requires", "optional") if isinstance(session.get(key), list)
                 for c in session[key] if isinstance(c, str)}
        if wants != self.requested and ("requires" in session or "optional" in session or "game" in session):
            self.requested = wants
            changed = True
        if "max_players" not in session:
            return changed
        n = session.get("max_players")
        if isinstance(n, float) and n.is_integer():  # da Godot/JSON può arrivare come 1.0
            n = int(n)
        if isinstance(n, bool) or not isinstance(n, int) or not 1 <= n <= 8:
            log.warning("sessione ignorata: max_players non valido (%r)", n)
            return changed
        clean = {"max_players": n}
        if clean == self.session:
            return changed
        self.session = clean
        # Modalità tavolo: ogni mano è un "giocatore", quindi 1 persona = 2 mani.
        self.identity.set_max_players(n * self.identity.units_per_player)
        for det in self.detectors:
            det.apply_session(clean)
        log.info("sessione richiesta dal gioco: %d giocatore/i", n)
        return True

    def handle_control(self, msg: dict[str, Any]) -> None:
        if msg.get("type") == "session":
            self.apply_session(msg)
        elif msg.get("type") == "set_camera":
            dev = msg.get("device")
            if isinstance(dev, float) and dev.is_integer():
                dev = int(dev)
            if isinstance(dev, int) and not isinstance(dev, bool):
                self.switch_camera(dev)
            else:
                log.warning("set_camera ignorato: device non valido (%r)", dev)

    def switch_camera(self, index: int) -> bool:
        """Passa alla camera /dev/video<index> senza fermare il tracker. Se non si apre,
        riapre quella di prima e lo dice nello stato (campo "error")."""
        if self.source_factory is None or self.source_params.get("type", "camera") != "camera":
            self.error = "la sorgente attuale non è una camera"
            log.warning("set_camera ignorato: %s", self.error)
            return False
        if getattr(self.source, "device_index", None) == index:
            return True
        old_params = dict(self.source_params)
        self.source.close()  # la stessa camera non si può aprire due volte
        try:
            self.source = self.source_factory({**old_params, "device": index})
            self.source_params = {**old_params, "device": index}
            self.error = ""
            log.info("camera cambiata: /dev/video%d (%s)", index, getattr(self.source, "device_name", "?"))
            ok = True
        except Exception as e:  # noqa: BLE001 - qualsiasi errore di apertura: si torna indietro
            self.error = f"camera /dev/video{index} non disponibile: {e}"
            log.warning("%s; torno alla precedente", self.error)
            self.source = self.source_factory(old_params)
            ok = False
        self._last_status = -1e9  # stato subito aggiornato
        return ok

    def status(self) -> dict[str, Any]:
        from .sources.camera import list_cameras_fast

        is_camera = self.source_params.get("type", "camera") == "camera"
        return build_status(
            str(self.source_params.get("type", "camera")),
            getattr(self.source, "device_index", None),
            list_cameras_fast() if is_camera else [],
            self._frame_size,
            self.capabilities,
            [type(d).__name__ for d in self.detectors if self._running.get(id(d), True)],
            self.error,
        )

    def _maybe_send_status(self) -> None:
        now = time.monotonic()
        if now - self._last_status < self.status_interval:
            return
        self._last_status = now
        st = self.status()
        for sink in self.sinks:
            send = getattr(sink, "send_status", None)
            if send is not None:
                send(st)

    def step(self) -> tuple[FrameResult, dict[str, Any]] | None:
        if self.control is not None:
            for msg in self.control.poll():
                self.handle_control(msg)
        self._maybe_send_status()
        frame = self.source.read()
        if frame is None:
            return None
        result = FrameResult(frame)
        if frame.kind == "image":
            self._frame_size = frame.size
            self.projection.set_camera_size(*frame.size)
            if self.stabilizer is not None:
                self.stabilizer.set_camera_size(*frame.size)
        for det in self.detectors:
            wanted = getattr(det, "wanted", None)  # rilevatori minimali: girano sempre
            on = wanted(self.requested) if wanted is not None else True
            if self._running.get(id(det)) != on:
                self._running[id(det)] = on
                if getattr(det, "on_demand", False):
                    log.info("rilevatore %s %s", type(det).__name__, "acceso (chiesto dal gioco)" if on else "spento")
            if not on:
                continue
            t0 = time.perf_counter()
            det.process(frame, result)
            result.timings[type(det).__name__] = (time.perf_counter() - t0) * 1000
        self.identity.resolve(result)
        if self.stabilizer is not None:
            t0 = time.perf_counter()
            self.stabilizer.process(result)  # punti che non lampeggiano né saltano
            result.timings["Stabilizer"] = (time.perf_counter() - t0) * 1000
        self.projection.update(result)  # es. zone di gioco che seguono le persone
        self._update_fps(frame.t)
        packet = build_packet(result, self.projection, self.fps, self.capabilities)
        for sink in self.sinks:
            if hasattr(sink, "send_frame"):
                sink.send_frame(result, packet)  # uscite che vogliono anche i dati grezzi
            else:
                sink.send(packet)
        return result, packet

    def run(self, on_result: ResultCallback | None = None, max_frames: int = 0) -> int:
        n = 0
        while True:
            out = self.step()
            if out is None:
                break
            n += 1
            if on_result is not None and on_result(*out) is False:
                break
            if max_frames and n >= max_frames:
                break
        return n

    def _update_fps(self, t: float) -> None:
        if self._last_t is not None and t > self._last_t:
            inst = 1.0 / (t - self._last_t)
            self.fps = inst if self.fps == 0.0 else self.fps * 0.9 + inst * 0.1
        self._last_t = t

    def close(self) -> None:
        for det in self.detectors:
            det.close()
        for sink in self.sinks:
            sink.close()
        if self.control is not None:
            self.control.close()
        self.source.close()


def check_compatibility(source: Any, detectors: list[Detector]) -> None:
    """Errore chiaro se un rilevatore non sa leggere i dati della sorgente
    (es. la pose di MediaPipe con un LiDAR che produce scansioni)."""
    produces = getattr(source, "produces", "image")
    for det in detectors:
        if "*" not in det.accepts and produces not in det.accepts:
            raise ValueError(
                f"il rilevatore {type(det).__name__} accetta {list(det.accepts)}, "
                f"ma la sorgente {type(source).__name__} produce '{produces}'"
            )


def build_pipeline(cfg: dict[str, Any]) -> Pipeline:
    detectors: list[Detector] = []
    for name, params in cfg["detectors"].items():
        if params.get("enabled", True):
            detectors.append(DETECTORS.get(name)(params))
            log.info("rilevatore attivo: %s", name)
    if not detectors:
        log.warning("nessun rilevatore attivo")
    projection = load_projection(cfg["projection"])
    identity = IdentityResolver(cfg["identity"], projection)
    sinks = [SINKS.get(o.get("type", "udp"))(o) for o in cfg["outputs"]]
    src_cfg = cfg["source"]

    def make_source(params: dict[str, Any]) -> FrameSource:
        return SOURCES.get(params.get("type", "camera"))(params)

    source = make_source(src_cfg)
    control: ControlChannel | None = None
    try:
        control = ControlChannel(cfg["control"]["host"], int(cfg["control"]["port"]))
    except RuntimeError as e:
        log.warning("canale di controllo non disponibile: %s", e)
    stabilizer = Stabilizer(cfg.get("stabilizer", {}))
    return Pipeline(source, detectors, projection, identity, sinks, control, stabilizer, make_source, src_cfg)
