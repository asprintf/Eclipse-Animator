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

local GraphMod = require(script.Parent.Graph)
local RangeMod = require(script.Parent.Range)
local Fields = require(script.Fields)
local Registry = require(script.Registry)
local Path = require(script.Path)

local SHORTEST_PLAY_SECONDS = 0.001
local ANNOUNCE_AFTER_STUDS = 2
local MOVING_STUDS = 0.001

local function ownTimescale(pData, dt, carried)
	local own = pData._ownTime
	if own.play._released then
		return 1
	end
	pData._realAge += dt
	local position = pData._realAge / pData._timeSpan
	if position >= 1 then
		own.play._released = true
		own.timescale = 1
		return 1
	end
	local scale = math.max(GraphMod.QueryPointsWithTime(position, pData._timescaleGraph, pData._timescaleSeed), 0)
	own.timescale = scale * carried
	return scale
end

return function(Particle)

function Particle._isForce(item)
	return (item:IsA("BasePart") or item:IsA("Attachment")) and item:GetAttribute("IsForce") == true
end

function Particle:UpdateForce(pData, dt, currentTime)
	if pData._finished then return true end

	local timescale = Registry.timescale(pData._time)
	if pData._ownTime then
		timescale *= ownTimescale(pData, dt, timescale)
	end
	if pData._tsOverride ~= nil and currentTime < (pData._tsOverrideUntil or 0) then
		timescale = pData._tsOverride
	end
	local length = pData.LifeTime
	local age = pData._effectiveElapsed
	if not pData._timeFrozen then
		age = math.clamp(age + dt * timescale, 0, length)
		pData._effectiveElapsed = age
	end

	local record = pData._record
	local frame = Path.frame(pData, age / length)
	record.field.origin = Fields.orient(frame, pData._face)
	record.moving = (frame.Position - pData._lastPlace).Magnitude > MOVING_STUDS
	pData._lastPlace = frame.Position
	if (frame.Position - pData._announcedAt).Magnitude > ANNOUNCE_AFTER_STUDS then
		pData._announcedAt = frame.Position
		Registry.announce(record)
	end
	record.age = age
	if record.travelSpeed > 0 then
		record.front = record.travelSpeed * age
	end
	record.strength = GraphMod.QueryPointsWithTime(age / length, pData._strengthGraph, pData._strengthSeed)

	if age >= length then
		pData._finished = true
	end
	return false
end

function Particle:EmitForce(item, link, emitCtx)
	if not item or not item.Parent then return end
	local data = self:GetEmitData(item, emitCtx)
	if not data then return end

	link = Path.linkOf(data, link, emitCtx)
	local travelSpeed = Fields.frontSpeed(data.Range, data.TravelTime)
	local lifetime = RangeMod.RandomValueFromRange(data.Lifetime)
	local length = Path.length(data, link, lifetime)
	length = math.max(length, SHORTEST_PLAY_SECONDS)
	local path = Path.start(self, item, data, link, emitCtx, length)

	local strengthSeed = GraphMod.GenerateSeed(data.Strength)
	local carried = emitCtx and emitCtx._containerDrive or nil
	local ownTime = nil
	local timescaleSeed = nil
	if data.Timescale then
		timescaleSeed = GraphMod.GenerateSeed(data.Timescale)
		local first = math.max(GraphMod.QueryPointsWithTime(0, data.Timescale, timescaleSeed), 0)
		ownTime = { timescale = first * Registry.timescale(carried), play = { _released = false } }
	end
	local pData = {
		Type = "Force",
		VisualPart = nil,
		Events = data.Events,
		StartTime = os.clock(),
		TotalKeyFrames = 1,
		CurrentStep = -1,
		LifeTime = length,
		PartLife = 0,
		Graphs = {},
		Seeds = {},
		_effectiveElapsed = 0,
		_sourceItem = item,

		Link = link,
		LinkMode = data.LinkMode,
		LinkAxes = data.LinkAxes,
		_linkLocal = path.linkLocal,
		_rigidLocalParentCF = path.rigid,

		_pathFrames = path.frames,
		_pathSteps = path.steps,
		_pathReversed = path.reversed,
		_face = data.EmissionDirection.Name,
		_strengthGraph = data.Strength,
		_strengthSeed = strengthSeed,
		_finished = false,
		_announcedAt = Vector3.new(0, 0, 0),
		_lastPlace = Vector3.new(0, 0, 0),
		_time = carried,
		_ownTime = ownTime,
		_timescaleGraph = data.Timescale,
		_timescaleSeed = timescaleSeed,
		_timeSpan = math.max(lifetime, SHORTEST_PLAY_SECONDS),
		_realAge = 0,
	}
	Particle._seedTsOverride(pData, item)

	self:_registerEmit(pData, emitCtx)
	if not table.find(self.ActiveEmits, pData) then
		return
	end

	local front = math.huge
	if travelSpeed > 0 then
		front = 0
	end
	local startFrame = Path.frame(pData, 0)
	pData._announcedAt = startFrame.Position
	pData._lastPlace = startFrame.Position
	local field = Fields.new(data.Shape, Fields.orient(startFrame, pData._face), data)
	if data.ActsAs == "Continuous" and data.Shape ~= "Vortex" then
		field.lift = 0
	end
	local record = {
		field = field,
		actsAs = data.ActsAs,
		strength = GraphMod.QueryPointsWithTime(0, data.Strength, strengthSeed),
		falloff = data.Falloff,
		travelSpeed = travelSpeed,
		front = front,
		age = 0,
		length = length,
		variation = data.Variation,
		turbulence = data.Turbulence,
		sizeResponse = data.SizeResponse,
		group = data.Group,
		seed = math.random(),
		time = pData._time,
		ownTime = ownTime,
	}
	if data.After ~= "Reactor's" then
		record.after = data.After
		record.afterDelay = data.AfterDelay
	end
	if data.Pieces >= 2 then
		record.pieces = math.floor(data.Pieces)
	end
	if data.Cut ~= "Off" and data.Shape == "Linear" and data.ActsAs == "Impulse" then
		record.cut = { mode = data.Cut, pushAlong = data.PushAlong, pushApart = data.PushApart, noise = data.CutNoise, noiseScale = data.CutNoiseScale }
	end
	pData._record = record
	pData._onReclaim = function()
		Registry.remove(record)
		if ownTime then
			ownTime.play._released = true
		end
	end
	Registry.add(record)
end

end
