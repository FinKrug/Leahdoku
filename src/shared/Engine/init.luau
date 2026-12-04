--!strict
-- The puzzle engine. Everything under Engine is pure Luau with no Roblox APIs,
-- so it can be tested on its own and ported to another platform later.

return {
	Rng = require(script.Rng),
	Board = require(script.Board),
	Solver = require(script.Solver),
	Generator = require(script.Generator),
}
