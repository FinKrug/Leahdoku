--!strict
-- Leahdle rules: a Wordle-style game. Pure Luau (no Roblox APIs), so tests run it in the CLI.
--
-- Marks for one guess are a 5-character string, one letter per tile:
--   "G" right letter, right spot     "Y" in the word, somewhere else     "B" not in the word
-- Duplicate letters follow Wordle exactly: greens are matched first, then each remaining copy
-- of a letter in the answer can light up at most one yellow, left to right. So a guess with two
-- E's against an answer with one E shows one colored E and one gray E.
--
-- A game is a plain table (see Game) so the screen can save and restore it easily.

local WordsLists = require(script.Parent.Parent.Words.WordsLists)
local WordsRng = require(script.Parent.Parent.Words.WordsRng)

local LeahdleEngine = {}

LeahdleEngine.WORD_LENGTH = 5
LeahdleEngine.MAX_GUESSES = 6
LeahdleEngine.PRACTICE_ANSWER = "HEART"
-- How many recent unlimited answers to avoid repeating.
LeahdleEngine.RECENT_LIMIT = 150

export type Game = {
	answer: string,
	guesses: { string },
	marks: { string },
	status: string, -- "playing" | "won" | "lost"
	hint: number?, -- the tile position (1-5) a hint revealed, if one was used
}

export type SubmitResult = {
	ok: boolean,
	reason: string?, -- "short" | "notword" | "over" when not ok
	marks: string?,
	won: boolean,
	lost: boolean,
}

-- Colors one guess against the answer (both 5 uppercase letters).
function LeahdleEngine.score(guess: string, answer: string): string
	local n = #answer
	local result = table.create(n, "B")
	local left: { [string]: number } = {} -- answer letters not matched by a green
	for i = 1, n do
		local a = string.sub(answer, i, i)
		if string.sub(guess, i, i) == a then
			result[i] = "G"
		else
			left[a] = (left[a] or 0) + 1
		end
	end
	for i = 1, n do
		if result[i] ~= "G" then
			local g = string.sub(guess, i, i)
			local count = left[g]
			if count and count > 0 then
				result[i] = "Y"
				left[g] = count - 1
			end
		end
	end
	return table.concat(result)
end

function LeahdleEngine.normalize(word: string): string
	return string.upper((string.gsub(word, "%s", "")))
end

function LeahdleEngine.isValidGuess(word: string): boolean
	local w = LeahdleEngine.normalize(word)
	return #w == LeahdleEngine.WORD_LENGTH
		and string.find(w, "[^A-Z]") == nil
		and WordsLists.isLeahdleWord(w)
end

function LeahdleEngine.isAnswer(word: string): boolean
	local w = LeahdleEngine.normalize(word)
	for _, a in WordsLists.leahdleAnswers() do
		if a == w then
			return true
		end
	end
	return false
end

