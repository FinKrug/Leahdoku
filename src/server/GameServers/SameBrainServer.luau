--!strict
-- Same Brain on the server: runs the partner's answers through Roblox's text filter before
-- they're sent to the other player (Roblox requires filtering any text one user typed that
-- another user sees). Called by the foundation's GetPartner as
--   preparePublic(public, fromUserId, toUserId, viewerExtra?) -> public'
-- where `public` is SameBrainSave.publicExtra(extra) of `fromUserId`'s save and `viewerExtra` is
-- `toUserId`'s own extra. For days both have finished it also adds `matched`: which answers mean
-- the same thing (SameBrainJudge). That has to happen here, where both unfiltered answers are.
--
-- * Every answer: TextService:FilterStringAsync(text, fromUserId, PrivateChat), then
--   result:GetNonChatStringForUserAsync(toUserId). Each string has its own pcall; a failure
--   shows "(hidden)" (and isn't cached, so it's tried again next time).
-- * Roblox only filters text whose author is in THIS server, and these two usually play at
--   different times. So shareAnswers filters a player's answers while they're here (when they
--   finish a round, and on joining for rounds that still need it) and keeps the filtered copies
--   in the Same Brain DataStore. preparePublic uses those when it can't filter an answer itself.
-- * Filtered strings are cached per (from, to, day, answer) for the server's lifetime, so the
--   GetPartner polling doesn't re-filter. In Roblox the strings of one call are filtered in
--   parallel (a first call has up to 80 strings).
-- * Prompts (the day's questions) aren't user text: they're kept only if every one of them is
--   in this server's prompt list, otherwise dropped.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local SameBrainSave = require(Shared.Games.SameBrain.SameBrainSave)
local SameBrainLogic = require(Shared.Games.SameBrain.SameBrainLogic)
local SameBrainPrompts = require(Shared.Games.SameBrain.SameBrainPrompts)
local SameBrainJudge = require(script.Parent.SameBrainJudge)

local SameBrainServer = {}

local HIDDEN = SameBrainLogic.HIDDEN
local MAX_CACHE = 4000 -- entries; the cache is cleared when it grows past this
local PARALLEL_TIMEOUT = 10 -- seconds one preparePublic waits for its filter and AI calls

-- Test hooks: a fake TextService, a fake filter context, and sequential mode.
SameBrainServer._textService = nil :: any
SameBrainServer._context = nil :: any
SameBrainServer._sequential = false
SameBrainServer._studio = nil :: boolean?

local cache: { [string]: string } = {}
local cacheSize = 0
local stats = { filtered = 0, cached = 0, failed = 0 }
local lastFailure = "" -- why the last filter call failed (for the server log)

local promptSet: { [string]: boolean }? = nil
local function knownPrompt(p: string): boolean
	if promptSet == nil then
		local set: { [string]: boolean } = {}
		for _, list in { SameBrainPrompts.all(), SameBrainPrompts.playful } do
			for _, text in list do
				set[text] = true
			end
		end
		for _, list in SameBrainPrompts.special do
			for _, text in list do
				set[text] = true
			end
		end
		promptSet = set
	end
	return (promptSet :: { [string]: boolean })[p] == true
end

local function textService(): any
	if SameBrainServer._textService == nil then
		SameBrainServer._textService = game:GetService("TextService")
	end
	return SameBrainServer._textService
end

local function filterContext(): any
	return SameBrainServer._context or Enum.TextFilterContext.PrivateChat
end

local function cacheKey(fromUserId: number, toUserId: number, day: string, text: string): string
	return string.format("%d|%d|%s|%s", fromUserId, toUserId, day, text)
end

-- One answer, filtered for `toUserId`. Yields (in Roblox). Never errors.
function SameBrainServer.filterAnswer(
	text: string,
	fromUserId: number,
	toUserId: number,
	day: string
): string
	if text == "" then
		return ""
	end
	local key = cacheKey(fromUserId, toUserId, day, text)
	local hit = cache[key]
	if hit then
		stats.cached += 1
		return hit
	end
	local ok, result = pcall(function()
		local filtered = textService():FilterStringAsync(text, fromUserId, filterContext())
		local forUser, text2 = pcall(function()
			return filtered:GetNonChatStringForUserAsync(toUserId)
		end)
		-- The version that's fine for everyone, if Roblox can't tell about the reader right now.
		return if forUser then text2 else filtered:GetNonChatStringForBroadcastAsync()
	end)
	if not ok or type(result) ~= "string" then
		stats.failed += 1
		lastFailure = tostring(result)
		return HIDDEN
	end
	local clean = SameBrainLogic.cleanAnswer(result)
	if clean == "" then
		clean = HIDDEN -- filtered to nothing: still show that there was an answer
	end
	if cacheSize >= MAX_CACHE then
		cache = {}
		cacheSize = 0
	end
	cache[key] = clean
	cacheSize += 1
	stats.filtered += 1
	return clean
end

----------------------------------------------------------------------------------------------
-- Filtered copies, for when the author isn't in the reader's server

-- What the store holds under shownKey: day -> the answers and how the reader may see them.
type Shown = { [string]: { answers: { string }, shown: { string } } }

local function shownKey(fromUserId: number, toUserId: number): string
	return string.format("shown_%d_%d", fromUserId, toUserId)
end

local function cleanShown(raw: any): Shown
	local out: Shown = {}
	if type(raw) ~= "table" then
		return out
	end
	for day, entry in raw do
		if
			SameBrainLogic.isDayKey(day)
			and type(entry) == "table"
			and type(entry.answers) == "table"
			and type(entry.shown) == "table"
		then
			local answers: { string }, shown: { string } = {}, {}
			for i = 1, SameBrainLogic.countFor(day) do
				answers[i] = SameBrainLogic.cleanAnswer(entry.answers[i])
				shown[i] = SameBrainLogic.cleanAnswer(entry.shown[i])
			end
			out[day] = { answers = answers, shown = shown }
		end
	end
	return out
end

-- Whether every answer of a round has a usable filtered copy in `entry`.
local function isShared(entry: any, answers: { string }): boolean
	if entry == nil then
		return false
	end
	for i, text in answers do
		if entry.answers[i] ~= text or (text ~= "" and entry.shown[i] == HIDDEN) then
			return false
		end
	end
	return true
end

local function inStudio(): boolean
	if SameBrainServer._studio == nil then
		SameBrainServer._studio = game:GetService("RunService"):IsStudio()
	end
	return SameBrainServer._studio == true
end

local shared: { [string]: Shown } = {} -- what this server knows is in the store

-- Filters `fromUserId`'s finished rounds for `toUserId` and stores the filtered copies. Call it
-- while `fromUserId` is in this server. Yields; does nothing for rounds already done. Returns
-- false when something is still missing and it's worth trying again shortly.
function SameBrainServer.shareAnswers(fromUserId: number, toUserId: number, extra: any): boolean
	local public = SameBrainSave.publicExtra(extra)
	local ds = SameBrainJudge.store()
	-- Studio doesn't really filter text, so its copies must never reach the live game.
	if public == nil or next(public.rounds) == nil or not ds or inStudio() then
		return true
	end
	local key = shownKey(fromUserId, toUserId)
	if shared[key] == nil then
		local ok, raw = pcall(function()
			return ds:GetAsync(key)
		end)
		if not ok then
			return false
		end
		shared[key] = cleanShown(raw)
	end
	local known = shared[key]
	local fresh: Shown = {}
	local hidden = 0
	for day, round in public.rounds do
		if not isShared(known[day], round.answers) then
			local shown: { string } = {}
			for i, text in round.answers do
				shown[i] = SameBrainServer.filterAnswer(text, fromUserId, toUserId, day)
				if shown[i] == HIDDEN then
					hidden += 1
				end
			end
			fresh[day] = { answers = round.answers, shown = shown }
		end
	end
	if next(fresh) == nil then
		return true
	end
	if hidden > 0 then
		SameBrainJudge._warn(
			`[SameBrain] {hidden} answers of {fromUserId} couldn't be filtered: {lastFailure}`
		)
	end
	local ok, err = pcall(function()
		ds:UpdateAsync(key, function(old: any): any
			local all = cleanShown(old)
			for day, entry in fresh do
				all[day] = entry
			end
			for day in all do
				if public.rounds[day] == nil then
					all[day] = nil -- older than anything the other player can still open
				end
			end
			shared[key] = all
			return all
		end)
	end)
	if not ok then
		shared[key] = nil
		SameBrainJudge._warn(`[SameBrain] could not save filtered answers: {err}`)
		return false
	end
	return hidden == 0
end

-- Fills in the answers this server couldn't filter from the stored copies.
local function fillFromStore(rounds: { [string]: any }, raw: any, from: number, to: number)
	local missing = false
	for day, round in rounds do
		for i, text in round.answers do
			missing = missing or (text == HIDDEN and raw[day].answers[i] ~= HIDDEN)
		end
	end
	local ds = if missing then SameBrainJudge.store() else nil
	if not ds then
		return
	end
	local ok, value = pcall(function()
		return ds:GetAsync(shownKey(from, to))
	end)
	local stored = cleanShown(if ok then value else nil)
	for day, round in rounds do
		local entry = stored[day]
		for i, text in round.answers do
			local original = raw[day].answers[i]
			if
				text == HIDDEN
				and entry
				and entry.answers[i] == original
				and entry.shown[i] ~= ""
			then
				round.answers[i] = entry.shown[i]
				if entry.shown[i] ~= HIDDEN then
					cache[cacheKey(from, to, day, original)] = entry.shown[i]
					cacheSize += 1
				end
			end
		end
	end
end

-- Runs every job; in Roblox at the same time (waits up to PARALLEL_TIMEOUT), in tests in order.
local function runAll(jobs: { () -> () })
	if SameBrainServer._sequential then
		for _, job in jobs do
			job()
		end
		return
	end
	local pending = #jobs
	for _, job in jobs do
		task.spawn(function()
			pcall(job)
			pending -= 1
		end)
	end
	local start = os.clock()
	while pending > 0 and os.clock() - start < PARALLEL_TIMEOUT do
		task.wait(0.05)
	end
end

local function knownPrompts(list: { string }?): { string }?
	if list == nil then
		return nil
	end
	for _, p in list do
		if not knownPrompt(p) then
			return nil
		end
	end
	return list
end

-- The contract hook. Returns a new table; answers that can't be filtered become "(hidden)".
function SameBrainServer.preparePublic(
	public: any,
	fromUserId: number,
	toUserId: number,
	viewerExtra: any?
): any
	if type(fromUserId) ~= "number" or type(toUserId) ~= "number" then
		return nil
	end
	local clean = SameBrainSave.sanitizePublic(public)
	local viewer = SameBrainSave.publicExtra(viewerExtra) or { rounds = {} }
	local out = { rounds = {} :: { [string]: any } }
	local jobs: { () -> () } = {}
	for day, round in clean.rounds do
		local answers: { string } = {}
		for i, text in round.answers do
			answers[i] = if text == "" then "" else HIDDEN -- until filtered
			if text ~= "" then
				table.insert(jobs, function()
					answers[i] = SameBrainServer.filterAnswer(text, fromUserId, toUserId, day)
				end)
			end
		end
		local sent = {
			answers = answers,
			vetoes = table.clone(round.vetoes),
			submittedAt = round.submittedAt,
			prompts = knownPrompts(round.prompts),
			matched = nil :: { number }?,
		}
		out.rounds[day] = sent
		local mine = viewer.rounds[day]
		if mine then
			-- Always in user id order, so both players' servers ask the same question.
			local viewerFirst = toUserId < fromUserId
			local first = if viewerFirst then mine else round
			local second = if viewerFirst then round else mine
			local prompts = knownPrompts(first.prompts) or knownPrompts(second.prompts)
			-- The rules' matches stand in if the AI is slow or unavailable.
			sent.matched = (SameBrainJudge.split(prompts, first.answers, second.answers))
			table.insert(jobs, function()
				sent.matched = SameBrainJudge.matches(
					day,
					math.min(fromUserId, toUserId),
					math.max(fromUserId, toUserId),
					prompts,
					first.answers,
					second.answers
				)
			end)
		end
	end
	runAll(jobs)
	fillFromStore(out.rounds, clean.rounds, fromUserId, toUserId)
	return out
end

-- Tests only.
function SameBrainServer._reset()
	cache = {}
	cacheSize = 0
	stats.filtered, stats.cached, stats.failed = 0, 0, 0
	promptSet = nil
	shared = {}
end

function SameBrainServer._stats(): { filtered: number, cached: number, failed: number }
	return table.clone(stats)
end

return SameBrainServer
