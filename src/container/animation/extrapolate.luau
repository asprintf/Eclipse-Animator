-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

return function(animation: table, currentDelta: number)
	local lastFrame = animation[#animation]
	local lastFrameTime = lastFrame.Time
	local lengh, lastIndex = lastFrame["Time"], #animation
	local start, endValue = animation[1], lastFrame
	for i, v in animation do
		local time = v.Time
		if currentDelta == time or i == lastIndex then
			start, endValue = v, v
			break
		end

		if currentDelta > time then
			if i + 1 == lastFrame then
				start, endValue = v, v
				break
			end

			if animation[i + 1].Time > currentDelta then
				start, endValue = v, animation[i + 1]
				break
			else
				continue
			end
		end
	end

	return start, endValue
end
