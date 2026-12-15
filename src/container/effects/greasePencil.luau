-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)
local drawingModule = require(script:FindFirstAncestor("container").shared.drawing)
local drawingEditorModule = require(script:FindFirstAncestor("container").shared.drawingEditor)
local colorPicker = require("picker")
local GreasePencilPanels = require("GreasePencilPanels")
local drawingEditor
local panels
local cancelClaims = setmetatable({}, { __mode = "k" })
local modeKeys = {
	[Enum.KeyCode.Z] = "Draw",
	[Enum.KeyCode.O] = "Erase",
}
local keyLatch = {}
local modifierKeys = {
	Enum.KeyCode.LeftControl,
	Enum.KeyCode.RightControl,
	Enum.KeyCode.LeftShift,
	Enum.KeyCode.RightShift,
	Enum.KeyCode.LeftAlt,
	Enum.KeyCode.RightAlt,
	Enum.KeyCode.LeftMeta,
	Enum.KeyCode.RightMeta,
}

local timing = require("timing")
local timingEditor = require("timingEditor")
local shortcuts = require("shortcuts")
local inputService = game:GetService("UserInputService")
local eclipseInput = require("userInputService")
local refs

local function typing()
	return eclipseInput:GetFocusedTextBox() ~= nil
end

local function claimViewport()
	local state = refs and refs.State
	if state and state.WorkspaceSelection and state.claimViewport then
		pcall(state.claimViewport)
	end
end

local function keyDown(key)
	local ok, down = pcall(function()
		return eclipseInput:IsKeyDown(key)
	end)
	return ok and down == true or inputService:IsKeyDown(key)
end
local http = game:GetService("HttpService")
local tool = require("tool")
local path = require("path")
local document = require("document")
local chunks = require("chunkStore")
local preferences = require("preferences")
local history = require("history")
local parenting = require("parenting")
local policy = require("policy")
local cameraRig = require("cameraRig")
local limbIk = require("limbIk")
local head = require("headStabilizer")
local graph = require("graphCurves")
local GraphModel = require("GraphModel")
local defaults = require("defaults")
local keyDefaults = require("keyframeDefaults")
local recovery = require("recovery")
local run = game:GetService("RunService")
local pencil = {}
local window, host, wire, highlight, selected, stroke
local strokeCamera
local strokeRender = "EclipseStrokeCamera-" .. http:GenerateGUID(false)
local drawingRender = "EclipseGreaseDrawing-" .. http:GenerateGUID(false)

local function releaseStrokeCamera()
	if strokeCamera then
		strokeCamera.release()
	end
end

local function cameraView()
	local preview = refs and refs.State.CameraPreview
	return preview ~= nil and preview.isFull ~= nil and preview.isFull() == true
end

local function viewActive()
	if refs == nil or not refs.ScreenGui.Enabled then
		return false
	end
	local active = refs.Active() or (refs.State.HUDHidden == true and require("ui").isTransportActive())
	return active == true and (refs.AnimatorFrame.Visible or cameraView())
end

local function lockStrokeCamera(camera)
	releaseStrokeCamera()
	if refs.State.BlenderNavigation then
		refs.State.BlenderNavigation.cancelCameraGestures()
	end
	require("focus").cancel()
	local current = {
		camera = camera,
		frame = camera.CFrame,
		focus = camera.Focus,
		fov = camera.FieldOfView,
		connections = {},
	}
	local release = recovery.acquire(camera)
	strokeCamera = current
	function current.release()
		if strokeCamera ~= current then
			return
		end
		strokeCamera = nil
		run:UnbindFromRenderStep(strokeRender)
		for _, connection in current.connections do
			connection:Disconnect()
		end
		release()
	end
	local function maintain()
		if strokeCamera ~= current or current.writing then
			return
		end
		local raw = refs.State.Timeline:GetState()
		if
			not camera.Parent
			or workspace.CurrentCamera ~= camera
			or not viewActive()
			or raw.Playing
			or raw.Exporting
			or refs.State.PhysicsSimulating
			or not pencil.isStrokeActive()
			or not recovery.maintain(camera)
		then
			current.release()
			pencil.cancelStroke()
			return
		end
		current.writing = true
		local ok, err = pcall(function()
			camera.CameraType = Enum.CameraType.Scriptable
			camera.CFrame = current.frame
			camera.Focus = current.focus
			camera.FieldOfView = current.fov
		end)
		current.writing = false
		if not ok then
			current.release()
			pencil.cancelStroke()
			warn(tostring(err))
		end
	end
	local ok, err = pcall(function()
		for _, property in { "CFrame", "Focus", "CameraType", "FieldOfView" } do
			table.insert(
				current.connections,
				camera:GetPropertyChangedSignal(property):Connect(maintain)
			)
		end
		run:BindToRenderStep(strokeRender, Enum.RenderPriority.Camera.Value + 1, maintain)
		maintain()
	end)
	if not ok then
		current.release()
		error(err)
	end
	return current.release, maintain
end

local drawing = false
local drawingTarget
local physicsTarget, physicsApply, physicsOptions
local physicsTargets = {}
local targetButtons = {}

local function refreshTargets()
	for motor, button in targetButtons do
		local active = table.find(physicsTargets, motor) ~= nil
		button.TextLabel.Text = (active and "[X]  " or "[ ]  ")
			.. (physicsOptions.label and physicsOptions.label(motor) or motor.Part1.Name)
	end
