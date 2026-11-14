local require = require(script:FindFirstAncestor("container").requireModule)

local theme = require("theme")
local inputModule = require("userInputService")

local PencilSlider = {}
PencilSlider.__index = PencilSlider

local trackHeight = 4
local knobSize = 10
local accent = Color3.fromRGB(204, 38, 255)
local knobColor = Color3.fromRGB(235, 228, 242)

local function make(className, parent, name, props)
	local object = Instance.new(className)
	object.Name = name
	for key, value in props do
		object[key] = value
	end

	object.Parent = parent
	return object
end

function PencilSlider.new(parent, options)
	local self = setmetatable({
		min = options.min,
		max = options.max,
		curve = options.curve or 1,
		integer = options.integer == true,
		onChange = options.onChange,
		value = options.min,
		connections = {},
		dragging = false,
		destroyed = false,
	}, PencilSlider)

	local z = options.zIndex or 1
	local hit = make("TextButton", parent, options.name or "Slider", {
		Position = UDim2.fromOffset(options.x, 0),
		Size = UDim2.new(0, options.width, 1, 0),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		ZIndex = z,
	})
	local track = make("Frame", hit, "Track", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, knobSize / 2, 0.5, 0),
		Size = UDim2.new(1, -knobSize, 0, trackHeight),
		BackgroundColor3 = Color3.fromRGB(51, 0, 77),
		BorderSizePixel = 0,
		Active = false,
		ZIndex = z + 1,
	})
	track:SetAttribute("ThemeBg", "TopBtn")
	make("UICorner", track, "Corner", { CornerRadius = UDim.new(1, 0) })
	local fill = make("Frame", track, "Fill", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = accent,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = z + 2,
	})
	make("UICorner", fill, "Corner", { CornerRadius = UDim.new(1, 0) })
	local knob = make("Frame", track, "Knob", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(knobSize, knobSize),
		BackgroundColor3 = knobColor,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = z + 3,
	})
	make("UICorner", knob, "Corner", { CornerRadius = UDim.new(1, 0) })
	local ring = make("UIStroke", knob, "Ring", { Thickness = 1, Color = accent, Transparency = 0.2 })

	self.hit, self.track, self.fill, self.knob, self.ring = hit, track, fill, knob, ring
	fill:SetAttribute("ThemeBg", "Slider")
	knob:SetAttribute("ThemeBg", "Txt")
	ring:SetAttribute("ThemeStrk", "Slider")
	theme.applyTree(hit)

	self:connect(hit.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:beginDrag(input)
		end
	end)
	self:connect(hit.MouseEnter, function()
		knob.Size = UDim2.fromOffset(knobSize + 2, knobSize + 2)
	end)
	self:connect(hit.MouseLeave, function()
		if not self.dragging then
			knob.Size = UDim2.fromOffset(knobSize, knobSize)
		end
	end)
	self:set(options.value or options.min)
	return self
end

function PencilSlider:connect(signal, callback)
	local connection = signal:Connect(callback)
	table.insert(self.connections, connection)
	return connection
end

function PencilSlider:toAlpha(value)
	local t = math.clamp((value - self.min) / math.max(self.max - self.min, 1e-9), 0, 1)
	return t ^ (1 / self.curve)
end

function PencilSlider:fromAlpha(alpha)
	local value = self.min + (self.max - self.min) * math.clamp(alpha, 0, 1) ^ self.curve
	if self.integer then
		return math.round(value)
	end

	local step = value < 0.1 and 1000 or value < 1 and 100 or 10
	return math.round(value * step) / step
end

function PencilSlider:set(value)
	if self.dragging then
		return
	end

	self:paint(value)
end

function PencilSlider:paint(value)
	self.value = value
	local alpha = self:toAlpha(value)
	self.fill.Size = UDim2.fromScale(alpha, 1)
	self.knob.Position = UDim2.fromScale(alpha, 0.5)
end

function PencilSlider:valueAt(x)
	local position, size = self.track.AbsolutePosition.X, self.track.AbsoluteSize.X
	return self:fromAlpha((x - position) / math.max(size, 1))
end

function PencilSlider:emit(final)
	if self.onChange then
		self.onChange(self.value, final)
	end
end

function PencilSlider:beginDrag(input)
	if self.drag then
		self.drag.finish()
	end

	inputModule.trackGuiPress(input, self.hit)
	local drag = { connections = {} }
	self.drag = drag
	self.dragging = true

	local function update()
		local value = self:valueAt(inputModule:GetMouseLocation().X)
		if value ~= self.value then
			self:paint(value)
			self:emit(false)
		end
	end

	function drag.finish()
		if self.drag ~= drag then
			return
		end

		self.drag = nil
		self.dragging = false
		self.knob.Size = UDim2.fromOffset(knobSize, knobSize)
		for _, connection in drag.connections do
			connection:Disconnect()
		end

		if not self.destroyed then
			self:emit(true)
		end
	end

	table.insert(drag.connections, inputModule.InputChanged:Connect(function(changed)
		if changed.UserInputType == Enum.UserInputType.MouseMovement then
			update()
		end
	end))
	table.insert(drag.connections, inputModule.InputEnded:Connect(function(ended)
		if ended.UserInputType == Enum.UserInputType.MouseButton1 then
			drag.finish()
		end
	end))
	table.insert(drag.connections, inputModule.WindowFocusReleased:Connect(drag.finish))
	update()
end

function PencilSlider:isDragging()
	return self.dragging
end

function PencilSlider:destroy()
	if self.destroyed then
		return
	end

	self.destroyed = true
	if self.drag then
		self.drag.finish()
	end

	for _, connection in self.connections do
		connection:Disconnect()
	end

	table.clear(self.connections)
end

return PencilSlider
