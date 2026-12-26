import asyncio
import json
from pathlib import Path

import jsonschema
import pytest

from worldai_mind import protocol as p
from worldai_mind.memory import read_log
from worldai_mind.minds import ClaudeCodeMind, make_mind
from worldai_mind.minds.claude_code import answer_schema, parse_result, render_memory, render_prompt, to_intent, turn_parts
from worldai_mind.server import Session

FAKE = str(Path(__file__).with_name("fake_claude.py"))
WATCH = p.ActionSpec(name="watch", description="wait", args={"type": "object", "properties": {}, "additionalProperties": False})
REQUEST = p.Decide(decision_id="d1", actor_id="w", mind="claude_code", observation={"parts": [{"type": "text", "text": "You are the World."}]}, actions=[WATCH], deadline_ms=0)


def event(seq, type_, payload, actor="", visibility="public"):
    return {"seq": seq, "tick": 0, "type": type_, "actor": actor, "cause": -1, "visibility": visibility, "payload": payload}


@pytest.fixture
def mind(monkeypatch):
    monkeypatch.setenv("WAI_CLAUDE_BIN", FAKE)
    return ClaudeCodeMind("w")


def test_decides_through_the_command(mind):
    intent, usage = asyncio.run(mind.decide(REQUEST))
    assert intent.action == "watch" and usage.input_tokens == 15 and usage.cost_usd == 0.001
    assert "answered" in asyncio.run(mind.health())


def test_errors_carry_claudes_own_words(mind, monkeypatch):
    monkeypatch.setenv("FAKE_CLAUDE_ERROR", "Please run /login")
    with pytest.raises(RuntimeError, match="/login"):
        asyncio.run(mind.decide(REQUEST))
    with pytest.raises(RuntimeError, match="/login"):
        asyncio.run(mind.health())


def test_missing_command_is_explained(mind):
    mind.bin = "/no/such/claude"
    with pytest.raises(RuntimeError, match="not found"):
        asyncio.run(mind.decide(REQUEST))


def test_cancelled_decision_stops_the_process(mind, monkeypatch):
    monkeypatch.setenv("FAKE_CLAUDE_SLEEP", "30")

    async def go():
        task = asyncio.create_task(mind.decide(REQUEST))
        await asyncio.sleep(0.4)
        task.cancel()
        with pytest.raises(asyncio.CancelledError):
            await asyncio.wait_for(task, 3)

    asyncio.run(go())


def test_answer_schema_accepts_only_offered_actions():
    schema = answer_schema(REQUEST)
    jsonschema.validate({"choice": {"action": "watch", "args": {}}, "say": "hi"}, schema)
    with pytest.raises(jsonschema.ValidationError):
        jsonschema.validate({"choice": {"action": "swing", "args": {}}}, schema)


def test_a_behaviour_is_offered_and_started():
    walk = p.ActionSpec(name="go_to", description="walk", args={"type": "object"})
    request = REQUEST.model_copy(update={"behaviors": [walk], "running_behavior": "go_to"})
    jsonschema.validate({"choice": {"action": "go_to", "args": {"target": "cup"}}}, answer_schema(request))
    prompt = render_prompt(request, [])
    assert "- go_to: walk" in prompt and "Your body is doing: go_to" in prompt
    started = to_intent({"choice": {"action": "go_to", "args": {"target": "cup"}}}, request)
    assert (started.kind, started.op, started.args) == ("directive", "start", {"target": "cup"})
    acted = to_intent({"choice": {"action": "watch", "args": {}}, "say": " "}, request)
    assert acted.kind is None and acted.speech is None  # an action is the default kind


def test_a_picture_reaches_the_model(mind):
    picture = {"type": "image", "media_type": "image/jpeg", "data": "aGk=", "caption": "Looking at the cup."}
    request = REQUEST.model_copy(update={"observation": {"parts": [*REQUEST.observation["parts"], picture]}})
    prompt = render_prompt(request, [])
    assert "Looking at the cup." in prompt and "aGk=" not in prompt
    intent, usage = asyncio.run(mind.decide(request))  # the fake checks the message format
    assert intent.action == "watch" and usage.input_tokens == 15


def test_it_may_ask_to_be_woken():
    assert to_intent({"choice": {"action": "watch", "args": {}}, "check_back_in_s": 20}, REQUEST).wake_after_ms == 20000
    assert to_intent({"choice": {"action": "watch", "args": {}}, "check_back_in_s": 0.1}, REQUEST).wake_after_ms == 5000
    assert to_intent({"choice": {"action": "watch", "args": {}}}, REQUEST).wake_after_ms is None


