#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR/server"

JULIA_BIN="${JULIA_BIN:-julia}"
if ! command -v "$JULIA_BIN" >/dev/null 2>&1; then
  if [[ -x "$ROOT_DIR/.venv/bin/julia" ]]; then
    JULIA_BIN="$ROOT_DIR/.venv/bin/julia"
  else
    echo "Julia binary not found. Set JULIA_BIN or add julia to PATH." >&2
    exit 1
  fi
fi

"$JULIA_BIN" --project=. -e 'using Pkg; Pkg.instantiate(); using Server; Server.start(host=get(ENV, "HOST", "127.0.0.1"), port=parse(Int, get(ENV, "PORT", "8080")))'
