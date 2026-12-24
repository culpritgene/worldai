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


class IntentBody(_Msg):
    action: str
    args: dict[str, Any]
    speech: str | None = None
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
    Union[Hello, HelloOk, Decide, Intent, Perceive, Cancel, Error, Ping, Pong],
    Field(discriminator="type"),
]
_adapter: TypeAdapter[Message] = TypeAdapter(Message)


def parse(text: str | bytes) -> Message:
    return _adapter.validate_json(text)


def dump(msg: _Msg) -> str:
    return msg.model_dump_json(exclude_none=True)
