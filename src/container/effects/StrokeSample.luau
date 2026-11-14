local require = require(script:FindFirstAncestor("container").requireModule)

local drawing = require(script:FindFirstAncestor("container").shared.drawing)

local StrokeSample = {}
StrokeSample.__index = StrokeSample

local white = Color3.new(1, 1, 1)

local function make(className, parent, name, props)
	local object = Instance.new(className)
	object.Name = name
	for key, value in props do
		object[key] = value
	end

	object.Parent = parent
	return object
end

function StrokeSample.new(parent, options)
	local self = setmetatable({
		width = options.width,
		height = options.height,
		count = options.segments or 18,
		padding = options.padding or 4,
		segments = {},
		signature = nil,
	}, StrokeSample)

	local z = options.zIndex or 1
	self.holder = make("Frame", parent, options.name or "Sample", {
		Position = options.position or UDim2.new(),
		Size = UDim2.fromOffset(options.width, options.height),
		BackgroundTransparency = 1,
		Active = false,
		Interactable = false,
		ZIndex = z,
	})
	for index = 1, self.count do
		local segment = make("Frame", self.holder, "Segment" .. index, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = white,
			BorderSizePixel = 0,
			Active = false,
			Interactable = false,
			ZIndex = z + 1,
		})
		make("UICorner", segment, "Corner", { CornerRadius = UDim.new(1, 0) })
		local glow = make("UIStroke", segment, "Glow", {
			Thickness = 2,
			Transparency = 0.55,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Enabled = false,
		})
		self.segments[index] = { frame = segment, glow = glow }
	end

	return self
end

function StrokeSample:point(u, amplitude)
	local x = self.padding + u * (self.width - self.padding * 2)
	local y = self.height / 2 + math.sin(u * math.pi * 2) * amplitude
	return Vector2.new(x, y)
end

function StrokeSample:render(style, thickness)
	local kind = drawing.strokeKind(style)
	local parts = { kind, thickness, style.opacity, style.taperStart, style.taperEnd }
	for _, stop in style.stops do
		table.insert(parts, stop.at .. ":" .. tostring(stop.color) .. ":" .. stop.alpha)
	end

	local signature = table.concat(parts, "|")
	if signature == self.signature then
		return
	end

	self.signature = signature
	local amplitude = math.max(0, self.height / 2 - thickness / 2 - 3)
	local glows = drawing.glow(kind)
	local baseWidth = math.max(style.width, 1e-6)
	for index, segment in self.segments do
		local from = self:point((index - 1) / self.count, amplitude)
		local to = self:point(index / self.count, amplitude)
		local middle = (index - 0.5) / self.count
		local taper = drawing.width(style, middle) / baseWidth
		local thick = thickness * taper * drawing.grain(kind, index)
		local on = kind ~= "Dashed" or index % 3 ~= 0
		local color, alpha = drawing.color(style, middle)
		local opacity = style.opacity * alpha * drawing.shade(kind, index)
		local delta = to - from
		local frame = segment.frame
		frame.Visible = on and thick > 0.15 and opacity > 0.01
		frame.Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2)
		frame.Size = UDim2.fromOffset(delta.Magnitude + math.min(thick, 6) * 0.6, math.max(thick, 1))
		frame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		frame.BackgroundColor3 = glows and color:Lerp(white, 0.35) or color
		frame.BackgroundTransparency = 1 - opacity
		segment.glow.Enabled = glows
		if glows then
			segment.glow.Color = color
			segment.glow.Thickness = math.max(1.5, thick * 0.6)
		end
	end
end

function StrokeSample:destroy()
	self.holder:Destroy()
end

return StrokeSample
