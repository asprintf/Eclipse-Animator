-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local timelineState = require("rawState").Timeline
local parenting = require("parenting")
local mode = require("poseCache")
local motorMath = require("motorMath")
local interp = require("interp")

local headStabilizer = {}
local live = setmetatable({}, { __mode = "k" })

headStabilizer.isEligible = mode.isEligible

function headStabilizer.isEnabled(motor, time)
	return mode.isEnabled(motor, timelineState.Keyframes[motor], time)
end

function headStabilizer.restoreParented(motor, time)
	local bucket = timelineState.Keyframes[motor] or {}
	local lastOff = -math.huge
	for _, key in bucket do
		if key.GraphOnly or key.Disabled then
			continue
		end

		if key.HS == false and key.Time <= time then
			lastOff = math.max(lastOff, key.Time)
		end
	end

	local first, saved
	for _, key in bucket do
		if key.GraphOnly or key.Disabled then
			continue
		end

		if key.Time > lastOff and key.Time <= time and key.HS == true then
			if not first or key.Time < first.Time then
				first = key
			end

			if
				typeof(key.HSRestoreParented) == "boolean"
				and (not saved or key.Time > saved.Time)
			then
				saved = key
			end
		end
	end

	if saved then
		return saved.HSRestoreParented
	end

	return parenting.keyIsParented(motor, first, timelineState.ParentingDefaults[motor])
end

local function rotationSection(motor, time, bucket)
	local cache = mode.poseCache()
	local entries
	if cache and cache.persistent then
		cache.hsSections = cache.hsSections or setmetatable({}, { __mode = "k" })
		entries = cache.hsSections[motor]
		if not entries or entries.bucket ~= bucket or entries.c1 ~= motor.C1 then
			entries = { bucket = bucket, c1 = motor.C1, sections = {} }
			cache.hsSections[motor] = entries
		end
		for _, section in entries.sections do
			if time >= section.first and time < section.last then
				return section.keys
			end
		end
	end
	local left, right = -math.huge, math.huge
	for _, key in bucket do
		if key.GraphOnly or key.Disabled then
			continue
		end

		if key.HS == false then
			if key.Time <= time then
				left = math.max(left, key.Time)
			else
				right = math.min(right, key.Time)
			end
		end
	end

	local start
	for _, key in bucket do
		if key.GraphOnly or key.Disabled then
			continue
		end

		if
			key.HS == true
			and key.HSRotation
			and key.Time > left
			and key.Time <= time
			and (not start or key.Time < start.Time)
		then
			start = key
		end
	end

	if not start then
		return nil
	end

	local anchor = start.HSRotation * motor.C1.Rotation * start.C0.Rotation:Inverse()
	local converted = {}
	for frame, key in bucket do
		if key.GraphOnly or key.Disabled then
			continue
		end

		if key.Time < start.Time or key.Time > right then
			continue
		end

		local sample = table.clone(key)
		if key.HSRotation then
			local localRotation = key.HSLocalRotation or key.C0.Rotation
			sample.HSRotation = key.HSRotation
				* motor.C1.Rotation
				* localRotation:Inverse()
				* key.C0.Rotation
				* motor.C1.Rotation:Inverse()
		else
			sample.HSRotation = anchor * key.C0.Rotation * motor.C1.Rotation:Inverse()
		end

		sample.PathTangentIn, sample.PathTangentOut = nil, nil
		converted[frame] = sample
	end

	if entries then
		table.insert(entries.sections, { first = start.Time, last = right, keys = converted })
	end
	return converted
end

function headStabilizer.rotationAt(motor, time, evaluatedC0, source)
	local bucket = source or timelineState.Keyframes[motor]
	if not mode.isEnabled(motor, bucket, time) then
		return nil
	end

	local converted = rotationSection(motor, time, bucket)
	if not converted then
		return nil
	end
	local previous, following
	local index = interp.index(converted)
	if index then
		local p, n = interp.search(index, time)
		previous = index[p] and index[p].key
		following = index[n] and index[n].key
	else
		for _, sample in converted do
			if sample.Time <= time and (not previous or sample.Time > previous.Time) then
				previous = sample
			end
			if sample.Time >= time and (not following or sample.Time < following.Time) then
				following = sample
			end
		end
	end

	if not previous then
		return following and following.HSRotation
	end

	local rotation = previous.HSRotation
	local complete = previous.C0
	if following and previous.Time ~= following.Time then
		local alpha = (time - previous.Time) / (following.Time - previous.Time)
		rotation = interp.cframe(converted, previous, following, alpha, "HSRotation").Rotation
		if evaluatedC0 and motor:GetAttribute("EclipseChannelDisabledAny") then
			complete = interp.cframe(converted, previous, following, alpha, "C0")
		end
	end

	if evaluatedC0 and motor:GetAttribute("EclipseChannelDisabledAny") then
		for _, channel in { "qrot_w", "qrot_x", "qrot_y", "qrot_z" } do
			if motor:GetAttribute("EclipseChannelDisabled_" .. channel) then
				return rotation
					* motor.C1.Rotation
					* complete.Rotation:Inverse()
					* evaluatedC0.Rotation
					* motor.C1.Rotation:Inverse()
			end
		end
	end

	return rotation
