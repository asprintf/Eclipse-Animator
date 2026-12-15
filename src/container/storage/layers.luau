-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local l = {}
local rawValue = require("rawState").Timeline
local main = require("state")
local properties = require("properties")
local policy = require("policy")
local interp = require("interp")
local physicsModule = require("simulationCache")
local http = game:GetService("HttpService")
local listeners = {}
local refs

local evaluation
local physicsSource
local exportPoseScope = {}

local function withEvaluation(fn)
	if evaluation then
		return fn()
	end

	evaluation = { owners = {}, rigs = {}, weights = {}, solo = {}, samples = {} }
	for _, rig in main.getAllRigs() do
		evaluation.rigs[rig] = true
	end

	local result = table.pack(xpcall(fn, debug.traceback))
	evaluation = nil
	if not result[1] then
		error(result[2], 0)
	end

	return table.unpack(result, 2, result.n)
end

local function notify()
	for callback in listeners do
		callback()
	end
end

function l.subscribe(callback)
	listeners[callback] = true
	return function()
		listeners[callback] = nil
	end
end

function l.init(value)
	refs = value
end

local function clone(value, key)
	if key == "Button" then
		return nil
	end

	if key == "Motor" or key == "Part" or typeof(value) ~= "table" then
		return value
	end

	local out = {}
	for k, v in value do
		out[k] = clone(v, k)
	end

	return out
end

l.clone = clone

function l.owner(motor)
	if not motor then
		return nil
	end

	if typeof(motor) == "table" and motor.Rig then
		return motor.Rig
	end

	local jointOwner = require("membership").jointOwner(motor)
	if jointOwner then
		return jointOwner
	end

	local object = motor.Part1 or motor.Parent
	if typeof(object) == "Instance" and object:GetAttribute("EclipseNavigationOrigin") then
		return main.currentRig
	end

	if evaluation and evaluation.owners[motor] ~= nil then
		return evaluation.owners[motor] or nil
	end

	local rigs = not evaluation and main.getAllRigs()
	while typeof(object) == "Instance" do
		if
			evaluation and evaluation.rigs[object]
			or not evaluation and table.find(rigs, object)
		then
			if evaluation then
				evaluation.owners[motor] = object
			end

			return object
		end

		object = object.Parent
	end

	local membership = require("membership")
	for _, rig in main.getAllRigs() do
		local owned = membership.ownedKeys(rawValue, rig)
		if membership.belongs(motor, rig, owned) then
			if evaluation then
				evaluation.owners[motor] = rig
			end

			return rig
		end
	end

	return nil
end

local function find(data, id)
	for _, layer in data.layers do
		if layer.id == id then
			return layer
		end
	end

	return data.layers[1]
end

local function forRig(data, rig)
	local layer = find(data, rig and data.activeByRig and data.activeByRig[rig])
	if layer.id == "base" or layer.owner == rig and not layer.locked then
		return layer
	end

	return data.layers[1]
end

local function flush(raw, data)
	if not data.view or raw._LayerContext or raw._LayerBaked or raw._LayerReading then
		return
	end

	for motor, layer in data.viewOwners do
		layer.keys[motor] = raw.Keyframes[motor]
	end

	for motor, bucket in raw.Keyframes do
		if not data.viewOwners[motor] then
			local layer = forRig(data, l.owner(motor))
			layer.keys[motor] = bucket
			data.viewOwners[motor] = layer
		end
	end

	data.view = raw.Keyframes
end

function l.rebuild(raw)
	raw = raw or rawValue
	local data = raw.AnimationLayers
	if not data then
		return
	end

	local view, owners = {}, {}
	for _, layer in data.layers do
		for motor, bucket in layer.keys do
			if forRig(data, l.owner(motor)) == layer then
				view[motor] = bucket
				owners[motor] = layer
			end
		end
	end

	local destination = raw.Keyframes
	for _, layer in data.layers do
		if layer.keys == destination then
			layer.keys = table.clone(destination)
		end
	end

	table.clear(destination)
	for motor, bucket in view do
		destination[motor] = bucket
	end

	data.view = destination
	data.viewOwners = owners
	local clips = physicsModule.list(raw)
	if #clips > 0 then
		physicsModule.set(raw, clips)
	end

	data.active = forRig(data, data.master).id
end

function l.ensure(raw)
	raw = raw or rawValue
	if not raw.AnimationLayers then
		raw.AnimationLayers = {
			scoped = true,
			master = main.currentRig,
			active = "base",
			activeByRig = {},
			layers = {
				{
					id = "base",
					name = "Base Animation",
					mode = "Override",
					weight = 1,
					keys = raw.Keyframes,
					properties = {},
				},
			},
		}
		l.rebuild(raw)
	end

	local data = raw.AnimationLayers
	if
		evaluation
		and evaluation.raw == raw
		and evaluation.data == data
		and evaluation.keys == raw.Keyframes
	then
		return data
	end

	if data.scoped and not table.find(main.getAllRigs(), data.master) then
		data.master = main.currentRig
		data.active = forRig(data, data.master).id
	end

	if not data.scoped then
		local oldActive = data.active
		local rows = { data.layers[1] }
		local activeByRig = {}
		for _, rig in main.getAllRigs() do
			for i = 2, #data.layers do
				local old = data.layers[i]
				local row = { keys = {}, properties = {} }
				for k, v in old do
					if k ~= "keys" and k ~= "properties" then
						row[k] = clone(v)
					end
				end

				row.id = http:GenerateGUID(false)
				row.owner = rig
				for motor, bucket in old.keys do
					if l.owner(motor) == rig then
						row.keys[motor] = bucket
					end
				end

				row.properties[rig] = old.properties[rig]
				table.insert(rows, row)
				if old.id == oldActive then
					activeByRig[rig] = row.id
				end
			end
		end

		data.layers = rows
		data.activeByRig = activeByRig
		data.master = main.currentRig
		data.scoped = true
		l.rebuild(raw)
	else
		flush(raw, data)
	end

	if evaluation then
		evaluation.raw = raw
		evaluation.data = data
		evaluation.keys = raw.Keyframes
	end

	return data
end

function l.has(raw)
	return raw.AnimationLayers ~= nil and #raw.AnimationLayers.layers > 1 and not raw._LayerBaked
end

