--!strict
-- Connect the pairs (Flow Free-style): link each pair of matching stickers with a line; lines
-- can't cross, and every cell must be filled.
--
-- params: { daily = true }      today's shared puzzle (same for both players)
--         { unlimited = true }  a fresh puzzle (difficulty from settings; her first 3 are Easy)
--         { resume = true }     continues data.games.pairs.current
--         { practice = true }   a fixed 4×4 with coach bubbles (not recorded or saved)
--
-- Rules live in Shared/Games/Pairs/PairsRules (pure); puzzles come from PairsGenerator.
-- PathBoard draws the grid and turns drags into PairsRules calls; this module wires them to
-- GameShell and DataClient and adds stickers, colors, sounds, haptics and the celebration.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local PairsFolder = Shared:WaitForChild("Games"):WaitForChild("Pairs")
local PairsGenerator = require(PairsFolder:WaitForChild("PairsGenerator") :: ModuleScript)
local PairsRules = require(PairsFolder:WaitForChild("PairsRules") :: ModuleScript)
local PairsSave = require(PairsFolder:WaitForChild("PairsSave") :: ModuleScript)

local Client = script.Parent.Parent.Parent
local GameShell = require(Client.UI.GameShell)
local PathBoard = require(Client.Game.PathBoard)

type Puzzle = PairsGenerator.Puzzle
type Rules = PairsRules.State
type Result = PairsRules.Result
type PathBoard = PathBoard.PathBoard

local GAME_ID = "pairs"
local DAILY_DIFFICULTY = "medium"
local SAVE_EVERY = 8 -- seconds between background saves while playing
local SOUND_GAP = 0.05
local BLOCK_GAP = 0.6
local TIP_SECONDS = 3.2

-- One soft but clearly different color per pair (lines, sticker discs and cell tints).
local PAIR_COLORS: { Color3 } = {
	Color3.fromRGB(255, 132, 172), -- pink
	Color3.fromRGB(106, 172, 245), -- sky
	Color3.fromRGB(96, 198, 136), -- mint
	Color3.fromRGB(246, 186, 64), -- butter
	Color3.fromRGB(166, 136, 240), -- lilac
	Color3.fromRGB(250, 146, 96), -- peach
	Color3.fromRGB(70, 192, 196), -- aqua
	Color3.fromRGB(222, 116, 214), -- orchid
	Color3.fromRGB(148, 178, 92), -- sage
	Color3.fromRGB(126, 146, 236), -- periwinkle
	Color3.fromRGB(238, 104, 110), -- coral
	Color3.fromRGB(186, 138, 104), -- cocoa
}

local WIN_TITLES =
	{ "All linked!", "Perfect pairs!", "Every sticker home!", "So tidy!", "You did it!" }

