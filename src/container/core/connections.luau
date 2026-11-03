-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)



local shortcuts = require("shortcuts")

local viewportSelection = require("viewportSelection")

local armatureRuntime = require("armatureRuntime")

local selection = game:GetService("Selection")

local userInputService = require("userInputService")

local runService = game:GetService("RunService")



local state = require("state")

local config = require("config")

local ui = require("ui")

local project = require("project")

local motorMath = require("motorMath")

local boneMotor = require("boneMotor")

local armatureImport = require("armatureImport")

local boneIk = require("boneIk")

local limbIk = require("limbIk")

local headStabilizer = require("headStabilizer")

local notification = require("notification")

local alert = require("alert")

local windowFx = require("windowFx")

local editShortcuts = require("editShortcuts")

local eventPlayback = require("eventPlayback")



local origin = require("origin")

local workBudget = require("workBudget")

local cameraRig = require("cameraRig")

local connectionsValue = {}

local transformPreferences = require("preferences")

local transformControllers =

	{ "PropertyGizmo", "CameraControls", "EffectHandles", "AttachmentHandles", "PivotEditor" }

local transformHost

local transformWindows = require("motion")

function connectionsValue.isPlaytestActive()

	return false

end



function connectionsValue.prepareTransformVisibility()

	transformWindows.watchFloatingGui(ui.EclipseGUI)

	transformWindows.watchFloatingGui(ui.MiscGUI)

	if transformHost and transformHost.Parent then

		return

	end



	local frame = ui.AnimatorFrame

	if not frame or not frame.Parent then

		return

	end



	local host = Instance.new("Frame")

	host.Name = "EclipseTransformVisibility"

	host.BackgroundTransparency = 1

	host.BorderSizePixel = 0

	host.Size = UDim2.fromScale(1, 1)

	host.ZIndex = frame.ZIndex

	host.Active = false

	host.Parent = frame.Parent

	frame.Parent = host

	transformHost = host

end



function connectionsValue.updateTransformVisibility(forceShow)

	local host, frame = transformHost, ui.AnimatorFrame

	if not host or not host.Parent or not frame then

		transformWindows.setFloatingHidden(false)

		return

	end



	local hidden = false

	if

		not forceShow

		and transformPreferences.get("HideAnimatorDuringTransform")

		and frame.Visible

		and ui.EclipseGUI.Enabled

		and not state.LoadingProject

		and not state.PresentationHidden

		and ui.isViewportActive()

		and (not userInputService.isWindowFocused or userInputService.isWindowFocused())

	then

		local axis = state.Axis

		local keyboard = axis and (axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())

		local gizmo = axis and axis:IsHoldingAxis() and not keyboard

		if not keyboard then

			for _, name in transformControllers do

				local controller = state[name]

				if controller and controller.isEditing and controller.isEditing() then

					gizmo = true

					break

				end

			end

		end



		hidden = (

			keyboard and transformPreferences.get("HideAnimatorForKeyboard")

			or gizmo and transformPreferences.get("HideAnimatorForGizmos")

		) == true

	end



	transformWindows.setFloatingHidden(hidden)

	local animatorHidden = hidden

		and frame.Parent == host

		and frame:GetAttribute("EclipseDocked") ~= true

	if host.Visible == animatorHidden then

		host.Visible = not animatorHidden

	end

end



function connectionsValue.blankSelectionTarget(hit)

	if not hit or not hit:IsA("BasePart") or hit.Locked or not hit:IsDescendantOf(workspace) then

		return nil

	end



	if workspace.CurrentCamera and hit:IsDescendantOf(workspace.CurrentCamera) then

		return nil

	end



	local nearest, current = nil, hit.Parent

	while current and current ~= workspace do

		if current:IsA("Model") then

			nearest = nearest or current

			if

				current:FindFirstChildOfClass("Humanoid")

				or current:FindFirstChildOfClass("AnimationController")

			then

				return current

			end

		end



		current = current.Parent

	end



	return nearest or hit

end



function connectionsValue.selectInBlankFile(hit, additive)

	if userInputService.pointerOverUI() or userInputService.isUIGestureActive() then

		return false

	end



	if #state.getAllRigs() > 0 then

		return false

	end



	local target = connectionsValue.blankSelectionTarget(hit)

	local selected = additive and selection:Get() or {}

	if target then

		local at = table.find(selected, target)

		if at then

			table.remove(selected, at)

		else

			table.insert(selected, target)

		end

	end



	selection:Set(selected)

	return true

end



local recordingInventories = {}



local function clearInventory(rig)

	local entry = recordingInventories[rig]

	if not entry then

		return

	end



	for _, connection in entry.connections do

		connection:Disconnect()

	end



	for _, row in entry.watched do

		for _, connection in row do

			connection:Disconnect()

		end

	end



	recordingInventories[rig] = nil

end