function l.active(raw, motor)
	local data = l.ensure(raw)
	if motor then
		return forRig(data, l.owner(motor))
	end

	return forRig(data, data.master)
end

function l.stack(raw, rig)
	local data = l.ensure(raw)
	rig = rig or data.master
	local rows = { data.layers[1] }
	for i = 2, #data.layers do
		if data.layers[i].owner == rig then
			table.insert(rows, data.layers[i])
		end
	end

	return rows
end

function l.master()
	return l.ensure(rawValue).master
end

function l.setMaster(rig)
	if require("blenderEdit").blocked() then
		return false
	end

	if not rig or not table.find(main.getAllRigs(), rig) then
		return false
	end

	local data = l.ensure(rawValue)
	if data.master == rig then
		return true
	end

	if refs then
		refs.Finalize()
	end

	data.master = rig
	data.active = forRig(data, rig).id
	notify()
	return true
end

function l.weight(layer, time, fps)
	local memo = evaluation and evaluation.weights[layer]
	fps = fps or rawValue.FPS
	if memo and memo.time == time and memo.fps == fps then
		return memo.value
	end

	local value = layer.weight or 1
	local previous, following
	for frame, w in layer.weightKeys or {} do
		local t = frame / (fps or rawValue.FPS)
		if t <= time and (not previous or t > previous.t) then
			previous = { t = t, w = w }
		end

		if t > time and (not following or t < following.t) then
			following = { t = t, w = w }
		end
	end

	if not previous and following then
		value = following.w
	end

	if previous then
		value = previous.w
		if following then
			value += (following.w - value) * math.clamp(
				(time - previous.t) / (following.t - previous.t),
				0,
				1
			)
		end
	end

	value = math.clamp(value, 0, 1)
	if evaluation then
		evaluation.weights[layer] = { time = time, fps = fps, value = value }
	end

	return value
end

local function contributing(data, layer, rig)
	if layer.id ~= "base" and layer.owner ~= rig then
		return false
	end

	local key = rig or false
	local solo = evaluation and evaluation.solo[key]
	if solo == nil then
		solo = false
		for _, other in data.layers do
			if other.owner == rig and other.solo then
				solo = true
				break
			end
		end

		if evaluation then
			evaluation.solo[key] = solo
		end
	end

	if solo and not layer.solo then
		return false
	end

	return not layer.muted
end

local function pow(cf, n)
	local axis, angle = cf.Rotation:ToAxisAngle()
	return CFrame.new(cf.Position * n) * CFrame.fromAxisAngle(axis, angle * n)
end

local function lerp(a, b, w)
	local kind = typeof(a)
	if kind == "CFrame" then
		local axis, angle = (a.Rotation:Inverse() * b.Rotation):ToAxisAngle()
		return CFrame.new(a.Position:Lerp(b.Position, w))
			* a.Rotation
			* CFrame.fromAxisAngle(axis, angle * w)
	elseif kind == "number" then
		return a + (b - a) * w
	elseif kind == "Vector3" or kind == "Color3" or kind == "Vector2" then
		return a:Lerp(b, w)
	else
		if w >= 0.5 then
			return b
		else
			return a
		end
	end
end

local function add(a, b, rest, w)
	local kind = typeof(a)
	if kind == "CFrame" then
		return a * pow(rest:Inverse() * b, w)
	elseif kind == "number" or kind == "Vector3" or kind == "Vector2" then
		return a + (b - rest) * w
	elseif kind == "Color3" then
		return Color3.new(
			a.R + (b.R - rest.R) * w,
			a.G + (b.G - rest.G) * w,
			a.B + (b.B - rest.B) * w
		)
	else
		if w >= 0.5 then
			return b
		else
			return a
		end
	end
end

local function invert(after, value, rest, w, mode)
	if not table.find({ "CFrame", "number", "Vector3", "Vector2", "Color3" }, typeof(after)) then
		if w >= 0.5 then
			return nil
		else
			return after
		end
	end

	if mode == "Override" then
		if w >= 0.999999 then
			return nil
		end

		return lerp(value, after, 1 / (1 - w))
	end

	if typeof(after) == "CFrame" then
		return after * pow(rest:Inverse() * value, w):Inverse()
	end

	return add(after, value, rest, -w)
end

local function solve(before, desired, rest, w, mode)
	if mode == "Override" then
		return lerp(before, desired, 1 / w)
	end

	if typeof(desired) == "CFrame" then
		return rest * pow(before:Inverse() * desired, 1 / w)
	end

	return add(rest, desired, before, 1 / w)
end

local function bounds(bucket, time)
	return require("parenting").bounds(policy.activeBucket(bucket), time)
end

local function exists(bucket)
	for _, key in bucket or {} do
		if not key.Disabled then
			return true
		end
	end

	return false
end

local function readSample(timeline, layer, motor, time, loopEnd, scale)
	return physicsModule.without(function()
		local bucket = layer.keys[motor] or {}
		if scale then
			local s = timeline:EvaluateMotorScale(motor, time, bucket, loopEnd) or {}
			return Vector3.new(s.scale_x or 1, s.scale_y or 1, s.scale_z or 1)
		end

		if properties.is(motor) then
			return properties.evaluate(motor, bucket, time, loopEnd)
		end

		return timeline:EvaluateMotorC0(motor, time, bucket, loopEnd)
	end)
end

local function sample(timeline, layer, motor, time, loopEnd, scale)
	if not evaluation or scale then return readSample(timeline, layer, motor, time, loopEnd, scale) end
	local cache = evaluation.samples[layer]
	if not cache then
		cache = {}
		evaluation.samples[layer] = cache
	end
	local prior = cache[motor]
	if prior and prior.time == time and prior.loopEnd == loopEnd then return prior.value end
	local value = readSample(timeline, layer, motor, time, loopEnd, false)
	cache[motor] = { time = time, loopEnd = loopEnd, value = value }
	return value
end

local function restFor(raw, motor, scale)
	if scale then
		return Vector3.one
	end

	if properties.is(motor) then
		return motor.DefaultValue
	end

	return raw.DefaultPose[motor] or motor.C0
end

local function scaleBlend(a, b, w, mode)
	if mode == "Override" then
		return a:Lerp(b, w)
	end

	return a
		* Vector3.new(math.max(b.X, 1e-5) ^ w, math.max(b.Y, 1e-5) ^ w, math.max(b.Z, 1e-5) ^ w)
