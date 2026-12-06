--!strict
-- Engine self-test. Builds puzzles of every size and checks each one: exactly one answer, the
-- answer follows every rule, and the logic solver finds that same answer without guessing.
-- The engine has already passed, so this is switched off to keep the Output window clean.
-- To run it again (e.g. after changing the engine), set RUN_TESTS to true and press Play in
-- Studio. It never runs in the live game, only in Studio.

local RUN_TESTS = false
local SEEDS_PER_SIZE = 5

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

if not RUN_TESTS or not RunService:IsStudio() then
	return
end

local EngineFolder = ReplicatedStorage.Shared.Engine
local Board = require(EngineFolder.Board)
local Solver = require(EngineFolder.Solver)
local Generator = require(EngineFolder.Generator)

local function printBoard(puzzle: Generator.Puzzle)
	local letters = "ABCDEFGHIJ"
	local n = puzzle.board.size
	print(`Sample {n}x{n} puzzle (seed {puzzle.seed}, {puzzle.difficulty}): letters are regions, * marks the answer`)
	for r = 1, n do
		local line = ""
		for c = 1, n do
			local g = puzzle.board.regions[r][c]
			line ..= string.sub(letters, g, g) .. (if puzzle.solution[r] == c then "*" else " ")
		end
		print("  " .. line)
	end
end

task.wait(1) -- let the rest of the game start first

local allPassed = true
for size = 5, 10 do
	local totalTime = 0
	local counts: { [string]: number } = { easy = 0, medium = 0, hard = 0 }
	local failures = 0
	for i = 1, SEEDS_PER_SIZE do
		local seed = size * 1000 + i
		local start = os.clock()
		local ok, result = pcall(Generator.generate, seed, size)
		totalTime += os.clock() - start
		if not ok then
			failures += 1
			warn(`  {size}x{size} seed {seed}: generator error: {result}`)
			continue
		end
		local puzzle = result :: Generator.Puzzle

		local pieces = {}
		for r = 1, size do
			table.insert(pieces, { row = r, col = puzzle.solution[r] })
		end
		local unique = Solver.countSolutions(puzzle.board, 2) == 1
		local valid = Board.isSolved(puzzle.board, pieces)
		local logic = Solver.solveByLogic(puzzle.board)
		local logicMatches = logic ~= nil
		if logic then
			for r = 1, size do
				if logic.solution[r] ~= puzzle.solution[r] then
					logicMatches = false
				end
			end
		end
		if unique and valid and logicMatches then
			counts[puzzle.difficulty] += 1
		else
			failures += 1
			warn(`  {size}x{size} seed {seed}: unique={unique} valid={valid} logic={logicMatches}`)
		end
		task.wait() -- keep Studio responsive
	end
	if failures > 0 then
		allPassed = false
	end
	print(
		`{size}x{size}: {SEEDS_PER_SIZE - failures}/{SEEDS_PER_SIZE} passed, `
			.. `avg {math.round(totalTime / SEEDS_PER_SIZE * 1000)} ms, `
			.. `easy {counts.easy} / medium {counts.medium} / hard {counts.hard}`
	)
end

printBoard(Generator.generate(6001, 6))
print(if allPassed then "ENGINE TESTS PASSED" else "ENGINE TESTS FAILED (see warnings above)")
