-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local rigTraversal = require("rigTraversal")
local propertiesModule = require("properties")
local cameraRig = require("cameraRig")
local keyframeStorage = require("keyframeStorage")
local masterControl = require("masterControl")
local mainMenu = require("mainMenu")
local selection = game:GetService("Selection")
local graphCurves = require("graphCurves")
local graphHttp = game:GetService("HttpService")
local userInputService = game:GetService("UserInputService")
local editorInput = require("userInputService")

local stateModule = require("state")
local animationEvents = require("events")
local eventPlayback = require("eventPlayback")
local dataModule = require("projectData")
local config = require("config")
local ui = require("ui")
local notification = require("notification")
local windowFx = require("windowFx")
local PreviewClip = require("PreviewClip")
local history = require("history")
local workBudget = require("workBudget")
local motorMath = require("motorMath")
local easing = require("easing")
local poseSpace = require("poseSpace")
local pivotSpace = require("pivotSpace")
local armatureImport = require("armatureImport")
local armatureAnimation = require("armatureAnimation")
local armatureRuntime = require("armatureRuntime")
local r6Controls = require("r6Controls")
local boneMotor = require("boneMotor")
local boneIk = require("boneIk")
local limbIk = require("limbIk")
local headStabilizer = require("headStabilizer")
local parenting = require("parenting")
local organizationModule = require("organization")
local membership = require("membership")
local confirm = require("confirm")
local AnimationList = require("AnimationList")

local previewGroup = PreviewClip.clock()
local animationList

local function clearRetainedData()
	keyframeStorage.clearRetained()
	require("rigIo").clearRetained()
	stateModule.MissingRigEntries = {}
end

local function notifyUnmatched(kind)
	local count = keyframeStorage.retainedCount() + require("rigIo").retainedCount()
	if count > 0 then
		notification.show(
			"OPENED WITH UNMATCHED TRACKS",
			"Opened with "
				.. count
				.. (count == 1 and " track that couldn't be matched; its" or " tracks that couldn't be matched; their")
				.. " data is kept and saved with the "
				.. kind
				.. ". Restore the missing objects and reopen to use them. Details are in Output."
		)
	end

	return count
end

local function notifyLoadIssues(kind, extra)
	local issues = keyframeStorage.loadIssues()
	local counts = {}
	for _, issue in issues do
		counts[issue.kind] = (counts[issue.kind] or 0) + 1
	end

	for _, issue in extra or {} do
		counts[issue.kind] = (counts[issue.kind] or 0) + 1
	end
	local unreadableLayers = require("rigIo").unreadableCount()
	if unreadableLayers > 0 then
		counts.chunk = (counts.chunk or 0) + unreadableLayers
	end

	local lines = {}
	if counts.rig then
		table.insert(
			lines,
			counts.rig
				.. (counts.rig == 1 and " rig" or " rigs")
				.. " could not be read and "
				.. (counts.rig == 1 and "was" or "were")
				.. " kept as-is"
		)
	end

	if counts.fallback then
		table.insert(
			lines,
			counts.fallback
				.. (counts.fallback == 1 and " rig was" or " rigs were")
				.. " restored from a previous version or recovery copy"
		)
	end

	if counts.chunk then
		table.insert(
			lines,
			counts.chunk
				.. (counts.chunk == 1 and " saved data block" or " saved data blocks")
				.. " could not be fully read and "
				.. (counts.chunk == 1 and "was" or "were")
				.. " kept as-is"
		)
	end

	if counts.track then
		table.insert(
			lines,
			counts.track
				.. (counts.track == 1 and " track" or " tracks")
				.. " could not be read and "
				.. (counts.track == 1 and "was" or "were")
				.. " kept as-is"
		)
	end

	if counts.key then
		table.insert(
			lines,
			counts.key
				.. (counts.key == 1 and " track has" or " tracks have")
				.. " keys that could not be read and were kept as-is"
		)
	end

	if counts.graph then
		table.insert(
			lines,
			counts.graph
				.. (counts.graph == 1 and " track has" or " tracks have")
				.. " invalid graph curve points that are ignored"
		)
	end

	if counts.version then
		table.insert(lines, "this save was written by a newer Eclipse build")
	end

	if #lines == 0 then
		return 0
	end

	pcall(
		notification.show,
		"OPENED WITH ISSUES",
		"The "
			.. tostring(kind)
			.. " is open. "
			.. table.concat(lines, "; ")
			.. ". Nothing was deleted; unreadable data is saved back with the project. Details are in Output."
	)
	return #lines
end

local previewButtons = {}
local previewSelections = {}
local previewConnections = {}
local previewSettled = {}

local function releaseSettled(rig, track)
	local snapshot = previewSettled[rig]
	previewSettled[rig] = nil
	if snapshot then
		if track then
			local delta = track:placementDelta()
			local frames = snapshot.frames
			snapshot = table.clone(snapshot)
			snapshot.frames = {}
			for index, frame in frames do
				snapshot.frames[index] = delta * frame
			end
		end

		local restored, problem = pcall(require("recovery").restoreSnapshot, snapshot)
		if not restored then
			warn("[Eclipse] Could not put the rig back after preview: " .. tostring(problem))
		end
	end
end

local function disconnectPreview(rig)
	for _, connection in previewConnections[rig] or {} do
		connection:Disconnect()
	end

	previewConnections[rig] = nil
end

local selectedPreviewRigs = {}

local function stopRigPreview(rig)
	disconnectPreview(rig)
	local anim = stateModule.currentAnimations[rig]
	stateModule.currentAnimations[rig] = nil
	if anim then
		previewGroup:remove(anim)
	end

	local button = previewButtons[rig]
	previewButtons[rig] = nil
	previewSelections[rig] = nil
	AnimationList.setPreview(button, false)
	if anim then
		pcall(function()
			anim:close()
		end)
	end

	releaseSettled(rig, anim)
	if stateModule.currentPlayingTrack == anim then
		stateModule.currentPlayingTrack = nil
		stateModule.currentPlayingRig = nil
		stateModule.currentPlayButton = nil
	end
end

local project = {}

local function getCurrentRig()
	return stateModule.currentRig
end

local function stopAllAnimations()
	previewGroup:clear()
	for rig in previewConnections do
		disconnectPreview(rig)
	end

	for _, button in previewButtons do
		AnimationList.setPreview(button, false)
	end

	table.clear(previewButtons)
	table.clear(previewSelections)
	AnimationList.setPreview(stateModule.currentPlayButton, false)
	for rig, anim in pairs(stateModule.currentAnimations) do
		if anim then
			pcall(function()
				anim:close()
			end)
		end

		releaseSettled(rig, anim)
		stateModule.currentAnimations[rig] = nil
	end

	for rig in previewSettled do
		releaseSettled(rig)
	end

	stateModule.currentPlayingTrack = nil
	stateModule.currentPlayingRig = nil
	if not stateModule.currentRig then
		require("nativeJoints").clear()
	end

	local timeline = stateModule.Timeline and stateModule.Timeline:GetState()
	if timeline then
		timeline.Playing = false
	end

	stateModule.currentPlayButton = nil
end

local function getSelectedAnimatableRigs()
	local rigs, seen = {}, {}

	local function add(object)
		if not seen[object] and stateModule.Rig and stateModule.Rig:IsAnimatable(object) then
			for _, rig in rigs do
				if object:IsDescendantOf(rig) then
					return
				end
			end

			seen[object] = true
			table.insert(rigs, object)
		end
	end

	for _, object in selection:Get() do
		if stateModule.Rig and stateModule.Rig:IsAnimatable(object) then
			add(object)
		elseif object:IsA("Folder") then
			for _, child in object:GetDescendants() do
				if child:IsA("Model") then
					add(child)
				end
			end
		end
	end

	for i = #rigs, 1, -1 do
		for j, other in rigs do
			if i ~= j and rigs[i]:IsDescendantOf(other) then
				table.remove(rigs, i)
				break
			end
		end
	end

	return rigs
end

local function getSelectedAnimatableRig()
	local selectedObjects = selection:Get()
	for _, obj in ipairs(selectedObjects) do
		if stateModule.Rig and stateModule.Rig:IsAnimatable(obj) then
			return obj
		end
	end

	return nil
end

local function clearAnimButtons()
	if animationList then
		animationList:setRigs({})
	end
end

local function playAnimationOnRig(rig, keyframeSequence, clickedButton)
	if stateModule.LoadingProject or stateModule.currentRig then
		return
	end

	if not rig or not keyframeSequence then
		return
	end

	if #selectedPreviewRigs > 1 then
		stopRigPreview(rig)
	else
		stopAllAnimations()
	end

	releaseSettled(rig)
	local settled, snapshot = pcall(require("recovery").settleRig, rig)
	if settled then
		previewSettled[rig] = snapshot
	else
		warn("[Eclipse] Rest pose check before preview: " .. tostring(snapshot))
	end

	local prepared, animInstance = pcall(PreviewClip.new, rig, keyframeSequence)
	if not prepared then
		local native = require("nativeJoints")
		local released, issue = pcall(native.release, rig)
		releaseSettled(rig)
		if not released then
			warn("[Eclipse] Could not release preview joints: " .. tostring(issue))
		end
		warn("[Eclipse] Could not prepare preview: " .. tostring(animInstance))
		notification.show("PREVIEW FAILED", "Could not read this animation. See Output for details.")
		return
	end

	stateModule.currentAnimations[rig] = animInstance
	previewConnections[rig] = {
		rig.Destroying:Connect(function()
			stopRigPreview(rig)
		end),
		keyframeSequence.Destroying:Connect(function()
			stopRigPreview(rig)
		end),
	}
	previewButtons[rig] = clickedButton
	previewSelections[rig] = keyframeSequence
	stateModule.currentPlayingTrack = animInstance
	stateModule.currentPlayingRig = rig
	stateModule.currentPlayButton = clickedButton
	AnimationList.setPreview(clickedButton, true, keyframeSequence)

	animInstance.onClosed = function()
		if stateModule.currentAnimations[rig] == animInstance then
			disconnectPreview(rig)
			stateModule.currentAnimations[rig] = nil
			releaseSettled(rig, animInstance)
			previewGroup:remove(animInstance)
			AnimationList.setPreview(previewButtons[rig], false)
			previewButtons[rig] = nil
			previewSelections[rig] = nil
		end

		if stateModule.currentPlayingTrack == animInstance then
			stateModule.currentPlayingTrack = nil
			stateModule.currentPlayingRig = nil
			if stateModule.currentPlayButton == clickedButton then
				AnimationList.setPreview(clickedButton, false)
				stateModule.currentPlayButton = nil
			end
		end
	end
	previewGroup:restart(stateModule.currentAnimations)
end

local populateAnimButtons
local syncObjectMotorStates
local projectOpenedHook = nil

local function setProjectOpenedHook(fn)
	projectOpenedHook = fn
end

local function readEaseFolder(easeFolder)
	local typeValue = easeFolder:FindFirstChild("Type")
	if not typeValue then
		return nil
	end

	local info = { style = typeValue.Value, params = {} }
	local paramsFolder = easeFolder:FindFirstChild("Params")
	if paramsFolder then
		for _, val in ipairs(paramsFolder:GetChildren()) do
			if val:IsA("ValueBase") then
				info.params[val.Name] = val.Value
			end
		end
	end

	return info
end

local function isRealKeyframePose(pose, keyframe)
	if pose.ClassName ~= "Pose" then
		return false
	end

	if pose.Weight <= 0 and not pose:GetAttribute("EclipseR6Control") then
		return false
	end

	if pose:FindFirstChild("EclipseSynthetic") then
		return false
	end

	return true
end

