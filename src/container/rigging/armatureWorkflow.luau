-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local storage = require("storage")
local rigModule = require("rigLibrary")
local animation = require("animation")
local resolve = require("resolve")
local sequence = require("sequence")
local history = require("history")
local selection = game:GetService("Selection")
local library = {}
local refs = {}
local uploading = false
local window = require("window")
local upload = require("upload")
local audio = require("audio")
local images = require("imageLibrary")

local function target()
	local state = refs.State
	assert(require("ui").isTransportActive(), "Open a project to apply or save a pose or animation.")
	local rig =
		resolve.resolve(state.getAllRigs(), selection:Get(), state.Rig and state.Rig._selectedItems)
	assert(rig, "Select one rig or master in this file first.")
	return rig
end

local nouns = { Poses = "Pose", Animations = "Animation", Faces = "Face", Sounds = "Sound" }

function library.nextName(kind)
	local noun = assert(nouns[kind], "Choose a library category.")
	local highest = 0
	for _, entry in storage.entries(kind) do
		local number = entry.name:match("^" .. noun .. " (%d+)$")
		if number then
			highest = math.max(highest, tonumber(number))
		end
	end

	return noun .. " " .. (highest + 1)
end

local function nameOf(value, kind)
	local text = tostring(value or ""):gsub("[%c]", " "):match("^%s*(.-)%s*$")
	return text ~= "" and text or library.nextName(kind)
end

function library.capture(kind, name, faceId, selectedOnly)
	name = nameOf(name, kind)
	if kind == "Faces" or kind == "Sounds" then
		local id = sequence.asset(faceId)
		assert(
			id,
			kind == "Sounds" and "Paste an audio asset ID." or "Paste an image or decal asset ID."
		)
		if kind == "Faces" then
			id = images.resolve(id)
		end

		local metadata = kind == "Sounds" and audio.metadata(id) or {}
		return storage.add(kind, name, nil, { id = id }, metadata.duration)
	end

	local rig = target()
	refs.Finalize()
	local timeline = refs.State.Timeline
	local selectedMotors
	if kind == "Poses" and selectedOnly then
		selectedMotors = {}
		for item, enabled in refs.State.Rig._selectedItems or {} do
			local row = item.parentBoneItem or item
			local motor = enabled and row.fetchMotor and row:fetchMotor()
			if motor then
				selectedMotors[motor] = true
			end
		end

		assert(next(selectedMotors), "Select at least one bone to save a partial pose.")
	end

	local data = animation.capture(rig, timeline, kind, refs.BuildPreview, selectedMotors)
	local id = rigModule.save(rig, timeline:GetState())
	return storage.add(kind, name, id, data, data.duration)
end

function library.apply(entry)
	local rig = target()
	refs.Finalize()
	local data = storage.data(entry.id)
	if entry.kind == "Sounds" then
		local parent = rig:FindFirstChild("HumanoidRootPart") or rig.PrimaryPart or rig
		local sound = Instance.new("Sound")
		sound.Name = entry.name
		sound.SoundId = data.id
		sound.Volume = 0.5
		sound.Parent = parent
		history.record(function()
			sound.Parent = nil
		end, function()
			sound.Parent = parent
		end, "Insert sound")
	elseif entry.kind == "Faces" then
		local image = images.resolve(data.id)
		local faces = require("faces")
		assert(faces.supports(rig), "Select a rig with a Head part to use this face.")
		local timeline = refs.State.Timeline
		faces.set(timeline, rig, timeline:TimeToFrame(timeline:GetState().CurrentTime), image)
		if refs.RefreshStructure then
			refs.RefreshStructure()
		end
	else
		animation.apply(
			data,
			rig,
			refs.State.Timeline,
			refs.State.UIHelpers.SanitizeName,
			refs.RefreshStructure
		)
	end

	refs.State.currentProjectSaved = false
	return true
end

