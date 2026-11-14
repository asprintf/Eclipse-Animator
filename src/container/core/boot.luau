-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local motion = require("motion")
local state = require("state")
local data = require("projectData")
local ui = require("ui")
local animatorLayout = require("animatorLayout")
local mainMenu = require("mainMenu")
local pluginShell = require("pluginShell")
local moduleInit = require("moduleInit")
local project = require("project")
local connectionsModule = require("connections")
local buttons = require("buttons")
local keybindActions = require("keybindActions")
local keybindModule = require("keybinds")
local drag = require("drag")
local sizeableWindows = require("sizeableWindows")
local history = require("history")
local notification = require("notification")
local alert = require("alert")
local export = require("export")
local helperMenu = require("helperMenu")
local motionPath = require("motionPath")
local armatureImport = require("armatureImport")
local eventPlayback = require("eventPlayback")
local eventCleanup = require("dumpStorage")
local preferences = require("preferences")
local graphEditor = require("graphEditor")
local preferencesEditor = require("preferencesEditor")
local armaturePropertiesEditor = require("armaturePropertiesEditor")
local rotationCursor = require("rotateCursor")

local animatorDock = require("animatorDock")
local cameraRig = require("cameraRig")
local startupGuard = require("startupGuard")
local guard = startupGuard.run
local boot = {}

local started = false
local bindHistory, layoutWindows, finishStartup

function boot.bindShutdown(plugin, source, gui, cleanup)
	local stopped = false
	local connections = {}

	local function stop()
		if stopped then
			return
		end

		stopped = true
		for _, connection in connections do
			connection:Disconnect()
		end

		table.clear(connections)
		cleanup()
	end

	for _, signal in { plugin.Unloading, source.Destroying, gui.Destroying } do
		table.insert(connections, signal:Connect(stop))
	end

	return stop
end

