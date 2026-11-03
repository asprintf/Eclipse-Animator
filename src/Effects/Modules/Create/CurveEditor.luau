-- riftkuro & seven (from the VFX plugin Arc)
local userInputService = require(script.Parent.Parent.Utility.inputHub)

local configuration = require(script.Parent.Parent.Utility.configuration)
local valueCodec = require(script.Parent.Parent.Utility.valueCodec)
local Drawer = require(script.Parent.Drawer)
local sequenceTools = require(script.Parent.sequenceTools)

local CurveEditor = Drawer.extend()

CurveEditor.pickRadius = 8
CurveEditor.lineThickness = 2
CurveEditor.bandWidth = 3
CurveEditor.headroom = 1.15
CurveEditor.minimumMaximum = 0.001
CurveEditor.defaultTitle = "Curve"
CurveEditor.hintText = "Click to add. Drag to move. %s deletes the selected point."

function CurveEditor.new(frame: Frame, root: GuiObject, templates: Instance, group: { any })
	local self = setmetatable({}, CurveEditor)

	Drawer.init(self, frame, root, group, frame.Header.CloseCurve)

	self.templates = templates
	self.graph = frame.Graph
	self.lineContainer = frame.Graph.Lines
	self.pointContainer = frame.Graph.Points
	self.bandContainer = frame.Graph.Bands
	self.timeBox = frame.Point.Time.Box
	self.valueBox = frame.Point.Value.Box
	self.envelopeBox = frame.Point.Envelope.Box
	self.maximumBox = frame.Range.Maximum.Box
	self.points = {}
	self.lines = {}
	self.handles = {}
	self.bands = {}
	self.handleConnections = {}
	self.maximum = 1
	self.minimum = 0
	self.signed = false
	self.selected = 1
	self.armed = false
	self.dragIndex = nil
	self.dragMoved = false
	self.original = nil
	self.changeHandler = nil

	self:buildPresets()
	self:bind()

	return self
end

function CurveEditor:buildPresets()
	local container = self.frame.Presets

	for index, preset in configuration.Create.Sequences.curves do
		local button = self.templates.PresetButton:Clone()

		button.Name = "Preset"
		button.LayoutOrder = index
		button.Label.Text = preset.label
		button.Label.TextSize = 11
		button.Parent = container

		self:connect(button.Activated, function()
			self:applySequence(sequenceTools.fromPreset(preset, self:getPresetScale()))
		end)
	end
end

function CurveEditor:bind()
	local frame = self.frame

	self:connect(self.graph.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 and not self.dragIndex then
			self:pressGraph(Vector2.new(input.Position.X, input.Position.Y))
		end
	end)

	self:connect(userInputService.InputChanged, function(input)
		if self.dragIndex and input.UserInputType == Enum.UserInputType.MouseMovement then
			self:dragTo(Vector2.new(input.Position.X, input.Position.Y))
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
		self:editSelected("time", self.timeBox.Text)
	end)

	self:connect(self.valueBox.FocusLost, function()
		self:editSelected("value", self.valueBox.Text)
	end)

	self:connect(self.envelopeBox.FocusLost, function()
		self:editSelected("envelope", self.envelopeBox.Text)
	end)

	self:connect(self.maximumBox.FocusLost, function()
		local number = valueCodec.readNumbers(self.maximumBox.Text)[1]

		if number and number > 0 then
			self.maximum = math.max(number, CurveEditor.minimumMaximum)
		end

		self:render()
	end)

	self:connect(frame.Range.FitCurve.Activated, function()
		self:fit()
		self:render()
	end)

	self:connect(frame.Range.SmoothCurve.Activated, function()
		self:applySequence(sequenceTools.smooth(self:getSequence()))
	end)

	self:connect(frame.Range.LinearCurve.Activated, function()
		self:applySequence(sequenceTools.simplify(self:getSequence(), self.maximum))
	end)

	self:connect(frame.Actions.CopyCurve.Activated, function()
		sequenceTools.copy(self:getSequence())
	end)

	self:connect(frame.Actions.PasteCurve.Activated, function()
		local copied = sequenceTools.paste("NumberSequence")

		if copied then
			self:applySequence(copied)
		end
	end)

	self:connect(frame.Actions.FlipCurve.Activated, function()
		self:applySequence(sequenceTools.flip(self:getSequence()))
	end)

	self:connect(frame.Actions.InvertCurve.Activated, function()
		self:applySequence(sequenceTools.invert(self:getSequence(), self:getPresetScale()))
	end)

	self:connect(frame.Actions.ResetCurve.Activated, function()
		if self.original then
			self:applySequence(self.original)
		end
	end)