def test_result_without_an_answer_is_an_error():
    with pytest.raises(RuntimeError, match="no structured answer"):
        parse_result({"is_error": False, "subtype": "success", "result": "hello"})


def test_memory_is_rebuilt_from_the_log(tmp_path):
    events = [
        event(0, "match.started", {}),
        event(1, "golf.shot", {"club": "wedge", "track": [[0, 0, 0]] * 50}, "you"),
        event(2, "mind.note", {"note": "mine"}, "w", ["w"]),
        event(3, "mind.note", {"note": "secret"}, "birdie", ["birdie"]),
        event(4, "actor.said", {"text": "ha"}, "birdie"),
    ]
    live = ClaudeCodeMind("w")
    for e in events:
        if e["visibility"] == "public" or "w" in e["visibility"]:
            live.perceive([e])
    path = tmp_path / "log.jsonl"
    path.write_text("\n".join(json.dumps(e) for e in events))
    rebuilt = ClaudeCodeMind.restore("w", read_log(path))
    text = render_memory(rebuilt.memory)
    assert text == render_memory(live.memory)
    assert "mine" in text and "secret" not in text and "track" not in text


def test_events_before_the_first_decision_are_not_lost():
    session = Session(None, None)
    session.perceive(p.Perceive(actor_id="a", events=[event(0, "x.y", {})]))
    assert len(session.mind_for("a", "random_legal").memory) == 1


def test_model_after_colon():
    assert make_mind("claude_code:opus", "a").model == "opus"
    with pytest.raises(KeyError):
        make_mind("nope", "a")


def test_one_session_for_a_whole_match(mind):
    """Each turn tells only what is new, and costs only itself."""

    async def go():
        mind.perceive([event(1, "actor.said", {"text": "First."}, "x")])
        _, usage = await mind.decide(REQUEST)
        session, first = mind.session, mind.trace
        mind.perceive([event(2, "actor.said", {"text": "Mine."}, "w"), event(3, "actor.said", {"text": "Second."}, "x")])
        _, again = await mind.decide(REQUEST.model_copy(update={"decision_id": "d2"}))
        assert mind.session is session and session.turns == 2
        assert usage.cost_usd == pytest.approx(0.001) and again.cost_usd == pytest.approx(0.001)
        told = dict(mind.trace["prompt"])
        assert "First." in dict(first["prompt"])["memory"] and "brief" in dict(first["prompt"]) and "brief" not in told
        assert "Second." in told["memory"] and "First." not in told["memory"] and "Mine." not in told["memory"]
        # The session dies: the next one starts from the memory, so nothing is forgotten.
        session._proc.kill()
        await session._proc.wait()
        await mind.decide(REQUEST)
        text = dict(mind.trace["prompt"])["memory"]
        assert mind.session is not session and all(w in text for w in ("First.", "you said: Mine.", "Second."))
        # So does one that has grown too long.
        mind.max_context = 1
        before = mind.session
        await mind.decide(REQUEST)
        assert mind.session is not before
        await mind.close()

    asyncio.run(go())


def test_changing_offers_keep_the_session():
    swing = p.ActionSpec(name="swing", description="hit", args={"type": "object"})
    now = REQUEST.model_copy(update={"actions": [WATCH, swing]})
    later = REQUEST.model_copy(update={"other_actions": [swing]})
    assert answer_schema(now) == answer_schema(later)
    assert "Not possible right now: swing" in dict(turn_parts(later, []))["body"]


def test_memory_tells_own_words_from_others():
    events = [event(1, "actor.said", {"text": "Mind the duck."}, "w"), event(2, "actor.said", {"text": "What duck?"}, "x"),
              event(3, "golf.match_set_up", {"holes": 2, "layout": {"features": [1] * 999}})]  # fmt: skip
    text = render_memory(events, "w")
    assert "- you said: Mind the duck." in text and "- x said: What duck?" in text
    assert "layout" not in text


def test_a_decision_can_be_logged_whole(mind, monkeypatch, tmp_path):
    path = tmp_path / "decisions.jsonl"
    monkeypatch.setenv("WAI_DECISION_LOG", str(path))

    class Socket:
        async def send(self, _text):
            pass

    from worldai_mind.ledger import Ledger

    asyncio.run(Session(Socket(), Ledger()).handle_decide(REQUEST))
    line = json.loads(path.read_text())
    assert line["actor"] == "w" and line["answer"]["choice"]["action"] == "watch" and line["usage"]["output_tokens"] == 7
    assert dict(line["prompt"])["brief"] == "You are the World." and "schema" in line and line["reported"]["usage"]["input_tokens"] == 10
