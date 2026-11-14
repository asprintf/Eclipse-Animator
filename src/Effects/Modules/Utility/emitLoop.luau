local emitLoop = {}

emitLoop.attributes = {
	enabled = "EmitLoop",
	duration = "EmitLoopDuration",
	interval = "EmitLoopInterval",
}
emitLoop.defaults = { duration = 1, interval = 0.25 }
emitLoop.minimumInterval = 1 / 60
emitLoop.maximumEmits = 500

local function finite(value, fallback: number, minimum: number): number
	if typeof(value) ~= "number" or value ~= value or math.abs(value) == math.huge then
		return fallback
	end

	return math.max(minimum, value)
end

function emitLoop.supports(instance: Instance?): boolean
	return typeof(instance) == "Instance" and (instance:IsA("BasePart") or instance:IsA("Model"))
end

function emitLoop.settings(instance: Instance)
	local names = emitLoop.attributes

	return {
		enabled = emitLoop.supports(instance) and instance:GetAttribute(names.enabled) == true,
		duration = finite(instance:GetAttribute(names.duration), emitLoop.defaults.duration, 0),
		interval = finite(instance:GetAttribute(names.interval), emitLoop.defaults.interval, emitLoop.minimumInterval),
	}
end

function emitLoop.offsetsFor(settings): { number }
	local offsets = { 0 }

	if not settings.enabled then
		return offsets
	end

	local index = 1

	while index * settings.interval < settings.duration - 1e-6 and #offsets < emitLoop.maximumEmits do
		table.insert(offsets, index * settings.interval)
		index += 1
	end

	return offsets
end

function emitLoop.offsets(instance: Instance?): { number }
	if not emitLoop.supports(instance) then
		return { 0 }
	end

	return emitLoop.offsetsFor(emitLoop.settings(instance :: Instance))
end

function emitLoop.chain(instance: Instance, root: Instance?): { number }
	local combined = { 0 }
	local current: Instance? = instance

	while current do
		local own = emitLoop.offsets(current)

		if #own > 1 then
			local merged = {}

			for _, base in combined do
				for _, offset in own do
					if #merged >= emitLoop.maximumEmits then
						break
					end

					table.insert(merged, base + offset)
				end
			end

			table.sort(merged)
			combined = merged
		end

		if root == nil or current == root then
			break
		end

		current = current.Parent
	end

	return combined
end

function emitLoop.read(instance: Instance, field: string)
	return emitLoop.settings(instance)[field]
end

function emitLoop.write(instance: Instance, field: string, value)
	local name = emitLoop.attributes[field]

	if field == "enabled" then
		instance:SetAttribute(name, if value == true then true else nil)
	elseif field == "duration" then
		instance:SetAttribute(name, finite(value, emitLoop.defaults.duration, 0))
	elseif field == "interval" then
		instance:SetAttribute(name, finite(value, emitLoop.defaults.interval, emitLoop.minimumInterval))
	end
end

return emitLoop
