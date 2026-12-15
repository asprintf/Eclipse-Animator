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

local Graph = require(script.Parent.Graph)

local TrailGraphBlender = {}

function TrailGraphBlender.CollectStates(graphBlender)
	local widthStates, transStates, colorStates = {}, {}, {}
	if not graphBlender then return widthStates, transStates, colorStates end

	for _, child in pairs(graphBlender:GetChildren()) do
		if not child:IsA("Configuration") then continue end
		local time = child:GetAttribute("Time")
		if time == nil then
			local num = tonumber(string.match(child.Name, "%d+"))
			time = num and (num - 1) or 0
		end
		local transition = child:GetAttribute("Transition")
		if typeof(transition) ~= "NumberSequence" then transition = nil end
		local width = child:GetAttribute("Width")
		if width and typeof(width) == "NumberSequence" then
			table.insert(widthStates, {Time = time, Graph = width, Transition = transition})
		end
		local trans = child:GetAttribute("Transparency")
		if trans and typeof(trans) == "NumberSequence" then
			table.insert(transStates, {Time = time, Graph = trans, Transition = transition})
		end
		local color = child:GetAttribute("Color")
		if color and typeof(color) == "ColorSequence" then
			table.insert(colorStates, {Time = time, Graph = color, Transition = transition})
		end
	end

	for _, states in ipairs({widthStates, transStates, colorStates}) do
		table.sort(states, function(a, b) return a.Time < b.Time end)
		if #states > 1 and states[#states].Time > 1 then
			local maxTime = states[#states].Time
			if maxTime > 0 then for _, s in ipairs(states) do s.Time = s.Time / maxTime end end
		end
	end

	return widthStates, transStates, colorStates
end

TrailGraphBlender.PrecomputeMergedTimes = Graph.PrecomputeMergedTimes
TrailGraphBlender.PrecomputeMergedColorTimes = Graph.PrecomputeMergedColorTimes
TrailGraphBlender.LerpGraphFast = Graph.LerpGraphFast
TrailGraphBlender.LerpColorGraphFast = Graph.LerpColorGraphFast

return TrailGraphBlender
