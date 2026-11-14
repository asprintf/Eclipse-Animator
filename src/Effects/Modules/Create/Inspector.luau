-- riftkuro & seven (from the VFX plugin Arc)
local configuration = require(script.Parent.Parent.Utility.configuration)
local valueCodec = require(script.Parent.Parent.Utility.valueCodec)
local Form = require(script.Parent.Form)
local PropertyFavorites = require(script.Parent.Parent.Utility.PropertyFavorites)
local PremiumGate = require(script.Parent.Parent.Premium.PremiumGate)

local userInputService = require(script.Parent.Parent.Utility.inputHub)

local Inspector = {}
Inspector.__index = Inspector

Inspector.componentKinds = {
	Vector3 = { "X", "Y", "Z" },
	Vector2 = { "X", "Y" },
	NumberRange = { "Min", "Max" },
}

Inspector.signedSequences = {
	Squash = true,
}

Inspector.hiddenPreviews = {
	MeshId = true,
	SoundId = true,
}

Inspector.textureTip = "Paste an asset id, or click the preview square to pick one of Roblox's built-in textures."
Inspector.emptyText = "Select something in the hierarchy or the viewport to edit it."
Inspector.unsupportedText = "The selection has nothing Create can edit."
Inspector.favoritePrefix = "Favorite."
Inspector.favoriteMenuWidth = 190

function Inspector.new(page: Frame, templates: Instance, context)
	local self = setmetatable({}, Inspector)

	self.page = page
	self.header = page.Header
	self.search = page.Search
	self.empty = page.Empty
	self.context = context
	self.access = context.access
	self.history = context.history
	self.form = Form.new(page.List, templates, context)
	self.targets = {}
	self.providers = {}
	self.actions = {}
	self.watchConnections = {}
	self.connections = {}
	self.subscriptions = {}
	self.favorites = PropertyFavorites.get()
	self.editing = false
	self.pendingRefresh = false
	self.pendingRebuild = false
	self.active = false

	self:bind()

	return self
end

function Inspector:bind()
	table.insert(self.connections, self.search:GetPropertyChangedSignal("Text"):Connect(function()
		self.form:setFilter(self.search.Text)
	end))

	table.insert(self.connections, self.header.NameBox.FocusLost:Connect(function(enterPressed)
		self:renameTargets(self.header.NameBox.Text, enterPressed)
	end))
end

function Inspector:addSectionProvider(provider)
	table.insert(self.providers, provider)
end

function Inspector:setAction(name: string, action)
	self.actions[name] = action
end

function Inspector:subscribe()
	if #self.subscriptions > 0 then
		return
	end

	self.favorites = PropertyFavorites.get()

	table.insert(self.subscriptions, self.favorites:onChanged(function()
		self:scheduleRebuild()
	end))

	local unlocked = self.favorites:isUnlocked()

	table.insert(self.subscriptions, PremiumGate.get():onChanged(function()
		local current = self.favorites:isUnlocked()

		if current ~= unlocked then
			unlocked = current
			self:scheduleRebuild()
		end
	end))
end

function Inspector:unsubscribe()
	for _, disconnect in self.subscriptions do
		disconnect()
	end

	table.clear(self.subscriptions)
end

function Inspector:openFavoriteMenu(name: string)
	self.context.menu:open({
		position = userInputService:GetMouseLocation(),
		items = {
			{
				text = self.favorites:getLabel(name),
				callback = function()
					self.favorites:request(name)
				end,
			},
		},
		width = Inspector.favoriteMenuWidth,
		search = false,
	})
end

function Inspector:start()
	self.active = true
	self:subscribe()
	self:setSelection(self.context.selection:get())
end

function Inspector:stop()
	self.active = false
	self:unsubscribe()
	self:finishEdit()
	self:unwatch()
	self.form:clear()
	table.clear(self.targets)
end

function Inspector:getTargets(): { Instance }
	return self.targets
end

