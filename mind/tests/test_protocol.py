import json
from pathlib import Path

import jsonschema
import pytest
from referencing import Registry, Resource

from worldai_mind import protocol as p

PROTO = Path(__file__).resolve().parents[2] / "protocol"
EVENT_SCHEMA = json.loads((PROTO / "event.schema.json").read_text())
AP_SCHEMA = json.loads((PROTO / "actor_protocol.schema.json").read_text())
REGISTRY = Registry().with_resource("event.schema.json", Resource.from_contents(EVENT_SCHEMA))
AP = jsonschema.Draft202012Validator(AP_SCHEMA, registry=REGISTRY)


def vote_spec():
    return {"name": "vote", "description": "Vote", "args": {"type": "object", "required": ["color"], "properties": {"color": {"type": "string", "enum": ["red", "blue"]}}}}


SAMPLES = [
    p.Hello(version=1, token="x" * 16, match_id="m"),
    p.HelloOk(minds=["random_legal"]),
    p.Decide(decision_id="d1", actor_id="a", mind="random_legal", observation={}, actions=[p.ActionSpec(**vote_spec())], deadline_ms=0),
    p.Intent(decision_id="d1", intent=p.IntentBody(action="vote", args={"color": "red"})),
    p.Perceive(actor_id="a", events=[{"seq": 0, "tick": 0, "type": "match.started", "actor": "", "cause": -1, "visibility": "public", "payload": {}}]),
    p.Cancel(decision_id="d1"),
    p.Error(message="nope"),
]


@pytest.mark.parametrize("msg", SAMPLES, ids=lambda m: m.type)
def test_pydantic_models_match_json_schema(msg):
    data = json.loads(p.dump(msg))
    AP.validate(data)
    assert p.parse(p.dump(msg)) == msg


def test_schema_rejects_unknown_fields():
    with pytest.raises(jsonschema.ValidationError):
        AP.validate({"type": "cancel", "decision_id": "d1", "extra": 1})


def test_decide_requires_an_action():
    with pytest.raises(Exception):
        p.parse(json.dumps({"type": "decide", "decision_id": "d", "actor_id": "a", "mind": "m", "observation": {}, "actions": [], "deadline_ms": 0}))


def test_ping_pong_and_note_and_power():
    for m in [p.Ping(t=5), p.Pong(t=5), p.Intent(decision_id="d", intent=p.IntentBody(action="vote", args={}, note="x")),
              p.Decide(decision_id="d", actor_id="a", mind="m", observation={}, deadline_ms=0,
                       actions=[p.ActionSpec(name="tweak", description="t", args={}, power="rules")])]:
        AP.validate(json.loads(p.dump(m)))


def test_example_match_config_matches_schema():
    schema = json.loads((PROTO / "match_config.schema.json").read_text())
    cfg = json.loads((PROTO.parent / "godot" / "games" / "color_vote" / "match_config.json").read_text())
    jsonschema.Draft202012Validator(schema).validate(cfg)
