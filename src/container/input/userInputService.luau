-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)
local native = game:GetService("UserInputService")
local inputValue = {}
local destroyed = false
local owner = typeof(script) == "Instance" and script:IsA("ModuleScript") and script or nil
local ownerParent = owner and owner.Parent

local function alive()
	if destroyed then
		return false
	end

	if owner and owner.Parent ~= ownerParent then
		inputValue.destroy()
		return false
	end

	return true
end

local widget, focused, over, textBox
local viewportFocused = true
local viewportPressAt = -math.huge
local viewportPressWindow = 0.25
local focusSink
local dockTextBoxes = {}
local clipboardFocus, clipboardOwner = false, false
local armClipboard
local maintainDockKeyboard

local function clipboardActive()
	return require("ui").isAnimatorActive() and not require("state").WorkspaceSelection
end
local held, connections, nativeConnections = {}, {}, {}
local pressed, mouseEvents = {}, {}
local dockPresses = setmetatable({}, { __mode = "k" })
local events, seen = {}, {}
local capture
local selectAllRequest = Instance.new("BindableEvent")
events.SelectAllRequested = selectAllRequest
inputValue.SelectAllRequested = selectAllRequest.Event
local capturedInputs = setmetatable({}, { __mode = "k" })
local recoveredDockKeys = {}
local dockSamples, previousDockSamples = {}, {}
local samplingDock = false

function inputValue.isCapturedInput(input)
	return capturedInputs[input] == true
end

local captured = {}

function inputValue.isCapturedKey(key)
	return captured[key] == true
end

function inputValue.isCameraKeyBlocked(key)
	if not alive() then
		return false
	end

	if
		key == Enum.KeyCode.Left
		or key == Enum.KeyCode.Right
		or key == Enum.KeyCode.Up
		or key == Enum.KeyCode.Down
	then
		return true
	end

	local prefs = require("preferences")
	if key == Enum.KeyCode.Q or key == Enum.KeyCode.E then
		return prefs.get("DisableCameraQE") == true
	end

	if
		key == Enum.KeyCode.W
		or key == Enum.KeyCode.A
		or key == Enum.KeyCode.S
		or key == Enum.KeyCode.D
	then
		return prefs.get("DisableCameraWASD") == true
	end

	return false
end

local keyRevision = {}
local keyObjects = {}
local keyReleases = {}

local function clearKey(key)
	held[key] = nil
	keyObjects[key] = nil
	if keyReleases[key] then
		for _, connection in keyReleases[key] do
			connection:Disconnect()
		end

		keyReleases[key] = nil
	end
end

local modifierGroups = {
	{
		modifier = Enum.ModifierKey.Ctrl,
		left = Enum.KeyCode.LeftControl,
		right = Enum.KeyCode.RightControl,
	},
	{
		modifier = Enum.ModifierKey.Shift,
		left = Enum.KeyCode.LeftShift,
		right = Enum.KeyCode.RightShift,
	},
	{ modifier = Enum.ModifierKey.Alt, left = Enum.KeyCode.LeftAlt, right = Enum.KeyCode.RightAlt },
	{
		modifier = Enum.ModifierKey.Meta,
		left = Enum.KeyCode.LeftMeta,
		right = Enum.KeyCode.RightMeta,
	},
	{
		modifier = Enum.ModifierKey.Meta,
		left = Enum.KeyCode.LeftSuper,
		right = Enum.KeyCode.RightSuper,
	},
}
local commandKeys = {
	[Enum.KeyCode.LeftControl] = true,
	[Enum.KeyCode.RightControl] = true,
	[Enum.KeyCode.LeftMeta] = true,
	[Enum.KeyCode.RightMeta] = true,
	[Enum.KeyCode.LeftSuper] = true,
	[Enum.KeyCode.RightSuper] = true,
}
local macCommandKeys = {
	Enum.KeyCode.LeftMeta,
	Enum.KeyCode.RightMeta,
	Enum.KeyCode.LeftSuper,
	Enum.KeyCode.RightSuper,
}

local function nativeCommandDown()
	for _, key in macCommandKeys do
		if native:IsKeyDown(key) then
			return true
		end
	end

	return false
end
local modifierGroupOf = {}
for _, group in modifierGroups do
	modifierGroupOf[group.left] = group
	modifierGroupOf[group.right] = group
end
local pointerModifiersReported = false

local function clearModifiers()
	for _, group in modifierGroups do
		if held[group.left] or keyObjects[group.left] then
			clearKey(group.left)
		end
		if held[group.right] or keyObjects[group.right] then
			clearKey(group.right)
		end
	end
end

local function reconcileModifiers(input)
	if typeof(input) ~= "InputObject" then
		return
	end

	local kind = input.UserInputType
	local keyboard = kind == Enum.UserInputType.Keyboard
	if
		not keyboard
		and kind ~= Enum.UserInputType.MouseButton1
		and kind ~= Enum.UserInputType.MouseButton2
		and kind ~= Enum.UserInputType.MouseButton3
	then
		return
	end

	local own = keyboard and modifierGroupOf[input.KeyCode] or nil
	for _, group in modifierGroups do
		if group ~= own and (held[group.left] or held[group.right]) then
			local ok, down = pcall(input.IsModifierKeyDown, input, group.modifier)
			local stale = false
			if ok and down then
				pointerModifiersReported = pointerModifiersReported or not keyboard
			elseif ok and (keyboard or pointerModifiersReported) then
				stale = true
			elseif not inputValue.inWidget() then
				stale = not native:IsKeyDown(group.left) and not native:IsKeyDown(group.right)
			end

			if stale then
				clearKey(group.left)
				clearKey(group.right)
			end
		end
	end
end

function inputValue.setKeyCapture(callback)
	if not alive() then
		return false
	end

	capture = callback
end

function inputValue.isCapturingKeys()
	return capture ~= nil
end

local surfaces = setmetatable({}, { __mode = "k" })
local uiInputs = setmetatable({}, { __mode = "k" })
local uiCamera
local pointerOwner
local pointerReady = false

local function resetPointerMotion()
	pointerReady = false
	if pointerOwner then
		pointerOwner.delta = Vector2.zero
		pointerOwner.pointerDelta = Vector2.zero
		pointerOwner.lookDelta = nil
	end
end

table.insert(nativeConnections, native:GetPropertyChangedSignal("MouseBehavior"):Connect(resetPointerMotion))

local function unlockPointer()
	pcall(function()
		if native.MouseBehavior == Enum.MouseBehavior.LockCurrentPosition then
			native.MouseBehavior = Enum.MouseBehavior.Default
		end
	end)
end

function inputValue.claimPointer(owner)
	if not alive() then
		return false
	end

	if pointerOwner ~= owner then
		resetPointerMotion()
		pointerOwner = owner
		resetPointerMotion()
	elseif native.MouseBehavior ~= Enum.MouseBehavior.LockCurrentPosition then
		resetPointerMotion()
	end
	local ok = pcall(function()
		if native.MouseBehavior ~= Enum.MouseBehavior.LockCurrentPosition then
			native.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
		end
	end)
	return ok and native.MouseBehavior == Enum.MouseBehavior.LockCurrentPosition
end

function inputValue.isPointerLocked(owner)
	return pointerReady and pointerOwner == owner and native.MouseBehavior == Enum.MouseBehavior.LockCurrentPosition
end

function inputValue.releasePointer(owner)
	if pointerOwner ~= owner then
		return
	end

	resetPointerMotion()
	pointerOwner = nil
	unlockPointer()
end

local function pointerEnded(input)
	return input
		and (
			input.UserInputState == Enum.UserInputState.End
			or input.UserInputState == Enum.UserInputState.Cancel
		)
end

local uiRender = "EclipseUIPointer-" .. game:GetService("HttpService"):GenerateGUID(false)

