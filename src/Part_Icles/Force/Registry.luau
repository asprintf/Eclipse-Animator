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

local Registry = {}

local records = {}
local listeners = {}

function Registry.add(record)
	record.ended = false
	table.insert(records, record)
	for _, listener in ipairs(listeners) do
		listener(record)
	end
end

function Registry.announce(record)
	if record.ended then
		return
	end
	for _, listener in ipairs(listeners) do
		listener(record)
	end
end

function Registry.remove(record)
	record.ended = true
	local index = table.find(records, record)
	if index then
		local last = #records
		records[index] = records[last]
		records[last] = nil
	end
end

function Registry.list()
	return records
end

function Registry.onAdded(listener)
	table.insert(listeners, listener)
end

local function isOver(source)
	local play = source.play
	return play == nil or play._released == true
end

function Registry.timescale(source)
	if source == nil or isOver(source) then
		return 1
	end
	return math.max(source.timescale, 0)
end

function Registry.slowest(sources)
	local slowest = 1
	local index = 1
	while index <= #sources do
		local source = sources[index]
		if isOver(source) then
			sources[index] = sources[#sources]
			sources[#sources] = nil
		else
			slowest = math.min(slowest, math.max(source.timescale, 0))
			index += 1
		end
	end
	return slowest
end

function Registry.clear()
	for index = #records, 1, -1 do
		records[index].ended = true
		records[index] = nil
	end
end

return Registry
