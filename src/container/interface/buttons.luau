-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local selectionService = game:GetService("Selection")

local organization = require("organization")
local state = require("state")
local config = require("config")
local ui = require("ui")
local project = require("project")
local export = require("export")
local armatureImport = require("armatureImport")
local notification = require("notification")
local alert = require("alert")
local windowFx = require("windowFx")
local data = require("projectData")
local history = require("history")
local legacyEvents = require("legacyEvents")

local buttons = {}

local attached = false
local membership = require("membership")
local pendingArmature = setmetatable({}, { __mode = "k" })

local function attach()
	if attached then
		return
	end

	attached = true
	local function hideWindow(frame)
		local shrunk = pcall(windowFx.shrink, frame, function()
			ui.EclipseGUI.Enabled = false
		end)
		if not shrunk then
			ui.EclipseGUI.Enabled = false
		end
	end

	ui.RequestEvent.OnInvoke = function(action)
		if action == "IsInProject" then
			return ui.PluginActiveBool.Value and ui.AnimatorFrame.Visible
		end

		if action == "RequestCloseProject" then
			if ui.PluginActiveBool.Value and ui.AnimatorFrame.Visible then
				alert.showReturnWarning()
			else
				hideWindow(ui.PrimaryFrame.Visible and ui.PrimaryFrame or ui.AnimatorFrame)
			end

			return true
		end

		return false
	end

	ui.ExitButton.MouseButton1Click:Connect(function()
		local finalized, issue = pcall(function()
			if not state.LoadingProject and not state.Timeline:IsExportLocked() then
				project.finalizeCurrentManipulation()
			end
		end)
		if not finalized then
			warn("[Eclipse] " .. tostring(issue))
		end

		hideWindow(ui.AnimatorFrame.Visible and ui.AnimatorFrame or ui.PrimaryFrame)
	end)

	local nameBox = ui.ProjectNameTextBox
	nameBox.ClearTextOnFocus = false
	nameBox.Focused:Connect(function()
		if nameBox.Text:match("%S") then
			nameBox.PlaceholderText = nameBox.Text
		end

		nameBox.Text = ""
	end)
	nameBox.FocusLost:Connect(function()
		local oldName = nameBox.PlaceholderText
		local nextName = nameBox.Text:match("%S") and data.sanitizeExportName(nameBox.Text)
			or oldName
		project.setProjectName(nextName)
		if nextName ~= oldName then
			state.currentProjectSaved = false
			export.requestRename(nextName)
		end
	end)

	armatureImport.resolveTarget = function()
		local rigs = state.getAllRigs()
		if not ui.PluginActiveBool.Value then
			return nil
		end

		local chosen = {}

		local function collect(part)
			if typeof(part) ~= "Instance" then
				return
			end

			local reference = part.Parent and part.Parent:FindFirstChild("EclipseSourceRig")
			part = reference and reference.Value or part
			for _, rig in rigs do
				if part == rig or part:IsDescendantOf(rig) then
					chosen[rig] = true
					return true
				end
			end
		end

		local selection = selectionService:Get()
		for _, part in selection do
			if not collect(part) then
				return nil
			end
		end

		if next(chosen) == nil and state.Rig then
			for item, selected in state.Rig._selectedItems do
				if selected then
					collect((item.grandpa or item).linkedRigInstance)
				end
			end
		end

		local target
		for rig in chosen do
			if target then
				return nil
			end

			target = rig
		end

		return target or (#rigs == 1 and rigs[1] or nil)
	end

	armatureImport.onBeforeImport = function(rig)
		if state.currentRig and ui.PluginActiveBool.Value and state.Timeline then
			local tl = state.Timeline:GetState()
			tl.Playing = false
			tl.CurrentTime = 0
			state.Timeline:ApplyPoseAtTime(state.currentRig, 0)
			state.Timeline:UpdatePlayhead()
			pendingArmature[rig] = membership.capture(tl, rig)
		end
	end

	armatureImport.onImported = function(arm, rigRoot)
		if not state.currentRig then
			return
		end

		if not ui.PluginActiveBool.Value then
			return
		end

		local active = false
		for _, rig in state.getAllRigs() do
			if rigRoot == rig or rigRoot:IsDescendantOf(rig) or rig:IsDescendantOf(rigRoot) then
				active = true
				break
			end
		end

		if active then
			local tl = state.Timeline:GetState()
			tl.Playing = false
			tl.CurrentTime = 0
			local previous = pendingArmature[rigRoot]
			if previous then
				local live = {}
				for _, motor in require("parenting").collectMotors(rigRoot) do
					live[motor] = true
					live[motor.Part1] = true
				end

				local retained = {}
				for field, values in previous do
					if field ~= "owned" then
						retained[field] = {}
						for key, value in values do
							if live[field == "MotorByPart" and value or key] then
								retained[field][key] = value
							end
						end
					end
				end

				for motor in previous.Keyframes do
					if not live[motor] then
						state.Timeline:_restoreMotorBucket(motor, {})
					end
				end

				membership.remove(tl, rigRoot, previous)
				membership.restoreNativeDefaults(tl, rigRoot, previous)
				membership.restore(tl, retained)
				for motor in state.lastCFrames do
					if not live[motor] and membership.belongs(motor, rigRoot, previous.owned) then
						state.lastCFrames[motor] = nil
					end
				end

				pendingArmature[rigRoot] = nil
			end

			state.currentProjectSaved = false
			state.Timeline:CaptureDefaultPoseAdditive(rigRoot)
			state.Rig:BuildRigHierarchy(state.currentRig)
			state.Rig:CreateBonesForRig(state.currentRig)
			if rigRoot ~= state.currentRig then
				state.Rig:CreateBonesForRig(rigRoot)
			end

			state.Timeline:UpdatePlayhead()
		end
	end

	ui.ProjectCreator_BTN.MouseButton1Click:Connect(function()
		local selectedRigs = project.getSelectedAnimatableRigs()
		if #selectedRigs > 1 then
			project.openEmptyProject(nil)
			for _, rig in selectedRigs do
				project.addRigToTimeline(
					rig,
					{ Loading = true, AllowDuplicateName = true, NewRig = true }
				)
			end

			state.currentProjectSaved = false
			history.clear()
			return
		end

		local selected = project.getSelectedAnimatableRig()
		if not selected then
			return
		end

		project.stopAllAnimations()
		project.setProjectName(data.getNextDefaultExportName(selected:FindFirstChild("AnimSaves")))
		state.currentRig = selected
		state.currentProjectSave = nil
		state.currentProjectSequence = nil
		pcall(function()
			armatureImport.restore(selected)
		end)
		ui.PluginActiveBool.Value = true
		state.currentProjectSaved = false
		table.clear(state.lastCFrames)
		table.clear(state.extraRigs)
		table.clear(state.activeObjectMotors)
		project.syncObjectMotorStates()

		history.clear()
		state.Timeline:ClearTimelineData()
		organization.reset()
		state.Timeline:LoadProjectSettings()
		state.Timeline:CaptureDefaultPose(state.currentRig, true)
		state.Timeline:InitializeRotationModeForRig(state.currentRig)
		state.Timeline:SetLooping(true)
		state.Timeline:SetRecording(true)

		state.Rig:LockRigLimbs(state.currentRig, true)
		state.Axis:SetCurrentRig(state.currentRig)

		ui.PrimaryFrame.Visible = false
		ui.AnimatorFrame.Visible = true

		state.ignoreSelectionChanged = true
		selectionService:Set({})
		state.ignoreSelectionChanged = false

		state.Timeline:BuildTimelineUI(project.getCurrentRig)
		state.Timeline:GetState().CurrentTime = 0
		state.Timeline:GetState().Playing = false
		state.Timeline:UpdatePlayhead()

		state.Rig:BuildRigHierarchy(state.currentRig)
		state.Rig:CreateBonesForRig(state.currentRig)

		project.clearAnimButtons()
		if state.currentRig:FindFirstChild("AnimSaves") then
			project.populateAnimButtons(state.currentRig)
		end

		history.armGuard()
	end)

	ui.BlankProjectCreator_BTN.MouseButton1Click:Connect(function()
		local selected = project.getSelectedAnimatableRigs()
		project.openEmptyProject(nil)
		project.addSelectionToTimeline(
			selected,
			{ Loading = true, AllowDuplicateName = true, NewRig = true }
		)
		history.clear()
	end)

	ui.ReturnButton.MouseButton1Click:Connect(function()
		if state.LoadingProject or state.Timeline:IsExportLocked() then
			return
		end

		if state.currentProjectSaved then
			project.clearCurrentRig(true)
		else
			alert.showReturnWarning()
		end
	end)

	ui.AgreeButton.MouseButton1Click:Connect(function()
		if state.LoadingProject or state.Timeline:IsExportLocked() then
			return
		end

		alert.hideReturnWarning(function()
			project.clearCurrentRig(true)
			state.currentProjectSaved = false
			ui.PrimaryFrame.Visible = true
			windowFx.pop(ui.PrimaryFrame)
		end)
	end)

	ui.DisagreeButton.MouseButton1Click:Connect(function()
		alert.hideReturnWarning(function()
			ui.AnimatorFrame.Visible = true
			windowFx.pop(ui.AnimatorFrame)
		end)
	end)

	ui.ExportButton.MouseButton1Click:Connect(function()
		export.exportCurrentAnimation()
	end)

	if ui.SaveButton then
		ui.SaveButton.MouseButton1Click:Connect(function()
			export.saveProject()
		end)
		ui.SaveButton.MouseButton2Click:Connect(function()
			require("fileTools").openSaveAs()
		end)
	end

	if ui.AddRigButton then
		ui.AddRigButton.MouseButton1Click:Connect(function()
			if not ui.isAnimatorActive() then
				return
			end

			local selected = selectionService:Get()[1]
			if not selected then
				notification.show(
					"NOTHING SELECTED",
					"Select a rig or an object to add it to the timeline."
				)
				return
			end

			if #selectionService:Get() == 1 and legacyEvents.isTrack(selected) then
				local item = state.Rig._lastClickedItem
				local owner = item and (item.grandpa or item)
				local target = owner and owner.linkedRigInstance or state.Rig._lastEventRig
				local matched = false
				for _, rig in state.getAllRigs() do
					if target == rig then
						matched = true
						break
					end
				end

				state.Timeline:ImportLegacyEvents(selected, matched and target or state.currentRig)
				return
			end

			project.addSelectionToTimeline()
		end)
	end

	ui.ClosingEvent.Event:Connect(function()
		if state.UIHelpers then
			state.UIHelpers:Destroy()
		end

		if
			state.currentRig
			and not state.currentProjectSaved
			and state.Timeline
			and state.Timeline:HasAnyKeyframes()
		then
			export.exportCurrentAnimation({ showResults = false })
		end
	end)

	local descriptions = config.UI.Descriptions or {}
	local hoverDialog = state.UIHelpers and state.UIHelpers.hoverDialog
	if hoverDialog then
		for _, frame in { ui.PrimaryFrame, ui.AnimatorFrame } do
			local bar = frame:FindFirstChild("Bar")
			local appearance = bar and bar:FindFirstChild("Appearence")
			local icon = appearance and appearance:FindFirstChild("Icon")
			if icon then
				hoverDialog:latchToInstance(
					icon,
					"Community Server — find the link on our Creator Store page. Developed by riftkuro"
				)
			end
		end

		if ui.AddRigButton then
			hoverDialog:latchToInstance(ui.AddRigButton, function()
				local selected = selectionService:Get()[1]
				if selected and selected:FindFirstChildOfClass("Humanoid") then
					return descriptions.AddRig or "Add Rig"
				end

				return descriptions.AddObject or "Add Object"
			end)
		end

		hoverDialog:latchToInstance(ui.LoopButton, function()
			if state.Timeline and state.Timeline:IsLooping() then
				return descriptions.LoopOn or "Disable Loop"
			end

			return descriptions.LoopOff or "Enable Loop"
		end)

		if ui.RecordButton then
			hoverDialog:latchToInstance(ui.RecordButton, function()
				if state.Timeline and state.Timeline:IsRecording() then
					return descriptions.RecordOn or "Disable Live Recording"
				end

				return descriptions.RecordOff or "Enable Live Recording"
			end)
		end

		if ui.SaveButton then
			hoverDialog:latchToInstance(ui.SaveButton, function()
				return "Save " .. export.documentKind()
			end)
		end

		hoverDialog:latchToInstance(ui.ExportButton, descriptions.Export or "Export Animation")
		hoverDialog:latchToInstance(ui.ReturnButton, descriptions.Close or "Close Animation")
	end
end

buttons.attach = attach

return buttons
