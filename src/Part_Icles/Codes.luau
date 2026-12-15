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

local CollectionService = game:GetService("CollectionService")

local Codes = {}

Codes.PREFIX = "PartIcle:"

function Codes.tagOf(code)
	return Codes.PREFIX .. code
end

function Codes.codeOf(item)
	local prefix = Codes.PREFIX
	for _, tag in ipairs(item:GetTags()) do
		if string.sub(tag, 1, #prefix) == prefix then
			return string.sub(tag, #prefix + 1)
		end
	end
	return nil
end

local function isCopy(item)
	if item:GetAttribute("_PartIcleEmit") then
		return true
	end
	local parent = item.Parent
	while parent and parent ~= game do
		if parent.Name == "RenderTemplate" or parent:GetAttribute("_PartIcleEmit") then
			return true
		end
		parent = parent.Parent
	end
	return false
end

function Codes.find(code)
	local found = {}
	for _, item in ipairs(CollectionService:GetTagged(Codes.tagOf(code))) do
		if item:IsDescendantOf(game) and not isCopy(item) then
			table.insert(found, item)
		end
	end
	return found
end

return Codes
