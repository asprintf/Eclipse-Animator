-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)

local inputService = game:GetService("UserInputService")

local run = game:GetService("RunService")

local core = game:GetService("CoreGui")

local preferences = require("preferences")

local editorInput = require("userInputService")

local mathModule = require("localOffset")

local focusModule = require("focus")

local cursorModule = require("cursor")

local origin = require("origin")

local navigation = {}

local recovery = require("recovery")

local refs, drag, parked, layer, cursor, pluginMouse, anchor

local gizmo, gizmoDrag, projection, axisTween

local connections = {}

local unsubscribe

local idle = {}

local nativeMotion = {}

local nativeSpeeds = {}

local inactiveSince

local nativeRight = false

local pointerInput

local yieldNative

local allowed



local function arrowHeld()

	return inputService:IsKeyDown(Enum.KeyCode.Left)

		or inputService:IsKeyDown(Enum.KeyCode.Right)

		or inputService:IsKeyDown(Enum.KeyCode.Up)

		or inputService:IsKeyDown(Enum.KeyCode.Down)

end



local function movementHeld()

	for _, key in

		{

			Enum.KeyCode.W,

			Enum.KeyCode.A,

			Enum.KeyCode.S,

			Enum.KeyCode.D,

			Enum.KeyCode.Q,

			Enum.KeyCode.E,

		}

	do

		if inputService:IsKeyDown(key) then

			return true

		end

	end

	return false

end



local function keyboardCoasting()

	local current = drag or parked

	return current

		and current.keyboardOnly

		and current.keyboardVelocity

		and current.keyboardVelocity.Magnitude > 0.01

end



local function keyboardFiltering()

	local current = drag or parked

	return current and current.keyboardGuard and movementHeld()

		or keyboardCoasting()

		or arrowHeld()

		or preferences.get("DisableCameraWASD") == true

		or preferences.get("DisableCameraQE") == true

end



local directions = {

	W = Vector3.new(0, 0, -1),

	S = Vector3.new(0, 0, 1),

	A = Vector3.new(-1, 0, 0),

	D = Vector3.new(1, 0, 0),

	Q = Vector3.new(0, -1, 0),

	E = Vector3.new(0, 1, 0),

}



local function blocked(key)

	return editorInput.isCameraKeyBlocked and editorInput.isCameraKeyBlocked(key)

end



local function keyDown(key)

	return inputService:IsKeyDown(key)

end



local function commandModifier()

	for _, key in

		{

			Enum.KeyCode.LeftControl,

			Enum.KeyCode.RightControl,

			Enum.KeyCode.LeftAlt,

			Enum.KeyCode.RightAlt,

			Enum.KeyCode.LeftMeta,

			Enum.KeyCode.RightMeta,

			Enum.KeyCode.LeftSuper,

			Enum.KeyCode.RightSuper,

		}

	do

		if inputService:IsKeyDown(key) then

			return true

		end

	end



	return false

end



local render = "EclipseBlenderNavigation-" .. game:GetService("HttpService"):GenerateGUID(false)



local function needsKeyboardGuard()

	if refs and refs.State.GreasePencil and refs.State.GreasePencil.isStrokeActive() then

		return false

	end



	if

		keyboardCoasting()

		and not movementHeld()

		and allowed()

		and not commandModifier()

		and not editorInput.isCapturingKeys()

	then

		return true

	end



	if arrowHeld() then

		return true

	end



	local current = drag or parked

	if movementHeld() and current and current.keyboardGuard then

		return true

	end



	local ioHeld = inputService:IsKeyDown(Enum.KeyCode.I) or inputService:IsKeyDown(Enum.KeyCode.O)

	if ioHeld then

		return false

	end



	for _, key in

		{

			Enum.KeyCode.W,

			Enum.KeyCode.A,

			Enum.KeyCode.S,

			Enum.KeyCode.D,

			Enum.KeyCode.Q,

			Enum.KeyCode.E,

		}

	do

		if inputService:IsKeyDown(key) and blocked(key) then

			return true

		end

	end

	return false

end



local function nativeHeld()

	return not (drag and drag.fly and not drag.yieldOnRelease)

		and not needsKeyboardGuard()

		and (

			nativeRight

			or inputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)

		)

end



local function walking()

	if inputService:GetFocusedTextBox() or editorInput.pointerInWidget() then

		return false

	end



	for _, key in

		{

			Enum.KeyCode.W,

			Enum.KeyCode.A,

			Enum.KeyCode.S,

			Enum.KeyCode.D,

			Enum.KeyCode.Q,

			Enum.KeyCode.E,

		}

	do

		if inputService:IsKeyDown(key) then

			return true

		end

	end



	return false

end



local function sampleNativeMovement(dt)

	dt = math.max(dt or 0, 0)

	nativeMotion.age = (nativeMotion.age or 0) + dt

	local camera = workspace.CurrentCamera

	if not camera or camera ~= nativeMotion.camera then

		nativeMotion = { camera = camera }

		nativeSpeeds = {}

	end

	if dt > 0.1 then

		nativeMotion.frame = nil

		return

	end

	if not camera or camera.CameraType == Enum.CameraType.Scriptable or drag or parked

		or not allowed(true) or commandModifier() or editorInput.isCapturingKeys()

		or focusModule.isActive and focusModule.isActive() then

		nativeMotion.frame = nil

		return

	end

	local move = Vector3.zero

	for name, direction in directions do

		if inputService:IsKeyDown(Enum.KeyCode[name]) then

			move += direction

		end

	end

	local shifted = inputService:IsKeyDown(Enum.KeyCode.LeftShift) or inputService:IsKeyDown(Enum.KeyCode.RightShift)

	local frame = camera.CFrame

	if dt > 0 and move.Y == 0 and move.Magnitude > 0 and nativeMotion.frame

		and nativeMotion.move == move and nativeMotion.shifted == shifted

		and frame.Rotation == nativeMotion.frame.Rotation then

		local direction = frame:VectorToWorldSpace(move.Unit)

		local delta = frame.Position - nativeMotion.frame.Position

		local distance = delta:Dot(direction)

		if distance > 0 and (delta - direction * distance).Magnitude < 0.001 then

			local speed = distance / dt

			if nativeMotion.speed and speed > nativeMotion.speed * 0.5 and speed < nativeMotion.speed * 2 then

				nativeSpeeds[shifted] = speed / mathModule.keyboardSpeed(shifted)

				nativeMotion.velocity = move.Unit * speed

				nativeMotion.age = 0

			end

			nativeMotion.speed = speed

		end

	end

	nativeMotion.frame, nativeMotion.move, nativeMotion.shifted = frame, move, shifted

end



local function uiHeld()

	return (editorInput.isUIGestureActive and editorInput.isUIGestureActive())

		or (editorInput.isTransformCameraActive and editorInput.isTransformCameraActive())

end



local function yieldWalking()

	if needsKeyboardGuard() or preferences.get("BlenderCameraBeta") and drag then

		return false

	end



	if (not drag or drag.wheelOnly) and walking() then

		yieldNative("native keyboard navigation")

		return true

	end



	return false

end



function navigation.isDragging()

	return (drag ~= nil and not drag.wheelOnly and not drag.fly)

		or (gizmoDrag ~= nil and not gizmoDrag.moving)

end



function navigation.isWalkingInput(input)

	return keyboardFiltering()

		and not commandModifier()

		and input.UserInputType == Enum.UserInputType.Keyboard

		and directions[input.KeyCode.Name] ~= nil

		and not blocked(input.KeyCode)

