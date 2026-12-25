# Golf on foot, against an AI, in a world run by an AI

You and Birdie, an AI golfer, walk one course of nine holes, take turns, and can talk, wave, high-five or give each other short putts. A third AI, the World, is the land and the rulebook. Between holes it may raise a hill, turn the wind, bend gravity or write a new law as code. Most of the time it should leave you alone.

```sh
tools/play_golf.sh           # Claude Code plays Birdie and the World
tools/play_golf.sh script    # no AI: scripts play both
```

Needs Godot 4.7, [uv](https://docs.astral.sh/uv/) and a signed-in `claude` command. No API key and no computer use: every decision is one headless `claude -p` run that can only return a JSON answer. It counts against the plan or key that command is signed in with.

## Playing

| Key | What it does |
| --- | --- |
| F | Walk to your ball (or the next tee) and take your stance; F again steps away |
| W A S D, Shift, mouse or arrows | Walk, run, look around |
| A D, W S, Q E at the ball | Aim, planned distance, club (hold Shift for fine steps) |
| Space, three times | Start the bar; stop it at green for the planned distance; stop it at blue on the way back to hit straight |
| T | Talk. Birdie hears you, and answers when it has something to say. "Come over here" works too |
| 1 to 7 | Wave, cheer, laugh, shrug, bow, high five, dance |
| G | Give Birdie a putt of up to 3 m |
| Tab | View from above, with everything said so far |
| M | Spoken voices on or off (macOS voices) |
| Esc | Free the mouse, then quit |

Whoever is further from the cup plays first. Birdie walks to its ball while you play and may think ahead. The World is asked once after each hole; what it changes besides the land lasts for one hole.

## Switches (`match_config.json`)

The shared switches are described in `protocol/match_config.schema.json`. The ones most worth trying here:

| Switch | Effect |
| --- | --- |
| `actors[].mind` | `claude_code:sonnet`, `claude_code:opus`, `claude_code:haiku`, `random_legal` |
| `roles.world.power` | `none`: land and weather only. `rules`: also physics and rules. `code`: also laws |
| `roles.world.sees_all` | `true`: the World reads Birdie's private notes |
| `game.world_restraint` | `high`: leave at least two of three holes alone. `medium`: every second. `low`: change something most times. This is advice in its brief |
| `game.changes_per_break`, `max_laws` | Hard limits on how much the World may do between two holes |
| `game.holes`, `max_strokes` | 1 to 9 holes; the most a hole can cost |
| `game.voices` | Speak lines aloud with the computer's voices |
| `game.aim_error_deg`, `power_error` | How shaky Birdie's hands are |
| `game.idle_check_s` | How often to check an idle AI is still there |
| `game.actors.<id>.persona` | Character, in your words |
| `game.actors.<id>.timeout_s`, `if_unreachable` | How long to wait, then `stand_in` (a script plays that turn) or `hold` (the match waits; K goes on without) |

`WAI_GOLF_CONFIG=<file> tools/play_golf.sh` uses another file.

## How it fits together

- `golf_rules.gd` holds the rules. `golf_course.gd` is the land. `golf_physics.gd` flies the ball without a scene, so a flight is the same in the game, in tests and in the scripted golfer's rehearsals.
- `golf_play_shot.gd` is the golfer's one big behaviour: walk to the ball, wait for the turn, address it, swing. The AI picks club, aim and power; the script moves the body. The stroke goes back through the rules, which add hand error. A trained swing or walk would replace this file.
- `golf_director.gd` says when a ball has stopped and a hole is over, and asks an AI again when it forgot to act. After three tries a script makes that one move, so the match cannot get stuck.
- `golf_game.gd` draws what the events say and turns keys into the same actions the AI has. `golfer_figure.gd` poses the characters; `tools/make_golf_sounds.py` makes the sounds.
- `golf_rule_code.gd` runs the World's laws. A law is a trigger, a condition and assignments, written as Godot expressions. Every name is checked against a whitelist first, so a law can do sums on the ball and nothing else. A law that fails in flight is struck out.
- Guard rails: ponds and walls keep clear of every tee and cup, values are brought into range, and one bad change does not stop the others. Whatever is refused is announced, so the World cannot promise something that does not happen.
- `golf_match.gd` wraps each AI in a `WaiGuardedController`, which notices when the AI is signed out, over its limit or stuck.
- The match log is one JSON line per event (about 25 KB a hole). It rebuilds the match, and each AI's memory is made from it alone. Aiming and club changes never reach the log, only finished swings. Where golfers walk is noted once a second.

The golfer model comes from the Flat World prototype.