local function moonBakedSegments(sequence, budget)
	local linear, previous = {}, {}
	local moon = false
	local frames = sequence:GetKeyframes()
	table.sort(frames, function(a, b)
		return a.Time < b.Time
	end)
	for _, frame in frames do
		for _, pose in frame:GetDescendants() do
			budget()
			if pose:IsA("Pose") then
				local ease = pose:FindFirstChild("Ease")
				if
					pose:FindFirstChild("Null")
					or pose:FindFirstChild("xSIXxNull")
					or pose:FindFirstChild("xSIXxCustomStyle")
					or ease and not ease:GetAttribute("NativePose")
				then
					moon = true
				end
			end

			if not isRealKeyframePose(pose, frame) then
				continue
			end

			local path, ancestor = {}, pose
			while ancestor and ancestor ~= frame do
				table.insert(path, 1, #ancestor.Name .. ":" .. ancestor.Name)
				ancestor = ancestor.Parent
			end

			local key = table.concat(path, "/")
			if pose:FindFirstChild("Null") or pose:FindFirstChild("xSIXxNull") then
				linear[pose] = true
				if previous[key] then
					linear[previous[key]] = true
				end
			end

			previous[key] = pose
		end
	end

	if
		sequence:GetAttribute("EclipsePoseSpace")
		or sequence:GetAttribute("EclipseBaked") ~= nil
		or sequence:GetAttribute("EclipseHadArmature") ~= nil
		or sequence:FindFirstChild("EclipseKeyframeData")
	then
		moon = false
	end

	return linear, moon
end

local function applyMoonEasingToKeyData(keyData, pose, bakedSegment, moon)
	keyData.HandleType = "Vector"
	if bakedSegment then
		keyData.EasingStyle = Enum.PoseEasingStyle.Linear
		keyData.EasingDirection = "In"
		keyData.HandleType = "Vector"
		return
	end

	local easeFolder = pose:FindFirstChild("Ease")
	if easeFolder then
		local info = readEaseFolder(easeFolder)
		if info then
			keyData.EasingStyle = info.style
			if easeFolder:GetAttribute("NativePose") then
				local ok, style = pcall(function()
					return Enum.PoseEasingStyle[info.style]
				end)
				if ok then
					keyData.EasingStyle = style
				end
			end

			if info.style == "Bezier" then
				keyData.BezierPoints = {
					info.params.X1 or 0,
					info.params.Y1 or 0.5,
					info.params.X2 or 0.5,
					info.params.Y2 or 1,
				}
			end

			keyData.EasingDirection = info.params.Direction
			keyData.Overshoot = info.params.Overshoot
			keyData.Amplitude = info.params.Amplitude
			keyData.Period = info.params.Period
			if moon and not easeFolder:GetAttribute("NativePose") then
				keyData.MoonEasing = true
				if info.style == "Elastic" then
					keyData.Amplitude = info.params.Amplitude or 1
					keyData.Period = info.params.Period or 0.3
				elseif info.style == "Back" then
					keyData.Overshoot = info.params.Overshoot or 1.70158
				end
			end

			return
		end
	end

	local customStyle = pose:FindFirstChild("xSIXxCustomStyle")
	local customDir = pose:FindFirstChild("xSIXxCustomDir")
	if customStyle then
		keyData.EasingStyle = customStyle.Value
		keyData.EasingDirection = customDir and customDir.Value or "In"
		return
	end

	keyData.EasingStyle = pose.EasingStyle
	keyData.EasingDirection = pose.EasingDirection.Name

	if
		moon
		and pose.EasingStyle == Enum.PoseEasingStyle.Constant
		and pose.EasingDirection == Enum.PoseEasingDirection.In
	then
		keyData.EasingStyle = "Constant"
	end

	keyData.HandleType = "Vector"
end

local structureBatch

local function restoreUnparentedStateFromSequence(rig, keyframeSequence)
	if not rig or not keyframeSequence then
		return
	end

	local defaults = stateModule.Timeline:GetState().ParentingDefaults
	local folder = keyframeSequence:FindFirstChild("EclipseParentingDefaults")
	local legacy = keyframeSequence:FindFirstChild("EclipseUnparentedMotors")
	for _, motor in ipairs(parenting.collectMotors(rig)) do
		if folder then
			for _, ref in ipairs(folder:GetChildren()) do
				if ref:IsA("ObjectValue") and (ref.Value == motor or ref.Value == motor.Part1) then
					defaults[motor] = ref:GetAttribute("Parented") ~= false
					break
				end
			end
		elseif legacy then
			for _, ref in ipairs(legacy:GetChildren()) do
				if
					ref:IsA("ObjectValue")
					and (ref.Value == motor or ref.Name == motor.Part1.Name)
				then
					defaults[motor] = false
					break
				end
			end
		end
	end
end

local function keepUnkeyedPlacement(rig, pivot)
	if typeof(pivot) ~= "CFrame" or propertiesModule.inheritedTransform(rig) then
		return
	end

	local raw = stateModule.Timeline:GetState()
	for _, motor in propertiesModule.list(rig, true) do
		if motor.PropertyId == "CFrame" and not next(raw.Keyframes[motor] or {}) then
			motor.Part1:SetAttribute("Default", require("document").pack(pivot))
			raw.DefaultPose[motor] = propertiesModule.encode(pivot)
		end
	end
end

local function restoreProjectPlacement(rig, sequence)
	if not sequence or sequence:GetAttribute("EclipseProjectComponent") ~= true then
		return
	end
	local savedRoot = sequence:GetAttribute("EclipseAuthoredRoot")
	local root = typeof(savedRoot) == "CFrame" and masterControl.root(rig)
	if not root then
		return
	end
	local pose = require("rigPose")
	pose.captureHome(rig)
	local master = masterControl.get(rig, true)
	if master then
		master.C0 = master.DefaultC0
	end
	rig:PivotTo(savedRoot * root.CFrame:Inverse() * rig:GetPivot())
	masterControl.rebase(rig)
	for _, motor in propertiesModule.list(rig, true, true) do
		if motor.PropertyId == "CFrame" then
			motor.Part1:SetAttribute("Default", require("document").pack(rig:GetPivot()))
		end
	end
	pose.unsettleHome(rig)
end

local function reportLoadVisual(step, issue)
	local issues = stateModule.ProjectVisualIssues or {}
	stateModule.ProjectVisualIssues = issues
	table.insert(issues, { step = step, message = tostring(issue) })
	warn(
		"[Eclipse] Loaded animation data; editor refresh failed ("
			.. step
			.. "): "
			.. tostring(issue)
	)
end

local function loadVisual(step, callback, ...)
	if not stateModule.LoadingProject or stateModule.ProjectLoadThread ~= coroutine.running() then
		return callback(...)
	end
	local result = table.pack(xpcall(callback, debug.traceback, ...))
	if not result[1] then
		reportLoadVisual(step, result[2])
		return nil
	end
	return table.unpack(result, 2, result.n)
end

local function notifyLoadVisuals()
	local issues = stateModule.ProjectVisualIssues
	if issues and #issues > 0 then
		pcall(
			notification.show,
			"ANIMATION DATA OPENED",
			"An editor control could not refresh. Your animation data is loaded and can be saved. Details are in Output."
		)
	end
end

local visualLoadDepth = 0
local function withLoadVisuals(callback, ...)
	if visualLoadDepth > 0 then
		return callback(...)
	end
	visualLoadDepth += 1
	local methods = {}
	for _, entry in
		{
			{
				stateModule.Timeline,
				{
					"BuildTimelineUI",
					"UpdatePlayhead",
					"RefreshEventRows",
					"RefreshAllKeyframeVisuals",
					"RefreshAllChannelDiamondsForMotor",
				},
			},
			{ stateModule.Rig, { "BuildRigHierarchy", "CreateBonesForRig", "UpdateBonesFollowRig" } },
		}
	do
		local object = entry[1]
		if object then
			for _, name in entry[2] do
				local original = object[name]
				if type(original) == "function" then
					local wrapper = function(...)
						return loadVisual(name, original, ...)
					end
					table.insert(methods, {
						object = object,
						name = name,
						own = rawget(object, name),
						wrapper = wrapper,
					})
					object[name] = wrapper
				end
			end
		end
	end
	local result = table.pack(xpcall(callback, debug.traceback, ...))
	for _, entry in methods do
		if entry.object[entry.name] == entry.wrapper then
			entry.object[entry.name] = entry.own
		end
	end
	visualLoadDepth -= 1
	if not result[1] then
		error(result[2], 0)
	end
	return table.unpack(result, 2, result.n)
end

local function keepRawChunks(rig, sequence, name, reason)
	for _, child in sequence:GetChildren() do
		if child.Name == name or child.Name:sub(1, #name) == name and child:IsA("Folder") then
			keyframeStorage.keepRaw(rig, child, reason)
		end
	end
end

local function guardedRead(rig, sequence, chunkName, label, callback, ...)
	local result = table.pack(pcall(callback, ...))
	if result[1] then
		return table.unpack(result, 2, result.n)
	end

	keepRawChunks(rig, sequence, chunkName, result[2])
	keyframeStorage.noteIssue(
		"chunk",
		rig.Name
			.. ": saved "
			.. label
			.. " could not be read and are kept as-is: "
			.. tostring(result[2])
	)
	return nil
end

local function importKeyframesUnlayered(rig, keyframeSequence, options)
	local budget = options and options.ImportBudget or function() end
	if rig and keyframeSequence then
		require("nativeJoints").prepare(rig)
	end

	if rig and keyframeSequence and not (options and options.KeepMasterControl) then
		local master = guardedRead(
			rig,
			keyframeSequence,
			"EclipseMasterControl",
			"master control",
			masterControl.read,
			keyframeSequence,
			rig
		)
		if master then
			local state = stateModule.Timeline:GetState()
			state.DefaultPose[master], state.MotorByPart[master.Part1] = master.DefaultC0, master
			state.DefaultWorldPose[master], state.ParentingDefaults[master] =
				master.Part0.CFrame, true
		end
	end

	if rig and keyframeSequence then
		stateModule.exportSequences[rig] = keyframeSequence
	end

	if not rig or not keyframeSequence then
		return
	end

	local timelineState = stateModule.Timeline:GetState()
	if not timelineState then
		return
	end

	local importPivot = poseSpace.getImportPivot(rig, keyframeSequence)
	local lastFrame = 0
	for _, key in ipairs(keyframeSequence:GetKeyframes()) do
		lastFrame = math.max(lastFrame, stateModule.Timeline:TimeToFrame(key.Time))
	end

	stateModule.Timeline:EnsureTimelineEnd(lastFrame)
	restoreUnparentedStateFromSequence(rig, keyframeSequence)

	local sanitizeName = (stateModule.UIHelpers and stateModule.UIHelpers.SanitizeName)
		or function(str)
			return tostring(str or ""):gsub("%s+", "")
		end

	local motorByPartName = rigTraversal.jointMap(rig, "Motor6D")
	for _, pose in keyframeSequence:GetDescendants() do
		budget()
		local kind = pose:IsA("Pose") and pose:GetAttribute("EclipseR6Control")
		local owner = kind and motorByPartName[pose:GetAttribute("EclipseR6Owner")]
		local rest = kind and pose:GetAttribute("EclipseR6Rest")
		if owner and typeof(rest) == "CFrame" then
			local bone = r6Controls.ensure(owner, kind, rest)
			bone.CFrame, bone.Transform = rest, CFrame.identity
			for attr, value in pose:GetAttributes() do
				if attr == "EclipseDisabled" or attr:sub(1, 22) == "EclipseChannelDisabled" then
					bone:SetAttribute(attr, value)
				end
			end

			timelineState.DefaultPose[r6Controls.get(bone)] = rest
		end
	end

	limbIk.invalidate(rig)
	stateModule.Timeline:CaptureDefaultPoseAdditive(rig)
	local nativeMap = rigTraversal.jointMap(rig)
	for key, m in nativeMap do
		motorByPartName[key] = m:IsA("Bone") and boneMotor.get(m) or m
	end

	local poseScale = poseSpace.getImportScale(rig, keyframeSequence)
	local externalFov = cameraRig.isRig(rig) and cameraRig.usesPartOrigin(rig)
		and not rig:GetAttribute("EclipseCameraTransferRig")
		and not keyframeSequence:GetAttribute("EclipseBuild")
		and not keyframeSequence:GetAttribute("EclipsePoseSpace")
		and not keyframeSequence:FindFirstChild("EclipseKeyframeData")
		and cameraRig.motor(rig, "FovPart")
	local authoredArmature = armatureAnimation.hasSaved(keyframeSequence)
		and armatureRuntime.isRig(rig)

	local bakedArmature = armatureAnimation.hasSaved(keyframeSequence) and not authoredArmature
	local bakedArmatureKeys = 0
	local previousTime = timelineState.CurrentTime
	local missingWorld = {}
	local layerStorage = require("layerStorage")
	local preparedPhysics, preparedLayers, preparedKeys
	local physicsParts, archivedMotors = {}, {}
	if not bakedArmature then
		preparedPhysics, physicsParts = guardedRead(
			rig,
			keyframeSequence,
			"EclipsePhysics",
			"physics",
			keyframeStorage.preparePhysics,
			keyframeSequence,
			rig,
			budget
		)
		physicsParts = physicsParts or {}
		preparedLayers = guardedRead(
			rig,
			keyframeSequence,
			"EclipseAnimationLayers",
			"animation layers",
			layerStorage.prepareRead,
			keyframeSequence,
			budget
		)
		preparedKeys, archivedMotors = keyframeStorage.prepareRead(
			keyframeSequence,
			rig,
			timelineState,
			budget,
			preparedLayers ~= nil
		)
		archivedMotors = archivedMotors or {}
	end

	local rotationEvidence = {}
	local gamePoses, gameEases = require("gameExportSamples").edit(keyframeSequence, budget)
	local gameExport = gamePoses ~= nil or keyframeSequence:GetAttribute("EclipseGameExport") == true
	local bakedSegments, moon = {}, false
	if not gamePoses then
		bakedSegments, moon = moonBakedSegments(keyframeSequence, budget)
	end

	for _, kf in ipairs(keyframeSequence:GetKeyframes()) do
		budget()
		timelineState.CurrentTime = kf.Time
		local exactFrame = kf:GetAttribute("EclipseExactFrame")
		local frameNumber = typeof(exactFrame) == "number" and exactFrame
			or kf.Time * timelineState.FPS
		if
			typeof(exactFrame) ~= "number"
			and math.abs(frameNumber - math.round(frameNumber)) < 1e-3
		then
			frameNumber = math.round(frameNumber)
		end

		for _, pose in ipairs(kf:GetDescendants()) do
			budget()
			if (not gamePoses or gamePoses[pose]) and isRealKeyframePose(pose, kf) then
				local motor = rigTraversal.resolvePose(motorByPartName, pose)
				local kind = pose:GetAttribute("EclipseR6Control")
				if kind then
					local owner = motorByPartName[pose:GetAttribute("EclipseR6Owner")]
					motor = owner and r6Controls.get(r6Controls.find(owner, kind))
				end

				if motor and (physicsParts[motor.Part1] or archivedMotors[motor]) then
					if
						archivedMotors[motor]
						and preparedKeys
						and (not preparedKeys.quaternionInterpolation or (tonumber(
							keyframeSequence:GetAttribute("EclipseBuild")
						) or math.huge) <= 10959)
						and not keyframeSequence:GetAttribute("EclipseCameraExportVersion")
					then
						local evidence = rotationEvidence[motor]
						if not evidence then
							evidence = { samples = {}, count = 0, stride = 1 }
							rotationEvidence[motor] = evidence
						end

						evidence.count += 1
						if (evidence.count - 1) % evidence.stride == 0 then
							local localPose = pose:GetAttribute("EclipseLocalPose")
							table.insert(evidence.samples, {
								time = frameNumber / timelineState.FPS,
								c0 = (timelineState.DefaultPose[motor] or motor.C0)
									* poseSpace.scaleTranslation(
										typeof(localPose) == "CFrame" and localPose or pose.CFrame,
										poseScale
									),
							})
							if #evidence.samples > 64 then
								local reduced = {}
								for i = 1, #evidence.samples, 2 do
									table.insert(reduced, evidence.samples[i])
								end

								evidence.samples = reduced
								evidence.stride *= 2
							end
						end
					end

					continue
				end

				if
					authoredArmature
					and motor
					and armatureRuntime.isDriven(
						typeof(motor) == "Instance" and motor or motor.Part1
					)
				then
					continue
				end

				if motor then
					local defaultC0 = timelineState.DefaultPose[motor] or motor.C0
					local localPose = not bakedArmature and pose:GetAttribute("EclipseLocalPose")
					local c0 = defaultC0
						* poseSpace.scaleTranslation(
							typeof(localPose) == "CFrame" and localPose or pose.CFrame,
							poseScale
						)
					if
						cameraRig.isFov(motor)
						and typeof(keyframeSequence:GetAttribute("EclipseCameraDefaultFOV"))
							== "number"
					then
						c0 = cameraRig.encode(
							motor,
							keyframeSequence:GetAttribute("EclipseCameraDefaultFOV") + pose.CFrame.Y
						)
					elseif motor == externalFov and pose.CFrame.Y < 0 and not localPose then
						c0 = cameraRig.encode(motor, -pose.CFrame.Y)
					end

					if bakedArmature and pose.Weight < 1 then
						c0 = defaultC0
							* poseSpace.scaleTranslation(
								CFrame.identity:Lerp(pose.CFrame, math.clamp(pose.Weight, 0, 1)),
								poseScale
							)
					end

					stateModule.Timeline:RecordKeyframeForMotorAtCurrentTime(motor.Part1, motor, c0, {
						InheritEasing = false,
						PreserveGraph = true,
						Frame = frameNumber,
						ImportRaw = true,
					}, sanitizeName)

					local bucket = timelineState.Keyframes[motor]
					if bucket and bucket[frameNumber] then
						local keyData = bucket[frameNumber]
						if gameExport then
							keyData.EclipseGameUngrouped = true
							keyData.EclipseEditAnchor = pose:GetAttribute("EclipseEditAnchor")
						end
						if bakedArmature then
							bakedArmatureKeys += 1
							keyData.Parented, keyData.WorldCFrame = true, nil
							keyData.EasingStyle, keyData.EasingDirection =
								pose.EasingStyle, pose.EasingDirection.Name
							keyData.HandleType = "Vector"
							continue
						end

						local parented = pose:GetAttribute("EclipseParented")
						if typeof(parented) ~= "boolean" then
							parented = timelineState.ParentingDefaults[motor] ~= false
						end

						keyData.Parented = parented
						if typeof(pose:GetAttribute("EclipsePivot")) == "Vector3" then
							pivotSpace.set(motor, pose:GetAttribute("EclipsePivot"))
						end

						keyData.WorldCFrame = nil
						keyData.EclipseContinuousSample = pose:GetAttribute("EclipseContinuousSample")
						keyData.HS = pose:GetAttribute("EclipseHS")
						keyData.HSRestoreParented = pose:GetAttribute("EclipseHSRestoreParented")
						keyData.HSRotation = pose:GetAttribute("EclipseHSRotation")
						keyData.HSLocalRotation = pose:GetAttribute("EclipseHSLocalRotation")
						keyData.IK = pose:GetAttribute("EclipseIK")
						keyData.IKTarget = pose:GetAttribute("EclipseIKTarget")
						keyData.IKPole = pose:GetAttribute("EclipseIKPole")
						keyData.IKBaseC0 = pose:GetAttribute("EclipseIKBaseC0")
						keyData.IKBaseWorld = pose:GetAttribute("EclipseIKBaseWorld")
						keyData.IKAnchor = pose:GetAttribute("EclipseIKAnchor")
						keyData.IKRigWorld = pose:GetAttribute("EclipseIKRigWorld")
						keyData.IKRoot = pose:GetAttribute("EclipseIKRoot")
						keyData.IKPoleFollowsTarget =
							pose:GetAttribute("EclipseIKPoleFollowsTarget")
						keyData.IKRestoreParented = pose:GetAttribute("EclipseIKRestoreParented")
						applyMoonEasingToKeyData(keyData, pose, bakedSegments[pose], moon)
						local editEase = gameEases and gameEases[pose]
						if editEase then
							keyData.EasingStyle = editEase.EasingStyle
							keyData.EasingDirection = editEase.EasingDirection
						end
						local graph = pose:FindFirstChild("EclipseGraphCurves")
						if graph and graph:IsA("StringValue") then
							keyData.GraphCurves = graphHttp:JSONDecode(graph.Value)
							keyData.GraphOnly = pose:GetAttribute("EclipseGraphOnly") == true
							graphCurves.invalidate(bucket)
						end

						local handleTypeVal = pose:FindFirstChild("HandleType")
						if handleTypeVal and handleTypeVal:IsA("StringValue") then
							bucket[frameNumber].HandleType = handleTypeVal.Value
						end

						local detachedWorldVal = pose:FindFirstChild("DetachedWorldCFrame")
						if detachedWorldVal and detachedWorldVal:IsA("CFrameValue") then
							bucket[frameNumber].WorldCFrame = not parented
									and detachedWorldVal.Value
								or nil
						elseif not parented then
							table.insert(missingWorld, keyData)
						end

						local tangentOutVal = pose:FindFirstChild("EclipsePathTangentOut")
						if tangentOutVal and tangentOutVal:IsA("Vector3Value") then
							bucket[frameNumber].PathTangentOut = tangentOutVal.Value
						end

						local tangentInVal = pose:FindFirstChild("EclipsePathTangentIn")
						if tangentInVal and tangentInVal:IsA("Vector3Value") then
							bucket[frameNumber].PathTangentIn = tangentInVal.Value
						end

						local channelsMarker = pose:FindFirstChild("EclipseChannels")
						local valuesFolder = pose:FindFirstChild("EclipseChannelValues")
						if
							channelsMarker
							and channelsMarker:IsA("StringValue")
							and valuesFolder
						then
							local newChannels = {}
							for _, v in ipairs(valuesFolder:GetChildren()) do
								if v:IsA("NumberValue") or v:IsA("IntValue") then
									newChannels[v.Name] = { Value = v.Value }
								end
							end

							if next(newChannels) then
								bucket[frameNumber].Channels = newChannels
								bucket[frameNumber]._EclipseRawChannels = true
								bucket[frameNumber].C0 = stateModule.Timeline:_reconstructC0FromKeyData(
									bucket[frameNumber]
								) or bucket[frameNumber].C0
								if bucket[frameNumber].C0 then
									bucket[frameNumber].Position = bucket[frameNumber].C0.Position
									bucket[frameNumber].Rotation = bucket[frameNumber].C0
										- bucket[frameNumber].C0.Position
								end

								timelineState._motorUniform[motor] = nil
								timelineState._motorHasScale[motor] = nil
								stateModule.Timeline:_addChannelDiamondAtFrame(motor, frameNumber)
							end
						end
					end
				end
			end
		end
	end

	if bakedArmature and bakedArmatureKeys == 0 then
		error(
			"This animation needs its Blender control rig; no matching baked joint animation is available. The saved animation is kept unchanged.",
			0
		)
	end
	for _, chain in limbIk.getRig(rig).chains do
		if chain.kind ~= "R6" then
			continue
		end

		local roots = {}
		for frame, key in timelineState.Keyframes[chain.owner] or {} do
			budget()
			if key.IK and key.IKRoot then
				roots[frame] = key
			end
		end

		if not next(roots) then
			continue
		end

		local existing = limbIk.controlMotor(chain, "root")
		if existing and next(timelineState.Keyframes[existing] or {}) then
			continue
		end

		local control = limbIk.prepare(chain)[1]
		stateModule.Timeline:CaptureDefaultPoseAdditive(rig)
		for frame, key in roots do
			budget()
			local reference = limbIk.keyAnchor(key) or limbIk.anchor(chain)
			local value = reference:ToObjectSpace(key.IKRoot)
			timelineState.CurrentTime = key.Time
			stateModule.Timeline:RecordKeyframeForMotorAtCurrentTime(
				control.Part1,
				control,
				value,
				{ InheritEasing = false, PreserveGraph = true },
				sanitizeName
			)
			local child = timelineState.Keyframes[control][frame]
			for _, field in
				{
					"EasingStyle",
					"EasingDirection",
					"HandleType",
					"BezierPoints",
					"Overshoot",
					"Amplitude",
					"Period",
				}
			do
				child[field] = key[field]
			end
		end
	end

	if #missingWorld > 0 then
		local savedModes = {}
		for _, bucket in pairs(timelineState.Keyframes) do
			for _, key in pairs(bucket) do
				savedModes[key] = key.Parented
				key.Parented = true
				budget()
			end

			graphCurves.invalidate(bucket)
		end

		local defaults = timelineState.ParentingDefaults
		timelineState.ParentingDefaults = {}
		for motor in pairs(timelineState.DefaultPose) do
			timelineState.ParentingDefaults[motor] = true
		end

		local byTime = {}
		for _, key in missingWorld do
			local list = byTime[key.Time] or {}
			byTime[key.Time] = list
			table.insert(list, key)
			budget()
		end

		for time, list in byTime do
			budget()
			stateModule.Timeline:ApplyPoseAtTime(rig, time, { OnlyRig = true })
			for _, key in list do
				key.WorldCFrame = parenting.worldOf(key.Motor, timelineState.MotorByPart)
				budget()
			end
		end

		timelineState.ParentingDefaults = defaults
		for key, parented in pairs(savedModes) do
			key.Parented = parented
			budget()
		end

		for _, bucket in timelineState.Keyframes do
			graphCurves.invalidate(bucket)
		end
	end

	guardedRead(
		rig,
		keyframeSequence,
		"EclipseArmatureAnimation",
		"armature animation",
		armatureAnimation.read,
		keyframeSequence,
		rig,
		stateModule.Timeline,
		sanitizeName,
		budget
	)
	if not (options and options.KeepPropertyTracks) then
		local placement = rig:IsA("Model") and rig:GetPivot()
		propertiesModule.read(keyframeSequence, rig, stateModule.Timeline, sanitizeName)
		keepUnkeyedPlacement(rig, placement)
	end

	if not bakedArmature then
		guardedRead(
			rig,
			keyframeSequence,
			"EclipsePivot",
			"pivots",
			pivotSpace.read,
			keyframeSequence,
			rig
		)
	end

	if not bakedArmature then
		keyframeStorage.read(
			keyframeSequence,
			rig,
			stateModule.Timeline,
			sanitizeName,
			preparedKeys,
			budget,
			importPivot,
			rotationEvidence
		)
	end

	local ratio = poseSpace.savedRatio(rig, keyframeSequence)
	if ratio ~= 1 or typeof(keyframeSequence:GetAttribute("EclipseAuthoredPivot")) == "CFrame" then
		local generatedWorld = {}
		for _, key in missingWorld do
			generatedWorld[key] = key.WorldCFrame
		end

		for motor, bucket in timelineState.Keyframes do
			if options and options.KeepImportMotors and options.KeepImportMotors[motor] then
				continue
			end

			if not motor.Part1 or not motor.Part1:IsDescendantOf(rig) then
				continue
			end

			if
				typeof(motor) == "table"
				and (motor.IsEclipseProperty or motor.IsEclipseArmatureControl)
			then
				continue
			end

			for _, key in bucket do
				budget()
				local canonicalC0 = key.C0
				local stored = key._EclipseRawStored or key._EclipseRawChannels
				poseSpace.retargetKey(
					key,
					ratio,
					keyframeSequence:GetAttribute("EclipseAuthoredPivot"),
					importPivot
				)

				if generatedWorld[key] then
					key.WorldCFrame = generatedWorld[key]
				end

				if not stored then
					key.C0 = canonicalC0
					key.Position = canonicalC0.Position
					key.Rotation = canonicalC0.Rotation
				end

				key._EclipseRawStored, key._EclipseRawChannels = nil, nil
			end
		end
	end

	if not bakedArmature then
		guardedRead(
			rig,
			keyframeSequence,
			"EclipsePhysics",
			"physics",
			keyframeStorage.readPhysics,
			keyframeSequence,
			rig,
			stateModule.Timeline,
			sanitizeName,
			preparedPhysics,
			budget,
			importPivot
		)
	end

	for motor, bucket in pairs(timelineState.Keyframes) do
		local part = motor.Part1
		if typeof(part) == "Instance" and part:IsDescendantOf(rig) then
			local compiled = graphCurves.compile(bucket)
			if compiled.rejected then
				keyframeStorage.noteIssue(
					"graph",
					rig.Name
						.. ": "
						.. part.Name
						.. " has "
						.. compiled.rejected
						.. " graph curve points with an invalid rotation order; they are ignored but kept."
				)
			end
		end

		graphCurves.invalidate(bucket)
		for frame, key in pairs(bucket) do
			budget()
			stateModule.Timeline:CreateOrUpdateTimelineKeyframeButton(
				key.Part,
				motor,
				frame,
				key.Template,
				key.SanitizeName
			)
		end

		stateModule.Timeline:RefreshAllChannelDiamondsForMotor(motor)
	end

	for _, chain in limbIk.getRig(rig).chains do
		if limbIk.hasAnimation(chain.owner) then
			limbIk.prepare(chain)
		end
	end

	stateModule.Timeline:CaptureDefaultPoseAdditive(rig)
	stateModule.Timeline:EnsureTransformChannelStarts()

	if stateModule.Rig and stateModule.Rig.RefreshIKChildren and not (options and options.DeferVisuals) then
		stateModule.Rig:RefreshIKChildren(stateModule.currentRig or rig)
	end

	if stateModule.GraphEditor then
		stateModule.GraphEditor.invalidate()
	end

	guardedRead(
		rig,
		keyframeSequence,
		"EclipseEvents",
		"events",
		animationEvents.load,
		rig,
		keyframeSequence,
		timelineState.FPS,
		options and options.EventOptions
	)
	stateModule.Timeline:RefreshEventRows()
	if
		not bakedArmature
		and guardedRead(
			rig,
			keyframeSequence,
			"EclipseAnimationLayers",
			"animation layers",
			layerStorage.read,
			keyframeSequence,
			rig,
			stateModule.Timeline,
			budget,
			preparedLayers,
			importPivot
		)
	then
		for motor, bucket in timelineState.Keyframes do
			for frame, key in bucket do
				stateModule.Timeline:CreateOrUpdateTimelineKeyframeButton(
					key.Part,
					motor,
					frame,
					key.Template,
					sanitizeName
				)
				budget()
			end
		end
	end

	timelineState.CurrentTime = previousTime
	if structureBatch then
		structureBatch.dirty, structureBatch.pose = true, true
		return
	end

	stateModule.Timeline:ApplyPoseAtTime(rig, previousTime)
	stateModule.Timeline:RefreshAllKeyframeVisuals()
	stateModule.Timeline:UpdatePlayhead()
end

local function importKeyframesFromSequence(rig, keyframeSequence, options)
	if stateModule.LoadingProject and stateModule.ProjectLoadThread ~= coroutine.running() then
		return
	end
	require("import").validateRig(rig, keyframeSequence)

	local nativeCopy
	local authoredRig = keyframeSequence and keyframeSequence:GetAttribute("EclipseAuthoredRigId")
	if
		authoredRig
		and authoredRig ~= rig:GetAttribute("EclipseTrackId")
		and not keyframeSequence:GetAttribute("EclipseRawRecovery")
		and not keyframeSequence:FindFirstChild("EclipseKeyframeData")
		and require("import").isR15(rig)
	then
		nativeCopy = require("import").nativeR15(keyframeSequence)
		keyframeSequence = nativeCopy or keyframeSequence
	end
	local previousLoading, previousThread = stateModule.LoadingProject, stateModule.ProjectLoadThread
	stateModule.LoadingProject = true
	stateModule.ProjectLoadThread = coroutine.running()
	local slice = os.clock()
	local maxSlice, yields = 0, 0

	local function budget()
		local now = os.clock()
		if now - slice >= 0.005 then
			maxSlice = math.max(maxSlice, now - slice)
			yields += 1
			task.wait()
			slice = os.clock()
		end
	end

	local previousWorkStep = stateModule.ProjectWorkStep
	stateModule.ProjectWorkStep = budget
	options = table.clone(options or {})
	options.ImportBudget = budget
	local raw = stateModule.Timeline:GetState()
	local importing = raw._ImportingKeyframes
	raw._ImportingKeyframes = true
	raw.Playing = false
	local result = table.pack(xpcall(function()
		return require("layerStorage").withImport(stateModule.Timeline, function()
			return withLoadVisuals(importKeyframesUnlayered, rig, keyframeSequence, options)
		end)
	end, debug.traceback))
	raw._ImportingKeyframes = importing
	local visualOk, visualError = xpcall(function()
		if not importing and structureBatch then
			structureBatch.dirty, structureBatch.visuals = true, true
		elseif not importing and not (options and options.DeferVisuals) then
			local poseLane = require("keyGroups").POSE
			if stateModule.Timeline.PrepareKeyframeViewport then
				stateModule.Timeline:PrepareKeyframeViewport(true)
			end
			for motor, bucket in raw.Keyframes do
				for frame, key in bucket do
					if stateModule.Timeline.KeyframeInViewport and not stateModule.Timeline:KeyframeInViewport(key, poseLane) then
						budget()
						continue
					end
					stateModule.Timeline:CreateOrUpdateTimelineKeyframeButton(
						key.Part,
						motor,
						frame,
						key.Template,
						key.SanitizeName
					)
					budget()
				end

				stateModule.Timeline:RefreshAllChannelDiamondsForMotor(motor, budget)
			end

			stateModule.Timeline:RefreshAllKeyframeVisuals(budget)
		end
	end, debug.traceback)
	maxSlice = math.max(maxSlice, os.clock() - slice)
	stateModule.LastProjectLoad = { maxSliceMs = maxSlice * 1000, yields = yields }
	for motor in raw.DefaultPose do
		if motor.Parent or typeof(motor) == "table" then
			local ok, value = pcall(function()
				return motor.C0
			end)
			if ok then
				stateModule.lastCFrames[motor] = value
			end
		end
	end

	stateModule.LoadingProject, stateModule.ProjectLoadThread = previousLoading, previousThread
	stateModule.ProjectWorkStep = previousWorkStep
	if nativeCopy then
		if stateModule.exportSequences[rig] == nativeCopy then
			stateModule.exportSequences[rig] = nil
		end
		nativeCopy:Destroy()
	end
	if not result[1] then
		error(result[2], 0)
	end

	if not visualOk then
		reportLoadVisual("keyframe buttons", visualError)
	end

	return table.unpack(result, 2, result.n)
end

local function activateObjectMotorsFromSequence(rig, keyframeSequence)
	if not rig or not keyframeSequence then
		return
	end

	local candidates = {}
	for _, motor in rigTraversal.rigDescendants(rig) do
		if motor:IsA("Motor6D") and motor:GetAttribute("EclipseAddedObject") and motor.Part1 then
			candidates[motor] = motor.Part1.Name
		end
	end
	if not next(candidates) then
		return
	end
	local names = {}
	for _, frame in keyframeSequence:GetKeyframes() do
		if stateModule.ProjectWorkStep then
			stateModule.ProjectWorkStep()
		end
		for _, pose in frame:GetDescendants() do
			if pose:IsA("Pose") then
				names[pose.Name] = true
			end
		end
	end
	for motor, name in candidates do
		if names[name] then
			stateModule.activeObjectMotors[motor] = true
		end
	end
end

local function openProjectFromKeyframeSequenceUnlocked(rig, keyframeSequence, settings)
	stateModule.ProjectVisualIssues = {}
	if not rig or not keyframeSequence then
		return
	end

	cameraRig.resume(rig)
	if stateModule.LiveSession then
		stateModule.LiveSession.leave()
	end

	local claimed, claimError = pcall(require("trackOrganizationStorage").claimIdentity, rig)
	if not claimed then
		warn("[Eclipse] Rig identity check skipped: " .. tostring(claimError))
	end
	local separated, separateError = pcall(
		require("trackOrganizationStorage").separateTrackIdentity,
		rig,
		stateModule.getProjectRigs()
	)
	if not separated then
		warn("[Eclipse] Rig track identity check skipped: " .. tostring(separateError))
	end

	if stateModule.GreasePencil then
		stateModule.GreasePencil.load(nil)
	end

	if stateModule.ScreenEffects then
		stateModule.ScreenEffects.load(nil)
	end

	if stateModule.Physics then
		stateModule.Physics.load(nil)
	end

	confirm.close(true)
	history.clear()

	stopAllAnimations()

	if stateModule.OnionSkin and stateModule.OnionSkin.Clear then
		pcall(function()
			stateModule.OnionSkin:Clear()
		end)
	end

	stateModule.currentRig = rig
	stateModule.currentProjectSave = if settings
			and settings:IsA("Folder")
			and settings:GetAttribute("EclipseSave") == true
		then settings
		else nil
	table.clear(stateModule.exportSequences)
	stateModule.currentProjectSequence = keyframeSequence
	pcall(function()
		if keyframeSequence:GetAttribute("EclipseHadArmature") then
			local backup = keyframeSequence.Parent
				and keyframeSequence.Parent:FindFirstChild("Armature")
			armatureImport.restore(rig, backup)
		else
			armatureImport.stash(rig)
		end
	end)
	ui.PluginActiveBool.Value = true
	stateModule.currentProjectSaved = true
	table.clear(stateModule.lastCFrames)
	table.clear(stateModule.extraRigs)
	membership.clear()
	table.clear(stateModule.activeObjectMotors)
	activateObjectMotorsFromSequence(rig, keyframeSequence)
	syncObjectMotorStates()

	stateModule.Timeline:ClearTimelineData()
	organizationModule.reset()
	clearRetainedData()
	stateModule.Timeline:LoadProjectSettings(keyframeSequence, settings)
	animationEvents.loadSubtitles(settings or keyframeSequence)
	require("fxKeys").load(settings or keyframeSequence)
	if stateModule.currentProjectSave then
		restoreProjectPlacement(rig, keyframeSequence)
	end
	stateModule.Timeline:CaptureDefaultPose(stateModule.currentRig)

	restoreUnparentedStateFromSequence(rig, keyframeSequence)

	stateModule.Rig:LockRigLimbs(stateModule.currentRig, true)
	stateModule.Axis:SetCurrentRig(stateModule.currentRig)

	ui.AnimatorFrame.Visible = false

	stateModule.ignoreSelectionChanged = true
	selection:Set({})
	stateModule.ignoreSelectionChanged = false

	stateModule.Timeline:BuildTimelineUI(getCurrentRig)
	stateModule.Timeline:GetState().CurrentTime = 0
	stateModule.Timeline:GetState().Playing = false
	stateModule.Timeline:UpdatePlayhead()

	clearAnimButtons()
	if stateModule.currentRig:FindFirstChild("AnimSaves") then
		populateAnimButtons(stateModule.currentRig)
	end

	stateModule.Timeline:SetLooping(keyframeSequence.Loop == true)

	if ui.ProjectNameTextBox then
		ui.ProjectNameTextBox.Text = keyframeSequence.Name
		ui.ProjectNameTextBox.PlaceholderText = keyframeSequence.Name
	end

	importKeyframesFromSequence(rig, keyframeSequence, { DeferVisuals = true })
	if
		not stateModule.currentProjectSave
		and keyframeSequence:FindFirstChild("EclipseTrackOrganization")
	then
		organizationModule.read(keyframeSequence, stateModule.getAllRigs())
	end

	stateModule.Rig:BuildRigHierarchy(stateModule.currentRig)
	stateModule.Rig:CreateBonesForRig(stateModule.currentRig)
	stateModule.Rig:UpdateBonesFollowRig(stateModule.currentRig)

	stateModule.Timeline:UpdatePlayhead()
	ui.PrimaryFrame.Visible = false
	ui.AnimatorFrame.Visible = true
	history.armGuard()

	if projectOpenedHook then
		task.defer(function()
			pcall(projectOpenedHook, rig, keyframeSequence)
		end)
	end
end

local function openProjectFromKeyframeSequence(rig, keyframeSequence, settings, options)
	local quiet = options and options.Quiet
	if stateModule.LoadingProject and stateModule.ProjectLoadThread ~= coroutine.running() then
		if quiet then
			return false, "Eclipse is still loading another project"
		end

		return
	end

	if stateModule.Timeline:IsExportLocked() then
		if quiet then
			return false, "an export is still running"
		end

		notification.show(
			"NOT OPENED",
			"An export is still running. Wait for it to finish, then open the animation again."
		)
		return
	end

	if not rig or not rig.Parent or not keyframeSequence or not keyframeSequence.Parent then
		if quiet then
			return false, "the rig or its saved animation is no longer in the place"
		end

		notification.show("NOT OPENED", "The rig or its saved animation is no longer in the place.")
		return
	end

	local priorLoading, priorThread, priorWorkStep =
		stateModule.LoadingProject, stateModule.ProjectLoadThread, stateModule.ProjectWorkStep
	stateModule.LoadingProject = true
	stateModule.ProjectLoadThread = coroutine.running()

	local before

	local function captureHomePose()
		if stateModule.currentRig then
			return
		end

		stopAllAnimations()
		require("rigPose").captureHome(rig)
		local pose = require("rigPose").capture(rig)
		local attributes = {}
		for object, properties in pose do
			if object:IsA("BasePart") then
				properties.Size = object.Size
			end

			if object:IsA("Motor6D") then
				properties.C1 = object.C1
				properties.Enabled = object.Enabled
			end

			attributes[object] = {}
			for _, name in
				{
					"EclipseAnimatorDefaultC0",
					"EclipseAnimatorDefaultSize",
					"EclipseRigRestC0",
					"TrackParent",
				}
			do
				attributes[object][name] = object:GetAttribute(name)
			end
		end

		before = { pose = pose, attributes = attributes, armature = armatureImport.find(rig) }
	end

	local slice = os.clock()
	stateModule.ProjectWorkStep = function()
		if os.clock() - slice >= 0.005 then
			task.wait()
			slice = os.clock()
		end
	end

	local result = table.pack(xpcall(function()
		captureHomePose()
		return withLoadVisuals(
			openProjectFromKeyframeSequenceUnlocked,
			rig,
			keyframeSequence,
			settings
		)
	end, debug.traceback))
	if not result[1] then
		local cleaned, cleanupError = pcall(project.clearCurrentRig)
		if not cleaned then
			warn("[Eclipse] Open cleanup: " .. tostring(cleanupError))
		end

		if before and rig.Parent then
			local restored, restoreError = pcall(function()
				if before.armature then
					armatureImport.restore(rig, before.armature)
				end

				for object, properties in before.pose do
					if object.Parent then
						if properties.Size then
							object.Size = properties.Size
						end

						if properties.C1 then
							object.C1 = properties.C1
							object.Enabled = properties.Enabled
						end

						for _, name in
							{
								"EclipseAnimatorDefaultC0",
								"EclipseAnimatorDefaultSize",
								"EclipseRigRestC0",
								"TrackParent",
							}
						do
							object:SetAttribute(name, before.attributes[object][name])
						end
					end
				end

				require("rigPose").restore(rig, before.pose)
			end)
			if not restored then
				warn("[Eclipse] Open pose recovery: " .. tostring(restoreError))
			end
		end
	end

	stateModule.ProjectWorkStep = priorWorkStep
	stateModule.LoadingProject = priorLoading
	stateModule.ProjectLoadThread = priorThread
	if not result[1] then
		local message = (tostring(result[2]):gsub("^.-:%d+: ", ""):gsub("\n.*", ""))
		local label = settings and settings:IsA("Folder") and settings.Name or keyframeSequence.Name
		warn(
			"[Eclipse] Could not open " .. label .. " (" .. rig.Name .. "): " .. tostring(result[2])
		)
		if quiet then
			return false, message
		end

		notification.show(
			"COULDN'T OPEN " .. string.upper(label),
			message .. " The saved file is unchanged."
		)
		return false
	end

	if not settings then
		notifyUnmatched("animation")
		notifyLoadIssues("animation")
	end
	if not priorLoading then
		notifyLoadVisuals()
	end

	return table.unpack(result, 2, result.n)
end

populateAnimButtons = function(rig)
	if not animationList then
		animationList = AnimationList.new(
			ui.TemplateButton,
			ui.FrameButton,
			function(targetRig, animation, button, intent)
				if stateModule.LoadingProject or stateModule.currentRig then
					return
				end

				if intent == "open" then
					openProjectFromKeyframeSequence(targetRig, animation)
				elseif intent == "preview" then
					playAnimationOnRig(targetRig, animation, button)
				elseif
					#selectedPreviewRigs > 1
					and stateModule.currentAnimations[targetRig]
					and previewSelections[targetRig] == animation
				then
					stopRigPreview(targetRig)
				elseif
					#selectedPreviewRigs <= 1
					and stateModule.currentPlayingTrack
					and stateModule.currentPlayButton == button
					and AnimationList.isPreview(button, animation)
				then
					openProjectFromKeyframeSequence(targetRig, animation)
				else
					playAnimationOnRig(targetRig, animation, button)
				end
			end,
			stateModule.animButtons,
			ui.MainFrame
		)
	end

	if #selectedPreviewRigs > 1 then
		animationList:setRigs(selectedPreviewRigs)
	else
		animationList:setRigs(rig and { rig } or {})
	end
end

local function jumpToNearestSelectedLimbKeyframe(direction, byFrame, frameStep)
	if not ui.isTransportActive() or (not byFrame and not stateModule.currentRig) then
		return
	end

	if not stateModule.Axis or not stateModule.Rig or not stateModule.Timeline then
		return
	end

	if stateModule.Timeline:IsExportLocked() or stateModule.Timeline:IsBlenderKeyframeTransformActive() then
		return
	end

	local timeline = stateModule.Timeline:GetState()
	local currentFrame = stateModule.Timeline:TimeToFrame(timeline.CurrentTime)
	local prefs = require("preferences")
	local targetFrame
	if direction == "Start" then
		targetFrame = 0
	elseif byFrame then
		targetFrame = math.clamp(
			currentFrame
				+ (direction == "Left" and -1 or 1) * (frameStep or prefs.get("FrameStep") or 1),
			0,
			stateModule.Timeline:GetMaxFrame()
		)
	else
		targetFrame = stateModule.Timeline:GetJumpKeyframe(
			currentFrame,
			direction,
			frameStep or prefs.get("KeyframeJumpStep")
		)
	end

	if not targetFrame then
		return
	end

	project.finalizeCurrentManipulation()
	if stateModule.pendingScoreHoldConnection then
		stateModule.pendingScoreHoldConnection:Disconnect()
		stateModule.pendingScoreHoldConnection = nil
	end

	stateModule.mouseDownAxisPart = nil
	stateModule.mouseDownSelectedBone = nil
	stateModule.mouseDownMousePos = nil
	stateModule.scoreDragStarted = false
	timeline.Playing = false
	timeline.CurrentTime = stateModule.Timeline:FrameToTime(targetFrame)
	if stateModule.currentRig then
		stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, timeline.CurrentTime)
	end

	for _, rig in stateModule.getAllRigs() do
		for _, motor in parenting.collectMotors(rig) do
			stateModule.lastCFrames[motor] = motor.C0
		end

		stateModule.Rig:UpdateBonesFollowRig(rig)
	end

	stateModule.Axis:RefreshAxis()
	if direction == "Start" then
		stateModule.Timeline:SetTimelineScroll(0)
	end

	stateModule.Timeline:UpdatePlayhead()
	require("eventPlayback").scrub(stateModule.Timeline, timeline.CurrentTime)
end

local function restoreRigToCanonicalPose(rig)
	if rig then
		require("target").releaseRig(rig)
	end

	local nativeRest, nativeSizes = armatureRuntime.nativeRestPose(rig)
	require("faces").restore(rig)
	local master = rig and masterControl.get(rig, true)
	if master then
		master.C0 = master.DefaultC0
	end

	propertiesModule.restoreDefaults(rig)
	if rig and rig:IsA("Model") then
		for _, motor in propertiesModule.list(rig, true, true) do
			local basis = motor.PropertyId == "Scale" and motor.Part1:GetAttribute("EclipseScaleBasis")
			if typeof(basis) == "number" and basis > 0 and basis < math.huge then
				propertiesModule.setValue(motor, basis)
			end
		end
	end

	if rig then
		parenting.restoreDefaults(rig)
	end

	if not rig then
		return
	end

	local defaultPose = nil
	local defaultSize = nil
	local defaultWorldPose = nil
	if stateModule.Timeline then
		local timelineState = stateModule.Timeline:GetState()
		defaultPose = timelineState and timelineState.DefaultPose or nil
		defaultSize = timelineState and timelineState.DefaultSize or nil
		defaultWorldPose = timelineState and timelineState.DefaultWorldPose or nil
	end

	for motor, rest in nativeRest do
		if defaultPose then
			defaultPose[motor] = rest
		end

		if defaultWorldPose then
			defaultWorldPose[motor] = nil
		end
	end

	if defaultSize then
		for part, size in nativeSizes do
			defaultSize[part] = size
		end
	end

	local restoredSizes, restoredJoints = {}, {}

	local function restoreSize(part)
		if not part:IsA("BasePart") or part:IsA("Terrain") then
			return
		end

		local size = nativeSizes[part]
			or part:GetAttribute("EclipseAnimatorDefaultSize")
			or (defaultSize and defaultSize[part])
		if typeof(size) == "Vector3" then
			part.Size = size
		end

		table.insert(restoredSizes, part)
	end

	restoreSize(rig)
	local restWorlds = {}

	for _, motor in ipairs(rigTraversal.rigDescendants(rig)) do
		restoreSize(motor)
		if motor:GetAttribute("EclipseArmatureSkinningHelper") then
			continue
		end

		if motor:IsA("Motor6D") then
			require("rigPose").restoreLoadedC1(motor)
			local stamped = motor:GetAttribute("EclipseAnimatorDefaultC0")
			local defaultC0 = nativeRest[motor]
				or motor:GetAttribute("EclipseArmaturePreviewC0")
				or stamped
				or (defaultPose and defaultPose[motor])
				or motor:GetAttribute("EclipseRigRestC0")
			if defaultC0 then
				motor.C0 = defaultC0
				require("rigPose").rememberRest(motor, defaultC0)
			end

			motor.Transform = CFrame.identity
			local world = not nativeRest[motor]
				and (
					motor.Part1 and motor.Part1:GetAttribute("EclipsePoseBeforePreview")
					or defaultWorldPose and defaultWorldPose[motor]
				)
			if typeof(world) == "CFrame" and motor.Part1 and motor.Part1:IsDescendantOf(rig) then
				restWorlds[motor.Part1] = world
			end

			table.insert(restoredJoints, motor)
		elseif motor:IsA("Bone") then
			local stamped = motor:GetAttribute("EclipseAnimatorDefaultC0")
			local defaultC0 = stamped
				or (defaultPose and defaultPose[boneMotor.get(motor)])
				or motor:GetAttribute("EclipseRigRestC0")
			if defaultC0 then
				motor.Transform = motor.CFrame:Inverse() * defaultC0
				require("rigPose").rememberRest(motor, defaultC0)
			end

			table.insert(restoredJoints, motor)
		end
	end

	if next(restWorlds) then
		require("nativeJoints").applyWorlds(rig, restWorlds)
	end

	require("recovery").restoreArmature(rig)
	require("rigPose").assemble(rig)
	require("rigPose").restoreHome(rig)
	require("partRig").flush(rig, true)
	for _, motor in restoredJoints do
		motor:SetAttribute("EclipseAnimatorDefaultC0", nil)
	end

	for _, part in restoredSizes do
		part:SetAttribute("EclipseAnimatorDefaultSize", nil)
	end

	require("recovery").forgetRig(rig)
end

local function restoreRigToDefaultPose(rig)
	local scaleMotor, previousScale
	if rig and rig:IsA("Model") then
		for _, motor in propertiesModule.list(rig, true, true) do
			local basis = motor.PropertyId == "Scale" and motor.Part1:GetAttribute("EclipseScaleBasis")
			if typeof(basis) == "number" and basis > 0 and basis < math.huge then
				scaleMotor, previousScale = motor, rig:GetScale()
				break
			end
		end
	end
	if not scaleMotor then
		return restoreRigToCanonicalPose(rig)
	end
	local result = table.pack(xpcall(restoreRigToCanonicalPose, debug.traceback, rig))
	if not result[1] then
		if rig.Parent then propertiesModule.setValue(scaleMotor, previousScale) end
		error(result[2], 0)
	end
	return table.unpack(result, 2, result.n)
end

local function suspendPreview()
	local timeline = stateModule.Timeline and stateModule.Timeline:GetState()
	if timeline then
		timeline.Playing = false
		if timeline.Exporting then
			timeline.Exporting.Cancelled = true
			return false
		end
	end

	for _, rig in stateModule.getAllRigs() do
		local ok, issue = pcall(restoreRigToDefaultPose, rig)
		if not ok then
			warn("[Eclipse restore] " .. tostring(issue))
		end

		for _, motor in parenting.collectMotors(rig) do
			stateModule.lastCFrames[motor] = motor.C0
		end
	end

	return true
end

local function gracefulShutdown()
	project.finalizeCurrentManipulation()
	project.finishLiveRecording(false)
	stopAllAnimations()
	suspendPreview()
	if stateModule.ScaleGizmo then
		stateModule.ScaleGizmo.clear()
	end

	if stateModule.PropertyGizmo then
		stateModule.PropertyGizmo.select(nil)
	end

	stopAllAnimations()
	require("faces").clear()
	confirm.close(true)
	eventPlayback.clear()
	if stateModule.Timeline then
		stateModule.Timeline:CloseEventEditor()
	end

	if stateModule.OnionSkin and stateModule.OnionSkin.Clear then
		pcall(function()
			stateModule.OnionSkin:Clear()
		end)
	end

	if stateModule.Axis and stateModule.Axis.CleanupOrphans then
		pcall(function()
			stateModule.Axis:CleanupOrphans()
		end)
	end

	do
		local cam = workspace.CurrentCamera
		if cam then
			for _, child in ipairs(cam:GetChildren()) do
				if
					child.Name == "_EclipseAnimator_Axis"
					or child:GetAttribute("EclipseAnimator_BonesFolder")
				then
					pcall(function()
						child:Destroy()
					end)
				end
			end
		end
	end

	if stateModule.currentRig then
		for _, rig in ipairs(stateModule.getAllRigs()) do
			pcall(function()
				restoreRigToDefaultPose(rig)
			end)
			pcall(function()
				for _, m in ipairs(rigTraversal.rigDescendants(rig)) do
					if m:IsA("Motor6D") and m:GetAttribute("EclipseAddedObject") == true then
						require("rigPose").restoreObjectJoint(m)
					end
				end
			end)
			if stateModule.Rig then
				pcall(function()
					stateModule.Rig:LockRigLimbs(rig, false)
				end)
				local bonesFolder = nil
				pcall(function()
					bonesFolder = stateModule.Rig:GetBonesFolder(rig)
				end)
				if bonesFolder then
					pcall(function()
						bonesFolder:Destroy()
					end)
				end
			end
		end
	end

	require("nativeJoints").clear()
end

local function getProjectExportName()
	if not ui.ProjectNameTextBox then
		return config.Defaults.AnimationName
	end

	local typedText = ui.ProjectNameTextBox.Text
	if typedText:match("%S") then
		return dataModule.sanitizeExportName(typedText)
	end

	local placeholderText = ui.ProjectNameTextBox.PlaceholderText
	if placeholderText:match("%S") then
		return dataModule.sanitizeExportName(placeholderText)
	end

	return config.Defaults.AnimationName
end

local function updateSelectionUi(selectedRig)
	mainMenu.updateSelection(ui, selectedRig, selectedRig and #selectedPreviewRigs or 0)
end

local function updateUi()
	selectedPreviewRigs = getSelectedAnimatableRigs()
	local selectedRig = selectedPreviewRigs[1]
	local keep = {}
	for _, rig in selectedPreviewRigs do
		keep[rig] = true
	end

	local remove = {}
	for rig in stateModule.currentAnimations do
		if not keep[rig] then
			table.insert(remove, rig)
		end
	end

	for _, rig in remove do
		stopRigPreview(rig)
	end

	if selectedRig then
		updateSelectionUi(selectedRig)
		populateAnimButtons(selectedRig)
	else
		stopAllAnimations()
		clearAnimButtons()
		updateSelectionUi(nil)
	end
end

local function clearCurrentRig(keepRigSelection)
	if stateModule.LoadingProject and stateModule.ProjectLoadThread ~= coroutine.running() then
		return
	end

	local returnRig = keepRigSelection
		and stateModule.currentRig
		and require("rigPreview").original(stateModule.currentRig)
	project.finishLiveRecording(false)

	if stateModule.Timeline then
		stateModule.Timeline:GetState().Playing = false
	end

	if stateModule.ScaleGizmo then
		stateModule.ScaleGizmo.clear()
	end

	if stateModule.PropertyGizmo then
		stateModule.PropertyGizmo.select(nil)
	end

	require("faces").clear()
	if stateModule.LiveSession then
		stateModule.LiveSession.leave()
	end

	if stateModule.GreasePencil then
		stateModule.GreasePencil.load(nil)
	end

	if stateModule.ScreenEffects then
		stateModule.ScreenEffects.load(nil)
	end

	if stateModule.Physics then
		stateModule.Physics.load(nil)
	end

	confirm.close(true)
	eventPlayback.clear()
	organizationModule.reset()
	clearRetainedData()
	stopAllAnimations()

	if stateModule.OnionSkin and stateModule.OnionSkin.Clear then
		pcall(function()
			stateModule.OnionSkin:Clear()
		end)
	end

	if stateModule.Axis then
		stateModule.Axis:SelectBone(nil)
		stateModule.Axis:ClearAxis()
	end

	if stateModule.currentRig then
		for _, rig in ipairs(stateModule.getAllRigs()) do
			restoreRigToDefaultPose(rig)
			pcall(function()
				armatureImport.stash(rig)
			end)
			for _, m in ipairs(rigTraversal.rigDescendants(rig)) do
				if m:IsA("Motor6D") and m:GetAttribute("EclipseAddedObject") == true then
					require("rigPose").restoreObjectJoint(m)
				end
			end

			if stateModule.Rig then
				stateModule.Rig:LockRigLimbs(rig, false)
				local bonesFolder = stateModule.Rig:GetBonesFolder(rig)
				if bonesFolder then
					bonesFolder:Destroy()
				end
			end

			cameraRig.park(rig)
		end

		if stateModule.Rig then
			stateModule.Rig:DestroyHierarchyItems()
			stateModule.Rig:CleanUpOldLockedRigs()
		end
	end

	stateModule.ignoreSelectionChanged = true
	selection:Set({})
	stateModule.ignoreSelectionChanged = false

	if stateModule.Rig then
		stateModule.Rig:DestroyHierarchyItems()
	end

	require("nativeJoints").clear()
	require("rigPose").forgetHome()
	propertiesModule.forget()
	require("rigCleanup").run()
	stateModule.currentRig = nil
	stateModule.currentProjectSave = nil
	stateModule.currentProjectSequence = nil
	table.clear(stateModule.exportSequences)
	table.clear(stateModule.extraRigs)
	table.clear(stateModule.activeObjectMotors)
	table.clear(stateModule.lastCFrames)

	stateModule.manipulationStartC0 = nil
	stateModule.manipulationMotor = nil
	stateModule.manipulationMotors = nil

	if stateModule.Timeline then
		stateModule.Timeline:ClearTimelineData()
		stateModule.Timeline:GetState().CurrentTime = 0
		stateModule.Timeline:GetState().Playing = false
		stateModule.Timeline:UpdatePlayhead()
	end

	clearAnimButtons()
	updateSelectionUi(nil)

	ui.AlertFrame.Visible = false
	ui.PrimaryFrame.Visible = true
	ui.AnimatorFrame.Visible = false

	ui.PluginActiveBool.Value = false
	history.clear()
	if returnRig and returnRig.Parent and not cameraRig.isRig(returnRig) then
		stateModule.ignoreSelectionChanged = true
		selection:Set({ returnRig })
		stateModule.ignoreSelectionChanged = false
		project.updateUI()
	end
end

local function setProjectName(name)
	if ui.ProjectNameTextBox and typeof(name) == "string" then
		ui.ProjectNameTextBox.Text = name
		ui.ProjectNameTextBox.PlaceholderText = name
	end
end

local function updateGizmoMode(mode)
	stateModule.GizmoMode = mode
	if stateModule.Axis then
		stateModule.Axis:SetGizmoMode(mode)
		if stateModule.Axis:GetSelectedBone() then
			stateModule.Axis:RefreshAxis()
		end
	end
end

local function c0Changed(a, b)
	if not a or not b then
		return false
	end

	return a ~= b
end

local function getSelectedMotorData()
	if not ui.isAnimatorActive() or not stateModule.currentRig then
		return nil, nil, nil, nil
	end

	if not stateModule.Axis or not stateModule.Rig or not stateModule.Timeline then
		return nil, nil, nil, nil
	end

	local selectedBone = stateModule.Axis:GetSelectedBone()
	if not selectedBone then
		return nil, nil, nil, nil
	end

	local selectedPart = stateModule.Rig:GetPartFromBone(stateModule.currentRig, selectedBone)
	local motor = selectedPart and stateModule.Rig:GetMotorForPart(stateModule.currentRig, selectedPart) or nil
	local timelineState = stateModule.Timeline:GetState()
	local defaultC0 = timelineState
			and timelineState.DefaultPose
			and timelineState.DefaultPose[motor]
		or nil

	return selectedBone, selectedPart, motor, defaultC0
end

local function snapshotKeyData(kd)
	if not kd then
		return nil
	end

	local s = {}
	for k, v in pairs(kd) do
		if k == "Button" then
		elseif k == "Channels" and type(v) == "table" then
			local ch = {}
			for chId, c in pairs(v) do
				if type(c) == "table" then
					ch[chId] = graphCurves.clone(c)
				end
			end

			s.Channels = ch
		elseif (k == "GraphCurves" or k == "KeyGroups") and type(v) == "table" then
			s[k] = graphCurves.clone(v)
		elseif k == "BezierPoints" and type(v) == "table" then
			s.BezierPoints = { v[1], v[2], v[3], v[4] }
		else
			s[k] = v
		end
	end

	return s
end

local function applyKeyDataSnapshot(motor, frame, part, sanitizeName, snapshot)
	local bucket = stateModule.Timeline:GetMotorKeyframeBucket(motor)
	if not bucket then
		return
	end

	graphCurves.invalidate(bucket)

	local existingKd = bucket[frame]
	local timelineState = stateModule.Timeline:GetState()
	if timelineState then
		if timelineState._motorUniform then
			timelineState._motorUniform[motor] = nil
		end

		if timelineState._motorHasScale then
			timelineState._motorHasScale[motor] = nil
		end
	end

	if snapshot then
		local existingButton = existingKd and existingKd.Button or nil
		local newKd = {}
		for k, v in pairs(snapshot) do
			if k == "Channels" and type(v) == "table" then
				local ch = {}
				for chId, c in pairs(v) do
					ch[chId] = graphCurves.clone(c)
				end

				newKd.Channels = ch
			elseif (k == "GraphCurves" or k == "KeyGroups") and type(v) == "table" then
				newKd[k] = graphCurves.clone(v)
			elseif k == "BezierPoints" and type(v) == "table" then
				newKd.BezierPoints = { v[1], v[2], v[3], v[4] }
			else
				newKd[k] = v
			end
		end

		if existingButton then
			newKd.Button = existingButton
		end

		bucket[frame] = newKd
		stateModule.Timeline:CreateOrUpdateTimelineKeyframeButton(part, motor, frame, nil, sanitizeName)
		stateModule.Timeline:_addChannelDiamondAtFrame(motor, frame)
	else
		if existingKd then
			stateModule.Timeline:DeleteKeyframe(existingKd)
		end
	end
end

local function detectChangedChannels(motor, frameNumber, newC0, currentTime, baselineC0)
	return stateModule.Timeline:GetChangedPoseChannels(motor, newC0, currentTime, baselineC0)
end

local function recordCurrentMotorKeyframe(selectedPart, motor)
	if not selectedPart or not motor then
		return
	end

	if not stateModule.Timeline then
		return
	end

	local sanitizeName = stateModule.UIHelpers and stateModule.UIHelpers.SanitizeName
		or function(str)
			return tostring(str or ""):gsub("%s+", "")
		end

	local timeline = stateModule.Timeline:GetState()
	local frameNumber = stateModule.Timeline:TimeToFrame(timeline.CurrentTime)
	local bucket = stateModule.Timeline:GetMotorKeyframeBucket(motor)
	local hadKeyframeBefore = bucket and bucket[frameNumber] ~= nil
	local prevKeyframeC0 = hadKeyframeBefore and bucket[frameNumber].C0 or nil
	local newC0 = propertiesModule.basePose(motor, motor.C0)

	stateModule.Timeline:RecordKeyframeForMotorAtCurrentTime(
		selectedPart,
		motor,
		newC0,
		ui.TrackContainer,
		sanitizeName
	)

	stateModule.currentProjectSaved = false

	local capturedMotor = motor
	local capturedPart = selectedPart
	local capturedFrame = frameNumber
	local capturedHadKeyframe = hadKeyframeBefore
	local capturedPrevC0 = prevKeyframeC0
	local capturedNewC0 = newC0

	history.record(function()
		if capturedHadKeyframe then
			local tl = stateModule.Timeline:GetState()
			local savedTime = tl.CurrentTime
			tl.CurrentTime = capturedFrame / tl.FPS
			stateModule.Timeline:RecordKeyframeForMotorAtCurrentTime(
				capturedPart,
				capturedMotor,
				capturedPrevC0,
				ui.TrackContainer,
				sanitizeName
			)
			tl.CurrentTime = savedTime
		else
			local b = stateModule.Timeline:GetMotorKeyframeBucket(capturedMotor)
			local kd = b and b[capturedFrame]
			if kd then
				stateModule.Timeline:DeleteKeyframe(kd)
			end
		end

		if stateModule.currentRig then
			stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, stateModule.Timeline:GetState().CurrentTime)
		end

		if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
			stateModule.Axis:RefreshAxis()
			stateModule.Axis:RefreshBoneFade()
		end
	end, function()
		local tl = stateModule.Timeline:GetState()
		local savedTime = tl.CurrentTime
		tl.CurrentTime = capturedFrame / tl.FPS
		stateModule.Timeline:RecordKeyframeForMotorAtCurrentTime(
			capturedPart,
			capturedMotor,
			capturedNewC0,
			ui.TrackContainer,
			sanitizeName
		)
		tl.CurrentTime = savedTime
		if stateModule.currentRig then
			stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, tl.CurrentTime)
		end

		if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
			stateModule.Axis:RefreshAxis()
			stateModule.Axis:RefreshBoneFade()
		end
	end, "Record " .. capturedPart.Name .. " keyframe", capturedFrame)
