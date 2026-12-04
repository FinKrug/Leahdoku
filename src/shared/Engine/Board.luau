--!strict
-- Board types and rule checks. Pure Luau, no Roblox APIs.
--
-- Rules: an N x N grid split into N colored regions. Exactly one piece per row,
-- per column and per region, and no two pieces may touch, not even diagonally.
--
-- regions[row][col] = region id (1..N)

local Board = {}

export type Board = {
	size: number,
	regions: { { number } },
}

export type Cell = { row: number, col: number }

-- True if two cells touch, including diagonally (or are the same cell).
function Board.touches(a: Cell, b: Cell): boolean
	return math.abs(a.row - b.row) <= 1 and math.abs(a.col - b.col) <= 1
end

-- Returns every placed piece that breaks a rule with at least one other piece.
function Board.conflicts(board: Board, pieces: { Cell }): { Cell }
	local bad: { [Cell]: boolean } = {}
	for i = 1, #pieces do
		local a = pieces[i]
		for j = i + 1, #pieces do
			local b = pieces[j]
			local sameRow = a.row == b.row
			local sameCol = a.col == b.col
			local sameRegion = board.regions[a.row][a.col] == board.regions[b.row][b.col]
			if sameRow or sameCol or sameRegion or Board.touches(a, b) then
				bad[a] = true
				bad[b] = true
			end
		end
	end
	local out = {}
	for cell in bad do
		table.insert(out, cell)
	end
	return out
end

function Board.isSolved(board: Board, pieces: { Cell }): boolean
	return #pieces == board.size and #Board.conflicts(board, pieces) == 0
end

return Board
