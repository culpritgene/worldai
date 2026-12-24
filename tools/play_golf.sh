#!/usr/bin/env bash
# Play golf against an AI golfer while an AI World runs the course.
#   tools/play_golf.sh           # Claude Code plays both (needs a signed-in `claude`)
#   tools/play_golf.sh script    # scripts play both; no model, no service
# See godot/games/golf/README.md for keys and switches.
# On macOS GODOT defaults to the app bundle's binary.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
SCENE="res://games/golf/golf_game.tscn"
SIZE="${WAI_WINDOW:-1440x810}"

"$GODOT" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
if [ "${1:-}" = "script" ]; then
  exec "$GODOT" --path "$ROOT/godot" --resolution "$SIZE" "$SCENE"
fi

command -v uv >/dev/null || { echo "uv is missing: https://docs.astral.sh/uv/"; exit 1; }
command -v "${WAI_CLAUDE_BIN:-claude}" >/dev/null || { echo "The claude command is missing. Install Claude Code, or run: tools/play_golf.sh script"; exit 1; }

PORT="${WAI_MIND_PORT:-$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')}"
export WAI_MIND_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
(cd "$ROOT/mind" && exec uv run worldai-mind --port "$PORT") &
MIND_PID=$!
trap 'kill $MIND_PID 2>/dev/null || true' EXIT
for _ in $(seq 150); do  # the first run also installs the service
  python3 -c "import socket; socket.create_connection(('127.0.0.1', $PORT), 0.2)" 2>/dev/null && break
  sleep 0.2
done
WAI_MIND_URL="ws://127.0.0.1:$PORT" "$GODOT" --path "$ROOT/godot" --resolution "$SIZE" "$SCENE"
