local emitRuntime = {}

emitRuntime.attribute = "EclipseEmitRuntime"

function emitRuntime.is(instance)
	while instance do
		if instance:GetAttribute(emitRuntime.attribute) == true then
			return true
		end

		instance = instance.Parent
	end

	return false
end

function emitRuntime.unless(callback)
	return function(instance, ...)
		if typeof(instance) == "Instance" and emitRuntime.is(instance) then
			return
		end

		return callback(instance, ...)
	end
end

return emitRuntime
