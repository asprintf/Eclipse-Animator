-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local coreGui = game:GetService("CoreGui")
local config = require("config")

local ui = {}

local resolved = false

local function resolve(eclipseScript: Instance)
	if resolved then
		return ui
	end

	resolved = true

	local serverScript = eclipseScript
	local values = serverScript.Values

	ui.PluginActiveBool = values.PluginActive
	ui.ClosingEvent = values.Closing

	ui.RequestEvent = serverScript:WaitForChild("Players"):WaitForChild("RequestEvent")
	ui.AnimSavesTemplate = serverScript:WaitForChild("Players"):WaitForChild("AnimSaves")

	local eclipseGui, miscGui = require("pluginShell").getUI(eclipseScript)
	ui.MiscGUI = miscGui
	ui.EclipseGUI = eclipseGui

	local floating = eclipseGui:FindFirstChild("EclipseFloatingVisibility")
	ui.RootFrame = eclipseGui:FindFirstChild("Frame")
		or floating and floating:FindFirstChild("Frame")
	ui.Dropdowns = eclipseGui:FindFirstChild("Dropdowns")
		or floating and floating:FindFirstChild("Dropdowns")
	local tabs = ui.RootFrame.Tabs
	local components = ui.RootFrame.Components
	ui.Tabs = tabs
	ui.Components = components

	local primaryFrame = tabs:WaitForChild("Primary")
	local framesFolder = primaryFrame:WaitForChild("Frames")
	local mainFrame = framesFolder.MainSurface

	ui.PrimaryFrame = primaryFrame
	ui.FramesFolder = framesFolder
	ui.MainFrame = mainFrame

	local connectionFrame = tabs:FindFirstChild("Connection")
	if connectionFrame then
		connectionFrame:Destroy()
	end

	local primaryDragFrame = primaryFrame:FindFirstChild("Drag")
	if primaryDragFrame then
		ui.PrimaryDragFrame = primaryDragFrame
		ui.PrimaryDragButton = primaryDragFrame:FindFirstChild("DragButton")
	end

	local centerFrame = mainFrame.Center
	local rightFrame = mainFrame.Right
	ui.CenterFrame = centerFrame
	ui.RightFrame = rightFrame
	ui.ProjectCreator_BTN = centerFrame.ProjectCreator
	ui.Label1_LBL = centerFrame.Label1
	ui.Label2_LBL = centerFrame.Label2

	local alertFrame = components.Alert
	ui.AlertFrame = alertFrame
	ui.AgreeButton = alertFrame.Buttons.Agree
	ui.DisagreeButton = alertFrame.Buttons.Disagree
	ui.HeaderLabel = alertFrame.Information.Header.Header
	ui.DescriptionLabel = alertFrame.Information.Description

	ui.NotificationFrame = components.Notification.Main

	ui.FrameButton = rightFrame.ScrollingFrame
	ui.TemplateButton = rightFrame.ScrollingFrame.Template

	local animatorFrame = tabs:WaitForChild("Animator")
	local animatorFrames = animatorFrame:WaitForChild("Frames")
	ui.AnimatorFrame = animatorFrame
	ui.AnimatorFrames = animatorFrames

	local animatorDragFrame = animatorFrame:FindFirstChild("Drag")
	if animatorDragFrame then
		ui.AnimatorDragFrame = animatorDragFrame
		ui.AnimatorDragButton = animatorDragFrame:FindFirstChild("DragButton")
	end

	local animatorBarFrame = animatorFrame:WaitForChild("Bar")
	ui.AnimatorBarFrame = animatorBarFrame

	ui.ReturnButton = animatorFrame.Bar.ControlButtons.ExitButton
	ui.ExportButton = animatorFrame.Bar.ControlButtons.ExportButton
	ui.SaveButton = animatorFrame.Bar.ControlButtons:FindFirstChild("SaveButton")
	ui.LoopButton = animatorFrames.Main.Content.LeftDiv.TopContainer.LeftDiv.Loop
	ui.AddRigButton =
		animatorFrames.Main.Content.LeftDiv.TopContainer.LeftDiv:FindFirstChild("AddRig")
	ui.RecordButton =
		animatorFrames.Main.Content.LeftDiv.TopContainer.LeftDiv:FindFirstChild("Record")

	ui.FPSLabel = animatorFrames.Main.Content.LeftDiv.TopContainer.RightDiv.Time.FramesPerSecond
	ui.TimeLabel = animatorFrames.Main.Content.LeftDiv.TopContainer.RightDiv.Time.Time
	ui.ProjectNameTextBox =
		animatorFrames.Main.Content.LeftDiv.TopContainer.RightDiv.ProjectName.Edit
	ui.ProjectNameTextBox.PlaceholderText = "Eclipse Animation"
	ui.ProjectNameTextBox.ClearTextOnFocus = false

	if ui.AddRigButton then
		require("theme").setToolbarRole(ui.AddRigButton, "AddBtn")
	end
	local header = animatorFrames.Main.Content.LeftDiv.TopContainer
	header.LeftDiv.AutomaticSize = Enum.AutomaticSize.None
	header.LeftDiv.Size = UDim2.new(0, 80, 1, 0)
	for _, button in { ui.AddRigButton, ui.LoopButton, ui.RecordButton } do
		if button then
			button.Size = UDim2.fromOffset(24, 24)
		end
	end

	header.RightDiv.AutomaticSize = Enum.AutomaticSize.None
	header.RightDiv.Size = UDim2.new(1, -84, 1, 0)
	header.RightDiv.ClipsDescendants = true
	header.RightDiv.ProjectName.Size = UDim2.new(1, 0, 0, 14)
	header.RightDiv.Time.Size = UDim2.new(1, 0, 0, 16)
	for _, label in { ui.TimeLabel, ui.FPSLabel } do
		label.AutomaticSize = Enum.AutomaticSize.X
		label.Size = UDim2.new(0, 0, 1, 0)
		label.TextSize = 10
		label.TextYAlignment = Enum.TextYAlignment.Center
	end

	local headerLayout = header.RightDiv:FindFirstChildOfClass("UIListLayout")
	if headerLayout then
		headerLayout.Padding = UDim.new(0, 0)
	end

	ui.ProjectNameTextBox.AutomaticSize = Enum.AutomaticSize.None
	ui.ProjectNameTextBox.Position = UDim2.fromOffset(0, 0)
	ui.ProjectNameTextBox.Size = UDim2.fromScale(1, 1)
	ui.ProjectNameTextBox.TextTruncate = Enum.TextTruncate.AtEnd

	local topSlider = animatorFrames.Main.BottomContainer.TopSlider.Drag
	ui.TopSlider = topSlider
	ui.LeftDrag = topSlider.LeftDrag
	ui.RightDrag = topSlider.RightDrag

	local animatorMain = animatorFrames.Main
	local leftDiv = animatorMain.Content.LeftDiv
	local rightDiv = animatorMain.Content.RightDiv
	ui.AnimatorMain = animatorMain
	ui.LeftDiv = leftDiv
	ui.RightDiv = rightDiv

	local timelineContainer = rightDiv.TimelineContainer
	local scale = timelineContainer.Scale
	local fit = scale.Fit
	local keysRoot = scale.Keys
	local misc = scale.Misc
	ui.TimelineContainer = timelineContainer
	ui.Scale = scale
	ui.SelectionBox = scale:FindFirstChild("SelectionBox")
	ui.Fit = fit
	ui.KeysRoot = keysRoot
	ui.Misc = misc

	local guidesFolder = misc.Guides
	ui.GuidesFolder = guidesFolder
	ui.GuideTemplate = guidesFolder.Guide0

	local tickFrame = misc.TickFrame
	tickFrame:WaitForChild("Position"):WaitForChild("Line"):SetAttribute("ThemeBg", "Div")
	local tickNumberContainer = tickFrame.Number
	ui.TickFrame = tickFrame
	ui.TickNumberContainer = tickNumberContainer
	ui.TickTemplate = tickNumberContainer.Tick0

	local topSelector = tickNumberContainer.TopSelector
	ui.TopSelector = topSelector
	ui.TopSelectorLabel = topSelector.TextLabel
	ui.DragBarHitbox = timelineContainer.DragBarHitbox

	local selectorContainer = scale.SelectorContainer
	ui.SelectorContainer = selectorContainer
	ui.Selector = selectorContainer.Selector

	local trackContainer = keysRoot.TemplateFrame
	ui.TrackContainer = trackContainer
	ui.TrackTemplate = trackContainer:FindFirstChild("TrackContainers")
		:FindFirstChild("TrackTemplate")

	local rigListScroll = leftDiv.RigListContainer.RigContainerScroll
	ui.RigListScroll = rigListScroll
	ui.RigItemTemplate = rigListScroll.ItemTemplate

	local barFrame = primaryFrame:WaitForChild("Bar")
	ui.BarFrame = barFrame

	local menuButtons = barFrame:WaitForChild("MenuButtons")
	ui.MenuButtons = menuButtons
	local riggingButton = menuButtons:FindFirstChild("RiggingButton")
	if riggingButton then
		riggingButton:Destroy()
	end

	ui.ArmatureButton = menuButtons:FindFirstChild("ArmatureButton")

	local controlButtons = barFrame:WaitForChild("ControlButtons")
	ui.ControlButtons = controlButtons
	ui.ExitButton = controlButtons:WaitForChild("ExitButton")

	ui.AxisPackage = {
		PositionAxis = eclipseGui.Axis.Position,
		RotationAxis = eclipseGui.Axis.Rotation,
	}

	return ui
