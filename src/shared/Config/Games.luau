--!strict
-- Every game in the hub, in the order the Today screen shows them. Pure Luau (no Roblox APIs):
-- the server, the client and the test runner all read it. See docs/GAMES.md.
--
-- `icon` is a character id from Config/Characters (the card's sticker). `accent` is an index
-- into Theme.regions: the soft color behind that sticker and around the game's cards.
-- `lobby` is the screen Home opens for the game (default "GameLobby" with { game = id }).

export type HowToCard = { title: string, body: string }

export type GameDef = {
	id: string,
	name: string,
	blurb: string, -- one short line for the card
	screen: string, -- router screen name
	icon: string,
	accent: number,
	lobby: string?,
	hasUnlimited: boolean,
	hasPractice: boolean,
	hasHint: boolean,
	scoreLabel: string?, -- "points" / "moves"...; nil = time only
	lowerScoreIsBetter: boolean?,
	timeless: boolean?, -- results have no meaningful time or score (shown as "played")
	reviewDaily: boolean?, -- a finished daily can be opened again (her answers, the comparison)
	howTo: { HowToCard },
}

-- The result shape Schema stores (see Schema.GameResult); repeated here so this module needs
-- nothing else.
type Result = { time: number, won: boolean, score: number?, grid: string? }

local list: { GameDef } = {
	{
		id = "leahdoku",
		name = "Leahdoku",
		blurb = "One piece per row, column and color",
		screen = "Game",
		lobby = "LeahdokuLobby",
		icon = "chiikawa",
		accent = 1,
		hasUnlimited = true,
		hasPractice = false,
		hasHint = true,
		howTo = {
			{
				title = "One of each",
				body = "Put exactly one piece in every row, every column and every color.",
			},
			{
				title = "No touching",
				body = "Pieces can't touch each other, not even at the corners.",
			},
			{
				title = "Tap, hold, drag",
				body = "Tap a cell to go empty → × → piece. Hold to place a piece. "
					.. "Drag to paint ×s.",
			},
		},
	},
	{
		id = "samebrain",
		name = "Same Brain",
		blurb = "Do you two think alike?",
		screen = "SameBrain",
		icon = "usagi",
		accent = 6,
		hasUnlimited = false,
		hasPractice = true,
		hasHint = false,
		timeless = true,
		reviewDaily = true,
		howTo = {
			{
				title = "Five prompts",
				body = "You both get the same five prompts, like \"Name a fruit\". "
					.. "Type one answer for each, with 25 seconds per prompt.",
			},
			{
				title = "Think alike",
				body = "Once you've both played, your answers show side by side. "
					.. "Answers that mean the same thing score points.",
			},
			{
				title = "Bonus and veto",
				body = "A good answer the other one didn't think of earns a bonus. "
					.. "You can veto any of their answers that don't count.",
			},
		},
	},
	{
		id = "leahdle",
		name = "Leahdle",
		blurb = "Guess the secret five-letter word",
		screen = "Leahdle",
		icon = "hamster_glasses",
		accent = 3,
		hasUnlimited = true,
		hasPractice = true,
		hasHint = true,
		scoreLabel = "guesses", -- recorded on wins only
		lowerScoreIsBetter = true,
		howTo = {
			{
				title = "Guess the word",
				body = "Find the secret five-letter word in six guesses. "
					.. "Type any real word and tap Enter.",
			},
			{
				title = "Read the colors",
				body = "Pink: right letter, right spot. Honey: it's in the word, "
					.. "but somewhere else. Gray: not in the word at all.",
			},
			{
				title = "Same word for you two",
				body = "You both get the same word each day, so you can compare after. "
					.. "Unlimited mode has as many extra words as you like.",
			},
		},
	},
	{
		id = "hive",
		name = "Word hive",
		blurb = "Make words around the center letter",
		screen = "Hive",
		icon = "hamster_lollipop_hat",
		accent = 4,
		hasUnlimited = true,
		hasPractice = true,
		hasHint = true,
		scoreLabel = "points", -- a daily counts as won from "Nice" up
		howTo = {
			{
				title = "Make words",
				body = "Use the seven letters to make words of four letters or more. "
					.. "You can use a letter more than once.",
			},
			{
				title = "Always the center",
				body = "Every word has to include the letter in the middle.",
			},
			{
				title = "Collect points",
				body = "Longer words are worth more. Find as many as you can, "
					.. "there's no rush!",
			},
		},
	},
	{
		id = "zip",
		name = "Zip",
		blurb = "One line through every number",
		screen = "Zip",
		icon = "hamster_unicorn_rainbow",
		accent = 2,
		hasUnlimited = true,
		hasPractice = true,
		hasHint = true,
		howTo = {
			{
				title = "One line",
				body = "Draw a single line through the grid, starting at 1.",
			},
			{
				title = "Count up",
				body = "Pass through the numbers in order: 1, then 2, then 3, "
					.. "all the way to the last one.",
			},
			{
				title = "Fill every cell",
				body = "The line has to cover every cell exactly once. "
					.. "Drag back over it to undo.",
			},
		},
	},
	{
		id = "pairs",
		name = "Connect the pairs",
		blurb = "Link the matching stickers",
		screen = "Pairs",
		icon = "hamster_kissy_lashes",
		accent = 8,
		hasUnlimited = true,
		hasPractice = true,
		hasHint = true,
		howTo = {
			{
				title = "Match the stickers",
				body = "Draw a line from each sticker to its twin.",
			},
			{
				title = "No crossing",
				body = "Lines can't cross or overlap each other.",
			},
			{
				title = "Fill the board",
				body = "It's solved when every pair is linked and every cell has a line.",
			},
		},
	},
	{
		id = "memory",
		name = "Memory match",
		blurb = "Flip cards and find the pairs",
		screen = "Memory",
		icon = "hachiware",
		accent = 5,
		hasUnlimited = true,
		hasPractice = true,
		hasHint = true, -- a hint costs +2 moves
		scoreLabel = "moves",
		lowerScoreIsBetter = true,
		howTo = {
			{
				title = "Flip two",
				body = "Tap a card to flip it over, then tap another one.",
			},
			{
				title = "Find the twins",
				body = "A match stays face up. If they're different they flip back, "
					.. "so remember where they were!",
			},
			{
				title = "Quick and clever",
				body = "Match every pair to finish. Fewer moves and a faster time "
					.. "are your best scores.",
			},
		},
	},
}

local byId: { [string]: GameDef } = {}
local saveIds: { string } = {}
for _, def in list do
	byId[def.id] = def
	-- Leahdoku keeps its original save fields; every other game lives in data.games[id].
	if def.id ~= "leahdoku" then
		table.insert(saveIds, def.id)
	end
end

local Games = {
	list = list,
	byId = byId,
	saveIds = saveIds, -- ids stored in data.games (every game except Leahdoku), hub order
}

-- True for a game whose save lives in data.games (any registered game except Leahdoku).
function Games.usesGameSave(id: any): boolean
	return type(id) == "string" and id ~= "leahdoku" and byId[id] ~= nil
end

-- "1:42", or "1:02:03" past an hour.
function Games.formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s % 60)
	end
	return string.format("%d:%02d", m, s % 60)
