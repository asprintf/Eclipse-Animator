-- riftkuro & seven (from the VFX plugin Arc)
local userInputService = require(script.Parent.Parent.Utility.inputHub)

local configuration = require(script.Parent.Parent.Utility.configuration)
local pinner = require(script.Parent.Parent.Utility.pinner)
local TreeWatcher = require(script.Parent.Parent.Utility.TreeWatcher)
local PremiumGate = require(script.Parent.Parent.Premium.PremiumGate)

local Hierarchy = {}
Hierarchy.__index = Hierarchy

Hierarchy.expandedText = "v"
Hierarchy.collapsedText = ">"
Hierarchy.arrowOffset = 2
Hierarchy.iconOffset = 18
Hierarchy.labelOffset = 38
Hierarchy.rightInset = 20
Hierarchy.fallbackHeight = 316
Hierarchy.folderName = "Folder"
Hierarchy.modelName = "Group"
Hierarchy.baseColor = Color3.fromRGB(222, 222, 228)
Hierarchy.dragThreshold = 6
Hierarchy.dragOffset = Vector2.new(14, 8)
Hierarchy.dropTransparency = 0.25
Hierarchy.clickSuppressTime = 0.15
Hierarchy.pointChildren = { "ParticleEmitter", "Light", "Fire", "Smoke", "Sparkles", "BillboardGui", "Sound" }
Hierarchy.modelChildren = { "PVInstance", "Sound" }
Hierarchy.partChildren = { "Attachment", "ParticleEmitter", "Beam", "Trail", "Light", "Fire", "Smoke", "Sparkles", "Decal", "SurfaceGui", "BillboardGui", "DataModelMesh", "Highlight", "Sound" }

function Hierarchy.new(panel: Frame, templates: Instance, context)
	local self = setmetatable({}, Hierarchy)

	self.panel = panel
	self.list = panel.List
	self.search = panel.Search
	self.startPage = panel.Start
	self.groupButton = panel.Header.Group
	self.template = templates.HierarchyRow
	self.projectTemplate = templates.ProjectItem
	self.ghostTemplate = templates.DragGhost
	self.drag = nil
	self.suppressUntil = 0
	self.context = context
	self.asset = context.asset
	self.selection = context.selection
	self.entries = {}
	self.entryByInstance = {}
	self.collapsed = setmetatable({}, { __mode = "k" })
	self.rowConnections = {}
	self.watchConnections = {}
	self.projectConnections = {}
	self.projectRows = {}
	self.connections = {}
	self.filter = ""
	self.pending = false
	self.active = false
	self.lastClicked = nil
	self.lastClickTime = 0
	self.renaming = nil

	context.icons:apply(self.groupButton.Icon, "group")
	self:bind()

	return self
end

function Hierarchy:bind()
	table.insert(self.connections, self.search:GetPropertyChangedSignal("Text"):Connect(function()
		local filter = string.lower(string.gsub(self.search.Text, "^%s*(.-)%s*$", "%1"))

		if filter ~= self.filter then
			self.filter = filter
			self:rebuild()
		end
	end))

	table.insert(self.connections, self.groupButton.Activated:Connect(function()
		self:groupSelection()
	end))

	table.insert(self.connections, userInputService.InputChanged:Connect(function(input)
		if self.drag and input.UserInputType == Enum.UserInputType.MouseMovement then
			self:updateDrag(Vector2.new(input.Position.X, input.Position.Y))
		end
	end))

	table.insert(self.connections, userInputService.InputEnded:Connect(function(input)
		if self.drag and input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:finishDrag(Vector2.new(input.Position.X, input.Position.Y))
		end
	end))

	table.insert(self.connections, self.startPage.NewAsset.Activated:Connect(function()
		self.context.newAsset()
	end))

	table.insert(self.connections, self.startPage.OpenAsset.Activated:Connect(function()
		self.context.openSelected()
	end))
end

function Hierarchy:start()
	self.active = true
	self:watch()
	self:rebuild()
end

function Hierarchy:stop()
	self.active = false
	self:cancelDrag()
	self:endRename(false)
	self:unwatch()
end

function Hierarchy:unwatch()
	for _, connection in self.watchConnections do
		connection:Disconnect()
	end

	table.clear(self.watchConnections)
