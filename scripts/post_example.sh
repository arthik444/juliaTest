#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLANT_JSON="$ROOT_DIR/examples/plant_spec_chilled_water_v0.json"
SCENARIO_JSON="$ROOT_DIR/examples/scenario_basic.json"
URL="${1:-http://127.0.0.1:8080/simulate}"
JULIA_BIN="${JULIA_BIN:-julia}"

if ! command -v "$JULIA_BIN" >/dev/null 2>&1; then
  if [[ -x "$ROOT_DIR/.venv/bin/julia" ]]; then
    JULIA_BIN="$ROOT_DIR/.venv/bin/julia"
  else
    echo "Julia binary not found. Set JULIA_BIN or add julia to PATH." >&2
    exit 1
  fi
fi

TMP_PAYLOAD="$(mktemp)"
trap 'rm -f "$TMP_PAYLOAD"' EXIT

printf '{"plant":' > "$TMP_PAYLOAD"
cat "$PLANT_JSON" >> "$TMP_PAYLOAD"
printf ',"scenario":' >> "$TMP_PAYLOAD"
cat "$SCENARIO_JSON" >> "$TMP_PAYLOAD"
printf '}' >> "$TMP_PAYLOAD"

curl -sS -X POST "$URL" \
  -H 'Content-Type: application/json' \
  --data-binary "@$TMP_PAYLOAD" \
  | "$JULIA_BIN" --project="$ROOT_DIR/server" -e 'using JSON3; data = JSON3.read(read(stdin, String)); JSON3.pretty(stdout, data); println()'
