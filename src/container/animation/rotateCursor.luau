-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local coreGui = game:GetService("CoreGui")
local runService = game:GetService("RunService")
local userInputService = game:GetService("UserInputService")

local cursorModule = require("cursor")
local rotationCursor = {}
local guiName = "EclipseRotateCursor"
local renderName = "EclipseAnimator_RotationCursor"
local restoreAttribute = "EclipseRestoreMouseIconEnabled"
local restorePluginAttribute = "EclipseRestorePluginMouseIcon"
local blankCursor = "rbxasset://textures/Blank.png"
local white = Color3.fromRGB(250, 250, 250)
local outlineValue = Color3.fromRGB(25, 25, 29)
local dashPitch = 9
local dashLength = 5

local gui, cursor, guide, normalIcon, trackballIcon, circle, readout
local circleRadius
local pivot, previousMouseVisible
local pluginMouse, previousPluginIcon
local active = false
local isCurrent
local focused = true
local trackball = false
local dashes = {}
local visibleDashCount = 0
local lastMouse, lastProjection, lastLength
local connections = {}

local function frame(name, parent)
	local value = Instance.new("Frame")
	value.Name = name
	value.BackgroundTransparency = 1
	value.BorderSizePixel = 0
	value.AnchorPoint = Vector2.new(0.5, 0.5)
	value.Size = UDim2.fromOffset(0, 0)
	value.Active = false
	value.Parent = parent
	return value
end

local function segment(parent, from, to, thickness, color, layer)
	local delta = to - from
	local value = frame("Stroke", parent)
	value.AnchorPoint = Vector2.new(0.5, 0.5)
	value.Position = UDim2.fromOffset((from.X + to.X) * 0.5, (from.Y + to.Y) * 0.5)
	value.Size = UDim2.fromOffset(delta.Magnitude + thickness * 0.5, thickness)
	value.Rotation = math.deg(math.atan2(delta.Y, delta.X))
	value.BackgroundColor3 = color
	value.BackgroundTransparency = 0
	value.ZIndex = layer
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, thickness * 0.5)
	corner.Parent = value
	return value
end

local function arrows(parent, vertical)
	local paths = {
		{ Vector2.new(-10, 0), Vector2.new(10, 0) },
		{ Vector2.new(-10, 0), Vector2.new(-5, -5) },
		{ Vector2.new(-10, 0), Vector2.new(-5, 5) },
		{ Vector2.new(10, 0), Vector2.new(5, -5) },
		{ Vector2.new(10, 0), Vector2.new(5, 5) },
	}
	if vertical then
		for index = 1, 5 do
			local path = paths[index]
			table.insert(
				paths,
				{ Vector2.new(path[1].Y, path[1].X), Vector2.new(path[2].Y, path[2].X) }
			)
		end
	end

	for _, path in ipairs(paths) do
		segment(parent, path[1], path[2], 5, outlineValue, 3)
	end

	for _, path in ipairs(paths) do
		segment(parent, path[1], path[2], 2, white, 4)
	end
end

local function restoreMouse()
	cursorModule.release(rotationCursor)
end

local function recoverStale()
	runService:UnbindFromRenderStep(renderName)
	local stale = coreGui:FindFirstChild(guiName)
	if stale then
		local saved = stale:GetAttribute(restoreAttribute)
		if typeof(saved) == "boolean" then
			userInputService.MouseIconEnabled = saved
		end

		local savedIcon = stale:GetAttribute(restorePluginAttribute)
		if pluginMouse and typeof(savedIcon) == "string" and pluginMouse.Icon == blankCursor then
			pluginMouse.Icon = savedIcon
		end

		stale:Destroy()
	end
end

