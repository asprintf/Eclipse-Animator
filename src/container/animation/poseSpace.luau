-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local propertiesModule = require("properties")
local poseSpace = {}

local spaceAttribute = "EclipsePoseSpace"
local canonicalSpace = "Canonical"

function poseSpace.getRigScale(rig: Instance?): number
	if rig and rig:IsA("Model") then
		for _, property in propertiesModule.list(rig, true) do
			if property.PropertyId == "Scale" then
				return property.DefaultValue
			end
		end

		return rig:GetScale()
	end

	return 1
end

function poseSpace.getImportScale(
	rig: Instance?,
	sequence: KeyframeSequence,
	preview: boolean?
): number
	if
		sequence:GetAttribute(spaceAttribute) == nil
		and sequence:GetAttribute("EclipseHadArmature") ~= nil
	then
		return 1
	end

	if preview and rig and rig:IsA("Model") then
		return rig:GetScale()
	end

	return poseSpace.getRigScale(rig)
end

function poseSpace.scaleTranslation(transform: CFrame, scale: number): CFrame
	if scale == 1 then
		return transform
	end

	return CFrame.new(transform.Position * scale) * transform.Rotation
end

local function placementRoot(rig)
	local masterModule = require("masterControl")
	local root = masterModule.root(rig)
	if not root then
		return nil
	end

	local master = masterModule.get(rig, true)
	return master and master.Part0.CFrame or root.CFrame
end

function poseSpace.markCanonical(sequence: KeyframeSequence, rig: Instance?)
	sequence:SetAttribute(spaceAttribute, canonicalSpace)
	sequence:SetAttribute(
		"EclipseAuthoredRigId",
		rig and require("rigPreview").original(rig):GetAttribute("EclipseTrackId")
	)
	sequence:SetAttribute("EclipseAuthoredScale", poseSpace.getRigScale(rig))
	if rig and rig:IsA("Model") then
		sequence:SetAttribute("EclipseAuthoredPivot", rig:GetPivot())
	end

	sequence:SetAttribute("EclipseAuthoredRoot", placementRoot(rig))
end

function poseSpace.savedRatio(rig, sequence)
	local authored = sequence:GetAttribute("EclipseAuthoredScale")
	if typeof(authored) ~= "number" or authored <= 0 then
		return 1
	end

	return poseSpace.getRigScale(rig) / authored
end

function poseSpace.getImportPivot(rig, sequence)
	if not rig or not rig:IsA("Model") then
		return nil
	end

	local origin = sequence:GetAttribute("EclipseAuthoredPivot")
	local properties = sequence:FindFirstChild("EclipseProperties")
	if typeof(origin) == "CFrame" and properties then
		local saved = require("document").unpack(require("chunkStore").read(properties))
		for _, track in saved.tracks or {} do
			if
				track.id == "CFrame"
				and track.enabled ~= false
				and next(track.keys or {}) ~= nil
			then
				local placement = propertiesModule.placement(rig, track)
				return placement and placement.target * placement.source:ToObjectSpace(origin)
					or origin
			end
		end
	end
	local savedRoot = sequence:GetAttribute("EclipseAuthoredRoot")
	local currentRoot = typeof(savedRoot) == "CFrame" and placementRoot(rig)
	if typeof(origin) == "CFrame" and currentRoot then
		return currentRoot
			* poseSpace.scaleTranslation(
				savedRoot:ToObjectSpace(origin),
				poseSpace.savedRatio(rig, sequence)
			)
	end

	return rig:GetPivot()
end

function poseSpace.retargetWorld(value, ratio, origin, target)
	if typeof(value) == "CFrame" and typeof(origin) == "CFrame" and typeof(target) == "CFrame" then
		return target * poseSpace.scaleTranslation(origin:ToObjectSpace(value), ratio)
	end

	return value
end

