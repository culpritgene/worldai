"""LLM mind ("system 2"): one Claude call per decision.

The model sees the observation and is offered the game's actions and the body's
behaviours as tools. It decides rarely and at a high level; the behaviour it
starts ("system 1") then acts every tick inside the engine and reports back.
Each decision is a fresh single-turn call: memory is a short journal of this
mind's own past decisions plus the events the engine puts in the observation.
The model's private reasoning is logged here and never sent to the game.

    WAI_MODEL    model id (default claude-opus-5-5)
    WAI_EFFORT   low | medium | high | xhigh | max (default low: decisions are small and latency matters)
"""

from __future__ import annotations

import copy
import json
import logging
import os
from typing import Any

from ..protocol import ActionSpec, Decide, IntentBody, Limits, Usage
from .base import Mind, pictures

log = logging.getLogger("worldai.mind.llm")

DEFAULT_MODEL = "claude-opus-5-5"
JOURNAL_LINES = 12
ADJUST_TOOL = "adjust_behavior"
STOP_TOOL = "stop_behavior"

# USD per million tokens: (input, output, cache read). Unknown models cost 0 in the ledger.
PRICES: dict[str, tuple[float, float, float]] = {
    "claude-fable-5-2": (8.0, 40.0, 0.20),
    "claude-opus-5-5": (4.0, 20.0, 0.20),
    "claude-sonnet-5-5": (2.0, 10.0, 0.10),
    "claude-haiku-5-5": (0.10, 0.50, 0.01),
}

SYSTEM = """You are the mind of one character in a 3D game world. You think slowly and rarely; \
your body acts quickly on its own.

How you act:
- Behaviours are routines your body runs by itself every tick (walking a path, walking up to \
something and using it). Start one with its tool. Only one runs at a time: starting another \
replaces it. You are woken again when it finishes, fails or is interrupted, and the reason is in \
the events list. A failure is information: read the reason and change plan.
- Actions happen at once and are only offered when they are possible right now.
- Prefer one behaviour that does the whole next step over several small moves.

Every time you are asked, call exactly one tool. Do not answer with text alone. Optional fields \
on every tool: `say` is a short line your character speaks aloud for others to hear; \
`check_back_in_s` asks to be woken after that many seconds even if nothing happens."""

_COMMON = {
    "say": {"type": "string", "description": "Optional short line to speak aloud."},
    "check_back_in_s": {"type": "number", "exclusiveMinimum": 0, "description": "Optional: wake me after this many seconds even if nothing happens."},
}
_LIMITS = {
    "type": "object",
    "description": "Optional bounds; the behaviour fails with a report when one is hit.",
    "properties": {
        "timeout_s": {"type": "number", "exclusiveMinimum": 0},
        "max_distance_m": {"type": "number", "exclusiveMinimum": 0},
    },
}


def build_tools(request: Decide) -> list[dict[str, Any]]:
    """Actions and behaviours as tool definitions. Behaviours also take `limits`;
    adjust and stop are offered only while a behaviour runs."""

    def tool(spec: ActionSpec, extra: dict[str, Any]) -> dict[str, Any]:
        schema = copy.deepcopy(spec.args) or {}
        schema.setdefault("type", "object")
        schema["properties"] = {**schema.get("properties", {}), **extra, **_COMMON}
        return {"name": spec.name, "description": spec.description, "input_schema": schema}

    tools = [tool(s, {"limits": _LIMITS}) for s in request.behaviors]
    tools += [tool(s, {}) for s in request.actions]
    if request.running_behavior:
        empty = ActionSpec(name="", description="", args={"type": "object", "properties": {}})
        adjust = tool(empty, {"params": {"type": "object", "description": "Parameters to change, e.g. {\"speed\": 1.5}."}})
        adjust.update(name=ADJUST_TOOL, description=f"Change parameters of the running behaviour ({request.running_behavior}) without restarting it.")
        adjust["input_schema"]["required"] = ["params"]
        stop = tool(empty, {})
        stop.update(name=STOP_TOOL, description=f"Stop the running behaviour ({request.running_behavior}).")
        tools += [adjust, stop]
    return tools