function Inspector:isSupported(instance: Instance): boolean
	if #self.access:getSections(instance) > 0 then
		return true
	end

	for _, provider in self.providers do
		if provider:handles(instance) then
			return true
		end
	end

	return false
end

function Inspector:isSameTargets(instances: { Instance }): boolean
	if #instances ~= #self.targets then
		return false
	end

	for index, instance in instances do
		if self.targets[index] ~= instance then
			return false
		end
	end

	return true
end

function Inspector:setSelection(instances: { Instance })
	if not self.active then
		return
	end

	local supported = {}

	for _, instance in instances do
		if instance.Parent and self:isSupported(instance) then
			table.insert(supported, instance)
		end
	end

	self.selectionCount = #instances

	if self:isSameTargets(supported) and #supported > 0 then
		self.form:refresh()
		return
	end

	self:finishEdit()
	self.targets = supported
	self:watch()
	self:rebuild()
end

function Inspector:unwatch()
	for _, connection in self.watchConnections do
		connection:Disconnect()
	end

	table.clear(self.watchConnections)
end

function Inspector:getSignature(target: Instance): string
	local parts = {}

	for _, provider in self.providers do
		if provider.getSignature then
			table.insert(parts, provider:getSignature(target))
		end
	end

	return table.concat(parts, "|")
end

function Inspector:watch()
	self:unwatch()

	for index, target in self.targets do
		if index > configuration.Create.maxWatched then
			break
		end

		table.insert(self.watchConnections, target.Changed:Connect(function(property)
			if property == "Name" then
				self:updateHeader()
			end

			self:scheduleRefresh()
		end))

		local generatorAttribute = configuration.Create.generatorAttribute
		local generated = target:GetAttribute(generatorAttribute) ~= nil
		local signature = self:getSignature(target)

		table.insert(self.watchConnections, target.AttributeChanged:Connect(function(attribute)
			local present = target:GetAttribute(generatorAttribute) ~= nil
			local current = self:getSignature(target)

			if (attribute == generatorAttribute and present ~= generated) or current ~= signature then
				generated = present
				signature = current
				self:scheduleRebuild()
			else
				self:scheduleRefresh()
			end
		end))

		local mover = target

		if target:IsA("Model") then
			mover = target.PrimaryPart or target:FindFirstChildWhichIsA("BasePart", true)
		end

		if mover and (mover:IsA("BasePart") or mover:IsA("Attachment")) then
			table.insert(self.watchConnections, mover:GetPropertyChangedSignal("CFrame"):Connect(function()
				self:scheduleRefresh()
			end))
		end
	end
end

function Inspector:scheduleRefresh()
	if self.pendingRefresh then
		return
	end

	self.pendingRefresh = true

	task.defer(function()
		self.pendingRefresh = false

		if self.active and not self.pendingRebuild then
			self.form:refresh()
		end
	end)
end

function Inspector:scheduleRebuild()
	if self.pendingRebuild then
		return
	end

	self.pendingRebuild = true

	task.defer(function()
		self.pendingRebuild = false

		if self.active then
			self:rebuild()
		end
	end)
end

function Inspector:getAliveTargets(): { Instance }
	local alive = {}

	for _, target in self.targets do
		if target.Parent then
			table.insert(alive, target)
		end
	end

	return alive
end

function Inspector:readShared(name: string)
	local targets = self.targets
	local first = targets[1]

	if not first then
		return false
	end

	local success, value = self.access:read(first, name)

	if not success then
		return false
	end

	local kind = typeof(value)
	local mixed = false
	local values = nil

	for index = 2, #targets do
		local otherSuccess, other = self.access:read(targets[index], name)

		if not otherSuccess then
			return false
		end

		local otherKind = typeof(other)

		if otherKind ~= kind and not ((kind == "nil" and otherKind == "Instance") or (kind == "Instance" and otherKind == "nil")) then
			return false
		end

		if not self.access:equals(value, other) then
			mixed = true
			values = values or { value }
			table.insert(values, other)
		end
	end

	local parts = nil
	local components = Inspector.componentKinds[kind]

	if mixed and components and values then
		parts = {}

		for _, component in components do
			for _, other in values do
				if math.abs(other[component] - value[component]) > self.access.tolerance then
					parts[component] = true
					break
				end
			end
		end
	end

	return true, value, mixed, parts
