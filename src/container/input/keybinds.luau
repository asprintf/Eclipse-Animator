--!strict
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end
-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local shortcuts = require("shortcuts")

local userInputService = require("userInputService")
local nativeInput = game:GetService("UserInputService")
local runService = game:GetService("RunService")

local bindings = require("bindings")

local graphRootState = require("state")
local keybinds = {}

local heldKeys: { [Enum.KeyCode]: boolean } = {}
local firedCombos: { [Enum.KeyCode]: boolean } = {}
local actionCallbacks: { [string]: () -> () } = {}
local connections: { RBXScriptConnection } = {}
local initialized = false
local lifecycle = 0
local polledKeys = {}
local pressInputs = {}
local repeats = {}
local configured = {}

local observedPress = setmetatable({}, { __mode = "k" })
local unsubscribe
local studioActions = {}
local eventOnlyKeys = {
	[Enum.KeyCode.CapsLock] = true,
	[Enum.KeyCode.NumLock] = true,
	[Enum.KeyCode.ScrollLock] = true,
}
local repeatActions = {
	StepSingleFrameLeft = true,
	StepSingleFrameRight = true,
	JumpSingleKeyframeLeft = true,
	JumpSingleKeyframeRight = true,
	StepFrameLeft = true,
	StepFrameRight = true,
	JumpKeyframeLeft = true,
	JumpKeyframeRight = true,
}
local cameraActions = {
	StepSingleFrameLeft = true,
	StepSingleFrameRight = true,
	JumpSingleKeyframeLeft = true,
	JumpSingleKeyframeRight = true,
	JumpToStart = true,
	StepFrameLeft = true,
	StepFrameRight = true,
	JumpKeyframeLeft = true,
	JumpKeyframeRight = true,
	StartBlenderRotate = true,
	ToggleBlenderGrab = true,
	ToggleBlenderScale = true,
	ToggleScaleGizmo = true,
	ToggleGizmoMode = true,
	SetPositionGizmo = true,
	SetRotationGizmo = true,
	ToggleAxisSpace = true,
	ResetScale = true,
	ResetMotorPosition = true,
	ResetMotorOrientation = true,
	RecordKeyframe = true,
	RecordAllTracks = true,
	ToggleCameraGrid = true,
	CycleCameraGrid = true,
	RotateCameraGrid = true,
}
local gridActions = {
	ToggleCameraGrid = true,
	CycleCameraGrid = true,
	RotateCameraGrid = true,
}
local digitNames = {
	Zero = true,
	One = true,
	Two = true,
	Three = true,
	Four = true,
	Five = true,
	Six = true,
	Seven = true,
	Eight = true,
	Nine = true,
}
for n = 0, 9 do
	digitNames["Keypad" .. n] = true
end

local function releaseComboLocksForKey(releasedKey)
	firedCombos[releasedKey] = nil
	repeats[releasedKey] = nil
end

local function bind(action: string, callback: () -> ())
	actionCallbacks[action] = callback
end

local function unbind(action: string)
	actionCallbacks[action] = nil
end

local function isHeld(key: Enum.KeyCode): boolean
	return heldKeys[key] == true
end