end

local function adoptExternalPartMovement(motor)
	if cameraRig.isFov(motor) or cameraRig.isTransform(motor) then
		return
	end

	if not motor or not motor.Part0 or not motor.Part1 then
		return
	end

	if typeof(motor) == "table" and motor.IsEclipseArmatureControl then
		return
	end

	if
		boneMotor.isAdapter(motor)
		or headStabilizer.isEnabled(motor, stateModule.Timeline:GetState().CurrentTime)
	then
		return
	end

	local part = motor.Part1
	if typeof(part) ~= "Instance" or not part:IsA("BasePart") or part.Anchored then
		return
	end

	if typeof(motor) == "Instance" and motor:IsA("JointInstance") and not motor.Enabled then
		return
	end

	local transform = typeof(motor) == "Instance" and motor:IsA("Motor6D") and motor.Transform
		or CFrame.identity
	local expected = motor.Part0.CFrame * motor.C0 * transform * motor.C1:Inverse()
	local actual = part.CFrame
	local delta = expected:ToObjectSpace(actual)
	local _, angle = delta:ToAxisAngle()

	if delta.Position.Magnitude > 1e-3 or math.abs(angle) > 1e-3 then
		local adopted = motor.Part0.CFrame:Inverse() * actual * motor.C1 * transform:Inverse()
		if require("motorMath").usableCFrame(adopted) then
			motor.C0 = adopted
		end
	end
