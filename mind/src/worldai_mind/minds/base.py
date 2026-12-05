from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any

from ..protocol import Decide, IntentBody, Usage


class Mind(ABC):
    """One actor's mind. Lives as long as the actor; keeps its own memory.

    Planned components (Concordia style): persona, memory, beliefs, plan, and one
    acting component that calls a model with `request.actions` as tools.
    """

    def __init__(self, actor_id: str) -> None:
        self.actor_id = actor_id
        self.memory: list[dict[str, Any]] = []

    def perceive(self, events: list[dict[str, Any]]) -> None:
        self.memory.extend(events)

    @abstractmethod
    async def decide(self, request: Decide) -> tuple[IntentBody, Usage]: ...
