-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local solver = require("limbSolver")
local r6TorsoSolver = {}

function r6TorsoSolver.solve(base, height, spine, upper)
	local direction = upper.Position - spine.Position

	local reference = upper.Rotation
	local rotation = direction.Magnitude > 1e-6
			and solver.rotationBetween(reference.UpVector, direction)
		or CFrame.identity
	return CFrame.new(spine.Position) * rotation * reference * CFrame.new(0, height * 0.5, 0)
end

function r6TorsoSolver.controlFrame(base, height, spine, upper, kind)
	local torso = r6TorsoSolver.solve(base, height, spine, upper)
	if kind == "spine" then
		return torso
	end

	return torso * CFrame.new(0, height * 0.5 - 0.15, 0)
end

function r6TorsoSolver.controlValue(base, height, spine, upper, kind, value)
	local direction = kind == "spine" and upper.Position - value.Position
		or value.Position - spine.Position
	local up = direction.Magnitude > 1e-6 and direction.Unit or base.UpVector
	local position = kind == "spine" and value.Position - up * height * 0.5
		or value.Position + up * 0.15
	return CFrame.new(position) * (kind == "spine" and spine.Rotation or upper.Rotation)
end

return r6TorsoSolver