end



function navigation.isWheelZooming()

	return drag ~= nil and drag.wheelOnly == true

end



local function panHeld()

	return inputService:IsKeyDown(Enum.KeyCode.LeftShift) or inputService:IsKeyDown(Enum.KeyCode.RightShift)

end



local function zoomHeld()

	return inputService:IsKeyDown(Enum.KeyCode.LeftControl) or inputService:IsKeyDown(Enum.KeyCode.RightControl)

end



local function canOwn(observing)

	for _, gui in core:GetChildren() do

		if

			refs

			and gui ~= refs.ScreenGui

			and gui:IsA("ScreenGui")

			and gui.Enabled

			and gui:GetAttribute("EclipseRiggingViewport") == true

		then

			return false

		end

	end



	if

		not refs

		or not observing and not (preferences.get("BlenderCameraBeta") or keyboardFiltering() or inputService:IsMouseButtonPressed(

			Enum.UserInputType.MouseButton2

		))

		or not refs.ScreenGui.Enabled

		or not observing and refs.AnimatorFrame and not refs.AnimatorFrame.Visible and not keyboardFiltering()

		or refs.State.PresentationHidden

		or refs.State.WorkspaceSelection

		or refs.State.LoadingProject

		or refs.State.CameraPoseMode

		or editorInput.isWindowFocused and not editorInput.isWindowFocused()

		or refs.State.CameraPreview and refs.State.CameraPreview.isFull()

	then

		inactiveSince = nil

		return false

	end



	if observing or refs.Active() or keyboardFiltering() or refs.ScreenGui:GetAttribute("EclipseConfirmationOpen") == true then

		inactiveSince = nil

		return true

	end



	inactiveSince = inactiveSince or os.clock()

	return (drag ~= nil or parked ~= nil) and os.clock() - inactiveSince < 0.15

end



allowed = function(observing)

	if not canOwn(observing) or not (observing or refs.Active() or keyboardFiltering()) then

		return false

	end



	local state = refs.State

	if

		origin.isDragging()

		or state.PresentationHidden

		or inputService:GetFocusedTextBox()

		or editorInput.pointerInWidget()

	then

		return false

	end



	if state.CameraPreview and state.CameraPreview.isFull() then

		return false

	end



	if

		state.Axis

		and (

			state.Axis:IsHoldingAxis()

			or state.Axis:IsBlenderGrabMode()

			or state.Axis:IsBlenderRotateMode()

		)

	then

		return false

	end



	for _, controller in { state.PropertyGizmo, state.CameraControls } do

		if controller and controller.isEditing() then

			return false

		end

	end



	return not (state.GreasePencil and state.GreasePencil.isStrokeActive())

end



local function overUi(point, allowOwned)

	if

		not allowOwned

		and refs

		and not refs.State.HUDHidden

		and refs.AnimatorFrame

		and refs.AnimatorFrame:IsDescendantOf(core)

	then

		local frame = refs.AnimatorFrame

		local visible, ancestor = true, frame

		while ancestor and ancestor ~= core do

			if

				ancestor:IsA("GuiObject") and not ancestor.Visible

				or ancestor:IsA("LayerCollector") and not ancestor.Enabled

			then

				visible = false

				break

			end



			ancestor = ancestor.Parent

		end



		local p, size = frame.AbsolutePosition, frame.AbsoluteSize

		if

			visible

			and frame.Parent

			and point.X >= p.X

			and point.Y >= p.Y

			and point.X <= p.X + size.X

			and point.Y <= p.Y + size.Y

		then

			return true

		end

	end



	local ok, objects = pcall(function()

		return core:GetGuiObjectsAtPosition(point.X, point.Y)

	end)

	if not ok then

		return true

	end



	for _, object in objects do

		local ancestor = object

		local blocks, visible, owned = false, true, false

		while ancestor and ancestor ~= core do

			owned = owned

				or ancestor == refs.ScreenGui

				or ancestor:GetAttribute("EclipseOwnedUI") == true

			if ancestor:IsA("GuiObject") then

				if not ancestor.Visible then

					visible = false

					break

				end



				blocks = blocks

					or ancestor.Active

					or ancestor:IsA("GuiButton")

					or ancestor:IsA("TextBox")

			elseif ancestor:IsA("LayerCollector") and not ancestor.Enabled then

				visible = false

				break

			end



			ancestor = ancestor.Parent

		end



		if blocks and visible and not (allowOwned and owned) then

			return true

		end

	end



	return false

end



local function ensureCursor()

	if layer then

		return

	end



	layer = Instance.new("ScreenGui")

	layer.Name = "EclipseBlenderNavigationCursor"

	layer.DisplayOrder = 2147483647

	layer.IgnoreGuiInset = true

	layer.ResetOnSpawn = false

	layer:SetAttribute("EclipseOwnedUI", true)

	layer.Enabled = false

	layer.Parent = refs.ScreenGui.Parent

	cursor = cursorModule.create(layer)

end



local function guardingKeyboard(current)

	return current.keyboardOnly and (arrowHeld() or current.keyboardGuard and needsKeyboardGuard()) and not uiHeld()

		and not (focusModule.isActive and focusModule.isActive())

end



local function applyPose(current)

	if yieldWalking() then

		return

	end



	if

		(drag ~= current and parked ~= current)

		or current.writing

		or workspace.CurrentCamera ~= current.camera

		or not current.camera.Parent

	then

		return

	end



	if current.camera.CameraType ~= Enum.CameraType.Scriptable

		or current.camera.CFrame ~= current.appliedFrame and not guardingKeyboard(current) then

		yieldNative("external camera controller")

		return

	end



	if not current.owns() or not recovery.maintain(current.camera) then

		navigation.stop(false, "lease superseded")

		return

	end



	current.writing = true

	local ok, err = pcall(function()

		if current.camera.CFrame ~= current.frame then

			current.camera.CFrame = current.frame

		end



		if current.camera.Focus ~= current.focus then

			current.camera.Focus = current.focus

		end

		current.appliedFrame, current.appliedFocus = current.camera.CFrame, current.camera.Focus

	end)

	current.writing = false

	if not ok then

		navigation.stop(false, "camera write/render error")

		warn("Eclipse camera navigation: " .. tostring(err))

	end

end



local function queueCorrection(current)

	if not current.owns() then

		navigation.stop(false, "camera ownership changed")

		return

	end



	if nativeHeld() then

		yieldNative()

		return

	end



	if yieldWalking() then

		return

	end



	if parked == current and (current.focusHandoff or (focusModule.isActive and focusModule.isActive())) then

		current.focusHandoff = true

		return

	end



	if

		(drag ~= current and parked ~= current)

		or current.writing

		or workspace.CurrentCamera ~= current.camera

	then

		return

	end



	if

		current.camera.CFrame == current.appliedFrame

		and current.camera.CameraType == Enum.CameraType.Scriptable

	then

		return

	end



	if parked == current then

		if

			guardingKeyboard(current) and current.camera.Parent

			and workspace.CurrentCamera == current.camera

			and current.camera.CameraType == Enum.CameraType.Scriptable then

			applyPose(current)

			return

		end

		current.frame, current.focus = current.camera.CFrame, current.camera.Focus

		navigation.stop(false, "external camera movement")

		return

	end



	if current.correctionQueued or current.correctedFrame == current.renderFrame then

		return

	end



	current.correctionQueued = true

	task.defer(function()

		current.correctionQueued = false

		if

			(drag ~= current and parked ~= current)

			or current.correctedFrame == current.renderFrame

		then

			return

		end



		current.correctedFrame = current.renderFrame

		applyPose(current)

	end)