end

-- Review fix: the singular of a score label, whether given plural or singular ("guesses" and
-- "guess" -> "guess", "moves" -> "move", "points" -> "point").
local function singularOf(label: string): string
	for _, ending in { "sses", "shes", "ches", "xes", "zes" } do
		if #label > #ending and string.sub(label, -#ending) == ending then
			return string.sub(label, 1, -3)
		end
	end
	if string.sub(label, -1) == "s" and string.sub(label, -2) ~= "ss" then
		return string.sub(label, 1, -2)
	end
	return label
end

-- Review fix: "1 guess", "4 guesses", "1 move", "18 moves", "0 points" (the old helper gave
-- "1 guesse"). `label` may be the plural or singular word.
function Games.countText(n: number, label: string): string
	local one = singularOf(label)
	if n == 1 then
		return `{n} {one}`
	end
	local last = string.sub(one, -1)
	local many = if last == "s" or last == "x" or last == "z" or string.sub(one, -2) == "ch"
			or string.sub(one, -2) == "sh"
		then one .. "es"
		else one .. "s"
	return `{n} {many}`
end

-- A short result line: "1:42", "42 points", "1:42 · 18 moves", "3 guesses".
-- Points games show only the score; time is left out when it is 0. Timeless games (Same Brain)
-- just say "played".
function Games.describeResult(def: GameDef?, result: Result): string
	if def and def.timeless and result.score == nil then
		return "played"
	end
	local label = def and def.scoreLabel
	local score = result.score
	if label and score ~= nil then
		local scoreText = Games.countText(score, label) -- Review fix: "1 guess", "4 guesses"
		-- Fewest-wins games (moves, guesses) are timed too, so show both.
		if result.time > 0 and def and def.lowerScoreIsBetter then
			return `{Games.formatTime(result.time)} · {scoreText}`
		end
		return scoreText
	end
	return Games.formatTime(result.time)
end

return Games
