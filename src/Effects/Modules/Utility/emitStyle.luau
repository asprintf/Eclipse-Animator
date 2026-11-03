-- riftkuro & seven (from the VFX plugin Arc)
local configuration = require(script.Parent.configuration)

local emitStyle = {}

emitStyle.markers = { "EmitDelay", "EmitDuration", "TimeScale_Start", "TimeScale_End" }
emitStyle.styledCount = 1

function emitStyle.isStyled(instance: Instance): boolean
	for _, name in emitStyle.markers do
		if typeof(instance:GetAttribute(name)) == "number" then
			return true
		end
	end

	return false
end

function emitStyle.getDefault(instance: Instance, name: string): number
	if name == "EmitCount" and emitStyle.isStyled(instance) then
		return emitStyle.styledCount
	end

	return configuration.Keyframes.emitDefaults[name]
end

function emitStyle.getValue(instance: Instance, name: string): number
	local value = instance:GetAttribute(name)

	return if typeof(value) == "number" then value else emitStyle.getDefault(instance, name)
end

return emitStyle
