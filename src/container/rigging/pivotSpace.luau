-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local interp = require("interp")
local httpService = game:GetService("HttpService")

local pivotSpace = {}
local attribute = "EclipsePivot"
local sequenceAttribute = "EclipsePivots"
local cache = setmetatable({}, { __mode = "k" })
local preview, limbIk

local function shared(motor)
	if not preview then
		preview = require("rigPreview")
	end

	local original = preview.original(motor)
	return if typeof(original) == "Instance"
			and original ~= motor
			and original:IsA("Motor6D")
		then original
		else nil
end

function pivotSpace.get(motor)
	if typeof(motor) ~= "Instance" or not motor:IsA("Motor6D") then
		return nil
	end

	local source = shared(motor) or motor
	local value = source:GetAttribute(attribute)
	if typeof(value) ~= "Vector3" then
		return nil
	end

	return value
end

function pivotSpace.set(motor, value)
	if typeof(motor) ~= "Instance" or not motor:IsA("Motor6D") then
		return
	end

	if value and (value - motor.C1.Position).Magnitude < 1e-4 then
		value = nil
	end

	motor:SetAttribute(attribute, value)
	local original = shared(motor)
	if original then
		original:SetAttribute(attribute, value)
	end
end

function pivotSpace.world(motor)
	local pivot = pivotSpace.get(motor)
	if not pivot or not motor.Part1 then
		return nil
	end

	return motor.Part1.CFrame:PointToWorldSpace(pivot)
end

function pivotSpace.jointOffset(motor)
	local pivot = pivotSpace.get(motor)
	if not pivot then
		return nil
	end

	return motor.C1:PointToObjectSpace(pivot)
end

pivotSpace.ragdoll = {}

function pivotSpace.ragdoll.get(motor)
	if typeof(motor) ~= "Instance" or not motor:IsA("Motor6D") then
		return nil
	end
	local value = (shared(motor) or motor):GetAttribute("EclipseRagdollPivot")
	return typeof(value) == "Vector3" and value or nil
end

function pivotSpace.ragdoll.set(motor, value)
	if typeof(motor) ~= "Instance" or not motor:IsA("Motor6D") then
		return
	end
	motor:SetAttribute("EclipseRagdollPivot", value)
	local original = shared(motor)
	if original then
		original:SetAttribute("EclipseRagdollPivot", value)
	end
end

function pivotSpace.ragdoll.offset(motor)
	local value = pivotSpace.ragdoll.get(motor) or pivotSpace.get(motor)
	return value and CFrame.new(value) * motor.C1.Rotation or motor.C1
end

local function rigMotors(rig)
	local map = {}
	for _, item in require("rigTraversal").descendants(rig) do
		if item:IsA("Motor6D") and item.Part0 and item.Part1 then
			local key = item.Part0.Name .. "/" .. item.Part1.Name
			map[key] = if map[key] == nil then item else false
		end
	end

	return map
end

function pivotSpace.write(sequence, rig)
	if not sequence or not rig then
		return
	end

	local ragdoll = {}
	for key, motor in rigMotors(rig) do
		local value = motor and pivotSpace.ragdoll.get(motor)
		if value then
			ragdoll[key] = { value.X, value.Y, value.Z }
		end
	end
	sequence:SetAttribute(
		"EclipseRagdollPivots",
		next(ragdoll) and httpService:JSONEncode(ragdoll) or nil
	)
	local saved = {}
	local any = false
	for key, motor in rigMotors(rig) do
		local value = motor and pivotSpace.get(motor)
		if value then
			saved[key] = { value.X, value.Y, value.Z }
			any = true
		end
	end

	sequence:SetAttribute(sequenceAttribute, if any then httpService:JSONEncode(saved) else nil)
end

function pivotSpace.read(sequence, rig)
	if sequence and rig then
		local encoded = sequence:GetAttribute("EclipseRagdollPivots")
		local ok, data = pcall(httpService.JSONDecode, httpService, encoded or "{}")
		if ok and type(data) == "table" then
			for key, motor in rigMotors(rig) do
				if motor then
					local value = data[key]
					local valid = type(value) == "table" and #value == 3
					if valid then
						for _, n in value do
							valid = valid
								and type(n) == "number"
								and n == n
								and math.abs(n) < math.huge
						end
					end
					pivotSpace.ragdoll.set(
						motor,
						valid and Vector3.new(value[1], value[2], value[3]) or nil
					)
				end
			end
		end
	end
	local encoded = sequence and rig and sequence:GetAttribute(sequenceAttribute)
	if type(encoded) ~= "string" then
		return false
	end

	local ok, saved = pcall(httpService.JSONDecode, httpService, encoded)
	if not ok or type(saved) ~= "table" then
		return false
	end

	for key, motor in rigMotors(rig) do
		if not motor then
			continue
		end

		local value = saved[key]
		pivotSpace.set(
			motor,
			if type(value) == "table" and #value == 3
				then Vector3.new(value[1], value[2], value[3])
				else nil
		)
	end

	return true
end

function pivotSpace.blocked(motor, time)
	if not limbIk then
		limbIk = require("limbIk")
	end

	local ok, driven = pcall(limbIk.isDriven, motor, time)
	return ok and driven == true
end

function pivotSpace.rotate(motor, c0, rotation)
	local offset = pivotSpace.jointOffset(motor)
	if not offset then
		return c0 * rotation
	end

	return c0 * CFrame.new(offset) * rotation * CFrame.new(-offset)
end

local function proxies(bucket, field, offset)
	local entry = cache[bucket]
	if not entry or entry.field ~= field or entry.offset ~= offset then
		entry = { field = field, offset = offset, keys = {} }
		cache[bucket] = entry
	end

	local shifted = CFrame.new(offset)
	local view, seen = {}, {}
	for index, key in bucket do
		if type(key) ~= "table" then
			continue
		end

		local proxy = entry.keys[key]
		local value = key[field]
		if not proxy or proxy.source ~= value then
			proxy = {
				source = value,
				view = setmetatable({ [field] = value and value * shifted }, { __index = key }),
			}
			entry.keys[key] = proxy
		end

		seen[key] = proxy.view
		view[index] = proxy.view
	end

	return view, seen
end

function pivotSpace.skip(previous, following)
	return previous.IK
		or following.IK
		or previous.HS
		or following.HS
		or previous.BlenderCurve
		or following.BlenderCurve
end

function pivotSpace.correct(bucket, previous, following, alpha, field, loopEndTime, offset, base)
	if not offset or not base or not previous or not following or previous == following then
		return base
	end

	if not previous[field] or not following[field] or pivotSpace.skip(previous, following) then
		return base
	end

	local view, seen = proxies(bucket or { [1] = previous, [2] = following }, field, offset)
	local a = seen[previous]
		or setmetatable({ [field] = previous[field] * CFrame.new(offset) }, { __index = previous })
	local b = seen[following]
		or setmetatable(
			{ [field] = following[field] * CFrame.new(offset) },
			{ __index = following }
		)
	local pivoted = interp.cframe(view, a, b, alpha, field, loopEndTime)
	if not pivoted then
		return base
	end

	return CFrame.new(pivoted.Position - base:VectorToWorldSpace(offset)) * base.Rotation
end

return pivotSpace
