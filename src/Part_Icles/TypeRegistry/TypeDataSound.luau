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

local Sound = {}

Sound.SoundProperties = {
	Volume        = { type = "NumberSequence", default = NumberSequence.new(0.5), attrName = "SndVolume" },
	PlaybackSpeed = { type = "NumberSequence", default = NumberSequence.new(1),   attrName = "SndPlaybackSpeed" },
	Timescale     = { type = "NumberSequence", default = NumberSequence.new(1),   attrName = "SndTimescale" },

	Lifetime       = { type = "NumberRange", default = NumberRange.new(0), nonNegative = true },
	Rate           = { type = "number",      default = 10 },
	TotalKeyFrames = { type = "number",      default = 100 },
	Enabled        = { type = "boolean",     default = false },
	RollOffMin     = { type = "number",      default = 10,    nonNegative = true },
	RollOffMax     = { type = "number",      default = 10000, nonNegative = true },
	Looped         = { type = "boolean",     default = false },
	StartOffset    = { type = "number",      default = 0, nonNegative = true },
	Local2D        = { type = "boolean",     default = false },
}

Sound.Types = {
	Sound = {
		classCheck = function(item) return item:IsA("Sound") end,
		pDataType = "Sound",
		uiSection = "Sounds",
		properties = Sound.SoundProperties,

		resize = {
			scaleNumbers = { "RollOffMin", "RollOffMax" },
		},
		retime = {
			multiplyNumbers = { "Rate" },
			divideRanges = { "Lifetime" },
		},
		clipboard = {
			{name = "Emission", props = {"Rate", "Lifetime", "StartOffset", "Looped", "Local2D", "Timescale", "EmitCount", "EmitDelay", "EmitDuration"}},
			{name = "Sound", props = {"Volume", "PlaybackSpeed", "RollOffMin", "RollOffMax"}},
			{name = "Advanced", props = {"TotalKeyFrames"}},
			{name = "Events", props = {"OnEmit", "OnDeath", "OnDestruction"}},
		},
	},
}

return Sound
