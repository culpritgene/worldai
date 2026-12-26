# worldai

A framework, built on Godot, for plugging AI models (LLMs) into games as actors: individual creatures, game masters and live code editors. Matches can run live, with a human playing alongside the AIs, or be rendered offline to video.

This repository starts as a reference library. `refs/` holds 37 open-source projects from the survey [LLM agents as game actors](https://claude.ai/artifact/XeESJYWmtaLdez8M2uAbZr) (December 2026), each added as a shallow git submodule pinned to its upstream commit. The framework code will live alongside them.

## The framework

Design: [AI-actor framework architecture (Godot)](https://claude.ai/artifact/65bMdgUheQBUiF6RxM1waR). The first scaffold implements its core:

| Path | What it is |
| --- | --- |
| `protocol/` | JSON Schemas for event log lines and the Actor Protocol (Godot to mind service). The source of truth |
| `godot/addons/worldai/` | The framework as a Godot 4.7 plugin, typed GDScript: event log, world state, ruleset base, match runner with sequential/simultaneous steps, live deadlines and lockstep mode, role capability checks, fallbacks, replay, script and LLM controllers, mind client |
| `godot/games/color_vote/` | A tiny turn-based game that exercises the pipeline in tests |
| `godot/games/pilot_room/` | The 3D real-time pilot described below |
| `mind/` | Python mind service (uv): Actor Protocol server on loopback with a per-run token, budget ledger, a no-model `random_legal` mind |
| `tools/test.sh` | Runs Godot headless tests, Python tests, the log contract test, and an end-to-end match with Godot talking to the mind service |

```sh
GODOT=/Applications/Godot.app/Contents/MacOS/Godot tools/test.sh
```

### Pilot: a mind steering a 3D character

`godot/games/pilot_room/` is a small real-time game where one character has to put a gem on a pedestal behind a locked door. It exercises the two-layer controller from the [interfaces doc](https://claude.ai/artifact/87dk1sB3iFenyh5qF8JHyN):

- **System 2, the mind** decides rarely. It is asked only when something wakes it (a behaviour ended, an intent was rejected, or a timer it set), and answers with one intent: a game action, or a directive that starts, adjusts or stops a behaviour.
- **System 1, behaviours** (`godot/addons/worldai/behaviors/`) run in the engine every physics tick with no model call: `go_to` (navigation-mesh pathfinding and steering) and `interact` (walk up, then act). They end with a report (`finished`, `failed` with a reason such as `blocked` by the door, or `interrupted`), and limits such as a timeout guarantee a report comes. Anything a behaviour does to the world passes the same role and rule checks as the mind's own intents.

The behaviours here are classical (pathfinding plus a scripted routine), not trained policies. `WaiBehavior` is the seam where a learned policy would plug in.

```sh
tools/run_pilot.sh script   # scripted mind: runs with no model and no setup
tools/run_pilot.sh          # Claude decides; needs `ant auth login` or ANTHROPIC_API_KEY
```

Opening `godot/` in the editor and pressing Play runs the scripted version. Each run writes its event log under Godot's user data folder, and the path is printed at the end.

### Golf against an AI, with an AI running the world

`tools/play_golf.sh` starts a golf match on foot against an AI golfer you can talk to, while a second AI may change the course, the weather and the rules between holes. Both run on a signed-in Claude Code. See [godot/games/golf](godot/games/golf/README.md).

## Getting the reference repos

```sh
git clone https://github.com/culpritgene/worldai.git
cd worldai

# Everything (about 4 GB of working trees, shallow):
git submodule update --init --depth 1 --jobs 8

# Or just one group, e.g. the Godot projects:
git submodule update --init --depth 1 refs/godot
```

Each submodule keeps its own license. Nothing under `refs/` is vendored into worldai's own code. Check a project's license before copying code out of it. Several are copyleft (GPL, AGPL, EUPL) or state no license at all.

## What's in `refs/`

### `refs/social`: text-first social games and multi-agent orchestration

| Project | License | Why it's here |
| --- | --- | --- |
| [shadmau/modelArena](https://github.com/shadmau/modelArena) | MIT | LLM Mafia engine (Python + LiteLLM), then a Remotion video renderer driven by a JSON log. The closest match to our video pipeline |
| [oil-oil/wolfcha](https://github.com/oil-oil/wolfcha) | Apache-2.0 | Werewolf in a Next.js 2D UI, with lip-sync and TTS |
| [guzus/llm-mafia-game](https://github.com/guzus/llm-mafia-game) | none stated | Mafia arena with per-role model rankings |
| [google-deepmind/game_arena](https://github.com/google-deepmind/game_arena) | Apache-2.0 | Kaggle Game Arena harness (chess, Werewolf, poker) |
| [7vik/AmongUs](https://github.com/7vik/AmongUs) | CC0-1.0 | Among Us deception sandbox |
| [agentscope-ai/agentscope](https://github.com/agentscope-ai/agentscope) | Apache-2.0 | Multi-agent framework with a Werewolf example and a tracing UI |
| [TextArena/TextArena](https://github.com/TextArena/TextArena) | MIT | Gym-style API over many multiplayer text games |
| [google-deepmind/concordia](https://github.com/google-deepmind/concordia) | Apache-2.0 | Entity-component agents and game master. The model for our actor and GM composition |
| [Farama-Foundation/ChatArena](https://github.com/Farama-Foundation/ChatArena) | Apache-2.0 | Older multi-agent language-game environments |

### `refs/godot`: Godot integrations

| Project | License | Why it's here |
| --- | --- | --- |
| [hi-godot/godot-ai](https://github.com/hi-godot/godot-ai) | MIT | Editor MCP server (scenes, nodes, scripts, screenshots); Godot 4.5+ |
| [Coding-Solo/godot-mcp](https://github.com/Coding-Solo/godot-mcp) | MIT | Run the project and read debug output over MCP |
| [Erodenn/godot-mcp-runtime](https://github.com/Erodenn/godot-mcp-runtime) | MIT | Runtime bridge: screenshots, input, live GDScript eval. Basis for the code-editor actor |
| [IvanMurzak/Godot-MCP](https://github.com/IvanMurzak/Godot-MCP) | Apache-2.0 | Editor MCP tools |
| [tomyud1/godot-mcp](https://github.com/tomyud1/godot-mcp) | MIT | Editor plugin and MCP server |
| [EricSun0218/OpenGameAgent](https://github.com/EricSun0218/OpenGameAgent) | MIT | Actor runtime: JSON state in, typed tool intents out, game validates. Godot .NET only |
| [nobodywho-ooo/nobodywho](https://github.com/nobodywho-ooo/nobodywho) | EUPL-1.2 | Local LLM inference inside Godot |
| [adammikulis/local-agents](https://github.com/adammikulis/local-agents) | MIT | Local LLM add-on for Godot 4.5 |
| [elefant-ai/player2-ai-npc-godot](https://github.com/elefant-ai/player2-ai-npc-godot) | GPL-3.0 | NPC node tied to the Player2 service |
| [edbeeching/godot_rl_agents](https://github.com/edbeeching/godot_rl_agents) | MIT | Step a Godot scene from Python over a socket |

### `refs/worlds`: embodied agents, towns and game-playing benchmarks

| Project | License | Why it's here |
| --- | --- | --- |
| [a16z-infra/ai-town](https://github.com/a16z-infra/ai-town) | MIT | 2D agent town; the simulation runs on the server and the browser only renders |
| [joonspk-research/generative_agents](https://github.com/joonspk-research/generative_agents) | Apache-2.0 | Original Smallville memory, reflection and planning loop |
| [TannedCung/Free_Guy](https://github.com/TannedCung/Free_Guy) | Apache-2.0 | New 2D and 3D generative-agent town (early) |
| [mindcraft-bots/mindcraft](https://github.com/mindcraft-bots/mindcraft) | MIT | Minecraft LLM agents that write and run skill code |
| [MineDojo/Voyager](https://github.com/MineDojo/Voyager) | MIT | Self-growing skill library of generated code |
| [cocacola-lab/MineLand](https://github.com/cocacola-lab/MineLand) | MIT | Large multi-agent Minecraft simulation (archived) |
| [Unity-Technologies/ml-agents](https://github.com/Unity-Technologies/ml-agents) | Apache-style | Reference for engine-side sensors and actuators |
| [lmgame-org/GamingAgent](https://github.com/lmgame-org/GamingAgent) | MIT | Perception, memory and reasoning harness for LLMs playing real games |
| [balrog-ai/BALROG](https://github.com/balrog-ai/BALROG) | MIT | Agentic game benchmark harness |
| [sotopia-lab/sotopia](https://github.com/sotopia-lab/sotopia) | MIT | Social-goal role-play episodes with evaluation |

### `refs/engine-mcp`: Unity and Unreal MCP servers (for comparison)

| Project | License | Why it's here |
| --- | --- | --- |
| [CoplayDev/unity-mcp](https://github.com/CoplayDev/unity-mcp) | MIT | The most popular engine MCP server |
| [IvanMurzak/Unity-MCP](https://github.com/IvanMurzak/Unity-MCP) | Apache-2.0 | Unity MCP tools and CLI |
| [CoderGamester/mcp-unity](https://github.com/CoderGamester/mcp-unity) | MIT | Unity Editor MCP plugin |
| [chongdashu/unreal-mcp](https://github.com/chongdashu/unreal-mcp) | none stated | Unreal Engine MCP server |

### `refs/skyrim`: Skyrim AI mods (design reference)

| Project | License | Why it's here |
| --- | --- | --- |
| [MinLL/SkyrimNet-GamePlugin](https://github.com/MinLL/SkyrimNet-GamePlugin) | not stated | Hierarchical YAML actions, per-NPC memory with decay, perception limits. Plugin assets only, the DLL source is not public |
| [art-from-the-machine/Mantella](https://github.com/art-from-the-machine/Mantella) | AGPL-3.0 | Speech-driven NPCs, group scenes, combat awareness |
| [Dwemer-Dynamics/HerikaServer](https://github.com/Dwemer-Dynamics/HerikaServer) | GPL-3.0 | CHIM server: actions, narrator, vector memory |
| [Dwemer-Dynamics/CHIM](https://github.com/Dwemer-Dynamics/CHIM) | GPL-3.0 | CHIM in-game plugin |

Licenses were taken from GitHub metadata on 2026-12-05. Confirm against each repo's LICENSE file before reuse.
