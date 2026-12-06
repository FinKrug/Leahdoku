--!strict
-- Hints. Pure Luau, no Roblox APIs.
--
-- Hint.next(board, solution, markAt) looks at the player's board and returns the most useful
-- next tip, in this order:
--   1. "wrongPiece": a piece that isn't part of the answer (cells = that piece).
--   2. "wrongCross": an × on a cell where a piece belongs (cells = that cell).
--   3. The next deduction a person would make, starting from the player's own correct pieces
--      and ×s (Solver.step, the same logic that grades difficulty):
--        "place": a row / column / color has only one spot left (cells = that spot,
--                 group = "row" | "column" | "region").
--        "cross": cells that can't hold a piece (cells = those cells, level = 2..4).
--      Deductions the player has already made (every cell already crossed) are skipped.
--   4. "reveal": nothing left to deduce from here (shouldn't happen): one correct spot.
-- Returns nil when the board is already solved.
--
-- markAt(r, c) returns "." | "x" | "p". solution[r] = the answer's column in row r.

local Board = require(script.Parent.Board)
local Solver = require(script.Parent.Solver)

local Hint = {}

export type Hint = {
	kind: string, -- "wrongPiece" | "wrongCross" | "place" | "cross" | "reveal"
	cells: { { number } },
	group: string?, -- for "place": "row" | "column" | "region"
	level: number?, -- for "cross": the deduction's technique level (2 confine, 3 multi, 4 lookahead)
}

local MAX_STEPS = 200

local function snapshot(s: Solver.State): { { boolean } }
	local copy = {}
	for r = 1, s.n do
		copy[r] = table.clone(s.cand[r])
	end
	return copy
end

-- Which group made a "single" placement at (r, c): the one that had only that cell left.
local function singleGroup(s: Solver.State, before: { { boolean } }, r: number, c: number): string
	local n = s.n
	local rowCount, colCount, regCount = 0, 0, 0
	local g = s.regions[r][c]
	for i = 1, n do
		if before[r][i] then
			rowCount += 1
		end
		if before[i][c] then
			colCount += 1
		end
		for j = 1, n do
			if before[i][j] and s.regions[i][j] == g then
				regCount += 1
			end
		end
	end
	if regCount == 1 then
		return "region"
	elseif rowCount == 1 then
		return "row"
	elseif colCount == 1 then
		return "column"
	end
	return "region"
end

function Hint.next(
	board: Board.Board,
	solution: { number },
	markAt: (number, number) -> string
): Hint?
	local n = board.size

	-- 1 and 2: mistakes first, so a hint never builds on a wrong board.
	local piecesRight = 0
	for r = 1, n do
		for c = 1, n do
			local m = markAt(r, c)
			if m == "p" then
				if solution[r] ~= c then
					return { kind = "wrongPiece", cells = { { r, c } } }
				end
				piecesRight += 1
			end
		end
	end
	if piecesRight == n then
		return nil
	end
	for r = 1, n do
		local c = solution[r]
		if markAt(r, c) == "x" then
			return { kind = "wrongCross", cells = { { r, c } } }
		end
	end

	-- 3: replay the logic from the player's own progress.
	local s = Solver.newState(board)
	for r = 1, n do
		for c = 1, n do
			if markAt(r, c) == "p" then
				Solver.place(s, r, c)
			end
		end
	end
	for r = 1, n do
		for c = 1, n do
			if markAt(r, c) == "x" then
				s.cand[r][c] = false -- every × left is a correct one (checked above)
			end
		end
	end

	for _ = 1, MAX_STEPS do
		if s.placedCount >= n then
			break
		end
		local before = snapshot(s)
		local placedBefore = table.clone(s.placed)
		local name, level = Solver.step(s)
		if not name then
			break
		end
		if name == "single" then
			for r = 1, n do
				if placedBefore[r] == 0 and s.placed[r] ~= 0 then
					local c = s.placed[r]
					if markAt(r, c) ~= "p" then
						return {
							kind = "place",
							cells = { { r, c } },
							group = singleGroup(s, before, r, c),
						}
					end
				end
			end
		else
			-- Cells this deduction rules out that the player hasn't crossed yet.
			local fresh: { { number } } = {}
			for r = 1, n do
				for c = 1, n do
					if before[r][c] and not s.cand[r][c] and markAt(r, c) == "." then
						table.insert(fresh, { r, c })
					end
				end
			end
			if #fresh > 0 then
				return { kind = "cross", cells = fresh, level = level }
			end
		end
	end

	-- 4: fallback, show one correct spot.
	for r = 1, n do
		local c = solution[r]
		if markAt(r, c) ~= "p" then
			return { kind = "reveal", cells = { { r, c } } }
		end
	end
	return nil
end

return Hint