end



local function consumeMotion(current)

	if current.delta.Magnitude == 0 then

		return

	end



	if current.fly then

		current.lookReverse = current.lookReverse

			or (if current.frame.UpVector.Y < 0 then -1 else 1)

		current.frame, current.pitchAxis = mathModule.lookView(

			current.frame,

			current.delta,

			0.005,

			current.lookReverse,

			current.pitchAxis

		)

		current.focus =

			CFrame.new(current.frame.Position + current.frame.LookVector * current.flyDistance)

		current.pose = nil

	else

		mathModule.move(

			current.pose,

			current.delta,

			current.pendingPan or not preferences.get("BlenderCameraBeta"),

			current.camera.ViewportSize.Y,

			current.camera.FieldOfView,

			3.5 * preferences.get("BlenderPanSensitivity"),

			preferences.get("BlenderOrbitSensitivity")

		)

	end



	current.delta = Vector2.zero

end



local function releaseCamera(previous, reason)

	if not previous then

		return

	end



	local owned = previous.owns()



	local frame, focus = previous.camera.CFrame, previous.camera.Focus

	for _, connection in previous.cameraConnections do

		connection:Disconnect()

	end



	if previous.camera.SetAttribute then

		previous.camera:SetAttribute("EclipseCameraReleaseReason", reason or "explicit release")

	end



	previous.release()



	if owned and previous.camera.Parent and workspace.CurrentCamera == previous.camera then

		pcall(function()

			previous.camera.CFrame = frame

			previous.camera.Focus = focus

		end)

	end

end



function navigation.stop(keepCamera, reason)

	local retain = keepCamera and (needsKeyboardGuard() or preferences.get("BlenderCameraBeta"))

	local previous = drag

	drag = nil

	if layer then

		layer.Enabled = false

	end



	if previous then

		if editorInput.releasePointer then

			editorInput.releasePointer(previous)

		else

			pcall(function()

				inputService.MouseBehavior = Enum.MouseBehavior.Default

			end)

		end



		cursorModule.release(previous)



		if anchor then

			anchor.pivot = previous.focus.Position

			anchor.frame = previous.frame

			anchor.focus = previous.focus

		end



		idle.camera, idle.frame, idle.focus = previous.camera, previous.frame, previous.focus

		if retain and canOwn() and workspace.CurrentCamera == previous.camera then

			parked = previous

			applyPose(previous)

		else

			releaseCamera(previous, reason)

		end

	end



	if not retain and parked then

		local old = parked

		parked = nil

		releaseCamera(old, reason)

	end



	if not keepCamera then

		anchor = nil

		idle = {}

	end

end



yieldNative = function(reason)

	local current = drag or parked



	if current and current.camera.Parent then

		current.frame, current.focus = current.camera.CFrame, current.camera.Focus

	end



	navigation.stop(false, reason or "native RMB navigation")

end



local function captureWheel(view)

	local targets = focusModule.targets(refs.State)

	if #targets == 0 and typeof(refs.State.currentRig) == "Instance" then

		targets = { refs.State.currentRig }

	end

	local bounds = focusModule.bounds(targets)

	local center = bounds and bounds.Position

	local depth = center and (center - view.CFrame.Position):Dot(view.CFrame.LookVector)

	local pivot = depth and depth > 0.05 and view.CFrame.Position + view.CFrame.LookVector * depth

		or nil

	local pose = mathModule.capture(view, pivot)

	pose.pivot = pose.frame.Position + pose.frame.LookVector * pose.depth

	pose.distance = pose.depth

	return pose

end



local function capture(camera, view)

	view = view or camera

	local targets = focusModule.targets(refs.State, true)



	local bounds, size = focusModule.bounds(targets)

	local center = bounds and bounds.Position

	local same = anchor

		and anchor.camera == camera

		and anchor.center == center

		and #anchor.targets == #targets

	if same then

		for _, target in targets do

			if not table.find(anchor.targets, target) then

				same = false

				break

			end

		end

	end



	local pivot

	if same and view.CFrame == anchor.frame and view.Focus == anchor.focus then

		pivot = anchor.pivot

	else

		pivot = center

	end



	local zoomScale = size and size.Magnitude * 0.5 or (anchor and anchor.zoomScale) or 4

	local pose = mathModule.capture(view, pivot, zoomScale)

	anchor = {

		camera = camera,

		targets = targets,

		center = center,

		pivot = pose.pivot,

		frame = view.CFrame,

		focus = view.Focus,

		zoomScale = zoomScale,

	}

	return pose

end



function navigation.begin(point, processed, wheelOnly, fly, holdOnly)

	local eligible = holdOnly

			and canOwn()

			and (refs.Active() or keyboardFiltering())

			and not inputService:GetFocusedTextBox()

			and not editorInput.isCapturingKeys()

		or not holdOnly and allowed()

	if uiHeld() or drag or not fly and nativeHeld() or not eligible then

		return false

	end



	if wheelOnly and yieldWalking() then

		return false

	end



	local camera = workspace.CurrentCamera

	local size = camera and camera.ViewportSize

	if

		not size

		or not holdOnly

			and (point.X < 0 or point.Y < 0 or point.X >= size.X or point.Y >= size.Y or overUi(

				point

			))

	then

		return false

	end



	if camera.CameraType == Enum.CameraType.Scriptable and not recovery.owns(camera) then

		return false

	end



	focusModule.cancel()

	if parked and not parked.owns() then

		navigation.stop(false, "camera ownership changed")

	end

	local view = camera

	local release, owns, pose

	local yieldOnRelease = fly and (holdOnly == true or needsKeyboardGuard())

	local keyboardVelocity = parked and parked.keyboardVelocity

	if not keyboardVelocity and nativeMotion.camera == camera and (nativeMotion.age or math.huge) < 0.15 then

		local move = Vector3.zero

		for name, direction in directions do

			if not blocked(Enum.KeyCode[name]) and inputService:IsKeyDown(Enum.KeyCode[name]) then

				move += direction

			end

		end

		local shifted = inputService:IsKeyDown(Enum.KeyCode.LeftShift) or inputService:IsKeyDown(Enum.KeyCode.RightShift)

		if move == nativeMotion.move and shifted == nativeMotion.shifted then

			keyboardVelocity = nativeMotion.velocity

		end

	end

	if parked and parked.camera == camera then

		if

			not parked.keyboardOnly

			and parked.pose

			and parked.pose.frame == view.CFrame

			and parked.focus == view.Focus

		then

			pose = table.clone(parked.pose)

			mathModule.clearZoom(pose)

		end



		release, owns = parked.release, parked.owns

		for _, connection in parked.cameraConnections do

			connection:Disconnect()

		end



		parked = nil

	else

		if parked then

			navigation.stop()

		end



		release, owns = recovery.control(camera)

	end



	local keyboardOnly = holdOnly or fly



	local cameraPose = wheelOnly and not keyboardOnly and captureWheel(view)

		or (keyboardOnly and (pose or mathModule.capture(view, nil, 4)) or capture(camera, view))

	drag = {

		keyboardOnly = keyboardOnly,

		keyboardGuard = holdOnly == true,

		yieldOnRelease = yieldOnRelease,

		keyboardVelocity = keyboardVelocity,

		release = release,

		owns = owns,

		keyboardSpeeds = nativeSpeeds,

		camera = camera,

		cameraType = camera.CameraType,

		mouseBehavior = inputService.MouseBehavior,

		pose = cameraPose,

		point = point,

		delta = Vector2.zero,

		frame = view.CFrame,

		focus = view.Focus,

		appliedFrame = view.CFrame,

		appliedFocus = view.Focus,

		cameraConnections = {},

		renderFrame = 0,

		pointerDelta = Vector2.zero,

		wheelOnly = wheelOnly == true,

		wheelRemaining = 0.25,

		zoomY = point.Y,

	}

	drag.fly = fly == true

	drag.flyDistance = math.max(0.1, (view.CFrame.Position - view.Focus.Position).Magnitude)

	camera.CameraType = Enum.CameraType.Scriptable



	local current = drag

	for _, property in { "CFrame", "CameraType" } do

		table.insert(

			current.cameraConnections,

			camera:GetPropertyChangedSignal(property):Connect(function()

				if drag ~= current and parked ~= current then

					return

				end

				if

					property == "CameraType"

					and not current.writing

					and camera.CameraType ~= Enum.CameraType.Scriptable

				then

					yieldNative("external camera controller")

				else

					queueCorrection(current)

				end

			end)

		)

	end



	if not wheelOnly then

		ensureCursor()

	end



	return true

