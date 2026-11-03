-- riftkuro & seven (from the VFX plugin Arc)
local configuration = require(script.Parent.Parent.Utility.configuration)
local Organizer = require(script.Parent.Parent.Project.Organizer)
local SelectionValidator = require(script.Parent.Parent.Project.SelectionValidator)

local Asset = {}
Asset.__index = Asset

Asset.searchDepth = 3
Asset.baseName = "Base"
Asset.spawnAttempts = 12

Asset.messages = {
	empty = "Nothing is selected. Select an Arc project, or the VFX you want to turn into an asset.",
	invalid = "Some of the selected objects can't be used in an asset: %s.",
	missingEffects = "That project has no Effects model, so it can't be opened.",
}

function Asset.new(factory, history)
	local self = setmetatable({}, Asset)

	self.factory = factory
	self.history = history
	self.validator = SelectionValidator.new(configuration.Classes)
	self.project = nil
	self.organizer = nil
	self.handlers = {}
	self.connection = nil

	return self
end

function Asset:addChangedHandler(handler: (Instance?) -> ())
	table.insert(self.handlers, handler)
end

function Asset:notify()
	for _, handler in self.handlers do
		local success, problem = pcall(handler, self.project)

		if not success then
			warn(problem)
		end
	end
end

function Asset:isOpen(): boolean
	return self.project ~= nil
end

function Asset:getProject(): Instance?
	return self.project
end

function Asset:getName(): string?
	return if self.project then self.project.Name else nil
end

function Asset:getEffects(): Model?
	return if self.project then self.factory:getEffects(self.project) else nil
end

function Asset:getBase(): BasePart?
	local effects = self:getEffects()
	local base = effects and effects:FindFirstChild(Asset.baseName)

	return if base and base:IsA("BasePart") then base else nil
end

function Asset:getOrganizer()
	return self.organizer
end

function Asset:isBase(instance: Instance): boolean
	return instance == self:getBase()
end

function Asset:contains(instance: Instance): boolean
	local effects = self:getEffects()

	return effects ~= nil and (instance == effects or instance:IsDescendantOf(effects))
end

function Asset:isEditable(instance: Instance): boolean
	local effects = self:getEffects()

	return effects ~= nil and instance ~= effects and instance:IsDescendantOf(effects) and not self:isBase(instance)
end

function Asset:getSpawnCFrame(): CFrame
	local camera = workspace.CurrentCamera
	local origin = camera.CFrame.Position
	local direction = camera.CFrame.LookVector * configuration.Create.spawnDistance
	local parameters = RaycastParams.new()

	parameters.FilterType = Enum.RaycastFilterType.Exclude
	parameters.FilterDescendantsInstances = {}

	local position = origin + direction
	local ignored = {}

	for _ = 1, Asset.spawnAttempts do
		local result = workspace:Raycast(origin, direction * 4, parameters)

		if not result then
			break
		end

		if self:isSolidSurface(result.Instance) then
			position = result.Position + Vector3.new(0, 0.5, 0)

			break
		end

		table.insert(ignored, result.Instance)
		parameters.FilterDescendantsInstances = ignored
	end

	return CFrame.new(position)
end

function Asset:isSolidSurface(instance: Instance): boolean
	if not instance:IsA("BasePart") then
		return false
	end

	if instance:IsA("Terrain") then
		return true
	end

	return instance.CanCollide and instance.Transparency < 1
end

function Asset:getOrigin(): CFrame
	local base = self:getBase()

	if base then
		return base.CFrame
	end

	local effects = self:getEffects()

	if effects then
		return effects:GetPivot()
	end

	return self:getSpawnCFrame()
end

function Asset:collectProjects(parent: Instance, depth: number, results: { Instance })
	for _, child in parent:GetChildren() do
		if self.factory:isProject(child) then
			table.insert(results, child)
		elseif depth < Asset.searchDepth and (child:IsA("Folder") or child:IsA("Model")) and child ~= script.Parent.Parent.Parent then
			self:collectProjects(child, depth + 1, results)
		end
	end
end

function Asset:listProjects(): { Instance }
	local results = {}

	self:collectProjects(workspace, 1, results)

	table.sort(results, function(a, b)
		return string.lower(a.Name) < string.lower(b.Name)
	end)

	return results
end

function Asset:getUniqueName(base: string): string
	local taken = {}

	for _, project in self:listProjects() do
		taken[project.Name] = true
	end

	if not taken[base] then
		return base
	end

	local index = 2

	while taken[base .. " " .. index] do
		index += 1
	end

	return base .. " " .. index
end

function Asset:create(name: string?): Instance?
	local project = self.history:run("New Asset", function()
		return self.factory:createEmpty(self:getUniqueName(name or configuration.Create.defaultAssetName), self:getSpawnCFrame())
	end)

	if project then
		self:open(project)
	end

	return project
end

function Asset:formatNames(instances: { Instance }): string
	local names = {}

	for index, instance in instances do
		if index > 3 then
			table.insert(names, string.format("and %d more", #instances - 3))
			break
		end

		table.insert(names, string.format("%s (%s)", instance.Name, instance.ClassName))
	end

	return table.concat(names, ", ")
end

function Asset:openFromSelection(instances: { Instance }): (boolean, string?)
	if #instances == 0 then
		return false, Asset.messages.empty
	end

	for _, instance in instances do
		local owner = self.factory:getOwningProject(instance)

		if owner then
			return self:open(owner)
		end
	end

	local result, rejected = self.validator:validate(instances)

	if result ~= SelectionValidator.Result.valid then
		return false, string.format(Asset.messages.invalid, self:formatNames(rejected))
	end

	local project = self.factory:create(self:getUniqueName(instances[1].Name), instances)

	if not project then
		return false, Asset.messages.empty
	end

	return self:open(project)
end

function Asset:open(project: Instance): (boolean, string?)
	if not self.factory:getEffects(project) then
		return false, Asset.messages.missingEffects
	end

	if self.project == project then
		return true
	end

	self:detach()

	self.project = project
	self.organizer = Organizer.new(project)

	self.connection = project.AncestryChanged:Connect(function()
		if not project:IsDescendantOf(workspace) then
			self:close()
		end
	end)

	self:notify()

	return true
end

function Asset:detach()
	if self.connection then
		self.connection:Disconnect()
		self.connection = nil
	end

	self.project = nil
	self.organizer = nil
end

function Asset:close()
	if not self.project then
		return
	end

	self:detach()
	self:notify()
end

function Asset:rename(name: string): boolean
	local trimmed = string.gsub(name, "^%s*(.-)%s*$", "%1")

	if trimmed == "" or not self.project then
		return false
	end

	self.history:run("Rename Asset", function()
		self.project.Name = trimmed
	end)

	self:notify()

	return true
end

function Asset:reload()
	if self.organizer then
		self.organizer:load()
	end
end

function Asset:destroy()
	self:detach()
	table.clear(self.handlers)
end

return Asset
