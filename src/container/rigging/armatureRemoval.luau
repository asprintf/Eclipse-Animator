-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local selectedRig = require("selectedRig")
local confirm = require("confirm")
local notice = require("notification")
local import = require("armatureImport")
local runtime = require("armatureRuntime")
local limbIk = require("limbIk")
local membership = require("membership")
local pose = require("rigPose")
local boneMotor = require("boneMotor")
local history = require("history")
local removal = {}
local refs

function removal.remove(rig, arm)
	local state = refs.State
	if not rig.Parent or import.find(rig) ~= arm or not table.find(state.getAllRigs(), rig) then
		return false
	end

	refs.Finalize()
	local timeline = state.Timeline
	local raw = timeline:GetState()
	raw.Playing = false
	local animation = state.currentAnimations and state.currentAnimations[rig]
	if animation then
		animation:close()
	end

	local parent = arm.Parent
	local key = rig:GetAttribute("EclipseArmatureKey")
	local beforePose = pose.capture(rig)
	local beforeRuntime = runtime.snapshot(rig)
	local data = membership.capture(raw, arm)
	for motor in data.Keyframes do
		data.Keyframes[motor] = timeline:_snapshotMotorBucket(motor)
	end

	local defaults = table.clone(raw.DefaultPose)
	for _, object in arm:GetDescendants() do
		if object:IsA("ObjectValue") and object.Value then
			local rest = object:GetAttribute("EclipseArmatureRestC0")
			if typeof(rest) == "CFrame" then
				defaults[object.Value:IsA("Bone") and boneMotor.get(object.Value) or object.Value] =
					rest
			end
		end
	end

	local stashed = {}
	local store = require("root").get("EclipseArmatures", false)
	if key and store then
		for _, object in store:GetChildren() do
			if object:GetAttribute("EclipseArmatureKey") == key then
				stashed[object] = store
			end
		end
	end

	local current = data

	local function refresh()
		limbIk.invalidate(rig)
		timeline:ClearSelectedKeyframes()
		if state.Axis then
			state.Axis:ClearSelection()
		end

		refs.RefreshStructure()
		state.currentProjectSaved = false
	end

	local function undo()
		if not rig.Parent then
			return
		end

		rig:SetAttribute("EclipseArmatureKey", key)
		arm.Parent = parent
		for object, home in stashed do
			object.Parent = home
		end

		import.bind(arm, rig)
		local motors = {}
		for _, motor in runtime.collectMotors(rig) do
			motors[motor.Part1] = motor
		end

		local function remap(value)
			if typeof(value) == "table" and value.IsEclipseArmatureControl then
				return assert(motors[value.Part1], "Missing restored armature control")
			end

			return value
		end

		for field, values in data do
			if field == "owned" then
				continue
			end

			for object, value in values do
				local mapped = remap(object)
				if field == "Keyframes" then
					local bucket = {}
					for frame, record in value do
						local copy = table.clone(record)
						copy.Motor = mapped
						copy.Part = mapped.Part1
						bucket[frame] = copy
					end

					timeline:_restoreMotorBucket(mapped, bucket)
				else
					raw[field][mapped] = remap(value)
				end
			end
		end

		current = membership.capture(raw, arm)
		refresh()
		if beforeRuntime then
			assert(runtime.restore(rig, beforeRuntime), "Could not restore armature pose")
			runtime.evaluate(rig, true)
		end

		pose.restore(rig, beforePose)
	end

	local function redo()
		if not rig.Parent then
			return
		end

		runtime.restoreNativeGeometry(rig)
		membership.remove(raw, arm, current)
		arm.Parent = nil
		for object in stashed do
			object.Parent = nil
		end

		rig:SetAttribute("EclipseArmatureKey", nil)
		runtime.suspend(rig)
		refresh()
		pose.reset(rig, defaults, boneMotor)
	end

	local ok, err = xpcall(redo, debug.traceback)
	if not ok then
		undo()
		error(err)
	end

	history.record(undo, redo, "Remove armature")
	return true
end

function removal.open()
	if not refs or not refs.Active() then
		return
	end

	local rig = selectedRig.resolve(refs.State)
	local arm = rig and import.find(rig)
	if not arm then
		notice.show("REMOVE ARMATURE", "Select a rig with an imported armature first.")
		return
	end

	confirm.open(
		refs.ScreenGui,
		refs.RigItemTemplate,
		"REMOVE ARMATURE",
		'Remove the armature from "'
			.. rig.Name
			.. '"? Its control keyframes will be removed and the character pose will reset. You can undo this action.',
		"Remove",

		function()
			if not refs.Active() then
				return
			end

			local ok, err = pcall(removal.remove, rig, arm)
			if not ok then
				notice.show("REMOVE ARMATURE", (tostring(err):gsub("^.-:%d+: ", "")))
			end
		end
	)
end

function removal.init(options)
	refs = options
end

return removal