end

function Inspector:finishEdit()
	if self.editing then
		self.editing = false
		self.editingProperty = nil
		self.history:finish()
	end
end

function Inspector:apply(name: string, value, final: boolean, component: string?, typed: number?)
	if self.editing and self.editingProperty ~= name then
		self:finishEdit()
	end
	if not self.editing then
		self.editing = true
		self.editingProperty = name
		if name == "MeshId" then
			self.history:begin("Edit " .. self.access:getLabel(name))
		else
			self.history:beginProperties("Edit " .. self.access:getLabel(name), self.access, self.targets, { name })
		end
	end

	for _, target in self.targets do
		if target.Parent then
			local applied = value

			if component and value ~= nil then
				local success, current = self.access:read(target, name)

				if success and current ~= nil then
					applied = self.access:withComponent(current, component, if typed ~= nil then typed else value[component])
				end
			end

			self.access:write(target, name, applied)
		end
	end

	if final then
		self:finishEdit()
	end
end

function Inspector:createDescriptor(name: string, favorite: boolean?)
	local shared, value, mixed, parts = self:readShared(name)

	if not shared then
		return nil
	end

	local kind = self.access:getKind(name, value)

	if not kind then
		return nil
	end

	local meta = self.access:getMeta(name) or {}
	local ranges = configuration.PropertyRanges
	local settings = self.context.settings

	local descriptor = {
		id = if favorite then Inspector.favoritePrefix .. name else name,
		label = if favorite then self.access:getLabel(name) else self.favorites:decorate(name, self.access:getLabel(name)),
		onLabelMenu = function()
			self:openFavoriteMenu(name)
		end,
		kind = kind,
		value = value,
		mixed = mixed,
		parts = parts,
		range = ranges.ranges[name],
		integer = meta.integer == true or ranges.integers[name] == true,
		className = meta.className,
		graphMaximum = configuration.Create.Schema.sequenceMaximums[name],
		signed = Inspector.signedSequences[name],
		preview = not Inspector.hiddenPreviews[name],
		tip = configuration.Create.Schema.tips[name],
		read = function()
			local _, current, currentMixed, currentParts = self:readShared(name)

			return current, currentMixed, currentParts
		end,
		onChange = function(changed, final, component, typed)
			self:apply(name, changed, final, component, typed)
		end,
	}

	if meta.increment and settings then
		descriptor.getStep = function()
			return settings:getIncrement(meta.increment)
		end
	end

	if kind == "instance" then
		descriptor.accepts = function(instance: Instance)
			return table.find(self.targets, instance) == nil
		end
	end

	if kind == "asset" and descriptor.preview then
		descriptor.tip = Inspector.textureTip
		descriptor.onPreview = function(anchor: GuiObject)
			self:openTextureMenu(name, anchor)
		end
	end

	if kind == "text" and typeof(value) ~= "string" then
		local sample = value

		descriptor.format = valueCodec.format
		descriptor.parse = function(text: string)
			return valueCodec.parse(text, sample)
		end
	end

	return descriptor
end

function Inspector:openTextureMenu(name: string, anchor: GuiObject)
	local items = { { text = "Built-in Textures", disabled = true } }

	for _, texture in configuration.Create.Blocks.textureList do
		table.insert(items, {
			text = texture.label,
			image = texture.image,
			callback = function()
				self:apply(name, texture.image, true)
			end,
		})
	end

	self.context.menu:toggle({ anchor = anchor, items = items, width = 160, search = false })
end

function Inspector:getAction(name: string?)
	local action = name and self.actions[name]

	if not action then
		return nil
	end

	return {
		text = action.text,
		tip = action.tip,
		callback = function(button)
			action.callback(self:getAliveTargets(), button)
		end,
	}