local function visible(object, root)
	local node = object
	while node do
		if node:GetAttribute("EclipseHUDHidden") then
			return false
		end

		if
			node:IsA("GuiObject") and not node.Visible
			or node:IsA("LayerCollector") and not node.Enabled
		then
			return false
		end

		if node == root then
			return root.Parent ~= nil
		end

		node = node.Parent
	end

	return false
end

function inputValue.pointerOverUI(point)
	if inputValue.pointerInWidget and inputValue.pointerInWidget() then
		return widget
	end

	point = point or native:GetMouseLocation()
	for root, regions in surfaces do
		for _, region in regions do
			if region.Parent and visible(region, root) then
				local p, s = region.AbsolutePosition, region.AbsoluteSize
				if
					point.X >= p.X
					and point.Y >= p.Y
					and point.X <= p.X + s.X
					and point.Y <= p.Y + s.Y
				then
					return root
				end
			end
		end
	end

	local ok, objects = pcall(function()
		return game:GetService("CoreGui"):GetGuiObjectsAtPosition(point.X, point.Y)
	end)
	if ok then
		for _, object in objects do
			local node = object
			local solid = false
			while node do
				if node:IsA("GuiObject") then
					solid = solid
						or node.Active
						or node:IsA("GuiButton")
						or node:IsA("TextBox")
						or node.BackgroundTransparency < 1
				end

				if surfaces[node] and solid and visible(object, node) then
					return node
				end

				node = node.Parent
			end
		end
	end

	return nil
end

function inputValue.isUIInput(input)
	return uiInputs[input] == true
end

function inputValue.isUIGestureActive()
	return uiCamera ~= nil
end

local function releaseUiCamera()
	local current = uiCamera
	if not current then
		return
	end

	uiCamera = nil

	if current.navigation then
		inputValue.releasePointer(current)
	end

	for _, c in current.connections do
		c:Disconnect()
	end

	local recovery = require("recovery")
	local owned = current.owns()
	local frame, focus = current.camera.CFrame, current.camera.Focus
	pcall(current.release)
	if owned and current.camera.Parent and workspace.CurrentCamera == current.camera then
		current.camera.CFrame = frame
		current.camera.Focus = focus
	end

end

function inputValue.cancelCameraGestures()
	releaseUiCamera()
	local navigation = require("state").BlenderNavigation
	if navigation then
		navigation.cancelCameraGestures()
	end

	if pointerOwner then
		inputValue.releasePointer(pointerOwner)
	end
end

local transformCamera
local continueTransformMovement

function inputValue.isTransformCameraActive()
	return transformCamera ~= nil
end

function inputValue.endTransformCamera(resumeNavigation)
	local current = transformCamera
	if not current then
		return
	end

	if
		resumeNavigation
		and current.looking
		and viewportFocused
		and workspace.CurrentCamera == current.camera
		and current.owns()
	then
		current.finishing = true
		return
	end

	local velocity = current.keyboardVelocity
	inputValue.endTransformLook(false)
	transformCamera = nil
	local state = require("state")
	local owned = current.owns()
	local frame, focus = current.camera.CFrame, current.camera.Focus
	if
		resumeNavigation
		and owned
		and state.BlenderNavigation
		and viewportFocused
		and not state.LoadingProject
		and not state.PresentationHidden
		and not state.CameraPoseMode
		and not (state.CameraPreview and state.CameraPreview.isFull())
	then
		state.BlenderNavigation.resumeAfterTransform(
			current.camera,
			frame,
			focus,
			velocity,
			current.keyboardSpeeds
		)
	end

	current.release()
	if owned and current.camera.Parent and workspace.CurrentCamera == current.camera then
		current.camera.CFrame = frame
		current.camera.Focus = focus
	end

end

local function transformCameraAllowed()
	local state = require("state")
	return viewportFocused
		and not state.LoadingProject
		and not state.PresentationHidden
		and not state.CameraPoseMode
		and not (state.CameraPreview and state.CameraPreview.isFull())
end

function inputValue.beginTransformCamera()
	if not alive() then
		return false
	end

	if transformCamera then
		if transformCamera.owns()
			and transformCamera.camera.CameraType == Enum.CameraType.Scriptable
			and transformCamera.camera.CFrame == transformCamera.appliedFrame then
			transformCamera.finishing = nil
			return
		end
		inputValue.endTransformCamera()
	end

	if not transformCameraAllowed() then
		return
	end

	local camera = workspace.CurrentCamera
	if not camera or not camera.Parent then
		return
	end

	local recovery = require("recovery")

	if camera.CameraType == Enum.CameraType.Scriptable and not recovery.owns(camera) then
		return
	end

	local navigation = require("state").BlenderNavigation
	local velocity, speeds
	if uiCamera and uiCamera.navigation then
		velocity, speeds = uiCamera.keyboardVelocity, uiCamera.keyboardSpeeds
	elseif navigation and navigation.movementForTransform then
		velocity, speeds = navigation.movementForTransform(camera)
	end
	local release, owns = recovery.control(camera)
	local current = {
		camera = camera,
		frame = camera.CFrame,
		focus = camera.Focus,
		appliedFrame = camera.CFrame,
		appliedFocus = camera.Focus,
		keyboardVelocity = velocity,
		keyboardSpeeds = speeds,
		release = release,
		owns = owns,
	}
	transformCamera = current

	inputValue.cancelCameraGestures()
	camera.CameraType = Enum.CameraType.Scriptable
	camera.CFrame = current.frame
	camera.Focus = current.focus
	continueTransformMovement(current)
end

local function maintainTransformCamera()
	local current = transformCamera
	if not current then
		return
	end

	local axis = require("state").Axis
	if current.finishing and not current.looking then
		inputValue.endTransformCamera(true)
		return
	end

	if
		not transformCameraAllowed()
		or not axis
		or not (current.finishing or axis:IsBlenderRotateMode() or axis:IsBlenderGrabMode() or axis:IsHoldingAxis())
		or workspace.CurrentCamera ~= current.camera
		or not current.camera.Parent
		or not current.owns()
		or current.camera.CameraType ~= Enum.CameraType.Scriptable
		or current.camera.CFrame ~= current.appliedFrame
		or not require("recovery").maintain(current.camera)
	then
		inputValue.endTransformCamera()
		return
	end

	current.camera.CameraType = Enum.CameraType.Scriptable
	current.camera.CFrame = current.frame
	current.camera.Focus = current.focus
	current.appliedFrame, current.appliedFocus = current.camera.CFrame, current.camera.Focus
end

local function applyUiCamera()
	local current = uiCamera
	if not current or current.writing then
		return
	end

	if
		workspace.CurrentCamera ~= current.camera
		or not current.camera.Parent
		or not current.owner.Parent
		or not current.owner.Enabled
	then
		releaseUiCamera()
		return
	end

	local preview = require("state").CameraPreview
	if preview and preview.isFull() then
		current.frame, current.focus = current.camera.CFrame, current.camera.Focus
		releaseUiCamera()
		return
	end

	local recovery = require("recovery")
	if not current.owns() or current.camera.CameraType ~= Enum.CameraType.Scriptable
		or current.camera.CFrame ~= current.appliedFrame
		or not recovery.maintain(current.camera) then
		releaseUiCamera()
		return
	end

	current.writing = true
	current.camera.CameraType = Enum.CameraType.Scriptable
	current.camera.CFrame = current.frame
	current.camera.Focus = current.focus
	current.appliedFrame, current.appliedFocus = current.camera.CFrame, current.camera.Focus
	current.writing = false
end

local walkKeys = {
	[Enum.KeyCode.W] = Vector3.new(0, 0, -1),
	[Enum.KeyCode.S] = Vector3.new(0, 0, 1),
	[Enum.KeyCode.A] = Vector3.new(-1, 0, 0),
	[Enum.KeyCode.D] = Vector3.new(1, 0, 0),
	[Enum.KeyCode.Q] = Vector3.new(0, -1, 0),
	[Enum.KeyCode.E] = Vector3.new(0, 1, 0),
}

