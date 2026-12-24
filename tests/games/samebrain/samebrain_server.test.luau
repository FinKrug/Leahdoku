--!strict
-- Tests for src/server/GameServers/SameBrainServer.luau with a fake TextService: every answer
-- is filtered per recipient, results are cached, failures become "(hidden)" and aren't cached,
-- prompts are kept only when they're real prompts. Run by tools/run_tests.sh.

local Server = require("./SameBrainServer")
local Prompts = require("./SameBrainPrompts")

local passed, failed = 0, 0

local function check(cond: any, msg: string)
	if cond then
		passed += 1
	else
		failed += 1
		print("FAIL: " .. msg)
	end
end

local function eq(a: any, b: any, msg: string)
	check(a == b, `{msg} (expected {tostring(b)}, got {tostring(a)})`)
end

-- Fake TextService: "filters" by replacing the word "badword" with hashes. Words listed in
-- `failFilter` make FilterStringAsync throw; words in `failGet` make the per-user call throw.
local calls = { filter = 0, get = 0 }
local log: { string } = {}
local failFilter: { [string]: boolean } = {}
local failGet: { [string]: boolean } = {}

local fake = {}
function fake.FilterStringAsync(_self: any, text: string, fromUserId: number, context: any)
	calls.filter += 1
	assert(context == "PrivateChat", "uses the private chat context")
	if failFilter[text] then
		error("filter is down")
	end
	return {
		GetNonChatStringForUserAsync = function(_r: any, toUserId: number): string
			calls.get += 1
			table.insert(log, `{fromUserId}->{toUserId}:{text}`)
			if failGet[text] then
				error("throttled")
			end
			return (string.gsub(text, "badword", "#######"))
		end,
	}
end

Server._textService = fake
Server._context = "PrivateChat"
Server._sequential = true

local LEAH, FINLEY = 379541433, 3236670365
local P = Prompts.all()

local function public(): any
	return {
		rounds = {
			["2026-12-25"] = {
				answers = { "Banana", "badword pie", "", "Pikachu", "fail me" },
				vetoes = { 2, 2, 7 },
				submittedAt = 1766700000,
				prompts = { P[1], P[2], P[3], P[4], P[5] },
			},
			["2026-12-24"] = {
				answers = { "Apple", "", "", "", "" },
				submittedAt = 1766600000,
				prompts = { P[1], P[2], "A prompt I made up", P[4], P[5] },
			},
			["2026-12-23"] = { answers = { "secret in progress" }, submittedAt = 0 },
		},
	}
end

