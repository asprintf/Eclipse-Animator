-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)



local coreGui = game:GetService("CoreGui")

local eventPlayback = require("eventPlayback")



local windowFx = require("windowFx")



local visibility = require("visibility")

local state = require("state")

local pluginShell = { ReleaseVersion = "v1.0984", ReleaseDate = "11-03-2026" }



function pluginShell.displayVersion(source, owner)

	local origin = string.split(tostring(source or ""), ".")[1]

	return pluginShell.ReleaseVersion .. ((owner == true or origin == "cloud_86116556258301") and "" or "pir")

end



local attached = false

local attachedSource, mainGui, helpersGui

local attachedPlugin

local ownedToolbar

local ownedButtons = {}

local ownedConnections = {}

local function connect(signal, callback)

	local connection = signal:Connect(callback)

	table.insert(ownedConnections, connection)

	return connection

end



function pluginShell.destroy(keepToolbar)

	for _, connection in ownedConnections do

		connection:Disconnect()

	end

	table.clear(ownedConnections)

	local plugin = attachedPlugin

	attachedPlugin = nil

	if plugin then

		pcall(function()

			plugin:Deactivate()

		end)

	end

	if keepToolbar then

		return

	end

	for _, button in ownedButtons do

		pcall(button.Destroy, button)

	end

	table.clear(ownedButtons)

	local toolbar = ownedToolbar

	ownedToolbar = nil

	if toolbar then

		pcall(toolbar.Destroy, toolbar)

	end

end



function pluginShell.getUI(source)

	assert(

		attachedSource == source and mainGui and helpersGui,

		"Eclipse UI is not attached to this plugin"

	)

	return mainGui, helpersGui

end



