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

local Fields = require(script.Parent.Parent.Force.Fields)

local Reach = {}

local function passedBefore(record, distance, age)
	if record.actsAs ~= "Impulse" or record.moving then
		return false
	end
	local ageThen = record.age - age
	if ageThen <= 0 then
		return false
	end
	if record.travelSpeed <= 0 then
		return true
	end
	return record.travelSpeed * ageThen >= distance
end

function Reach.moved(record, position, extent, hold, age)
	local strength = record.strength
	local direction, distance, distance01 = Fields.sample(record.field, position, strength < 0)
	if not direction or distance > record.front then
		return false
	end
	if passedBefore(record, distance, age) then
		return false
	end
	local size = (extent.X * extent.Y * extent.Z) ^ (1 / 3)
	local moves = math.abs(strength) * Fields.kept(record.falloff, distance01) * Fields.sizeShare(size, record.sizeResponse)
	return moves > hold
end

function Reach.inBlade(record, position, radius, age)
	local field = record.field
	local point = field.origin:PointToObjectSpace(position)
	local forward = -point.Z
	if forward > field.range + radius or forward < field.inner - radius then
		return false
	end
	if math.abs(point.X) > field.halfWidth + radius or math.abs(point.Y) > field.halfHeight + radius then
		return false
	end
	if forward - radius > record.front then
		return false
	end
	return not passedBefore(record, forward, age)
end

return Reach