function library.insertRig(entry)
	assert(require("ui").isTransportActive(), "Open a project before inserting a saved rig.")
	assert(entry.rig, "This save doesn't include a rig.")
	local rig = storage.loadRig(entry.rig)
	local name = storage.rig(entry.rig).name
	local used = {}
	for _, other in refs.State.getAllRigs() do
		used[other.Name] = true
	end

	local suffix = 2
	rig.Name = name
	while used[rig.Name] do
		rig.Name = name .. " " .. suffix
		suffix += 1
	end

	rig.Parent = workspace
	local ok, err = pcall(function()
		refs.AddRig(rig)
		assert(
			table.find(refs.State.getAllRigs(), rig),
			"Open an animation file before inserting a rig."
		)
	end)
	if not ok then
		rig:Destroy()
		error(err, 0)
	end

	selection:Set({ rig })
	return rig
end

function library.upload(kind)
	if kind == "Sounds" then
		return audio.upload()
	end

	assert(kind == "Faces", "Choose Faces or Sounds to upload.")
	if uploading then
		return nil, "An image upload is already open."
	end

	uploading = true
	local result = table.pack(pcall(upload.prompt))
	uploading = false
	if not result[1] then
		error(result[2], 0)
	end

	return table.unpack(result, 2, result.n)
end

function library.selectedAsset(kind)
	if kind == "Sounds" then
		for _, object in selection:Get() do
			if object:IsA("Sound") then
				return object.SoundId
			elseif object:IsA("AudioPlayer") then
				return object.Asset
			end
		end

		return ""
	end

	for _, object in selection:Get() do
		if object:IsA("Decal") or object:IsA("Texture") then
			return object.Texture
		end

		local head = object:FindFirstChild("Head", true)
		local decal = head and head:FindFirstChildWhichIsA("Decal")
		if decal then
			return decal.Texture
		end
	end

	return ""
end

function library.rename(entry, name)
	local value = tostring(name or ""):match("^%s*(.-)%s*$")
	return storage.update(
		entry.id,
		{ name = value == "" and entry.name or nameOf(value, entry.kind) }
	)
end

function library.camera(entry, values)
	for i = 1, 3 do
		assert(
			typeof(values[i]) == "number"
				and values[i] == values[i]
				and math.abs(values[i]) < math.huge,
			"Use a number for the camera position."
		)
	end

	return storage.update(entry.id, { camera = values })
end

function library.init(options)
	refs = options
	window.init({
		Controller = library,
		ScreenGui = refs.ScreenGui,
		AnimatorFrame = refs.AnimatorFrame,
		State = refs.State,
		HoverDialog = refs.HoverDialog,
		OnDestroy = function()
			if refs.State then
				refs.State.Library = nil
			end
		end,
	})
	refs.State.Library = library
end

function library.isOpen()
	return window.isOpen()
end

function library.open()
	return window.open()
end

function library.openFaces(owner, pick)
	return window.open({ owner = owner, pick = pick, kind = "Faces" })
end

function library.imageEntries()
	local entries = {}
	for _, image in require("imageLibrary").recent() do
		table.insert(entries, {
			id = "recent:" .. image.id,
			name = image.name,
			kind = "Faces",
			image = image.id,
			readOnly = true,
		})
	end

	for _, entry in storage.entries("Faces") do
		table.insert(entries, entry)
	end

	return entries
end

function library.openImages(owner, pick, hostGui)
	return window.open({
		owner = owner,
		pick = pick,
		kind = "Faces",
		title = "IMAGE LIBRARY",
		includeRecent = true,
		hostGui = hostGui,
	})
end

function library.openSounds(owner, pick)
	return window.open({ owner = owner, pick = pick })
end

function library.closeSounds(owner)
	return window.closeSounds(owner)
end

function library.close()
	return window.close()
end

function library.toggle()
	if library.isOpen() then
		library.close()
	else
		library.open()
	end
end

function library.destroy()
	window.destroy()
	audio.stop()
	rigModule.clear()
	if refs.State then
		refs.State.Library = nil
	end

	refs = {}
end

return library
