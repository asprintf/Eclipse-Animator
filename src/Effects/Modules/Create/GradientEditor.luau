-- riftkuro & seven (from the VFX plugin Arc)
local userInputService = require(script.Parent.Parent.Utility.inputHub)

local configuration = require(script.Parent.Parent.Utility.configuration)
local valueCodec = require(script.Parent.Parent.Utility.valueCodec)
local Drawer = require(script.Parent.Drawer)
local sequenceTools = require(script.Parent.sequenceTools)

local GradientEditor = Drawer.extend()

GradientEditor.defaultTitle = "Gradient"
GradientEditor.hintText = "Click the bar to add. Drag markers. %s deletes the selected one."
GradientEditor.selectedSize = UDim2.fromOffset(12, 14)
GradientEditor.normalSize = UDim2.fromOffset(10, 13)

function GradientEditor.new(frame: Frame, root: GuiObject, templates: Instance, group: { any }, colors)
	local self = setmetatable({}, GradientEditor)

	Drawer.init(self, frame, root, group, frame.Header.CloseGradient)

	self.templates = templates
	self.colors = colors
	self.bar = frame.Bar
	self.fill = frame.Bar.Fill
	self.markerContainer = frame.Markers
	self.timeBox = frame.Point.Time.Box
	self.swatch = frame.Point.Swatch
	self.hexBox = frame.Point.Hex
	self.points = {}
	self.markers = {}
	self.markerConnections = {}
	self.selected = 1
	self.armed = false
	self.dragIndex = nil
	self.dragMoved = false
	self.colorDirty = false
	self.original = nil
	self.changeHandler = nil

	self:buildPresets()
	self:bind()

	return self
end

function GradientEditor:buildPresets()
	local container = self.frame.Presets

	for index, preset in configuration.Create.Sequences.gradients do
		local button = self.templates.GradientPreset:Clone()
		local sequence = sequenceTools.gradientFromPreset(preset)

		button.Name = "Preset"
		button.LayoutOrder = index
		button.Fill.Color = sequence
		button.Parent = container

		self:connect(button.Activated, function()
			self:applySequence(sequence)
		end)
	end
end

function GradientEditor:bind()
	local frame = self.frame

	self:connect(self.bar.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 and not self.dragIndex then
			self:addPoint(self:toTime(input.Position.X))
		end
	end)

	self:connect(userInputService.InputChanged, function(input)
		if self.dragIndex and input.UserInputType == Enum.UserInputType.MouseMovement then
			self:dragTo(self:toTime(input.Position.X))
		end
	end)

	self:connect(userInputService.InputEnded, function(input)
		if self.dragIndex and input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:finishDrag()
		end
	end)

	self:connect(userInputService.InputBegan, function(input)
		self:onInput(input)
	end)

	self:connect(self.timeBox.FocusLost, function()
		local number = valueCodec.readNumbers(self.timeBox.Text)[1]
		local index = self.selected
		local point = self.points[index]

		if number and point and index > 1 and index < #self.points then
			local gap = sequenceTools.minimumGap

			point.time = math.clamp(number, self.points[index - 1].time + gap, self.points[index + 1].time - gap)
			self:render()
			self:emit(true)
		else
			self:render()
		end
	end)

	self:connect(self.hexBox.FocusLost, function()
		local color = self:parseColor(self.hexBox.Text)
		local point = self.points[self.selected]

		if color and point then
			point.color = color
			self:render()
			self:emit(true)
		else
			self:render()
		end
	end)

	self:connect(self.swatch.Activated, function()
		self:openColor()
	end)

	self:connect(frame.Actions.CopyGradient.Activated, function()
		sequenceTools.copy(self:getSequence())
	end)

	self:connect(frame.Actions.PasteGradient.Activated, function()
		local copied = sequenceTools.paste("ColorSequence")

		if copied then
			self:applySequence(copied)
		end
	end)

	self:connect(frame.Actions.FlipGradient.Activated, function()
		self:applySequence(sequenceTools.flipColor(self:getSequence()))
	end)

	self:connect(frame.Actions.SpreadGradient.Activated, function()
		self:applySequence(sequenceTools.spreadColor(self:getSequence()))
	end)

	self:connect(frame.Actions.ResetGradient.Activated, function()
		if self.original then
			self:applySequence(self.original)
		end
	end)
