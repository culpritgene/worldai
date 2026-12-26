#!/usr/bin/env python3
"""What the AIs of a match were sent and what it cost.

    tools/match_tokens.py runs/golf_2026-12-26_210000

Reads decisions.jsonl (written by the mind service, see WAI_DECISION_LOG).
Tokens and cost are what the model reported. How they divide over the parts of
a prompt is an estimate from the length of each part's text.
"""

import collections
import json
import pathlib
import sys

CHARS_PER_TOKEN = 2.0  # Sonnet 5.6, prose mixed with JSON numbers, as measured; only used to divide a prompt into parts


def table(title, head, rows):
    rows = [[str(c) for c in r] for r in rows]
    wide = [max(len(r[i]) for r in [head, *rows]) for i in range(len(head))]
    print(f"\n{title}")
    for r in [head, ["-" * w for w in wide], *rows]:
        print("  " + "  ".join(c.ljust(w) if i == 0 else c.rjust(w) for i, (c, w) in enumerate(zip(r, wide))))


def reported(d, key):
    return int(((d.get("reported") or {}).get("usage") or {}).get(key) or 0)


def sums(ds):
    n = len(ds)
    usage = [d["usage"] for d in ds]
    cost = sum(u["cost_usd"] for u in usage)
    return [n, *(f"{sum(v) / n:,.0f}" for v in (
        [u["input_tokens"] for u in usage],
        [reported(d, "cache_read_input_tokens") for d in ds],
        [reported(d, "cache_creation_input_tokens") for d in ds],
        [u["output_tokens"] for u in usage])),
        f"{sum(u['latency_ms'] for u in usage) / n / 1000:.1f}", f"${cost / n:.3f}", f"${cost:.2f}"]  # fmt: skip


def grouped(ds, key):
    groups = collections.defaultdict(list)
    for d in ds:
        groups[key(d)].append(d)
    return sorted(groups.items(), key=lambda g: -sum(d["usage"]["cost_usd"] for d in g[1]))


def main():
    path = pathlib.Path(sys.argv[1])
    lines = [json.loads(x) for x in (path / "decisions.jsonl" if path.is_dir() else path).read_text(encoding="utf-8").splitlines()]
    failed = [d for d in lines if not d.get("usage")]
    ds = [d for d in lines if d.get("usage")]
    if not ds:
        sys.exit("no finished decisions")
    head = ["", "decisions", "input", "cache read", "cache write", "output", "seconds", "each", "all"]
    table("Per decision, on average", head, [[a, *sums(g)] for a, g in grouped(ds, lambda d: d["actor"])] + [["all", *sums(ds)]])
    table("By what was decided", head, [[f"{k[0]}: {k[1]}", *sums(g)] for k, g in grouped(ds, lambda d: (d["actor"], ((d.get("answer") or {}).get("choice") or {}).get("action", "?")))])
    for actor, g in grouped(ds, lambda d: d["actor"]):
        parts = collections.Counter()
        for d in g:
            if "prompt" not in d:
                continue
            for name, text in d["prompt"]:
                parts[name] += len(text)
            parts["answer format"] += len(json.dumps(d.get("schema", "")))
        total = sum(parts.values()) or 1
        sessions = len({d.get("session") for d in g})
        table(f"What is newly sent to {actor} per decision, by part (estimated; {sessions} session(s); a session rereads all before it from the cache)", ["", "characters", "~tokens", "share"],
              [[k, f"{v / len(g):,.0f}", f"{v / len(g) / CHARS_PER_TOKEN:,.0f}", f"{v / total:.0%}"] for k, v in parts.most_common()])
        kinds, count = collections.Counter(), collections.Counter()
        for d in g:
            for name, text in d.get("prompt", []):
                if name == "memory":
                    for line in text.splitlines()[1:]:
                        words = line.split()
                        kind = " ".join(words[1:3]) if words[1:2] == ["you"] else ("others said" if words[2:3] == ["said:"] else (words[1] if len(words) > 1 else line))
                        kinds[kind] += len(line)
                        count[kind] += 1
        table(f"What {actor} remembers, by kind", ["", "lines", "characters", "share"],
              [[k, f"{count[k] / len(g):.1f}", f"{v / len(g):,.0f}", f"{v / (sum(kinds.values()) or 1):.0%}"] for k, v in kinds.most_common(12)])
    if failed:
        print(f"\n{len(failed)} decisions failed: " + "; ".join(sorted({d.get('error', '')[:80] for d in failed})))


if __name__ == "__main__":
    main()