local function recordingItems(rig)

	local entry = recordingInventories[rig]

	if not entry then

		entry = {

			dirty = true,

			connections = {},

			watched = {},

			pending = {},

			bones = {},

			transforms = {},

		}

		recordingInventories[rig] = entry



		local function invalidate(object)

			if object:IsA("Motor6D") or object:IsA("Bone") then

				entry.dirty = true

			end

		end



		table.insert(entry.connections, rig.DescendantAdded:Connect(invalidate))

		table.insert(entry.connections, rig.DescendantRemoving:Connect(invalidate))

		table.insert(

			entry.connections,

			rig.Destroying:Connect(function()

				clearInventory(rig)

			end)

		)

	end



	if entry.dirty then

		local retained = {}

		table.clear(entry.bones)

		for _, object in rig:GetDescendants() do

			if object:IsA("Bone") then

				table.insert(entry.bones, object)

			end



			if not (object:IsA("Motor6D") or object:IsA("Bone")) then

				continue

			end



			retained[object] = true

			if entry.watched[object] then

				continue

			end



			local function changed()

				entry.pending[object] = true

			end



			local row = {

				object

					:GetPropertyChangedSignal(object:IsA("Motor6D") and "C0" or "CFrame")

					:Connect(changed),

			}

			if object:IsA("Bone") then

				table.insert(row, object.AttributeChanged:Connect(changed))

			end



			entry.watched[object] = row

			changed()

		end



		for object, row in entry.watched do

			if retained[object] then

				continue

			end



			for _, connection in row do

				connection:Disconnect()

			end



			entry.watched[object], entry.pending[object], entry.transforms[object] = nil, nil, nil

		end



		entry.dirty = false

	end



	for _, bone in entry.bones do

		local transform = bone.Transform

		if entry.transforms[bone] ~= transform then

			entry.transforms[bone] = transform

			entry.pending[bone] = true

		end

	end



	local pending = entry.pending

	if not next(pending) then

		return pending

	end



	entry.pending = {}

	return pending

end



local wasPlaying = false

local markersHiddenForPlayback = false



local nativeEditUntil, nativeEditObjects, nativeEditReleased = 0, {}, false

local nativeEditToken = {}



function connectionsValue.noteNativeEdit(objects)

	nativeEditToken = {}

	nativeEditUntil = os.clock() + 0.5

	nativeEditObjects = table.clone(objects)

	nativeEditReleased = false

end



local function expireNativeEdit()

	if not next(nativeEditObjects) then

		return

	end

	if not userInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then

		nativeEditReleased = true

	end

	if nativeEditReleased and os.clock() > nativeEditUntil then

		nativeEditUntil, nativeEditObjects = 0, {}

	end

end



function connectionsValue.canRecordExternal(motor, rig)

	if userInputService.isWindowFocused and not userInputService.isWindowFocused() then

		return false

	end



	if

		os.clock() > nativeEditUntil

		and not userInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)

	then

		return false

	end



	local object = typeof(motor) == "Instance" and motor or motor.Part1

	for _, selected in nativeEditObjects do

		if not selected.Parent then

			continue

		end



		if object == selected or motor.Part1 == selected then

			return true

		end



		if rig and selected ~= rig and not selected:IsDescendantOf(rig) then

			continue

		end



		if

			object:IsDescendantOf(selected)

			or motor.Part1 and motor.Part1:IsDescendantOf(selected)

		then

			return true

		end

	end



	return false

end



function connectionsValue.stepRecording()

	expireNativeEdit()

	if state.WorkspaceSelection then

		return

	end



	if state.LoadingProject or state.PhysicsSimulating then

		return

	end



	if require("visibility").bonesHidden() then

		return

	end



	local timeline = state.Timeline:GetState()

	if timeline.Exporting or state.LiveSession and state.LiveSession.isApplying() then

		return

	end



	local stoppedPlayback = wasPlaying and not timeline.Playing

	wasPlaying = timeline.Playing

	if not state.currentRig or not ui.isViewportActive() then

		for rig in recordingInventories do

			clearInventory(rig)

		end



		return

	end



	if timeline.Playing then

		return

	end



	if state.CameraPreview and state.CameraPreview.isViewRotating() then

		return

	end



	if require("history").isApplying() then

		return

	end



	local manipulating = state.Axis:IsHoldingAxis()

		or state.Axis:IsBlenderGrabMode()

		or state.Axis:IsBlenderRotateMode()

		or (state.PropertyGizmo and state.PropertyGizmo.isEditing())

		or (state.PivotEditor and state.PivotEditor.isActive())

	if manipulating then

		return

	end



	local graphEditing = state.GraphEditor and state.GraphEditor.isInteracting()

	local suppress = graphEditing

		or stoppedPlayback

		or not timeline.Recording

		or timeline.Playing

		or state.Timeline:IsDraggingPlayhead()

		or (os.clock() - (timeline.LastPoseApplyClock or 0)) < 0.05



	local sanitize = state.UIHelpers and state.UIHelpers.SanitizeName

		or function(str)

			return tostring(str or ""):gsub("%s+", "")

		end



	local rigs = state.getAllRigs()

	for rig in recordingInventories do

		if not table.find(rigs, rig) then

			clearInventory(rig)

		end

	end



	for _, rig in ipairs(rigs) do

		if armatureRuntime.isRig(rig) then

			continue

		end



		for motor in recordingItems(rig) do

			if motor:IsA("Motor6D") then

				local last = state.lastCFrames[motor]

				local compensated = motorMath.consumeParentCompensation(motor, motor.C0, last)

				if

					not suppress

					and not compensated

					and last

					and motor.C0 ~= last

					and connectionsValue.canRecordExternal(motor, rig)

					and motor.Part1

					and not headStabilizer.isCompensated(motor, motor.C0)

					and (not limbIk.isDriven(motor, timeline.CurrentTime) or limbIk.isDirty(motor))

				then

					state.Timeline:RecordChangedKeyframeForMotorAtCurrentTime(

						motor.Part1,

						motor,

						motor.C0,

						last,

						sanitize,

						nativeEditToken

					)

					state.currentProjectSaved = false

				end



				state.lastCFrames[motor] = motor.C0

			elseif

				motor:IsA("Bone") and not motor:GetAttribute("EclipseArmatureSkinningHelper")

			then

				local adapter = boneMotor.get(motor)

				local c0 = adapter.C0

				local last = state.lastCFrames[adapter]

				local compensated = motorMath.consumeParentCompensation(adapter, c0, last)

				if

					not suppress

					and not compensated

					and last

					and c0 ~= last

					and connectionsValue.canRecordExternal(adapter, rig)

				then

					state.Timeline:RecordChangedKeyframeForMotorAtCurrentTime(

						motor,

						adapter,

						c0,

						last,

						sanitize,

						nativeEditToken

					)

					state.currentProjectSaved = false

				end



				state.lastCFrames[adapter] = c0

			end

		end

	end

