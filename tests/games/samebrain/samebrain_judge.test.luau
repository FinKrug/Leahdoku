--!strict
-- Tests for src/server/GameServers/SameBrainJudge.luau with a fake TextGenerator and DataStore:
-- only pairs the rules can't match are asked about, both players get the same verdict, and a
-- broken model falls back to the rules. Run by tools/run_tests.sh.

local Judge = require("./SameBrainJudge")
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

local function list(t: any): string
	return if type(t) == "table" then table.concat(t, ",") else tostring(t)
end

-- Fakes --------------------------------------------------------------------------------------
local asked: { string } = {}
local answer: any = "" -- what the model says; a function errors or computes
local generator = {
	GenerateTextAsync = function(_self: any, request: any): any
		table.insert(asked, request.UserPrompt)
		if type(answer) == "function" then
			return answer()
		end
		return { GeneratedText = answer }
	end,
}
local saved: { [string]: any } = {}
local storeDown = false
local store = {
	GetAsync = function(_self: any, key: string): any
		if storeDown then
			error("503")
		end
		return saved[key]
	end,
	UpdateAsync = function(_self: any, key: string, fn: (any) -> any)
		if storeDown then
			error("503")
		end
		local new = fn(saved[key])
		if new ~= nil then
			saved[key] = new
		end
	end,
}
Judge._generator = generator
Judge._store = store
Judge._warn = function() end
Judge._sequential = true

local function reset()
	Judge._reset()
	table.clear(asked)
	table.clear(saved)
	storeDown = false
end

local DAY = "2026-12-26"
local LEAH, FINLEY = 379541433, 3236670365
local P = { "Name a fruit", "A fast food restaurant", "Something soft", "A bird", "A sport" }
local A = { "Banana", "Golden Arches", "my blanket", "", "football" }
local B = { "banana!", "McDonald's", "a fuzzy blanket", "Robin", "soccer" }

-- parse --------------------------------------------------------------------------------------
eq(list(Judge.parse("2: YES\n3: no\n5: Yes", { 2, 3, 5 })), "2,5", "plain reply")
eq(list(Judge.parse("Item **2**: **YES**\nItem 3 - NO.", { 2, 3 })), "2", "decorated reply")
eq(Judge.parse("2: YES", { 2, 3 }), nil, "a missing verdict is a failure")
eq(Judge.parse("2: maybe\n3: no", { 2, 3 }), nil, "an unclear verdict is a failure")
eq(Judge.parse("", { 1 }), nil, "empty reply")
eq(Judge.parse(nil, { 1 }), nil, "no reply")

