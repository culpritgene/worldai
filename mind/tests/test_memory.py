import os
from pathlib import Path

import pytest

from worldai_mind.memory import read_log, rebuild
from worldai_mind.minds.random_legal import RandomLegalMind

EVENTS = [
    {"seq": 0, "type": "match.started", "visibility": "public"},
    {"seq": 1, "type": "intent.submitted", "actor": "a", "visibility": ["a"]},
    {"seq": 2, "type": "mind.note", "actor": "a", "visibility": ["a"], "payload": {"note": "b lies"}},
    {"seq": 3, "type": "intent.submitted", "actor": "b", "visibility": ["b"]},
    {"seq": 4, "type": "round.resolved", "visibility": "public"},
]


def test_memory_is_what_the_actor_perceived():
    assert [e["seq"] for e in rebuild(EVENTS, "a")] == [0, 1, 2, 4]
    assert [e["seq"] for e in rebuild(EVENTS, "b")] == [0, 3, 4]
    assert [e["seq"] for e in rebuild(EVENTS, "gm", sees_all=True)] == [0, 1, 2, 3, 4]


def test_restored_mind_equals_live_mind():
    live = RandomLegalMind("a")
    for e in EVENTS:
        if e in rebuild([e], "a"):
            live.perceive([e])
    assert RandomLegalMind.restore("a", EVENTS).memory == live.memory


LOG = Path(os.environ.get("WAI_RUNS_DIR", Path(__file__).resolve().parents[2] / "runs" / "test")) / "color_vote_notes.jsonl"


@pytest.mark.skipif(not LOG.exists(), reason="run the Godot tests first")
def test_rebuild_from_real_godot_log_keeps_private_notes():
    events = read_log(LOG)
    a = rebuild(events, "a")
    assert any(e["type"] == "mind.note" for e in a)
    assert not any(e["type"] == "mind.note" for e in rebuild(events, "b"))