local function dispatch(
	input: InputObject,
	gameProcessed: boolean,
	repeating: string?,
	studioAction: string?
): boolean
	if graphRootState.LimbPointSetupActive then
		return true
	end
	local pencil = graphRootState.GreasePencil
	if pencil and pencil.claimsKey and pencil.claimsKey(input) then
		return true
	end
	if
		graphRootState.ViewportBoxSelecting
		or graphRootState.WorkspaceSelection and not shortcuts.matches("StudioSelection", input)
	then
		return false
	end

	if
		shortcuts.matches("TogglePresentation", input)
		or shortcuts.matches("ToggleHUD", input)
		or shortcuts.matches("CycleCamera", input)
		or shortcuts.matches("ToggleCameraView", input)
	then
		return false
	end

	if not require("ui").isTransportActive() then
		return false
	end

	local camera = graphRootState.CameraPreview
	local timelineShown = graphRootState.isCameraTimelineShown()
	if timelineShown and not require("ui").isAnimatorActive() then
		return false
	end
	local timelineInput = timelineShown and require("ui").cameraTimelineOwnsKeyboard()
	local poseShortcut = camera and camera.isFull()
		and (shortcuts.matches("ToggleBlenderGrab", input) or shortcuts.matches("StartBlenderRotate", input))
	if poseShortcut and not timelineInput and not camera.hasTransformSelection() then
		return require("visibility").input(input, heldKeys)
	end

	local navigation = graphRootState.BlenderNavigation
	if navigation then
		if navigation.isDragging() and not shortcuts.matches("TogglePlayback", input) then
			return false
		end

		if
			navigation.isWalkingInput
			and not timelineInput
			and navigation.isWalkingInput(input)
			and not shortcuts.matches("TogglePlayback", input)
			and not shortcuts.matches("ToggleCameraWASD", input)
			and not shortcuts.matches("ToggleCameraQE", input)
		then
			return false
		end
	end

	if graphRootState.PhysicsDisplay and graphRootState.PhysicsDisplay.isEditing() then
		return false
	end

	if
		graphRootState.PropertyGizmo
		and graphRootState.PropertyGizmo.isEditing()
		and not shortcuts.matches("StartBlenderRotate", input)
	then
		return false
	end

	if graphRootState.CameraControls and graphRootState.CameraControls.isEditing() then
		return false
	end

	if graphRootState.EffectHandles and graphRootState.EffectHandles.isEditing() then
		return false
	end

	if graphRootState.PivotEditor and graphRootState.PivotEditor.isActive() then
		return false
	end

	if graphRootState.GraphEditor and graphRootState.GraphEditor.hasFocus() then
		return false
	end

	if graphRootState.EclipseFXKeys and graphRootState.EclipseFXKeys.claims(input) then
		return false
	end

	if graphRootState.ImagePreviewer and graphRootState.ImagePreviewer.hasFocus() then
		return false
	end

	if graphRootState.ExportResults and graphRootState.ExportResults.hasFocus() then
		return false
	end

	if input.UserInputType ~= Enum.UserInputType.Keyboard then
		return false
	end

	if
		gameProcessed
		and not (
			require("ui").isTransportActive()
			and (
				timelineInput
				or poseShortcut
				or shortcuts.matches("ToggleCameraWASD", input)
				or shortcuts.matches("ToggleCameraQE", input)
				or (navigation and navigation.isReservedInput and navigation.isReservedInput(input))
				or (navigation and navigation.isDragging() and shortcuts.matches(
					"TogglePlayback",
					input
				))
				or shortcuts.matches("StudioSelection", input)
				or shortcuts.matches("TogglePlayback", input)
				or shortcuts.matches("HideSelectedBones", input)
				or shortcuts.matches("UnhideAllBones", input)
				or (shortcuts.matches("ToggleAxisSpace", input) and userInputService.inWidget())
				or shortcuts.matches("StepSingleFrameLeft", input)
				or shortcuts.matches("StepSingleFrameRight", input)
				or shortcuts.matches("JumpSingleKeyframeLeft", input)
				or shortcuts.matches("JumpSingleKeyframeRight", input)
				or shortcuts.matches("StepFrameLeft", input)
				or shortcuts.matches("StepFrameRight", input)
				or shortcuts.matches("JumpToStart", input)
				or shortcuts.matches("JumpKeyframeLeft", input)
				or shortcuts.matches("JumpKeyframeRight", input)
				or shortcuts.matches("OpenKeyframeMenu", input)
				or shortcuts.matches("SetPositionGizmo", input)
				or shortcuts.matches("SetRotationGizmo", input)
				or (
					require("ui").isViewportActive()
					and graphRootState.Axis
					and graphRootState.Axis:GetSelectedBone()
					and (shortcuts.matches("StartBlenderRotate", input) or shortcuts.matches("ToggleBlenderGrab", input))
				)
				or shortcuts.matches("ReverseKeys", input)
				or shortcuts.matches("ReversePaste", input)
				or shortcuts.matches("CopyKeyframes", input)
				or shortcuts.matches("PasteKeyframes", input)
				or shortcuts.matches("CutKeyframes", input)
			)
		)
	then
		return false
	end

	if userInputService:GetFocusedTextBox() or userInputService.isCapturingKeys() then
		return false
	end

	for _, binding in ipairs(bindings) do
		local cb = (
			not graphRootState.CameraPoseMode
			or timelineShown
			or cameraActions[binding.Action]
				and (poseShortcut or not graphRootState.CameraBonesHidden or repeatActions[binding.Action] or binding.Action == "JumpToStart" or gridActions[binding.Action])
		)
			and (not graphRootState.PresentationHidden or graphRootState.CameraPoseMode or repeatActions[binding.Action] or binding.Action == "JumpToStart")
			and binding.Dispatch
			and (not repeating or repeating == binding.Action)
			and actionCallbacks[binding.Action]
		if
			cb
			and (studioAction == binding.Action or not studioAction and shortcuts.matches(
				binding.Action,
				input
			))
			and (repeating or not firedCombos[input.KeyCode])
		then
			firedCombos[input.KeyCode] = true
			if binding.Action == "TogglePlayback" and (timelineShown or graphRootState.HUDHidden) then
				return require("visibility").input(input, heldKeys)
			end
			if
				not repeating
				and not eventOnlyKeys[input.KeyCode]
				and repeatActions[binding.Action]
			then
				repeats[input.KeyCode] =
					{ action = binding.Action, input = input, remaining = 0.35 }
			end

			if navigation and navigation.finishWheel then
				navigation.finishWheel(true)
			end

			cb()
			local paired = binding.Action == "ResetMotorPosition" and "ResetMotorOrientation"
				or binding.Action == "ResetMotorOrientation" and "ResetMotorPosition"
			if paired and actionCallbacks[paired] and shortcuts.matches(paired, input) then
				actionCallbacks[paired]()
			end

			return true
		end
	end

	return false