def to_intent(name: str, tool_input: dict[str, Any], request: Decide) -> IntentBody:
    """Turn the model's tool call into an intent. The engine validates it; this only shapes it."""
    args = dict(tool_input)
    say = args.pop("say", None)
    wake = args.pop("check_back_in_s", None)
    common: dict[str, Any] = {}
    if isinstance(say, str) and say.strip():
        common["speech"] = say.strip()[:280]
    if isinstance(wake, (int, float)) and not isinstance(wake, bool) and wake > 0:
        common["wake_after_ms"] = int(wake * 1000)
    if name == STOP_TOOL:
        return IntentBody(action="", args={}, kind="directive", op="stop", **common)
    if name == ADJUST_TOOL:
        params = args.get("params")
        return IntentBody(action="", args=params if isinstance(params, dict) else {}, kind="directive", op="adjust", **common)
    if any(b.name == name for b in request.behaviors):
        raw = args.pop("limits", None)
        limits = None
        if isinstance(raw, dict):
            kept = {k: v for k, v in raw.items() if k in Limits.model_fields and isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0}
            limits = Limits(**kept) if kept else None
        return IntentBody(action=name, args=args, kind="directive", op="start", limits=limits, **common)
    return IntentBody(action=name, args=args, **common)


def render_observation(request: Decide, journal: list[str]) -> str:
    """Typed observation parts as plain text for the model. Unknown part types are shown as JSON."""
    out: list[str] = []
    for part in request.observation.get("parts", [{"type": "facts", "facts": request.observation}]):
        kind = part.get("type")
        if kind == "text":
            out.append(str(part.get("text", "")))
        elif kind == "facts":
            out.append("What you perceive:\n" + json.dumps(part.get("facts"), indent=1, sort_keys=True))
        elif kind == "events":
            events = part.get("events") or []
            lines = "\n".join("- " + json.dumps(e, sort_keys=True) for e in events) or "- nothing"
            out.append("Since you last decided:\n" + lines)
        elif kind == "image":
            out.append("The attached picture is what you see now. " + str(part.get("caption", "")))
        else:
            out.append(json.dumps(part, sort_keys=True))
    out.append("Your body is running: " + (request.running_behavior or "nothing (idle)"))
    if journal:
        out.append("Your earlier decisions, oldest first:\n" + "\n".join(journal[-JOURNAL_LINES:]))
    out.append("Decide what to do now by calling one tool.")
    return "\n\n".join(out)


class LLMMind(Mind):
    def __init__(self, actor_id: str, client: Any = None, model: str | None = None) -> None:
        super().__init__(actor_id)
        self._client = client
        self.model = model or os.environ.get("WAI_MODEL", DEFAULT_MODEL)
        self.effort = os.environ.get("WAI_EFFORT", "low")
        self.journal: list[str] = []

    def perceive(self, events: list[dict[str, Any]]) -> None:
        pass  # what matters arrives in each observation; nothing to store

    def client(self) -> Any:
        if self._client is None:
            from anthropic import AsyncAnthropic  # imported late so the service runs without the SDK configured

            self._client = AsyncAnthropic()
        return self._client

    async def decide(self, request: Decide) -> tuple[IntentBody, Usage]:
        response = await self.client().beta.messages.create(
            model=self.model,
            max_tokens=(request.budget.max_output_tokens if request.budget and request.budget.max_output_tokens else 4000),
            system=[{"type": "text", "text": SYSTEM, "cache_control": {"type": "ephemeral"}}],
            tools=build_tools(request),
            tool_choice={"type": "auto"},
            output_config={"effort": self.effort},
            # If the model declines, the API retries on a fallback model in the same call.
            betas=["server-side-fallback-2026-07-01"],
            fallbacks="default",
            messages=[{"role": "user", "content": [*pictures(request), {"type": "text", "text": render_observation(request, self.journal)}]}],
        )
        usage = _usage(self.model, response.usage)
        thought = " ".join(b.text for b in response.content if b.type == "text").strip()
        call = next((b for b in response.content if b.type == "tool_use"), None)
        if call is None:
            # Refusal, or text with no tool call. Keep the body's behaviour going if the game allows waiting.
            log.warning("%s: no tool call (stop_reason=%s) %s", self.actor_id, response.stop_reason, thought)
            if any(a.name == "wait" for a in request.actions):
                return IntentBody(action="wait", args={}), usage
            raise RuntimeError(f"model made no tool call (stop_reason={response.stop_reason})")
        intent = to_intent(call.name, dict(call.input), request)
        log.info("%s: %s %s | %s", self.actor_id, call.name, json.dumps(call.input, sort_keys=True), thought)
        self.journal.append(f"- {call.name} {json.dumps(call.input, sort_keys=True)}")
        return intent, usage


def _usage(model: str, u: Any) -> Usage:
    read = getattr(u, "cache_read_input_tokens", 0) or 0
    written = getattr(u, "cache_creation_input_tokens", 0) or 0
    p_in, p_out, p_read = PRICES.get(model, (0.0, 0.0, 0.0))
    cost = (u.input_tokens * p_in + written * p_in * 1.25 + read * p_read + u.output_tokens * p_out) / 1_000_000
    return Usage(input_tokens=u.input_tokens + read + written, output_tokens=u.output_tokens, cost_usd=cost)
