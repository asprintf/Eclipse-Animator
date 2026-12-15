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

local RunService = game:GetService("RunService")

local Apply = {}

local sumX, sumY, sumZ = 0, 0, 0
local rotX, rotY, rotZ = 0, 0, 0
local prevApplied = CFrame.identity
local hasApplied = false
local appliedCam = nil
local baseFrame, baseFocus
local lastFrame, lastFocus

function Apply.accumulate(dx, dy, dz, rx, ry, rz)
	sumX += dx; sumY += dy; sumZ += dz
	rotX += rx; rotY += ry; rotZ += rz
end

local function unshake(value, last, base)
	if value == last then
		return base
	end
	if value.Rotation == last.Rotation then
		return base + (value.Position - last.Position)
	end
	return nil
end

local function moveCamera(cam, offset)
	local frame = cam.CFrame
	local focus = not RunService:IsRunning() and cam.Focus
	if hasApplied and appliedCam == cam then
		baseFrame = unshake(frame, lastFrame, baseFrame) or frame * prevApplied:Inverse()
		if focus then
			baseFocus = lastFocus and unshake(focus, lastFocus, baseFocus)
				or baseFrame * frame:ToObjectSpace(focus)
		end
	else
		baseFrame, baseFocus = frame, focus
	end

	local target = offset and baseFrame * offset or baseFrame
	if focus then
		cam.Focus = offset and target * baseFrame:ToObjectSpace(baseFocus) or baseFocus
	end
	cam.CFrame = target
	lastFrame = cam.CFrame
	lastFocus = focus and cam.Focus
end

local function clearState()
	sumX, sumY, sumZ, rotX, rotY, rotZ = 0, 0, 0, 0, 0, 0
	prevApplied = CFrame.identity
	hasApplied = false
	appliedCam = nil
	baseFrame, baseFocus, lastFrame, lastFocus = nil, nil, nil, nil
end

local function restore()
	if hasApplied and appliedCam and appliedCam.Parent then
		pcall(moveCamera, appliedCam)
	end
	hasApplied = false
end

function Apply.applyFrame()
	local active = sumX ~= 0 or sumY ~= 0 or sumZ ~= 0 or rotX ~= 0 or rotY ~= 0 or rotZ ~= 0
	if not hasApplied and not active then return end
	local cam = workspace.CurrentCamera
	if appliedCam ~= cam or not active then
		restore()
	end
	if not cam or not active then
		clearState()
		return
	end
	local newOffset = CFrame.new(sumX, sumY, sumZ) * CFrame.fromOrientation(rotX, rotY, rotZ)
	moveCamera(cam, newOffset)
	prevApplied = newOffset
	hasApplied = true
	appliedCam = cam
	sumX, sumY, sumZ, rotX, rotY, rotZ = 0, 0, 0, 0, 0, 0
end

function Apply.reset()
	restore()
	clearState()
end

return Apply
