-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local dataModule = require("projectData")
local codec = require("valueCodec")
local http = game:GetService("HttpService")
local serializer = game:GetService("SerializationService")
local storage = {}
local keyValue = "EclipseLibraryV1"
local listeners = {}

local function read(key)
	local value = dataModule.getSetting(key)
	if value == nil then
		return nil
	end

	assert(typeof(value) == "string", "Couldn't read the library save.")
	return http:JSONDecode(value)
end

local function write(key, value)
	local text = http:JSONEncode(value)
	dataModule.setSetting(key, text)
	assert(dataModule.getSetting(key) == text, "Studio couldn't save the library. Please try again.")
end

function storage.index()
	local value = read(keyValue) or { version = 1, entries = {}, rigs = {} }
	assert(
		value.version == 1 and typeof(value.entries) == "table" and typeof(value.rigs) == "table",
		"This library needs a newer version of Eclipse."
	)
	return value
end

local function changed()
	for callback in listeners do
		task.defer(callback)
	end
end

function storage.subscribe(callback)
	listeners[callback] = true
	return function()
		listeners[callback] = nil
	end
end

function storage.entries(kind)
	local out = {}
	for _, entry in storage.index().entries do
		if not kind or entry.kind == kind then
			table.insert(out, entry)
		end
	end

	table.sort(out, function(a, b)
		return a.created == b.created and a.id < b.id or a.created > b.created
	end)
	return out
end

function storage.rig(id)
	return storage.index().rigs[id]
end

function storage.saveRig(id, model, name, signature)
	local index = storage.index()
	if index.rigs[id] and index.rigs[id].signature == signature then
		return id
	end

	local content = serializer:SerializeInstancesAsync({ model })
	write("EclipseLibraryRig" .. id, content)
	index = storage.index()
	index.rigs[id] = { id = id, name = name, signature = signature }
	write(keyValue, index)
	return id
end

function storage.loadRig(id)
	local content = assert(read("EclipseLibraryRig" .. id), "The rig for this save is missing.")
	local roots = serializer:DeserializeInstancesAsync(content)
	local rig = roots[1]
	for i = 2, #roots do
		roots[i]:Destroy()
	end

	assert(rig and rig:IsA("Model"), "Couldn't open the saved rig.")
	return rig
end

function storage.add(kind, name, rigId, data, duration)
	local id = http:GenerateGUID(false):gsub("%-", "")
	write("EclipseLibraryItem" .. id, codec.encode(data))
	local index = storage.index()
	local entry = {
		id = id,
		kind = kind,
		name = name,
		rig = rigId,
		duration = duration or 0,
		created = DateTime.now().UnixTimestampMillis,
		camera = { 0, 0, 0 },
	}
	table.insert(index.entries, entry)
	write(keyValue, index)
	changed()
	return entry
end

function storage.data(id)
	return codec.decode(assert(read("EclipseLibraryItem" .. id), "This save is missing."))
end

function storage.update(id, fields)
	local index = storage.index()
	for _, entry in index.entries do
		if entry.id == id then
			for key, value in fields do
				if key == "name" or key == "camera" then
					entry[key] = value
				end
			end

			write(keyValue, index)
			changed()
			return entry
		end
	end

	error("This save was removed in another Studio window.")
end

function storage.remove(id)
	local index = storage.index()
	for i = #index.entries, 1, -1 do
		if index.entries[i].id == id then
			table.remove(index.entries, i)
		end
	end

	write(keyValue, index)
	changed()
end

return storage