end

local function physicsValue(timeline, motor, time, loopEnd, scale)
	local bucket = (physicsSource or timeline:GetState().Keyframes)[motor]
	if not physicsModule.contains(bucket, time) then
		return nil
	end

	if scale then
		local values = timeline:EvaluateMotorScale(motor, time, bucket, loopEnd) or {}
		return Vector3.new(values.scale_x or 1, values.scale_y or 1, values.scale_z or 1)
	end

	return timeline:EvaluateMotorC0(motor, time, bucket, loopEnd)
end

function l.evaluate(timeline, motor, time, loopEnd, scale)
	local raw = timeline:GetState()
	local data = l.ensure(raw)
	local simulated = physicsValue(timeline, motor, time, loopEnd, scale)
	local result = simulated or restFor(raw, motor, scale)
	local keyed = simulated ~= nil
	local rig = l.owner(motor)
	for _, layer in data.layers do
		if
			(not simulated or layer.id ~= "base")
			and exists(layer.keys[motor])
			and contributing(data, layer, rig)
		then
			local w = layer.id == "base" and 1 or l.weight(layer, time, raw.FPS)
			if w > 0 then
				local value = sample(timeline, layer, motor, time, loopEnd, scale)
				result = scale and scaleBlend(result, value, w, layer.mode)
					or layer.mode == "Additive" and add(
						result,
						value,
						restFor(raw, motor, false),
						w
					)
					or lerp(result, value, w)
				keyed = true
			end
		end
	end

	return result, keyed
end

function l.c0(timeline, motor, time, loopEnd)
	local value, keyed = l.evaluate(timeline, motor, time, loopEnd, false)
	return properties.is(motor) and properties.encode(value) or value, keyed
end

function l.scale(timeline, motor, time, loopEnd)
	local value = l.evaluate(timeline, motor, time, loopEnd, true)
	return { scale_x = value.X, scale_y = value.Y, scale_z = value.Z }
end

function l.solveValue(timeline, motor, time, desired, scale)
	local raw = timeline:GetState()
	local data = l.ensure(raw)
	local active = l.active(raw, motor)
	if active.id == "base" and not l.has(raw) then
		return desired
	end

	if active.locked or not contributing(data, active, l.owner(motor)) then
		return nil
	end

	local w = active.id == "base" and 1 or l.weight(active, time, raw.FPS)
	if w < 1e-5 then
		return nil
	end

	local index = table.find(data.layers, active)
	local target = desired
	local rest = restFor(raw, motor, scale)
	for i = #data.layers, index + 1, -1 do
		local layer = data.layers[i]
		local weight = l.weight(layer, time, raw.FPS)
		if
			contributing(data, layer, l.owner(motor))
			and weight > 0
			and exists(layer.keys[motor])
		then
			local value = sample(timeline, layer, motor, time, nil, scale)
			if scale and layer.mode == "Additive" then
				target = target
					/ Vector3.new(
						math.max(value.X, 1e-5) ^ weight,
						math.max(value.Y, 1e-5) ^ weight,
						math.max(value.Z, 1e-5) ^ weight
					)
			else
				target = invert(target, value, rest, weight, layer.mode)
			end

			if target == nil then
				return nil
			end
		end
	end

	local simulated = physicsValue(timeline, motor, time, nil, scale)
	local before = simulated or rest
	for i = 1, index - 1 do
		local layer = data.layers[i]
		local weight = layer.id == "base" and 1 or l.weight(layer, time, raw.FPS)
		if
			(not simulated or layer.id ~= "base")
			and contributing(data, layer, l.owner(motor))
			and weight > 0
			and exists(layer.keys[motor])
		then
			local value = sample(timeline, layer, motor, time, nil, scale)
			before = scale and scaleBlend(before, value, weight, layer.mode)
				or layer.mode == "Additive" and add(before, value, rest, weight)
				or lerp(before, value, weight)
		end
	end

	if scale and active.mode == "Additive" then
		local ratio = target / before
		return Vector3.new(
			math.max(ratio.X, 1e-5) ^ (1 / w),
			math.max(ratio.Y, 1e-5) ^ (1 / w),
			math.max(ratio.Z, 1e-5) ^ (1 / w)
		)
	end

	return solve(before, target, rest, w, active.mode)
end

function l.prepareRecord(timeline, motor, c0, options)
	local raw = timeline:GetState()
	if
		not motor
		or not c0
		or not l.has(raw)
		or raw._LayerLoading
		or options and options.LayerRaw
	then
		return c0, options
	end

	local time = options and options.Frame and options.Frame / raw.FPS or raw.CurrentTime
	local desired = c0
	if properties.is(motor) then
		local value = options and options.PropertyValue
		if value == nil and motor.Definition.kind ~= "CFrame" then
			value = properties.readValue(motor.Rig, motor.PropertyId)
		end

		desired = properties.decode(motor, c0, value)
	end

	local referenceLocal, referenceWorld, referenceMaster, parented
	if not properties.is(motor) then
		local composed = l.dominant(raw, motor, time)
		parented = composed and composed.Parented
		if parented == false then
			referenceLocal, referenceWorld, referenceMaster =
				l.worldReference(timeline, motor, time)
			local parenting = require("parenting")
			local parentMotor = raw.MotorByPart[parenting.realPart0(motor)]
			local parent = parentMotor and parenting.worldOf(parentMotor, raw.MotorByPart)
				or motor.Part0.CFrame
			local world = parent * desired * motor.C1:Inverse()
			desired = referenceLocal
				* motor.C1:Inverse()
				* referenceWorld:Inverse()
				* world
				* motor.C1
		else
			local baseLocal, _, _, localPose = l.worldReference(timeline, motor, time)
			if localPose then
				desired = baseLocal * localPose:Inverse() * desired
			end
		end
	end

	local value = l.solveValue(timeline, motor, time, desired, false)
	if value == nil then
		require("notification").show(
			"LAYER NOT EDITABLE",
			"Unmute the layer, raise its weight, or select a layer above the override."
		)
		return nil
	end

	options = table.clone(options or {})
	options.LayerParented = parented
	if referenceWorld then
		options.LayerWorldCFrame = referenceWorld
			* motor.C1
			* referenceLocal:Inverse()
			* value
			* motor.C1:Inverse()
		options.LayerMasterWorld = referenceMaster
	end

	if properties.is(motor) then
		options.PropertyValue = value
		return properties.encode(value), options
	end

	return value, options
