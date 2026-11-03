-- riftkuro & seven (from the VFX plugin Arc)
local configuration = require(script.Parent.Parent.Utility.configuration)

local sequenceTools = {}

sequenceTools.minimumGap = 0.001
sequenceTools.clipboard = {}

function sequenceTools.getLimit(): number
	return configuration.Create.maxSequencePoints
end

function sequenceTools.toPoints(sequence: NumberSequence)
	local points = {}

	for _, keypoint in sequence.Keypoints do
		table.insert(points, { time = keypoint.Time, value = keypoint.Value, envelope = keypoint.Envelope })
	end

	return points
end

function sequenceTools.normalizeTimes(points)
	table.sort(points, function(a, b)
		return a.time < b.time
	end)

	while #points > sequenceTools.getLimit() do
		table.remove(points, #points - 1)
	end

	local count = #points

	points[1].time = 0
	points[count].time = 1

	for index = 2, count - 1 do
		local minimum = points[index - 1].time + sequenceTools.minimumGap
		local maximum = 1 - (count - index) * sequenceTools.minimumGap

		points[index].time = math.clamp(points[index].time, minimum, maximum)
	end

	return points
end

function sequenceTools.fromPoints(points): NumberSequence
	local copy = {}

	for _, point in points do
		table.insert(copy, { time = point.time, value = point.value, envelope = point.envelope or 0 })
	end

	if #copy == 0 then
		return NumberSequence.new(0)
	elseif #copy == 1 then
		return NumberSequence.new(math.max(copy[1].value, 0))
	end

	sequenceTools.normalizeTimes(copy)

	local keypoints = {}

	for _, point in copy do
		table.insert(keypoints, NumberSequenceKeypoint.new(point.time, point.value, math.max(point.envelope, 0)))
	end

	return NumberSequence.new(keypoints)
end

function sequenceTools.toColorPoints(sequence: ColorSequence)
	local points = {}

	for _, keypoint in sequence.Keypoints do
		table.insert(points, { time = keypoint.Time, color = keypoint.Value })
	end

	return points
end

function sequenceTools.fromColorPoints(points): ColorSequence
	local copy = {}

	for _, point in points do
		table.insert(copy, { time = point.time, color = point.color })
	end

	if #copy == 0 then
		return ColorSequence.new(Color3.new(1, 1, 1))
	elseif #copy == 1 then
		return ColorSequence.new(copy[1].color)
	end

	sequenceTools.normalizeTimes(copy)

	local keypoints = {}

	for _, point in copy do
		table.insert(keypoints, ColorSequenceKeypoint.new(point.time, point.color))
	end

	return ColorSequence.new(keypoints)
end

function sequenceTools.evaluate(sequence: NumberSequence, time: number): number
	local keypoints = sequence.Keypoints

	if time <= keypoints[1].Time then
		return keypoints[1].Value
	end

	for index = 2, #keypoints do
		local current = keypoints[index]

		if time <= current.Time then
			local previous = keypoints[index - 1]
			local span = current.Time - previous.Time
			local alpha = if span > 0 then (time - previous.Time) / span else 1

			return previous.Value + (current.Value - previous.Value) * alpha
		end
	end

	return keypoints[#keypoints].Value
end

function sequenceTools.evaluateColor(sequence: ColorSequence, time: number): Color3
	local keypoints = sequence.Keypoints

	if time <= keypoints[1].Time then
		return keypoints[1].Value
	end

	for index = 2, #keypoints do
		local current = keypoints[index]

		if time <= current.Time then
			local previous = keypoints[index - 1]
			local span = current.Time - previous.Time
			local alpha = if span > 0 then (time - previous.Time) / span else 1

			return previous.Value:Lerp(current.Value, alpha)
		end
	end

	return keypoints[#keypoints].Value
end

function sequenceTools.getPeak(sequence: NumberSequence): number
	local peak = 0

	for _, keypoint in sequence.Keypoints do
		peak = math.max(peak, keypoint.Value + keypoint.Envelope)
	end

	return peak
end

function sequenceTools.flip(sequence: NumberSequence): NumberSequence
	local points = sequenceTools.toPoints(sequence)

	for _, point in points do
		point.time = 1 - point.time
	end

	return sequenceTools.fromPoints(points)
end

function sequenceTools.invert(sequence: NumberSequence, maximum: number): NumberSequence
	local points = sequenceTools.toPoints(sequence)

	for _, point in points do
		point.value = math.max(maximum - point.value, 0)
	end

	return sequenceTools.fromPoints(points)
end

function sequenceTools.scale(sequence: NumberSequence, factor: number): NumberSequence
	local points = sequenceTools.toPoints(sequence)

	for _, point in points do
		point.value *= factor
		point.envelope *= math.abs(factor)
	end

	return sequenceTools.fromPoints(points)
end

function sequenceTools.smooth(sequence: NumberSequence): NumberSequence
	local source = sequenceTools.toPoints(sequence)
	local limit = sequenceTools.getLimit()
	local segments = #source - 1
	local samples = math.min(configuration.Create.Sequences.smoothSamples, math.floor((limit - #source) / math.max(segments, 1)))

	if samples < 1 then
		return sequence
	end

	local points = {}

	for index = 1, segments do
		local from = source[index]
		local to = source[index + 1]

		table.insert(points, from)

		for sample = 1, samples do
			local alpha = sample / (samples + 1)
			local eased = alpha * alpha * (3 - 2 * alpha)

			table.insert(points, {
				time = from.time + (to.time - from.time) * alpha,
				value = from.value + (to.value - from.value) * eased,
				envelope = from.envelope + (to.envelope - from.envelope) * eased,
			})
		end
	end

	table.insert(points, source[#source])

	return sequenceTools.fromPoints(points)
end

function sequenceTools.simplify(sequence: NumberSequence, maximum: number): NumberSequence
	local points = sequenceTools.toPoints(sequence)
	local tolerance = configuration.Create.Sequences.simplifyTolerance * math.max(maximum, 0.001)
	local changed = true

	while changed and #points > 2 do
		changed = false

		for index = 2, #points - 1 do
			local previous = points[index - 1]
			local current = points[index]
			local following = points[index + 1]
			local span = following.time - previous.time
			local alpha = if span > 0 then (current.time - previous.time) / span else 0
			local expected = previous.value + (following.value - previous.value) * alpha

			if math.abs(expected - current.value) <= tolerance then
				table.remove(points, index)
				changed = true
				break
			end
		end
	end

	return sequenceTools.fromPoints(points)
end

function sequenceTools.fromPreset(preset, maximum: number): NumberSequence
	local points = {}

	for _, point in preset.points do
		table.insert(points, { time = point[1], value = point[2] * maximum, envelope = 0 })
	end

	return sequenceTools.fromPoints(points)
end

function sequenceTools.gradientFromPreset(preset): ColorSequence
	local points = {}

	for _, point in preset.points do
		table.insert(points, { time = point[1], color = point[2] })
	end

	return sequenceTools.fromColorPoints(points)
end

function sequenceTools.flipColor(sequence: ColorSequence): ColorSequence
	local points = sequenceTools.toColorPoints(sequence)

	for _, point in points do
		point.time = 1 - point.time
	end

	return sequenceTools.fromColorPoints(points)
end

function sequenceTools.spreadColor(sequence: ColorSequence): ColorSequence
	local points = sequenceTools.toColorPoints(sequence)
	local count = #points

	for index, point in points do
		point.time = (index - 1) / math.max(count - 1, 1)
	end

	return sequenceTools.fromColorPoints(points)
end

function sequenceTools.mapColors(sequence: ColorSequence, transform: (Color3) -> Color3): ColorSequence
	local points = sequenceTools.toColorPoints(sequence)

	for _, point in points do
		point.color = transform(point.color)
	end

	return sequenceTools.fromColorPoints(points)
end

function sequenceTools.copy(value)
	sequenceTools.clipboard[typeof(value)] = value
end

function sequenceTools.paste(kind: string)
	return sequenceTools.clipboard[kind]
end

return sequenceTools
