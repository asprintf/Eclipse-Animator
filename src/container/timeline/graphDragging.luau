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
local blenderEdit = require("blenderEdit")
local graphCurves = require("graphCurves")
local userInputService = require("userInputService")

local state = require("rawState")
local mainState = require("state")
local history = require("history")
local motionPath = require("motionPath")
local timelineState = state.Timeline
local keyframeTransform = state.KeyframeTransform

local timeScale = require("timeScale")
local parkBase = 9999999

local function isPointInsideGui(gui, pos)
	if not gui or typeof(gui) ~= "Instance" then
		return false
	end

	local okPos, absPos = pcall(function()
		return gui.AbsolutePosition
	end)
	local okSize, absSize = pcall(function()
		return gui.AbsoluteSize
	end)

	if not okPos or not okSize or not absPos or not absSize then
		return false
	end

	return pos.X >= absPos.X
		and pos.X <= absPos.X + absSize.X
		and pos.Y >= absPos.Y
		and pos.Y <= absPos.Y + absSize.Y
end

return function(Timeline)
	function Timeline:IsMouseOverPluginAnimator()
		local animator = self.refs and self.refs.AnimatorFrame
		if not animator or not animator.Visible then
			return false
		end

		local pluginGui = self.refs and self.refs.PluginGui
		if pluginGui and pluginGui:IsA("LayerCollector") and not pluginGui.Enabled then
			return false
		end

		return userInputService.isGuiPointCompatible(animator)
			and isPointInsideGui(animator, userInputService:GetMouseLocation())
	end

	function Timeline:IsBlenderKeyframeTransformActive()
		return keyframeTransform.active == true
	end

	function Timeline:GetBlenderKeyframeTransformMode()
		return keyframeTransform.mode
	end

	local function captureOriginals(self)
		local snap = {}

		for _, keyData in ipairs(self:GetSelectedKeyframesList()) do
			if keyData and keyData.Motor and keyData.Frame ~= nil then
				table.insert(snap, {
					kind = "bone",
					keyData = keyData,
					originalFrame = keyData.Frame,
					originalC0 = keyData.C0,
					originalWorldCFrame = keyData.WorldCFrame,
					originalMasterWorld = keyData.MasterWorld,
					originalParented = keyData.Parented,
					motor = keyData.Motor,
					part = keyData.Part,
					template = keyData.Template,
					sanitizeName = keyData.SanitizeName,
				})
			end
		end

		for _, entry in ipairs(self:GetSelectedChannelKeyframesList()) do
			local keyData = entry.keyData
			local point = keyData
				and (
					keyData.GraphCurves and keyData.GraphCurves[entry.channelId]
					or keyData.Channels and keyData.Channels[entry.channelId]
				)
			if keyData and keyData.Motor and keyData.Frame ~= nil and point and not point.Empty then
				table.insert(snap, {
					kind = "channel",
					keyData = keyData,
					channelId = entry.channelId,
					originalFrame = keyData.Frame,
					originalValue = point.Value,
					motor = keyData.Motor,
					part = keyData.Part,
					sanitizeName = keyData.SanitizeName,
				})
			end
		end

		return snap
	end

	local function clearTransformState()
		local session = keyframeTransform.scaleSession
		if session then
			userInputService.setKeyCapture(nil)
			if session.modifiers then
				session.modifiers:Disconnect()
			end

			keyframeTransform.scaleSession = nil
		end

		keyframeTransform.active = false
		keyframeTransform.mode = nil
		keyframeTransform.frozen = false
		keyframeTransform.startMouseX = 0
		keyframeTransform.pivotFrame = 0
		keyframeTransform.pivotPixelX = 0
		keyframeTransform.originals = {}
		keyframeTransform.liveFrames = {}
	end

	local function modifier(left, right)
		return userInputService:IsKeyDown(Enum.KeyCode[left])
			or userInputService:IsKeyDown(Enum.KeyCode[right])
	end

	function Timeline:BeginTimeScaleInput(mouse, pivotPixel, pivotFrame)
		local session = timeScale.begin(mouse, pivotPixel, pivotFrame)
		session.endFrame = self:GetMaxFrame()
		session.snap = timelineState.KeyframeScaleSnap ~= false
		session.precision = modifier("LeftShift", "RightShift")
		session.seconds = modifier("LeftControl", "RightControl")
		session.before = {}
		for _, snap in keyframeTransform.originals do
			if not session.before[snap.motor] then
				session.before[snap.motor] = self:_snapshotMotorBucket(snap.motor)
			end
		end

		keyframeTransform.scaleSession = session

		local function finish(cancel)
			if keyframeTransform.frozen then
				return
			end

			keyframeTransform.frozen = true
			task.defer(function()
				if keyframeTransform.scaleSession ~= session then
					return
				end

				if cancel then
					self:CancelBlenderKeyframeTransform()
				else
					self:ConfirmBlenderKeyframeTransform()
				end
			end)
		end

		userInputService.setKeyCapture(function(input)
			if keyframeTransform.scaleSession ~= session or keyframeTransform.frozen then
				return
			end

			local name = input.KeyCode.Name
			if name == "Escape" or shortcuts.isKey("Cancel", input.KeyCode) then
				finish(true)
			elseif
				name == "Return"
				or name == "KeypadEnter"
				or shortcuts.isKey("ConfirmTransform", input.KeyCode)
				or shortcuts.isKey("ConfirmTransformAlternate", input.KeyCode)
			then
				finish(false)
			elseif name == "Tab" and modifier("LeftShift", "RightShift") then
				session.snap = not session.snap
				timelineState.KeyframeScaleSnap = session.snap
				self:ProcessBlenderKeyframeTransform(userInputService:GetMouseLocation())
			elseif
				timeScale.input(session, name)
				or name == "LeftControl"
				or name == "RightControl"
				or name == "LeftShift"
				or name == "RightShift"
			then
				self:ProcessBlenderKeyframeTransform(userInputService:GetMouseLocation())
			end
		end)
		session.modifiers = frameProbeConnect("graphDragging:199", game:GetService("RunService").Heartbeat, function()
			if keyframeTransform.scaleSession ~= session then
				return
			end

			local precision = modifier("LeftShift", "RightShift")
			local seconds = modifier("LeftControl", "RightControl")
			if session.precision ~= precision or session.seconds ~= seconds then
				session.precision, session.seconds = precision, seconds
				self:ProcessBlenderKeyframeTransform(userInputService:GetMouseLocation())
			end
		end)
	end

	function Timeline:UpdateTimeScale(mouse)
		local session = keyframeTransform.scaleSession
		session.precision = modifier("LeftShift", "RightShift")
		session.seconds = modifier("LeftControl", "RightControl")
		local factor = timeScale.value(session, timeScale.mouse(session, mouse, session.precision))
		local targets = {}
		local step = session.snap and (session.seconds and timelineState.FPS or 1) or nil
		session.valid = false
		if not factor then
			return false
		end

		local upper = math.huge
		local lower = -math.huge
		for _, snap in keyframeTransform.originals do
			local distance = snap.originalFrame - session.pivot
			if distance > 0 then
				upper = math.min(upper, (session.endFrame - session.pivot) / distance)
			elseif distance < 0 then
				lower = math.max(lower, (session.endFrame - session.pivot) / distance)
			end
		end

		if lower > upper then
			return false
		end

		factor = math.clamp(factor, lower, upper)
		for _, snap in keyframeTransform.originals do
			local target = math.min(
				session.endFrame,
				timeScale.frame(snap.originalFrame, session.pivot, factor, step, false)
			)
			if target ~= target or target < 0 then
				return false
			end

			targets[snap.keyData] = target
		end

		session.factor, session.valid = factor, true
		keyframeTransform.liveFrames = targets
		session.after = timeScale.build(
			session.before,
			keyframeTransform.originals,
			targets,
			timelineState.FPS,

			function(key)
				return self:_reconstructC0FromKeyData(key)
			end
		)
		return true
	end

	function Timeline:PreviewTimeScale(rig)
		local session = keyframeTransform.scaleSession
		if not session or not session.after then
			return
		end

		local saved = {}
		for motor, bucket in session.after do
			saved[motor] = timelineState.Keyframes[motor]
			timelineState.Keyframes[motor] = bucket
			graphCurves.invalidate(bucket)
			timelineState._motorUniform[motor], timelineState._motorHasScale[motor] = nil, nil
		end

		local ok, err = pcall(self.ApplyPoseAtTime, self, rig, timelineState.CurrentTime)
		for motor, bucket in saved do
			timelineState.Keyframes[motor] = bucket
			graphCurves.invalidate(bucket)
			timelineState._motorUniform[motor], timelineState._motorHasScale[motor] = nil, nil
		end

		if not ok then
			error(err)
		end
	end

	function Timeline:CommitTimeScale()
		local session = keyframeTransform.scaleSession
		if session.valid == false then
			keyframeTransform.frozen = false
			return
		end

		local originals = keyframeTransform.originals
		local targets = keyframeTransform.liveFrames
		local changed = false
		local first, last = math.huge, 0
		for _, snap in originals do
			local target = targets[snap.keyData] or snap.originalFrame
			changed = changed or target ~= snap.originalFrame
			first = math.min(first, snap.originalFrame)
			last = math.max(last, target)
		end

		if not changed then
			self:CancelBlenderKeyframeTransform()
			return
		end

		local before, after = session.before, session.after

		local function restore(buckets, moved)
			for motor, bucket in buckets do
				self:_restoreMotorBucket(motor, bucket)
			end

			timelineState.SelectedKeyframes = {}
			timelineState.SelectedChannelKeyframes = {}
			timelineState.SelectedKeyframe = nil
			for _, snap in originals do
				local frame = moved and (targets[snap.keyData] or snap.originalFrame)
					or snap.originalFrame
				local key = timelineState.Keyframes[snap.motor][frame]
				if key then
					if snap.kind == "bone" then
						timelineState.SelectedKeyframes[key] = true
					elseif not timelineState.SelectedKeyframes[key] then
						timelineState.SelectedChannelKeyframes[key] = timelineState.SelectedChannelKeyframes[key]
							or {}
						timelineState.SelectedChannelKeyframes[key][snap.channelId] = true
					end

					timelineState.SelectedKeyframe = key
				end
			end

			self:RefreshAllKeyframeVisuals()
			self:RefreshAllTimelineKeyframePositions()
			if mainState.currentRig then
				self:ApplyPoseAtTime(mainState.currentRig, timelineState.CurrentTime)
			end

			if mainState.GraphEditor then
				mainState.GraphEditor.invalidate()
			end

			mainState.currentProjectSaved = false
			motionPath.markDirty()
		end

		clearTransformState()
		local ok, err = pcall(restore, after, true)
		if not ok then
			restore(before, false)
			error(err)
		end

		history.record(function()
			restore(before, false)
		end, function()
			restore(after, true)
		end, "Scale keyframes", first, last)
	end

	function Timeline:NudgeSelectedKeyframes(delta)
		if
			blenderEdit.blocked()
			or keyframeTransform.active
			or self:IsExportLocked()
			or mainState.LoadingProject
			or timelineState.Playing
			or history.isApplying()
		then
			return false
		end

		local originals = captureOriginals(self)
		if #originals == 0 then
			return false
		end

		local first, last = math.huge, -math.huge
		for _, snap in originals do
			first = math.min(first, snap.originalFrame)
			last = math.max(last, snap.originalFrame)
		end

		delta = math.clamp(math.round(delta), -first, math.max(0, self:GetMaxFrame() - last))
		if self.ConstrainGroupedDrag then
			delta = self:ConstrainGroupedDrag(delta, originals)
		end

		if not delta or delta == 0 then
			return false
		end

		keyframeTransform.active = true
		keyframeTransform.mode = "move"
		keyframeTransform.originals = originals
		keyframeTransform.liveFrames = {}
		for _, snap in originals do
			keyframeTransform.liveFrames[snap.keyData] = snap.originalFrame + delta
		end

		self:ConfirmBlenderKeyframeTransform()
		return true
	end

	function Timeline:StartBlenderKeyframeMove()
		require("userInputService").cancelCameraGestures()
		if blenderEdit.blocked() then
			return
		end

		if keyframeTransform.active then
			return false
		end

		local originals = captureOriginals(self)
		if #originals == 0 then
			return false
		end

		local mousePos = userInputService:GetMouseLocation()

		keyframeTransform.active = true
		keyframeTransform.mode = "move"
		keyframeTransform.startMouseX = mousePos.X
		keyframeTransform.originals = originals
		keyframeTransform.liveFrames = {}

		for _, snap in ipairs(originals) do
			keyframeTransform.liveFrames[snap.keyData] = snap.originalFrame
		end

		return true
	end

	function Timeline:StartBlenderKeyframeScale()
		require("userInputService").cancelCameraGestures()
		if blenderEdit.blocked() then
			return
		end

		if keyframeTransform.active then
			return false
		end

		local originals = captureOriginals(self)
		if #originals == 0 then
			return false
		end

		local scaleGui = self.refs and self.refs.Scale
		if not scaleGui then
			return false
		end

		local mousePos = userInputService:GetMouseLocation()

		local pivotFrame = self:TimeToFrame(timelineState.CurrentTime)
		local pivotPixelX = scaleGui.AbsolutePosition.X + self:FrameToVisibleX(pivotFrame)

		local startMouseX = mousePos.X

		keyframeTransform.active = true
		keyframeTransform.mode = "scale"
		keyframeTransform.startMouseX = startMouseX
		keyframeTransform.pivotFrame = pivotFrame
		keyframeTransform.pivotPixelX = pivotPixelX
		keyframeTransform.originals = originals
		keyframeTransform.liveFrames = {}

		for _, snap in ipairs(originals) do
			keyframeTransform.liveFrames[snap.keyData] = snap.originalFrame
		end

		self:BeginTimeScaleInput(mousePos, pivotPixelX, pivotFrame)
		return true
	end

	function Timeline:ProcessBlenderKeyframeTransform(mousePos)
		if not keyframeTransform.active then
			return
		end

		if keyframeTransform.frozen then
			return
		end

		local scaleGui = self.refs and self.refs.Scale
		if not scaleGui then
			return
		end

		local maxFrame = self:GetMaxFrame()

		local groupedDelta
		if keyframeTransform.mode == "move" and self.ConstrainGroupedDrag then
			local start =
				self:PixelToFrame(keyframeTransform.startMouseX - scaleGui.AbsolutePosition.X)
			local current = self:PixelToFrame(mousePos.X - scaleGui.AbsolutePosition.X)
			groupedDelta = self:ConstrainGroupedDrag(current - start, keyframeTransform.originals)
			if groupedDelta == nil then
				return
			end
		end

		local function computeTarget(originalFrame)
			if keyframeTransform.mode == "move" then
				local startTimelineX = keyframeTransform.startMouseX - scaleGui.AbsolutePosition.X
				local currentTimelineX = mousePos.X - scaleGui.AbsolutePosition.X
				local startFrame = self:PixelToFrame(startTimelineX)
				local currentFrame = self:PixelToFrame(currentTimelineX)
				return math.clamp(
					originalFrame + (groupedDelta or (currentFrame - startFrame)),
					0,
					maxFrame
				)
			end

			return originalFrame
		end

		if keyframeTransform.mode == "scale" then
			if not self:UpdateTimeScale(mousePos) then
				return
			end
		else
			local bonesByMotor = {}
			for _, snap in ipairs(keyframeTransform.originals) do
				if snap.kind == "bone" then
					bonesByMotor[snap.motor] = bonesByMotor[snap.motor] or {}
					table.insert(bonesByMotor[snap.motor], snap)
				end
			end

			for _, snaps in pairs(bonesByMotor) do
				table.sort(snaps, function(a, b)
					return a.originalFrame < b.originalFrame
				end)
				local lastTarget = nil
				for _, snap in ipairs(snaps) do
					local target = computeTarget(snap.originalFrame)
					if lastTarget ~= nil and target <= lastTarget then
						target = lastTarget + 1
					end

					keyframeTransform.liveFrames[snap.keyData] = math.clamp(target, 0, maxFrame)
					lastTarget = keyframeTransform.liveFrames[snap.keyData]
				end
			end

			for _, snap in ipairs(keyframeTransform.originals) do
				if snap.kind == "channel" then
					keyframeTransform.liveFrames[snap.keyData] = computeTarget(snap.originalFrame)
				end
			end
		end

		local movedBoneButtons = {}
		for _, snap in ipairs(keyframeTransform.originals) do
			local target = keyframeTransform.liveFrames[snap.keyData] or snap.originalFrame

			if snap.keyData.Button and not movedBoneButtons[snap.keyData] then
				movedBoneButtons[snap.keyData] = true
				snap.keyData.Button.Position = UDim2.new(0, self:FrameToVisibleX(target), 0.5, 0)

				if snap.kind == "bone" then
					local channelRows = timelineState.ChannelTracks[snap.motor]
					if channelRows then
						local channelName = "ChannelKF_" .. snap.originalFrame
						for _, row in pairs(channelRows) do
							local container = self:GetTrackKeyframesContainer(row)
							if container then
								local chBtn = container:FindFirstChild(channelName)
								if chBtn then
									chBtn.Position =
										UDim2.new(0, self:FrameToVisibleX(target), 0.5, 0)
								end
							end
						end
					end
				end
			end

			if snap.kind == "channel" then
				local channelRows = timelineState.ChannelTracks[snap.motor]
				local row = channelRows and channelRows[snap.channelId]
				if row then
					local container = self:GetTrackKeyframesContainer(row)
					if container then
						local kfBtn = container:FindFirstChild("ChannelKF_" .. snap.originalFrame)
						if kfBtn then
							kfBtn.Position = UDim2.new(0, self:FrameToVisibleX(target), 0.5, 0)
						end
					end
				end
			end
		end

		if self.RefreshIKEndMarkerPositions then
			self:RefreshIKEndMarkerPositions()
		end

		local rig = mainState.currentRig
		if rig then
			self:ApplyLivePosePreview(rig)
		end
	end

	function Timeline:ApplyLivePosePreview(rig)
		if keyframeTransform.scaleSession then
			return self:PreviewTimeScale(rig)
		end

		if not rig then
			return
		end

		if not keyframeTransform.active then
			return
		end

		local boneSnapKeyDatas = {}
		local affectedMotors = {}
		for _, snap in ipairs(keyframeTransform.originals) do
			if snap.kind ~= "channel" then
				boneSnapKeyDatas[snap.keyData] = true
				affectedMotors[snap.motor] = true
			end
		end

		local savedBuckets = {}
		for motor in pairs(affectedMotors) do
			local original = timelineState.Keyframes[motor]
			if original then
				savedBuckets[motor] = original
				local rebuilt = {}
				for frame, keyData in pairs(original) do
					local effFrame = (
						boneSnapKeyDatas[keyData] and keyframeTransform.liveFrames[keyData]
					) or frame
					rebuilt[effFrame] = keyData
				end

				timelineState.Keyframes[motor] = rebuilt
			end
		end

		local savedTimes = {}
		local savedFrames = {}
		for _, snap in ipairs(keyframeTransform.originals) do
			if snap.kind ~= "channel" then
				local keyData = snap.keyData
				local effFrame = keyframeTransform.liveFrames[keyData] or snap.originalFrame
				savedTimes[keyData] = keyData.Time
				savedFrames[keyData] = keyData.Frame
				keyData.Time = self:FrameToTime(effFrame)
				keyData.Frame = effFrame
			end
		end

		local ok, err = pcall(function()
			self:ApplyPoseAtTime(rig, timelineState.CurrentTime)
		end)

		for motor, original in pairs(savedBuckets) do
			timelineState.Keyframes[motor] = original
		end

		for keyData, t in pairs(savedTimes) do
			keyData.Time = t
		end

		for keyData, f in pairs(savedFrames) do
			keyData.Frame = f
		end

		if not ok then
			warn("ApplyLivePosePreview failed:", err)
		end
	end

	local function buildKeyframeAtFrame(
		self,
		motor,
		frame,
		c0,
		worldCFrame,
		part,
		sanitizeName,
		channels,
		parented,
		metadata
	)
		local bucket = self:GetMotorKeyframeBucket(motor)
		if not bucket then
			return nil
		end

		bucket[frame] = bucket[frame] or {}
		local keyData = bucket[frame]
		keyData.Time = self:FrameToTime(frame)
		keyData.C0 = c0
		keyData.Position = c0 and c0.Position or nil
		keyData.Rotation = c0 and (c0 - c0.Position) or nil
		keyData.Motor = motor
		keyData.Part = part
		keyData.Frame = frame
		keyData.SanitizeName = sanitizeName
		keyData.WorldCFrame = worldCFrame
		keyData.MasterWorld = metadata and metadata.MasterWorld
		keyData.Parented = parented
		keyData.Disabled = metadata and metadata.Disabled
		keyData.ChannelPoseC0 = metadata and metadata.ChannelPoseC0
		keyData.KeyGroups = metadata and graphCurves.clone(metadata.KeyGroups)
		keyData.WholePoseScale = metadata and graphCurves.clone(metadata.WholePoseScale)
		keyData.PhysicsLead = metadata and graphCurves.clone(metadata.PhysicsLead)
		keyData.PhysicsTail = metadata and metadata.PhysicsTail
		keyData.GraphOnly = metadata and metadata.GraphOnly
		keyData.GraphCurves = metadata and graphCurves.clone(metadata.GraphCurves)
		graphCurves.invalidate(timelineState.Keyframes[motor])
		if metadata then
			keyData.IK = metadata.IK
			keyData.IKTarget = metadata.IKTarget
			keyData.IKPole = metadata.IKPole
			keyData.IKBaseC0 = metadata.IKBaseC0
			keyData.IKBaseWorld = metadata.IKBaseWorld
			keyData.IKAnchor = metadata.IKAnchor
			keyData.IKRigWorld = metadata.IKRigWorld
			keyData.CamTrackTo = metadata.CamTrackTo
			keyData.CamTargetEnabled = metadata.CamTargetEnabled
			keyData.CamAttachTarget = require("graphCurves").clone(metadata.CamAttachTarget)
			keyData.FovFollowAnchor = metadata.FovFollowAnchor
			keyData.CamTargetParent = metadata.CamTargetParent
			keyData.CamTargetAnchor = metadata.CamTargetAnchor
			keyData.IKRoot = metadata.IKRoot
			keyData.IKPoleFollowsTarget = metadata.IKPoleFollowsTarget
			keyData.IKRestoreParented = metadata.IKRestoreParented
		end

		if channels then
			local newChannels = {}
			for chId, ch in pairs(channels) do
				if type(ch) == "table" then
					newChannels[chId] = graphCurves.clone(ch)
				end
			end

			keyData.Channels = newChannels
		end

		self:CreateOrUpdateTimelineKeyframeButton(part, motor, frame, nil, sanitizeName)
		self:_addChannelDiamondAtFrame(motor, frame)

		return keyData
	end

	local function applyTransformCommit(self, originals, liveFrames)
		local entries = {}
		for _, snap in ipairs(originals) do
			if snap.kind ~= "channel" then
				local target = liveFrames[snap.keyData] or snap.originalFrame
				if target ~= snap.originalFrame then
					table.insert(entries, {
						snap = snap,
						target = target,
					})
				end
			end
		end

		if #entries == 0 then
			return false, {}
		end

		local replaced = {}
		local originalSet = {}
		for _, snap in ipairs(originals) do
			if snap.kind ~= "channel" then
				originalSet[snap.motor] = originalSet[snap.motor] or {}
				originalSet[snap.motor][snap.originalFrame] = true
			end
		end

		for _, e in ipairs(entries) do
			local bucket = timelineState.Keyframes[e.snap.motor]
			local existing = bucket and bucket[e.target]
			local isSelfOrSelected = originalSet[e.snap.motor]
				and originalSet[e.snap.motor][e.target]
			if existing and not isSelfOrSelected then
				local channelsCopy = nil
				if existing.Channels then
					channelsCopy = {}
					for chId, ch in pairs(existing.Channels) do
						if type(ch) == "table" then
							channelsCopy[chId] = graphCurves.clone(ch)
						end
					end
				end

				table.insert(replaced, {
					motor = e.snap.motor,
					part = existing.Part or e.snap.part,
					frame = e.target,
					c0 = existing.C0,
					worldCFrame = existing.WorldCFrame,
					MasterWorld = existing.MasterWorld,
					parented = existing.Parented,
					IK = existing.IK,
					IKTarget = existing.IKTarget,
					IKPole = existing.IKPole,
					IKBaseC0 = existing.IKBaseC0,
					IKBaseWorld = existing.IKBaseWorld,
					IKAnchor = existing.IKAnchor,
					IKRigWorld = existing.IKRigWorld,
					CamTrackTo = existing.CamTrackTo,
					CamTargetEnabled = existing.CamTargetEnabled,
					CamAttachTarget = require("graphCurves").clone(existing.CamAttachTarget),
					FovFollowAnchor = existing.FovFollowAnchor,
					CamTargetParent = existing.CamTargetParent,
					CamTargetAnchor = existing.CamTargetAnchor,
					IKRoot = existing.IKRoot,
					IKPoleFollowsTarget = existing.IKPoleFollowsTarget,
					IKRestoreParented = existing.IKRestoreParented,
					Disabled = existing.Disabled,
					ChannelPoseC0 = existing.ChannelPoseC0,
					KeyGroups = graphCurves.clone(existing.KeyGroups),
					WholePoseScale = graphCurves.clone(existing.WholePoseScale),
					PhysicsLead = graphCurves.clone(existing.PhysicsLead),
					PhysicsTail = existing.PhysicsTail,
					GraphOnly = existing.GraphOnly,
					GraphCurves = graphCurves.clone(existing.GraphCurves),
					sanitizeName = existing.SanitizeName or e.snap.sanitizeName,
					channels = channelsCopy,
				})
			end
		end

		for i, e in ipairs(entries) do
			local parkFrame = parkBase + i
			self:MoveKeyframe(
				e.snap.part,
				e.snap.motor,
				e.snap.originalFrame,
				parkFrame,
				e.snap.template,
				e.snap.sanitizeName,
				true
			)
			e.parkFrame = parkFrame
		end

		for _, e in ipairs(entries) do
			self:MoveKeyframe(
				e.snap.part,
				e.snap.motor,
				e.parkFrame,
				e.target,
				e.snap.template,
				e.snap.sanitizeName,
				true
			)
		end

		return true, replaced
	end

	function Timeline:ConfirmBlenderKeyframeTransform()
		if keyframeTransform.scaleSession then
			return self:CommitTimeScale()
		end

		if not keyframeTransform.active then
			return
		end

		local timeline = self
		local originalsSnapshot = keyframeTransform.originals
		local liveFramesSnapshot = {}
		for k, v in pairs(keyframeTransform.liveFrames) do
			liveFramesSnapshot[k] = v
		end

		local modeLabel = keyframeTransform.mode == "scale" and "Scale" or "Move"

		local function snapshotKd(motor, frame)
			local b = timelineState.Keyframes[motor]
			local kd = b and b[frame]
			if not kd then
				return { existed = false }
			end

			local channelsCopy = {}
			if kd.Channels then
				for chId, ch in pairs(kd.Channels) do
					channelsCopy[chId] = graphCurves.clone(ch)
				end
			end

			return {
				existed = true,
				channels = channelsCopy,
				part = kd.Part,
				sanitizeName = kd.SanitizeName,
				c0 = kd.C0,
				worldCFrame = kd.WorldCFrame,
				MasterWorld = kd.MasterWorld,
				parented = kd.Parented,
				IK = kd.IK,
				IKTarget = kd.IKTarget,
				IKPole = kd.IKPole,
				IKBaseC0 = kd.IKBaseC0,
				IKBaseWorld = kd.IKBaseWorld,
				IKAnchor = kd.IKAnchor,
				IKRigWorld = kd.IKRigWorld,
				CamTrackTo = kd.CamTrackTo,
				CamTargetEnabled = kd.CamTargetEnabled,
				CamAttachTarget = require("graphCurves").clone(kd.CamAttachTarget),
				FovFollowAnchor = kd.FovFollowAnchor,
				CamTargetParent = kd.CamTargetParent,
				CamTargetAnchor = kd.CamTargetAnchor,
				IKRoot = kd.IKRoot,
				IKPoleFollowsTarget = kd.IKPoleFollowsTarget,
				IKRestoreParented = kd.IKRestoreParented,
				Disabled = kd.Disabled,
				ChannelPoseC0 = kd.ChannelPoseC0,
				KeyGroups = graphCurves.clone(kd.KeyGroups),
				WholePoseScale = graphCurves.clone(kd.WholePoseScale),
				PhysicsLead = graphCurves.clone(kd.PhysicsLead),
				PhysicsTail = kd.PhysicsTail,
				GraphOnly = kd.GraphOnly,
				GraphCurves = graphCurves.clone(kd.GraphCurves),
			}
		end

		local function restoreFromSnapshot(motor, frame, snap)
			local b = timelineState.Keyframes[motor]
			if not b then
				return
			end

			if not snap.existed then
				local kd = b[frame]
				if kd then
					if kd.Button then
						kd.Button:Destroy()
					end

					b[frame] = nil
				end

				timeline:_removeChannelDiamondAtFrame(motor, frame)
				return
			end

			local kd = b[frame]
			if not kd then
				b[frame] = {
					Frame = frame,
					Time = frame / timelineState.FPS,
					Motor = motor,
					Part = snap.part,
					SanitizeName = snap.sanitizeName,
					Channels = {},
				}
				kd = b[frame]
			end

			kd.Channels = {}
			for chId, ch in pairs(snap.channels) do
				kd.Channels[chId] = graphCurves.clone(ch)
			end

			kd.C0 = snap.c0 or timeline:_reconstructC0FromKeyData(kd) or kd.C0
			if kd.C0 then
				kd.Position = kd.C0.Position
				kd.Rotation = kd.C0 - kd.C0.Position
			end

			kd.Disabled, kd.ChannelPoseC0, kd.WholePoseScale =
				snap.Disabled, snap.ChannelPoseC0, graphCurves.clone(snap.WholePoseScale)
			kd.PhysicsLead, kd.PhysicsTail = graphCurves.clone(snap.PhysicsLead), snap.PhysicsTail
			kd.WorldCFrame = snap.worldCFrame
			kd.MasterWorld = snap.MasterWorld
			kd.Parented = snap.parented
			kd.IK = snap.IK
			kd.IKTarget = snap.IKTarget
			kd.IKPole = snap.IKPole
			kd.IKBaseC0 = snap.IKBaseC0
			kd.IKBaseWorld = snap.IKBaseWorld
			kd.IKAnchor = snap.IKAnchor
			kd.IKRigWorld = snap.IKRigWorld
			kd.CamTrackTo = snap.CamTrackTo
			kd.CamTargetEnabled = snap.CamTargetEnabled
			kd.CamAttachTarget = require("graphCurves").clone(snap.CamAttachTarget)
			kd.FovFollowAnchor = snap.FovFollowAnchor
			kd.CamTargetParent = snap.CamTargetParent
			kd.CamTargetAnchor = snap.CamTargetAnchor
			kd.IKRoot = snap.IKRoot
			kd.IKPoleFollowsTarget = snap.IKPoleFollowsTarget
			kd.IKRestoreParented = snap.IKRestoreParented
			kd.KeyGroups = graphCurves.clone(snap.KeyGroups)
			kd.GraphOnly, kd.GraphCurves = snap.GraphOnly, graphCurves.clone(snap.GraphCurves)
			graphCurves.invalidate(timelineState.Keyframes[motor])
			timeline:CreateOrUpdateTimelineKeyframeButton(
				snap.part,
				motor,
				frame,
				nil,
				snap.sanitizeName
			)
			timeline:_addChannelDiamondAtFrame(motor, frame)
		end

		local channelTouchedFrames = {}
		local channelEntries = {}
		for _, snap in ipairs(originalsSnapshot) do
			if snap.kind == "channel" then
				local target = liveFramesSnapshot[snap.keyData] or snap.originalFrame
				if target ~= snap.originalFrame then
					channelTouchedFrames[snap.motor] = channelTouchedFrames[snap.motor] or {}
					channelTouchedFrames[snap.motor][snap.originalFrame] = true
					channelTouchedFrames[snap.motor][target] = true
					table.insert(channelEntries, {
						motor = snap.motor,
						originalFrame = snap.originalFrame,
						target = target,
						channelId = snap.channelId,
					})
				end
			end
		end

		local channelSnapshotsBefore = {}
		for motor, frameSet in pairs(channelTouchedFrames) do
			channelSnapshotsBefore[motor] = {}
			for frame in pairs(frameSet) do
				channelSnapshotsBefore[motor][frame] = snapshotKd(motor, frame)
			end
		end

		local boneChanged, replaced =
			applyTransformCommit(self, originalsSnapshot, liveFramesSnapshot)

		table.sort(channelEntries, function(a, b)
			local aDelta = a.target - a.originalFrame
			local bDelta = b.target - b.originalFrame
			if aDelta * bDelta < 0 then
				return aDelta > 0
			end

			if aDelta > 0 then
				return a.originalFrame > b.originalFrame
			end

			return a.originalFrame < b.originalFrame
		end)

		local channelChanged = false
		for _, entry in ipairs(channelEntries) do
			local peeled = self:PeelOffChannelKeyframe(
				entry.motor,
				entry.originalFrame,
				entry.target,
				entry.channelId
			)
			if peeled then
				channelChanged = true
			end
		end

		local channelSnapshotsAfter = {}
		for motor, frameSet in pairs(channelTouchedFrames) do
			channelSnapshotsAfter[motor] = {}
			for frame in pairs(frameSet) do
				channelSnapshotsAfter[motor][frame] = snapshotKd(motor, frame)
			end
		end

		for motor in pairs(channelTouchedFrames) do
			self:RefreshAllChannelDiamondsForMotor(motor)
		end

		clearTransformState()
		self:RefreshAllKeyframeVisuals()

		local rig = mainState.currentRig
		if rig then
			self:ApplyPoseAtTime(rig, timelineState.CurrentTime)
		end

		if not boneChanged and not channelChanged then
			return
		end

		local entries = {}
		for _, snap in ipairs(originalsSnapshot) do
			if snap.kind ~= "channel" then
				local target = liveFramesSnapshot[snap.keyData] or snap.originalFrame
				if target ~= snap.originalFrame then
					table.insert(entries, {
						motor = snap.motor,
						part = snap.part,
						originalFrame = snap.originalFrame,
						targetFrame = target,
						c0 = snap.originalC0,
						worldCFrame = snap.originalWorldCFrame,
						MasterWorld = snap.originalMasterWorld,
						parented = snap.originalParented,
						template = snap.template,
						sanitizeName = snap.sanitizeName,
					})
				end
			end
		end

		local jumpFrameForUndo = math.huge
		local jumpFrameForRedo = math.huge
		for _, e in ipairs(entries) do
			if e.originalFrame < jumpFrameForUndo then
				jumpFrameForUndo = e.originalFrame
			end

			if e.targetFrame < jumpFrameForRedo then
				jumpFrameForRedo = e.targetFrame
			end
		end

		for _, e in ipairs(channelEntries) do
			if e.originalFrame < jumpFrameForUndo then
				jumpFrameForUndo = e.originalFrame
			end

			if e.target < jumpFrameForRedo then
				jumpFrameForRedo = e.target
			end
		end

		if jumpFrameForUndo == math.huge then
			jumpFrameForUndo = nil
		end

		if jumpFrameForRedo == math.huge then
			jumpFrameForRedo = nil
		end

		local undoFn = function()
			for i, e in ipairs(entries) do
				local parkFrame = parkBase + i
				timeline:MoveKeyframe(
					e.part,
					e.motor,
					e.targetFrame,
					parkFrame,
					e.template,
					e.sanitizeName,
					true
				)
				e._undoParkFrame = parkFrame
			end

			for _, e in ipairs(entries) do
				timeline:MoveKeyframe(
					e.part,
					e.motor,
					e._undoParkFrame,
					e.originalFrame,
					e.template,
					e.sanitizeName,
					true
				)
			end

			for _, r in ipairs(replaced) do
				buildKeyframeAtFrame(
					timeline,
					r.motor,
					r.frame,
					r.c0,
					r.worldCFrame,
					r.part,
					r.sanitizeName,
					r.channels,
					r.parented,
					r
				)
			end

			for motor, frames in pairs(channelSnapshotsBefore) do
				for frame, snap in pairs(frames) do
					restoreFromSnapshot(motor, frame, snap)
				end
			end

			timeline:RefreshAllKeyframeVisuals()
			motionPath.markDirty()
			local rigUndo = mainState.currentRig
			if rigUndo then
				timeline:ApplyPoseAtTime(rigUndo, timelineState.CurrentTime)
			end
		end

		local redoFn = function()
			for i, e in ipairs(entries) do
				local parkFrame = parkBase + i
				timeline:MoveKeyframe(
					e.part,
					e.motor,
					e.originalFrame,
					parkFrame,
					e.template,
					e.sanitizeName,
					true
				)
				e._redoParkFrame = parkFrame
			end

			for _, e in ipairs(entries) do
				timeline:MoveKeyframe(
					e.part,
					e.motor,
					e._redoParkFrame,
					e.targetFrame,
					e.template,
					e.sanitizeName,
					true
				)
			end

			for motor, frames in pairs(channelSnapshotsAfter) do
				for frame, snap in pairs(frames) do
					restoreFromSnapshot(motor, frame, snap)
				end
			end

			timeline:RefreshAllKeyframeVisuals()
			motionPath.markDirty()
			local rigRedo = mainState.currentRig
			if rigRedo then
				timeline:ApplyPoseAtTime(rigRedo, timelineState.CurrentTime)
			end
		end

		local totalCount = #entries + #channelEntries
		local desc = (totalCount > 1) and (modeLabel .. " " .. tostring(totalCount) .. " keyframes")
			or (modeLabel .. " keyframe")

		history.record(undoFn, redoFn, desc, jumpFrameForUndo, jumpFrameForRedo)
	end

	function Timeline:CancelBlenderKeyframeTransform()
		if not keyframeTransform.active then
			return
		end

		local resetButtons = {}
		for _, snap in ipairs(keyframeTransform.originals) do
			if snap.keyData and snap.keyData.Button and not resetButtons[snap.keyData] then
				resetButtons[snap.keyData] = true
				snap.keyData.Button.Position =
					UDim2.new(0, self:FrameToVisibleX(snap.originalFrame), 0.5, 0)
			end

			if snap.kind == "channel" then
				local channelRows = timelineState.ChannelTracks[snap.motor]
				local row = channelRows and channelRows[snap.channelId]
				if row then
					local container = self:GetTrackKeyframesContainer(row)
					if container then
						local kfBtn = container:FindFirstChild("ChannelKF_" .. snap.originalFrame)
						if kfBtn then
							kfBtn.Position =
								UDim2.new(0, self:FrameToVisibleX(snap.originalFrame), 0.5, 0)
						end
					end
				end
			end
		end

		clearTransformState()
		self:RefreshAllKeyframeVisuals()

		local rig = mainState.currentRig
		if rig then
			self:ApplyPoseAtTime(rig, timelineState.CurrentTime)
		end
	end

	function Timeline:BindBlenderKeyframeTransform()
		if timelineState._BlenderKFTransformBound then
			return
		end

		timelineState._BlenderKFTransformBound = true
		userInputService.WindowFocusReleased:Connect(function()
			if keyframeTransform.active then
				self:CancelBlenderKeyframeTransform()
			end
		end)

		local timeline = self

		userInputService.InputBegan:Connect(function(input, gameProcessed)
			if not keyframeTransform.active then
				return
			end

			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				keyframeTransform.frozen = true
				task.defer(function()
					if keyframeTransform.active then
						timeline:ConfirmBlenderKeyframeTransform()
					end
				end)
			elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
				keyframeTransform.frozen = true
				task.defer(function()
					if keyframeTransform.active then
						timeline:CancelBlenderKeyframeTransform()
					end
				end)
			elseif input.UserInputType == Enum.UserInputType.Keyboard then
				if shortcuts.matches("Cancel", input) then
					keyframeTransform.frozen = true
					task.defer(function()
						if keyframeTransform.active then
							timeline:CancelBlenderKeyframeTransform()
						end
					end)
				end
			end
		end)

		userInputService.InputChanged:Connect(function(input)
			if not keyframeTransform.active then
				return
			end

			if input.UserInputType == Enum.UserInputType.MouseMovement then
				timeline:ProcessBlenderKeyframeTransform(userInputService:GetMouseLocation())
			end
		end)
	end
end
