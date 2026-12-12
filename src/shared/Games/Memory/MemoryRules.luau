--!strict
-- Memory match rules: pure game state with no Roblox APIs (the view only shows it).
--
--   * At most two unmatched cards are face up at a time.
--   * Turning the second card counts one move. Equal faces stay up for good (a match);
--     different faces stay up as a "mismatch" until resolve() turns them back down (the view
--     calls it after a short look) or the next flip does it first.
--   * A matched or already face-up card can't be flipped.
--   * The game is won when every card is matched.
--   * hint() names one unmatched pair to peek at and costs HINT_COST moves.

local MemoryRules = {}

MemoryRules.HINT_COST = 2
MemoryRules.MAX_MOVES = 100000

export type State = {
	faces: { string },
	matched: { boolean },
	up: { number }, -- unmatched face-up cards, in flip order (0, 1 or 2)
	moves: number,
	hints: number,
	matchedCards: number,
	won: boolean,
}

-- kind:
--   "invalid"  nothing changed (reason: "won" | "range" | "matched" | "faceUp")
--   "flip"     first card of a pair turned up
--   "match"    second card turned up and it matches (pair = both indices)
--   "mismatch" second card turned up, no match (pair = both; both stay up until resolve)
--   "win"      the last match (pair = both)
-- hidden: a previous mismatch this flip turned back down first.
export type Result = {
	kind: string,
	index: number?,
	pair: { number }?,
	hidden: { number }?,
	reason: string?,
}

function MemoryRules.new(faces: { string }): State
	local matched: { boolean } = {}
	for i = 1, #faces do
		matched[i] = false
	end
	return {
		faces = table.clone(faces),
		matched = matched,
		up = {},
		moves = 0,
		hints = 0,
		matchedCards = 0,
		won = false,
	}
end

function MemoryRules.count(state: State): number
	return #state.faces
end

function MemoryRules.pairCount(state: State): number
	return #state.faces // 2
end

function MemoryRules.pairsFound(state: State): number
	return state.matchedCards // 2
end

function MemoryRules.isFaceUp(state: State, i: number): boolean
	if state.matched[i] then
		return true
	end
	return table.find(state.up, i) ~= nil
end

-- True while a mismatched pair is waiting to be turned back down.
function MemoryRules.hasPending(state: State): boolean
	return #state.up == 2
end

-- Turns a waiting mismatch back down. Returns the two indices, or nil if none was waiting.
function MemoryRules.resolve(state: State): { number }?
	if #state.up < 2 then
		return nil
	end
	local hidden = { state.up[1], state.up[2] }
	table.clear(state.up)
	return hidden
end

function MemoryRules.flip(state: State, i: number): Result
	if state.won then
		return { kind = "invalid", index = i, reason = "won" }
	end
	if type(i) ~= "number" or i % 1 ~= 0 or i < 1 or i > #state.faces then
		return { kind = "invalid", index = i, reason = "range" }
	end
	if state.matched[i] then
		return { kind = "invalid", index = i, reason = "matched" }
	end
	if table.find(state.up, i) then
		return { kind = "invalid", index = i, reason = "faceUp" }
	end

	local hidden = MemoryRules.resolve(state)
	table.insert(state.up, i)
	if #state.up == 1 then
		return { kind = "flip", index = i, hidden = hidden }
	end

	local a, b = state.up[1], state.up[2]
	state.moves = math.min(state.moves + 1, MemoryRules.MAX_MOVES)
	if state.faces[a] == state.faces[b] then
		state.matched[a] = true
		state.matched[b] = true
		state.matchedCards += 2
		table.clear(state.up)
		if state.matchedCards >= #state.faces then
			state.won = true
			return { kind = "win", index = i, pair = { a, b }, hidden = hidden }
		end
		return { kind = "match", index = i, pair = { a, b }, hidden = hidden }
	end
	return { kind = "mismatch", index = i, pair = { a, b }, hidden = hidden }
end

local function chargeHint(state: State)
	state.hints += 1
	state.moves = math.min(state.moves + MemoryRules.HINT_COST, MemoryRules.MAX_MOVES)
end

-- One unmatched pair to peek at, preferring cards that are both face down (lowest index
-- first); adds HINT_COST moves. Resolve a waiting mismatch before calling. Nil when won.
function MemoryRules.hint(state: State): { number }?
	if state.won then
		return nil
	end
	local fallback: { number }? = nil
	for a = 1, #state.faces do
		if not state.matched[a] then
			for b = a + 1, #state.faces do
				if not state.matched[b] and state.faces[b] == state.faces[a] then
					local downA = table.find(state.up, a) == nil
					local downB = table.find(state.up, b) == nil
					if downA and downB then
						chargeHint(state)
						return { a, b }
					end
					fallback = fallback or { a, b }
					break
				end
			end
		end
	end
	if fallback then
		chargeHint(state)
	end
	return fallback
end

---------------------------------------------------------------------------------------------
-- Saving. Face-up unmatched cards aren't saved: a resumed board starts with them face down.

-- "m" for each matched card, "." otherwise.
function MemoryRules.matchedString(state: State): string
	local parts = table.create(#state.faces, ".")
	for i = 1, #state.faces do
		if state.matched[i] then
			parts[i] = "m"
		end
	end
	return table.concat(parts)
end

export type Saved = { matched: string, moves: number, hints: number }

function MemoryRules.serialize(state: State): Saved
	return { matched = MemoryRules.matchedString(state), moves = state.moves, hints = state.hints }
end

-- Rebuilds a state from faces and a saved progress table. Matches that don't pair up (a
-- matched card whose twin isn't matched) are dropped, so a bad save can't break the board.
function MemoryRules.restore(faces: { string }, saved: any): State
	local state = MemoryRules.new(faces)
	if type(saved) ~= "table" then
		return state
	end
	local marks = saved.matched
	if type(marks) == "string" and #marks == #faces then
		-- Count matched cards per face; only an even number of them can be real pairs.
		local byFace: { [string]: { number } } = {}
		for i = 1, #faces do
			if string.sub(marks, i, i) == "m" then
				local list = byFace[faces[i]]
				if not list then
					list = {}
					byFace[faces[i]] = list
				end
				table.insert(list, i)
			end
		end
		for _, list in byFace do
			for k = 1, #list - (#list % 2) do
				state.matched[list[k]] = true
				state.matchedCards += 1
			end
		end
	end
	if type(saved.moves) == "number" and saved.moves == saved.moves then
		state.moves = math.clamp(math.floor(saved.moves), 0, MemoryRules.MAX_MOVES)
	end
	if type(saved.hints) == "number" and saved.hints == saved.hints then
		state.hints = math.clamp(math.floor(saved.hints), 0, 1000)
	end
	state.won = #faces > 0 and state.matchedCards >= #faces
	return state
end

return MemoryRules
