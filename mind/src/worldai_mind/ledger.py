"""Budget ledger: counts spend per actor and per match and refuses calls that
would go over. The runtime enforces time; this enforces tokens and money."""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass, field

from .protocol import Usage


@dataclass
class Limits:
    actor_tokens: int | None = None
    actor_cost_usd: float | None = None
    match_cost_usd: float | None = None


@dataclass
class Ledger:
    limits: Limits = field(default_factory=Limits)
    _tokens: dict[str, int] = field(default_factory=lambda: defaultdict(int))
    _cost: dict[str, float] = field(default_factory=lambda: defaultdict(float))

    def charge(self, actor_id: str, usage: Usage) -> None:
        self._tokens[actor_id] += usage.input_tokens + usage.output_tokens
        self._cost[actor_id] += usage.cost_usd

    def match_cost(self) -> float:
        return sum(self._cost.values())

    def refusal(self, actor_id: str) -> str | None:
        """Why this actor may not make another model call, or None if it may."""
        lim = self.limits
        if lim.actor_tokens is not None and self._tokens[actor_id] >= lim.actor_tokens:
            return f"actor {actor_id} used its {lim.actor_tokens} tokens"
        if lim.actor_cost_usd is not None and self._cost[actor_id] >= lim.actor_cost_usd:
            return f"actor {actor_id} spent its ${lim.actor_cost_usd:.2f}"
        if lim.match_cost_usd is not None and self.match_cost() >= lim.match_cost_usd:
            return f"match spent its ${lim.match_cost_usd:.2f}"
        return None