-- Only what the rules can't settle is asked, once ----------------------------------------------
do
	reset()
	answer = "2: YES\n3: YES\n5: NO"
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1,2,3", "rules + AI")
	eq(#asked, 1, "asked once")
	check(not string.find(asked[1], "anana", 1, true), "the easy match isn't asked about")
	check(not string.find(asked[1], "Robin", 1, true), "a skipped prompt isn't asked about")
	check(string.find(asked[1], "Prompt: A fast food restaurant", 1, true), "prompt is included")
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1,2,3", "same verdict again")
	eq(#asked, 1, "from memory")

	-- Another server (empty memory) reads the saved verdict, even if the AI would now disagree.
	Judge._reset()
	answer = "2: NO\n3: NO\n5: NO"
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1,2,3", "saved verdict wins")
	eq(#asked, 1, "not asked again")

	-- Two servers asking at the same moment: the first one saved wins for both.
	reset()
	answer = function(): any
		saved[string.format("%s_%d_%d", DAY, LEAH, FINLEY)] = { key = asked[#asked], yes = { 2 } }
		return { GeneratedText = "2: NO\n3: YES\n5: NO" }
	end
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1,2", "the other server's verdict")

	-- Different answers for the same day (a reset save) are judged afresh.
	answer = "2: NO\n3: NO\n5: YES"
	local B2 = table.clone(B)
	B2[5] = "american football"
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B2)), "1,5", "new answers, new verdict")

	-- Nothing open: no question at all.
	reset()
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, A)), "1,2,3,5", "identical rounds")
	eq(#asked, 0, "nothing to ask")
end

-- A ten-prompt round: indexes past 5 are judged too.
do
	reset()
	local ta, tb = {}, {}
	for i = 1, 10 do
		ta[i], tb[i] = "left" .. string.rep("q", i), "right" .. string.rep("z", i)
	end
	answer = "1: NO\n2: NO\n3: NO\n4: NO\n5: NO\n6: NO\n7: YES\n8: NO\n9: NO\n10: YES"
	eq(list(Judge.matches("2026-12-29", LEAH, FINLEY, nil, ta, tb)), "7,10", "ten prompts judged")
	Judge._reset()
	eq(list(Judge.matches("2026-12-29", LEAH, FINLEY, nil, ta, tb)), "7,10", "and saved")
	eq(#asked, 1, "asked once")
end

-- Trouble --------------------------------------------------------------------------------------
do
	reset()
	answer = function(): any
		error("HTTP 403 (Forbidden)")
	end
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1", "model down: rules only")
	eq(next(saved), nil, "a failure isn't saved")
	Judge.matches(DAY, LEAH, FINLEY, P, A, B)
	eq(#asked, 1, "not asked again right away")

	-- A refusal: asked again one by one, so only the answer it won't discuss is left out.
	reset()
	answer = function(): any
		local q = asked[#asked]
		if string.find(q, "Golden Arches", 1, true) then
			return { GeneratedText = "I'm sorry, but I can't assist with that request." }
		end
		local n = string.match(q, "Item (%d)")
		return { GeneratedText = `Content generated by AI, may make mistakes. {n}: YES` }
	end
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1,3,5", "one refusal doesn't sink the rest")
	eq(#asked, 4, "once together, then one by one")
	Judge._reset()
	Judge.matches(DAY, LEAH, FINLEY, P, A, B)
	eq(#asked, 4, "a refusal is settled, not asked forever")

	-- The connection dropping halfway isn't a verdict.
	reset()
	answer = function(): any
		if #asked > 2 then
			error("HTTP 500")
		end
		return { GeneratedText = "No comment" }
	end
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1", "half-judged: rules only for now")
	eq(next(saved), nil, "and nothing is saved")

	reset()
	storeDown = true
	answer = "2: YES\n3: NO\n5: NO"
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1,2", "works without the DataStore")
	Judge.matches(DAY, LEAH, FINLEY, P, A, B)
	eq(#asked, 1, "still remembered on this server")

	reset()
	saved[string.format("%s_%d_%d", DAY, LEAH, FINLEY)] = "junk"
	eq(list(Judge.matches(DAY, LEAH, FINLEY, P, A, B)), "1,2", "junk in the store is ignored")
end

-- Through SameBrainServer: both players see the same matches --------------------------------------
do
	reset()
	Server._textService = {
		FilterStringAsync = function(_s: any, text: string): any
			return {
				GetNonChatStringForUserAsync = function(): string
					return if text == "Golden Arches" then "###### ######" else text
				end,
			}
		end,
	}
	Server._context = "PrivateChat"
	Server._sequential = true
	Server._reset()
	local prompts = Prompts.all()
	local five = { prompts[1], prompts[9], prompts[3], prompts[4], prompts[5] }
	local function extra(answers: { string }): any
		return { rounds = { [DAY] = { answers = answers, submittedAt = 1766700000, prompts = five } } }
	end
	answer = "2: YES\n3: NO\n5: NO"
	local toFinley = Server.preparePublic(extra(A), LEAH, FINLEY, extra(B)).rounds[DAY]
	Judge._reset() -- Leah is on another server
	local toLeah = Server.preparePublic(extra(B), FINLEY, LEAH, extra(A)).rounds[DAY]
	eq(list(toFinley.matched), "1,2", "Finley's view")
	eq(list(toLeah.matched), "1,2", "Leah's view is the same")
	eq(#asked, 1, "one question for both")
	eq(toFinley.answers[2], "###### ######", "answers are still filtered")
	check(string.find(asked[1], "Golden Arches", 1, true), "compared before filtering")

	-- Before the viewer has played, nothing about matches is sent.
	local early = Server.preparePublic(extra(A), LEAH, FINLEY, nil).rounds[DAY]
	eq(early.matched, nil, "no matches until both have played")
	local unfinished = extra(B)
	unfinished.rounds[DAY].submittedAt = 0
	early = Server.preparePublic(extra(A), LEAH, FINLEY, unfinished).rounds[DAY]
	eq(early.matched, nil, "nor while the viewer is still playing")
end

-- Filtered copies: Roblox only filters text whose author is in the server -------------------------
do
	reset()
	Server._reset()
	Server._studio = false
	local here: { [number]: boolean } = {}
	local calls = 0
	Server._textService = {
		FilterStringAsync = function(_s: any, text: string, from: number): any
			calls += 1
			if not here[from] then
				error("The sender must be connected to the current server")
			end
			return {
				GetNonChatStringForUserAsync = function(): string
					error("the reader is offline")
				end,
				GetNonChatStringForBroadcastAsync = function(): string
					return (string.gsub(text, "badword", "#######"))
				end,
			}
		end,
	}
	answer = "1: YES\n2: YES\n3: YES\n4: YES\n5: YES"
	local function extra(answers: { string }): any
		return { rounds = { [DAY] = { answers = answers, submittedAt = 1766700000 } } }
	end
	local hers = extra({ "Banana", "badword pie", "", "Robin", "soccer" })
	local his = extra({ "banana", "pie", "sand", "robin", "Football" })

	-- She played before her answers were ever filtered: hidden, but the match still counts.
	local r = Server.preparePublic(hers, LEAH, FINLEY, his).rounds[DAY]
	eq(r.answers[1], "(hidden)", "author away and nothing stored: hidden")
	check(table.find(r.matched, 1) and table.find(r.matched, 4), "matches don't need the text")

	-- She's online: her answers get filtered and stored.
	here[LEAH] = true
	eq(Server.shareAnswers(LEAH, FINLEY, hers), true, "all shared")
	here[LEAH] = nil
	Server._reset() -- he's on another server
	r = Server.preparePublic(hers, LEAH, FINLEY, his).rounds[DAY]
	eq(r.answers[1], "Banana", "readable while she's away")
	eq(r.answers[2], "####### pie", "still filtered")
	eq(r.answers[3], "", "skipped stays skipped")
	local before = calls
	Server.preparePublic(hers, LEAH, FINLEY, his)
	eq(calls, before, "remembered on this server")

	-- Sharing again does nothing; a changed answer is never shown with an old copy.
	here[LEAH] = true
	Server._reset()
	before = calls
	Server.shareAnswers(LEAH, FINLEY, hers)
	eq(calls, before, "already stored")
	here[LEAH] = nil
	local changed = extra({ "Mango", "badword pie", "", "Robin", "soccer" })
	eq(Server.preparePublic(changed, LEAH, FINLEY, his).rounds[DAY].answers[1], "(hidden)", "not stored")

	-- A failed filter isn't kept as final: the next visit repairs it.
	reset()
	Server._reset()
	eq(Server.shareAnswers(LEAH, FINLEY, hers), false, "asks to be tried again")
	here[LEAH] = true
	eq(Server.shareAnswers(LEAH, FINLEY, hers), true, "works on the next try")
	here[LEAH] = nil
	Server._reset()
	eq(Server.preparePublic(hers, LEAH, FINLEY, his).rounds[DAY].answers[4], "Robin", "repaired")

	-- Studio doesn't filter, so it never writes; no DataStore is fine too.
	reset()
	Server._reset()
	Server._studio = true
	here[LEAH] = true
	Server.shareAnswers(LEAH, FINLEY, hers)
	eq(next(saved), nil, "nothing stored from Studio")
	Server._studio = false
	Judge._store = false
	Server.shareAnswers(LEAH, FINLEY, hers)
	Judge._store = store
end

print(`samebrain judge: {passed} passed, {failed} failed`)
if failed > 0 then
	error("samebrain judge tests failed")
end
