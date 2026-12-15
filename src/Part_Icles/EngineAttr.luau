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

local EngineAttr = {}

local NIL = {}
local _expected = setmetatable({}, { __mode = "k" })

local function remember(instance, name, value)
	local names = _expected[instance]
	if not names then
		names = {}
		_expected[instance] = names
	end
	if value == nil then value = NIL end
	names[name] = value
end

function EngineAttr.write(instance, name, value)
	remember(instance, name, value)
	return pcall(instance.SetAttribute, instance, name, value)
end

function EngineAttr.writeProp(instance, prop, value)
	remember(instance, prop, value)
	return pcall(function() instance[prop] = value end)
end

function EngineAttr.isEngineWrite(instance, name)
	local names = _expected[instance]
	if not names then return false end
	local expected = names[name]
	if expected == nil then return false end
	local current = instance:GetAttribute(name)
	if current == nil then return expected == NIL end
	return current == expected
end

function EngineAttr.isEngineProp(instance, prop)
	local names = _expected[instance]
	if not names then return false end
	local expected = names[prop]
	if expected == nil then return false end
	local ok, current = pcall(function() return instance[prop] end)
	return ok and current == expected
end

return EngineAttr
