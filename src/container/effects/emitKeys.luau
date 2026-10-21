-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local idValue = "Emit"
local limit = 100000
local emitKeys = {}

emitKeys.ID = idValue
emitKeys.LIMIT = limit

function emitKeys.supports(rig, id)
	return id == idValue and typeof(rig) == "Instance" and rig:IsA("ParticleEmitter")
end

function emitKeys.count(value)
	value = tonumber(value)
	if not value or value ~= value then
		return 0
	end

	return math.clamp(math.floor(value + 1e-6), 0, limit)
end

function emitKeys.default(rig)
	local count = tonumber(rig:GetAttribute("EmitCount"))
	return count and count == count and emitKeys.count(count) or 1
end

return emitKeys
