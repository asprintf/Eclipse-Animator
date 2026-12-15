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

local Sides = {}

Sides.CHOICES = { "Auto", "Off", "X", "Y", "Z" }

local MIRRORS = {
	X = CFrame.new(0, 0, 0, -1, 0, 0, 0, 1, 0, 0, 0, 1),
	Y = CFrame.new(0, 0, 0, 1, 0, 0, 0, -1, 0, 0, 0, 1),
	Z = CFrame.new(0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, -1),
}
local FLAT = 0.1

function Sides.axis(choice, size)
	if MIRRORS[choice] then
		return choice
	end
	if choice ~= "Auto" then
		return nil
	end
	local longest = math.max(size.X, size.Y, size.Z)
	local thinnest, axis = size.X, "X"
	if size.Y < thinnest then
		thinnest, axis = size.Y, "Y"
	end
	if size.Z < thinnest then
		thinnest, axis = size.Z, "Z"
	end
	if thinnest <= longest * FLAT then
		return axis
	end
	return "X"
end

function Sides.wanted(part)
	return part:IsA("MeshPart") and part.DoubleSided
end

function Sides.twin(shape, axis)
	local mirror = MIRRORS[axis]
	local twin = Instance.fromExisting(shape)
	twin.Name = "OtherSide"
	twin.Archivable = false
	twin.DoubleSided = false
	twin.CFrame = shape.CFrame * mirror
	return twin, mirror
end

return Sides