local function ensureGui()
	if gui and gui.Parent then
		return
	end

	recoverStale()
	gui = Instance.new("ScreenGui")
	gui.Name = guiName
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 2147483647
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Global
	gui.Enabled = false
	gui.Parent = coreGui
	guide = frame("DottedGuide", gui)
	circle = frame("RotationCircle", gui)
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = circle
	local outline = Instance.new("UIStroke")
	outline.Color = white
	outline.Thickness = 1.5
	outline.Transparency = 0.2
	outline.Parent = circle
	cursor = frame("RotateCursor", gui)
	readout = Instance.new("TextLabel")
	readout.Name = "Value"
	readout.AnchorPoint = Vector2.new(0.5, 0.5)
	readout.Position = UDim2.fromOffset(64, 18)
	readout.Size = UDim2.fromOffset(88, 22)
	readout.BackgroundTransparency = 1
	readout.Font = Enum.Font.RobotoMono
	readout.TextSize = 15
	readout.TextColor3 = white
	readout.TextStrokeColor3 = outlineValue
	readout.TextStrokeTransparency = 0.15
	readout.TextXAlignment = Enum.TextXAlignment.Left
	readout.ZIndex = 6
	readout.Visible = false
	readout.Parent = cursor
	normalIcon = frame("Rotate", cursor)
	trackballIcon = frame("Trackball", cursor)
	arrows(normalIcon, false)
	arrows(trackballIcon, true)
	gui.Destroying:Connect(function()
		rotationCursor.stop()
	end)
	dashes = {}
	visibleDashCount = 0
end

local function setGuideLength(length)
	local count = math.max(0, math.ceil(length / dashPitch))
	for index = #dashes + 1, count do
		local dash = frame("Dash", guide)
		dash.Position = UDim2.fromOffset((index - 1) * dashPitch + dashLength * 0.5, 0)
		dash.Size = UDim2.fromOffset(dashLength, 2)
		dash.BackgroundColor3 = white
		dash.BackgroundTransparency = 0.08
		dash.ZIndex = 2
		local outline = Instance.new("UIStroke")
		outline.Name = "Outline"
		outline.Color = outlineValue
		outline.Thickness = 1
		outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		outline.Parent = dash
		dashes[index] = dash
	end

	for index = count + 1, visibleDashCount do
		dashes[index].Visible = false
	end

	for index = visibleDashCount + 1, count do
		dashes[index].Visible = true
	end

	if visibleDashCount > 0 then
		dashes[visibleDashCount].Size = UDim2.fromOffset(dashLength, 2)
		dashes[visibleDashCount].Position =
			UDim2.fromOffset((visibleDashCount - 1) * dashPitch + dashLength * 0.5, 0)
	end

	if count > 0 then
		local width = math.min(dashLength, length - (count - 1) * dashPitch)
		dashes[count].Size = UDim2.fromOffset(width, 2)
		dashes[count].Position = UDim2.fromOffset((count - 1) * dashPitch + width * 0.5, 0)
	end

	visibleDashCount = count
end

local function render()
	if not active or not gui or not gui.Parent then
		return
	end
	if isCurrent and not isCurrent() then
		rotationCursor.stop()
		return
	end

	local camera = workspace.CurrentCamera
	local mouse = userInputService:GetMouseLocation()
	local size = camera and camera.ViewportSize
	local inside = focused
		and size
		and mouse.X >= 0
		and mouse.Y >= 0
		and mouse.X < size.X
		and mouse.Y < size.Y
	if not inside then
		gui.Enabled = false
		restoreMouse()
		return
	end

	gui.Enabled = true
	if not cursorModule.hide(rotationCursor, pluginMouse) then
		gui.Enabled = false
		return
	end

	local projected = camera:WorldToViewportPoint(pivot)
	if mouse == lastMouse and projected == lastProjection then
		return
	end

	lastMouse, lastProjection = mouse, projected
	cursor.Position = UDim2.fromOffset(mouse.X, mouse.Y)
	local center = Vector2.new(projected.X, projected.Y)
	circle.Visible = circleRadius ~= nil and projected.Z > 0 and not trackball
	if circle.Visible then
		local diameter = math.min(circleRadius, size.Magnitude) * 2
		circle.Position = UDim2.fromOffset(center.X, center.Y)
		circle.Size = UDim2.fromOffset(diameter, diameter)
	end

	local delta = mouse - center
	local distance = delta.Magnitude
	guide.Visible = projected.Z > 0 and distance > 14
	if guide.Visible then
		local direction = delta / distance
		local length = math.min(math.max(0, distance - 16), size.Magnitude + 8)
		local start = mouse - direction * (length + 12)
		guide.Position = UDim2.fromOffset(start.X, start.Y)
		guide.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		if length ~= lastLength then
			setGuideLength(length)
			lastLength = length
		end
	end

	if not trackball and distance > 6 then
		cursor.Rotation = math.deg(math.atan2(delta.Y, delta.X)) + 90
	end
