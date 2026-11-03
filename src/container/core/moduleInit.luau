-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)



local partRigging = require("partRigging")

local fileTools = require("fileTools")

local visibility = require("visibility")

local propertySettings = require("propertySettings")

local propertyGizmo = require("propertyGizmo")

local cameraRig = require("cameraRig")

local cameraPreview = require("cameraPreview")

local cameraControls = require("cameraControls")

local exportResults = require("exportResults")

local export = require("export")

local imagePreviewer = require("imagePreviewer")

local videoWindow = require("videoWindow")

local liveSession = require("liveSession")

local greasePencil = require("greasePencil")

local blenderImport = require("blenderImport")

local animationCleanup = require("animationCleanup")

local physicsWindow = require("physicsWindow")

local library = require("armatureWorkflow")

local selection = game:GetService("Selection")



local state = require("state")

local ui = require("ui")

local UiHelpers = require("UiHelpers")

local Timeline = require("Timeline")

local Rig = require("Rig")

local axisStatic = require("axisStatic")

local onionSkinStatic = require("onionSkinStatic")

local keyframeMenu = require("keyframeMenu")

local motorMath = require("motorMath")

local history = require("history")

local notification = require("notification")

local alert = require("alert")

local project = require("project")

local menuBar = require("menuBar")

local editActions = require("editActions")

local theme = require("theme")

local customize = require("customize")

local armatureImport = require("armatureImport")

local armatureRemoval = require("armatureRemoval")

local data = require("projectData")

local rawTimelineState = require("rawState")

local confirm = require("confirm")

local organization = require("organization")

local assets = require("assetIds")

local graphEditor = require("graphEditor")

local preferencesEditor = require("preferencesEditor")

local armaturePropertiesEditor = require("armaturePropertiesEditor")

local preferences = require("preferences")

local armatureRuntime = require("armatureRuntime")

local limbIk = require("limbIk")

local boneIk = require("boneIk")



local masterControl = require("masterControl")

local moduleInit = {}



local shortcuts = require("shortcuts")

local savedDefaults = require("savedDefaults")

local keybindsEditor = require("keybindsEditor")

local guard = require("startupGuard").run

local booted = false



local function initModule(name, refs)

	return guard(name, function()

		require(name).init(refs)

	end)

end



local function refreshIkPreferences(key)

	if key == "R6IKLegPole" then

		if state.Rig and state.currentRig then

			state.Rig:RefreshIKChildren(state.currentRig)

		end



		if state.Axis then

			state.Axis:RefreshAxis()

		end



		return

	end



	if

		(

			key ~= "SoftIKPercent"

			and key ~= "R6BendPercent"

			and key ~= "IKFeetPlanted"

			and key ~= "IKLegsFollowTorso"

		) or not state.Timeline

	then

		return

	end



	if key == "IKFeetPlanted" or key == "IKLegsFollowTorso" then

		local attribute = "Eclipse" .. key

		local before = {}

		local value = preferences.get(key)

		for _, rig in state.getAllRigs() do

			before[rig] = { rig:GetAttribute(attribute) }

			rig:SetAttribute(attribute, value)

			limbIk.invalidate(rig)

		end



		state.currentProjectSaved = false



		local function apply(redo)

			for rig, old in before do

				if rig.Parent then

					local setting = old[1]

					if redo then

						setting = value

					end



					rig:SetAttribute(attribute, setting)

					limbIk.invalidate(rig)

				end

			end



			if state.currentRig then

				state.Timeline:ApplyPoseAtTime(

					state.currentRig,

					state.Timeline:GetState().CurrentTime

				)

			end

		end



		history.record(function()

			apply(false)

		end, function()

			apply(true)

		end, key == "IKFeetPlanted" and "Planted feet" or "Legs follow torso")

	end



	if key == "R6BendPercent" then

		local before = {}

		local value = preferences.get(key)

		for _, rig in state.getAllRigs() do

			before[rig] = { rig:GetAttribute("EclipseR6BendPercent") }

			rig:SetAttribute("EclipseR6BendPercent", value)

		end



		state.currentProjectSaved = false



		local function apply(redo)

			for rig, old in before do

				if rig.Parent then

					rig:SetAttribute("EclipseR6BendPercent", redo and value or old[1])

				end

			end



			if state.currentRig then

				state.Timeline:ApplyPoseAtTime(

					state.currentRig,

					state.Timeline:GetState().CurrentTime

				)

			end

		end



		history.record(function()

			apply(false)

		end, function()

			apply(true)

		end, "R6 bend")

	end



	local time = state.Timeline:GetState().CurrentTime

	for _, rig in state.getAllRigs() do

		if rig.Parent then

			if armatureRuntime.isRig(rig) then

				armatureRuntime.evaluate(rig, true)

			else

				limbIk.apply(rig, time, false)

				boneIk.solveAllForRig(rig)

			end



			if state.Rig then

				state.Rig:UpdateBonesFollowRig(rig)

			end

		end

	end



	if state.Axis and state.Axis:GetSelectedBone() then

		state.Axis:RefreshAxis()

	end

