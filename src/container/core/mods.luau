-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local mods = {}
mods.KINDS = {
	"Loop",
	"Generator",
	"Built-In Function",
	"Envelope",
	"Cycles",
	"Noise",
	"Limits",
	"Stepped Interpolation",
}
local names = {
	Generator = "Generator",
	["Built-In Function"] = "Built-In Function",
	Envelope = "Envelope",
	Cycles = "Cycles",
	Noise = "Noise",
	Limits = "Limits",
	["Stepped Interpolation"] = "Stepped",
}
mods.FUNCTIONS =
	{ "Sine", "Cosine", "Tangent", "Square Root", "Natural Logarithm", "Normalized Sine" }
mods.CYCLE_MODES = { "No Cycles", "Repeat Motion", "Repeat with Offset", "Repeat Mirrored" }
mods.BLENDS = { "Replace", "Add", "Subtract", "Multiply" }
mods.GENERATOR_MODES = { "Expanded Polynomial", "Factorized Polynomial" }
local function lattice(x, y, z)
	local seed = bit32.bxor((x % 1048576) * 1597, (y % 1048576) * 3571, (z % 1048576) * 6661, 0x6D2B79F5)
	seed = bit32.bxor(seed, bit32.lshift(seed, 13))
	seed = bit32.bxor(seed, bit32.rshift(seed, 17))
	seed = bit32.bxor(seed, bit32.lshift(seed, 5))
	return seed / 4294967295
end

local function field(x, y, z)
	local coordinates = { x, y, z }
	local cells, blends = {}, {}
	for axis, coordinate in coordinates do
		cells[axis] = math.floor(coordinate)
		local fraction = coordinate - cells[axis]
		blends[axis] = fraction * fraction * (3 - 2 * fraction)
	end
	local value = 0
	for corner = 0, 7 do
		local dx, dy, dz = bit32.band(corner, 1), bit32.band(bit32.rshift(corner, 1), 1), bit32.rshift(corner, 2)
		local weight = (dx == 0 and 1 - blends[1] or blends[1])
			* (dy == 0 and 1 - blends[2] or blends[2])
			* (dz == 0 and 1 - blends[3] or blends[3])
		value += lattice(cells[1] + dx, cells[2] + dy, cells[3] + dz) * weight
	end
	return value
end

function mods.fbm(x, y, detail, roughness, lacunarity)
	detail = math.clamp(detail or 0, 0, 16)
	local accumulated, normalization, amplitude, frequency = 0, 0, 1, 1
	for octave = 0, math.ceil(detail) do
		local contribution = math.min(1, detail + 1 - octave) * amplitude
		accumulated += field(x * frequency, y * frequency, octave * 19.37 + 0.41) * contribution
		normalization += contribution
		amplitude *= math.clamp(roughness or 0.5, 0, 1)
		frequency *= math.clamp(lacunarity or 2, 0, 16)
	end
	return normalization > 0 and accumulated / normalization or 0.5
end

function mods.turbulence(size, x, y, z, depth)
	if size == 0 then
		return 0
	end
	local value, mass = 0, 0
	for octave = 0, math.clamp(math.floor(depth or 0), 0, 16) do
		local weight = 2 ^ -octave
		local frequency = 1 / (size * weight)
		value += field((x + 1) * frequency, (y + 1) * frequency, (z + 1) * frequency) * weight
		mass += weight
	end
	return value / mass
end

function mods.defaultName(kind)
	return names[kind] or kind
end