-- Today's word for a daily seed (Schema.gameDaySeed("leahdle", dayKey)). Same for both players.
function LeahdleEngine.dailyAnswer(seed: number): string
	local answers = WordsLists.leahdleAnswers()
	local rng = WordsRng.new(seed)
	return answers[rng:int(1, #answers)]
end

-- A word for unlimited mode. `easy` picks from the most common words (her first games);
-- `recent` lists answers she's had lately, which are skipped when possible.
function LeahdleEngine.randomAnswer(seed: number, easy: boolean?, recent: { string }?): string
	local answers = WordsLists.leahdleAnswers()
	local pool = if easy then WordsLists.leahdleEasyCount() else #answers
	local skip: { [string]: boolean } = {}
	if recent then
		for _, w in recent do
			skip[w] = true
		end
	end
	local rng = WordsRng.new(seed)
	local pick = answers[rng:int(1, pool)]
	for _ = 1, 60 do
		if not skip[pick] then
			break
		end
		pick = answers[rng:int(1, pool)]
	end
	return pick
end

function LeahdleEngine.newGame(answer: string): Game
	return { answer = string.upper(answer), guesses = {}, marks = {}, status = "playing", hint = nil }
end

-- Rebuilds a game from saved guesses (each must be a valid guess; play stops at a win or the
-- sixth guess). Bad guesses are dropped rather than failing the whole restore.
function LeahdleEngine.restore(answer: string, guesses: { string }, hint: number?): Game
	local game = LeahdleEngine.newGame(answer)
	for _, g in guesses do
		if game.status ~= "playing" then
			break
		end
		if LeahdleEngine.isValidGuess(g) then
			LeahdleEngine.submit(game, g)
		end
	end
	if hint and hint >= 1 and hint <= LeahdleEngine.WORD_LENGTH and hint % 1 == 0 then
		game.hint = hint
	end
	return game
end

function LeahdleEngine.submit(game: Game, word: string): SubmitResult
	if game.status ~= "playing" then
		return { ok = false, reason = "over", won = game.status == "won", lost = game.status == "lost" }
	end
	local w = LeahdleEngine.normalize(word)
	if #w < LeahdleEngine.WORD_LENGTH then
		return { ok = false, reason = "short", won = false, lost = false }
	end
	if not LeahdleEngine.isValidGuess(w) then
		return { ok = false, reason = "notword", won = false, lost = false }
	end
	local marks = LeahdleEngine.score(w, game.answer)
	table.insert(game.guesses, w)
	table.insert(game.marks, marks)
	if w == game.answer then
		game.status = "won"
	elseif #game.guesses >= LeahdleEngine.MAX_GUESSES then
		game.status = "lost"
	end
	local status: string = game.status
	return { ok = true, marks = marks, won = status == "won", lost = status == "lost" }
end

local RANK: { [string]: number } = { B = 1, Y = 2, G = 3 }

-- Best mark seen for every guessed letter, for coloring the keyboard. A letter that is green
-- anywhere stays green; yellow beats gray.
function LeahdleEngine.keyStates(game: Game): { [string]: string }
	local states: { [string]: string } = {}
	for i, guess in game.guesses do
		local marks = game.marks[i]
		for j = 1, #guess do
			local letter = string.sub(guess, j, j)
			local mark = string.sub(marks, j, j)
			local old = states[letter]
			if old == nil or RANK[mark] > RANK[old] then
				states[letter] = mark
			end
		end
	end
	return states
end

-- The first tile position she hasn't found (no green there yet), or nil if every spot is known
-- or a hint was already used.
function LeahdleEngine.hintPosition(game: Game): number?
	if game.hint or game.status ~= "playing" then
		return nil
	end
	for pos = 1, LeahdleEngine.WORD_LENGTH do
		local known = false
		for _, marks in game.marks do
			if string.sub(marks, pos, pos) == "G" then
				known = true
				break
			end
		end
		if not known then
			return pos
		end
	end
	return nil
end

-- Uses the puzzle's one hint. Returns (position, letter) or nil.
function LeahdleEngine.useHint(game: Game): (number?, string?)
	local pos = LeahdleEngine.hintPosition(game)
	if not pos then
		return nil, nil
	end
	game.hint = pos
	return pos, string.sub(game.answer, pos, pos)
end

-- The shareable color grid (no letters): rows of G/Y/B joined by ".", plus ".H" when a hint
-- was used. At most 6*5 + 5 + 2 = 37 characters, within Schema's 64.
function LeahdleEngine.grid(game: Game): string
	local text = table.concat(game.marks, ".")
	if game.hint then
		text ..= ".H"
	end
	return text
end

-- Reads a grid back: (rows of marks, hintUsed). Junk rows are skipped.
function LeahdleEngine.parseGrid(grid: any): ({ string }, boolean)
	local rows: { string } = {}
	local hint = false
	if type(grid) ~= "string" or #grid > 64 then
		return rows, false
	end
	for part in string.gmatch(grid, "[^%.]+") do
		if part == "H" then
			hint = true
		elseif #part == LeahdleEngine.WORD_LENGTH and not string.find(part, "[^GYB]") then
			if #rows < LeahdleEngine.MAX_GUESSES then
				table.insert(rows, part)
			end
		end
	end
	return rows, hint
end

-- Recent unlimited answers live in the game's extra save as one string of 5-letter words.
function LeahdleEngine.unpackRecent(text: any): { string }
	local out: { string } = {}
	if type(text) ~= "string" then
		return out
	end
	for i = 1, #text - 4, 5 do
		table.insert(out, string.sub(text, i, i + 4))
	end
	return out
end

-- Adds an answer to the front of the recent list (string form), keeping the newest ones.
function LeahdleEngine.pushRecent(text: any, answer: string): string
	local list = LeahdleEngine.unpackRecent(text)
	table.insert(list, 1, answer)
	while #list > LeahdleEngine.RECENT_LIMIT do
		table.remove(list)
	end
	return table.concat(list)
end

return LeahdleEngine
