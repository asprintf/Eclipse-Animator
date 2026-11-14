-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)

local dockHost = require("dockHost")

local runService = game:GetService("RunService")
local inputService = game:GetService("UserInputService")
local tweenService = game:GetService("TweenService")
local organization = require("organization")
local cameraRig = require("cameraRig")
local cameraTarget = require("target")
local visibility = require("visibility")
local selectionService = game:GetService("Selection")
local sceneModule = require("environment")
local chrome = require("chrome")
local framing = require("cameraFraming")
local framingSettings = {}
local surface = require("surface")
local sizeable = require("sizeableWindows")
local fx = require("windowFx")
local theme = require("theme")
local data = require("projectData")
local preferences = require("preferences")
local preview = {}
local viewRotateModule = require("viewRotate")
local viewRotate
local refs, window, scene, screenGrid, previewGrid, field, fovLabel, gridButton, empty, viewport, title
local docked, docking, widgetFocused = false, false, false
local widgetConnections = {}
local widget, floatingGui, floating, dockLabel
local linked, grid, static, mainGrid = true, false, 70, false
local fitted, fitLabel, full = false, nil, nil
local opening, dockRequest = false, nil
local currentCamera, observedSelection, navigation
local retiring = {}
local accessoryButton
local accessoryViews = setmetatable({}, { __mode = "k" })

local function accessoryView(rig)
	if not rig then
		return nil
	end

	local attachment = cameraTarget.attachmentObject(rig)
	local state = accessoryViews[rig]
	if not state or state.attachment ~= attachment then
		state =
			{ attachment = attachment, hidden = attachment ~= nil and attachment.Name == "Head" }
		accessoryViews[rig] = state
	end

	return state
end

local effectPreview
local sceneIsolated
local updateView

function preview.toggleAccessories()
	local state = accessoryView(preview.target(preview.cameras()))
	if state then
		state.hidden = not state.hidden
		updateView()
	end
end

local previewGate, previewMatte
local authoredPreviewFov = 70
local previewElapsed = math.huge
local previewPlaying = false
local titleState = {}

local function maskTransparency()
	return 1 - (preferences.get("CameraPreviewMaskOpacity") or 65) / 100
end

local function make(class, parent, name, properties)
	local object = Instance.new(class)

	object.Name = name
	for key, value in properties do
		object[key] = value
	end

	object.Parent = parent
	return object
end

local gridKinds =
	{ "Thirds", "Golden Ratio", "Golden Spiral", "Triangles", "Center", "Custom Image" }
local composition =
	{ kind = "Thirds", opacity = 0.55, thickness = 2, rotation = 0, image = "", fit = true }
local compositionProfiles = {}
local compositionViews = {}
local compositionOwned = {}
local compositionWindow
local compositionGeneration = 0

local function finite(value, fallback, low, high)
	local n = tonumber(value)
	if not n or n ~= n or math.abs(n) == math.huge then
		return fallback
	end

	return math.clamp(n, low, high)
end

local function normalizeComposition(value)
	value = type(value) == "table" and value or {}
	return {
		kind = table.find(gridKinds, value.kind) and value.kind or "Thirds",
		opacity = finite(value.opacity, 0.55, 0, 1),
		thickness = finite(value.thickness, 2, 1, 6),
		rotation = math.floor(finite(value.rotation, 0, 0, 359) / 90 + 0.5) % 4 * 90,
		image = require("sequence").asset(value.image) or "",
		fit = value.fit ~= false,
		profile = type(value.profile) == "string" and value.profile or nil,
	}
end

local function readCompositionSetting(key, fallback)
	local ok, value = pcall(data.getSetting, key)
	if ok and type(value) == "string" then
		ok, value = pcall(game.HttpService.JSONDecode, game.HttpService, value)
	end

	return ok and type(value) == "table" and value or fallback
end

local function saveComposition()
	data.setSetting("EclipseCompositionGridV1", game.HttpService:JSONEncode(composition))
	for _, refresh in compositionViews do
		refresh()
	end
end

function preview.composition()
	return table.clone(composition)
end

function preview.compositionPresets()
	local result = {}
	for _, entry in compositionProfiles do
		table.insert(result, { name = entry.name, config = table.clone(entry.config) })
	end

	return result
end

function preview.setComposition(value)
	local nextValue = normalizeComposition(value)
	if nextValue.kind == "Custom Image" and nextValue.image == "" then
		return false, "Paste an image asset ID or choose a recent image."
	end

	local old = composition
	composition = nextValue
	local ok, err = pcall(saveComposition)
	if not ok then
		composition = old
		return false, tostring(err)
	end

	return true
end