end

function CurveEditor:onInput(input: InputObject)
	if not self.armed or not self:isOpen() then
		return
	end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if not self:isInside(input) then
			self.armed = false
		end
	elseif self:isDeleteInput(input) then
		self:removePoint(self.selected)
	end
end

function CurveEditor:isArmed(): boolean
	return self.armed
end

function CurveEditor:isDragging(): boolean
	return self.dragIndex ~= nil
end

function CurveEditor:getSequence(): NumberSequence
	return sequenceTools.fromPoints(self.points)
end

function CurveEditor:getPeak(): number
	local peak = 0

	for _, point in self.points do
		peak = math.max(peak, point.value + point.envelope)
	end

	return peak
end

function CurveEditor:getPresetScale(): number
	local peak = 0

	for _, point in self.points do
		peak = math.max(peak, point.value)
	end

	return if peak > 0 then peak else self.maximum
end

function CurveEditor:fit()
	local peak = self:getPeak()

	self.maximum = if peak > 0 then peak * CurveEditor.headroom else 1
end

function CurveEditor:getGraphSize(): Vector2
	local width = self.frame.Size.X.Offset + self.graph.Size.X.Offset

	return Vector2.new(width, self.graph.Size.Y.Offset)
end

function CurveEditor:toGraph(point: Vector2): (number, number)
	local position = self.graph.AbsolutePosition
	local size = self.graph.AbsoluteSize
	local time = math.clamp((point.X - position.X) / math.max(size.X, 1), 0, 1)
	local alpha = math.clamp(1 - (point.Y - position.Y) / math.max(size.Y, 1), 0, 1)

	return time, self.minimum + alpha * (self.maximum - self.minimum)
end

function CurveEditor:getAlpha(value: number): number
	return (value - self.minimum) / math.max(self.maximum - self.minimum, CurveEditor.minimumMaximum)
end

function CurveEditor:updateRange()
	local lowest = 0

	for _, point in self.points do
		lowest = math.min(lowest, point.value)
	end

	if lowest < 0 or self.signed then
		self.maximum = math.max(self.maximum, -lowest * CurveEditor.headroom)
		self.minimum = -self.maximum
	else
		self.minimum = 0
	end
end

function CurveEditor:toPixels(point): Vector2
	local size = self:getGraphSize()

	return Vector2.new(point.time * size.X, (1 - self:getAlpha(point.value)) * size.Y)
end

function CurveEditor:findPoint(position: Vector2): number?
	local scale = self:getScale()
	local origin = self.graph.AbsolutePosition
	local best = nil
	local bestDistance = CurveEditor.pickRadius * scale

	for index, point in self.points do
		local pixels = self:toPixels(point) * scale
		local distance = (Vector2.new(origin.X + pixels.X, origin.Y + pixels.Y) - position).Magnitude

		if distance <= bestDistance then
			best = index
			bestDistance = distance
		end
	end

	return best
end