end

local function guardedRender()
	local ok, err = pcall(render)
	if not ok then
		rotationCursor.stop()
		warn(tostring(err))
	end
end

function rotationCursor.setTrackball(enabled)
	trackball = enabled == true
	if not cursor then
		return
	end

	normalIcon.Visible = not trackball
	trackballIcon.Visible = trackball
	if trackball then
		cursor.Rotation = 0
	end

	lastMouse = nil
end

function rotationCursor.setValue(value)
	if readout then
		readout.Visible = typeof(value) == "number"
		readout.Text = typeof(value) == "number" and string.format("%.3f", value) or ""
	end
end

function rotationCursor.start(worldPivot, useTrackball, radius, current)
	rotationCursor.stop()
	ensureGui()
	pivot = worldPivot
	circleRadius = radius
	previousMouseVisible, previousPluginIcon = cursorModule.snapshot(pluginMouse)
	gui:SetAttribute(restoreAttribute, previousMouseVisible)
	gui:SetAttribute(restorePluginAttribute, previousPluginIcon)
	active = true
	isCurrent = current
	focused = true
	lastMouse, lastProjection, lastLength = nil, nil, nil
	rotationCursor.setTrackball(useTrackball)
	guardedRender()
	if active then
		runService:BindToRenderStep(renderName, Enum.RenderPriority.Last.Value + 1, guardedRender)
	end
end

function rotationCursor.stop()
	runService:UnbindFromRenderStep(renderName)
	active = false
	isCurrent = nil
	rotationCursor.setValue(nil)
	restoreMouse()
	previousMouseVisible = nil
	previousPluginIcon = nil
	pivot = nil
	circleRadius = nil
	if circle then
		circle.Visible = false
	end

	if gui then
		gui.Enabled = false
		gui:SetAttribute(restoreAttribute, nil)
		gui:SetAttribute(restorePluginAttribute, nil)
	end
end

function rotationCursor.destroy()
	rotationCursor.stop()
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end

	table.clear(connections)
	if gui then
		gui:Destroy()
	end

	gui, cursor, guide, normalIcon, trackballIcon, circle, readout =
		nil, nil, nil, nil, nil, nil, nil
	table.clear(dashes)
	visibleDashCount = 0
	pluginMouse = nil
end

function rotationCursor.attach(plugin, ownerGui, animatorFrame)
	rotationCursor.destroy()
	pluginMouse = plugin:GetMouse()
	recoverStale()
	table.insert(connections, plugin.Unloading:Connect(rotationCursor.destroy))
	table.insert(connections, plugin.Deactivation:Connect(rotationCursor.stop))
	table.insert(connections, ownerGui.Destroying:Connect(rotationCursor.destroy))
	table.insert(
		connections,
		ownerGui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not ownerGui.Enabled then
				rotationCursor.stop()
			end
		end)
	)
	table.insert(
		connections,
		animatorFrame:GetPropertyChangedSignal("Visible"):Connect(function()
			if not animatorFrame.Visible then
				rotationCursor.stop()
			end
		end)
	)
	table.insert(
		connections,
		userInputService.WindowFocusReleased:Connect(function()
			focused = false
			if active then
				gui.Enabled = false
				restoreMouse()
			end
		end)
	)
	table.insert(
		connections,
		userInputService.WindowFocused:Connect(function()
			focused = true
		end)
	)
end

return rotationCursor