function preview.saveCompositionPreset(name)
	name = tostring(name or ""):match("^%s*(.-)%s*$"):sub(1, 80)
	if name == "" then
		return false, "Give the preset a name."
	end

	local nextProfiles = table.clone(compositionProfiles)
	local found
	for index, entry in nextProfiles do
		if entry.name == name then
			found = index
			break
		end
	end

	if not found and #nextProfiles >= 20 then
		return false, "You can save up to 20 grid presets."
	end

	local config = table.clone(composition)
	config.profile = name
	nextProfiles[found or #nextProfiles + 1] = { name = name, config = config }
	local ok, err = pcall(
		data.setSetting,
		"EclipseCompositionPresetsV1",
		game.HttpService:JSONEncode(nextProfiles)
	)
	if not ok then
		return false, tostring(err)
	end

	compositionProfiles = nextProfiles
	return true
end

function preview.deleteCompositionPreset(name)
	local profiles = {}
	for _, entry in compositionProfiles do
		if entry.name ~= name then
			table.insert(profiles, entry)
		end
	end

	local ok, err =
		pcall(data.setSetting, "EclipseCompositionPresetsV1", game.HttpService:JSONEncode(profiles))
	if not ok then
		return false, tostring(err)
	end

	compositionProfiles = profiles
	return true
end

function preview.cycleComposition()
	local choices = {}
	for _, kind in gridKinds do
		if kind ~= "Custom Image" then
			local c = table.clone(composition)
			c.kind = kind
			c.profile = nil
			table.insert(choices, c)
		end
	end

	for _, entry in compositionProfiles do
		local c = table.clone(entry.config)
		c.profile = entry.name
		table.insert(choices, c)
	end

	local current = 0
	for i, value in choices do
		if
			composition.profile and composition.profile == value.profile
			or not composition.profile and not value.profile and composition.kind == value.kind
		then
			current = i
			break
		end
	end

	return preview.setComposition(choices[current % #choices + 1])
end

function preview.rotateComposition()
	local value = table.clone(composition)
	value.rotation = (value.rotation + 90) % 360
	value.profile = nil
	return preview.setComposition(value)
end

function preview.compositionSegments(kind, size)
	local result = {}

	local function line(x, y, u, v)
		table.insert(result, { Vector2.new(x, y), Vector2.new(u, v) })
	end

	if kind == "Thirds" or kind == "Golden Ratio" then
		local n = kind == "Thirds" and 1 / 3 or (3 - math.sqrt(5)) / 2
		for _, at in { n, 1 - n } do
			line(at, 0, at, 1)
			line(0, at, 1, at)
		end
	elseif kind == "Center" then
		line(0.5, 0, 0.5, 1)
		line(0, 0.5, 1, 0.5)
	elseif kind == "Triangles" then
		line(0, 1, 1, 0)
		line(0, 0, 0.5, 0.5)
		line(0.5, 0.5, 1, 1)
	elseif kind == "Golden Spiral" then
		local previous
		local factor = math.min(size.X, size.Y) * 0.46
		local phi = (1 + math.sqrt(5)) / 2
		for i = 0, 96 do
			local angle = -math.pi * 4 + i / 96 * math.pi * 4
			local radius = factor * math.exp(math.log(phi) / (math.pi / 2) * angle)
			local point = Vector2.new(
				0.5 + radius * math.cos(angle) / math.max(size.X, 1),
				0.5 + radius * math.sin(angle) / math.max(size.Y, 1)
			)
			if previous then
				table.insert(result, { previous, point })
			end

			previous = point
		end
	end

	return result
end

function preview.closeGridSettings()
	compositionGeneration += 1
	if compositionWindow then
		local view = compositionWindow
		compositionWindow = nil
		view:close(true)
	end

	for gui in compositionOwned do
		gui:Destroy()
	end

	table.clear(compositionOwned)
end

function preview.toggleGridSettings()
	if compositionWindow then
		preview.closeGridSettings()
		return
	end

	if not refs then
		return
	end

	local tool = require("tool")
	local recent = require("imageLibrary")
	local draft = preview.composition()
	local recentIndex = 0
	local view = tool.new(
		refs,
		"EclipseGridSettings",
		"CAMERA GRID SETTINGS",
		Vector2.new(430, 324),
		true,

		function()
			compositionGeneration += 1
			compositionWindow = nil
		end
	)
	compositionWindow = view
	compositionOwned[view.gui] = true
	view.gui.Destroying:Once(function()
		compositionOwned[view.gui] = nil
	end)
	local apply

	local function report(message)
		require("notification").show("CAMERA GRID SETTINGS", message)
	end

	local kind, kindLabel
	local choices
	kind, kindLabel = tool.button(
		view.frame,
		"Guide",
		draft.kind .. "  v",
		UDim2.fromOffset(12, 42),
		UDim2.new(1, -24, 0, 27),

		function()
			choices.Visible = not choices.Visible
		end
	)
	choices = tool.make("Frame", view.frame, "GuideChoices", {
		Visible = false,
		Position = UDim2.fromOffset(12, 71),
		Size = UDim2.new(1, -24, 0, #gridKinds * 28 + 4),
		BorderSizePixel = 0,
		ZIndex = 100,
		Active = true,
	})
	choices:SetAttribute("ThemeBg", "TopBtn")
	for index, value in gridKinds do
		tool.button(
			choices,
			"Guide" .. index,
			value,
			UDim2.fromOffset(2, 2 + (index - 1) * 28),
			UDim2.new(1, -4, 0, 26),

			function()
				draft.kind = value
				kindLabel.Text = value .. "  v"
				choices.Visible = false
				apply(false)
			end
		)
	end

	table.insert(
		view.connections,
		game:GetService("UserInputService").InputBegan:Connect(function(input)
			if not choices.Visible then
				return
			end

			if input.KeyCode == Enum.KeyCode.Escape then
				choices.Visible = false
			elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
				local function inside(object)
					local p, s = object.AbsolutePosition, object.AbsoluteSize
					local point = input.Position
					return point.X >= p.X
						and point.Y >= p.Y
						and point.X <= p.X + s.X
						and point.Y <= p.Y + s.Y
				end

				if not inside(kind) and not inside(choices) then
					choices.Visible = false
				end
			end
		end)
	)
	local asset = tool.field(
		view.frame,
		"ImageAsset",
		draft.image,
		UDim2.fromOffset(12, 78),
		UDim2.new(1, -182, 0, 25)
	)
	asset.PlaceholderText = "Image asset ID"

	local function selectImage(id)
		if id then
			draft.kind = "Custom Image"
			draft.image = id
			asset.Text = id
			kindLabel.Text = draft.kind .. "  v"
			apply(false)
		end
	end

	tool.button(
		view.frame,
		"Recent",
		"RECENT",
		UDim2.new(1, -162, 0, 77),
		UDim2.fromOffset(72, 27),

		function()
			local images = recent.recent()
			if #images == 0 then
				report("No recent images. Paste an ID or upload an image.")
				return
			end

			recentIndex = recentIndex % #images + 1
			selectImage(images[recentIndex].id)
		end
	)
	local busy = false
	tool.button(
		view.frame,
		"Upload",
		"UPLOAD",
		UDim2.new(1, -84, 0, 77),
		UDim2.fromOffset(72, 27),
		function()
			if busy then
				return
			end

			busy = true
			local token = compositionGeneration
			task.spawn(function()
				local ok, id, message = pcall(require("upload").prompt)
				busy = false
				if token ~= compositionGeneration or view.closed then
					return
				end

				if ok and id then
					selectImage(id)
				else
					report(tostring(ok and message or id or "Upload cancelled."))
				end
			end)
		end
	)
	tool.label(
		view.frame,
		"OpacityLabel",
		"Opacity %",
		UDim2.fromOffset(12, 115),
		UDim2.fromOffset(86, 25)
	)
	local opacity = tool.field(
		view.frame,
		"Opacity",
		math.round(draft.opacity * 100),
		UDim2.fromOffset(100, 115),
		UDim2.fromOffset(60, 25)
	)
	tool.label(
		view.frame,
		"ThicknessLabel",
		"Width",
		UDim2.fromOffset(178, 115),
		UDim2.fromOffset(48, 25)
	)
	local thickness = tool.field(
		view.frame,
		"Thickness",
		draft.thickness,
		UDim2.fromOffset(230, 115),
		UDim2.fromOffset(44, 25)
	)
	local rotation, rotationLabel
	rotation, rotationLabel = tool.button(
		view.frame,
		"Rotate",
		draft.rotation .. "deg",
		UDim2.fromOffset(292, 114),
		UDim2.fromOffset(56, 27),

		function()
			draft.rotation = (draft.rotation + 90) % 360
			rotationLabel.Text = draft.rotation .. "deg"
			apply(false)
		end
	)
	local fit, fitLabel
	fit, fitLabel = tool.button(
		view.frame,
		"Fit",
		draft.fit and "FIT" or "FILL",
		UDim2.fromOffset(354, 114),
		UDim2.fromOffset(64, 27),

		function()
			draft.fit = not draft.fit
			fitLabel.Text = draft.fit and "FIT" or "FILL"
			apply(false)
		end
	)
	local name = tool.field(
		view.frame,
		"PresetName",
		"",
		UDim2.fromOffset(12, 154),
		UDim2.new(1, -178, 0, 25)
	)
	name.PlaceholderText = "Preset name"
	local list = tool.make("ScrollingFrame", view.frame, "Presets", {
		Position = UDim2.fromOffset(12, 190),
		Size = UDim2.new(1, -24, 0, 96),
		CanvasSize = UDim2.new(),
		BackgroundTransparency = 0,
		BorderSizePixel = 1,
		ScrollBarThickness = 4,
	})
	list:SetAttribute("ThemeBg", "TopBtn")
	list:SetAttribute("ThemeBorder", "Strk")
	list.BorderColor3 = theme.get("Strk", Color3.fromRGB(74, 116, 124))

	local function showDraft(value)
		draft = table.clone(value)
		kindLabel.Text = draft.kind .. "  v"
		asset.Text = draft.image
		opacity.Text = tostring(math.round(draft.opacity * 100))
		thickness.Text = tostring(draft.thickness)
		rotationLabel.Text = draft.rotation .. "deg"
		fitLabel.Text = draft.fit and "FIT" or "FILL"
	end

	local function refresh()
		for _, child in list:GetChildren() do
			child:Destroy()
		end

		for index, entry in preview.compositionPresets() do
			tool.button(
				list,
				entry.name,
				entry.name,
				UDim2.fromOffset(0, (index - 1) * 29),
				UDim2.new(1, -6, 0, 25),

				function()
					name.Text = entry.name
					showDraft(entry.config)
					apply(false)
				end
			)
		end

		list.CanvasSize = UDim2.fromOffset(0, #compositionProfiles * 29)
	end

	apply = function(save)
		compositionGeneration += 1
		local token = compositionGeneration
		draft.image = asset.Text
		draft.opacity = finite(opacity.Text, 55, 0, 100) / 100
		draft.thickness = finite(thickness.Text, 2, 1, 6)
		draft.profile = nil
		local nextValue = normalizeComposition(draft)
		if nextValue.kind == "Custom Image" and nextValue.image == "" then
			report("Paste an image asset ID first.")
			return
		end

		task.spawn(function()
			local image, worker
			local loaded = true
			if nextValue.kind == "Custom Image" then
				loaded = false
				image = Instance.new("ImageLabel")
				image.Image = nextValue.image
				local settled = false
				worker = task.spawn(function()
					pcall(function()
						game:GetService("ContentProvider")
							:PreloadAsync({ image }, function(_, fetch)
								loaded = fetch == Enum.AssetFetchStatus.Success
							end)
					end)
					loaded = loaded or image.IsLoaded
					settled = true
				end)
				local untilTime = os.clock() + 10
				while not settled and token == compositionGeneration and os.clock() < untilTime do
					task.wait(0.03)
				end

				if not settled then
					pcall(task.cancel, worker)
				end

				image:Destroy()
			end

			if token ~= compositionGeneration or view.closed then
				return
			end

			if not loaded then
				report("Image could not load. The previous grid is unchanged.")
				return
			end

			local ok, message = preview.setComposition(nextValue)
			if ok and nextValue.kind == "Custom Image" then
				recent.add(
					nextValue.image,
					{ name = name.Text ~= "" and name.Text or "Composition grid" }
				)
			end

			if ok and save then
				ok, message = preview.saveCompositionPreset(name.Text)
				refresh()
			end

			if not ok then
				report(tostring(message))
			end
		end)
	end

	tool.button(
		view.frame,
		"Save",
		"SAVE",
		UDim2.new(1, -158, 0, 153),
		UDim2.fromOffset(68, 27),
		function()
			apply(true)
		end
	)
	tool.button(
		view.frame,
		"Delete",
		"DELETE",
		UDim2.new(1, -84, 0, 153),
		UDim2.fromOffset(72, 27),

		function()
			local ok, message = preview.deleteCompositionPreset(name.Text)
			if not ok then
				report(tostring(message))
			end

			refresh()
		end
	)
	local shortcuts = require("shortcuts")
	tool.label(
		view.frame,
		"Shortcuts",
		shortcuts.format("ToggleCameraGrid")
			.. ": toggle   "
			.. shortcuts.format("CycleCameraGrid")
			.. ": next guide   "
			.. shortcuts.format("RotateCameraGrid")
			.. ": rotate",
		UDim2.fromOffset(12, 292),
		UDim2.new(1, -24, 0, 30)
	)
	for _, field in { asset, opacity, thickness } do
		table.insert(
			view.connections,
			require("numericInput").connect(field, {
				step = 1,
				enabled = function()
					return field ~= asset
				end,
			}, function()
				apply(false)
			end)
		)
	end

	refresh()
	theme.applyTree(view.frame)
	return view.frame
end

function preview.grid(parent, name, z)
	local frame = make("Frame", parent, name, {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = z,
		Active = false,
		Interactable = false,
		ClipsDescendants = true,
	})
	local image = make("ImageLabel", frame, "CustomGrid", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = z,
		Active = false,
		Interactable = false,
	})
	local lines = {}

	local function layout()
		local size = frame.AbsoluteSize
		if size.X < 1 or size.Y < 1 then
			return
		end

		local custom = composition.kind == "Custom Image"
		image.Visible = custom
		image.Image = composition.image
		image.ImageTransparency = 1 - composition.opacity
		image.ScaleType = composition.fit and Enum.ScaleType.Fit or Enum.ScaleType.Stretch
		image.Rotation = composition.rotation
		image.Size = composition.rotation % 180 == 90
				and UDim2.fromScale(size.Y / size.X, size.X / size.Y)
			or UDim2.fromScale(1, 1)
		local segmentSize = composition.rotation % 180 == 90 and Vector2.new(size.Y, size.X) or size
		local segments = preview.compositionSegments(composition.kind, segmentSize)
		local angle = math.rad(composition.rotation)
		local c, s = math.cos(angle), math.sin(angle)

		local function rotate(point)
			local p = point - Vector2.new(0.5, 0.5)
			return Vector2.new(p.X * c - p.Y * s + 0.5, p.X * s + p.Y * c + 0.5) * size
		end

		local color = theme.get("Txt", Color3.fromRGB(225, 243, 238))
		for i, segment in segments do
			local line = lines[i]
			if not line then
				line = make("Frame", frame, "Guide" .. i, {
					AnchorPoint = Vector2.new(0.5, 0.5),
					BorderSizePixel = 0,
					ZIndex = z,
					Active = false,
					Interactable = false,
				})
				lines[i] = line
			end

			local a, b = rotate(segment[1]), rotate(segment[2])
			local delta = b - a
			local middle = (a + b) * 0.5
			line.Position = UDim2.fromScale(middle.X / size.X, middle.Y / size.Y)
			line.Size = UDim2.fromScale(delta.Magnitude / size.X, composition.thickness / size.Y)
			line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
			line.BackgroundTransparency = 1 - composition.opacity
			line.BackgroundColor3 = color
			line.Visible = true
		end

		for i = #segments + 1, #lines do
			lines[i].Visible = false
		end
	end

	compositionViews[frame] = layout
	local resized = frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	local themed = theme.onChanged(layout)
	frame.Destroying:Once(function()
		resized:Disconnect()
		themed()
		compositionViews[frame] = nil
	end)
	layout()
	return frame
end

function preview.cameras(includeDisabled)
	local cameras, seen = {}, {}
	if not refs then
		return cameras
	end

	for _, rig in refs.State.getAllRigs() do
		if
			rig.Parent
			and not seen[rig]
			and cameraRig.isRig(rig)
			and (includeDisabled or organization.isEnabled(rig))
		then
			seen[rig] = true
			table.insert(cameras, rig)
		end
	end

	return cameras
end

local function selectedCamera()
	local rig = refs and refs.State.Rig
	local item = rig and rig._lastClickedItem
	return item and cameraRig.owner(item.linkedRigInstance)
end

function preview.target(cameras)
	cameras = cameras or preview.cameras()
	local candidate = selectedCamera()
	if candidate ~= observedSelection then
		observedSelection = candidate
		if not full and table.find(cameras, candidate) then
			currentCamera = candidate
		end
	end

	if not table.find(cameras, currentCamera) then
		currentCamera = table.find(cameras, candidate) and candidate or cameras[1]
	end

	return currentCamera
end

function preview.select(rig)
	local cameras = preview.cameras()
	if not table.find(cameras, rig) then
		return false
	end

	currentCamera, observedSelection = rig, selectedCamera()
	if full then
		if viewRotate then
			viewRotate.finish(not viewRotate.isFlying())
		end

		if refs and refs.State.CameraControls then
			refs.State.CameraControls.finish(true)
		end

		if not full.view.setRig(rig) then
			preview.exitFull()
			return false
		end

		full.rig = rig
		if
			not full.view.step(
				refs.State.CameraControls
						and refs.State.CameraControls.isEditing()
						and cameraRig.fov(rig)
					or nil
			)
		then
			preview.exitFull()
			return false
		end
	end

	if updateView then
		updateView(cameras)
	end

	return true
end

function preview.navigate(direction)
	local cameras = preview.cameras()
	if #cameras == 0 then
		return false
	end

	local index = table.find(cameras, preview.target(cameras)) or 1
	local step = direction < 0 and -1 or 1
	return preview.select(cameras[(index - 1 + step) % #cameras + 1])
end

function preview.subtitleSurface()
	return preview.isOpen() and previewGate or nil
end

function preview.isOpen()
	if not window or not window.Parent then
		return false
	end

	if refs.State.PresentationHidden or docking or opening then
		return true
	end

	return window.Visible
		and (
			docked and widget ~= nil and widget.Enabled
			or not docked and floatingGui ~= nil and floatingGui.Enabled
		)
end

function preview.hasFocus()
	if refs and refs.State.PresentationHidden then
		return false
	end

	if not preview.isOpen() then
		return false
	end

	if docked then
		return widgetFocused
	end

	local point, p, size = inputService:GetMouseLocation(), window.AbsolutePosition, window.AbsoluteSize
	return point.X >= p.X and point.Y >= p.Y and point.X <= p.X + size.X and point.Y <= p.Y + size.Y
end

function preview.toggleGrid()
	grid = not grid
	data.setSetting("CameraPreviewGrid", grid)
	if gridButton then
		gridButton:SetAttribute("Selected", grid)
	end

	return grid
end

function preview.mainGridEnabled()
	return mainGrid
end

function preview.toggleMainGrid()
	mainGrid = not mainGrid
	data.setSetting("CameraMainGrid", mainGrid)
	return mainGrid
end

function preview.setLinked(enabled)
	linked = enabled == true
	data.setSetting("CameraPreviewLinkedFOV", linked)
end

function preview.setStatic(value)
	static = cameraRig.clamp(value)
	data.setSetting("CameraPreviewStaticFOV", static)
end

function preview.isDocked()
	return docked
end

function preview.setDocked(enabled)
	if not window or docking or docked == enabled then
		return false
	end

	local frame = window
	local request = {}
	dockRequest, docking = request, true
	if enabled and not widget then
		if not refs.Plugin then
			dockRequest, docking = nil, false
			return false
		end

		local ok, created = pcall(function()
			return dockHost.acquire(
				refs.Plugin,
				"EclipseAnimatorCameraPreview",
				DockWidgetPluginGuiInfo.new(
					Enum.InitialDockState.Right,
					true,
					true,
					560,
					390,
					180,
					190
				)
			)
		end)
		if dockRequest ~= request or window ~= frame then
			if ok then
				dockHost.release(created)
			end

			return false
		end

		if not ok then
			dockRequest, docking = nil, false
			return false
		end

		widget = created
		widget.Title = "Eclipse Camera Preview"
		widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		table.insert(
			widgetConnections,
			widget.WindowFocused:Connect(function()
				if widget == created then
					widgetFocused = true
				end
			end)
		)
		table.insert(
			widgetConnections,
			widget.WindowFocusReleased:Connect(function()
				if widget == created then
					widgetFocused = false
				end
			end)
		)
		table.insert(
			widgetConnections,
			widget:GetPropertyChangedSignal("Enabled"):Connect(function()
				if widget ~= created then
					return
				end

				if not created.Enabled then
					widgetFocused = false
					if scene then
						scene.destroy()
						scene = nil
					end
				end

				if refs.State.Timeline then
					refs.State.Timeline:RefreshNavigation()
				end
			end)
		)
	end

	if
		enabled
		and not dockHost.show(widget, function()
			return dockRequest == request and window == frame
		end)
	then
		if dockRequest == request then
			dockRequest, docking = nil, false
			widget.Enabled = false
		end

		return false
	end

	fx.clear(frame)
	local scale = frame:FindFirstChild("EclipseWindowScale")
	if scale then
		scale.Scale = 1
	end

	docked = enabled
	if enabled then
		floating = { position = frame.Position, size = frame.Size }
		frame.Parent, frame.Position, frame.Size =
			widget, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1)
		widget.Enabled = true
	else
		frame.Parent, frame.Position, frame.Size = floatingGui, floating.position, floating.size
		widget.Enabled, widgetFocused = false, false
	end

	dockLabel.Text = docked and "UNDOCK" or "DOCK"
	for _, child in frame:GetChildren() do
		if string.find(child.Name, "EclipseResizeHandle_", 1, true) == 1 then
			child.Visible = not docked
		end
	end

	data.setSetting("CameraPreviewDocked", docked)
	dockRequest, docking = nil, false
	return true
end

function preview.presentationWidget()
	return widget
end

function preview.close(immediate)
	if effectPreview then
		effectPreview:destroy()
		effectPreview = nil
	end
	opening, docking, dockRequest = false, false, nil
	local previous, previousGui, wasDocked = window, floatingGui, docked
	window, floatingGui, dockLabel, fitLabel = nil, nil, nil, nil
	docked, widgetFocused = false, false
	if scene then
		scene.destroy()
		scene = nil
	end

	field, gridButton, previewGrid, viewport = nil, nil, nil, nil
	accessoryButton = nil
	previewGate, previewMatte = nil, nil
	if navigation then
		for _, tween in navigation.tweens do
			tween:Cancel()
		end

		navigation = nil
	end

	if widget then
		widget.Enabled = false
	end

	if previous then
		retiring[previous] = previousGui or true
	end

	local function destroy()
		if previous then
			retiring[previous] = nil
			previous:Destroy()
		end

		if previousGui then
			previousGui:Destroy()
		end
	end

	if previous and not wasDocked and not immediate then
		fx.shrink(previous, destroy)
	else
		destroy()
	end

	if refs and refs.State.Timeline then
		refs.State.Timeline:RefreshNavigation()
	end
end

function preview.fitSize(width, height)
	if width <= 0 or height <= 0 then
		return UDim2.fromScale(1, 1)
	end

	local ratio = framing.ratio(framingSettings)
	if width / height > ratio then
		return UDim2.fromScale(height * ratio / width, 1)
	end

	return UDim2.fromScale(1, width / ratio / height)
end

function preview.frameGeometry(width, height, fov, fit)
	return framing.geometry(width, height, cameraRig.clamp(fov), fit, framing.ratio(framingSettings))
end

local layoutState

local function layoutView()
	if not viewport or not previewGate then
		return authoredPreviewFov
	end

	local size = viewport.Parent.AbsoluteSize
	if
		layoutState
		and layoutState.viewport == viewport
		and layoutState.size == size
		and layoutState.authored == authoredPreviewFov
		and layoutState.fitted == fitted
		and layoutState.ratio == framing.ratio(framingSettings)
	then
		return layoutState.fov
	end

	local x, y, fov, height = preview.frameGeometry(size.X, size.Y, authoredPreviewFov, fitted)
	layoutState = {
		viewport = viewport,
		ratio = framing.ratio(framingSettings),
		size = size,
		authored = authoredPreviewFov,
		fitted = fitted,
		fov = fov,
	}
	viewport.Size = UDim2.fromScale(1, height)
	previewGate.Size = UDim2.fromScale(x, y)
	local left, top = math.max(0, (1 - x) * 0.5), math.max(0, (1 - y) * 0.5)
	local layouts = {
		{ 0, 0, 1, top },
		{ 0, 1 - top, 1, top },
		{ 0, top, left, 1 - 2 * top },
		{ 1 - left, top, left, 1 - 2 * top },
	}
	for i, rect in layouts do
		previewMatte[i].Position = UDim2.fromScale(rect[1], rect[2])
		previewMatte[i].Size = UDim2.fromScale(rect[3], rect[4])
	end

	if scene then
		scene.camera.FieldOfView = fov
	end

	return fov
end

function preview.toggleFit()
	fitted = not fitted
	data.setSetting("CameraPreviewFit", fitted)
	if fitLabel then
		fitLabel.Text = fitted and "UNFIT" or "FIT"
	end

	layoutView()
	return fitted
end

function preview.isFull()
	return full ~= nil
end

function preview.isViewRotating()
	return viewRotate ~= nil and viewRotate.isEditing()
		or refs and refs.State.CameraControls and refs.State.CameraControls.isEditing()
end

function preview.finishViewRotation(cancel)
	if refs and refs.State.CameraControls then
		refs.State.CameraControls.finish(cancel)
	end

	return viewRotate and viewRotate.finish(cancel)
end

function preview.hasBoneTarget()
	if not full or preview.isViewRotating() then
		return false
	end

	local state = refs.State
	local bone = state.Axis and state.Axis:GetSelectedBone()
	if not bone or not bone.Parent or not state.currentRig then
		return false
	end

	if cameraRig.isRig(state.currentRig) then
		local part = state.Rig:GetPartFromBone(state.currentRig, bone)
		return part ~= nil and not cameraRig.isFov(state.Rig:GetMotorForPart(state.currentRig, part))
	end

	return true
end

function preview.hasTransformSelection()
	if not full or preview.isViewRotating() then
		return false
	end
	local state = refs.State
	return preview.hasBoneTarget()
		or state.PropertyGizmo and state.PropertyGizmo.hasTarget()
		or state.EffectHandles and state.EffectHandles.hasTarget()
		or require("sceneSync").hasTarget()
end

function preview.fullInput(input)
	if not full or not viewRotate then
		return false
	end

	if game:GetService("UserInputService"):GetFocusedTextBox() then
		return false
	end

	local controls = refs.State.CameraControls
	local shortcuts = require("shortcuts")
	local rotate = shortcuts.matches("ToggleBlenderGrab", input)
	local fov = shortcuts.matches("StartBlenderRotate", input)
	if (rotate or fov) and preview.hasTransformSelection() then
		return false
	end

	if rotate or fov then
		local axis = refs.State.Axis
		if
			require("blenderEdit").blocked()
			or refs.State.Timeline:GetState().Playing
			or refs.State.Timeline:IsExportLocked()
			or refs.State.PhysicsSimulating
			or axis
				and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
		then
			return false
		end

		if fov then
			if not controls then
				return false
			end

			if controls.isEditing() then
				return controls.input(input)
			end

			viewRotate.finish(false)
			return controls.begin(cameraRig.motor(full.rig, "FovPart"), "view")
		end

		if controls and controls.isEditing() then
			controls.finish(false)
		end

		if viewRotate.isFlying() then
			viewRotate.finish(false)
		end
	elseif controls and controls.isEditing() then
		return controls.input(input)
	end

	return viewRotate.input(input, full.rig)
end

function preview.exitFull(fromVisibility)
	local previous = full
	if not previous then
		return false
	end

	if viewRotate then
		viewRotate.finish(not viewRotate.isFlying())
	end

	if refs and refs.State.CameraControls then
		refs.State.CameraControls.finish(true)
	end

	if visibility.beforeHide then
		visibility.beforeHide()
	end

	full = nil
	refs.State.CameraPoseMode = nil
	refs.State.CameraAnimatorVisible = nil
	refs.State.CameraBonesHidden = nil
	previous.view.stop()
	local restoring = refs.State.ignoreSelectionChanged
	refs.State.ignoreSelectionChanged = true
	local selection = {}
	for _, object in previous.selection do
		if object.Parent then
			table.insert(selection, object)
		end
	end

	selectionService:Set(selection)
	refs.State.ignoreSelectionChanged = restoring
	if not fromVisibility then
		visibility.setHidden(previous.hidden, true)
	end

	return true
end

function preview.toggleFull()
	if require("state").LimbPointSetupActive then
		return
	end
	if refs and refs.State.BlenderNavigation then
		local nav = refs.State.BlenderNavigation
		if nav.prepareCameraView then
			nav.prepareCameraView()
		else
			nav.stop()
		end
	end

	if full then
		return preview.exitFull()
	end

	if not refs or not refs.Active() then
		return false
	end

	local rig = preview.target()
	if not rig then
		preview.open()
		return false
	end

	full = {
		rig = rig,
		view = cameraRig.startView(rig),
		hidden = refs.State.PresentationHidden,
		selection = selectionService:Get(),
	}
	refs.State.CameraPoseMode = true
	refs.State.CameraBonesHidden = full.hidden or preferences.get("ShowBonesInCamera") == false
	visibility.setHidden(true, true)
	if not preview.hasTransformSelection() then
		local restoring = refs.State.ignoreSelectionChanged
		refs.State.ignoreSelectionChanged = true
		selectionService:Set({})
		refs.State.ignoreSelectionChanged = restoring
	end
	if
		not full.view.step(
			refs.State.CameraControls
					and refs.State.CameraControls.isEditing()
					and cameraRig.fov(rig)
				or nil
		)
	then
		preview.exitFull()
		return false
	end

	return true
end

function preview.cycleFull()
	if require("state").LimbPointSetupActive then
		return
	end
	if not full then
		return preview.toggleFull()
	end

	local cameras = preview.cameras()
	local index = table.find(cameras, full.rig)
	if not index or index >= #cameras then
		return preview.exitFull()
	end

	return preview.select(cameras[index + 1])
end

function preview.togglePlayback()
	if refs.State.Timeline and refs.State.Timeline:IsExportLocked() then
		return
	end

	if not full or not refs.State.Timeline then
		return
	end

	if viewRotate and viewRotate.isFlying() then
		viewRotate.finish(false)
	end

	local timeline = refs.State.Timeline
	local state = timeline:GetState()
	if state.Playing then
		state.Playing = false
	else
		timeline:StartPlayback(true)
	end
end

function preview.open()
	previewElapsed = math.huge
	if opening then
		return window
	end

	if window and window.Parent then
		window.Visible = true
		local active = window
		if docked then
			if
				not dockHost.show(widget, function()
					return window == active
				end) and window == active
			then
				preview.setDocked(false)
			end

			if window ~= active then
				return nil
			end
		elseif floatingGui then
			floatingGui.Enabled = true
		end

		fx.clear(window)
		local scale = window:FindFirstChild("EclipseWindowScale")
		if scale then
			scale.Scale = 1
		end

		refs.State.Timeline:RefreshNavigation()
		return window
	end

	if window then
		preview.close()
	end

	local frame = make("Frame", refs.ScreenGui, "CameraPreview", {
		Size = UDim2.fromOffset(560, 390),
		Position = UDim2.fromScale(0.66, 0.44),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Active = true,
		Visible = false,
		ZIndex = 220,
		BorderSizePixel = 0,
	})
	window, opening = frame, true
	local factor = chrome.scale(frame)
	local layer = make("ScreenGui", refs.ScreenGui.Parent, "EclipseCameraPreview", {
		IgnoreGuiInset = refs.ScreenGui.IgnoreGuiInset,
		ScreenInsets = refs.ScreenGui.ScreenInsets,
		ResetOnSpawn = false,
		DisplayOrder = refs.ScreenGui.DisplayOrder + 1,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	layer:SetAttribute("EclipseWindowIsolated", true)
	local layerScale = make("UIScale", layer, "Scale", { Scale = factor })
	local sourceScale = refs.ScreenGui:FindFirstChildOfClass("UIScale")
	if sourceScale then
		local changed = sourceScale:GetPropertyChangedSignal("Scale"):Connect(function()
			layerScale.Scale = sourceScale.Scale
		end)
		layer.Destroying:Once(function()
			changed:Disconnect()
		end)
	end

	floatingGui, frame.Parent = layer, layer
	surface.fill(frame)
	local outline = make(
		"UIStroke",
		frame,
		"Outline",
		{ Color = theme.panelOutlineDefault(), ApplyStrokeMode = Enum.ApplyStrokeMode.Border }
	)
	outline:SetAttribute("ThemeStrk", "Strk")
	local header, heading, drag = chrome.header(frame, "CAMERA PREVIEW", 221, 192)
	title = heading
	title.TextTruncate = Enum.TextTruncate.AtEnd
	chrome.close(header, preview.close, 225)
	accessoryButton = chrome.menuButton(
		header,
		"HideAccessories",
		"HIDE ACCESSORIES",
		UDim2.new(1, -178, 0, 3),
		UDim2.fromOffset(140, 24),
		225
	)
	accessoryButton.TextLabel.TextSize = 11
	accessoryButton.Activated:Connect(preview.toggleAccessories)
	local fov = chrome.menuButton(
		frame,
		"LinkFOV",
		"FOV",
		UDim2.fromOffset(10, 36),
		UDim2.fromOffset(72, 26),
		224
	)
	fovLabel = fov.TextLabel
	fovLabel.TextSize = 14
	fov.Corner.CornerRadius = UDim.new(0, 3)
	local box = make("Frame", frame, "StaticFOV", {
		Position = UDim2.fromOffset(90, 36),
		Size = UDim2.fromOffset(62, 26),
		BorderSizePixel = 0,
		ZIndex = 224,
		ClipsDescendants = true,
	})
	box:SetAttribute("ThemeBg", "TopBtn")
	local border = make(
		"UIStroke",
		box,
		"Outline",
		{ ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Thickness = 1 }
	)
	border:SetAttribute("ThemeStrk", "Strk")
	make("UICorner", box, "Corner", { CornerRadius = UDim.new(0, 3) })
	field = make("TextBox", box, "Value", {
		Text = tostring(static),
		Size = UDim2.new(1, -8, 1, 0),
		Position = UDim2.fromOffset(4, 0),
		BackgroundTransparency = 1,
		TextSize = 14,
		FontFace = chrome.FONT,
		ClearTextOnFocus = false,
		ZIndex = 225,
	})
	field:SetAttribute("ThemeTxt", "Txt")
	local gridToggle = chrome.menuButton(
		frame,
		"Grid",
		"GRID",
		UDim2.new(1, -76, 0, 36),
		UDim2.fromOffset(66, 26),
		224
	)
	local dockButton, label = chrome.menuButton(
		frame,
		"Dock",
		"DOCK",
		UDim2.new(1, -150, 0, 36),
		UDim2.fromOffset(66, 26),
		224
	)
	dockLabel = label
	local fit, fitText = chrome.menuButton(
		frame,
		"Fit",
		fitted and "UNFIT" or "FIT",
		UDim2.new(1, -224, 0, 36),
		UDim2.fromOffset(66, 26),
		224
	)
	fitLabel = fitText
	fit.Activated:Connect(preview.toggleFit)
	local fullButton = chrome.menuButton(
		frame,
		"Full",
		"FULL",
		UDim2.new(1, -298, 0, 36),
		UDim2.fromOffset(66, 26),
		224
	)
	fullButton.Activated:Connect(preview.toggleFull)
	dockButton.Activated:Connect(function()
		preview.setDocked(not docked)
	end)
	gridButton = gridToggle
	gridToggle.TextLabel.TextSize = 14
	gridToggle.Corner.CornerRadius = UDim.new(0, 3)
	gridToggle:SetAttribute("Selected", grid)
	gridToggle.Activated:Connect(preview.toggleGrid)
	fov.Activated:Connect(function()
		preview.setLinked(not linked)
	end)
	local inputField = field
	require("numericInput").connect(inputField, { step = 1 }, function()
		if window ~= frame then
			return
		end

		if not linked then
			preview.setStatic(tonumber(inputField.Text) or static)
		end

		inputField.Text = tostring(static)
	end)
	framing.controls(frame, chrome, framingSettings, function(settings, ratioChanged)
		data.setSetting("CameraFramingV1", settings)
		if ratioChanged and not fitted then preview.toggleFit() end
		layoutView()
	end, 232)
	local well = make("Frame", frame, "View", {
		BackgroundColor3 = Color3.fromRGB(5, 9, 11),
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 68),
		Size = UDim2.new(1, -16, 1, -76),
		ZIndex = 223,
		ClipsDescendants = true,
	})
	viewport = make("ViewportFrame", well, "Viewport", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 223,
	})
	previewGate = make("Frame", well, "CameraFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 225,
	})
	make("UIStroke", previewGate, "Outline", {
		Color = Color3.new(1, 1, 1),
		Thickness = 1,
		Transparency = 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
	previewMatte = {}
	for _, name in { "Top", "Bottom", "Left", "Right" } do
		table.insert(
			previewMatte,
			make("Frame", well, "Outside" .. name, {
				BackgroundColor3 = Color3.new(0, 0, 0),
				BackgroundTransparency = maskTransparency(),
				BorderSizePixel = 0,
				ZIndex = 224,
			})
		)
	end

	well:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutView)
	layoutView()
	previewGrid = preview.grid(previewGate, "Grid", 226)
	empty = make("TextLabel", well, "Empty", {
		Text = "Add a camera to get started!",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = chrome.FONT,
		TextSize = 14,
		TextWrapped = true,
		ZIndex = 227,
	})
	empty:SetAttribute("ThemeTxt", "Txt")
	local nav = { arrows = {}, buttons = {}, tweens = {}, hover = nil }
	navigation = nav

	local function arrows()
		for _, arrow in nav.arrows do
			if nav.tweens[arrow] then
				nav.tweens[arrow]:Cancel()
			end

			local tween = tweenService:Create(
				arrow,
				TweenInfo.new(0.15),
				{ TextTransparency = nav.hover and 0.1 or 1 }
			)
			nav.tweens[arrow] = tween
			tween:Play()
		end
	end

	local function side(name, right)
		local hit = make("TextButton", well, name, {
			Text = "",
			Position = UDim2.fromScale(right and 0.8 or 0, 0),
			Size = UDim2.fromScale(0.2, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Visible = false,
			ZIndex = 228,
		})
		local arrow = make("TextLabel", hit, "Arrow", {
			Text = right and ">" or "<",
			BackgroundTransparency = 1,
			Position = UDim2.new(right and 1 or 0, right and -32 or 8, 0.5, -18),
			Size = UDim2.fromOffset(24, 36),
			FontFace = chrome.FONT,
			TextSize = 30,
			TextTransparency = 1,
			ZIndex = 229,
		})
		arrow:SetAttribute("ThemeTxt", "Txt")
		table.insert(nav.buttons, hit)
		table.insert(nav.arrows, arrow)
		hit.MouseEnter:Connect(function()
			nav.hover = hit
			arrows()
		end)
		hit.MouseLeave:Connect(function()
			if nav.hover == hit then
				nav.hover = nil
				arrows()
			end
		end)
		hit.MouseButton1Click:Connect(function()
			preview.navigate(right and 1 or -1)
		end)
	end

	side("Previous", false)
	side("Next", true)
	chrome.bindDrag(frame, drag, {
		clamp = true,
		margin = 8,
		disabled = function()
			return docked or docking
		end,
	})
	sizeable.attach({
		frame = frame,
		mouse = refs.State.mouse,
		minSize = Vector2.new(460, 230),
		maxSize = Vector2.new(1500, 1000),
		settingKey = "CameraPreviewSize",
	})
	frame.InputBegan:Connect(function(input)
		if docked then
			visibility.input(input)
		end
	end)
	theme.addRoot(frame)
	theme.applyTree(frame)
	if data.getSetting("CameraPreviewDocked") == true then
		preview.setDocked(true)
	end

	if window ~= frame then
		return nil
	end

	opening = false
	frame.Visible = true
	if not docked then
		fx.pop(frame)
	end

	refs.State.Timeline:RefreshNavigation()
	updateView()
	return frame
end

function preview.toggle()
	if preview.isOpen() then
		preview.close()
	else
		preview.open()
	end
end

function preview.shouldRefresh(dt, playing)
	previewElapsed += math.max(0, dt or 0)
	local changed = previewPlaying ~= playing
	previewPlaying = playing
	local limit = preferences.get("CameraPreviewFPS")
	if not limit or limit <= 0 then
		previewElapsed = 0
		return true
	end

	local interval = 1 / limit
	if not changed and previewElapsed + 1e-9 < interval then
		return false
	end

	previewElapsed = previewElapsed == math.huge and 0
		or math.max(0, previewElapsed - math.floor((previewElapsed + 1e-9) / interval) * interval)
	return true
end

local function set(object, property, value)
	if object[property] ~= value then
		object[property] = value
	end
end

updateView = function(cameras)
	if
		not window
		or not viewport
		or not preview.isOpen()
		or refs.State.PresentationHidden
		or docking
	then
		return
	end

	cameras = cameras or preview.cameras()
	local rig = preview.target(cameras)
	local accessoryState = accessoryView(rig)
	if accessoryButton then
		accessoryButton:SetAttribute("Selected", accessoryState and accessoryState.hidden or false)
		accessoryButton.Interactable = rig ~= nil
	end

	set(empty, "Visible", rig == nil)
	set(
		empty,
		"Text",
		#cameras == 0 and #preview.cameras(true) > 0 and "Enable a camera to get started!"
			or "Add a camera to get started!"
	)
	local index, name = table.find(cameras, rig), rig and rig.Name
	if
		titleState.object ~= title
		or titleState.rig ~= rig
		or titleState.name ~= name
		or titleState.index ~= index
		or titleState.count ~= #cameras
	then
		titleState = { object = title, rig = rig, name = name, index = index, count = #cameras }
		set(
			title,
			"Text",
			rig and string.format("CAMERA PREVIEW . %s (%d/%d)", name, index, #cameras)
				or "CAMERA PREVIEW"
		)
	end

	for _, button in navigation.buttons do
		set(button, "Visible", #cameras > 1)
	end

	set(viewport, "Visible", rig ~= nil)
	set(previewGate, "Visible", rig ~= nil)
	for _, matte in previewMatte do
		set(matte, "Visible", rig ~= nil)
	end

	set(previewGrid, "Visible", grid and rig ~= nil)
	set(fovLabel, "Text", linked and "X FOV" or "FOV")
	set(field, "TextEditable", not linked)
	set(field, "Interactable", not linked)
	set(field, "TextTransparency", linked and 0.65 or 0)
	if linked then
		set(field, "Text", string.format("%.1f", rig and cameraRig.fov(rig) or 70))
	elseif not field:IsFocused() then
		set(field, "Text", tostring(static))
	end

	if rig then
		local green = require("greenScreen")
		local isolated = green.isEnabled()
		if scene and sceneIsolated ~= isolated then
			scene.destroy()
			scene = nil
		end
		if not scene then
			scene = isolated and green.attachViewport(viewport) or sceneModule.attach(viewport)
			sceneIsolated = isolated
		end
		viewport.BackgroundTransparency = isolated and 0 or 1
		if isolated then
			viewport.BackgroundColor3 = green.color()
		end

		local fov
		if not linked then
			fov = static
		end
		local cf, renderFov, _, effectFov, effectView = cameraRig.renderFrame(rig, fov)
		authoredPreviewFov = renderFov
		scene.setHideAccessories(accessoryState and accessoryState.hidden)
		scene.setShowDecals(framingSettings.decals ~= false)
		local viewFov = layoutView()
		scene.update(cf, viewFov, refs.State.getAllRigs())
		if not effectPreview then
			effectPreview = require("EffectPreview").new(viewport, previewGate)
		end
		effectPreview:step(refs.State.getAllRigs(), rig, refs.State.ScreenEffects, cf, viewFov, {
			view = effectView,
			fov = effectFov,
			renderFov = renderFov,
			time = refs.State.Timeline:GetState().CurrentTime,
		})
	elseif scene then
		if effectPreview then
			effectPreview:destroy()
			effectPreview = nil
		end
		scene.destroy()
		scene = nil
	end
end

local lifetime = {}
local gridOverlay

function preview.refresh()
	updateView()
end

function preview.destroy()
	table.clear(accessoryViews)
	preview.closeGridSettings()
	for _, connection in widgetConnections do
		connection:Disconnect()
	end

	table.clear(widgetConnections)
	for _, connection in lifetime do
		connection:Disconnect()
	end

	table.clear(lifetime)
	preview.exitFull()
	preview.close(true)
	for frame, gui in retiring do
		fx.clear(frame)
		frame:Destroy()
		if typeof(gui) == "Instance" then
			gui:Destroy()
		end
	end

	table.clear(retiring)
	if gridOverlay then
		gridOverlay:Destroy()
		gridOverlay = nil
	end

	if widget then
		dockHost.release(widget)
		widget = nil
	end

	screenGrid = nil
end

function preview.syncCamera(dt)
	if
		dt
		and refs
		and refs.PlaybackOwnsRefresh
		and window
		and not docking
		and not refs.State.PresentationHidden
		and refs.ScreenGui.Enabled
		and refs.Active()
		and preview.isOpen()
		and preview.shouldRefresh(dt, refs.State.Timeline:GetState().Playing == true)
	then
		updateView()
	end

	if not full then
		return
	end

	if
		not full.view.step(
			refs.State.CameraControls
					and refs.State.CameraControls.isEditing()
					and cameraRig.fov(full.rig)
				or nil
		)
	then
		preview.exitFull()
	end
end

function preview.init(options)
	if refs then
		preview.destroy()
	end

	refs = options
	framingSettings = readCompositionSetting("CameraFramingV1", {})
	composition = normalizeComposition(readCompositionSetting("EclipseCompositionGridV1", {}))
	if composition.kind == "Custom Image" and composition.image == "" then
		composition.kind = "Thirds"
	end

	compositionProfiles = {}
	for _, entry in readCompositionSetting("EclipseCompositionPresetsV1", {}) do
		if
			type(entry) == "table"
			and type(entry.name) == "string"
			and #compositionProfiles < 20
		then
			table.insert(
				compositionProfiles,
				{ name = entry.name, config = normalizeComposition(entry.config) }
			)
		end
	end

	viewRotate = viewRotateModule.new(refs)
	local unsubscribeMask = preferences.subscribe(function(key)
		if key ~= "CameraPreviewMaskOpacity" or not previewMatte then
			return
		end

		local transparency = maskTransparency()
		for _, matte in previewMatte do
			fx.setRestingProperty(matte, "BackgroundTransparency", transparency)
		end
	end)
	table.insert(lifetime, { Disconnect = unsubscribeMask })
	table.insert(
		lifetime,
		inputService.WindowFocusReleased:Connect(function()
			if viewRotate then
				viewRotate.focusLost()
			end
		end)
	)
	refs.State.CameraPreview = preview
	linked = data.getSetting("CameraPreviewLinkedFOV") ~= false
	grid = data.getSetting("CameraPreviewGrid") == true
	fitted = data.getSetting("CameraPreviewFit") ~= false
	mainGrid = data.getSetting("CameraMainGrid") == true
	static = cameraRig.clamp(data.getSetting("CameraPreviewStaticFOV"))
	local overlay = make(
		"ScreenGui",
		refs.ScreenGui.Parent,
		"EclipseCameraGrid-" .. game.HttpService:GenerateGUID(false),
		{
			IgnoreGuiInset = refs.ScreenGui.IgnoreGuiInset,
			ResetOnSpawn = false,
			DisplayOrder = refs.ScreenGui.DisplayOrder - 1,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		}
	)
	gridOverlay = overlay
	local boneHint = make("TextLabel", overlay, "CameraBoneHint", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -14),
		Size = UDim2.fromOffset(350, 22),
		TextSize = 13,
		Font = Enum.Font.Code,
		TextColor3 = Color3.fromRGB(180, 180, 180),
		TextTransparency = 0.35,
		TextXAlignment = Enum.TextXAlignment.Right,
		Visible = false,
		Active = false,
	})
	local hintBottom = boneHint.Position
	local hintStep = UDim2.fromOffset(0, 22)
	local hintScale
	local uiHint = make("TextLabel", overlay, "CameraUIHint", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 1),
		Position = hintBottom - hintStep,
		Size = UDim2.fromOffset(350, 22),
		TextSize = 13,
		Font = Enum.Font.Code,
		TextColor3 = Color3.fromRGB(180, 180, 180),
		TextTransparency = 0.35,
		TextXAlignment = Enum.TextXAlignment.Right,
		Visible = false,
		Active = false,
	})
	boneHint:SetAttribute("ThemeTxt", "Txt")
	uiHint:SetAttribute("ThemeTxt", "Txt")
	local animatorHint = uiHint:Clone()
	animatorHint.Name = "CameraAnimatorHint"
	animatorHint.Parent = overlay
	local exitHint = uiHint:Clone()
	exitHint.Name = "CameraExitHint"
	exitHint.Parent = overlay
	local function colorHints()
		theme.applyInstance(exitHint)
		theme.applyInstance(animatorHint)
		theme.applyInstance(boneHint)
		theme.applyInstance(uiHint)
	end
	colorHints()
	table.insert(lifetime, { Disconnect = theme.onChanged(colorHints) })
	screenGrid = preview.grid(overlay, "CameraCompositionGrid", 1)
	screenGrid.Visible = false
	local connection = frameProbeConnect("cameraPreview:2113", runService.RenderStepped, function(dt)
		local active = refs.Active()
		local shortcuts = require("shortcuts")
		local showing = full ~= nil and refs.ScreenGui.Enabled
		if showing then
			local scale = refs.ScreenGui:FindFirstChildOfClass("UIScale")
			local factor = scale and scale.Scale or 1
			if factor ~= hintScale then
				hintScale = factor
				hintBottom = UDim2.new(1, -math.ceil(124 * factor), 1, -math.ceil(14 * factor))
			end
		end
		local bottom = hintBottom
		local function hint(label, action, caption, enabled)
			local chord = if showing and not refs.State.HUDHidden and enabled then shortcuts.format(action) else ""
			label.Visible = chord ~= "" and chord ~= "Unbound"
			if label.Visible then
				label.Position = bottom
				label.Text = chord .. caption
				bottom -= hintStep
			end
		end
		hint(exitHint, "CycleCamera", " to exit camera mode", true)
		hint(boneHint, "TogglePresentation", " to hide bones", not refs.State.CameraBonesHidden)
		hint(uiHint, "ToggleHUD", " to hide UI", true)
		hint(animatorHint, "CameraAnimator", if refs.State.CameraAnimatorVisible then " to hide animator" else " to show animator", true)
		local cameras
		if full then
			viewRotate.step(full.rig, dt)
			cameras = preview.cameras()
			local rig = preview.target(cameras)
			if not refs.ScreenGui.Enabled or not rig then
				preview.exitFull()
			elseif rig ~= full.rig then
				preview.select(rig)
			elseif
				not refs.PlaybackOwnsRefresh
				and not full.view.step(
					refs.State.CameraControls
							and refs.State.CameraControls.isEditing()
							and cameraRig.fov(rig)
						or nil
				)
			then
				preview.exitFull()
			end
		end

		if full and refs.State.ScreenEffects then
			refs.State.ScreenEffects.step()
		end

		local hidden = refs.State.PresentationHidden
		set(
			screenGrid,
			"Visible",
			refs.ScreenGui.Enabled and mainGrid and (full ~= nil or active and not hidden)
		)
		if not window or hidden or docking then
			previewElapsed = math.huge
			return
		end

		if not refs.ScreenGui.Enabled then
			preview.close()
			return
		end

		if refs.PlaybackOwnsRefresh or not active or not preview.isOpen() then
			return
		end

		if
			preview.shouldRefresh(
				dt,
				refs.State.Timeline and refs.State.Timeline:GetState().Playing == true
			)
		then
			updateView(cameras)
		end
	end)
	local changed
	if refs.AnimatorFrame then
		changed = refs.AnimatorFrame:GetPropertyChangedSignal("Visible"):Connect(function()
			if not refs.AnimatorFrame.Visible and not refs.State.PresentationHidden then
				preview.closeGridSettings()
				preview.exitFull()
				preview.close()
				currentCamera, observedSelection = nil, nil
			end
		end)
	end

	table.insert(lifetime, connection)
	if changed then
		table.insert(lifetime, changed)
	end

	table.insert(
		lifetime,
		refs.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not refs.ScreenGui.Enabled then
				preview.closeGridSettings()
			end
		end)
	)
	table.insert(lifetime, refs.ScreenGui.Destroying:Once(preview.destroy))
	if refs.Plugin then
		table.insert(lifetime, refs.Plugin.Unloading:Once(preview.destroy))
	end
end

return preview
