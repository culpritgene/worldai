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
        # What the last decision was made of, for the decision log: the texts that
        # were sent, by part, and whatever the model reported. Never read back.
        self.trace: dict[str, Any] = {}

    def perceive(self, events: list[dict[str, Any]]) -> None:
        """The only way memory grows. Anything else a mind wants to keep must go
        back to the game as an intent's `note`, so it lands in the log and
        memory.rebuild() can reproduce it."""
        self.memory.extend(events)

    async def health(self) -> str:
        """Check that this mind can decide. Raise when it cannot. Returns a short detail."""
        return "no model needed"

    async def close(self) -> None:
        """Let go of whatever the mind holds open. It can go on deciding afterwards."""

    @classmethod
    def restore(cls, actor_id: str, log_events: list[dict[str, Any]], sees_all: bool = False) -> "Mind":
        from ..memory import rebuild

        mind = cls(actor_id)
        mind.perceive(rebuild(log_events, actor_id, sees_all))
        return mind

    @abstractmethod
    async def decide(self, request: Decide) -> tuple[IntentBody, Usage]: ...


def pictures(request: Decide) -> list[dict[str, Any]]:
    """The observation's pictures as Claude image blocks."""
    return [
        {"type": "image", "source": {"type": "base64", "media_type": p["media_type"], "data": p["data"]}}
        for p in request.observation.get("parts", [])
        if p.get("type") == "image"
    ]
