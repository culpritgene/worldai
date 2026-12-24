#!/usr/bin/env python3
"""Render the match switch board (one HTML page) from protocol/match_config.schema.json.

    python3 tools/switch_board.py [config.json] > board.html

Every property with an `x-switch` becomes a card, sorted into columns by how
hard it is to change. With a match config file, cards show its values;
otherwise the schema defaults.
"""
import html
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EASE = [
    ("toggle", "Edit the config", "Change a value in the match file; applies next match."),
    ("live", "Change mid-match", "Also swappable while a match runs."),
    ("code", "Needs code", "Someone writes code before this can change."),
    ("fixed", "Fixed by design", "An architecture choice; changing it means a redesign."),
]
STATUS = {"built": "Built", "pr2": "In PR 2", "planned": "Planned"}


def walk(schema, path=()):
    props = schema.get("properties") or {}
    if not props and isinstance(schema.get("additionalProperties"), dict):
        yield from walk(schema["additionalProperties"], path + ("<name>",))
        return
    if schema.get("type") == "array" and isinstance(schema.get("items"), dict) and schema["items"].get("properties"):
        yield from walk(schema["items"], path + ("[]",))
        return
    for k, v in props.items():
        if "x-switch" in v:
            yield path + (k,), v
        else:
            yield from walk(v, path + (k,))


def lookup(cfg, path):
    cur = cfg
    for p in path:
        if p in ("<name>", "[]"):
            vals = cur.values() if isinstance(cur, dict) else cur
            rest = path[path.index(p) + 1:]
            found = [lookup(x, rest) for x in vals]
            found = [f for f in found if f is not None]
            return ", ".join(sorted({json.dumps(f) for f in found})) if found else None
        if not isinstance(cur, dict) or p not in cur:
            return None
        cur = cur[p]
    return cur


def options(s):
    if "enum" in s:
        return " · ".join(map(str, s["enum"]))
    if "const" in s:
        return str(s["const"])
    t = s.get("type", "")
    rng = ""
    if "minimum" in s:
        rng = f" ≥ {s['minimum']}"
    return f"{t}{rng}"


def card(path, s, cfg):
    sw = s["x-switch"]
    val = lookup(cfg, path) if cfg is not None else None
    if val is None:
        val = s.get("default", s.get("const"))
        src = "default"
    else:
        src = "this match"
    shown = "not set" if val is None else (val if isinstance(val, str) else json.dumps(val))
    ans = f'<span class="ans">Answer {sw["answer"]}</span>' if sw.get("answer") else ""
    e = html.escape
    return f'''<article class="c {e(sw["status"])}">
<h3>{e(sw["label"])}</h3>
<div class="val"><b>{e(str(shown))}</b> <small>{src}</small></div>
<p>{e(s.get("description", ""))}</p>
<div class="meta"><code>{e(".".join(path))}</code><span class="opt">{e(options(s))}</span></div>
<div class="tags"><span class="st">{STATUS[sw["status"]]}</span>{ans}</div>
</article>'''


