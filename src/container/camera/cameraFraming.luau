-- riftkuro
-- matchesfirst
local framing = {}

function framing.geometry(width, height, fov, fit, ratio)
	if width <= 0 or height <= 0 then
		return 1, 1, fov, 1
	end
	local gateHeight = math.min(height, width / ratio) * 0.92
	if not fit then
		return gateHeight * ratio / width, gateHeight / height, fov, 1
	end
	local tangent = math.tan(math.rad(fov) * 0.5)
	local maxViewHeight = gateHeight * math.tan(math.rad(120) * 0.5) / tangent
	local viewHeight = math.min(height, maxViewHeight)
	local adjusted = math.deg(2 * math.atan(tangent * viewHeight / gateHeight))
	return gateHeight * ratio / width, gateHeight / height, math.clamp(adjusted, 1, 120), viewHeight / height
end

function framing.ratio(settings)
	if settings.match then
		local camera = workspace.CurrentCamera
		local size = camera and camera.ViewportSize
		if size and size.Y > 0 and size.X > 0 then
			return size.X / size.Y
		end
	end
	return (settings.w or 16) / (settings.h or 9)
end

function framing.controls(frame, chrome, settings, change, z)
	local function button(parent, name, title, x, y, width, fn)
		local b, label =
			chrome.menuButton(parent, name, title, UDim2.fromOffset(x, y), UDim2.fromOffset(width, 22), z + 2)
		label.TextSize = 11
		b.Activated:Connect(fn)
		return label
	end
	local menu = Instance.new("Frame")
	menu.Name = "FramingOptions"
	menu.Position = UDim2.fromOffset(8, 64)
	menu.Size = UDim2.fromOffset(234, 86)
	menu.BorderSizePixel = 0
	menu:SetAttribute("ThemeBg", "Pnl")
	menu.ZIndex = z + 1
	menu.Visible = false
	menu.Parent = frame
	local widthBox, heightBox
	local decalLabel, matchLabel
	local function paint()
		local camera = workspace.CurrentCamera
		local size = settings.match and camera and camera.ViewportSize
		if not widthBox:IsFocused() and not heightBox:IsFocused() then
			widthBox.Text = tostring(if size then math.round(size.X) else settings.w or 16)
			heightBox.Text = tostring(if size then math.round(size.Y) else settings.h or 9)
		end
		matchLabel.Text = if settings.match then "MATCH VIEW: ON" else "MATCH VIEW: OFF"
		decalLabel.Text = if settings.decals == false then "DECALS: OFF" else "DECALS: ON"
	end
	local function commit(nextValues)
		for key, value in nextValues do
			settings[key] = value
		end
		change(table.clone(settings), nextValues.w ~= nil or nextValues.match ~= nil)
		paint()
	end
	local full = frame.Full
	local ratioPosition = full.Position - UDim2.fromOffset(74, 0)
	local ratio = chrome.menuButton(frame, "Ratio", "RATIO", ratioPosition, full.Size, full.ZIndex)
	ratio.Activated:Connect(function()
		menu.Visible = not menu.Visible
	end)
	decalLabel = button(frame.Header, "Decals", "", 0, 3, 84, function()
		commit({ decals = settings.decals == false })
	end)
	for i, pair in { { 16, 9 }, { 1, 1 }, { 9, 16 }, { 21, 9 } } do
		button(menu, "Preset" .. i, pair[1] .. ":" .. pair[2], 5 + (i - 1) * 57, 4, 53, function()
			commit({ w = pair[1], h = pair[2], match = false })
		end)
	end
	local function field(name, x)
		local box = Instance.new("TextBox")
		box.Name = name
		box.Position = UDim2.fromOffset(x, 32)
		box.Size = UDim2.fromOffset(105, 20)
		box.FontFace = chrome.FONT
		box.TextSize = 12
		box.BorderSizePixel = 0
		box:SetAttribute("ThemeBg", "TopBtn")
		box:SetAttribute("ThemeTxt", "Txt")
		box.ZIndex = z + 2
		box.Parent = menu
		box.FocusLost:Connect(function()
			local w, h = tonumber(widthBox.Text), tonumber(heightBox.Text)
			if settings.match and workspace.CurrentCamera then
				local size = workspace.CurrentCamera.ViewportSize
				if w == math.round(size.X) and h == math.round(size.Y) then
					return
				end
			end
			if w and h and w >= 0.01 and h >= 0.01 and w <= 100000 and h <= 100000 then
				commit({ w = w, h = h, match = false })
			else
				paint()
			end
		end)
		return box
	end
	widthBox, heightBox = field("Width", 6), field("Height", 124)
	matchLabel = button(menu, "MatchView", "", 5, 58, 224, function()
		commit({ match = not settings.match })
	end)
	local actions = Instance.new("ScrollingFrame")
	actions.Name = "CameraTools"
	actions.BackgroundTransparency = 1
	actions.BorderSizePixel = 0
	actions.Position = UDim2.fromOffset(6, 34)
	actions.Size = UDim2.new(1, -12, 0, 30)
	actions.ScrollBarThickness = 2
	actions.ScrollingDirection = Enum.ScrollingDirection.X
	actions.ZIndex = z
	actions.Visible = false
	actions.Parent = frame
	local tools = {}
	local contentWidth = 0
	for _, name in { "LinkFOV", "StaticFOV", "Ratio", "Full", "Fit", "Dock", "Grid" } do
		local control = frame:FindFirstChild(name)
		if control then
			table.insert(tools, { control, control.Position, contentWidth })
			contentWidth += control.Size.X.Offset + 6
		end
	end
	actions.CanvasSize = UDim2.fromOffset(contentWidth, 0)
	local menuScale = Instance.new("UIScale")
	menuScale.Parent = menu
	local compactTools
	local function layout()
		local width = frame.AbsoluteSize.X
		local oldScale = frame:FindFirstChildOfClass("UIScale")
		if oldScale then
			local scale = math.max(0.1, oldScale.Scale)
			width /= scale
		end
		local narrow = width + ratioPosition.X.Offset < 160
		actions.Visible = narrow
		if compactTools ~= narrow then
			compactTools = narrow
			for _, entry in tools do
				entry[1].Parent = if narrow then actions else frame
				entry[1].Position = if narrow then UDim2.fromOffset(entry[3], 1) else entry[2]
			end
		end
		local accessory = frame.Header.HideAccessories
		local compact = width < 390
		local accessoryWidth, decalWidth = if compact then 65 else 140, if compact then 65 else 84
		accessory.Position = UDim2.new(1, -38 - accessoryWidth, 0, 3)
		accessory.Size = UDim2.fromOffset(accessoryWidth, 24)
		accessory.TextLabel.TextTruncate = Enum.TextTruncate.AtEnd
		local decals = decalLabel.Parent
		decals.Position = UDim2.new(1, -42 - accessoryWidth - decalWidth, 0, 3)
		decals.Size = UDim2.fromOffset(decalWidth, 24)
		for _, item in { frame.Header.Title, frame.Header.WindowDrag } do
			item.Size = UDim2.new(1, -58 - accessoryWidth - decalWidth, 1, 0)
		end
		menuScale.Scale = math.clamp((width - 16) / 234, 0.3, 1)
		local menuLeft = if narrow then 8 else width + ratioPosition.X.Offset
		menu.Position = UDim2.fromOffset(math.clamp(menuLeft, 8, math.max(8, width - menu.Size.X.Offset * menuScale.Scale - 8)), 64)
	end
	local viewportChanged
	local function bindCamera()
		if viewportChanged then
			viewportChanged:Disconnect()
		end
		local camera = workspace.CurrentCamera
		if camera then
			viewportChanged = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				if settings.match then
					paint()
				end
			end)
		end
		paint()
	end
	local cameraChanged = workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
	frame.Destroying:Once(function()
		cameraChanged:Disconnect()
		if viewportChanged then
			viewportChanged:Disconnect()
		end
	end)
	bindCamera()
	layout()
	frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	paint()
