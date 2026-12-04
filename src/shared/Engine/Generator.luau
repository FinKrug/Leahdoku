--!strict
-- Puzzle generator for infinite mode, the daily puzzle and the level path.
-- Pure Luau, no Roblox APIs.
--
-- TODO (Phase 1, Engine):
--   1. rng = Rng.new(seed)
--   2. Place the answer first: one column per row, chosen by backtracking so that
--      pieces in neighboring rows are never in the same or adjacent columns.
--   3. Grow regions: each answer piece seeds its own region; grow by random flood
--      fill until the grid is covered (weight growth for wiggly shapes).
--   4. Uniqueness: Solver.countSolutions(board, 2) must be 1. If not, move a border
--      cell to a neighboring region (keep regions connected and answer cells in place)
--      and check again. Too many tries: restart with the next rng values.
--   5. Grade: Solver.solveByLogic(board) must succeed; its hardest technique sets
--      the difficulty. Reject boards that need guessing.

local Board = require(script.Parent.Board)
local Rng = require(script.Parent.Rng)
local Solver = require(script.Parent.Solver)

local Generator = {}

export type Puzzle = {
	seed: number,
	board: Board.Board,
	solution: { number }, -- solution[row] = column
	difficulty: string,
}

function Generator.generate(seed: number, size: number): Puzzle
	-- Implement the steps above, starting from Rng.new(seed).
	error(`Generator.generate({seed}, {size}) is not implemented yet`)
end

return Generator
