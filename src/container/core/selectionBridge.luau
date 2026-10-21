-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local main = require("state")
local project = require("project")
local organization = require("organization")
local hierarchy = require("hierarchy")
local properties = require("properties")
local history = require("history")
local notice = require("notification")
local delete = {}

function delete.item(item)
	if not item then
		return false
	end

	local key = hierarchy.key(item)
	if item.itemKind == "folder" then
		return main.Rig:DeleteFolder(key)
	end

	for _, rig in main.getProjectRigs() do
		if key == rig then
			return project.removeRigFromTimeline(rig)
		end
	end

	if not key then
		return false
	end

	project.finalizeCurrentManipulation()
	local timeline = main.Timeline
	local raw = timeline:GetState()
	local before = organization.snapshot()
	local after = organization.snapshot()
	after.removed = after.removed or {}
	local motors = {}
	local parts = {}
	local seen = {}

	local function collect(row)
		if seen[row] then
			return
		end

		seen[row] = true
		local k = hierarchy.key(row)
		if k then
			after.removed[k] = true
			after.enabled[k] = false
			parts[k] = true
		end

		local motor = row:fetchMotor()
		if motor then
			motors[motor] = true
		end

		for _, child in hierarchy.authoredChildren(main.Rig, row) do
			collect(child)
		end
	end

	collect(item)

	local changed = true
	while changed do
		changed = false
		for motor in raw.DefaultPose do
			if
				typeof(motor) == "Instance"
				and motor:IsA("Motor6D")
				and motor:GetAttribute("EclipseAddedObject")
				and (parts[motor.Part1] or parts[motor.Part0])
				and not motors[motor]
			then
				motors[motor] = true
				parts[motor.Part1] = true
				after.removed[motor.Part1] = true
				after.enabled[motor.Part1] = false
				changed = true
			end
		end
	end

	local saved = {}
	for motor in motors do
		local row = {
			disabled = motor:GetAttribute("EclipseDisabled"),
			active = main.activeObjectMotors[motor],
			keys = {},
		}
		if raw.AnimationLayers then
			for _, layer in raw.AnimationLayers.layers do
				row.keys[layer.id] = layer.keys[motor]
			end
		else
			row.keys.base = raw.Keyframes[motor]
		end

		saved[motor] = row
	end

	local function apply(deleted)
		if main.Rig then
			main.Rig._lastClickedItem = nil
		end

		if main.PropertyGizmo then
			main.PropertyGizmo.select(nil)
		end

		if main.Axis then
			main.Axis:ClearSelection()
		end

		for motor, row in saved do
			if raw.AnimationLayers then
				for _, layer in raw.AnimationLayers.layers do
					layer.keys[motor] = not deleted and row.keys[layer.id] or nil
				end
			else
				raw.Keyframes[motor] = not deleted and row.keys.base or nil
			end

			motor:SetAttribute("EclipseDisabled", deleted and true or row.disabled)
			if typeof(motor) == "Instance" and motor:GetAttribute("EclipseAddedObject") then
				main.activeObjectMotors[motor] = not deleted and row.active or nil
				motor.Enabled = not deleted and row.active == true
			end

			if deleted and properties.is(motor) then
				properties.restoreValue(motor)
			end
		end

		timeline:ClearSelectedKeyframes()
		organization.restore(deleted and after or before, "items")
		project.refreshTimelineAfterStructureChange()
		for _, rig in main.getAllRigs() do
			timeline:ApplyPoseAtTime(rig, raw.CurrentTime, { OnlyRig = true })
		end

		main.currentProjectSaved = false
	end

	apply(true)
	history.record(function()
		apply(false)
	end, function()
		apply(true)
	end, "Delete Item")
	return true
end

function delete.selected()
	local item = main.Rig and main.Rig._lastClickedItem
	local motor = item and item.fetchMotor and item:fetchMotor()
	if
		typeof(motor) == "Instance"
		and motor:IsA("Motor6D")
		and motor.Part1
		and not motor:GetAttribute("EclipseAddedObject")
	then
		local ui = require("ui")
		require("confirm").open(
			ui.EclipseGUI,
			ui.RigItemTemplate,
			"DELETE ITEM",
			'Remove "'
				.. motor.Part1.Name
				.. '" and its keyframes from this animation? The part stays on the rig, and Ctrl+Z brings it back.',
			"Remove",

			function()
				delete.item(item)
			end
		)
		return
	end

	if not delete.item(item) then
		notice.show("SELECT AN ITEM", "select an item in the timeline")
	end
end

return delete