def main():
    schema = json.loads((ROOT / "protocol" / "match_config.schema.json").read_text())
    cfg = json.loads(Path(sys.argv[1]).read_text()) if len(sys.argv) > 1 else None
    items = list(walk(schema))
    counts = {k: sum(1 for _, s in items if s["x-switch"]["ease"] == k) for k, _, _ in EASE}
    built = sum(1 for _, s in items if s["x-switch"]["status"] == "built")
    cols = []
    for key, name, hint in EASE:
        cards = "".join(card(p, s, cfg) for p, s in items if s["x-switch"]["ease"] == key)
        cols.append(f'<section class="col {key}"><header><h2>{name} <span>{counts[key]}</span></h2><p>{hint}</p></header>{cards}</section>')
    easy = counts["toggle"] + counts["live"]
    title = f"{easy} of {len(items)} switches are a config edit away"
    src = "Values from the match config file." if cfg is not None else "Values shown are schema defaults."
    print(f'''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Match switch board</title>
<meta name="claude:search" content="A board of every switch a worldai match has, from time mode and budgets to game-master visibility and AI code power. Cards sit in four columns by how hard each is to change: config edit, mid-match, needs code, fixed by design. Like a control panel or settings matrix.">
<link rel="preconnect" href="https://fonts.googleapis.com"><link href="https://fonts.googleapis.com/css2?family=Space+Grotesk:wght@500;700&family=Inter:wght@400;600&display=swap" rel="stylesheet">
<style>
:root{{color-scheme:light dark;--bg:light-dark(#fff,#0b0b10);--ink:light-dark(#0b0b10,#f2f4f3);--mute:light-dark(#555a60,#a3aaa6);--mint:light-dark(#b8f5d0,#0f3a24);--line:light-dark(#e3e6e4,#25292b);--card:light-dark(#fff,#121417);--ok:light-dark(#00804a,#5be39a);--plan:light-dark(#8a5a00,#f0bf5a)}}
:root[data-theme=light]{{color-scheme:light}}:root[data-theme=dark]{{color-scheme:dark}}
*{{box-sizing:border-box;min-width:0}}
body{{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 Inter,system-ui,sans-serif;overflow-x:clip}}
.top{{background:var(--mint);padding:clamp(24px,4vw,48px) max(4vw,16px)}}
h1{{font:700 clamp(30px,4.6vw,48px)/1.05 "Space Grotesk",sans-serif;margin:0 0 10px;max-width:22ch}}
.top p{{margin:0;max-width:70ch}}
.legend{{display:flex;flex-wrap:wrap;gap:8px 20px;margin-top:16px;font-size:14px}}
.legend span::before{{content:"";display:inline-block;width:10px;height:10px;border-radius:50%;margin-right:6px;vertical-align:0}}
.legend .b::before{{background:var(--ok)}}.legend .p2::before{{background:var(--ink)}}.legend .pl::before{{border:2px dashed var(--plan)}}
.board{{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:16px;padding:24px max(4vw,16px) 48px;max-width:1500px;margin:auto}}
@media(max-width:1100px){{.board{{grid-template-columns:repeat(2,minmax(0,1fr))}}}}
@media(max-width:620px){{.board{{grid-template-columns:minmax(0,1fr)}}}}
.col header{{border-top:4px solid var(--ink);padding-top:10px;margin-bottom:12px}}
.col.toggle header{{border-color:var(--ok)}}.col.fixed header{{border-color:var(--mute)}}
h2{{font:700 20px/1.2 "Space Grotesk",sans-serif;margin:0}}h2 span{{color:var(--mute);font-weight:500}}
.col header p{{margin:4px 0 0;color:var(--mute);font-size:14px}}
.c{{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:14px;margin-bottom:12px}}
.c.planned{{border-style:dashed;border-color:var(--plan)}}
h3{{font:600 16px/1.3 Inter,sans-serif;margin:0 0 6px}}
.val b{{font:700 18px "Space Grotesk",sans-serif;overflow-wrap:anywhere}}.val small{{color:var(--mute);font-size:13px}}
.c p{{font-size:14px;margin:8px 0;color:var(--mute)}}
.meta{{display:flex;flex-wrap:wrap;gap:4px 10px;font-size:13px;color:var(--mute)}}code{{overflow-wrap:anywhere}}
.tags{{display:flex;gap:8px;margin-top:8px;font-size:13px}}
.st,.ans{{padding:2px 8px;border-radius:99px;border:1px solid var(--line)}}
.built .st{{color:var(--ok);border-color:var(--ok)}}.planned .st{{color:var(--plan);border-color:var(--plan)}}
footer{{padding:0 max(4vw,16px) 32px;color:var(--mute);font-size:14px;max-width:1500px;margin:auto}}
</style></head><body>
<div class="top"><h1>{html.escape(title)}</h1>
<p>Every switch a match has lives in one config file. Cards are sorted by how hard each is to change. {built} are built now; dashed cards are planned. {src}</p>
<div class="legend"><span class="b">Built</span><span class="p2">In PR 2 (pilot)</span><span class="pl">Planned</span></div></div>
<main class="board">{"".join(cols)}</main>
<footer>Generated by <code>tools/switch_board.py</code> from <code>protocol/match_config.schema.json</code>. "Answer n" points to Denis's design answers of 24 Dec 2026.</footer>
</body></html>''')


if __name__ == "__main__":
    main()
