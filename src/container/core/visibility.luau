-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)

local shortcuts = require("shortcuts")
local stateModule = require("state")
local cameraRig = require("cameraRig")
local cameraDisplay = require("cameraDisplay")
local coreGui = game:GetService("CoreGui")
local inputModule = require("userInputService")
local motion = require("motion")
local visibility = {}
local roots, ledger, connections = {}, {}, {}
local permanent = {}
local boneRoots = {}
local playbackAllowed = false
local ownGui = {}

local keyLatch = {}
local native = game:GetService("UserInputService")
local handled = setmetatable({}, { __mode = "k" })
local visualNames = {
	_EclipseAnimator_Axis = true,
	_EclipseAnimator_DragGuides = true,
	EclipseAnimator_MotionPath = true,
	_EclipseAnimator_OnionLayer = true,
}
local guiNames = {
	["Eclipse Animator"] = true,
	Miscellaneous = true,
	EclipseCameraPreview = true,
	EclipseBlenderImport = true,
	EclipseAnimationCleanup = true,
	EclipseLive = true,
	EclipseGreasePencilWindow = true,
	EclipseCameraGrid = true,
	EclipseWindowMotion = true,
}

local function ownsGui(gui)
	if ownGui[gui] then
		return true
	end

	local owner = gui:GetAttribute("EclipseToolOwner")
	if owner then
		for root in ownGui do
			if root:GetAttribute("EclipseInstance") == owner then
				return true
			end
		end
	end
	return gui.Name ~= "Eclipse Animator" and gui.Name ~= "Miscellaneous" and guiNames[gui.Name]
end

local function hideProperty(object, property, hidden)
	local properties = ledger[object]
	if not properties then
		properties = {}
		ledger[object] = properties
	end

	if properties[property] then
		return
	end

	local ok, original = pcall(function()
		return object[property]
	end)
	if not ok then
		return
	end

	properties[property] = { value = original }
	local writing = false

	local function enforce()
		if writing or not stateModule.PresentationHidden then
			return
		end

		writing = true
		pcall(function()
			if object[property] ~= hidden then
				object[property] = hidden
			end
		end)
		writing = false
	end

	table.insert(connections, object:GetPropertyChangedSignal(property):Connect(enforce))
	enforce()
end

local function hideVisual(object)
	if object:IsA("BasePart") then
		hideProperty(object, "LocalTransparencyModifier", 1)
		hideProperty(object, "CanQuery", false)
	elseif
		object:IsA("HandleAdornment")
		or object:IsA("SelectionBox")
		or object:IsA("SelectionSphere")
		or object:IsA("Handles")
		or object:IsA("ArcHandles")
	then
		hideProperty(object, "Visible", false)
	elseif object:IsA("ParticleEmitter") then
		hideProperty(object, "LocalTransparencyModifier", 1)
		hideProperty(object, "TimeScale", 0)
	elseif object:IsA("Beam") or object:IsA("Trail") then
		hideProperty(object, "Transparency", NumberSequence.new(1))
	elseif object:IsA("Highlight") or object:IsA("BillboardGui") or object:IsA("SurfaceGui") then
		hideProperty(object, "Enabled", false)
	elseif object:IsA("Decal") then
		hideProperty(object, "Transparency", 1)
	elseif
		object:IsA("Fire")
		or object:IsA("Smoke")
		or object:IsA("Sparkles")
		or object:IsA("Light")
	then
		hideProperty(object, "Enabled", false)
	elseif object:IsA("Sound") and object.IsPlaying then
		ledger[object] = ledger[object] or {}
		ledger[object]._playing = { value = true }
		object:Pause()
	end
end

function visibility.bonesHidden()
	return stateModule.PresentationHidden
		and (
			stateModule.LimbPointSetupActive ~= nil
			or not stateModule.CameraPoseMode
			or stateModule.CameraBonesHidden == true
		)
end

local function posingRoot(root)
	return root.Name == "_EclipseAnimator_Axis"
		or root.Name == "_EclipseAnimator_DragGuides"
		or root:GetAttribute("EclipseAnimator_BonesFolder") == true
		or root:GetAttribute("EclipseArmatureBone") == true
		or root:GetAttribute("EclipsePropertyGizmo") == true
