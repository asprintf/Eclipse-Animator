local require = require(script:FindFirstAncestor("container").requireModule)

local theme = require("theme")
local chrome = require("chrome")
local motion = require("motion")
local tool = require("tool")
local numericInput = require("numericInput")
local inputModule = require("userInputService")
local FxWindow = require("FxWindow")
local PencilSlider = require("PencilSlider")
local StrokeSample = require("StrokeSample")
local drawing = require(script:FindFirstAncestor("container").shared.drawing)

local GreasePencilPanels = {}
GreasePencilPanels.__index = GreasePencilPanels

local settingKey = "GreasePencilPanelsV1"
local rowHeight = 20
local rowGap = 4
local titleHeight = 24
local inset = 6
local margin = 12
local labelWidth = 62
local sliderLabelWidth = 52
local sliderFieldWidth = 38
local previewHeight = 30
local pulseTime = 0.7
local tileHeight = 36
local tileThickness = 4
local repeatDelay = 0.35
local repeatInterval = 0.16
local repeatFloor = 0.02
local repeatAcceleration = 0.82
local repeatMaxBatch = 12
local stripCells = 25
local baseZ = 40
local emptyColor = Color3.fromRGB(38, 30, 46)
local keyColor = Color3.fromRGB(204, 38, 255)
local textColor = Color3.fromRGB(235, 228, 242)
local shapes = { "Brush", "Line", "Circle" }
local spaceModes = { "World", "Screen", "OnTop" }
local panelWidths = { pencil = 204, frames = 360, layers = 204 }

local function make(className, parent, name, props)
	local object = Instance.new(className)
	object.Name = name
	for key, value in props do
		object[key] = value
	end

	object.Parent = parent
	return object
end