end

local targetStrokes = setmetatable({}, { __mode = "k" })
local smoothing = 50
local hidden = false
local connections = {}
local notification = require("notification")
local settings = require("projectData")
local seenTips = {}

local function firstUseTip(key, title, message)
	if seenTips[key] then
		return
	end
	local ok, seen = pcall(settings.getSetting, key)
	if not ok then
		return
	end
	if seen then
		seenTips[key] = true
	elseif notification.show(title, message, 5) then
		seenTips[key] = true
		pcall(settings.setSetting, key, true)
	end
end

local function data()
	local raw = refs.State.Timeline:GetState()
	raw.GreaseStrokes = raw.GreaseStrokes or {}
	return raw.GreaseStrokes
end

local function target()
	if physicsApply then
		if
			physicsTarget
			and physicsTarget.Parent
			and physicsTarget.Part1
			and physicsTarget.Part1.Parent
		then
			return physicsTarget
		end

		return nil
	end

	local state = refs.State
	local raw = state.Timeline:GetState()
	local items = state.Rig and state.Rig._selectedItems or {}
	local chosen

	local function add(motor)
		if
			not (typeof(motor) == "table" and motor.IsEclipseProperty)
			and motor
			and motor.Parent
			and motor.Part0
			and motor.Part1
			and raw.DefaultPose[motor] ~= nil
			and not cameraRig.isFov(motor)
		then
			if chosen and chosen ~= motor then
				return false
			end

			chosen = motor
		end

		return true
	end

	for item in items do
		if item.fetchMotor and not add(item:fetchMotor()) then
			return nil
		end
	end

	if not chosen then
		for key in raw.SelectedKeyframes or {} do
			if not add(key.Motor) then
				return nil
			end
		end

		for key in raw.SelectedChannelKeyframes or {} do
			if not add(key.Motor) then
				return nil
			end
		end
	end

	return chosen
end