end

function GradientEditor:onInput(input: InputObject)
	if not self.armed or not self:isOpen() then
		return
	end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if not self:isInside(input) then
			self.armed = false
		end
	elseif self:isDeleteInput(input) then
		self:closeColor()
		self:removePoint(self.selected)
	end
end

function GradientEditor:isArmed(): boolean
	return self.armed
end

function GradientEditor:parseColor(text: string): Color3?
	local hex = string.match(text, "^%s*#?(%x%x%x%x%x%x)%s*$")

	if hex then
		local success, color = pcall(Color3.fromHex, hex)

		return if success then color else nil
	end

	local numbers = valueCodec.readNumbers(text)

	if #numbers >= 3 then
		return Color3.fromRGB(math.clamp(numbers[1], 0, 255), math.clamp(numbers[2], 0, 255), math.clamp(numbers[3], 0, 255))
	end

	return nil
end

function GradientEditor:isDragging(): boolean
	return self.dragIndex ~= nil or self.colorDirty
end

function GradientEditor:getSequence(): ColorSequence
	return sequenceTools.fromColorPoints(self.points)
end

function GradientEditor:toTime(x: number): number
	local position = self.bar.AbsolutePosition.X
	local width = math.max(self.bar.AbsoluteSize.X, 1)

	return math.clamp((x - position) / width, 0, 1)
end

function GradientEditor:addPoint(time: number)
	if #self.points >= configuration.Create.maxSequencePoints or time <= 0 or time >= 1 then
		return
	end

	local point = { time = time, color = sequenceTools.evaluateColor(self:getSequence(), time) }

	table.insert(self.points, point)

	table.sort(self.points, function(a, b)
		return a.time < b.time
	end)

	self.selected = table.find(self.points, point) or 1
	self.armed = true
	self.dragIndex = self.selected
	self.dragMoved = true
	self:render()
	self:emit(false)
end

function GradientEditor:beginDrag(index: number)
	self.selected = index
	self.armed = true
	self.dragIndex = index
	self.dragMoved = false
	self:render()
end

function GradientEditor:dragTo(time: number)
	local index = self.dragIndex
	local point = self.points[index]

	if not point or index == 1 or index == #self.points then
		return
	end

	local gap = sequenceTools.minimumGap

	point.time = math.clamp(time, self.points[index - 1].time + gap, self.points[index + 1].time - gap)
	self.dragMoved = true
	self:render()
	self:emit(false)
end

function GradientEditor:finishDrag()
	local moved = self.dragMoved

	self.dragIndex = nil
	self.dragMoved = false

	if moved then
		self:emit(true)
	end
end