end



local attached = false

local connections = {}



local function connect(signal, callback)

	local connection = signal:Connect(callback)

	table.insert(connections, connection)

	return connection

end



function connectionsValue.destroy()

	project.finishLiveRecording(false)

	viewportSelection.cancel()

	connectionsValue.updateTransformVisibility(true)

	for _, connection in connections do

		connection:Disconnect()

	end



	table.clear(connections)

	if state.pendingScoreHoldConnection then

		state.pendingScoreHoldConnection:Disconnect()

		state.pendingScoreHoldConnection = nil

	end



	for rig in recordingInventories do

		clearInventory(rig)

	end



	for _, name in

		{

			"LiveSession",

			"GreasePencil",

			"ScreenEffects",

			"AnimationCleanup",

			"GraphEditor",

			"ImagePreviewer",

		}

	do

		if state[name] then

			pcall(state[name].destroy)

		end

	end



	if state.EffectsWindow then

		pcall(state.EffectsWindow.close, true)

	end



	editShortcuts.destroy()

	eventPlayback.clear()

	if state.Axis then

		state.Axis:ClearBlenderRotateInput()

	end



	if state.Rig then

		state.Rig:StopSelectionSync()

	end



	armatureRuntime.clear()

	attached = false

end



function connectionsValue.stepPlayback(dt)

	if state.LoadingProject or state.PhysicsSimulating then

		return

	end



	if state.Timeline:GetState().Exporting then

		return

	end



	local fullCamera = state.CameraPreview and state.CameraPreview.isFull()

	if not require("visibility").isPlaybackActive() then

		eventPlayback.suspend()

		return

	end



	if

		project.hasLiveRecording()

		and (not state.Timeline:GetState().Playing or not state.Timeline:GetState().Recording)

	then

		project.finalizeCurrentManipulation()

		project.finishLiveRecording(false)

	end

	local recording = project.captureLiveRecording()

	state.Timeline:AdvancePlayback(dt)

	project.restoreLiveRecording(recording)

	require("cameraParts").safeStep()

	if recording and not state.Timeline:GetState().Playing then

		project.finalizeCurrentManipulation()

	elseif not state.Timeline:GetState().Playing or not state.Timeline:GetState().Recording then

		project.finishLiveRecording(false)

	end

	if state.CameraPreview then

		state.CameraPreview.syncCamera(dt)

	end



	if state.ScreenEffects then

		state.ScreenEffects.step()

	end



	local hideMarkers = require("visibility").bonesHidden()

		or (state.PivotEditor ~= nil and state.PivotEditor.isActive())

	local playbackHidden = state.Timeline:GetState().Playing

		and not state.Timeline:GetState().Recording

	state.Axis:SetPlaybackHidden(hideMarkers or playbackHidden, hideMarkers)

	if markersHiddenForPlayback and not playbackHidden and not hideMarkers then

		for _, rig in state.getAllRigs() do

			state.Rig:UpdateBonesFollowRig(rig)

		end

	end



	markersHiddenForPlayback = playbackHidden

end



