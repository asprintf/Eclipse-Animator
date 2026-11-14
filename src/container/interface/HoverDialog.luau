-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)

local tweenService = game:GetService("TweenService")
local runService = game:GetService("RunService")
local inputModule = require("userInputService")
local HoverDialog = {}
local hoverWait = 0.1
local checkInterval = 0.1

local function shownOn(object)
	local current = object
	while current do
		if current:IsA("LayerCollector") then
			return current.Enabled, current
		end

		if current:IsA("GuiObject") and not current.Visible then
			return false
		end

		current = current.Parent
	end

	return false
end

function HoverDialog.initialize(ui: Frame, mouse: Mouse)
	local label = ui:FindFirstChild("Information")
	if not label or not label:IsA("TextLabel") then
		label = Instance.new("TextLabel")
		label.Name = "Information"
		label.BackgroundTransparency = 1
		label.AutomaticSize = Enum.AutomaticSize.XY
		label.Size = UDim2.fromOffset(0, 0)
		label.Font = Enum.Font.Code
		label.TextSize = 14
		label.TextColor3 = Color3.fromRGB(240, 240, 240)
		label.TextXAlignment = Enum.TextXAlignment.Left
		label:SetAttribute("ThemeTxt", "Txt")
		label.Parent = ui
	end
	local background = ui:FindFirstChild("TooltipBackground")
	if not background then
		background = Instance.new("Frame")
		background.Name = "TooltipBackground"
		background.Size = UDim2.fromScale(1, 1)
		background.BorderSizePixel = 0
		background.BackgroundColor3 = ui.BackgroundColor3
		background.BackgroundTransparency = ui.BackgroundTransparency
		background.ZIndex = ui.ZIndex
		background.Active = false
		background.Interactable = false
		for _, name in
			{ "ThemeBg", "ThemeShade", "EOrig_BackgroundColor3", "EOrig_BackgroundTransparency" }
		do
			background:SetAttribute(name, ui:GetAttribute(name))
		end

		for _, child in ui:GetChildren() do
			if child:IsA("UIGradient") then
				child.Parent = background
			elseif child:IsA("UICorner") and not background:FindFirstChildOfClass("UICorner") then
				child:Clone().Parent = background
			end
		end

		ui:SetAttribute("ThemeBg", nil)
		ui.BackgroundTransparency = 1
		background.Parent = ui
	end

	label.ZIndex = math.max(label.ZIndex, background.ZIndex + 1)
	require("theme").applyInstance(background)
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.Name = "TooltipSizeLimit"
	sizeLimit.Parent = label
	local self = setmetatable({
		ui = ui,
		label = label,
		mouse = mouse,
		connections = {},
		bindings = {},
		generation = 0,
		hoverEpoch = 0,
		open = false,
		destroyed = false,
		sizeLimit = sizeLimit,
		labelDefaults = {
			Size = label.Size,
			AutomaticSize = label.AutomaticSize,
			TextWrapped = label.TextWrapped,
			RichText = label.RichText,
		},
		tweens = {
			popIn = tweenService:Create(
				ui,
				TweenInfo.new(0.1, Enum.EasingStyle.Sine, Enum.EasingDirection.In),
				{ GroupTransparency = 0.1 }
			),
			popOut = tweenService:Create(
				ui,
				TweenInfo.new(0.1, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ GroupTransparency = 1 }
			),
		},
	}, { __index = HoverDialog })
	self:_track(ui.Destroying:Connect(function()
		self:Destroy(true)
	end))
	self:_track(label.Destroying:Connect(function()
		self:Destroy()
	end))
	self.baseZIndex = ui.ZIndex
	self.layers = {}
	for _, object in { ui, table.unpack(ui:GetDescendants()) } do
		if object:IsA("GuiObject") then
			table.insert(
				self.layers,
				{ object = object, offset = math.max(0, object.ZIndex - ui.ZIndex) }
			)
		end
	end

	ui.Visible = false
	self:_track(ui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if self.open and not self.destroyed then
			self:_cancelPosition()
			ui.Position = self:_position(self:_pointer())
		end
	end))
	self:_track(mouse.Move:Connect(function()
		if
			not self.dragOwner
			and self.open
			and (not self.bindings[self.causedElement] or not self:_hovering(self.causedElement))
		then
			self:disappear()
		end
	end))
	self:_track(inputModule.InputBegan:Connect(function(input)
		if
			self.open
			and not self.dragOwner
			and input
			and input.UserInputType == Enum.UserInputType.Keyboard
		then
			self:disappear()
		end
	end))
	return self
end

