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

local Fields = {}

local UP = Vector3.new(0, 1, 0)
local TINY = 1e-4
local REFERENCE_SIZE = 4
local SIZE_SHARE_MIN = 0.1
local LEAST_GRAVITY = 10

local FACE_TURN = {
	Front = CFrame.new(),
	Back = CFrame.Angles(0, math.pi, 0),
	Right = CFrame.Angles(0, -math.pi / 2, 0),
	Left = CFrame.Angles(0, math.pi / 2, 0),
	Top = CFrame.Angles(math.pi / 2, 0, 0),
	Bottom = CFrame.Angles(-math.pi / 2, 0, 0),
}

function Fields.orient(frame, face)
	return frame * (FACE_TURN[face] or FACE_TURN.Front)
end

function Fields.new(shape, origin, settings)
	return {
		shape = shape,
		origin = origin,
		range = settings.Range,
		inner = settings.Inner,
		halfWidth = settings.Width / 2,
		halfHeight = settings.Height / 2,
		height = settings.Height,
		cosHalfAngle = math.cos(math.rad(math.clamp(settings.Angle, 0, 360)) / 2),
		lift = settings.Lift,
		spin = settings.Spin,
		pull = settings.Pull,
	}
end

local function lifted(direction, lift)
	if lift == 0 then
		return direction
	end
	local raised = direction + UP * lift
	local size = raised.Magnitude
	if size < TINY then
		return direction
	end
	return raised / size
end

local function sampleRadial(field, position, isCone, pulls)
	local offset = position - field.origin.Position
	local distance = offset.Magnitude
	if distance > field.range or distance < field.inner then
		return nil
	end
	local direction = UP
	if distance > TINY then
		direction = offset / distance
		if isCone and direction:Dot(field.origin.LookVector) < field.cosHalfAngle then
			return nil
		end
	end
	if pulls then
		direction = -direction
	end
	return lifted(direction, field.lift), distance, distance / field.range
end

function Fields.heading(field, pulls)
	local direction = field.origin.LookVector
	if pulls then
		direction = -direction
	end
	return lifted(direction, field.lift)
end

local function sampleLinear(field, position, pulls)
	local localPoint = field.origin:PointToObjectSpace(position)
	local forward = -localPoint.Z
	if forward > field.range or forward < field.inner then
		return nil
	end
	if math.abs(localPoint.X) > field.halfWidth or math.abs(localPoint.Y) > field.halfHeight then
		return nil
	end
	return Fields.heading(field, pulls), forward, forward / field.range
end

local VORTEX_UNDER = 0.1
Fields.VORTEX_UNDER = VORTEX_UNDER

local function sampleVortex(field, position, pulls)
	local axis = field.origin.LookVector
	local offset = position - field.origin.Position
	local along = offset:Dot(axis)
	if along < -field.height * VORTEX_UNDER or along > field.height then
		return nil
	end
	local radial = offset - axis * along
	local distance = radial.Magnitude
	if distance > field.range or distance < field.inner then
		return nil
	end
	local outward = field.origin.RightVector
	if distance > TINY then
		outward = radial / distance
	end
	local around = axis:Cross(outward)
	local direction = around * field.spin - outward * field.pull + axis * field.lift
	if pulls then
		direction = -direction
	end
	return direction, distance, distance / field.range
end

function Fields.sample(field, position, pulls)
	if field.range <= 0 then
		return nil
	end
	local shape = field.shape
	if shape == "Linear" then
		return sampleLinear(field, position, pulls)
	elseif shape == "Vortex" then
		return sampleVortex(field, position, pulls)
	end
	return sampleRadial(field, position, shape == "Cone", pulls)
end

function Fields.frontSpeed(range, travelTime)
	if travelTime <= 0 or range <= 0 then
		return 0
	end
	return range / travelTime
end

function Fields.kept(falloff, distance01)
	return math.max(1 - math.clamp(falloff, 0, 1) * distance01, 0)
end

function Fields.reachesAny(field, frame, points, pulls)
	for _, point in ipairs(points) do
		if Fields.sample(field, frame:PointToWorldSpace(point), pulls) then
			return true
		end
	end
	return false
end

function Fields.sizeShare(size, response)
	if response <= 0 or size <= 0 then
		return 1
	end
	return math.clamp((REFERENCE_SIZE / size) ^ response, SIZE_SHARE_MIN, 1)
end

function Fields.throwSpeed(distance, gravity)
	return math.sqrt(math.abs(distance) * math.max(gravity, LEAST_GRAVITY))
end

return Fields
