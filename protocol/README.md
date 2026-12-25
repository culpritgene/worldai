# protocol

The contract between the Godot runtime and everything outside it. These JSON Schemas are the source of truth; the GDScript and Python code follow them, and the contract tests in `mind/tests` check real Godot output against them.

- `event.schema.json`: one line of an event log. Core event types are listed in the schema; games add their own as `<game>.<name>`.
- `actor_protocol.schema.json`: Actor Protocol v1, the WebSocket messages between Godot and the mind service (`hello`, `decide`, `intent`, `perceive`, `cancel`, `error`). An intent is a game action or a directive to an in-engine behaviour (start, adjust, stop); `decide` lists both the actions and the behaviours on offer.

Observations are lists of typed parts: text, facts, events and images. A picture comes from `WaiEyes`, the actor's own camera in the engine; it is saved beside the match log (`actor.saw` names the file) and is never part of an actor's memory.

Changing a schema means bumping `version` in the protocol when it breaks old peers.