function mods.new(kind)
	local smoothLoop = kind == "Loop"
	if smoothLoop then
		kind = "Cycles"
	end

	local m = {
		Type = kind,
		Name = names[kind] or kind,
		Mute = false,
		Expanded = true,
		Active = false,
		UseInfluence = false,
		Influence = 1,
		UseRange = false,
		RangeInSceneTime = false,
		Start = 0,
		End = 0,
		BlendIn = 0,
		BlendOut = 0,
	}
	if kind == "Generator" then
		m.Mode = "Expanded Polynomial"
		m.Order = 1
		m.Coefficients = { 0, 1 }
		m.Additive = false
	elseif kind == "Built-In Function" then
		m.Function = "Sine"
		m.Amplitude = 1
		m.PhaseMultiplier = 1
		m.PhaseOffset = 0
		m.ValueOffset = 0
		m.Additive = false
	elseif kind == "Envelope" then
		m.Reference = 0
		m.Min = -1
		m.Max = 1
		m.Points = {}
	elseif kind == "Cycles" then
		m.BeforeMode = "Repeat Motion"
		m.AfterMode = "Repeat Motion"
		m.BeforeCount = 0
		m.AfterCount = 0
		m.SmoothSeam = true
		if smoothLoop then
			m.Name = "Loop"
		end
	elseif kind == "Noise" then
		m.Blend = "Replace"
		m.Scale = 1
		m.Strength = 1
		m.Phase = 1
		m.Offset = 0
		m.Depth = 0
		m.Lacunarity = 2
		m.Roughness = 0.5
		m.Legacy = false
		m.RepeatRange = false
	elseif kind == "Limits" then
		m.UseMinX = false
		m.UseMinY = false
		m.UseMaxX = false
		m.UseMaxY = false
		m.MinX = 0
		m.MinY = 0
		m.MaxX = 0
		m.MaxY = 0
	elseif kind == "Stepped Interpolation" then
		m.Step = 2
		m.StepOffset = 0
		m.UseStepStart = false
		m.UseStepEnd = false
		m.StepStart = 0
		m.StepEnd = 0
	else
		error("Unknown modifier " .. tostring(kind))
	end

	return m
end

function mods.uniqueName(stack, modifier, wanted)
	local base = wanted ~= "" and wanted or mods.defaultName(modifier.Type)

	local function taken(name)
		for _, other in stack do
			if other ~= modifier and other.Name == name then
				return true
			end
		end

		return false
	end

	if not taken(base) then
		return base
	end

	local stem = string.match(base, "^(.-)%.%d%d%d+$") or base
	local index = 1
	while taken(string.format("%s.%03d", stem, index)) do
		index += 1
	end

	return string.format("%s.%03d", stem, index)
end

function mods.clone(value)
	if type(value) ~= "table" then
		return value
	end

	local out = {}
	for k, v in value do
		out[k] = mods.clone(v)
	end

	return out
end

function mods.verify(m)
	if m.Type == "Generator" then
		m.Order = math.clamp(math.floor(m.Order or 1), 1, 100)
		local size = m.Mode == "Factorized Polynomial" and m.Order * 2 or m.Order + 1
		m.Coefficients = m.Coefficients or {}
		for i = 1, size do
			m.Coefficients[i] = m.Coefficients[i] or 0
		end

		for i = #m.Coefficients, size + 1, -1 do
			m.Coefficients[i] = nil
		end
	elseif m.Type == "Envelope" then
		table.sort(m.Points, function(a, b)
			return a.Frame < b.Frame
		end)
	end

	return m
end

function mods.influence(m, t)
	local influence = m.UseInfluence and m.Influence or 1
	if m.UseRange then
		if t < m.Start or t > m.End then
			return 0
		end

		if m.BlendIn ~= 0 and t >= m.Start and t <= m.Start + m.BlendIn then
			return influence * (t - m.Start) / m.BlendIn
		end

		if m.BlendOut ~= 0 and t <= m.End and t >= m.End - m.BlendOut then
			local a, b = m.End, m.End - m.BlendOut
			return influence * (t - a) / (b - a)
		end
	end

	return influence
end

local function inRange(m, t)
	return not m.UseRange or (m.Start <= t and m.End >= t)
end

local function cyclesTime(modifier, time, domain, sample)
	sample.offset = 0
	local bounds = type(domain) == "function" and domain() or domain
	if not bounds then return time end
	local start, finish = bounds[1], bounds[3]
	local span = finish - start
	if span <= 0 or (time >= start and time <= finish) then return time end
	local preceding = time < start
	local mode = preceding and modifier.BeforeMode or modifier.AfterMode
	local limit = preceding and modifier.BeforeCount or modifier.AfterCount
	local distance = preceding and (start - time) / span or (time - finish) / span
	if mode == "No Cycles" or (limit ~= 0 and distance > limit) then return time end
	local phase = (time - start) / span
	local repetition = preceding and math.floor(phase) or math.ceil(phase) - 1
	local fraction = phase - repetition
	if mode == "Repeat with Offset" then sample.offset = repetition * (bounds[4] - bounds[2]) end
	if mode == "Repeat Mirrored" and repetition % 2 ~= 0 then fraction = 1 - fraction end
	return start + fraction * span
