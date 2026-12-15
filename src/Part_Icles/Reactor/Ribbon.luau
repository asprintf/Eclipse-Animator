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

local GeometryService = game:GetService("GeometryService")
local RunService = game:GetService("RunService")

local Ribbon = {}

local made = setmetatable({}, { __mode = "k" })

local function sweep(ribbon)
	local tool = Instance.new("Part")
	tool.Anchored = true
	tool.Size = ribbon.tool
	local ok, swept = pcall(function()
		return GeometryService:SweepPartAsync(tool, ribbon.frames)
	end)
	tool:Destroy()
	if not ok or typeof(swept) ~= "Instance" then
		return nil
	end
	local size = swept.Size
	local stretched = { X = size.X, Y = size.Y, Z = size.Z }
	stretched[ribbon.straight] = ribbon.length
	swept.Size = Vector3.new(stretched.X, stretched.Y, stretched.Z)
	return swept
end

function Ribbon.cutter(ribbon)
	local ofForce = made[ribbon.key]
	if not ofForce then
		ofForce = {}
		made[ribbon.key] = ofForce
	end
	local entry = ofForce[ribbon.lengthwise]
	if not entry then
		entry = { making = true }
		ofForce[ribbon.lengthwise] = entry
		entry.cutter = sweep(ribbon)
		entry.making = false
	end
	while entry.making do
		RunService.Heartbeat:Wait()
	end
	return entry.cutter
end

return Ribbon
