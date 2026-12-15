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

local NestedEmit = require(script.Parent.NestedEmit)

return function(Particle)

function Particle:GetEmitData(item, emitCtx)
	local data = self:GetData(item)
	if not data or not emitCtx then return data end
	local overrides = emitCtx.Overrides
	if overrides then
		if overrides.LinkMode ~= nil then data.LinkMode = overrides.LinkMode end
		if overrides.EmitParent ~= nil then data.EmitParent = overrides.EmitParent end
	end
	local copy = NestedEmit.copyOf(data.EmitParent, emitCtx)
	if copy then
		data.EmitParent = copy
		data.EmitIntoCopy = true
	end
	return data
end

end
