-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local function frameProbeSignal(label, signal)
	return {
		Connect = function(_, callback)
			return frameProbeConnect(label, signal, callback)
		end,
	}
end

local require = require(script:FindFirstAncestor("container").requireModule)

local shortcuts = require("shortcuts")

local inputService = game:GetService("UserInputService")
local runService = game:GetService("RunService")
local cameraRig = require("cameraRig")
local display = require("cameraDisplay")
local history = require("history")
local rotationCursor = require("rotateCursor")
local controls = {}
local refs, drag, handles, hovered

function controls.isEditing(rig)
	return drag ~= nil and (rig == nil or drag.rig == rig)
end

local function selected()
	if not refs or refs.State.PresentationHidden or not refs.Active() then
		return nil
	end

	local state = refs.State
	local bone = state.Axis and state.Axis:GetSelectedBone()
	local source = bone and bone.Parent and bone.Parent:FindFirstChild("EclipseSourceRig")
	local rig = source and source.Value
	if not cameraRig.isRig(rig) then
		return nil
	end

	local motor = cameraRig.motor(rig, bone:GetAttribute("SourcePartName"))
	return cameraRig.isFov(motor) and motor or nil, bone
end

local function refresh()
	local state = refs.State
	if state.currentRig then
		state.Timeline:ApplyPoseAtTime(state.currentRig, state.Timeline:GetState().CurrentTime)
	end

	state.currentProjectSaved = false
end

function controls.edit(keys, value)
	if not refs or not tonumber(value) or #keys == 0 then
		return false
	end

	local timeline = refs.State.Timeline
	local before, after = {}, {}
	for _, key in keys do
		if not cameraRig.isFov(key.Motor) then
			return false
		end

		if not before[key.Motor] then
			before[key.Motor] = timeline:_snapshotMotorBucket(key.Motor)
			after[key.Motor] = timeline:_snapshotMotorBucket(key.Motor)
		end

		local copy = after[key.Motor][key.Frame]
		if not copy then
			return false
		end

		copy.C0 = cameraRig.encode(key.Motor, tonumber(value))
		copy.Position, copy.Rotation = copy.C0.Position, CFrame.identity
		copy.WorldCFrame, copy.Parented = nil, true
		copy.Channels, copy.ChannelPoseC0, copy.GraphCurves, copy.GraphOnly = nil, nil, nil, nil
	end

	local function apply(snapshot)
		for motor, bucket in snapshot do
			if motor.Parent then
				timeline:_restoreMotorBucket(motor, bucket)
			end
		end

		refresh()
	end

	apply(after)
	history.record(function()
		apply(before)
	end, function()
		apply(after)
	end, "Edit camera FOV")
	return true
end

function controls.begin(motor, mode, point)
	require("userInputService").cancelCameraGestures()
	if
		drag
		or (refs.State.PresentationHidden and mode ~= "view")
		or not cameraRig.isFov(motor)
		or refs.State.Timeline:GetState().Playing
	then
		return false
	end

	local rig = cameraRig.owner(motor)
	drag = {
		motor = motor,
		rig = rig,
		c0 = motor.C0,
		fov = cameraRig.fov(rig),
		mode = mode,
		point = point or inputService:GetMouseLocation(),
		frame = refs.State.Timeline:GetState().CurrentTime,
		bucket = refs.State.Timeline:_snapshotMotorBucket(motor),
	}
	if mode == "pointer" or mode == "view" then
		local pivot = mode == "view" and (cameraRig.viewFrame(rig) * CFrame.new(0, 0, -12)).Position
			or cameraRig.viewFrame(rig).Position
		rotationCursor.start(pivot, false)
	end

	return true
end

function controls.change(factor)
	if not drag or not drag.motor.Parent then
		return
	end

	local tangent = math.tan(math.rad(drag.fov) * 0.5)
	local value = math.deg(math.atan(tangent * math.max(0.01, factor))) * 2
	drag.motor.C0 = cameraRig.encode(drag.motor, value)
	local folder = refs.State.Rig:GetBonesFolder(drag.rig)
	if folder then
		display.update(folder, false)
	end
end

