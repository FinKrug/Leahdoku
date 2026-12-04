--!strict
-- Solvers. Pure Luau, no Roblox APIs.
--
-- TODO (Phase 1, Engine):
--
-- countSolutions(board, limit): backtracking search, one row at a time.
--   For each row, try every column that is not used, whose region is not used,
--   and that doesn't touch the piece in the previous row (|col - prevCol| > 1).
--   Stop as soon as `limit` solutions are found. The generator calls it with
--   limit = 2 to check that a puzzle has exactly one answer.
--
-- solveByLogic(board): applies only human-style deductions, in order:
--   (a) a row, column or region with one open cell must hold the piece
--   (b) a placed piece crosses out its row, column, region and 8 neighbors
--   (c) a region confined to one row/column clears the rest of that line
--   (d) N regions confined to N rows (or columns) clear those lines for everyone else
--   (e) any 2x2 block can hold at most one piece
--   Returns the hardest technique used and the step count, or nil if it gets stuck
--   (meaning the puzzle would need guessing, so the generator throws it away).
--   The same step function powers the hint button.

local Board = require(script.Parent.Board)

local Solver = {}

function Solver.countSolutions(_board: Board.Board, _limit: number): number
	error("Solver.countSolutions is not implemented yet")
end

export type LogicResult = { hardest: string, steps: number }

function Solver.solveByLogic(_board: Board.Board): LogicResult?
	error("Solver.solveByLogic is not implemented yet")
end

return Solver