end



function navigation.resumeAfterTransform(camera, frame, focus, velocity, speeds)

	if

		not canOwn()

		or not refs.Active()

		or workspace.CurrentCamera ~= camera

		or not camera.Parent

		or not recovery.owns(camera)

	then

		return false

	end



	navigation.stop(false, "transform handback")

	camera.CFrame, camera.Focus = frame, focus

	if not navigation.begin(inputService:GetMouseLocation(), false, true, false, true) then

		return false

	end



	drag.keyboardVelocity = velocity

	drag.keyboardSpeeds = speeds or drag.keyboardSpeeds

	navigation.stop(true)

	return true

end



function navigation.isReservedInput(input)

	return input.UserInputType == Enum.UserInputType.Keyboard

		and blocked(input.KeyCode)

		and canOwn()

end



local function moveKeyboard(current, dt)

	if

		commandModifier()

		or inputService:GetFocusedTextBox()

		or editorInput.isCapturingKeys()

		or editorInput.pointerInWidget()

	then

		return

	end



	local move = Vector3.zero

	for name, vector in directions do

		local key = Enum.KeyCode[name]

		if

			not blocked(key)

			and keyDown(key)

			and not (editorInput.isCapturedKey and editorInput.isCapturedKey(key))

		then

			move += vector

		end

	end



	local shifted = inputService:IsKeyDown(Enum.KeyCode.LeftShift)

		or inputService:IsKeyDown(Enum.KeyCode.RightShift)



	local frame = current.frame

	local offset = mathModule.keyboardOffset(

		current,

		move,

		mathModule.keyboardSpeed(shifted) * ((current.keyboardSpeeds or nativeSpeeds)[shifted] or 1),

		dt,

		preferences.get("DisableCameraWASD") == true,

		preferences.get("DisableCameraQE") == true

	)

	local delta = frame.RightVector * offset.X

		+ Vector3.yAxis * offset.Y

		- frame.LookVector * offset.Z

	current.frame += delta

	current.focus += delta

	if current.pose then

		current.pose.frame = current.frame

		current.pose.pivot = current.focus.Position

	end

end



function navigation.step(dt)

	local active = drag or parked

	if active and guardingKeyboard(active) and active.owns()

		and active.camera.CameraType == Enum.CameraType.Scriptable

		and active.camera.CFrame ~= active.appliedFrame then

		applyPose(active)

	end

	if active and (not active.owns() or active.camera.CameraType ~= Enum.CameraType.Scriptable

		or active.camera.CFrame ~= active.appliedFrame) then

		yieldNative("external camera controller")

		return

	end

	if active and not movementHeld() then

		active.keyboardGuard = nil

	end

	if refs and refs.State.GreasePencil and refs.State.GreasePencil.isStrokeActive() then

		navigation.stop(false, "drawing stroke owns camera")

		return

	end



	if uiHeld() or axisTween or (gizmoDrag and gizmoDrag.camera) then

		return

	end



	if drag and not drag.wheelOnly and not allowed() then

		navigation.stop(false, "tool or focus took pointer")

		return

	end



	if drag and not drag.wheelOnly then

		local button = drag.fly and Enum.UserInputType.MouseButton2

			or Enum.UserInputType.MouseButton3

		if

			not inputService:IsMouseButtonPressed(button)

			or pointerInput

				and (pointerInput.UserInputState == Enum.UserInputState.End or pointerInput.UserInputState == Enum.UserInputState.Cancel)

		then

			nativeRight = false

			pointerInput = nil

			navigation.stop(true)

		end

	end



	if refs then

		origin.sync()

	end



	if

		keyboardFiltering()

		and (not canOwn() or inputService:GetFocusedTextBox() or editorInput.isCapturingKeys())

	then

		navigation.stop(false, "keyboard camera inactive")

		return

	end



	if not needsKeyboardGuard() and not preferences.get("BlenderCameraBeta") and parked then

		navigation.stop(false, "native permitted movement")

	end



	local function rememberNative()

		local camera = workspace.CurrentCamera

		if keyboardFiltering() and camera then

			idle.camera, idle.frame, idle.focus = camera, camera.CFrame, camera.Focus

		end

	end



	if yieldWalking() then

		rememberNative()

		return

	end



	if nativeHeld() then

		if drag or parked then

			yieldNative()

		end



		rememberNative()

		return

	end



	if drag and drag.wheelOnly and inputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton3) then

		navigation.stop(true)

		navigation.begin(inputService:GetMouseLocation(), false)

	end



	if

		needsKeyboardGuard()

		and not drag

		and not parked

		and canOwn()

		and not (focusModule.isActive and focusModule.isActive())

	then

		local fly = allowed() and inputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)

		if navigation.begin(inputService:GetMouseLocation(), false, not fly, fly, true) and not fly then

			navigation.stop(true)

		end

	end



	local current = drag

	if not current then

		if parked then

			local walking = false

			if not inputService:GetFocusedTextBox() and not editorInput.pointerInWidget() then

				for _, key in

					{

						Enum.KeyCode.W,

						Enum.KeyCode.A,

						Enum.KeyCode.S,

						Enum.KeyCode.D,

						Enum.KeyCode.Q,

						Enum.KeyCode.E,

					}

				do

					if inputService:IsKeyDown(key) then

						walking = true

						break

					end

				end

			end



			if

				walking

				and not keyboardFiltering()

				and not preferences.get("BlenderCameraBeta")

				and allowed()

			then

				navigation.stop(false, "native keyboard navigation")

				anchor = nil

				idle = {}

				return

			end



			if

				not canOwn()

				or workspace.CurrentCamera ~= parked.camera

				or not parked.camera.Parent

			then

				navigation.stop(false, "editor gate or camera replacement")

			elseif parked.focusHandoff or (focusModule.isActive and focusModule.isActive()) then

				parked.frame, parked.focus = parked.camera.CFrame, parked.camera.Focus

				parked.focusHandoff = focusModule.isActive and focusModule.isActive() or nil

				anchor = nil

				return

			else

				parked.renderFrame += 1

				if allowed() then

					moveKeyboard(parked, dt)

				end



				applyPose(parked)

				return

			end

		end



		local camera = workspace.CurrentCamera

		if refs and (preferences.get("BlenderCameraBeta") or keyboardFiltering()) and camera then

			idle.camera, idle.frame, idle.focus = camera, camera.CFrame, camera.Focus

		else

			idle.camera = nil

		end



		return

	end



	if not canOwn() or workspace.CurrentCamera ~= current.camera or not current.camera.Parent then

		navigation.stop(false, "editor gate or camera replacement")

		return

	end



	local camera = current.camera

	current.renderFrame += 1

	if current.fly and not inputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then

		navigation.stop(true)

		return

	end



	if not current.wheelOnly then

		local locked = false

		if not locked then

			if editorInput.claimPointer then

				locked = editorInput.claimPointer(current)

			else

				locked = pcall(function()

					inputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition

				end)

				locked = locked and inputService.MouseBehavior == Enum.MouseBehavior.LockCurrentPosition

			end

		end



		local customCursor = locked and not current.fly and cursorModule.isReady(cursor, panHeld())

		if customCursor then

			customCursor = cursorModule.hide(current, pluginMouse)

		else

			cursorModule.release(current)

		end

		layer.Enabled = customCursor == true



		if current.pointerDelta.Magnitude > 0 then

			current.point = mathModule.wrap(current.point + current.pointerDelta, camera.ViewportSize)

			current.pointerDelta = Vector2.zero

		end



		local position = UDim2.fromOffset(current.point.X, current.point.Y)

		if cursor.root.Position ~= position then

			cursor.root.Position = position

		end



		local pan = panHeld()

		cursorModule.setPan(cursor, pan)

	end



	consumeMotion(current)

	if current.fly then

		moveKeyboard(current, dt)

		applyPose(current)

		return

	end



	if current.zoomTarget and mathModule.smoothZoom(current.pose, current.zoomTarget, dt or 0) then

		current.zoomTarget = nil

	end



	if current.wheelOnly then

		current.pose.pivot = current.pose.frame.Position

			+ current.pose.frame.LookVector * current.pose.depth

	end



	current.frame, current.focus = current.pose.frame, CFrame.new(current.pose.pivot)

	moveKeyboard(current, dt)

	applyPose(current)

	if current.wheelOnly then

		current.wheelRemaining -= math.max(0, dt or 0)

		if current.wheelRemaining <= 0 and not current.zoomTarget then

			navigation.stop(true)

		end

	end

