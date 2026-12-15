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

local LANDED = 2
local GONE = 3

local WoundBudget = {}
local methods = {}
WoundBudget.methods = methods

function WoundBudget.livePieces(wound)
	local pieces = 0
	for _, piece in ipairs(wound.play.pieces) do
		if not piece.retired then
			pieces += 1
		end
	end
	return pieces
end

local livePieces = WoundBudget.livePieces

function methods:_held()
	local pieces = 0
	for _, wound in ipairs(self.open) do
		if not wound.group.leaving then
			if wound.play then
				pieces += livePieces(wound)
			else
				pieces += wound.expected
			end
		end
	end
	return pieces
end

function methods:_send(group, after, time)
	group.sent = true
	for _, wound in ipairs(group.wounds) do
		local play = wound.play
		if play and play.phase == "live" then
			play.settings.After = after
			play.settings.AfterDelay = 0
			if time then
				play.settings.AfterTime = time
			end
		end
	end
end

local function beingCut(group)
	for _, wound in ipairs(group.wounds) do
		if not wound.play then
			return true
		end
	end
	return false
end

function methods:_sweep(extra)
	local over = self:_held() + extra - self.maxPieces
	for _, wound in ipairs(self.open) do
		local play = wound.play
		if play and play.phase == "live" then
			for index, piece in ipairs(play.pieces) do
				if over <= 0 then
					return
				end
				if piece.bit and not piece.retired and play.state[index] == LANDED then
					piece.retired = true
					play.state[index] = GONE
					play.display.drop(index)
					play.awake -= 1
					over -= 1
				end
			end
		end
	end
end

local function staying(self, spare)
	local pieces = 0
	for _, group in ipairs(self.groups) do
		if not group.leaving and (group == spare or beingCut(group)) then
			for _, wound in ipairs(group.wounds) do
				if wound.play then
					pieces += livePieces(wound)
				end
			end
		end
	end
	return pieces
end

function methods:_makeRoom(extra, spare)
	self:_sweep(extra)
	if staying(self, spare) + extra > self.maxPieces then
		return
	end
	local position = 1
	while position <= #self.groups and self:_held() + extra > self.maxPieces do
		local group = self.groups[position]
		if group == spare or group.leaving or beingCut(group) then
			position += 1
		else
			self:_leave(group)
			if self.groups[position] == group then
				position += 1
			end
		end
	end
end

function methods:_room(wound)
	local settings = wound.play.settings
	local live = livePieces(wound)
	local held = self:_held()
	settings.MaxPieces = live + math.max(self.maxPieces - held, 0)
	settings.MostPieces = live + math.max(self.maxPieces * Recut.PLATE_ROOM - held, 0)
end

return WoundBudget
