-- riftkuro & seven (from the VFX plugin Arc)
local httpService = game:GetService("HttpService")

local boltShape = {}
boltShape.__index = boltShape

boltShape.generatorAttribute = "ArcGenerator"
boltShape.generatorId = "Lightning"
boltShape.indexAttribute = "ArcSegment"
boltShape.mainName = "Bolt"
boltShape.branchName = "Branch"
boltShape.branchThickness = 0.5
boltShape.branchJitter = 0.6
boltShape.branchTaper = 0.3
boltShape.overlap = 0.5
boltShape.minimumSegments = 2
boltShape.maximumSegments = 64
boltShape.maximumBranches = 16
boltShape.minimumSize = 0.02
boltShape.forward = Vector3.new(0, 0, -1)

boltShape.defaults = {
	Length = 20,
	Segments = 12,
	Jitter = 2,
	Thickness = 0.4,
	Taper = 0.6,
	Branches = 3,
	BranchLength = 0.35,
	BranchAngle = 35,
	Seed = 1,
}

function boltShape.normalize(source: any)
	local params = {}
	local values = if typeof(source) == "table" then source else {}

	for name, default in boltShape.defaults do
		local value = values[name]

		params[name] = if typeof(value) == "number" and value == value then value else default
	end

	return params
end

function boltShape.decode(raw: any)
	if typeof(raw) ~= "string" then
		return nil
	end

	local success, data = pcall(function()
		return httpService:JSONDecode(raw)
	end)

	if not success or typeof(data) ~= "table" or data.id ~= boltShape.generatorId then
		return nil
	end

	return boltShape.normalize(data.p)
end

function boltShape.readParams(model: Instance)
	return boltShape.decode(model:GetAttribute(boltShape.generatorAttribute))
end

function boltShape.getSegmentCount(params): number
	return math.clamp(math.round(params.Segments), boltShape.minimumSegments, boltShape.maximumSegments)
end

function boltShape.getBranchCount(params): number
	return math.clamp(math.round(params.Branches), 0, boltShape.maximumBranches)
end

function boltShape.getBranchSegments(params): number
	return math.max(2, math.round(boltShape.getSegmentCount(params) / 3))
end

function boltShape.getPartCount(params): number
	return boltShape.getSegmentCount(params) + boltShape.getBranchCount(params) * boltShape.getBranchSegments(params)
end

function boltShape.jitter(random: Random, amount: number): number
	if amount <= 0 then
		return 0
	end

	return random:NextNumber(-amount, amount)
end

function boltShape.sampleOffsets(random: Random, count: number, amount: number, lockEnd: boolean)
	local offsets = {}

	for index = 0, count do
		if index == 0 or (lockEnd and index == count) then
			offsets[index + 1] = Vector3.zero
		else
			local x = boltShape.jitter(random, amount)
			local y = boltShape.jitter(random, amount)

			offsets[index + 1] = Vector3.new(x, y, 0)
		end
	end

	return offsets
end

function boltShape.sample(params, seed: number)
	local random = Random.new(math.floor(seed))
	local segments = boltShape.getSegmentCount(params)
	local branchSegments = boltShape.getBranchSegments(params)
	local spread = math.rad(params.BranchAngle)
	local sample = {
		main = boltShape.sampleOffsets(random, segments, params.Jitter, true),
		branches = {},
	}

	for _ = 1, boltShape.getBranchCount(params) do
		local index = random:NextInteger(2, math.max(segments, 2))
		local pitch = boltShape.jitter(random, spread)
		local yaw = boltShape.jitter(random, spread)
		local length = params.Length * params.BranchLength * random:NextNumber(0.5, 1)

		table.insert(sample.branches, {
			index = index,
			direction = CFrame.Angles(pitch, yaw, 0) * boltShape.forward,
			length = length,
			offsets = boltShape.sampleOffsets(random, branchSegments, params.Jitter * boltShape.branchJitter, false),
		})
	end

	return sample
end

function boltShape.aim(position: Vector3, direction: Vector3): CFrame
	local unit = if direction.Magnitude > 1e-4 then direction.Unit else Vector3.zAxis
	local up = if math.abs(unit.Y) > 0.99 then Vector3.xAxis else Vector3.yAxis

	return CFrame.lookAt(position, position + unit, up)
end

function boltShape.blend(base: Vector3, from: Vector3, to: Vector3, alpha: number, amount: number): Vector3
	return base:Lerp(from:Lerp(to, alpha), amount)
end

function boltShape.trace(basis: CFrame, length: number, base, from, to, alpha: number, amount: number)
	local count = #base - 1
	local points = {}

	for index = 0, count do
		local slot = index + 1
		local offset = boltShape.blend(base[slot], from[slot] or base[slot], to[slot] or base[slot], alpha, amount)

		points[slot] = basis * (Vector3.new(0, 0, -length * index / count) + offset)
	end

	return points
end

function boltShape.draw(segments, points, startThickness: number, endThickness: number, name: string, scale: number)
	local count = #points - 1
	local minimum = boltShape.minimumSize

	for index = 1, count do
		local from = points[index] * scale
		local to = points[index + 1] * scale
		local delta = to - from
		local thickness = (startThickness + (endThickness - startThickness) * ((index - 0.5) / count)) * scale

		table.insert(segments, {
			name = name,
			cframe = boltShape.aim((from + to) / 2, delta),
			size = Vector3.new(
				math.max(thickness, minimum),
				math.max(thickness, minimum),
				math.max(delta.Magnitude + thickness * boltShape.overlap, minimum)
			),
		})
	end
end

function boltShape.compose(params, base, from, to, alpha: number, amount: number, scale: number?)
	local factor = scale or 1
	local segmentCount = boltShape.getSegmentCount(params)
	local thickness = params.Thickness
	local tip = thickness * (1 - math.clamp(params.Taper, 0, 1))
	local segments = {}
	local main = boltShape.trace(CFrame.identity, params.Length, base.main, from.main, to.main, alpha, amount)

	boltShape.draw(segments, main, thickness, tip, boltShape.mainName, factor)

	for slot, branch in base.branches do
		local fromBranch = from.branches[slot] or branch
		local toBranch = to.branches[slot] or branch
		local fraction = (branch.index - 1) / segmentCount
		local start = (thickness + (tip - thickness) * fraction) * boltShape.branchThickness
		local basis = boltShape.aim(main[branch.index], branch.direction)
		local points = boltShape.trace(basis, branch.length, branch.offsets, fromBranch.offsets, toBranch.offsets, alpha, amount)

		boltShape.draw(segments, points, start, start * boltShape.branchTaper, boltShape.branchName, factor)
	end

	return segments
end

function boltShape.rest(params, scale: number?)
	local base = boltShape.sample(params, params.Seed)

	return boltShape.compose(params, base, base, base, 0, 0, scale)
end

return boltShape
