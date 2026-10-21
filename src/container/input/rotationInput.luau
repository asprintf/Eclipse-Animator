-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local rotationInput = {}
local centerRadius = 6

function rotationInput.begin(center, mouse)
	local vector = mouse - center
	return {
		center = center,
		mouse = mouse,
		vector = vector.Magnitude > centerRadius and vector or nil,
		angle = 0,
	}
end

function rotationInput.advance(state, mouse)
	if mouse == state.mouse then
		return state.angle, false
	end

	state.mouse = mouse
	local vector = mouse - state.center
	if vector.Magnitude <= centerRadius then
		state.vector = nil
		return state.angle, false
	end

	local previous = state.vector
	state.vector = vector
	if not previous then
		return state.angle, false
	end

	local segment = vector - previous
	local distanceSquared = segment:Dot(segment)
	if distanceSquared > 0 then
		local alpha = math.clamp(-previous:Dot(segment) / distanceSquared, 0, 1)
		if (previous + segment * alpha).Magnitude <= centerRadius then
			return state.angle, false
		end
	end

	local angle = math.atan2(previous.X * vector.Y - previous.Y * vector.X, previous:Dot(vector))
	state.angle += angle
	return state.angle, angle ~= 0
end

return rotationInput