end

local function isAnimatorActive(loading, transport)
	local state = require("state")
	if
		state.LoadingProject
		and not (loading == true and state.ProjectLoadThread == coroutine.running())
	then
		return false
	end

	return ui.EclipseGUI ~= nil
		and ui.EclipseGUI.Parent ~= nil
		and ui.EclipseGUI.Enabled == true
		and ui.EclipseGUI:GetAttribute("EclipseConfirmationOpen") ~= true
		and ui.AnimatorFrame ~= nil
		and (transport or not state.HUDHidden and not ui.AnimatorFrame:GetAttribute("EclipseHUDHidden"))
		and (
			ui.AnimatorFrame.Visible == true
			or state.CameraPoseMode == true
			or transport and state.PresentationHidden == true
		)
end

function ui.cameraTimelineOwnsKeyboard()
	local state = require("state")
	if not state.isCameraTimelineShown() or not isAnimatorActive(false, false) then
		return false
	end
	local timeline = state.Timeline
	return timeline ~= nil and (timeline:IsBlenderKeyframeTransformActive() or timeline:IsMouseOverPluginAnimator()
		or require("userInputService").isDockKeyboardFocused())
end

ui.resolve = resolve
ui.isAnimatorActive = isAnimatorActive
ui.isTransportActive = function()
	return isAnimatorActive(false, true)
end
ui.isViewportActive = function()
	local state = require("state")
	return isAnimatorActive(false, true) and (not state.PresentationHidden or state.CameraPoseMode == true)
end

return ui