end

function l.recordScale(timeline, motor, values, frame, options)
	local raw = timeline:GetState()
	if not l.has(raw) or raw._LayerLoading or options and options.LayerRaw then
		return
	end

	local value = l.solveValue(
		timeline,
		motor,
		frame / raw.FPS,
		Vector3.new(values.scale_x or 1, values.scale_y or 1, values.scale_z or 1),
		true
	)
	if value then
		values.scale_x, values.scale_y, values.scale_z = value.X, value.Y, value.Z
	end
end

function l.buckets(raw)
	local result = {}
	if l.has(raw) then
		for _, layer in l.ensure(raw).layers do
			for _, bucket in layer.keys do
				table.insert(result, bucket)
			end
		end
	else
		for _, bucket in raw.Keyframes do
			table.insert(result, bucket)
		end
	end

	return result
end

function l.allTracks(raw)
	if not l.has(raw) then
		return raw.Keyframes
	end

	local data = l.ensure(raw)
	local out = {}
	for _, layer in data.layers do
		for motor, bucket in layer.keys do
			if raw.DefaultPose[motor] == nil then
				continue
			end

			out[motor] = out[motor] or {}
			for frame, key in bucket do
				out[motor][frame] = key
			end
		end
	end

	return out
end

function l.worldReference(timeline, motor, time, localOnly)
	local bucket = (physicsSource or timeline:GetState().Keyframes)[motor]
	if physicsModule.contains(bucket, time) then
		local active = policy.activeBucket(bucket)
		local previous, following = bounds(active, time)
		local source = previous or following
		local localPose = timeline:EvaluateMotorC0(motor, time, bucket)
		local world = source and source.WorldCFrame
		if
			previous
			and following
			and previous ~= following
			and previous.WorldCFrame
			and following.WorldCFrame
		then
			world = interp.cframe(
				active,
				previous,
				following,
				math.clamp((time - previous.Time) / (following.Time - previous.Time), 0, 1),
				"WorldCFrame"
			)
		end

		return localPose,
			world or motor.Part0.CFrame * localPose * motor.C1:Inverse(),
			source and source.MasterWorld
	end

	local data = l.ensure(timeline:GetState())
	local base = data.layers[1]
	local raw = timeline:GetState()
	local baseLocal = sample(timeline, base, motor, time)
	local evaluator = evaluation and evaluation.worldReference
	if not evaluator then
		evaluator = require("parenting").newEvaluator(
			{},
			base.keys,
			raw.DefaultPose,
			raw.DefaultWorldPose,
			raw.ParentingDefaults,
			function(m, t)
				return sample(timeline, base, m, t)
			end
		)
		if evaluation then
			evaluation.worldReference = evaluator
		end
	end

	local localPose = if evaluator.childAt(motor, time) then baseLocal else evaluator.localAt(motor, time)
	if localOnly then return baseLocal, nil, nil, localPose end
	local master = require("masterControl").worldDelta(motor, function(m, t)
		return sample(timeline, base, m, t)
	end, time)
	return baseLocal, evaluator.worldAt(motor, time), master, localPose
end

function l.dominant(raw, motor, time)
	local physicsBucket = (physicsSource or raw.Keyframes)[motor]
	if physicsModule.contains(physicsBucket, time) then
		local previous, following = bounds(physicsBucket, time)
		return previous or following
	end

	local data = l.ensure(raw)
	local dominant
	for _, layer in data.layers do
		if contributing(data, layer, l.owner(motor)) and l.weight(layer, time, raw.FPS) >= 0.5 then
			local previous, following = bounds(layer.keys[motor], time)
			dominant = previous or following or dominant
		end
	end

	return dominant
end

local cameraMetadata = setmetatable({}, { __mode = "k" })

function l.metadataBucket(raw, motor, time, field)
	if not motor or not l.has(raw) then
		return motor and raw.Keyframes[motor]
	end

	local data = l.ensure(raw)
	local rig = l.owner(motor)
	local source
	local revision = require("poseCache").revision()
	for _, layer in data.layers do
		if contributing(data, layer, rig) and l.weight(layer, time, raw.FPS) >= 0.5 then
			local bucket = layer.keys[motor]
			if bucket then
				local cached = cameraMetadata[bucket]
				if not cached or cached.revision ~= revision then
					cached = { revision = revision }
					cameraMetadata[bucket] = cached
					for _, key in bucket do
						if not key.Disabled and not key.GraphOnly then
							for _, name in
								{
									"CamTargetEnabled",
									"CamTrackTo",
									"CamTargetParent",
									"CamAttachTarget",
									"IK",
								}
							do
								if key[name] ~= nil then
									cached[name] = true
								end
							end
						end
					end
				end

				if cached[field] then
					source = bucket
				end
			end
		end
	end

	return source
end

local function sampledKey(source, physics)
	local key = {}
	for name, value in source do
		if
			name ~= "Channels"
			and name ~= "GraphCurves"
			and name ~= "ChannelPoseC0"
			and (physics or name ~= "BlenderCurve" and name ~= "BlenderSource")
		then
			key[name] = clone(value, name)
		end
	end
	return key
end