function CurveEditor:pressGraph(position: Vector2)
	local existing = self:findPoint(position)

	if existing then
		self:beginDrag(existing)
		return
	end

	if #self.points >= configuration.Create.maxSequencePoints then
		return
	end

	local time, value = self:toGraph(position)

	if time <= 0 or time >= 1 then
		return
	end

	local point = { time = time, value = value, envelope = 0 }

	table.insert(self.points, point)

	table.sort(self.points, function(a, b)
		return a.time < b.time
	end)

	self.dragMoved = true
	self:beginDrag(table.find(self.points, point) or 1, true)
	self:render()
	self:emit(false)
end

function CurveEditor:beginDrag(index: number, keepMoved: boolean?)
	self.dragIndex = index
	self.selected = index
	self.armed = true

	if not keepMoved then
		self.dragMoved = false
	end

	self:render()
end

function CurveEditor:dragTo(position: Vector2)
	local index = self.dragIndex
	local point = self.points[index]

	if not point then
		return
	end

	local time, value = self:toGraph(position)
	local gap = sequenceTools.minimumGap

	if index == 1 then
		time = 0
	elseif index == #self.points then
		time = 1
	else
		time = math.clamp(time, self.points[index - 1].time + gap, self.points[index + 1].time - gap)
	end

	point.time = time
	point.value = value
	self.dragMoved = true
	self:render()
	self:emit(false)
end

function CurveEditor:finishDrag()
	local moved = self.dragMoved

	self.dragIndex = nil
	self.dragMoved = false
	self:render()

	if moved then
		self:emit(true)
	end
end

function CurveEditor:removePoint(index: number)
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

function CurveEditor:editSelected(key: string, text: string)
	local point = self.points[self.selected]
	local number = valueCodec.readNumbers(text)[1]

	if not point or number == nil then
		self:render()
		return
	end

	if key == "time" then
		local index = self.selected

		if index > 1 and index < #self.points then
			local gap = sequenceTools.minimumGap

			point.time = math.clamp(number, self.points[index - 1].time + gap, self.points[index + 1].time - gap)
		end
	elseif key == "value" then
		point.value = number

		if number > self.maximum then
			self.maximum = number * CurveEditor.headroom
		end
	else
		point.envelope = math.max(number, 0)
	end

	self:render()
	self:emit(true)
end

function CurveEditor:emit(final: boolean)
	if self.changeHandler then
		self.changeHandler(self:getSequence(), final)
	end
end