end

function visibility.watch(root, gui)
	if
		not gui
		and stateModule.CameraPoseMode
		and not stateModule.LimbPointSetupActive
		and not stateModule.CameraBonesHidden
		and root
		and posingRoot(root)
	then
		return
	end

	if not stateModule.PresentationHidden or not root or roots[root] then
		return
	end

	roots[root] = true
	if not gui and root:GetAttribute("EclipseAnimator_BonesFolder") == true then
		boneRoots[root] = true
		require("handles").setPlaybackHidden(root, true, "presentation")
		return
	end

	if gui then
		local animator = stateModule.CameraAnimatorVisible and require("ui").AnimatorFrame
		local function child(item)
			if animator == item then return end
			if animator and animator:IsDescendantOf(item) then
				for _, nested in item:GetChildren() do child(nested) end
				table.insert(connections, item.ChildAdded:Connect(child))
				return
			end
			if item:IsA("GuiObject") then
				hideProperty(item, "Visible", false)
			else
				hideVisual(item)
			end
		end

		for _, item in root:GetChildren() do
			child(item)
		end

		table.insert(connections, root.ChildAdded:Connect(child))
	else
		hideVisual(root)
		for _, item in root:GetDescendants() do
			hideVisual(item)
		end

		table.insert(connections, root.DescendantAdded:Connect(hideVisual))
	end
end

function visibility.isPlaybackActive()
	if stateModule.LimbPointSetupActive then
		return false
	end
	local ui = require("ui")
	if not stateModule.PresentationHidden then
		return ui.isTransportActive()
	end

	return playbackAllowed
		and stateModule.currentRig ~= nil
		and ui.EclipseGUI ~= nil
		and ui.EclipseGUI.Parent ~= nil
		and ui.EclipseGUI.Enabled
		and ui.EclipseGUI:GetAttribute("EclipseConfirmationOpen") ~= true
end

function visibility.togglePlayback()
	local timeline = stateModule.Timeline
	if
		not timeline
		or timeline:IsExportLocked()
		or not stateModule.currentRig
		or not visibility.isPlaybackActive()
	then
		return
	end

	local state = timeline:GetState()
	if state.Playing then
		state.Playing = false
	else
		timeline:StartPlayback(true)
	end
end

local function restoreHidden()
	for _, connection in connections do
		connection:Disconnect()
	end

	table.clear(connections)
	for object, properties in ledger do
		for property, saved in properties do
			pcall(function()
				if property == "_playing" then
					object:Resume()
				else
					if saved.value == true and object[property] ~= true then
						motion.preserveNextReveal(object, property)
					end

					object[property] = saved.value
				end
			end)
		end
	end

	table.clear(ledger)
	table.clear(roots)
	for root in boneRoots do
		require("handles").setPlaybackHidden(root, false, "presentation")
	end

	table.clear(boneRoots)
end