end



function navigation.finishWheel(keepCamera)

	if navigation.isWheelZooming() then

		navigation.step(0)

		navigation.stop(keepCamera)

	end

end



local function aimZoom(current, point)

	local pose = current.pose

	local depth = math.max(0.05, (pose.pivot - pose.frame.Position):Dot(pose.frame.LookVector))

	local direction = pose.frame.LookVector

	if preferences.get("BlenderZoomToMouse") then

		direction =

			mathModule.zoomRay(pose, point, current.camera.ViewportSize, current.camera.FieldOfView)

	end



	local center = pose.frame.Position

		+ direction * (depth / math.max(0.00001, direction:Dot(pose.frame.LookVector)))

	mathModule.aimZoom(pose, direction, center)

	current.zoomPoint = point

	current.zoomToMouse = preferences.get("BlenderZoomToMouse") == true

end



function navigation.wheel(steps, point)

	if uiHeld() then

		return false

	end



	if yieldWalking() then

		return false

	end



	if nativeHeld() then

		if drag or parked then

			yieldNative()

		end



		return false

	end



	if steps == 0 or not allowed() then

		return false

	end



	if overUi(point) then

		navigation.finishWheel(true)

		return false

	end



	if not drag or drag.wheelOnly then

		local camera = workspace.CurrentCamera

		local size = camera and camera.ViewportSize

		if

			not size

			or point.X < 0

			or point.Y < 0

			or point.X >= size.X

			or point.Y >= size.Y

			or overUi(point)

		then

			navigation.finishWheel(true)

			return false

		end

	end



	if not drag and not navigation.begin(point, false, true) then

		return false

	end



	consumeMotion(drag)

	if drag.fly then

		return mathModule.adjustKeyboardSpeed(drag, steps)

	end



	local zoomToMouse = preferences.get("BlenderZoomToMouse") == true

	if

		not drag.pose.zoomPivot

		or drag.zoomToMouse ~= zoomToMouse

		or zoomToMouse and drag.zoomPoint ~= point

	then

		local remaining = drag.zoomTarget and drag.zoomTarget / drag.pose.distance

		aimZoom(drag, point)

		drag.zoomTarget = remaining and drag.pose.distance * remaining or nil

	end



	local targetPose = table.clone(drag.pose)

	local direction = math.sign(steps)



	if drag.zoomTarget and drag.wheelDirection == direction then

		mathModule.setDistance(targetPose, drag.zoomTarget)

	end



	mathModule.zoom(targetPose, steps)

	drag.zoomTarget = targetPose.distance

	drag.wheelDirection = direction

	drag.zoomStart = nil

	drag.wheelRemaining = 0.25

	return true

end



local function gizmoAllowed()

	return refs

		and not uiHeld()

		and refs.ScreenGui.Enabled

		and refs.Active()

		and not refs.State.PresentationHidden

		and not (refs.State.CameraPreview and refs.State.CameraPreview.isFull())

end



local function finishGizmo()

	if axisTween then

		local previous = axisTween

		axisTween = nil

		local cf, focus = previous.camera.CFrame, previous.camera.Focus

		local owned = previous.owns()

		previous.release()

		if owned and previous.camera.Parent and workspace.CurrentCamera == previous.camera then

			previous.camera.CFrame = cf

			previous.camera.Focus = focus

		end

	end



	local previous = gizmoDrag

	gizmoDrag = nil

	if previous and previous.release then

		local cf, focus = previous.camera.CFrame, previous.camera.Focus

		local owned = previous.owns()

		previous.release()

		if owned and previous.camera.Parent and workspace.CurrentCamera == previous.camera then

			previous.camera.CFrame = cf

			previous.camera.Focus = focus

		end

	end

end



function navigation.movementForTransform(camera)

	local current = drag or parked

	return current and current.camera == camera and current.keyboardVelocity or nil,

		current and current.camera == camera and current.keyboardSpeeds

			or nativeMotion.camera == camera and nativeSpeeds or nil

end



function navigation.cancelCameraGestures()

	navigation.stop(false, "transform tool owns pointer")

	finishGizmo()

	focusModule.cancel()

	pointerInput = nil

	nativeRight = false

end



local function cameraAvailable(camera)

	return camera and (camera.CameraType ~= Enum.CameraType.Scriptable or recovery.owns(camera))

end



local function projectionOff()

	local p = projection

	projection = nil

	if not p or not p.camera.Parent or workspace.CurrentCamera ~= p.camera then

		return

	end



	if cameraAvailable(p.camera) and math.abs(p.camera.FieldOfView - p.projectedFov) < 0.01 then

		p.camera.FieldOfView = p.fov

		p.camera.CFrame = p.frame

		p.camera.Focus = p.focus

	end

end



local function gizmoPivot(camera)

	local rig = refs and refs.State.currentRig

	if rig and rig.Parent then

		local ok, cf = pcall(rig.GetBoundingBox, rig)

		if ok then

			return cf.Position

		end

	end



	return camera.Focus.Position

