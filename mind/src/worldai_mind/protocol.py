"""Actor Protocol v1 message types. Source of truth: protocol/actor_protocol.schema.json."""

from __future__ import annotations

from typing import Annotated, Any, Literal, Union

from pydantic import BaseModel, ConfigDict, Field, TypeAdapter

VERSION = 1


class _Msg(BaseModel):
    model_config = ConfigDict(extra="forbid")


class ActionSpec(_Msg):
    name: str
    description: str
    args: dict[str, Any]
    power: Literal["none", "rules", "code"] | None = None


class Limits(_Msg):
    timeout_s: float | None = Field(default=None, gt=0)
    max_distance_m: float | None = Field(default=None, gt=0)


class IntentBody(_Msg):
    """kind "action": a game action. kind "directive": steer an in-engine behaviour;
    op start (action = behaviour name, args, limits), adjust (args) or stop."""

    action: str
    args: dict[str, Any]
    speech: str | None = None
    kind: Literal["action", "directive"] | None = None
    op: Literal["start", "adjust", "stop"] | None = None
    limits: Limits | None = None
    wake_after_ms: int | None = Field(default=None, ge=0)
    note: str | None = None


class Budget(_Msg):
    max_output_tokens: int | None = None
    max_tool_calls: int | None = None


class Usage(BaseModel):
    input_tokens: int = 0
    output_tokens: int = 0
    cost_usd: float = 0.0
    latency_ms: int = 0


class Hello(_Msg):
    type: Literal["hello"] = "hello"
    version: Literal[1]
    token: str
    match_id: str


class HelloOk(_Msg):
    type: Literal["hello_ok"] = "hello_ok"
    version: Literal[1] = VERSION
    minds: list[str] = []


class Decide(_Msg):
    type: Literal["decide"] = "decide"
    decision_id: str
    actor_id: str
    mind: str
    observation: dict[str, Any]
    actions: list[ActionSpec] = Field(min_length=1)
    deadline_ms: int
    budget: Budget | None = None
    behaviors: list[ActionSpec] = []
    running_behavior: str | None = None
    other_actions: list[ActionSpec] = []


class Intent(_Msg):
    type: Literal["intent"] = "intent"
    decision_id: str
    intent: IntentBody
    usage: Usage | None = None


class Perceive(_Msg):
    type: Literal["perceive"] = "perceive"
    actor_id: str
    events: list[dict[str, Any]]


class Cancel(_Msg):
    type: Literal["cancel"] = "cancel"
    decision_id: str


class Health(_Msg):
    """Is the mind behind this actor reachable? deep: make a minimal model call too."""

    type: Literal["health"] = "health"
    actor_id: str
    mind: str
    deep: bool


class HealthOk(_Msg):
    type: Literal["health_ok"] = "health_ok"
    actor_id: str
    deep: bool
    ok: bool
    detail: str


class Error(_Msg):
    type: Literal["error"] = "error"
    message: str
    decision_id: str | None = None


class Ping(_Msg):
    type: Literal["ping"] = "ping"
    t: int


class Pong(_Msg):
    type: Literal["pong"] = "pong"
    t: int


Message = Annotated[
    Union[Hello, HelloOk, Decide, Intent, Perceive, Cancel, Health, HealthOk, Ping, Pong, Error],
    Field(discriminator="type"),
]
_adapter: TypeAdapter[Message] = TypeAdapter(Message)


def parse(text: str | bytes) -> Message:
    return _adapter.validate_json(text)


def dump(msg: _Msg) -> str:
    return msg.model_dump_json(exclude_none=True)
