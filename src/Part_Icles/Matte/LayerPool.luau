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

local Layer = require(script.Parent.Layer)

local KEEP = 20
local MOST = 256

local LayerPool = {}

local pools = {}
local total = 0

function LayerPool.take(item, host, folder)
	local list = pools[item]
	while list and #list > 0 do
		local entry = table.remove(list)
		total -= 1
		if #list == 0 then
			pools[item] = nil
		end
		if entry.layer.gui.Parent and entry.layer.quad.Parent then
			return entry.layer
		end
		Layer.destroy(entry.layer)
	end
	return Layer.new(host, folder)
end

local function oldest()
	local found, since = nil, math.huge
	for item, list in pairs(pools) do
		if list[1] and list[1].at < since then
			found, since = item, list[1].at
		end
	end
	return found
end

function LayerPool.give(item, layer)
	Layer.rest(layer)
	local list = pools[item]
	if not list then
		list = {}
		pools[item] = list
	end
	table.insert(list, { layer = layer, at = os.clock() })
	total += 1
	while total > MOST do
		local longest = oldest()
		if not longest then
			break
		end
		local kept = pools[longest]
		Layer.destroy(table.remove(kept, 1).layer)
		total -= 1
		if #kept == 0 then
			pools[longest] = nil
		end
	end
end

function LayerPool.drop(item)
	local list = pools[item]
	if not list then
		return
	end
	pools[item] = nil
	for _, entry in ipairs(list) do
		Layer.destroy(entry.layer)
		total -= 1
	end
end

function LayerPool.sweep()
	if total == 0 then
		return
	end
	local now = os.clock()
	for item, list in pairs(pools) do
		while list[1] and now - list[1].at > KEEP do
			Layer.destroy(table.remove(list, 1).layer)
			total -= 1
		end
		if #list == 0 then
			pools[item] = nil
		end
	end
end

function LayerPool.flush()
	for item, list in pairs(pools) do
		for _, entry in ipairs(list) do
			Layer.destroy(entry.layer)
		end
		pools[item] = nil
	end
	total = 0
end

function LayerPool.kept()
	return total
end

return LayerPool
