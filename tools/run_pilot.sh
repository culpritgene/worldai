#!/usr/bin/env bash
# Watch the 3D pilot: one character, steered by a mind, solving the two-room task.
#   tools/run_pilot.sh            # Claude decides (needs `ant auth login` or ANTHROPIC_API_KEY)
#   tools/run_pilot.sh script     # scripted mind, no model, no service
#   tools/run_pilot.sh random_legal
# WAI_MODEL and WAI_EFFORT choose the model and its effort (see mind/src/worldai_mind/minds/llm.py).
# On macOS GODOT defaults to the app bundle's binary.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
MIND="${1:-llm}"
PORT="${WAI_MIND_PORT:-8765}"

"$GODOT" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
if [ "$MIND" = "script" ]; then
  exec "$GODOT" --path "$ROOT/godot"
fi

export WAI_MIND_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
(cd "$ROOT/mind" && uv run worldai-mind --port "$PORT") &
MIND_PID=$!
trap 'kill $MIND_PID 2>/dev/null || true' EXIT
for _ in $(seq 50); do
  python3 -c "import socket; socket.create_connection(('127.0.0.1', $PORT), 0.2)" 2>/dev/null && break
  sleep 0.2
done
WAI_MIND_URL="ws://127.0.0.1:$PORT" WAI_MIND="$MIND" "$GODOT" --path "$ROOT/godot"