function GradientEditor:removePoint(index: number)
	if index == 1 or index == #self.points or #self.points <= 2 then
		return
	end

	table.remove(self.points, index)
	self.selected = math.clamp(self.selected, 1, #self.points)
	self.armed = false
	self.dragIndex = nil
	self:render()
	self:emit(true)
end

function GradientEditor:openColor()
	local point = self.points[self.selected]

	if not point then
		return
	end

	self.colorDirty = false

	self.colors:toggle({
		owner = self,
		anchor = self.swatch,
		color = point.color,
		title = "Gradient Colour",
		onChanged = function(color: Color3)
			point.color = color
			self.colorDirty = true
			self:render()
			self:emit(false)
		end,
		onClosed = function()
			if self.colorDirty then
				self.colorDirty = false
				self:emit(true)
			end
		end,
	})
end

function GradientEditor:closeColor()
	if self.colors:isOpen() and self.colors:getOwner() == self then
		self.colors:close()
	end
end

function GradientEditor:emit(final: boolean)
	if self.changeHandler then
		self.changeHandler(self:getSequence(), final)
	end
end

function GradientEditor:applySequence(sequence: ColorSequence)
	self:closeColor()
	self.points = sequenceTools.toColorPoints(sequence)
	self.selected = math.clamp(self.selected, 1, #self.points)
	self:render()
	self:emit(true)
end

function GradientEditor:setSequence(sequence: ColorSequence)
	self.points = sequenceTools.toColorPoints(sequence)
	self.selected = math.clamp(self.selected, 1, #self.points)
	self:render()
end

function GradientEditor:bindMarker(marker: GuiButton)
	if self.markerConnections[marker] then
		return
	end

	self.markerConnections[marker] = {
		marker.MouseButton1Down:Connect(function()
			self:closeColor()
			self:beginDrag(marker:GetAttribute("Index"))
		end),
		marker.MouseButton2Click:Connect(function()
			self:closeColor()
			self:removePoint(marker:GetAttribute("Index"))
		end),
	}
end

function GradientEditor:render()
	local colors = configuration.Colors

	self.fill.Color = self:getSequence()

	for index, point in self.points do
		local marker = self.markers[index]

		if not marker then
			marker = self.templates.GradientMarker:Clone()
			marker.Parent = self.markerContainer
			self.markers[index] = marker
			self:bindMarker(marker)
		end

		local isSelected = index == self.selected
		local stroke = marker:FindFirstChildOfClass("UIStroke")

		marker:SetAttribute("Index", index)
		marker.Visible = true
		marker.Position = UDim2.fromScale(point.time, 0)
		marker:SetAttribute("EclipseFXValueColor", true)
		marker.BackgroundColor3 = point.color
		marker.Size = if isSelected then GradientEditor.selectedSize else GradientEditor.normalSize
		marker.ZIndex = if isSelected then 3 else 2

		if stroke then
			stroke:SetAttribute("ThemeStrk", if isSelected then "MenuSel" else "Txt")
			stroke.Color = if isSelected then colors.Light else colors.Text
			stroke.Thickness = if isSelected then 2 else 1
		end
	end

	for index = #self.points + 1, #self.markers do
		self.markers[index].Visible = false
	end

	local selected = self.points[self.selected]

	if not selected then
		return
	end

	self.swatch.BackgroundColor3 = selected.color

	if not self.timeBox:IsFocused() then
		self.timeBox.Text = valueCodec.round(selected.time)
	end

	if not self.hexBox:IsFocused() then
		self.hexBox.Text = "#" .. string.upper(selected.color:ToHex())
	end
end

function GradientEditor:open(options)
	self:closeColor()
	self.changeHandler = nil
	self:show(options.owner)

	self.changeHandler = options.onChange
	self.original = options.sequence
	self.points = sequenceTools.toColorPoints(options.sequence)
	self.selected = 1
	self.armed = false
	self.dragIndex = nil
	self.frame.Header.Title.Text = options.title or GradientEditor.defaultTitle
	self.frame.Hint.Text = string.format(GradientEditor.hintText, self:getDeleteKeyName())
	self:render()
end

function GradientEditor:toggle(options)
	if self:isOpen() and self.owner == options.owner then
		self:close()
		return
	end

	self:open(options)
end

function GradientEditor:close()
	if self.dragIndex then
		self:finishDrag()
	end

	self:closeColor()
	self.armed = false
	self.changeHandler = nil
	self:hide()
end

function GradientEditor:destroy()
	for _, connections in self.markerConnections do
		for _, connection in connections do
			connection:Disconnect()
		end
	end

	table.clear(self.markerConnections)
	Drawer.destroy(self)
end

return GradientEditor