end

local function steppedTime(modifier, time)
	if modifier.Step == 0 or modifier.UseStepStart and time < modifier.StepStart or modifier.UseStepEnd and time > modifier.StepEnd then return time end
	local distance = time - modifier.StepOffset
	local blocks = math.floor(math.abs(distance / modifier.Step)) * math.sign(distance / modifier.Step)
	return modifier.StepOffset + blocks * modifier.Step
end

local function limitsTime(modifier, time)
	if modifier.UseMinX and time < modifier.MinX then return modifier.MinX end
	return modifier.UseMaxX and math.min(time, modifier.MaxX) or time
end

local timeValue = { Cycles = cyclesTime, ["Stepped Interpolation"] = steppedTime, Limits = limitsTime }

local function generator(modifier, input, time)
	local coefficients = modifier.Coefficients
	local value = modifier.Mode == "Factorized Polynomial" and 1 or 0
	if modifier.Mode == "Factorized Polynomial" then
		for factor = 1, modifier.Order do
			value *= (coefficients[factor * 2 - 1] or 0) * time + (coefficients[factor * 2] or 0)
		end
	else
		for degree = modifier.Order + 1, 1, -1 do value = value * time + (coefficients[degree] or 0) end
	end
	return value + (modifier.Additive and input or 0)
end

local functions = {
	Sine = math.sin,
	Cosine = math.cos,
	Tangent = function(x) return math.abs(math.cos(x)) > 1e-7 and math.tan(x) or nil end,
	["Natural Logarithm"] = function(x) return x > 1 and math.log(x) or nil end,
	["Square Root"] = function(x) return x > 0 and math.sqrt(x) or nil end,
	["Normalized Sine"] = function(x) return math.abs(x) < 0.0001 and 1 or math.sin(math.pi * x) / (math.pi * x) end,
}

local function builtin(modifier, input, time)
	local operation = functions[modifier.Function]
	if not operation then return input end
	local value = operation(time * modifier.PhaseMultiplier + modifier.PhaseOffset)
	if value == nil then return modifier.Additive and input or 0 end
	return modifier.Amplitude * value + modifier.ValueOffset + (modifier.Additive and input or 0)
end

local function envelope(modifier, value, time)
	local points = modifier.Points
	local span = modifier.Max - modifier.Min
	if #points == 0 or span == 0 then return value end
	local low, high = 1, #points
	while low < high do
		local middle = math.floor((low + high) / 2)
		if points[middle].Frame < time then low = middle + 1 else high = middle end
	end
	local b = points[low]
	local a = points[math.max(1, low - 1)]
	local alpha = b.Frame > a.Frame and math.clamp((time - a.Frame) / (b.Frame - a.Frame), 0, 1) or 0
	local minimum = a.Min + (b.Min - a.Min) * alpha
	local maximum = a.Max + (b.Max - a.Max) * alpha
	return minimum + (maximum - minimum) * (value - modifier.Reference - modifier.Min) / span
end

local function noiseSample(m, t)
	local n
	if m.Legacy then
		n = mods.turbulence(m.Scale, t - m.Offset, m.Phase, 0.1, m.Depth)
	else
		local scale = m.Scale == 0 and 0 or 1 / m.Scale
		n = mods.fbm(
			(t - m.Offset) * scale + 0.61803398874,
			m.Phase,
			m.Depth,
			m.Roughness,
			m.Lacunarity
		)
	end

	return n
end

