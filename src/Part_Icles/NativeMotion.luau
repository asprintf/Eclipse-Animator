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

local NativeMotion = {}

local LN2 = math.log(2)
local NO_DRAG = 1e-6

function NativeMotion.shares(drag, t)
	local k = LN2 * drag
	if math.abs(k * t) < NO_DRAG then
		return t, t * t / 2
	end
	local velocityShare = (1 - math.exp(-k * t)) / k
	return velocityShare, (t - velocityShare) / k
end

return NativeMotion
