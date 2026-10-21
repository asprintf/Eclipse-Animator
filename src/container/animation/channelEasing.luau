-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local defaults = require("defaults")
defaults = table.clone(defaults)
defaults.Amplitude = defaults.Amplitude or 1
defaults.Period = defaults.Period or 0.3
defaults.Overshoot = defaults.Overshoot or 1.70158
local e = {}
e.fields = {
	"EasingStyle",
	"EasingDirection",
	"HandleType",
	"BezierPoints",
	"Amplitude",
	"Period",
	"MoonEasing",
	"Overshoot",
}

function e.isAutomaticBezier(key)
	local points = key.BezierPoints or defaults.BezierPoints
	for i, value in { 0.42, 0, 0.58, 1 } do
		if type(points[i]) ~= "number" or math.abs(points[i] - value) > 1e-7 then
			return false
		end
	end
	local handle = key.HandleType or defaults.HandleType
	return handle == "Automatic" or handle == "AutoClamped" or handle == "Vector"
end

function e.setOption(key, field, value)
	key[field] = value
	if
		(key.EasingStyle or defaults.EasingStyle) == "Bezier"
		and (
			field == "EasingDirection" and value == "Automatic"
			or field == "HandleType" and (value == "Automatic" or value == "AutoClamped")
		)
	then
		key.BezierPoints = { 0.42, 0, 0.58, 1 }
		if field == "EasingDirection" then
			key.HandleType = "AutoClamped"
		end
	end
end

function e.clone(v)
	if type(v) ~= "table" then
		return v
	end

	local out = {}
	for k, x in v do
		out[k] = e.clone(x)
	end

	return out
end

function e.equal(a, b)
	if typeof(a) == "EnumItem" then
		a = a.Name
	end

	if typeof(b) == "EnumItem" then
		b = b.Name
	end

	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end

	for k, v in a do
		if not e.equal(v, b[k]) then
			return false
		end
	end

	for k in b do
		if a[k] == nil then
			return false
		end
	end

	return true
end

function e.merge(key, override)
	if not override then
		return key
	end

	local result = table.clone(key)
	for field, value in override do
		result[field] = value
	end

	return result
end

function e.resolve(key, id)
	local channel = key and key.Channels and key.Channels[id]
	return e.merge(key, channel and channel.Easing)
end

function e.view(key, id)
	local point = key.GraphCurves and key.GraphCurves[id]
	if not point then
		return e.resolve(key, id)
	end

	if point.ChannelEasing then
		return e.merge(key, point.ChannelEasing)
	end

	local result = table.clone(key)
	if point.Interpolation == "Legacy" then
		for k, v in point.Easing or {} do
			result[k] = v
		end
	elseif point.Interpolation then
		result.EasingStyle = point.Interpolation
	end

	if point.HandleType then
		result.HandleType = point.HandleType
	end

	return result
end

function e.editAll(key, mutate, bucket, handleOnly)
	local drafts = {}

	local function stage(target, field, source)
		local draft = table.clone(source)
		for _, name in e.fields do
			if type(draft[name]) == "table" then
				draft[name] = e.clone(draft[name])
			end
		end

		mutate(draft)
		table.insert(
			drafts,
			{ target = target, field = field, value = draft, handle = source.HandleType }
		)
	end

	for _, channel in pairs(key.Channels or {}) do
		stage(channel, "Easing", e.merge(key, channel.Easing))
	end

	for id, point in pairs(key.GraphCurves or {}) do
		if not point.Empty then
			stage(point, "ChannelEasing", e.view(key, id))
		end
	end

	mutate(key)
	for _, row in drafts do
		local overrides = {}
		for _, field in e.fields do
			local value = row.value[field] or defaults[field]
			if not e.equal(value, key[field] or defaults[field]) then
				overrides[field] = e.clone(value)
			end
		end

		row.target[row.field] = next(overrides) and overrides or nil
		if row.field == "ChannelEasing" and row.handle ~= row.value.HandleType then
			row.target.HandleType = row.value.HandleType
			row.target.BlenderHandles = nil
			row.target.In, row.target.Out = nil, nil
		end
	end

	require("graphCurves").syncEasing(key, handleOnly, bucket)
	if handleOnly then
		for id, point in pairs(key.GraphCurves or {}) do
			if not point.Empty then
				e.graphChanged(key, id)
			end
		end
	end
end

function e.edit(key, id, mutate, bucket, handleOnly)
	local point = key.GraphCurves and key.GraphCurves[id]
	local channel = key.Channels and key.Channels[id]
	if not point and not channel then
		return false
	end

	local before = e.view(key, id)
	local draft = table.clone(before)
	for _, field in e.fields do
		if type(draft[field]) == "table" then
			draft[field] = e.clone(draft[field])
		end
	end

	mutate(draft)
	local changed = false
	for _, field in e.fields do
		if not e.equal(before[field] or defaults[field], draft[field] or defaults[field]) then
			changed = true
			break
		end
	end

	if not changed then
		return false
	end

	local overrides = {}
	for _, field in e.fields do
		local value = draft[field] or defaults[field]
		if not e.equal(value, key[field] or defaults[field]) then
			overrides[field] = e.clone(value)
		end
	end

	if not next(overrides) then
		overrides = nil
	end

	if point then
		point.ChannelEasing = overrides
		if before.HandleType ~= draft.HandleType then
			point.HandleType = draft.HandleType
			point.BlenderHandles = nil
			point.In, point.Out = nil, nil
		end
		require("graphCurves").syncEasing(key, handleOnly, bucket, id)
		if handleOnly then
			e.graphChanged(key, id)
		end
	else
		channel.Easing = overrides
	end

	return true
end

function e.graphChanged(key, id)
	local point = key.GraphCurves and key.GraphCurves[id]
	if point then
		point.LegacyRotation = nil
	end
	if not point or not point.ChannelEasing then
		return
	end

	local override = point.ChannelEasing
	local style = point.Interpolation == "Legacy" and point.Easing and point.Easing.EasingStyle
		or point.Interpolation
	for field, value in { EasingStyle = style, HandleType = point.HandleType } do
		override[field] = if e.equal(value, key[field] or defaults[field]) then nil else value
	end

	if not next(override) then
		point.ChannelEasing = nil
	end
end

return e
