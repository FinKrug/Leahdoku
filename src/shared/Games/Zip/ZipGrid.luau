--!strict
-- Grid helpers shared by Zip and Connect the pairs. Pure Luau, no Roblox APIs.
--
-- Cells are numbered row-major from 1: index = (row - 1) * n + col. Only orthogonal
-- neighbors count (diagonal moves never do).
--
-- route(): fast drags can skip cells. Given the path's head and the cell under the finger it
-- returns the cells to step through, but only when that is unambiguous: a straight line, or a
-- diagonal neighbor where exactly one of the two corner cells is open.
--
-- encode / decode: a path as a short string, one character per cell (64-letter alphabet), for
-- saves. decode() returns nil for anything malformed.

local ZipGrid = {}

ZipGrid.MAX_SIZE = 8
ZipGrid.ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

local CHAR_TO_INDEX: { [string]: number } = {}
local INDEX_TO_CHAR: { string } = {}
for i = 1, #ZipGrid.ALPHABET do
	local ch = string.sub(ZipGrid.ALPHABET, i, i)
	CHAR_TO_INDEX[ch] = i
	INDEX_TO_CHAR[i] = ch
end

function ZipGrid.index(n: number, r: number, c: number): number
	return (r - 1) * n + c
end

function ZipGrid.rc(n: number, i: number): (number, number)
	local r = (i - 1) // n + 1
	return r, i - (r - 1) * n
end

function ZipGrid.isCell(n: number, i: any): boolean
	return type(i) == "number" and i == i and i % 1 == 0 and i >= 1 and i <= n * n
end

function ZipGrid.adjacent(n: number, a: number, b: number): boolean
	local ra, ca = ZipGrid.rc(n, a)
	local rb, cb = ZipGrid.rc(n, b)
	return math.abs(ra - rb) + math.abs(ca - cb) == 1
end

local neighborCache: { [number]: { { number } } } = {}

-- Orthogonal neighbors of every cell (shared tables: do not modify).
function ZipGrid.neighbors(n: number): { { number } }
	local cached = neighborCache[n]
	if cached then
		return cached
	end
	local out: { { number } } = {}
	for r = 1, n do
		for c = 1, n do
			local list: { number } = {}
			if r > 1 then
				table.insert(list, ZipGrid.index(n, r - 1, c))
			end
			if c < n then
				table.insert(list, ZipGrid.index(n, r, c + 1))
			end
			if r < n then
				table.insert(list, ZipGrid.index(n, r + 1, c))
			end
			if c > 1 then
				table.insert(list, ZipGrid.index(n, r, c - 1))
			end
			out[ZipGrid.index(n, r, c)] = list
		end
	end
	neighborCache[n] = out
	return out
end

-- One number per unordered pair of cells (for wall sets).
function ZipGrid.edgeKey(a: number, b: number): number
	if a > b then
		a, b = b, a
	end
	return a * 128 + b
end

-- Cells to step through from `head` to `target` (excluding head, including target), or nil
-- when the way there is ambiguous. `canEnter(from, to)` says whether a forward move from one
-- cell into a neighbor would be allowed; it is only asked about diagonal shortcuts.
function ZipGrid.route(
	n: number,
	head: number,
	target: number,
	canEnter: (number, number) -> boolean
): { number }?
	if head == target then
		return {}
	end
	local hr, hc = ZipGrid.rc(n, head)
	local tr, tc = ZipGrid.rc(n, target)
	local dr, dc = tr - hr, tc - hc
	if dr == 0 or dc == 0 then
		local steps = math.abs(dr) + math.abs(dc)
		local sr, sc = math.sign(dr), math.sign(dc)
		local out: { number } = {}
		for k = 1, steps do
			table.insert(out, ZipGrid.index(n, hr + sr * k, hc + sc * k))
		end
		return out
	end
	if math.abs(dr) == 1 and math.abs(dc) == 1 then
		local c1 = ZipGrid.index(n, hr + dr, hc) -- vertical first
		local c2 = ZipGrid.index(n, hr, hc + dc) -- horizontal first
		local open1 = canEnter(head, c1) and canEnter(c1, target)
		local open2 = canEnter(head, c2) and canEnter(c2, target)
		if open1 and not open2 then
			return { c1, target }
		elseif open2 and not open1 then
			return { c2, target }
		end
	end
	return nil
end

function ZipGrid.encode(cells: { number }): string
	local parts = table.create(#cells, "")
	for i, cell in cells do
		parts[i] = INDEX_TO_CHAR[cell] or "A"
	end
	return table.concat(parts)
end

-- Decodes a saved path for an n×n grid. nil if the string is not a list of distinct cells.
function ZipGrid.decode(text: any, n: number): { number }?
	if type(text) ~= "string" or #text > n * n then
		return nil
	end
	local out: { number } = {}
	local seen: { [number]: boolean } = {}
	for i = 1, #text do
		local cell = CHAR_TO_INDEX[string.sub(text, i, i)]
		if not cell or cell > n * n or seen[cell] then
			return nil
		end
		seen[cell] = true
		out[i] = cell
	end
	return out
end

-- True when `cells` is a simple path: in range, distinct, each step orthogonal.
function ZipGrid.isSimplePath(n: number, cells: { number }): boolean
	local seen: { [number]: boolean } = {}
	for i, cell in cells do
		if not ZipGrid.isCell(n, cell) or seen[cell] then
			return false
		end
		seen[cell] = true
		if i > 1 and not ZipGrid.adjacent(n, cells[i - 1], cell) then
			return false
		end
	end
	return true
end

return ZipGrid