end

function Hierarchy:watch()
	self:unwatch()

	local project = self.asset:getProject()

	if not project or not self.active then
		return
	end

	table.insert(self.watchConnections, TreeWatcher.new(project, function()
		self:schedule()
	end, Hierarchy.isEmitRuntime))
end

function Hierarchy.isEmitRuntime(instance: Instance?): boolean
	while instance do
		if instance:GetAttribute("EclipseEmitRuntime") == true then
			return true
		end

		instance = instance.Parent
	end

	return false
end

function Hierarchy:schedule()
	if self.pending then
		return
	end

	self.pending = true

	task.defer(function()
		self.pending = false

		if self.active then
			self:rebuild()
		end
	end)
end

function Hierarchy:onAssetChanged()
	table.clear(self.collapsed)
	self.lastClicked = nil
	self.list.CanvasPosition = Vector2.zero
	self:watch()
	self:rebuild()
end

function Hierarchy:isHiddenInstance(instance: Instance): boolean
	return instance:GetAttribute(configuration.Create.hiddenAttribute) == true
end

function Hierarchy:isFolder(instance: Instance): boolean
	local organizer = self.asset:getOrganizer()

	return organizer ~= nil and organizer:isFolder(instance)
end

function Hierarchy:getChildren(parent: Instance): { Instance }
	local organizer = self.asset:getOrganizer()
	local source = if organizer then organizer:getDisplayChildren(parent) else parent:GetChildren()
	local children = {}

	for _, child in source do
		if not self:isHiddenInstance(child) then
			table.insert(children, child)
		end
	end

	return pinner.arrange(children, function(child)
		return self.asset:isBase(child)
	end)
end

function Hierarchy:isExpanded(instance: Instance, childCount: number): boolean
	local stored = self.collapsed[instance]

	if stored ~= nil then
		return not stored
	end

	if instance:GetAttribute(configuration.Create.generatorAttribute) ~= nil then
		return false
	end

	return childCount <= configuration.Create.collapseThreshold
end

function Hierarchy:matches(instance: Instance): boolean
	return string.find(string.lower(instance.Name), self.filter, 1, true) ~= nil or string.find(string.lower(instance.ClassName), self.filter, 1, true) ~= nil
end