end



local function addObjectOrRig()

	if not ui.isAnimatorActive() then

		return

	end



	local selected = selection:Get()[1]

	if not selected then

		notification.show(

			"NOTHING SELECTED",

			"Select a rig or an object to add it to the timeline."

		)

		return

	end



	project.addSelectionToTimeline()

end



local function openArmaturePanel()

	local target = armatureImport.captureTarget and armatureImport.captureTarget()

	if not target then

		notification.show(

			"SELECT A RIG",

			"Select one rig in the timeline or viewport before importing an armature."

		)

		return

	end



	armatureImport.open(target)

end



local function masterTarget()

	local item = state.Rig and state.Rig._lastClickedItem

	local part = item and item.linkedRigInstance or selection:Get()[1]

	for _, rig in state.getAllRigs() do

		if part and (part == rig or typeof(part) == "Instance" and part:IsDescendantOf(rig)) then

			return rig

		end

	end



	return state.currentRig

end



local function toggleMaster()

	if not ui.isAnimatorActive() then

		return

	end



	local rig = masterTarget()

	if not masterControl.root(rig) then

		return

	end



	local was = masterControl.enabled(rig)



	local function apply(enabled)

		if not rig.Parent then

			return

		end



		masterControl.setEnabled(rig, enabled)

		state.Timeline:CaptureDefaultPoseAdditive(rig)

		state.Timeline:InvalidateMotorListCache()

		limbIk.invalidate(rig)

		state.Rig:CreateBonesForRig(rig)

		state.Rig:BuildRigHierarchy(state.currentRig)

		state.Timeline:ApplyPoseAtTime(rig, state.Timeline:GetState().CurrentTime)

		state.currentProjectSaved = false

	end



	apply(not was)

	history.record(function()

		apply(was)

	end, function()

		apply(not was)

	end, "Master Control")

end



local function addCamera()

	if not ui.isAnimatorActive() then

		project.openEmptyProject(nil)

	end



	project.finalizeCurrentManipulation()

	local name = cameraRig.nextName(state.getAllRigs())

	local view = workspace.CurrentCamera

	local rig = cameraRig.create(

		cameraRig.spawnFrame(

			cameraRig.spawnTarget(state),

			view and view.CFrame or CFrame.new(0, 5, 0)

		),

		name

	)

	rig.Parent = workspace

	cameraRig.organize(rig, project.getProjectExportName())

	project.addRigToTimeline(rig)



	local sourceRig = rig

	rig = require("rigPreview").localOf(rig)

	if not table.find(state.getAllRigs(), rig) then

		sourceRig:Destroy()

		return

	end



	for _, item in state.Rig._orderedItems do

		if item.linkedRigInstance == rig.CamPart then

			state.Rig:SetSingleItemSelection(item)

			break

		end

	end

