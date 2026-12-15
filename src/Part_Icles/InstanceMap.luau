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

local InstanceMap = {}
InstanceMap.__index = InstanceMap

function InstanceMap.new()
	return setmetatable({ values = {}, watches = {} }, InstanceMap)
end

function InstanceMap:get(inst)
	return self.values[inst]
end

function InstanceMap:set(inst, value)
	if value == nil then
		local watch = self.watches[inst]
		if watch then
			watch:Disconnect()
		end
		self.values[inst] = nil
		self.watches[inst] = nil
		return
	end
	self.values[inst] = value
	if not self.watches[inst] then
		self.watches[inst] = inst.Destroying:Connect(function()
			self:set(inst, nil)
		end)
	end
end

function InstanceMap:clear()
	for _, watch in pairs(self.watches) do
		watch:Disconnect()
	end
	table.clear(self.values)
	table.clear(self.watches)
end

return InstanceMap