local function attach()

	if attached then

		return

	end



	attached = true

	connectionsValue.prepareTransformVisibility()

	connect(ui.ClosingEvent.Event, function()

		connectionsValue.updateTransformVisibility(true)

	end)

	connect(userInputService.WindowFocusReleased, function()

		connectionsValue.updateTransformVisibility(true)

	end)

	connect(

		ui.AnimatorFrame:GetAttributeChangedSignal("EclipseDocked"),

		connectionsValue.updateTransformVisibility

	)

	wasPlaying = false

	ui.EclipseGUI.Destroying:Once(connectionsValue.destroy)

	require("userInputService").attachSurface(ui.EclipseGUI, { ui.AnimatorFrame, ui.PrimaryFrame })

	require("userInputService").attachSurface(ui.MiscGUI)

	editShortcuts.init(require("projectData").getPlugin())

	connect(ui.EclipseGUI.Destroying, editShortcuts.destroy)



	local function clearRotationInput()

		if state.Axis then

			state.Axis:ClearBlenderRotateInput()

		end

	end



	connect(ui.EclipseGUI.Destroying, clearRotationInput)

	connect(ui.ClosingEvent.Event, clearRotationInput)



	local function finalizeCurrentManipulation()

		if state.EffectHandles and state.EffectHandles.isEditing() then

			state.EffectHandles.finish(false)

		end



		if state.Axis:IsBlenderRotateMode() then

			state.Axis:QueueBlenderRotateInput(userInputService:GetViewportMouseLocation())

		end



		return project.finalizeCurrentManipulation()

	end



	require("visibility").beforeHide = finalizeCurrentManipulation

	require("history").setBeforeUndoRedo(function()

		state.Timeline:CancelTimelineKeyframeDrag()

		if state.CameraPreview and state.CameraPreview.isViewRotating() then

			state.CameraPreview.finishViewRotation(false)

		elseif state.EffectHandles and state.EffectHandles.isEditing() then

			state.EffectHandles.finish(false)

		elseif state.CameraControls and state.CameraControls.isEditing() then

			state.CameraControls.finish(false)

		elseif state.Timeline:IsBlenderKeyframeTransformActive() then

			state.Timeline:ConfirmBlenderKeyframeTransform()

		else

			finalizeCurrentManipulation()

		end

	end)



	local function refreshVisibleSelection()

		if ui.EclipseGUI.Enabled and not ui.isViewportActive() then

			project.updateUI()

		end

	end



	connect(ui.EclipseGUI:GetPropertyChangedSignal("Enabled"), refreshVisibleSelection)

	connect(ui.PrimaryFrame:GetPropertyChangedSignal("Visible"), refreshVisibleSelection)



	connect(selection.SelectionChanged, function()

		if viewportSelection.active() then

			return

		end



		if require("history").nativeEcho() then

			return

		end



		if state.WorkspaceSelection then

			return

		end



		workBudget.settle()

		if state.LoadingProject or state.PhysicsSimulating then

			return

		end



		if require("visibility").bonesHidden() then

			return

		end



		if state.ignoreSelectionChanged then

			return

		end



		if not ui.EclipseGUI.Enabled then

			return

		end



		if

			userInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton3)

			or state.BlenderNavigation and state.BlenderNavigation.isDragging()

		then

			return

		end



		if state.Axis:IsHoldingAxis() then

			state.ignoreSelectionChanged = true

			selection:Set({})

			state.ignoreSelectionChanged = false

			return

		end



		local selected = selection:Get()

		if state.CameraTargets and state.CameraTargets.selectionChanged(selected) then

			state.ignoreSelectionChanged = true

			selection:Set({})

			state.ignoreSelectionChanged = false

			return

		end



		if #selected == 1 and ui.isViewportActive() then

			local display = require("cameraDisplay")

			local target = display.targetProxy(selected[1])

			if target and display.selectTarget(target) then

				state.ignoreSelectionChanged = true

				selection:Set({})

				state.ignoreSelectionChanged = false

				return

			end

		end



		if ui.isViewportActive() and state.currentRig then

			if

				#selected > 0

				and workspace.CurrentCamera

				and selected[1]:IsDescendantOf(workspace.CurrentCamera)

			then

				state.ignoreSelectionChanged = true

				selection:Set({})

				state.ignoreSelectionChanged = false

				return

			end



			if

				userInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)

				and userInputService:GetViewportMouseLocation()

				and not userInputService.pointerOverUI()

				and state.Axis:GetBoneUnderMouse()

			then

				state.ignoreSelectionChanged = true

				selection:Set({})

				state.ignoreSelectionChanged = false

				return

			end



			if #selected == 1 and not (state.PropertyGizmo and state.PropertyGizmo.isEditing()) then

				state.Rig:SelectPropertyPart(selected[1])

			end



			state.Axis:RefreshBoneFade()

			return

		end



		state.Rig:FadeSelectionBones(state.currentRig, selected)



		project.updateUI()

	end)



	local pendingActiveTool

	local viewportPress



	local function selectViewportClick()

		if not state.Axis:IsHoldingAxis() then

			if

				require("markerHandles").select(

					workspace.CurrentCamera,

					userInputService:GetViewportMouseLocation(),

					userInputService:IsKeyDown(Enum.KeyCode.LeftControl)

						or userInputService:IsKeyDown(Enum.KeyCode.RightControl)

				)

			then

				return

			end



			local bone = state.Axis:GetBoneUnderMouse()

			local ctrlHeld = userInputService:IsKeyDown(Enum.KeyCode.LeftControl)

				or userInputService:IsKeyDown(Enum.KeyCode.RightControl)



			if bone then

				local item = state.Rig._FindItemForBone and state.Rig:_FindItemForBone(bone) or nil

				if

					item

					and (

						not bone:GetAttribute("EclipseLimbControl")

						or item.itemKind == "ikcontrol"

					)

				then

					if ctrlHeld then

						state.Rig:ToggleItemSelection(item)

					else

						state.Rig:SetSingleItemSelection(item)

					end

				else

					if ctrlHeld then

						state.Axis:ToggleSelection(bone)

					else

						state.Axis:SelectBone(bone)

					end

				end



				if state.Axis:GetSelectedBone() == bone then

					state.Rig:RevealBone(bone)

				end

			else

				if state.Rig:SelectPropertyUnderMouse() then

					return

				end



				if not ctrlHeld then

					if state.Rig.ClearItemSelection then

						state.Rig:ClearItemSelection()

					else

						state.Axis:SelectBone(nil)

					end

				end

			end

		end

	end



	local function beginActiveTool(pending)

		if

			state.Axis:GetSelectedBone() ~= pending.bone

			or not state.Axis:IsBoneSelectable(pending.bone)

		then

			return false

		end



		state.manipulationMotors = {}

		for _, bone in state.Axis:GetSelectedBones() do

			local part = state.Rig:GetPartFromBone(state.currentRig, bone)

			local motor = part and state.Rig:GetMotorForPart(state.currentRig, part)

			if motor then

				table.insert(

					state.manipulationMotors,

					{ part = part, motor = motor, startC0 = motor.C0 }

				)

			end

		end



		project.appendIKManipulationEntries(state.manipulationMotors)

		local first = state.manipulationMotors[1]

		state.manipulationMotor = first and first.motor

		state.manipulationStartC0 = first and first.startC0

		if pending.mode == "Rotation" then

			state.Axis:StartBlenderRotate(pending.start, false, true)

		else

			state.Axis:StartBlenderGrab(pending.start)

		end



		return state.Axis:IsBlenderRotateMode() or state.Axis:IsBlenderGrabMode()

	end



	connect(userInputService.InputBegan, function(input, gameProcessed)

		if viewportSelection.active() then

			if

				input.KeyCode == Enum.KeyCode.Escape

				or input.UserInputType == Enum.UserInputType.MouseButton2

				or input.UserInputType == Enum.UserInputType.MouseButton3

			then

				viewportSelection.cancel()

				if input.KeyCode == Enum.KeyCode.Escape then

					return

				end

			elseif input.UserInputType == Enum.UserInputType.Keyboard then

				return

			end

		end



		if state.WorkspaceSelection then

			return

		end



		if state.LoadingProject or state.PhysicsSimulating then

			return

		end



		if

			ui.isViewportActive()

			and state.Axis

			and (

				state.Axis:IsHoldingAxis()

				or state.Axis:IsBlenderGrabMode()

				or state.Axis:IsBlenderRotateMode()

			)

		then

			if shortcuts.matches("Cancel", input) then

				pendingActiveTool = nil

				project.cancelCurrentManipulation()

				return

			end



			if

				input.UserInputType == Enum.UserInputType.MouseButton1

				or shortcuts.matches("ConfirmTransform", input)

				or shortcuts.matches("ConfirmTransformAlternate", input)

			then

				pendingActiveTool = nil

				finalizeCurrentManipulation()

				return

			end

		end



		if state.PivotEditor and state.PivotEditor.input(input, gameProcessed) then

			return

		end



		if require("sceneSync").keyboard(input) then

			return

		end



		if state.CameraTargets and state.CameraTargets.input(input, gameProcessed) then

			return

		end



		if state.GreasePencil and state.GreasePencil.isDrawing() then

			return

		end



		if state.PoseSliders and state.PoseSliders.isEditing() then

			return

		end

		if state.FaceHandles and state.FaceHandles.input(input, gameProcessed) then

			return

		end

		if state.PropertyGizmo and state.PropertyGizmo.input(input, gameProcessed) then

			return

		end



		if state.EffectHandles and state.EffectHandles.input(input, gameProcessed) then

			return

		end



		if state.CameraControls and state.CameraControls.input(input) then

			return

		end



		if state.CameraPreview and state.CameraPreview.hasFocus() then

			return

		end



		if require("visibility").bonesHidden() then

			return

		end



		if state.GraphEditor and state.GraphEditor.hasFocus() then

			return

		end



		if state.ImagePreviewer and state.ImagePreviewer.hasFocus() then

			return

		end



		if state.ExportResults and state.ExportResults.hasFocus() then

			return

		end



		if not ui.isViewportActive() then

			return

		end



		if input.UserInputType == Enum.UserInputType.MouseButton1 then

			if

				not userInputService:GetViewportMouseLocation()

				or userInputService.isUIInput(input)

				or userInputService.pointerOverUI()

			then

				return

			end



			if state.Timeline:IsPointOverEventUI(userInputService:GetViewportMouseLocation()) then

				return

			end



			if state.Timeline:IsDraggingPlayhead() then

				return

			end



			if

				state.Axis:IsHoldingAxis()

				or state.Axis:IsBlenderGrabMode()

				or state.Axis:IsBlenderRotateMode()

			then

				finalizeCurrentManipulation()

				return

			end

		end



		local focusedTextBox = userInputService:GetFocusedTextBox()

		if focusedTextBox then

			return

		end



		if state.Axis:ConstrainTransform(input) then

			return

		end



		if

			shortcuts.matches("Cancel", input)

			and (

				state.Axis:IsHoldingAxis()

				or state.Axis:IsBlenderGrabMode()

				or state.Axis:IsBlenderRotateMode()

			)

		then

			project.cancelCurrentManipulation()

			return

		end



		if

			(

				shortcuts.matches("ConfirmTransform", input)

				or shortcuts.matches("ConfirmTransformAlternate", input)

			) and (state.Axis:IsBlenderGrabMode() or state.Axis:IsBlenderRotateMode())

		then

			finalizeCurrentManipulation()

			return

		end



		if gameProcessed then

			return

		end



		if input.UserInputType ~= Enum.UserInputType.MouseButton1 then

			return

		end



		if userInputService.pointerInWidget() then

			return

		end



		viewportPress = input

		if require("sceneSync").input(userInputService:GetViewportMouseLocation()) then

			return

		end



		if #state.getAllRigs() == 0 then

			local additive = userInputService:IsKeyDown(Enum.KeyCode.LeftControl)

				or userInputService:IsKeyDown(Enum.KeyCode.RightControl)

				or userInputService:IsKeyDown(Enum.KeyCode.LeftShift)

				or userInputService:IsKeyDown(Enum.KeyCode.RightShift)

			connectionsValue.selectInBlankFile(state.mouse and state.mouse.Target, additive)

			return

		end



		if

			origin.hit(workspace.CurrentCamera, userInputService:GetViewportMouseLocation())

			and not state.Axis:GetAxisUnderMouse()

		then

			local item = state.Rig._originItem

			if item then

				state.Rig:SetSingleItemSelection(item)

			end



			if origin.beginDrag(userInputService:GetViewportMouseLocation()) then

				return

			end

		end



		local selectedBone = state.Axis:GetSelectedBone()



		if selectedBone then

			local axis = state.Axis:GetAxisUnderMouse()

			if axis then

				state.ignoreSelectionChanged = true

				selection:Set({})

				state.ignoreSelectionChanged = false



				state.mouseDownTime = tick()

				state.mouseDownAxisPart = axis

				state.mouseDownSelectedBone = selectedBone

				state.mouseDownMousePos = userInputService:GetViewportMouseLocation()

				state.scoreDragStarted = false



				if state.pendingScoreHoldConnection then

					state.pendingScoreHoldConnection:Disconnect()

					state.pendingScoreHoldConnection = nil

				end



				if axis.Name ~= "SCore" then

					local selectedPart = state.Rig:GetPartFromBone(state.currentRig, selectedBone)

					local motor = selectedPart

							and state.Rig:GetMotorForPart(state.currentRig, selectedPart)

						or nil

					local success = state.Axis:StartDrag(axis, state.mouseDownMousePos)



					if success then

						state.manipulationMotor = motor

						state.manipulationStartC0 = motor and motor.C0 or nil



						state.manipulationMotors = {}

						for _, b in ipairs(state.Axis:GetSelectedBones()) do

							local p = state.Rig:GetPartFromBone(state.currentRig, b)

							local m = p and state.Rig:GetMotorForPart(state.currentRig, p) or nil

							if p and m then

								table.insert(state.manipulationMotors, {

									part = p,

									motor = m,

									startC0 = m.C0,

								})

							end

						end



						project.appendIKManipulationEntries(state.manipulationMotors)



						return

					end



					return

				else

					state.pendingScoreHoldConnection = runService.Heartbeat:Connect(function()

						if require("visibility").bonesHidden() then

							return

						end



						if

							not state.mouseDownAxisPart

							or state.mouseDownAxisPart ~= axis

							or state.scoreDragStarted

						then

							if state.pendingScoreHoldConnection then

								state.pendingScoreHoldConnection:Disconnect()

								state.pendingScoreHoldConnection = nil

							end



							return

						end



						if tick() - state.mouseDownTime >= config.Behavior.ScoreHoldThreshold then

							project.beginScoreDrag(axis)

						end

					end)



					return

				end

			end

		end



		if

			selectedBone

			and require("preferences").get("ActiveToolDrag")

			and not userInputService:IsKeyDown(Enum.KeyCode.LeftControl)

			and not userInputService:IsKeyDown(Enum.KeyCode.RightControl)

			and not userInputService:IsKeyDown(Enum.KeyCode.LeftShift)

			and not userInputService:IsKeyDown(Enum.KeyCode.RightShift)

		then

			local hit = state.Axis:GetBoneUnderMouse()

			if hit and hit ~= selectedBone then

				selectViewportClick()

				return

			end



			pendingActiveTool = {

				start = userInputService:GetViewportMouseLocation(),

				bone = selectedBone,

				mode = state.GizmoMode,

				moved = false,

			}

			pendingActiveTool.started = beginActiveTool(pendingActiveTool)

			if not pendingActiveTool.started then

				pendingActiveTool = nil

				selectViewportClick()

			end



			return

		end



		if

			not state.Axis:GetBoneUnderMouse()

			and viewportSelection.begin(userInputService:GetViewportMouseLocation())

		then

			return

		end



		selectViewportClick()

	end)



	connect(userInputService.InputChanged, function(input)

		if viewportSelection.active() then

			if input.UserInputType == Enum.UserInputType.MouseMovement then

				viewportSelection.move(userInputService:GetViewportMouseLocation())

			end



			return

		end



		if state.LoadingProject or state.Timeline:GetState().Exporting then

			return

		end



		if state.PivotEditor and state.PivotEditor.isActive() then

			return

		end



		if state.PropertyGizmo and state.PropertyGizmo.isEditing() then

			return

		end



		if require("visibility").bonesHidden() then

			return

		end



		if state.GraphEditor and state.GraphEditor.isInteracting() then

			return

		end



		if not ui.isViewportActive() then

			return

		end



		if input.UserInputType == Enum.UserInputType.MouseMovement then

			if not userInputService:GetViewportMouseLocation() then

				return

			end



			if origin.moveDrag(userInputService:GetViewportMouseLocation()) then

				return

			end



			if

				pendingActiveTool

				and (userInputService:GetViewportMouseLocation() - pendingActiveTool.start).Magnitude

					>= config.Behavior.ScoreDragStartDistance

			then

				pendingActiveTool.moved = true

			end



			if

				state.mouseDownAxisPart

				and state.mouseDownAxisPart.Name == "SCore"

				and not state.scoreDragStarted

				and state.mouseDownMousePos

			then

				local currentMousePos = userInputService:GetViewportMouseLocation()

				local delta = currentMousePos - state.mouseDownMousePos



				if delta.Magnitude >= config.Behavior.ScoreDragStartDistance then

					project.beginScoreDrag(state.mouseDownAxisPart)

				end

			end



			armatureRuntime.deferInteractive(function()

				if state.Axis:IsHoldingAxis() then

					state.Axis:ProcessDrag(userInputService:GetViewportMouseLocation())

				elseif state.Axis:IsBlenderGrabMode() then

					state.Axis:ProcessBlenderGrab(userInputService:GetViewportMouseLocation())

				elseif state.Axis:IsBlenderRotateMode() then

					state.Axis:QueueBlenderRotateInput(userInputService:GetViewportMouseLocation())

				end

			end)

		end

	end)



	local function releaseViewportPointer(cancelClick)

		if viewportSelection.active() then

			local click = viewportSelection.finish(cancelClick)

			if click then

				selectViewportClick()

			end

		end



		local pending = pendingActiveTool

		pendingActiveTool = nil

		if pending then

			if pending.started then

				if pending.moved or cancelClick then

					finalizeCurrentManipulation()

				end

			elseif

				not cancelClick

				and ui.isViewportActive()

				and not userInputService.pointerOverUI()

			then

				selectViewportClick()

			end

		end



		origin.endDrag(false)

		state.Timeline:SetDraggingPlayhead(false)



		local releasedAxis = state.mouseDownAxisPart

		local heldTime = tick() - state.mouseDownTime

		local didScoreDrag = state.scoreDragStarted



		if state.pendingScoreHoldConnection then

			state.pendingScoreHoldConnection:Disconnect()

			state.pendingScoreHoldConnection = nil

		end



		if releasedAxis and releasedAxis.Name == "SCore" then

			if didScoreDrag then

				finalizeCurrentManipulation()

			end



			state.mouseDownAxisPart = nil

			state.mouseDownSelectedBone = nil

			state.mouseDownMousePos = nil

			state.scoreDragStarted = false

			return

		end



		if releasedAxis and releasedAxis.Name ~= "SCore" then

			finalizeCurrentManipulation()

			state.Axis:UpdateHover()

		end



		state.mouseDownAxisPart = nil

		state.mouseDownSelectedBone = nil

		state.mouseDownMousePos = nil

		state.scoreDragStarted = false

	end



	connect(userInputService.InputEnded, function(input)

		if input.UserInputType == Enum.UserInputType.MouseButton1 and viewportPress ~= nil then

			viewportPress = nil

			releaseViewportPointer()

		end

	end)

	connect(userInputService.WindowFocusReleased, function()

		viewportPress = nil

		releaseViewportPointer(true)

		if

			state.Axis:IsHoldingAxis()

			or state.Axis:IsBlenderGrabMode()

			or state.Axis:IsBlenderRotateMode()

		then

			finalizeCurrentManipulation()

		end

	end)



	connect(runService.Heartbeat, function()

		if not viewportPress then

			return

		end

		local status = viewportPress.UserInputState

		if status == Enum.UserInputState.End or status == Enum.UserInputState.Cancel then

			viewportPress = nil

			releaseViewportPointer(status == Enum.UserInputState.Cancel)

		end

	end)

	connect(runService.Heartbeat, viewportSelection.validate)

	connect(userInputService.InputBegan, function(input)

		if

			input.UserInputType == Enum.UserInputType.MouseButton1

			or input.UserInputType == Enum.UserInputType.Keyboard

		then

			connectionsValue.noteNativeEdit(selection:Get())

		end

	end)

	connect(userInputService.WindowFocusReleased, function()

		nativeEditUntil, nativeEditObjects = 0, {}

	end)

	connect(runService.Heartbeat, connectionsValue.stepRecording)



	local eventConnection



	local function stopEventPlayback()

		if eventConnection then

			eventConnection:Disconnect()

			eventConnection = nil

		end



		eventPlayback.clear()

	end



	connect(ui.EclipseGUI.Destroying, stopEventPlayback)

	connect(ui.ClosingEvent.Event, stopEventPlayback)

	eventConnection = connect(runService.PreRender, connectionsValue.stepPlayback)



	connect(runService.RenderStepped, function()

		connectionsValue.updateTransformVisibility()

		if state.LoadingProject or state.Timeline:GetState().Exporting then

			return

		end



		state.Timeline:UpdateKeyframeHover()

		if require("visibility").bonesHidden() then

			return

		end



		if not ui.isViewportActive() then

			return

		end



		if

			not state.Timeline:GetState().Playing

			and state.GraphEditor

			and state.GraphEditor.isNavigating()

		then

			return

		end



		if state.Axis:IsBlenderRotateMode() then

			state.Axis:FlushBlenderRotateInput()

		else

			state.Axis:RefreshRotationModifiers()

		end



		local manipulating = state.Axis:IsHoldingAxis()

			or state.Axis:IsBlenderGrabMode()

			or state.Axis:IsBlenderRotateMode()

		if manipulating then

			require("target").syncChildren()

			for _, rig in ipairs(state.getAllRigs()) do

				if armatureRuntime.isRig(rig) then

					armatureRuntime.evaluate(rig)

				else

					boneIk.syncDeform(rig)

					boneIk.solveAllForRig(rig)

					limbIk.apply(rig, state.Timeline:GetState().CurrentTime, false)

				end

			end

		end



		local raw = state.Timeline:GetState()

		local playbackHidden = raw.Playing and not raw.Recording

		for _, rig in ipairs(state.getAllRigs()) do

			state.Rig:UpdateBonesFollowRig(rig, playbackHidden and not cameraRig.isRig(rig))

		end



		if

			not state.WorkspaceSelection

			and not (state.GraphEditor and state.GraphEditor.hasFocus())

		then

			state.Axis:UpdateHover()

		end

	end)



	connect(workspace:GetPropertyChangedSignal("CurrentCamera"), function()

		if state.currentRig and ui.isViewportActive() then

			task.defer(function()

				state.Axis:InvalidateAxisCache()

				state.Axis:SetCurrentRig(state.currentRig)

				for _, rig in ipairs(state.getAllRigs()) do

					state.Rig:CreateBonesForRig(rig)

				end



				if state.Axis:GetSelectedBone() then

					state.Axis:RefreshAxis()

				end

			end)

		end

	end)



	connect(ui.EclipseGUI:GetPropertyChangedSignal("Enabled"), function()

		local enabled = ui.EclipseGUI.Enabled

		local timeline = state.Timeline:GetState()

		if timeline.Exporting then

			timeline.Exporting.Cancelled = true

			local deadline = os.clock() + 10

			repeat

				task.wait()

			until not timeline.Exporting or not ui.EclipseGUI.Parent or os.clock() > deadline

			if not ui.EclipseGUI.Parent or ui.EclipseGUI.Enabled ~= enabled then

				return

			end

		end



		if not ui.EclipseGUI.Enabled then

			local function reopened()

				return not ui.EclipseGUI.Parent or ui.EclipseGUI.Enabled

			end



			local function teardown()

				if reopened() then

					return

				end



				local ok, problem = pcall(function()

					clearRotationInput()

					project.stopAllAnimations()

					project.suspendPreview()



					ui.PluginActiveBool.Value = false



					state.Axis:SelectBone(nil)

					state.Axis:ClearAxis()



					for _, rig in ipairs(state.getAllRigs()) do

						local bonesFolder = state.Rig:GetBonesFolder(rig)

						if bonesFolder then

							bonesFolder.Parent = nil

						end



						state.Rig:LockRigLimbs(rig, false)

					end



					state.Rig:CleanUpOldLockedRigs()

					pcall(function()

						armatureImport.stashAll()

					end)

				end)

				if not ok then

					warn("[Eclipse] Close cleanup: " .. tostring(problem))

				end

			end



			workBudget.wait(2, reopened)

			if reopened() then

				return

			end



			teardown()

			if workBudget.busy() then

				task.spawn(function()

					workBudget.wait(60, reopened)

					teardown()

				end)

			end

		else

			windowFx.pop(ui.AnimatorFrame.Visible and ui.AnimatorFrame or ui.PrimaryFrame)



			if state.currentRig then

				workBudget.run(function()

					for _, rig in ipairs(state.getAllRigs()) do

						armatureImport.restore(rig)

						state.Rig:LockRigLimbs(rig, true)

						state.Timeline:ApplyPoseAtTime(

							rig,

							state.Timeline:GetState().CurrentTime,

							{ OnlyRig = true }

						)

						for _, motor in require("parenting").collectMotors(rig) do

							state.lastCFrames[motor] = motor.C0

						end



						state.Rig:CreateBonesForRig(rig)

					end



					state.Axis:SetCurrentRig(state.currentRig)

					state.Timeline:BuildTimelineUI(project.getCurrentRig)

					state.Timeline:UpdatePlayhead()

					state.Rig:BuildRigHierarchy(state.currentRig)

					state.Timeline:RebuildAllTimelineKeyframeButtons(

						ui.TrackContainer,

						state.UIHelpers and state.UIHelpers.SanitizeName

							or function(str)

								return tostring(str or ""):gsub("%s+", "")

							end

					)



					if ui.AnimatorFrame.Visible then

						ui.PluginActiveBool.Value = true

					end

				end)

			end

		end

	end)

end



connectionsValue.attach = attach



return connectionsValue