local function sampleTracks(timeline, time, scope)
	local raw = timeline:GetState()
	local data = l.ensure(raw)
	local tracks = {}
	local motors = raw.Keyframes
	if l.has(raw) then
		motors = {}
		for _, layer in data.layers do
			for motor in layer.keys do
				if raw.DefaultPose[motor] ~= nil then
					motors[motor] = true
				end
			end
		end
	end

	for motor in motors do
		if scope and l.owner(motor) ~= scope then
			continue
		end

		local physicsBucket = raw.Keyframes[motor]
		if physicsModule.contains(physicsBucket, time) then
			local bucket = policy.activeBucket(physicsBucket)
			local previous, following = require("parenting").bounds(bucket, time)
			local source = previous or following
			if source then
				local key = sampledKey(source, true)
				key.Frame = time * raw.FPS
				key.Time = time
				key.Motor = motor
				key.Part = motor.Part1
				local simulated = timeline:EvaluateMotorC0(motor, time, physicsBucket)
				key.C0 = l.c0(timeline, motor, time)
				if previous and following and following.Time > previous.Time then
					local alpha =
						math.clamp((time - previous.Time) / (following.Time - previous.Time), 0, 1)
					for _, field in { "WorldCFrame", "MasterWorld" } do
						if previous[field] and following[field] then
							key[field] = interp.cframe(bucket, previous, following, alpha, field)
						end
					end
				end

				if key.WorldCFrame then
					key.WorldCFrame = key.WorldCFrame
						* motor.C1
						* simulated:Inverse()
						* key.C0
						* motor.C1:Inverse()
				end

				key.Position = key.C0.Position
				key.Rotation = key.C0.Rotation
				key.GraphCurves = nil
				key.ChannelPoseC0 = nil
				key.Channels = {}
				for id, value in timeline:DecomposeC0(key.C0) do
					key.Channels[id] = { Value = value }
				end

				for id, value in l.scale(timeline, motor, time) do
					key.Channels[id] = { Value = value }
				end

				key.EasingStyle = "Linear"
				key.EasingDirection = "In"
				key.HandleType = "Vector"
				tracks[motor] = { [key.Frame] = key }
			end

			continue
		end

		local cf, keyed = l.c0(timeline, motor, time)
		if not keyed then
			continue
		end

		local dominant = l.dominant(raw, motor, time)
		local key = dominant and sampledKey(dominant, false) or {}
		key.Frame = time * raw.FPS
		key.Time = time
		key.Motor = motor
		key.Part = motor.Part1
		key.C0 = cf
		key.Position = cf.Position
		key.Rotation = cf.Rotation
		key.GraphCurves = nil
		key.BlenderCurve = nil
		key.BlenderSource = nil
		key.ChannelPoseC0 = nil
		key.Disabled = nil
		key.Channels = nil
		key.EasingStyle = "Linear"
		key.EasingDirection = "In"
		key.HandleType = "Vector"
		local ik = l.metadataBucket(raw, motor, time, "IK")
		if ik then
			local limb = require("limbIk")
			local chain = limb.chain(l.owner(motor), motor)
			if chain then
				for field, value in limb.keyStateAt(chain, time, ik) do
					key[field] = value
				end
			else
				local enabled, switches = limb.isEnabled(motor, time, ik)
				if #switches > 0 then
					key.IK = enabled
				end
			end
		end
		local camera = require("cameraRig")
		if camera.isTransform(motor) then
			key.CamTrackTo = require("target").weight(camera.owner(motor), time)
		elseif require("target").is(motor) then
			key.CamTargetEnabled = require("target").enabledAt(camera.owner(motor), time)
		end

		if require("target").isAttachment(motor) then
			local selected = if require("cameraParts").isTrack(motor)
				then require("cameraParts").activeKey(camera.owner(motor), time)
				else require("target").attachmentKey(camera.owner(motor), time)
			key.CamAttachTarget = clone(selected and selected.CamAttachTarget or false)
			key.EasingStyle = "Constant"
			key.Channels = nil
			tracks[motor] = { [key.Frame] = key }
			continue
		end

		if properties.is(motor) then
			key.PropertyValue = l.evaluate(timeline, motor, time)
		else
			local scale = l.scale(timeline, motor, time)
			key.WholePoseScale = scale
			key.Channels = timeline:DecomposeC0(cf)
			local values = key.Channels
			key.Channels = {}
			for id, value in values do
				key.Channels[id] = { Value = value }
			end

			for id, value in scale do
				key.Channels[id] = { Value = value }
			end

			local baseLocal, baseWorld, master, localPose = l.worldReference(timeline, motor, time, key.Parented ~= false)
			if key.Parented == false then
				key.WorldCFrame = baseWorld
					* motor.C1
					* baseLocal:Inverse()
					* cf
					* motor.C1:Inverse()
				key.MasterWorld = master
			elseif localPose then
				key.C0 = localPose * baseLocal:Inverse() * cf
				key.Position = key.C0.Position
				key.Rotation = key.C0.Rotation
				for id, value in timeline:DecomposeC0(key.C0) do
					key.Channels[id] = { Value = value }
				end
			end
		end

		tracks[motor] = { [key.Frame] = key }
	end

	return tracks
end

function l.sampleTracks(timeline, time, scope)
	local raw = timeline:GetState()
	l.ensure(raw)
	local reading = raw._LayerReading
	raw._LayerReading = true
	local ok, result = xpcall(function()
		return withEvaluation(function()
			return sampleTracks(timeline, time, scope)
		end)
	end, debug.traceback)
	raw._LayerReading = reading
	if not ok then
		error(result, 0)
	end

	return result
end

function l.withPose(timeline, time, fn)
	local raw = timeline:GetState()
	if main.LoadingProject and main.ProjectLoadThread ~= coroutine.running() then
		return
	end

	if not l.has(raw) or raw._LayerContext then
		return fn()
	end

	l.ensure(raw)
	local tracks = l.sampleTracks(timeline, time, exportPoseScope[coroutine.running()])
	local before = raw.Keyframes
	local previousPhysics = physicsSource
	physicsSource = before

	local loading, thread, importing =
		main.LoadingProject, main.ProjectLoadThread, raw._ImportingKeyframes
	main.LoadingProject = true
	main.ProjectLoadThread = coroutine.running()
	raw._ImportingKeyframes = true
	raw._LayerContext = true
	raw.Keyframes = tracks
	local results = table.pack(xpcall(fn, debug.traceback))

	if raw.Keyframes == tracks then
		raw.Keyframes = before
	end

	raw._LayerContext = nil
	physicsSource = previousPhysics
	main.LoadingProject, main.ProjectLoadThread, raw._ImportingKeyframes =
		loading, thread, importing
	if not results[1] then
		error(results[2], 0)
	end

	return table.unpack(results, 2, results.n)
end

function l.refresh(structure)
	require("poseCache").invalidate()
	table.clear(rawValue._motorUniform)
	table.clear(rawValue._motorHasScale)
	if rawValue._evaluationBuckets then
		table.clear(rawValue._evaluationBuckets)
	end

	if main.GraphEditor then
		main.GraphEditor.invalidate()
	end

	if structure == "keys" and main.Timeline then
		local timeline = main.Timeline
		timeline:EnsureTransformChannelStarts()
		timeline:InvalidateMotorListCache()
		timeline:RebuildAllTimelineKeyframeButtons(
			nil,
			main.UIHelpers and main.UIHelpers.SanitizeName
		)
		for motor in rawValue.ChannelTracks do
			timeline:RefreshAllChannelDiamondsForMotor(motor)
		end

		timeline:UpdatePlayhead()
	elseif refs and structure then
		refs.RefreshStructure()
	end

	if main.Timeline and main.currentRig then
		main.Timeline:ApplyPoseAtTime(main.currentRig, rawValue.CurrentTime)
	end

	main.currentProjectSaved = false
	notify()
