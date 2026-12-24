# Golf against an AI, on a course run by an AI

You play golf against Birdie, an AI golfer. A third AI, the World, runs the course: it can raise hills, dig ponds, move the cup, turn the wind, change gravity, change the rules and write new laws as code while you play.

```sh
tools/play_golf.sh           # Claude Code plays Birdie and the World
tools/play_golf.sh script    # no AI: scripts play both
```

Needs Godot 4.7, [uv](https://docs.astral.sh/uv/) and a signed-in `claude` command. No API key and no computer use: every decision is one headless `claude -p` run that can only return a JSON answer. It counts against the plan or key that command is signed in with.

## Playing

| Key | What it does |
| --- | --- |
| ← → | Aim (hold Shift for fine steps) |
| ↑ ↓ | Planned distance; the ring shows where the ball would stop on flat ground without wind |
| Q E | Club |
| Space, three times | Start the bar; stop it at the green mark for the planned power; stop it at the blue mark on the way back to hit straight |
| T or Enter | Say something. Both AIs hear it with your next swing |
| Tab | View from above |
| Esc | Quit |

Each round the World acts first, then you and Birdie swing at the same time under the same conditions. Birdie decides while you aim. The World decides while the balls fly.

## Switches (`match_config.json`)

The shared switches are described in `protocol/match_config.schema.json`. The ones most worth trying here:

| Switch | Effect |
| --- | --- |
| `actors[].mind` | `claude_code:sonnet`, `claude_code:opus`, `claude_code:haiku`, `random_legal` |
| `roles.world.power` | `none`: land and weather only. `rules`: also physics and rules. `code`: also laws |
| `roles.world.sees_all` | `true`: the World reads Birdie's private notes |
| `game.holes`, `max_strokes`, `changes_per_turn`, `max_laws` | Match length and how much the World may do |
| `game.quiet_rounds_allowed` | How many rounds in a row the World may just watch. It always acts as a hole opens |
| `game.aim_error_deg`, `power_error` | How shaky Birdie's hands are |
| `game.idle_check_s` | How often to check an idle AI is still there |
| `game.actors.<id>.persona` | Character, in your words |
| `game.actors.<id>.timeout_s`, `if_unreachable` | How long to wait, then `stand_in` (a script plays that turn) or `hold` (the match waits; K goes on without) |

`WAI_GOLF_CONFIG=<file> tools/play_golf.sh` uses another file.

## How it fits together

- `golf_rules.gd` holds the rules. `golf_physics.gd` flies the ball without a scene, so a flight is the same in the game, in tests and in the scripted golfer's rehearsals.
- `golf_rule_code.gd` runs the World's laws. A law is a trigger, a condition and assignments, written as Godot expressions. Every name is checked against a whitelist first, so a law can do sums on the ball and nothing else. A law that fails in flight is struck out.
- Guard rails: ponds and walls keep clear of resting balls and the cup, values are brought into range, and one bad change does not stop the others. Whatever is refused is announced, so the World cannot promise something that does not happen.
- `golf_match.gd` wraps each AI in a `WaiGuardedController`, which notices when the AI is signed out, over its limit or stuck.
- The match log is one JSON line per event (about 25 KB a hole). It rebuilds the match, and each AI's memory is made from it alone. Aiming and club changes never reach the log, only finished swings.
- Swings are scripted: `swing` takes club, aim and power, and `GolfRules` adds hand error. A trained policy would replace that step.
