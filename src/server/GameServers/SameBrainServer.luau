--!strict
-- Same Brain on the server: runs the partner's answers through Roblox's text filter before
-- they're sent to the other player (Roblox requires filtering any text one user typed that
-- another user sees). Called by the foundation's GetPartner as
--   preparePublic(public, fromUserId, toUserId) -> public'
-- where `public` is SameBrainSave.publicExtra(extra) of `fromUserId`'s save.
--
-- * Every answer: TextService:FilterStringAsync(text, fromUserId, PrivateChat), then
--   result:GetNonChatStringForUserAsync(toUserId). Each string has its own pcall; a failure
--   shows "(hidden)" (and isn't cached, so it's tried again next time).
-- * Filtered strings are cached per (from, to, day, answer) for the server's lifetime, so the
--   GetPartner polling doesn't re-filter. In Roblox the strings of one call are filtered in
--   parallel (a first call has up to 40 strings).
-- * Prompts (the day's questions) aren't user text: they're kept only if every one of them is
--   in this server's prompt list, otherwise dropped.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local SameBrainSave = require(Shared.Games.SameBrain.SameBrainSave)
local SameBrainLogic = require(Shared.Games.SameBrain.SameBrainLogic)
local SameBrainPrompts = require(Shared.Games.SameBrain.SameBrainPrompts)

local SameBrainServer = {}

local HIDDEN = SameBrainLogic.HIDDEN
local MAX_CACHE = 4000 -- entries; the cache is cleared when it grows past this
local PARALLEL_TIMEOUT = 10 -- seconds one preparePublic waits for its filter calls

-- Test hooks: a fake TextService, a fake filter context, and sequential mode.
SameBrainServer._textService = nil :: any
SameBrainServer._context = nil :: any
SameBrainServer._sequential = false

local cache: { [string]: string } = {}
local cacheSize = 0
local stats = { filtered = 0, cached = 0, failed = 0 }

local promptSet: { [string]: boolean }? = nil
local function knownPrompt(p: string): boolean
	if promptSet == nil then
		local set: { [string]: boolean } = {}
		for _, text in SameBrainPrompts.all() do
			set[text] = true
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
		return filtered:GetNonChatStringForUserAsync(toUserId)
	end)
	if not ok or type(result) ~= "string" then
		stats.failed += 1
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

-- The contract hook. Returns a new table; answers that can't be filtered become "(hidden)".
function SameBrainServer.preparePublic(public: any, fromUserId: number, toUserId: number): any
	if type(fromUserId) ~= "number" or type(toUserId) ~= "number" then
		return nil
	end
	local clean = SameBrainSave.sanitizePublic(public)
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
		local prompts: { string }? = nil
		if round.prompts then
			prompts = round.prompts
			for _, p in round.prompts do
				if not knownPrompt(p) then
					prompts = nil
					break
				end
			end
		end
		out.rounds[day] = {
			answers = answers,
			vetoes = table.clone(round.vetoes),
			submittedAt = round.submittedAt,
			prompts = prompts,
		}
	end
	runAll(jobs)
	return out
end

-- Tests only.
function SameBrainServer._reset()
	cache = {}
	cacheSize = 0
	stats.filtered, stats.cached, stats.failed = 0, 0, 0
	promptSet = nil
end

function SameBrainServer._stats(): { filtered: number, cached: number, failed: number }
	return table.clone(stats)
end

return SameBrainServer
