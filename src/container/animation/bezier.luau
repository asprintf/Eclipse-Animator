--!native
-- riftkuro

local bezier = {}

function bezier.cubic(a, b, c, d, fraction)
	local ab, bc, cd = a + (b - a) * fraction, b + (c - b) * fraction, c + (d - c) * fraction
	local first, second = ab + (bc - ab) * fraction, bc + (cd - bc) * fraction
	return first + (second - first) * fraction
end

function bezier.parameter(position, first, second)
	if position <= 0 then return 0 end
	if position >= 1 then return 1 end
	first, second = math.clamp(first, 0, 1), math.clamp(second, 0, 1)
	if math.abs(first - 1 / 3) + math.abs(second - 2 / 3) < 1e-9 then return position end
	local lower, upper = 0, 1
	local lowerValue, upperValue = -position, 1 - position
	local previousLower
	for _ = 1, 32 do
		local fraction = (lower * upperValue - upper * lowerValue) / (upperValue - lowerValue)
		if fraction <= lower or fraction >= upper then fraction = (lower + upper) / 2 end
		local error = bezier.cubic(0, first, second, 1, fraction) - position
		if math.abs(error) < 1e-9 then return fraction end
		if error < 0 then
			lower, lowerValue = fraction, error
			if previousLower == true then upperValue *= 0.5 end
			previousLower = true
		else
			upper, upperValue = fraction, error
			if previousLower == false then lowerValue *= 0.5 end
			previousLower = false
		end
	end
	return (lower + upper) / 2
end

function bezier.lengths(previousTime, time, nextTime, _mode)
	local before = previousTime and time - previousTime or nextTime and nextTime - time or 1
	local after = nextTime and nextTime - time or before
	return math.max(0, before) / 3, math.max(0, after) / 3
end

function bezier.handles(previous, value, following, previousTime, time, nextTime, leftLength, rightLength, mode)
	local before = previousTime and time - previousTime or 0
	local after = nextTime and nextTime - time or 0
	local incoming = before > 0 and (value - previous) / before or nil
	local outgoing = after > 0 and (following - value) / after or nil
	if mode == "Vector" then
		return value - (incoming or outgoing or 0) * leftLength, value + (outgoing or incoming or 0) * rightLength
	end
	local slope = 0
	if incoming and outgoing then
		slope = (following - previous) / (nextTime - previousTime)
		if mode == "AutoClamped" then
			if incoming * outgoing <= 0 then
				slope = 0
			else
				slope = math.sign(slope) * math.min(math.abs(slope), 3 * math.abs(incoming), 3 * math.abs(outgoing))
			end
		end
	end

	return value - slope * leftLength, value + slope * rightLength
end

return bezier
