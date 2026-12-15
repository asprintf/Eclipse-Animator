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

local Momentum = {}

local ZERO = Vector3.new(0, 0, 0)
local TINY = 1e-6
local PAST = 1e-6

function Momentum.of(particle, pData, now)
	local visual = pData.VisualPart
	local shown = visual.CFrame
	local keyframeSeconds = pData.LifeTime / math.max(pData.TotalKeyFrames, 1)
	local velocity = ZERO

	local step = pData.CurrentStep
	particle:UpdatePart(pData, keyframeSeconds, now)
	local timescale = (pData._lastEffectiveDt or 0) / keyframeSeconds
	if math.abs(timescale) > TINY then
		local from = visual.CFrame.Position
		if pData.CurrentStep == step then
			from = (pData._postUpdateCF or shown).Position
		end
		local direction = math.sign(timescale)
		step = pData.CurrentStep
		pData._effectiveElapsed = step * keyframeSeconds
		pData.AccumulatedDT = 0
		local wanted = direction * keyframeSeconds * (1 + direction * PAST)
		particle:UpdatePart(pData, wanted / timescale, now)
		local took = pData._lastEffectiveDt or 0
		if pData.CurrentStep ~= step and math.abs(took) > TINY then
			velocity = (visual.CFrame.Position - from) * (timescale / took)
		end
	end
	visual.CFrame = shown
	return velocity
end

return Momentum