function CurveEditor:applySequence(sequence: NumberSequence)
	self.points = sequenceTools.toPoints(sequence)
	self.selected = math.clamp(self.selected, 1, #self.points)

	if self:getPeak() > self.maximum then
		self:fit()
	end

	self:render()
	self:emit(true)
end

function CurveEditor:setSequence(sequence: NumberSequence)
	self.points = sequenceTools.toPoints(sequence)
	self.selected = math.clamp(self.selected, 1, #self.points)

	if self:getPeak() > self.maximum then
		self:fit()
	end

	self:render()
end

function CurveEditor:getPooled(pool, index: number, templateName: string, parent: Instance)
	local instance = pool[index]

	if not instance then
		instance = self.templates[templateName]:Clone()
		instance.Parent = parent
		pool[index] = instance
	end

	instance.Visible = true

	return instance
end

function CurveEditor:hideUnused(pool, used: number)
	for index = used + 1, #pool do
		pool[index].Visible = false
	end
end

function CurveEditor:bindHandle(handle: GuiButton, index: number)
	if self.handleConnections[handle] then
		return
	end

	self.handleConnections[handle] = {
		handle.MouseButton1Down:Connect(function()
			self:beginDrag(handle:GetAttribute("Index"))
		end),
		handle.MouseButton2Click:Connect(function()
			self:removePoint(handle:GetAttribute("Index"))
		end),
	}

	handle:SetAttribute("Index", index)
end

function CurveEditor:render()
	self:updateRange()

	local colors = configuration.Colors
	local size = self:getGraphSize()
	local lineCount = 0

	for index = 1, #self.points - 1 do
		local from = self:toPixels(self.points[index])
		local to = self:toPixels(self.points[index + 1])
		local delta = to - from
		local middle = (from + to) / 2
		local line = self:getPooled(self.lines, index, "GraphLine", self.lineContainer)

		line.Position = UDim2.fromOffset(middle.X, middle.Y)
		line.Size = UDim2.fromOffset(delta.Magnitude + 1, CurveEditor.lineThickness)
		line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		line:SetAttribute("ThemeBg", "MenuSel")
		line.BackgroundColor3 = colors.Light
		lineCount = index
	end

	self:hideUnused(self.lines, lineCount)

	local bandCount = 0

	for index, point in self.points do
		local handle = self:getPooled(self.handles, index, "CurvePoint", self.pointContainer)

		self:bindHandle(handle, index)
		handle:SetAttribute("Index", index)
		handle.Position = UDim2.fromScale(point.time, math.clamp(1 - self:getAlpha(point.value), 0, 1))
		handle:SetAttribute("ThemeBg", if index == self.selected then "Txt" else "MenuSel")
		handle.BackgroundColor3 = if index == self.selected then colors.Text else colors.Light

		if point.envelope > 0 then
			bandCount += 1

			local band = self:getPooled(self.bands, bandCount, "CurveBand", self.bandContainer)
			local pixels = self:toPixels(point)

			band.Position = UDim2.fromOffset(pixels.X, pixels.Y)
			band.Size = UDim2.fromOffset(CurveEditor.bandWidth, math.max(point.envelope / (self.maximum - self.minimum) * size.Y * 2, 2))
			band:SetAttribute("ThemeBg", "MenuSel")
			band.BackgroundColor3 = colors.Light
		end
	end

	self:hideUnused(self.handles, #self.points)
	self:hideUnused(self.bands, bandCount)

	self.graph.Maximum.Text = valueCodec.round(self.maximum)
	self.graph.Minimum.Text = valueCodec.round(self.minimum)

	local selected = self.points[self.selected]

	if selected then
		if not self.timeBox:IsFocused() then
			self.timeBox.Text = valueCodec.round(selected.time)
		end

		if not self.valueBox:IsFocused() then
			self.valueBox.Text = valueCodec.round(selected.value)
		end

		if not self.envelopeBox:IsFocused() then
			self.envelopeBox.Text = valueCodec.round(selected.envelope)
		end
	end

	if not self.maximumBox:IsFocused() then
		self.maximumBox.Text = valueCodec.round(self.maximum)
	end
end

function CurveEditor:open(options)
	self.changeHandler = nil
	self:show(options.owner)

	self.changeHandler = options.onChange
	self.original = options.sequence
	self.points = sequenceTools.toPoints(options.sequence)
	self.selected = 1
	self.armed = false
	self.dragIndex = nil
	self.signed = options.signed == true
	self.frame.Hint.Text = string.format(CurveEditor.hintText, self:getDeleteKeyName())
	self.minimum = 0
	self.frame.Header.Title.Text = options.title or CurveEditor.defaultTitle

	local peak = self:getPeak()
	local hint = options.maximum or 0

	self.maximum = math.max(if peak > hint then peak * CurveEditor.headroom else hint, CurveEditor.minimumMaximum)

	if self.maximum <= CurveEditor.minimumMaximum then
		self.maximum = 1
	end

	self:render()
end

function CurveEditor:toggle(options)
	if self:isOpen() and self.owner == options.owner then
		self:close()
		return
	end

	self:open(options)
end

function CurveEditor:close()
	if self.dragIndex then
		self:finishDrag()
	end

	self.armed = false
	self.changeHandler = nil
	self:hide()
end

function CurveEditor:destroy()
	for _, connections in self.handleConnections do
		for _, connection in connections do
			connection:Disconnect()
		end
	end

	table.clear(self.handleConnections)
	Drawer.destroy(self)
end

return CurveEditor
