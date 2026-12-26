#!/usr/bin/env python3
"""Stands in for the `claude` command in tests: same flags in, same JSON shape out, no model.

It answers from the schema: a full, legal answer for the first behaviour or action
offered. A golfer with a ball to play hits it straight at the cup. FAKE_CLAUDE_ERROR makes it fail the way
a signed-out Claude Code does.
"""

import base64
import json
import os
import re
import sys
import time

args = sys.argv[1:]
assert "-p" in args and args[args.index("--tools") + 1] == "", "must run headless with no tools"
schema = json.loads(args[args.index("--json-schema") + 1])
assert "--verbose" in args and args[args.index("--output-format") + 1] == "stream-json", "streaming input needs both"


def answer(prompt):
    if "choice" not in schema["properties"]:
        return {"ready": True}
    choice = schema["properties"]["choice"]
    options = choice.get("anyOf", [choice])
    names = [o["properties"]["action"]["const"] for o in options]
    off = re.search(r"Not possible right now: (.*)", prompt)
    names = [n for n in names if not off or n not in off[1].split(", ")]
    name = "play_shot" if "play_shot" in names else names[0]
    if name == "play_shot" and '"to_cup_m"' not in prompt:
        return {"choice": {"action": "keep_quiet", "args": {}}}
    if name == "play_shot":
        dist = float(re.search(r'"to_cup_m": ([\d.]+)', prompt)[1])
        chart = json.loads(re.search(r'"full_power_distance_m": (\{.*?\}\})', prompt)[1])
        if dist < 20:
            club, power = "putter", dist * 1.05 / chart["putter"]["total"]
        else:
            club = min((c for c in chart if c != "putter" and chart[c]["total"] >= dist), key=lambda c: chart[c]["total"], default="driver")
            power = dist / chart[club]["total"]
        args = {"club": club, "aim_deg": 0, "power": max(0.02, min(1, power))}
        return {"choice": {"action": name, "args": args}, "say": "Watch this.", "note": f"{dist} m took {club}"}
    if "shape_world" in names:
        name = "shape_world"
        return {"choice": {"action": name, "args": {"changes": [{"op": "wind", "speed": 4, "toward_deg": 90}]}}, "say": "A breeze."}
    return {"choice": {"action": name, "args": {}}}


for turn, line in enumerate(sys.stdin, 1):
    message = json.loads(line)
    assert message["type"] == "user" and message["message"]["role"] == "user"
    content = message["message"]["content"]
    assert all(base64.b64decode(b["source"]["data"]) for b in content if b["type"] == "image")
    print(json.dumps({"type": "system", "subtype": "init"}), flush=True)
    if os.environ.get("FAKE_CLAUDE_ERROR"):
        print(json.dumps({"type": "result", "subtype": "success", "is_error": True, "result": os.environ["FAKE_CLAUDE_ERROR"]}))
        sys.exit(1)
    time.sleep(float(os.environ.get("FAKE_CLAUDE_SLEEP", "0")))
    result = {"type": "result", "subtype": "success", "is_error": False,
              "structured_output": answer("\n".join(b["text"] for b in content if b["type"] == "text")),
              "usage": {"input_tokens": 10, "cache_read_input_tokens": 5, "output_tokens": 7},
              "total_cost_usd": 0.001 * turn}  # like the real one, for the whole session so far
    print(json.dumps(result), flush=True)
