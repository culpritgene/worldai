"""Contract test: event logs written by the Godot runtime must match protocol/event.schema.json.

Run the Godot tests first (tools/test.sh does both); skipped when no log exists.
"""

import json
import os
from pathlib import Path

import jsonschema
import pytest

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = json.loads((ROOT / "protocol" / "event.schema.json").read_text())
LOG = Path(os.environ.get("WAI_RUNS_DIR", ROOT / "runs" / "test")) / "color_vote_lockstep.jsonl"


@pytest.mark.skipif(not LOG.exists(), reason="no Godot log yet; run tools/test.sh")
def test_every_logged_event_matches_schema():
    v = jsonschema.Draft202012Validator(SCHEMA)
    lines = [json.loads(line) for line in LOG.read_text().splitlines() if line.strip()]
    assert lines, "log is empty"
    for ev in lines:
        v.validate(ev)
    assert [e["seq"] for e in lines] == list(range(len(lines)))