end



local function boot(plugin)

	guard("Joint recovery", function()

		require("nativeJoints").recover(workspace)

	end)

	if booted then

		return

	end



	booted = true

	guard("Camera organization", cameraRig.organizeAll)

	organization.subscribe(function(reason)

		if reason ~= "load" and reason ~= "reset" then

			state.currentProjectSaved = false

		end

	end)



	state.UIHelpers = UiHelpers.new({

		PluginGui = ui.EclipseGUI,

		mouse = state.mouse,

	})



	notification.setNotificationFrame(ui.NotificationFrame)

	alert.setRefs({

		alertFrame = ui.AlertFrame,

		animatorFrame = ui.AnimatorFrame,

		headerLabel = ui.HeaderLabel,

		descriptionLabel = ui.DescriptionLabel,

	})



	state.Timeline = Timeline.Initialize({

		PluginGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		AnimatorFrames = ui.AnimatorFrames,

		Tabs = ui.Tabs,

		TimelineContainer = ui.TimelineContainer,

		Scale = ui.Scale,

		Fit = ui.Fit,

		KeysRoot = ui.KeysRoot,

		Misc = ui.Misc,

		GuidesFolder = ui.GuidesFolder,

		GuideTemplate = ui.GuideTemplate,

		TickFrame = ui.TickFrame,

		TickNumberContainer = ui.TickNumberContainer,

		TickTemplate = ui.TickTemplate,

		TopSelector = ui.TopSelector,

		DragBarHitbox = ui.DragBarHitbox,

		TopSelectorDragHitbox = ui.DragBarHitbox,

		TopSelectorLabel = ui.TopSelectorLabel,

		SelectorContainer = ui.SelectorContainer,

		SelectionBox = ui.SelectionBox,

		Selector = ui.Selector,

		BottomContainer = ui.AnimatorMain.BottomContainer,

		TopSlider = ui.TopSlider,

		LeftDrag = ui.LeftDrag,

		RightDrag = ui.RightDrag,

		FPSLabel = ui.FPSLabel,

		GetSetting = data.getSetting,

		SetSetting = data.setSetting,

		RefreshSelectionFilter = function()

			if state.Rig and state.Rig.onlyShowSelected then

				state.Rig:RefreshSelectionFilter()

			end

		end,

		SetSelectionFilter = function(enabled)

			if state.Rig then

				state.Rig:SetSelectionFilter(enabled)

			end

		end,

		TimeLabel = ui.TimeLabel,

		LoopButton = ui.LoopButton,

		RecordButton = ui.RecordButton,

		ProjectNameTextBox = ui.ProjectNameTextBox,

		GetAllRigs = state.getAllRigs,

		IsObjectMotorActive = function(motor)

			return state.activeObjectMotors[motor] == true

		end,

		TrackContainer = ui.TrackContainer,

		TrackTemplate = ui.TrackTemplate,

		RigListScroll = ui.RigListScroll,

		RigItemTemplate = ui.RigItemTemplate,

		UIHelpers = state.UIHelpers,

		Axis = axisStatic,

		BeforePlayback = project.finalizeCurrentManipulation,

		GetCurrentRig = function()

			return state.currentRig

		end,

		SetCurrentRigUnsaved = function()

			state.currentProjectSaved = false

		end,

		AnimSavesTemplate = ui.AnimSavesTemplate,

	})



	ui.FPSLabel = state.Timeline.refs.FPSLabel



	state.Rig = Rig.Initialize({

		FolderIcon = assets.Folder,

		OpenItemSettings = propertySettings.open,

		PropertySelection = function(motor, group)

			if state.ScaleGizmo then

				state.ScaleGizmo.select(motor, group)

			else

				propertyGizmo.select(motor, group)

			end

		end,

		AddPropertyKey = propertySettings.addFirstFreeKey,

		RequestRemoveRig = function(rig)

			if not ui.isAnimatorActive() then

				return

			end



			confirm.open(

				ui.EclipseGUI,

				ui.RigItemTemplate,

				"REMOVE RIG",

				'Remove "'

					.. rig.Name

					.. '" from this animation? Its tracks and events will be removed.'

					.. (

						rig.Parent and " The rig stays in the workspace."

						or " The scene rig is missing."

					),

				"Remove",



				function()

					project.removeRigFromTimeline(rig)

				end

			)

		end,

		RequestDeleteFolder = function(id)

			if not ui.isAnimatorActive() or not organization.isFolder(id) then

				return

			end



			confirm.open(

				ui.EclipseGUI,

				ui.RigItemTemplate,

				"DELETE FOLDER",

				"Delete this folder? Its contents will not be deleted. They will move up one level.",

				"Delete",



				function()

					if state.Rig then

						state.Rig:DeleteFolder(id)

					end

				end

			)

		end,

		Axis = axisStatic,

		Timeline = state.Timeline,

		UIHelpers = state.UIHelpers,

		KeysRoot = ui.KeysRoot,

		RigListScroll = ui.RigListScroll,

		RigItemTemplate = ui.RigItemTemplate,

		GetExtraRigs = function()

			return state.extraRigs

		end,

		IsObjectMotorActive = function(motor)

			return state.activeObjectMotors[motor] == true

		end,

	})



	axisStatic:Initialize(ui.AxisPackage, ui.AnimatorFrame)

	axisStatic:SetGizmoMode(state.GizmoMode)

	axisStatic:SetEnabledCheck(function()

		return ui.isViewportActive()

	end)

	state.Axis = axisStatic



	guard("Onion skin", onionSkinStatic.Initialize, onionSkinStatic, {

		State = state,

		UI = ui,

		History = history,

		MotorMath = motorMath,

	})

	state.OnionSkin = onionSkinStatic



	initModule("keyframeMenu", {

		DropdownsFolder = ui.Dropdowns,

	})

	state.KeyframeMenu = keyframeMenu



	initModule("customize", {

		ScreenGui = ui.EclipseGUI,

		GetSetting = data.getSetting,

		SetSetting = data.setSetting,

	})



	initModule("armatureImport", {

		ScreenGui = ui.EclipseGUI,

	})

	initModule("armaturePropertiesEditor", {

		ScreenGui = ui.EclipseGUI,

		HoverDialog = state.UIHelpers.hoverDialog,

		RigItemTemplate = ui.RigItemTemplate,

		GetRig = function()

			local selected = selection:Get()[1]

			if selected then

				for _, rig in state.getAllRigs() do

					if selected == rig or selected:IsDescendantOf(rig) then

						return rig

					end

				end

			end



			local bone = state.Axis and state.Axis:GetSelectedBone()

			local source = bone and bone.Parent and bone.Parent:FindFirstChild("EclipseSourceRig")

			return source and source.Value or state.currentRig

		end,

		GetFrame = function()

			local s = state.Timeline:GetState()

			return state.Timeline:TimeToFrame(s.CurrentTime)

		end,

	})

	initModule("physicsWindow", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		Active = ui.isAnimatorActive,

		Finalize = project.finalizeCurrentManipulation,

		AddObject = project.addObjectToTimeline,

		AddRig = project.addRigToTimeline,

		RefreshStructure = project.refreshTimelineAfterStructureChange,

	})

	initModule("smartBone", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		State = state,

		Active = ui.isAnimatorActive,

	})

	initModule("customRest", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		State = state,

		Active = ui.isAnimatorActive,

	})

	initModule(

		"LimbPointSetup",

		{ Plugin = plugin, ScreenGui = ui.EclipseGUI, State = state, Active = ui.isAnimatorActive }

	)

	initModule("animationCleanup", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		Active = ui.isAnimatorActive,

		HoverDialog = state.UIHelpers.hoverDialog,

		Finalize = project.finalizeCurrentManipulation,

	})

	initModule("blenderImport", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		Active = ui.isAnimatorActive,

		TrackContainer = ui.TrackContainer,

		Finalize = project.finalizeCurrentManipulation,

	})

	initModule("inputRouter", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		Active = ui.isViewportActive,

	})

	initModule("cameraPreview", {

		PlaybackOwnsRefresh = true,

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		Active = ui.isViewportActive,

	})

	initModule(

		"movementGrid",

		{ Plugin = plugin, ScreenGui = ui.EclipseGUI, State = state, Active = ui.isAnimatorActive }

	)

	initModule(

		"greenScreen",

		{ Plugin = plugin, ScreenGui = ui.EclipseGUI, State = state, Active = ui.isAnimatorActive }

	)

	initModule("cameraControls", {

		ScreenGui = ui.EclipseGUI,

		State = state,

		Active = ui.isViewportActive,

		TrackContainer = ui.TrackContainer,

	})

	initModule("imagePreviewer", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

	})

	initModule("videoWindow", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

	})

	initModule("aboutEclipse", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		GetSetting = data.getSetting,

		SetSetting = data.setSetting,

	})

	local creativeRefs = {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		Active = ui.isAnimatorActive,

		Finalize = project.finalizeCurrentManipulation,

		Save = export.saveProject,

		OpenSave = export.openProjectSave,

		RigItemTemplate = ui.RigItemTemplate,

		AddRig = project.addRigToTimeline,

		RemoveRig = project.removeRigFromTimeline,

		RestoreRig = project.restoreRigMembership,

		Batch = project.batchStructure,

		RefreshStructure = project.refreshTimelineAfterStructureChange,

	}

	initModule(

		"moduleExporter",

		setmetatable(

			{ Archive = export.buildProjectArchive, Name = project.getProjectExportName },

			{ __index = creativeRefs }

		)

	)

	initModule("motionPaths", creativeRefs)

	initModule("animationLayers", creativeRefs)

	initModule("poseSliders", creativeRefs)

	initModule("faceHandles", creativeRefs)

	initModule("extensionApi", creativeRefs)

	guard("Bone collections", organization.initCollections, creativeRefs)

	initModule("subtitles", creativeRefs)

	initModule("markerHandles", creativeRefs)

	initModule("partRigging", creativeRefs)

	initModule(

		"armatureRemoval",

		setmetatable({ RigItemTemplate = ui.RigItemTemplate }, { __index = creativeRefs })

	)

	initModule(

		"propertySettings",

		setmetatable({

			Remove = function(rig)

				state.Rig.refs.RequestRemoveRig(rig)

			end,

		}, { __index = creativeRefs })

	)

	initModule(

		"propertyGizmo",

		setmetatable(

			{ Template = ui.EclipseGUI.Axis:FindFirstChild("Scale") },

			{ __index = creativeRefs }

		)

	)

	initModule("transport", creativeRefs)

	initModule("propertyEditing", creativeRefs)

	initModule("faces", creativeRefs)

	initModule("greasePencil", creativeRefs)

	initModule("effects", creativeRefs)

	initModule("objectEditing", creativeRefs)

	initModule("interpolationPanel", creativeRefs)

	initModule(

		"liveSession",

		setmetatable({ Save = export.saveLiveProject }, { __index = creativeRefs })

	)

	initModule("armatureWorkflow", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		HoverDialog = state.UIHelpers.hoverDialog,

		Finalize = project.finalizeCurrentManipulation,

		BuildPreview = export.buildLibraryPreview,

		AddRig = project.addRigToTimeline,

		RefreshStructure = function(rig)

			limbIk.invalidate(rig)

			state.Rig:CreateBonesForRig(rig)

			state.Rig:BuildRigHierarchy(state.currentRig)

		end,

	})

	initModule(

		"fileTools",

		{ State = state, UI = ui, Plugin = plugin, Project = project, Export = export }

	)

	initModule("exportResults", {

		Plugin = plugin,

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		State = state,

		Mouse = state.mouse,

	})

	initModule("graphEditor", {

		Plugin = plugin,

		Parent = ui.RootFrame,

		HoverDialog = state.UIHelpers.hoverDialog,

		OnOpen = project.finalizeCurrentManipulation,

	})

	initModule("shortcuts", {

		GetSetting = data.getInteractiveSetting,

		SetSetting = data.queueInteractiveSetting,

		CanRetry = data.canRetryInteractiveSettings,

	})



	initModule("savedDefaults", { GetSetting = data.getSetting, SetSetting = data.setSetting })

	initModule("keybindsEditor", { ScreenGui = ui.EclipseGUI })

	ui.EclipseGUI.Destroying:Once(keybindsEditor.close)

	ui.EclipseGUI:GetPropertyChangedSignal("Enabled"):Connect(function()

		if not ui.EclipseGUI.Enabled then

			keybindsEditor.close()

			keyframeMenu.close()

		end

	end)

	ui.AnimatorFrame:GetPropertyChangedSignal("Visible"):Connect(function()

		if not ui.AnimatorFrame.Visible then

			keybindsEditor.close()

			keyframeMenu.close()

		end

	end)

	initModule("preferencesEditor", {

		ScreenGui = ui.EclipseGUI,

		HoverDialog = state.UIHelpers.hoverDialog,

		RigItemTemplate = ui.RigItemTemplate,

	})

	initModule("eclipseFx", {

		ScreenGui = ui.EclipseGUI,

		AnimatorFrame = ui.AnimatorFrame,

		HoverDialog = state.UIHelpers.hoverDialog,

		RigItemTemplate = ui.RigItemTemplate,

		State = state,

		Mouse = state.mouse,

		Plugin = plugin,

		Notify = notification.show,

		Confirm = function(title, text, agree, accepted)

			confirm.open(ui.EclipseGUI, ui.RigItemTemplate, title, text, agree, accepted)

		end,

	})

	local unsubscribeChannels = preferences.subscribe(function(key, value)

		if key ~= "TransformChannels" or not state.Timeline then

			return

		end



		if value then

			state.Timeline:EnsureTransformChannelStarts()

		end



		local timeline = state.Timeline

		local raw = timeline:GetState()

		table.clear(raw._motorUniform)

		table.clear(raw._motorHasScale)

		if raw._evaluationBuckets then

			table.clear(raw._evaluationBuckets)

		end



		table.clear(raw.SelectedChannelKeyframes)

		if state.Rig and state.Rig._selectedChannels then

			table.clear(state.Rig._selectedChannels)

		end



		if state.GraphEditor then

			state.GraphEditor.invalidate()

		end



		if state.currentRig then

			timeline:ApplyPoseAtTime(state.currentRig, raw.CurrentTime)

		end



		timeline:RefreshAllKeyframeVisuals()

		if state.Axis and state.Axis:GetSelectedBone() then

			state.Axis:RefreshAxis()

		end

	end)

	ui.EclipseGUI.Destroying:Once(unsubscribeChannels)

	local unsubscribeIkPreferences = preferences.subscribe(refreshIkPreferences)

	ui.EclipseGUI.Destroying:Once(unsubscribeIkPreferences)

	ui.EclipseGUI:GetPropertyChangedSignal("Enabled"):Connect(function()

		if not ui.EclipseGUI.Enabled then

			partRigging.close()

			preferencesEditor.close()

			armaturePropertiesEditor.close()

			confirm.close(true)

		end

	end)

	ui.AnimatorFrame:GetPropertyChangedSignal("Visible"):Connect(function()

		if not ui.AnimatorFrame.Visible then

			preferencesEditor.close()

			armaturePropertiesEditor.close()

			confirm.close(true)

		end

	end)



	local animatorBar = ui.AnimatorFrame:FindFirstChild("Bar")

	local animatorMenuButtons = animatorBar and animatorBar:FindFirstChild("MenuButtons")

	initModule("menuBar", {

		DocumentKind = export.documentKind,

		MenuButtons = animatorMenuButtons,

		ExtraMenuButtons = { ui.MenuButtons },

		PrimaryFrame = ui.PrimaryFrame,

		DropdownsFolder = ui.Dropdowns,

		AnimatorFrame = ui.AnimatorFrame,

		Checks = {

			MasterControl = function()

				return masterControl.enabled(masterTarget())

			end,

			Grid = cameraPreview.mainGridEnabled,

			MovementGrid = require("movementGrid").isEnabled,

			FullCamera = cameraPreview.isFull,

			GreenScreen = require("greenScreen").isEnabled,

			EclipseEffects = function()

				return preferences.get("EclipseFX") == true

			end,

		},

		Actions = {

			ToggleOnionSkin = function()

				if state.OnionSkin then

					state.OnionSkin:Toggle()

				end

			end,

			CaptureOnionSkin = function()

				if state.OnionSkin then

					state.OnionSkin:Capture()

				end

			end,

			ApplyOnionSkin = function()

				if state.OnionSkin then

					state.OnionSkin:ApplyToRig()

				end

			end,

			ClearOnionSkin = function()

				if state.OnionSkin then

					state.OnionSkin:Clear()

				end

			end,

			GroupKeyframes = function()

				if state.Timeline then

					state.Timeline:GroupSelectedKeyframes()

				end

			end,

			UngroupKeyframes = function()

				if state.Timeline then

					state.Timeline:UngroupSelectedKeyframes()

				end

			end,

			UngroupAllKeyframes = function()

				if state.Timeline then

					state.Timeline:UngroupSelectedKeyframes(true)

				end

			end,

			MasterControl = toggleMaster,

			ExportAnimation = export.exportCurrentAnimation,

			ExportResults = exportResults.open,

			ImportToRig = fileTools.openImport,

			R15ToR6 = require("import").openR15Converter,

			FitTimeline = function()

				state.Timeline:FitTimeline()

			end,

			AnimationSettings = fileTools.openSettings,

			Hide = visibility.toggle,

			CollapseAllTracks = function()

				require("expandTracks").collapse(state.Rig)

			end,

			Undo = editActions.Undo,

			Redo = editActions.Redo,

			BakeAnimation = export.openBake,

			StretchFrames = function()

				require("fill").open("stretch")

			end,

			FillFrames = function()

				require("fill").open("fill")

			end,

			CopyKeys = editActions.CopyKeys,

			PasteKeys = editActions.PasteKeys,

			PasteFlipped = editActions.PasteFlipped,

			ReverseKeys = editActions.ReverseKeys,

			ReversePaste = editActions.ReversePaste,

			SelectAll = editActions.SelectAll,

			DeselectAll = editActions.DeselectAll,

			Customization = customize.open,

			AboutEclipse = require("aboutEclipse").open,

			Preferences = preferencesEditor.open,

			EclipseEffects = function()

				preferences.set("EclipseFX", preferences.get("EclipseFX") ~= true)

			end,

			MotionPaths = require("motionPaths").toggle,

			Keybinds = keybindsEditor.open,

			DefaultEasing = keyframeMenu.openDefaults,

			OpenInterpolation = keyframeMenu.openInterpolation,

			GraphEditor = graphEditor.toggle,

			ArmatureControls = armaturePropertiesEditor.open,

			AddObject = addObjectOrRig,

			AddProperties = propertySettings.openBatch,

			DeleteItem = function()

				if ui.isAnimatorActive() then

					require("selectionBridge").selected()

				end

			end,

			AddCamera = addCamera,

			AddBlenderCameraFOV = function()

				require("blenderFov").open({

					Plugin = plugin, ScreenGui = ui.EclipseGUI,

					State = state, Active = ui.isAnimatorActive,

				})

			end,

			AddSmearFrames = function()

				require("smearFrames").add()

			end,

			AddAfterimage = function()

				require("afterimages").edit()

			end,

			AddVignette = function()

				state.EffectsWindow.open("Vignette")

			end,

			AddLetterbox = function()

				state.EffectsWindow.open("Letterbox")

			end,

			AddScreenCover = function()

				state.EffectsWindow.open("Screen Cover")

			end,

			AddImpactFrames = function()

				state.EffectsWindow.open("Impact Frames")

			end,

			AddCameraShake = function()

				state.EffectsWindow.open("Camera Shake")

			end,

			Grid = cameraPreview.toggleMainGrid,

			GridSettings = cameraPreview.toggleGridSettings,

			MovementGrid = require("movementGrid").toggle,

			MovementGridSettings = require("movementGrid").toggleSettings,

			FullCamera = cameraPreview.toggleFull,

			GreenScreen = require("greenScreen").toggle,

			EclipseVideo = videoWindow.toggle,

			ImagePreviewer = imagePreviewer.toggle,

			AnimationLayers = require("animationLayers").toggle,

			PoseSliders = require("poseSliders").toggle,

			BoneCollection = require("organization").toggleCollections,

			DynamicParenter = function()

				require("targets").toggleParenter()

			end,

			Subtitles = require("subtitleEditor").toggle,

			LiveSession = liveSession.toggle,

			GreasePencil = greasePencil.toggle,

			AnimationCleanup = animationCleanup.toggle,

			ClearTransform = animationCleanup.clearTransform,

			BoneSettings = function()

				require("ikPanel").open()

			end,

			EditPivot = function()

				require("transport").toggle()

			end,

			Physics = physicsWindow.toggle,

			SmartBone = require("smartBone").toggle,

			AutoIK = require("customRest").toggle,

			LimbIKSetup = require("LimbPointSetup").open,

			SaveActiveRigAnimation = export.saveActiveRigAnimation,

			SaveProject = export.saveProject,

			SaveProjectAs = fileTools.openSaveAs,

			Recovery = require("recovery").openAutosaves,

			SaveAndCloseProject = export.saveAndCloseProject,

			ModuleExporter = require("moduleExporter").open,

			AddEffects = function()

				state.EffectsWindow.open()

			end,

			AddFolder = function()

				if ui.isAnimatorActive() and state.Rig then

					state.Rig:CreateFolder()

				end

			end,

			RigParts = partRigging.open,

			BoneControls = partRigging.openBoneControls,

			AddArmature = openArmaturePanel,

			RemoveArmature = armatureRemoval.open,

		},

	})



	initModule("theme", {

		UpdateSetting = data.updateSetting,

		ScreenGui = ui.EclipseGUI,

		GetSetting = data.getSetting,

		SetSetting = data.setSetting,

		TimelineState = rawTimelineState,

		GetTimeline = function()

			return state.Timeline

		end,

	})



	guard(

		"Recovery",

		require("recovery").initAutosave,

		setmetatable({

			HomeMenu = ui.MenuButtons,

			Archive = export.buildRecoveryArchive,

			Name = project.getProjectExportName,

			Active = function()

				return ui.isAnimatorActive()

					or ui.PluginActiveBool.Value == true

						and ui.EclipseGUI.Parent ~= nil

						and state.Timeline ~= nil

			end,

		}, { __index = creativeRefs })

	)



	task.defer(function()

		if state.Timeline then

			state.Timeline:BuildTimelineUI(function()

				return state.currentRig

			end)

			state.Timeline:UpdatePlayhead()

		end

	end)

end



moduleInit.boot = boot



return moduleInit