local function selectionChanged()
	local motor = target()
	if drawing and motor ~= drawingTarget then
		drawing = false
		drawingTarget = nil
		stroke = nil
		releaseStrokeCamera()
		pencil.refresh()
	end

	if window then
		window.target.Text = motor and motor.Part1.Name or "Select a bone or camera"
		if window.targetChoice then
			window.targetChoice.TextLabel.Text = (
				physicsOptions.multiple and (#physicsTargets .. " parts selected")
				or (
					motor
						and (physicsOptions.label and physicsOptions.label(motor) or motor.Part1.Name)
					or "Choose object"
				)
			) .. "  v"
		end

		window.draw.Interactable = motor ~= nil
		window.drawText.Text = drawing and "STOP" or "DRAW PATH"
		window.drawText.TextTransparency = motor and 0.1 or 0.65
		window.apply.Interactable = motor ~= nil and selected ~= nil
		window.applyText.TextTransparency = window.apply.Interactable and 0.1 or 0.65
	end

	return motor
end

local function teardown()
	if host then
		host:Destroy()
	end

	host, wire, highlight = nil, nil, nil
end

local function showStatus(message)
	notification.show("ANNOTATE", message)
end

function pencil.refresh()
	if drawingEditor then
		drawingEditor:step()
	end

	if not refs then
		return
	end

	if not window then
		teardown()
		return
	end

	if not host or host.Parent ~= workspace.CurrentCamera then
		teardown()
		if not workspace.CurrentCamera then
			return
		end

		host = Instance.new("Folder")
		host.Name = "EclipseGreasePencil"
		host.Archivable = false
		host.Parent = workspace.CurrentCamera
		wire = Instance.new("WireframeHandleAdornment")
		wire.Name = "Strokes"
		wire.Adornee = workspace.Terrain
		wire.AlwaysOnTop = true
		wire.Thickness = 3
		wire.Color3 = Color3.fromRGB(245, 186, 222)
		wire.Parent = host
		highlight = wire:Clone()
		highlight.Name = "SelectedStroke"
		highlight.Color3 = Color3.fromRGB(255, 216, 108)
		highlight.Parent = host
	end

	wire:Clear()
	highlight:Clear()
	wire.Visible = not hidden and refs.Active() and not refs.State.PresentationHidden
	highlight.Visible = wire.Visible
	local ids = {}
	for id in data() do
		table.insert(ids, id)
	end

	table.sort(ids)
	if not selected or not data()[selected] then
		selected = ids[#ids]
	end

	for id, entry in data() do
		local points = path.smooth(entry.points, entry.smoothing)
		local targetWire = id == selected and highlight or wire
		for i = 2, #points do
			targetWire:AddLine(points[i - 1], points[i])
		end
	end

	if stroke then
		for i = 2, #stroke.points do
			wire:AddLine(stroke.points[i - 1], stroke.points[i])
		end
	end

	if window then
		window.drawText.Text = drawing and "STOP" or "DRAW"
		window.showText.Text = hidden and "SHOW" or "HIDE"
		selectionChanged()
		window.strokeLabel.Text = #ids == 0 and "No strokes"
			or "Stroke " .. tostring(table.find(ids, selected)) .. " / " .. #ids
	end
end

function pencil.isDrawing()
	return drawing or drawingEditor and drawingEditor:isDrawing() or false
end

function pencil.isStrokeActive()
	return stroke ~= nil or drawingEditor and drawingEditor.pending ~= nil or false
end

function pencil.isOpen()
	return window ~= nil
end

function pencil.presentationChanged()
	pencil.refresh()
end

function pencil.cancelStroke()
	if drawingEditor then
		drawingEditor:cancel()
		drawingEditor:refresh()
	end

	stroke = nil

	releaseStrokeCamera()
	drawing = false
	drawingTarget = nil
	pencil.refresh()
end

local function recordStrokes(before, after, label)
	local raw = refs.State.Timeline:GetState()

	local function restore(value)
		raw.GreaseStrokes = document.unpack(value)
		refs.State.currentProjectSaved = false
		pencil.refresh()
	end

	restore(after)
	history.record(function()
		restore(before)
	end, function()
		restore(after)
	end, label)
end

local function overUi(point)
	for _, object in game:GetService("CoreGui"):GetGuiObjectsAtPosition(point.X, point.Y) do
		if object.Active and object.Visible then
			return true
		end
	end

	return false
end

local function beginStroke()
	if drawingEditor and drawingEditor.visible and drawingEditor.mode then
		drawingEditor:begin()
		return
	end

	if not drawing then
		return
	end

	local motor = selectionChanged()
	if not motor or motor ~= drawingTarget then
		return
	end

	if not drawing or not refs.Active() or typing() then
		return
	end

	local point = inputService:GetMouseLocation()
	if overUi(point) then
		return
	end

	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	local origin = (motor.Part0.CFrame * motor.C0 * motor.C1:Inverse()).Position
	local normal = camera.CFrame.LookVector
	local hit = path.intersect(camera:ScreenPointToRay(point.X, point.Y), origin, normal)
	if not hit then
		return
	end

	stroke = {
		motor = motor,
		origin = origin,
		normal = normal,
		points = { hit },
		camera = camera,
		last = point,
	}
	stroke.releaseCamera, stroke.holdCamera = lockStrokeCamera(camera)
end

local function moveStroke()
	if drawingEditor and drawingEditor.pending then
		drawingEditor:move()
		return
	end

	if not drawing then
		return
	end

	selectionChanged()
	if not stroke or workspace.CurrentCamera ~= stroke.camera then
		return
	end

	stroke.holdCamera()
	if not stroke then
		return
	end
	local point = inputService:GetMouseLocation()
	if (point - stroke.last).Magnitude < 3 then
		return
	end

	local hit = path.intersect(
		stroke.camera:ScreenPointToRay(point.X, point.Y),
		stroke.origin,
		stroke.normal
	)
	if hit then
		if #stroke.points >= 1024 then
			stroke.points = path.resample(stroke.points, 512)
		end

		table.insert(stroke.points, hit)
		stroke.last = point
		pencil.refresh()
	end
end

local function finishStroke()
	if drawingEditor and drawingEditor.pending then
		drawingEditor:finish()
		return
	end

	if not stroke then
		return
	end

	selectionChanged()
	if not stroke then
		return
	end

	local points = stroke.points
	stroke = nil
	releaseStrokeCamera()
	if #points < 2 then
		pencil.refresh()
		return
	end

	local before = document.pack(data())
	local nextData = document.unpack(before)
	selected = http:GenerateGUID(false)
	nextData[selected] = { points = points, smoothing = smoothing }
	recordStrokes(before, document.pack(nextData), "Draw annotation stroke")
	showStatus("Path captured.")
end

function pencil.apply(motor, points, first, last, step, offset, easing)
	timing.validate(easing)
	local state = refs.State
	local timeline = state.Timeline
	local raw = timeline:GetState()
	assert(refs.Active() and not raw.Playing, "Stop playback before applying a path")
	assert(
		policy.channelsEnabled(),
		"Enable Transform Channels in Preferences before applying a path"
	)
	assert(
		not state.BlenderBridge or not state.BlenderBridge.isLocked(),
		"Turn Blender Live off first"
	)
	assert(
		motor and motor.Parent and motor.Part0 and motor.Part1 and not cameraRig.isFov(motor),
		"Select a bone or camera transform track"
	)
	assert(
		not (typeof(motor) == "table" and motor.IsEclipseArmatureControl),
		"Use an output bone or camera track for Apply Path"
	)
	assert(
		first
			and last
			and step
			and first % 1 == 0
			and last % 1 == 0
			and step % 1 == 0
			and first >= 0
			and last > first
			and last <= 1000000
			and step >= 1,
		"Enter whole frames: End after Start, Step at least 1"
	)
	assert(math.ceil((last - first) / step) <= 5000, "Increase Step to use at most 5000 path keys")
	local motors = {}
	for candidate in raw.DefaultPose do
		table.insert(motors, candidate)
	end

	local evaluator = parenting.newEvaluator(
		motors,
		policy.activeTracks(raw.Keyframes),
		raw.DefaultPose,
		raw.DefaultWorldPose,
		raw.ParentingDefaults,

		function(candidate, time)
			return timeline:EvaluateMotorC0(candidate, time)
		end
	)
	local frames = {}
	for frame = first, last, step do
		table.insert(frames, frame)
	end

	if frames[#frames] ~= last then
		table.insert(frames, last)
	end

	local included = {}
	for _, frame in frames do
		included[frame] = true
	end

	for frame in raw.Keyframes[motor] or {} do
		if frame > first and frame < last and not included[frame] then
			table.insert(frames, frame)
		end
	end

	table.sort(frames)
	local positions = {}
	for i, frame in frames do
		positions[i] = path.at(points, timing.sample(easing, (frame - first) / (last - first)))
	end

	local shift = offset == true
			and evaluator.worldAt(motor, first / raw.FPS).Position - positions[1]
		or Vector3.zero
	local before = timeline:_snapshotMotorBucket(motor)
	local after = document.unpack(document.pack(before))
	for frame, key in after do
		key.Motor = motor
		key.Part = motor.Part1
		key.SanitizeName = state.UIHelpers.SanitizeName
		if not key.Channels and not key.GraphOnly then
			timeline:EnsureChannelsPopulated(key)
		end
	end

	local scratch = table.clone(raw)
	scratch.Keyframes = table.clone(raw.Keyframes)
	scratch.Keyframes[motor] = after
	local privateTimeline = setmetatable({
		GetState = function()
			return scratch
		end,
	}, {
		__index = function(_, key)
			local value = timeline[key]
			return type(value) == "function"
					and function(_, ...)
						return value(timeline, ...)
					end
				or value
		end,
	})
	local model = GraphModel.new({ Timeline = privateTimeline })
	for _, track in model:tracks({ motor }) do
		if track.group == "Position" then
			model:_adopt(track)
		end
	end

	for i, frame in frames do
		local time = frame / raw.FPS
		assert(
			not limbIk.isDriven(motor, time) and not head.isEnabled(motor, time),
			"Turn off IK or head stabilization on this track before applying a path"
		)
		assert(evaluator.isParentedAt(motor, time), "Use a parented track for Apply Path")
		local world = evaluator.worldAt(motor, time)
		local c0 = path.localPose(
			evaluator.parentWorldAt(motor, time),
			world,
			positions[i] + shift,
			motor.C1
		)
		local key = after[frame]
		if not key then
			key = keyDefaults.new(after, frame)
			key.Frame, key.Time, key.C0 = frame, time, timeline:EvaluateMotorC0(motor, time)
			key.Motor, key.Part, key.SanitizeName = motor, motor.Part1, state.UIHelpers.SanitizeName
			key.Parented, key.GraphOnly = true, true
			key.EasingStyle = key.EasingStyle or defaults.EasingStyle
			key.EasingDirection = key.EasingDirection or defaults.EasingDirection
			key.HandleType = key.HandleType or defaults.HandleType
			if key.EasingStyle == "Bezier" and not key.BezierPoints then
				key.BezierPoints = graph.clone(defaults.BezierPoints)
			end
		end

		key.C0 = CFrame.new(c0.Position) * key.C0.Rotation
		key.Position = key.C0.Position
		key.Rotation = key.C0.Rotation
		key.BlenderCurve, key.BlenderSource, key.PathTangentIn, key.PathTangentOut =
			nil, nil, nil, nil
		key.GraphCurves = key.GraphCurves or {}
		key.Channels = key.Channels or {}
		for id, value in { loc_x = c0.X, loc_y = c0.Y, loc_z = c0.Z } do
			key.Channels[id] = { Value = value }
			local oldPoint = key.GraphCurves[id]
			local style = typeof(key.EasingStyle) == "EnumItem" and key.EasingStyle.Name
				or key.EasingStyle
			local native = typeof(key.EasingStyle) == "EnumItem"
				and key.EasingStyle.EnumType == Enum.PoseEasingStyle
			local interpolation = style == "Bezier" and "Bezier"
				or (style == "Linear" or style == "Constant" and not native) and style
				or "Legacy"
			key.GraphCurves[id] = {
				Value = value,
				Interpolation = oldPoint and oldPoint.Interpolation or interpolation,
				HandleType = oldPoint and oldPoint.HandleType or key.HandleType,
				Easing = oldPoint and graph.clone(oldPoint.Easing) or {
					EasingStyle = style,
					NativePose = native,
					EasingDirection = key.EasingDirection,
					BezierPoints = graph.clone(key.BezierPoints),
					Overshoot = key.Overshoot,
					Amplitude = key.Amplitude,
					Period = key.Period,
				},
			}
		end

		after[frame] = key
	end

	local functionRestore = function(bucket)
		timeline:_restoreMotorBucket(motor, bucket)
		if state.currentRig then
			timeline:ApplyPoseAtTime(state.currentRig, raw.CurrentTime)
		end

		if state.GraphEditor then
			state.GraphEditor.invalidate()
		end

		state.currentProjectSaved = false
		pencil.refresh()
	end

	local ok, err = pcall(functionRestore, after)
	if not ok then
		functionRestore(before)
		error(err)
	end

	timeline:EnsureTimelineEnd(last)
	history.record(function()
		functionRestore(before)
	end, function()
		functionRestore(after)
	end, "Apply drawn path")
	return #frames
end

function pencil.closePhysics()
	if physicsApply then
		pencil.close()
	end
end

function pencil.claimsKey(input)
	if input.UserInputType ~= Enum.UserInputType.Keyboard or not modeKeys[input.KeyCode] then
		return false
	end

	if not drawingEditor or not drawingEditor.visible or not panels or not panels.openPanels.pencil or typing() or (refs and refs.State.HUDHidden == true) then
		return false
	end

	if require("ui").cameraTimelineOwnsKeyboard() then
		return false
	end

	for _, key in modifierKeys do
		if keyDown(key) then
			return false
		end
	end

	return true
end

function pencil.switchTool(mode)
	if not drawingEditor then
		return
	end

	local nextMode = if drawingEditor.mode == mode then nil else mode
	if panels then
		panels:run(function()
			drawingEditor:setMode(nextMode)
		end)
	else
		drawingEditor:setMode(nextMode)
	end
end

local function pollToolKeys()
	for key, mode in modeKeys do
		local down = keyDown(key)
		if down and not keyLatch[key] and pencil.claimsKey({ UserInputType = Enum.UserInputType.Keyboard, KeyCode = key }) then
			pencil.switchTool(mode)
		end

		keyLatch[key] = down
	end
end

function pencil.claimsCancel(input)
	return cancelClaims[input] == true or pencil.isDrawing()
end

function pencil.isPanelShown()
	return panels ~= nil and panels:isShown()
end

function pencil.close()
	timingEditor.close()
	physicsTarget, physicsApply, physicsOptions = nil, nil, nil
	physicsTargets = {}
	targetButtons = {}
	drawing = false
	drawingTarget = nil
	stroke = nil
	releaseStrokeCamera()
	if window then
		local old = window
		window = nil
		old:close()
	end

	pencil.refresh()
end

function pencil.chooseTarget(motor)
	assert(
		physicsOptions and table.find(physicsOptions.targets, motor),
		"choose an object from the list"
	)
	assert(motor.Parent and motor.Part1 and motor.Part1.Parent, "that object was removed")
	if physicsTarget and physicsTarget.Part1 then
		targetStrokes[physicsTarget.Part1] = selected
	end

	physicsTarget = motor
	physicsTargets = { motor }
	selected = targetStrokes[motor.Part1]
	drawing = false
	drawingTarget = nil
	stroke = nil
	releaseStrokeCamera()
	if window and window.targetList then
		window.targetList.Visible = false
	end

	pencil.refresh()
end

function pencil.open(guideMotor, onGuide, options)
	if window then
		if onGuide then
			pencil.close()
		else
			return
		end
	end

	physicsTarget, physicsApply, physicsOptions = guideMotor, onGuide, options
	physicsTargets = options and options.selected and table.clone(options.selected)
		or (guideMotor and { guideMotor } or {})
	targetButtons = {}
	if guideMotor and guideMotor.Part1 and targetStrokes[guideMotor.Part1] then
		selected = targetStrokes[guideMotor.Part1]
	end

	assert(refs.Active(), "Open an Eclipse file first")
	smoothing = preferences.get("GreasePencilSmoothing") or 50
	window = tool.new(
		refs,
		"EclipseGreasePencilWindow",
		physicsApply and "ANNOTATE - PHYSICS" or "ANNOTATE",
		physicsApply and Vector2.new(320, 240) or Vector2.new(320, 312),
		false,

		function()
			timingEditor.close()
			window = nil
			drawing = false
			drawingTarget = nil
			stroke = nil
			releaseStrokeCamera()
			physicsTarget = nil
			physicsApply = nil
			physicsOptions = nil
			pencil.refresh()
		end
	)
	local rootFrame = window.frame
	local frame = rootFrame
	local header = rootFrame:FindFirstChild("Header")
	if header then
		header.Title.Position = UDim2.fromOffset(12, 0)
		header.Title.TextYAlignment = Enum.TextYAlignment.Center
		header.Title.TextSize = 13
	end

	if not physicsApply then
		firstUseTip("EclipseAnnotateCameraTipV1", "ANNOTATE", "Grease pencil has been moved to camera view. Use ctrl + B")
		frame = tool.make("Frame", rootFrame, "AnnotationPanel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.fromScale(1, 1),
		})
		if header then
			header.Title.Text = "ANNOTATE"
		end
	end

	window.target =
		tool.label(frame, "Target", "", UDim2.fromOffset(12, 36), UDim2.new(1, -24, 0, 22))
	if physicsOptions and #physicsOptions.targets > 1 then
		window.target.Visible = false
		window.targetList = tool.make("ScrollingFrame", frame, "Targets", {
			Position = UDim2.fromOffset(12, 62),
			Size = UDim2.new(1, -24, 0, 138),
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollBarThickness = 3,
			BackgroundTransparency = 0,
			BorderSizePixel = 0,
			ZIndex = 80,
			Visible = false,
		})
		window.targetList:SetAttribute("ThemeBg", "Pnl")
		tool.make(
			"UIListLayout",
			window.targetList,
			"Layout",
			{ SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }
		)
		window.targetChoice = tool.button(
			frame,
			"TargetChoice",
			"CHOOSE OBJECT",
			UDim2.fromOffset(12, 36),
			UDim2.new(1, -24, 0, 24),

			function()
				window.targetList.Visible = not window.targetList.Visible
			end
		)
		window.targetChoice.TextLabel.TextWrapped = false
		window.targetChoice.TextLabel.TextTruncate = Enum.TextTruncate.AtEnd
		if physicsOptions.multiple then
			local all = tool.button(
				window.targetList,
				"SelectAll",
				"SELECT ALL",
				UDim2.new(),
				UDim2.new(1, -4, 0, 26),

				function()
					physicsTargets = table.clone(physicsOptions.targets)
					physicsTarget = physicsTargets[1]
					refreshTargets()
					selectionChanged()
				end
			)
			all.LayoutOrder = -2
			local done = tool.button(
				window.targetList,
				"DoneTargets",
				"DONE",
				UDim2.new(),
				UDim2.new(1, -4, 0, 26),

				function()
					window.targetList.Visible = false
				end
			)
			done.LayoutOrder = 10000
		end

		for i, motor in physicsOptions.targets do
			local text = physicsOptions.label and physicsOptions.label(motor) or motor.Part1.Name
			local button, label = tool.button(
				window.targetList,
				"Target" .. i,
				text,
				UDim2.new(),
				UDim2.new(1, -4, 0, 26),

				function()
					if not physicsOptions.multiple then
						pencil.chooseTarget(motor)
						return
					end

					local at = table.find(physicsTargets, motor)
					if at then
						table.remove(physicsTargets, at)
					else
						table.insert(physicsTargets, motor)
					end

					physicsTarget = physicsTargets[1]
					drawing = false
					drawingTarget = nil
					stroke = nil
					releaseStrokeCamera()
					refreshTargets()
					selectionChanged()
				end
			)
			targetButtons[motor] = button
			button.LayoutOrder = i
			label.TextWrapped = false
			label.TextTruncate = Enum.TextTruncate.AtEnd
		end

		if physicsOptions.multiple then
			refreshTargets()
		end
	end

	window.draw, window.drawText = tool.button(
		frame,
		"Draw",
		"DRAW PATH",
		UDim2.fromOffset(12, 66),
		UDim2.fromOffset(128, 26),

		function()
			refs.Finalize()
			local motor = target()
			if not motor then
				showStatus("Select one bone or camera track first.")
				return
			end

			drawing = not drawing
			drawingTarget = drawing and motor or nil
			stroke = nil
			releaseStrokeCamera()
			if drawing then
				refs.State.Timeline:GetState().Playing = false
			end

			showStatus(drawing and "Drag in the viewport. Esc stops drawing." or "Drawing stopped.")
			pencil.refresh()
		end
	)
	window.show, window.showText = tool.button(
		frame,
		"Show",
		"HIDE",
		UDim2.fromOffset(148, 66),
		UDim2.fromOffset(76, 26),

		function()
			hidden = not hidden
			pencil.refresh()
		end
	)
	tool.button(
		frame,
		"Erase",
		"ERASE",
		UDim2.fromOffset(232, 66),
		UDim2.fromOffset(76, 26),
		function()
			if not selected then
				showStatus("Draw a stroke first.")
				return
			end

			local before = document.pack(data())
			local after = document.unpack(before)
			after[selected] = nil
			recordStrokes(before, document.pack(after), "Erase annotation stroke")
			selected = nil
		end
	)
	tool.label(
		frame,
		"SmoothLabel",
		"Smoothing (%)",
		UDim2.new(1, -220, 0, 130),
		UDim2.fromOffset(118, 24)
	).TextXAlignment =
		Enum.TextXAlignment.Right
	local smooth = tool.field(
		frame,
		"Smoothing",
		smoothing,
		UDim2.new(1, -94, 0, 130),
		UDim2.fromOffset(82, 24)
	)
	require("numericInput").connect(smooth, { step = 0.1, min = 0 }, function()
		local value = tonumber(smooth.Text)
		if value and value == value and value >= 0 and value <= 100 then
			smoothing = value
			if selected and data()[selected] then
				local before = document.pack(data())
				local after = document.unpack(before)
				after[selected].smoothing = value
				recordStrokes(before, document.pack(after), "Smooth annotation stroke")
			end
		end

		smooth.Text = tostring(smoothing)
		pencil.refresh()
	end)
	tool.button(
		frame,
		"PathTiming",
		"PATH TIMING",
		UDim2.fromOffset(12, 162),
		UDim2.new(1, -24, 0, 26),

		function()
			local id = selected
			local entry = id and data()[id]
			if not entry then
				showStatus("draw a path first")
				return
			end

			local raw = refs.State.Timeline:GetState()
			local strokes = raw.GreaseStrokes
			timingEditor.open(refs, entry.easing, function(easing)
				assert(
					window and raw.GreaseStrokes == strokes and data()[id],
					"reopen the drawing to edit its timing"
				)
				local before = document.pack(data())
				local after = document.unpack(before)
				after[id].easing = easing
				recordStrokes(before, document.pack(after), "Edit path timing")
			end)
		end
	)
	local divider = tool.make("Frame", frame, "Divider", {
		Position = UDim2.fromOffset(12, 198),
		Size = UDim2.new(1, -24, 0, 1),
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.fromRGB(69, 41, 93),
	})
	divider:SetAttribute("ThemeBg", "Div")
	window.strokeLabel =
		tool.label(frame, "Stroke", "", UDim2.fromOffset(42, 100), UDim2.new(1, -84, 0, 24))
	window.strokeLabel.TextXAlignment = Enum.TextXAlignment.Center

	local function selectStroke(delta)
		local ids = {}
		for id in data() do
			table.insert(ids, id)
		end

		table.sort(ids)
		if #ids == 0 then
			return
		end

		selected = ids[((table.find(ids, selected) or 1) - 1 + delta) % #ids + 1]
		smoothing = data()[selected].smoothing
		smooth.Text = tostring(smoothing)
		pencil.refresh()
	end

	tool.button(
		frame,
		"PreviousStroke",
		"<",
		UDim2.fromOffset(12, 100),
		UDim2.fromOffset(24, 24),
		function()
			selectStroke(-1)
		end
	)
	tool.button(
		frame,
		"NextStroke",
		">",
		UDim2.new(1, -36, 0, 100),
		UDim2.fromOffset(24, 24),
		function()
			selectStroke(1)
		end
	)
	local current = refs.State.Timeline:TimeToFrame(refs.State.Timeline:GetState().CurrentTime)
	local fields = {}
	for i, entry in { { "Start", current }, { "End", current + 60 } } do
		local x = 12 + (i - 1) * 154
		tool.label(
			frame,
			entry[1] .. "Label",
			entry[1],
			UDim2.fromOffset(x, 208),
			UDim2.fromOffset(44, 24)
		)
		fields[i] = tool.field(
			frame,
			entry[1],
			entry[2],
			i == 2 and UDim2.new(1, -94, 0, 208) or UDim2.fromOffset(x + 48, 208),
			UDim2.fromOffset(i == 2 and 82 or 94, 24)
		)
		if i == 2 then
			local label = frame:FindFirstChild("EndLabel")
			label.Position = UDim2.new(1, -146, 0, 208)
			label.TextXAlignment = Enum.TextXAlignment.Right
		end
	end

	tool.label(
		frame,
		"SpacingLabel",
		"Key spacing (frames)",
		UDim2.fromOffset(12, 242),
		UDim2.fromOffset(180, 24)
	)
	fields[3] = tool.field(frame, "Spacing", 4, UDim2.new(1, -94, 0, 242), UDim2.fromOffset(82, 24))

	window.apply, window.applyText = tool.button(
		frame,
		"Apply",
		"APPLY PATH",
		UDim2.new(0, 12, 1, -38),
		UDim2.new(1, -24, 0, 26),

		function()
			drawing = false
			finishStroke()
			local ok, result = pcall(function()
				local entry = selected and data()[selected]
				assert(entry, "Draw a path first")
				if physicsApply then
					local motor = target()
					assert(motor, "select parts for the path first")
					physicsApply(
						motor,
						path.smooth(entry.points, entry.smoothing),
						entry.easing,
						table.clone(physicsTargets)
					)
					for _, picked in physicsTargets do
						targetStrokes[picked.Part1] = selected
					end

					return "guide"
				end

				return pencil.apply(
					target(),
					path.smooth(entry.points, entry.smoothing),
					tonumber(fields[1].Text),
					tonumber(fields[2].Text),
					tonumber(fields[3].Text),
					false,
					entry.easing
				)
			end)
			showStatus(
				ok
						and (result == "guide" and "Path ready. Go back to Physics and simulate." or tostring(
							result
						) .. " path keys added.")
					or tostring(result):gsub("^.-:%d+: ", "")
			)
			pencil.refresh()
		end
	)
	if physicsApply then
		frame.Size = UDim2.fromOffset(320, 240)
		for _, name in
			{ "Divider", "StartLabel", "EndLabel", "Start", "End", "SpacingLabel", "Spacing" }
		do
			local child = frame:FindFirstChild(name)
			if child then
				child.Visible = false
			end
		end

		window.applyText.Text = "USE FOR PHYSICS"
		window.apply:SetAttribute("ThemeBg", "MenuSel")
		require("theme").applyInstance(window.apply)
		if physicsOptions and physicsOptions.clear then
			tool.button(
				frame,
				"ClearTargetPath",
				"CLEAR PATH",
				UDim2.fromOffset(12, 130),
				UDim2.fromOffset(94, 24),

				function()
					local ok, err = pcall(function()
						assert(target(), "choose an object first")
						for _, motor in physicsTargets do
							physicsOptions.clear(motor)
						end
					end)
					if not ok then
						showStatus(tostring(err):gsub("^.-:%d+: ", ""))
					end
				end
			)
		end
	end

	pencil.refresh()
	local opened = window
	task.spawn(function()
		while window == opened and not opened.closed do
			task.wait(0.3)
			if window == opened then
				selectionChanged()
			end
		end
	end)
end

function pencil.toggle()
	if window then
		pencil.close()
	else
		pencil.open()
	end
end

local unreadDrawings

function pencil.write(save)
	local value = drawingModule.validate(refs.State.Timeline:GetState().GreaseDrawings or drawingModule.empty())
	if #value.layers == 0 then
		local old = save:FindFirstChild("EclipseDrawingsV1")
		if unreadDrawings then
			if old ~= unreadDrawings then
				if old then
					old:Destroy()
				end

				local kept = unreadDrawings:Clone()
				kept.Name = "EclipseDrawingsV1"
				kept.Parent = save
			end
		elseif old then
			old:Destroy()
		end
	end

	if #value.layers > 0 then
		unreadDrawings = nil
		chunks.write(save, "EclipseDrawingsV1", document.pack(value))
	end

	if next(data()) then
		chunks.write(save, "EclipseGreasePencil", document.pack(data()))
	end
end

function pencil.load(save)
	local visual = save and save:FindFirstChild("EclipseDrawingsV1")
	local value = drawingModule.empty()
	unreadDrawings = nil
	if visual then
		local ok, result = pcall(function()
			return drawingModule.validate(document.unpack(chunks.read(visual)))
		 end)
		if ok then
			value = result
		else
			unreadDrawings = visual:Clone()
			warn("[Eclipse Grease Pencil] Could not read this project's drawings: " .. tostring(result))
			pcall(function()
				require("notification").show(
					"GREASE PENCIL",
					"This project's drawings could not be read. They are kept in the save and will not be overwritten.",
					8
				)
			end)
		end
	end

	refs.State.Timeline:GetState().GreaseDrawings = value
	if drawingEditor then
		drawingEditor:cancel()
		drawingEditor.selected = nil
		drawingEditor:refresh()
	end

	timingEditor.close()
	local restored = {}
	local source = save and save:FindFirstChild("EclipseGreasePencil")
	if source then
		local ok, result = pcall(function()
			return path.validate(document.unpack(chunks.read(source)))
		end)
		if ok then
			restored = result
		end
	end

	refs.State.Timeline:GetState().GreaseStrokes = restored
	selected = next(restored)
	drawing = false
	stroke = nil
	releaseStrokeCamera()
	pencil.refresh()
end

function pencil.destroy()
	if panels then
		panels:destroy()
		panels = nil
	end

	if drawingEditor then
		drawingEditor:destroy()
		drawingEditor = nil
	end

	timingEditor.close()
	physicsTarget, physicsApply, physicsOptions = nil, nil, nil
	if window then
		local old = window
		window = nil
		old:close(true)
	end

	drawing = false
	stroke = nil
	releaseStrokeCamera()
	teardown()
	pcall(run.UnbindFromRenderStep, run, drawingRender)
	for _, connection in connections do
		connection:Disconnect()
	end

	table.clear(connections)
end

function pencil.init(options)
	refs = options
	drawingEditor = drawingEditorModule.new({
		refs = refs,
		Tool = tool,
		History = history,
		Picker = colorPicker,
		Path = path,
		overUI = overUi,
		lockCamera = lockStrokeCamera,
		viewActive = viewActive,
		typing = typing,
		claimViewport = claimViewport,
		notify = function(message)
			notification.showOnce("GREASE PENCIL", message, 5)
		end,
	})
	local brush = drawingEditor.brush
	local initialInk = require("theme").get("Ph", brush.stops[1].color)
	for _, stop in brush.stops do
		stop.color = initialInk
	end
	panels = GreasePencilPanels.new({
		refs = refs,
		editor = drawingEditor,
		isCameraView = cameraView,
		cameraTip = function()
			firstUseTip("EclipseCameraDrawingTipV1", "GREASE PENCIL", "Disable grease pencil and the frames view in the bottom right!")
		end,
		viewActive = viewActive,
		notify = function(message)
			notification.showOnce("GREASE PENCIL", message, 4)
		end,
	})
	table.insert(
		connections,
		frameProbeConnect("greasePencil:1436", game:GetService("RunService").RenderStepped, function()
			if panels then
				local ok, err = pcall(panels.step, panels)
				if not ok then
					warn("[Grease Pencil] " .. tostring(err))
				end
			end

			if drawingEditor then
				if drawingEditor.visible and refs.State.HUDHidden ~= true then
					pollToolKeys()
					if drawingEditor.mode then
						claimViewport()
					end
				end
			end
		end)
	)
	pcall(run.UnbindFromRenderStep, run, drawingRender)
	run:BindToRenderStep(drawingRender, Enum.RenderPriority.Last.Value + 25, function()
		if drawingEditor then
			local ok, err = pcall(drawingEditor.step, drawingEditor)
			if not ok then
				warn(tostring(err))
			end
		end
	end)
	refs.State.GreasePencil = pencil
	for _, camera in workspace:GetChildren() do
		if camera:IsA("Camera") then
			for _, child in camera:GetChildren() do
				if child.Name == "EclipseGreasePencil" then
					child:Destroy()
				end
			end
		end
	end

	local mouse = refs.Plugin:GetMouse()
	table.insert(connections, mouse.Button1Down:Connect(beginStroke))
	table.insert(connections, mouse.Button1Up:Connect(finishStroke))
	table.insert(
		connections,
		inputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				finishStroke()
			end
		end)
	)
	table.insert(connections, mouse.Move:Connect(moveStroke))
	table.insert(
		connections,
		inputService.InputBegan:Connect(function(input)
			if pencil.claimsKey(input) then
				if not keyLatch[input.KeyCode] then
					keyLatch[input.KeyCode] = true
					pencil.switchTool(modeKeys[input.KeyCode])
				end
				return
			end

			if not shortcuts.matches("Cancel", input) or typing() then
				return
			end

			if drawingEditor and drawingEditor.pending then
				cancelClaims[input] = true
				pencil.cancelStroke()
			elseif drawingEditor and drawingEditor.visible and drawingEditor.mode then
				cancelClaims[input] = true
				drawingEditor:setMode(nil)
			elseif pencil.isDrawing() then
				pencil.cancelStroke()
			end
		end)
	)
	table.insert(connections, inputService.WindowFocusReleased:Connect(pencil.cancelStroke))
	table.insert(
		connections,
		workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
			pencil.cancelStroke()
		end)
	)
	table.insert(
		connections,
		refs.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not refs.ScreenGui.Enabled then
				pencil.close()
			end
		end)
	)
	table.insert(
		connections,
		refs.AnimatorFrame:GetPropertyChangedSignal("Visible"):Connect(function()
			if not refs.AnimatorFrame.Visible then
				pencil.close()
			end
		end)
	)
	refs.ScreenGui.Destroying:Once(pencil.destroy)
	refs.Plugin.Unloading:Once(pencil.destroy)
end

return pencil