function visibility.setHidden(hidden, refresh)
	if stateModule.LimbPointSetupActive and hidden ~= true then
		return
	end
	if hidden then
		require("connections").updateTransformVisibility(true)
	end

	hidden = hidden == true
	if not hidden and stateModule.CameraPreview and stateModule.CameraPreview.isFull() then
		stateModule.CameraPreview.exitFull(true)
	end

	if stateModule.PresentationHidden == hidden and not refresh then
		return
	end

	if refresh then
		restoreHidden()
	end

	if hidden and visibility.beforeHide then
		visibility.beforeHide()
	end

	playbackAllowed = hidden and (playbackAllowed or require("ui").isAnimatorActive()) or false
	stateModule.PresentationHidden = hidden
	for _, controller in { stateModule.CameraPreview, stateModule.GraphEditor, stateModule.GreasePencil } do
		if controller and controller.presentationChanged then
			controller.presentationChanged()
		end
	end

	if hidden then
		for _, gui in coreGui:GetChildren() do
			if ownsGui(gui) then
				visibility.watch(gui, true)
			end
		end

		local function inspect(item)
			if
				visualNames[item.Name]
				or item:GetAttribute("EclipseAnimator_BonesFolder") == true
				or item:GetAttribute("EclipseCameraDisplay") == true
				or item:GetAttribute("EclipseArmatureBone") == true
				or item:GetAttribute("EclipsePropertyGizmo") == true
				or cameraRig.isRig(item)
			then
				visibility.watch(item)
				return true
			end

			local marker = item:FindFirstChild("EclipseSourceRig")
			if marker and marker:IsA("ObjectValue") then
				visibility.watch(item)
				return true
			end

			if item.Name == "EclipseSourceRig" and item:IsA("ObjectValue") then
				visibility.watch(item.Parent)
			end

			return false
		end

		local function scan(parent)
			for _, item in parent:GetChildren() do
				if
					not inspect(item)
					and (item:IsA("Camera") or item:IsA("Folder") or item:IsA("Model"))
				then
					scan(item)
				end
			end
		end

		scan(workspace)
		table.insert(connections, workspace.DescendantAdded:Connect(inspect))
		table.insert(
			connections,
			coreGui.ChildAdded:Connect(function(gui)
				if ownsGui(gui) then
					visibility.watch(gui, true)
				end
			end)
		)
		for _, controller in
			{
				stateModule.GraphEditor,
				stateModule.ImagePreviewer,
				stateModule.CameraPreview,
				stateModule.AnimationCleanup,
				stateModule.LiveSession,
				stateModule.AnimatorDock,
			}
		do
			if controller and controller.presentationWidget then
				local panel = controller.presentationWidget()
				if panel and not (controller == stateModule.AnimatorDock and stateModule.CameraAnimatorVisible) then
					hideProperty(panel, "Enabled", false)
				end
			end
		end
	else
		restoreHidden()
	end

	if stateModule.Axis then
		local hide = visibility.bonesHidden()
			or (stateModule.PivotEditor ~= nil and stateModule.PivotEditor.isActive())
		local playing = stateModule.Timeline
			and stateModule.Timeline:GetState().Playing == true
			and not stateModule.Timeline:GetState().Recording
		stateModule.Axis:SetPlaybackHidden(hide or playing, hide)
	end

	cameraDisplay.refresh()
end

local hudLedger = {}
local hudStrokes = {}
local hudConnections = {}
local hudRoot

local function cancelCameraTimelineEdit()
	local timeline = stateModule.Timeline
	if stateModule.isCameraTimelineShown() and timeline then
		timeline:CancelTimelineKeyframeDrag()
		if timeline:IsBlenderKeyframeTransformActive() then
			timeline:CancelBlenderKeyframeTransform()
		end
		timeline:HideSelectionBox()
	end
end

function visibility.setHUDHidden(hidden)
	hidden = hidden == true
	if hidden == stateModule.HUDHidden then
		return
	end

	if hidden then cancelCameraTimelineEdit() end
	stateModule.HUDHidden = hidden
	if hidden then
		inputModule.releaseClipboard()
	end
	if not hidden then
		for _, c in hudConnections do
			c:Disconnect()
		end

		table.clear(hudConnections)
		for object, value in hudLedger do
			if object.Parent then
				object.Visible = value
			end
		end

		table.clear(hudLedger)
		for object, value in hudStrokes do
			if object.Parent then
				object.Enabled = value
			end
		end

		table.clear(hudStrokes)
		if hudRoot and hudRoot.object.Parent then
			hudRoot.object.BackgroundTransparency = hudRoot.transparency
			hudRoot.object.Active = hudRoot.active
			hudRoot.object:SetAttribute("EclipseHUDHidden", nil)
		end

		hudRoot = nil
		return
	end

	local ui = require("ui")

	local function hide(object)
		if object:IsA("UIStroke") then
			hudStrokes[object] = object.Enabled
			object.Enabled = false
			return
		end

		if object:IsA("Folder") then
			for _, child in object:GetChildren() do
				hide(child)
			end

			table.insert(hudConnections, object.ChildAdded:Connect(hide))
			return
		end

		if not object:IsA("GuiObject") then
			return
		end

		hudLedger[object] = object.Visible
		object.Visible = false
		table.insert(
			hudConnections,
			object:GetPropertyChangedSignal("Visible"):Connect(function()
				if stateModule.HUDHidden and object.Visible then
					object.Visible = false
				end
			end)
		)
	end

	hudRoot = {
		object = ui.AnimatorFrame,
		transparency = ui.AnimatorFrame.BackgroundTransparency,
		active = ui.AnimatorFrame.Active,
	}
	ui.AnimatorFrame.BackgroundTransparency = 1
	ui.AnimatorFrame.Active = false
	ui.AnimatorFrame:SetAttribute("EclipseHUDHidden", true)
	for _, child in ui.AnimatorFrame:GetChildren() do
		hide(child)
	end

	table.insert(hudConnections, ui.AnimatorFrame.ChildAdded:Connect(hide))