end

local function syncProperties(raw)
	local data = l.ensure(raw)
	for _, rig in main.getAllRigs() do
		local active = forRig(data, rig)
		active.properties = active.properties or {}
		active.properties[rig] = require("armatureAnimation").propertySnapshot(rig)
	end
end

local function hideKeys(raw)
	for _, bucket in raw.Keyframes do
		for _, key in bucket do
			if key.Button then
				key.Button:Destroy()
				key.Button = nil
			end
		end
	end

	if main.Timeline and main.Timeline.ClearSelectedKeyframes then
		main.Timeline:ClearSelectedKeyframes()
	end
end

function l.select(id, internal)
	if require("blenderEdit").blocked() then
		return false
	end

	local data = l.ensure(rawValue)
	local layer
	for _, value in data.layers do
		if value.id == id then
			layer = value
			break
		end
	end

	if not layer or layer.locked and not internal then
		return false
	end

	if layer.owner then
		data.master = layer.owner
	end

	if layer.id == data.active and forRig(data, data.master) == layer then
		return true
	end

	if not internal and refs then
		refs.Finalize()
	end

	syncProperties(rawValue)
	hideKeys(rawValue)
	data.activeByRig[data.master] = id
	l.rebuild(rawValue)
	l.restoreActiveProperties()
	l.refresh("keys")
	return true
end

function l.snapshot(raw)
	raw = raw or rawValue
	local data = l.ensure(raw)
	local out = {
		scoped = true,
		master = data.master,
		active = data.active,
		activeByRig = table.clone(data.activeByRig or {}),
		layers = {},
	}
	for _, layer in data.layers do
		local nextLayer = {}
		for k, v in layer do
			if k ~= "keys" and k ~= "properties" then
				nextLayer[k] = clone(v)
			end
		end

		nextLayer.keys = {}
		for motor, bucket in layer.keys do
			nextLayer.keys[motor] = clone(bucket)
		end

		nextLayer.properties = {}
		for rig, value in layer.properties do
			nextLayer.properties[rig] = clone(value)
		end

		table.insert(out.layers, nextLayer)
	end

	return out
end

function l.restore(snapshot)
	hideKeys(rawValue)
	rawValue.AnimationLayers = nil
	local copy = l.copySnapshot(snapshot)
	rawValue.AnimationLayers = copy
	l.rebuild(rawValue)
	l.restoreActiveProperties()
	l.refresh(true)
end

local function transaction(name, callback, options)
	if
		(rawValue.Playing and not (options and options.duringPlayback))
		or require("blenderEdit").blocked()
	then
		return false
	end

	if refs then
		refs.Finalize()
	end

	syncProperties(rawValue)
	local before = l.snapshot()
	callback(l.ensure(rawValue))
	l.rebuild(rawValue)
	l.restoreActiveProperties()
	local after = l.snapshot()
	l.refresh(not options or options.structure ~= false)
	require("history").record(function()
		l.restore(before)
	end, function()
		l.restore(after)
	end, name)
	return true
end

function l.add()
	return transaction("Add animation layer", function(data)
		if #l.stack(rawValue) >= 128 then
			require("notification").show("LAYER LIMIT", "This master already has 128 layers.")
			return
		end

		local layer = {
			id = http:GenerateGUID(false),
			name = "Layer " .. #l.stack(rawValue),
			owner = data.master,
			mode = "Additive",
			weight = 1,
			keys = {},
			properties = {},
		}
		table.insert(data.layers, layer)
		hideKeys(rawValue)
		data.activeByRig[data.master] = layer.id
	end)
end

function l.change(id, field, value, toggle)
	return transaction("Change animation layer", function(data)
		for _, layer in data.layers do
			if layer.id == id then
				if layer.id == "base" then
					return
				end

				if field == "name" then
					value = tostring(value):match("^%s*(.-)%s*$"):sub(1, 48)
					if value == "" then
						return
					end
				elseif field == "mode" then
					assert(value == "Additive" or value == "Override")
				elseif field == "weight" then
					assert(type(value) == "number" and value == value)
					value = math.clamp(value, 0, 1)
				else
					assert(field == "muted" or field == "solo" or field == "locked")
					if toggle then
						value = not layer[field]
					else
						value = value == true
					end
				end

				if
					field == "weight"
					and layer.weightKeys
					and layer.weightKeys[math.round(rawValue.CurrentTime * rawValue.FPS)] ~= nil
				then
					layer.weightKeys[math.round(rawValue.CurrentTime * rawValue.FPS)] = value
				else
					layer[field] = value
				end

				if field == "solo" and value then
					layer.muted = false
				end

				if field == "locked" and value and data.activeByRig[layer.owner] == id then
					hideKeys(rawValue)
					data.activeByRig[layer.owner] = "base"
				end

				break
			end
		end
	end, {
		duringPlayback = field == "muted" or field == "solo" or field == "locked",
		structure = field ~= "muted" and field ~= "solo",
	})
end

function l.toggle(id, field)
	assert(field == "muted" or field == "solo" or field == "locked")

	return l.change(id, field, nil, true)
end

function l.move(id, direction)
	return transaction("Reorder animation layer", function(data)
		for i, layer in data.layers do
			if layer.id == id and i > 1 then
				local target = i + direction
				while
					target >= 2
					and target <= #data.layers
					and data.layers[target].owner ~= layer.owner
				do
					target += direction
				end

				if target >= 2 and target <= #data.layers then
					table.remove(data.layers, i)
					table.insert(data.layers, target, layer)
				end

				break
			end
		end
	end)
end

function l.remove(id)
	return transaction("Delete animation layer", function(data)
		for i, layer in data.layers do
			if layer.id == id and i > 1 then
				if data.activeByRig[layer.owner] == id then
					hideKeys(rawValue)
					data.activeByRig[layer.owner] = "base"
				end

				table.remove(data.layers, i)
				break
			end
		end
	end)