local function cycle(list, value)
	return list[(table.find(list, value) or 0) % #list + 1]
end

local function cleanError(err)
	return (tostring(err):match("^[^\n]+") or tostring(err)):gsub("^.-:%d+: ", "")
end

function GreasePencilPanels.new(options)
	local self = setmetatable({
		refs = options.refs,
		editor = options.editor,
		isCameraView = options.isCameraView,
		viewActive = options.viewActive,
		notify = options.notify,
		cameraTip = options.cameraTip,
		panels = {},
		connections = {},
		fields = {},
		buttons = {},
		sliders = {},
		tiles = {},
		cells = {},
		pulseUntil = 0,
		layerRows = {},
		shown = false,
		destroyed = false,
	}, GreasePencilPanels)

	self:loadSettings()
	self:buildGui()
	self:buildPencil()
	self:buildFrames()
	self:buildLayers()
	self:buildCameraButtons()
	theme.addRoot(self.gui)
	self.editor.onRefresh = function()
		self:refresh()
	end
	self.editor.onStatus = function(message)
		self:setStatus(message)
	end
	self.editor.onBrushChanged = function(final)
		self:brushChanged(final)
	end

	self:refresh()
	return self
end

function GreasePencilPanels:connect(signal, callback)
	local connection = signal:Connect(callback)
	table.insert(self.connections, connection)
	return connection
end

function GreasePencilPanels:loadSettings()
	local saved
	pcall(function()
		saved = require("projectData").getSetting(settingKey)
	end)

	saved = type(saved) == "table" and saved or {}
	self.positions = type(saved.positions) == "table" and saved.positions or {}
	self.openPanels = {
		pencil = saved.pencil ~= false,
		frames = saved.frames ~= false,
		layers = saved.layers == true,
	}
	self.effectsOpen = saved.effects == true
end

function GreasePencilPanels:saveSettings()
	local data = {
		positions = self.positions,
		pencil = self.openPanels.pencil,
		frames = self.openPanels.frames,
		layers = self.openPanels.layers,
		effects = self.effectsOpen,
	}
	pcall(function()
		require("projectData").setSetting(settingKey, data)
	end)
end

function GreasePencilPanels:buildGui()
	local refs = self.refs
	local source = refs.ScreenGui
	local gui = make("ScreenGui", source.Parent, "EclipseGreasePencilPanels", {
		ResetOnSpawn = false,
		IgnoreGuiInset = source.IgnoreGuiInset,
		DisplayOrder = source.DisplayOrder + 2,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	})
	gui:SetAttribute("EclipseOwnedUI", true)
	self.gui = gui
	self.scale = make("UIScale", gui, "UIScale", { Scale = 1 })
	self:connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
		self:clampAll()
	end)

	local cursorGui = make("ScreenGui", source.Parent, "EclipseGreasePencilCursor", {
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = source.DisplayOrder + 3,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	})
	cursorGui:SetAttribute("EclipseOwnedUI", true)
	self.cursorGui = cursorGui
	self.cursorScale = make("UIScale", cursorGui, "UIScale", { Scale = 1 })
	local ring = make("Frame", cursorGui, "BrushRing", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(8, 8),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = false,
		Interactable = false,
		Visible = false,
	})
	make("UICorner", ring, "Corner", { CornerRadius = UDim.new(1, 0) })
	self.ringStroke = make("UIStroke", ring, "Outline", {
		Thickness = 1,
		Color = Color3.new(1, 1, 1),
		Transparency = 0.3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
	self.ringStroke:SetAttribute("ThemeStrk", "Txt")
	theme.addRoot(cursorGui)
	self.ring = ring
end

function GreasePencilPanels:screenSize()
	return self.gui.AbsoluteSize / math.max(self.scale.Scale, 0.001)
end

function GreasePencilPanels:createPanel(key, title, closable)
	local window = FxWindow.new({
		parent = self.gui,
		name = "GreasePencil_" .. key,
		title = title,
		titleSize = 13,
		titleHeight = titleHeight,
		size = Vector2.new(panelWidths[key], 120),
		minSize = Vector2.new(120, 40),
		zIndex = baseZ,
		mouse = self.refs.Plugin and self.refs.Plugin:GetMouse() or nil,
		closable = closable,
		draggable = true,
		inset = inset,
	})
	local content = make("Frame", window.body, "Content", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = baseZ + 2,
	})
	local layout = make("UIListLayout", content, "Layout", {
		Padding = UDim.new(0, rowGap),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	make("UIPadding", content, "Padding", {
		PaddingTop = UDim.new(0, 4),
		PaddingBottom = UDim.new(0, 4),
		PaddingLeft = UDim.new(0, 4),
		PaddingRight = UDim.new(0, 4),
	})

	local panel = { key = key, window = window, content = content, layout = layout, order = 0 }
	self.panels[key] = panel
	window:connect(layout:GetPropertyChangedSignal("AbsoluteContentSize"), function()
		self:fit(panel)
	end)
	if window.dragHandle then
		window:connect(window.dragHandle.InputBegan, function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				self:beginDrag(panel, input)
			end
		end)
	end

	if window.closeButton then
		window:connect(window.closeButton.Activated, function()
			self:setPanelOpen(key, false)
		end)
	end

	return panel
end

function GreasePencilPanels:fit(panel)
	local scale = math.max(motion.scale(panel.content), 0.001)
	local height = panel.layout.AbsoluteContentSize.Y / scale + 8
	local size = Vector2.new(panelWidths[panel.key], math.floor(titleHeight + 2 + height + inset + 0.5))
	if panel.window.size ~= size then
		panel.window:arrange(panel.window.position, size, false)
		self:clamp(panel)
	end
end

function GreasePencilPanels:defaultPosition(key, size)
	local screen = self:screenSize()
	if key == "pencil" then
		return Vector2.new(margin, margin + 40)
	elseif key == "layers" then
		return Vector2.new(screen.X - size.X - margin, margin + 40)
	end

	return Vector2.new(margin, screen.Y - size.Y - margin)
end

function GreasePencilPanels:clamp(panel)
	local screen = self:screenSize()
	if screen.X <= 0 or screen.Y <= 0 then
		return
	end

	local size = panel.window.size
	local saved = self.positions[panel.key]
	local position = type(saved) == "table" and tonumber(saved[1]) and tonumber(saved[2]) and Vector2.new(saved[1], saved[2])
		or self:defaultPosition(panel.key, size)
	position = Vector2.new(
		math.clamp(position.X, 0, math.max(0, screen.X - size.X)),
		math.clamp(position.Y, 0, math.max(0, screen.Y - size.Y))
	)
	panel.window:place(position, false)
end

function GreasePencilPanels:clampAll()
	for _, panel in self.panels do
		self:clamp(panel)
	end
end

function GreasePencilPanels:beginDrag(panel, input)
	inputModule.trackGuiPress(input, panel.window.dragHandle)
	local start = inputModule:GetMouseLocation()
	local origin = panel.window.position
	panel.window:track(input, function()
		local delta = (inputModule:GetMouseLocation() - start) / math.max(self.scale.Scale, 0.001)
		local screen = self:screenSize()
		local size = panel.window.size
		local position = origin + delta
		position = Vector2.new(
			math.clamp(position.X, 0, math.max(0, screen.X - size.X)),
			math.clamp(position.Y, 0, math.max(0, screen.Y - size.Y))
		)
		self.positions[panel.key] = { position.X, position.Y }
		panel.window:place(position, false)
	end, function()
		self:saveSettings()
	end)
end

function GreasePencilPanels:buildCameraButtons()
	local holder = make("Frame", self.gui, "CameraDrawingControls", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -14),
		Size = UDim2.fromOffset(100, 46),
		BackgroundTransparency = 1,
		ZIndex = baseZ,
	})
	for index, key in { "pencil", "frames" } do
		local name = key == "pencil" and "Grease Pencil" or "Frames"
		local button = self:button(holder, "Toggle_" .. key, name, 0, 100, function()
			self:setPanelOpen(key, not self.openPanels[key])
		end)
		button.Position = UDim2.fromOffset(0, (index - 1) * 24)
		button.Size = UDim2.fromOffset(100, 22)
	end
end

function GreasePencilPanels:panelVisible(key)
	return self.openPanels[key] and (key ~= "layers" or self.openPanels.pencil)
end

function GreasePencilPanels:setPanelOpen(key, open)
	self.openPanels[key] = open
	if key == "pencil" and not open then
		self.editor:setMode(nil)
		self.editor:closeColor()
	end
	if key == "frames" and not open then
		self:endScrub()
	end
	for name, panel in self.panels do
		panel.window:setState(self:panelVisible(name), not self.shown)
		if name == key and open then
			self:clamp(panel)
		end
	end

	self:saveSettings()
	self:refresh()
end

function GreasePencilPanels:row(panel, height)
	panel.order += 1
	return make("Frame", panel.content, "Row" .. panel.order, {
		Size = UDim2.new(1, 0, 0, height or rowHeight),
		BackgroundTransparency = 1,
		LayoutOrder = panel.order,
		ZIndex = baseZ + 3,
	})
end

function GreasePencilPanels:label(parent, text, x, width, align)
	local label = tool.label(parent, "Label", text, UDim2.fromOffset(x, 0), UDim2.new(0, width, 1, 0))
	label.TextSize = 12
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextTransparency = 0.25
	label.TextXAlignment = align or Enum.TextXAlignment.Left
	label.ZIndex = baseZ + 4
	return label
end

function GreasePencilPanels:run(callback)
	local ok, err = pcall(callback)
	if not ok then
		local message = cleanError(err)
		self:setStatus(message)
		if self.notify then
			self.notify(message)
		end
	end

	self:refresh()
	return ok
end

function GreasePencilPanels:button(parent, name, text, x, width, callback)
	local button, label = tool.button(parent, name, text, UDim2.fromOffset(x, 0), UDim2.new(0, width, 1, 0), function()
		self:run(callback)
	end)
	label.TextSize = 12
	button.ZIndex = baseZ + 4
	label.ZIndex = baseZ + 5
	self.buttons[name] = { button = button, label = label, callback = callback }
	return button, label
end

function GreasePencilPanels:repeatButton(parent, name, text, x, width, action)
	local button, label = tool.button(parent, name, text, UDim2.fromOffset(x, 0), UDim2.new(0, width, 1, 0))
	label.TextSize = 12
	button.ZIndex = baseZ + 4
	label.ZIndex = baseZ + 5
	self.buttons[name] = { button = button, label = label }
	self:connect(button.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:startRepeat(action)
		end
	end)
	return button, label
end

function GreasePencilPanels:startRepeat(action)
	self:stopRepeat()
	if not self:run(function()
		action(1)
	end) then
		return
	end

	local hold = {}
	self.holding = hold
	hold.released = inputModule.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:stopRepeat()
		end
	end)
	hold.focus = inputModule.WindowFocusReleased:Connect(function()
		self:stopRepeat()
	end)

	task.spawn(function()
		task.wait(repeatDelay)
		local interval = repeatInterval
		local batch = 1
		local atFloor = 0
		while self.holding == hold and not self.destroyed and self.shown do
			local ok = pcall(action, batch)
			self:refresh()
			if not ok then
				self:stopRepeat()
				break
			end

			task.wait(interval)
			if interval > repeatFloor then
				interval = math.max(repeatFloor, interval * repeatAcceleration)
			else
				atFloor += 1
				if atFloor % 8 == 0 then
					batch = math.min(repeatMaxBatch, batch + 1)
				end
			end
		end
	end)