end

function visibility.toggleHUD()
	if stateModule.LimbPointSetupActive then
		return
	end
	local camera = stateModule.CameraPreview
	local cameraView = camera ~= nil and camera.isFull ~= nil and camera.isFull()
	if stateModule.PresentationHidden and not cameraView then
		visibility.setHidden(false)
	end

	visibility.setHUDHidden(not stateModule.HUDHidden)
end

function visibility.toggle()
	if stateModule.LimbPointSetupActive then
		return
	end
	if stateModule.CameraPoseMode then
		if visibility.beforeHide then
			visibility.beforeHide()
		end

		stateModule.CameraBonesHidden = not stateModule.CameraBonesHidden
		visibility.setHidden(true, true)
		if stateModule.Axis then
			stateModule.Axis:SetPlaybackHidden(stateModule.CameraBonesHidden, stateModule.CameraBonesHidden)
		end
	else
		visibility.setHidden(not stateModule.PresentationHidden)
	end
end

function visibility.input(input, heldKeys)
	if stateModule.LimbPointSetupActive then
		return true
	end
	if handled[input] then
		return true
	end

	local ui = require("ui")
	if not ui.EclipseGUI or not ui.EclipseGUI.Parent or not ui.EclipseGUI.Enabled then
		return false
	end

	if ui.EclipseGUI:GetAttribute("EclipseConfirmationOpen") or inputModule.isCapturingKeys() then
		return false
	end

	if not stateModule.PresentationHidden and not ui.isTransportActive() then
		return false
	end

	if input.UserInputType == Enum.UserInputType.MouseButton2 and not inputModule:GetFocusedTextBox() then
		local camera = stateModule.CameraPreview
		if
			camera
			and camera.isFull()
			and not inputModule.isUIInput(input)
			and not inputModule.pointerOverUI()
		then
			return camera.fullInput(input)
		end
	end

	if input.UserInputType ~= Enum.UserInputType.Keyboard or inputModule:GetFocusedTextBox() then
		return false
	end

	local modifiers = table.clone(heldKeys or {})
	for name, key in
		{
			Ctrl = Enum.KeyCode.LeftControl,
			Shift = Enum.KeyCode.LeftShift,
			Alt = Enum.KeyCode.LeftAlt,
			Meta = Enum.KeyCode.LeftMeta,
		}
	do
		local ok, down = pcall(function()
			return input:IsModifierKeyDown(Enum.ModifierKey[name])
		end)
		if ok and down then
			modifiers[key] = true
		end
	end

	local camera = stateModule.CameraPreview
	local action
	if camera and camera.isFull() and shortcuts.matches("Cancel", input, modifiers) then
		local timeline = stateModule.Timeline
		if stateModule.isCameraTimelineShown() and timeline and timeline:IsBlenderKeyframeTransformActive() then
			return false
		end
		local pencil = stateModule.GreasePencil
		if pencil and pencil.claimsCancel and pencil.claimsCancel(input) then
			return false
		end

		if
			stateModule.Axis
			and (
				stateModule.Axis:IsHoldingAxis()
				or stateModule.Axis:IsBlenderGrabMode()
				or stateModule.Axis:IsBlenderRotateMode()
			)
		then
			return false
		end

		action = camera.isViewRotating() and function()
			camera.finishViewRotation(true)
		end or camera.exitFull
	elseif camera and camera.isFull() and shortcuts.matches("CameraAnimator", input, modifiers) then
		action = function()
			if stateModule.HUDHidden then visibility.setHUDHidden(false) end
			cancelCameraTimelineEdit()
			stateModule.CameraAnimatorVisible = not stateModule.CameraAnimatorVisible
			visibility.setHidden(true, true)
		end
	elseif camera and camera.isFull() and shortcuts.matches("TogglePlayback", input, modifiers) then
		action = camera.togglePlayback
	elseif (stateModule.PresentationHidden or stateModule.HUDHidden) and shortcuts.matches("TogglePlayback", input, modifiers) then
		action = visibility.togglePlayback
	elseif shortcuts.matches("ToggleCameraView", input, modifiers) and camera then
		action = camera.toggleFull
	elseif shortcuts.matches("CycleCamera", input, modifiers) and camera then
		action = camera.isFull() and camera.exitFull or camera.cycleFull
	elseif
		shortcuts.matches("ToggleHUD", input, modifiers)
		and not (stateModule.GraphEditor and stateModule.GraphEditor.hasFocus and stateModule.GraphEditor.hasFocus())
	then
		action = visibility.toggleHUD
	elseif shortcuts.matches("TogglePresentation", input, modifiers) then
		action = visibility.toggle
	end

	if not action then
		if camera and camera.fullInput and (camera.isViewRotating() or not ui.cameraTimelineOwnsKeyboard()) then
			return camera.fullInput(input)
		end

		return false
	end

	if keyLatch[input.KeyCode] then
		return true
	end

	keyLatch[input.KeyCode] = os.clock()
	if handled[input] then
		return true
	end

	handled[input] = true

	task.defer(function()
		handled[input] = nil
	end)
	action()

	return true