function poseSpace.retargetKey(key, ratio, origin, target)
	if
		typeof(key.MasterWorld) == "CFrame"
		and typeof(origin) == "CFrame"
		and typeof(target) == "CFrame"
	then
		key.MasterWorld = target
			* poseSpace.scaleTranslation(origin:Inverse() * key.MasterWorld * origin, ratio)
			* target:Inverse()
	end

	if key.PhysicsLead then
		poseSpace.retargetKey(key.PhysicsLead, ratio, origin, target)
	end

	if ratio ~= 1 then
		for _, field in { "C0", "ChannelPoseC0", "IKBaseC0" } do
			if typeof(key[field]) == "CFrame" then
				key[field] = poseSpace.scaleTranslation(key[field], ratio)
			end
		end

		if key.C0 then
			key.Position = key.C0.Position
			key.Rotation = key.C0.Rotation
		end

		for _, field in { "PathTangentIn", "PathTangentOut" } do
			if typeof(key[field]) == "Vector3" then
				key[field] *= ratio
			end
		end

		local seen = {}
		for _, collection in { key.Channels or {}, key.GraphCurves or {} } do
			for id, point in collection do
				if id:sub(1, 4) == "loc_" and typeof(point) == "table" and not seen[point] then
					seen[point] = true
					if typeof(point.Value) == "number" then
						point.Value *= ratio
					end

					for _, side in { "In", "Out" } do
						if point[side] then
							point[side][2] *= ratio
						end
					end

					point.BlenderHandles = nil
				end
			end
		end
	end

	if typeof(origin) == "CFrame" and typeof(target) == "CFrame" then
		if
			key.CamTargetParent
			and not key.CamTargetParent.world
			and typeof(key.CamTargetAnchor) == "CFrame"
		then
			key.CamTargetAnchor =
				poseSpace.retargetWorld(key.CamTargetAnchor, ratio, origin, target)
		end

		for _, field in { "WorldCFrame", "IKBaseWorld", "IKAnchor", "IKRigWorld", "IKRoot" } do
			if typeof(key[field]) == "CFrame" then
				key[field] = target
					* poseSpace.scaleTranslation(origin:ToObjectSpace(key[field]), ratio)
			end
		end

		for _, field in { "IKTarget", "IKPole" } do
			local value = key[field]
			if typeof(value) == "CFrame" then
				key[field] = target * poseSpace.scaleTranslation(origin:ToObjectSpace(value), ratio)
			elseif typeof(value) == "Vector3" then
				key[field] = target:PointToWorldSpace(origin:PointToObjectSpace(value) * ratio)
			end
		end

		if typeof(key.HSRotation) == "CFrame" then
			key.HSRotation = (target * origin:Inverse()).Rotation * key.HSRotation
		end
	end
end

function poseSpace.rebaseKey(key, source, target, timeline, ratio)
	if key.Parented == false or not key.C0 or ratio == 1 and source:FuzzyEq(target, 1e-6) then
		return
	end

	local delta = target * source:Inverse()
	local before = timeline:DecomposeC0(key.C0)
	for _, field in { "C0", "ChannelPoseC0", "IKBaseC0" } do
		if typeof(key[field]) == "CFrame" then
			key[field] = target
				* poseSpace.scaleTranslation(source:ToObjectSpace(key[field]), ratio)
		end
	end

	local after = timeline:DecomposeC0(key.C0)
	local seen = {}
	for _, collection in { key.Channels or {}, key.GraphCurves or {} } do
		for id, point in collection do
			if before[id] and after[id] and type(point) == "table" and not seen[point] then
				seen[point] = true
				local factor = id:sub(1, 4) == "loc_" and ratio or 1
				local shift = after[id] - before[id] * factor
				if type(point.Value) == "number" then
					point.Value = point.Value * factor + shift
				end

				for _, side in { "In", "Out" } do
					if point[side] then
						point[side][2] = point[side][2] * factor + shift
					end
				end

				if factor ~= 1 or math.abs(shift) > 1e-6 then
					point.BlenderHandles = nil
				end
			end
		end
	end

	for _, field in { "PathTangentIn", "PathTangentOut" } do
		if typeof(key[field]) == "Vector3" then
			key[field] = delta:VectorToWorldSpace(key[field]) * ratio
		end
	end

	key.Position, key.Rotation = key.C0.Position, key.C0.Rotation
end

return poseSpace