local function start(plugin: any, eclipseScript: Instance, launcher)
	if started then
		return
	end

	started = true
	local deadline = os.clock() + 0.008
	local function budget()
		if os.clock() >= deadline then
			task.wait()
			deadline = os.clock() + 0.008
		end
	end
	guard("Project storage", function()
		require("root").migrate()
	end)

	guard("Viewport cleanup", function()
		local staleGuides = workspace:FindFirstChild("_EclipseAnimator_DragGuides")
		if staleGuides then
			pcall(function()
				staleGuides:Destroy()
			end)
		end

		local cam = workspace.CurrentCamera
		if cam then
			for _, child in ipairs(cam:GetChildren()) do
				local isAxis = child.Name == "_EclipseAnimator_Axis"
					or child.Name == "_EclipseAnimator_DragGuides"
				local isMotionPath = child.Name == "EclipseAnimator_MotionPath"
				local isTaggedBones = child:GetAttribute("EclipseAnimator_BonesFolder") == true
				local isLegacyBones = false
				if
					not isAxis
					and not isMotionPath
					and not isTaggedBones
					and child:IsA("Folder")
					and child.Name:sub(-5) == "Bones"
				then
					for _, grand in ipairs(child:GetChildren()) do
						if grand:GetAttribute("SourcePartName") then
							isLegacyBones = true
							break
						end
					end
				end

				if isAxis or isMotionPath or isTaggedBones or isLegacyBones then
					pcall(function()
						child:Destroy()
					end)
				end
			end
		end
	end)

	guard("Session cleanup", function()
		local attrs = eclipseScript:GetAttributes()
		if attrs then
			for k in pairs(attrs) do
				if string.sub(k, 1, 15) == "EclipseAnimator" then
					pcall(function()
						eclipseScript:SetAttribute(k, nil)
					end)
				end
			end
		end

		for _, child in ipairs(eclipseScript:GetChildren()) do
			if
				child:IsA("Folder")
				and child:GetAttribute("EclipseAnimator_HistoryBoundary") == true
			then
				pcall(function()
					child:Destroy()
				end)
			end
		end
	end)

	pcall(function()
		armatureImport.stashAll()
	end)

	data.setPlugin(plugin, nil, "main", eclipseScript:GetFullName(), pluginShell.ReleaseVersion)
	pluginShell.attach(plugin, eclipseScript, launcher)
	guard("Scene recovery", function()
		require("recovery").init(plugin)
	end)
	pcall(cameraRig.releaseCamera, workspace.CurrentCamera)
	guard("Rig cleanup", function()
		if workspace.CurrentCamera then
			require("rigCleanup").run(workspace.CurrentCamera)
		end
	end)
	guard("Event cleanup", eventCleanup.recover)
	task.defer(guard, "Cutscene handler upgrade", function()
		require("package").refreshHandlers()
	end)

	guard("Preferences", preferences.init, {
		GetSetting = data.getInteractiveSetting,
		SetSetting = data.queueInteractiveSetting,
		CanRetry = data.canRetryInteractiveSettings,
	})

	ui.resolve(eclipseScript)

	local function shutdown()
		pcall(helperMenu.destroy)
		pcall(pluginShell.destroy)
		pcall(function()
			if state.CameraPreview then
				state.CameraPreview.destroy()
			end
		end)
		local closingRigs = table.clone(state.getAllRigs())
		pcall(function()
			if state.BlenderBridge then
				state.BlenderBridge.destroy()
			end
		end)
		pcall(history.disconnect)
		pcall(keybindModule.destroy)
		pcall(graphEditor.destroy)
		pcall(preferencesEditor.destroy)
		pcall(armaturePropertiesEditor.destroy)

		pcall(connectionsModule.destroy)
		pcall(function()
			state.Axis:Destroy()
		end)
		local restored, restoreError = pcall(project.gracefulShutdown)
		if not restored then
			warn("[Eclipse shutdown] " .. tostring(restoreError))
		end

		for _, rig in closingRigs do
			local ok, err = pcall(project.restoreRigToDefaultPose, rig)
			if not ok then
				warn("[Eclipse restore] " .. tostring(err))
			end
		end

		data.shutdownInteractiveSettings()
		pcall(function()
			if workspace.CurrentCamera then
				require("rigCleanup").run(workspace.CurrentCamera)
			end
		end)
		pcall(function()
			require("gifBackground").destroy()
		end)
		pcall(motionPath.destroy)
		pcall(function()
			require("keyframeMenu").close()
		end)
		pcall(function()
			require("focus").cancel()
		end)
		pcall(function()
			if state.UIHelpers then
				state.UIHelpers:Destroy()
			end
		end)
		pcall(function()
			require("userInputService").destroy()
		end)
		pcall(function()
			local staleGuides = workspace:FindFirstChild("_EclipseAnimator_DragGuides")
			if staleGuides then
				staleGuides:Destroy()
			end

			local cam = workspace.CurrentCamera
			if not cam then
				return
			end

			for _, child in ipairs(cam:GetChildren()) do
				if
					child.Name == "_EclipseAnimator_Axis"
					or child.Name == "EclipseAnimator_MotionPath"
					or child.Name == "_EclipseAnimator_DragGuides"
				then
					child:Destroy()
				end
			end
		end)
		pcall(function()
			for _, descendant in ipairs(require("rigTraversal").descendants(workspace)) do
				if descendant:IsA("Motor6D") then
					if descendant:GetAttribute("EclipseDisabled") ~= nil then
						descendant:SetAttribute("EclipseDisabled", nil)
					end

					if descendant:GetAttribute("EclipseAddedObject") == true then
						require("rigPose").restoreObjectJoint(descendant)
					end

					local attrs = descendant:GetAttributes()
					for attrName in pairs(attrs) do
						if string.sub(attrName, 1, 22) == "EclipseChannelDisabled" then
							descendant:SetAttribute(attrName, nil)
						end
					end
				end
			end
		end)
		pcall(function()
			require("recovery").cleanup()
		end)
		pcall(cameraRig.releaseCamera, workspace.CurrentCamera)
		pcall(function()
			ui.EclipseGUI:Destroy()
		end)
		pcall(function()
			local misc = ui.MiscGUI
			if misc then
				misc:Destroy()
			end
		end)
	end

	boot.shutdown = boot.bindShutdown(plugin, eclipseScript, ui.EclipseGUI, shutdown)
	mainMenu.attach(ui)
	guard("Event playback", eventPlayback.attach, plugin, ui.EclipseGUI)

	data.setAnimSavesTemplate(ui.AnimSavesTemplate)

	state.mouse = plugin:GetMouse()
	guard("Rotation cursor", rotationCursor.attach, plugin, ui.EclipseGUI, ui.AnimatorFrame)

	guard("Editor", moduleInit.boot, plugin)
	guard("Interactive settings", data.resumeInteractiveSettings)
	guard("Window layout", animatorLayout.attach, ui)
	ui.EclipseGUI.Destroying:Connect(function()
		if state.Axis then
			state.Axis:Destroy()
		end
	end)

	guard("Viewport input", connectionsModule.attach)
	guard("Menu buttons", buttons.attach)
	guard("Projects list", export.initProjectsList)
	guard("Rig Tools", helperMenu.init)
	guard("Keybind actions", keybindActions.register)
	guard("Keybinds", keybindModule.init)
	guard("Undo history", bindHistory, eclipseScript)
	guard("Window sizing", layoutWindows, plugin)
	finishStartup(eclipseScript)
