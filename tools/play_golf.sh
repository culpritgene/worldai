#!/usr/bin/env bash
# Play golf against an AI golfer while an AI World runs the course.
#   tools/play_golf.sh           # Claude Code plays both (needs a signed-in `claude`)
#   tools/play_golf.sh script    # scripts play both; no model, no service
#   tools/play_golf.sh watch     # two AI golfers compete, you watch
#   tools/play_golf.sh record [film.mp4]   # the same, filmed without a sound in the room
# Every match with AIs keeps a folder with all of it: match.jsonl (what happened),
# decisions.jsonl (what each AI was sent, its answer, tokens and cost), seen/ (its
# pictures). Beside the film, or in runs/. tools/match_tokens.py sums it up.
# Filming takes as long as the models think plus the drawing; thinking is cut out.
# See godot/games/golf/README.md for keys and switches.
# On macOS GODOT defaults to the app bundle's binary.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
SCENE="res://games/golf/golf_game.tscn"
SIZE="${WAI_WINDOW:-1440x810}"

"$GODOT" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
ARGS=()
case "${1:-}" in
  watch|record) export WAI_GOLF_CONFIG="${WAI_GOLF_CONFIG:-res://games/golf/competition_config.json}" ;;
esac
if [ "${1:-}" = "record" ]; then
  mkdir -p "$(dirname "${2:-golf_match.mp4}")"
  FILM="$(cd "$(dirname "${2:-golf_match.mp4}")" && pwd)/$(basename "${2:-golf_match.mp4}")"
  SIZE="${WAI_WINDOW:-1280x720}"
  ARGS=(--audio-driver Dummy --fixed-fps 30 --write-movie "${FILM%.*}.ogv")
fi

# The engine writes Ogg; make it something every player opens.
to_mp4() {
  [ -n "${FILM:-}" ] || return 0
  local ffmpeg=(ffmpeg)
  command -v ffmpeg >/dev/null || ffmpeg=("$(uv run --no-project --with imageio-ffmpeg python -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())')")
  "${ffmpeg[@]}" -y -loglevel error -i "${FILM%.*}.ogv" -c:v libx264 -crf 23 -preset medium -pix_fmt yuv420p -c:a aac -b:a 128k -movflags +faststart "$FILM"
  rm "${FILM%.*}.ogv"
  echo "film: $FILM"
}
if [ "${1:-}" = "script" ]; then
  exec "$GODOT" --path "$ROOT/godot" --resolution "$SIZE" "$SCENE"
fi

command -v uv >/dev/null || { echo "uv is missing: https://docs.astral.sh/uv/"; exit 1; }
command -v "${WAI_CLAUDE_BIN:-claude}" >/dev/null || { echo "The claude command is missing. Install Claude Code, or run: tools/play_golf.sh script"; exit 1; }

export WAI_MATCH_DIR="${WAI_MATCH_DIR:-$ROOT/runs/golf_$(date +%Y-%m-%d_%H%M%S)}"
[ -z "${FILM:-}" ] || export WAI_MATCH_DIR="${FILM%.*}_log"
if [ -e "$WAI_MATCH_DIR/match.jsonl" ]; then echo "$WAI_MATCH_DIR already holds a match; choose another name."; exit 1; fi
mkdir -p "$WAI_MATCH_DIR"
export WAI_DECISION_LOG="$WAI_MATCH_DIR/decisions.jsonl"

PORT="${WAI_MIND_PORT:-$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')}"
export WAI_MIND_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
(cd "$ROOT/mind" && exec uv run worldai-mind --port "$PORT") &
MIND_PID=$!
trap 'kill $MIND_PID 2>/dev/null || true' EXIT
for _ in $(seq 150); do  # the first run also installs the service
  python3 -c "import socket; socket.create_connection(('127.0.0.1', $PORT), 0.2)" 2>/dev/null && break
  sleep 0.2
done
WAI_MIND_URL="ws://127.0.0.1:$PORT" "$GODOT" --path "$ROOT/godot" --resolution "$SIZE" ${ARGS[@]+"${ARGS[@]}"} "$SCENE"
to_mp4
echo "log: $WAI_MATCH_DIR"
python3 "$ROOT/tools/match_tokens.py" "$WAI_MATCH_DIR" > "$WAI_MATCH_DIR/tokens.txt" && echo "tokens: $WAI_MATCH_DIR/tokens.txt"
