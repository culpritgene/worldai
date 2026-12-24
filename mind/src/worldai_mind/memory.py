"""Actor memory is a projection of the match log, never private state.

An actor remembers exactly the events it perceived, in order, including its own
private notes (mind.note). So any mind can be rebuilt after a crash, moved to
another service, or inspected later, from the log alone.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any, Iterable


def visible_to(event: dict[str, Any], actor_id: str, sees_all: bool = False) -> bool:
    vis = event.get("visibility", "public")
    return sees_all or vis == "public" or (isinstance(vis, list) and actor_id in vis)


def rebuild(events: Iterable[dict[str, Any]], actor_id: str, sees_all: bool = False) -> list[dict[str, Any]]:
    """The events this actor perceived, in log order: its whole memory."""
    return [e for e in events if visible_to(e, actor_id, sees_all)]


def read_log(path: str | Path) -> list[dict[str, Any]]:
    return [json.loads(line) for line in Path(path).read_text().splitlines() if line.strip()]