end

function l.duplicate(id)
	return transaction("Duplicate animation layer", function(data)
		for _, layer in table.clone(data.layers) do
			if layer.id == id then
				local copy = clone(layer)
				copy.keys = {}
				for motor, bucket in layer.keys do
					if l.owner(motor) == data.master then
						copy.keys[motor] = clone(bucket)
					end
				end

				copy.owner = data.master
				copy.properties = {}
				if layer.properties[data.master] then
					copy.properties[data.master] = clone(layer.properties[data.master])
				end

				copy.id = http:GenerateGUID(false)
				copy.name = layer.name .. " Copy"
				copy.locked = false
				table.insert(data.layers, copy)
				hideKeys(rawValue)
				data.activeByRig[data.master] = copy.id
				break
			end
		end
	end)
end

function l.keyWeight(id)
	return transaction("Key layer weight", function(data)
		for _, layer in data.layers do
			if layer.id == id and id ~= "base" then
				local frame = math.round(rawValue.CurrentTime * rawValue.FPS)
				local weight = l.weight(layer, rawValue.CurrentTime, rawValue.FPS)
				layer.weightKeys = layer.weightKeys or {}
				if layer.weightKeys[frame] ~= nil then
					layer.weightKeys[frame] = nil
				else
					layer.weightKeys[frame] = weight
				end

				break
			end
		end
	end)
end

function l.reset(raw)
	raw.AnimationLayers = nil
	raw._LayerContext = nil
	notify()
end

function l.history(id, fn, master, activeByRig)
	if rawValue.AnimationLayers and activeByRig then
		local data = l.ensure(rawValue)
		data.activeByRig = table.clone(activeByRig)
		data.master = master or data.master
		l.rebuild(rawValue)
		l.restoreActiveProperties()
	end

	if id and rawValue.AnimationLayers then
		l.select(id, true)
	end

	local result = table.pack(fn())
	if rawValue.AnimationLayers then
		l.refresh(false)
	end

	return table.unpack(result, 1, result.n)
end

function l.copySnapshot(data)
	local out = {
		scoped = true,
		master = data.master,
		active = data.active,
		activeByRig = table.clone(data.activeByRig or {}),
		layers = {},
	}
	for _, layer in data.layers do
		local row = { keys = {}, properties = {} }
		for k, v in layer do
			if k ~= "keys" and k ~= "properties" then
				row[k] = clone(v)
			end
		end

		for motor, bucket in layer.keys do
			row.keys[motor] = clone(bucket)
		end

		for rig, value in layer.properties or {} do
			row.properties[rig] = clone(value)
		end

		table.insert(out.layers, row)
	end

	return out
end

function l.restoreActiveProperties()
	local data = l.ensure(rawValue)
	for _, rig in main.getAllRigs() do
		local layer = forRig(data, rig)
		require("armatureAnimation").restoreProperties(
			rig,
			layer.properties[rig] or { version = 1, tracks = {} }
		)
	end
end

l.syncProperties = syncProperties

local function propertySample(track, frame)
	local previous, following = require("armatureAnimation").propertyBounds(track, frame)
	local value = track.default
	if previous then
		value = previous.value
	end

	if previous and following and type(value) == "number" then
		value += (following.value - value) * math.clamp(
			(frame - previous.frame) / (following.frame - previous.frame),
			0,
			1
		)
	end

	return value
end

local function propertyTracks(data, layer, rig)
	local snapshot = layer == forRig(data, rig) and require("armatureAnimation").propertyView(rig)
		or layer.properties[rig]
	if not evaluation then
		return snapshot and snapshot.tracks or {}
	end

	evaluation.properties = evaluation.properties or {}
	local byLayer = evaluation.properties[layer]
	if not byLayer then
		byLayer = {}
		evaluation.properties[layer] = byLayer
	end

	local entry = byLayer[rig]
	if not entry or entry.snapshot ~= snapshot then
		entry = { snapshot = snapshot, tracks = snapshot and snapshot.tracks or {}, byId = {} }
		for _, track in entry.tracks do
			if not entry.byId[track.id] then
				entry.byId[track.id] = track
			end
		end

		byLayer[rig] = entry
	end

	return entry.tracks, entry.byId
end

function l.propertyValue(rig, id, frame, desired)
	local data = l.ensure(rawValue)
	local active = forRig(data, rig)
	local result, rest, descriptor
	local values = {}
	for i, layer in data.layers do
		local tracks, byId = propertyTracks(data, layer, rig)
		if byId then
			tracks = byId[id] and { byId[id] } or {}
		end

		for _, track in tracks do
			if track.id == id then
				descriptor = track
				rest = rest == nil and track.default or rest
				values[i] = propertySample(track, frame)
				break
			end
		end
	end

	if not descriptor then
		return desired
	end

	result = rest
	local index = table.find(data.layers, active)
	local before = rest
	local target = desired
	if desired ~= nil then
		if
			active.locked
			or not contributing(data, active, rig)
			or l.weight(active, frame / rawValue.FPS, rawValue.FPS) < 1e-5
		then
			return nil
		end

		for i = #data.layers, index + 1, -1 do
			local layer = data.layers[i]
			if values[i] ~= nil and contributing(data, layer, rig) then
				target = invert(
					target,
					values[i],
					rest,
					l.weight(layer, frame / rawValue.FPS, rawValue.FPS),
					layer.mode
				)
				if target == nil then
					return nil
				end
			end
		end
	end

	for i, layer in data.layers do
		if desired ~= nil and i == index then
			before = result
			break
		end

		if values[i] ~= nil and contributing(data, layer, rig) then
			local w = layer.id == "base" and 1 or l.weight(layer, frame / rawValue.FPS, rawValue.FPS)
			result = layer.mode == "Additive" and add(result, values[i], rest, w)
				or lerp(result, values[i], w)
		end
	end

	if desired ~= nil then
		return solve(
			before,
			target,
			rest,
			active.id == "base" and 1 or l.weight(active, frame / rawValue.FPS, rawValue.FPS),
			active.mode
		)
	end

	return result, descriptor
end