end

function keybinds.forwardInput(input)
	if not initialized or not require("ui").isTransportActive() then
		return false
	end
	local visibility = require("visibility")
	local previous = firedCombos[input.KeyCode]
	local previousRepeat = repeats[input.KeyCode]
	firedCombos[input.KeyCode] = nil
	visibility.release(input)
	local ok, handled = pcall(function()
		return visibility.input(input) or dispatch(input, false)
	end)
	visibility.release(input)
	repeats[input.KeyCode] = previousRepeat
	firedCombos[input.KeyCode] = previous
	if not ok then
		error(handled, 0)
	end
	return handled == true
end

function keybinds.triggerStudioAction(action)
	if not initialized or (action ~= "StepFrameLeft" and action ~= "StepFrameRight") then
		return false
	end

	if not userInputService.isWindowFocused() or not require("ui").isTransportActive() then
		return false
	end

	local binding = shortcuts.get(action)
	local key = binding and binding.Key and Enum.KeyCode[binding.Key]
		or (action == "StepFrameLeft" and Enum.KeyCode.Six or Enum.KeyCode.Seven)
	for _, command in
		{
			Enum.KeyCode.LeftMeta,
			Enum.KeyCode.RightMeta,
			Enum.KeyCode.LeftSuper,
			Enum.KeyCode.RightSuper,
		}
	do
		if userInputService:IsKeyDown(command) then
			return false
		end
	end
	local alias = binding and binding.Key and shortcuts.aliasKey(action, binding.Key)
	if
		not userInputService:IsKeyDown(key)
		and not (alias and userInputService:IsKeyDown(Enum.KeyCode[alias]))
	then
		return false
	end
	local input = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = key }
	observedPress[key] = true
	return dispatch(input, false, nil, action)
end