local function attach(plugin: any, eclipseScript: Instance, launcher)

	if attached then

		return

	end



	attached = true

	attachedPlugin = plugin

	windowFx.recoverClosingTools(coreGui)

	pcall(windowFx.recoverOrphanedTools, coreGui)



	local eclipseUi = eclipseScript:WaitForChild("Eclipse")

	local miscUi = eclipseScript:WaitForChild("Miscellaneous")

	local valuesFolder = eclipseScript:WaitForChild("Values")

	local playersFolder = eclipseScript:WaitForChild("Players")



	local requestEvent = playersFolder:WaitForChild("RequestEvent")

	requestEvent.OnInvoke = function()

		return false

	end

	local pluginActiveBool = valuesFolder:WaitForChild("PluginActive")

	local closingEvent = valuesFolder:FindFirstChild("Closing")



	local alertFrame =

		eclipseUi:WaitForChild("Frame"):WaitForChild("Components"):WaitForChild("Alert")



	local token = game:GetService("HttpService"):GenerateGUID(false)

	local edition = eclipseScript.Name:lower():find("experimental", 1, true) and "Experimental"

		or "Animator"

	local version = pluginShell.displayVersion(

		eclipseScript:GetFullName(),

		require("projectData").isOwnerAccount()

	)

	local build = version .. "-" .. pluginShell.ReleaseDate

	if not eclipseScript:GetAttribute("EclipseBuild") then

		eclipseScript:SetAttribute("EclipseBuild", "v10982-smear-bridge-2026-10-26")

	end

	eclipseScript:SetAttribute("EclipseReleaseVersion", pluginShell.ReleaseVersion)

	eclipseScript:SetAttribute("EclipseBuildVersion", pluginShell.ReleaseVersion)

	attachedSource, mainGui, helpersGui = eclipseScript, eclipseUi, miscUi

	for _, gui in { eclipseUi, miscUi } do

		gui:SetAttribute("EclipseInstance", token)

		gui:SetAttribute("EclipseBuild", build)

		gui:SetAttribute("EclipseVersion", version)

		gui:SetAttribute("EclipseBuildId", eclipseScript:GetAttribute("EclipseBuild"))

		gui:SetAttribute("EclipseSource", eclipseScript:GetFullName())

		gui.Enabled = false

	end



	eclipseUi.Name = "Eclipse Editor [" .. edition .. "] " .. token

	miscUi.Name = "Eclipse Helpers [" .. edition .. "] " .. token

	eclipseUi.Parent = coreGui

	miscUi.Parent = coreGui

	visibility.init(plugin, eclipseUi, miscUi)



	local toolbar = launcher and launcher.toolbar or plugin:CreateToolbar("Eclipse " .. edition)

	ownedToolbar = toolbar



	local button = launcher and launcher.buttons[1]

		or toolbar:CreateButton(

			"Eclipse " .. edition,

			"Open Eclipse " .. edition .. " . " .. build,

			"rbxassetid://126656292244944"

		)



	local miscButton = launcher and launcher.buttons[2]

		or toolbar:CreateButton(

			"Rig Tools",

			"Open " .. edition .. " Rig Tools . " .. build,

			"rbxassetid://93890335549588"

		)



	table.insert(ownedButtons, button)

	table.insert(ownedButtons, miscButton)

	button.ClickableWhenViewportHidden = true

	miscButton.ClickableWhenViewportHidden = true



	local function isAlertOpen(): boolean

		return eclipseUi.Enabled and alertFrame.Visible

	end



	local activeLock = false



	local function clearNativeSelection()

		local ignore = state.ignoreSelectionChanged

		state.ignoreSelectionChanged = true

		game:GetService("Selection"):Set({})

		state.ignoreSelectionChanged = ignore

	end



	local function updatePluginState()

		local shouldBeActive = pluginActiveBool.Value == true



		pcall(function()

			button:SetActive(shouldBeActive)

		end)



		if shouldBeActive and not state.WorkspaceSelection then

			activeLock = true

			plugin:Activate(true)

		else

			activeLock = false

			plugin:Deactivate()

		end

	end



	local function getVisibleEclipseWindow()

		local floating = eclipseUi:FindFirstChild("EclipseFloatingVisibility")

		local frame = eclipseUi:FindFirstChild("Frame")

			or floating and floating:FindFirstChild("Frame")

		local tabs = frame and frame:FindFirstChild("Tabs")

		if not tabs then

			return nil

		end



		local transformHost = tabs:FindFirstChild("EclipseTransformVisibility")

		local animator = tabs:FindFirstChild("Animator")

			or transformHost and transformHost:FindFirstChild("Animator")

		if animator and animator.Visible then

			return animator

		end



		local primary = tabs:FindFirstChild("Primary")

		if primary and primary.Visible then

			return primary

		end



		return nil

	end



	local function launch(index, control, callback)

		if launcher then

			launcher.handlers[index] = callback

			return

		end

		connect(control.Click, function()

			if not launcher or launcher.ready then

				callback()

			end

		end)

	end

	launch(1, button, function(openOnly)

		if state.PresentationHidden then

			visibility.setHidden(false)

			return

		end



		if isAlertOpen() then

			return

		end



		local frame = getVisibleEclipseWindow()

		if frame and frame:GetAttribute("EclipseWindowClosing") then
			windowFx.pop(frame)
			eclipseUi.Enabled = true
			return
		end

		if eclipseUi.Enabled and not openOnly then

			local inProject = requestEvent:Invoke("IsInProject")



			if inProject then

				requestEvent:Invoke("RequestCloseProject")

				return

			end



			windowFx.shrink(getVisibleEclipseWindow(), function()

				eclipseUi.Enabled = false

			end)

			return

		end



		eclipseUi.Enabled = true

	end)



	launch(2, miscButton, function(openOnly)

		if state.PresentationHidden then

			visibility.setHidden(false)

			return

		end



		if isAlertOpen() then

			return

		end



		local frame = miscUi:FindFirstChild("HelperFrame", true)

		if frame and frame:GetAttribute("EclipseWindowClosing") then
			windowFx.pop(frame)
			miscUi.Enabled = true
			return
		end

		if miscUi.Enabled and not openOnly then

			windowFx.shrink(miscUi:FindFirstChild("HelperFrame", true), function()

				miscUi.Enabled = false

			end)

		else

			if state.HelperMenu then

				state.HelperMenu.captureSelection()

			end



			miscUi.Enabled = true

		end

	end)



	connect(pluginActiveBool:GetPropertyChangedSignal("Value"), function()

		if pluginActiveBool.Value then

			if state.WorkspaceSelection then

				state.setWorkspaceSelection(false)

				return

			end



			clearNativeSelection()

		end



		updatePluginState()

	end)



	connect(plugin.Unloading, function()

		pluginShell.destroy()

		activeLock = false

		eventPlayback.clear()

		if closingEvent then

			closingEvent:Fire()

		end



		pcall(windowFx.releaseTools, coreGui, token)

		eclipseUi:Destroy()

		miscUi:Destroy()

	end)



	function state.setWorkspaceSelection(enabled, selectTool, preserveSelection)

		enabled = enabled == true

		if state.WorkspaceSelection == enabled then

			if enabled and selectTool then

				plugin:SelectRibbonTool(Enum.RibbonTool.Select, UDim2.new())

			end



			return

		end



		local timeline = state.Timeline and state.Timeline:GetState()

		if enabled and (state.LoadingProject or timeline and timeline.Exporting) then

			return

		end



		if enabled then

			require("project").finalizeCurrentManipulation()

			if timeline and timeline.Playing then

				require("project").stopAllAnimations()

			end

		end



		if not enabled and not preserveSelection then

			clearNativeSelection()

		end



		state.WorkspaceSelection = enabled

		if enabled then

			require("userInputService").releaseClipboard()

		end

		if state.Axis then

			state.Axis:ClearAxis()

			if not enabled and state.Axis:GetSelectedBone() then

				state.Axis:RefreshAxis()

			end

		end



		if state.Rig then

			for _, rig in state.getAllRigs() do

				state.Rig:LockRigLimbs(rig, not enabled)

			end

		end



		updatePluginState()

		if enabled and selectTool then

			plugin:SelectRibbonTool(Enum.RibbonTool.Select, UDim2.new())

		end

	end



	function state.claimViewport()

		if not attached or not ownedToolbar or not pluginActiveBool.Value then

			return

		end

		state.setWorkspaceSelection(false, false, true)

		updatePluginState()

		task.defer(function()

			if

				ownedToolbar

				and eclipseUi.Parent

				and eclipseUi.Enabled

				and pluginActiveBool.Value

			then

				state.setWorkspaceSelection(false, false, true)

				updatePluginState()

			end

		end)

	end



	local input = require("userInputService")

	connect(input.InputBegan, function(event)

		if

			state.WorkspaceSelection

			and event.UserInputType == Enum.UserInputType.MouseButton1

			and input.pointerOverUI()

		then

			state.setWorkspaceSelection(false, false, true)

		end

	end)

	connect(plugin.Deactivation, function()

		if activeLock and pluginActiveBool.Value then

			task.defer(function()

				if not (activeLock and pluginActiveBool.Value) or state.WorkspaceSelection then

					return

				end



				if require("history").revertingNative() then

					updatePluginState()

				else

					state.setWorkspaceSelection(true)

				end

			end)

		end

	end)



	updatePluginState()

end



pluginShell.attach = attach



return pluginShell

