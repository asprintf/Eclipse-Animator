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

local KEEP = 20
local MOST_OF_ONE = 96

local Looks = {}

local pools = {}
local total = 0

function Looks.take(item, stored)
	local pool = pools[item]
	if pool then
		pool.at = os.clock()
		local list = pool.lists[stored]
		local kept = list and table.remove(list)
		if kept then
			total -= 1
			return kept
		end
	end
	local appearance = stored:Clone()
	appearance.Archivable = false
	return appearance
end

function Looks.give(item, stored, appearance)
	appearance.Parent = nil
	local pool = pools[item]
	if not pool then
		pool = { at = 0, lists = {} }
		pools[item] = pool
	end
	pool.at = os.clock()
	local list = pool.lists[stored]
	if not list then
		list = {}
		pool.lists[stored] = list
	end
	if #list >= MOST_OF_ONE then
		appearance:Destroy()
		return
	end
	table.insert(list, appearance)
	total += 1
end

local function empty(pool)
	for _, list in pairs(pool.lists) do
		for _, appearance in ipairs(list) do
			appearance:Destroy()
			total -= 1
		end
	end
end

function Looks.drop(item)
	local pool = pools[item]
	if pool then
		pools[item] = nil
		empty(pool)
	end
end

function Looks.sweep()
	if total == 0 then
		return
	end
	local now = os.clock()
	for item, pool in pairs(pools) do
		if now - pool.at > KEEP then
			pools[item] = nil
			empty(pool)
		end
	end
end

function Looks.flush()
	for item, pool in pairs(pools) do
		pools[item] = nil
		empty(pool)
	end
	total = 0
end

function Looks.kept()
	return total
end

return Looks
