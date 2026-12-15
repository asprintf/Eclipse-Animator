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

local Fade = {}

local STEP = 1 / 256

Fade.KINDS = { "Emitter", "Mesh", "Beam", "Trail", "Part", "Effect" }

Fade.KIND_OF_TYPE = {
	Part = "Mesh",
	Beam = "Beam",
	TrailEmitter = "Trail",
	Highlight = "Effect",
	Lightning = "Effect",
	Rope = "Effect",
	Rocks = "Effect",
	Matte = "Effect",
	Distortion = "Effect",
	ImageLabel = "Effect",
	PointLight = "Effect",
}

function Fade.combine(first, second)
	return 1 - (1 - first) * (1 - second)
end

function Fade.number(own, fade)
	return 1 - (1 - own) * (1 - fade)
end

function Fade.light(brightness, fade)
	return brightness * (1 - fade)
end

function Fade.sequence(sequence, fade)
	local keep = 1 - fade
	local keypoints = {}
	for index, keypoint in ipairs(sequence.Keypoints) do
		keypoints[index] = NumberSequenceKeypoint.new(keypoint.Time, 1 - (1 - keypoint.Value) * keep, keypoint.Envelope * keep)
	end
	return NumberSequence.new(keypoints)
end

function Fade.moved(last, now)
	return last == nil or math.abs(now - last) > STEP or (now == 0) ~= (last == 0)
end

function Fade.of(record)
	return record and record.transparency or 0
end

function Fade.fading(record)
	return record ~= nil and record.play ~= nil and record.play._fades == true
end

return Fade