function l.applyProperties(rig, frame)
	return withEvaluation(function()
		local ids = {}
		local data = l.ensure(rawValue)
		for _, layer in data.layers do
			for _, track in propertyTracks(data, layer, rig) do
				ids[track.id] = true
			end
		end

		for id in ids do
			local value, track = l.propertyValue(rig, id, frame)
			if value ~= nil and track then
				require("armatureRuntime").setProperty(
					rig,
					track.object,
					track.key,
					value,
					track.bone,
					true
				)
			end
		end
	end)
end

local function finiteNumber(value)
	return value == value and math.abs(value) < math.huge
end

local function finiteValue(value, depth)
	local kind = typeof(value)
	if kind == "number" then
		return finiteNumber(value)
	elseif kind == "CFrame" then
		for _, component in { value:GetComponents() } do
			if not finiteNumber(component) then
				return false
			end
		end

		return true
	elseif kind == "Vector3" then
		return finiteNumber(value.X) and finiteNumber(value.Y) and finiteNumber(value.Z)
	elseif kind == "table" and depth < 3 then
		for _, item in value do
			if not finiteValue(item, depth + 1) then
				return false
			end
		end
	end

	return true
end

local bakeWarned = setmetatable({}, { __mode = "k" })

local function finiteBakedKey(motor, key)
	for _, field in { "C0", "Channels", "WholePoseScale", "PropertyValue", "WorldCFrame", "MasterWorld" } do
		if key[field] ~= nil and not finiteValue(key[field], 0) then
			if not bakeWarned[motor] then
				bakeWarned[motor] = true
				local part = typeof(motor) == "table" and motor.Part1 or typeof(motor) == "Instance" and motor.Part1
				warn(
					"Skipped a broken layer sample on "
						.. tostring(part and part:GetFullName() or motor)
						.. " ("
						.. field
						.. " was not a finite number); check that track's keys."
				)
			end

			return false
		end
	end

	return true
end

function l.withBaked(timeline, fn, scope)
	local raw = timeline:GetState()
	if not l.has(raw) then
		return fn()
	end

	l.ensure(raw)
	syncProperties(raw)
	local original = raw.Keyframes
	local baked = {}
	local frames = { [0] = true }
	local allTracks = l.allTracks(raw)
	if scope then
		local own = {}
		local external = scope:GetAttribute("EclipseTrackTarget") == true
		for motor, bucket in allTracks do
			if l.owner(motor) == scope then
				table.insert(own, motor)
				for _, key in bucket do
					if key.CamTargetParent or key.CamAttachTarget then
						external = true
					end
				end

				local parent = motor.Part0 and raw.MotorByPart[motor.Part0]
				if parent and l.owner(parent) ~= scope then
					external = true
				end
			end
		end

		if external or require("mods").hasFor(own) then
			scope = nil
		end
	end

	local last = scope and 0 or timeline:GetLastKeyframeFrame() or 0
	for motor, bucket in allTracks do
		if scope and l.owner(motor) ~= scope then
			continue
		end

		for frame in bucket do
			frames[frame] = true
			last = math.max(last, frame)
		end
	end

	for _, layer in raw.AnimationLayers.layers do
		if scope and layer.id ~= "base" and layer.owner ~= scope then
			continue
		end

		for frame in layer.weightKeys or {} do
			frames[frame] = true
			last = math.max(last, frame)
		end

		for owner, props in layer.properties do
			if scope and owner ~= scope then
				continue
			end

			for _, track in props.tracks do
				for _, key in track.keys do
					last = math.max(last, key.frame)
				end
			end
		end
	end

	for _, clip in physicsModule.list(raw) do
		local relevant = not scope
		for motor in clip.tracks do
			if (clip.owners and clip.owners[motor] or clip.rig) == scope then
				relevant = true
				break
			end
		end

		if relevant then
			last = math.max(last, clip.last)
		end
	end

	for frame = 0, math.ceil(last) do
		frames[frame] = true
	end

	local propertyBake = {}
	for _, rig in scope and { scope } or main.getAllRigs() do
		propertyBake[rig] = { version = 1, tracks = {} }
	end

	local sorted = {}
	for frame in frames do
		table.insert(sorted, frame)
	end

	table.sort(sorted)
	for _, frame in sorted do
		if main.ProjectWorkStep then
			main.ProjectWorkStep()
		end

		for motor, bucket in l.sampleTracks(timeline, frame / raw.FPS, scope) do
			baked[motor] = baked[motor] or {}
			local _, key = next(bucket)
			if key and finiteBakedKey(motor, key) then
				key.Frame = frame
				baked[motor][frame] = key
			end
		end

		for rig, props in propertyBake do
			local ids = {}
			for _, layer in raw.AnimationLayers.layers do
				for _, track in layer.properties[rig] and layer.properties[rig].tracks or {} do
					ids[track.id] = true
				end
			end

			for id in ids do
				local value, descriptor = l.propertyValue(rig, id, frame)
				local track = props.tracks[id]
				if not track then
					track = clone(descriptor)
					track.keys = {}
					props.tracks[id] = track
				end

				if finiteValue(value, 0) then
					table.insert(track.keys, { frame = frame, value = value })
				elseif not bakeWarned[track] then
					bakeWarned[track] = true
					warn("Skipped a broken " .. tostring(id) .. " layer sample on " .. rig:GetFullName() .. "; check that property's keys.")
				end
			end
		end
	end

	raw._LayerBaked = true
	raw.Keyframes = baked
	local animation = require("armatureAnimation")
	local ok, result = xpcall(function()
		for rig, props in propertyBake do
			local list = {}
			for _, track in props.tracks do
				table.insert(list, track)
			end

			props.tracks = list
			animation.restoreProperties(rig, props)
		end

		local function withLayerPoses(sample)
			local thread = coroutine.running()
			local previousScope = exportPoseScope[thread]
			raw.Keyframes, raw._LayerBaked = original, nil
			local sampled, err = xpcall(function()
				l.restoreActiveProperties()
				exportPoseScope[thread] = scope
				sample(scope)
			end, debug.traceback)
			exportPoseScope[thread] = previousScope
			raw.Keyframes, raw._LayerBaked = baked, true
			for rig, props in propertyBake do
				animation.restoreProperties(rig, props)
			end
			if not sampled then
				error(err, 0)
			end
		end
		return fn(withLayerPoses)
	end, debug.traceback)
	raw.Keyframes = original
	raw._LayerBaked = nil
	l.restoreActiveProperties()
	if not ok then
		error(result, 0)
	end

	return result
end

return l