local function navigationModifierDown()
	return native:IsKeyDown(Enum.KeyCode.LeftControl)
		or native:IsKeyDown(Enum.KeyCode.RightControl)
		or native:IsKeyDown(Enum.KeyCode.LeftAlt)
		or native:IsKeyDown(Enum.KeyCode.RightAlt)
		or nativeCommandDown()
end
local function navigationAllowed(owner)
	if not viewportFocused or capture or inputValue:GetFocusedTextBox() or inputValue.pointerInWidget() then
		return false
	end

	if not owner:IsA("ScreenGui") or owner:GetAttribute("EclipseConfirmationOpen") then
		return false
	end

	local region
	for _, candidate in surfaces[owner] or {} do
		if visible(candidate, owner) then
			region = candidate
			break
		end
	end

	if not region or owner:GetAttribute("EclipseRiggingViewport") then
		return false
	end

	local state = require("state")
	if state.PresentationHidden or state.LoadingProject or state.WorkspaceSelection then
		return false
	end

	if state.CameraPreview and (state.CameraPreview.isFull() or state.CameraPreview.hasFocus()) then
		return false
	end

	if state.GraphEditor and state.GraphEditor.hasFocus() then
		return false
	end

	local axis = state.Axis
	if
		axis and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
	then
		return false
	end

	for _, controller in { state.PropertyGizmo, state.CameraControls } do
		if controller and controller.isEditing() then
			return false
		end
	end

	if state.GreasePencil and state.GreasePencil.isDrawing() then
		return false
	end

	if require("motion").isMoving() then
		return false
	end

	return region
end

local function moveView(current, dt)
	local point = native:GetMouseLocation()
	local delta = current.lookDelta or Vector2.zero
	current.lookDelta = nil

	current.point = point
	if current.keyboardOnly then
		delta = Vector2.zero
	else
		inputValue.claimPointer(current)
		if not inputValue.isPointerLocked(current) then
			delta = Vector2.zero
		end
	end

	local rotation = current.frame.Rotation
	if delta.Magnitude > 0 then
		current.lookReverse = current.lookReverse
			or (if current.frame.UpVector.Y < 0 then -1 else 1)
		local frame, axis = require("localOffset").lookView(
			current.frame,
			delta,
			0.005,
			current.lookReverse,
			current.pitchAxis
		)
		rotation, current.pitchAxis = frame.Rotation, axis
	end

	local move = Vector3.zero
	if navigationModifierDown() then
		current.keyboardVelocity = nil
	else
		for key, direction in walkKeys do
			if not inputValue.isCameraKeyBlocked(key) and native:IsKeyDown(key) then
				move += direction
			end
		end
	end
	if move.Magnitude == 0 and delta.Magnitude == 0 and not current.keyboardVelocity then
		return
	end

	if move.Magnitude > 1 then
		move = move.Unit
	end

	local shifted = native:IsKeyDown(Enum.KeyCode.LeftShift)
		or native:IsKeyDown(Enum.KeyCode.RightShift)

	local speed = require("localOffset").keyboardSpeed(shifted)
		* (current.keyboardSpeeds and current.keyboardSpeeds[shifted] or 1)
	local localOffset = require("localOffset").keyboardOffset(
		current,
		move,
		speed,
		dt,
		inputValue.isCameraKeyBlocked(Enum.KeyCode.W),
		inputValue.isCameraKeyBlocked(Enum.KeyCode.Q)
	)
	local offset = rotation.RightVector * localOffset.X
		+ Vector3.yAxis * localOffset.Y
		- rotation.LookVector * localOffset.Z
	current.frame = CFrame.new(current.frame.Position + offset) * rotation
	current.focus = CFrame.new(current.frame.Position + current.frame.LookVector * current.distance)
end

local function stepNavigation(current, dt)
	if not navigationAllowed(current.owner) or not visible(current.region, current.owner) then
		releaseUiCamera()
		return
	end

	if
		pointerEnded(current.input)
		or not native:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
	then
		releaseUiCamera()
		return
	end

	moveView(current, dt)
end

local function walkingHeld()
	if navigationModifierDown() then
		return false
	end
	for key in walkKeys do
		if not inputValue.isCameraKeyBlocked(key) and native:IsKeyDown(key) then
			return true
		end
	end

	return false
end

continueTransformMovement = function(current)
	if inputValue:GetFocusedTextBox() or capture or inputValue.pointerInWidget() then
		return
	end

	local right = native:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
	if not right and not walkingHeld() then
		return
	end

	current.point = native:GetMouseLocation()
	current.distance = math.max(0.1, (current.frame.Position - current.focus.Position).Magnitude)

	current.looking, current.keyboardOnly = true, not right
	if right then
		inputValue.claimPointer(current)
	end
end

local function releaseTransformRight()
	local current = transformCamera
	if current and current.looking and walkingHeld() then
		current.keyboardOnly, current.lookInput = true, nil
		current.point = native:GetMouseLocation()
		inputValue.releasePointer(current)

		local axis = require("state").Axis
		if axis and axis.RebaseAfterCameraLook then
			axis:RebaseAfterCameraLook(current.point)
		end
	else
		inputValue.endTransformLook(true)
	end
end

function inputValue.isTransformLookActive()
	return transformCamera ~= nil and transformCamera.looking == true
end

function inputValue.isTransformPointerLookActive()
	return inputValue.isTransformLookActive() and transformCamera.keyboardOnly ~= true
end

function inputValue.endTransformLook(rebase)
	local current = transformCamera
	if not current or not current.looking then
		return
	end

	current.looking = nil
	current.lookDelta = nil
	current.keyboardOnly = nil
	current.lookInput = nil
	current.keyboardVelocity = nil
	inputValue.releasePointer(current)
	if
		rebase
		and current.camera.CFrame == current.appliedFrame
		and workspace.CurrentCamera == current.camera
		and current.camera.Parent
		and current.owns()
	then
		current.camera.CFrame, current.camera.Focus = current.frame, current.focus
		local axis = require("state").Axis
		if axis and axis.FlushBlenderRotateInput then
			axis:FlushBlenderRotateInput()
		end

		if axis and axis.RebaseAfterCameraLook then
			axis:RebaseAfterCameraLook(native:GetMouseLocation())
		end
	end
end

function inputValue.beginTransformLook(input)
	if not alive() then
		return false
	end

	local current = transformCamera
	if
		not current
		or current.looking and not current.keyboardOnly
		or not transformCameraAllowed()
		or workspace.CurrentCamera ~= current.camera
		or not current.camera.Parent
		or not current.owns()
		or inputValue:GetFocusedTextBox()
		or capture
		or inputValue.pointerInWidget()
		or inputValue.pointerOverUI()
		or pointerEnded(input)
	then
		return false
	end

	local axis = require("state").Axis
	if
		not axis
		or not (
			current.finishing
			or axis:IsHoldingAxis()
			or axis:IsBlenderGrabMode()
			or axis:IsBlenderRotateMode()
		)
	then
		return false
	end

	if axis.FlushBlenderRotateInput then
		axis:FlushBlenderRotateInput()
	end

	current.point = native:GetMouseLocation()
	current.distance = math.max(0.1, (current.frame.Position - current.focus.Position).Magnitude)
	current.lookInput, current.looking, current.keyboardOnly = input, true, false
	inputValue.claimPointer(current)
	return true
end

