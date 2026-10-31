-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local graphCurves = require("graphCurves")
local rigTraversal = require("rigTraversal")
local physicsCache = require("simulationCache")
local properties = require("properties")
local userInputService = require("userInputService")
local runService = game:GetService("RunService")

local state = require("rawState")
local mainState = require("state")

local function checkpoint()
	if mainState.ProjectWorkStep then
		mainState.ProjectWorkStep()
	end
end

local theme = require("theme")
local boneMotor = require("boneMotor")
local parenting = require("parenting")
local limbIk = require("limbIk")
local timelineState = state.Timeline
local timelineConfig = state.Config
local playheadDrag = state.PlayheadDrag
local keyframeDrag = state.KeyframeDrag
local selectionState = state.Selection
local keyframeDefaultColor = state.Colors.KEYFRAME_DEFAULT_COLOR
local keyframeHoverColor = state.Colors.KEYFRAME_HOVER_COLOR
local keyframeSelectedColor = state.Colors.KEYFRAME_SELECTED_COLOR
local loopActiveColor = state.Colors.LOOP_ACTIVE_COLOR
local loopInactiveColor = state.Colors.LOOP_INACTIVE_COLOR

local toggleDisabledIcon = Color3.fromRGB(64, 64, 64)
local toggleDisabledGradient =
	ColorSequence.new(Color3.fromRGB(132, 132, 132), Color3.fromRGB(88, 88, 88))

local lastKeyFrames = setmetatable({}, { __mode = "k" })
local defaultImageColors = {}
local defaultGradientColors = {}
local defaultBackgroundColors = {}

local function paintToggleButton(button, isActive)
	if not button then
		return
	end

	local img = button:FindFirstChild("ImageLabel")
	local gradient = button:FindFirstChildOfClass("UIGradient")

	if defaultBackgroundColors[button] == nil then
		defaultBackgroundColors[button] = button.BackgroundColor3
	end

	if img and defaultImageColors[img] == nil then
		defaultImageColors[img] = img.ImageColor3
	end

	if gradient and defaultGradientColors[gradient] == nil then
		defaultGradientColors[gradient] = gradient.Color
	end

	if isActive then
		button.BackgroundColor3 = defaultBackgroundColors[button]
		if img then
			img.ImageColor3 = theme.resolveInstanceValue(img, "ThemeImg") or defaultImageColors[img]
		end

		if gradient then
			gradient.Color = theme.resolveInstanceValue(gradient, "ThemeGrad")
				or defaultGradientColors[gradient]
		end
	else
		if img then
			img.ImageColor3 = toggleDisabledIcon
		end

		if gradient then
			gradient.Color = toggleDisabledGradient
		else
			button.BackgroundColor3 = Color3.fromRGB(110, 110, 110)
		end
	end
end

local function contentBuckets()
	local layers = require("layers")
	if not layers.has(timelineState) then
		return timelineState.Keyframes
	end

	local result = {}
	for _, layer in layers.ensure(timelineState).layers do
		for motor, bucket in layer.keys do
			if timelineState.DefaultPose[motor] ~= nil then
				table.insert(result, bucket)
			end
		end
	end

	return result
end

local function liveMotor(motor)
	if typeof(motor) == "Instance" then
		return motor.Parent ~= nil
	end

	if typeof(motor) ~= "table" or motor.IsEclipseProperty then
		return true
	end

	local part = motor.Part1
	return typeof(part) ~= "Instance" or part.Parent ~= nil
end