end



function navigation.axisView(camera, index, negative, pivot)

	local axes = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis }

	local direction = axes[index] * (negative and -1 or 1)

	if -camera.CFrame.LookVector:Dot(direction) > 0.995 then

		direction = -direction

	end



	pivot = pivot or gizmoPivot(camera)

	local distance = math.max(0.5, (camera.CFrame.Position - pivot).Magnitude)

	local up = index == 2 and Vector3.new(0, 0, direction.Y > 0 and -1 or 1) or Vector3.yAxis

	return CFrame.lookAt(pivot + direction * distance, pivot, up), CFrame.new(pivot)

end



local function axisClick(index, negative)

	if not gizmoAllowed() then

		return

	end



	navigation.stop()

	finishGizmo()

	focusModule.cancel()

	local camera = workspace.CurrentCamera

	if not cameraAvailable(camera) then

		return

	end



	local target, focus = navigation.axisView(camera, index, negative)

	local release, owns = recovery.control(camera)

	axisTween = {

		camera = camera,

		appliedFrame = camera.CFrame,

		appliedFocus = camera.Focus,

		from = camera.CFrame,

		target = target,

		focus = focus,

		fromFocus = camera.Focus,

		elapsed = 0,

		release = release,

		owns = owns,

	}

	camera.CameraType = Enum.CameraType.Scriptable

end



local function toggleProjection()

	if not gizmoAllowed() then

		return

	end



	navigation.stop()

	finishGizmo()

	focusModule.cancel()

	if projection then

		projectionOff()

		return

	end



	local camera = workspace.CurrentCamera

	if not cameraAvailable(camera) then

		return

	end



	local center = gizmoPivot(camera)

	local depth = math.max(0.5, (center - camera.CFrame.Position):Dot(camera.CFrame.LookVector))

	center = camera.CFrame.Position + camera.CFrame.LookVector * depth

	local frame, fov = require("fov").atDistance(camera.CFrame, camera.FieldOfView, depth)

	projection = {

		camera = camera,

		fov = camera.FieldOfView,

		frame = camera.CFrame,

		focus = camera.Focus,

		projectedFov = fov,

	}

	camera.CFrame = frame

	camera.Focus = CFrame.new(center)

	camera.FieldOfView = fov

end



local function destroyGizmo()

	finishGizmo()

	projectionOff()

	if gizmo then

		gizmo.gui:Destroy()

		gizmo = nil

	end

end



function navigation.prepareCameraView()

	navigation.stop()

	destroyGizmo()

end



local function ensureGizmo()

	if gizmo then

		return

	end



	local function make(class, parent, props)

		local o = Instance.new(class)

		for k, v in props do

			o[k] = v

		end



		o.Parent = parent

		return o

	end



	local gui = make("ScreenGui", refs.ScreenGui.Parent, {

		Name = "EclipseViewportNavigation",

		ResetOnSpawn = false,

		IgnoreGuiInset = true,

		DisplayOrder = refs.ScreenGui.DisplayOrder + 5,

	})

	gui:SetAttribute("EclipseOwnedUI", true)

	require("motion").watchFloatingGui(gui)

	local holder = make(

		"Frame",

		gui,

		{ Name = "Navigation", Size = UDim2.fromOffset(88, 128), BackgroundTransparency = 1 }

	)

	local grip = make("TextButton", holder, {

		Name = "Move",

		Text = "...",

		TextSize = 18,

		Size = UDim2.fromOffset(48, 16),

		Position = UDim2.fromOffset(20, 0),

		BackgroundTransparency = 0.7,

		BackgroundColor3 = Color3.fromRGB(40, 55, 60),

		TextColor3 = Color3.fromRGB(185, 195, 200),

		AutoButtonColor = true,

	})

	local disc = make("TextButton", holder, {

		Name = "Orbit",

		Text = "",

		Size = UDim2.fromOffset(88, 88),

		Position = UDim2.fromOffset(0, 16),

		BackgroundColor3 = Color3.fromRGB(120, 120, 120),

		BackgroundTransparency = 0.85,

		AutoButtonColor = false,

	})

	make("UICorner", disc, { CornerRadius = UDim.new(1, 0) })

	local buttons, lines = {}, {}

	local colors = {

		Color3.fromRGB(255, 82, 115),

		Color3.fromRGB(130, 220, 55),

		Color3.fromRGB(50, 155, 255),

	}

	for i, name in { "X", "Y", "Z" } do

		lines[i] = make("Frame", disc, {

			BorderSizePixel = 0,

			BackgroundColor3 = colors[i],

			AnchorPoint = Vector2.new(0.5, 0.5),

		})

		buttons[i] = {}

		for _, sign in { 1, -1 } do

			local ball = make("TextButton", disc, {

				Name = name .. sign,

				Text = sign == 1 and name or "",

				TextSize = 11,

				Font = Enum.Font.GothamBold,

				TextColor3 = Color3.fromRGB(25, 25, 25),

				BackgroundColor3 = colors[i],

				BackgroundTransparency = sign == 1 and 0 or 0.45,

				AnchorPoint = Vector2.new(0.5, 0.5),

				Size = UDim2.fromOffset(sign == 1 and 18 or 14, sign == 1 and 18 or 14),

				AutoButtonColor = true,

			})

			make("UICorner", ball, { CornerRadius = UDim.new(1, 0) })

			ball.Activated:Connect(function()

				axisClick(i, sign == -1)

			end)

			buttons[i][sign] = ball

		end

	end



	local mode = make("TextButton", holder, {

		Name = "Projection",

		Text = "PERSP",

		TextSize = 10,

		Size = UDim2.fromOffset(56, 20),

		Position = UDim2.fromOffset(16, 108),

		BackgroundColor3 = Color3.fromRGB(30, 50, 55),

		TextColor3 = Color3.fromRGB(200, 215, 220),

		AutoButtonColor = true,

	})

	mode.Activated:Connect(toggleProjection)

	gizmo = { gui = gui, holder = holder, buttons = buttons, lines = lines, mode = mode }

	editorInput.attachSurface(gui, { holder })

	grip.InputBegan:Connect(function(input)

		if input.UserInputType == Enum.UserInputType.MouseButton1 and gizmoAllowed() then

			finishGizmo()

			gizmoDrag = {

				moving = true,

				point = inputService:GetMouseLocation(),

				position = holder.AbsolutePosition,

			}

		end

	end)

	disc.InputBegan:Connect(function(input)

		if input.UserInputType ~= Enum.UserInputType.MouseButton1 or not gizmoAllowed() then

			return

		end



		local point = inputService:GetMouseLocation()

		for _, pair in buttons do

			for _, ball in pair do

				if (point - (ball.AbsolutePosition + ball.AbsoluteSize / 2)).Magnitude < 11 then

					return

				end

			end

		end



		navigation.stop()

		finishGizmo()

		focusModule.cancel()

		local cam = workspace.CurrentCamera

		if not cameraAvailable(cam) then

			return

		end



		local release, owns = recovery.control(cam)

		gizmoDrag = {

			camera = cam,

			appliedFrame = cam.CFrame,

			appliedFocus = cam.Focus,

			pose = mathModule.capture(cam, gizmoPivot(cam)),

			point = point,

			release = release,

			owns = owns,

		}

		cam.CameraType = Enum.CameraType.Scriptable

	end)

end