local function noise(m, v, t)
	local n = noiseSample(m, t)
	if m.RepeatRange and m.UseRange and m.End > m.Start then
		local span = m.End - m.Start
		local alpha = math.clamp((t - m.Start) / span, 0, 1)
		local blend = alpha * alpha * (3 - 2 * alpha)
		n = n * (1 - blend) + noiseSample(m, t - span) * blend
	end

	if m.Blend == "Add" then
		return v + n * m.Strength
	elseif m.Blend == "Subtract" then
		return v - n * m.Strength
	elseif m.Blend == "Multiply" then
		return v * n * m.Strength
	end

	return v + (n - 0.5) * m.Strength
end

local function limits(m, v)
	if m.UseMinY and v < m.MinY then
		v = m.MinY
	end

	if m.UseMaxY and v > m.MaxY then
		v = m.MaxY
	end

	return v
end

local valueValue = {
	Generator = generator,
	["Built-In Function"] = builtin,
	Envelope = envelope,
	Noise = noise,
	Limits = limits,
	Cycles = function(_, v, _, store)
		return v + (store.offset or 0)
	end,
}

local function poleOffset(entry, frame)
	if not entry or entry.Off or entry.Muted then
		return 0
	end

	local value = 0
	for _, m in entry.Stack or {} do
		if
			m.RangeInSceneTime
			and m.Type == "Generator"
			and m.Additive
			and not m.Mute
			and inRange(m, frame)
		then
			value += generator(m, 0, frame) * mods.influence(m, frame)
		end
	end

	return value
end

function mods.evaluate(entry, frame, baseAt, range)
	if entry and entry.Muted then
		return entry.MuteValue or 0, frame
	end

	local stack = entry and entry.Stack
	if not stack or #stack == 0 or entry.Off then
		return baseAt(frame), frame
	end

	local stores = {}
	local t = frame
	for i = #stack, 1, -1 do
		local m = stack[i]
		local fn = timeValue[m.Type]
		if fn and not m.Mute and inRange(m, t) then
			stores[i] = stores[i] or {}
			local n = fn(m, t, range, stores[i])
			local influence = mods.influence(m, t)
			t = influence * n + (1 - influence) * t
		end
	end

	local v = baseAt(t)
	for i = 1, #stack do
		local m = stack[i]
		local fn = valueValue[m.Type]
		local sampleTime = t
		if
			m.Type == "Noise"
			and m.RepeatRange
			and m.UseRange
			and m.End > m.Start
			and t >= m.Start
		then
			sampleTime = m.Start + (t - m.Start) % (m.End - m.Start)
		end

		local rangeTime = m.RangeInSceneTime and frame or sampleTime
		if
			fn
			and not (m.RangeInSceneTime and m.Type == "Generator" and m.Additive)
			and not m.Mute
			and inRange(m, rangeTime)
		then
			local n = fn(m, v, sampleTime, stores[i] or {})
			local influence = mods.influence(m, rangeTime)
			v = influence * n + (1 - influence) * v
		end
	end

	return v + poleOffset(entry, frame), t
end

function mods.keysUsable(entry)
	local stack = entry and entry.Stack
	if not stack or entry.Off then
		return true
	end

	for i = #stack, 1, -1 do
		local m = stack[i]
		if m.Mute then
			continue
		end

		if m.Type == "Cycles" or m.Type == "Stepped Interpolation" or m.Type == "Noise" then
			continue
		end

		if (m.Type == "Generator" or m.Type == "Built-In Function") and m.Additive then
			continue
		end

		return false
	end

	return true
end

function mods.cycleType(entry)
	local m = entry and not entry.Off and entry.Stack and entry.Stack[1]
	if not m or m.Type ~= "Cycles" or m.Mute or m.UseRange or m.UseInfluence then
		return nil
	end

	if m.BeforeCount ~= 0 or m.AfterCount ~= 0 then
		return nil
	end

	if m.BeforeMode == "Repeat Motion" and m.AfterMode == "Repeat Motion" then
		return "Perfect"
	end

	local function ok(mode)
		return mode == "Repeat Motion" or mode == "Repeat with Offset"
	end

	if ok(m.BeforeMode) and ok(m.AfterMode) then
		return "Offset"
	end

	return nil
end

function mods.extends(entry)
	if entry and entry.Muted then
		return true
	end

	local stack = entry and not entry.Off and entry.Stack
	if not stack then
		return false
	end

	for _, m in stack do
		if not m.Mute then
			return true
		end
	end

	return false