local function colorFor(k: number): Color3
	return PAIR_COLORS[(k - 1) % #PAIR_COLORS + 1]
end

local function tintFor(k: number): Color3
	return colorFor(k):Lerp(Color3.new(1, 1, 1), 0.72)
end

local function formatTime(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s % 60)
	end
	return string.format("%d:%02d", m, s % 60)
end

local function capitalize(text: string): string
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

local function plural(n: number, word: string): string
	return if n == 1 then `1 {word}` else `{n} {word}s`
end

---------------------------------------------------------------------------------------------
-- How to play (tiny animated boards)

-- A few sticker images for the demos (her enabled characters first).
local function demoImages(app: any): { string }
	local out: { string } = {}
	local ok, ids = pcall(function()
		return app.characters:enabledIds()
	end)
	if ok and type(ids) == "table" then
		for _, id in ids do
			local image = app.characters:imageFor(id)
			if type(image) == "string" and image ~= "" then
				table.insert(out, image)
			end
			if #out >= 4 then
				break
			end
		end
	end
	return out
end

-- A display-only board for a how-to card, with sticker pairs on it.
local function demoBoard(app: any, parent: Frame, size: number, pairs: { { number } }): PathBoard
	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.new(1, -16, 1, -16)
	holder.Parent = parent
	local board = PathBoard.new(app, holder, { size = size, maxSize = 140 })
	local images = demoImages(app)
	for k, pair in pairs do
		for _, cell in pair do
			board:setSticker(cell, images[k], colorFor(k))
		end
	end
	return board
end

local function demoDraw(
	board: PathBoard,
	k: number,
	cells: { number },
	tinted: { [number]: number }
)
	board:setLine(tostring(k), cells, colorFor(k), { knob = true })
	for cell, owner in tinted do
		if owner == k and not table.find(cells, cell) then
			tinted[cell] = nil
			board:setCellTint(cell, nil)
		end
	end
	if #cells >= 2 then
		for _, cell in cells do
			if tinted[cell] ~= k then
				tinted[cell] = k
				board:setCellTint(cell, tintFor(k))
			end
		end
	end
end

local function demoLoop(parent: Frame, round: (alive: (number) -> boolean) -> boolean)
	local function alive(seconds: number): boolean
		task.wait(seconds)
		return parent.Parent ~= nil
	end
	while parent.Parent do
		if not round(alive) then
			return
		end
	end
end

-- Draws pair k's line cell by cell.
local function demoTrace(
	board: PathBoard,
	k: number,
	cells: { number },
	tinted: { [number]: number },
	alive: (number) -> boolean,
	gap: number
): boolean
	for i = 1, #cells do
		demoDraw(board, k, table.move(cells, 1, i, 1, {}), tinted)
		if not alive(gap) then
			return false
		end
	end
	board:setLine(tostring(k), cells, colorFor(k), { knob = false })
	board:bounce(cells[1])
	board:bounce(cells[#cells])
	return true
end

local function howToCards(app: any): { any }
	return {
		{
			title = "Match the stickers",
			body = "Press a sticker and drag a line to its twin. "
				.. "Up, down, left and right; never diagonal.",
			demo = function(parent: Frame)
				-- 3×3: one pair, top-left to bottom-right around the edge.
				local board = demoBoard(app, parent, 3, { { 1, 9 } })
				local tinted: { [number]: number } = {}
				demoLoop(parent, function(alive)
					demoDraw(board, 1, {}, tinted)
					if not alive(0.5) then
						return false
					end
					if not demoTrace(board, 1, { 1, 2, 3, 6, 9 }, tinted, alive, 0.3) then
						return false
					end
					return alive(1.2)
				end)
			end,
		},
		{
			title = "No crossing",
			body = "Lines can't cross. Drawing over a line cuts it, so find a way around. "
				.. "Drag back to undo a step.",
			demo = function(parent: Frame)
				-- 4×4: pair 1 along row 2 (cells 5-7), pair 2 from the top (2) to the bottom (14).
				local board = demoBoard(app, parent, 4, { { 5, 7 }, { 2, 14 } })
				local tinted: { [number]: number } = {}
				demoLoop(parent, function(alive)
					demoDraw(board, 1, {}, tinted)
					demoDraw(board, 2, {}, tinted)
					if not alive(0.4) then
						return false
					end
					if not demoTrace(board, 1, { 5, 6, 7 }, tinted, alive, 0.28) then
						return false
					end
					-- Pair 2 cuts straight through pair 1...
					demoDraw(board, 2, { 2 }, tinted)
					if not alive(0.3) then
						return false
					end
					demoDraw(board, 2, { 2, 6 }, tinted)
					demoDraw(board, 1, { 5 }, tinted)
					board:shake(7)
					if not alive(0.7) then
						return false
					end
					-- ...backs off (pair 1 comes back) and goes around instead.
					demoDraw(board, 2, { 2 }, tinted)
					demoDraw(board, 1, { 5, 6, 7 }, tinted)
					board:setLine("1", { 5, 6, 7 }, colorFor(1), { knob = false })
					if not alive(0.4) then
						return false
					end
					local around = { 2, 3, 4, 8, 12, 16, 15, 14 }
					if not demoTrace(board, 2, around, tinted, alive, 0.22) then
						return false
					end
					return alive(1.2)
				end)
			end,
		},
		{
			title = "Fill the board",
			body = "It's solved when every pair is linked and every cell has a line through it. "
				.. "The pipes count shows how full it is.",
			demo = function(parent: Frame)
				-- 3×3 split into two lines: 1-2-3-6 and 7-4-5-8-9.
				local board = demoBoard(app, parent, 3, { { 1, 6 }, { 7, 9 } })
				local tinted: { [number]: number } = {}
				demoLoop(parent, function(alive)
					demoDraw(board, 1, {}, tinted)
					demoDraw(board, 2, {}, tinted)
					if not alive(0.4) then
						return false
					end
					if not demoTrace(board, 1, { 1, 2, 3, 6 }, tinted, alive, 0.25) then
						return false
					end
					if not demoTrace(board, 2, { 7, 4, 5, 8, 9 }, tinted, alive, 0.25) then
						return false
					end
					for c = 1, 9 do
						board:bounce(c)
					end
					return alive(1.4)
				end)
			end,
		},
	}
end

---------------------------------------------------------------------------------------------
-- Screen

local PairsScreen = {}
PairsScreen.howToCards = howToCards

type Mode = string -- "daily" | "unlimited" | "practice"

function PairsScreen.new(app: any)
	local theme = app.theme
	local colors = theme.colors
	local ui = app.ui
	local create = ui.create

	local state = {
		shown = false,
		token = 0,
		mode = "unlimited" :: Mode,
		puzzle = nil :: Puzzle?,
		rules = nil :: Rules?,
		board = nil :: PathBoard?,
		daily = nil :: string?,
		stickers = {} :: { string },
		started = false,
		tinted = {} :: { [number]: number }, -- cell -> pair whose tint it shows
		hints = 0,
		hintClear = nil :: (() -> ())?,
		lastSound = 0,
		lastBlock = 0,
		coachStage = 0,
		tipThread = nil :: thread?,
	}

	local screen: any = {}
	local startUnlimited: () -> ()
	local clearParked: () -> () -- Review fix: set below, used by onWin
	local onHint: () -> ()
	local updateButtonsEnabled: () -> ()

	local function goLobby()
		app.router:show("GameLobby", { game = GAME_ID })
	end

	local function gameSave(): any
		local ok, g = pcall(function()
			return app.data:gameSave(GAME_ID)
		end)
		return if ok and type(g) == "table" then g else { stats = { played = 0 } }
	end

	local shell = GameShell.new(app, {
		id = GAME_ID,
		title = "Connect the pairs",
		showTimer = true,
		onBack = goLobby,
		onHelp = function()
			GameShell.showHowTo(app, GAME_ID)
		end,
		onHint = function()
			onHint()
		end,
	})
	screen.shell = shell
	screen.frame = shell.frame

	-------------------------------------------------------------------------------------------
	-- Layout: pipes / pairs status over the board; Undo / Clear (and Skip in practice) below.

	local status: TextLabel = create("TextLabel", {
		Name = "Status",
		BackgroundTransparency = 1,
		Text = "",
		FontFace = theme.fonts.bold,
		TextSize = theme.textSize.small + 1,
		TextColor3 = colors.textMuted,
		Size = UDim2.new(1, 0, 0, 22),
		Parent = shell.content,
	})
	local boardArea: Frame = create("Frame", {
		Name = "BoardArea",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 28),
		Size = UDim2.new(1, -16, 1, -34),
		Parent = shell.content,
	})
	local buttons: Frame = create("Frame", {
		Name = "PairsButtons",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = shell.bottom,
	})
	ui.list(buttons, 10, true)

	-------------------------------------------------------------------------------------------
	-- Saving

	local function save()
		local rules, puzzle = state.rules, state.puzzle
		if not rules or not puzzle or state.mode == "practice" or rules.solved then
			return
		end
		if not state.started then
			return
		end
		pcall(function()
			app.data:saveGameCurrent(GAME_ID, {
				seed = puzzle.seed,
				size = puzzle.size,
				difficulty = puzzle.difficulty,
				lines = rules:serialize(),
				stickers = state.stickers,
				elapsed = math.floor(shell:getElapsed()),
				daily = state.daily,
			})
		end)
	end

	-------------------------------------------------------------------------------------------
	-- Tips and coach bubbles

	local function tip(text: string)
		if state.tipThread and coroutine.status(state.tipThread) == "suspended" then
			task.cancel(state.tipThread)
		end
		state.tipThread = nil
		shell:showCoach(text)
		if state.mode ~= "practice" then
			state.tipThread = task.delay(TIP_SECONDS, function()
				state.tipThread = nil
				shell:showCoach(nil)
			end)
		end
	end

	local function coach(stage: number, text: string)
		if state.mode == "practice" and stage > state.coachStage then
			state.coachStage = stage
			shell:showCoach(text)
		end
	end

	-------------------------------------------------------------------------------------------
	-- Drawing

	local function clearHint()
		if state.hintClear then
			state.hintClear()
			state.hintClear = nil
		end
	end

	local function updateStatus()
		local rules = state.rules
		if not rules then
			status.Text = ""
			return
		end
		status.Text = `Pairs {rules:connectedCount()} / {rules:pairCount()}   ·   `
			.. `Pipes {rules:pipesPercent()}%`
	end

	local function redraw()
		local rules, board = state.rules, state.board
		if not rules or not board then
			return
		end
		local want: { [number]: number } = {}
		for k, line in rules.lines do
			local complete = rules:isComplete(k)
			board:setLine(tostring(k), line, colorFor(k), {
				knob = rules.active == k and not complete,
			})
			if #line >= 2 then
				for _, cell in line do
					want[cell] = k
				end
			end
		end
		for cell, k in want do
			if state.tinted[cell] ~= k then
				state.tinted[cell] = k
				board:setCellTint(cell, tintFor(k))
			end
		end
		for cell in state.tinted do
			if want[cell] == nil then
				state.tinted[cell] = nil
				board:setCellTint(cell, nil)
			end
		end
		updateStatus()
	end

	local function sound(name: string)
		local now = os.clock()
		if now - state.lastSound >= SOUND_GAP then
			state.lastSound = now
			app.audio:play(name)
		end
	end

	-------------------------------------------------------------------------------------------
	-- Winning

	local function partnerLine(day: string, time: number): string?
		local ok, partner = pcall(function()
			return app.data:getPartner()
		end)
		if not ok or type(partner) ~= "table" then
			return nil
		end
		local name = if type(partner.name) == "string" then partner.name else "Your person"
		local summary = partner.summary
		local games = if type(summary) == "table" then summary.games else nil
		local theirGame = if type(games) == "table" then games[GAME_ID] else nil
		local daily = if type(theirGame) == "table" then theirGame.daily else nil
		local theirs = if type(daily) == "table" then daily[day] else nil
		if type(theirs) ~= "table" or type(theirs.time) ~= "number" then
			return `{name} hasn't linked today's yet ♥`
		end
		local note = if theirs.time > time
			then "you were faster!"
			elseif theirs.time < time then `{name} was faster!`
			else "a perfect tie!"
		return `{name}: {formatTime(theirs.time)} · {note}`
	end

	local function winImage(): string?
		local id = state.stickers[1]
		if not id then
			return nil
		end
		local ok, image = pcall(function()
			return app.characters:imageFor(id)
		end)
		return if ok and type(image) == "string" and image ~= "" then image else nil
	end

	local function onWin()
		local rules, board, puzzle = state.rules, state.board, state.puzzle
		if not rules or not board or not puzzle then
			return
		end
		local token = state.token
		clearHint()
		shell:setTimerRunning(false)
		shell:setHintEnabled(false)
		updateButtonsEnabled()
		redraw()
		local time = math.floor(shell:getElapsed())
		local order: { number } = {}
		for _, line in rules.lines do
			for _, cell in line do
				table.insert(order, cell)
			end
		end
		local duration = board:celebrate(order)
		app.audio:play("solved")
		app.haptics:celebrate()

		if state.mode == "practice" then
			shell:showCoach(nil)
			task.delay(duration, function()
				if state.token ~= token or not state.shown then
					return
				end
				shell:showWin({
					title = "You've got it!",
					lines = { "Every pair linked, every square filled.", "Now try a real one ♥" },
					image = winImage(),
					primary = { text = "Play a puzzle", onClick = startUnlimited },
					secondary = { text = "Done", onClick = goLobby },
				})
			end)
			return
		end

		pcall(function()
			app.data:saveGameCurrent(GAME_ID, false)
		end)
		local day = state.daily
		local ok, best = pcall(function()
			return app.data:recordGameResult(GAME_ID, { daily = day, time = time, won = true })
		end)
		if day then
			clearParked() -- Review fix: today's daily is recorded; nothing left to restore
		end
		local isBest = ok and best == true

		local partnerText: string? = nil
		local partnerDone = day == nil
		if day then
			task.spawn(function()
				partnerText = partnerLine(day, time)
				partnerDone = true
			end)
		end

		task.spawn(function()
			task.wait(duration)
			local waited = 0
			while not partnerDone and waited < 3 do
				waited += task.wait(0.1)
			end
			if state.token ~= token or not state.shown then
				return
			end
			local lines = { formatTime(time) }
			local detail = if state.daily
				then `Daily · {puzzle.size}×{puzzle.size}`
				else `{puzzle.size}×{puzzle.size} · {capitalize(puzzle.difficulty)}`
			if state.hints > 0 then
				detail ..= ` · {plural(state.hints, "hint")}`
			end
			table.insert(lines, detail)
			local stats = gameSave().stats
			if isBest then
				table.insert(lines, "New best time! ♥")
			elseif type(stats) == "table" and type(stats.bestTime) == "number" then
				table.insert(lines, `Best {formatTime(stats.bestTime)}`)
			end
			local title = WIN_TITLES[math.random(1, #WIN_TITLES)]
			if state.mode == "daily" then
				shell:showWin({
					title = title,
					lines = lines,
					partnerLine = partnerText,
					image = winImage(),
					primary = { text = "Done", onClick = goLobby },
					secondary = { text = "Play unlimited", onClick = startUnlimited },
				})
			else
				shell:showWin({
					title = title,
					lines = lines,
					image = winImage(),
					primary = { text = "Next puzzle", onClick = startUnlimited },
					secondary = { text = "Done", onClick = goLobby },
				})
			end
		end)
	end

	-------------------------------------------------------------------------------------------
	-- Reacting to moves

	local function startTimer()
		if not state.started then
			state.started = true
			shell:setTimerRunning(true)
		end
	end

	local function react(r: Result)
		local board, rules, puzzle = state.board, state.rules, state.puzzle
		if not board or not rules or not puzzle then
			return
		end
		if r.changed then
			clearHint()
			startTimer()
		end
		redraw() -- also moves the knob between lines
		local kind = r.kind
		if kind == "complete" and r.completed then
			local pair = puzzle.pairs[r.completed]
			app.audio:play("regionFilled")
			app.haptics:tap()
			board:bounce(pair[1])
			board:bounce(pair[2])
			coach(2, "Nice! Now link the other two. Lines can't cross.")
		elseif kind == "extend" then
			sound("place")
		elseif kind == "retract" then
			sound("clear")
		elseif kind == "start" or kind == "resume" then
			if r.cell then
				board:bounce(r.cell)
			end
			sound("mark")
		elseif kind == "blocked" then
			local now = os.clock()
			if now - state.lastBlock >= BLOCK_GAP then
				state.lastBlock = now
				app.audio:play("ruleBreak")
				app.haptics:thud()
				if r.cell then
					board:shake(r.cell)
				end
			end
		end
		if #r.cut > 0 then
			sound("clear")
		end
		if r.solved then
			onWin()
		elseif rules:connectedCount() == rules:pairCount() and rules:pipesPercent() < 100 then
			if state.mode == "practice" then
				state.coachStage = math.max(state.coachStage, 2)
				shell:showCoach("Every square needs a line! Try a longer way around.")
			elseif kind == "complete" then
				tip("All linked, but some squares are empty. Try longer routes!")
			end
		end
	end

	local handler: PathBoard.Handler = {
		press = function(cell: number): boolean
			local rules = state.rules
			if not rules then
				return false
			end
			local r = rules:press(cell)
			react(r)
			return r.active
		end,
		head = function(): number?
			local rules = state.rules
			return if rules then rules:head() else nil
		end,
		step = function(cell: number): boolean
			local rules = state.rules
			if not rules then
				return false
			end
			local r = rules:step(cell)
			react(r)
			return r.changed and not r.solved
		end,
		canEnter = function(from: number, to: number): boolean
			local rules = state.rules
			return rules ~= nil and rules:canEnter(from, to)
		end,
		release = function(_tapped: boolean)
			local rules = state.rules
			if rules then
				if rules:release() then
					save()
				end
				redraw() -- the end knob goes away
			end
			updateButtonsEnabled()
		end,
	}

	-------------------------------------------------------------------------------------------
	-- Hint: draws one pair from the stored answer

	onHint = function()
		local rules, board, puzzle = state.rules, state.board, state.puzzle
		if not rules or not board or not puzzle or rules.solved then
			return
		end
		board:cancelPress()
		clearHint()
		local r = rules:hint()
		if not r or not r.pair then
			return
		end
		state.hints += 1
		startTimer()
		redraw()
		local k = r.pair
		local pair = puzzle.pairs[k]
		board:bounce(pair[1])
		board:bounce(pair[2])
		state.hintClear = board:highlight({ pair[1], pair[2] }, colors.good)
		app.audio:play("regionFilled")
		app.haptics:tap()
		save()
		updateButtonsEnabled()
		if r.solved then
			onWin()
		end
	end

	-------------------------------------------------------------------------------------------
	-- Bottom buttons

	local function afterEdit(r: Result)
		if r.changed then
			clearHint()
			redraw()
			app.audio:play("clear")
			save()
		end
		updateButtonsEnabled()
	end

	local undoButton = ui.button({
		text = "Undo",
		style = "secondary",
		width = UDim.new(0, 116),
		height = 48,
		textSize = 19,
		layoutOrder = 1,
		parent = buttons,
		onClick = function()
			local rules, board = state.rules, state.board
			if rules and board and rules:canUndo() then
				board:cancelPress()
				afterEdit(rules:undo())
			end
		end,
	})
	local clearButton = ui.button({
		text = "Clear",
		style = "secondary",
		width = UDim.new(0, 116),
		height = 48,
		textSize = 19,
		layoutOrder = 2,
		parent = buttons,
		onClick = function()
			local rules, board = state.rules, state.board
			if rules and board then
				board:cancelPress()
				afterEdit(rules:clear())
			end
		end,
	})
	local skipButton = ui.button({
		text = "Skip",
		style = "ghost",
		width = UDim.new(0, 96),
		height = 48,
		textSize = 19,
		layoutOrder = 3,
		parent = buttons,
		onClick = function()
			shell:showCoach(nil)
			goLobby()
		end,
	})

	local function setEnabled(btn: TextButton, on: boolean)
		btn.Active = on
		btn.TextTransparency = if on then 0 else 0.55
	end

	updateButtonsEnabled = function()
		local rules = state.rules
		local playing = rules ~= nil and not rules.solved
		setEnabled(undoButton, playing and rules ~= nil and rules:canUndo())
		setEnabled(clearButton, playing and rules ~= nil and next(rules.owner) ~= nil)
		skipButton.Visible = state.mode == "practice"
	end

	-------------------------------------------------------------------------------------------
	-- Puzzles

	local function clearBoard()
		clearHint()
		if state.tipThread and coroutine.status(state.tipThread) == "suspended" then
			task.cancel(state.tipThread)
		end
		state.tipThread = nil
		if state.board then
			state.board:destroy()
			state.board = nil
		end
		state.rules = nil
		state.puzzle = nil
		table.clear(state.tinted)
	end

	local function begin(
		mode: Mode,
		puzzle: Puzzle,
		stickers: { string }?,
		savedLines: { string }?,
		elapsed: number,
		day: string?
	)
		state.token += 1
		local token = state.token
		clearBoard()
		shell:hideOverlay()
		shell:showCoach(nil)
		state.mode = mode
		state.puzzle = puzzle
		state.daily = day
		state.hints = 0
		state.coachStage = 0
		state.lastBlock = 0
		local rules = if savedLines
			then PairsRules.fromSave(puzzle, savedLines)
			else PairsRules.new(puzzle)
		state.rules = rules
		state.started = elapsed > 0 or next(rules.owner) ~= nil

		-- Stickers: the saved ones, else picked from her enabled characters for this puzzle.
		local ids = stickers
		if not ids or #ids == 0 then
			local ok, enabled = pcall(function()
				return app.characters:enabledIds()
			end)
			ids = PairsGenerator.pickStickers(
				puzzle.seed,
				if ok and type(enabled) == "table" then enabled else {},
				#puzzle.pairs
			)
		end
		state.stickers = ids :: { string }

		local board = PathBoard.new(app, boardArea, {
			size = puzzle.size,
			handler = handler,
			lineWidth = 0.4,
			maxSize = if app.isPhone then 520 else 600,
		})
		state.board = board
		for k, pair in puzzle.pairs do
			local id = state.stickers[k]
			local image: string? = nil
			if id then
				local ok, img = pcall(function()
					return app.characters:imageFor(id)
				end)
				image = if ok and type(img) == "string" then img else nil
			end
			for _, cell in pair do
				board:setSticker(cell, image, colorFor(k))
			end
			for i, cell in pair do
				task.delay(0.05 * k + 0.02 * i, function()
					if state.token == token and state.board == board then
						board:bounce(cell)
					end
				end)
			end
		end
		redraw()

		local title = if mode == "daily"
			then "Pairs · Daily"
			elseif mode == "practice" then "Pairs · Practice"
			else `Pairs · {capitalize(puzzle.difficulty)}`
		shell:setTitle(title)
		shell:setElapsed(elapsed)
		shell:setTimerRunning(state.started)
		shell:setHintEnabled(true)
		updateButtonsEnabled()
		if mode == "practice" then
			coach(1, "Press a sticker and drag a line to its twin.")
		end

		task.spawn(function()
			while state.token == token do
				task.wait(SAVE_EVERY)
				if state.token == token and state.shown and state.started then
					save()
				end
			end
		end)
	end

	local function savedCurrent(): PairsSave.Current?
		return PairsSave.sanitizeCurrent(gameSave().current)
	end

	-- Review fix: today's unrecorded daily is parked in `extra` before an unlimited board can
	-- replace `current` (her first move would overwrite it), and restored by startDaily.
	local function parkDaily()
		local g = gameSave()
		local today = Schema.dayKey(os.time())
		if type(g.daily) == "table" and g.daily[today] ~= nil then
			return
		end
		local extra = PairsSave.park(g.extra, g.current, today)
		if extra then
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end
	end

	-- Review fix: drops the parked daily (restored, recorded, superseded or from a past day).
	clearParked = function()
		local extra = PairsSave.unpark(gameSave().extra)
		if extra then
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end
	end

	local function build(seed: number, size: number, difficulty: string): Puzzle?
		local ok, puzzle = pcall(PairsGenerator.generate, seed, size, difficulty)
		if ok then
			return puzzle
		end
		warn("[Pairs] could not build a puzzle", seed, size, difficulty, puzzle)
		return nil
	end

	local function resume(saved: PairsSave.Current): boolean
		-- Review fix: a daily left from an earlier day comes back as an unlimited board, so it
		-- never records as a late daily.
		local current = PairsSave.forResume(saved, Schema.dayKey(os.time()))
		local puzzle = build(current.seed, current.size, current.difficulty)
		if not puzzle then
			return false
		end
		begin(
			if current.daily then "daily" else "unlimited",
			puzzle,
			current.stickers,
			current.lines,
			current.elapsed,
			current.daily
		)
		return true
	end

	local function startDaily()
		local day = Schema.dayKey(os.time())
		local current = savedCurrent()
		-- Review fix: bring back today's daily if it was parked while she played unlimited.
		local parked = PairsSave.parkedFor(gameSave().extra, day)
		if parked and not (current and current.daily == day) then
			pcall(function()
				app.data:saveGameCurrent(GAME_ID, parked)
			end)
			current = parked
		end
		clearParked()
		if current and current.daily == day and resume(current) then
			return
		end
		local seedFn = (Schema :: any).gameDaySeed
		local seed: number = if type(seedFn) == "function"
			then seedFn(GAME_ID, day)
			else Schema.daySeed(day .. "|" .. GAME_ID)
		local size = PairsGenerator.sizeFor(seed, DAILY_DIFFICULTY)
		local puzzle = build(seed, size, DAILY_DIFFICULTY)
		if puzzle then
			begin("daily", puzzle, nil, nil, 0, day)
		end
	end

	startUnlimited = function()
		parkDaily() -- Review fix: keep today's daily safe
		local settings = app.data.data.settings
		local difficulty = PairsGenerator.cleanDifficulty(settings and settings.difficulty)
		local seed = Random.new():NextInteger(1, 2147483646)
		local size = PairsGenerator.sizeFor(seed, difficulty)
		local stats = gameSave().stats
		if type(stats) == "table" and type(stats.played) == "number" and stats.played < 3 then
			difficulty, size = "easy", 5 -- her first puzzles are small and friendly
		end
		local puzzle = build(seed, size, difficulty)
		if puzzle then
			begin("unlimited", puzzle, nil, nil, 0, nil)
		end
	end

	local function startPractice()
		begin("practice", PairsGenerator.practice(), nil, nil, 0, nil)
	end

	-------------------------------------------------------------------------------------------
	-- Screen contract

	function screen.onShow(_self: any, params: any?)
		state.shown = true
		shell:onShow()
		local p = if type(params) == "table" then params else {}
		if p.practice then
			startPractice()
		elseif p.daily then
			startDaily()
		elseif p.resume then
			local current = savedCurrent()
			if not (current and resume(current)) then
				startUnlimited()
			end
		else
			startUnlimited()
		end
	end

	function screen.onHide(_self: any)
		save()
		state.shown = false
		state.token += 1
		shell:onHide()
		shell:showCoach(nil)
		shell:hideOverlay()
		clearBoard()
	end

	return screen
end

return PairsScreen
