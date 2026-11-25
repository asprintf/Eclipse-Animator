-- riftkuro & seven (from the VFX plugin Arc)
local userInputService = require(script.Parent.Parent.Utility.inputHub)

local configuration = require(script.Parent.Parent.Utility.configuration)
local fieldKinds = require(script.Parent.fieldKinds)

local Form = {}
Form.__index = Form

Form.expandedText = "v"
Form.collapsedText = ">"
Form.scrubThreshold = 3
Form.fineFactor = 0.1

function Form.new(list: ScrollingFrame, templates: Instance, context)
	local self = setmetatable({}, Form)

	self.list = list
	self.templates = templates
	self.context = context
	self.entries = {}
	self.collapsed = {}
	self.filter = ""
	self.scrub = nil
	self.connections = {}
	self.entryConnections = {}

	self:bind()

	return self
end

function Form:bind()
	table.insert(self.connections, userInputService.InputChanged:Connect(function(input)
		if self.scrub and input.UserInputType == Enum.UserInputType.MouseMovement then
			self:updateScrub(input.Position.X)
		end
	end))

	table.insert(self.connections, userInputService.InputEnded:Connect(function(input)
		if self.scrub and input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:finishScrub()
		end
	end))
end

function Form:bindScrub(field, handle: GuiObject?, getValue: () -> number?, setValue: (number, boolean) -> ())
	if not handle then
		return
	end

	field:connect(handle.InputBegan, function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
			return
		end

		local start = getValue()

		if start == nil then
			return
		end

		self.scrub = {
			field = field,
			start = start,
			origin = input.Position.X,
			sensitivity = field:getSensitivity(start),
			setValue = setValue,
			moved = false,
			last = start,
		}
	end)
end

function Form:isFine(): boolean
	return userInputService:IsKeyDown(Enum.KeyCode.LeftShift) or userInputService:IsKeyDown(Enum.KeyCode.RightShift)
end

function Form:updateScrub(x: number)
	local scrub = self.scrub
	local delta = x - scrub.origin

	if not scrub.moved then
		if math.abs(delta) < Form.scrubThreshold then
			return
		end

		scrub.moved = true
	end

	local factor = if self:isFine() then Form.fineFactor else 1

	scrub.last = scrub.start + delta * scrub.sensitivity * factor
	scrub.setValue(scrub.last, false)
end

function Form:finishScrub()
	local scrub = self.scrub

	self.scrub = nil

	if scrub and scrub.moved then
		scrub.setValue(scrub.last, true)
	end
end

function Form:isScrubbing(): boolean
	return self.scrub ~= nil and self.scrub.moved
end

function Form:getKey(section): string
	return section.key or section.title
end

function Form:isCollapsed(section): boolean
	local stored = self.collapsed[self:getKey(section)]

	if stored ~= nil then
		return stored
	end

	return section.collapsed == true
end

function Form:createHeader(section, order: number)
	local header = self.templates.Section:Clone()

	header.Title.Text = section.title
	header.LayoutOrder = order

	table.insert(self.entryConnections, header.Activated:Connect(function()
		self.collapsed[self:getKey(section)] = not self:isCollapsed(section)
		self:applyVisibility()
	end))

	local action = section.action

	if action then
		header.Action.Visible = true
		header.Action.Label.Text = action.text

		table.insert(self.entryConnections, header.Action.Activated:Connect(function()
			action.callback(header.Action)
		end))

		if action.tip and self.context.hover then
			local hover = self.context.hover

			table.insert(self.entryConnections, header.Action.MouseEnter:Connect(function()
				hover:showText(header.Action, action.tip)
			end))

			table.insert(self.entryConnections, header.Action.MouseLeave:Connect(function()
				if hover.current == header.Action then
					hover:hide()
				end
			end))
		end
	end

	header.Parent = self.list

	return header
end

function Form:setSections(sections)
	local canvas = self.list.CanvasPosition

	self:clear()

	local order = 0

	for _, section in sections do
		order += 1

		local entry = {
			section = section,
			header = if section.title then self:createHeader(section, order) else nil,
			fields = {},
		}

		for _, descriptor in section.fields do
			local Class = fieldKinds[descriptor.kind]

			if Class then
				order += 1

				local ok, field = pcall(Class.create, Class, self, descriptor)

				if ok and field and field.row then
					field.row.LayoutOrder = order
					field.row.Parent = self.list
					table.insert(entry.fields, field)
				elseif not ok then
					warn("Field " .. tostring(descriptor.label or descriptor.id) .. " could not load: " .. tostring(field))
				end
			end
		end

		table.insert(self.entries, entry)
	end

	self:applyVisibility()
	self.list.CanvasPosition = canvas
end

function Form:matches(field): boolean
	if self.filter == "" then
		return true
	end

	local descriptor = field.descriptor
	local text = string.lower((descriptor.label or "") .. " " .. (descriptor.id or "") .. " " .. (descriptor.keywords or ""))

	return string.find(text, self.filter, 1, true) ~= nil
end

function Form:applyVisibility()
	local filtering = self.filter ~= ""

	for _, entry in self.entries do
		local section = entry.section
		local collapsed = not filtering and self:isCollapsed(section)
		local titleMatches = filtering and section.title ~= nil and string.find(string.lower(section.title), self.filter, 1, true) ~= nil
		local anyVisible = false

		for _, field in entry.fields do
			local visible = not collapsed and (titleMatches or self:matches(field))

			field.row.Visible = visible
			anyVisible = anyVisible or visible
		end

		if entry.header then
			entry.header.Visible = not filtering or anyVisible
			entry.header.Arrow.Text = if collapsed then Form.collapsedText else Form.expandedText
		end
	end
end

function Form:setFilter(text: string)
	local filter = string.lower(string.gsub(text, "^%s*(.-)%s*$", "%1"))

	if filter == self.filter then
		return
	end

	self.filter = filter
	self:applyVisibility()
end

function Form:refresh()
	for _, entry in self.entries do
		for _, field in entry.fields do
			pcall(field.refresh, field)
		end
	end
end

function Form:getField(id: string)
	for _, entry in self.entries do
		for _, field in entry.fields do
			if field.descriptor.id == id then
				return field
			end
		end
	end

	return nil
end

function Form:getFieldCount(): number
	local count = 0

	for _, entry in self.entries do
		count += #entry.fields
	end

	return count
end

function Form:clear()
	self.scrub = nil

	for _, connection in self.entryConnections do
		connection:Disconnect()
	end

	table.clear(self.entryConnections)

	for _, entry in self.entries do
		for _, field in entry.fields do
			field:destroy()
		end

		if entry.header then
			entry.header:Destroy()
		end
	end

	table.clear(self.entries)

	local menu = self.context.menu

	if menu and menu:isOpen() and typeof(menu:getOwner()) == "table" and menu:getOwner().form == self then
		menu:close()
	end

	local colors = self.context.colors

	if colors and colors:isOpen() and typeof(colors:getOwner()) == "table" and colors:getOwner().form == self then
		colors:close()
	end
end

function Form:destroy()
	self:clear()

	for _, connection in self.connections do
		connection:Disconnect()
	end

	table.clear(self.connections)
end

return Form