end

local function restoreManipulation(transaction, direction)
	local rig = transaction.rig
	if not rig or not rig.Parent then
		return
	end

	local timeline = stateModule.Timeline:GetState()
	timeline.Playing = false
	timeline.CurrentTime = transaction.time
	stateModule.Timeline:ApplyPoseAtTime(rig, transaction.time)
	for targetRig in transaction.graphs do
		if targetRig ~= rig and targetRig.Parent then
			stateModule.Timeline:ApplyPoseAtTime(targetRig, transaction.time)
		end
	end

	for targetRig in transaction.nativeIK or {} do
		if targetRig ~= rig and targetRig.Parent and not transaction.graphs[targetRig] then
			stateModule.Timeline:ApplyPoseAtTime(targetRig, transaction.time)
		end
	end

	for _, item in transaction.motors do
		local motor = item.motor
		if
			motor
			and motor.Parent
			and not (typeof(motor) == "table" and motor.IsEclipseArmatureControl)
		then
			motor.C0 = item[direction]
			stateModule.lastCFrames[motor] = motor.C0
		end
	end

	for targetRig, states in transaction.graphs do
		if targetRig.Parent then
			assert(
				armatureRuntime.restore(targetRig, states[direction]),
				"Could not restore the armature edit"
			)
			armatureRuntime.evaluate(targetRig)
			if stateModule.Rig then
				stateModule.Rig:UpdateBonesFollowRig(targetRig)
			end
		end
	end

	for targetRig, states in transaction.nativeIK or {} do
		if targetRig.Parent then
			assert(limbIk.restore(targetRig, states[direction]), "Could not restore the IK edit")
			if stateModule.Rig then
				stateModule.Rig:UpdateBonesFollowRig(targetRig)
			end
		end
	end

	if stateModule.Rig then
		stateModule.Rig:UpdateBonesFollowRig(rig)
	end

	stateModule.Timeline:UpdatePlayhead()
	if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
		stateModule.Axis:RefreshAxis()
		stateModule.Axis:RefreshBoneFade()
	end