end

local decalProperties = {
	ColorMapContent = true,
	Rotation = true,
	UVOffset = true,
	UVScale = true,
	Color3 = true,
	Transparency = true,
	Face = true,
	ZIndex = true,
	Name = true,
}

local tileProperties = {
	StudsPerTileU = true,
	StudsPerTileV = true,
	OffsetStudsU = true,
	OffsetStudsV = true,
}

local function mirrorDecal(item, copy)
	local decal
	for _, candidate in copy:GetChildren() do
		if
			candidate.ClassName == item.ClassName
			and candidate.Name == item.Name
			and not candidate:GetAttribute("EclipsePreviewBound")
		then
			decal = candidate
			break
		end
	end
	decal = decal or Instance.fromExisting(item)
	decal:SetAttribute("EclipsePreviewBound", true)
	decal.Parent = copy
	local visible = true
	local function opacity(show)
		visible = show
		decal.LocalTransparencyModifier = if show then item.LocalTransparencyModifier else 1
	end
	local connection = item.Changed:Connect(function(property)
		if property == "LocalTransparencyModifier" then
			opacity(visible)
		elseif decalProperties[property] or item:IsA("Texture") and tileProperties[property] then
			decal[property] = item[property]
		elseif property == "Texture" then
			decal.ColorMapContent = item.ColorMapContent
		end
	end)
	return {
		show = opacity,
		clear = function()
			connection:Disconnect()
			decal:Destroy()
		end,
	}