end

function visibility.release(input)
	handled[input] = nil
	keyLatch[input.KeyCode] = nil
end

function visibility.init(plugin, screen, helpers)
	if screen then
		ownGui[screen] = true
	end

	if helpers then
		ownGui[helpers] = true
	end

	if #permanent > 0 then
		return
	end

	table.insert(
		permanent,
		inputModule.InputBegan:Connect(function(input)
			visibility.input(input)
		end)
	)
	table.insert(permanent, inputModule.InputEnded:Connect(visibility.release))
	table.insert(
		permanent,
		inputModule.WindowFocusReleased:Connect(function()
			table.clear(handled)
			table.clear(keyLatch)
		end)
	)
	table.insert(
		permanent,
		frameProbeConnect("visibility:657", game:GetService("RunService").Heartbeat, function()
			for key, since in keyLatch do
				if not native:IsKeyDown(key) and os.clock() - since > 0.12 then
					keyLatch[key] = nil
				end
			end

			if
				not inputModule.isWindowFocused()
				or not require("ui").isTransportActive()
				or native:GetFocusedTextBox()
			then
				return
			end

			for _, id in
				{
					"TogglePresentation",
					"ToggleHUD",
					"CameraAnimator",
					"CycleCamera",
					"ToggleCameraView",
					"TogglePlayback",
				}
			do
				local binding = shortcuts.get(id)
				local key = binding and binding.Key and Enum.KeyCode[binding.Key]
				if key and native:IsKeyDown(key) and not keyLatch[key] then
					local input = { UserInputType = Enum.UserInputType.Keyboard, KeyCode = key }

					function input:IsModifierKeyDown(modifier)
						local keys = {
							Ctrl = { "LeftControl", "RightControl" },
							Shift = { "LeftShift", "RightShift" },
							Alt = { "LeftAlt", "RightAlt" },
							Meta = { "LeftMeta", "RightMeta", "LeftSuper", "RightSuper" },
						}
						local names = keys[modifier.Name]
						if not names then
							return false
						end

						for _, name in names do
							if native:IsKeyDown(Enum.KeyCode[name]) then
								return true
							end
						end

						return false
					end

					visibility.input(input)
				end
			end
		end)
	)
	if plugin then
		table.insert(
			permanent,
			plugin.Unloading:Connect(function()
				visibility.setHUDHidden(false)
				visibility.setHidden(false)
				for _, connection in permanent do
					connection:Disconnect()
				end

				table.clear(permanent)
			end)
		)
	end
end

return visibility
