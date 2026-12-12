#!/usr/bin/env bash
# Runs every test suite with the standalone Luau CLI, outside Roblox.
# Usage (from the project folder):  bash tools/run_tests.sh
# Set LUAU to the CLI's path if `luau` isn't on PATH.
#
# Game code uses Roblox-style requires (require(script.Parent.X), require(Shared.Save.Schema)).
# Each suite copies the files it needs into a temp folder and rewrites those into string
# requires. Game suites under tests/games/<name>/ list their files in a `files` text file
# (one path per line, relative to the project folder) next to their *.test.luau.
set -euo pipefail
shopt -s nullglob
LUAU="${LUAU:-luau}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FAILED=0

rewrite() {
	# Turn Roblox requires into ./Name requires inside a flat temp folder:
	# require(script.Parent.X), require(script.Parent.Parent.Games.Zip.ZipSave), require(script.X)
	# and require(Shared.Save.Schema) all become require("./<last name>").
	sed -i -E \
		-e 's/require\(script(\.Parent)+\.([A-Za-z0-9_]+\.)*([A-Za-z0-9_]+)\)/require(".\/\3")/g' \
		-e 's/require\(script\.([A-Za-z0-9_]+)\)/require(".\/\1")/g' \
		-e 's/require\(Shared\.([A-Za-z0-9_]+\.)*([A-Za-z0-9_]+)\)/require(".\/\2")/g' \
		-e '/^local Shared = game/d' \
		"$@"
}

# Save/Schema.luau requires Save/GameSaves.luau, Config/Games.luau and every game's save module
# (which may require other files in its game folder), so any suite that copies Schema gets
# these too. A file the suite already copied is never replaced.
schema_deps() {
	local dest="$1" f
	for f in src/shared/Save/GameSaves.luau src/shared/Config/Games.luau src/shared/Games/*/*.luau; do
		[ -e "$dest/$(basename "$f")" ] || cp "$f" "$dest/"
	done
}

run() {
	local name="$1" dir="$2" file="$3"
	if (cd "$dir" && "$LUAU" "$file"); then
		echo "ok   $name"
	else
		echo "FAIL $name"
		FAILED=1
	fi
}

# Leahdoku session rules
T=$(mktemp -d)
cp src/shared/Engine/*.luau src/shared/Save/Schema.luau src/client/Game/Session.luau \
	tests/session.test.luau "$T/"
schema_deps "$T"
rewrite "$T"/*.luau
run session "$T" session.test.luau

# Leahdoku hints
T=$(mktemp -d)
cp src/shared/Engine/*.luau tests/hint.test.luau "$T/"
rewrite "$T"/*.luau
run hint "$T" hint.test.luau

# Server logic (save, games, rate limit, handlers)
T=$(mktemp -d)
cp src/shared/Save/*.luau src/server/RateLimit.luau src/server/Handlers.luau \
	src/server/SaveStore.luau tests/FakeRoblox.luau tests/server_logic.test.luau \
	tests/games_save.test.luau src/shared/Config/Characters.luau "$T/"
schema_deps "$T"
rewrite "$T"/*.luau
sed -i '1i local game, task, warn, Enum, os = require("./FakeRoblox").globals()' "$T/SaveStore.luau"
run server_logic "$T" server_logic.test.luau
run games_save "$T" games_save.test.luau

# Per-game suites: tests/games/<name>/*.test.luau + a `files` list
if [ -d tests/games ]; then
	for g in tests/games/*/; do
		[ -d "$g" ] || continue
		name=$(basename "$g")
		T=$(mktemp -d)
		if [ -f "$g/files" ]; then
			while IFS= read -r f; do
				[ -z "$f" ] && continue
				case "$f" in \#*) continue ;; esac
				cp $f "$T/"
			done <"$g/files"
		fi
		if [ -f "$T/Schema.luau" ] || [ -f "$T/GameSaves.luau" ]; then
			schema_deps "$T"
		fi
		suite=("$g"/*.luau)
		if [ ${#suite[@]} -gt 0 ]; then
			cp "${suite[@]}" "$T/"
		fi
		copied=("$T"/*.luau)
		if [ ${#copied[@]} -gt 0 ]; then
			rewrite "${copied[@]}"
		fi
		for t in "$g"/*.test.luau; do
			run "$name/$(basename "$t")" "$T" "$(basename "$t")"
		done
	done
fi

if [ "$FAILED" -ne 0 ]; then
	echo "SOME TESTS FAILED"
	exit 1
fi
echo "ALL TESTS PASSED"
