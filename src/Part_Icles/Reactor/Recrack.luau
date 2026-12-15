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

local Recut = require(script.Parent.Recut)
local Shards = require(script.Parent.Shards)
local Sites = require(script.Parent.Sites)

local SAME_PLACE = 1
local SEED_STEP = 104729

local Recrack = {}

local function placesOf(entry)
	if not entry.places then
		entry.places = setmetatable({}, { __mode = "k" })
	end
	return entry.places
end

local function takeNext(entry, isCurrent, revive)
	local request = entry.cracks[1]
	if not request then
		return
	end
	local play = entry.play
	local record = request.record

	local function finish(indices)
		table.remove(entry.cracks, 1)
		play.recracking[record] = nil
		play:kickAgain(record, request.kicked, indices or {})
		revive()
		takeNext(entry, isCurrent, revive)
	end

	if play.phase ~= "live" then
		finish(nil)
		return
	end
	local hit = record.field.origin.Position
	entry.taken = (entry.taken or 0) + 1
	local seed = Sites.seedAt(hit) + entry.taken * SEED_STEP
	local plan = Recut.plan(play, hit, record.field.range, record.pieces or entry.pieceCount, seed, record.field)
	if not plan then
		finish(nil)
		return
	end
	for _, strike in ipairs(plan.strikes) do
		strike.by = record
	end
	if #plan.jobs == 0 then
		finish(Recut.apply(play, plan, {}))
		return
	end
	Shards.recut(plan.jobs, function(results)
		if not isCurrent() then
			table.clear(entry.cracks)
			return
		end
		if play.phase ~= "live" then
			finish(nil)
			return
		end
		finish(Recut.apply(play, plan, results))
	end)
end

function Recrack.request(entry, record, kicked, isCurrent, revive)
	if not kicked then
		return
	end
	local places = placesOf(entry)
	local hit = record.field.origin.Position
	local last = places[record]
	if last and (last - hit).Magnitude < SAME_PLACE then
		return
	end
	places[record] = hit
	table.insert(entry.cracks, { record = record, kicked = kicked })
	entry.play.recracking[record] = true
	if #entry.cracks == 1 then
		takeNext(entry, isCurrent, revive)
	end
end

function Recrack.opened(entry, records, hit)
	for _, record in ipairs(records) do
		local stands = record.field.origin.Position
		if record.actsAs == "Impulse" and (stands - hit).Magnitude < SAME_PLACE then
			placesOf(entry)[record] = stands
			return
		end
	end
end

return Recrack
