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

local Display = require(script.Parent.Display)

local Owned = {}

function Owned.mark(pieces, owner)
	for _, piece in ipairs(pieces) do
		if not piece.shard and not piece.blockSize then
			piece.own = true
		end
		piece.fixed = nil
		piece.partStands = nil
		if owner.whole then
			piece.uncut = true
		end
	end
end

function Owned.adopt(entry, owner)
	entry.owner = owner
	owner.entry = entry
	local play = entry.play
	local pieces = play.pieces
	play.settings.Collapse = false
	local wholeCopy = #pieces == 1 and pieces[1].own == true and pieces[1].part == owner.copy
	if not wholeCopy then
		Display.quiet(owner.copy)
		local nested = owner.particle._nestedAlive
		if nested then
			nested[1] = false
		end
	end
	play:place()
	for index in ipairs(pieces) do
		play:_push(index, owner.velocity)
	end
	play.placed = false
end

function Owned.spent(entry)
	return entry.owner ~= nil and entry.play.awake <= 0
end

function Owned.gone(self, owner, natural)
	if not owner or owner.released then
		return
	end
	owner.released = true
	local listed = table.find(self._reacted, owner)
	if listed then
		table.remove(self._reacted, listed)
	end
	local particle = owner.particle
	local copy = owner.copy
	if natural then
		self:_fireOnDeath(particle)
		self:_fireOnDestruction(particle, copy)
	end
	self:_releaseOrDestroy(particle, copy)
	self:_reclaimPData(particle)
end

return Owned