end

local function sameAuthoredValue(a, b)
	if typeof(a) ~= typeof(b) then
		return false
	end

	if typeof(a) ~= "table" then
		return a == b
	end

	for key, value in a do
		if not sameAuthoredValue(value, b[key]) then
			return false
		end
	end

	for key in b do
		if a[key] == nil then
			return false
		end
	end

	return true
end

local function recordKeyframesForMotors(motorList, descriptionPrefix, manipulation, collectRecords)
	if not motorList or #motorList == 0 then
		return 0
	end

	if not stateModule.Timeline or not ui.isViewportActive() then
		return 0
	end

	local sanitizeName = stateModule.UIHelpers and stateModule.UIHelpers.SanitizeName
		or function(str)
			return tostring(str or ""):gsub("%s+", "")
		end

	local timeline = stateModule.Timeline:GetState()
	local frameNumber = stateModule.Timeline:TimeToFrame(timeline.CurrentTime)
	local currentTime = timeline.CurrentTime
	local records = {}

	for _, info in ipairs(motorList) do
		if info.ikFollower and not limbIk.isDirty(info.motor) then
			continue
		end

		if info.part and info.motor and info.motor.Parent and not info.skipIKRecord then
			if not manipulation and not info.authoredReset and not propertiesModule.is(info.motor) then
				adoptExternalPartMovement(info.motor)
			end

			local propertyValue = propertiesModule.is(info.motor)
				and propertiesModule.readValue(info.motor.Rig, info.motor.PropertyId)
			local newC0 = propertiesModule.is(info.motor) and propertiesModule.encode(propertyValue)
				or propertiesModule.basePose(info.motor, info.livePose or info.motor.C0)
			local bucket = stateModule.Timeline:GetMotorKeyframeBucket(info.motor)
			local beforeSnapshot = bucket and snapshotKeyData(bucket[frameNumber]) or nil

			local changed = detectChangedChannels(
				info.motor,
				frameNumber,
				newC0,
				currentTime,
				propertiesModule.basePose(info.motor, info.startC0)
			)
			local recordedAnything = false

			if
				propertiesModule.is(info.motor)
				or info.forceFull
				or not info.channelIds
					and (limbIk.isDirty(info.motor) or (#changed == 0 and descriptionPrefix == "Record"))
			then
				stateModule.Timeline:RecordKeyframeForMotorAtCurrentTime(
					info.part,
					info.motor,
					newC0,
					propertiesModule.is(info.motor) and { PropertyValue = propertyValue }
						or ui.TrackContainer,
					sanitizeName
				)
				recordedAnything = true
			elseif info.channelIds or #changed > 0 then
				stateModule.Timeline:RecordPartialKeyframeForMotorAtCurrentTime(
					info.part,
					info.motor,
					newC0,
					info.channelIds or changed,
					sanitizeName
				)
				local kdAfter = bucket[frameNumber]
				if kdAfter and not info.channelIds and not require("layers").has(timeline) then
					kdAfter.C0 = newC0
					kdAfter.Position = newC0.Position
					kdAfter.Rotation = newC0 - newC0.Position
					stateModule.Timeline:CaptureKeyframeParenting(info.motor, kdAfter, newC0)
				end

				recordedAnything = true
			end

			if recordedAnything then
				if info.livePose then
					local key = bucket[frameNumber]
					key.EasingStyle, key.EasingDirection, key.HandleType = "Linear", "In", "Vector"
					key.BezierPoints, key.MoonEasing = nil, nil
				end
				local afterSnapshot = snapshotKeyData(bucket[frameNumber])
				limbIk.markRecorded(info.motor)
				table.insert(records, {
					part = info.part,
					motor = info.motor,
					frame = frameNumber,
					sanitizeName = sanitizeName,
					beforeSnapshot = beforeSnapshot,
					afterSnapshot = afterSnapshot,
					startC0 = info.startC0,
					newC0 = newC0,
				})
			end
		end
	end

	if #records == 0 then
		return 0
	end

	stateModule.currentProjectSaved = false
	if collectRecords then
		collectRecords(records)
		return #records
	end

	local description
	if #records == 1 then
		description = descriptionPrefix .. " " .. records[1].part.Name
	else
		description = descriptionPrefix .. " " .. #records .. " bones"
	end

	local captured = records
	local capturedFrame = frameNumber

	history.record(function()
		for _, r in ipairs(captured) do
			if not manipulation and r.startC0 and r.motor and r.motor.Parent then
				local locked =
					motorMath.collectTrackParentLockedDescendants(stateModule.currentRig, r.motor)
				r.motor.C0 = r.startC0
				motorMath.restoreTrackParentLockedDescendants(locked)
			end
		end

		for _, r in ipairs(captured) do
			applyKeyDataSnapshot(r.motor, r.frame, r.part, r.sanitizeName, r.beforeSnapshot)
		end

		if manipulation then
			restoreManipulation(manipulation, "before")
		elseif stateModule.currentRig then
			stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, stateModule.Timeline:GetState().CurrentTime)
		end

		if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
			stateModule.Axis:RefreshAxis()
			stateModule.Axis:RefreshBoneFade()
		end
	end, function()
		for _, r in ipairs(captured) do
			if not manipulation and r.startC0 and r.motor and r.motor.Parent and r.newC0 then
				local locked =
					motorMath.collectTrackParentLockedDescendants(stateModule.currentRig, r.motor)
				r.motor.C0 = r.newC0
				motorMath.restoreTrackParentLockedDescendants(locked)
			end
		end

		for _, r in ipairs(captured) do
			applyKeyDataSnapshot(r.motor, r.frame, r.part, r.sanitizeName, r.afterSnapshot)
		end

		if manipulation then
			restoreManipulation(manipulation, "after")
		elseif stateModule.currentRig then
			stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, stateModule.Timeline:GetState().CurrentTime)
		end

		if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
			stateModule.Axis:RefreshAxis()
			stateModule.Axis:RefreshBoneFade()
		end
	end, description, if manipulation then nil else capturedFrame)

	return #records
