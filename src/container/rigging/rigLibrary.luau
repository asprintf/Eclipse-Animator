-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local http = game:GetService("HttpService")
local paths = require("paths")
local storage = require("storage")
local rig = {}
local templates = {}
local legacyRigs = setmetatable({}, { __mode = "k" })
local generation = 0

local function stamp(object, root)
	if object:IsA("BasePart") or object:IsA("Bone") then
		object:SetAttribute("EclipseLibraryPath", paths.of(object, root))
	end
end

local function clean(model)
	for _, object in model:GetDescendants() do
		if not object.Parent then
			continue
		end

		if
			paths.excluded(object, model)
			or object.Name == "EclipseArmatureAnimation"
			or object.Name == "EclipseArmaturePropertyKeys"
		then
			object:Destroy()
		elseif object:IsA("BasePart") then
			object.LocalTransparencyModifier = 0
			object.Anchored = true
			object.CanCollide = false
			object.CanTouch = false
		elseif object:IsA("Decal") or object:IsA("Texture") then
			object.LocalTransparencyModifier = 0
		end
	end
end

local function roundedFrame(value)
	if typeof(value) ~= "CFrame" then
		return ""
	end

	local parts = {}
	for _, number in { value:GetComponents() } do
		table.insert(parts, string.format("%.3f", number))
	end

	return table.concat(parts, ",")
end

local function restSignature(object, state)
	if object:IsA("JointInstance") then
		local rest = state.DefaultPose and state.DefaultPose[object]
		if typeof(rest) ~= "CFrame" then
			rest = object:GetAttribute("EclipseRigRestC0")
		end

		if typeof(rest) ~= "CFrame" then
			rest = object.C0
		end

		return "@" .. roundedFrame(rest) .. "/" .. roundedFrame(object.C1)
	elseif object:IsA("Bone") then
		return "@" .. roundedFrame(object.CFrame)
	elseif object:IsA("BasePart") then
		local size = state.DefaultSize and state.DefaultSize[object]
		if typeof(size) ~= "Vector3" then
			size = object.Size
		end

		return string.format("#%.3f,%.3f,%.3f", size.X, size.Y, size.Z)
	end

	return ""
end

local function signatures(source, state, includeLegacy)
	local signature = {}
	local legacy = includeLegacy and {}
	for _, object in source:GetDescendants() do
		if
			not paths.excluded(object, source)
			and (object:IsA("BasePart") or object:IsA("JointInstance") or object:IsA("Bone"))
		then
			local content = object:IsA("MeshPart") and object.MeshId or ""
			local path = paths.of(object, source) .. content
			table.insert(signature, path .. restSignature(object, state))
			if legacy then
				table.insert(legacy, path)
			end
		end
	end

	table.sort(signature)
	if legacy then
		table.sort(legacy)
	end
	return table.concat(signature, "|"), legacy and table.concat(legacy, "|")
end

function rig.save(source, state)
	local id = source:GetAttribute("EclipseLibraryRigId")
	local saved = typeof(id) == "string" and storage.rig(id)
	local signature, legacy = signatures(source, state, saved)
	if saved and saved.signature == signature then
		return id
	end

	if saved and saved.signature == legacy then
		local cached = legacyRigs[source]
		if not cached or cached.id ~= id then
			local original = storage.loadRig(id)
			local ok, previous = pcall(signatures, original, {})
			original:Destroy()
			if not ok then
				error(previous, 0)
			end
			cached = { id = id, signature = previous }
			legacyRigs[source] = cached
		end
		if cached.signature == signature then
			return id
		end
	end

	id = http:GenerateGUID(false):gsub("%-", "")
	local model = source:Clone()
	assert(model, "Turn on Archivable for this rig before saving it.")
	local ok, result = xpcall(function()
		for _, object in model:GetDescendants() do
			stamp(object, model)
		end

		for motor, default in state.DefaultPose do
			if
				typeof(motor) == "Instance"
				and motor:IsA("Motor6D")
				and motor:IsDescendantOf(source)
			then
				local target = paths.resolve(model, paths.of(motor, source))
				if target then
					target:SetAttribute("EclipseLibraryRestC0", default)
					target.C0 = default
					target.Transform = CFrame.identity
				end
			end
		end

		for part, size in state.DefaultSize or {} do
			if part:IsDescendantOf(source) then
				local target = paths.resolve(model, paths.of(part, source))
				if target then
					target.Size = size
				end
			end
		end

		for motor, frame in state.DefaultWorldPose or {} do
			local part = motor.Part1
			if
				typeof(part) == "Instance"
				and part:IsDescendantOf(source)
				and part:IsA("BasePart")
			then
				local target = paths.resolve(model, paths.of(part, source))
				if target then
					target.CFrame = frame
				end
			end
		end

		for _, object in model:GetDescendants() do
			if object:IsA("Bone") then
				object.Transform = CFrame.identity
			end

			if object:GetAttribute("EclipseArmatureInputC0") then
				object:SetAttribute("EclipseArmatureInputC0", nil)
				object:SetAttribute("EclipseArmatureInputScale", nil)
			end
		end

		local rest = model:GetAttribute("EclipseMasterRest")
		if rest then
			model:SetAttribute("EclipseMasterInput", rest)
			model:SetAttribute("EclipseMasterMovement", CFrame.identity)
		end

		clean(model)
		model:SetAttribute("EclipseLibraryRigId", id)
		storage.saveRig(id, model, source.Name, signature)
		return id
	end, debug.traceback)
	model:Destroy()
	if not ok then
		error(result, 0)
	end

	source:SetAttribute("EclipseLibraryRigId", id)
	return result
end

function rig.preview(id)
	local entry = templates[id]
	if not entry then
		local started = generation
		local model = storage.loadRig(id)
		if generation ~= started then
			model:Destroy()
			error("Preview was closed.")
		end

		if templates[id] then
			model:Destroy()
			return templates[id].model:Clone()
		end

		local ok, err = pcall(function()
			for _, object in model:GetDescendants() do
				if object:IsA("Model") and object:FindFirstChild("EclipseArmatureGraph") then
					object:Destroy()
				end
			end

			clean(model)
		end)
		if not ok then
			model:Destroy()
			error(err, 0)
		end

		entry = { model = model, used = os.clock() }
		templates[id] = entry
		local count = 0
		for _ in templates do
			count += 1
		end

		if count > 4 then
			local oldest, key
			for k, v in templates do
				if k ~= id and (not oldest or v.used < oldest.used) then
					oldest, key = v, k
				end
			end

			if oldest then
				oldest.model:Destroy()
				templates[key] = nil
			end
		end
	end

	entry.used = os.clock()
	return entry.model:Clone()
end

function rig.clear()
	generation += 1
	for _, entry in templates do
		entry.model:Destroy()
	end

	table.clear(templates)
end

return rig