end

function bindHistory(eclipseScript)
	history.init(eclipseScript)
	history.setActiveCheck(function()
		return ui.isAnimatorActive()
	end)
	history.setGuardCallbacks({
		onWarn = function()
			notification.show("WARNING", "Can't undo any further!")
		end,
	})

	history.setGuardCleanup(function()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end

		for _, child in ipairs(cam:GetChildren()) do
			if child.Name == "_EclipseAnimator_Axis" then
				pcall(function()
					child:Destroy()
				end)
			end
		end
	end)

	history.setJumpToFrame(function(frame)
		if not state.Timeline then
			return
		end

		local tl = state.Timeline:GetState()
		if not tl or not tl.FPS or tl.FPS <= 0 then
			return
		end

		tl.Playing = false
		if state.Timeline.SetDraggingPlayhead then
			state.Timeline:SetDraggingPlayhead(false)
		end

		tl.CurrentTime = frame / tl.FPS
		if state.currentRig then
			state.Timeline:ApplyPoseAtTime(state.currentRig, tl.CurrentTime)
		end

		state.Timeline:UpdatePlayhead()
	end)
end

function layoutWindows(plugin)
	ui.PrimaryFrame.Visible = true
	ui.AnimatorFrame.Visible = false

	if state.Rig and state.Rig.CleanUpOldLockedRigs then
		state.Rig:CleanUpOldLockedRigs()
	end

	local saveWindow
	local function makeBarDraggable(barFrame, mainFrame, followers)
		if not barFrame then
			return
		end

		local sources = { barFrame }
		for _, descendant in ipairs(barFrame:GetDescendants()) do
			if descendant:IsA("GuiButton") then
				table.insert(sources, descendant)
			end
		end

		drag.makeDraggable(sources, mainFrame, followers, {
			dragThreshold = 5,
			suppressClickAfterDrag = true,
			onFinished = function()
				local other = mainFrame == ui.PrimaryFrame and ui.AnimatorFrame or ui.PrimaryFrame
				other.Position = mainFrame.Position
				if saveWindow then
					saveWindow()
				end
			end,
		})
	end

	makeBarDraggable(ui.BarFrame, ui.PrimaryFrame, nil)
	makeBarDraggable(ui.AnimatorBarFrame, ui.AnimatorFrame, nil)

	ui.AnimatorFrame.Size = UDim2.fromOffset(686, 355)
	ui.PrimaryFrame.Position = ui.AnimatorFrame.Position
	ui.PrimaryFrame.Size = ui.AnimatorFrame.Size

	ui.PrimaryFrame:GetPropertyChangedSignal("Position"):Connect(function()
		if motion.isTranslating(ui.PrimaryFrame) then
			return
		end

		ui.AnimatorFrame.Position = ui.PrimaryFrame.Position
	end)
	ui.AnimatorFrame:GetPropertyChangedSignal("Position"):Connect(function()
		if motion.isTranslating(ui.AnimatorFrame) then
			return
		end

		ui.PrimaryFrame.Position = ui.AnimatorFrame.Position
	end)
	ui.PrimaryFrame:GetPropertyChangedSignal("Size"):Connect(function()
		ui.AnimatorFrame.Size = ui.PrimaryFrame.Size
	end)
	ui.AnimatorFrame:GetPropertyChangedSignal("Size"):Connect(function()
		ui.PrimaryFrame.Size = ui.AnimatorFrame.Size
	end)

	local userLeftDivWidth: number? = data.getSetting("EclipseAnimator_LeftDivWidth")
	if type(userLeftDivWidth) ~= "number" then
		userLeftDivWidth = nil
	elseif userLeftDivWidth < 246 or userLeftDivWidth ~= userLeftDivWidth or math.abs(userLeftDivWidth) == math.huge then
		userLeftDivWidth = 246
		data.setSetting("EclipseAnimator_LeftDivWidth", userLeftDivWidth)
	end

	local function updateAnimatorLeftDivWidth(animatorWidth: number)
		if not ui.LeftDiv then
			return
		end

		local maxAllowed = math.max(246, animatorWidth - 240)
		local target: number
		if userLeftDivWidth then
			target = math.clamp(userLeftDivWidth :: number, 246, maxAllowed)
		else
			target = 246
		end

		ui.LeftDiv.Size = UDim2.new(0, target, ui.LeftDiv.Size.Y.Scale, ui.LeftDiv.Size.Y.Offset)
	end

	saveWindow = sizeableWindows.attach({
		frame = ui.AnimatorFrame,
		mouse = state.mouse,
		minSize = animatorDock.MINIMUM,
		maxSize = Vector2.new(2494, 1320),
		settingKey = "EclipseAnimator_AnimatorWindow",
		onResize = function(w, h)
			updateAnimatorLeftDivWidth(w)
			ui.PrimaryFrame.Size = ui.AnimatorFrame.Size
		end,
	})

	sizeableWindows.attach({
		frame = ui.PrimaryFrame,
		mouse = state.mouse,
		minSize = animatorDock.MINIMUM,
		maxSize = Vector2.new(2494, 1320),
		settingKey = "EclipseAnimator_AnimatorWindow",
		onResize = function(wValue, h)
			ui.AnimatorFrame.Size = ui.PrimaryFrame.Size
			updateAnimatorLeftDivWidth(ui.AnimatorFrame.Size.X.Offset)
		end,
	})

	if ui.LeftDiv and ui.LeftDiv.Parent then
		local contentFrame = ui.LeftDiv.Parent
		local contentLayout = contentFrame:FindFirstChildOfClass("UIListLayout")
		if contentLayout then
			contentLayout.Padding = UDim.new(0, 0)
		end

		ui.RightDiv.LayoutOrder = 1

		local existingDivider = contentFrame:FindFirstChild("EclipseLeftRightDivider")
		if existingDivider then
			existingDivider:Destroy()
		end

		local divider = Instance.new("ImageButton")
		divider.Name = "EclipseLeftRightDivider"
		divider.LayoutOrder = 0
		divider.Size = UDim2.new(0, 6, 1, 0)
		divider.BackgroundTransparency = 1
		divider.BorderSizePixel = 0
		divider.ImageTransparency = 1
		divider.AutoButtonColor = false
		divider.Active = true
		divider.Selectable = false
		divider.ZIndex = 50
		divider.Parent = contentFrame

		sizeableWindows.attachDivider({
			target = ui.LeftDiv,
			dragHandle = divider,
			mouse = state.mouse,
			minWidth = 246,
			maxWidth = function()
				return math.max(246, ui.AnimatorFrame.Size.X.Offset - 240)
			end,
			settingKey = "EclipseAnimator_LeftDivWidth",
			onChange = function(width)
				userLeftDivWidth = width
			end,
		})
	end

	updateAnimatorLeftDivWidth(ui.AnimatorFrame.Size.X.Offset)
	ui.AnimatorFrame:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		updateAnimatorLeftDivWidth(ui.AnimatorFrame.Size.X.Offset)
	end)
	animatorDock.attach(ui, plugin)
	guard("Window recovery", animatorLayout.keepVisible, ui)
end

function finishStartup(eclipseScript)
	guard("Rig selection", project.updateUI)
	guard("Welcome tip", mainMenu.bindPreferencesTip, ui)
	guard("Update notice", function()
		require("updateNotice").start(ui.EclipseGUI, eclipseScript)
	end)
	if #startupGuard.failures() > 0 then
		ui.EclipseGUI:GetPropertyChangedSignal("Enabled"):Once(function()
			pcall(startupGuard.report, notification.show)
		end)
	end

	if preferences.get("OpenAutomatically") then
		ui.EclipseGUI.Enabled = true
	end

	if preferences.get("ShowLoadMessage") then
		print("Eclipse Animator successfully loaded! Developed and maintained by @riftkuro")
	end
end

function boot.start(plugin, eclipseScript, launcher)
	if game:GetService("RunService"):IsRunning() then
		return
	end

	local ok, issue = xpcall(start, debug.traceback, plugin, eclipseScript, launcher)
	if not ok then
		if not boot.shutdown then
			pcall(pluginShell.destroy, launcher ~= nil)
		end

		error(issue, 0)
	end
end

return boot
