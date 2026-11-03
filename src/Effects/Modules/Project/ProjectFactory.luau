-- riftkuro & seven (from the VFX plugin Arc)
local changeHistoryService = game:GetService("ChangeHistoryService")

local ProjectFactory = {}
ProjectFactory.__index = ProjectFactory

ProjectFactory.projectAttribute = "ArcProject"
ProjectFactory.effectsName = "Effects"
ProjectFactory.baseName = "Base"

function ProjectFactory.new(template: Instance)
	local self = setmetatable({}, ProjectFactory)

	self.template = template
	self.lastOffset = Vector3.zero

	return self
end

function ProjectFactory:getLastOffset(): Vector3
	return self.lastOffset
end

function ProjectFactory:isFreeAttachment(instance: Instance): boolean
	local parent = instance.Parent

	return instance:IsA("Attachment") and (parent == nil or not (parent:IsA("BasePart") or parent:IsA("Attachment")))
end

function ProjectFactory:isProject(instance: Instance?): boolean
	if not instance or not instance:IsA("Folder") then
		return false
	end

	return instance:GetAttribute(ProjectFactory.projectAttribute) == true
end

function ProjectFactory:getEffects(project: Instance): Model?
	local effects = project:FindFirstChild(ProjectFactory.effectsName)

	if effects and effects:IsA("Model") then
		return effects
	end

	return nil
end

function ProjectFactory:isBasePart(instance: Instance): boolean
	return instance.Name == ProjectFactory.baseName and instance:IsA("BasePart")
end

function ProjectFactory:hasEffectsContent(effects: Model): boolean
	for _, child in effects:GetChildren() do
		if not self:isBasePart(child) then
			return true
		end
	end

	return false
end

function ProjectFactory:getOwningProject(instance: Instance): Instance?
	local current = instance

	while current do
		if self:isProject(current) then
			return current
		end

		current = current.Parent
	end

	return nil
end

function ProjectFactory:hasSelectedAncestor(instance: Instance, lookup: { [Instance]: boolean }): boolean
	local parent = instance.Parent

	while parent do
		if lookup[parent] then
			return true
		end

		parent = parent.Parent
	end

	return false
end

function ProjectFactory:getRootInstances(instances: { Instance }): { Instance }
	local lookup = {}

	for _, instance in instances do
		lookup[instance] = true
	end

	local roots = {}

	for _, instance in instances do
		if instance.Parent and not self:hasSelectedAncestor(instance, lookup) then
			table.insert(roots, instance)
		end
	end

	return roots
end

function ProjectFactory:getWorldBounds(instances: { Instance }): (Vector3?, Vector3?)
	local minimum = Vector3.one * math.huge
	local maximum = Vector3.one * -math.huge
	local found = false

	local function include(cframe: CFrame, size: Vector3)
		local half = size / 2

		for _, x in { -1, 1 } do
			for _, y in { -1, 1 } do
				for _, z in { -1, 1 } do
					local corner = cframe * Vector3.new(half.X * x, half.Y * y, half.Z * z)
					minimum = minimum:Min(corner)
					maximum = maximum:Max(corner)
				end
			end
		end

		found = true
	end

	for _, instance in instances do
		if instance:IsA("BasePart") then
			include(instance.CFrame, instance.Size)
		end

		for _, descendant in instance:GetDescendants() do
			if descendant:IsA("BasePart") then
				include(descendant.CFrame, descendant.Size)
			elseif self:isFreeAttachment(descendant) then
				include(descendant.WorldCFrame, Vector3.zero)
			end
		end

		if instance:IsA("Attachment") then
			include(instance.WorldCFrame, Vector3.zero)
		end
	end

	if not found then
		return nil, nil
	end

	return minimum, maximum
end

function ProjectFactory:translate(instances: { Instance }, offset: Vector3)
	local moved = {}

	local function moveInstance(instance: Instance)
		if moved[instance] then
			return
		end

		moved[instance] = true

		if instance:IsA("BasePart") then
			instance.CFrame += offset
		elseif self:isFreeAttachment(instance) then
			instance.CFrame += offset
		elseif instance:IsA("Model") and not instance.PrimaryPart then
			instance.WorldPivot += offset
		end
	end

	for _, instance in instances do
		moveInstance(instance)

		for _, descendant in instance:GetDescendants() do
			moveInstance(descendant)
		end
	end
end

function ProjectFactory:placeBase(effects: Model, instances: { Instance })
	local base = effects.PrimaryPart or effects:FindFirstChild(ProjectFactory.baseName)

	if not base or not base:IsA("BasePart") then
		return
	end

	effects.PrimaryPart = base

	local minimum, maximum = self:getWorldBounds(instances)

	if minimum and maximum then
		local center = (minimum + maximum) / 2

		base.CFrame = CFrame.new(center) * base.CFrame.Rotation
		self.lastOffset = Vector3.zero
	end
end

function ProjectFactory:createEmpty(name: string, pivot: CFrame?): Instance
	local project = self.template:Clone()

	project.Name = name
	project:SetAttribute(ProjectFactory.projectAttribute, true)

	local effects = project.Effects
	local base = effects:FindFirstChild(ProjectFactory.baseName)

	if base and base:IsA("BasePart") then
		effects.PrimaryPart = base
	end

	if pivot then
		effects:PivotTo(pivot)
	end

	self.lastOffset = Vector3.zero
	project.Parent = workspace

	return project
end

function ProjectFactory:create(name: string, instances: { Instance }): (Instance?, { Instance })
	local recording = changeHistoryService:TryBeginRecording("Arc: Create Project")

	local project = self.template:Clone()
	project.Name = name
	project:SetAttribute(ProjectFactory.projectAttribute, true)
	project.Parent = workspace

	local effects = project.Effects
	local failed = {}
	local roots = self:getRootInstances(instances)

	self.lastOffset = Vector3.zero
	self:placeBase(effects, roots)

	for _, instance in roots do
		local moved = pcall(function()
			instance.Parent = effects
		end)

		if not moved then
			table.insert(failed, instance)
		end
	end

	if recording then
		changeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
	end

	return project, failed
end

return ProjectFactory