end

local liveTake

function project.hasLiveRecording()
	return liveTake ~= nil
end

function project.finishLiveRecording(cancel)
	local take = liveTake
	if not take then
		return false
	end
	liveTake = nil
	if not next(take.records) then
		return false
	end
	local function apply(which)
		for _, frames in take.records do
			for _, record in frames do
				if record.motor.Parent then
					applyKeyDataSnapshot(
						record.motor,
						record.frame,
						record.part,
						record.sanitizeName,
						record[which]
					)
				end
			end
		end
		require("motionPath").markDirty()
		if stateModule.currentRig then
			stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, stateModule.Timeline:GetState().CurrentTime)
		end
	end
	if cancel then
		apply("beforeSnapshot")
	else
		history.record(function()
			apply("beforeSnapshot")
		end, function()
			apply("afterSnapshot")
		end, "Live recording")
	end
	return true
end

function project.captureLiveRecording(finishing)
	local timeline = stateModule.Timeline and stateModule.Timeline:GetState()
	local axis = stateModule.Axis
	local manipulating = axis
		and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
	if
		not timeline
		or not manipulating
		or not ui.isViewportActive()
		or not stateModule.currentRig
		or timeline.Exporting
		or stateModule.LoadingProject
		or stateModule.PhysicsSimulating
		or history.isApplying()
		or not timeline.Recording
		or not (timeline.Playing or finishing and liveTake)
	then
		return nil
	end
	local infos = stateModule.manipulationMotors
	if not infos or #infos == 0 then
		return nil
	end
	if liveTake and (liveTake.infos ~= infos or liveTake.rig ~= stateModule.currentRig) then
		project.finishLiveRecording(false)
	end
	if not liveTake then
		liveTake =
			{ infos = infos, rig = stateModule.currentRig, baseline = {}, authored = {}, records = {}, filtered = {} }
		for _, info in infos do
			liveTake.baseline[info.motor] = info.startC0
		end
	end
	local take = liveTake
	if axis:IsBlenderRotateMode() then
		axis:FlushBlenderRotateInput()
	end
	boneIk.flushDeform(infos)
	local records, values, handles = {}, {}, {}
	for _, info in infos do
		local motor = info.motor
		if motor and motor.Parent and info.part and not info.skipIKRecord then
			local value = motor.C0
			if take.baseline[motor] and c0Changed(value, take.baseline[motor]) then
				take.authored[motor] = true
			end
			if take.authored[motor] then
				local frames = take.records[motor]
				local previous = frames and frames[stateModule.Timeline:TimeToFrame(timeline.CurrentTime)]
				if not previous or previous.newC0 ~= value then
					local record = table.clone(info)
					local prior = take.filtered[motor]
					local dt = prior and timeline.CurrentTime - prior.time or 0
					local filtered = value
					if not finishing and prior and dt > 0 and dt < 0.25 then
						filtered = prior.pose:Lerp(value, 1 - math.exp(-dt / 0.02))
					end
					take.filtered[motor] = { pose = filtered, time = timeline.CurrentTime }
					record.livePose = filtered
					record.forceFull, record.ikFollower = true, nil
					table.insert(records, record)
				end
				values[motor] = value
			end
		end
	end
	for _, info in axis:GetManipulationSnapshots() or {} do
		if info.motor and info.motor.Parent then
			handles[info.motor] = info.motor.C0
		end
	end
	if #records > 0 then
		recordKeyframesForMotors(records, "Live recording", {}, function(captured)
			for _, record in captured do
				local frames = take.records[record.motor]
				if not frames then
					frames = {}
					take.records[record.motor] = frames
				end
				local previous = frames[record.frame]
				if previous then
					previous.afterSnapshot = record.afterSnapshot
					previous.newC0 = record.newC0
				else
					frames[record.frame] = record
				end
			end
		end)
	end
	return { take = take, values = values, handles = handles }
end

function project.restoreLiveRecording(capture)
	if not capture or capture.take ~= liveTake then
		return
	end
	for motor, value in capture.values do
		if motor.Parent then
			motor.C0 = value
		end
	end
	for motor, value in capture.handles do
		if motor.Parent then
			motor.C0 = value
		end
	end
	for _, info in capture.take.infos do
		if info.motor and info.motor.Parent then
			capture.take.baseline[info.motor] = info.motor.C0
			stateModule.lastCFrames[info.motor] = info.motor.C0
		end
	end
end

local function getSelectedMotorListWithDefaults()
	if not ui.isAnimatorActive() or not stateModule.currentRig then
		return nil
	end

	if not stateModule.Axis or not stateModule.Rig or not stateModule.Timeline then
		return nil
	end

	local property = stateModule.Axis.GetPropertyTarget and stateModule.Axis:GetPropertyTarget()
	if propertiesModule.is(property) and property.PropertyId == "CFrame" and property.Parent then
		return {
			{
				part = property.Part1,
				motor = property,
				startC0 = property.C0,
				defaultC0 = propertiesModule.encode(property.DefaultValue),
				authoredReset = true,
			},
		}
	end

	local bones = stateModule.Axis:GetSelectedBones()
	if not bones or #bones == 0 then
		return nil
	end

	local timelineState = stateModule.Timeline:GetState()
	local defaultPose = timelineState and timelineState.DefaultPose or nil
	if not defaultPose then
		return nil
	end

	local motorList, seen = {}, {}
	for _, bone in ipairs(bones) do
		local part = stateModule.Rig:GetPartFromBone(stateModule.currentRig, bone)
		local motor = part and stateModule.Rig:GetMotorForPart(stateModule.currentRig, part) or nil
		local owner = bone:FindFirstChild("EclipseLimbOwner")
		if not motor and owner and owner:IsA("ObjectValue") and owner.Value then
			motor = require("r6Controls").resolveOwner(owner.Value)
			part = motor.Part1
		end

		local defaultC0 = motor
				and (typeof(motor) == "table" and motor.IsEclipseArmatureControl and propertiesModule.basePose(
					motor,
					motor.RestC0
				) or defaultPose[motor])
			or nil
		if part and motor and defaultC0 and not seen[motor] then
			seen[motor] = true
			table.insert(motorList, {
				part = part,
				motor = motor,
				startC0 = motor.C0,
				defaultC0 = defaultC0,
				authoredReset = true,
				ikControl = bone:GetAttribute("EclipseLimbControl"),
			})
		end
	end

	if #motorList == 0 then
		return nil
	end

	return motorList
end

local function resetSelectedMotors(component)
	local motorList = getSelectedMotorListWithDefaults()
	if not motorList then
		return 0
	end

	local groups, nativeIk = {}, {}
	for _, info in motorList do
		local motor = info.motor
		local owner = propertiesModule.is(motor) and motor.Rig or nil
		if not owner then
			local part = motor.Part1
			for _, rig in stateModule.getAllRigs() do
				if
					typeof(part) == "Instance"
					and (part == rig or part:IsDescendantOf(rig))
					and (not owner or rig:IsDescendantOf(owner))
				then
					owner = rig
				end
			end
		end
		owner = owner or stateModule.currentRig
		groups[owner] = groups[owner] or {}
		table.insert(groups[owner], info)
	end

	local recordedMotors = {}
	for rig, infos in groups do
		local property = propertiesModule.is(infos[1].motor)
		local before = not property and limbIk.snapshot(rig) or nil
		if not property then
			limbIk.resetSelected(rig, infos, component, propertiesModule.scaleFactor)
		end
		for _, info in infos do
			table.insert(recordedMotors, info)
			if info.ikReset then
				continue
			end
			local locked = motorMath.collectTrackParentLockedDescendants(rig, info.motor)
			if component == "Position" then
				info.motor.C0 = info.motor.C0.Rotation
					+ info.defaultC0.Position * propertiesModule.scaleFactor(info.motor)
			else
				info.motor.C0 = info.defaultC0.Rotation + info.motor.C0.Position
			end
			motorMath.restoreTrackParentLockedDescendants(locked)
		end
		local entry = not property and limbIk.getRig(rig) or nil
		if entry then
			limbIk.apply(rig, stateModule.Timeline:GetState().CurrentTime, false)
			headStabilizer.apply(
				rig,
				stateModule.Timeline:GetState().CurrentTime,
				false,
				entry.motors,
				entry.map
			)
		end
		if before then
			nativeIk[rig] = { before = before, after = limbIk.snapshot(rig) }
		end
		if stateModule.Rig then
			stateModule.Rig:UpdateBonesFollowRig(rig)
		end
	end
	motorList = recordedMotors
	local transaction = next(nativeIk)
			and {
				rig = stateModule.currentRig,
				time = stateModule.Timeline:GetState().CurrentTime,
				motors = {},
				graphs = {},
				nativeIK = nativeIk,
			}
		or nil

	if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
		stateModule.Axis:RefreshAxis()
		stateModule.Axis:RefreshBoneFade()
	end

	local recorded = recordKeyframesForMotors(
		motorList,
		"Reset " .. string.lower(component) .. " for",
		transaction
	)
	if transaction then
		for rig, snapshot in transaction.nativeIK do
			snapshot.after = limbIk.snapshot(rig)
		end
	end

	return recorded
end

local function resetSelectedMotorPositions()
	return resetSelectedMotors("Position")
end

local function resetSelectedMotorOrientations()
	return resetSelectedMotors("Orientation")
end