end

local channelsValue = {
	loc_x = true,
	loc_y = true,
	loc_z = true,
	rot_x = true,
	rot_y = true,
	rot_z = true,
	qrot_w = true,
	qrot_x = true,
	qrot_y = true,
	qrot_z = true,
	scale_x = true,
	scale_y = true,
	scale_z = true,
}
mods.CHANNELS = channelsValue

local function raw()
	return require("rawState").Timeline
end

local function store()
	local state = raw()
	state.CurveModifiers = state.CurveModifiers or {}
	return state.CurveModifiers
end

function mods.entries(motor)
	local all = raw().CurveModifiers
	return all and all[motor]
end

function mods.get(motor, id)
	local entries = mods.entries(motor)
	return entries and entries[id]
end

function mods.ensure(motor, id)
	assert(channelsValue[id], "Unknown channel " .. tostring(id))
	local all = store()
	all[motor] = all[motor] or {}
	all[motor][id] = all[motor][id] or { Off = false, Stack = {} }
	return all[motor][id]
end

function mods.preparePoleRecord(motor, c0, frame)
	local entries = motor and mods.entries(motor)
	if not entries or typeof(c0) ~= "CFrame" then
		return c0
	end

	return c0
		- Vector3.new(
			poleOffset(entries.loc_x, frame),
			poleOffset(entries.loc_y, frame),
			poleOffset(entries.loc_z, frame)
		)
end

function mods.prune(motor)
	local entries = mods.entries(motor)
	if not entries then
		return
	end

	for id, entry in entries do
		if #entry.Stack == 0 and not entry.Off and not entry.Extrapolation and not entry.Muted then
			entries[id] = nil
		end
	end

	if not next(entries) then
		raw().CurveModifiers[motor] = nil
	end
end

function mods.active(entry)
	for _, m in entry and entry.Stack or {} do
		if m.Active then
			return m
		end
	end

	return nil
end

function mods.setActive(entry, modifier)
	for _, m in entry.Stack do
		m.Active = m == modifier
	end
end

function mods.any()
	local all = raw().CurveModifiers
	return all ~= nil and next(all) ~= nil
end

function mods.hasFor(motors)
	local all = raw().CurveModifiers
	if not all then
		return false
	end

	for _, motor in motors do
		for _, entry in all[motor] or {} do
			if mods.extends(entry) or entry.Extrapolation then
				return true
			end
		end
	end

	return false
end

function mods.snapshot(motor)
	return mods.clone(mods.entries(motor))
end

function mods.touch(motor)
	local keys = raw().Keyframes
	local bucket = keys and keys[motor]
	if bucket then
		require("graphCurves").invalidate(bucket)
	end
end

function mods.restore(motor, snapshot)
	local all = store()
	all[motor] = mods.clone(snapshot)
	if all[motor] and not next(all[motor]) then
		all[motor] = nil
	end

	mods.touch(motor)
end

function mods.add(entry, kind)
	if kind == "Loop" then
		local first = entry.Stack[1]
		if first and first.Type == "Cycles" then
			local modifier = mods.new("Loop")
			entry.Stack[1] = modifier
			mods.setActive(entry, modifier)
			return modifier
		end

		local modifier = mods.new("Loop")
		table.insert(entry.Stack, 1, modifier)
		mods.setActive(entry, modifier)
		return modifier
	end

	if kind == "Cycles" and #entry.Stack > 0 then
		return nil,
			"Put the loop before other modifiers in this channel."
	end

	local m = mods.new(kind)
	m.Name = mods.uniqueName(entry.Stack, m, "")
	table.insert(entry.Stack, m)
	mods.setActive(entry, m)
	return m
end

function mods.remove(entry, modifier)
	local index = table.find(entry.Stack, modifier)
	if index then
		table.remove(entry.Stack, index)
	end
end

