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

local NestedScale = {}

function NestedScale.textureScales(beam)
	return beam.TextureMode ~= Enum.TextureMode.Stretch
end

local function copiedAt(visual, parentScale)
	local kept = visual:GetAttribute("_copiedScale")
	if kept then
		return kept
	end
	local node = parentScale
	while node do
		local owner = node.Owner
		if owner and owner.IsAnimate then
			local live = owner.VisualPart
			if live and live.Parent then
				return math.max(live:GetScale(), 0.001)
			end
			return 1
		end
		node = node.Parent
	end
	return 1
end

local function collect(holder, record)
	for _, child in ipairs(holder:GetChildren()) do
		if child:GetAttribute("_PartIcleEmit") then
			continue
		end
		if child:IsA("Attachment") then
			table.insert(record.attachments, child)
			table.insert(record.positions, child.Position)
			collect(child, record)
		elseif child:IsA("Beam") then
			table.insert(record.beams, child)
			table.insert(record.shapes, {
				width0 = child.Width0,
				width1 = child.Width1,
				curveSize0 = child.CurveSize0,
				curveSize1 = child.CurveSize1,
				segments = child.Segments,
				textureLength = (record.scaleTexture and NestedScale.textureScales(child)) and child.TextureLength or nil,
			})
		elseif not (child:IsA("BasePart") or child:IsA("Model")) then
			collect(child, record)
		end
	end
end

function NestedScale.start(visual, parentScale, factor, driveScale)
	if not parentScale and not driveScale then
		return nil
	end
	local copied = 1
	if parentScale then
		copied = copiedAt(visual, parentScale)
	end
	local record = {
		copied = copied,
		factor = copied,
		drive = 1,
		scaleTexture = parentScale ~= nil and parentScale.ScaleTextureLength ~= false,
		attachments = {},
		positions = {},
		beams = {},
		shapes = {},
	}
	collect(visual, record)
	if #record.attachments == 0 and #record.beams == 0 then
		return nil
	end
	if copied ~= 1 then
		visual:SetAttribute("_copiedScale", copied)
	end
	NestedScale.apply(record, factor, driveScale)
	return record
end

function NestedScale.apply(record, factor, driveScale)
	driveScale = driveScale or 1
	if factor == record.factor and driveScale == record.drive then
		return
	end
	local grew = factor ~= record.factor
	record.factor = factor
	record.drive = driveScale
	local grown = factor / record.copied
	local positions = record.positions
	for index, attachment in ipairs(record.attachments) do
		attachment.Position = positions[index] * (grown * driveScale)
	end
	if not grew then
		return
	end
	local shapes = record.shapes
	for index, beam in ipairs(record.beams) do
		local shape = shapes[index]
		beam.Width0 = shape.width0 * grown
		beam.Width1 = shape.width1 * grown
		beam.CurveSize0 = shape.curveSize0 * grown
		beam.CurveSize1 = shape.curveSize1 * grown
		beam.Segments = math.max(shape.segments, math.round(shape.segments * grown))
		if shape.textureLength then
			beam.TextureLength = shape.textureLength * grown
		end
	end
end

function NestedScale.restore(record)
	NestedScale.apply(record, record.copied, 1)
end

return NestedScale