do
	Server._reset()
	failGet["fail me"] = true
	local out = Server.preparePublic(public(), LEAH, FINLEY)
	local r = out.rounds["2026-12-25"]
	eq(r.answers[1], "Banana", "clean answer passes")
	eq(r.answers[2], "####### pie", "filtered answer")
	eq(r.answers[3], "", "blank stays blank (not filtered)")
	eq(r.answers[5], "(hidden)", "failure -> (hidden)")
	eq(table.concat(r.vetoes, ","), "2", "vetoes cleaned")
	eq(r.submittedAt, 1766700000, "submittedAt kept")
	eq(#r.prompts, 5, "real prompts kept")
	eq(out.rounds["2026-12-24"].prompts, nil, "unknown prompt drops the prompts list")
	eq(out.rounds["2026-12-23"], nil, "unsubmitted round never sent")
	eq(calls.filter, 5, "5 strings filtered (4 + 1 on the other day)")
	check(log[1] and string.find(log[1], `{LEAH}->{FINLEY}`, 1, true), "author and recipient ids")

	-- Again: everything that worked comes from the cache; the failure is retried.
	local before = calls.filter
	local again = Server.preparePublic(public(), LEAH, FINLEY)
	eq(calls.filter - before, 1, "only the failed answer is filtered again")
	eq(again.rounds["2026-12-25"].answers[2], "####### pie", "cached result")
	eq(again.rounds["2026-12-25"].answers[5], "(hidden)", "still hidden while it fails")
	failGet["fail me"] = nil
	local third = Server.preparePublic(public(), LEAH, FINLEY)
	eq(third.rounds["2026-12-25"].answers[5], "fail me", "recovers once the filter works")
	local stats = Server._stats()
	local statLine = `stats ({stats.cached} cached, {stats.failed} failed)`
	check(stats.cached >= 8 and stats.failed == 2, statLine)

	-- A different recipient is filtered separately (filtering is per user).
	local b4 = calls.filter
	Server.preparePublic(public(), LEAH, 12345)
	eq(calls.filter - b4, 5, "new recipient filters again")

	-- FilterStringAsync itself failing is handled too.
	Server._reset()
	failFilter["Banana"] = true
	local f = Server.preparePublic(public(), FINLEY, LEAH)
	eq(f.rounds["2026-12-25"].answers[1], "(hidden)", "FilterStringAsync error -> (hidden)")
	eq(f.rounds["2026-12-25"].answers[4], "Pikachu", "other answers unaffected")
	failFilter["Banana"] = nil

	-- Filtered to nothing still shows there was an answer.
	Server._reset()
	local oldGet = fake.FilterStringAsync
	fake.FilterStringAsync = function(_s: any, _t: string, _f: number, _c: any)
		return {
			GetNonChatStringForUserAsync = function(): string
				return "   "
			end,
		}
	end
	local empty = Server.preparePublic(public(), LEAH, FINLEY)
	eq(empty.rounds["2026-12-25"].answers[1], "(hidden)", "filtered to blank -> (hidden)")
	-- Non-string result.
	fake.FilterStringAsync = function(_s: any, _t: string, _f: number, _c: any)
		return {
			GetNonChatStringForUserAsync = function(): any
				return 42
			end,
		}
	end
	Server._reset()
	local weird = Server.preparePublic(public(), LEAH, FINLEY)
	eq(weird.rounds["2026-12-25"].answers[1], "(hidden)", "non-string result -> (hidden)")
	fake.FilterStringAsync = oldGet

	-- Junk in, nothing breaks.
	Server._reset()
	local junk = Server.preparePublic("junk", LEAH, FINLEY)
	check(junk ~= nil and next(junk.rounds) == nil, "junk public -> empty rounds")
	eq(Server.preparePublic(public(), "x" :: any, FINLEY), nil, "bad user id -> nil")
	local huge = { rounds = {} :: any }
	for d = 1, 300 do
		huge.rounds[string.format("2026-%02d-%02d", (d % 12) + 1, (d % 28) + 1)] = {
			answers = { string.rep("z", 500), "b", "c", "d", "e" },
			submittedAt = 5,
		}
	end
	local b5 = calls.filter
	local h = Server.preparePublic(huge, LEAH, FINLEY)
	local n = 0
	for _, round in h.rounds do
		n += 1
		check(#round.answers[1] <= 32, "answers capped before filtering")
	end
	check(n <= 8, `oversized public trimmed to 8 rounds (got {n})`)
	check(calls.filter - b5 <= 40, "at most 40 filter calls for one partner view")
end

-- A special day's prompts reach the partner (they aren't in Prompts.all()).
do
	Server._reset()
	local xmas = Prompts.special["2026-12-25"]
	local out = Server.preparePublic({
		rounds = {
			["2026-12-25"] = {
				answers = { "Rudolph", "Hot cocoa", "Carrot", "The Grinch", "Open presents" },
				submittedAt = 1766700000,
				prompts = table.clone(xmas),
			},
		},
	}, LEAH, FINLEY)
	local r = out.rounds["2026-12-25"]
	check(r ~= nil and r.prompts ~= nil, "special prompts are kept")
	for i = 1, 5 do
		eq(r.prompts and r.prompts[i], xmas[i], "special prompt arrives whole")
	end
end

print(`samebrain server: {passed} passed, {failed} failed`)
if failed > 0 then
	error("samebrain server tests failed")
end
