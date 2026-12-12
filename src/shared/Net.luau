--!strict
-- Remote names. The server creates them in ReplicatedStorage.Remotes; clients wait for them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = {}

local names: { [string]: string } = {
	GetData = "RemoteFunction",
	SaveSettings = "RemoteEvent",
	SaveCurrent = "RemoteEvent",
	RecordSolve = "RemoteEvent",
	MarkWelcomeSeen = "RemoteEvent",
	GetPartner = "RemoteFunction", -- the other player's progress, for the Us card
	PartnerSolved = "RemoteEvent", -- server -> client: the other player just solved a puzzle
	-- Hub games (docs/GAMES.md): every payload carries `game` (a Config/Games id).
	SaveGameCurrent = "RemoteEvent", -- { game, current | false }
	RecordGameResult = "RemoteEvent", -- { game, daily?, time, won, score?, grid? }
	SaveGameExtra = "RemoteEvent", -- { game, extra | false }
	MarkGameHelpSeen = "RemoteEvent", -- { game }
}
Net.names = names

local function folder(): Folder
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild("Remotes")
		if existing then
			return existing :: Folder
		end
		local f = Instance.new("Folder")
		f.Name = "Remotes"
		f.Parent = ReplicatedStorage
		return f
	end
	return ReplicatedStorage:WaitForChild("Remotes") :: Folder
end

-- Server: creates every remote once. Call at startup before players join.
function Net.createAll()
	local f = folder()
	for name, className in Net.names do
		if not f:FindFirstChild(name) then
			local r = Instance.new(className)
			r.Name = name
			r.Parent = f
		end
	end
end

function Net.event(name: string): RemoteEvent
	return folder():WaitForChild(name) :: RemoteEvent
end

function Net.func(name: string): RemoteFunction
	return folder():WaitForChild(name) :: RemoteFunction
end

return Net