local function recordPartialKeyframesForChannels(targets, descriptionPrefix)
	if not targets or #targets == 0 then
		return 0
	end

	if not stateModule.Timeline or not ui.isViewportActive() then
		return 0
	end

	local sanitizeName = stateModule.UIHelpers and stateModule.UIHelpers.SanitizeName
		or function(str)
			return tostring(str or ""):gsub("%s+", "")
		end

	local timeline = stateModule.Timeline:GetState()
	local frameNumber = stateModule.Timeline:TimeToFrame(timeline.CurrentTime)
	local records = {}

	for _, t in ipairs(targets) do
		if t.part and t.motor and t.motor.Parent and t.channelIds and #t.channelIds > 0 then
			local bucket = stateModule.Timeline:GetMotorKeyframeBucket(t.motor)
			local beforeSnapshot = bucket and snapshotKeyData(bucket[frameNumber]) or nil

			stateModule.Timeline:RecordPartialKeyframeForMotorAtCurrentTime(
				t.part,
				t.motor,
				propertiesModule.basePose(t.motor, t.motor.C0),
				t.channelIds,
				sanitizeName
			)

			local afterSnapshot = bucket and snapshotKeyData(bucket[frameNumber]) or nil

			table.insert(records, {
				part = t.part,
				motor = t.motor,
				frame = frameNumber,
				sanitizeName = sanitizeName,
				beforeSnapshot = beforeSnapshot,
				afterSnapshot = afterSnapshot,
			})
		end
	end

	if #records == 0 then
		return 0
	end

	stateModule.currentProjectSaved = false

	local description
	if #records == 1 then
		description = descriptionPrefix .. " " .. records[1].part.Name .. " channels"
	else
		description = descriptionPrefix .. " " .. #records .. " partial keyframes"
	end

	local captured = records
	local capturedFrame = frameNumber

	history.record(function()
		for _, r in ipairs(captured) do
			applyKeyDataSnapshot(r.motor, r.frame, r.part, r.sanitizeName, r.beforeSnapshot)
		end

		if stateModule.currentRig then
			stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, stateModule.Timeline:GetState().CurrentTime)
		end

		if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
			stateModule.Axis:RefreshAxis()
			stateModule.Axis:RefreshBoneFade()
		end
	end, function()
		for _, r in ipairs(captured) do
			applyKeyDataSnapshot(r.motor, r.frame, r.part, r.sanitizeName, r.afterSnapshot)
		end

		if stateModule.currentRig then
			stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, stateModule.Timeline:GetState().CurrentTime)
		end

		if stateModule.Axis and stateModule.Axis:GetSelectedBone() then
			stateModule.Axis:RefreshAxis()
			stateModule.Axis:RefreshBoneFade()
		end
	end, description, capturedFrame)

	return #records
end

local function recordTimelineSelection(allTracks, masterItem)
	local timeline, rig, axis = stateModule.Timeline, stateModule.Rig, stateModule.Axis
	if
		not timeline
		or not rig
		or not ui.isAnimatorActive()
		or stateModule.LoadingProject
		or timeline:IsExportLocked()
		or require("blenderEdit").blocked()
		or timeline:IsBlenderKeyframeTransformActive()
		or axis
			and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
	then
		return 0
	end

	local selectedOwners, rowOwners = {}, {}
	if allTracks then
		local projectOwners, indexed = {}, {}
		for _, owner in stateModule.getAllRigs() do
			projectOwners[owner] = true
		end

		local function index(item, inheritedOwner)
			if not item or indexed[item] or item._destroyed then
				return
			end

			indexed[item] = true
			local owner = item.trackIsMaster and item.linkedRigInstance
				or item.grandpa and item.grandpa.linkedRigInstance
				or inheritedOwner
			if projectOwners[owner] then
				rowOwners[item] = owner
			end

			for _, child in item.childItems or {} do
				index(child, owner)
			end
		end

		for _, item in rig._rootItems or rig._masterItems or {} do
			index(item, nil)
		end

		local function selectOwner(item)
			if item and item.itemKind == "channel" then
				item = item.parentBoneItem
			end

			local owner = item and rowOwners[item]
			if not owner or item.disabled then
				return
			end

			local kind = item.itemKind
			if item.trackIsMaster then
				selectedOwners[owner] = true
				return
			end

			if
				kind == "folder"
				or kind == "properties"
				or kind == "events"
				or kind == "faces"
				or kind == "subtitles"
				or kind == "cameraattach"
				or kind == "cameraparts"
			then
				return
			end

			local motor = item.fetchMotor and item:fetchMotor()
			if
				motor
				and motor.Parent
				and motor.Part1
				and (kind ~= "property" or motor.PropertyId == "CFrame")
			then
				selectedOwners[owner] = true
			end
		end

		for item in rig._selectedItems or {} do
			selectOwner(item)
		end

		local channels = rig.GetSelectedChannels and rig:GetSelectedChannels() or {}
		for _, item in channels do
			selectOwner(item)
		end

		if not next(rig._selectedItems or {}) and #channels == 0 and axis then
			for _, bone in axis:GetSelectedBones() or {} do
				for owner in projectOwners do
					local part = rig:GetPartFromBone(owner, bone)
					if part and rig:GetMotorForPart(owner, part) then
						selectedOwners[owner] = true
						break
					end
				end
			end
		end

		if masterItem then
			table.clear(selectedOwners)
			selectOwner(masterItem)
		end

		if not next(selectedOwners) then
			return 0
		end
	end

	local targets, byMotor, visited = {}, {}, {}

	local function add(motor, id)
		if not motor or not motor.Parent or not motor.Part1 then
			return
		end

		local entry = byMotor[motor]
		if not entry then
			entry = { motor = motor, part = motor.Part1, channelIds = {} }
			byMotor[motor] = entry
			table.insert(targets, entry)
		end

		if id and not entry.forceFull then
			if not table.find(entry.channelIds, id) then
				table.insert(entry.channelIds, id)
			end
		elseif not id then
			entry.forceFull = true
			entry.channelIds = nil
		end
	end

	local function visit(item, descendants)
		if not item or visited[item] or item.disabled then
			return
		end

		visited[item] = true
		local kind = item.itemKind
		local inScope = not allTracks or selectedOwners[rowOwners[item]]
		if inScope and kind == "channel" then
			local row = item.parentBoneItem
			if row and not row.disabled then
				add(row:fetchMotor(), if allTracks then nil else item.channelId)
			end
		elseif
			inScope
			and kind ~= "cameraattach"
			and kind ~= "cameraparts"
			and kind ~= "events"
			and kind ~= "faces"
			and kind ~= "subtitles"
		then
			if item.fetchMotor then
				add(item:fetchMotor())
			end
		end

		if
			descendants
			or item.trackIsMaster
			or kind == "folder"
			or kind == "properties"
			or kind == "armature"
		then
			for _, child in item.childItems or {} do
				visit(child, true)
			end
		end
	end

	if allTracks then
		for _, item in rig._rootItems or rig._masterItems or {} do
			visit(item, true)
		end
	else
		for item in rig._selectedItems or {} do
			visit(item, false)
		end

		for _, item in rig.GetSelectedChannels and rig:GetSelectedChannels() or {} do
			visit(item, false)
		end

		if not next(visited) and axis then
			for _, bone in axis:GetSelectedBones() or {} do
				for _, owner in stateModule.getAllRigs() do
					local part = rig:GetPartFromBone(owner, bone)
					local motor = part and rig:GetMotorForPart(owner, part)
					if motor then
						add(motor)
						break
					end
				end
			end
		end
	end

	if #targets == 0 then
		return 0
	end

	timeline:GetState().Playing = false
	return recordKeyframesForMotors(targets, "Record")
end

local function recordKeyframesForAllSelected()
	return recordTimelineSelection(false)
end

function project.recordAllTrackKeyframes()
	return recordTimelineSelection(true)
end

function project.recordRigTrackKeys(item)
	if
		not item
		or item._destroyed
		or item.disabled
		or not item.trackIsMaster
		or item.itemKind == "origin"
	then
		return 0
	end
	return recordTimelineSelection(true, item)
end

function project.recordTrackKey(item)
	local timeline, axis = stateModule.Timeline, stateModule.Axis
	if
		stateModule.LoadingProject
		or not ui.isAnimatorActive()
		or not timeline
		or timeline:IsExportLocked()
		or timeline:IsBlenderKeyframeTransformActive()
		or require("blenderEdit").blocked()
		or (
			axis
			and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
		)
	then
		return 0
	end

	if not item or item.disabled or item.trackIsMaster then
		return 0
	end

	local kind = item.itemKind
	if
		kind == "folder"
		or kind == "properties"
		or kind == "armature"
		or kind == "events"
		or kind == "faces"
		or kind == "subtitles"
		or kind == "cameraattach"
	then
		return 0
	end

	local row = kind == "channel" and item.parentBoneItem or item
	local motor = row and row:fetchMotor()
	if not motor or not motor.Parent or not motor.Part1 or (row and row.disabled) then
		return 0
	end

	timeline:GetState().Playing = false
	if propertiesModule.is(motor) then
		return stateModule.PropertySettings
				and stateModule.PropertySettings.addAtCurrentTime(motor) ~= nil
				and 1
			or 0
	end

	if kind == "channel" then
		if not item.channelId then
			return 0
		end

		return recordPartialKeyframesForChannels(
			{ { part = motor.Part1, motor = motor, channelIds = { item.channelId } } },
			"Record"
		)
	end

	return recordKeyframesForMotors({ { part = motor.Part1, motor = motor } }, "Record")
end

local function appendIkManipulationEntries(list)
	if not stateModule.currentRig or not list then
		return
	end

	local properties = stateModule.Axis
		and stateModule.Axis.GetMixedPropertyMotors
		and stateModule.Axis:GetMixedPropertyMotors()
	for _, member in properties or {} do
		if member.Parent and member.Rig.Parent then
			local exists = false
			for _, entry in list do
				if entry.motor == member then
					exists = true
					break
				end
			end

			if not exists then
				table.insert(list, { part = member.Part1, motor = member, startC0 = member.C0 })
			end
		end
	end

	require("poseMirror").append(list)
	for _, rig in stateModule.getAllRigs() do
		limbIk.appendManipulation(rig, list)
		for _, chainBone in ipairs(boneIk.gatherChainBones(rig, list)) do
			local adapter = boneMotor.get(chainBone)
			local exists = false
			for _, e in ipairs(list) do
				if e.motor == adapter then
					exists = true
					break
				end
			end

			if not exists then
				table.insert(list, {
					part = chainBone,
					motor = adapter,
					startC0 = adapter.C0,
				})
			end
		end
	end
end

