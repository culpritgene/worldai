"""Minds turn a decision request into an intent. Register new kinds in REGISTRY."""

from .base import Mind
from .claude_code import ClaudeCodeMind
from .llm import LLMMind
from .random_legal import RandomLegalMind

REGISTRY: dict[str, type[Mind]] = {
    "random_legal": RandomLegalMind,
    "llm": LLMMind,
    "claude_code": ClaudeCodeMind,
}


def make_mind(spec: str, actor_id: str) -> Mind:
    """`kind` or `kind:model`, e.g. "claude_code:opus"."""
    kind, _, model = spec.partition(":")
    cls = REGISTRY.get(kind)
    if cls is None:
        raise KeyError(f"unknown mind {kind!r}")
    if not model:
        return cls(actor_id)
    if kind == "random_legal":
        raise ValueError("random_legal takes no model")
    return cls(actor_id, model=model)


__all__ = ["Mind", "REGISTRY", "ClaudeCodeMind", "LLMMind", "RandomLegalMind", "make_mind"]