end

local function mirrorImage(item, surface, copy)
	local decal = Instance.new("Decal")
	decal.Name = "PreviewFace"
	decal.Parent = copy
	local signals = {}
	local visible = true
	local function update()
		local shown = visible and surface.Enabled and (not surface.Adornee or surface.Adornee == surface.Parent)
		local node = item
		while shown and node and node ~= surface do
			if node:IsA("GuiObject") then
				shown = node.Visible
			end
			node = node.Parent
		end
		decal.Face = surface.Face
		decal.Texture = item.Image
		decal.Color3 = item.ImageColor3
		decal.ZIndex = item.ZIndex
		decal.Transparency = if shown then item.ImageTransparency else 1
	end
	local function watch(node, property)
		table.insert(signals, node:GetPropertyChangedSignal(property):Connect(update))
	end
	for _, property in { "Image", "ImageColor3", "ImageTransparency", "ZIndex" } do
		watch(item, property)
	end
	local node = item
	while node and node ~= surface do
		if node:IsA("GuiObject") then
			watch(node, "Visible")
		end
		node = node.Parent
	end
	for _, property in { "Face", "Enabled", "Adornee" } do
		watch(surface, property)
	end
	return {
		show = function(show)
			visible = show
			update()
		end,
		clear = function()
			for _, connection in signals do
				connection:Disconnect()
			end
			decal:Destroy()
		end,
	}
end

function framing.faces(source, copy, includeDecals)
	local visible = true
	local links = {}
	local function forget(item)
		local link = links[item]
		if link then
			links[item] = nil
			link.clear()
		end
	end
	local function observe(item)
		if links[item] or not item:IsDescendantOf(source) then
			return
		end
		local link
		if includeDecals and item:IsA("Decal") and item.Parent == source then
			link = mirrorDecal(item, copy)
		elseif item:IsA("ImageLabel") or item:IsA("ImageButton") then
			local surface
			local image
			local function attach()
				if image then
					image.clear()
					image = nil
				end
				surface = item:FindFirstAncestorWhichIsA("SurfaceGui")
				if surface and surface.Parent == source then
					image = mirrorImage(item, surface, copy)
					image.show(visible)
				end
			end
			local moved = item.AncestryChanged:Connect(attach)
			attach()
			link = {
				show = function(show)
					if image then
						image.show(show)
					end
				end,
				clear = function()
					moved:Disconnect()
					if image then
						image.clear()
					end
				end,
			}
		end
		if link then
			links[item] = link
			link.show(visible)
		end
	end
	local added = source.DescendantAdded:Connect(observe)
	local removed = source.DescendantRemoving:Connect(forget)
	for _, child in source:GetChildren() do
		if child:IsA("SurfaceGui") then
			for _, item in child:GetDescendants() do
				observe(item)
			end
		else
			observe(child)
		end
	end
	copy.Destroying:Once(function()
		added:Disconnect()
		removed:Disconnect()
		for item in links do
			forget(item)
		end
	end)
	return function(show)
		if visible == show then
			return
		end
		visible = show
		for _, link in links do
			link.show(show)
		end
	end
end

return framing
