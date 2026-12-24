"""Minds turn a decision request into an intent. Register new kinds in REGISTRY."""

from .base import Mind
from .llm import LLMMind
from .random_legal import RandomLegalMind

REGISTRY: dict[str, type[Mind]] = {
    "random_legal": RandomLegalMind,
    "llm": LLMMind,
}

__all__ = ["Mind", "REGISTRY", "LLMMind", "RandomLegalMind"]