function HoverDialog:_hovering(owner)
	if typeof(owner) ~= "Instance" or not owner:IsA("GuiObject") then
		return true
	end

	local visible, surface = shownOn(owner)
	if not visible then
		return false
	end

	if not surface:IsA("PluginGui") then
		return not inputModule.pointerInWidget()
	end

	local point, size = surface:GetRelativeMousePosition(), surface.AbsoluteSize
	if point.X < 0 or point.Y < 0 or point.X >= size.X or point.Y >= size.Y then
		return false
	end

	local start, extent = owner.AbsolutePosition, owner.AbsoluteSize
	return point.X >= start.X - 1
		and point.Y >= start.Y - 1
		and point.X <= start.X + extent.X + 1
		and point.Y <= start.Y + extent.Y + 1
end

function HoverDialog:_unwatch()
	if self.watcher then
		self.watcher:Disconnect()
		self.watcher = nil
	end
end

function HoverDialog:_watch()
	if self.watcher then
		return
	end

	local elapsed = 0
	self.watcher = frameProbeConnect("HoverDialog:194", runService.Heartbeat, function(dt)
		elapsed += dt
		if elapsed < checkInterval then
			return
		end

		elapsed = 0
		if self.destroyed or not self.open then
			self:_unwatch()
		elseif not self.dragOwner and not self:_hovering(self.causedElement) then
			self:disappear()
		end
	end)
end

