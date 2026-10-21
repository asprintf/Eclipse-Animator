-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local preferences = require("preferences")
local savedDefaults = require("savedDefaults")
local defaults = require("defaults")
local keyframeDefaults = {}

local fields = {
	"EasingStyle",
	"EasingDirection",
	"HandleType",
	"Overshoot",
	"Amplitude",
	"Period",
	"MoonEasing",
}

function keyframeDefaults.new(bucket, frame, options)
	local result = savedDefaults.get()
	local nearest, distance
	for at, key in bucket do
		if typeof(at) == "number" and (not distance or math.abs(at - frame) < distance) then
			nearest, distance = key, math.abs(at - frame)
		end
	end

	result.QuaternionInterpolationVersion = nearest and nearest.QuaternionInterpolationVersion or 2
	if
		not preferences.get("UsePreviousEasing")
		or typeof(options) == "table" and options.InheritEasing == false
	then
		return result
	end

	local previous, previousFrame
	for candidateFrame, key in bucket do
		if
			typeof(candidateFrame) == "number"
			and candidateFrame < frame
			and (not previousFrame or candidateFrame > previousFrame)
		then
			previous, previousFrame = key, candidateFrame
		end
	end

	if not previous then
		return result
	end

	for _, field in fields do
		result[field] = previous[field] or defaults[field]
	end

	result.BezierPoints = table.clone(previous.BezierPoints or defaults.BezierPoints)
	return result
end

return keyframeDefaults
