--!strict
-- Test helper: just enough of Roblox (game, task, warn, Enum, os.time, a DataStore) to run
-- src/server/SaveStore.luau in the plain Luau CLI. See server_logic.test.luau for how it's used.

local Fake = {}

Fake.now = 1765000000 -- what os.time() returns; tests move it forward
Fake.clock = 0 -- what os.clock() returns; task.wait moves both clocks forward
Fake.onWait = nil :: ((number) -> ())? -- called after every task.wait (simulate other servers)
Fake.guids = 0
Fake.jobId = "server-A"
Fake.records = {} :: { [string]: any } -- the "cloud": key -> stored record
Fake.getErrors = {} :: { string } -- errors GetAsync throws next (one per call, in order)
Fake.updateErrors = {} :: { string } -- same for UpdateAsync
Fake.storeError = nil :: string? -- if set, GetDataStore throws this
Fake.budget = 100
Fake.calls = { get = 0, update = 0 }
Fake.waits = {} :: { number }
Fake.warnings = {} :: { string }

local function copy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local t = {}
	for k, x in v do
		t[k] = copy(x)
	end
	return t
end

function Fake.reset()
	Fake.now = 1765000000
	Fake.clock = 0
	Fake.onWait = nil
	Fake.guids = 0
	Fake.studio = false
	Fake.jobId = "server-A"
	Fake.records = {}
	Fake.getErrors = {}
	Fake.updateErrors = {}
	Fake.storeError = nil
	Fake.budget = 100
	Fake.calls = { get = 0, update = 0 }
	Fake.waits = {}
	Fake.warnings = {}
end

local dataStore = {}
function dataStore.GetAsync(_self: any, key: string): any
	Fake.calls.get += 1
	local err = table.remove(Fake.getErrors, 1)
	if err then
		error(err, 0)
	end
	return copy(Fake.records[key]) -- a real DataStore returns a fresh copy too
end
function dataStore.UpdateAsync(_self: any, key: string, transform: (any) -> any): any
	Fake.calls.update += 1
	local err = table.remove(Fake.updateErrors, 1)
	if err then
		error(err, 0)
	end
	local result = transform(copy(Fake.records[key]))
	if result ~= nil then
		Fake.records[key] = copy(result)
	end
	return result
end

local dataStoreService = {}
function dataStoreService.GetDataStore(_self: any, _name: string): any
	if Fake.storeError then
		error(Fake.storeError, 0)
	end
	return dataStore
end
function dataStoreService.GetRequestBudgetForRequestType(_self: any, _t: any): number
	return Fake.budget
end

local httpService = {}
function httpService.GenerateGUID(_self: any, _braces: boolean?): string
	Fake.guids += 1
	return "guid-" .. tostring(Fake.guids)
end

Fake.studio = false
local runService = {}
function runService.IsStudio(_self: any): boolean
	return Fake.studio
end

local services =
	{ DataStoreService = dataStoreService, HttpService = httpService, RunService = runService }

Fake.game = setmetatable({
	GetService = function(_self: any, name: string): any
		return services[name]
	end,
}, {
	__index = function(_t: any, k: string): any
		if k == "JobId" then
			return Fake.jobId
		end
		return nil
	end,
})

Fake.task = {
	wait = function(seconds: number?): number
		local s = seconds or 0
		table.insert(Fake.waits, s)
		Fake.clock += s
		Fake.now += math.floor(s)
		if Fake.onWait then
			Fake.onWait(s)
		end
		return s
	end,
}

Fake.warn = function(...: any)
	local parts = {}
	for i = 1, select("#", ...) do
		table.insert(parts, tostring((select(i, ...))))
	end
	table.insert(Fake.warnings, table.concat(parts, " "))
end

Fake.Enum = { DataStoreRequestType = { GetAsync = "GetAsync", UpdateAsync = "UpdateAsync" } }

Fake.os = setmetatable({
	time = function(): number
		return Fake.now
	end,
	clock = function(): number
		return Fake.clock
	end,
}, { __index = os })

-- The fake globals, in the order the test runner's sed line declares them.
function Fake.globals(): (any, any, any, any, any)
	return Fake.game, Fake.task, Fake.warn, Fake.Enum, Fake.os
end

return Fake