function Hierarchy:collect(parent: Instance, depth: number, entries, visited)
	for _, child in self:getChildren(parent) do
		if not visited[child] then
			visited[child] = true

			local children = self:getChildren(child)
			local filtering = self.filter ~= ""
			local expanded = filtering or self:isExpanded(child, #children)

			if not filtering or self:matches(child) then
				table.insert(entries, {
					instance = child,
					depth = if filtering then 0 else depth,
					isFolder = self:isFolder(child),
					hasChildren = #children > 0 and not filtering,
					expanded = expanded,
				})
			end

			if expanded and #children > 0 then
				self:collect(child, depth + 1, entries, visited)
			end
		end
	end

	return entries
end

function Hierarchy:clearRows()
	self:cancelDrag()
	self:endRename(false)

	for _, connection in self.rowConnections do
		connection:Disconnect()
	end

	table.clear(self.rowConnections)

	for _, entry in self.entries do
		if entry.row then
			entry.row:Destroy()
		end
	end

	table.clear(self.entries)
	table.clear(self.entryByInstance)
end

function Hierarchy:connectRow(signal: RBXScriptSignal, callback)
	table.insert(self.rowConnections, signal:Connect(callback))
end

function Hierarchy:canHide(entry): boolean
	return not self.asset:isBase(entry.instance)
end

function Hierarchy:resolve(entry): { Instance }
	if entry.isFolder then
		return self.asset:getOrganizer():collectInstances(entry.instance)
	end

	return { entry.instance }
end

function Hierarchy:createRow(entry, order: number)
	local instance = entry.instance
	local row = self.template:Clone()
	local indent = entry.depth * configuration.Create.rowIndent
	local labelOffset = Hierarchy.labelOffset + indent

	row.LayoutOrder = order
	row.Arrow.Position = UDim2.fromOffset(Hierarchy.arrowOffset + indent, 0)
	row.Arrow.Visible = entry.hasChildren
	row.Arrow.Text = if entry.expanded then Hierarchy.expandedText else Hierarchy.collapsedText
	row.Icon.Position = UDim2.new(0, Hierarchy.iconOffset + indent, 0.5, 0)
	row.Label.Position = UDim2.fromOffset(labelOffset, 0)
	row.Label.Size = UDim2.new(1, -labelOffset - Hierarchy.rightInset, 1, 0)
	row.Label.Text = instance.Name
	row.Rename.Position = UDim2.fromOffset(labelOffset - 2, 1)
	row.Rename.Size = UDim2.new(1, -labelOffset - 2, 1, -2)
	row.Hide.Visible = self:canHide(entry)
	row.Pin.Visible = pinner.isShown(instance)

	if entry.isFolder then
		self.context.icons:apply(row.Icon, "folder")
	else
		self.context.icons:applyInstance(row.Icon, instance)
	end

	if self.asset:isBase(instance) then
		row.Label:SetAttribute("ThemeTxt", "Txt")
		row.Label.TextColor3 = Hierarchy.baseColor
	end

	entry.row = row

	self:connectRow(row.Activated, function()
		self:onActivated(entry)
	end)

	self:connectRow(row.MouseButton2Click, function()
		self:openContextMenu(entry)
	end)

	self:connectRow(row.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:beginDrag(entry, Vector2.new(input.Position.X, input.Position.Y))
		end
	end)

	self:connectRow(row.Arrow.Activated, function()
		self.collapsed[instance] = entry.expanded
		self:rebuild()
	end)

	self:connectRow(row.Hide.Activated, function()
		self:toggleHidden(entry)
	end)

	self:connectRow(row.MouseEnter, function()
		entry.hovered = true
		self:styleRow(entry)
	end)

	self:connectRow(row.MouseLeave, function()
		entry.hovered = false
		self:styleRow(entry)
	end)

	self:connectRow(instance:GetPropertyChangedSignal("Name"), function()
		row.Label.Text = instance.Name
	end)

	row.Parent = self.list
end

function Hierarchy:rebuild()
	local effects = self.asset:getEffects()
	local canvas = self.list.CanvasPosition

	self:clearRows()

	local open = effects ~= nil

	self.list.Visible = open
	self.search.Visible = open
	self.groupButton.Visible = open
	self.startPage.Visible = not open

	if not open then
		self:refreshProjects()
		return
	end

	self:clearProjects()
	self.asset:reload()
	self.entries = self:collect(effects, 0, {}, {})

	for index, entry in self.entries do
		entry.index = index
		self.entryByInstance[entry.instance] = entry
		self:createRow(entry, index)
	end

	self:restyle()
	self.list.CanvasPosition = canvas

	if self.context.structureChanged then
		self.context.structureChanged()
	end
end

function Hierarchy:isEntrySelected(entry, lookup): boolean
	if not entry.isFolder then
		return lookup[entry.instance] == true
	end

	local members = self:resolve(entry)

	if #members == 0 then
		return false
	end

	for _, member in members do
		if not lookup[member] then
			return false
		end
	end

	return true
end

function Hierarchy:isEntryHidden(entry): boolean
	local hideManager = self.context.hideManager

	for _, instance in self:resolve(entry) do
		if not hideManager:isHidden(instance) then
			return false
		end
	end

	return true
end

function Hierarchy:styleRow(entry)
	local row = entry.row
	local colors = configuration.Colors
	local settings = configuration.Create

	if not row then
		return
	end

	if entry.selected then
		row:SetAttribute("ThemeBg", "MenuSel")
		row.BackgroundColor3 = colors.Light
		row.BackgroundTransparency = settings.selectionTransparency
	elseif entry.hovered then
		row:SetAttribute("ThemeBg", "MenuSel")
		row.BackgroundColor3 = colors.Light
		row.BackgroundTransparency = settings.hoverTransparency
	else
		row:SetAttribute("ThemeBg", "Pnl")
		row.BackgroundColor3 = colors.Tertiary
		row.BackgroundTransparency = if entry.index % 2 == 0 then settings.stripeTransparency else 1
	end

	if row.Hide.Visible then
		row.Hide.ImageColor3 = if self:isEntryHidden(entry) then settings.hiddenIconColor else settings.visibleIconColor
	end
end

function Hierarchy:restyle()
	local lookup = self.selection:getLookup()

	for _, entry in self.entries do
		entry.selected = self:isEntrySelected(entry, lookup)
		self:styleRow(entry)
	end
end

function Hierarchy:isModifierDown(first: Enum.KeyCode, second: Enum.KeyCode): boolean
	return userInputService:IsKeyDown(first) or userInputService:IsKeyDown(second)
end

function Hierarchy:selectRange(target)
	local anchor = self.lastClicked and self.entryByInstance[self.lastClicked]

	if not anchor then
		self.selection:set(self:resolve(target))
		return
	end

	local first = math.min(anchor.index, target.index)
	local last = math.max(anchor.index, target.index)
	local instances = {}

	for index = first, last do
		for _, instance in self:resolve(self.entries[index]) do
			if not table.find(instances, instance) then
				table.insert(instances, instance)
			end
		end
	end

	self.selection:set(instances)
end

function Hierarchy:isOneOf(instance: Instance, classNames: { string }): boolean
	for _, className in classNames do
		if instance:IsA(className) then
			return true
		end
	end

	return false
end

function Hierarchy:canDrop(item: Instance, target): boolean
	local organizer = self.asset:getOrganizer()
	local destination = target.instance

	if item == destination or self.asset:isBase(item) then
		return false
	end

	if target.isFolder then
		return organizer ~= nil and organizer:canMoveInto(item, destination)
	end

	if self:isFolder(item) or self.asset:isBase(destination) or destination:IsDescendantOf(item) or item.Parent == destination then
		return false
	end

	if destination:IsA("Model") then
		return self:isOneOf(item, Hierarchy.modelChildren)
	elseif destination:IsA("BasePart") then
		return self:isOneOf(item, Hierarchy.partChildren)
	elseif destination:IsA("Attachment") then
		return self:isOneOf(item, Hierarchy.pointChildren)
	end

	return false
end

function Hierarchy:getDragItems(entry): { Instance }
	if entry.isFolder or not entry.selected then
		return { entry.instance }
	end

	local items = self:getEditableRoots()

	return if #items > 0 then items else { entry.instance }
end

function Hierarchy:beginDrag(entry, point: Vector2)
	if self.renaming or self.filter ~= "" or self.selection:isPicking() or self.asset:isBase(entry.instance) then
		return
	end

	self.drag = { entry = entry, start = point, active = false, target = nil, items = nil, ghost = nil }
end

function Hierarchy:getEntryAt(point: Vector2)
	local listPosition = self.list.AbsolutePosition
	local listSize = self.list.AbsoluteSize

	if point.Y < listPosition.Y or point.Y > listPosition.Y + listSize.Y or point.X < listPosition.X or point.X > listPosition.X + listSize.X then
		return nil, false
	end

	for _, entry in self.entries do
		local row = entry.row

		if row then
			local position = row.AbsolutePosition
			local size = row.AbsoluteSize

			if point.Y >= position.Y and point.Y < position.Y + size.Y then
				return entry, true
			end
		end
	end

	return nil, true
end

function Hierarchy:canDropAny(items: { Instance }, target): boolean
	for _, item in items do
		if self:canDrop(item, target) then
			return true
		end
	end

	return false
end

function Hierarchy:updateDrag(point: Vector2)
	local drag = self.drag

	if not drag.active then
		if (point - drag.start).Magnitude < Hierarchy.dragThreshold then
			return
		end

		drag.active = true
		drag.items = self:getDragItems(drag.entry)
		drag.ghost = self.ghostTemplate:Clone()
		drag.ghost.Text = if #drag.items == 1 then drag.items[1].Name else string.format("%d objects", #drag.items)
		drag.ghost.Parent = self.context.root
	end

	local scale = self.context.getScale()
	local origin = self.context.root.AbsolutePosition
	local offset = Hierarchy.dragOffset

	drag.ghost.Position = UDim2.fromOffset((point.X - origin.X) / scale + offset.X, (point.Y - origin.Y) / scale + offset.Y)

	local hovered = self:getEntryAt(point)
	local target = if hovered and self:canDropAny(drag.items, hovered) then hovered else nil

	if target ~= drag.target then
		local previous = drag.target

		drag.target = target

		if previous then
			self:styleRow(previous)
		end

		if target and target.row then
			target.row:SetAttribute("ThemeBg", "MenuSel")
			target.row.BackgroundColor3 = configuration.Colors.Light
			target.row.BackgroundTransparency = Hierarchy.dropTransparency
		end
	end
end

function Hierarchy:cancelDrag()
	local drag = self.drag

	self.drag = nil

	if drag and drag.ghost then
		drag.ghost:Destroy()
	end

	if drag and drag.target then
		self:styleRow(drag.target)
	end
end

function Hierarchy:moveInto(items: { Instance }, target)
	local organizer = self.asset:getOrganizer()
	local destination = target.instance

	self.context.history:run("Move", function()
		if target.isFolder then
			organizer:moveInto(items, destination)
			return
		end

		for _, item in items do
			if self:canDrop(item, target) then
				local world = if item:IsA("Attachment") then item.WorldCFrame else nil

				if organizer then
					organizer:moveOut({ item })
				end

				item.Parent = destination

				if world then
					(item :: Attachment).WorldCFrame = world
				end
			end
		end
	end)

	self.collapsed[destination] = false
end

function Hierarchy:moveOut(items: { Instance })
	local organizer = self.asset:getOrganizer()
	local effects = self.asset:getEffects()

	self.context.history:run("Move", function()
		for _, item in items do
			if organizer and organizer:getOwner(item) then
				organizer:moveOut({ item })
			elseif effects and item:IsA("PVInstance") and item.Parent ~= effects and not self:isFolder(item) then
				item.Parent = effects
			end
		end
	end)
end

function Hierarchy:finishDrag(point: Vector2)
	local drag = self.drag

	if not drag or not drag.active then
		self.drag = nil
		return
	end

	local hovered, inside = self:getEntryAt(point)
	local target = drag.target
	local items = drag.items

	self:cancelDrag()
	self.suppressUntil = os.clock() + Hierarchy.clickSuppressTime

	if target then
		self:moveInto(items, target)
	elseif inside and not hovered then
		self:moveOut(items)
	else
		return
	end

	self:rebuild()
end

function Hierarchy:onActivated(entry)
	if self.renaming or os.clock() < self.suppressUntil then
		return
	end

	local now = os.clock()
	local isDouble = self.lastClicked == entry.instance and now - self.lastClickTime <= configuration.Create.doubleClickTime
	local picking = self.selection:isPicking()

	if isDouble and not picking then
		self.lastClickTime = 0
		self:beginRename(entry)
		return
	end

	if not picking and self:isModifierDown(Enum.KeyCode.LeftShift, Enum.KeyCode.RightShift) then
		self:selectRange(entry)
		self.lastClickTime = 0
		return
	end

	self.lastClickTime = now
	self.lastClicked = entry.instance

	if not picking and self:isModifierDown(Enum.KeyCode.LeftControl, Enum.KeyCode.RightControl) then
		local current = self.selection:get()
		local members = self:resolve(entry)
		local removing = entry.selected

		for _, member in members do
			local index = table.find(current, member)

			if removing and index then
				table.remove(current, index)
			elseif not removing and not index then
				table.insert(current, member)
			end
		end

		self.selection:set(current)
		return
	end

	self.selection:set(self:resolve(entry))
end

function Hierarchy:canRename(entry): boolean
	return not self.asset:isBase(entry.instance)
end

function Hierarchy:beginRename(entry)
	self:endRename(false)

	local row = entry.row

	if not row or not self:canRename(entry) then
		return
	end

	local box = row.Rename

	box.Text = entry.instance.Name
	box.Visible = true
	row.Label.Visible = false
	self.renaming = { entry = entry, box = box }

	self.renaming.connection = box.FocusLost:Connect(function(enterPressed)
		self:endRename(enterPressed)
	end)

	box:CaptureFocus()
	box.SelectionStart = 1
	box.CursorPosition = #box.Text + 1
end

function Hierarchy:endRename(apply: boolean)
	local renaming = self.renaming

	if not renaming then
		return
	end

	self.renaming = nil
	renaming.connection:Disconnect()

	local entry = renaming.entry
	local box = renaming.box
	local text = string.gsub(box.Text, "^%s*(.-)%s*$", "%1")

	if box.Parent then
		box.Visible = false
		box:ReleaseFocus(false)
	end

	if entry.row and entry.row.Parent then
		entry.row.Label.Visible = true
	end

	if apply and text ~= "" and entry.instance.Parent and text ~= entry.instance.Name then
		self.context.history:run("Rename", function()
			entry.instance.Name = text
		end)
	end
end

function Hierarchy:toggleHidden(entry)
	local hideManager = self.context.hideManager
	local hide = not self:isEntryHidden(entry)

	for _, instance in self:resolve(entry) do
		if hide then
			hideManager:hide(instance)
		else
			hideManager:show(instance)
		end
	end

	self:restyle()
end

function Hierarchy:getEditableRoots(): { Instance }
	local roots = {}

	for _, instance in self.selection:getRoots() do
		if self.asset:isEditable(instance) then
			table.insert(roots, instance)
		end
	end

	return roots
end

function Hierarchy:groupSelection()
	local organizer = self.asset:getOrganizer()
	local roots = self:getEditableRoots()

	if not organizer or #roots == 0 then
		self.context.notify("Select the objects to put in a folder first.")
		return
	end

	local record = self.context.history:run("Group", function()
		return organizer:createFolder(roots, { name = Hierarchy.folderName })
	end)

	self:rebuild()

	local entry = record and self.entryByInstance[record]

	if entry then
		self:beginRename(entry)
	end
end

function Hierarchy:ungroup(record: Instance)
	local organizer = self.asset:getOrganizer()

	if not organizer then
		return
	end

	self.context.history:run("Ungroup", function()
		organizer:ungroup(record)
	end)

	self:rebuild()
end

function Hierarchy:wrapInModel()
	local roots = {}

	for _, instance in self:getEditableRoots() do
		if instance:IsA("PVInstance") then
			table.insert(roots, instance)
		end
	end

	if #roots == 0 then
		self.context.notify("Select parts or models to group into a model.")
		return
	end

	local model = self.context.history:run("Group As Model", function()
		local group = Instance.new("Model")

		group.Name = Hierarchy.modelName
		group.Parent = roots[1].Parent

		for _, instance in roots do
			instance.Parent = group
		end

		return group
	end)

	if model then
		self.selection:set({ model })
	end
end

function Hierarchy:duplicateSelection()
	local organizer = self.asset:getOrganizer()
	local roots = self:getEditableRoots()

	if #roots == 0 then
		return
	end

	local clones = self.context.history:run("Duplicate", function()
		local created = {}

		for _, instance in roots do
			local clone = instance:Clone()

			clone.Parent = instance.Parent
			table.insert(created, clone)

			local owner = organizer and organizer:getOwner(instance)

			if owner then
				organizer:moveInto({ clone }, owner)
			end
		end

		return created
	end)

	if clones then
		self.selection:set(clones)
	end
end

function Hierarchy:deleteSelection()
	local roots = self:getEditableRoots()

	if #roots == 0 then
		return
	end

	self.context.history:run("Delete", function()
		for _, instance in roots do
			instance.Parent = nil
		end
	end)

	self.selection:set({})
end

function Hierarchy:selectChildren(entry)
	local instances = {}

	for _, root in self:resolve(entry) do
		for _, child in self:getChildren(root) do
			table.insert(instances, child)
		end
	end

	if #instances > 0 then
		self.collapsed[entry.instance] = false
		self.selection:set(instances)
		self:rebuild()
	end
end

function Hierarchy:getPinTargets(entry): { Instance }
	local targets = {}

	for _, instance in if entry.selected then self:getEditableRoots() else { entry.instance } do
		if instance.Parent and not self.asset:isBase(instance) then
			table.insert(targets, instance)
		end
	end

	if #targets == 0 then
		table.insert(targets, entry.instance)
	end

	return targets
end

function Hierarchy:togglePinned(targets: { Instance })
	if not PremiumGate.get():request(pinner.feature) then
		return
	end

	self.context.history:run("Pin", function()
		pinner.toggle(targets)
	end)

	self:rebuild()
end

function Hierarchy:openContextMenu(entry)
	if not entry.selected then
		self.selection:set(self:resolve(entry))
	end

	local items = {}

	if self:canRename(entry) then
		table.insert(items, {
			text = "Rename",
			callback = function()
				local current = self.entryByInstance[entry.instance]

				if current then
					self:beginRename(current)
				end
			end,
		})
	end

	table.insert(items, {
		text = "Duplicate",
		callback = function()
			self:duplicateSelection()
		end,
	})

	table.insert(items, {
		text = "Delete",
		callback = function()
			self:deleteSelection()
		end,
	})

	table.insert(items, { separator = true })

	table.insert(items, {
		text = "Group In Folder",
		icon = "folder",
		callback = function()
			self:groupSelection()
		end,
	})

	if entry.isFolder then
		table.insert(items, {
			text = "Ungroup Folder",
			callback = function()
				self:ungroup(entry.instance)
			end,
		})
	end

	table.insert(items, {
		text = "Group As Model",
		icon = "Model",
		callback = function()
			self:wrapInModel()
		end,
	})

	if not self.asset:isBase(entry.instance) then
		local targets = self:getPinTargets(entry)

		table.insert(items, {
			text = pinner.getLabel(targets),
			callback = function()
				self:togglePinned(targets)
			end,
		})
	end

	table.insert(items, { separator = true })

	if entry.hasChildren then
		table.insert(items, {
			text = "Select Children",
			callback = function()
				self:selectChildren(entry)
			end,
		})
	end

	table.insert(items, {
		text = "Frame In View",
		callback = function()
			self.context.frameSelection()
		end,
	})

	self.context.menu:open({
		position = userInputService:GetMouseLocation(),
		items = items,
		width = 160,
		search = false,
	})
end

function Hierarchy:getListParent(instance: Instance): Instance?
	local organizer = self.asset:getOrganizer()

	return if organizer then organizer:getListParent(instance) else instance.Parent
end

function Hierarchy:reveal(instance: Instance)
	local effects = self.asset:getEffects()

	if not effects or not instance:IsDescendantOf(effects) or self.filter ~= "" then
		return
	end

	local changed = false
	local current = self:getListParent(instance)
	local guard = 0

	while current and current ~= effects and guard < 64 do
		if not self:isExpanded(current, #self:getChildren(current)) then
			self.collapsed[current] = false
			changed = true
		end

		current = self:getListParent(current)
		guard += 1
	end

	if changed then
		self:rebuild()
	end

	local entry = self.entryByInstance[instance]

	if not entry then
		return
	end

	local rowHeight = configuration.Create.rowHeight
	local top = (entry.index - 1) * rowHeight
	local scale = self.context.getScale()
	local window = self.list.AbsoluteWindowSize.Y / scale

	if window <= 0 then
		window = Hierarchy.fallbackHeight
	end

	local canvas = self.list.CanvasPosition

	if top < canvas.Y then
		self.list.CanvasPosition = Vector2.new(canvas.X, top)
	elseif top + rowHeight > canvas.Y + window then
		self.list.CanvasPosition = Vector2.new(canvas.X, top + rowHeight - window)
	end
end

function Hierarchy:onSelectionChanged(instances: { Instance })
	if not self.active then
		return
	end

	local first = instances[1]

	if first and self.asset:isOpen() then
		self:reveal(first)
	end

	self:restyle()
end

function Hierarchy:clearProjects()
	for _, connection in self.projectConnections do
		connection:Disconnect()
	end

	table.clear(self.projectConnections)

	for _, row in self.projectRows do
		row:Destroy()
	end

	table.clear(self.projectRows)
end

function Hierarchy:refreshProjects()
	self:clearProjects()

	local projects = self.asset:listProjects()

	self.startPage.ProjectsTitle.Visible = #projects > 0

	for index, project in projects do
		local row = self.projectTemplate:Clone()

		row.LayoutOrder = index
		row.Label.Text = project.Name
		self.context.icons:apply(row.Icon, "project")
		row.Parent = self.startPage.Projects
		table.insert(self.projectRows, row)

		table.insert(self.projectConnections, row.Activated:Connect(function()
			self.context.openProject(project)
		end))
	end
end

function Hierarchy:destroy()
	self:stop()
	self:clearRows()
	self:clearProjects()

	for _, connection in self.connections do
		connection:Disconnect()
	end

	table.clear(self.connections)
end

return Hierarchy
