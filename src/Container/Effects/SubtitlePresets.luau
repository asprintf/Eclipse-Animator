local require = require(script:FindFirstAncestor("Container").Require)
local Data = require("SubtitleData")
local Settings = require("ProjectData")
local Presets = {}
local KEY = "SubtitleCustomPresetsV1"
local function read()
	local value = Settings.getSetting(KEY)
	return type(value) == "table" and Data.clone(value) or {}
end
function Presets.isCustom(name)
	return type(name) == "string" and name:sub(1, 8) == "Custom: "
end
function Presets.list()
	local list = {}
	local custom = read()
	local names = {}
	for name in custom do
		if Presets.isCustom(name) then
			table.insert(names, name)
		end
	end
	table.sort(names)
	for _, name in names do
		table.insert(list, { Name = name })
	end
	for _, preset in Data.presets do
		table.insert(list, preset)
	end
	return list
end
function Presets.save(name, value)
	name = tostring(name):match("^%s*(.-)%s*$")
	assert(#name > 0 and #name <= 60, "Enter a preset name (1-60 characters).")
	local cue = Data.copy(value)
	local style = Data.clone(cue.Base)
	for _, key in { "Text", "Speaker", "Image", "Words" } do
		style[key] = nil
	end
	local all = read()
	local id = "Custom: " .. name
	all[id] = {
		Style = style,
		Entrance = cue.Entrance,
		Exit = cue.Exit,
		InFrames = cue.InFrames,
		OutFrames = cue.OutFrames,
	}
	Settings.setSetting(KEY, all)
	return id
end
function Presets.remove(name)
	if not Presets.isCustom(name) then
		return false
	end
	local all = read()
	if not all[name] then
		return false
	end
	all[name] = nil
	Settings.setSetting(KEY, all)
	return true
end
function Presets.apply(name, previous)
	if not Presets.isCustom(name) then
		return Data.preset(name, previous)
	end
	local row = read()[name]
	local cue = Data.copy(previous or {})
	if type(row) ~= "table" then
		return cue
	end
	local style = Data.clone(row.Style)
	for _, key in { "Text", "Speaker", "Image", "Words" } do
		style[key] = Data.clone(cue.Base[key])
	end
	cue.Base = Data.style(style)
	cue.Preset = name
	cue.Entrance, cue.Exit = row.Entrance, row.Exit
	cue.InFrames, cue.OutFrames = row.InFrames, row.OutFrames
	return Data.copy(cue)
end
return Presets
