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

local Container = {}

Container.MODES = { "Absolute", "Relative", "Relative Lifetime", "Relative Span" }

Container.COLOR_MODES = { "Recolor", "Colorize", "Shift", "Tint" }

Container.APPLY_KINDS = { "Emitter", "Mesh", "Beam", "Trail", "Reactor", "Part", "Effect" }
Container.SKIP_ROWS = {
	DriveRate = { "DriveRate" },
	DriveScale = { "DriveScale" },
	DriveTimescale = { "DriveTimescale" },
	DriveBrightness = { "DriveBrightness" },
	DriveSpread = { "DriveSpreadX", "DriveSpreadY" },
	DriveLightInfluence = { "DriveLightInfluence" },
	DriveLightEmission = { "DriveLightEmission" },
	DriveColor = { "DriveColor" },
	DriveTransparency = { "DriveTransparency" },
}

Container.DRIVE_GRAPHS = {
	DriveRate = "multiply",
	DriveScale = "multiply",
	DriveTimescale = "multiply",
	DriveBrightness = "multiply",
	DriveSpreadX = "add",
	DriveSpreadY = "add",
	DriveLightInfluence = "add",
	DriveLightEmission = "add",
	DriveTransparency = "fade",
}

Container.ContainerProperties = {
	Mode     = { type = "string", default = "Absolute" },
	Lifetime = { type = "NumberRange", default = NumberRange.new(1), nonNegative = true },
	Rate     = { type = "number",  default = 2 },
	Enabled  = { type = "boolean", default = false },

	DriveRate       = { type = "NumberSequence", default = NumberSequence.new(1), nonNegative = true },
	DriveScale      = { type = "NumberSequence", default = NumberSequence.new(1), nonNegative = true },
	DriveTimescale  = { type = "NumberSequence", default = NumberSequence.new(1), nonNegative = true },
	DriveBrightness = { type = "NumberSequence", default = NumberSequence.new(1), nonNegative = true },
	DriveSpreadX        = { type = "NumberSequence", default = NumberSequence.new(0) },
	DriveSpreadY        = { type = "NumberSequence", default = NumberSequence.new(0) },
	DriveLightInfluence = { type = "NumberSequence", default = NumberSequence.new(0) },
	DriveLightEmission  = { type = "NumberSequence", default = NumberSequence.new(0) },

	DriveColor = { type = "ColorSequence", default = ColorSequence.new(Color3.new(1, 1, 1)) },
	ColorMode  = { type = "string", default = "Recolor" },
	DriveTransparency = { type = "NumberSequence", default = NumberSequence.new(0), nonNegative = true, optional = true },
}

Container.Types = {
	Container = {
		classCheck = function(item)
			return (item:IsA("BasePart") or item:IsA("Attachment")) and item:GetAttribute("IsContainer") == true
				and item:FindFirstChild("PartIcleProperties") ~= nil
		end,
		pDataType = "Container",
		uiSection = "Containers",
		properties = Container.ContainerProperties,

		resize = {},
		retime = {
			multiplyNumbers = { "Rate" },
			divideRanges = { "Lifetime" },
		},
		clipboard = {
			{name = "Emission", props = {"Rate", "Lifetime", "Mode", "EmitCount", "EmitDelay"}},
			{name = "Drive", props = {"DriveRate", "DriveScale", "DriveTimescale", "DriveBrightness", "DriveSpreadX", "DriveSpreadY", "DriveLightInfluence", "DriveLightEmission", "DriveColor", "ColorMode", "DriveTransparency"}},
		},
	},
}

return Container
