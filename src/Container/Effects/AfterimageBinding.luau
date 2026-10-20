--!nocheck
local require = require(script:FindFirstAncestor("Container").Require)
local Binding = {}

function Binding.is(object)
	return typeof(object) == "Instance"
		and object:IsA("Model")
		and object:GetAttribute("EclipseEffectObject") == 1
		and object:GetAttribute("EffectKind") == "Afterimage"
end

function Binding.validTarget(object)
	return typeof(object) == "Instance"
		and not Binding.is(object)
		and (object:IsA("Model") or object:IsA("BasePart") or object:IsA("Bone") or object:IsA(
			"Motor6D"
		))
		and object:GetAttribute("EclipseEffectObject") ~= 1
end

function Binding.owner(target, rigs)
	for _, owner in rigs do
		if Binding.validTarget(owner) and (owner == target or target:IsDescendantOf(owner)) then
			return owner
		end
	end
end

function Binding.selected(state)
	local item = state.Rig and state.Rig._lastClickedItem
	if item then
		local target = item.organizationKey or item.linkedRigInstance
		if Binding.is(target) then
			return target
		end
		if Binding.validTarget(target) and item.itemKind ~= "property" then
			return Binding.owner(target, state.getAllRigs()) or target
		end
	end
	local target = require("SelectedRig").resolve(state)
	return Binding.validTarget(target) and (Binding.owner(target, state.getAllRigs()) or target)
		or nil
end

function Binding.save(model, target, rigs)
	assert(Binding.validTarget(target), "Afterimage needs a rig or bone parent")
	local owner = Binding.owner(target, rigs)
	assert(owner, "Afterimage target is not in this animation")
	local id = owner:GetAttribute("EclipseTrackId")
	if not id then
		id = game:GetService("HttpService"):GenerateGUID(false)
		owner:SetAttribute("EclipseTrackId", id)
	end
	model:SetAttribute("AfterimageOwnerId", id)
	model:SetAttribute("AfterimageTargetPath", require("Paths").of(target, owner))
	local reference = model:FindFirstChild("AfterimageTarget")
	if not reference then
		reference = Instance.new("ObjectValue")
		reference.Name = "AfterimageTarget"
		reference.Parent = model
	end
	reference.Value = target
end

function Binding.saved(model, rigs)
	local reference = model:FindFirstChild("AfterimageTarget")
	if
		reference
		and Binding.validTarget(reference.Value)
		and Binding.owner(reference.Value, rigs)
	then
		return reference.Value
	end
	local id, found = model:GetAttribute("AfterimageOwnerId"), nil
	for _, rig in rigs do
		if rig:GetAttribute("EclipseTrackId") == id then
			if found then
				return nil
			end  
			found = rig
		end
	end
	if found then
		local path = model:GetAttribute("AfterimageTargetPath")
		local ok, target = pcall(require("Paths").resolve, found, path)
		if ok and Binding.validTarget(target) then
			return target
		end
	end
end

function Binding.target(model)
	 
	local parent = require("Organization").parent(model)
	if Binding.validTarget(parent) then
		return parent
	end
	return nil
end

function Binding.naturalParent(model, entries, rigs)
	local target = Binding.saved(model, rigs)
	return target and entries[target] and target or nil
end

function Binding.validateMove(keys, parent, organization)
	for _, key in keys do
		if Binding.is(key) and not Binding.validTarget(parent) then
			return false, "Place afterimages directly under a rig or bone."
		end
	end
	return true
end

return Binding
