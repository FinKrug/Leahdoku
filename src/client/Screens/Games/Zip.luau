--!strict
-- Zip: draw one line through every cell, passing the numbers in order (LinkedIn's Zip).
--
-- params: { daily = true }      today's shared puzzle (same for both players)
--         { unlimited = true }  a fresh puzzle (difficulty from settings; her first 3 are Easy)
--         { resume = true }     continues data.games.zip.current
--         { practice = true }   a fixed 4×4 with coach bubbles (not recorded or saved)
--
-- Rules live in Shared/Games/Zip/ZipRules (pure); puzzles come from ZipGenerator. PathBoard
-- draws the grid and turns drags into ZipRules calls; this module wires them to GameShell and
-- DataClient and adds the sounds, haptics and celebration.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Schema = require(Shared:WaitForChild("Save"):WaitForChild("Schema") :: ModuleScript)
local ZipFolder = Shared:WaitForChild("Games"):WaitForChild("Zip")
local ZipGenerator = require(ZipFolder:WaitForChild("ZipGenerator") :: ModuleScript)
local ZipRules = require(ZipFolder:WaitForChild("ZipRules") :: ModuleScript)
local ZipSave = require(ZipFolder:WaitForChild("ZipSave") :: ModuleScript)

local Client = script.Parent.Parent.Parent
local GameShell = require(Client.UI.GameShell)
local PathBoard = require(Client.Game.PathBoard)

type Puzzle = ZipGenerator.Puzzle
type Rules = ZipRules.State
type Result = ZipRules.Result
type PathBoard = PathBoard.PathBoard

local GAME_ID = "zip"
local DAILY_DIFFICULTY = "medium"
local SAVE_EVERY = 8 -- seconds between background saves while playing
local SOUND_GAP = 0.05 -- at most one step sound this often
local BLOCK_GAP = 0.5 -- at most one "can't go there" buzz this often
local TIP_SECONDS = 3.2

local LINE = Color3.fromRGB(255, 122, 167)
local TINT = LINE:Lerp(Color3.new(1, 1, 1), 0.74)

local WIN_TITLES = { "Zipped!", "All filled!", "Perfect line!", "So smooth!", "You did it!" }

---------------------------------------------------------------------------------------------
-- Helpers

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

-- A display-only 3×3 board for a how-to card, with numbers on it.
local function demoBoard(app: any, parent: Frame, numbers: { [number]: number }): PathBoard
	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.new(1, -16, 1, -16)
	holder.Parent = parent
	local board = PathBoard.new(app, holder, { size = 3, maxSize = 140 })
	for cell, k in numbers do
		board:setNumber(cell, k)
	end
	return board
end

local function demoLine(board: PathBoard, cells: { number }, tinted: { [number]: boolean })
	board:setLine("demo", cells, LINE, { knob = true })
	local want: { [number]: boolean } = {}
	for _, c in cells do
		want[c] = true
	end
	for c = 1, 9 do
		if want[c] and not tinted[c] then
			board:setCellTint(c, TINT)
			tinted[c] = true
		elseif tinted[c] and not want[c] then
			board:setCellTint(c, nil)
			tinted[c] = nil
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

-- 3×3 demo: a snake (row 1 right, row 2 left, row 3 right), numbers on cells 1, 6 and 9.
local DEMO_PATH = { 1, 2, 3, 6, 5, 4, 7, 8, 9 }
local DEMO_NUMBERS = { [1] = 1, [6] = 2, [9] = 3 }

local function howToCards(app: any): { any }
	return {
		{
			title = "One line",
			body = "Press on 1 and drag a single line through the grid. "
				.. "Up, down, left and right; never diagonal.",
			demo = function(parent: Frame)
				local board = demoBoard(app, parent, DEMO_NUMBERS)
				local tinted: { [number]: boolean } = {}
				demoLoop(parent, function(alive)
					demoLine(board, {}, tinted)
					if not alive(0.5) then
						return false
					end
					for i = 1, 5 do
						demoLine(board, table.move(DEMO_PATH, 1, i, 1, {}), tinted)
						if not alive(0.32) then
							return false
						end
					end
					return alive(1.0)
				end)
			end,
		},
		{
			title = "Count up",
			body = "Pass through the numbers in order: 1, then 2, then 3, all the way to the "
				.. "last one, which is where the line ends.",
			demo = function(parent: Frame)
				local board = demoBoard(app, parent, DEMO_NUMBERS)
				local tinted: { [number]: boolean } = {}
				demoLoop(parent, function(alive)
					demoLine(board, {}, tinted)
					if not alive(0.4) then
						return false
					end
					for i = 1, 4 do
						demoLine(board, table.move(DEMO_PATH, 1, i, 1, {}), tinted)
						if DEMO_NUMBERS[DEMO_PATH[i]] then
							board:bounce(DEMO_PATH[i])
						end
						if not alive(0.3) then
							return false
						end
					end
					return alive(1.0)
				end)
			end,
		},
		{
			title = "Fill every cell",
			body = "The line covers every cell exactly once. Drag back over it to undo a step, "
				.. "or tap any cell of the line to cut it back there. Stuck? Try a Hint.",
			demo = function(parent: Frame)
				local board = demoBoard(app, parent, DEMO_NUMBERS)
				local tinted: { [number]: boolean } = {}
				local wrong = { 1, 2, 5, 4 }
				demoLoop(parent, function(alive)
					demoLine(board, {}, tinted)
					if not alive(0.4) then
						return false
					end
					for i = 1, #wrong do
						demoLine(board, table.move(wrong, 1, i, 1, {}), tinted)
						if not alive(0.28) then
							return false
						end
					end
					if not alive(0.4) then
						return false
					end
					for i = #wrong - 1, 2, -1 do
						demoLine(board, table.move(wrong, 1, i, 1, {}), tinted)
						if not alive(0.25) then
							return false
						end
					end
					for i = 3, #DEMO_PATH do
						demoLine(board, table.move(DEMO_PATH, 1, i, 1, {}), tinted)
						if not alive(0.22) then
							return false
						end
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

local ZipScreen = {}
ZipScreen.howToCards = howToCards

type Mode = string -- "daily" | "unlimited" | "practice"

function ZipScreen.new(app: any)
	local theme = app.theme
	local colors = theme.colors
	local ui = app.ui
	local create = ui.create

	local state = {
		shown = false,
		token = 0, -- bumped on every new puzzle / hide; delayed callbacks check it
		mode = "unlimited" :: Mode,
		puzzle = nil :: Puzzle?,
		rules = nil :: Rules?,
		board = nil :: PathBoard?,
		daily = nil :: string?,
		started = false, -- the timer starts on the first move
		tinted = {} :: { [number]: boolean },
		hints = 0,
		hintClear = nil :: (() -> ())?,
		lastSound = 0,
		lastBlock = 0,
		lastBlockCell = 0,
		coachStage = -1,
		tipThread = nil :: thread?,
	}

	local screen: any = {}
	local startUnlimited: () -> ()
	local clearParked: () -> () -- Review fix: set below, used by onWin
	local startPractice: () -> ()
	local onHint: () -> ()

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
		title = "Zip",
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
	-- Layout: a status line over the board; Undo / Clear (and Skip in practice) below.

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
		Name = "ZipButtons",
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
		if not state.started and rules:covered() == 0 then
			return -- nothing worth keeping yet
		end
		pcall(function()
			app.data:saveGameCurrent(GAME_ID, {
				seed = puzzle.seed,
				size = puzzle.size,
				difficulty = puzzle.difficulty,
				path = rules:serialize(),
				elapsed = math.floor(shell:getElapsed()),
				daily = state.daily,
			})
		end)
	end

	-------------------------------------------------------------------------------------------
	-- Tips and coach bubbles

	local function tip(text: string)
		if state.mode == "practice" then
			shell:showCoach(text)
			return
		end
		if state.tipThread and coroutine.status(state.tipThread) == "suspended" then
			task.cancel(state.tipThread)
		end
		shell:showCoach(text)
		state.tipThread = task.delay(TIP_SECONDS, function()
			state.tipThread = nil
			shell:showCoach(nil)
		end)
	end

	local COACH: { [number]: string } = {
		[0] = "Press on 1 and drag across to 2.",
		[1] = "Press on 1 and drag across to 2.",
		[2] = "Now snake back to 3. The numbers go in order!",
		[3] = "Keep going: along the next row to 4…",
		[4] = "…and finish on 5. Every square gets filled!",
	}

	local function updateCoach()
		local rules = state.rules
		if state.mode ~= "practice" or not rules or rules.solved then
			return
		end
		local stage = rules.reached
		if stage ~= state.coachStage then
			state.coachStage = stage
			shell:showCoach(COACH[stage])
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
		local rules, puzzle = state.rules, state.puzzle
		if not rules or not puzzle then
			status.Text = ""
			return
		end
		local total = puzzle.size * puzzle.size
		status.Text = `{rules:covered()} / {total} cells`
	end

	local function redraw()
		local rules, board = state.rules, state.board
		if not rules or not board then
			return
		end
		board:setLine("path", rules.path, LINE, { knob = not rules.solved })
		local want: { [number]: boolean } = {}
		for _, cell in rules.path do
			want[cell] = true
		end
		for cell in want do
			if not state.tinted[cell] then
				state.tinted[cell] = true
				board:setCellTint(cell, TINT)
			end
		end
		for cell in state.tinted do
			if not want[cell] then
				state.tinted[cell] = nil
				board:setCellTint(cell, nil)
			end
		end
		updateStatus()
	end

	local updateButtonsEnabled: () -> ()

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
			return `{name} hasn't zipped today's yet ♥`
		end
		local note = if theirs.time > time
			then "you were faster!"
			elseif theirs.time < time then `{name} was faster!`
			else "a perfect tie!"
		return `{name}: {formatTime(theirs.time)} · {note}`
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
		local time = math.floor(shell:getElapsed())
		local duration = board:celebrate(rules.path)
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
					lines = {
						"One line, every square, numbers in order.",
						"Now try a real one ♥",
					},
					primary = { text = "Play a puzzle", onClick = startUnlimited },
					secondary = { text = "Done", onClick = goLobby },
				})
			end)
			return
		end

		-- Clear the saved board first so a pending debounced save can't bring it back.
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
					primary = { text = "Done", onClick = goLobby },
					secondary = { text = "Play unlimited", onClick = startUnlimited },
				})
			else
				shell:showWin({
					title = title,
					lines = lines,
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
		local board = state.board
		if not board then
			return
		end
		if r.changed then
			clearHint()
			startTimer()
			redraw()
		end
		local kind = r.kind
		if kind == "extend" or kind == "start" then
			if r.reached and r.cell then
				app.audio:play("mark")
				app.haptics:tap()
				board:bounce(r.cell)
			else
				sound("place")
			end
			if r.endEarly then
				tip("Fill every square before you end on the last number.")
			end
		elseif kind == "retract" or kind == "cut" then
			sound("clear")
		elseif kind == "order" or kind == "wall" or kind == "self" then
			local now = os.clock()
			local cell = r.cell or 0
			if now - state.lastBlock >= BLOCK_GAP or cell ~= state.lastBlockCell then
				state.lastBlock = now
				state.lastBlockCell = cell
				app.audio:play("ruleBreak")
				app.haptics:thud()
				if r.cell and kind == "self" then
					board:flash(r.cell, colors.bad) -- the line is in its own way
				elseif r.cell then
					board:shake(r.cell)
				end
				if kind == "order" then
					tip("The numbers go in order: 1, 2, 3…")
				end
			end
		elseif kind == "needStart" then
			if r.cell then
				board:flash(r.cell, colors.primary)
				board:bounce(r.cell)
			end
			tip("Start on 1: press it and drag.")
		end
		updateCoach()
		if r.solved then
			onWin()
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
			if rules and rules:release() then
				save()
			end
			updateButtonsEnabled()
		end,
	}

	-------------------------------------------------------------------------------------------
	-- Hint

	onHint = function()
		local rules, board = state.rules, state.board
		if not rules or not board or rules.solved then
			return
		end
		board:cancelPress()
		clearHint()
		local h = rules:hint()
		if not h then
			return
		end
		state.hints += 1
		app.haptics:tap()
		if h.kind == "start" then
			state.hintClear = board:highlight({ h.cell }, colors.good)
			board:bounce(h.cell)
			tip("Start here, on 1.")
		elseif h.kind == "next" then
			state.hintClear = board:highlight({ h.cell }, colors.good)
			tip("Go here next.")
		else
			board:flash(h.cell, colors.bad)
			state.hintClear = board:highlight({ h.cell }, colors.bad)
			tip("That way can't work. Tap this cell to back up to it.")
		end
	end

	-------------------------------------------------------------------------------------------
	-- Bottom buttons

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
			if not rules or not board or not rules:canUndo() then
				return
			end
			board:cancelPress()
			local r = rules:undo()
			if r.changed then
				clearHint()
				redraw()
				app.audio:play("clear")
				save()
			end
			updateCoach()
			updateButtonsEnabled()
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
			if not rules or not board then
				return
			end
			board:cancelPress()
			local r = rules:clear()
			if r.changed then
				clearHint()
				redraw()
				app.audio:play("clear")
				save()
			end
			updateCoach()
			updateButtonsEnabled()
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
		setEnabled(clearButton, playing and rules ~= nil and rules:covered() > 0)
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

	-- Shows a puzzle. `savedPath` / `elapsed` restore a board in progress.
	local function begin(
		mode: Mode,
		puzzle: Puzzle,
		savedPath: string?,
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
		state.coachStage = -1
		state.lastBlock = 0
		local rules = if savedPath
			then ZipRules.fromSave(puzzle, savedPath)
			else ZipRules.new(puzzle)
		state.rules = rules
		state.started = elapsed > 0 or rules:covered() > 0

		local board = PathBoard.new(app, boardArea, {
			size = puzzle.size,
			handler = handler,
			maxSize = if app.isPhone then 520 else 600,
		})
		state.board = board
		for cell, k in puzzle.numbers do
			board:setNumber(cell, k)
		end
		board:setWalls(puzzle.walls)
		redraw()
		-- Pop in, numbers in order.
		for k, cell in puzzle.checkpoints do
			task.delay(0.04 * k, function()
				if state.token == token and state.board == board then
					board:bounce(cell)
				end
			end)
		end

		local title = if mode == "daily"
			then "Zip · Daily"
			elseif mode == "practice" then "Zip · Practice"
			else `Zip · {capitalize(puzzle.difficulty)}`
		shell:setTitle(title)
		shell:setElapsed(elapsed)
		shell:setTimerRunning(state.started)
		shell:setHintEnabled(true)
		updateButtonsEnabled()
		updateCoach()

		-- Background saves while she plays, so the time carries over too.
		task.spawn(function()
			while state.token == token do
				task.wait(SAVE_EVERY)
				if state.token == token and state.shown and state.started then
					save()
				end
			end
		end)
	end

	local function savedCurrent(): ZipSave.Current?
		return ZipSave.sanitizeCurrent(gameSave().current)
	end

	-- Review fix: today's unrecorded daily is parked in `extra` before an unlimited board can
	-- replace `current` (her first move would overwrite it), and restored by startDaily.
	local function parkDaily()
		local g = gameSave()
		local today = Schema.dayKey(os.time())
		if type(g.daily) == "table" and g.daily[today] ~= nil then
			return
		end
		local extra = ZipSave.park(g.extra, g.current, today)
		if extra then
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end
	end

	-- Review fix: drops the parked daily (restored, recorded, superseded or from a past day).
	clearParked = function()
		local extra = ZipSave.unpark(gameSave().extra)
		if extra then
			pcall(function()
				app.data:saveGameExtra(GAME_ID, extra)
			end)
		end
	end

	local function build(seed: number, size: number, difficulty: string): Puzzle?
		local ok, puzzle = pcall(ZipGenerator.generate, seed, size, difficulty)
		if ok then
			return puzzle
		end
		warn("[Zip] could not build a puzzle", seed, size, difficulty, puzzle)
		return nil
	end

	local function resume(saved: ZipSave.Current): boolean
		-- Review fix: a daily left from an earlier day comes back as an unlimited board, so it
		-- never records as a late daily.
		local current = ZipSave.forResume(saved, Schema.dayKey(os.time()))
		local puzzle = build(current.seed, current.size, current.difficulty)
		if not puzzle then
			return false
		end
		begin(
			if current.daily then "daily" else "unlimited",
			puzzle,
			current.path,
			current.elapsed,
			current.daily
		)
		return true
	end

	local function startDaily()
		local day = Schema.dayKey(os.time())
		local current = savedCurrent()
		-- Review fix: bring back today's daily if it was parked while she played unlimited.
		local parked = ZipSave.parkedFor(gameSave().extra, day)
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
		local size = ZipGenerator.sizeFor(seed, DAILY_DIFFICULTY)
		local puzzle = build(seed, size, DAILY_DIFFICULTY)
		if puzzle then
			begin("daily", puzzle, nil, 0, day)
		end
	end

	startUnlimited = function()
		parkDaily() -- Review fix: keep today's daily safe
		local settings = app.data.data.settings
		local difficulty = ZipGenerator.cleanDifficulty(settings and settings.difficulty)
		local seed = Random.new():NextInteger(1, 2147483646)
		local size = ZipGenerator.sizeFor(seed, difficulty)
		local stats = gameSave().stats
		if type(stats) == "table" and type(stats.played) == "number" and stats.played < 3 then
			difficulty, size = "easy", 5 -- her first puzzles are small and friendly
		end
		local puzzle = build(seed, size, difficulty)
		if puzzle then
			begin("unlimited", puzzle, nil, 0, nil)
		end
	end

	startPractice = function()
		begin("practice", ZipGenerator.practice(), nil, 0, nil)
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

return ZipScreen
