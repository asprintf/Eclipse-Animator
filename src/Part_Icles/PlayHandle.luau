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

local PlayHandle = {}

local Methods = {}

function Methods:Disable()
	local engine = self.engine
	if engine._inStep then
		engine._afterStep = engine._afterStep or {}
		table.insert(engine._afterStep, function() self:Disable() end)
		return
	end
	local token = self.token
	token.Alive = false
	for _, loopTask in ipairs(token.Loops) do pcall(task.cancel, loopTask) end
	token.Loops = {}

	local active = engine.ActiveEmits
	for idx = #active, 1, -1 do
		local pData = active[idx]
		if pData and pData._playToken == token then
			if pData.VisualPart and pData.VisualPart.Parent then
				engine:_releaseOrDestroy(pData, pData.VisualPart)
			end
			engine:_reclaimPData(pData)
			if active[idx] == pData then
				local n = #active
				if idx < n then active[idx] = active[n] end
				active[n] = nil
			end
		end
	end

	engine:_endReacted(nil, token)

	for _, clone in ipairs(token.Clones) do
		if clone and clone.Parent then pcall(function() clone:Destroy() end) end
	end
	token.Clones = {}
end

function Methods:SoftDisable()
	local token = self.token
	token.Alive = false
	for _, loopTask in ipairs(token.Loops) do pcall(task.cancel, loopTask) end
	token.Loops = {}
end

function Methods:SetTimescale(scale, duration, permanent)
	if typeof(scale) ~= "number" then return end
	local engine = self.engine
	local token = self.token
	local until_
	if permanent == true then
		until_ = math.huge
	elseif typeof(duration) == "number" and duration > 0 then
		until_ = os.clock() + duration
	else
		token.TsOverride = nil
		token.TsUntil = nil
		until_ = nil
	end
	token.TsOverride = until_ ~= nil and scale or nil
	token.TsUntil = until_
	local active = engine.ActiveEmits
	for i = 1, #active do
		local pData = active[i]
		if pData and pData._playToken == token then
			pData._tsOverride = token.TsOverride
			pData._tsOverrideUntil = until_
		end
	end
end

function Methods:GetParticles()
	local out = {}
	local active = self.engine.ActiveEmits
	for i = 1, #active do
		local pData = active[i]
		if pData and pData._playToken == self.token and pData.VisualPart then
			out[#out + 1] = pData.VisualPart
		end
	end
	return out
end

function Methods:GetPDatas()
	local out = {}
	local active = self.engine.ActiveEmits
	for i = 1, #active do
		local pData = active[i]
		if pData and pData._playToken == self.token then
			out[#out + 1] = pData
		end
	end
	return out
end

function Methods:IsAlive()
	local active = self.engine.ActiveEmits
	for i = 1, #active do
		if active[i] and active[i]._playToken == self.token then return true end
	end
	for _, loopTask in ipairs(self.token.Loops) do
		if coroutine.status(loopTask) ~= "dead" then return true end
	end
	return false
end

function Methods:Wait()
	local start = os.clock()
	local duration = self.Duration
	while true do
		if duration ~= nil and os.clock() - start >= duration then break end
		if self.token.Alive == false and not Methods.IsAlive(self) then break end
		task.wait()
	end
	return os.clock() - start
end

local HandleMeta = {}
HandleMeta.__index = function(handle, key)
	if key == "Active" then return Methods.IsAlive(handle) end
	return Methods[key]
end

function PlayHandle.new(engine, token)
	return setmetatable({ engine = engine, token = token, Duration = token.Duration }, HandleMeta)
end

function PlayHandle.inert(engine)
	return PlayHandle.new(engine, { Alive = false, Loops = {}, Clones = {}, Duration = 0 })
end

return PlayHandle
