"""LLM mind with a fake model client: tool building, tool call -> intent, fallbacks."""

import asyncio
from types import SimpleNamespace as NS

import pytest

from worldai_mind import protocol as p
from worldai_mind.minds.llm import ADJUST_TOOL, STOP_TOOL, LLMMind, build_tools, render_observation, to_intent

GO_TO = {"name": "go_to", "description": "Walk.", "args": {"type": "object", "properties": {"target": {"type": "string"}}}}
WAIT = {"name": "wait", "description": "Wait.", "args": {"type": "object", "properties": {}}}
OBS = {"parts": [{"type": "text", "text": "Reach the gem."}, {"type": "facts", "facts": {"you": {"holding": ""}}},
                 {"type": "events", "events": [{"event": "behavior.failed", "reason": "blocked", "by": "door"}]}]}


def request(running: str | None = None) -> p.Decide:
    return p.Decide(decision_id="d1", actor_id="hero", mind="llm", observation=OBS, actions=[WAIT],
                    behaviors=[GO_TO], running_behavior=running, deadline_ms=0)


class FakeClient:
    def __init__(self, content, stop_reason="tool_use"):
        self.calls = []
        self._reply = NS(content=content, stop_reason=stop_reason,
                         usage=NS(input_tokens=100, output_tokens=20, cache_read_input_tokens=1000, cache_creation_input_tokens=0))
        self.beta = NS(messages=NS(create=self._create))

    async def _create(self, **kwargs):
        self.calls.append(kwargs)
        return self._reply


def tool_use(name, **tool_input):
    return NS(type="tool_use", name=name, input=tool_input)


def test_tools_cover_behaviours_actions_and_running_controls():
    idle = {t["name"]: t for t in build_tools(request())}
    assert list(idle) == ["go_to", "wait"]
    assert {"target", "limits", "say", "check_back_in_s"} <= set(idle["go_to"]["input_schema"]["properties"])
    assert "limits" not in idle["wait"]["input_schema"]["properties"]
    assert GO_TO["args"]["properties"].keys() == {"target"}, "game specs are not mutated"
    running = [t["name"] for t in build_tools(request("go_to"))]
    assert running == ["go_to", "wait", ADJUST_TOOL, STOP_TOOL]


def test_tool_calls_become_intents():
    r = request("go_to")
    start = to_intent("go_to", {"target": "key", "limits": {"timeout_s": 20, "bogus": 1}, "say": " On it. ", "check_back_in_s": 2.5}, r)
    assert (start.kind, start.op, start.action, start.args) == ("directive", "start", "go_to", {"target": "key"})
    assert start.limits == p.Limits(timeout_s=20) and start.speech == "On it." and start.wake_after_ms == 2500
    adjust = to_intent(ADJUST_TOOL, {"params": {"speed": 1}}, r)
    assert (adjust.op, adjust.args) == ("adjust", {"speed": 1})
    assert to_intent(STOP_TOOL, {}, r).op == "stop"
    plain = to_intent("wait", {}, r)
    assert plain.kind is None and plain.action == "wait"
    assert "kind" not in p.dump(plain) and '"op":"start"' in p.dump(start)


def test_observation_parts_are_rendered_for_the_model():
    text = render_observation(request("go_to"), ["- go_to {}"])
    for needle in ["Reach the gem.", '"holding": ""', '"by": "door"', "running: go_to", "- go_to {}"]:
        assert needle in text


def test_decide_calls_the_model_and_charges_usage():
    client = FakeClient([NS(type="text", text="The key first."), tool_use("go_to", target="key")])
    mind = LLMMind("hero", client=client, model="claude-opus-5-5")
    intent, usage = asyncio.run(mind.decide(request()))
    assert intent.op == "start" and intent.args == {"target": "key"}
    assert usage.input_tokens == 1100 and usage.cost_usd == pytest.approx((100 * 4 + 1000 * 0.2 + 20 * 20) / 1e6)
    sent = client.calls[0]
    assert sent["model"] == "claude-opus-5-5" and sent["tool_choice"] == {"type": "auto"}
    assert "thinking" not in sent and "temperature" not in sent
    assert mind.journal == ['- go_to {"target": "key"}']
    asyncio.run(mind.decide(request()))
    assert '- go_to {"target": "key"}' in client.calls[1]["messages"][0]["content"][-1]["text"]


def test_no_tool_call_falls_back_to_wait():
    mind = LLMMind("hero", client=FakeClient([NS(type="text", text="Hmm.")], stop_reason="end_turn"))
    intent, _ = asyncio.run(mind.decide(request()))
    assert intent.action == "wait" and intent.kind is None
