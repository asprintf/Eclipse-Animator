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

local Display = require(script.Parent.Display)
local Index = require(script.Parent.Index)
local Sites = require(script.Parent.Sites)
local Layers = require(script.Parent.Layers)
local SkinDisplay = require(script.Parent.SkinDisplay)

local GroundDisplay = {}

local function makeBox(part, folder)
	local box = Instance.fromExisting(part)
	box.Name = "GroundBox"
	box.Archivable = false
	box.Anchored = true
	box.CanCollide = false
	box.CanQuery = false
	box.CanTouch = false
	box.Locked = true
	box.Transparency = Display.ownTransparency(part)
	Index.unmark(box)
	box:SetAttribute("_PartIcleEmit", true)
	box:SetAttribute("EclipseEmitRuntime", true)
	box.Parent = folder
	return box
end

local function carried(ground, face)
	local part = ground.part
	local textures = {}
	if ground.plain or face.axis ~= "Y" or face.side ~= 1 then
		return textures
	end
	for _, child in ipairs(part:GetChildren()) do
		if child:IsA("Texture") and child.Face == Enum.NormalId.Top then
			table.insert(textures, child)
		end
	end
	return textures
end

function GroundDisplay.new(folder, onServer, without)
	local drawn = {}
	local display = {}
	local skins = SkinDisplay.new(folder, onServer, without)

	local function whole(part)
		local state = drawn[part]
		if not state then
			return
		end
		drawn[part] = nil
		for _, box in ipairs(state.boxes) do
			box:Destroy()
		end
		Display.show(part, onServer, state.kept)
	end

	function display.draw(ground, rectangles, face)
		if ground.layers then
			for _, layer in ipairs(ground.layers) do
				if layer.skin then
					skins.draw(ground, layer, rectangles, face)
				else
					local own = rectangles
					if own then
						own = Layers.clip(ground, layer, rectangles, face)
					end
					display.draw(layer.slice, own, face)
				end
			end
			return
		end
		local part = ground.part
		if not rectangles then
			whole(part)
			return
		end
		local state = drawn[part]
		if not state then
			state = { boxes = {}, textures = carried(ground, face) }
			drawn[part] = state
		end
		local boxes = state.boxes
		for position = #boxes, #rectangles + 1, -1 do
			boxes[position]:Destroy()
			boxes[position] = nil
		end
		local thickness = ground.size[face.axis]
		for position, rectangle in ipairs(rectangles) do
			local box = boxes[position]
			if not box then
				box = makeBox(part, folder)
				for _, texture in ipairs(state.textures) do
					local copy = texture:Clone()
					Display.unhidden(copy, texture)
					copy.Parent = box
				end
				boxes[position] = box
			end
			local centre = Sites.alongFace(face.axis, (rectangle.minU + rectangle.maxU) / 2, (rectangle.minV + rectangle.maxV) / 2, 0)
			box.Size = Sites.alongFace(face.axis, rectangle.maxU - rectangle.minU, rectangle.maxV - rectangle.minV, thickness)
			box.CFrame = ground.frame * CFrame.new(centre.X, centre.Y, centre.Z)
			if #state.textures > 0 then
				local copies = {}
				for _, child in ipairs(box:GetChildren()) do
					if child:IsA("Texture") then
						table.insert(copies, child)
					end
				end
				for place, texture in ipairs(state.textures) do
					copies[place].OffsetStudsU = texture.OffsetStudsU + ground.size.X / 2 - rectangle.maxU
					copies[place].OffsetStudsV = texture.OffsetStudsV + ground.size.Z / 2 - rectangle.maxV
				end
			end
		end
		if not state.kept then
			state.kept = Display.hide(part, onServer, true)
		end
	end

	function display.clear()
		for part in pairs(table.clone(drawn)) do
			whole(part)
		end
		skins.clear()
	end

	return display
end

return GroundDisplay
