# Golf on foot, against an AI, in a world run by an AI

You and Birdie, an AI golfer, walk one course of nine holes, take turns, and can talk, wave, high-five or give each other short putts. Balls hit people, people kick balls, and the course is full of things in the way. A third AI, the World, is the land and the rulebook, and it does not hold back. Between holes it may pour lava, build a windmill, bend gravity, write a new law, or write a creature with its own program: a dragon that swallows golfers, a duck that steals balls.

```sh
tools/play_golf.sh           # Claude Code plays Birdie and the World
tools/play_golf.sh script    # no AI: scripts play both
tools/play_golf.sh watch     # two AI golfers compete, you watch
tools/play_golf.sh record film.mp4   # the same as a film, silent while it is made
```

Needs Godot 4.7, [uv](https://docs.astral.sh/uv/) and a signed-in `claude` command. No API key and no computer use: each AI is one headless `claude -p` session that can only return JSON answers. It counts against the plan or key that command is signed in with.

## Playing

| Key | What it does |
| --- | --- |
| F | Walk to your ball (or the next tee) and take your stance; F again steps away |
| W A S D, Shift, mouse or arrows | Walk, run, look around |
| A D, W S, Q E at the ball | Aim, planned distance, club (hold Shift for fine steps) |
| Space, three times | Start the bar; stop it at green for the planned distance; stop it at blue on the way back to hit straight |
| Z C, R B at the ball | Bend the flight left or right; topspin or backspin (not with the putter) |
| C on foot | Kick the nearest ball the way you look, for one stroke |
| Space, X on foot | Jump (forward when walking); swing the club at nothing, the way you look |
| V | Show or hide the last picture Birdie was sent |
| T | Talk. Birdie hears you, and answers when it has something to say. "Come over here" works too |
| 1 to 7 | Wave, cheer, laugh, shrug, bow, high five, dance |
| G | Give Birdie a putt of up to 3 m |
| Tab | View from above, with everything said so far |
| M | Spoken voices on or off (macOS voices) |
| Esc | Free the mouse and ask whether to leave; Esc again plays on |

Whoever is further from the cup plays first. Birdie is free to go anywhere, look around, jump and swing at any time, also while you play. Only a swing at its own ball on its turn hits a ball. The World is asked once after each hole. Its laws last for one hole and its creatures for one to three, and both are active while you play.

What makes it hard:

- A flying ball bounces off golfers (a fast one knocks them down), off other balls and off creatures.
- Feet move balls. A kick, or running into a ball, costs whoever did it one stroke, whoever owns the ball. Walking steps around them; Shift does not. A ball on the tee stays put.
- Sand, mud, gravel, deep rough, ice, rubber and boost belts each change how a ball leaves, bounces and rolls. Water and lava swallow it.
- Trees, rocks, walls, logs, bumpers, ramps, fans, windmills and portals stand in the way. Portals work on people too.
- Seven clubs differ in loft, spin, how far they can bend a ball and which ground they suit.
- Somebody who was knocked down or swallowed is left alone for 12 seconds after getting up.

## Switches (`match_config.json`)

The shared switches are described in `protocol/match_config.schema.json`. The ones most worth trying here:

| Switch | Effect |
| --- | --- |
| `actors[].mind` | `claude_code:claude-sonnet-5-6`, `claude_code:opus`, `claude_code:haiku`, `random_legal` |
| `roles.world.power` | `none`: land and weather only. `rules`: also physics and rules. `code`: also laws |
| `roles.world.sees_all` | `true`: the World reads Birdie's private notes |
| `game.world_restraint` | `wild`: every hole should be strange. `low`: change something most times. `medium`: every second. `high`: leave at least two of three holes alone. This is advice in its brief |
| `game.changes_per_break`, `max_laws`, `max_creatures` | Hard limits on how much the World may do between two holes |
| `game.code_tries` | How often the World may mend a program that was refused, before the next hole starts without it |
| `game.difficulty` | `"hard"`: shorter clubs, bending narrow holes with guarded greens, a small cup, sloping greens, stronger wind, bold strokes that stray, slopes told in words only. `"friendly"`: the easier game from before |
| `game.obstacles` | `false`: the plain course, without its ramps, logs and special ground |
| `game.hole_limit_s` | Unfinished balls are picked up after this many seconds. 0: no limit |
| `game.holes`, `max_strokes` | 1 to 9 holes; the most a hole can cost |
| `game.voices` | Speak lines aloud with the computer's voices |
| `game.actors.<id>.sees` | `true`: with every question the AI gets a picture from a camera behind its own character, like yours, on top of the numbers. Pictures are kept in `seen/` beside the match log |
| `game.own_initiative` | How many times in a row an AI golfer may act with nothing new happening, so that an idle game does not use up your plan |
| `game.banter` | How many lines two AI golfers may answer each other with after each shot. Each is a paid decision |
| `game.patience_s` | How long an AI golfer may keep everybody waiting on its turn before a script plays for it |
| `game.aim_error_deg`, `power_error` | How shaky Birdie's hands are |
| `game.idle_check_s` | How often to check an idle AI is still there |
| `game.actors.<id>.persona` | Character, in your words |
| `game.actors.<id>.timeout_s`, `if_unreachable` | How long to wait, then `stand_in` (a script plays that turn) or `hold` (the match waits; K goes on without) |

`WAI_GOLF_CONFIG=<file> tools/play_golf.sh` uses another file. `competition_config.json` is the match without a person: two Sonnet golfers and an Opus World.

## What is kept of a match

`runs/golf_<time>/`, or `<film>_log/` beside a film:

| File | What is in it |
| --- | --- |
| `match.jsonl` | Everything that happened, one JSON line per event. It rebuilds the match and each AI's memory |
| `decisions.jsonl` | One line per decision: every text the AI was sent, by part, its answer, tokens and cost |
| `config.json` | The settings it was played with |
| `seen/` | The picture that went with each question |
| `tokens.txt` | Tokens and cost by AI, by action and by part of the prompt (`tools/match_tokens.py <folder>`) |

A match that scripts play writes `match.jsonl` to Godot's user folder instead.

## How it fits together

- `golf_rules.gd` holds the rules. `golf_course.gd` is the land. `golf_physics.gd` flies the ball without a scene, so a flight is the same in the game, in tests and in the scripted golfer's rehearsals.
- What an AI golfer can do with its body is a list of behaviours. `go_to`, `look`, `jump` and `do_steps` (several in a row from one decision) come from `addons/worldai/behaviors` and work in any 3D game. `golf_swing.gd` adds `swing`, and `golf_play_shot.gd` is a shortcut that walks, waits for the turn and swings. The AI picks where, which way and how hard; scripts move the body, and trained policies could replace them one by one. A stroke goes back through the rules, which add hand error.
- An AI golfer is asked when something happens near it, when its ball stops, when its turn comes, when what it started is finished, and after a pause it chose itself (`check_back_in_s`).
- `WaiEyes` (`addons/worldai/actors`) draws an actor's view just before it is asked. Labels in the picture are its own: `your ball`, `cup`, `player`.
- `golf_director.gd` says when a ball has stopped and a hole is over, and asks an AI again when it forgot to act. After three tries a script makes that one move, so the match cannot get stuck.
- `golf_game.gd` draws what the events say and turns keys into the same actions the AI has. `golfer_figure.gd` poses the characters; `tools/make_golf_sounds.py` makes the sounds.
- The World's code never becomes Godot code. `WaiSandboxCode` (`addons/worldai/world`) reads a small language that looks like GDScript and runs it step by step, with a budget per call. A program reaches only the functions the game hands it, so it cannot touch files, the engine or the computer.
- `golf_rule_code.gd` runs laws: a trigger, a condition and assignments on the ball. `golf_creature.gd` runs creatures: a program with `tick`, `touched`, `hit_by_ball`, `heard` and so on that can walk, fly, breathe fire, swallow, push, steal balls, paint the ground or change the wind. Both get a dry run first. The World sees the error and may mend it; code that fails during play is struck out.
- `golf_flight.gd` moves a ball step by step on match time, so it can meet whatever is in its way. Rehearsals use the same code.
- With no person in the config, `golf_broadcast.gd` runs the camera. While filming, the match waits in place for every decision, so thinking never shows, and macOS voices are written to files and mixed into the film.
- Guard rails: ponds and walls keep clear of every tee and cup, values are brought into range, and one bad change does not stop the others. Whatever is refused is announced, so the World cannot promise something that does not happen.
- Each AI is one continuing Claude session for the whole match. A question tells it only what is new since its last answer. If the session dies or grows past `WAI_SESSION_TOKENS` (150,000), a new one starts from the memory in the match log.
- `golf_match.gd` wraps each AI in a `WaiGuardedController`, which notices when the AI is signed out, over its limit or stuck.
- The match log is one JSON line per event (about 25 KB a hole). It rebuilds the match, and each AI's memory is made from it alone. Aiming and club changes never reach the log, only finished swings. Where golfers walk is noted once a second.

The golfer model comes from the Flat World prototype.
