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

local Trajectory = require(script.Parent.Parent.Rocks.Trajectory)
local Crack = require(script.Parent.Crack)
local Driven = require(script.Parent.Driven)

local RESTING = 0
local LANDED = 2
local GONE = 3

local UP = Vector3.new(0, 1, 0)
local TINY = 1e-4
local SINK_MARGIN_SHARE = 0.15
local SINK_MARGIN_STUDS = 0.1
local RETURN_PATH_SHARE = 0.85

local After = {}

local function reachAlong(frame, halfExt, direction)
	return math.abs(frame.XVector:Dot(direction)) * halfExt.X
		+ math.abs(frame.YVector:Dot(direction)) * halfExt.Y
		+ math.abs(frame.ZVector:Dot(direction)) * halfExt.Z
end

function After.sinkDepth(frame, halfExt, normal)
	local thickness = 2 * reachAlong(frame, halfExt, normal)
	return thickness * (1 + SINK_MARGIN_SHARE) + SINK_MARGIN_STUDS
end

function After.anyLanded(play)
	for index in ipairs(play.pieces) do
		if play.state[index] == LANDED then
			return true
		end
	end
	return false
end

function After.fade(play, dt)
	play.phaseTime += dt
	local progress = math.clamp(play.phaseTime / math.max(play.settings.AfterTime, TINY), 0, 1)
	local sink = progress * progress
	local count = 0
	for index, piece in ipairs(play.pieces) do
		if play.state[index] == LANDED then
			local frame = play.lastFrame[index]
			local normal = play.path[index].restNormal or UP
			count += 1
			play.moveIndices[count] = index
			play.moveFrames[count] = frame + normal * (-After.sinkDepth(frame, piece.halfExt, normal) * sink)
		end
	end
	play:_flush(count)
	if progress < 1 then
		return "active"
	end
	for index in ipairs(play.pieces) do
		if play.state[index] == LANDED then
			play.state[index] = GONE
			play.display.drop(index)
			play.awake -= 1
		end
	end
	if play.settings.closes then
		play.phase = "closing"
		play.phaseTime = 0
		return "active"
	end
	play.phase = "live"
	return "dormant"
end

function After.begin(play)
	if play.settings.After == "Return" then
		return "returning"
	end
	if After.anyLanded(play) or not play.settings.closes then
		return "fading"
	end
	return "closing"
end

function After.close(play, dt)
	if play.phaseTime == 0 then
		for index, piece in ipairs(play.pieces) do
			if play.state[index] == GONE and not piece.retired then
				play.display.wake(index)
			end
		end
	end
	play.phaseTime += dt
	local progress = math.clamp(play.phaseTime / math.max(play.settings.AfterTime, TINY), 0, 1)
	local left = (1 - progress) * (1 - progress)
	local count = 0
	for index, piece in ipairs(play.pieces) do
		if play.state[index] == GONE and not piece.retired then
			local normal = UP
			if piece.strike then
				normal = piece.strike.normal
			end
			count += 1
			play.moveIndices[count] = index
			play.moveFrames[count] = piece.rest + normal * (-After.sinkDepth(piece.rest, piece.halfExt, normal) * left)
		end
	end
	play:_flush(Crack.returning(play, progress, count))
	if progress < 1 then
		return "active"
	end
	play:restore()
	return "done"
end

function After.back(play, dt)
	play.phaseTime += dt
	local progress = math.clamp(play.phaseTime / math.max(play.settings.AfterTime, TINY), 0, 1)
	local count = 0
	for index, piece in ipairs(play.pieces) do
		if play.state[index] == LANDED then
			local frame
			local track = play.track[index]
			local carried = 0
			if track then
				carried = track.times[#track.times]
			end
			if progress < RETURN_PATH_SHARE then
				local left = (play.landedAfter[index] + carried) * (1 - progress / RETURN_PATH_SHARE)
				if not track or left > carried then
					frame = Trajectory.evaluate(play.path[index], left - carried, play.gravity[index])
				else
					frame = Driven.poseAt(track, left)
				end
			else
				local start
				if track then
					start = track.frames[1]
				else
					start = Trajectory.evaluate(play.path[index], 0, play.gravity[index])
				end
				frame = start:Lerp(piece.rest, (progress - RETURN_PATH_SHARE) / (1 - RETURN_PATH_SHARE))
			end
			count += 1
			play.moveIndices[count] = index
			play.moveFrames[count] = frame
		end
	end
	play:_flush(Crack.returning(play, progress, count))
	if progress < 1 then
		return "active"
	end
	if not play.placed then
		play:restore()
		return "done"
	end
	for index in ipairs(play.pieces) do
		if play.state[index] == LANDED then
			play.state[index] = RESTING
		end
	end
	play.cracked = {}
	play.crackFrame = {}
	play.track = {}
	play.phase = "live"
	play.phaseTime = 0
	play.idleFor = 0
	return "dormant"
end

return After