function controls.finish(cancel)
	if not drag then
		return false
	end

	local current = drag
	drag = nil
	if current.mode == "pointer" or current.mode == "view" then
		rotationCursor.stop()
	end

	if not current.motor.Parent then
		return true
	end

	if cancel then
		current.motor.C0 = current.c0
		return true
	end

	local final = current.motor.C0
	if final == current.c0 then
		return true
	end

	local timeline = refs.State.Timeline
	if timeline:IsRecording() then
		local raw = timeline:GetState()
		local time = raw.CurrentTime
		raw.CurrentTime = current.frame
		timeline:RecordKeyframeForMotorAtCurrentTime(
			current.motor.Part1,
			current.motor,
			final,
			refs.TrackContainer,
			refs.State.UIHelpers.SanitizeName
		)
		raw.CurrentTime = time
		local after = timeline:_snapshotMotorBucket(current.motor)

		local function apply(bucket)
			if not current.motor.Parent then
				return
			end

			timeline:_restoreMotorBucket(current.motor, bucket)
			refresh()
		end

		history.record(function()
			apply(current.bucket)
		end, function()
			apply(after)
		end, "Camera FOV")
	else
		history.record(function()
			if current.motor.Parent then
				current.motor.C0 = current.c0
			end
		end, function()
			if current.motor.Parent then
				current.motor.C0 = final
			end
		end, "Camera FOV")
	end

	refs.State.currentProjectSaved = false
	return true
end

function controls.start()
	local motor = selected()
	if not motor then
		return false
	end

	controls.begin(motor, "pointer")
	return true
end

function controls.input(input)
	if drag then
		if
			shortcuts.matches("Cancel", input)
			or input.UserInputType == Enum.UserInputType.MouseButton2
		then
			controls.finish(true)
		elseif
			(drag.mode == "pointer" or drag.mode == "view")
			and (
				input.UserInputType == Enum.UserInputType.MouseButton1
				or shortcuts.matches("ConfirmTransform", input)
			)
		then
			controls.finish(false)
		end

		return true
	end

	return hovered ~= nil
		and selected() ~= nil
		and input.UserInputType == Enum.UserInputType.MouseButton1
end

function controls.init(options)
	refs = options
	refs.State.CameraControls = controls
	handles = Instance.new("Handles")

	handles.Name = "CameraFOVScale"
	handles.Style = Enum.HandlesStyle.Resize
	handles.Faces =
		Faces.new(Enum.NormalId.Left, Enum.NormalId.Right, Enum.NormalId.Top, Enum.NormalId.Bottom)
	handles.Color3 = Color3.fromRGB(242, 171, 196)
	handles.Visible = false
	handles.Parent = refs.ScreenGui
	local connections = {}

	local function connect(signal, callback)
		table.insert(connections, signal:Connect(callback))
	end

	connect(handles.MouseEnter, function(face)
		hovered = face
	end)
	connect(handles.MouseLeave, function()
		hovered = nil
	end)
	connect(handles.MouseButton1Down, function()
		local motor = selected()
		if motor then
			controls.begin(motor, "handles")
		end
	end)
	connect(handles.MouseDrag, function(_, distance)
		controls.change(math.exp(distance / cameraRig.DEPTH))
	end)
	connect(handles.MouseButton1Up, function()
		if drag and drag.mode == "handles" then
			controls.finish(false)
		end
	end)
	connect(inputService.InputEnded, function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			and drag
			and drag.mode == "handles"
		then
			controls.finish(false)
		end
	end)
	connect(frameProbeSignal("cameraControls:290", runService.RenderStepped), function()
		if refs.State.PresentationHidden then
			if drag and drag.mode == "view" then
				if refs.State.Timeline:GetState().Playing then
					controls.finish(true)
				else
					controls.change(math.exp((drag.point.Y - inputService:GetMouseLocation().Y) / 220))
				end
			elseif drag then
				controls.finish(true)
			end

			hovered, handles.Adornee, handles.Visible = nil, nil, false
			return
		end

		local motor, bone = selected()
		if drag then
			if motor ~= drag.motor or refs.State.Timeline:GetState().Playing then
				controls.finish(true)
			elseif drag.mode == "pointer" then
				controls.change(math.exp((inputService:GetMouseLocation().X - drag.point.X) / 220))
			end
		end

		handles.Adornee = motor and bone or nil
		handles.Visible = motor ~= nil
			and not refs.State.Timeline:GetState().Playing
			and not (drag and drag.mode == "pointer")
		local selectedRig = bone and bone.Parent and bone.Parent:FindFirstChild("EclipseSourceRig")
		for _, rig in refs.State.getAllRigs() do
			if cameraRig.isRig(rig) then
				local folder = refs.State.Rig:GetBonesFolder(rig)
				if folder then
					display.update(
						folder,
						motor == nil and selectedRig ~= nil and selectedRig.Value == rig,
						refs.Active()
					)
				end
			end
		end
	end)
	refs.ScreenGui.Destroying:Once(function()
		controls.finish(true)
		for _, connection in connections do
			connection:Disconnect()
		end

		handles:Destroy()
	end)
end

return controls
