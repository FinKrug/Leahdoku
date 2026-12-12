#!/usr/bin/env bash
# Type-checks src/ against the Roblox API with luau-lsp (needs rojo, luau-lsp and the
# Roblox definitions file). Usage: bash tools/typecheck.sh [path-filter]
# "Unknown require" errors from WaitForChild-style requires are expected and filtered out.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DEFS="${RBX_DEFS:-/opt/rbxdefs/globalTypes.d.luau}"
rojo sourcemap default.project.json -o /tmp/leahdoku-sourcemap.json >/dev/null
luau-lsp analyze --sourcemap=/tmp/leahdoku-sourcemap.json --definitions="$DEFS" \
	--no-strict-dm-types src/ 2>&1 |
	grep -v "Unknown require" | grep -v "Unknown type '[A-Za-z]*\.[A-Za-z]*'" |
	grep -v "error-type" | grep "${1:-.}" || true
