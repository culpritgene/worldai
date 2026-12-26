"""Actor Protocol v1 server. Binds to loopback only and requires the per-run token.

    WAI_MIND_TOKEN=<secret> uv run worldai-mind --port 8765

WAI_DECISION_LOG=<file> also writes one JSON line per decision: everything the
model was sent, its answer, tokens and cost. Together with the match log and the
saved pictures that is all an actor ever saw.
"""

from __future__ import annotations

import argparse
import asyncio
import hmac
import json
import logging
import os
import secrets
import time
from typing import Any

import websockets
from websockets.asyncio.server import ServerConnection, serve

from . import protocol as p
from .ledger import Ledger
from .minds import REGISTRY, Mind, make_mind

log = logging.getLogger("worldai.mind")
MAX_MESSAGE = 16 * 1024 * 1024  # an actor's history is sent again after a reconnect


class Session:
    """State for one connected Godot runtime (one match)."""

    def __init__(self, ws: ServerConnection, ledger: Ledger) -> None:
        self.ws = ws
        self.ledger = ledger
        self.minds: dict[str, Mind] = {}
        self.tasks: dict[str, asyncio.Task[None]] = {}
        self.unread: dict[str, list[dict[str, Any]]] = {}  # events for actors whose mind is not built yet
        self.checks: set[asyncio.Task[None]] = set()

    def mind_for(self, actor_id: str, kind: str) -> Mind:
        if actor_id not in self.minds:
            self.minds[actor_id] = make_mind(kind, actor_id)
            self.minds[actor_id].perceive(self.unread.pop(actor_id, []))
        return self.minds[actor_id]

    def perceive(self, msg: p.Perceive) -> None:
        if msg.actor_id in self.minds:
            self.minds[msg.actor_id].perceive(msg.events)
        else:
            self.unread.setdefault(msg.actor_id, []).extend(msg.events)

    async def send(self, msg: p._Msg) -> None:
        await self.ws.send(p.dump(msg))

    async def handle_decide(self, req: p.Decide) -> None:
        try:
            refusal = self.ledger.refusal(req.actor_id)
            if refusal:
                await self.send(p.Error(decision_id=req.decision_id, message=refusal))
                return
            mind = self.mind_for(req.actor_id, req.mind)
            t0 = time.monotonic()
            intent, usage = await mind.decide(req)
            usage.latency_ms = int((time.monotonic() - t0) * 1000)
            log.info("%s decided in %.1f s, $%.4f", req.actor_id, usage.latency_ms / 1000, usage.cost_usd)
            self.ledger.charge(req.actor_id, usage)
            self.record(req, mind, usage)
            await self.send(p.Intent(decision_id=req.decision_id, intent=intent, usage=usage))
        except asyncio.CancelledError:
            raise
        except Exception as exc:  # report, never crash the session
            log.exception("decide failed")
            if req.actor_id in self.minds:
                self.record(req, self.minds[req.actor_id], None, str(exc))
            await self.send(p.Error(decision_id=req.decision_id, message=str(exc)))
        finally:
            self.tasks.pop(req.decision_id, None)

    def record(self, req: p.Decide, mind: Mind, usage: p.Usage | None, error: str = "") -> None:
        path = os.environ.get("WAI_DECISION_LOG")
        if not path:
            return
        line = {"time": time.time(), "decision_id": req.decision_id, "actor": req.actor_id, "mind": req.mind,
                "usage": usage.model_dump() if usage else None, **({"error": error} if error else {}), **mind.trace}  # fmt: skip
        try:
            with open(path, "a", encoding="utf-8") as f:
                f.write(json.dumps(line, ensure_ascii=False) + "\n")
        except OSError as exc:  # a full disk must not end the match
            log.warning("decision log: %s", exc)

    async def handle_health(self, req: p.Health) -> None:
        try:
            mind = self.mind_for(req.actor_id, req.mind)
            detail = await mind.health() if req.deep else "service is up"
            ok = True
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            ok, detail = False, str(exc)
        await self.send(p.HealthOk(actor_id=req.actor_id, deep=req.deep, ok=ok, detail=detail))


async def handler(ws: ServerConnection, token: str, ledger_factory=Ledger) -> None:
    try:
        first = p.parse(await asyncio.wait_for(ws.recv(), timeout=5))
    except Exception:
        await ws.close(code=1008, reason="expected hello")
        return
    if not isinstance(first, p.Hello) or not hmac.compare_digest(first.token, token):
        await ws.close(code=1008, reason="bad hello")
        return
    session = Session(ws, ledger_factory())
    await session.send(p.HelloOk(minds=sorted(REGISTRY)))
    try:
        async for raw in ws:
            try:
                msg = p.parse(raw)
            except Exception as exc:
                await session.send(p.Error(message=f"bad message: {exc}"))
                continue
            if isinstance(msg, p.Ping):
                await session.send(p.Pong(t=msg.t))
            elif isinstance(msg, p.Decide):
                session.tasks[msg.decision_id] = asyncio.create_task(session.handle_decide(msg))
            elif isinstance(msg, p.Perceive):
                session.perceive(msg)
            elif isinstance(msg, p.Health):
                check = asyncio.create_task(session.handle_health(msg))
                session.checks.add(check)
                check.add_done_callback(session.checks.discard)
            elif isinstance(msg, p.Cancel):
                task = session.tasks.pop(msg.decision_id, None)
                if task:
                    task.cancel()
    except websockets.ConnectionClosed:
        pass
    finally:
        for task in [*session.tasks.values(), *session.checks]:
            task.cancel()
        for mind in session.minds.values():
            await mind.close()


async def serve_forever(host: str, port: int, token: str) -> None:
    async with serve(lambda ws: handler(ws, token), host, port, max_size=MAX_MESSAGE):
        log.info("mind service on ws://%s:%d", host, port)
        await asyncio.get_running_loop().create_future()


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--port", type=int, default=8765)
    args = ap.parse_args()
    token = os.environ.get("WAI_MIND_TOKEN") or secrets.token_urlsafe(24)
    if "WAI_MIND_TOKEN" not in os.environ:
        print(f"WAI_MIND_TOKEN={token}", flush=True)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
    asyncio.run(serve_forever("127.0.0.1", args.port, token))


if __name__ == "__main__":
    main()
