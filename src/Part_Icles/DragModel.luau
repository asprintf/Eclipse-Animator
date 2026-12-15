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

local DragModel = {}

DragModel.ATTRIBUTE = "DragModel"
DragModel.ROBLOX = "Roblox"

local LN2 = math.log(2)
local CONVERTED_DECIMALS = 4

function DragModel.isRoblox(config)
	return config:GetAttribute(DragModel.ATTRIBUTE) == DragModel.ROBLOX
end

function DragModel.rate(config, key)
	local drag = config:GetAttribute(key)
	if type(drag) ~= "number" then
		return 0
	end
	if DragModel.isRoblox(config) then
		return drag * LN2
	end
	return drag
end

function DragModel.mark(config)
	config:SetAttribute(DragModel.ATTRIBUTE, DragModel.ROBLOX)
end

function DragModel.toRoblox(drag)
	local scale = 10 ^ CONVERTED_DECIMALS
	return math.floor(drag / LN2 * scale + 0.5) / scale
end

return DragModel
