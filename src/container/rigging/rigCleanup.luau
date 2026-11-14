-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local rigTraversal = require("rigTraversal")
local cleanup = {}
local named = {
	_EclipseAnimator_Axis = true,
	_EclipseAnimator_DragGuides = true,
	EclipseAnimator_MotionPath = true,
	EclipseGreasePencil = true,
	EclipseDrawings = true,
}

local function protected(object, scope)
	local parent = object.Parent
	while parent and parent ~= scope do
		if parent:IsA("LuaSourceContainer") or parent:IsA("ViewportFrame") then
			return true
		end

		parent = parent.Parent
	end

	return false
end

function cleanup.owned(object)
	if
		(object.Name == "Scale" or object.Name == "EclipsePropertyScale") and object:IsA("Model")
	then
		local expected = {
			Core = true,
			["+X"] = true,
			["-X"] = true,
			["+Y"] = true,
			["-Y"] = true,
			["+Z"] = true,
			["-Z"] = true,
		}
		local children = object:GetChildren()
		if #children == 7 then
			local matches = true
			for _, child in children do
				if not child:IsA("BasePart") or not expected[child.Name] then
					matches = false
					break
				end

				expected[child.Name] = nil
			end

			if matches and next(expected) == nil then
				return true
			end
		end
	end

	if
		object:GetAttribute("EclipseTransientAxis") == true
		or object:GetAttribute("EclipseAnimator_BonesFolder") == true
		or object:GetAttribute("EclipseCameraDisplay") == true
		or object:GetAttribute("EclipsePropertyGizmo") == true
	then
		return true
	end

	if object:IsA("Bone") and type(object:GetAttribute("EclipseR6Control")) == "string" then
		local owner = object:FindFirstChild("EclipseR6Owner")
		return owner ~= nil and owner:IsA("ObjectValue")
	end

	if named[object.Name] and (object:IsA("Model") or object:IsA("Folder")) then
		return true
	end

	return false
end

local candidateClasses = {
	Model = true,
	Folder = true,
	Bone = true,
	Part = true,
	MeshPart = true,
	WedgePart = true,
	Decal = true,
}

local function excluded(object, scope)
	local parent = object.Parent
	while parent and parent ~= scope do
		if parent.Name == "AnimSaves" or parent:IsA("KeyframeSequence") then
			return true
		end

		parent = parent.Parent
	end

	return false
end

function cleanup.run(scope)
	scope = scope or workspace
	local targets = {}
	for _, object in scope:GetDescendants() do
		if not candidateClasses[object.ClassName] then
			continue
		end

		if object.ClassName == "Decal" then
			local texture = object:GetAttribute("EclipseFaceOriginalTexture")
			local created = object:GetAttribute("EclipseFaceCreated") == true
			if (created or type(texture) == "string") and not protected(object, scope) and not excluded(object, scope) then
				if created then
					table.insert(targets, object)
				else
					object.Texture = texture
					object:SetAttribute("EclipseFaceOriginalTexture", nil)
				end
			end
		elseif cleanup.owned(object) and not protected(object, scope) and not excluded(object, scope) then
			table.insert(targets, object)
		end
	end

	local count = 0
	for _, object in targets do
		if object.Parent then
			object:Destroy()
			count += 1
		end
	end

	return count
end

return cleanup