local function stepTransformLook(dt)
	local current = transformCamera
	if not current or not current.looking then
		return
	end

	if current.keyboardOnly then
		if not walkingHeld() then
			inputValue.endTransformLook(true)
			return
		end
	elseif
		pointerEnded(current.lookInput)
		or not native:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
	then
		releaseTransformRight()
		if not current.looking then
			return
		end
	end

	if
		not transformCameraAllowed()
		or inputValue:GetFocusedTextBox()
		or capture
		or workspace.CurrentCamera ~= current.camera
		or not current.camera.Parent
		or not current.owns()
		or current.camera.CameraType ~= Enum.CameraType.Scriptable
		or current.camera.CFrame ~= current.appliedFrame
		or not require("recovery").maintain(current.camera)
	then
		inputValue.endTransformCamera()
		return
	end

	moveView(current, dt)
end

local function beginUiPointer(input, owner)
	local button = input.UserInputType
	if
		button ~= Enum.UserInputType.MouseButton1
		and button ~= Enum.UserInputType.MouseButton2
		and button ~= Enum.UserInputType.MouseButton3
	then
		return false
	end

	if pointerEnded(input) then
		return false
	end

	unlockFrames = 0
	owner = owner or inputValue.pointerOverUI()
	if not owner then
		if uiCamera and uiCamera.ending then
			releaseUiCamera()
		end

		return false
	end

	uiInputs[input] = true

	if button == Enum.UserInputType.MouseButton1 then
		return true
	end

	local region
	if button == Enum.UserInputType.MouseButton2 then
		region = navigationAllowed(owner)
		if not region then
			return true
		end

		if uiCamera then
			releaseUiCamera()
		end
	end

	if uiCamera then
		uiCamera.buttons[button] = true
		uiCamera.ending = nil
		return true
	end

	local camera = workspace.CurrentCamera
	if not camera then
		return true
	end

	local frame, focus = camera.CFrame, camera.Focus

	local state = require("state")
	local navigation = state.BlenderNavigation
	local velocity, speeds
	if navigation and navigation.movementForTransform then
		velocity, speeds = navigation.movementForTransform(camera)
	end
	if navigation then
		navigation.stop(false, "UI pointer gesture")
	end

	if region then
		if camera.CameraType == Enum.CameraType.Scriptable then
			return true
		end

		frame, focus = camera.CFrame, camera.Focus
	end

	local release, owns = require("recovery").control(camera)
	local current = {
		camera = camera,
		owner = owner,
		keyboardVelocity = velocity,
		keyboardSpeeds = speeds,
		frame = frame,
		focus = focus,
		appliedFrame = frame,
		appliedFocus = focus,
		buttons = { [button] = true },
		connections = {},
		release = release,
		owns = owns,
	}
	if region then
		current.navigation = true
		current.region = region
		current.point = native:GetMouseLocation()
		current.input = input

		if input.GetPropertyChangedSignal then
			table.insert(
				current.connections,
				input:GetPropertyChangedSignal("UserInputState"):Connect(function()
					if uiCamera == current and pointerEnded(input) then
						releaseUiCamera()
					end
				end)
			)
		end

		current.distance = math.max(0.1, (frame.Position - focus.Position).Magnitude)
		inputValue.claimPointer(current)
	end

	uiCamera = current
	camera.CameraType = Enum.CameraType.Scriptable
	for _, property in { "CFrame", "CameraType" } do
		table.insert(
			current.connections,
			camera:GetPropertyChangedSignal(property):Connect(function()
				if uiCamera ~= current or current.writing or current.queued then
					return
				end

				if
					camera.CFrame == current.appliedFrame
					and camera.CameraType == Enum.CameraType.Scriptable
				then
					return
				end

				current.queued = true
				task.defer(function()
					current.queued = false
					if uiCamera == current then
						applyUiCamera()
					end
				end)
			end)
		)
	end

	applyUiCamera()
	return true
end

local function endUiPointer(input)
	if
		uiCamera
		and uiCamera.navigation
		and input.UserInputType == Enum.UserInputType.MouseButton2
	then
		uiInputs[input] = true
		releaseUiCamera()
		return
	end

	if uiCamera and uiCamera.buttons[input.UserInputType] then
		uiInputs[input] = true
		uiCamera.buttons[input.UserInputType] = nil
		if not next(uiCamera.buttons) then
			uiCamera.ending = 2
		end
	end
end

local function renderUiPointer(dt)
	stepTransformLook(dt)
	maintainTransformCamera()
	if uiCamera then
		if uiCamera.navigation then
			stepNavigation(uiCamera, dt)
		end

		applyUiCamera()
		if uiCamera then
			if uiCamera.ending then
				uiCamera.ending -= 1
				if uiCamera.ending <= 0 then
					releaseUiCamera()
				end
			else
				local pressed = false
				for button in uiCamera.buttons do
					pressed = pressed or native:IsMouseButtonPressed(button)
				end

				if pressed then
					uiCamera.missingSince = nil
				else
					uiCamera.missingSince = uiCamera.missingSince or os.clock()
					if os.clock() - uiCamera.missingSince > 0.3 then
						releaseUiCamera()
					end
				end
			end
		end
	end
end

game:GetService("RunService")
	:BindToRenderStep(uiRender, Enum.RenderPriority.Last.Value + 20, function(dt)
		if not alive() then
			return
		end

		local ok, err = pcall(renderUiPointer, dt)
		pointerReady = pointerOwner ~= nil and native.MouseBehavior == Enum.MouseBehavior.LockCurrentPosition
		if not ok then
			inputValue.endTransformCamera()
			releaseUiCamera()
			warn("[Eclipse] Camera navigation stopped: " .. tostring(err))
		end
	end)

local function duplicate(name, input)
	if not seen[name][input] then
		return false
	end

	if
		name ~= "InputBegan"
		or typeof(input) ~= "InputObject"
		or input.UserInputType ~= Enum.UserInputType.Keyboard
	then
		return true
	end

	local objects = keyObjects[input.KeyCode]
	return objects ~= nil and objects[input] == true
end

local dockFallbackActions = {
	"TogglePlayback", "Copy", "Paste", "PasteFlipped",
	"CopyKeyframes", "CutKeyframes", "PasteKeyframes", "DeleteKeys",
	"Undo", "UndoAlternate", "Redo", "RedoAlternate", "RedoShift",
}

