--!strict
-- Tests for src/shared/Engine/Hint.luau, run with the standalone Luau CLI (not in Roblox).
--
--   mkdir -p /tmp/hinttest
--   cp src/shared/Engine/*.luau tests/hint.test.luau /tmp/hinttest/
--   sed -i -E 's/require\(script\.Parent\.([A-Za-z]+)\)/require(".\/\1")/' /tmp/hinttest/*.luau
--   cd /tmp/hinttest && luau hint.test.luau
--
-- Solves many generated puzzles by following hints alone: every hint must be true (a "place"
-- is part of the answer, a "cross" is not) and a puzzle must never need the "reveal" fallback.

local Generator = require("./Generator")
local Hint = require("./Hint")

local passed, failed = 0, 0
local function check(ok: boolean, what: string)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. what)
	end
end

local function blankMarks(n: number): { { string } }
	local m = {}
	for r = 1, n do
		m[r] = table.create(n, ".")
	end
	return m
end

local kinds: { [string]: number } = {}
for size = 5, 9 do
	for i = 1, 12 do
		local p = Generator.generate(size * 1000 + i, size)
		local n = size
		local marks = blankMarks(n)
		local function at(r: number, c: number): string
			return marks[r][c]
		end
		local steps, reveals, bad = 0, 0, false
		while steps < 400 do
			local h = Hint.next(p.board, p.solution, at)
			if not h then
				break
			end
			steps += 1
			kinds[h.kind] = (kinds[h.kind] or 0) + 1
			if h.kind == "place" or h.kind == "reveal" then
				local r, c = h.cells[1][1], h.cells[1][2]
				if p.solution[r] ~= c then
					bad = true
				end
				marks[r][c] = "p"
				if h.kind == "reveal" then
					reveals += 1
				end
			elseif h.kind == "cross" then
				for _, cell in h.cells do
					if p.solution[cell[1]] == cell[2] then
						bad = true
					end
					marks[cell[1]][cell[2]] = "x"
				end
			else
				bad = true -- no mistakes were made, so no mistake hints
			end
		end
		local solved = true
		for r = 1, n do
			if marks[r][p.solution[r]] ~= "p" then
				solved = false
			end
		end
		check(solved and not bad, `{size}x{size} #{i}: solved by hints alone`)
		check(reveals == 0, `{size}x{size} #{i}: never needed a reveal`)
	end
end

-- Mistakes are pointed out first.
do
	local p = Generator.generate(4242, 6)
	local marks = blankMarks(6)
	local wrongC = if p.solution[1] == 1 then 2 else 1
	marks[1][wrongC] = "p"
	local h = Hint.next(p.board, p.solution, function(r, c)
		return marks[r][c]
	end)
	check(h ~= nil and h.kind == "wrongPiece" and h.cells[1][2] == wrongC, "wrong piece found")
	marks[1][wrongC] = "."
	marks[2][p.solution[2]] = "x"
	h = Hint.next(p.board, p.solution, function(r, c)
		return marks[r][c]
	end)
	check(h ~= nil and h.kind == "wrongCross" and h.cells[1][1] == 2, "wrong cross found")
	-- A solved board has no hint.
	marks = blankMarks(6)
	for r = 1, 6 do
		marks[r][p.solution[r]] = "p"
	end
	h = Hint.next(p.board, p.solution, function(r, c)
		return marks[r][c]
	end)
	check(h == nil, "no hint when solved")
end

-- A "place" hint names the group that has one spot left.
do
	local p = Generator.generate(777, 5)
	local marks = blankMarks(5)
	for c = 1, 5 do
		if c ~= p.solution[1] then
			marks[1][c] = "x"
		end
	end
	local h = Hint.next(p.board, p.solution, function(r, c)
		return marks[r][c]
	end)
	check(h ~= nil and h.kind == "place", "place hint after crossing a row")
end

local summary = {}
for k, v in kinds do
	table.insert(summary, `{k} {v}`)
end
table.sort(summary)
print("hint kinds: " .. table.concat(summary, ", "))
print(`hint tests: {passed} passed, {failed} failed`)
if failed > 0 then
	error("hint tests failed")
end
