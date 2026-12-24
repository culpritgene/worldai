import asyncio
import json

import pytest
from websockets.asyncio.client import connect
from websockets.asyncio.server import serve

from worldai_mind import protocol as p
from worldai_mind.ledger import Ledger, Limits
from worldai_mind.minds.random_legal import sample_args
from worldai_mind.server import handler

TOKEN = "t" * 24
SPEC = {"name": "vote", "description": "v", "args": {"type": "object", "required": ["color"], "properties": {"color": {"type": "string", "enum": ["red", "blue"]}}}}


def run(coro):
    return asyncio.run(coro)


async def _with_server(fn, ledger_factory=Ledger):
    async with serve(lambda ws: handler(ws, TOKEN, ledger_factory), "127.0.0.1", 0) as srv:
        port = srv.sockets[0].getsockname()[1]
        async with connect(f"ws://127.0.0.1:{port}") as ws:
            return await fn(ws)


def decide(i: int) -> str:
    return json.dumps({"type": "decide", "decision_id": f"d{i}", "actor_id": "a", "mind": "random_legal", "observation": {}, "actions": [SPEC], "deadline_ms": 0})


def test_hello_then_decide_returns_legal_intent():
    async def go(ws):
        await ws.send(json.dumps({"type": "hello", "version": 1, "token": TOKEN, "match_id": "m"}))
        assert p.parse(await ws.recv()).type == "hello_ok"
        await ws.send(decide(1))
        return p.parse(await ws.recv())

    msg = run(_with_server(go))
    assert isinstance(msg, p.Intent) and msg.decision_id == "d1"
    assert msg.intent.action == "vote" and msg.intent.args["color"] in ("red", "blue")


def test_wrong_token_is_rejected():
    async def go(ws):
        await ws.send(json.dumps({"type": "hello", "version": 1, "token": "x" * 24, "match_id": "m"}))
        await ws.recv()

    with pytest.raises(Exception):
        run(_with_server(go))


def test_ledger_refuses_over_budget_actor():
    ledger = Ledger(Limits(actor_tokens=10))
    ledger.charge("a", p.Usage(input_tokens=8, output_tokens=5))
    assert ledger.refusal("a") and ledger.refusal("b") is None


def test_server_reports_budget_refusal_as_error():
    def tight():
        led = Ledger(Limits(match_cost_usd=0.0))
        return led

    async def go(ws):
        await ws.send(json.dumps({"type": "hello", "version": 1, "token": TOKEN, "match_id": "m"}))
        await ws.recv()
        await ws.send(decide(1))
        return p.parse(await ws.recv())

    msg = run(_with_server(go, tight))
    assert isinstance(msg, p.Error) and "match spent" in msg.message


def test_sample_args_respects_enums_and_ranges():
    import random
    args = sample_args({"type": "object", "required": ["c", "n"], "properties": {"c": {"enum": ["x"]}, "n": {"type": "integer", "minimum": 3, "maximum": 3}}}, random.Random(0))
    assert args == {"c": "x", "n": 3}


def test_ping_gets_pong():
    async def go(ws):
        await ws.send(json.dumps({"type": "hello", "version": 1, "token": TOKEN, "match_id": "m"}))
        await ws.recv()
        await ws.send(json.dumps({"type": "ping", "t": 42}))
        return p.parse(await ws.recv())

    assert run(_with_server(go)) == p.Pong(t=42)
