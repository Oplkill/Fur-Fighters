#!/usr/bin/env bash
# Loopback preview only. Use the HTTPS reverse proxy for a public site.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
if [[ ! -s build/web/index.html || ! -s build/web/index.pck || ! -s build/web/index.wasm ]]; then
  printf 'Export the Web preset to build/web first. See deploy/README.md.\n' >&2
  exit 1
fi
python3 -B deploy/relay/server.py --origin http://127.0.0.1:9080 --origin http://localhost:9080 &
relay=$!
python3 -B -m http.server 9080 --bind 127.0.0.1 --directory build/web &
site=$!
trap 'kill "$relay" "$site" 2>/dev/null || true' EXIT
printf 'Game http://127.0.0.1:9080/  |  Desktop Internet address ws://127.0.0.1:9081/relay\n'
wait -n "$relay" "$site"
