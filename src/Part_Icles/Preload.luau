--[[ 
    Explicit permission was granted to Eclipse Animator to use this emitter. The license remains intact for any other usage outside of Eclipse Animator. 
    Proof is here: https://postimg.cc/DWNMJYsh
    
    an absolute massive thank you to qwinkle for allowing this, best emitter of all time
]]

--[[
    Qwinkle's Part-Icles runtime, by Qwinkle (QwinkleTee).
    Copyright (C) 2026 Qwinkle. All rights reserved.
    Use is governed by the LICENSE script in this module: free in your own experiences,
    no redistribution, resale or repackaging; monetized experiences credit Qwinkle's Part-Icles.
]]

local ContentProvider = game:GetService("ContentProvider")

local Preload = {}

local asked = {}

local function carriersFor(entries, once)
	local instances = {}
	local made = {}
	for _, entry in ipairs(entries) do
		if typeof(entry) == "Instance" then
			table.insert(instances, entry)
		elseif type(entry) == "string" and entry ~= "" and not (once and asked[entry]) then
			if once then
				asked[entry] = true
			end
			local carrier = Instance.new("ImageLabel")
			carrier.Image = entry
			table.insert(instances, carrier)
			table.insert(made, carrier)
		end
	end
	return instances, made
end

local function load(instances, made)
	if #instances > 0 then
		pcall(ContentProvider.PreloadAsync, ContentProvider, instances)
	end
	for _, carrier in ipairs(made) do
		carrier:Destroy()
	end
end

function Preload.ask(entries)
	local instances, made = carriersFor(entries, true)
	if #instances == 0 then
		return
	end
	task.spawn(load, instances, made)
end

function Preload.wait(entries)
	local instances, made = carriersFor(entries, false)
	load(instances, made)
end

return Preload
