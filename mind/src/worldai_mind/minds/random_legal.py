from __future__ import annotations

import random
from typing import Any

from ..protocol import Decide, IntentBody, Usage
from .base import Mind


def sample_args(schema: dict[str, Any], rng: random.Random) -> dict[str, Any]:
    """Fill required args from enums, numeric ranges and defaults. Enough for tests and baselines."""
    out: dict[str, Any] = {}
    props: dict[str, Any] = schema.get("properties", {})
    for name in schema.get("required", list(props)):
        p = props.get(name, {})
        if "enum" in p:
            out[name] = rng.choice(p["enum"])
        elif "default" in p:
            out[name] = p["default"]
        elif p.get("type") in ("number", "integer"):
            lo, hi = p.get("minimum", 0), p.get("maximum", 1)
            out[name] = rng.randint(lo, hi) if p["type"] == "integer" else rng.uniform(lo, hi)
        elif p.get("type") == "boolean":
            out[name] = rng.random() < 0.5
        else:
            out[name] = ""
    return out


class RandomLegalMind(Mind):
    """Baseline with no model: picks a random offered action or behaviour with valid-looking args."""

    def __init__(self, actor_id: str, seed: int | None = None) -> None:
        super().__init__(actor_id)
        self.rng = random.Random(seed if seed is not None else actor_id)

    async def decide(self, request: Decide) -> tuple[IntentBody, Usage]:
        # A behaviour is as likely as an action; a running one is sometimes stopped.
        if request.running_behavior and self.rng.random() < 0.2:
            return IntentBody(action="", args={}, kind="directive", op="stop"), Usage()
        pool = [(s, False) for s in request.actions] + [(s, True) for s in request.behaviors]
        spec, is_behavior = self.rng.choice(pool)
        args = sample_args(spec.args, self.rng)
        if is_behavior:
            return IntentBody(action=spec.name, args=args, kind="directive", op="start"), Usage()
        return IntentBody(action=spec.name, args=args), Usage()