local function stepGizmo(dt)

	if not preferences.get("NavigationGizmo") then

		if gizmo then

			destroyGizmo()

		end



		return

	end



	ensureGizmo()

	local active = gizmoAllowed()

	gizmo.gui.Enabled = active

	if not active then

		finishGizmo()

		if not uiHeld() then

			projectionOff()

		end



		return

	end



	local camera = workspace.CurrentCamera

	if not camera then

		return

	end



	if projection and projection.camera ~= camera then

		projectionOff()

	end



	if axisTween then

		local t = axisTween

		if t.camera ~= camera or not t.owns() or camera.CameraType ~= Enum.CameraType.Scriptable

			or camera.CFrame ~= t.appliedFrame

			or not recovery.maintain(camera) then

			finishGizmo()

		else

			t.elapsed += math.max(0, dt or 0)

			local a = math.clamp(t.elapsed / 0.12, 0, 1)

			local smooth = a * a * (3 - 2 * a)

			local pivot = t.focus.Position

			local rotation = t.from.Rotation:Lerp(t.target.Rotation, smooth)

			local radius = (t.from.Position - pivot).Magnitude



			local residual = t.from.Position - (pivot - t.from.LookVector * radius)

			camera.CFrame = CFrame.new(

				pivot - rotation.LookVector * radius + residual * (1 - smooth)

			) * rotation

			camera.Focus = t.fromFocus:Lerp(t.focus, smooth)

			camera.CameraType = Enum.CameraType.Scriptable

			t.appliedFrame, t.appliedFocus = camera.CFrame, camera.Focus

			if a >= 1 then

				camera.CFrame = t.target

				camera.Focus = t.focus

				finishGizmo()

			end

		end

	end



	local size = camera.ViewportSize

	local available = Vector2.new(math.max(0, size.X - 104), math.max(0, size.Y - 144))

	if gizmoDrag and gizmoDrag.moving then

		local pos = gizmoDrag.position + inputService:GetMouseLocation() - gizmoDrag.point

		pos = Vector2.new(

			math.clamp(pos.X, 8, available.X + 8),

			math.clamp(pos.Y, 8, available.Y + 8)

		)

		gizmo.holder.Position = UDim2.fromOffset(pos.X, pos.Y)

	elseif gizmoDrag then

		if gizmoDrag.camera ~= camera or not gizmoDrag.owns() or camera.CameraType ~= Enum.CameraType.Scriptable

			or camera.CFrame ~= gizmoDrag.appliedFrame

			or not recovery.maintain(camera) then

			finishGizmo()

			return

		end



		local point = inputService:GetMouseLocation()

		local delta = point - gizmoDrag.point

		gizmoDrag.point = point

		camera.CFrame, camera.Focus =

			mathModule.move(gizmoDrag.pose, delta, false, size.Y, camera.FieldOfView, 1, 0.6)

		camera.CameraType = Enum.CameraType.Scriptable

		gizmoDrag.appliedFrame, gizmoDrag.appliedFocus = camera.CFrame, camera.Focus

	else

		gizmo.holder.Position = UDim2.fromOffset(

			8 + preferences.get("NavigationGizmoX") * available.X,

			8 + preferences.get("NavigationGizmoY") * available.Y

		)

	end



	gizmo.mode.Text = projection and "ORTHO" or "PERSP"

	for i, axis in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do

		for _, sign in { 1, -1 } do

			local v = axis * sign

			local x, y = camera.CFrame.RightVector:Dot(v), -camera.CFrame.UpVector:Dot(v)

			local front = camera.CFrame.LookVector:Dot(v) <= 0

			local ball = gizmo.buttons[i][sign]

			local native = ({ "X", "Y", "Z" })[i]

			local positive = sign == preferences.axisSign(native)

			local color = preferences.axisColor(native, {

				X = Color3.fromRGB(255, 82, 115),

				Y = Color3.fromRGB(130, 220, 55),

				Z = Color3.fromRGB(50, 155, 255),

			})

			ball.Text = positive and preferences.axisName(native) or ""

			ball.BackgroundColor3 = color

			ball.BackgroundTransparency = positive and 0 or 0.45

			ball.Size = UDim2.fromOffset(positive and 18 or 14, positive and 18 or 14)

			gizmo.lines[i].BackgroundColor3 = color

			ball.Position = UDim2.fromOffset(44 + x * 30, 44 + y * 30)

			ball.ZIndex = front and 6 or 3

			if positive then

				local line = gizmo.lines[i]

				line.Position = UDim2.fromOffset(44 + x * 15, 44 + y * 15)

				line.Size = UDim2.fromOffset(math.max(0, math.sqrt(x * x + y * y) * 30 - 8), 2)

				line.Rotation = math.deg(math.atan2(y, x))

				line.ZIndex = front and 5 or 2

			end

		end

	end

end



local function releaseGizmo(input)

	if input and input.UserInputType ~= Enum.UserInputType.MouseButton1 then

		return

	end



	if gizmoDrag and gizmoDrag.moving and gizmo then

		local size = workspace.CurrentCamera.ViewportSize

		local pos = gizmo.holder.Position

		preferences.set("NavigationGizmoX", (pos.X.Offset - 8) / math.max(1, size.X - 104))

		preferences.set("NavigationGizmoY", (pos.Y.Offset - 8) / math.max(1, size.Y - 144))

	end



	if gizmoDrag then

		finishGizmo()

	end

end



function navigation.destroy()

	destroyGizmo()

	navigation.stop(false, "controller destroyed")

	focusModule.cancel()

	origin.destroy()

	anchor = nil

	idle = {}

	run:UnbindFromRenderStep(render)

	run:UnbindFromRenderStep(render .. "-Guard")

	for _, connection in connections do

		connection:Disconnect()

	end



	table.clear(connections)

	if unsubscribe then

		unsubscribe()

		unsubscribe = nil

	end



	if layer then

		layer:Destroy()

		layer, cursor = nil, nil

	end



	refs, pluginMouse = nil, nil

	nativeMotion, nativeSpeeds = {}, {}

	inactiveSince = nil

	nativeRight = false

	pointerInput = nil

end