end

function GreasePencilPanels:stopRepeat()
	local hold = self.holding
	if not hold then
		return
	end

	self.holding = nil
	hold.released:Disconnect()
	hold.focus:Disconnect()
end

function GreasePencilPanels:setActive(name, active)
	local entry = self.buttons[name]
	if not entry then
		return
	end

	if not entry.indicator then
		entry.indicator = make("Frame", entry.button, "ActiveFill", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = keyColor,
			BackgroundTransparency = 0.2,
			BorderSizePixel = 0,
			Active = false,
			Interactable = false,
			Visible = false,
			ZIndex = entry.button.ZIndex,
		})
		entry.indicator:SetAttribute("ThemeBg", "Slider")
		make("UICorner", entry.indicator, "Corner", { CornerRadius = UDim.new(0, 3) })
		entry.indicatorStroke = make("UIStroke", entry.indicator, "Outline", {
			Thickness = 1,
			Color = Color3.new(1, 1, 1),
			Transparency = 0.55,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		})
		entry.indicatorStroke:SetAttribute("ThemeStrk", "Strk")
		theme.applyTree(entry.indicator)
	end

	entry.indicator.Visible = active == true
	local role = active and "MenuSel" or "TopBtn"
	if entry.button:GetAttribute("ThemeBg") ~= role then
		entry.button:SetAttribute("ThemeBg", role)
		theme.applyInstance(entry.button)
	end

	entry.button:SetAttribute("Primary", active == true)
end

function GreasePencilPanels:setText(name, text)
	local entry = self.buttons[name]
	if entry and entry.label.Text ~= text then
		entry.label.Text = text
	end
end

function GreasePencilPanels:numberRow(panel, name, title, value, options, apply)
	local row = self:row(panel)
	self:label(row, title, 0, labelWidth)
	return self:numberField(row, name, value, labelWidth, nil, options, apply)
end

function GreasePencilPanels:numberField(row, name, value, x, width, options, apply)
	local size = if width then UDim2.new(0, width, 1, 0) else UDim2.new(1, -x, 1, 0)
	local box = tool.field(row, name, value, UDim2.fromOffset(x, 0), size, {
		min = options.min,
		max = options.max,
		step = options.step or (options.integer and 1 or 0.1),
		integer = options.integer,
	})
	box.TextSize = 12
	box.Parent.ZIndex = baseZ + 4
	box.ZIndex = baseZ + 5
	self.fields[name] = box
	table.insert(self.connections, numericInput.connect(box, nil, function()
		self:run(function()
			local number = tonumber(box.Text)
			assert(
				number and number == number and number >= options.min and number <= options.max,
				"Enter " .. options.min .. "-" .. options.max
			)
			if options.integer then
				number = math.round(number)
			end

			apply(number)
		end)
	end))
	return box
end

function GreasePencilPanels:sliderRow(panel, name, title, value, options, apply, brush)
	local row = self:row(panel)
	local inner = panelWidths[panel.key] - inset * 2 - 8
	local sliderWidth = inner - sliderLabelWidth - sliderFieldWidth - 4
	self:label(row, title, 0, sliderLabelWidth)
	local box
	local slider = PencilSlider.new(row, {
		name = name .. "Slider",
		x = sliderLabelWidth,
		width = sliderWidth,
		min = options.min,
		max = options.max,
		curve = options.curve,
		integer = options.integer,
		value = value,
		zIndex = baseZ + 4,
		onChange = function(number, final)
			local ok, err = pcall(apply, number, final)
			if not ok and final and self.notify then
				self.notify(cleanError(err))
			end

			if box and not box:IsFocused() then
				box.Text = tostring(number)
			end

			if brush then
				self:brushChanged(final)
			elseif final then
				self:refresh()
			end
		end,
	})
	self.sliders[name] = slider
	box = self:numberField(row, name, value, sliderLabelWidth + sliderWidth + 4, sliderFieldWidth, {
		min = options.fieldMin or options.min,
		max = options.fieldMax or options.max,
		step = options.step,
		integer = options.integer,
	}, function(number)
		apply(number, true)
		if brush then
			self:brushChanged(true)
		end
	end)
	return slider, box
end

function GreasePencilPanels:setSlider(name, value)
	local slider = self.sliders[name]
	if slider then
		slider:set(value)
	end
end

function GreasePencilPanels:anyDragging()
	for _, slider in self.sliders do
		if slider:isDragging() then
			return true
		end
	end

	return false
end

function GreasePencilPanels:brushPixels()
	local camera = workspace.CurrentCamera
	if not camera then
		return 4
	end

	local depth = math.max(self.editor.depth, 0.01)
	local visible = 2 * depth * math.tan(math.rad(camera.FieldOfView) / 2)
	local brush = self.editor.brush
	local factor = drawing.strokeScale[drawing.strokeKind(brush)] or 1
	return brush.width * factor / math.max(visible, 1e-6) * camera.ViewportSize.Y
end

