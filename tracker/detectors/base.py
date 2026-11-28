"""Interfaccia comune dei rilevatori."""
from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any

from ..registry import Registry
from ..structs import Frame, FrameResult


class Detector(ABC):
    """Un rilevatore legge il frame e arricchisce `result`: aggiunge persone (pose),
    o completa quelle esistenti (mani, faccia), o aggiunge marker (colori).
    I rilevatori girano nell'ordine di config.json."""

    # Tipi di Frame.data accettati ("*" = qualsiasi). Vedi FrameSource.produces.
    accepts: tuple[str, ...] = ("image",)
    # Capacità che il rilevatore fornisce ai giochi: "pose", "hands", "face",
    # "markers", "effectors". Finiscono nel campo "caps" dei pacchetti.
    provides: tuple[str, ...] = ()

    def __init__(self, params: dict[str, Any]) -> None:
        self.params = params
        # A richiesta: gira solo se il gioco aperto chiede (requires/optional in game.json)
        # una delle capacità che fornisce. Per i rilevatori costosi (mani, faccia).
        self.on_demand = bool(params.get("on_demand", False))

    def wanted(self, requested: set[str]) -> bool:
        """Deve girare, date le capacità chieste dal gioco?"""
        return not self.on_demand or any(c in requested for c in self.provides)

    @abstractmethod
    def process(self, frame: Frame, result: FrameResult) -> None: ...

    def apply_session(self, session: dict[str, Any]) -> None:
        """Il gioco ha chiesto una nuova sessione (es. {"max_players": 1}): adattati se serve."""

    def close(self) -> None:
        pass


DETECTORS: Registry[type[Detector]] = Registry("rilevatore")