return function(Timeline)
	function Timeline:GetState()
		return timelineState
	end

	function Timeline:GetConfig()
		return timelineConfig
	end

	function Timeline:HasAnyKeyframes()
		if #physicsCache.list(timelineState) > 0 then
			return true
		end

		for _, bucket in pairs(contentBuckets()) do
			for _, key in bucket or {} do
				if graphCurves.hasKeyContent(bucket, key) then
					return true
				end
			end
		end

		return false
	end

	function Timeline:GetLastKeyframeFrame()
		local cache = require("poseCache").poseCache()
		if
			cache
			and cache.persistent
			and cache.lastFrameReady
			and cache.lastFrameTracks == timelineState.Keyframes
			and cache.lastFrameLayers == timelineState.AnimationLayers
		then
			return cache.lastFrame
		end

		local lastFrame = nil

		for motor, bucket in pairs(contentBuckets()) do
			if bucket and liveMotor(motor) then
				local revision = require("poseCache").revision()
				local saved = lastKeyFrames[bucket]
				if not saved or saved.revision ~= revision then
					local ending
					for frameNumber, key in bucket do
						if
							(not ending or frameNumber > ending)
							and graphCurves.hasKeyContent(bucket, key)
						then
							ending = frameNumber
						end
					end
					saved = { revision = revision, frame = ending }
					lastKeyFrames[bucket] = saved
				end
				if saved.frame and (not lastFrame or saved.frame > lastFrame) then
					lastFrame = saved.frame
				end
			end
		end

		for _, layer in timelineState.AnimationLayers and timelineState.AnimationLayers.layers or {} do
			for frame in layer.weightKeys or {} do
				lastFrame = math.max(lastFrame or 0, frame)
			end
		end

		if cache and cache.persistent then
			cache.lastFrameReady = true
			cache.lastFrame = lastFrame
			cache.lastFrameTracks = timelineState.Keyframes
			cache.lastFrameLayers = timelineState.AnimationLayers
		end

		return lastFrame
	end

	function Timeline:GetPlaybackEndTime()
		local now = os.clock()
		if self._playbackEndAt and now - self._playbackEndAt < 1 / 240 then
			return self._playbackEnd
		end

		local finish
		if require("preferences").get("ContinuousTimeline") then
			finish = self:FrameToTime(self:GetMaxFrame())
		else
			local last = self:GetLastKeyframeFrame(true) or 0
			for _, clip in physicsCache.list(timelineState) do
				last = math.max(last, clip.last)
			end

			for _, effect in timelineState.ScreenEffects or {} do
				if effect.enabled ~= false then
					last = math.max(last, effect.start + effect.duration)
				end
			end

			if last <= 0 then
				last = self:GetMaxFrame()
			end

			finish = self:FrameToTime(last)
		end

		finish = math.min(finish, self:FrameToTime(self:GetMaxFrame()))
		self._playbackEnd, self._playbackEndAt = finish, now
		return finish
	end

	function Timeline:IsLooping()
		local loopButton = self.refs.LoopButton
		if not loopButton then
			return false
		end

		return loopButton:GetAttribute("Active") == true
	end

	function Timeline:SetLooping(isActive)
		local loopButton = self.refs.LoopButton
		if not loopButton then
			return
		end

		isActive = isActive == true
		loopButton:SetAttribute("Active", isActive)
		paintToggleButton(loopButton, isActive)
	end

	function Timeline:IsRecording()
		return timelineState.Recording == true
	end

	function Timeline:SetRecording(isActive)
		isActive = isActive == true
		timelineState.Recording = isActive

		local recordButton = self.refs.RecordButton
		if not recordButton then
			return
		end

		recordButton:SetAttribute("Active", isActive)
		paintToggleButton(recordButton, isActive)
	end

	function Timeline:ToggleRecording()
		local newState = not self:IsRecording()
		self:SetRecording(newState)
		return newState
	end

	function Timeline:ToggleLooping()
		local newState = not self:IsLooping()
		self:SetLooping(newState)
		return newState
	end

	function Timeline:CaptureDefaultPose(rig, preserveCurrent)
		local nativeRest, nativeSizes = require("armatureRuntime").nativeRestPose(rig)
		for motor, rest in nativeRest do
			if motor:GetAttribute("EclipseAnimatorDefaultC0") ~= nil then
				motor:SetAttribute("EclipseAnimatorDefaultC0", rest)
			end
		end

		if rig then
			require("rigPose").captureHome(rig)
			if preserveCurrent then
				properties.captureDefaults(rig)
			else
				properties.restoreDefaults(rig)
			end
		end

		if rig and preserveCurrent then
			require("recovery").applyRest(rig, nil)
		elseif rig then
			require("rigPose").recoverStamps(rig)
		end

		self:InvalidateMotorListCache()
		timelineState.DefaultPose = {}
		timelineState.DefaultWorldPose = {}
		timelineState.ParentingDefaults = {}
		timelineState.MotorByPart = {}
		timelineState.DefaultSize = {}

		if not rig then
			return
		end

		for _, m in ipairs(rigTraversal.rigDescendants(rig)) do
			checkpoint()
			if m:IsA("Motor6D") then
				local c0 = nativeRest[m] or m.C0
				if nativeRest[m] then
					require("rigPose").rememberRest(m, c0)
				end

				timelineState.DefaultPose[m] = c0
				m:SetAttribute("EclipseAnimatorDefaultC0", c0)
				require("rigPose").claimStamp(rig, m)
			elseif m:IsA("Bone") and not m:GetAttribute("EclipseArmatureSkinningHelper") then
				local adapter = boneMotor.get(m)
				local c0 = adapter.C0
				timelineState.DefaultPose[adapter] = c0
				m:SetAttribute("EclipseAnimatorDefaultC0", c0)
				require("rigPose").claimStamp(rig, m)
			end
		end

		local motors = parenting.collectMotors(rig)
		timelineState.MotorByPart = parenting.buildMotorMap(motors)
		for _, motor in ipairs(motors) do
			checkpoint()
			timelineState.DefaultPose[motor] = nativeRest[motor]
				or (typeof(motor) == "table" and motor.DefaultC0 or motor.C0)
			motor:SetAttribute("EclipseAnimatorDefaultC0", timelineState.DefaultPose[motor])
			require("rigPose").claimStamp(rig, motor)
			timelineState.ParentingDefaults[motor] = parenting.captureDefault(motor)
			timelineState.DefaultWorldPose[motor] =
				parenting.worldOf(motor, timelineState.MotorByPart)
		end

		for _, p in ipairs(rigTraversal.rigDescendants(rig)) do
			checkpoint()
			if p:IsA("BasePart") then
				timelineState.DefaultSize[p] = (not preserveCurrent and nativeSizes[p]) or p.Size
				p:SetAttribute(
					"EclipseAnimatorDefaultSize",
					(not preserveCurrent and nativeSizes[p]) or p.Size
				)
				require("rigPose").claimStamp(rig, p)
			end
		end

		self:EnsureTransformChannelStarts()
	end

	function Timeline:CaptureDefaultPoseAdditive(root, preserveCurrent)
		local tracked = root and (timelineState.DefaultSize[root] ~= nil or timelineState.DefaultPose[root] ~= nil)
		if root and not tracked then
			for _, object in rigTraversal.rigDescendants(root) do
				if timelineState.DefaultSize[object] ~= nil or timelineState.DefaultPose[object] ~= nil then
					tracked = true
					break
				end
			end
		end
		local nativeRest, nativeSizes = require("armatureRuntime").nativeRestPose(root)
		for motor, rest in nativeRest do
			if timelineState.DefaultPose[motor] == nil then
				timelineState.DefaultPose[motor] = rest
				motor:SetAttribute("EclipseAnimatorDefaultC0", rest)
				require("rigPose").rememberRest(motor, rest)
			end
		end

		if root then
			require("rigPose").captureHome(root)
			if preserveCurrent then
				properties.captureDefaults(root)
			elseif not tracked then
				properties.restoreDefaults(root)
			end
		end

		if not root then
			return
		end

		if preserveCurrent then
			require("recovery").applyRest(root, timelineState)
		else
			require("rigPose").recoverStamps(root, timelineState)
		end

		self:InvalidateMotorListCache()
		local owner = root:IsA("Model") and root or root:FindFirstAncestorOfClass("Model")
		local motors = parenting.collectMotors(root)
		if root:IsA("Motor6D") and root.Part0 and root.Part1 then
			table.insert(motors, root)
		end

		if root:IsA("Bone") and not root:GetAttribute("EclipseArmatureSkinningHelper") then
			table.insert(motors, boneMotor.get(root))
		end

		for _, motor in ipairs(motors) do
			timelineState.MotorByPart[motor.Part1] = motor
		end

		for _, motor in ipairs(motors) do
			checkpoint()
			if timelineState.DefaultPose[motor] == nil then
				timelineState.DefaultPose[motor] = nativeRest[motor]
					or (typeof(motor) == "table" and motor.DefaultC0 or motor.C0)
				motor:SetAttribute("EclipseAnimatorDefaultC0", timelineState.DefaultPose[motor])
				require("rigPose").claimStamp(owner, motor)
				timelineState.ParentingDefaults[motor] = parenting.captureDefault(motor)
				timelineState.DefaultWorldPose[motor] =
					parenting.worldOf(motor, timelineState.MotorByPart)
			end
		end

		local function captureSize(part)
			if
				part:IsA("BasePart")
				and not part:IsA("Terrain")
				and timelineState.DefaultSize[part] == nil
			then
				timelineState.DefaultSize[part] = (not preserveCurrent and nativeSizes[part])
					or part.Size
				part:SetAttribute(
					"EclipseAnimatorDefaultSize",
					(not preserveCurrent and nativeSizes[part]) or part.Size
				)
				require("rigPose").claimStamp(owner, part)
			end
		end

		captureSize(root)
		for _, item in ipairs(rigTraversal.rigDescendants(root)) do
			captureSize(item)
		end

		for _, motor in ipairs(motors) do
			captureSize(motor.Part1)
		end

		self:EnsureTransformChannelStarts()
	end

	function Timeline:ClearTimelineData()
		timelineState.OnlyShowSelected = false
		if self.refs and self.refs.SetSelectionFilter then
			self.refs.SetSelectionFilter(false)
		end
		if self.RefreshNavigation then
			self:RefreshNavigation()
		end
		require("layers").reset(timelineState)
		if self.IsBlenderKeyframeTransformActive and self:IsBlenderKeyframeTransformActive() then
			self:CancelBlenderKeyframeTransform()
		end

		require("origin").reset()
		limbIk.clearLive()
		self:InvalidateMotorListCache()
		timelineState.Keyframes = {}
		timelineState.CurveModifiers = {}
		timelineState.TrackRows = {}
		timelineState.SelectedKeyframe = nil
		timelineState.SelectedKeyframes = {}
		timelineState.SelectedChannelKeyframes = {}
		timelineState.CopiedKeyframes = {}
		timelineState.DefaultPose = {}
		timelineState.DefaultWorldPose = {}
		timelineState.ParentingDefaults = {}
		timelineState.MotorByPart = {}
		timelineState.DefaultSize = {}
		timelineState._motorUniform = {}
		timelineState._motorHasScale = {}
		keyframeDrag.hoveringKeyframe = nil
		keyframeDrag.draggingKeyframe = nil
		keyframeDrag.dragBucketSnapshotsBefore = nil
		keyframeDrag.groupDragOriginals = {}
		keyframeDrag.groupDragSelected = {}
		keyframeDrag.groupDragSelectedChannels = {}
		if self.RefreshIKEndMarkers then
			self:RefreshIKEndMarkers()
		end
	end

	function Timeline:GetMotorKeyframeBucket(motor)
		if not motor then
			return nil
		end

		timelineState.Keyframes[motor] = timelineState.Keyframes[motor] or {}
		return timelineState.Keyframes[motor]
	end

	function Timeline:GetAllKeyframeFrames()
		local seen = {}
		local frames = {}
		for _, bucket in pairs(timelineState.Keyframes) do
			if bucket then
				for frame, key in pairs(bucket) do
					if not seen[frame] and graphCurves.hasKeyContent(bucket, key) then
						seen[frame] = true
						table.insert(frames, frame)
					end
				end
			end
		end

		table.sort(frames)
		return frames
	end

	function Timeline:GetSortedMotorKeyframes(motor)
		local bucket = timelineState.Keyframes[motor]
		if not bucket then
			return {}
		end

		local frames = {}
		for frame in pairs(bucket) do
			table.insert(frames, frame)
		end

		table.sort(frames)
		return frames
	end
end