function GreasePencilPanels:brushSequences()
	local colors, alphas = {}, {}
	for _, stop in self.editor.brush.stops do
		table.insert(colors, ColorSequenceKeypoint.new(stop.at, stop.color))
		table.insert(alphas, NumberSequenceKeypoint.new(stop.at, 1 - stop.alpha))
	end

	if colors[1].Time > 0 then
		table.insert(colors, 1, ColorSequenceKeypoint.new(0, colors[1].Value))
		table.insert(alphas, 1, NumberSequenceKeypoint.new(0, alphas[1].Value))
	end

	if colors[#colors].Time < 1 then
		table.insert(colors, ColorSequenceKeypoint.new(1, colors[#colors].Value))
		table.insert(alphas, NumberSequenceKeypoint.new(1, alphas[#alphas].Value))
	end

	return ColorSequence.new(colors), NumberSequence.new(alphas)
end

function GreasePencilPanels:refreshPreview()
	local brush = self.editor.brush
	local colors, alphas = self:brushSequences()
	local scale = math.max(self.scale.Scale, 0.001)
	local pixels = self:brushPixels()
	if self.previewSample then
		local factor = drawing.strokeScale[drawing.strokeKind(brush)] or 1
		self.previewSample:render(brush, math.clamp(pixels / scale, 1, previewHeight - 6) / factor)
		self.previewLabel.Text = (pixels >= 10 and tostring(math.round(pixels)) or string.format("%.1f", pixels)) .. " px"
	end

	local current = drawing.strokeKind(brush)
	for strokeKind, sample in self.tiles do
		local style = drawing.copy(brush)
		drawing.applyPreset(style, strokeKind)
		sample:render(style, tileThickness)
		self:setActive("Stroke" .. strokeKind, strokeKind == current)
	end

	if self.swatchGradient then
		self.swatchGradient.Color = colors
		self.swatchGradient.Transparency = alphas
	end
end

function GreasePencilPanels:brushChanged(final)
	self.pulseUntil = os.clock() + pulseTime
	self:refreshPreview()
	if not final then
		return
	end

	local editor = self.editor
	if editor.mode == "Select" and editor:selectedStroke() then
		self:run(function()
			editor:applyBrush(false)
			editor:status("Updated the selected stroke. Undo reverts it.")
		end)
	else
		self:refresh()
	end
end

function GreasePencilPanels:overPanel(point)
	for _, panel in self.panels do
		local frame = panel.window.frame
		if frame.Visible then
			local position, size = frame.AbsolutePosition, frame.AbsoluteSize
			if point.X >= position.X and point.X <= position.X + size.X and point.Y >= position.Y and point.Y <= position.Y + size.Y then
				return true
			end
		end
	end

	return false
end

function GreasePencilPanels:stepRing(active, scale)
	local editor = self.editor
	local ring = self.ring
	self.cursorScale.Scale = scale
	if not active then
		self.cursorGui.Enabled = false
		return
	end

	local mouse = inputModule:GetMouseLocation()
	local pulsing = self.shown and (self:anyDragging() or os.clock() < self.pulseUntil)
	local following = editor.mode == "Draw" and not self:overPanel(mouse)
	if not pulsing and not following then
		ring.Visible = false
		self.cursorGui.Enabled = false
		return
	end

	local brush = editor.brush
	local diameter = math.max(self:brushPixels() / scale, 3)
	local color = brush.stops[1] and brush.stops[1].color or Color3.new(1, 1, 1)
	local screen = self.cursorGui.AbsoluteSize / scale
	ring.Size = UDim2.fromOffset(diameter, diameter)
	ring.BackgroundColor3 = color
	if pulsing then
		ring.Position = UDim2.fromOffset(screen.X / 2, screen.Y / 2)
		ring.BackgroundTransparency = 1 - brush.opacity
		self.ringStroke.Transparency = 0.2
	else
		ring.Position = UDim2.fromOffset(mouse.X / scale, mouse.Y / scale)
		ring.BackgroundTransparency = 1 - brush.opacity * 0.35
		self.ringStroke.Transparency = 0.45
	end

	ring.Visible = true
	self.cursorGui.Enabled = true
end

function GreasePencilPanels:setField(name, value)
	local box = self.fields[name]
	if box and not box:IsFocused() then
		local text = tostring(value)
		if box.Text ~= text then
			box.Text = text
		end
	end
end

function GreasePencilPanels:buildPencil()
	local editor = self.editor
	local panel = self:createPanel("pencil", "Grease Pencil", true)
	local inner = panelWidths.pencil - inset * 2 - 8
	local third = math.floor((inner - 8) / 3)
	local half = math.floor((inner - 4) / 2)

	local tools = self:row(panel)
	local toolKeys = { Draw = "Z", Erase = "O" }
	for index, mode in { "Draw", "Erase", "Select" } do
		local button, label = self:button(tools, "Mode" .. mode, mode, (index - 1) * (third + 4), third, function()
			editor:setMode(if editor.mode == mode then nil else mode)
		end)
		if not toolKeys[mode] then
			continue
		end

		label.Size = UDim2.new(1, -10, 1, 0)
		local badge = make("TextLabel", button, "Key", {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -4, 0.5, 0),
			Size = UDim2.fromOffset(9, 14),
			BackgroundTransparency = 1,
			Text = tostring(toolKeys[mode]),
			FontFace = chrome.FONT,
			TextSize = 10,
			TextColor3 = textColor,
			TextTransparency = 0.5,
			Active = false,
			Interactable = false,
			ZIndex = baseZ + 6,
		})
		badge:SetAttribute("ThemeTxt", "Txt")
	end

	local kind = self:row(panel)
	local half = math.floor((inner - 4) / 2)
	self:button(kind, "Shape", "Brush", 0, half, function()
		editor:setShape(cycle(shapes, editor.shape))
	end)
	self:button(kind, "Space", "World", half + 4, inner - half - 4, function()
		local brush = editor.brush
		local current = if brush.onTop == true then "OnTop" elseif brush.space == "Camera" then "Screen" else "World"
		local nextSpace = cycle(spaceModes, current)
		local wasOnTop = brush.onTop == true
		brush.onTop = nextSpace == "OnTop"
		editor:setSpace(if nextSpace == "Screen" then "Camera" else "World")
		if brush.onTop then
			editor:status("On top: new strokes stay in the scene but draw over everything.")
		end
		if wasOnTop ~= brush.onTop then
			self:brushChanged(true)
		end
	end)

	local tileWidth = third
	local strokeRow
	for index, strokeKind in drawing.strokes do
		local column = (index - 1) % 3
		if column == 0 then
			strokeRow = self:row(panel, tileHeight)
		end

		local tile, tileLabel = self:button(strokeRow, "Stroke" .. strokeKind, strokeKind, column * (tileWidth + 4), tileWidth, function()
			drawing.applyPreset(editor.brush, strokeKind)
			editor:status(strokeKind .. " stroke. Size and color stay as they are.")
			self:brushChanged(true)
		end)
		tileLabel.AnchorPoint = Vector2.new(0, 1)
		tileLabel.Position = UDim2.new(0, 0, 1, -1)
		tileLabel.Size = UDim2.new(1, 0, 0, 12)
		tileLabel.TextSize = 10
		self.tiles[strokeKind] = StrokeSample.new(tile, {
			name = "Sample",
			position = UDim2.fromOffset(0, 2),
			width = tileWidth,
			height = tileHeight - 15,
			segments = 16,
			padding = 6,
			zIndex = baseZ + 6,
		})
	end

	local colorRow = self:row(panel)
	self:label(colorRow, "Color", 0, labelWidth)
	local swatch = make("TextButton", colorRow, "Swatch", {
		Position = UDim2.fromOffset(labelWidth, 2),
		Size = UDim2.new(1, -labelWidth, 1, -4),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = baseZ + 4,
	})
	make("UICorner", swatch, "Corner", { CornerRadius = UDim.new(0, 3) })
	local swatchStroke = make("UIStroke", swatch, "Outline", { Thickness = 1, Color = Color3.fromRGB(69, 41, 93) })
	swatchStroke:SetAttribute("ThemeStrk", "Strk")
	self.swatchGradient = make("UIGradient", swatch, "Gradient", {})
	self:connect(swatch.Activated, function()
		self:run(function()
			editor:openColor(swatch)
		end)
	end)

	local previewRow = self:row(panel, previewHeight)
	local previewBack = make("Frame", previewRow, "BrushPreview", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(15, 12, 19),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		ZIndex = baseZ + 4,
	})
	previewBack:SetAttribute("ThemeBg", "Pnl")
	make("UICorner", previewBack, "Corner", { CornerRadius = UDim.new(0, 4) })
	self.previewSample = StrokeSample.new(previewBack, {
		name = "Stroke",
		position = UDim2.fromOffset(2, 0),
		width = inner - 48,
		height = previewHeight,
		segments = 28,
		padding = 8,
		zIndex = baseZ + 5,
	})
	self.previewLabel = self:label(previewBack, "0 px", 0, 0, Enum.TextXAlignment.Right)
	self.previewLabel.AnchorPoint = Vector2.new(1, 0)
	self.previewLabel.Position = UDim2.new(1, -6, 0, 0)
	self.previewLabel.Size = UDim2.new(0, 40, 1, 0)
	self.previewLabel.TextSize = 11
	self.previewLabel.ZIndex = baseZ + 6

	self:sliderRow(panel, "Width", "Size", editor.brush.width, { min = 0.005, max = 3, curve = 2, fieldMin = 0.001, fieldMax = 100, step = 0.01 }, function(n)
		editor.brush.width = n
	end, true)
	self:sliderRow(panel, "Opacity", "Opacity", 100, { min = 0, max = 100, integer = true }, function(n)
		editor.brush.opacity = n / 100
	end, true)
	self:sliderRow(panel, "Smooth", "Smooth", editor.smoothing, { min = 0, max = 100, integer = true }, function(n)
		editor.smoothing = n
	end, false)

	local effectsToggle = self:row(panel)
	self:button(effectsToggle, "Effects", "Effects  +", 0, inner, function()
		self.effectsOpen = not self.effectsOpen
		self:saveSettings()
	end)

	local effects = {}
	local function effectRow(name, title, value, options, apply, brush)
		self:numberRow(panel, name, title, value, options, function(n)
			apply(n)
			if brush then
				self:brushChanged(true)
			end
		end)
		table.insert(effects, panel.content:FindFirstChild("Row" .. panel.order))
	end

	local function effectSlider(name, title, value, options, apply)
		self:sliderRow(panel, name, title, value, options, apply, true)
		table.insert(effects, panel.content:FindFirstChild("Row" .. panel.order))
	end

	effectSlider("TaperStart", "Taper in", 0, { min = 0, max = 100, integer = true }, function(n)
		editor.brush.taperStart = n / 100
	end)
	effectSlider("TaperEnd", "Taper out", 0, { min = 0, max = 100, integer = true }, function(n)
		editor.brush.taperEnd = n / 100
	end)
	effectRow("Reveal", "Draw-on", 0, { min = 0, max = 1000000, integer = true }, function(n)
		editor.brush.reveal = n
	end, true)
	effectRow("FadeIn", "Fade in", 0, { min = 0, max = 1000000, integer = true }, function(n)
		editor.brush.fadeIn = n
	end, true)
	effectRow("FadeOut", "Fade out", 0, { min = 0, max = 1000000, integer = true }, function(n)
		editor.brush.fadeOut = n
	end, true)
	effectRow("Depth", "Depth", editor.depth, { min = 0.1, max = 10000, step = 0.5 }, function(n)
		editor.depth = n
		self:refreshPreview()
	end, false)
	local applyRow = self:row(panel)
	self:button(applyRow, "ApplyStroke", "To stroke", 0, half, function()
		editor:applyBrush(false)
	end)
	self:button(applyRow, "ApplyDrawing", "To drawing", half + 4, half, function()
		editor:applyBrush(true)
	end)
	table.insert(effects, applyRow)
	self.effectRows = effects

	local panelsRow = self:row(panel)
	self:button(panelsRow, "ShowFrames", "Frames", 0, half, function()
		self:setPanelOpen("frames", not self.openPanels.frames)
	end)
	self:button(panelsRow, "ShowLayers", "Layers", half + 4, half, function()
		self:setPanelOpen("layers", not self.openPanels.layers)
	end)

	theme.applyTree(panel.window.frame)
end

function GreasePencilPanels:endScrub()
	local window = self.panels.frames.window
	if self.scrubbing and window.drag then
		window.drag.finish()
	end
end

function GreasePencilPanels:beginScrub(hit, input, overview)
	self:endScrub()
	inputModule.trackGuiPress(input, hit)
	local window = self.panels.frames.window
	local drag = { overview = overview, edge = 0, remainder = 0, time = os.clock() }
	self.scrubbing = drag
	local function seek(frame)
		if frame == self.editor:frame() then
			return
		end
		local ok, err = pcall(self.editor.seek, self.editor, frame)
		if not ok then
			self:endScrub()
			if self.notify then
				self.notify(cleanError(err))
			end
		end
	end
	drag.seek = seek
	local function move(x)
		local width = math.max(1, hit.AbsoluteSize.X)
		local fraction = (x - hit.AbsolutePosition.X) / width
		local maximum = self.refs.State.Timeline:GetMaxFrame()
		if overview then
			seek(math.round(math.clamp(fraction, 0, 1) * maximum))
		else
			local count = math.min(stripCells, maximum + 1)
			local index = math.clamp(math.floor(fraction * count), 0, count - 1)
			local edge = if fraction < 0 then -1 elseif fraction > 1 then 1 else 0
			if edge ~= drag.edge then
				drag.edge, drag.remainder, drag.time = edge, 0, os.clock()
			end
			drag.rate = 12 + math.min(1, math.abs(fraction - math.clamp(fraction, 0, 1))) * 120
			seek(math.min(maximum, self.stripFirst + index))
		end
	end
	window:track(input, function()
		move(inputModule:GetMouseLocation().X)
	end, function()
		self.scrubbing = nil
	end)
	move(input.Position.X)
end

function GreasePencilPanels:stepFrameStrip()
	local maximum = self.refs.State.Timeline:GetMaxFrame()
	if self.stripMaximum ~= maximum then
		self:refreshFrames()
	end
	local drag = self.scrubbing
	if not drag or drag.edge == 0 then
		return
	end
	local now = os.clock()
	local distance = drag.remainder + math.min(now - drag.time, 0.1) * drag.rate
	local frames = math.floor(distance)
	drag.time, drag.remainder = now, distance - frames
	if frames > 0 then
		local lastStart = math.max(0, maximum - stripCells + 1)
		local first = math.clamp(self.stripFirst + frames * drag.edge, 0, lastStart)
		if first ~= self.stripFirst then
			self.stripFirst = first
			drag.seek(if drag.edge < 0 then first else first + stripCells - 1)
		end
	end
end

function GreasePencilPanels:buildFrames()
	local editor = self.editor
	local panel = self:createPanel("frames", "Frames", true)
	local inner = panelWidths.frames - inset * 2 - 8
	local function capture(row, name, overview)
		local hit = make("TextButton", row, name, {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			AutoButtonColor = false,
			ZIndex = baseZ + 8,
		})
		self:connect(hit.InputBegan, function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				self:beginScrub(hit, input, overview)
			end
		end)
	end

	local range = self:row(panel, 19)
	make("UIListLayout", range, "RangeLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 6),
	})
	local function endpoint(text, order)
		local label = self:label(range, text, 0, 0)
		label.AutomaticSize = Enum.AutomaticSize.X
		label.TextTruncate = Enum.TextTruncate.None
		label.LayoutOrder = order
		return label
	end
	endpoint("0", 1)
	self.rangeEnd = endpoint("", 3)
	local track = make("Frame", range, "FullTimeline", {
		LayoutOrder = 2,
		Size = UDim2.fromScale(0, 1),
		BackgroundTransparency = 1,
		ZIndex = baseZ + 4,
	})
	make("UIFlexItem", track, "FillRange", { FlexMode = Enum.UIFlexMode.Fill })
	local rail = make("Frame", track, "Rail", {
		Position = UDim2.new(0, 0, 0.5, -3),
		Size = UDim2.new(1, 0, 0, 6),
		BorderSizePixel = 0,
		ZIndex = baseZ + 4,
	})
	rail:SetAttribute("ThemeBg", "Trk")
	self.rangeWindow = make("Frame", rail, "VisibleFrames", {
		Size = UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
		ZIndex = baseZ + 5,
	})
	self.rangeWindow:SetAttribute("ThemeBg", "Slider")
	self.rangeHead = make("Frame", rail, "Playhead", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(5, 14),
		BorderSizePixel = 0,
		ZIndex = baseZ + 6,
	})
	self.rangeHead:SetAttribute("ThemeBg", "Ph")
	capture(track, "ScrubTimeline", true)

	local strip = self:row(panel, 30)
	for index = 1, stripCells do
		local cell = make("Frame", strip, "Cell" .. index, {
			BackgroundColor3 = emptyColor,
			BorderSizePixel = 0,
			ZIndex = baseZ + 4,
		})
		make("UICorner", cell, "Corner", { CornerRadius = UDim.new(0, 2) })
		local outline = make("UIStroke", cell, "Current", {
			Thickness = 1,
			Enabled = false,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		})
		outline:SetAttribute("ThemeStrk", "Ph")
		local label = self:label(strip, "", 0, 48, Enum.TextXAlignment.Center)
		label.TextSize = 10
		self.cells[index] = { button = cell, outline = outline, label = label }
	end
	capture(strip, "ScrubFrames", false)

	local navigation = self:row(panel)
	local small = 26
	self:repeatButton(navigation, "PreviousDrawing", "<<", 0, small, function(count)
		for _ = 1, count do
			editor:jump(-1)
		end
	end)
	self:repeatButton(navigation, "PreviousFrame", "<", small + 4, small, function(count)
		assert(editor:frame() > 0, "Already at the first frame")
		editor:nudge(-count)
	end)
	self.frameLabel = self:label(navigation, "Frame 0", small * 2 + 8, inner - small * 4 - 16, Enum.TextXAlignment.Center)
	self:repeatButton(navigation, "NextFrame", ">", inner - small * 2 - 4, small, function(count)
		local before = editor:frame()
		editor:nudge(count)
		assert(editor:frame() ~= before, "Reached the end of the timeline")
	end)
	self:repeatButton(navigation, "NextDrawing", ">>", inner - small, small, function(count)
		for _ = 1, count do
			editor:jump(1)
		end
	end)

	local actions = self:row(panel)
	local quarter = math.floor((inner - 12) / 4)
	self:button(actions, "NewDrawing", "+ Blank", 0, quarter, function()
		editor:newKey(false)
	end)
	self:button(actions, "CopyDrawing", "Copy prev", quarter + 4, quarter, function()
		editor:newKey(true)
	end)
	self:button(actions, "DeleteDrawing", "Delete", (quarter + 4) * 2, quarter, function()
		editor:deleteKey()
	end)
	self:button(actions, "Onion", "Onion", (quarter + 4) * 3, inner - (quarter + 4) * 3, function()
		editor.onion = not editor.onion
	end)

	local timing = self:row(panel)
	local fieldWidth = 52
	self:label(timing, "Hold", 0, 32)
	self:numberField(timing, "Duration", editor.duration, 34, fieldWidth, { min = 1, max = 1000000, integer = true }, function(n)
		editor:setHold(n)
	end)
	self:label(timing, "Start", 34 + fieldWidth + 10, 34)
	self:numberField(timing, "StartFrame", 0, 34 + fieldWidth + 46, fieldWidth, { min = 0, max = 1000000, integer = true }, function(n)
		editor:moveKey(n)
	end)
	local fitX = 34 + fieldWidth * 2 + 56
	self:button(timing, "FitTimeline", "Fit timeline", fitX, inner - fitX, function()
		editor:fitTimeline()
	end)

	theme.applyTree(panel.window.frame)
end

function GreasePencilPanels:buildLayers()
	local editor = self.editor
	local panel = self:createPanel("layers", "Layers", true)
	local inner = panelWidths.layers - inset * 2 - 8
	local half = math.floor((inner - 4) / 2)

	local listRow = self:row(panel, 5 * (rowHeight + 2))
	local list = make("ScrollingFrame", listRow, "List", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ZIndex = baseZ + 4,
	})
	make("UIListLayout", list, "Layout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
	list:SetAttribute("ThemeScr", "Scr")
	self.layerList = list
	self.layerListRow = listRow

	local nameRow = self:row(panel)
	self:label(nameRow, "Name", 0, 40)
	local nameBox = tool.field(nameRow, "LayerName", "Layer 1", UDim2.fromOffset(42, 0), UDim2.new(1, -42, 1, 0))
	nameBox.TextSize = 12
	nameBox.Parent.ZIndex = baseZ + 4
	nameBox.ZIndex = baseZ + 5
	self.fields.LayerName = nameBox
	self:connect(nameBox.FocusLost, function()
		local layer = editor:currentLayer()
		if layer and nameBox.Text ~= layer.name then
			self:run(function()
				editor:renameLayer(nameBox.Text)
			end)
		else
			self:refresh()
		end
	end)

	self:sliderRow(panel, "LayerOpacity", "Opacity", 100, { min = 0, max = 100, integer = true }, function(n, final)
		if final then
			editor:setLayerOpacity(n)
		end
	end, false)

	local actions = self:row(panel)
	self:button(actions, "AddLayer", "+ Layer", 0, half, function()
		editor:addLayer()
	end)
	self:button(actions, "DeleteLayer", "Delete", half + 4, half, function()
		editor:deleteLayer()
	end)

	theme.applyTree(panel.window.frame)
end

function GreasePencilPanels:layerRow(index)
	local entry = self.layerRows[index]
	if entry then
		return entry
	end

	local editor = self.editor
	local row = make("Frame", self.layerList, "Layer" .. index, {
		Size = UDim2.new(1, -4, 0, rowHeight),
		BackgroundTransparency = 1,
		LayoutOrder = index,
		ZIndex = baseZ + 4,
	})
	entry = { row = row }
	entry.eye, entry.eyeLabel = tool.button(row, "Visible", "On", UDim2.fromOffset(0, 0), UDim2.new(0, 30, 1, 0), function()
		self:run(function()
			editor:toggleLayerVisible(entry.id)
		end)
	end)
	entry.lock, entry.lockLabel = tool.button(row, "Lock", "Edit", UDim2.fromOffset(34, 0), UDim2.new(0, 34, 1, 0), function()
		self:run(function()
			editor:toggleLayerLock(entry.id)
		end)
	end)
	entry.name, entry.nameLabel = tool.button(row, "Pick", "Layer", UDim2.fromOffset(72, 0), UDim2.new(1, -72, 1, 0), function()
		self:run(function()
			editor:setLayer(entry.id)
		end)
	end)
	for _, label in { entry.eyeLabel, entry.lockLabel, entry.nameLabel } do
		label.TextSize = 11
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.TextWrapped = false
	end

	entry.nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	make("UIPadding", entry.nameLabel, "Padding", { PaddingLeft = UDim.new(0, 6) })
	for _, button in { entry.eye, entry.lock, entry.name } do
		button.ZIndex = baseZ + 5
	end

	for _, label in { entry.eyeLabel, entry.lockLabel, entry.nameLabel } do
		label.ZIndex = baseZ + 6
	end

	theme.applyTree(row)
	self.layerRows[index] = entry
	return entry
end

local function markActive(button, active)
	local role = active and "MenuSel" or "TopBtn"
	if button:GetAttribute("ThemeBg") ~= role then
		button:SetAttribute("ThemeBg", role)
		theme.applyInstance(button)
	end

	button:SetAttribute("Primary", active == true)
end

function GreasePencilPanels:setStatus(message)
	if self.statusLabel then
		self.statusLabel.Text = tostring(message or "")
	end
end

function GreasePencilPanels:refreshPencil()
	local editor = self.editor
	local brush = editor.brush
	for _, mode in { "Draw", "Erase", "Select" } do
		self:setActive("Mode" .. mode, editor.mode == mode)
	end

	self:setText("Shape", editor.shape)
	self:setText("Space", if brush.onTop == true then "On top" elseif brush.space == "Camera" then "Screen" else "World")
	for name, value in {
		Width = brush.width,
		Opacity = math.round(brush.opacity * 100),
		Smooth = editor.smoothing,
		TaperStart = math.round(brush.taperStart * 100),
		TaperEnd = math.round(brush.taperEnd * 100),
	} do
		self:setField(name, value)
		self:setSlider(name, value)
	end

	self:setField("Reveal", brush.reveal)
	self:setField("FadeIn", brush.fadeIn)
	self:setField("FadeOut", brush.fadeOut)
	self:setField("Depth", editor.depth)
	self:setText("Effects", self.effectsOpen and "Effects  -" or "Effects  +")
	for _, row in self.effectRows or {} do
		row.Visible = self.effectsOpen
	end

	self:setActive("ShowFrames", self.openPanels.frames)
	self:setActive("ShowLayers", self.openPanels.layers)
	self:refreshPreview()
end

function GreasePencilPanels:refreshFrames()
	local editor = self.editor
	local layer = editor:currentLayer()
	local at = editor:frame()
	local key = editor:currentKey()
	local maximum = self.refs.State.Timeline:GetMaxFrame()
	local count = math.min(stripCells, maximum + 1)
	local lastStart = maximum + 1 - count
	local first = math.clamp(self.stripFirst or 0, 0, lastStart)
	if (self.scrubbing and self.scrubbing.overview) or at < first or at >= first + count then
		first = math.clamp(at - math.floor(count / 2), 0, lastStart)
	end
	self.stripFirst, self.stripMaximum = first, maximum
	self.rangeEnd.Text = tostring(maximum)
	local span = math.max(1, maximum)
	self.rangeWindow.Position = UDim2.fromScale(first / span, 0)
	self.rangeWindow.Size = UDim2.fromScale(if maximum == 0 then 1 else (count - 1) / span, 1)
	self.rangeHead.Position = UDim2.fromScale(math.clamp(at / span, 0, 1), 0.5)

	local width = panelWidths.frames - inset * 2 - 8
	local keys = layer and layer.keys
	local lo, hi = 0, keys and #keys or 0
	while lo < hi do
		local mid = math.ceil((lo + hi) / 2)
		if keys[mid].frame <= first then
			lo = mid
		else
			hi = mid - 1
		end
	end
	for index, cell in self.cells do
		local frame = first + index - 1
		cell.button.Visible = index <= count
		cell.label.Visible = index <= count and frame % 5 == 0
		if index > count then
			continue
		end
		cell.button.Position = UDim2.new((index - 1) / count, 0, 0, 14)
		cell.button.Size = UDim2.new(1 / count, -1, 0, 15)
		if cell.label.Visible then
			local text = tostring(frame)
			local labelWidth = #text * 7 + 2
			local x = math.clamp(width * (index - 0.5) / count - labelWidth / 2, 0, width - labelWidth)
			cell.label.Text = text
			cell.label.Size = UDim2.fromOffset(labelWidth, 13)
			cell.label.Position = UDim2.fromOffset(math.round(x), 0)
		end
		if keys and keys[lo + 1] and keys[lo + 1].frame <= frame then
			lo += 1
		end
		local candidate = keys and keys[lo]
		local role = "Trk"
		if candidate then
			if candidate.frame == frame then
				role = "KfD"
			elseif frame < candidate.frame + candidate.duration then
				role = "MenuSel"
			end
		end
		if cell.button:GetAttribute("ThemeBg") ~= role then
			cell.button:SetAttribute("ThemeBg", role)
			theme.applyInstance(cell.button)
		end
		cell.outline.Enabled = frame == at
	end

	local detail
	if not key then
		detail = "empty"
	elseif key.frame == at then
		detail = #key.strokes .. (#key.strokes == 1 and " stroke" or " strokes")
	else
		detail = "held from " .. key.frame
	end

	self.frameLabel.Text = "Frame " .. at .. "  " .. detail
	self:setField("Duration", key and key.duration or editor.duration)
	self:setField("StartFrame", key and key.frame or at)
	self:setActive("Onion", editor.onion)
end

function GreasePencilPanels:refreshLayers()
	local editor = self.editor
	local document = editor:document()
	local current = editor:currentLayer()
	for index, layer in document.layers do
		local entry = self:layerRow(index)
		entry.id = layer.id
		entry.row.Visible = true
		if entry.nameLabel.Text ~= layer.name then
			entry.nameLabel.Text = layer.name
		end

		entry.eyeLabel.Text = layer.visible and "On" or "Off"
		entry.lockLabel.Text = layer.locked and "Lock" or "Edit"
		markActive(entry.name, layer == current)
	end

	for index = #document.layers + 1, #self.layerRows do
		self.layerRows[index].row.Visible = false
	end

	if #document.layers == 0 then
		self:setField("LayerName", "Layer 1")
	else
		self:setField("LayerName", current and current.name or "")
	end

	local layerOpacity = current and math.round(current.opacity * 100) or 100
	self:setField("LayerOpacity", layerOpacity)
	self:setSlider("LayerOpacity", layerOpacity)
end

function GreasePencilPanels:refresh()
	if self.destroyed then
		return
	end

	self:setActive("Toggle_pencil", self.openPanels.pencil)
	self:setActive("Toggle_frames", self.openPanels.frames)
	self:refreshPencil()
	self:refreshFrames()
	self:refreshLayers()
end

function GreasePencilPanels:step()
	if self.destroyed then
		return
	end

	local refs = self.refs
	local source = refs.ScreenGui
	local sourceScale = source:FindFirstChildOfClass("UIScale")
	local scale = sourceScale and sourceScale.Scale or 1
	if self.scale.Scale ~= scale then
		self.scale.Scale = scale
		self:clampAll()
	end

	local active = self.isCameraView() and self.viewActive()
	local show = active and refs.State.HUDHidden ~= true
	self.editor:setVisible(active)
	self:stepRing(show and self.openPanels.pencil, scale)
	local mode = self.editor.mode or "None"
	if self.gui:GetAttribute("PencilActive") ~= active then
		self.gui:SetAttribute("PencilActive", active == true)
		if active and self.cameraTip then
			self.cameraTip()
		end
	end

	if self.gui:GetAttribute("PencilMode") ~= mode then
		self.gui:SetAttribute("PencilMode", mode)
	end
	if show and self.openPanels.frames then
		self:stepFrameStrip()
	end
	if show == self.shown then
		return
	end

	self.shown = show
	if show then
		self.gui.Enabled = true
		self:refresh()
		self:clampAll()
	else
		self.editor:closeColor()
	end

	for key, panel in self.panels do
		panel.window:setState(self:panelVisible(key), not show, not show)
	end

	if not show then
		self:endScrub()
		self.gui.Enabled = false
	end
end

function GreasePencilPanels:isShown()
	return self.shown
end

function GreasePencilPanels:destroy()
	if self.destroyed then
		return
	end

	self.destroyed = true
	self:stopRepeat()
	if self.editor.onRefresh then
		self.editor.onRefresh = nil
	end

	self.editor.onStatus = nil
	self.editor.onBrushChanged = nil
	for _, slider in self.sliders do
		slider:destroy()
	end

	self.cursorGui:Destroy()
	for _, connection in self.connections do
		connection:Disconnect()
	end

	table.clear(self.connections)
	for _, panel in self.panels do
		panel.window:destroy()
	end

	self.gui:Destroy()
end

return GreasePencilPanels
