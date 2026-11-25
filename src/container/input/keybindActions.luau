-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local userInputService = require("userInputService")

local state = require("state")
local ui = require("ui")
local project = require("project")
local notification = require("notification")
local keybinds = require("keybinds")
local keyframeMenu = require("keyframeMenu")

local graphEditor = require("graphEditor")
local keybindActions = {}

local registered = false

local function register()
	if registered then
		return
	end

	registered = true
	for action, pref in
		{ ToggleCameraWASD = "DisableCameraWASD", ToggleCameraQE = "DisableCameraQE" }
	do
		keybinds.bind(action, function()
			if not ui.isAnimatorActive() then
				return
			end

			local prefs = require("preferences")
			local value = not prefs.get(pref)
			if prefs.set(pref, value) then
				notification.show(
					"CAMERA MOVEMENT",
					(pref == "DisableCameraWASD" and "WASD" or "Q/E")
						.. (value and " movement disabled" or " movement enabled")
				)
			end
		end)
	end

	local function actionJumpKeyframeLeft()
		project.jumpToNearestSelectedLimbKeyframe("Left")
	end

	local function actionJumpKeyframeRight()
		project.jumpToNearestSelectedLimbKeyframe("Right")
	end

	local function actionCutKeyframes()
		if not ui.isAnimatorActive() then
			return
		end

		if state.Timeline:CutSelectedKeyframes() then
			state.currentProjectSaved = false
			notification.show("NOTIFICATION", "Cut keyframes", 1.5, "KeyframeAction")
		end
	end

	local function actionCopyKeyframes()
		if not ui.isAnimatorActive() then
			return
		end

		local copied = state.Timeline:CopySelectedKeyframes()
		if copied then
			notification.show("NOTIFICATION", "Copied keyframes", 1.5, "KeyframeAction")
		end
	end

	local function actionPasteKeyframes()
		if not ui.isAnimatorActive() then
			return
		end

		local ok = state.Timeline:PasteKeyframes()
		if ok then
			state.currentProjectSaved = false
			notification.show("NOTIFICATION", "Pasted keyframes", 1.5, "KeyframeAction")
		end
	end

	local function actionResetMotorPosition()
		project.resetSelectedMotorPositions()
	end

	local function actionResetMotorOrientation()
		project.resetSelectedMotorOrientations()
	end

	local function actionTogglePlayback()
		require("visibility").togglePlayback()
	end

	local function actionRecordKeyframe()
		project.recordKeyframesForAllSelected()
	end

	local function actionToggleBlenderGrab()
		if not ui.isTransportActive() then
			return
		end

		if state.Timeline:IsBlenderKeyframeTransformActive() then
			if state.Timeline:GetBlenderKeyframeTransformMode() == "move" then
				state.Timeline:CancelBlenderKeyframeTransform()
			end

			return
		end

		if
			(state.Timeline:IsMouseOverPluginAnimator() or ui.cameraTimelineOwnsKeyboard())
			and (
				#state.Timeline:GetSelectedKeyframesList() > 0
				or state.Timeline:HasAnySelectedChannelKeyframes()
			)
		then
			state.Timeline:StartBlenderKeyframeMove()
			return
		end

		if require("sceneSync").start("Move") then
			return
		end

		if state.PropertyGizmo and state.PropertyGizmo.start("move") then
			return
		end

		if ui.isViewportActive() and state.Axis:GetSelectedBone() then
			local selectedBone = state.Axis:GetSelectedBone()
			local selectedPart = selectedBone
					and state.Rig:GetPartFromBone(state.currentRig, selectedBone)
				or nil
			local motor = selectedPart and state.Rig:GetMotorForPart(state.currentRig, selectedPart)
				or nil

			if not state.Axis:IsBlenderGrabMode() then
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
			end

			state.Axis:ToggleBlenderGrab(userInputService:GetViewportMouseLocation())
		end
	end

	local function actionStartBlenderRotate()
		if not ui.isTransportActive() then
			return
		end

		local camera = state.CameraPreview
		if camera and camera.hasBoneTarget() then
			if require("blenderEdit").blocked() or state.Timeline:GetState().Playing
				or state.Timeline:IsExportLocked() or state.PhysicsSimulating or state.Axis:IsHoldingAxis()
			then
				return
			end
		elseif (state.EffectHandles and state.EffectHandles.start())
			or require("sceneSync").start("Scale")
			or (state.PropertyGizmo and state.PropertyGizmo.start())
			or (state.CameraControls and state.CameraControls.start())
		then
			return
		end

		if
			not ui.isViewportActive()
			or not state.currentRig
			or not state.Axis
			or not state.Timeline
		then
			return
		end

		if state.Axis:IsBlenderGrabMode() then
			return
		end

		if state.Timeline:IsBlenderKeyframeTransformActive() then
			return
		end

		if ui.isViewportActive() and state.Axis:GetSelectedBone() then
			local selectedBone = state.Axis:GetSelectedBone()
			local selectedPart = selectedBone
					and state.Rig:GetPartFromBone(state.currentRig, selectedBone)
				or nil
			local motor = selectedPart and state.Rig:GetMotorForPart(state.currentRig, selectedPart)
				or nil

			if state.Axis:IsBlenderRotateMode() then
				state.Axis:EnterTrackballRotate()
			else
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

				state.Axis:StartBlenderRotate(userInputService:GetViewportMouseLocation(), false)
			end
		end
	end

	local function actionToggleGizmoMode()
		if state.ScaleGizmo then
			state.ScaleGizmo.disable()
		end

		if not ui.isViewportActive() then
			return
		end

		if require("sceneSync").toggleMode() then
			return
		end

		if state.GizmoMode == "Position" then
			project.updateGizmoMode("Rotation")
		else
			project.updateGizmoMode("Position")
		end
	end

	local function actionSetGizmoMode(mode)
		if not ui.isViewportActive() or require("blenderEdit").blocked() then
			return
		end

		local axis = state.Axis
		if
			not axis
			or state.PhysicsSimulating
			or (state.Timeline:GetState().Playing and not state.Timeline:GetState().Recording)
			or axis:IsHoldingAxis()
			or axis:IsBlenderGrabMode()
			or axis:IsBlenderRotateMode()
			or state.PropertyGizmo and state.PropertyGizmo.isEditing()
			or state.Timeline:IsBlenderKeyframeTransformActive()
		then
			return
		end

		if state.ScaleGizmo then
			state.ScaleGizmo.disable()
		end

		if state.claimViewport then
			state.claimViewport()
		end
		project.updateGizmoMode(mode)
	end

	local function actionToggleAxisSpace()
		if not ui.isViewportActive() then
			return
		end

		if not state.Axis or not state.Axis.ToggleAxisSpace then
			return
		end

		if
			state.Axis:IsBlenderGrabMode()
			or state.Axis:IsBlenderRotateMode()
			or state.Axis:IsHoldingAxis()
		then
			return
		end

		local newSpace = state.Axis:ToggleAxisSpace()
		notification.show("AXIS SPACE", "Axis space: " .. newSpace)
	end

	local function actionToggleOnionSkin()
		if not ui.AnimatorFrame.Visible or not state.currentRig then
			return
		end

		if not state.OnionSkin then
			return
		end

		state.OnionSkin:Toggle()
	end

	local function actionApplyOnionSkin()
		if not ui.AnimatorFrame.Visible or not state.currentRig then
			return
		end

		if not state.OnionSkin then
			return
		end

		if not state.OnionSkin:IsActive() then
			return
		end

		state.OnionSkin:ApplyToRig()
	end

	local function actionOpenKeyframeMenu()
		if not ui.isAnimatorActive() or not state.Timeline then
			return
		end

		local list = state.Timeline:GetSelectedKeyframesList()
		local hasChannelKfs = state.Timeline:HasAnySelectedChannelKeyframes()
		if (list and #list > 0) or hasChannelKfs then
			keyframeMenu.open(userInputService:GetMouseLocation())
		else
			if keyframeMenu.openSecondary then
				keyframeMenu.openSecondary(userInputService:GetMouseLocation())
			end
		end
	end

	local function actionToggleBlenderScale()
		if state.Timeline:IsBlenderKeyframeTransformActive() then
			if state.Timeline:GetBlenderKeyframeTransformMode() == "scale" then
				state.Timeline:CancelBlenderKeyframeTransform()
			end

			return
		end

		if (state.Timeline:IsMouseOverPluginAnimator() or ui.cameraTimelineOwnsKeyboard()) then
			if
				#state.Timeline:GetSelectedKeyframesList() > 0
				or state.Timeline:HasAnySelectedChannelKeyframes()
			then
				state.Timeline:StartBlenderKeyframeScale()
			end
		elseif ui.isViewportActive() and state.ScaleGizmo then
			state.ScaleGizmo.start()
		end
	end

	keybinds.bind("FocusSelection", function()
		if not ui.isAnimatorActive() or not state.Rig or not state.Axis then
			return
		end

		if
			state.Axis:IsHoldingAxis()
			or state.Axis:IsBlenderGrabMode()
			or state.Axis:IsBlenderRotateMode()
		then
			return
		end

		local focus = require("focus")
		if state.CameraPreview and state.CameraPreview.isFull() then
			return
		end

		focus.focus(focus.targets(state), workspace.CurrentCamera, function()
			return ui.isAnimatorActive()
				and not (state.CameraPreview and state.CameraPreview.isFull())
				and not state.Axis:IsHoldingAxis()
				and not state.Axis:IsBlenderGrabMode()
				and not state.Axis:IsBlenderRotateMode()
		end)
	end)

	local splitWindow

	local function canSplit()
		return ui.isAnimatorActive()
			and state.currentRig
			and not state.Timeline:IsExportLocked()
			and not state.Timeline:IsBlenderKeyframeTransformActive()
			and not state.Axis:IsHoldingAxis()
			and not state.Axis:IsBlenderGrabMode()
			and not state.Axis:IsBlenderRotateMode()
	end

	keybinds.bind("SplitKeyframes", function()
		if canSplit() and not splitWindow then
			state.Timeline:SplitSelectedKeyframes()
		end
	end)
	keybinds.bind("SplitStride", function()
		if not canSplit() then
			return
		end

		if splitWindow then
			splitWindow:close(true)
		end

		local tool = require("tool")
		local window = tool.new(
			{ ScreenGui = ui.EclipseGUI },
			"EclipseSplitStride",
			"SPLIT STRIDE",
			Vector2.new(260, 126),
			false,

			function()
				splitWindow = nil
			end
		)
		splitWindow = window
		tool.label(
			window.frame,
			"Label",
			"FRAMES",
			UDim2.fromOffset(12, 41),
			UDim2.fromOffset(76, 24)
		)
		local field = tool.field(
			window.frame,
			"Stride",
			state.Timeline:GetState().SplitStride or 3,
			UDim2.fromOffset(94, 41),
			UDim2.fromOffset(154, 26)
		)

		local function confirm()
			local value = tonumber(field.Text)
			if not value or value ~= value or value == math.huge or value < 1 or value % 1 ~= 0 then
				notification.show("SPLIT STRIDE", "Enter a whole number of frames, at least 1.")
				return
			end

			state.Timeline:GetState().SplitStride = value
			window:close()
		end

		tool.button(
			window.frame,
			"Confirm",
			"CONFIRM",
			UDim2.fromOffset(134, 86),
			UDim2.fromOffset(114, 26),
			confirm
		)
		table.insert(
			window.connections,
			field.FocusLost:Connect(function(enter)
				if enter then
					confirm()
				end
			end)
		)

		local function closeIfInactive()
			if not ui.isAnimatorActive() then
				window:close(true)
			end
		end

		table.insert(
			window.connections,
			ui.AnimatorFrame:GetPropertyChangedSignal("Visible"):Connect(closeIfInactive)
		)
		table.insert(
			window.connections,
			ui.EclipseGUI:GetPropertyChangedSignal("Enabled"):Connect(closeIfInactive)
		)
		table.insert(
			window.connections,
			ui.EclipseGUI.Destroying:Connect(function()
				window:close(true)
			end)
		)
		table.insert(
			window.connections,
			userInputService.InputBegan:Connect(function(input)
				if input.KeyCode == Enum.KeyCode.Escape then
					window:close()
				end
			end)
		)
		task.defer(function()
			if not window.closed then
				field:CaptureFocus()
			end
		end)
	end)
	keybinds.bind("StepSingleFrameLeft", function()
		project.stepFrame("Left", 1)
	end)
	keybinds.bind("StepSingleFrameRight", function()
		project.stepFrame("Right", 1)
	end)
	keybinds.bind("JumpSingleKeyframeLeft", function()
		project.jumpToNearestSelectedLimbKeyframe("Left", false, 1)
	end)
	keybinds.bind("JumpSingleKeyframeRight", function()
		project.jumpToNearestSelectedLimbKeyframe("Right", false, 1)
	end)
	keybinds.bind("StepFrameLeft", function()
		project.stepFrame("Left")
	end)
	keybinds.bind("StepFrameRight", function()
		project.stepFrame("Right")
	end)
	keybinds.bind("JumpToStart", project.jumpToStart)
	keybinds.bind("JumpKeyframeLeft", actionJumpKeyframeLeft)
	keybinds.bind("JumpKeyframeRight", actionJumpKeyframeRight)
	keybinds.bind("CutKeyframes", actionCutKeyframes)
	keybinds.bind("CopyKeyframes", actionCopyKeyframes)
	keybinds.bind("PasteKeyframes", actionPasteKeyframes)
	for action, mode in { StretchFrames = "stretch", FillFrames = "fill" } do
		keybinds.bind(action, function()
			if ui.isAnimatorActive() then
				require("fill").open(mode)
			end
		end)
	end

	keybinds.bind("StudioSelection", function()
		if ui.isAnimatorActive() and state.setWorkspaceSelection then
			state.setWorkspaceSelection(true, true)
		end
	end)
	keybinds.bind("ResetScale", function()
		if ui.isAnimatorActive() then
			require("propertyEditing").reset()
		end
	end)
	keybinds.bind("ResetMotorPosition", actionResetMotorPosition)
	keybinds.bind("ResetMotorOrientation", actionResetMotorOrientation)
	keybinds.bind("RecordKeyframe", actionRecordKeyframe)
	keybinds.bind("RecordAllTracks", project.recordAllTrackKeyframes)
	keybinds.bind("TogglePlayback", actionTogglePlayback)
	keybinds.bind("HideSelectedBones", function()
		if ui.isAnimatorActive() then
			require("organization").hideSelectedBones()
		end
	end)
	keybinds.bind("UnhideAllBones", function()
		if ui.isAnimatorActive() then
			require("organization").unhideBones()
		end
	end)
	keybinds.bind("ToggleBlenderGrab", actionToggleBlenderGrab)
	keybinds.bind("ToggleBlenderScale", actionToggleBlenderScale)
	keybinds.bind("StartBlenderRotate", actionStartBlenderRotate)
	keybinds.bind("ToggleGizmoMode", actionToggleGizmoMode)
	keybinds.bind("SetPositionGizmo", function()
		actionSetGizmoMode("Position")
	end)
	keybinds.bind("SetRotationGizmo", function()
		actionSetGizmoMode("Rotation")
	end)
	keybinds.bind("ToggleScaleGizmo", function()
		if ui.isAnimatorActive() and state.ScaleGizmo then
			state.ScaleGizmo.toggle()
		end
	end)
	keybinds.bind("ToggleAxisSpace", actionToggleAxisSpace)
	keybinds.bind("ToggleOnionSkin", actionToggleOnionSkin)
	keybinds.bind("ApplyOnionSkin", actionApplyOnionSkin)
	keybinds.bind("OpenKeyframeMenu", actionOpenKeyframeMenu)
	keybinds.bind("ToggleGraphEditor", graphEditor.toggle)
	keybinds.bind("CycleCameraGrid", function()
		if ui.isAnimatorActive() and state.CameraPreview then
			state.CameraPreview.cycleComposition()
		end
	end)
	keybinds.bind("RotateCameraGrid", function()
		if ui.isAnimatorActive() and state.CameraPreview then
			state.CameraPreview.rotateComposition()
		end
	end)
	keybinds.bind("ToggleCameraGrid", function()
		if ui.isAnimatorActive() and state.CameraPreview then
			state.CameraPreview.toggleMainGrid()
		end
	end)
end

keybindActions.register = register

return keybindActions