function navigation.init(options)

	navigation.destroy()

	refs = options

	refs.State.BlenderNavigation = navigation

	origin.init(options)

	pluginMouse = options.Plugin:GetMouse()



	local function connect(signal, callback)

		table.insert(connections, signal:Connect(callback))

	end



	connect(inputService.InputBegan, function(input, processed)

		if require("state").LimbPointSetupActive then

			return

		end

		if

			axisTween

			and (

				input.UserInputType == Enum.UserInputType.MouseButton2

				or input.UserInputType == Enum.UserInputType.MouseButton3

				or input.KeyCode == Enum.KeyCode.Escape

				or walking()

			)

		then

			finishGizmo()

		end



		if uiHeld() then

			return

		end



		if

			input.UserInputType == Enum.UserInputType.Keyboard

			and (blocked(input.KeyCode) or directions[input.KeyCode.Name])

		then

			navigation.step(0)

		end



		if input.UserInputType == Enum.UserInputType.MouseButton2 and allowed() and not needsKeyboardGuard() then

			nativeRight = true

			pointerInput = input

			yieldNative()

			return

		end



		if yieldWalking() then

			return

		end



		if input.UserInputType == Enum.UserInputType.MouseButton2 then

			nativeRight = true

			pointerInput = input

			if allowed() and (needsKeyboardGuard() or preferences.get("BlenderCameraBeta")) then

				navigation.stop(true)

				if navigation.begin(inputService:GetMouseLocation(), processed, false, true) then

					pointerInput = input

					return

				end

			else

				yieldNative()

			end

		end



		if parked and input.KeyCode == Enum.KeyCode.F and not inputService:GetFocusedTextBox() then

			parked.focusHandoff = true

		end



		if

			input.KeyCode == Enum.KeyCode.Escape

			or input.UserInputType == Enum.UserInputType.MouseButton2

		then

			origin.endDrag(true)

		end



		if

			navigation.isWheelZooming()

			and (

				input.UserInputType == Enum.UserInputType.MouseButton3

				or input.UserInputType == Enum.UserInputType.MouseButton1

				or input.UserInputType == Enum.UserInputType.MouseButton2

				or input.KeyCode == Enum.KeyCode.Escape

			)

		then

			navigation.finishWheel(input.UserInputType ~= Enum.UserInputType.MouseButton2)

		end



		if input.UserInputType == Enum.UserInputType.MouseButton3 then

			if navigation.begin(inputService:GetMouseLocation(), processed) then

				pointerInput = input

			end

		elseif drag and input.KeyCode == Enum.KeyCode.Escape then

			navigation.stop(true)

		end

	end)

	connect(inputService.InputChanged, function(input)

		if axisTween and input.UserInputType == Enum.UserInputType.MouseWheel then

			finishGizmo()

		end



		if uiHeld() then

			return

		end



		if nativeHeld() then

			if drag or parked then

				yieldNative()

			end



			return

		end



		if

			input.UserInputType == Enum.UserInputType.MouseWheel

			and not require("numericInput").contains(inputService:GetMouseLocation())

		then

			navigation.wheel(input.Position.Z, inputService:GetMouseLocation())

			return

		end



		if not drag or drag.wheelOnly then

			return

		end



		local current = drag

		if input.UserInputType == Enum.UserInputType.MouseMovement then

			if not editorInput.isPointerLocked(current) then

				return

			end



			local delta = Vector2.new(input.Delta.X, input.Delta.Y)

			if delta.Magnitude == 0 then

				return

			end



			current.zoomTarget = nil

			if current.fly then

				current.delta += delta * math.max(0, inputService.MouseDeltaSensitivity)

				return

			end



			current.zoomY += delta.Y

			if zoomHeld() then

				consumeMotion(current)

				if not current.zoomStart then

					aimZoom(current, current.point)

					current.zoomStart =

						{ distance = current.pose.distance, y = current.zoomY - delta.Y }

				end



				mathModule.zoomDrag(

					current.pose,

					current.zoomStart.distance,

					current.zoomStart.y,

					current.zoomY - current.zoomStart.y

				)

				current.pointerDelta += delta

				return

			end



			current.zoomStart = nil

			local pan = panHeld()

			if current.pendingPan ~= pan then

				consumeMotion(current)

			end



			current.pendingPan = pan

			current.delta += delta

			current.pointerDelta += delta



			if not pan then

				consumeMotion(current)

			end

		end

	end)

	connect(inputService.InputEnded, releaseGizmo)

	connect(inputService.WindowFocusReleased, function()

		releaseGizmo()

	end)

	connect(inputService.InputEnded, function(input)

		if

			(

				input.KeyCode == Enum.KeyCode.Left

				or input.KeyCode == Enum.KeyCode.Right

				or input.KeyCode == Enum.KeyCode.Up

				or input.KeyCode == Enum.KeyCode.Down

			)

			and not keyboardFiltering()

			and not preferences.get("BlenderCameraBeta")

		then

			navigation.stop(false, "timeline arrow released")

		end



		if input == pointerInput then

			pointerInput = nil

		end



		if input.UserInputType == Enum.UserInputType.MouseButton2 then

			nativeRight = false

			if drag and drag.fly then

				consumeMotion(drag)

				navigation.stop(true)

				if inputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton3) then

					navigation.begin(inputService:GetMouseLocation(), false)

				end

			end



			idle = {}

			anchor = nil

		end



		if input.UserInputType == Enum.UserInputType.MouseButton3 and drag and not drag.fly then

			navigation.step()

			navigation.stop(true)

		end

	end)

	connect(inputService.WindowFocusReleased, function()

		finishGizmo()

		nativeRight = false

		pointerInput = nil

		origin.endDrag(true)

		navigation.stop(false, "window focus released")

		focusModule.cancel()

	end)

	connect(options.Plugin.Deactivation, function()

		if not canOwn() then

			origin.endDrag(true)

			navigation.stop(false, "editor deactivated/hidden")

			focusModule.cancel()

		end

	end)

	connect(options.Plugin.Unloading, navigation.destroy)

	connect(options.ScreenGui.Destroying, navigation.destroy)

	connect(options.ScreenGui:GetPropertyChangedSignal("Enabled"), function()

		if not options.ScreenGui.Enabled then

			origin.endDrag(true)

			navigation.stop()

			focusModule.cancel()

		end

	end)

	unsubscribe = preferences.subscribe(function(key, value)

		if key == "DisableCameraWASD" or key == "DisableCameraQE" then

			if not keyboardFiltering() and not needsKeyboardGuard() and not (preferences.get("BlenderCameraBeta") and drag) then

				navigation.stop(false, "movement disablers off")

			else

				local current = drag or parked

				if current and current.keyboardVelocity then

					current.keyboardVelocity *= Vector3.new(

						preferences.get("DisableCameraWASD") and 0 or 1,

						preferences.get("DisableCameraQE") and 0 or 1,

						preferences.get("DisableCameraWASD") and 0 or 1

					)

				end

			end



			return

		end



		if key == "BlenderCameraBeta" or key == "HideOriginBone" or key == "BlenderZoomToMouse" then

			navigation.stop(false, "preference: " .. key)

			origin.endDrag(true)

			origin.sync()

			if key == "BlenderCameraBeta" and refs.State.Rig and refs.State.currentRig then

				refs.State.Rig:BuildRigHierarchy(refs.State.currentRig)

			end

		end

	end)



	run:BindToRenderStep(render .. "-Guard", Enum.RenderPriority.Input.Value - 1, function()

		if not keyboardFiltering() or uiHeld() then

			return

		end



		local ok, err = pcall(function()

			if canOwn() and needsKeyboardGuard() then

				navigation.step(0)

			end

		end)

		if not ok then

			navigation.stop(false, "early camera guard error")

			warn(tostring(err))

		end

	end)

	if run.Heartbeat then

		connect(run.Heartbeat, function()

			if drag and not drag.wheelOnly then

				local button = drag.fly and Enum.UserInputType.MouseButton2

					or Enum.UserInputType.MouseButton3

				if

					not allowed()

					or not inputService:IsMouseButtonPressed(button)

					or pointerInput

						and (pointerInput.UserInputState == Enum.UserInputState.End or pointerInput.UserInputState == Enum.UserInputState.Cancel)

				then

					nativeRight = false

					pointerInput = nil

					consumeMotion(drag)

					navigation.stop(allowed(), "pointer gesture ended")

				end

			end

		end)

	end



	run:BindToRenderStep(render, Enum.RenderPriority.Last.Value + 2, function(dt)

		local ok, err = pcall(function()

			sampleNativeMovement(dt)

			stepGizmo(dt)

			navigation.step(dt)

		end)

		if not ok then

			navigation.stop(false, "camera write/render error")

			warn("Eclipse camera navigation: " .. tostring(err))

		end

	end)

end



return navigation

