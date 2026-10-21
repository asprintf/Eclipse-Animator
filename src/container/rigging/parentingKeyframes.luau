-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local blenderEdit = require("blenderEdit")
local timelineState = require("rawState").Timeline
local parenting = require("parenting")
local graphCurves = require("graphCurves")
local limbIk = require("limbIk")
local headStabilizer = require("headStabilizer")
local history = require("history")

return function(Timeline)
	function Timeline:IsParentedAtTime(motor, time)
		local link = require("target").childAt(motor, time)
		if link then
			return not link.world
		end

		return limbIk.isDriven(motor, time)
			or parenting.isParentedAt(
				motor,
				timelineState.Keyframes[motor],
				time,
				timelineState.ParentingDefaults[motor]
			)
	end

	function Timeline:CaptureKeyframeParenting(motor, keyData, c0, skipChildCapture)
		if typeof(keyData.Parented) ~= "boolean" then
			local previous = nil
			for _, candidate in pairs(timelineState.Keyframes[motor] or {}) do
				if
					candidate ~= keyData
					and not candidate.GraphOnly
					and not candidate.Disabled
					and candidate.Time <= keyData.Time
					and (not previous or candidate.Time > previous.Time)
				then
					previous = candidate
				end
			end

			keyData.Parented =
				parenting.keyIsParented(motor, previous, timelineState.ParentingDefaults[motor])
		end

		if keyData.Parented then
			keyData.WorldCFrame = nil
		else
			local parentMotor = timelineState.MotorByPart[parenting.realPart0(motor)]
			local parentWorld = parentMotor
					and parenting.worldOf(parentMotor, timelineState.MotorByPart)
				or motor.Part0.CFrame
			keyData.WorldCFrame = parentWorld * c0 * motor.C1:Inverse()
		end

		limbIk.captureKey(motor, keyData)
		headStabilizer.captureKey(motor, keyData, c0)
		if not skipChildCapture then
			require("target").capture(motor, keyData, c0)
		end

		keyData.MasterWorld = keyData.WorldCFrame and require("masterControl").worldDelta(motor)
			or nil
		graphCurves.invalidate(timelineState.Keyframes[motor])
	end

	function Timeline:RefreshParentingControls(time, isParentedAt, childAt)
		time = time or timelineState.CurrentTime
		for button, entry in pairs(self._parentingControls or {}) do
			if not button.Parent then
				self._parentingControls[button] = nil
			else
				local parented
				if isParentedAt then
					parented = isParentedAt(entry.motor, time)
				end

				if parented == nil then
					parented = self:IsParentedAtTime(entry.motor, time)
				end

				local link = require("target").childAt(entry.motor, time)
				if link then
					parented = not link.world
				end

				local driven = limbIk.isDriven(entry.motor, time)
					or headStabilizer.isEnabled(entry.motor, time)
				local child = (not childAt or childAt(entry.motor, time))
					and require("target").childAt(entry.motor, time) ~= nil
				if entry.parented ~= parented or entry.driven ~= driven or entry.child ~= child then
					entry.parented, entry.driven, entry.child = parented, driven, child
					entry.refresh(parented, driven, child)
				end
			end
		end
	end

	function Timeline:RegisterParentingControl(button, motor, refresh, rig)
		self._parentingControls = self._parentingControls or setmetatable({}, { __mode = "k" })
		local parented = self:IsParentedAtTime(motor, timelineState.CurrentTime)
		limbIk.getRig(rig)
		local driven = limbIk.isDriven(motor, timelineState.CurrentTime)
			or headStabilizer.isEnabled(motor, timelineState.CurrentTime)
		local child = require("target").childAt(motor, timelineState.CurrentTime) ~= nil
		self._parentingControls[button] = {
			motor = motor,
			refresh = refresh,
			parented = parented,
			driven = driven,
			child = child,
			rig = rig,
		}
		refresh(parented, driven, child)
	end

	local function selectedParentingKeys(self, motor)
		local controls = {}
		for _, entry in self._parentingControls or {} do
			if entry.rig then
				controls[entry.motor] = entry.rig
			end
		end

		if not controls[motor] then
			return nil
		end

		local target = require("target")
		local keys = {}
		local includesMotor = false
		for key in timelineState.SelectedKeyframes or {} do
			local keyMotor = key.Motor
			local bucket = keyMotor and timelineState.Keyframes[keyMotor]
			if
				controls[keyMotor]
				and bucket
				and bucket[key.Frame] == key
				and not key.GraphOnly
				and keyMotor.Part1
				and (typeof(keyMotor) ~= "Instance" or keyMotor.Parent and not keyMotor:GetAttribute(
					"EclipseDisabled"
				))
				and not limbIk.isDriven(keyMotor, key.Time)
				and not headStabilizer.isEnabled(keyMotor, key.Time)
				and not target.childAt(keyMotor, key.Time)
			then
				table.insert(keys, key)
				includesMotor = includesMotor or keyMotor == motor
			end
		end

		if
			not includesMotor
			or #keys == 1 and keys[1].Frame == self:TimeToFrame(timelineState.CurrentTime)
		then
			return nil
		end

		return keys, controls
	end

	function Timeline:SwitchParentingForKeys(keys, controls)
		local allParented = true
		for _, key in keys do
			if
				not parenting.keyIsParented(
					key.Motor,
					key,
					timelineState.ParentingDefaults[key.Motor]
				)
			then
				allParented = false
				break
			end
		end

		local parented = not allParented
		local startTime = timelineState.CurrentTime
		local rigs, frames, motors, before = {}, {}, {}, {}
		timelineState.Playing = false
		for _, key in keys do
			rigs[controls[key.Motor]] = true
			frames[key.Frame] = frames[key.Frame] or {}
			table.insert(frames[key.Frame], key)
			if not motors[key.Motor] then
				motors[key.Motor] = true
				before[key.Motor] = self:_snapshotMotorBucket(key.Motor)
			end
		end

		for rig in rigs do
			self:CaptureDefaultPoseAdditive(rig)
		end

		local masterControl = require("masterControl")
		local captured = {}
		for frame, list in frames do
			local time = self:FrameToTime(frame)
			timelineState.CurrentTime = time
			for rig in rigs do
				self:ApplyPoseAtTime(rig, time)
			end

			for _, key in list do
				local keyMotor = key.Motor
				captured[key] = {
					c0 = keyMotor.C0,
					world = parenting.worldOf(keyMotor, timelineState.MotorByPart),
					master = masterControl.worldDelta(keyMotor),
				}
			end
		end

		local sanitize = self.refs.UIHelpers.SanitizeName
		local ok, err = pcall(function()
			for frame, list in frames do
				local time = self:FrameToTime(frame)
				timelineState.CurrentTime = time
				for rig in rigs do
					self:ApplyPoseAtTime(rig, time)
				end

				for _, key in list do
					local keyMotor, capture = key.Motor, captured[key]
					self:RecordKeyframeForMotorAtCurrentTime(
						keyMotor.Part1,
						keyMotor,
						capture.c0,
						nil,
						sanitize
					)
					local bucket = timelineState.Keyframes[keyMotor]
					local current = bucket and bucket[frame]
					if current then
						current.Parented = parented
						current.WorldCFrame = not parented and capture.world or nil
						current.MasterWorld = not parented and capture.master or nil
						current.PathTangentIn = nil
						current.PathTangentOut = nil
					end
				end
			end
		end)

		timelineState.CurrentTime = startTime

		local function refresh()
			for rig in rigs do
				self:ApplyPoseAtTime(rig, timelineState.CurrentTime)
			end

			self:RefreshAllKeyframeVisuals()
			self:RefreshAllChannelDiamondColors()
			if self.refs.SetCurrentRigUnsaved then
				self.refs.SetCurrentRigUnsaved()
			end
		end

		local function restore(snapshots)
			for keyMotor, snap in snapshots do
				self:_restoreMotorBucket(keyMotor, snap)
			end

			refresh()
		end

		if not ok then
			restore(before)
			error(err, 0)
		end

		local after = {}
		for keyMotor in motors do
			graphCurves.invalidate(timelineState.Keyframes[keyMotor])
			after[keyMotor] = self:_snapshotMotorBucket(keyMotor)
		end

		history.record(
			function()
				restore(before)
			end,
			function()
				restore(after)
			end,
			"Switch " .. #keys .. " keyframes to " .. (parented and "Parent" or "World"),
			self:TimeToFrame(startTime)
		)
		refresh()
	end

	function Timeline:SwitchParentingAtCurrentTime(motor, rig)
		if blenderEdit.blocked() then
			return
		end

		if not motor or not motor.Parent or not rig or motor:GetAttribute("EclipseDisabled") then
			return
		end

		if require("targets").switchSpace(motor, rig) then
			return
		end

		local driven = limbIk.drivingChain(motor, timelineState.CurrentTime)
		if driven then
			return self:SwitchIKAtCurrentTime(
				driven.owner,
				rig,
				{ motor = motor, parented = false }
			)
		end

		if headStabilizer.isEnabled(motor, timelineState.CurrentTime) then
			return
		end

		local selectedKeys, controls = selectedParentingKeys(self, motor)
		if selectedKeys then
			return self:SwitchParentingForKeys(selectedKeys, controls)
		end

		timelineState.Playing = false
		self:CaptureDefaultPoseAdditive(rig)
		local frame = self:TimeToFrame(timelineState.CurrentTime)
		local time = self:FrameToTime(frame)
		timelineState.CurrentTime = time
		self:ApplyPoseAtTime(rig, time)
		local parented = not self:IsParentedAtTime(motor, time)
		local before = self:_snapshotMotorBucket(motor)
		local c0 = motor.C0
		local world = parenting.worldOf(motor, timelineState.MotorByPart)
		local sanitize = self.refs.UIHelpers.SanitizeName
		self:RecordKeyframeForMotorAtCurrentTime(motor.Part1, motor, c0, nil, sanitize)
		local key = timelineState.Keyframes[motor][frame]
		key.Parented = parented
		key.WorldCFrame = not parented and world or nil
		key.MasterWorld = not parented and require("masterControl").worldDelta(motor) or nil
		key.PathTangentIn = nil
		key.PathTangentOut = nil
		graphCurves.invalidate(timelineState.Keyframes[motor])
		local after = self:_snapshotMotorBucket(motor)

		local function refresh()
			self:ApplyPoseAtTime(rig, timelineState.CurrentTime)
			self:RefreshAllKeyframeVisuals()
			self:RefreshAllChannelDiamondColors()
			if self.refs.SetCurrentRigUnsaved then
				self.refs.SetCurrentRigUnsaved()
			end
		end

		history.record(function()
			self:_restoreMotorBucket(motor, before)
			refresh()
		end, function()
			self:_restoreMotorBucket(motor, after)
			refresh()
		end, "Switch " .. motor.Part1.Name .. " to " .. (parented and "Parent" or "World"), frame)
		refresh()
	end
end