local function emit(name, input, processed, owner)
	if
		name == "InputChanged"
		and input
		and input.UserInputType == Enum.UserInputType.MouseMovement
	then
		local current = transformCamera and transformCamera.looking and transformCamera
			or uiCamera and uiCamera.navigation and uiCamera
		if
			current
			and inputValue.isPointerLocked(current)
			and not current.keyboardOnly
			and not seen.InputChanged[input]
		then
			current.lookDelta = (current.lookDelta or Vector2.zero)
				+ Vector2.new(input.Delta.X, input.Delta.Y)
					* math.max(0, native.MouseDeltaSensitivity)
		end
	end
	if not alive() then
		return false
	end

	if name == "InputBegan" and input then
		if pointerEnded(input) then
			if input.UserInputType == Enum.UserInputType.Keyboard
				and input.UserInputState == Enum.UserInputState.End
				and not seen.InputBegan[input] and not seen.InputEnded[input]
				and not capture and not captured[input.KeyCode]
				and inputValue.ownsClipboard()
			then
				local shortcuts = require("shortcuts")
				for _, action in dockFallbackActions do
					if action ~= "TogglePlayback" and action ~= "DeleteKeys" and action ~= "CutKeyframes"
						and shortcuts.matches(action, input)
					then
						seen.InputBegan[input] = true
						events.InputBegan:Fire(input, processed)
						break
					end
				end
			end
			return
		end

		if input.UserInputType == Enum.UserInputType.Keyboard then
			if not owner and not inputValue.isWindowFocused() then
				return
			end
			local recovered = recoveredDockKeys[input.KeyCode]
			if recovered and not pointerEnded(recovered) then
				return
			end
			recoveredDockKeys[input.KeyCode] = nil
		else
			viewportFocused = true
		end
	end

	if input then
		if duplicate(name, input) then
			return
		end

		seen[name][input] = true
	end

	if input and clipboardOwner and not (owner or inputValue.pointerOverUI()) then
		local kind = input.UserInputType
		if
			kind == Enum.UserInputType.MouseButton1
			or kind == Enum.UserInputType.MouseButton2
			or kind == Enum.UserInputType.MouseButton3
			or kind == Enum.UserInputType.MouseWheel
			or kind == Enum.UserInputType.MouseMovement
		then
			inputValue.releaseClipboard(true)
		end
	end

	if name == "InputBegan" then
		seen.InputEnded[input] = nil
		uiInputs[input] = nil
		capturedInputs[input] = nil
		if
			input.UserInputType == Enum.UserInputType.MouseButton2
			and inputValue.beginTransformLook(input)
		then
			return
		end

		if
			input.UserInputType == Enum.UserInputType.Keyboard
			and commandKeys[input.KeyCode]
			and (
				clipboardOwner
				or owner
				or inputValue.pointerOverUI()
				or require("ui").isAnimatorActive()
			)
		then
			inputValue.focusClipboard()
		end

		beginUiPointer(input, owner)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			local surface = owner or inputValue.pointerOverUI()
			if surface or require("ui").isAnimatorActive() then
				clipboardOwner = true
			else
				inputValue.releaseClipboard()
			end
		end
	elseif name == "InputEnded" then
		dockPresses[input] = nil
		seen.InputBegan[input] = nil
		if
			input.UserInputType == Enum.UserInputType.MouseButton2
			and inputValue.isTransformLookActive()
		then
			releaseTransformRight()
			return
		end

		endUiPointer(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			task.delay(0, armClipboard)
		end
	elseif name == "WindowFocusReleased" then
		samplingDock = false
		table.clear(recoveredDockKeys)
		inputValue.releaseClipboard()
		inputValue.endTransformCamera()
		releaseUiCamera()
		table.clear(uiInputs)
		table.clear(capturedInputs)
		for _, inputs in seen do
			table.clear(inputs)
		end
	end

	if name == "InputBegan" or name == "InputEnded" then
		reconcileModifiers(input)
	end

	if name == "WindowFocusReleased" then
		for key in keyReleases do
			clearKey(key)
		end

		table.clear(held)
		table.clear(captured)
	elseif input.UserInputType == Enum.UserInputType.Keyboard then
		keyRevision[input.KeyCode] = (keyRevision[input.KeyCode] or 0) + 1
		if name == "InputBegan" then
			held[input.KeyCode] = true
			if typeof(input) == "InputObject" then
				local key = input.KeyCode
				keyObjects[key] = keyObjects[key] or {}
				keyObjects[key][input] = true
				keyReleases[key] = keyReleases[key] or {}
				if not keyReleases[key][input] then
					keyReleases[key][input] = input
						:GetPropertyChangedSignal("UserInputState")
						:Connect(function()
							if
								input.UserInputState == Enum.UserInputState.End
								or input.UserInputState == Enum.UserInputState.Cancel
							then
								emit("InputEnded", input, false)
							end
						end)
				end
			end
		elseif name == "InputEnded" then
			clearKey(input.KeyCode)
		end
	end

	if input and input.UserInputType == Enum.UserInputType.Keyboard
		and transformCamera and not transformCamera.looking and transformCameraAllowed()
		and (
			name == "InputBegan" and walkKeys[input.KeyCode]
				and not inputValue.isCameraKeyBlocked(input.KeyCode)
			or name == "InputEnded" and modifierGroupOf[input.KeyCode]
		)
	then
		continueTransformMovement(transformCamera)
	end
	if inputValue.isTransformLookActive() and input then
		if
			input.UserInputType == Enum.UserInputType.MouseMovement
			and inputValue.isTransformPointerLookActive()
		then
			return
		end

		if input.UserInputType == Enum.UserInputType.Keyboard then
			if input.KeyCode == Enum.KeyCode.Escape and name == "InputBegan" then
				inputValue.endTransformLook(true)
			elseif
				walkKeys[input.KeyCode] and not navigationModifierDown()
				or input.KeyCode == Enum.KeyCode.LeftShift
				or input.KeyCode == Enum.KeyCode.RightShift
			then
				return
			end
		end
	end

	if name ~= "WindowFocusReleased" and input.UserInputType == Enum.UserInputType.Keyboard then
		if name == "InputBegan" and capture then
			captured[input.KeyCode] = true
			capturedInputs[input] = true
			capture(input)
			return
		elseif captured[input.KeyCode] then
			if name == "InputEnded" then
				captured[input.KeyCode] = nil
			end

			return
		end
	end

	if
		uiCamera
		and uiCamera.navigation
		and input
		and input.UserInputType == Enum.UserInputType.Keyboard
	then
		if input.KeyCode == Enum.KeyCode.Escape then
			releaseUiCamera()
			return
		end

		if
			walkKeys[input.KeyCode] and not inputValue.isCameraKeyBlocked(input.KeyCode)
			or input.KeyCode == Enum.KeyCode.LeftShift
			or input.KeyCode == Enum.KeyCode.RightShift
		then
			return
		end
	end

	if
		input
		and input.UserInputType == Enum.UserInputType.Keyboard
		and not inputValue:GetFocusedTextBox()
	then
		if
			widget and widget.Enabled and focused
			or clipboardFocus and focusSink and focusSink:IsFocused()
		then
			processed = false
		end
	end

	if input and uiInputs[input] then
		events[name]:Fire(input, true)
	else
		events[name]:Fire(input, processed)
	end
end

local function pollDockKeys()
	if not widget or not widget.Enabled
		or not (focused or viewportFocused and inputValue.pointerInWidget())
		or capture or inputValue:GetFocusedTextBox() or not clipboardActive()
	then
		samplingDock = false
		return
	end

	dockSamples, previousDockSamples = previousDockSamples, dockSamples
	table.clear(dockSamples)
	for _, input in native:GetKeysPressed() do
		local key = input.KeyCode
		dockSamples[key] = input
		if samplingDock and not previousDockSamples[key] and not held[key]
			and not pointerEnded(input) and not duplicate("InputBegan", input)
		then
			local shortcuts = require("shortcuts")
			for _, action in dockFallbackActions do
				if shortcuts.matches(action, input) then
					emit("InputBegan", input, false, widget)
					recoveredDockKeys[key] = input
					break
				end
			end
		end
	end
	for key, input in recoveredDockKeys do
		if not dockSamples[key] then
			recoveredDockKeys[key] = nil
			if keyObjects[key] and keyObjects[key][input] then
				emit("InputEnded", input, false, widget)
			end
		end
	end
	samplingDock = true
end

for _, name in { "InputBegan", "InputChanged", "InputEnded", "WindowFocusReleased" } do
	local event = Instance.new("BindableEvent")
	events[name] = event
	inputValue[name] = event.Event
	seen[name] = setmetatable({}, { __mode = "k" })
	table.insert(
		nativeConnections,
		native[name]:Connect(function(...)
			if not alive() then
				return
			end

			if name == "WindowFocusReleased" then
				viewportFocused = false
				task.defer(function()
					if alive() and not inputValue.isWindowFocused() then
						emit(name)
					end
				end)
				return
			end

			local input = ...
			if name == "InputBegan" and typeof(input) == "InputObject" then
				local kind = input.UserInputType
				if
					kind == Enum.UserInputType.MouseButton1
					or kind == Enum.UserInputType.MouseButton2
					or kind == Enum.UserInputType.MouseButton3
				then
					viewportPressAt = os.clock()
				end
			end
			if over and name ~= "InputEnded" and typeof(input) == "InputObject" then
				local kind = input.UserInputType
				if
					kind == Enum.UserInputType.MouseMovement
					or kind == Enum.UserInputType.MouseButton1
					or kind == Enum.UserInputType.MouseButton2
					or kind == Enum.UserInputType.MouseButton3
					or kind == Enum.UserInputType.MouseWheel
				then
					over = false
				end
			end
			emit(name, ...)
		end)
	)
end

table.insert(
	nativeConnections,
	native.WindowFocused:Connect(function()
		if not alive() then
			return
		end

		viewportFocused = true
		focused, over, textBox = false, false, nil
		table.clear(dockPresses)
		table.clear(pressed)
	end)
)

table.insert(
	nativeConnections,
	frameProbeConnect("userInputService:2830", game:GetService("RunService").Heartbeat, function()
		if not alive() then
			return
		end

		if (clipboardOwner or clipboardFocus) and not clipboardActive() then
			inputValue.releaseClipboard()
		elseif clipboardFocus and not inputValue.isDockKeyboardFocused() and not inputValue.pointerOverUI() then
			inputValue.releaseClipboard(true)
		else
			armClipboard(true)
		end
		if maintainDockKeyboard then
			maintainDockKeyboard()
		end
		pollDockKeys()
		table.clear(seen.InputChanged)

		if uiCamera and uiCamera.navigation then
			local current = uiCamera
			local ok, active = pcall(function()
				return viewportFocused
					and not pointerEnded(current.input)
					and native:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
					and workspace.CurrentCamera == current.camera
					and current.camera.Parent
					and visible(current.region, current.owner)
			end)
			if not ok or not active then
				releaseUiCamera()
			end
		end
	end)
)

function inputValue.inWidget()
	return widget ~= nil and widget.Enabled and (focused or over)
end

function inputValue.isWindowFocused()
	return viewportFocused or inputValue.isDockKeyboardFocused()
end

function inputValue.isDockKeyboardFocused()
	return widget ~= nil and widget.Enabled and focused == true
end

function inputValue.pointerInWidget()
	if not widget or not widget.Enabled or not over then
		return false
	end

	local point, size = widget:GetRelativeMousePosition(), widget.AbsoluteSize
	return point.X >= 0 and point.Y >= 0 and point.X < size.X and point.Y < size.Y
end

function inputValue:GetViewportMouseLocation()
	if not viewportFocused or inputValue.pointerInWidget() then
		return nil
	end

	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end

	local point, size = native:GetMouseLocation(), camera.ViewportSize
	if point.X < 0 or point.Y < 0 or point.X >= size.X or point.Y >= size.Y then
		return nil
	end

	return point
end

function inputValue.isGuiPointCompatible(gui)
	local dock = gui and gui:FindFirstAncestorWhichIsA("DockWidgetPluginGui")
	if dock then
		return (dock == widget and inputValue.pointerInWidget())
			or (surfaces[dock] ~= nil and dock.Enabled)
	end

	return not inputValue.pointerInWidget()
end

local function widgetPointerHeld()
	for _, input in pressed do
		if
			(
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.MouseButton2
				or input.UserInputType == Enum.UserInputType.MouseButton3
			) and not pointerEnded(input)
		then
			return true
		end
	end

	return false
end

function inputValue:GetMouseLocation()
	if widget and widget.Enabled and (over or widgetPointerHeld()) then
		return widget:GetRelativeMousePosition()
	end

	return native:GetMouseLocation()
end

function inputValue:GetPointerPosition(input)
	if
		widget
		and widget.Enabled
		and (dockPresses[input] == widget or over or widgetPointerHeld())
	then
		return widget:GetRelativeMousePosition()
	end
	return Vector2.new(input.Position.X, input.Position.Y)
end

function inputValue.isPointerHeld()
	return widgetPointerHeld() or native:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
end

function inputValue.trackGuiPress(input, gui)
	local dock = gui and gui:FindFirstAncestorWhichIsA("DockWidgetPluginGui")
	if dock ~= widget or not widget or not widget.Enabled or pointerEnded(input) then
		return
	end

	local kind = input.UserInputType
	if
		kind ~= Enum.UserInputType.MouseButton1
		and kind ~= Enum.UserInputType.MouseButton2
		and kind ~= Enum.UserInputType.MouseButton3
	then
		return
	end

	dockPresses[input] = widget
	focused, viewportFocused = true, true
	local point, size = widget:GetRelativeMousePosition(), widget.AbsoluteSize
	over = point.X >= 0 and point.Y >= 0 and point.X < size.X and point.Y < size.Y
	pressed[tostring(kind) .. tostring(input.KeyCode)] = input
end

function inputValue.isTimelinePress(input, container)
	if not container or not container.Parent then
		return false
	end

	if require("motion").isMoving() then
		return false
	end

	local dock = container:FindFirstAncestorWhichIsA("DockWidgetPluginGui")
	if dock then
		return dock == widget and dockPresses[input] == dock and inputValue.pointerInWidget()
	end

	local point = input.Position
	local root = container:FindFirstAncestorWhichIsA("ScreenGui")
	local ok, objects = pcall(function()
		return game:GetService("CoreGui"):GetGuiObjectsAtPosition(point.X, point.Y)
	end)
	if ok then
		for _, object in objects do
			if object:IsDescendantOf(container) or object == container then
				return true
			end

			if object.Active or object:IsA("GuiButton") or object:IsA("TextBox") then
				local gui = object:FindFirstAncestorWhichIsA("ScreenGui")
				if
					gui
					and (
						gui == root
						or gui:GetAttribute("EclipseOwnedUI")
						or gui:GetAttribute("EclipseInstance")
					)
				then
					return false
				end
			end
		end
	end

	return true
end

function inputValue:GetFocusedTextBox()
	local box = native:GetFocusedTextBox()
	if box and box ~= focusSink then
		return box
	end
	if inputValue.inWidget() and textBox and textBox ~= focusSink and textBox:IsFocused() then
		return textBox
	end
	return nil
end

function inputValue:IsKeyDown(key)
	local objects = keyObjects[key]
	if objects then
		for object in objects do
			if
				object.UserInputState == Enum.UserInputState.End
				or object.UserInputState == Enum.UserInputState.Cancel
			then
				clearKey(key)
				break
			end
		end
	end

	return held[key] == true or viewportFocused and not inputValue.isDockKeyboardFocused() and native:IsKeyDown(key)
end

local function returnFocus(keep, viewport)
	local docked = not viewport and widget and widget.Enabled and focused
	keep = docked or keep
	local host = docked and widget or game:GetService("CoreGui")
	if not focusSink or not focusSink.Parent or focusSink.Parent.Parent ~= host then
		if focusSink and focusSink.Parent then
			focusSink.Parent:Destroy()
		end

		local gui = Instance.new(docked and "Frame" or "ScreenGui")
		gui.Name = "EclipseFocusSink"
		if docked then
			gui.Size = UDim2.fromOffset(1, 1)
			gui.BackgroundTransparency = 1
		else
			gui.ResetOnSpawn = false
			gui.DisplayOrder = -1000
		end
		gui.Archivable = false
		local box = Instance.new("TextBox")
		box.Name = "Sink"
		box.Size = UDim2.fromOffset(1, 1)
		box.BackgroundTransparency = 1
		box.TextTransparency = 1
		box.Text = docked and "  " or ""
		box.ClearTextOnFocus = false
		local sentinel = docked and "  " or ""
		local resetting = false
		local function resetCaret()
			resetting = true
			box.Text = sentinel
			box.SelectionStart = -1
			box.CursorPosition = #sentinel + 1
			resetting = false
		end
		box.Focused:Connect(function()
			resetting = true
			task.defer(function()
				if box.Parent then
					resetCaret()
				end
			end)
		end)
		box:GetPropertyChangedSignal("Text"):Connect(function()
			if not resetting and box.Text ~= sentinel then
				resetCaret()
			end
		end)

		local function selected()
			if resetting or not docked or not box:IsFocused() then
				return
			end
			local a, b = box.SelectionStart, box.CursorPosition
			if math.min(a, b) == 1 and math.max(a, b) == #sentinel + 1 then
				resetCaret()
				if alive() and clipboardFocus then
					selectAllRequest:Fire()
				end
			end
		end
		box:GetPropertyChangedSignal("SelectionStart"):Connect(selected)
		box:GetPropertyChangedSignal("CursorPosition"):Connect(selected)
		for _, name in { "InputBegan", "InputChanged", "InputEnded" } do
			box[name]:Connect(function(input)
				if alive() and input.UserInputType == Enum.UserInputType.Keyboard then
					emit(name, input, false)
				end
			end)
		end
		box.Parent = gui
		gui.Parent = host
		focusSink = box
	end

	local box = focusSink
	clipboardFocus = keep == true
	if pcall(function()
		box:CaptureFocus()
	end) then
		if viewport then
			focused, over, textBox = false, false, nil
		end

		if not keep then
			task.defer(function()
				if not clipboardFocus and box.Parent and box:IsFocused() then
					box:ReleaseFocus()
				end
			end)
		end
	end
end

local function clipboardModifierDown()
	for key in commandKeys do
		if inputValue:IsKeyDown(key) then
			return true
		end
	end
	return false
end

maintainDockKeyboard = function()
	if
		not alive()
		or not widget
		or not widget.Enabled
		or not focused
		or not clipboardActive()
		or inputValue:GetFocusedTextBox()
		or inputValue.isPointerHeld()
		or uiCamera
		or transformCamera
	then
		return
	end
	if not focusSink or not focusSink.Parent or not focusSink:IsFocused() then
		for object in dockTextBoxes do
			if object ~= focusSink and object:IsDescendantOf(widget) and object:IsFocused() then
				textBox = object
				return
			end
		end
		returnFocus(true)
	end
end

function inputValue.focusClipboard()

	if
		not alive()
		or not inputValue.isWindowFocused()
		or capture
		or inputValue:GetFocusedTextBox()
		or not clipboardActive()
	then
		return false
	end
	returnFocus(true)
	local focused = focusSink ~= nil and focusSink:IsFocused()
	clipboardOwner = clipboardOwner or focused
	return focused
end

function inputValue.ownsClipboard()
	return alive()
		and inputValue.isWindowFocused()
		and not capture
		and not inputValue:GetFocusedTextBox()
		and clipboardActive()
end

function inputValue.releaseClipboard(keepOwner)
	if keepOwner and clipboardOwner and clipboardModifierDown() then
		return
	end
	clipboardFocus = false
	if not keepOwner then
		clipboardOwner = false
	end
	if focusSink and focusSink.Parent and focusSink:IsFocused() then
		focusSink:ReleaseFocus()
	end
end

armClipboard = function(held)
	if
		not alive()
		or held and not clipboardModifierDown()
		or not inputValue.isWindowFocused()
		or capture
		or clipboardFocus and focusSink and focusSink.Parent and focusSink:IsFocused()
		or inputValue.isPointerHeld()
		or inputValue:GetFocusedTextBox()
		or not clipboardActive()
	then
		return
	end

	local state = require("state")
	if state.isTimelineSuppressed() then
		return
	end

	local surface = inputValue.pointerOverUI()
	if surface == widget then
		if not surface or not focused then
			return
		end
	elseif surface ~= require("ui").EclipseGUI then
		return
	end

	clipboardOwner = true
	returnFocus(true)
end

function inputValue.focusEditor()
	if not alive() then
		return false
	end

	if inputValue:GetFocusedTextBox() or capture then
		return false
	end

	returnFocus()
	return true
end

function inputValue.detach()
	inputValue.endTransformCamera()
	samplingDock = false
	table.clear(recoveredDockKeys)
	for key in keyReleases do
		clearKey(key)
	end

	if focusSink and focusSink.Parent then
		focusSink.Parent:Destroy()
	end

	focusSink = nil
	clipboardFocus, clipboardOwner = false, false
	if uiCamera and uiCamera.owner == widget then
		releaseUiCamera()
	end

	for _, connection in connections do
		connection:Disconnect()
	end

	table.clear(connections)
	table.clear(held)
	table.clear(pressed)
	table.clear(dockPresses)
	table.clear(dockTextBoxes)
	widget, focused, over, textBox = nil, false, false, nil
end

function inputValue.attach(target)
	if not alive() then
		return false
	end

	inputValue.detach()
	widget = target
	local prunedAt = 2048

	local function connect(signal, callback)
		if #connections > prunedAt then
			local live = {}
			for _, connection in connections do
				if connection.Connected then
					table.insert(live, connection)
				end
			end

			connections = live
			prunedAt = math.max(2048, #live * 2)
		end

		table.insert(
			connections,
			signal:Connect(function(...)
				if alive() then
					callback(...)
				end
			end)
		)
	end

	local function release()
		table.clear(dockPresses)
		focused, over, textBox = false, false, nil
		viewportFocused = os.clock() - viewportPressAt < viewportPressWindow
		clearModifiers()
		task.defer(function()
			if alive() and not focused and os.clock() - viewportPressAt < viewportPressWindow then
				viewportFocused = true
			end
		end)

		local pending = table.clone(pressed)
		table.clear(pressed)
		for _, input in pending do
			if input.UserInputType == Enum.UserInputType.Keyboard then
				clearKey(input.KeyCode)
			end

			emit("InputEnded", input, true, widget)
		end

		emit("WindowFocusReleased")
	end

	connect(widget.WindowFocused, function()
		focused = true
		viewportFocused = false
		task.defer(function()
			if alive() and widget == target then
				maintainDockKeyboard()
			end
		end)
	end)
	connect(widget.WindowFocusReleased, release)
	connect(widget:GetPropertyChangedSignal("Enabled"), function()
		if not widget.Enabled then
			release()
		end
	end)

	local function forward(name, input)
		if not widget or not widget.Enabled then
			return
		end

		local kind = input.UserInputType
		if
			name ~= "InputEnded"
			and (
				kind == Enum.UserInputType.MouseMovement
				or kind == Enum.UserInputType.MouseButton1
				or kind == Enum.UserInputType.MouseButton2
				or kind == Enum.UserInputType.MouseButton3
				or kind == Enum.UserInputType.MouseWheel
			)
		then
			local point, size = widget:GetRelativeMousePosition(), widget.AbsoluteSize
			over = point.X >= 0 and point.Y >= 0 and point.X < size.X and point.Y < size.Y
		end

		if name == "InputBegan" then
			dockPresses[input] = widget
			focused = true
			pressed[tostring(input.UserInputType) .. tostring(input.KeyCode)] = input
			if input.KeyCode ~= Enum.KeyCode.Unknown then
				held[input.KeyCode] = true
			end
		elseif name == "InputEnded" then
			held[input.KeyCode] = nil
			pressed[tostring(input.UserInputType) .. tostring(input.KeyCode)] = nil
		end

		emit(name, input, textBox ~= nil and textBox ~= focusSink, widget)
	end

	local watched = {}
	local pruneAt = 256

	local function watch(object)
		if not object:IsA("GuiObject") or watched[object] then
			return
		end

		if #connections > pruneAt then
			local live = {}
			for _, connection in connections do
				if connection.Connected then
					table.insert(live, connection)
				end
			end

			connections = live
			pruneAt = math.max(256, #live * 2)
		end

		local owned = {}

		local function own(signal, callback)
			local connection = signal:Connect(function(...)
				if alive() then
					callback(...)
				end
			end)
			table.insert(owned, connection)
			table.insert(connections, connection)
		end

		watched[object] = owned
		if object.Name == "Frame" and object.Parent == target then
			own(object.MouseEnter, function()
				over = true
			end)
			own(object.MouseLeave, function()
				over = false
			end)
		end
		for _, name in { "InputBegan", "InputChanged", "InputEnded" } do
			own(object[name], function(input)
				forward(name, input)
			end)
		end

		if object:IsA("TextBox") then
			dockTextBoxes[object] = true
			if object:IsFocused() then
				textBox = object
			end
			own(object.Focused, function()
				textBox = object
			end)
			own(object.FocusLost, function()
				if textBox == object then
					textBox = nil
				end
			end)
		end

		local function removed()
			if object:IsDescendantOf(target) then
				return
			end

			if textBox == object then
				textBox = nil
			end

			for _, connection in owned do
				connection:Disconnect()
			end

			dockTextBoxes[object] = nil
			watched[object] = nil
		end

		own(object.AncestryChanged, removed)
	end

	for _, object in widget:GetDescendants() do
		watch(object)
	end

	connect(widget.DescendantAdded, watch)

end

function inputValue.attachSurface(root, regions)
	if not alive() then
		return false
	end

	if surfaces[root] then return true end
	surfaces[root] = regions or {}
	local owned, watched = {}, {}

	local function connect(signal, callback)
		local c = signal:Connect(function(...)
			if alive() then
				callback(...)
			end
		end)
		owned[c], nativeConnections[c] = true, c
		return c
	end

	local function unwatch(object)
		local links = watched[object]
		if not links then
			return
		end

		watched[object] = nil
		for _, c in links do
			c:Disconnect()
			owned[c], nativeConnections[c] = nil, nil
		end
	end

	local function watch(object)
		if not object:IsA("GuiObject") or watched[object] or not object:IsDescendantOf(root) then
			return
		end

		if object.Parent ~= root and not object.Active and not object:IsA("GuiButton") then
			return
		end

		local links = {}
		watched[object] = links
		for _, name in { "InputBegan", "InputChanged", "InputEnded" } do
			table.insert(
				links,
				connect(object[name], function(input)
					if
						root.Enabled
						and root.Parent
						and object:IsDescendantOf(root)
						and not inputValue.pointerInWidget()
					then
						local owner
						if name == "InputBegan" then
							owner = (
								object.Active
								or object:IsA("GuiButton")
								or object.BackgroundTransparency < 1
							)
									and visible(object, root)
									and root
								or inputValue.pointerOverUI()
						end

						emit(name, input, inputValue:GetFocusedTextBox() ~= nil, owner)
					end
				end)
			)
		end
	end

	for _, object in root:GetDescendants() do
		watch(object)
	end

	connect(root.DescendantAdded, watch)
	connect(root.DescendantRemoving, unwatch)
	connect(root.Destroying, function()
		surfaces[root] = nil
		if uiCamera and uiCamera.owner == root then
			releaseUiCamera()
		end

		for c in owned do
			c:Disconnect()
			nativeConnections[c] = nil
		end

		table.clear(owned)
		table.clear(watched)
	end)
end

function inputValue.mouse(original)
	if not alive() then
		return false
	end

	table.insert(
		nativeConnections,
		original.Button2Up:Connect(function()
			if not alive() then
				return
			end

			if uiCamera and uiCamera.navigation then
				releaseUiCamera()
			end
		end)
	)
	local numeric = {
		["0"] = "Zero",
		["1"] = "One",
		["2"] = "Two",
		["3"] = "Three",
		["4"] = "Four",
		["5"] = "Five",
		["6"] = "Six",
		["7"] = "Seven",
		["8"] = "Eight",
		["9"] = "Nine",
	}
	local punctuation = {
		[","] = "Comma",
		["."] = "Period",
		["/"] = "Slash",
		[";"] = "Semicolon",
		["'"] = "Quote",
		["["] = "LeftBracket",
		["]"] = "RightBracket",
		["\\"] = "BackSlash",
		["-"] = "Minus",
		["="] = "Equals",
		["`"] = "Backquote",
		["<"] = "Comma",
		[">"] = "Period",
		["?"] = "Slash",
		[":"] = "Semicolon",
		['"'] = "Quote",
		["{"] = "LeftBracket",
		["}"] = "RightBracket",
		["|"] = "BackSlash",
		["_"] = "Minus",
		["+"] = "Equals",
		["~"] = "Backquote",
	}

	local function keyFor(value)
		if type(value) ~= "string" or #value ~= 1 then
			return
		end

		local name = numeric[value] or punctuation[value] or value:upper()
		local ok, code = pcall(function()
			return Enum.KeyCode[name]
		end)
		return ok and code or nil
	end

	table.insert(
		nativeConnections,
		original.KeyDown:Connect(function(value)
			if not alive() then
				return
			end

			local code = keyFor(value)
			if
				not code
				or not native:IsKeyDown(code)
				or nativeCommandDown()
				or inputValue:IsKeyDown(code) and held[code]
			then
				return
			end

			local revision = keyRevision[code]
			task.defer(function()
				if
					alive()
					and keyRevision[code] == revision
					and native:IsKeyDown(code)
					and not nativeCommandDown()
					and not held[code]
					and (capture or not inputValue:GetFocusedTextBox())
				then
					local input = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = code }
					emit("InputBegan", input, false)
					if numeric[value] and not native:IsKeyDown(code) then
						emit("InputEnded", input, false)
					end
				end
			end)
		end)
	)
	table.insert(
		nativeConnections,
		original.KeyUp:Connect(function(value)
			if not alive() then
				return
			end

			local code = keyFor(value)
			if code and held[code] then
				emit(
					"InputEnded",
					{ UserInputType = Enum.UserInputType.Keyboard, KeyCode = code },
					false
				)
			end
		end)
	)
	local move = Instance.new("BindableEvent")
	table.insert(mouseEvents, move)
	table.insert(
		nativeConnections,
		original.Move:Connect(function()
			if not alive() then
				return
			end

			move:Fire()
		end)
	)
	table.insert(
		nativeConnections,
		inputValue.InputChanged:Connect(function(input)
			if not alive() then
				return
			end

			if inputValue.inWidget() and input.UserInputType == Enum.UserInputType.MouseMovement then
				move:Fire()
			end
		end)
	)
	return setmetatable({ Move = move.Event }, {
		__index = function(_, key)
			if key == "x" or key == "X" then
				return inputValue:GetMouseLocation().X
			end

			if key == "y" or key == "Y" then
				return inputValue:GetMouseLocation().Y
			end

			return original[key]
		end,
	})
end

function inputValue.destroy()
	if destroyed then
		return
	end

	destroyed = true
	if pointerOwner then
		inputValue.releasePointer(pointerOwner)
	end
	for _, connection in nativeConnections do
		connection:Disconnect()
	end

	table.clear(nativeConnections)
	for _, connection in connections do
		connection:Disconnect()
	end

	table.clear(connections)
	for key in keyReleases do
		clearKey(key)
	end

	game:GetService("RunService"):UnbindFromRenderStep(uiRender)
	pcall(inputValue.detach)
	pcall(releaseUiCamera)
	if focusSink and focusSink.Parent then
		focusSink.Parent:Destroy()
	end

	focusSink = nil
	clipboardFocus, clipboardOwner = false, false
	table.clear(dockTextBoxes)
	widget, focused, over, textBox = nil, false, false, nil
	capture = nil
	viewportFocused = false
	table.clear(held)
	table.clear(pressed)
	table.clear(captured)
	table.clear(uiInputs)
	table.clear(capturedInputs)
	table.clear(surfaces)
	for _, event in events do
		event:Destroy()
	end

	for _, event in mouseEvents do
		event:Destroy()
	end

	table.clear(mouseEvents)
end

if owner then
	table.insert(nativeConnections, owner.Destroying:Connect(inputValue.destroy))
end

return setmetatable(inputValue, {
	__index = function(_, key)
		local value = native[key]
		if typeof(value) == "function" then
			return function(_, ...)
				return value(native, ...)
			end
		end

		return value
	end,
})
