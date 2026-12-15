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

local Index = {}

Index.TAG = "PartIcleReactor"
Index.MARKS = { "Transformed", "Qwinkle", "IsReactor", "IsEmitter", "EmitCount", "EmitDuration", "EmitDelay", "EmissionMode", "AnimateLoop" }

function Index.reactors()
	local found = {}
	for _, reactor in ipairs(CollectionService:GetTagged(Index.TAG)) do
		if reactor:GetAttribute("EclipseEmitRuntime") and reactor:IsDescendantOf(workspace) and not reactor:GetAttribute("_PartIcleEmit") then
			table.insert(found, reactor)
		end
	end
	return found
end

function Index.reachOf(field)
	if field.shape == "Linear" then
		return math.sqrt(field.range * field.range + field.halfWidth * field.halfWidth + field.halfHeight * field.halfHeight)
	elseif field.shape == "Vortex" then
		return math.sqrt(field.range * field.range + field.height * field.height)
	end
	return field.range
end

function Index.reaches(field, centre, radius)
	return (centre - field.origin.Position).Magnitude <= radius + Index.reachOf(field)
end

function Index.unmark(copy)
	for _, mark in ipairs(Index.MARKS) do
		copy:SetAttribute(mark, nil)
	end
	copy:RemoveTag(Index.TAG)
end

function Index.groupMatches(forceGroup, reactorGroup)
	return forceGroup == "" or forceGroup == reactorGroup
end

return Index
