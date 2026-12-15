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

local EngineAttr = require(script.Parent.EngineAttr)

local AtRest = {}

AtRest.ATTRIBUTE = "_authoredEnabled"

local function isNative(instance)
	return instance:IsA("Beam") or instance:IsA("Light")
end

local function isMarked(instance)
	return instance:GetAttribute(AtRest.ATTRIBUTE) == true
end

local function silenceTree(node)
	if node:GetAttribute("Transformed") then
		return false
	end
	local changed = false
	if isNative(node) and node.Enabled and not isMarked(node) then
		node:SetAttribute(AtRest.ATTRIBUTE, true)
		node.Enabled = false
		changed = true
	end
	for _, child in ipairs(node:GetChildren()) do
		if silenceTree(child) then
			changed = true
		end
	end
	return changed
end

local function treeNeeds(node)
	if node:GetAttribute("Transformed") then
		return false
	end
	if isNative(node) and node.Enabled and not isMarked(node) then
		return true
	end
	for _, child in ipairs(node:GetChildren()) do
		if treeNeeds(child) then
			return true
		end
	end
	return false
end

local function setMarked(node, enabled)
	for _, child in ipairs(node:GetChildren()) do
		if not child:GetAttribute("Transformed") then
			if isNative(child) and isMarked(child) and child.Enabled ~= enabled then
				EngineAttr.writeProp(child, "Enabled", enabled)
			end
			setMarked(child, enabled)
		end
	end
end

function AtRest.applies(template)
	return template ~= nil and (template:IsA("BasePart") or template:IsA("Attachment"))
end

function AtRest.silence(template)
	if not AtRest.applies(template) then
		return false
	end
	local changed = false
	for _, child in ipairs(template:GetChildren()) do
		if silenceTree(child) then
			changed = true
		end
	end
	return changed
end

function AtRest.silenceHeld(node)
	return silenceTree(node)
end

function AtRest.needs(template)
	if not AtRest.applies(template) then
		return false
	end
	for _, child in ipairs(template:GetChildren()) do
		if treeNeeds(child) then
			return true
		end
	end
	return false
end

function AtRest.wakeCopy(copy)
	if isNative(copy) and isMarked(copy) then
		copy.Enabled = true
	end
end

function AtRest.wake(template)
	setMarked(template, true)
end

function AtRest.rest(template)
	setMarked(template, false)
end

return AtRest