function HoverDialog:_track(connection)
	table.insert(self.connections, connection)
	if #self.connections > (self.pruneAt or 256) then
		local kept = {}
		for _, existing in self.connections do
			if existing.Connected then
				table.insert(kept, existing)
			end
		end

		self.connections = kept
		self.pruneAt = math.max(256, #kept * 2)
	end

	return connection
end

function HoverDialog:latchToInstance(otherFrame: Frame, info: any, options)
	local previous = self.bindings[otherFrame]
	if previous then
		previous.cleanup()
	end

	local binding = { serial = 0, active = true, connections = {} }
	self.bindings[otherFrame] = binding

	function binding.cancel()
		binding.serial += 1
		binding.pending = false
	end

	local function startHoverTimer()
		if self.destroyed or not binding.active or self.dragOwner then
			return
		end

		if self.open then
			if self.causedElement == otherFrame then
				return
			end

			self:disappear()
		end

		if binding.pending then
			return
		end

		binding.pending = true
		binding.serial += 1
		local serial, epoch = binding.serial, self.hoverEpoch
		task.delay(hoverWait, function()
			if serial ~= binding.serial then
				return
			end

			binding.pending = false
			if self.destroyed or not binding.active or epoch ~= self.hoverEpoch then
				return
			end

			if
				self.open
				or self.dragOwner
				or not otherFrame.Parent
				or not self:_hovering(otherFrame)
			then
				return
			end

			local output = if typeof(info) == "function" then info() else info
			if output then
				self:popup(output, otherFrame, options)
			end
		end)
	end

	function binding.cleanup()
		if not binding.active then
			return
		end

		binding.active = false
		binding.cancel()
		if not self.destroyed then
			self:disappear(otherFrame)
		end

		for _, connection in binding.connections do
			connection:Disconnect()
		end

		if self.bindings[otherFrame] == binding then
			self.bindings[otherFrame] = nil
		end
	end

	local function connect(signal, callback)
		table.insert(binding.connections, self:_track(signal:Connect(callback)))
	end

	connect(otherFrame.MouseEnter, startHoverTimer)
	connect(otherFrame.MouseMoved, startHoverTimer)
	connect(otherFrame.MouseLeave, function()
		self:disappear(otherFrame)
	end)
	connect(otherFrame.Destroying, binding.cleanup)
	return binding.cleanup
end

function HoverDialog:updateText(info: string)
	if self.destroyed then
		return
	end

	self.label.Text = tostring(info)
end

function HoverDialog:_format(options, literal)
	local label, defaults = self.label, self.labelDefaults
	label.RichText = if literal then false else defaults.RichText
	label.TextWrapped = if options and options.maxWidth then true else defaults.TextWrapped

	self.sizeLimit.MaxSize = Vector2.new(
		if options and options.maxWidth then math.max(1, options.maxWidth) else math.huge,
		math.huge
	)
	label.AutomaticSize = if options and options.maxWidth
		then Enum.AutomaticSize.Y
		else defaults.AutomaticSize
	label.Size = if options and options.maxWidth
		then UDim2.fromOffset(math.max(1, options.maxWidth), 0)
		else defaults.Size
end

function HoverDialog:_pointer()
	local surface = self.ui:FindFirstAncestorWhichIsA("LayerCollector")
	if surface and surface:IsA("PluginGui") then
		return surface:GetRelativeMousePosition()
	end
	return game:GetService("UserInputService"):GetMouseLocation()
end

function HoverDialog:_position(point)
	local parent, scale = self.ui.Parent, 1
	local current = parent
	while current do
		local uiScale = current:FindFirstChildOfClass("UIScale")
		if uiScale then
			scale *= uiScale.Scale
		end

		current = current.Parent
	end

	local origin = if parent and parent:IsA("GuiBase2d")
		then parent.AbsolutePosition
		else Vector2.zero
	local surface = self.ui:FindFirstAncestorWhichIsA("LayerCollector")
	if surface then
		local start, size = surface.AbsolutePosition, surface.AbsoluteSize
		point = Vector2.new(
			math.clamp(
				point.X,
				start.X,
				math.max(start.X, start.X + size.X - self.ui.AbsoluteSize.X - 10 * scale)
			),
			math.clamp(
				point.Y,
				start.Y,
				math.max(start.Y, start.Y + size.Y - self.ui.AbsoluteSize.Y - 10 * scale)
			)
		)
	end
	return UDim2.fromOffset(
		(point.X - origin.X) / math.max(scale, 0.001) + 10,
		(point.Y - origin.Y) / math.max(scale, 0.001) + 10
	)
end

function HoverDialog:_cancelPosition()
	if self.positionTween then
		self.positionTween:Cancel()
		self.positionTween:Destroy()
		self.positionTween = nil
	end
end

function HoverDialog:_raiseAbove(owner)
	local level = self.baseZIndex
	local cursor = owner
	while typeof(cursor) == "Instance" and cursor ~= self.ui.Parent do
		if cursor:IsA("GuiObject") then
			level = math.max(level, cursor.ZIndex + 32)
		end

		cursor = cursor.Parent
	end

	for _, layer in self.layers do
		if layer.object.Parent then
			layer.object.ZIndex = level + layer.offset
		end
	end
end

function HoverDialog:_show(info, owner, options, literal)
	if self.destroyed or not self.ui.Parent or self.label.Parent ~= self.ui then
		self:Destroy()
		return false
	end

	self.generation += 1
	self.hoverEpoch += 1
	self:_cancelPosition()
	local surface = typeof(owner) == "Instance"
		and owner:FindFirstAncestorWhichIsA("LayerCollector")
	if surface and surface ~= self.ui:FindFirstAncestorWhichIsA("LayerCollector") then
		self.ui.Parent = surface
	end
	self:_raiseAbove(owner)
	self:_format(options, literal)
	self:updateText(info)
	self.causedElement = owner
	local target = self:_position(self:_pointer())
	self.ui.Position = if literal then target else target + UDim2.fromOffset(0, 5)
	self.ui.Visible, self.open = true, true
	self:_watch()
	if not literal then
		self.positionTween = tweenService:Create(
			self.ui,
			TweenInfo.new(0.1, Enum.EasingStyle.Sine, Enum.EasingDirection.In),
			{ Position = target }
		)
		self.positionTween:Play()
	end

	self.tweens.popOut:Cancel()
	self.tweens.popIn:Play()
	return true
end

function HoverDialog:popup(info, causedElement, options)
	if self.destroyed or self.dragOwner then
		return false
	end

	return self:_show(info, causedElement, options, false)
end

function HoverDialog:disappear(owner)
	if self.destroyed then
		return
	end

	if owner then
		local binding = self.bindings[owner]
		if binding then
			binding.cancel()
		end
	else
		self.hoverEpoch += 1
	end

	if self.dragOwner or (owner and self.causedElement ~= owner) or not self.open then
		return
	end

	self.generation += 1
	local generation = self.generation
	self.open, self.causedElement = false, nil
	self:_unwatch()
	self:_cancelPosition()
	self.positionTween = tweenService:Create(
		self.ui,
		TweenInfo.new(0.1, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
		{ Position = self.ui.Position + UDim2.fromOffset(0, 5) }
	)
	self.positionTween:Play()
	self.tweens.popIn:Cancel()
	self.tweens.popOut:Play()
	task.delay(0.1, function()
		if not self.destroyed and generation == self.generation and not self.open then
			self.ui.Visible = false
		end
	end)
end

function HoverDialog:beginDrag(info, owner)
	if self.destroyed or not owner or (self.dragOwner and self.dragOwner ~= owner) then
		return false
	end

	self.dragOwner = owner
	return self:_show(info, owner, nil, true)
end

function HoverDialog:moveDrag(point)
	if self.destroyed or not self.dragOwner then
		return
	end

	self.ui.Position = self:_position(point)
end

function HoverDialog:endDrag(owner)
	if self.destroyed or not self.dragOwner or (owner and owner ~= self.dragOwner) then
		return
	end

	self.dragOwner = nil
	self:disappear()
end

function HoverDialog:Destroy(external)
	if self.destroyed then
		return
	end

	self.destroyed = true
	self.generation += 1
	self.hoverEpoch += 1
	for _, binding in table.clone(self.bindings) do
		binding.cleanup()
	end

	for _, connection in self.connections do
		connection:Disconnect()
	end

	table.clear(self.connections)
	self:_unwatch()
	self:_cancelPosition()
	for _, tween in self.tweens do
		tween:Destroy()
	end

	if not external then
		self.ui:Destroy()
	end
end

return HoverDialog
