#!/usr/bin/env bash
# Run every test: Godot headless tests, Python tests (incl. the log contract),
# and the end-to-end test with Godot talking to a live mind service.
#   GODOT=/path/to/godot tools/test.sh
# On macOS GODOT defaults to the app bundle's binary.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
export WAI_RUNS_DIR="$ROOT/runs/test"
PORT="${WAI_MIND_PORT:-8765}"

echo "== import Godot project"
"$GODOT" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true

echo "== Godot tests"
"$GODOT" --headless --path "$ROOT/godot" -s tests/run_tests.gd

echo "== Godot real-time and 3D pilot tests"
"$GODOT" --headless --fixed-fps 60 --path "$ROOT/godot" -s tests/run_pilot_tests.gd

echo "== Golf tests"
"$GODOT" --headless --fixed-fps 60 --path "$ROOT/godot" -s tests/run_golf_tests.gd

echo "== Python tests"
(cd "$ROOT/mind" && uv run pytest -q)

echo "== end-to-end: Godot <-> mind service"
export WAI_MIND_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
export WAI_CLAUDE_BIN="$ROOT/mind/tests/fake_claude.py"  # Claude Code minds without a model
(cd "$ROOT/mind" && uv run worldai-mind --port "$PORT") &
MIND_PID=$!
trap 'kill $MIND_PID 2>/dev/null || true' EXIT
for _ in $(seq 50); do
  python3 -c "import socket; socket.create_connection(('127.0.0.1', $PORT), 0.2)" 2>/dev/null && break
  sleep 0.2
done
WAI_MIND_URL="ws://127.0.0.1:$PORT" "$GODOT" --headless --path "$ROOT/godot" -s tests/run_tests.gd
WAI_MIND_URL="ws://127.0.0.1:$PORT" "$GODOT" --headless --fixed-fps 60 --path "$ROOT/godot" -s tests/run_pilot_tests.gd
WAI_TEST=none WAI_MIND_URL="ws://127.0.0.1:$PORT" "$GODOT" --headless --fixed-fps 60 --path "$ROOT/godot" -s tests/run_golf_tests.gd
WAI_TEST=none WAI_GOLF_TEST_MIND=claude_code:sonnet WAI_MIND_URL="ws://127.0.0.1:$PORT" "$GODOT" --headless --fixed-fps 60 --path "$ROOT/godot" -s tests/run_golf_tests.gd
