--!strict
-- Tests for src/server/GameServerHooks.luau's safety rule: Same Brain's `public` (answers a
-- player typed) is only ever sent after its preparePublic hook (TextService filtering) ran.
-- If SameBrainServer is missing, broken, or has no preparePublic, nil is sent, never the raw
-- answers. Other games without a hook pass their `public` through unchanged.
-- Run by tools/run_tests.sh (only the paths that need no Roblox APIs are exercised here).

local Hooks = require("./GameServerHooks")

local passed, failed = 0, 0
local function check(cond: any, msg: string)
	if cond then
		passed += 1
	else
		failed += 1
		print("FAIL: " .. msg)
	end
end

local raw = { rounds = { ["2026-12-25"] = { answers = { "unfiltered text" } } } }

-- SameBrainServer not found (e.g. renamed or not synced by Rojo).
Hooks._setModule("samebrain", "none")
check(Hooks.preparePublic("samebrain", raw, 1, 2) == nil, "missing hook module: nothing sent")

-- Found, but it doesn't export preparePublic.
Hooks._setModule("samebrain", { somethingElse = true })
check(Hooks.preparePublic("samebrain", raw, 1, 2) == nil, "no preparePublic: nothing sent")

-- Failed to load.
Hooks._setModule("samebrain", "broken")
check(Hooks.preparePublic("samebrain", raw, 1, 2) == nil, "broken module: nothing sent")

-- A game with no typed text and no hook still shares its public as-is.
Hooks._setModule("zip", "none")
local zipPublic = { best = 1 }
check(Hooks.preparePublic("zip", zipPublic, 1, 2) == zipPublic, "zip passes through")
check(Hooks.preparePublic("zip", nil, 1, 2) == nil, "nil stays nil")

check(Hooks.MUST_PREPARE.samebrain == true, "Same Brain must be filtered")

print(`samebrain hooks: {passed} passed, {failed} failed`)
if failed > 0 then
	error("samebrain hooks tests failed")
end