function mods.move(entry, modifier, index)
	local current = table.find(entry.Stack, modifier)
	if not current then
		return false, "Missing modifier"
	end

	if modifier.Type == "Cycles" then
		return false, "Modifier requires original data"
	end

	local first = entry.Stack[1]
	if first and first.Type == "Cycles" and index == 1 then
		return false, "Modifier requires original data"
	end

	index = math.clamp(index, 1, #entry.Stack)
	if index == current then
		return false
	end

	table.remove(entry.Stack, current)
	table.insert(entry.Stack, index, modifier)
	return true
end

local spans = setmetatable({}, { __mode = "k" })

function mods.keySpan(bucket, id)
	local curves = require("graphCurves")
	local compiled = curves.compile(bucket)
	local channel = compiled.channels[id]
	if channel and #channel > 0 then
		return channel[1].frame, channel[#channel].frame
	end

	local cached = spans[compiled]
	if not cached then
		local first, last
		for frame, key in compiled.legacy or {} do
			if key.GraphOnly or key.Disabled then
				continue
			end

			if not first or frame < first then
				first = frame
			end

			if not last or frame > last then
				last = frame
			end
		end

		cached = { first = first, last = last }
		spans[compiled] = cached
	end

	return cached.first, cached.last
end

function mods.bakeBoundaries(motor, bucket, lastFrame, emit)
	for id, entry in mods.entries(motor) or {} do
		if not entry.Off and not entry.Muted then
			for _, modifier in entry.Stack or {} do
				if modifier.RangeInSceneTime and modifier.UseRange and not modifier.Mute then
					for _, frame in { modifier.Start, modifier.End } do
						if frame >= 0 and frame <= lastFrame then
							emit(frame)
							if frame > 0 then
								emit(math.max(0, frame - 0.0001))
							end

							if frame < lastFrame then
								emit(math.min(lastFrame, frame + 0.0001))
							end
						end
					end
				end
			end
		end

		local m = not entry.Off and entry.Stack and entry.Stack[1]
		if not m or m.Type ~= "Cycles" or m.Mute then
			continue
		end

		local first, last = mods.keySpan(bucket, id)
		if not first or not last or last <= first then
			continue
		end

		local span = last - first

		local function boundary(frame, before)
			if frame < 0 or frame > lastFrame then
				return
			end

			emit(frame)
			local guard = frame + (before and -0.0001 or 0.0001)
			if guard >= 0 and guard <= lastFrame then
				emit(guard)
			end
		end

		local function seams(origin, direction, count, before)
			local lo =
				math.max(0, math.ceil((direction < 0 and origin - lastFrame or -origin) / span))
			local hi = math.floor((direction < 0 and origin or lastFrame - origin) / span)
			if count ~= 0 then
				hi = math.min(hi, count - 1)
			end

			assert(hi - lo < 1000000, "Cycle period is too short for a sampled export")
			for n = lo, hi do
				boundary(origin + direction * n * span, before)
			end
		end

		if m.BeforeMode == "Repeat Motion" then
			seams(first, -1, m.BeforeCount, true)
		end

		if m.AfterMode == "Repeat Motion" then
			seams(last, 1, m.AfterCount, false)
		end

		if m.BeforeMode ~= "No Cycles" and m.BeforeCount > 0 then
			boundary(first - m.BeforeCount * span, true)
		end

		if m.AfterMode ~= "No Cycles" and m.AfterCount > 0 then
			boundary(last + m.AfterCount * span, false)
		end

		if m.UseRange then
			boundary(m.Start, true)
			boundary(m.Start, false)
			boundary(m.End, true)
			boundary(m.End, false)
		end
	end
end

local function eulerOf(cf, id, bucket, t)
	local curves = require("graphCurves")
	local channel = bucket and curves.compile(bucket).channels[id]
	if channel then
		return curves.value(channel, t)
	end

	local x, y, z = curves.euler(cf, curves.rotationOrder(bucket))
	x, y, z = math.rad(x), math.rad(y), math.rad(z)
	return math.deg(if id == "rot_x" then x elseif id == "rot_y" then y else z)
end

local function quatOf(cf, id, bucket, t)
	local curves = require("graphCurves")
	local channel = bucket and curves.compile(bucket).channels[id]
	if channel then
		return curves.value(channel, t)
	end

	local q = require("quaternion").fromCFrame(cf)
	return q[string.sub(id, 6)]
end

function mods.component(id, cf, bucket, t)
	if id == "loc_x" then
		return cf.X
	elseif id == "loc_y" then
		return cf.Y
	elseif id == "loc_z" then
		return cf.Z
	end

	if string.sub(id, 1, 4) == "rot_" then
		return eulerOf(cf, id, bucket, t)
	end

	return quatOf(cf, id, bucket, t)
end

function mods.compose(base, values, bucket, t)
	local p = base.Position
	local rotation = base.Rotation
	if values.rot_x or values.rot_y or values.rot_z then
		local x = values.rot_x or eulerOf(base, "rot_x", bucket, t)
		local y = values.rot_y or eulerOf(base, "rot_y", bucket, t)
		local z = values.rot_z or eulerOf(base, "rot_z", bucket, t)
		local curves = require("graphCurves")
		rotation = curves.rotation(x, y, z, curves.rotationOrder(bucket))
	end

	if values.qrot_w or values.qrot_x or values.qrot_y or values.qrot_z then
		local quaternion = require("quaternion")
		local q = quaternion.fromCFrame(rotation)
		for _, axis in { "w", "x", "y", "z" } do
			local id = "qrot_" .. axis
			if values[id] then
				q[axis] = values[id]
			elseif bucket and require("graphCurves").compile(bucket).channels[id] then
				q[axis] = quatOf(base, id, bucket, t)
			end
		end

		q = quaternion.normalize(q)
		rotation = CFrame.new(0, 0, 0, q.x, q.y, q.z, q.w)
	end

	return CFrame.new(values.loc_x or p.X, values.loc_y or p.Y, values.loc_z or p.Z) * rotation
end

function mods.applyC0(motor, time, fps, localAt, bucket)
	local entries = mods.entries(motor)
	if not entries then
		return nil
	end

	local cache = {}

	local function at(t)
		local v = cache[t]
		if not v then
			v = localAt(t)
			cache[t] = v
		end

		return v
	end

	local values = {}
	local any = false
	for id, entry in entries do
		if string.sub(id, 1, 6) == "scale_" or not mods.extends(entry) then
			continue
		end

		if entry.Muted and id:sub(1, 4) == "rot_" then
			any = true
			continue
		end

		local function range()
			local first, last = mods.keySpan(bucket, id)
			return first
					and {
						first,
						mods.component(id, at(first / fps), bucket, first / fps),
						last,
						mods.component(id, at(last / fps), bucket, last / fps),
					}
				or nil
		end

		local function sample(frame)
			local curves = require("graphCurves")
			local first = entry.Stack and entry.Stack[1]
			if first and first.SmoothSeam and mods.cycleType(entry) and bucket then
				local compiled = curves.compile(bucket)
				local channel = compiled.channels[id]
				if not channel then
					compiled.loopChannels = compiled.loopChannels or {}
					channel = compiled.loopChannels[id]
					if not channel then
						channel = { id = id }
						for _, key in bucket do
							if key.Time and not key.Disabled and not key.GraphOnly then
								local point = curves.newPoint(key, id)
								point.Value = mods.component(id, at(key.Time), bucket, key.Time)
								table.insert(channel, {
									time = key.Time,
									key = key,
									point = point,
								})
							end
						end

						table.sort(channel, function(a, b)
							return a.time < b.time
						end)
						compiled.loopChannels[id] = channel
					end
				end

				if #channel >= 3 then
					local view = curves.loopModifier(channel, entry)
					if view ~= channel then
						return curves.value(view, frame / fps)
					end
				end
			end

			return mods.component(id, at(frame / fps), bucket, frame / fps)
		end

		values[id] = mods.evaluate(entry, time * fps, sample, range)
		any = true
	end

	if not any then
		return nil
	end

	local result = mods.compose(at(time), values, bucket, time)
	local muted = {}
	local hasMuted = false
	local rotationRest
	for id, entry in entries do
		if entry.Muted then
			if id:sub(1, 4) == "rot_" then
				rotationRest = rotationRest
					or (entry.MuteRest and CFrame.new(table.unpack(entry.MuteRest)))
					or raw().DefaultPose[motor]
					or CFrame.identity
			elseif id:sub(1, 4) == "loc_" then
				muted[id] = entry.MuteValue or 0
				hasMuted = true
			end
		end
	end

	if hasMuted then
		result = mods.compose(result, muted, nil, time)
	end

	if rotationRest then
		local basis = rotationRest.Rotation
		local curves = require("graphCurves")
		local order = curves.rotationOrder(bucket)
		local x, y, z = curves.euler(basis:Inverse() * result.Rotation, order)
		if entries.rot_x and entries.rot_x.Muted then
			x = 0
		end

		if entries.rot_y and entries.rot_y.Muted then
			y = 0
		end

		if entries.rot_z and entries.rot_z.Muted then
			z = 0
		end

		result = CFrame.new(result.Position) * basis * curves.rotation(x, y, z, order)
	end

	return result
end

function mods.applyScale(motor, time, fps, scaleAt, bucket)
	local entries = mods.entries(motor)
	if not entries then
		return nil, false
	end

	local cache = {}

	local function at(t)
		local v = cache[t]
		if v == nil then
			v = scaleAt(t) or false
			cache[t] = v
		end

		return v or nil
	end

	local out, any = nil, false
	for id, entry in entries do
		if string.sub(id, 1, 6) ~= "scale_" or not mods.extends(entry) then
			continue
		end

		local function value(frame)
			local s = at(frame / fps)
			return s and s[id] or 1
		end

		local function range()
			local first, last = mods.keySpan(bucket, id)
			return first and { first, value(first), last, value(last) } or nil
		end

		out = out or table.clone(at(time) or { scale_x = 1, scale_y = 1, scale_z = 1 })
		out[id] = mods.evaluate(entry, time * fps, value, range)
		any = true
	end

	return out, any
end

function mods.collect(rig, state, pathOf)
	local tracks = {}
	for motor, entries in state.CurveModifiers or {} do
		local part = motor.Part1
		local path = part and pathOf(part, rig)
		if not path then
			continue
		end

		local channels = {}
		for id, entry in entries do
			if #entry.Stack > 0 or entry.Off or entry.Extrapolation or entry.Muted then
				channels[id] = mods.clone(entry)
			end
		end

		if next(channels) then
			table.insert(tracks, { path = path, channels = channels })
		end
	end

	return tracks
end

function mods.load(tracks, state, resolveMotor)
	state.CurveModifiers = state.CurveModifiers or {}
	for _, track in tracks or {} do
		local motor = resolveMotor(track.path)
		if not motor then
			continue
		end

		local entries = {}
		for id, entry in track.channels or {} do
			if not channelsValue[id] or type(entry) ~= "table" then
				continue
			end

			local stack = {}
			for _, m in entry.Stack or {} do
				if type(m) == "table" and table.find(mods.KINDS, m.Type) then
					local fresh = mods.new(m.Type)
					for k, v in m do
						if fresh[k] ~= nil and type(fresh[k]) == type(v) then
							fresh[k] = v
						end
					end

					table.insert(stack, mods.verify(fresh))
				end
			end

			entries[id] = {
				Off = entry.Off == true,
				Stack = stack,
				Extrapolation = entry.Extrapolation == "Linear" and "Linear" or nil,
				Muted = entry.Muted == true or nil,
				MuteValue = type(entry.MuteValue) == "number"
						and entry.MuteValue == entry.MuteValue
						and math.abs(entry.MuteValue) < 1e12
						and entry.MuteValue
					or 0,
			}
			if
				entries[id].Muted
				and id:sub(1, 4) == "rot_"
				and type(entry.MuteRest) == "table"
				and #entry.MuteRest == 12
			then
				local valid = true
				for _, v in entry.MuteRest do
					if type(v) ~= "number" or v ~= v or math.abs(v) >= 1e12 then
						valid = false
						break
					end
				end

				if valid then
					entries[id].MuteRest = table.clone(entry.MuteRest)
				end
			end
		end

		if next(entries) then
			state.CurveModifiers[motor] = entries
			mods.touch(motor)
		end
	end
end

return mods
