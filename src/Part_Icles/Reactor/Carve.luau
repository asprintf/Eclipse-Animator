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

local GeometryService = game:GetService("GeometryService")
local Sites = require(script.Parent.Sites)
local Dice = require(script.Parent.Dice)
local Ribbon = require(script.Parent.Ribbon)

local SLIVER = 0.35
local BIT_SIZE = 3
local LEAST_BITS = 3
local MOST_BITS = 24
local INSET = 0.9

local Carve = {}

Carve.MOST_BITS = MOST_BITS

function Carve.key(part, bladeFrame, bladeSize, mode, count, seed, grid, grain)
	local shape = part.ClassName
	if part:IsA("MeshPart") then
		shape ..= part.MeshId
	elseif part:IsA("Part") then
		shape ..= part.Shape.Name
	elseif part:IsA("PartOperation") and not part.UsePartColor then
		shape ..= ":baked"
	end
	local size = part.Size
	local place = bladeFrame.Position
	local look = bladeFrame.LookVector
	local up = bladeFrame.UpVector
	return string.format("carve|%s|%.3f,%.3f,%.3f|%.2f,%.2f,%.2f|%.3f,%.3f,%.3f|%.3f,%.3f,%.3f|%.2f,%.2f,%.2f|%s|%d|%d|%s|%.2f",
		shape, size.X, size.Y, size.Z, place.X, place.Y, place.Z, look.X, look.Y, look.Z, up.X, up.Y, up.Z,
		bladeSize.X, bladeSize.Y, bladeSize.Z, mode, count, seed, tostring(grid == true), grain or 0)
end

local function sourceOf(job, frame)
	if job.template then
		return job.template, job.baked == true, false
	end
	if job.blockSize then
		local block = Instance.new("Part")
		block.Anchored = true
		block.Size = job.blockSize
		block.Color = Color3.new(1, 1, 1)
		block.CFrame = frame
		return block, false, true
	end
	local part = job.part
	if part:IsA("PartOperation") and not part.UsePartColor then
		return part, true, false
	end
	local copy = Instance.fromExisting(part)
	copy.Anchored = true
	copy.Color = Color3.new(1, 1, 1)
	copy.Archivable = true
	copy.CFrame = frame
	return copy, false, true
end

local function model(method, part, cutters, splitApart)
	local ok, results = pcall(function()
		return GeometryService[method](GeometryService, part, cutters, { SplitApart = splitApart })
	end)
	if ok and type(results) == "table" then
		return results
	end
	if not ok then
		return nil, tostring(results)
	end
	return nil
end

local function withoutSlivers(results)
	local kept = {}
	for _, result in ipairs(results) do
		local size = result.ExtentsSize
		if math.max(size.X, size.Y, size.Z) < SLIVER then
			result:Destroy()
		else
			table.insert(kept, result)
		end
	end
	return kept
end

local function sitesIn(template, count, random)
	local extents = template.ExtentsCFrame
	local size = template.ExtentsSize * INSET
	local points = table.create(count)
	for index = 1, count do
		points[index] = extents:PointToWorldSpace(Vector3.new((random() - 0.5) * size.X, (random() - 0.5) * size.Y, (random() - 0.5) * size.Z))
	end
	return points
end

local function ownSites(job, frame, random)
	local offsets
	if job.points then
		offsets = job.points
	elseif job.grid then
		offsets = Dice.centres(job.part.Size, job.count)
	else
		offsets = Sites.even(job.part.Size, job.count, random)
	end
	local points = table.create(#offsets)
	for index, offset in ipairs(offsets) do
		points[index] = frame:PointToWorldSpace(offset)
	end
	return points
end

local function sideOf(template, frame, slash)
	local middle = frame:PointToObjectSpace(template.ExtentsCFrame.Position)
	if (middle - slash.origin):Dot(slash.normal) >= 0 then
		return 1
	end
	return -1
end

local function cuttersOf(job, frame)
	local ribbon = job.ribbon
	local template = ribbon and Ribbon.cutter(ribbon)
	if template then
		local cutter = template:Clone()
		cutter.CFrame = frame * job.ribbonFrame * template.CFrame
		return { cutter }
	end
	local cutter = Instance.new("Part")
	cutter.Anchored = true
	cutter.Size = ribbon and ribbon.flat or job.bladeSize
	cutter.CFrame = frame * job.bladeFrame
	return { cutter }
end

local function destroyAll(instances)
	for _, instance in ipairs(instances) do
		instance:Destroy()
	end
end

function Carve.cut(job, fragment, shardOf)
	local frame = job.frame or job.part.CFrame
	local slash = job.slash
	local random = Sites.sequence(job.seed)
	local cutters = cuttersOf(job, frame)

	local source, baked, copied = sourceOf(job, frame)
	local sides, refusal = model("SubtractAsync", source, cutters, true)
	if not sides and copied and not job.blockSize then
		source:Destroy()
		source, baked, copied = job.part, true, false
		sides = model("SubtractAsync", source, cutters, true)
		if sides then
			refusal = nil
		end
	end
	if sides then
		sides = withoutSlivers(sides)
	end
	local taken = nil
	if sides and #sides == 1 and not job.always then
		taken = model("IntersectAsync", source, cutters, false)
		if not taken or #taken == 0 then
			sides[1]:Destroy()
			sides = nil
		end
	end
	if not sides or #sides == 0 then
		destroyAll(cutters)
		if copied then
			source:Destroy()
		end
		return false, refusal
	end

	local shards = {}
	local slotted = #sides == 1 or job.stands == true
	for _, side in ipairs(sides) do
		local mark = sideOf(side, frame, slash)
		local broken = nil
		if job.mode == "Pieces" and job.count >= 2 and not slotted then
			broken = fragment(side, ownSites(job, frame, random))
		end
		if broken and #broken >= 2 then
			for _, entry in ipairs(broken) do
				local shard = shardOf(entry.Instance, frame, false, nil)
				shard.side = mark
				shard.baked = baked
				table.insert(shards, shard)
			end
			side:Destroy()
		else
			local shard = shardOf(side, frame, slotted, nil)
			shard.side = mark
			shard.baked = baked
			table.insert(shards, shard)
		end
	end

	if taken and job.mode ~= "Band" then
		destroyAll(taken)
	end
	if job.mode == "Band" then
		local slabs = taken or model("IntersectAsync", source, cutters, false)
		local slab = slabs and slabs[1]
		if slab then
			local size = slab.ExtentsSize
			local longest = math.max(size.X, size.Y, size.Z)
			local middling = size.X + size.Y + size.Z - longest - math.min(size.X, size.Y, size.Z)
			local count = math.clamp(math.round(longest * middling / (BIT_SIZE * BIT_SIZE)), LEAST_BITS, MOST_BITS)
			local bits = fragment(slab, sitesIn(slab, count, random))
			for _, entry in ipairs(bits or {}) do
				local shard = shardOf(entry.Instance, frame, false, nil)
				shard.bit = true
				shard.baked = baked
				table.insert(shards, shard)
			end
			slab:Destroy()
		end
	end
	destroyAll(cutters)
	if copied then
		source:Destroy()
	end
	shards.slash = slash
	return shards
end

return Carve
