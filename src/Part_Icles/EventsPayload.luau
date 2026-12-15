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

local EventsPayload = {}

function EventsPayload.build(pData, eventName, emitCtx, cf)
	local pos = cf and cf.Position or nil
	local now = os.clock()
	local elapsed = pData.StartTime and math.max(0, now - pData.StartTime) or 0
	local lifeTime = pData.LifeTime or 0
	local lifeProgress = (lifeTime > 0) and math.min(1, elapsed / lifeTime) or 0
	local timeRemaining = math.max(0, lifeTime - elapsed)
	local speedMult = pData.SpeedMultiplier or 1
	local p = {
		SourceItem      = pData._sourceItem,
		Source          = pData._sourceItem,
		Particle        = pData.VisualPart,
		RenderTemplate  = pData.VisualPart,
		WorldCFrame     = cf,
		WorldPosition   = pos,
		LifeProgress    = lifeProgress,
		TimeRemaining   = timeRemaining,
		StartTime       = pData.StartTime,
		LifeTime        = lifeTime,
		SpeedMultiplier = speedMult,
		ChainDepth      = pData.EventChainCtx and pData.EventChainCtx.Depth or 0,
		EmitCount       = emitCtx and emitCtx.EmitCount,
		_eventName      = eventName,
	}
	if eventName == "OnEmit" then
		p.EmitPosition = pos
		p.EmitIndex = emitCtx and emitCtx.EmitIndex
	elseif eventName == "OnDeath" then
		p.DeathPosition = pos
		if pData.StartTime then
			p.Age = math.max(0, now - pData.StartTime)
		else
			p.Age = pData.LifeTime
		end
	elseif eventName == "OnDestruction" then
		p.DeathPosition = pos
		if pData._lingerStartTime then
			p.LingerElapsed = math.max(0, now - pData._lingerStartTime)
		else
			p.LingerElapsed = 0
		end
	end
	return p
end

return EventsPayload