local function finalizeCurrentManipulation()
	if stateModule.CameraPreview and stateModule.CameraPreview.isViewRotating() then
		return stateModule.CameraPreview.finishViewRotation(false)
	end

	armatureRuntime.endDeferredEdits()

	for _, rig in stateModule.getAllRigs() do
		if armatureRuntime.isRig(rig) then
			armatureRuntime.evaluate(rig)
		end
	end

	if stateModule.PropertyGizmo and stateModule.PropertyGizmo.isEditing() then
		return stateModule.PropertyGizmo.finish(false)
	end

	if not stateModule.Axis then
		return false
	end

	local wasManipulating = stateModule.Axis:IsHoldingAxis()
		or stateModule.Axis:IsBlenderGrabMode()
		or stateModule.Axis:IsBlenderRotateMode()
	if not wasManipulating then
		return false
	end

	project.captureLiveRecording(true)
	if liveTake then
		stateModule.Axis:StopDrag()
		project.finishLiveRecording(false)
		stateModule.manipulationStartC0 = nil
		stateModule.manipulationMotor = nil
		stateModule.manipulationMotors = nil
		return true
	end

	local snapshots, rigBefore, editRig, rigSnapshots, nativeIkSnapshots =
		stateModule.Axis:GetManipulationSnapshots()
	stateModule.Axis:StopDrag()

	local manipMotors = stateModule.manipulationMotors
	boneIk.flushDeform(manipMotors)
	if (not manipMotors or #manipMotors == 0) and stateModule.manipulationMotor then
		local selectedBone = stateModule.Axis:GetSelectedBone()
		local selectedPart = selectedBone
				and stateModule.Rig
				and stateModule.Rig:GetPartFromBone(stateModule.currentRig, selectedBone)
			or nil
		if selectedPart and stateModule.manipulationStartC0 then
			manipMotors = {
				{
					part = selectedPart,
					motor = stateModule.manipulationMotor,
					startC0 = stateModule.manipulationStartC0,
				},
			}
		end
	end

	local validMotors = {}
	local anyChanged = false
	if manipMotors then
		for _, info in ipairs(manipMotors) do
			if info.motor and info.motor.Parent and info.startC0 and info.part then
				table.insert(validMotors, info)
				if c0Changed(info.startC0, info.motor.C0) or limbIk.isDirty(info.motor) then
					anyChanged = true
				end
			end
		end
	end

	local timeline = stateModule.Timeline and stateModule.Timeline:GetState() or nil
	local transaction = {
		rig = editRig or stateModule.currentRig,
		time = timeline and timeline.CurrentTime or 0,
		motors = {},
		graphs = {},
		nativeIK = {},
	}
	rigSnapshots = rigSnapshots or (rigBefore and { [transaction.rig] = rigBefore }) or {}
	for rig, before in rigSnapshots do
		local after = armatureRuntime.snapshot(rig)
		transaction.graphs[rig] = { before = before, after = after }
		if not sameAuthoredValue(before, after) then
			anyChanged = true
		end
	end

	for rig, before in nativeIkSnapshots or {} do
		local after = limbIk.snapshot(rig)
		transaction.nativeIK[rig] = { before = before, after = after }
		if not sameAuthoredValue(before, after) then
			anyChanged = true
		end
	end

	local starts = {}
	for _, snapshot in snapshots or {} do
		starts[snapshot.motor] = snapshot.startC0
	end

	for _, info in validMotors do
		table.insert(transaction.motors, {
			motor = info.motor,
			before = starts[info.motor] or info.startC0,
			after = info.motor.C0,
		})
	end

	local canRecord = ui.isViewportActive()
		and stateModule.currentRig
		and stateModule.Timeline
		and timeline
		and timeline.Recording
		and not timeline.Playing

	local recorded = 0
	if canRecord and anyChanged and #validMotors > 0 then
		recorded = recordKeyframesForMotors(validMotors, "Manipulate", transaction)
	end

	if anyChanged and recorded == 0 and transaction.rig then
		history.record(function()
			restoreManipulation(transaction, "before")
		end, function()
			restoreManipulation(transaction, "after")
		end, "Manipulate bones")
	end

	for _, info in validMotors do
		stateModule.lastCFrames[info.motor] = info.motor.C0
	end

	stateModule.manipulationStartC0 = nil
	stateModule.manipulationMotor = nil
	stateModule.manipulationMotors = nil

	return true
end

local function cancelCurrentManipulation()
	if not stateModule.Axis then
		return
	end

	boneIk.cancelDeform(stateModule.manipulationMotors)
	project.finishLiveRecording(true)
	stateModule.Axis:CancelDrag()
	stateModule.manipulationStartC0 = nil
	stateModule.manipulationMotor = nil
	stateModule.manipulationMotors = nil
end

local function isPointInsideGui(guiObject, x, y)
	if not guiObject or not guiObject.Parent then
		return false
	end

	if guiObject.Visible == false then
		return false
	end

	local absPos = guiObject.AbsolutePosition
	local absSize = guiObject.AbsoluteSize

	return x >= absPos.X
		and x <= absPos.X + absSize.X
		and y >= absPos.Y
		and y <= absPos.Y + absSize.Y
end

local function isMouseOverAnimButton()
	local mousePos = userInputService:GetMouseLocation()
	local x = mousePos.X
	local y = mousePos.Y

	for _, btn in ipairs(stateModule.animButtons) do
		if btn and btn.Parent and btn.Visible and isPointInsideGui(btn, x, y) then
			return true
		end
	end

	return false
end

function syncObjectMotorStates()
	if not stateModule.currentRig then
		return
	end

	for _, rig in ipairs(stateModule.getAllRigs()) do
		for _, m in ipairs(rigTraversal.rigDescendants(rig)) do
			if m:IsA("Motor6D") and m:GetAttribute("EclipseAddedObject") == true then
				if stateModule.activeObjectMotors[m] == true and not organizationModule.isRemoved(m.Part1) then
					require("rigPose").setObjectJoint(m, true)
				else
					require("rigPose").restoreObjectJoint(m)
				end
			end
		end
	end
end

local function refreshStructure(targets)
	workBudget.run(function()
		stateModule.Timeline:EnsureTransformChannelStarts()
		syncObjectMotorStates()
		stateModule.Timeline:InvalidateMotorListCache()
		if structureBatch then
			structureBatch.dirty = true
			if targets and structureBatch.rigs ~= false then
				structureBatch.rigs = structureBatch.rigs or {}
				for rig in targets do
					structureBatch.rigs[rig] = true
				end
			else
				structureBatch.rigs = false
			end

			return
		end

		stateModule.Rig:BuildRigHierarchy(stateModule.currentRig)
		for _, rig in ipairs(stateModule.getAllRigs()) do
			if not targets or targets[rig] then
				stateModule.Rig:CreateBonesForRig(rig)
			end
		end

		stateModule.Timeline:UpdatePlayhead()
	end)
end

local function refreshTimelineAfterStructureChange()
	refreshStructure(nil)
end

local function batchStructure(callback)
	if structureBatch then
		return callback()
	end

	local batch = { dirty = false }
	structureBatch = batch
	if stateModule.Rig then
		stateModule.Rig._batchHold = true
	end

	local result = table.pack(xpcall(callback, debug.traceback))
	structureBatch = nil
	if stateModule.Rig then
		stateModule.Rig._batchHold = nil
	end

	if batch.dirty and stateModule.Timeline then
		local flushed, flushError = xpcall(function()
			refreshStructure(batch.rigs or nil)
			if batch.visuals then
				for motor in stateModule.Timeline:GetState().Keyframes do
					stateModule.Timeline:RefreshAllChannelDiamondsForMotor(motor)
				end

				stateModule.Timeline:RefreshAllKeyframeVisuals()
			end

			if batch.pose and stateModule.currentRig then
				stateModule.Timeline:ApplyPoseAtTime(
					stateModule.currentRig,
					stateModule.Timeline:GetState().CurrentTime
				)
			end

			if batch.follow and stateModule.currentRig and stateModule.Rig then
				stateModule.Rig:UpdateBonesFollowRig(stateModule.currentRig)
			end
		end, debug.traceback)
		if not flushed and result[1] then
			result = table.pack(false, flushError)
		end
	end

	if batch.changed and project.structureChanged then
		local saved, saveError = xpcall(project.structureChanged, debug.traceback)
		if not saved and result[1] then
			result = table.pack(false, saveError)
		end
	end

	if not result[1] then
		error(result[2], 0)
	end

	return table.unpack(result, 2, result.n)
end

local function openEmptyProject(save)
	clearCurrentRig()
	stateModule.currentProjectSave = save
	stateModule.currentProjectSequence = nil
	stateModule.currentProjectSaved = save ~= nil
	stateModule.Timeline:LoadProjectSettings(nil, save)
	animationEvents.loadSubtitles(save)
	require("fxKeys").load(save)
	stateModule.Timeline:SetLooping(not save or save:GetAttribute("Loop") ~= false)
	stateModule.Timeline:SetRecording(true)
	setProjectName(
		save and save.Name
			or dataModule.getNextDefaultProjectName(require("root").get("EclipseAnimator_Saves", false))
	)
	ui.PrimaryFrame.Visible = false
	ui.AnimatorFrame.Visible = true
	ui.PluginActiveBool.Value = true
	stateModule.Timeline:BuildTimelineUI(getCurrentRig)
	stateModule.Timeline:UpdatePlayhead()
	stateModule.Rig:BuildRigHierarchy(nil)
	history.armGuard()
end

local function captureRigMembership(rig)
	local data = membership.capture(stateModule.Timeline:GetState(), rig)
	local active = {}
	for motor, enabled in stateModule.activeObjectMotors do
		if membership.belongs(motor, rig, data.owned) then
			active[motor] = enabled
		end
	end

	return {
		rig = rig,
		rigs = stateModule.getProjectRigs(),
		data = data,
		organization = organizationModule.snapshot(),
		events = animationEvents.get(rig),
		active = active,
		armature = armatureImport.find(rig),
	}
end

local function setRigList(rigs)
	local ordered = {}
	for _, rig in rigs do
		if rig.Parent then
			table.insert(ordered, rig)
		end
	end

	for _, rig in rigs do
		if not rig.Parent then
			table.insert(ordered, rig)
		end
	end

	stateModule.currentRig = ordered[1]
	table.clear(stateModule.extraRigs)
	for i = 2, #ordered do
		table.insert(stateModule.extraRigs, ordered[i])
	end

	stateModule.Axis:SetCurrentRig(stateModule.currentRig)
end

local function prepareMembershipChange()
	stopAllAnimations()
	eventPlayback.clear()
	stateModule.Timeline:CloseEventEditor()
	stateModule.Timeline:ClearSelectedKeyframes()
	if stateModule.OnionSkin then
		stateModule.OnionSkin:Clear()
	end

	stateModule.Axis:StopDrag()
	stateModule.Axis:SelectBone(nil)
	stateModule.Axis:ClearAxis()
	stateModule.Rig:DestroyHierarchyItems()
end

local function detachRig(snapshot, organization)
	local rig = snapshot.rig
	prepareMembershipChange()
	if rig.Parent then
		restoreRigToDefaultPose(rig)
	end

	for motor, c0 in snapshot.data.DefaultPose do
		if motor.Parent then
			motor.C0 = c0
			motor:SetAttribute("EclipseAnimatorDefaultC0", nil)
		end
	end

	if rig.Parent then
		armatureImport.stash(rig)
	end

	for part, size in snapshot.data.DefaultSize do
		if part.Parent then
			part.Size = size
		end
	end

	if rig.Parent then
		stateModule.Rig:LockRigLimbs(rig, false)
	end

	local bones = stateModule.Rig:GetBonesFolder(rig)
	if bones then
		bones.Parent = nil
	end

	for motor in snapshot.active do
		stateModule.activeObjectMotors[motor] = nil
		if motor.Parent then
			require("rigPose").restoreObjectJoint(motor)
		end
	end

	for motor in stateModule.lastCFrames do
		if membership.belongs(motor, rig, snapshot.data.owned) then
			stateModule.lastCFrames[motor] = nil
		end
	end

	membership.remove(stateModule.Timeline:GetState(), rig, snapshot.data)
	animationEvents.detach(rig)
	local remaining = {}
	for _, candidate in stateModule.getProjectRigs() do
		if candidate ~= rig then
			table.insert(remaining, candidate)
		end
	end

	setRigList(remaining)
	organizationModule.removeRig(rig)
	if organization then
		organizationModule.restore(organization, "membership")
	end

	refreshTimelineAfterStructureChange()
	clearAnimButtons()
	stateModule.currentProjectSaved = false
	cameraRig.park(rig)
end

local function attachRig(snapshot)
	cameraRig.resume(snapshot.rig)
	prepareMembershipChange()
	setRigList(snapshot.rigs)
	if snapshot.rig.Parent and snapshot.armature then
		armatureImport.restore(snapshot.rig, snapshot.armature)
	end

	membership.restore(stateModule.Timeline:GetState(), snapshot.data)
	for motor, enabled in snapshot.active do
		stateModule.activeObjectMotors[motor] = enabled
	end

	animationEvents.attach(snapshot.rig, snapshot.events)
	organizationModule.restore(snapshot.organization, "membership")
	if snapshot.rig.Parent then
		stateModule.Rig:LockRigLimbs(snapshot.rig, true)
	end

	refreshStructure({ [snapshot.rig] = true })
	stateModule.Timeline:ApplyPoseAtTime(stateModule.currentRig, stateModule.Timeline:GetState().CurrentTime)
	stateModule.currentProjectSaved = false
end

local function removeRigFromTimeline(rig, options)
	if rig.Parent and not (options and options.Loading) and organizationModule.cameraHasShake(rig) then
		require("notification").show(
			"CAMERA SHAKE",
			"Move or remove this camera's shake tracks before removing the camera.",
			4
		)
		return false
	end

	if not table.find(stateModule.getProjectRigs(), rig) then
		return false
	end

	project.finalizeCurrentManipulation()
	local snapshot = captureRigMembership(rig)
	detachRig(snapshot)
	local after = organizationModule.snapshot()
	if not (options and options.Loading) then
		history.record(function()
			attachRig(snapshot)
		end, function()
			detachRig(snapshot, after)
		end, "Remove rig")
	end

	return true, snapshot
end

local function addRigToTimeline(rig, options)
	if rig then
		rig = require("rigPreview").localize(rig)
	end

	if not rig or not ui.isAnimatorActive(options and options.Loading == true) then
		return false
	end

	if not stateModule.Rig:IsAnimatable(rig) then
		notification.show("INVALID OBJECT", rig.Name .. " has no supported animatable properties.")
		return
	end

	if rig == stateModule.currentRig or table.find(stateModule.extraRigs, rig) then
		if not (options and options.Loading) then
			notification.show("ALREADY ADDED", rig.Name .. " is already on the timeline.")
		end

		return
	end

	for _, existing in ipairs(stateModule.getAllRigs()) do
		if
			existing ~= rig
			and existing.Name == rig.Name
			and not (options and options.AllowDuplicateName)
			and not (
				options
				and options.MeshScaleTarget
				and rig:IsA("DataModelMesh")
				and rig.Parent:IsA("BasePart")
			)
		then
			notification.show(
				"DUPLICATE NAME",
				"Two rigs on the timeline can't share the name \""
					.. rig.Name
					.. '". Rename one first.'
			)
			return
		end
	end

	project.finalizeCurrentManipulation()
	local before = organizationModule.snapshot()
	cameraRig.resume(rig)
	local claimed, claimError = pcall(require("trackOrganizationStorage").claimIdentity, rig)
	if not claimed then
		warn("[Eclipse] Rig identity check skipped: " .. tostring(claimError))
	end
	if
		propertiesModule.propertyOnly(rig)
		and #propertiesModule.list(rig, true) == 0
		and not (options and options.Loading)
	then
		local first = propertiesModule.catalog(rig)[1]
		if first then
			propertiesModule.enable(rig, first.id, true)
		end
	end

	if stateModule.currentRig then
		table.insert(stateModule.extraRigs, rig)
	else
		setRigList({ rig })
	end

	if options and options.Loading then
		restoreProjectPlacement(rig, options.ProjectSequence)
	end
	stateModule.Timeline:CaptureDefaultPoseAdditive(
		rig,
		not (options and options.Loading) or options.NewRig == true
	)
	if not (options and options.Loading) or options.NewRig then
		stateModule.Timeline:InitializeRotationModeForRig(rig)
	end

	stateModule.Rig:LockRigLimbs(rig, true)

	refreshStructure({ [rig] = true })
	if stateModule.setWorkspaceSelection then
		stateModule.setWorkspaceSelection(false)
	end

	local ignore = stateModule.ignoreSelectionChanged
	stateModule.ignoreSelectionChanged = true
	local cleared, clearError = pcall(function()
		selection:Set({})
	end)
	stateModule.ignoreSelectionChanged = ignore
	if not cleared then
		error(clearError, 0)
	end

	stateModule.currentProjectSaved = false
	if not (options and options.Loading) then
		local snapshot = captureRigMembership(rig)
		history.record(function()
			detachRig(snapshot, before)
		end, function()
			attachRig(snapshot)
		end, "Add rig")
		notification.show(
			propertiesModule.propertyOnly(rig) and "OBJECT ADDED" or "RIG ADDED",
			rig.Name .. " was added to the timeline."
		)
		if structureBatch then
			structureBatch.changed = true
		elseif project.structureChanged then
			project.structureChanged()
		end
	end

	return true
end

local function findNearestRigPart(position)
	local best, bestDist = nil, math.huge
	for _, rig in ipairs(stateModule.getAllRigs()) do
		for _, desc in ipairs(rigTraversal.rigDescendants(rig)) do
			if desc:IsA("BasePart") and desc.Name ~= "HumanoidRootPart" then
				local dist = (desc.Position - position).Magnitude
				if dist < bestDist then
					bestDist = dist
					best = desc
				end
			end
		end
	end

	return best
end

local function addObjectToTimeline(object, options)
	return addRigToTimeline(object, options)
end

local function beginScoreDrag(axis)
	if stateModule.scoreDragStarted then
		return
	end

	if not stateModule.Axis or not stateModule.Rig then
		return
	end

	local mousePos = editorInput:GetViewportMouseLocation()
	if not mousePos then
		return
	end

	if stateModule.pendingScoreHoldConnection then
		stateModule.pendingScoreHoldConnection:Disconnect()
		stateModule.pendingScoreHoldConnection = nil
	end

	if stateModule.Axis:GetSelectedBone() ~= stateModule.mouseDownSelectedBone then
		return
	end

	local selectedPart = stateModule.Rig:GetPartFromBone(stateModule.currentRig, stateModule.mouseDownSelectedBone)
	local motor = selectedPart and stateModule.Rig:GetMotorForPart(stateModule.currentRig, selectedPart) or nil
	local success = stateModule.Axis:StartDrag(axis, mousePos)

	if success then
		stateModule.scoreDragStarted = true
		stateModule.manipulationMotor = motor
		stateModule.manipulationStartC0 = motor and motor.C0 or nil
		stateModule.manipulationMotors = {}
		for _, bone in stateModule.Axis:GetSelectedBones() do
			local part = stateModule.Rig:GetPartFromBone(stateModule.currentRig, bone)
			local selectedMotor = part and stateModule.Rig:GetMotorForPart(stateModule.currentRig, part)
			if selectedMotor then
				table.insert(
					stateModule.manipulationMotors,
					{ part = part, motor = selectedMotor, startC0 = selectedMotor.C0 }
				)
			end
		end

		appendIkManipulationEntries(stateModule.manipulationMotors)
	end
end

project.openEmptyProject = openEmptyProject
project.notifyUnmatched = notifyUnmatched
project.notifyLoadIssues = notifyLoadIssues
project.removeRigFromTimeline = removeRigFromTimeline
project.getCurrentRig = getCurrentRig
project.stopAllAnimations = stopAllAnimations
project.getSelectedAnimatableRig = getSelectedAnimatableRig
project.getSelectedAnimatableRigs = getSelectedAnimatableRigs
project.clearAnimButtons = clearAnimButtons
project.playAnimationOnRig = playAnimationOnRig
project.populateAnimButtons = populateAnimButtons
project.jumpToNearestSelectedLimbKeyframe = jumpToNearestSelectedLimbKeyframe
project.jumpToStart = function()
	if
		stateModule.LoadingProject
		or not stateModule.currentRig
		or not stateModule.Timeline
		or stateModule.Timeline:IsExportLocked()
	then
		return
	end

	jumpToNearestSelectedLimbKeyframe("Start", true)
end

project.stepFrame = function(direction, frameStep)
	jumpToNearestSelectedLimbKeyframe(direction, true, frameStep)
end

project.restoreRigToDefaultPose = restoreRigToDefaultPose
project.suspendPreview = suspendPreview
project.getProjectExportName = getProjectExportName
project.updateSelectionUI = updateSelectionUi
project.updateUI = updateUi
project.clearCurrentRig = clearCurrentRig
project.appendIKManipulationEntries = appendIkManipulationEntries
project.updateGizmoMode = updateGizmoMode
project.c0Changed = c0Changed
project.getSelectedMotorData = getSelectedMotorData
project.recordCurrentMotorKeyframe = recordCurrentMotorKeyframe
project.recordKeyframesForAllSelected = recordKeyframesForAllSelected
project.resetSelectedMotorPositions = resetSelectedMotorPositions
project.resetSelectedMotorOrientations = resetSelectedMotorOrientations
project.finalizeCurrentManipulation = finalizeCurrentManipulation
project.cancelCurrentManipulation = cancelCurrentManipulation
project.isPointInsideGui = isPointInsideGui
project.isMouseOverAnimButton = isMouseOverAnimButton
project.beginScoreDrag = beginScoreDrag
project.gracefulShutdown = gracefulShutdown

function project.addSelectionToTimeline(selected, options)
	selected = selected or getSelectedAnimatableRigs()
	local added = 0
	local function addAll()
		for _, object in selected do
			if object.Parent and addRigToTimeline(object, options) then
				added += 1
			end
		end
	end

	if #selected > 1 then
		batchStructure(addAll)
	else
		addAll()
	end

	return added
end

project.addRigToTimeline = addRigToTimeline
project.restoreRigMembership = attachRig
project.addObjectToTimeline = addObjectToTimeline
project.refreshTimelineAfterStructureChange = refreshTimelineAfterStructureChange
project.batchStructure = batchStructure
project.importKeyframesFromSequence = importKeyframesFromSequence
project.activateObjectMotorsFromSequence = activateObjectMotorsFromSequence
project.syncObjectMotorStates = syncObjectMotorStates
project.setProjectOpenedHook = setProjectOpenedHook
project.openProjectFromKeyframeSequence = openProjectFromKeyframeSequence
project.setProjectName = setProjectName

project.notifyLoadVisuals = notifyLoadVisuals
project.withLoadVisuals = withLoadVisuals
return project
