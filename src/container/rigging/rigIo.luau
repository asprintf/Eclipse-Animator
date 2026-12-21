-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local storage = {}
local layersModule = require("layers")
local document = require("document")
local dataModule = require("chunkStore")
local http = game:GetService("HttpService")
local nameValue = "EclipseAnimationLayers"
local retained = setmetatable({}, { __mode = "k" })
local unreadable = setmetatable({}, { __mode = "k" })
local unreadableNodes = setmetatable({}, { __mode = "k" })
local unreadableValue = nameValue .. "Unreadable"

local function metadata(data, rows, owners)
	local out = { version = 2, active = data.active, layers = {} }
	for _, layer in rows or data.layers do
		table.insert(out.layers, {
			owner = owners and owners[layer.owner],
			id = layer.id,
			name = layer.name,
			mode = layer.mode,
			weight = layer.weight,
			weightKeys = layersModule.clone(layer.weightKeys),
			muted = layer.muted,
			solo = layer.solo,
			locked = layer.locked,
		})
	end

	return out
end

local function validate(value)
	assert(
		type(value) == "table"
			and (value.version == 1 or value.version == 2)
			and type(value.layers) == "table"
			and #value.layers >= 1
			and #value.layers <= 12800,
		"Invalid animation layer stack"
	)
	local ids = {}
	for i, layer in value.layers do
		assert(
			type(layer.id) == "string"
				and #layer.id <= 64
				and not layer.id:find("|", 1, true)
				and not ids[layer.id],
			"Invalid animation layer identity"
		)
		ids[layer.id] = true
		assert(type(layer.name) == "string" and #layer.name <= 192, "Invalid animation layer name")
		assert(
			layer.mode == "Additive" or layer.mode == "Override",
			"Invalid animation layer blend"
		)
		assert(
			type(layer.weight) == "number" and layer.weight >= 0 and layer.weight <= 1,
			"Invalid animation layer weight"
		)
		for frame, w in layer.weightKeys or {} do
			assert(
				type(frame) == "number"
					and frame >= 0
					and frame <= 1000000
					and type(w) == "number"
					and w >= 0
					and w <= 1,
				"Invalid layer weight key"
			)
		end

		for _, flag in { "muted", "solo", "locked" } do
			assert(layer[flag] == nil or type(layer[flag]) == "boolean", "Invalid layer switch")
		end

		if i == 1 then
			assert(layer.id == "base" and layer.mode == "Override", "Missing Base Animation")
		end
	end

	return ids
end

local function decodedKey(text, motor, frame, fps, budget)
	assert(
		type(frame) == "number" and frame == frame and frame >= 0 and frame <= 1000000,
		"Invalid animation layer frame"
	)
	local key = document.unpackKey(text, budget and dataModule.decodeJson(text, budget) or nil)
	assert(type(key) == "table" and typeof(key.C0) == "CFrame", "Invalid animation layer key")
	key.Frame, key.Time, key.Motor, key.Part = frame, frame / fps, motor, motor.Part1
	local propertiesModule = require("properties")
	if propertiesModule.is(motor) then
		assert(
			propertiesModule.validate(motor, propertiesModule.decode(motor, key.C0, key.PropertyValue)),
			"Invalid layered property"
		)
	end

	return key
end

local function availableTracks(rig, raw)
	local paths = require("paths")
	local motors, collided = {}, {}
	for motor in require("motors").collect(rig, raw, true) do
		local owner = require("membership").jointOwner(motor)
		if owner and owner ~= rig then
			continue
		end

		local id = paths.motor(motor, rig)
		if not id then
			local own = typeof(motor) == "Instance" and paths.of(motor, rig)
			if own then
				motors["motor:" .. own] = motor
			end
		elseif collided[id] then
			table.insert(collided[id], motor)
		elseif motors[id] then
			collided[id] = { motors[id], motor }
			motors[id] = nil
		else
			motors[id] = motor
		end
	end

	for id, list in collided do
		for _, motor in list do
			local own = typeof(motor) == "Instance" and paths.of(motor, rig)
			if own and not motors["motor:" .. own] then
				motors["motor:" .. own] = motor
			elseif not motors[id] then
				motors[id] = motor
			end
		end
	end

	if rig == require("state").currentRig then
		for motor in raw.DefaultPose do
			if motor.Part1 and motor.Part1:GetAttribute("EclipseNavigationOrigin") then
				motors["$origin"] = motor
			end
		end
	end

	return motors
end

local function aliasResolver(rig, available)
	local preview = require("rigPreview")
	local byPart, byMotor
	local function original(object)
		return preview.original(object) or object
	end

	return function(id)
		if type(id) ~= "string" then
			return nil
		end

		local joint = id:sub(1, 6) == "motor:"
		local path = joint and id:sub(7) or id
		if path:sub(1, 1) ~= "[" then
			return nil
		end

		local ok, object = pcall(require("paths").resolve, rig, path)
		if not ok or typeof(object) ~= "Instance" then
			return nil
		end

		if not byPart then
			byPart, byMotor = {}, {}
			for _, motor in available do
				if
					typeof(motor) == "table"
					and (motor.IsEclipseProperty or motor.IsEclipseMasterControl)
				then
					continue
				end

				if typeof(motor) == "Instance" then
					byMotor[original(motor)] = motor
				end

				local part = motor.Part1
				if typeof(part) == "Instance" then
					local key = original(part)
					byPart[key] = (byPart[key] == nil or byPart[key] == motor) and motor or false
				end
			end
		end

		if joint then
			return byMotor[original(object)]
		end

		return byPart[original(object)] or nil
	end
end

local function loadTrack(row, track, motor, fps, budget)
	local ok, bucket = pcall(function()
		local bucket = {}
		for _, entry in track.keys do
			bucket[entry.frame] = decodedKey(entry.key, motor, entry.frame, fps, budget)
			if budget then
				budget()
			end
		end

		return bucket
	end)
	if not ok then
		warn(
			"[Eclipse] A saved layer track could not be read and is kept unchanged: "
				.. tostring(bucket)
		)
		return false
	end

	row.keys[motor] = bucket
	return true
end

function storage.capture(rig, raw)
	if not raw.AnimationLayers then
		return nil
	end

	layersModule.ensure(raw)
	layersModule.syncProperties(raw)
	local stack = layersModule.stack(raw, rig)
	local result = metadata(raw.AnimationLayers, stack)
	result.active = raw.AnimationLayers.activeByRig[rig] or "base"
	local motors = availableTracks(rig, raw)
	for i, layer in stack do
		local row = result.layers[i]
		row.tracks = {}
		row.properties = layersModule.clone(layer.properties[rig] or { version = 1, tracks = {} })
		for id, motor in motors do
			local keys = {}
			for frame, key in layer.keys[motor] or {} do
				table.insert(keys, { frame = frame, key = document.packKey(key) })
				local step = require("state").ProjectWorkStep
				if step then
					step()
				end
			end

			if #keys > 0 then
				table.sort(keys, function(a, b)
					return a.frame < b.frame
				end)
				table.insert(row.tracks, { id = id, keys = keys })
			end
		end

		local kept = retained[rig] and retained[rig][layer.id]
		if kept then
			local present = {}
			for _, track in row.tracks do
				present[track.id] = true
			end

			for _, track in kept do
				if not present[track.id] then
					present[track.id] = true
					table.insert(row.tracks, track)
				end
			end
		end

		table.sort(row.tracks, function(a, b)
			return a.id < b.id
		end)
	end

	return result
end

function storage.retainedCount(rig)
	local count = 0
	for owner, layers in retained do
		if not rig or owner == rig then
			for _, tracks in layers do
				count += #tracks
			end
		end
	end

	return count
end

function storage.unreadableCount(rig)
	local count = 0
	for owner in unreadableNodes do
		if not rig or owner == rig then
			count += 1
		end
	end

	return count
end

function storage.clearRetained(rig)
	if rig then
		retained[rig] = nil
		unreadableNodes[rig] = nil
	else
		table.clear(retained)
		table.clear(unreadableNodes)
	end
end

function storage.write(sequence, rig, raw, archive)
	local value = archive or storage.capture(rig, raw)
	local kept = unreadableNodes[rig]
	if not value and not kept then
		return
	end

	for _, name in { nameValue, unreadableValue } do
		local old = sequence:FindFirstChild(name)
		if old and (name == nameValue or kept) then
			old:Destroy()
		end
	end

	if kept and (not value or #value.layers <= 1) then
		local copy = kept:Clone()
		copy.Name = nameValue
		copy.Parent = sequence
		return
	end

	if kept then
		local copy = kept:Clone()
		copy.Name = unreadableValue
		copy.Parent = sequence
	end

	dataModule.write(sequence, nameValue, document.pack(value))
end

local function legacyDuplicates(rig, sequence, value, available, budget)
	local ignored, wanted = {}, {}
	local project = sequence:GetAttribute("EclipseProjectId")
	if type(project) ~= "string" or project == "" then
		return ignored
	end

	for _, track in value.layers[1].tracks or {} do
		if
			type(track.id) == "string"
			and track.id:sub(1, 9) == "property:"
			and not available[track.id]
		then
			wanted[track.id] = track
		end
	end

	if not next(wanted) then
		return ignored
	end

	local declared = {}
	for _, layer in value.layers do
		for _, row in layer.properties and layer.properties.tracks or {} do
			declared["property:" .. row.id] = true
		end
	end

	local properties = sequence:FindFirstChild("EclipseProperties")
	if properties then
		for _, row in document.unpackArchive(dataModule.read(properties), budget).tracks or {} do
			declared["property:" .. row.id] = true
		end
	end

	for id in declared do
		wanted[id] = nil
	end

	if not next(wanted) then
		return ignored
	end

	local function sameTrack(a, b)
		if type(b.keys) ~= "table" or #a.keys == 0 or #a.keys ~= #b.keys then
			return false
		end

		local keys = {}
		for _, entry in a.keys do
			if keys[entry.frame] then
				return false
			end

			keys[entry.frame] = entry.key
		end

		for _, entry in b.keys do
			if keys[entry.frame] ~= entry.key then
				return false
			end

			keys[entry.frame] = nil
		end

		return next(keys) == nil
	end

	local function inspect(owner, saved)
		if
			not saved:IsA("KeyframeSequence")
			or saved:GetAttribute("EclipseProjectId") ~= project
			or saved:GetAttribute("FPS") ~= sequence:GetAttribute("FPS")
		then
			return
		end

		local node = saved:FindFirstChild(nameValue)
		local props = saved:FindFirstChild("EclipseProperties")
		if not node or not props then
			return
		end

		local archive = document.unpackArchive(dataModule.read(node), budget)
		validate(archive)
		local base = archive.layers[1]
		local source = value.layers[1]
		if
			base.mode ~= source.mode
			or base.weight ~= source.weight
			or (base.muted == true) ~= (source.muted == true)
			or (base.solo == true) ~= (source.solo == true)
		then
			return
		end

		if not document.equal(base.weightKeys or {}, source.weightKeys or {}) then
			return
		end

		local own = {}
		for _, row in document.unpackArchive(dataModule.read(props), budget).tracks or {} do
			own["property:" .. row.id] = row.id
		end

		for _, track in base.tracks or {} do
			local original = wanted[track.id]
			if
				original
				and own[track.id]
				and require("properties").definition(owner, own[track.id])
				and sameTrack(original, track)
			then
				ignored[original] = true
			end
		end
	end

	local pending = { rig }
	while #pending > 0 do
		local owner = table.remove(pending)
		for _, child in owner:GetChildren() do
			if child.Name == "AnimSaves" then
				if owner ~= rig then
					for _, saved in child:GetChildren() do
						pcall(inspect, owner, saved)
						if budget then
							budget()
						end
					end
				end
			else
				table.insert(pending, child)
			end
		end

		if budget then
			budget()
		end
	end

	return ignored
end

function storage.restoreRig(rig, raw, value, keepActive, budget, sequence)
	local ids = validate(value)
	for _, layer in value.layers do
		for _, track in layer.tracks or {} do
			if track.id == "$origin" then
				require("origin").ensure(require("state").Timeline)
			end
		end
	end

	local available = availableTracks(rig, raw)
	local alias = aliasResolver(rig, available)
	local rows = {}
	local missing = {}
	local ignored = sequence and legacyDuplicates(rig, sequence, value, available, budget) or {}
	for _, source in value.layers do
		local row = {}
		for k, v in source do
			if k ~= "tracks" and k ~= "properties" then
				row[k] = layersModule.clone(v)
			end
		end

		row.keys = {}
		row.properties = {}
		local pending = {}
		local function keep(track)
			if type(track.keys) == "table" and #track.keys > 0 then
				missing[row] = missing[row] or {}
				table.insert(missing[row], track)
			end
		end

		for _, track in source.tracks or {} do
			if ignored[track] then
				continue
			end

			if track.id == "$origin" and rig ~= require("state").currentRig then
				continue
			end

			local motor = available[track.id]
			if not motor then
				table.insert(pending, track)
			elseif not loadTrack(row, track, motor, raw.FPS, budget) then
				keep(track)
			end
		end

		for _, track in pending do
			local motor = alias(track.id)
			if
				not motor
				or row.keys[motor]
				or not loadTrack(row, track, motor, raw.FPS, budget)
			then
				keep(track)
			end
		end

		row.properties[rig] = layersModule.clone(source.properties or { version = 1, tracks = {} })
		table.insert(rows, row)
	end

	local data = layersModule.ensure(raw)
	local ordered = { data.layers[1] }
	local used = { base = true }

	for _, motor in available do
		data.layers[1].keys[motor] = nil
	end

	for i = 2, #data.layers do
		local layer = data.layers[i]
		if layer.owner ~= rig then
			table.insert(ordered, layer)
			used[layer.id] = true
		end
	end

	local target = "base"
	for _, row in rows do
		local original = row.id
		if row.id == "base" then
			for motor, bucket in row.keys do
				ordered[1].keys[motor] = bucket
			end

			ordered[1].properties[rig] = row.properties[rig]
		else
			row.owner = rig
			if used[row.id] then
				row.id = http:GenerateGUID(false)
			end

			used[row.id] = true
			table.insert(ordered, row)
			if original == value.active and not row.locked then
				target = row.id
			end
		end
	end

	if next(missing) then
		local layers = retained[rig] or {}
		retained[rig] = layers
		local names = {}
		for row, tracks in missing do
			local kept = layers[row.id] or {}
			layers[row.id] = kept
			local known = {}
			for _, track in kept do
				known[track.id] = true
			end

			for _, track in tracks do
				if known[track.id] then
					continue
				end

				known[track.id] = true
				table.insert(kept, track)
				table.insert(names, tostring(track.id))
			end
		end

		warn(
			"[Eclipse] " .. rig.Name
				.. ": kept saved layer keys for missing controls ("
				.. table.concat(names, ", ")
				.. "). They stay in the project and reload when the controls are restored."
		)
	end

	data.layers = ordered
	if not keepActive then
		data.activeByRig[rig] = target
	end

	layersModule.rebuild(raw)
	layersModule.restoreActiveProperties()
	return data.activeByRig[rig] or "base"
end

function storage.prepareRead(sequence, budget)
	local node = sequence:FindFirstChild(nameValue)
	if not node then
		return nil
	end

	local ok, value = pcall(function()
		local value = document.unpackArchive(dataModule.read(node), budget)
		validate(value)
		if value.version == 2 then
			for _, layer in value.layers do
				assert(type(layer.tracks) == "table", "Missing animation layer tracks")
				local ids = {}
				for _, track in layer.tracks do
					assert(type(track.id) == "string" and type(track.keys) == "table", "Invalid animation layer track")
					assert(not ids[track.id], "Duplicate animation layer track")
					ids[track.id] = true
				end
			end
		end
		return value
	end)
	if ok then
		unreadable[sequence] = nil
		return value
	end

	unreadable[sequence] = node
	warn(
		"[Eclipse] The animation layers of "
			.. sequence.Name
			.. " could not be read. They are kept unchanged in the save: "
			.. tostring(value)
	)
	return nil
end

local function retargetScaleLayers(sequence, rig, raw, budget)
	if not rig:IsA("Model") or rig.Parent == game then return end
	local node = sequence:FindFirstChild("EclipseProperties")
	if not node then return end
	local ok, saved = pcall(function()
		return document.unpackArchive(dataModule.read(node), budget)
	end)
	if not ok or type(saved) ~= "table" or type(saved.tracks) ~= "table" then return end
	local sourceDefault
	for _, row in saved.tracks do
		if type(row) == "table" and row.id == "Scale" then
			sourceDefault = row.default
			break
		end
	end
	if typeof(sourceDefault) ~= "number" or sourceDefault <= 0 or sourceDefault >= math.huge then return end
	local properties = require("properties")
	for _, motor in properties.list(rig, true, true) do
		if motor.PropertyId ~= "Scale" then continue end
		local ratio = motor.DefaultValue / sourceDefault
		if ratio == 1 or ratio <= 0 or ratio >= math.huge or ratio ~= ratio then return end
		local function values(key)
			if typeof(key.PropertyValue) == "number" then key.PropertyValue *= ratio end
			if key.PhysicsLead then values(key.PhysicsLead) end
		end
		for _, layer in raw.AnimationLayers.layers do
			for _, key in layer.keys[motor] or {} do
				require("poseSpace").retargetKey(key, ratio)
				values(key)
			end
		end
		return
	end
end

function storage.read(sequence, rig, timeline, budget, prepared, targetPivot)
	local node = sequence:FindFirstChild(nameValue)
	if not node then
		return false
	end

	local value = prepared
		or not unreadable[sequence] and storage.prepareRead(sequence, budget)
		or nil
	if not value then
		local raw = unreadable[sequence]
		if raw then
			unreadableNodes[rig] = raw:Clone()
		end

		return false
	end

	unreadableNodes[rig] = nil
	local active = storage.restoreRig(rig, timeline:GetState(), value, nil, budget, sequence)
	local raw = timeline:GetState()
	raw._LayerLoadActive = raw._LayerLoadActive or {}
	raw._LayerLoadActive[rig] = active
	retargetScaleLayers(sequence, rig, raw, budget)
	local propertiesModule = require("properties")
	local placement = propertiesModule.shift(sequence)
	if placement then
		for _, layer in raw.AnimationLayers.layers do
			if layer.mode ~= "Override" then
				continue
			end

			for motor, bucket in layer.keys do
				if propertiesModule.is(motor) and motor.Rig == rig and motor.PropertyId == "CFrame" then
					for _, key in bucket do
						propertiesModule.shiftKey(key, placement, timeline)
					end
				end
			end
		end
	end

	local ratio = require("poseSpace").savedRatio(rig, sequence)
	local respace = ratio ~= 1 or typeof(sequence:GetAttribute("EclipseAuthoredPivot")) == "CFrame"
	if respace or sequence:GetAttribute("EclipseAuthoredRigId") then
		local available = require("motors").collect(rig, timeline:GetState(), true)
		for _, layer in timeline:GetState().AnimationLayers.layers do
			for motor in available do
				for _, key in layer.keys[motor] or {} do
					require("target").retargetKey(key, rig, sequence)
				end
				if
					not respace
					or typeof(motor) == "table"
						and (motor.IsEclipseProperty or motor.IsEclipseArmatureControl)
				then
					continue
				end

				for _, key in layer.keys[motor] or {} do
					require("poseSpace").retargetKey(
						key,
						ratio,
						sequence:GetAttribute("EclipseAuthoredPivot"),
						targetPivot or require("poseSpace").getImportPivot(rig, sequence)
					)
				end
			end
		end
	end

	return true
end

function storage.withImport(timeline, fn)
	local raw = timeline:GetState()
	local data = raw.AnimationLayers
	local active
	if data then
		layersModule.ensure(raw)
		layersModule.syncProperties(raw)
		active = table.clone(data.activeByRig)
		data.activeByRig = {}
		layersModule.rebuild(raw)
		layersModule.restoreActiveProperties()
	end

	local loading = raw._LayerLoading
	raw._LayerLoading = true
	local result = table.pack(xpcall(fn, debug.traceback))
	raw._LayerLoading = loading
	if raw.AnimationLayers then
		layersModule.ensure(raw)
		data = raw.AnimationLayers
		for rig, id in active or {} do
			data.activeByRig[rig] = id
		end

		for rig, id in raw._LayerLoadActive or {} do
			data.activeByRig[rig] = id
		end

		raw._LayerLoadActive = nil
		layersModule.rebuild(raw)
		layersModule.restoreActiveProperties()
	end

	if not result[1] then
		error(result[2], 0)
	end

	return table.unpack(result, 2, result.n)
end

return storage