local function init()
	if initialized then
		return
	end

	initialized = true
	lifecycle += 1
	local epoch = lifecycle
	local plugin = require("projectData").getPlugin()
	if plugin then
		for _, row in { { "StepFrameLeft", "Previous frame" }, { "StepFrameRight", "Next frame" } } do
			local action = plugin:CreatePluginAction(
				"Eclipse" .. row[1],
				"Eclipse: " .. row[2],
				"Step one frame in the active Eclipse animation",
				"",
				true
			)
			table.insert(studioActions, action)
			table.insert(
				connections,
				action.Triggered:Connect(function()
					keybinds.triggerStudioAction(row[1])
				end)
			)
		end
	end

	table.insert(
		connections,
		nativeInput.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Keyboard then
				observedPress[input] = true
			end
		end)
	)
	table.insert(
		connections,
		userInputService.WindowFocusReleased:Connect(function()
			table.clear(heldKeys)
			table.clear(repeats)
			table.clear(pressInputs)
			for key in configured do
				if userInputService:IsKeyDown(key) then
					polledKeys[key] = true
					firedCombos[key] = true
				end
			end
		end)
	)

	local function refreshBindings()
		table.clear(configured)
		table.clear(repeats)
		for _, id in
			{
				"TogglePlayback",
				"HideSelectedBones",
				"UnhideAllBones",
				"StepSingleFrameLeft",
				"StepSingleFrameRight",
				"JumpSingleKeyframeLeft",
				"JumpSingleKeyframeRight",
				"StepFrameLeft",
				"StepFrameRight",
				"JumpToStart",
				"JumpKeyframeLeft",
				"JumpKeyframeRight",
				"OpenKeyframeMenu",
				"ReverseKeys",
				"ReversePaste",
				"SetPositionGizmo",
				"SetRotationGizmo",
			}
		do
			local value = shortcuts.get(id)
			if value and value.Key and not eventOnlyKeys[Enum.KeyCode[value.Key]] then
				configured[Enum.KeyCode[value.Key]] = true
				local alias = shortcuts.aliasKey(id, value.Key)
				if alias then
					configured[Enum.KeyCode[alias]] = true
				end
			end
		end
	end

	refreshBindings()
	unsubscribe = shortcuts.subscribe(refreshBindings)
	table.insert(
		connections,
		frameProbeConnect("keybinds:906", runService.Heartbeat, function(dt)
			for key, state in repeats do
				if not userInputService:IsKeyDown(key) or not require("ui").isTransportActive() then
					repeats[key] = nil
				else
					state.remaining -= dt
					if
						state.action == "StepFrameLeft"
						or state.action == "StepFrameRight"
						or state.action == "StepSingleFrameLeft"
						or state.action == "StepSingleFrameRight"
					then
						local emitted = 0
						while state.remaining <= 1e-6 and emitted < 4 and repeats[key] == state do
							state.remaining += 1 / 60
							emitted += 1
							if
								not userInputService:IsKeyDown(key)
								or not require("ui").isTransportActive()
								or not dispatch(state.input, true, state.action)
							then
								repeats[key] = nil
							end
						end

						if state.remaining <= 0 then
							state.remaining = 1 / 60
						end
					elseif state.remaining <= 0 then
						state.remaining = 0.09
						if not dispatch(state.input, true, state.action) then
							repeats[key] = nil
						end
					end
				end
			end

			for key in polledKeys do
				if not configured[key] then
					polledKeys[key] = nil
				end
			end

			local pressed
			for key in configured do
				if not userInputService:IsKeyDown(key) then
					polledKeys[key] = nil
					heldKeys[key] = nil
					firedCombos[key] = nil
					repeats[key] = nil
					pressInputs[key] = nil
				elseif not polledKeys[key] then
					polledKeys[key] = true
					if not heldKeys[key] then
						pressInputs[key] = nil
					end

					if require("ui").isTransportActive() then
						dispatch(
							{ UserInputType = Enum.UserInputType.Keyboard, KeyCode = key },
							true
						)
					end
				end
			end
		end)
	)

	table.insert(
		connections,
		userInputService.InputBegan:Connect(function(input, gameProcessed)
			if input.UserInputType == Enum.UserInputType.Keyboard then
				local previous = pressInputs[input.KeyCode]
				if
					previous
					and previous ~= input
					and (
						previous.UserInputState == Enum.UserInputState.End
						or previous.UserInputState == Enum.UserInputState.Cancel
					)
				then
					releaseComboLocksForKey(input.KeyCode)
				end
				observedPress[input] = true
				heldKeys[input.KeyCode] = true
				if eventOnlyKeys[input.KeyCode] then
					releaseComboLocksForKey(input.KeyCode)
				end

				pressInputs[input.KeyCode] = input
			end

			dispatch(input, gameProcessed)
		end)
	)

	table.insert(
		connections,
		userInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Keyboard then
				if firedCombos[input.KeyCode] then
					observedPress[input] = true
				end
				heldKeys[input.KeyCode] = nil
				polledKeys[input.KeyCode] = nil
				pressInputs[input.KeyCode] = nil
				releaseComboLocksForKey(input.KeyCode)
			end
		end)
	)

	table.insert(
		connections,
		nativeInput.InputEnded:Connect(function(input, processed)
			if input.UserInputType ~= Enum.UserInputType.Keyboard then
				return
			end

			local alreadyFired = firedCombos[input.KeyCode]
			task.defer(function()
				if not initialized or lifecycle ~= epoch then
					return
				end

				local key = input.KeyCode
				local observed = observedPress[input] or alreadyFired
				observedPress[input] = nil
				if
					observed
					or not configured[key]
					or input.UserInputState == Enum.UserInputState.Cancel
				then
					return
				end

				if
					not userInputService.isWindowFocused()
					or not require("ui").isTransportActive()
				then
					return
				end

				for _, action in
					{
						"TogglePlayback",
						"StepSingleFrameLeft",
						"StepSingleFrameRight",
						"JumpSingleKeyframeLeft",
						"JumpSingleKeyframeRight",
						"StepFrameLeft",
						"StepFrameRight",
						"JumpKeyframeLeft",
						"JumpKeyframeRight",
						"JumpToStart",
						"SetPositionGizmo",
						"SetRotationGizmo",
					}
				do
					if shortcuts.matches(action, input) then
						dispatch(input, processed, action)
						if action == "TogglePlayback" and not userInputService:IsKeyDown(key) then
							require("visibility").release(input)
						end
						releaseComboLocksForKey(key)
						return
					end
				end
			end)
		end)
	)
end

local function destroy()
	lifecycle += 1
	if unsubscribe then
		unsubscribe()
		unsubscribe = nil
	end

	table.clear(repeats)
	table.clear(configured)
	for _, c in ipairs(connections) do
		c:Disconnect()
	end

	table.clear(connections)
	for _, action in studioActions do
		action:Destroy()
	end

	table.clear(studioActions)
	table.clear(heldKeys)
	table.clear(firedCombos)
	table.clear(polledKeys)
	table.clear(pressInputs)
	table.clear(observedPress)
	table.clear(actionCallbacks)
	initialized = false
end

keybinds.bind = bind
keybinds.unbind = unbind
keybinds.isHeld = isHeld
keybinds.init = init
keybinds.destroy = destroy

return keybinds