end

function headStabilizer.captureKey(motor, key, c0)
	if
		not headStabilizer.isEligible(motor)
		or typeof(motor) == "table" and motor.IsEclipseArmatureControl
	then
		return
	end

	if headStabilizer.isEnabled(motor, key.Time) then
		key.HSRestoreParented = headStabilizer.restoreParented(motor, key.Time)
		key.HS, key.Parented, key.WorldCFrame = true, true, nil
	end

	if typeof(key.HS) ~= "boolean" then
		return
	end

	local parent = timelineState.MotorByPart[parenting.realPart0(motor)]
	local world = parent and parenting.worldOf(parent, timelineState.MotorByPart)
		or motor.Part0.CFrame
	key.HSRotation = (world * c0 * motor.C1:Inverse()).Rotation
	key.HSLocalRotation = c0.Rotation
end

function headStabilizer.solve(motor, rotation, motors, map)
	if
		not rotation
		or motor:GetAttribute("EclipseDisabled")
		or motor:GetAttribute("TrackParent") == false
	then
		return
	end

	local locked = { MotorByPart = map }
	for _, other in motors do
		if other ~= motor and other:GetAttribute("TrackParent") == false then
			table.insert(locked, { Motor = other, WorldCF = parenting.worldOf(other, map) })
		end
	end

	local parent = map[parenting.realPart0(motor)]
	local world = parent and parenting.worldOf(parent, map) or motor.Part0.CFrame
	motor.C0 = CFrame.new(motor.C0.Position)
		* world.Rotation:Inverse()
		* rotation
		* motor.C1.Rotation
	motorMath.restoreTrackParentLockedDescendants(locked)
end

local orderCache = setmetatable({}, { __mode = "k" })

local function cachedOrder(motors, map)
	local cached = orderCache[motors]
	if not cached or cached.map ~= map then
		return nil
	end

	local count = 0
	for key, motor in motors do
		count += 1
		if cached.motors[key] ~= motor then
			return nil
		end
	end

	if count ~= cached.count then
		return nil
	end

	for index, motor in cached.ordered do
		if cached.parents[index] ~= (map[parenting.realPart0(motor)] or false) then
			return nil
		end
	end

	return cached.ordered
end

function headStabilizer.ordered(motors, map)
	local reused = cachedOrder(motors, map)
	if reused then
		return reused
	end

	local ordered, visited = {}, {}

	local function visit(motor)
		if visited[motor] then
			return
		end

		visited[motor] = true
		local parent = map[parenting.realPart0(motor)]
		if parent then
			visit(parent)
		end

		table.insert(ordered, motor)
	end

	for _, motor in motors do
		visit(motor)
	end

	local snapshot, parents, count = {}, {}, 0
	for key, motor in motors do
		count += 1
		snapshot[key] = motor
	end

	for index, motor in ordered do
		parents[index] = map[parenting.realPart0(motor)] or false
	end

	orderCache[motors] =
		{ map = map, motors = snapshot, parents = parents, count = count, ordered = ordered }
	return ordered
end

function headStabilizer.apply(rig, time, resample, motors, map)
	for _, motor in headStabilizer.ordered(motors, map) do
		if
			not headStabilizer.isEligible(motor)
			or typeof(motor) == "table" and motor.IsEclipseArmatureControl
		then
			continue
		end

		if
			not headStabilizer.isEnabled(motor, time)
			or require("limbIk").isDriven(motor, time)
			or motor:GetAttribute("EclipseDisabled")
			or motor:GetAttribute("TrackParent") == false
		then
			live[motor] = nil
			continue
		end

		local state = live[motor]
		if resample or not state or state.time ~= time then
			state = { time = time, rotation = headStabilizer.rotationAt(motor, time, motor.C0) }
			live[motor] = state
		elseif state.lastC0 and state.lastC0 ~= motor.C0 then
			state.rotation = parenting.worldOf(motor, map).Rotation
			state.dirty = true
		end

		headStabilizer.solve(motor, state.rotation, motors, map)
		state.lastC0 = motor.C0
	end
end

function headStabilizer.isDirty(motor)
	return live[motor] ~= nil and live[motor].dirty == true
end

function headStabilizer.isCompensated(motor, c0)
	local state = live[motor]
	return state ~= nil and state.lastC0 == c0 and not state.dirty
end

function headStabilizer.markRecorded(motor)
	if live[motor] then
		live[motor].dirty = false
	end
end

function headStabilizer.clearLive()
	table.clear(live)
end

return headStabilizer