end

function Inspector:isHiddenProperty(name: string): boolean
	for _, provider in self.providers do
		if provider.hidesProperty then
			for _, target in self.targets do
				if provider:hidesProperty(target, name) then
					return true
				end
			end
		end
	end

	return false
end

function Inspector:buildSections()
	local sections = {}
	local first = self.targets[1]

	if not first then
		return sections
	end

	local favorites = {}

	for _, name in self.favorites:list() do
		local descriptor = if self:isHiddenProperty(name) then nil else self:createDescriptor(name, true)

		if descriptor then
			table.insert(favorites, descriptor)
		end
	end

	if #favorites > 0 then
		table.insert(sections, {
			title = PropertyFavorites.sectionTitle,
			key = "Inspect.Favorites",
			fields = favorites,
		})
	end

	local trailing = {}

	for _, provider in self.providers do
		for _, section in provider:getSections(self.targets) do
			table.insert(if section.after then trailing else sections, section)
		end
	end

	for _, section in self.access:getSections(first) do
		local fields = {}

		for _, name in section.properties do
			local descriptor = if self:isHiddenProperty(name) then nil else self:createDescriptor(name)

			if descriptor then
				table.insert(fields, descriptor)
			end
		end

		if #fields > 0 then
			table.insert(sections, {
				title = section.title,
				key = "Inspect." .. section.title,
				collapsed = section.collapsed,
				action = self:getAction(section.action),
				fields = fields,
			})
		end
	end

	for _, section in trailing do
		table.insert(sections, section)
	end

	return sections
end

function Inspector:isSameClass(): boolean
	local className = self.targets[1].ClassName

	for _, target in self.targets do
		if target.ClassName ~= className then
			return false
		end
	end

	return true
end

function Inspector:updateHeader()
	local count = #self.targets
	local header = self.header
	local nameBox = header.NameBox

	if count == 0 then
		return
	end

	local first = self.targets[1]

	if count == 1 then
		self.context.icons:applyInstance(header.Icon, first)
		header.Class.Text = first.ClassName

		if not nameBox:IsFocused() then
			nameBox.Text = first.Name
		end

		nameBox.PlaceholderText = ""

		return
	end

	local sameClass = self:isSameClass()

	if sameClass then
		self.context.icons:applyInstance(header.Icon, first)
		header.Class.Text = first.ClassName
	else
		self.context.icons:apply(header.Icon, "mixed")
		header.Class.Text = "Mixed"
	end

	if not nameBox:IsFocused() then
		nameBox.Text = ""
	end

	nameBox.PlaceholderText = string.format("%d objects", count)
end

function Inspector:renameTargets(text: string, apply: boolean)
	local trimmed = string.gsub(text, "^%s*(.-)%s*$", "%1")
	local targets = self:getAliveTargets()

	if not apply or trimmed == "" or #targets == 0 then
		self:updateHeader()
		return
	end

	self.history:run("Rename", function()
		for _, target in targets do
			if not (self.context.asset and self.context.asset:isBase(target)) then
				target.Name = trimmed
			end
		end
	end)

	self:updateHeader()
end

function Inspector:rebuild()
	local hasTargets = #self.targets > 0

	self.header.Visible = hasTargets
	self.search.Visible = hasTargets
	self.page.List.Visible = hasTargets
	self.empty.Visible = not hasTargets
	self.empty.Text = if (self.selectionCount or 0) > 0 then Inspector.unsupportedText else Inspector.emptyText

	if not hasTargets then
		self.form:clear()
		return
	end

	self:updateHeader()
	self.form:setSections(self:buildSections())
end

function Inspector:refresh()
	self.form:refresh()
end

function Inspector:destroy()
	self:stop()
	self.form:destroy()

	for _, connection in self.connections do
		connection:Disconnect()
	end

	table.clear(self.connections)
end

return Inspector
