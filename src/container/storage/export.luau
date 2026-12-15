-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local rigPose = require("rigPose")
local rigTraversal = require("rigTraversal")
local propertiesModule = require("properties")
local cameraRig = require("cameraRig")
local keyframePolicy = require("policy")
local keyframeStorage = require("keyframeStorage")
local limbIk = require("limbIk")
local armatureRuntime = require("armatureRuntime")
local armatureAnimation = require("armatureAnimation")
local serverStorage = game:GetService("ServerStorage")
local httpService = game:GetService("HttpService")

local state = require("state")
local diagnostics = require("diagnostics")
local animationEvents = require("events")
local trackOrganization = require("organization")
local trackOrganizationStorage = require("trackOrganizationStorage")
local dataModule = require("projectData")
local ui = require("ui")
local project = require("project")
local notification = require("notification")
local armatureImport = require("armatureImport")
local r6Controls = require("r6Controls")
local masterControl = require("masterControl")
local boneMotor = require("boneMotor")
local parenting = require("parenting")
local poseSpace = require("poseSpace")
local pivotSpace = require("pivotSpace")
local defaults = require("defaults")

local cframeChannelIds = { "loc_x", "loc_y", "loc_z", "qrot_w", "qrot_x", "qrot_y", "qrot_z" }

local savesFolderName = "EclipseAnimator_Saves"
local projectIdAttribute = "EclipseProjectId"

local function realPart0(motor)
	if typeof(motor) == "table" then
		return motor.RealPart0
	end

	return motor.Part0
end

local batch = require("batch")
local exportResults = require("exportResults")
local export = {}

local populateProjectsList
local saveProgress

local function saveStep(value)
	if saveProgress then
		saveProgress.stage = value
	end
end

local function saveFailure(message)
	local committed = saveProgress and saveProgress.committed
	local reason = notification.message(message):match("[^\n]+") or "Unknown error"
	local stage = saveProgress and saveProgress.stage or "Saving animation"
	warn("[Eclipse save] " .. stage .. ": " .. tostring(message))
	if committed and committed.Parent then
		notification.show(
			"SAVED - FOLLOW-UP FAILED",
			"Saved to " .. committed:GetFullName() .. ".\n"
				.. stage .. ": " .. reason
				.. "\nSave the Studio place to keep this copy. Keep the animation open; the follow-up did not finish.",
			nil,
			"saveFailure"
		)
	else
		state.currentProjectSaved = false
		notification.show(
			"ANIMATION NOT SAVED",
			stage .. ": " .. reason
				.. "\nYour edits are still open. Existing saves were not replaced. Keep Eclipse open and retry after resolving this error. Saving the Studio place alone does not save these pending edits.",
			nil,
			"saveFailure"
		)
	end
end

local function getSavesFolder(create)
	return require("root").get(savesFolderName, create)
end

local moonEaseTypes = {
	Linear = true,
	Constant = true,
	Sine = true,
	Quad = true,
	Cubic = true,
	Quart = true,
	Quint = true,
	Sextic = true,
	Expo = true,
	Circ = true,
	Back = true,
	Elastic = true,
	Bounce = true,
}
local moonEaseDirections = { In = true, Out = true, InOut = true, OutIn = true }

local function writeEasingForPose(pose, keyData, enumsOnly)
	if not keyData then
		return
	end

	local easingStyle = keyData.EasingStyle or defaults.EasingStyle
	local nativePose = typeof(easingStyle) == "EnumItem"
		and easingStyle.EnumType == Enum.PoseEasingStyle
	if typeof(easingStyle) == "EnumItem" then
		easingStyle = easingStyle.Name
	end

	if not easingStyle then
		return
	end

	local easingDir = keyData.EasingDirection or defaults.EasingDirection
	if typeof(easingDir) == "EnumItem" then
		easingDir = easingDir.Name
	end

	do
		local okStyle, nativeStyle = pcall(function()
			return Enum.PoseEasingStyle[easingStyle]
		end)
		if okStyle and nativeStyle then
			pose.EasingStyle = nativeStyle
		end

		if easingDir then
			local okDir, nativeDir = pcall(function()
				return Enum.PoseEasingDirection[easingDir]
			end)
			if okDir and nativeDir then
				pose.EasingDirection = nativeDir
			end
		end
	end

	if easingStyle == "Constant" and not nativePose then
		pose.EasingDirection = Enum.PoseEasingDirection.Out
	end

	if enumsOnly or not moonEaseTypes[easingStyle] then
		return
	end

	if not moonEaseDirections[easingDir] then
		easingDir = "In"
	end

	if keyData.IsEclipseSynthetic and easingStyle == "Linear" then
		return
	end

	local easeFolder = Instance.new("Folder")
	if nativePose then
		easeFolder:SetAttribute("NativePose", true)
	end

	easeFolder.Name = "Ease"
	easeFolder.Parent = pose

	local typeVal = Instance.new("StringValue")
	typeVal.Name = "Type"
	typeVal.Value = easingStyle
	typeVal.Parent = easeFolder

	local paramsFolder = Instance.new("Folder")
	paramsFolder.Name = "Params"
	paramsFolder.Parent = easeFolder

	local function addNum(name, val)
		if val == nil then
			return
		end

		local v = Instance.new("NumberValue")
		v.Name = name
		v.Value = val
		v.Parent = paramsFolder
	end

	if easingStyle == "Bezier" then
		local bp = keyData.BezierPoints or { 0.42, 0, 0.58, 1 }
		addNum("X1", bp[1] or 0)
		addNum("Y1", bp[2] or 0)
		addNum("X2", bp[3] or 0)
		addNum("Y2", bp[4] or 0)
	end

	if easingDir then
		local d = Instance.new("StringValue")
		d.Name = "Direction"
		d.Value = easingDir
		d.Parent = paramsFolder
	end

	addNum("Overshoot", keyData.Overshoot)
	addNum("Amplitude", keyData.Amplitude)
	addNum("Period", keyData.Period)

	local handleType = keyData.HandleType
	if typeof(handleType) == "EnumItem" then
		handleType = handleType.Name
	end

	if handleType then
		local h = Instance.new("StringValue")
		h.Name = "HandleType"
		h.Value = handleType
		h.Parent = pose
	end
end

local function checkpoint()
	if state.ProjectWorkStep then
		state.ProjectWorkStep()
	end
end

local function setPoseAttribute(pose, name, value)
	if value ~= nil then
		pose:SetAttribute(name, value)
	end
end

local function prepareMoonTracks(tracks)
	local function difference(a, b)
		return math.max(
			(a.Position - b.Position).Magnitude,
			(a.XVector - b.XVector).Magnitude,
			(a.YVector - b.YVector).Magnitude,
			(a.ZVector - b.ZVector).Magnitude
		)
	end

	local function hidden(pose, value)
		local marker = pose:FindFirstChild("Null")
		if value then
			if not marker then
				marker = Instance.new("IntValue")
				marker.Name = "Null"
				marker.Parent = pose
			end
		elseif marker then
			marker:Destroy()
		end
	end

	for _, rows in tracks do
		checkpoint()
		table.sort(rows, function(a, b)
			return a.frame < b.frame
		end)
		local samples = {}
		local guarded = false
		for _, row in rows do
			local fraction = math.abs(row.frame - math.round(row.frame))
			if fraction < 1e-6 then
				table.insert(samples, row)
			elseif fraction < 0.0002 then
				guarded = true
			end
		end

		local authored = {}
		local compatible = true
		local supported = {
			Linear = true,
			Constant = true,
			Sine = true,
			Quad = true,
			Cubic = true,
			Quart = true,
			Quint = true,
			Sextic = true,
			Circ = true,
			Back = true,
			Bounce = true,
		}
		for _, row in rows do
			if row.authored then
				local key = row.key
				local style = key.EasingStyle or defaults.EasingStyle
				if
					type(style) ~= "string"
					or not supported[style]
					or key.Reversed
					or key.NativePose
				then
					compatible = false
				end

				local direction = key.EasingDirection or defaults.EasingDirection
				if
					direction ~= "In"
					and direction ~= "Out"
					and direction ~= "InOut"
					and direction ~= "OutIn"
				then
					compatible = false
				end

				table.insert(authored, row)
			end
		end

		if #authored < 2 then
			compatible = false
		end

		if compatible then
			local segment = 1
			local easing = require("easing")
			for _, row in rows do
				while segment < #authored - 1 and authored[segment + 1].frame < row.frame do
					segment += 1
				end

				local a, b = authored[segment], authored[segment + 1]
				local alpha = easing.apply(
					math.clamp((row.frame - a.frame) / (b.frame - a.frame), 0, 1),
					a.key
				)
				if difference(a.pose.CFrame:Lerp(b.pose.CFrame, alpha), row.pose.CFrame) > 1e-5 then
					compatible = false
					break
				end
			end
		end

		if compatible then
			for _, row in rows do
				hidden(row.pose, not row.authored)
				if row.authored then
					local pose = row.pose
					local style, direction = pose.EasingStyle, pose.EasingDirection
					local prior = pose:FindFirstChild("Ease")
					if prior then
						prior:Destroy()
					end

					writeEasingForPose(pose, row.key, false)
					pose.EasingStyle, pose.EasingDirection = style, direction
				end
			end

			continue
		end

		if guarded or #samples < 2 then
			continue
		end

		local index = 1
		local ambiguous = false
		for _, row in rows do
			while index < #samples and samples[index + 1].frame < row.frame do
				index += 1
			end

			local a, b = samples[index], samples[index + 1]
			if
				a
				and b
				and b.frame - a.frame > 1.000001
				and row.frame > a.frame
				and row.frame < b.frame
			then
				if
					difference(
						a.pose.CFrame:Lerp(
							b.pose.CFrame,
							(row.frame - a.frame) / (b.frame - a.frame)
						),
						row.pose.CFrame
					) > 1e-5
				then
					ambiguous = true
					break
				end
			end
		end

		if ambiguous then
			continue
		end

		for _, row in rows do
			hidden(row.pose, true)
		end

		local keep = { [1] = true, [#samples] = true }
		for i, row in samples do
			if row.authored then
				keep[i] = true
			end
		end

		local boundaries = {}
		for i in keep do
			table.insert(boundaries, i)
		end

		table.sort(boundaries)
		local pending = {}
		for i = 2, #boundaries do
			table.insert(pending, { boundaries[i - 1], boundaries[i] })
		end

		while #pending > 0 do
			checkpoint()
			local range = table.remove(pending)
			local a, b = range[1], range[2]
			if b <= a + 1 then
				continue
			end

			local first, last = samples[a], samples[b]
			local worst, index = 0, nil
			for i = a + 1, b - 1 do
				if i % 256 == 0 then
					checkpoint()
				end

				local row = samples[i]
				local expected = first.pose.CFrame:Lerp(
					last.pose.CFrame,
					(row.frame - first.frame) / (last.frame - first.frame)
				)
				local error = difference(expected, row.pose.CFrame)
				if error > worst then
					worst, index = error, i
				end
			end

			if worst > 1e-5 then
				keep[index] = true
				table.insert(pending, { a, index })
				table.insert(pending, { index, b })
			end
		end

		for i in keep do
			local pose = samples[i].pose
			hidden(pose, false)

			local previous = pose:FindFirstChild("Ease")
			if previous then
				previous:Destroy()
			end

			local ease = Instance.new("Folder")
			ease.Name = "Ease"
			local kind = Instance.new("StringValue")
			kind.Name = "Type"
			kind.Value = "Linear"
			kind.Parent = ease
			local params = Instance.new("Folder")
			params.Name = "Params"
			params.Parent = ease
			ease.Parent = pose
		end
	end
end

local rawProjectSequence
local stampBakeSignature

local function hasOnlyLocalMotorKeys(rig, motors, raw)
	local layers = require("layers")
	local target = require("target")
	if #require("simulationCache").list(raw) > 0
		or rig:GetAttribute("EclipseNativeJointScale")
		or #propertiesModule.list(rig, true, true) > 0 then
		return false
	end
	for _, motor in motors do
		if typeof(motor) ~= "Instance" or not motor:IsA("Motor6D")
			or not motor.Part0 or not motor.Part1 or not motor.Part0:IsDescendantOf(rig)
			or not motor.Part1:IsDescendantOf(rig) or r6Controls.isControl(motor.Part1)
			or motor:GetAttribute("EclipseAddedObject") or motor:GetAttribute("EclipsePartRigJoint")
			or motor:GetAttribute("EclipseDisabled") or layers.owner(motor) ~= rig
			or target.is(motor) or target.isAttachment(motor)
			or not parenting.keyIsParented(motor, nil, raw.ParentingDefaults[motor]) then
			return false
		end
	end
	for _, layer in raw.AnimationLayers.layers do
		local props = layer.properties[rig]
		if props and next(props.tracks) then return false end
		for motor, bucket in layer.keys do
			if next(bucket) == nil or layers.owner(motor) ~= rig then continue end
			if typeof(motor) ~= "Instance" or not motor:IsA("Motor6D")
				or not motor:IsDescendantOf(rig) or raw.ParentingDefaults[motor] == false then
				return false
			end
			for _, key in bucket do
				if key.Parented == false or key.IKRestoreParented == false
					or key.CamTargetParent or key.CamAttachTarget
					or key.IK or key.HS then
					return false
				end
			end
		end
	end
	return true
end

local function buildKeyframeSequenceUnlayered(
	rig,
	finalName,
	includeRestPose,
	onPose,
	cameraRelative,
	denseBake,
	nativeExport,
	authoredTracks,
	withLayerPoses,
	physicsClips
)
	if not rig then
		return nil
	end

	local timelineState = state.Timeline:GetState()
	if not timelineState or not timelineState.Keyframes then
		return nil
	end
	if nativeExport then
		assert(
			type(timelineState.FPS) == "number"
				and timelineState.FPS >= 1
				and timelineState.FPS <= 120,
			"Roblox's Animation Editor supports up to 120 FPS. Set the project FPS between 1 and 120 before exporting; the Eclipse project is unchanged."
		)
	end

	local facePlan = require("facialAnimation").plan(rig, timelineState)
	local timelineKeyframes = keyframePolicy.activeTracks(timelineState.Keyframes)
	for motor, bucket in timelineKeyframes do
		local authored = false
		for _, key in bucket do
			if require("graphCurves").hasVisibleKey(bucket, key) then
				authored = true
				break
			end
		end
		if not authored or nativeExport and authoredTracks and authoredTracks[motor] == false then
			timelineKeyframes[motor] = nil
		end
	end
	local archiveTracks, archivedMotors
	if not nativeExport or denseBake then
		archiveTracks, archivedMotors = keyframeStorage.plan(rig, timelineState)
	end

	local defaultPose = timelineState.DefaultPose or {}
	local cameraOrigin, cameraViewOrigin
	local cameraMotor = cameraRelative and cameraRig.motor(rig, "CamPart") or nil
	if cameraMotor then
		cameraOrigin = state.Timeline:EvaluateMotorC0(cameraMotor, 0)
	end

	local inversePoseScale = 1 / poseSpace.getRigScale(rig)

	local motorByPart1 = {}
	local animatedMotors = {}
	local allMotors = {}
	local hasCameraTarget = cameraRig.isRig(rig)
		and (
			rig:GetAttribute("EclipseTrackTarget") == true
			or require("target").hasAttachment(rig, timelineKeyframes)
		)

	for _, descendant in ipairs(rigTraversal.rigDescendants(rig)) do
		if
			descendant:GetAttribute("EclipseArmatureSkinningHelper")
			or descendant:GetAttribute("EclipseCameraAttachment")
		then
			continue
		end

		if descendant:IsA("Motor6D") and descendant.Part0 and descendant.Part1 then
			motorByPart1[descendant.Part1] = descendant
			table.insert(allMotors, descendant)

			local bucket = timelineKeyframes[descendant]
			local hasKeys = bucket and next(bucket) ~= nil
			local isDetached = timelineState.ParentingDefaults[descendant] == false

			if
				hasKeys
				or isDetached
				or hasCameraTarget and cameraRig.isTransform(descendant)
				or cameraMotor and (descendant == cameraMotor or cameraRig.isFov(descendant))
			then
				table.insert(animatedMotors, descendant)
			end
		elseif descendant:IsA("Bone") then
			local adapter = boneMotor.get(descendant)
			motorByPart1[descendant] = adapter
			table.insert(allMotors, adapter)

			local bucket = timelineKeyframes[adapter]
			if
				(bucket and next(bucket) ~= nil)
				or timelineState.ParentingDefaults[adapter] == false
			then
				table.insert(animatedMotors, adapter)
			end
		end
	end

	local importedArmature = armatureRuntime.isRig(rig)
	if importedArmature then
		defaultPose = table.clone(defaultPose)
		for _, motor in allMotors do
			local reference = armatureRuntime.nativeRestC0(
				rig,
				typeof(motor) == "Instance" and motor or motor.Part1
			)
			if reference then
				defaultPose[motor] = reference
			end
		end
	end

	local hasArmatureKeys = importedArmature and armatureAnimation.hasKeys(rig, timelineState)
	if hasArmatureKeys then
		local present = {}
		for _, motor in animatedMotors do
			present[motor] = true
		end

		for _, motor in allMotors do
			if
				armatureRuntime.isDriven(motor.Part1)
				or (typeof(motor) == "Instance" and armatureRuntime.isDriven(motor))
			then
				if not present[motor] then
					table.insert(animatedMotors, motor)
					present[motor] = true
				end
			end
		end
	end

	local master = masterControl.get(rig)
	local masterKeys = master and timelineKeyframes[master]
	local hasMasterKeys = masterKeys and next(masterKeys) ~= nil
	local masterRoots = {}
	if hasMasterKeys then
		local present = {}
		for _, motor in animatedMotors do
			present[motor] = true
		end

		for _, motor in allMotors do
			local parent = realPart0(motor)
			if
				parent
				and parent:IsA("BasePart")
				and parent:IsDescendantOf(rig)
				and not motorByPart1[parent]
			then
				masterRoots[motor] = parent
				if not present[motor] then
					table.insert(animatedMotors, motor)
					present[motor] = true
				end
			end
		end
	end

	local objectMotion = nativeExport
		and require("animation").objectMotion(rig, state.Timeline, motorByPart1, allMotors)
	if objectMotion then
		local present = {}
		for _, motor in animatedMotors do
			present[motor] = true
		end

		for motor in objectMotion.roots do
			if not present[motor] then
				table.insert(animatedMotors, motor)
			end
		end
	end

	local hasIk = false
	local included = {}
	for _, motor in animatedMotors do
		included[motor] = true
	end

	for _, chain in (not importedArmature and limbIk.getRig(rig).chains or {}) do
		local animated = false
		for _, key in timelineKeyframes[chain.owner] or {} do
			if key.IK == true then
				animated = true
				break
			end
		end

		if animated then
			hasIk = true
			for _, motor in chain.motors do
				if not included[motor] then
					included[motor] = true
					table.insert(animatedMotors, motor)
				end
			end
		end
	end

	if #allMotors == 0 then
		local sequence = rawProjectSequence(rig)
		sequence.Name = finalName
		require("facialAnimation").write(sequence, rig, timelineState, facePlan, state.Timeline)
		return sequence
	end

	local restOnly = rig:IsA("Model")
		and #animatedMotors == 0
		and not facePlan
		and not next(animationEvents.get(rig).Events)
	if restOnly then
		if not includeRestPose or nativeExport then
			return nil
		end

		animatedMotors = table.clone(allMotors)
	end

	local frameSet = {}
	for frame in hasMasterKeys and masterKeys or {} do
		frameSet[frame] = true
	end

	for _, motor in ipairs(animatedMotors) do
		local bucket = timelineKeyframes[motor]
		if bucket then
			for f, data in pairs(bucket) do
				if data then
					frameSet[f] = true
				end
			end
		end
	end

	local hasAnyDetached = false
	for _, motor in ipairs(animatedMotors) do
		if timelineState.ParentingDefaults[motor] == false then
			hasAnyDetached = true
		end

		for _, key in pairs(timelineKeyframes[motor] or {}) do
			if not parenting.keyIsParented(motor, key, timelineState.ParentingDefaults[motor]) then
				hasAnyDetached = true
			end
		end
	end

	local anyPartialChannels = false
	local hasGraphCurve = false
	for _, motor in animatedMotors do
		for _, key in timelineKeyframes[motor] or {} do
			if key.BlenderCurve or next(key.GraphCurves or {}) then
				hasGraphCurve = true
				break
			end
		end

		if hasGraphCurve then
			break
		end
	end

	for _, motor in ipairs(animatedMotors) do
		local bucket = timelineKeyframes[motor]
		if bucket then
			for _, kd in pairs(bucket) do
				if kd.Channels then
					for _, id in ipairs(cframeChannelIds) do
						local ch = kd.Channels[id]
						if not ch or ch.Value == nil then
							anyPartialChannels = true
							break
						end
					end
				end

				if anyPartialChannels then
					break
				end
			end
		end

		if anyPartialChannels then
			break
		end
	end

	local channelOverrides = false
	for _, motor in animatedMotors do
		local bucket = timelineKeyframes[motor]
		if
			motor:GetAttribute("EclipseChannelDisabledAny")
			or bucket and require("graphCurves").hasChannelEasing(bucket)
		then
			channelOverrides = true
			break
		end
	end

	local hasCustomCurve = false
	for _, motor in ipairs(animatedMotors) do
		local ordered = {}
		for _, key in pairs(timelineKeyframes[motor] or {}) do
			table.insert(ordered, key)
		end

		table.sort(ordered, function(a, b)
			return a.Time < b.Time
		end)
		for index, key in ordered do
			local style = key.EasingStyle or defaults.EasingStyle
			local name = typeof(style) == "EnumItem" and style.Name or style
			if name ~= "Linear" and name ~= "Constant" then
				hasCustomCurve = true
				break
			end

			if name == "Linear" and key.C0 then
				for later = index + 1, #ordered do
					local other = ordered[later]
					if other.C0 and other.Time > key.Time then
						local _, angle = key.C0:ToObjectSpace(other.C0):ToAxisAngle()
						if math.abs(angle) > 0.1 then
							hasCustomCurve = true
						end

						break
					end
				end
			end

			if hasCustomCurve then
				break
			end
		end

		if hasCustomCurve then
			break
		end
	end

	local hasHeadStabilizer = false
	for _, motor in animatedMotors do
		for _, key in timelineKeyframes[motor] or {} do
			if key.HS then
				hasHeadStabilizer = true
				break
			end
		end

		if hasHeadStabilizer then
			break
		end
	end

	local hasPivot = false
	for _, motor in animatedMotors do
		if pivotSpace.get(motor) then
			hasPivot = true
			break
		end
	end

	local hasModifiers = require("mods").hasFor(animatedMotors)
	local frameSkip = (timelineState.SkipFrames or 0) > 0
	local needsBake = frameSkip
		or nativeExport
		or denseBake
		or cameraMotor ~= nil
		or hasModifiers
		or hasCameraTarget
		or hasMasterKeys
		or hasArmatureKeys
		or hasHeadStabilizer
		or hasIk
		or hasAnyDetached
		or anyPartialChannels
		or channelOverrides
		or hasCustomCurve
		or hasGraphCurve
		or hasPivot
	if needsBake and not denseBake then
		archiveTracks, archivedMotors = keyframeStorage.plan(rig, timelineState, true)
	end

	local maxUserFrame = math.max(
		facePlan and facePlan.last or 0,
		hasArmatureKeys and armatureAnimation.maxFrame(rig, timelineState) or 0
	)
	for _, motor in ipairs(animatedMotors) do
		local bucket = timelineKeyframes[motor]
		if bucket then
			for f in pairs(bucket) do
				if f > maxUserFrame then
					maxUserFrame = f
				end
			end
		end
	end

	for frame in hasMasterKeys and masterKeys or {} do
		maxUserFrame = math.max(maxUserFrame, frame)
	end

	if objectMotion then
		maxUserFrame = math.max(maxUserFrame, objectMotion.lastFrame)
	end

	local externalMotion = hasCameraTarget or hasModifiers
	for _, key in masterKeys or {} do
		if key.CamTargetParent then
			externalMotion = true
			break
		end
	end
	for _, motor in animatedMotors do
		for _, key in timelineKeyframes[motor] or {} do
			if key.CamTargetParent then
				externalMotion = true
				break
			end
		end
	end

	if externalMotion then
		maxUserFrame = math.max(maxUserFrame, state.Timeline:GetLastKeyframeFrame() or 0)
		for _, clip in require("simulationCache").list(timelineState) do
			maxUserFrame = math.max(maxUserFrame, clip.last)
		end
	end

	if hasModifiers then
		maxUserFrame =
			math.max(maxUserFrame, state.Timeline:TimeToFrame(state.Timeline:GetPlaybackEndTime()))
	end

	frameSet[maxUserFrame] = true
	local moonTracks = {}
	local motorSampleC0 = {}
	local stepEasing = {}
	local continuousGuards = {}
	local detachedSampleWorld = {}
	local nativeEasings = {}

	local sparse = nativeExport or cameraRelative
	if needsBake then
		if not sparse then
			local subdivisions = math.max(2, math.ceil(120 / timelineState.FPS))
			for tick = 0, maxUserFrame * subdivisions do
				frameSet[tick / subdivisions] = true
			end
		end

		local function guardOffset(frame)
			return sparse and math.max(0.001, frame * 1e-6) or 0.0001
		end

		local function guard(frame, before)
			local offset = guardOffset(frame)
			local guardFrame = frame + (before and -offset or offset)
			if guardFrame >= 0 and guardFrame <= maxUserFrame then
				frameSet[guardFrame] = true
				stepEasing[before and guardFrame or frame] = before and Enum.PoseEasingDirection.Out
					or Enum.PoseEasingDirection.In
			end
		end

		local function guardConstant(frame, nextFrame, key)
			if not nextFrame then
				return
			end

			local style = key.EasingStyle or defaults.EasingStyle
			local name = typeof(style) == "EnumItem" and style.Name or style
			if name ~= "Constant" then
				return
			end

			local nativePose = key.NativePose == true
				or typeof(style) == "EnumItem" and style.EnumType == Enum.PoseEasingStyle
			local direction = key.EasingDirection
			if typeof(direction) == "EnumItem" then
				direction = direction.Name
			end

			if nativePose and direction == "In" then
				guard(frame, false)
			elseif nativePose and direction == "InOut" then
				local midpoint = (frame + nextFrame) * 0.5
				frameSet[midpoint] = true
				guard(midpoint, true)
			else
				guard(nextFrame, true)
			end
		end

		local samplingTracks = table.clone(animatedMotors)
		local attachment = cameraRig.isRig(rig) and cameraRig.motor(rig, "AttachToPart")
		if attachment then
			table.insert(samplingTracks, attachment)
		end

		if hasArmatureKeys then
			local seen = {}
			for _, motor in samplingTracks do
				seen[motor] = true
			end

			for _, motor in armatureRuntime.collectMotors(rig) do
				if not seen[motor] and timelineKeyframes[motor] then
					table.insert(samplingTracks, motor)
					seen[motor] = true
				end
			end

			for _, track in armatureAnimation.propertyView(rig).tracks do
				local previous = track.default
				for _, key in track.keys do
					frameSet[key.frame] = true
					if
						previous ~= key.value
						and (typeof(previous) ~= "number" or typeof(key.value) ~= "number")
					then
						guard(key.frame, true)
					end

					previous = key.value
				end
			end
		end

		local function collectEasingGuards(bucket, layered)
			local frames, nextFrameByKey, nextByChannel, nextByLegacyChannel = {}, {}, {}, {}
			for frame in bucket or {} do
				table.insert(frames, frame)
			end

			table.sort(frames)
			if layered then
				local interp = require("interp")
				for i = 2, #frames do
					if interp.isFrameCut(bucket[frames[i - 1]], bucket[frames[i]]) then
						guard(frames[i], true)
					end
				end
			end
			local channels, legacyChannels = {}, {}
			for i = #frames, 1, -1 do
				local frame = frames[i]
				nextFrameByKey[frame] = frames[i + 1]
				nextByChannel[frame] = {}
				nextByLegacyChannel[frame] = {}
				for id in bucket[frame].GraphCurves or {} do
					nextByChannel[frame][id] = channels[id]
					channels[id] = frame
				end

				for id, channel in bucket[frame].Channels or {} do
					if channel.Value ~= nil then
						nextByLegacyChannel[frame][id] = legacyChannels[id]
						legacyChannels[id] = frame
					end
				end
			end

			local hsFrames = {}
			for frame, key in bucket or {} do
				if typeof(key.HS) == "boolean" then
					table.insert(hsFrames, frame)
				end
			end

			table.sort(hsFrames)
			local previousHs = false
			for _, frame in hsFrames do
				local enabled = bucket[frame].HS
				if enabled ~= previousHs then
					guard(frame, true)
					previousHs = enabled
				end
			end

			if nativeExport then
				local previousIKFrame
				for _, frame in frames do
					local key = bucket[frame]
					if key.Disabled or key.GraphOnly or typeof(key.IK) ~= "boolean" then
						continue
					end
					local wasIK = previousIKFrame ~= nil and bucket[previousIKFrame].IK
					if key.IK ~= wasIK then
						guard(frame, true)
						if wasIK and require("preferences").get("SmoothIKTransitions") then
							guard(previousIKFrame, false)
						end
					end
					previousIKFrame = frame
				end
			end

			for frame, key in pairs(bucket or {}) do
				for id, point in pairs(key.GraphCurves or {}) do
					if point.Interpolation == "ConstantNext" then
						guard(frame, false)
					elseif point.Interpolation == "Constant" then
						local following = nextByChannel[frame][id]
						if following then
							guard(following, true)
						end
					end
				end
			end

			for frame, key in pairs(bucket or {}) do
				guardConstant(frame, nextFrameByKey[frame], key)

				for id, nextFrame in nextByLegacyChannel[frame] do
					guardConstant(frame, nextFrame, require("channelEasing").resolve(key, id))
				end
				for id, nextFrame in nextByChannel[frame] do
					guardConstant(frame, nextFrame, require("channelEasing").view(key, id))
				end
			end
		end

		for _, motor in ipairs(samplingTracks) do
			local bucket = timelineKeyframes[motor]
			require("mods").bakeBoundaries(motor, bucket, maxUserFrame, function(f)
				frameSet[f] = true
			end)
			for frame in bucket or {} do
				frameSet[frame] = true
			end

			collectEasingGuards(bucket, nativeExport and not withLayerPoses)
			if withLayerPoses then
				for _, layer in timelineState.AnimationLayers.layers do
					local authored = layer.keys[motor]
					if authored and not layer.muted then
						collectEasingGuards(nativeExport and keyframePolicy.activeBucket(authored) or authored, true)
					end
				end
				for _, clip in physicsClips do
					if clip.tracks[motor] then
						collectEasingGuards(clip.tracks[motor], true)
						guard(clip.first, true)
						guard(clip.last, false)
					end
				end
			end
		end

		if sparse then
			local spacing = require("animation")
			local perFrame, stride = spacing.nativeSampleSpacing(timelineState.FPS)
			local ticks = math.floor(maxUserFrame * perFrame / stride + 1e-6)
			for tick = 0, ticks do
				frameSet[tick * stride / perFrame] = true
			end
			local last = ticks * stride / perFrame
			if maxUserFrame - last > 1e-6 then
				frameSet[maxUserFrame] = true
			end

			for _, motor in not denseBake and samplingTracks or {} do
				local bucket = timelineKeyframes[motor]
				local frames = {}
				for frame in bucket or {} do
					table.insert(frames, frame)
				end

				table.sort(frames)
				local default = timelineState.ParentingDefaults[motor]
				local previous
				for _, frame in frames do
					local key = bucket[frame]
					local guardFrame = frame - guardOffset(frame)
					if nativeExport and frame > 0 and frame <= maxUserFrame
						and parenting.keyIsParented(motor, key, default)
							~= parenting.keyIsParented(motor, previous, default) then
						guard(frame, true)
					elseif
						previous
						and guardFrame > 0
						and frame <= maxUserFrame
						and (
							parenting.keyIsParented(motor, key, default)
								~= parenting.keyIsParented(motor, previous, default)
							or key.IK ~= previous.IK
							or key.HS ~= previous.HS
							or key.Disabled ~= previous.Disabled
							or key.CamTargetParent ~= previous.CamTargetParent
						)
					then
						frameSet[guardFrame] = true
					end

					previous = key
				end
			end
		end

		local sampleFrames = {}
		for frame in pairs(frameSet) do
			table.insert(sampleFrames, frame)
		end

		table.sort(sampleFrames)
		local savedPose = rigPose.capture(rig)
		local savedObserved = table.clone(state.lastCFrames)
		local armatureSnapshot = importedArmature and armatureRuntime.snapshot(rig)
		local masterC0 = master and master.C0
		local savedC0, savedParenting, savedSize = {}, {}, {}
		for _, m in ipairs(allMotors) do
			savedC0[m] = m.C0
			savedParenting[m] = m:GetAttribute("TrackParent")
			if m.Part1 and m.Part1:IsA("BasePart") then
				savedSize[m.Part1] = m.Part1.Size
			end
		end

		local direct = not withLayerPoses and cameraRig.isRig(rig)
			and not cameraMotor
			and not (
				hasModifiers
				or hasCameraTarget
				or hasMasterKeys
				or importedArmature
				or hasHeadStabilizer
				or hasIk
				or hasAnyDetached
			)
		local loopEnd = state.Timeline:IsLooping() and state.Timeline:GetPlaybackEndTime() or nil
		local constrainedNative = nativeExport and (hasIk or hasAnyDetached or hasMasterKeys or hasHeadStabilizer)
		local function samplePoses(layerScope)
			local localMotors = nativeExport and layerScope == rig
				and not (cameraRig.isRig(rig) or objectMotion or facePlan or importedArmature or master
					or hasModifiers or hasAnyDetached or hasIk or hasHeadStabilizer or hasPivot or frameSkip)
				and hasOnlyLocalMotorKeys(rig, animatedMotors, timelineState)
			armatureRuntime.withSampling(rig, function()
				local function sample(frame)
					checkpoint()
					local continuous = if nativeExport then true else nil
					local time = state.Timeline:GetPoseTime(state.Timeline:FrameToTime(frame), continuous)
					if localMotors then
						require("layers").withPose(state.Timeline, time, function()
							for _, motor in animatedMotors do
								motor.C0 = state.Timeline:EvaluateMotorC0(motor, time, nil, loopEnd)
							end
						end)
					elseif not direct then
						state.Timeline:ApplyPoseAtTime(
							rig,
							time,
							{ OnlyRig = true, SkipControls = true, ContinuousSample = continuous }
						)
					end

					local cameraView, cameraFov
					if cameraMotor then
						cameraView, cameraFov = cameraRig.renderFrame(rig, nil, false, time)
					end

					for _, motor in ipairs(animatedMotors) do
						if r6Controls.isControl(motor.Part1) then
							continue
						end

						motorSampleC0[motor] = motorSampleC0[motor] or {}
						local evaluated = direct
								and state.Timeline:EvaluateMotorC0(
									motor,
									time,
									timelineKeyframes[motor],
									loopEnd
								)
							or motor.C0
						motorSampleC0[motor][frame] = direct and evaluated
							or masterRoots[motor] and masterControl.exportRootDelta(
								rig,
								masterRoots[motor]
							) * motor.C0
							or motor.C0
						if not direct and objectMotion and objectMotion.roots[motor] then
							motorSampleC0[motor][frame] = objectMotion.delta(
								objectMotion.roots[motor]
							) * motor.C0
						end

						if cameraMotor and motor == cameraMotor then
							motorSampleC0[motor][frame] = cameraView
							if frame == 0 then
								cameraViewOrigin = cameraView
							end
						elseif cameraMotor and cameraRig.isFov(motor) then
							motorSampleC0[motor][frame] =
								CFrame.new(0, cameraFov - cameraRig.DEFAULT_FOV, 0)
						elseif hasCameraTarget and cameraRig.isTransform(motor) then
							local base = motor.Part0.CFrame * motor.C0 * motor.C1:Inverse()
							local tracked = require("target").frame(rig, base, time)
							motorSampleC0[motor][frame] = motor.Part0.CFrame:Inverse()
								* tracked
								* motor.C1
							if frame == 0 and cameraRelative then
								cameraOrigin = motorSampleC0[motor][frame]
							end
						end

						if
							not direct and not localMotors
							and motor:GetAttribute("TrackParent") == false
							and motor.Part0
							and motor.Part1
						then
							detachedSampleWorld[motor] = detachedSampleWorld[motor] or {}
							detachedSampleWorld[motor][frame] =
								parenting.worldOf(motor, motorByPart1)
						end
					end
				end

				for _, frame in sampleFrames do
					sample(frame)
				end

				if nativeExport and not frameSkip and next(stepEasing) then
					local function distance(a, b)
						return (a.Position - b.Position).Magnitude
							+ (a.XVector - b.XVector).Magnitude
							+ (a.YVector - b.YVector).Magnitude
							+ (a.ZVector - b.ZVector).Magnitude
					end
					for i, first in sampleFrames do
						local direction, last = stepEasing[first], sampleFrames[i + 1]
						if direction and last then
							local middle = (first + last) * 0.5
							sample(middle)
							for motor, poses in motorSampleC0 do
								local a, b, at = poses[first], poses[last], poses[middle]
								if a and b and at and a ~= b then
									local held = direction == Enum.PoseEasingDirection.Out and a or b
									if distance(at, a:Lerp(b, 0.5)) < distance(at, held) * 0.5 then
										continuousGuards[motor] = continuousGuards[motor] or {}
										continuousGuards[motor][first] = true
									end
								end
							end
						end
					end
				end

				if sparse and not frameSkip and not denseBake then
					local reduction = require("exportReduction")
					local positionTolerance = cameraRelative and reduction.CAMERA_POSITION_ERROR
						or reduction.NATIVE_POSITION_ERROR * (constrainedNative and 0.5 or 1)
					local basisTolerance = 2
						* math.sin(
							math.rad(
								cameraRelative and reduction.CAMERA_ROTATION_DEGREES
									or reduction.NATIVE_ROTATION_DEGREES * (constrainedNative and 0.5 or 1)
							) * 0.5
						)
					local function differs(motor, a, b, middle)
						if constrainedNative and defaultPose[motor] then
							local rest = defaultPose[motor]
							a, b, middle = rest:ToObjectSpace(a), rest:ToObjectSpace(b), rest:ToObjectSpace(middle)
						end
						local expected = reduction.lerp(a, b, 0.5)
						return (expected.Position - middle.Position).Magnitude * inversePoseScale
								> positionTolerance
							or (expected.XVector - middle.XVector).Magnitude > basisTolerance
							or (expected.YVector - middle.YVector).Magnitude > basisTolerance
							or (expected.ZVector - middle.ZVector).Magnitude > basisTolerance
					end

					local refineIK = nativeExport and hasIk
					local maxDepth = refineIK and 12 or reduction.PROBE_DEPTH
					local function refine(first, last, depth)
						if depth >= maxDepth or stepEasing[first]
							or (refineIK and last - first < math.max(1e-6, last * 2^-22)) then
							return
						end

						local middle = (first + last) * 0.5
						sample(middle)
						local split = false
						for motor, samples in motorSampleC0 do
							if differs(motor, samples[first], samples[last], samples[middle]) then
								split = true
								break
							end
						end

						if split then
							frameSet[middle] = true
							refine(first, middle, depth + 1)
							refine(middle, last, depth + 1)
						end
					end

					for i = 2, #sampleFrames do
						refine(sampleFrames[i - 1], sampleFrames[i], 0)
					end

					table.clear(sampleFrames)
					for frame in frameSet do
						table.insert(sampleFrames, frame)
					end

					table.sort(sampleFrames)
				end
			end)
		end
		local ok, err
		if withLayerPoses then
			ok, err = xpcall(withLayerPoses, debug.traceback, samplePoses)
		else
			ok, err = xpcall(samplePoses, debug.traceback)
		end
		if not direct then
			for m, c0 in pairs(savedC0) do
				m.C0 = c0
				m:SetAttribute("TrackParent", savedParenting[m])
			end

			if masterC0 then
				master.C0 = masterC0
			end

			for part, size in pairs(savedSize) do
				part.Size = size
			end

			limbIk.clearLive()
			if armatureSnapshot then
				armatureRuntime.restore(rig, armatureSnapshot)
				armatureRuntime.evaluate(rig, true)
			end
		end

		rigPose.restore(rig, savedPose)

		local function sampled(motor)
			return require("layers").owner(motor) == rig
		end

		for motor in state.lastCFrames do
			if sampled(motor) then
				state.lastCFrames[motor] = savedObserved[motor]
			end
		end

		for motor, value in savedObserved do
			if sampled(motor) then
				state.lastCFrames[motor] = value
			end
		end

		if not ok then
			error(err)
		end

		if not denseBake and not frameSkip then
			local reducer = require("exportReduction")
			local backups = sparse and {} or nil
			local cameraBase = cameraMotor
				and cameraMotor.Part0.CFrame
					* (defaultPose[cameraMotor] or cameraMotor:GetAttribute("EclipseRigRestC0") or CFrame.identity)
			for motor, samples in motorSampleC0 do
				local easings = sparse and {} or nil
				if backups then
					backups[motor] = table.clone(samples)
				end

				local model
				if cameraRelative and motor == cameraMotor then
					model = {
						rest = cameraBase,
						post = cameraMotor.C1,
						position = reducer.CAMERA_POSITION_ERROR,
						rotation = reducer.CAMERA_ROTATION_DEGREES,
						easing = false,
					}
				elseif cameraRelative and cameraRig.isFov(motor) then
					model = {
						position = reducer.CAMERA_FOV_ERROR,
						rotation = reducer.CAMERA_ROTATION_DEGREES,
						easing = false,
					}
				elseif sparse then
					model = {
						rest = typeof(motor) == "table"
								and motor.IsEclipseBoneMotor
								and motor.Part1.CFrame
							or defaultPose[motor]
							or motor.C0,
						position = cameraRelative and reducer.CAMERA_POSITION_ERROR or constrainedNative and reducer.NATIVE_POSITION_ERROR * 0.5 or nil,
						rotation = cameraRelative and reducer.CAMERA_ROTATION_DEGREES or constrainedNative and reducer.NATIVE_ROTATION_DEGREES * 0.5 or nil,
						easing = not cameraRelative,
					}
				end

				reducer.reduce(
					samples,
					sampleFrames,
					timelineKeyframes[motor],
					stepEasing,
					detachedSampleWorld[motor],
					inversePoseScale,
					checkpoint,
					easings,
					model
				)
				nativeEasings[motor] = easings
			end

			if backups then
				local keyed = {}
				for _, frame in sampleFrames do
					local used = frame == 0 or frame == maxUserFrame
					if not used then
						for _, motor in animatedMotors do
							local bucket = timelineKeyframes[motor]
							if
								bucket and bucket[frame]
								or motorSampleC0[motor] and motorSampleC0[motor][frame]
							then
								used = true
								break
							end
						end
					end

					if used then
						table.insert(keyed, frame)
					end
				end

				local gap = #keyed >= 2 and keyed[2] - keyed[1] or 0
				local uniform = gap > 1 + 1e-6
				for index = 3, #keyed do
					if math.abs(keyed[index] - keyed[index - 1] - gap) > 1e-6 then
						uniform = false
						break
					end
				end

				if uniform then
					local extra = keyed[1] + 1
					for _, motor in animatedMotors do
						local samples = backups[motor]
						if samples and samples[extra] and frameSet[extra] then
							motorSampleC0[motor][extra] = samples[extra]
							break
						end
					end
				end
			end
		elseif not denseBake then
			for motor, samples in motorSampleC0 do
				local previous
				for index, frame in sampleFrames do
					local current = samples[frame]
					local following = sampleFrames[index + 1]
					local authored = timelineKeyframes[motor] and timelineKeyframes[motor][frame]
					local world = detachedSampleWorld[motor]
					if
						not denseBake
						and current
						and previous == current
						and following
						and samples[following] == current
						and not authored
						and (
							not world
							or world[frame] == world[sampleFrames[index - 1]]
								and world[frame] == world[following]
						)
					then
						samples[frame] = nil
					end

					previous = current
				end

				checkpoint()
			end
		end
	end

	frameSet[0] = true
	if restOnly then
		local restFrame = if nativeExport then timelineState.FPS / 60 else 1
		frameSet[math.max(restFrame, maxUserFrame)] = true
	end

	local sortedFrames = {}
	for f in pairs(frameSet) do
		table.insert(sortedFrames, f)
	end

	table.sort(sortedFrames)

	if #sortedFrames == 0 then
		return nil
	end

	local keyframeSequence = Instance.new("KeyframeSequence")
	poseSpace.markCanonical(keyframeSequence, rig)
	keyframeSequence:SetAttribute("EclipseBuild", diagnostics.build())
	keyframeSequence:SetAttribute("EclipseParentingVersion", 1)
	keyframeSequence:SetAttribute("EclipseBaked", needsBake)
	keyframeSequence.Name = finalName or project.getProjectExportName()
	if cameraOrigin then
		keyframeSequence:SetAttribute("EclipseCameraRelative", true)
		keyframeSequence:SetAttribute("EclipseCameraOrigin", cameraOrigin)
		keyframeSequence:SetAttribute("EclipseCameraViewpoint", true)
		keyframeSequence:SetAttribute("EclipseCameraRoot", cameraViewOrigin)
		keyframeSequence:SetAttribute("EclipseCameraDefaultFOV", cameraRig.DEFAULT_FOV)
	end

	keyframeSequence.Loop = state.Timeline:IsLooping()
	state.Timeline:WriteProjectSettings(keyframeSequence)

	for _, frameNumber in ipairs(sortedFrames) do
		if denseBake and math.abs(frameNumber - math.round(frameNumber)) > 1e-6 then
			continue
		end

		checkpoint()
		local keyframe = Instance.new("Keyframe")
		local frameTime = state.Timeline:FrameToTime(frameNumber)
		keyframe.Name = nativeExport and "Keyframe" or tostring(math.round(frameNumber * 1000) / 1000)
		keyframe.Time = frameTime
		keyframe:SetAttribute("EclipseExactFrame", frameNumber)

		local motorsAtFrame = {}
		for _, motor in ipairs(animatedMotors) do
			local bucket = timelineKeyframes[motor]
			local userKey = bucket and bucket[frameNumber]
			local sampleC0 = motorSampleC0[motor] and motorSampleC0[motor][frameNumber]
			local sampleWorld = detachedSampleWorld[motor]
				and detachedSampleWorld[motor][frameNumber]
			local isDetached = (userKey or sampleC0)
				and not state.Timeline:IsParentedAtTime(motor, frameTime)
			if userKey then
				if sampleC0 then
					local bakedKey = {}
					for k, v in pairs(userKey) do
						bakedKey[k] = v
					end

					bakedKey.IKAnchor = limbIk.keyAnchor(userKey)
					bakedKey.IKRigWorld = userKey.IKRigWorld
					bakedKey.EditorC0 = userKey.C0
					bakedKey.C0 = sampleC0
					if isDetached and sampleWorld then
						bakedKey.WorldCFrame = sampleWorld
					end

					motorsAtFrame[motor] = bakedKey
				else
					motorsAtFrame[motor] = userKey
				end
			elseif sampleC0 then
				motorsAtFrame[motor] = {
					C0 = sampleC0,
					WorldCFrame = sampleWorld,
					Parented = not isDetached,
					EasingStyle = "Linear",
					EasingDirection = "In",
					IsEclipseSynthetic = true,
				}
			elseif frameNumber == maxUserFrame and bucket then
				motorsAtFrame[motor] = {
					C0 = state.Timeline:EvaluateMotorC0(
						motor,
						state.Timeline:FrameToTime(frameNumber),
						bucket
					),
					EasingStyle = "Linear",
					EasingDirection = "In",
					IsEclipseSynthetic = true,
				}
			elseif restOnly then
				motorsAtFrame[motor] = {
					C0 = defaultPose[motor] or motor.C0,
					EasingStyle = "Linear",
					EasingDirection = "In",
					IsEclipseSynthetic = true,
				}
			elseif frameNumber == 0 and bucket then
				local firstFrame = nil
				local firstKey = nil
				for f, kd in pairs(bucket) do
					if kd and (not firstFrame or f < firstFrame) then
						firstFrame = f
						firstKey = kd
					end
				end

				if firstKey and firstFrame ~= 0 and firstKey.C0 then
					motorsAtFrame[motor] = {
						C0 = firstKey.C0,
						EasingStyle = "Linear",
						EasingDirection = "In",
						IsEclipseSynthetic = true,
					}
				end
			end
		end

		local poseMap = {}
		local rootAnchorPoses = {}

		local function ensureRootAnchorPose(rigRootPart)
			if not rigRootPart then
				return nil
			end

			if rootAnchorPoses[rigRootPart] then
				return rootAnchorPoses[rigRootPart]
			end

			local rootAnchorPose = Instance.new("Pose")
			rootAnchorPoses[rigRootPart] = rootAnchorPose
			rootAnchorPose.Name = rigRootPart.Name
			rootAnchorPose.Weight = 0
			rootAnchorPose.CFrame = CFrame.new()
			rootAnchorPose.Parent = keyframe
			local nullVal = Instance.new("IntValue")
			nullVal.Name = "Null"
			nullVal.Parent = rootAnchorPose
			return rootAnchorPose
		end

		local ensureParentPlaceholderPose

		local function attachToParent(pose, motor)
			local parentMotor = r6Controls.isControl(motor.Part1) and motor.Owner
				or motorByPart1[realPart0(motor)]
			local parentPose
			if parentMotor then
				parentPose = ensureParentPlaceholderPose(parentMotor)
			else
				parentPose = ensureRootAnchorPose(realPart0(motor))
			end

			pose.Parent = parentPose or keyframe
		end

		ensureParentPlaceholderPose = function(motor)
			if poseMap[motor] then
				return poseMap[motor]
			end

			local pose = Instance.new("Pose")
			pose.Name = motor.Part1.Name
			pose.CFrame = CFrame.new()
			pose.Weight = 0
			local nullVal = Instance.new("IntValue")
			nullVal.Name = "Null"
			nullVal.Parent = pose

			attachToParent(pose, motor)
			poseMap[motor] = pose
			return pose
		end

		local function ensureLeafPose(motor, keyData)
			local pose = poseMap[motor]
			if pose then
				local nullChild = pose:FindFirstChild("Null")
				if nullChild then
					nullChild:Destroy()
				end
			else
				pose = Instance.new("Pose")
				pose.Name = motor.Part1.Name
				attachToParent(pose, motor)
				poseMap[motor] = pose
			end

			local defaultC0 = nativeExport
					and typeof(motor) == "table"
					and motor.IsEclipseBoneMotor
					and motor.Part1.CFrame
				or defaultPose[motor]
				or motor.C0
			local localC0 = keyData.C0 or defaultC0
			if onPose then
				onPose(motor, keyData, frameNumber, localC0, needsBake)
			end

			if motor == cameraMotor then
				pose.CFrame = cameraViewOrigin:ToObjectSpace(localC0):Orthonormalize()
			elseif cameraMotor and cameraRig.isFov(motor) then
				pose.CFrame = localC0
			else
				pose.CFrame =
					poseSpace.scaleTranslation(defaultC0:ToObjectSpace(localC0), inversePoseScale)
						:Orthonormalize()
			end

			pose.Weight = 1
			if r6Controls.isControl(motor.Part1) then
				pose.Weight = 0
				pose:SetAttribute("EclipseR6Control", motor:GetAttribute("EclipseR6Control"))
				pose:SetAttribute("EclipseR6Owner", motor.Owner.Part1.Name)
				pose:SetAttribute("EclipseR6Rest", defaultC0)
				for attr, value in motor:GetAttributes() do
					if attr == "EclipseDisabled" or attr:sub(1, 22) == "EclipseChannelDisabled" then
						pose:SetAttribute(attr, value)
					end
				end
			end

			local archivedPose = archivedMotors[motor] == true
			if needsBake and archivedPose and pose.Weight > 0 then
				moonTracks[motor] = moonTracks[motor] or {}
				table.insert(moonTracks[motor], {
					frame = frameNumber,
					pose = pose,
					authored = not keyData.IsEclipseSynthetic,
					key = keyData,
				})
			end

			writeEasingForPose(pose, keyData, archivedPose)
			if needsBake then
				local emitted = nativeEasings[motor] and nativeEasings[motor][frameNumber]
				local step = stepEasing[frameNumber]
				if continuousGuards[motor] and continuousGuards[motor][frameNumber] then
					step = nil
				end
				pose.EasingStyle = (frameSkip or step)
						and Enum.PoseEasingStyle.Constant
					or emitted and emitted.style
					or Enum.PoseEasingStyle.Linear
				pose.EasingDirection = frameSkip and Enum.PoseEasingDirection.Out
					or step
					or emitted and emitted.direction
					or Enum.PoseEasingDirection.In
			end

			if not (archivedPose and keyData.IsEclipseSynthetic) then
				setPoseAttribute(
					pose,
					"EclipseParented",
					parenting.keyIsParented(motor, keyData, timelineState.ParentingDefaults[motor])
				)
				setPoseAttribute(pose, "EclipsePivot", pivotSpace.get(motor))
				setPoseAttribute(pose, "EclipseContinuousSample", keyData.EclipseContinuousSample)
				setPoseAttribute(pose, "EclipseHS", keyData.HS)
				setPoseAttribute(pose, "EclipseHSRestoreParented", keyData.HSRestoreParented)
				setPoseAttribute(pose, "EclipseHSRotation", keyData.HSRotation)
				setPoseAttribute(pose, "EclipseHSLocalRotation", keyData.HSLocalRotation)
				setPoseAttribute(pose, "EclipseIK", keyData.IK)
				setPoseAttribute(pose, "EclipseIKTarget", keyData.IKTarget)
				setPoseAttribute(pose, "EclipseIKPole", keyData.IKPole)
				setPoseAttribute(pose, "EclipseIKBaseC0", keyData.IKBaseC0)
				setPoseAttribute(pose, "EclipseIKBaseWorld", keyData.IKBaseWorld)
				setPoseAttribute(pose, "EclipseIKAnchor", limbIk.keyAnchor(keyData))
				setPoseAttribute(pose, "EclipseIKRigWorld", keyData.IKRigWorld)
				setPoseAttribute(pose, "EclipseIKRoot", keyData.IKRoot)
				setPoseAttribute(pose, "EclipseIKPoleFollowsTarget", keyData.IKPoleFollowsTarget)
				setPoseAttribute(pose, "EclipseIKRestoreParented", keyData.IKRestoreParented)
				if not keyData.IsEclipseSynthetic then
					pose:SetAttribute(
						"EclipseLocalPose",
						poseSpace.scaleTranslation(
							defaultC0:ToObjectSpace(keyData.EditorC0 or localC0),
							inversePoseScale
						)
					)
				end
			end

			if keyData.IsEclipseSynthetic and not archivedPose then
				local marker = Instance.new("IntValue")
				marker.Name = "EclipseSynthetic"
				marker.Parent = pose

				local nullVal = Instance.new("IntValue")
				nullVal.Name = "Null"
				nullVal.Parent = pose
			end

			if not keyData.IsEclipseSynthetic and not archivedPose and keyData.GraphCurves then
				local graph = Instance.new("StringValue")
				graph.Name = "EclipseGraphCurves"
				graph.Value = httpService:JSONEncode(keyData.GraphCurves)
				graph.Parent = pose
				pose:SetAttribute("EclipseGraphOnly", keyData.GraphOnly == true)
			end

			if not keyData.IsEclipseSynthetic and not archivedPose and keyData.Channels then
				local channelCount = 0
				for _ in pairs(keyData.Channels) do
					channelCount += 1
				end

				if channelCount > 0 and channelCount < 10 then
					local idsList = {}
					for chId in pairs(keyData.Channels) do
						table.insert(idsList, chId)
					end

					local idsVal = Instance.new("StringValue")
					idsVal.Name = "EclipseChannels"
					idsVal.Value = table.concat(idsList, ",")
					idsVal.Parent = pose

					local valuesFolder = Instance.new("Folder")
					valuesFolder.Name = "EclipseChannelValues"
					for chId, ch in pairs(keyData.Channels) do
						local v = Instance.new("NumberValue")
						v.Name = chId
						v.Value = ch.Value
						v.Parent = valuesFolder
					end

					valuesFolder.Parent = pose
				end
			end

			if
				not parenting.keyIsParented(motor, keyData, timelineState.ParentingDefaults[motor])
			then
				local world = keyData.WorldCFrame
				if not world and motor.Part0 then
					world = motor.Part0.CFrame * localC0 * motor.C1:Inverse()
				end

				if world then
					local worldVal = Instance.new("CFrameValue")
					worldVal.Name = "DetachedWorldCFrame"
					worldVal.Value = world
					worldVal.Parent = pose
				end
			end

			if not keyData.IsEclipseSynthetic and not archivedPose then
				if keyData.PathTangentOut then
					local v = Instance.new("Vector3Value")
					v.Name = "EclipsePathTangentOut"
					v.Value = keyData.PathTangentOut
					v.Parent = pose
				end

				if keyData.PathTangentIn then
					local v = Instance.new("Vector3Value")
					v.Name = "EclipsePathTangentIn"
					v.Value = keyData.PathTangentIn
					v.Parent = pose
				end
			end
		end

		for motor, keyData in pairs(motorsAtFrame) do
			ensureLeafPose(motor, keyData)
		end

		if
			next(motorsAtFrame)
			or frameNumber == 0
			or frameNumber == sortedFrames[#sortedFrames]
		then
			keyframe.Parent = keyframeSequence
		else
			keyframe:Destroy()
		end
	end

	if denseBake then
		for _, object in keyframeSequence:GetDescendants() do
			if object:IsA("Pose") and object.Weight > 0 then
				local null = object:FindFirstChild("Null")
				if null then
					null:Destroy()
				end

				local ease = object:FindFirstChild("Ease")
				if ease then
					ease:Destroy()
				end

				writeEasingForPose(
					object,
					{ EasingStyle = frameSkip and "Constant" or "Linear", EasingDirection = "In" }
				)
			end
		end
	else
		if not frameSkip then
			prepareMoonTracks(moonTracks)
		end
	end

	if hasCameraTarget and require("target").hasAttachment(rig, timelineKeyframes) then
		local target = require("target")
		local samples = keyframeSequence:GetKeyframes()
		table.sort(samples, function(a, b)
			return a.Time < b.Time
		end)
		for index, keyframe in samples do
			local following = samples[index + 1]
			if
				following
				and target.attachmentObject(
						rig,
						keyframe:GetAttribute("EclipseExactFrame") / timelineState.FPS
					)
					~= target.attachmentObject(
						rig,
						following:GetAttribute("EclipseExactFrame") / timelineState.FPS
					)
			then
				local pose = keyframe:FindFirstChild("CamPart", true)
				if pose and pose:IsA("Pose") then
					pose.EasingStyle = Enum.PoseEasingStyle.Constant
					local ease = pose:FindFirstChild("Ease")
					if ease then
						ease:Destroy()
					end

					writeEasingForPose(pose, { EasingStyle = "Constant", EasingDirection = "In" })
				end
			end
		end
	end

	local defaultsFolder = Instance.new("Folder")
	defaultsFolder.Name = "EclipseParentingDefaults"
	for _, motor in ipairs(allMotors) do
		local ref = Instance.new("ObjectValue")
		ref.Name = motor.Part1.Name
		ref.Value = motor.Part1
		ref:SetAttribute(
			"Parented",
			parenting.keyIsParented(motor, nil, timelineState.ParentingDefaults[motor])
		)
		ref.Parent = defaultsFolder
	end

	defaultsFolder.Parent = keyframeSequence

	animationEvents.export(rig, keyframeSequence, timelineState.FPS)
	animationEvents.writeSubtitles(keyframeSequence)
	require("fxKeys").write(keyframeSequence)
	trackOrganization.writeForRig(keyframeSequence, rig)
	if importedArmature then
		armatureAnimation.write(keyframeSequence, rig, timelineState)
	end

	require("facialAnimation").write(keyframeSequence, rig, timelineState, facePlan, state.Timeline)
	masterControl.write(keyframeSequence, rig)
	propertiesModule.write(keyframeSequence, rig, timelineState)
	keyframeStorage.write(keyframeSequence, rig, timelineState, nil, archiveTracks)
	keyframeSequence:SetAttribute("EclipseMoonEasingVersion", 1)
	pivotSpace.write(keyframeSequence, rig)
	return keyframeSequence
end

local function buildKeyframeSequenceForRig(
	rig,
	finalName,
	includeRestPose,
	onPose,
	cameraRelative,
	denseBake,
	nativeExport
)
	local layers = require("layers")
	local storage = require("layerStorage")
	local archive = storage.capture(rig, state.Timeline:GetState())
	local authoredTracks = nativeExport and require("authoredTracks").plan(state.Timeline)
	local physicsClips = {}
	if nativeExport and layers.has(state.Timeline:GetState()) then
		local raw = state.Timeline:GetState()
		local cache = require("simulationCache")
		for _, clip in cache.list(raw) do
			for motor in clip.tracks do
				if layers.owner(motor) == rig and cache.has(raw.Keyframes[motor]) then
					table.insert(physicsClips, clip)
					break
				end
			end
		end
	end
	local sequence = layers.withBaked(state.Timeline, function(withLayerPoses)
		return require("poseCache").withFrozen(function()
			return buildKeyframeSequenceUnlayered(
				rig,
				finalName,
				includeRestPose,
				onPose,
				cameraRelative,
				denseBake,
				nativeExport,
				authoredTracks,
				withLayerPoses,
				physicsClips
			)
		end)
	end, rig)
	if sequence and archive then
		storage.write(sequence, rig, state.Timeline:GetState(), archive)
		keyframeStorage.writePhysics(sequence, rig, state.Timeline:GetState())
	end

	return sequence
end

local function writeCameraFov(rig, sequence, includeSampler)
	local ok, err = pcall(function()
		local writer = require("fovExport")
		writer.write(rig, sequence, cameraRig.default(rig), includeSampler)
		local original = require("rigPreview").original(rig)
		if original and original ~= rig and original:IsDescendantOf(workspace) then
			writer.write(original, sequence, cameraRig.default(rig), includeSampler)
		end
	end)
	if not ok then
		warn("Camera animation saved, but FovPart.FieldOfView export failed: " .. tostring(err))
		notification.show(
			"FOV EXPORT NEEDS ATTENTION",
			"Camera animation saved. See Output for the FOV export error."
		)
	end
end

local duplicateBoneWarnings = setmetatable({}, { __mode = "k" })

local function warnDuplicateBoneNames(rig)
	local seen, duplicates = {}, {}
	for _, object in (rigTraversal.rigDescendants(rig)) do
		if object:IsA("Bone") and not r6Controls.isControl(object) then
			if seen[object.Name] and seen[object.Name] ~= object then
				duplicates[object.Name] = true
			else
				seen[object.Name] = object
			end
		end
	end

	local names = {}
	for name in duplicates do
		table.insert(names, '"' .. name .. '"')
	end

	if #names == 0 then
		duplicateBoneWarnings[rig] = nil
		return
	end

	table.sort(names)
	local signature = httpService:JSONEncode(names)
	if duplicateBoneWarnings[rig] == signature then return end
	duplicateBoneWarnings[rig] = signature
	local message = "Repeated bone names on " .. rig.Name .. " can make native animation bindings ambiguous: "
		.. table.concat(names, ", ", 1, math.min(#names, 5))
		.. (#names > 5 and " and more" or "")
		.. ". Give each bone a unique name."
	warn("[Eclipse export] " .. message)
	pcall(notification.show, "DUPLICATE BONE NAMES", message, 8)
end

local function validateNativePoseNames(rig)
	warnDuplicateBoneNames(rig)
	local siblings = {}
	for _, motor in parenting.collectMotors(rig) do
		local part, parent = motor.Part1, parenting.realPart0(motor)
		if
			typeof(part) ~= "Instance"
			or not (part:IsA("BasePart") or part:IsA("Bone"))
			or r6Controls.isControl(part)
			or typeof(parent) ~= "Instance"
		then
			continue
		end
		local names = siblings[parent]
		if not names then
			names = {}
			siblings[parent] = names
		end
		assert(
			not names[part.Name] or names[part.Name] == part,
			string.format(
				'Native animation has two "%s" parts under joint parent "%s". Give these parts unique names before exporting; the Eclipse project is unchanged.',
				part.Name,
				parent.Name
			)
		)
		names[part.Name] = part
	end
end

local function animationSaveName(previous, animSaves, requested)
	if not previous then
		return if dataModule.isDefaultAnimationName(requested)
			then dataModule.getNextDefaultExportName(animSaves)
			else dataModule.getUniqueExportName(animSaves, requested)
	end

	local rename = state.animationRename
	if
		rename
		and rename.name == requested
		and not rename.applied[previous]
		and requested ~= dataModule.sanitizeExportName(previous.Name)
	then
		return dataModule.getUniqueExportName(animSaves, requested)
	end

	return previous.Name
end

local function markRenameApplied(sequence)
	local rename = state.animationRename
	if rename and sequence then
		rename.applied[sequence] = true
	end
end

function export.requestRename(name)
	if type(name) ~= "string" or not name:match("%S") then
		return
	end

	state.animationRename = {
		name = dataModule.sanitizeExportName(name),
		applied = setmetatable({}, { __mode = "k" }),
	}
end

local function exportAnimationForRig(rig)
	assert(rig and rig.Parent, "The rig is no longer in the place.")
	validateNativePoseNames(rig)
	local animSaves = dataModule.ensureAnimSaves(rig)
	assert(animSaves, "Could not create this rig's AnimSaves folder.")

	local exportProjectId = state.currentProjectSave
		and state.currentProjectSave:GetAttribute(projectIdAttribute)
	local previous = state.exportSequences[rig]
	if previous and exportProjectId then
		local owner = previous:GetAttribute("EclipseExportProjectId")
			or previous:GetAttribute(projectIdAttribute)
		if owner and owner ~= exportProjectId then
			previous = nil
		end
	end

	if not previous or previous.Parent ~= animSaves then
		local source = previous or (rig == state.currentRig and state.currentProjectSequence)
		local id = exportProjectId or (source and source:GetAttribute(projectIdAttribute))
		previous = nil
		if source and source:IsA("KeyframeSequence") and source.Parent == animSaves then
			local owner = source:GetAttribute("EclipseExportProjectId")
				or source:GetAttribute(projectIdAttribute)
			if not exportProjectId or not owner or owner == exportProjectId then
				previous = source
			end
		end

		if not previous and id then
			for _, saved in animSaves:GetChildren() do
				if
					saved:IsA("KeyframeSequence")
					and (
						saved:GetAttribute("EclipseExportProjectId") == id
						or saved:GetAttribute(projectIdAttribute) == id
					)
				then
					previous = saved
					break
				end
			end
		end
	end

	local finalName = animationSaveName(previous, animSaves, project.getProjectExportName())
	local keyframeSequence = buildKeyframeSequenceForRig(
		rig,
		finalName,
		true,
		nil,
		cameraRig.isRig(rig),
		nil,
		not cameraRig.isRig(rig)
	)
	assert(keyframeSequence, "No timeline data is available for this rig.")
	keyframeSequence:SetAttribute("EclipseHadArmature", armatureImport.find(rig) ~= nil)

	keyframeSequence:SetAttribute("EclipseExportProjectId", exportProjectId)
	local isCamera = cameraRig.isRig(rig)

	local nativeSequence = keyframeSequence
	if isCamera then
		local ok, value = pcall(
			cameraRig.nativeCopy,
			keyframeSequence,
			rig,
			state.Timeline:GetState().DefaultPose,
			checkpoint
		)
		if not ok then
			keyframeSequence:Destroy()
			error(value, 0)
		end

		nativeSequence = value
	end

	local previousAnimationId = previous and previous:GetAttribute("EclipseAnimationId")
	local committed = batch.commit(previous, nativeSequence, animSaves)
	local sequence = if isCamera then keyframeSequence else committed
	committed.Name = finalName
	committed:SetAttribute(
		"EclipseExportNotice",
		not isCamera and require("animation").exportNotice(rig, state.Timeline) or nil
	)
	state.exportSequences[rig] = committed
	markRenameApplied(committed)
	if not isCamera then
		stampBakeSignature(rig, committed, previousAnimationId)
	end

	if isCamera then
		writeCameraFov(rig, committed)
		local original = require("rigPreview").original(rig)
		local id = original:GetAttribute("EclipseTrackId") or rig:GetAttribute("EclipseTrackId")
		if not id then
			id = game:GetService("HttpService"):GenerateGUID(false)
		end

		original:SetAttribute("EclipseTrackId", id)
		cameraRig.organize(rig, project.getProjectExportName())
		local copiedRig
		local ownerId = id
		local copies = require("root").get("EclipseCameraExports", true)
		local candidates = copies:GetChildren()
		for _, candidate in workspace:GetDescendants() do
			table.insert(candidates, candidate)
		end

		local editing = {}
		for _, activeRig in state.getAllRigs() do
			editing[activeRig] = true
		end

		for _, target in candidates do
			local link = target:FindFirstChild("EclipseCameraSource")
			if
				not editing[target]
				and target:IsA("Model")
				and target:GetAttribute("EclipseCameraTransferRig")
				and (
					target:GetAttribute("EclipseCameraExportOwner") == ownerId
					or link
						and link:IsA("ObjectValue")
						and (link.Value == rig or link.Value == original)
				)
			then
				local saves = target:FindFirstChild("AnimSaves")
				if saves then
					local reference = target:FindFirstChild("EclipseCameraSequence")
					local previous = reference and reference:IsA("ObjectValue") and reference.Value
						or saves:FindFirstChild(sequence.Name)
					local copied = batch.commit(
						previous and previous:IsA("KeyframeSequence") and previous or nil,
						sequence:Clone(),
						saves
					)
					copied.Name = sequence.Name
					if reference and reference:IsA("ObjectValue") then
						reference.Value = copied
					end

					target:PivotTo(sequence:GetAttribute("EclipseCameraRoot"))
					target:SetAttribute("EclipseCameraExportOwner", ownerId)
					target.Parent = copies
					if link and link:IsA("ObjectValue") then
						link.Value = original
					end

					copiedRig = target
				end
			end
		end

		if
			not copiedRig
			and not (rig:IsDescendantOf(workspace) and rig:GetAttribute("EclipseCameraTransferRig"))
		then
			local target = cameraRig.createTransfer(
				sequence:GetAttribute("EclipseCameraRoot"),
				rig.Name .. " Camera Rig"
			)
			local copied = sequence:Clone()
			copied.Parent = target.AnimSaves
			local link = Instance.new("ObjectValue")
			link.Name = "EclipseCameraSource"
			link.Value = original
			link.Parent = target
			local reference = Instance.new("ObjectValue")
			reference.Name = "EclipseCameraSequence"
			reference.Value = copied
			reference.Parent = target
			target:SetAttribute("EclipseCameraExportOwner", ownerId)
			target.Parent = copies
			copiedRig = target
		end

		if copiedRig then
			copiedRig:SetAttribute("EclipseCameraExportCopy", true)
			copiedRig.Name = rig.Name .. " Export"
			for _, part in copiedRig:GetDescendants() do
				if part:IsA("BasePart") then
					part.Transparency = 1
					part.CanQuery = false
				end
			end
		end
	end

	if isCamera then
		keyframeSequence:Destroy()
	end

	if not isCamera then
		local exports = animSaves.Parent:FindFirstChild("AnimExports")
		assert(not exports or exports:IsA("Folder"), "AnimExports must be a Folder.")
		if not exports then
			exports = Instance.new("Folder")
			exports.Name, exports.Parent = "AnimExports", animSaves.Parent
		end
		return batch.uploadCopy(committed, exports), committed
	end
	return committed
end

local projectWorkBusy = false
local projectWorkOwner

local function projectWorkActive()
	if
		projectWorkBusy
		and projectWorkOwner
		and coroutine.status(projectWorkOwner.thread) == "dead"
	then
		local owner = projectWorkOwner
		projectWorkBusy, projectWorkOwner = false, nil
		if owner.raw.Exporting == owner.token then
			owner.raw.Exporting = nil
		end
	end

	require("workBudget").settle()
	return projectWorkBusy
end

local function runProjectWork(callback)
	if projectWorkActive() or state.LoadingProject or state.Timeline:IsExportLocked() then
		return
	end

	if state.PhysicsSimulating then
		notification.show("PHYSICS", "Finish the simulation before saving or exporting.")
		return
	end

	projectWorkBusy = true
	local raw = state.Timeline:GetState()
	local rig = state.currentRig
	local playing, recording = raw.Playing, raw.Recording
	local live = state.LiveSession
	local token = {}
	projectWorkOwner = { thread = coroutine.running(), raw = raw, token = token }
	local previousStep = state.ProjectWorkStep
	local acquired, liveStarted = false, false
	local result = table.pack(xpcall(function()
		project.finalizeCurrentManipulation()
		if live and live.prepareSave then
			live.prepareSave()
		end

		assert(state.currentRig == rig, "The project changed before export")
		raw.Exporting = token
		raw.Playing = false
		raw.Recording = false
		state.LoadingProject = true
		state.ProjectLoadThread = coroutine.running()
		acquired = true
		local slice = os.clock()
		state.ProjectWorkStep = function()
			assert(not token.Cancelled, "Export cancelled because Eclipse closed")
			assert(state.currentRig == rig, "The project changed during export")
			if os.clock() - slice >= 0.008 then
				task.wait()
				slice = os.clock()
			end

			assert(not token.Cancelled, "Export cancelled because Eclipse closed")
			assert(state.currentRig == rig, "The project changed during export")
		end

		if live and live.beginExport then
			liveStarted = true
			live.beginExport()
		end

		if state.BlenderBridge and state.BlenderBridge.waitForExport then
			state.BlenderBridge.waitForExport(function()
				return token.Cancelled
			end)
		end

		return callback()
	end, debug.traceback))
	if acquired then
		state.ProjectWorkStep = previousStep
		state.LoadingProject = nil
		state.ProjectLoadThread = nil
		if raw.Exporting == token then
			raw.Exporting = nil
		end

		raw.Recording = recording
		if state.currentRig == rig then
			raw.Playing = playing and not token.Cancelled
			state.Timeline._playbackReadyAt = os.clock()
		end
	end

	local restored, restoreError = pcall(function()
		if liveStarted and live and live.endExport then
			live.endExport(state.currentRig == rig and not token.Cancelled)
		end
	end)
	projectWorkBusy = false
	projectWorkOwner = nil
	if token.Cancelled and state.currentRig == rig then
		project.suspendPreview()
	end

	if not result[1] then
		error(result[2], 0)
	end

	if not restored then
		error(restoreError, 0)
	end

	require("history").protectSavedAnimations()
	return table.unpack(result, 2, result.n)
end

local function exportCurrentAnimation(options)
	local results = runProjectWork(function()
		return batch.run(state.getAllRigs(), exportAnimationForRig)
	end)
	if not results then
		return {}
	end

	local complete = #results > 0
	for _, result in results do
		if result.error then
			complete = false
			warn("[Eclipse export] " .. result.rigName .. ": " .. result.error)
		end
	end

	if complete and export.documentKind() == "Animation" then
		state.currentProjectSaved = true
	end

	if not options or options.showResults ~= false then
		exportResults.show(results)
	end

	return results
end

local function getProjectId(save)
	local id = save and save:GetAttribute(projectIdAttribute)
	return if typeof(id) == "string" and id ~= "" then id else nil
end

local function getProjectSaveName(savesFolder, currentSave, requestedName)
	local reserved = {}
	for _, save in ipairs(savesFolder:GetChildren()) do
		if save ~= currentSave then
			reserved[save.Name] = true
		end
	end

	if not currentSave and dataModule.isDefaultAnimationName(requestedName) then
		return dataModule.getNextDefaultProjectName(savesFolder)
	end

	if not reserved[requestedName] then
		return requestedName
	end

	local base = requestedName:match("^(.-) %d+$") or requestedName
	local suffix = 1
	for name in pairs(reserved) do
		local prefix, number = name:match("^(.-) (%d+)$")
		if prefix == base then
			suffix = math.max(suffix, tonumber(number) or 1)
		end
	end

	return base .. " " .. tostring(suffix + 1)
end

rawProjectSequence = function(rig, parent)
	local sequence = Instance.new("KeyframeSequence")
	sequence.Name = "Animation"
	local stage = "settings"
	local ok, message = xpcall(function()
		poseSpace.markCanonical(sequence, rig)
		sequence:SetAttribute("EclipseBuild", diagnostics.build())
		sequence.Loop = state.Timeline:IsLooping()
		local raw = state.Timeline:GetState()
		state.Timeline:WriteProjectSettings(sequence)
		sequence:SetAttribute("EclipseRawRecovery", true)
		stage = "animation layers"
		require("layerStorage").write(sequence, rig, raw)
		stage = "keyframes"
		keyframeStorage.write(sequence, rig, raw, true)
		stage = "pivots"
		pivotSpace.write(sequence, rig)
		stage = "master control"
		masterControl.write(sequence, rig)
		stage = "properties"
		propertiesModule.write(sequence, rig, raw)
		stage = "armature animation"
		armatureAnimation.write(sequence, rig, raw)
		stage = "events and faces"
		animationEvents.export(rig, sequence, raw.FPS)
		stage = "subtitles"
		animationEvents.writeSubtitles(sequence)
		require("fxKeys").write(sequence)
		stage = "track organization"
		trackOrganization.writeForRig(sequence, rig)
		sequence.Parent = parent
	end, debug.traceback)
	if not ok then
		sequence:Destroy()
		error('Rig "' .. rig.Name .. '" / ' .. stage .. ": " .. tostring(message), 0)
	end
	return sequence
end

local cameraBakesFolder = "EclipseCameraBakes"
local cameraBakeId = "EclipseCameraBakeId"
local cameraBakeMigrated = "Migrated"
local fovMarker = "EclipseFOVExport"

local function childFolder(parent, name, create)
	for _, child in parent:GetChildren() do
		if child.Name == name and child:IsA("Folder") then
			return child
		end
	end

	if not create then
		return nil
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function cameraBakeOwner(folder)
	local link = folder:FindFirstChild("Camera")
	return if link and link:IsA("ObjectValue") then link.Value else nil
end

local function cameraBakeFolder(rig, create)
	local original = require("rigPreview").original(rig) or rig
	local root = original and require("root").get(cameraBakesFolder, create)
	if not root then
		return nil
	end

	local id = original:GetAttribute(cameraBakeId)
	local trackId = original:GetAttribute("EclipseTrackId")
	local orphan
	for _, folder in root:GetChildren() do
		if not folder:IsA("Folder") then
			continue
		end

		local owner = cameraBakeOwner(folder)
		if owner == original then
			return folder
		end

		local linked = id ~= nil and folder:GetAttribute(cameraBakeId) == id
			or trackId ~= nil and folder:GetAttribute("EclipseTrackId") == trackId
		if linked and not orphan and not (owner and owner:IsDescendantOf(game)) then
			orphan = folder
		end
	end

	if not create then
		return orphan
	end

	local folder = orphan
	if not folder then
		folder = Instance.new("Folder")
		folder:SetAttribute(cameraBakeId, httpService:GenerateGUID(false))
	end

	local link = folder:FindFirstChild("Camera")
	if not (link and link:IsA("ObjectValue")) then
		link = Instance.new("ObjectValue")
		link.Name = "Camera"
		link.Parent = folder
	end

	link.Value = original
	folder.Name = original.Name
	folder:SetAttribute("EclipseTrackId", trackId)
	folder.Parent = root
	original:SetAttribute(cameraBakeId, folder:GetAttribute(cameraBakeId))
	return folder
end

local function legacyCameraBakes(rig)
	local original = require("rigPreview").original(rig) or rig
	local saves = original and original:FindFirstChild("AnimSaves")
	local found = {}
	for _, sequence in saves and saves:GetChildren() or {} do
		if
			sequence:IsA("KeyframeSequence")
			and sequence:GetAttribute("EclipseProjectComponent") == true
		then
			table.insert(found, sequence)
		end
	end

	return found, original
end

local function migrateLegacyCameraBakes(rig)
	local legacy, original = legacyCameraBakes(rig)
	if #legacy == 0 then
		return 0
	end

	local bakes = assert(cameraBakeFolder(rig, true), "Could not create the camera bake storage.")
	local migrated = childFolder(bakes, cameraBakeMigrated, true)
	local fovPart = original:FindFirstChild("FovPart")
	local fovRoot = fovPart and fovPart:FindFirstChild("FieldOfView")
	local fovEntries = if fovRoot
			and fovRoot:IsA("Folder")
			and fovRoot:GetAttribute(fovMarker) == true
		then fovRoot:GetChildren()
		else {}
	for _, sequence in legacy do
		local id = getProjectId(sequence)
		for _, entry in fovEntries do
			local matches = entry.Parent == fovRoot
				and entry:IsA("Folder")
				and entry:GetAttribute(fovMarker) == true
				and (
					if id
						then entry:GetAttribute("ProjectId") == id
						else entry.Name == sequence.Name
				)
			if matches then
				local target = childFolder(migrated, "FieldOfView", true)
				target:SetAttribute(fovMarker, true)
				entry.Parent = target
			end
		end

		sequence.Parent = migrated
	end

	require("history").protectSavedAnimations()
	warn(
		"Eclipse moved "
			.. #legacy
			.. " auto-saved camera copy(s) from "
			.. original:GetFullName()
			.. ".AnimSaves to "
			.. migrated:GetFullName()
			.. " so playtests no longer replicate them. Use Export to place a camera animation in AnimSaves for your game."
	)
	notification.show(
		"CAMERA COPY MOVED",
		"Auto-saved camera copies now live in ServerStorage > Eclipse Animator Saves > "
			.. cameraBakesFolder
			.. " to keep playtests fast. Use Export to put a camera animation in AnimSaves for your game."
	)
	return #legacy
end

local function writeBakedCameraFov(bakes, rig, sequence)
	local ok, err = pcall(function()
		local output = require("fovExport").build(sequence, cameraRig.default(rig))
		local root = childFolder(bakes, "FieldOfView", true)
		root:SetAttribute(fovMarker, true)
		local id = output:GetAttribute("ProjectId")
		for _, child in root:GetChildren() do
			local replaced = if id ~= nil
				then child:GetAttribute("ProjectId") == id
				else child.Name == output.Name
			if replaced then
				child:Destroy()
			end
		end

		output.Parent = root
	end)
	if not ok then
		warn("Camera project saved, but its stored FOV copy failed: " .. tostring(err))
	end
end

local function findProjectAnimation(rig, container, projectId)
	if not projectId or not container then
		return nil
	end

	for _, saved in container:GetChildren() do
		if saved:IsA("KeyframeSequence") and getProjectId(saved) == projectId then
			return saved
		end
	end

	for _, candidate in
		{
			state.exportSequences[rig],
			rig == state.currentRig and state.currentProjectSequence or nil,
		}
	do
		if candidate and candidate:IsA("KeyframeSequence") and candidate.Parent == container then
			local id = getProjectId(candidate)
			if not id or id == projectId then
				return candidate
			end
		end
	end
end

local function authoredCounts(raw, rigs)
	local layers = require("layers")
	local counts = {}
	if raw.AnimationLayers then
		layers.ensure(raw)
		layers.syncProperties(raw)
	end

	for _, rig in rigs do
		local count = 0
		local rows = raw.AnimationLayers and layers.stack(raw, rig) or { { keys = raw.Keyframes } }
		for _, layer in rows do
			for motor, bucket in layer.keys do
				if layers.owner(motor) == rig then
					for _, key in bucket do
						if not key.IsEclipseSynthetic then
							count += 1
						end
					end
				end
			end

			local properties = layer.properties and layer.properties[rig]
			if not raw.AnimationLayers then
				properties = armatureAnimation.propertySnapshot(rig)
			end

			for _, track in properties and properties.tracks or {} do
				count += #track.keys
			end
		end

		counts[rig] = count
	end

	return counts
end

local function presentRigs()
	local rigs = {}
	for _, rig in state.getAllRigs() do
		if rig.Parent then
			table.insert(rigs, rig)
		end
	end

	return rigs
end

local function missingRigEntry(rig)
	for _, record in state.MissingRigEntries or {} do
		if record.holder == rig then
			return record.entry
		end
	end

	local original = require("rigPreview").original(rig) or rig
	local id = original:GetAttribute("EclipseTrackId")
	local save = state.currentProjectSave
	local folder = save and save:FindFirstChild("Rigs")
	for _, entry in folder and folder:GetChildren() or {} do
		local link = entry:FindFirstChild("Rig")
		local linked = link and link:IsA("ObjectValue") and link.Value == original
		if
			entry:FindFirstChild("Animation")
			and (linked or id ~= nil and entry:GetAttribute("RigId") == id)
		then
			return entry
		end
	end

	return nil
end

local function carryMissingRigs(rigsFolder, order)
	local names = {}
	local carried = {}

	local function carry(entry)
		if carried[entry] then
			return
		end

		carried[entry] = true
		entry:Clone().Parent = rigsFolder
		table.insert(names, entry:GetAttribute("RigName") or entry.Name)
	end

	for _, rig in state.getProjectRigs() do
		if rig.Parent then
			continue
		end

		local entry = missingRigEntry(rig)
		if entry and #rig:GetChildren() == 0 and #propertiesModule.list(rig, true, true) == 0 then
			carry(entry)
			continue
		end

		local fresh = entry and entry:Clone() or Instance.new("Folder")
		local ok, err = pcall(function()
			fresh.Name = rig.Name
			local previous = fresh:FindFirstChild("Animation")
			if previous then
				previous:Destroy()
			end
			rawProjectSequence(rig, fresh)
			order += 1
			trackOrganizationStorage.writeRig(fresh, rig, order)
			fresh:SetAttribute(
				"EclipseAuthoredKeyCount",
				authoredCounts(state.Timeline:GetState(), { rig })[rig]
			)
			fresh.Parent = rigsFolder
			table.insert(names, rig.Name)
		end)
		if not ok then
			fresh:Destroy()
			error("Could not save the current keys for deleted rig " .. rig.Name .. ": " .. tostring(err), 0)
		end
	end

	for _, record in state.MissingRigEntries or {} do
		if not record.holder then
			carry(record.entry)
		end
	end

	return names
end

local function protectPreviousSave(previous, candidate)
	local oldRigs = previous:FindFirstChild("Rigs")
	if not oldRigs then
		return
	end

	local current = {}
	for _, entry in candidate.Rigs:GetChildren() do
		local id = entry:GetAttribute("RigId")
		if id then
			current[id] = entry:GetAttribute("EclipseAuthoredKeyCount")
		end
	end

	for _, entry in oldRigs:GetChildren() do
		local before = entry:GetAttribute("EclipseAuthoredKeyCount")
		local after = current[entry:GetAttribute("RigId")]

		if before == nil or (before > 0 and (after == nil or after < before)) then
			previous:SetAttribute("EclipseBackupProtected", true)
			previous:SetAttribute(
				"EclipseBackupReason",
				before == nil and "Legacy recovery revision" or "Before keys or rig were removed"
			)
			return
		end
	end
end

local function trimBackups(backups, projectId)
	local recent = {}
	for _, old in backups:GetChildren() do
		if
			getProjectId(old) == projectId
			and old:GetAttribute("EclipseBackupProtected") ~= true
		then
			table.insert(recent, old)
		end
	end

	table.sort(recent, function(a, b)
		return (a:GetAttribute("EclipseBackupTime") or 0)
			> (b:GetAttribute("EclipseBackupTime") or 0)
	end)
	for i = 4, #recent do
		recent[i]:Destroy()
	end
end

function export.documentKind()
	local openSave = state.currentProjectSave
	if
		openSave
			and (openSave:GetAttribute("EclipseLiveProject") == true or openSave.Parent ~= nil and openSave:GetAttribute(
				"EclipseSave"
			) == true)
		or state.LiveSession and state.LiveSession.isJoined and state.LiveSession.isJoined()
	then
		return "Project"
	end

	local rigs = state.getAllRigs()
	if
		#rigs ~= 1
		or cameraRig.isRig(rigs[1])
		or rigs[1]:IsA("Camera")
		or propertiesModule.propertyOnly(rigs[1])
		or rigs[1]:GetAttribute("EclipseEffectObject") == 1
	then
		return "Project"
	end

	if next(state.extraRigs or {}) then
		return "Project"
	end

	local raw = state.Timeline and state.Timeline:GetState() or {}
	if
		next(raw.ScreenEffects or {})
		or next(raw.GreaseStrokes or {})
		or raw.GreaseDrawings and #raw.GreaseDrawings.layers > 0
	then
		return "Project"
	end

	for _, track in animationEvents.all() do
		if track.Rig == rigs[1] or track.ProjectSubtitles then
			for _, event in track.Events or {} do
				if
					event.Subtitle
					or next(event.Sounds or {})
					or next(event.Emits or {})
					or (event.CodeBegin or "") ~= ""
					or (event.CodeEnd or "") ~= ""
				then
					return "Project"
				end
			end
		end
	end

	if state.Physics and state.Physics.hasProjectData and state.Physics.hasProjectData() then
		return "Project"
	end

	return "Animation"
end

local bakeSignature = "EclipseBakeSignature"
local bakingSave = nil

local function mixHash(hash, value)
	hash = bit32.bxor(hash, value)
	local low = hash % 65536
	local high = (hash - low) / 65536
	return (low * 16777619 + (high * 16777619) % 65536 * 65536) % 4294967296
end

local function hashText(hash, text)
	local length = #text
	local at = 1
	local words = 0
	while at + 31 <= length do
		local a, b, c, d, e, f, g, h = string.unpack("<I4I4I4I4I4I4I4I4", text, at)
		hash = mixHash(mixHash(mixHash(mixHash(hash, a), b), c), d)
		hash = mixHash(mixHash(mixHash(mixHash(hash, e), f), g), h)
		at += 32
		words += 1
		if words % 4096 == 0 then
			checkpoint()
		end
	end

	while at <= length do
		hash = mixHash(hash, string.byte(text, at))
		at += 1
	end

	return mixHash(hash, length)
end

local function signatureText(value)
	local kind = typeof(value)
	if kind == "string" then
		return value
	elseif kind == "number" then
		return string.pack("<d", value)
	elseif kind == "boolean" then
		return value and "T" or "F"
	elseif kind == "Vector3" then
		return string.pack("<ddd", value.X, value.Y, value.Z)
	elseif kind == "CFrame" then
		return string.pack("<dddddddddddd", value:GetComponents())
	elseif kind == "Color3" then
		return string.pack("<ddd", value.R, value.G, value.B)
	elseif kind == "Instance" then
		return value:GetFullName()
	end

	return kind .. ":" .. tostring(value)
end

local function hashInstance(hash, object)
	hash = hashText(hash, object.ClassName .. "\0" .. object.Name)
	if object:IsA("ValueBase") then
		hash = hashText(hash, signatureText(object.Value))
	elseif object:IsA("KeyframeSequence") then
		hash = hashText(hash, signatureText(object.Loop) .. tostring(object.Priority))
	end

	local attributes = object:GetAttributes()
	local names = {}
	for attribute in attributes do
		table.insert(names, attribute)
	end

	table.sort(names)
	for _, attribute in names do
		hash = hashText(hash, attribute .. "\0" .. signatureText(attributes[attribute]))
	end

	return hash
end

local function sequenceSignature(sequence)
	local hash = hashInstance(2166136261, sequence)
	for index, descendant in sequence:GetDescendants() do
		hash = hashInstance(hash, descendant)
		if index % 16 == 0 then
			checkpoint()
		end
	end

	return string.format("%08x", hash)
end

local function isBakedFor(sequence, signature)
	return sequence ~= nil
		and signature ~= nil
		and sequence:GetAttribute(bakeSignature) == signature
		and sequence:GetAttribute("EclipseRawRecovery") ~= true
end

stampBakeSignature = function(rig, committed, previousAnimationId)
	if export.documentKind() ~= "Animation" or getProjectId(committed) then
		return
	end

	local raw = rawProjectSequence(rig)
	raw:SetAttribute("EclipseStandaloneAnimation", true)
	raw:SetAttribute("EclipseHadArmature", armatureImport.find(rig) ~= nil)
	local signature = sequenceSignature(raw)
	raw:Destroy()
	checkpoint()
	committed:SetAttribute("EclipseStandaloneAnimation", true)
	committed:SetAttribute(
		"EclipseAnimationId",
		previousAnimationId or httpService:GenerateGUID(false)
	)
	committed:SetAttribute(
		"EclipseAuthoredKeyCount",
		authoredCounts(state.Timeline:GetState(), { rig })[rig]
	)
	committed:SetAttribute(bakeSignature, signature)
end

local carriedSaveAttributes = {
	"EclipseStandaloneAnimation",
	"EclipseHadArmature",
	"EclipseAnimationId",
	"EclipseAuthoredKeyCount",
}

local function bakeAnimationSave(rig, committed, name, signature)
	local animSaves = committed.Parent
	bakingSave = { rig = rig, sequence = committed }
	notification.show(
		"BAKING ANIMATION",
		name .. " is saved. Building its Roblox animation for " .. rig.Name .. " > AnimSaves..."
	)
	local sequence
	local ok, err = xpcall(function()
		sequence = buildKeyframeSequenceForRig(rig, name, true)
		assert(sequence, "No animation data is available.")
		checkpoint()
		assert(
			rig.Parent and state.currentRig == rig and committed.Parent == animSaves,
			"The animation changed while baking; the editable save is kept."
		)
		sequence.Name = name
		for _, attribute in carriedSaveAttributes do
			sequence:SetAttribute(attribute, committed:GetAttribute(attribute))
		end

		sequence:SetAttribute(bakeSignature, signature)
		local result = batch.commit(committed, sequence, animSaves)
		sequence = nil
		result.Name = name
	end, debug.traceback)
	bakingSave = nil
	if not ok then
		if sequence then
			sequence:Destroy()
		end

		warn(err)
		notification.show(
			"SAVED, BAKE NEEDS ATTENTION",
			name
				.. " keeps its editable keys; the Roblox animation bake did not finish. See Output."
		)
		return false
	end

	return true
end

local function saveAnimationUnlocked(rawOnly, saveAsName)
	project.finalizeCurrentManipulation()
	local rig = assert(state.currentRig, "No animation is open.")
	assert(rig.Parent, "The rig is missing; previous saves have been retained.")
	local animSaves = assert(dataModule.ensureAnimSaves(rig), "Could not create AnimSaves.")
	local previous = not saveAsName and (state.exportSequences[rig] or state.currentProjectSequence)
		or nil

	if previous and (previous.Parent ~= animSaves or getProjectId(previous)) then
		previous = nil
	end

	local requested = dataModule.sanitizeExportName(saveAsName or project.getProjectExportName())
	local name = animationSaveName(previous, animSaves, requested)
	local sequence, backup
	local signature, bakePlanned
	local ok, result = xpcall(function()
		local nativeRig = false
		for _, item in rigTraversal.rigDescendants(rig) do
			if item:IsA("Bone") or item:IsA("Motor6D") and item.Part0 and item.Part1 then
				nativeRig = true
				break
			end
		end

		sequence = rawProjectSequence(rig)
		assert(sequence, "No animation data is available.")
		sequence:SetAttribute("EclipseStandaloneAnimation", true)
		sequence:SetAttribute("EclipseHadArmature", armatureImport.find(rig) ~= nil)
		if not rawOnly and nativeRig then
			signature = sequenceSignature(sequence)
			if isBakedFor(previous, signature) then
				sequence:Destroy()
				sequence = nil
				checkpoint()
				assert(
					rig.Parent and state.currentRig == rig and export.documentKind() == "Animation",
					"The animation changed while saving; previous save retained."
				)
				previous.Name = name
				return previous
			end

			bakePlanned = true
		end

		if not nativeRig and not rawOnly then
			sequence:SetAttribute("EclipseRawRecovery", nil)
			poseSpace.markCanonical(sequence, rig)
		end

		sequence.Name = name
		local id = previous and previous:GetAttribute("EclipseAnimationId")
			or httpService:GenerateGUID(false)
		sequence:SetAttribute("EclipseAnimationId", id)
		sequence:SetAttribute(
			"EclipseAuthoredKeyCount",
			authoredCounts(state.Timeline:GetState(), { rig })[rig]
		)
		checkpoint()
		assert(
			rig.Parent and state.currentRig == rig and export.documentKind() == "Animation",
			"The animation changed while saving; previous save retained."
		)
		if previous then
			backup = previous:Clone()
			backup:SetAttribute("EclipseBackupTime", DateTime.now().UnixTimestampMillis)
			backup:SetAttribute("EclipseAnimationId", id)
			local before = previous:GetAttribute("EclipseAuthoredKeyCount")
			if before == nil or before > sequence:GetAttribute("EclipseAuthoredKeyCount") then
				backup:SetAttribute("EclipseBackupProtected", true)
			end

			backup.Parent = require("root").get("EclipseAnimator_Backups", true)
		end

		saveStep("Committing the animation")
		local committed = batch.commit(previous, sequence, animSaves, nil, true)
		sequence = nil
		committed.Name = name
		return committed
	end, debug.traceback)
	if not ok then
		if sequence then
			sequence:Destroy()
		end

		if backup then
			backup:Destroy()
		end

		warn(result)
		if not rawOnly then
			return saveAnimationUnlocked(true, saveAsName)
		end

		saveFailure(result)
		return nil
	end

	if saveProgress then
		saveProgress.committed = result
	end
	notification.clearCategory("saveFailure")
	saveStep("Updating the saved animation")
	state.currentProjectSave = nil
	state.currentProjectSequence = result
	state.exportSequences[rig] = result
	state.currentProjectSaved = true
	markRenameApplied(result)
	require("history").protectSavedAnimations()
	if backup then
		local recent = {}
		for _, item in backup.Parent:GetChildren() do
			if
				item:IsA("KeyframeSequence")
				and item:GetAttribute("EclipseAnimationId") == result:GetAttribute(
					"EclipseAnimationId"
				)
				and item:GetAttribute("EclipseBackupProtected") ~= true
			then
				table.insert(recent, item)
			end
		end

		table.sort(recent, function(a, b)
			return (a:GetAttribute("EclipseBackupTime") or 0)
				> (b:GetAttribute("EclipseBackupTime") or 0)
		end)
		for i = 4, #recent do
			recent[i]:Destroy()
		end
	end

	animationEvents.saved({ rig }, { [rig] = result }, result:FindFirstChild("EclipseSubtitles"))
	project.setProjectName(result.Name)
	populateProjectsList()
	notification.show(
		"ANIMATION SAVED",
		result.Name
			.. " saved to "
			.. rig.Name
			.. " > AnimSaves."
			.. (rawOnly and " Editable keys were preserved; native export needs attention." or "")
			.. " Save your Studio place to keep this after closing Studio.",
		nil,
		not rawOnly and "saveSuccess" or nil
	)
	if bakePlanned then
		bakeAnimationSave(rig, result, name, signature)
	end

	return result
end

local rigsChangedValue = "The timeline rigs changed while saving"
local autoSaving = false

local function bakeCameraCopy(camera, projectId, previousId, projectName, saveAsName)
	local rig = camera.rig
	local bakes = cameraBakeFolder(rig, false)
	local previousCopy = if saveAsName then nil else findProjectAnimation(rig, bakes, previousId)
	if previousCopy and isBakedFor(previousCopy, camera.signature) then
		previousCopy:SetAttribute(projectIdAttribute, projectId)
		state.exportSequences[rig] = previousCopy
		return false
	end

	local evaluated = assert(
		buildKeyframeSequenceForRig(rig, "Animation", true, nil, true),
		"Camera export is empty"
	)
	checkpoint()
	local copy = cameraRig.nativeCopy(
		evaluated,
		rig,
		state.Timeline:GetState().DefaultPose,
		checkpoint,
		true
	)
	copy:SetAttribute(projectIdAttribute, projectId)
	copy:SetAttribute("EclipseProjectComponent", true)
	copy:SetAttribute(bakeSignature, camera.signature)
	local legacyName
	if not saveAsName and not previousCopy and previousId then
		for _, legacy in legacyCameraBakes(rig) do
			if getProjectId(legacy) == previousId then
				legacyName = legacy.Name
				break
			end
		end
	end

	copy.Name = previousCopy and previousCopy.Name
		or legacyName
		or (
			if dataModule.isDefaultProjectName(projectName)
				then dataModule.getNextDefaultExportName(bakes)
				else dataModule.getUniqueExportName(bakes, projectName)
		)
	checkpoint()
	migrateLegacyCameraBakes(rig)
	bakes = cameraBakeFolder(rig, true)
	assert(bakes, "Cannot create camera bake storage for " .. rig.Name)
	local replaced = {}
	for _, sequence in ipairs(bakes:GetChildren()) do
		if
			sequence:IsA("KeyframeSequence")
			and (sequence == previousCopy or previousId and getProjectId(sequence) == previousId)
		then
			table.insert(replaced, sequence)
		end
	end

	copy.Parent = bakes
	state.exportSequences[rig] = copy
	if previousCopy and state.currentProjectSequence == previousCopy then
		state.currentProjectSequence = copy
	end

	for _, sequence in ipairs(replaced) do
		sequence:Destroy()
		checkpoint()
	end

	writeBakedCameraFov(bakes, rig, copy)
	return true
end

local function bakeCameraCopies(cameras, projectId, previousId, projectName, saveAsName)
	local failed = {}
	for _, camera in cameras do
		bakingSave = { rig = camera.rig }
		local ok, err = xpcall(
			bakeCameraCopy,
			debug.traceback,
			camera,
			projectId,
			previousId,
			projectName,
			saveAsName
		)
		bakingSave = nil
		if not ok then
			warn(err)
			table.insert(failed, camera.rig.Name)
		end
	end

	if #failed > 0 then
		notification.show(
			"CAMERA COPY NEEDS ATTENTION",
			"The project is saved, but the camera copy for "
				.. table.concat(failed, ", ")
				.. " could not be updated. See Output."
		)
	end
end

local function saveProjectUnlocked(rawOnly, saveAsName, forceProject)
	local recoveredFrom = state.ProjectLoadFailure == state.currentProjectSave
			and state.ProjectLoadFailure
		or nil
	if recoveredFrom then
		saveAsName = saveAsName or project.getProjectExportName() .. " (recovered)"
		forceProject = true
	end
	if not forceProject and export.documentKind() == "Animation" then
		return saveAnimationUnlocked(rawOnly, saveAsName)
	end

	project.finalizeCurrentManipulation()
	local savesFolder = getSavesFolder(true)
	local rigs = presentRigs()
	local carriedNames = {}
	local backups

	local function checkRigs()
		local current = presentRigs()
		assert(#current == #rigs, rigsChangedValue)
		for i, rig in rigs do
			assert(rig.Parent and current[i] == rig, rigsChangedValue)
		end
	end

	local currentSave = if saveAsName then nil else state.currentProjectSave
	if currentSave and currentSave.Parent ~= savesFolder then
		local identity = getProjectId(currentSave)
		if identity then
			for _, candidate in savesFolder:GetChildren() do
				if
					candidate:GetAttribute("EclipseSave") == true
					and getProjectId(candidate) == identity
				then
					currentSave = candidate
					break
				end
			end
		end
	end

	if
		currentSave
		and (currentSave.Parent ~= savesFolder or currentSave:GetAttribute("EclipseSave") ~= true)
	then
		currentSave = nil
	end

	local previousId = getProjectId(currentSave)
	local projectId = previousId or httpService:GenerateGUID(false)
	local projectName = getProjectSaveName(
		savesFolder,
		currentSave,
		dataModule.sanitizeExportName(saveAsName or project.getProjectExportName())
	)
	local save = Instance.new("Folder")
	save.Name = projectName
	local cameras = {}
	local savedSequences = {}
	local openedSequence
	local ok, message = xpcall(function()
		checkRigs()
		saveStep("Writing project settings")
		local counts = authoredCounts(state.Timeline:GetState(), rigs)
		save:SetAttribute("EclipseSave", true)
		if
			forceProject
			or currentSave and currentSave:GetAttribute("EclipseLiveProject") == true
		then
			save:SetAttribute("EclipseLiveProject", true)
		end

		save:SetAttribute("EclipseCompleteSave", rawOnly ~= true)
		save:SetAttribute(projectIdAttribute, projectId)
		state.Timeline:WriteProjectSettings(save)
		save:SetAttribute("Loop", state.Timeline:IsLooping())
		trackOrganization.write(save, rigs)
		animationEvents.writeSubtitles(save)
		require("fxKeys").write(save)
		if state.GreasePencil then
			state.GreasePencil.write(save)
		end

		if state.ScreenEffects then
			state.ScreenEffects.write(save)
		end

		if state.Physics then
			state.Physics.write(save)
		end

		local rigsFolder = Instance.new("Folder")
		rigsFolder.Name = "Rigs"
		rigsFolder.Parent = save
		for rigIndex, rig in ipairs(rigs) do
			saveStep('Writing rig "' .. rig.Name .. '"')
			local sequence = rawProjectSequence(rig)
			if sequence then
				if rawOnly ~= true and not autoSaving and cameraRig.isRig(rig) then
					table.insert(cameras, { rig = rig, signature = sequenceSignature(sequence) })
				end

				sequence.Parent = rigsFolder
				sequence:SetAttribute(projectIdAttribute, projectId)
				sequence:SetAttribute("EclipseProjectComponent", true)
				local armSource = armatureImport.find(rig)
				sequence:SetAttribute("EclipseHadArmature", armSource ~= nil)
				local entry = Instance.new("Folder")
				entry.Name = rig.Name
				entry.Parent = rigsFolder
				sequence.Parent = entry
				savedSequences[rig] = sequence
				if rig == state.currentRig then
					openedSequence = sequence
				end

				trackOrganizationStorage.writeRig(entry, rig, rigIndex)
				entry:SetAttribute("EclipseAuthoredKeyCount", counts[rig])
				if armSource then
					local armCopy = armSource:Clone()
					armCopy.Name = "Armature"
					armCopy.Parent = entry
				end

				checkpoint()
			end
		end

		saveStep("Preserving missing rig tracks")
		carriedNames = carryMissingRigs(rigsFolder, #rigs)
		saveStep("Preparing the previous-save backup")
		if currentSave then
			backups = assert(require("root").get("EclipseAnimator_Backups", true), "Backup folder is unavailable")
			protectPreviousSave(currentSave, save)
		end
		checkRigs()
		saveStep("Committing the project")
		save.Parent = savesFolder
		if currentSave then
			currentSave:SetAttribute("EclipseBackupTime", DateTime.now().UnixTimestampMillis)
			currentSave.Parent = backups
		end
	end, debug.traceback)

	if not ok then
		save:Destroy()
		local rigsChanged = string.find(tostring(message), rigsChangedValue, 1, true) ~= nil
		if rigsChanged and autoSaving then
			return nil
		end

		warn(message)
		if rawOnly ~= true and not rigsChanged then
			return saveProjectUnlocked(true, saveAsName, forceProject)
		end

		saveFailure(message)
		return
	end

	if saveProgress then
		saveProgress.committed = save
	end
	state.currentProjectSave = save
	state.ProjectLoadFailure = nil
	state.currentProjectSaved = true
	notification.clearCategory("saveFailure")
	if saveAsName and openedSequence then
		state.currentProjectSequence = openedSequence
	end

	saveStep("Updating backup history")
	if currentSave then
		trimBackups(backups, projectId)
		checkpoint()
	end

	saveStep("Refreshing saved events and the timeline")
	animationEvents.saved(rigs, savedSequences, save:FindFirstChild("EclipseSubtitles"))
	if state.Timeline.RegroupKeyframes then
		local regrouped, err = pcall(state.Timeline.RegroupKeyframes, state.Timeline)
		if not regrouped then
			warn(err)
		end

		checkpoint()
	end

	saveStep("Refreshing the project list")
	project.setProjectName(projectName)
	for _, rig in state.getAllRigs() do
		local source = require("rigPreview").original(rig)
		if source and source:IsDescendantOf(workspace) then
			cameraRig.organize(source, projectName)
		end
	end

	populateProjectsList()
	checkpoint()
	notification.show(
		recoveredFrom and "RECOVERED COPY SAVED" or "PROJECT SAVED",
		projectName
			.. " saved to ServerStorage > Eclipse Animator Saves > "
			.. savesFolderName
			.. (rawOnly == true and ". Editable keys preserved; animation export needs attention." or ".")
			.. (recoveredFrom and " The original project is untouched. This copy contains the currently loaded animation; check the original for anything that failed to open." or "")
			.. (#carriedNames > 0 and " Missing rigs kept with their saved keys: " .. table.concat(
				carriedNames,
				", "
			) .. "." or "")
			.. " Save your Studio place to keep this after closing Studio.",
		nil,
		not rawOnly and not recoveredFrom and #carriedNames == 0 and "saveSuccess" or nil
	)
	if #cameras > 0 then
		bakeCameraCopies(cameras, projectId, previousId, projectName, saveAsName)
	end

	return save
end

local function saveProject(rawOnly, saveAsName, forceProject)
	local deadline = os.clock() + 10
	while
		coroutine.isyieldable()
		and os.clock() < deadline
		and (
			require("workBudget").busy()
			or state.LoadingProject and state.ProjectLoadThread ~= coroutine.running()
		)
	do
		task.wait()
	end

	if
		projectWorkActive()
		or state.LoadingProject
		or not state.Timeline
		or state.Timeline:IsExportLocked()
	then
		if bakingSave then
			notification.show(
				"STILL BAKING",
				"Your last save is complete; its Roblox animation for "
					.. bakingSave.rig.Name
					.. " is still baking. Wait for it to finish, then save again."
			)
		else
			notification.show(
				"NOT SAVED",
				"Eclipse is still loading or saving. Wait a moment, then save again."
			)
		end

		return nil
	end

	saveProgress = { stage = "Preparing the animation" }
	local ok, result = xpcall(function()
		return runProjectWork(function()
			return saveProjectUnlocked(rawOnly, saveAsName, forceProject)
		end)
	end, debug.traceback)
	if not ok then
		saveFailure(result)
	end
	local committed = saveProgress.committed
	saveProgress = nil
	return if ok then result else nil, committed
end

function export.saveLiveProject(rawOnly)
	return saveProject(rawOnly, nil, true)
end

local savingAndClosing = false

local function saveAndCloseProject()
	if savingAndClosing or not ui.isAnimatorActive() or not state.Timeline then
		return false
	end

	if state.Timeline:IsExportLocked() then
		return false
	end

	savingAndClosing = true
	local ok, save = pcall(saveProject)
	savingAndClosing = false
	if not ok then
		warn(save)
		saveFailure(save)
		return false
	end

	if
		not save
		or (state.currentProjectSave ~= save and state.currentProjectSequence ~= save)
		or not state.currentProjectSaved
	then
		return false
	end

	project.clearCurrentRig(true)
	return true
end

local function resolveSaveName(name)
	if export.documentKind() == "Animation" then
		local folder = state.currentRig and state.currentRig:FindFirstChild("AnimSaves")
		local clean = dataModule.sanitizeExportName(name)
		return folder and dataModule.getUniqueExportName(folder, clean) or clean
	end

	local folder = getSavesFolder(false)
	local clean = dataModule.sanitizeExportName(name)
	return if folder then getProjectSaveName(folder, nil, clean) else clean
end

local function saveProjectAs(name)
	if not ui.isAnimatorActive() or not state.Timeline then
		return nil
	end

	if state.Timeline:IsExportLocked() then
		return nil
	end

	if state.LiveSession and state.LiveSession.isJoined() then
		notification.show(
			"LIVE",
			"Leave Live before saving a copy. Everyone in the room is editing this file."
		)
		return nil
	end

	local restoreDocument = animationEvents.forkDocument()
	local ok, save, committed = pcall(saveProject, nil, name)
	if
		ok
		and save
		and (state.currentProjectSave == save or state.currentProjectSequence == save)
	then
		return save
	end

	if not committed then
		restoreDocument()
	end
	if not ok then
		warn(save)
		saveFailure(save)
	end

	return nil
end

local function missingRigDescription(entry)
	local name = entry:GetAttribute("RigName")
	if type(name) ~= "string" or name == "" then
		name = entry.Name
	end

	local description = name
	local path = entry:GetAttribute("RigGamePath") or entry:GetAttribute("RigPath")
	if type(path) == "string" then
		local ok, segments = pcall(httpService.JSONDecode, httpService, path)
		if ok and type(segments) == "table" then
			local names = {}
			if not entry:GetAttribute("RigGamePath") then
				table.insert(names, "Workspace")
			end

			for _, segment in ipairs(segments) do
				if type(segment) ~= "table" or type(segment.name) ~= "string" then
					table.clear(names)
					break
				end

				table.insert(names, segment.name)
			end

			if #names > 0 then
				description ..= " (" .. table.concat(names, " > ") .. ")"
			end
		end
	end

	return name, description
end

local function showMissingRigs(save, entries)
	local labels, details = {}, {}
	for _, entry in ipairs(entries) do
		local name, description = missingRigDescription(entry)
		if #labels < 4 then
			table.insert(labels, (name:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")))
		end

		table.insert(details, description)
	end

	local message = "Couldn't match these saved rigs:\n" .. table.concat(labels, "\n")
	if #entries > #labels then
		message ..= "\n+ " .. (#entries - #labels) .. " more (see Output)"
	end

	message ..= "\nEverything else is open. Their saved keys are kept and saved with the project; add the original rigs, then reopen. Saved locations are in Output."
	warn("Eclipse: unmatched rigs in " .. save.Name .. ":\n" .. table.concat(details, "\n"))
	notification.show("MISSING RIGS", message)
end

local function fallbackProjectSave(save)
	for _, candidate in require("keyframeStorage").fallbackSaves(save) do
		local rigs = candidate.save:FindFirstChild("Rigs")
		for _, entry in rigs and rigs:GetChildren() or {} do
			local sequence = entry:FindFirstChild("Animation")
			if sequence and sequence:IsA("KeyframeSequence") then
				return candidate.save, candidate.label
			end
		end
	end

	return nil
end

local function openProjectSaveUnlocked(save, original)
	state.ProjectVisualIssues = {}
	if not save or not save.Parent then
		return
	end

	local rigsFolder = save:FindFirstChild("Rigs")
	if not rigsFolder and not original then
		local fallback, label = fallbackProjectSave(save)
		if fallback then
			warn(
				"[Eclipse] " .. save.Name
					.. " is missing its rig data; opening "
					.. label
					.. " instead. The original save is unchanged."
			)
			local result = table.pack(openProjectSaveUnlocked(fallback, save))
			if state.currentProjectSave == fallback then
				state.currentProjectSave = save
				state.ProjectLoadFailure = save
				state.ProjectLoadError = "missing rig data"
				state.currentProjectSaved = false
			end

			project.setProjectName(save.Name)
			notification.show(
				"OPENED A PREVIOUS VERSION",
				save.Name
					.. " is missing its rig data, so "
					.. label
					.. " was opened instead. The original save is unchanged; saving creates a separate recovered copy."
			)
			return table.unpack(result, 1, result.n)
		end
	end

	if not rigsFolder then
		error("This save is missing its rig data. Try a backup of the project.", 0)
	end
	local inert = {}
	for _, entry in rigsFolder:GetChildren() do
		local sequence = entry:FindFirstChild("Animation")
		if not sequence or not sequence:IsA("KeyframeSequence") then
			warn(
				"[Eclipse] " .. save.Name
					.. ": the saved entry "
					.. entry.Name
					.. " has no readable animation. It is kept unchanged in the project."
			)
			table.insert(inert, entry)
		end
	end

	local function keepInert()
		local records = state.MissingRigEntries or {}
		state.MissingRigEntries = records
		for _, entry in inert do
			table.insert(records, { entry = entry:Clone(), holder = nil })
		end
	end

	local function notifyInert()
		if #inert > 0 then
			notification.show(
				"OPENED WITH UNMATCHED RIGS",
				#inert
					.. (#inert == 1 and " saved rig couldn't be opened; its" or " saved rigs couldn't be opened; their")
					.. " data is kept unchanged and saved with the project. Everything else is open. Details are in Output."
			)
		end
	end

	if #rigsFolder:GetChildren() == #inert then
		project.openEmptyProject(save)
		keepInert()
		if state.GreasePencil then
			state.GreasePencil.load(save)
		end

		if state.ScreenEffects then
			state.ScreenEffects.load(save)
		end

		if state.Physics then
			state.Physics.load(save)
		end

		trackOrganization.read(save, {})
		state.ProjectLoadFailure = nil
		state.currentProjectSaved = true
		notifyInert()
		return
	end

	local firstRig, firstSequence = nil, nil
	local others = {}
	if state.ScreenEffects then
		state.ScreenEffects.restoreObjects(save)
	end

	local resolvedRigs = trackOrganizationStorage.resolveRigs(rigsFolder)
	local missing = {}
	for _, resolved in ipairs(resolvedRigs) do
		local sequence = resolved.entry:FindFirstChild("Animation")
		if
			sequence
			and sequence:IsA("KeyframeSequence")
			and (not resolved.rig or not resolved.rig.Parent)
		then
			table.insert(missing, resolved.entry)
		end
	end

	local function keepMissing(holders)
		local records = {}
		for _, entry in missing do
			local holder = holders and Instance.new("Model") or nil
			if holder then
				holder.Name = entry:GetAttribute("RigName") or entry.Name
				holder.Archivable = false
				local id = entry:GetAttribute("RigId")
				if typeof(id) == "string" then
					holder:SetAttribute("EclipseTrackId", id)
				end

				table.insert(state.extraRigs, holder)
			end

			table.insert(records, { entry = entry:Clone(), holder = holder })
		end

		state.MissingRigEntries = records
		if holders then
			project.refreshTimelineAfterStructureChange()
		end
	end

	for _, resolved in ipairs(resolvedRigs) do
		local entry = resolved.entry
		local sequence = entry:FindFirstChild("Animation")
		local rig = resolved.rig
		if rig and rig.Parent and sequence and sequence:IsA("KeyframeSequence") then
			if not firstRig then
				firstRig, firstSequence = rig, sequence
			else
				table.insert(others, { rig = rig, sequence = sequence })
			end
		end
	end

	if not firstRig and #missing > 0 then
		project.openEmptyProject(save)
		keepMissing(false)
		keepInert()
		if state.GreasePencil then
			state.GreasePencil.load(save)
		end

		if state.ScreenEffects then
			state.ScreenEffects.load(save)
		end

		if state.Physics then
			state.Physics.load(save)
		end

		trackOrganization.read(save, {})
		state.ProjectLoadFailure = nil
		state.currentProjectSaved = true
		showMissingRigs(save, missing)
		notifyInert()
		return
	end

	if not firstRig then
		notification.show(
			"PROJECT NEEDS ATTENTION",
			"This save has no usable rig animations. Try a backup of the project."
		)
		return
	end

	local unreadable = {}
	local opened = false
	local firstError
	local candidates = { { rig = firstRig, sequence = firstSequence } }
	for _, info in ipairs(others) do
		table.insert(candidates, info)
	end

	local index = 0
	while index < #candidates do
		index += 1
		local candidate = candidates[index]
		local ok, result, problem = pcall(
			project.openProjectFromKeyframeSequence,
			candidate.rig,
			candidate.sequence,
			save,
			{ Quiet = true }
		)
		if ok and result ~= false then
			opened = true
			break
		end

		local message = tostring(ok and problem or result)
		firstError = firstError or message
		warn(
			"[Eclipse] Could not read the saved animation of "
				.. candidate.rig.Name
				.. "; it is kept unchanged in the project: "
				.. message
		)
		table.insert(inert, candidate.sequence.Parent)
		table.insert(unreadable, candidate.rig.Name)
		if state.ProjectWorkStep then
			state.ProjectWorkStep()
		end
	end

	if not opened then
		error(
			"None of the saved rigs could be read ("
				.. tostring(firstError)
				.. "). The save is unchanged; try a backup of the project.",
			0
		)
	end

	others = {}
	for later = index + 1, #candidates do
		table.insert(others, candidates[later])
	end

	project.setProjectName(save.Name)
	if typeof(save:GetAttribute("Loop")) == "boolean" then
		state.Timeline:SetLooping(save:GetAttribute("Loop"))
	end

	project.batchStructure(function()
		for _, info in ipairs(others) do
			if state.ProjectWorkStep then
				state.ProjectWorkStep()
			end

			project.activateObjectMotorsFromSequence(info.rig, info.sequence)
			if info.sequence:GetAttribute("EclipseHadArmature") then
				local backup = info.sequence.Parent
					and info.sequence.Parent:FindFirstChild("Armature")
				pcall(armatureImport.restore, info.rig, backup)
			end

			local added, addError = pcall(
				project.addRigToTimeline,
				info.rig,
				{ Loading = true, AllowDuplicateName = true, ProjectSequence = info.sequence }
			)
			if not added or addError ~= true then
				warn(
					"[Eclipse] Could not add the saved rig "
						.. info.rig.Name
						.. " to the timeline; its saved animation is kept unchanged in the project: "
						.. tostring(addError)
				)
				table.insert(inert, info.sequence.Parent)
				continue
			end

			if table.find(state.extraRigs, info.rig) then
				local imported, importError =
					pcall(project.importKeyframesFromSequence, info.rig, info.sequence)
				if not imported then
					warn(
						"[Eclipse] Could not read the saved animation of "
							.. info.rig.Name
							.. "; it is kept unchanged in the project: "
							.. tostring(importError)
					)
					pcall(project.removeRigFromTimeline, info.rig, { Loading = true })
					table.insert(inert, info.sequence.Parent)
					table.insert(unreadable, info.rig.Name)
				end
			end
		end

		if #missing > 0 then
			keepMissing(true)
		end

		keepInert()

		trackOrganization.read(save, state.getAllRigs())
	end)
	if state.GreasePencil then
		state.GreasePencil.load(save)
	end

	if state.ScreenEffects then
		state.ScreenEffects.load(save)
	end

	if state.Physics then
		state.Physics.load(save)
	end

	for _, rig in state.getAllRigs() do
		if cameraRig.isRig(rig) then
			local migrated, err = pcall(migrateLegacyCameraBakes, rig)
			if not migrated then
				warn(
					"Eclipse could not move the auto-saved camera copy for "
						.. rig.Name
						.. ": "
						.. tostring(err)
				)
			end
		end
	end

	state.currentProjectSaved = not animationEvents.hasRecovered()
	state.ProjectLoadFailure = nil
	if #missing > 0 then
		showMissingRigs(save, missing)
	end

	notifyInert()
	project.notifyUnmatched("project")
	project.notifyLoadIssues("project")
end

local function recentProjectKey()
	return "EclipseRecentlyOpened_" .. tostring(game.PlaceId)
end

local recentSession = {}
local function recentProjectIds()
	local ok, saved = pcall(dataModule.getSetting, recentProjectKey())
	if ok and type(saved) == "table" then
		local list = table.clone(recentSession)
		for _, id in saved do
			if not table.find(list, id) then
				table.insert(list, id)
			end
		end
		return list
	end
	return table.clone(recentSession)
end

local function rememberOpened(save)
	local id = getProjectId(save) or save.Name
	local function moveFirst(saved)
		local list = if type(saved) == "table" then table.clone(saved) else {}
		local index = table.find(list, id)
		if index then
			table.remove(list, index)
		end
		table.insert(list, 1, id)
		list[129] = nil
		return list
	end
	recentSession = moveFirst(recentSession)
	local ok, issue = pcall(dataModule.updateSetting, recentProjectKey(), moveFirst)
	if not ok then
		warn("Could not save recently opened projects: " .. tostring(issue))
	end
end

local function openProjectSave(save)
	require("workBudget").settle()
	if state.LoadingProject then
		notification.show(
			"NOT OPENED",
			"Eclipse is still loading or saving. Wait a moment, then open the project again."
		)
		return
	end

	local beforeLoading, beforeThread, beforeStep =
		state.LoadingProject, state.ProjectLoadThread, state.ProjectWorkStep
	state.LoadingProject = true
	state.ProjectLoadThread = coroutine.running()
	local slice = os.clock()
	state.ProjectWorkStep = function()
		if os.clock() - slice >= 0.008 then
			task.wait()
			slice = os.clock()
		end
	end

	local result = table.pack(xpcall(function()
		return project.withLoadVisuals(openProjectSaveUnlocked, save)
	end, debug.traceback))
	state.LoadingProject, state.ProjectLoadThread, state.ProjectWorkStep =
		beforeLoading, beforeThread, beforeStep
	if result[1] and result[2] ~= false then
		if state.currentProjectSave == save and not state.ProjectLoadFailure then
			rememberOpened(save)
			populateProjectsList()
		end
		project.notifyLoadVisuals()
	end
	if not result[1] then
		if state.currentProjectSave == save then
			state.ProjectLoadFailure = save
			state.ProjectLoadError = tostring(result[2])
			state.currentProjectSaved = false
		end

		warn(
			"[Eclipse] Could not reopen "
				.. tostring(save and save.Name)
				.. ": "
				.. tostring(result[2])
		)
		notification.show(
			"COULDN'T OPEN PROJECT",
			tostring(save and save.Name)
				.. ": "
				.. (tostring(result[2]):gsub("^.-:%d+: ", ""):gsub("\n.*", ""))
				.. " The original save is unchanged. Save will create a separate recovered copy of the loaded animation."
		)
		return false
	end

	return table.unpack(result, 2, result.n)
end

local projectButtons = {}
local projectListConnections = {}
local projectListPermanent = {}
local projectListPending, projectListDestroyed = false, false

local function queueProjectsList()
	if projectListPending or projectListDestroyed then
		return
	end

	projectListPending = true
	task.defer(function()
		projectListPending = false
		if not projectListDestroyed then
			populateProjectsList()
		end
	end)
end

local function disconnectProjectWatchers()
	for _, connection in projectListConnections do
		connection:Disconnect()
	end

	table.clear(projectListConnections)
end

local function watchProjectFolder(folder)
	if not folder then
		return
	end

	for _, signal in { folder.ChildAdded, folder.ChildRemoved } do
		table.insert(projectListConnections, signal:Connect(queueProjectsList))
	end
end

populateProjectsList = function()
	if projectListDestroyed then
		return
	end

	local mainFrame = ui.MainFrame
	if not mainFrame then
		return
	end

	local leftPanel = mainFrame:FindFirstChild("Left")
	local scroll = leftPanel and leftPanel:FindFirstChild("ScrollingFrame")
	local template = scroll and scroll:FindFirstChild("Template")
	if not scroll or not template then
		return
	end

	template.Visible = false

	for _, btn in ipairs(projectButtons) do
		pcall(function()
			btn:Destroy()
		end)
	end

	table.clear(projectButtons)

	local savesFolder = getSavesFolder(false)
	disconnectProjectWatchers()
	local root = serverStorage:FindFirstChild("Eclipse Animator Saves")
	watchProjectFolder(root)
	watchProjectFolder(savesFolder)
	if not savesFolder then
		return
	end

	local order = recentProjectIds()
	local children = savesFolder:GetChildren()
	table.sort(children, function(a, b)
		local x = table.find(order, getProjectId(a) or a.Name) or math.huge
		local y = table.find(order, getProjectId(b) or b.Name) or math.huge
		if x ~= y then return x < y end
		return a.Name < b.Name
	end)
	local layout = scroll:FindFirstChildOfClass("UIListLayout")
	if layout then layout.SortOrder = Enum.SortOrder.LayoutOrder end
	for index, save in ipairs(children) do
		if save:IsA("Folder") then
			table.insert(
				projectListConnections,
				save:GetPropertyChangedSignal("Name"):Connect(queueProjectsList)
			)
			table.insert(
				projectListConnections,
				save:GetAttributeChangedSignal("EclipseSave"):Connect(queueProjectsList)
			)
		end

		if save:IsA("Folder") and save:GetAttribute("EclipseSave") == true then
			local btn = template:Clone()
			btn.Name = save.Name
			btn.LayoutOrder = index
			btn.Visible = true
			local title = btn:FindFirstChild("Title")
			if title then
				title.Text = save.Name
				title.Size = UDim2.new(1, -34, title.Size.Y.Scale, title.Size.Y.Offset)
			end

			btn.MouseButton1Click:Connect(function()
				openProjectSave(save)
			end)
			btn.Parent = scroll
			require("AnimationList").attachDelete(btn, function()
				return save
			end)
			table.insert(projectButtons, btn)
		end
	end
end

local projectsListInitialized = false

local function initProjectsList()
	if projectsListInitialized then
		return
	end

	projectsListInitialized = true

	local function connect(signal, callback)
		table.insert(projectListPermanent, signal:Connect(callback))
	end

	if ui.PrimaryFrame then
		connect(ui.PrimaryFrame:GetPropertyChangedSignal("Visible"), function()
			if ui.PrimaryFrame.Visible then
				queueProjectsList()
			end
		end)
	end

	if ui.EclipseGUI then
		connect(ui.EclipseGUI:GetPropertyChangedSignal("Enabled"), function()
			if ui.EclipseGUI.Enabled then
				queueProjectsList()
			end
		end)
		connect(ui.EclipseGUI.Destroying, function()
			projectListDestroyed = true
			disconnectProjectWatchers()
			for _, connection in projectListPermanent do
				connection:Disconnect()
			end

			table.clear(projectListPermanent)
		end)
	end

	local function rootChanged(child)
		if child.Name == "Eclipse Animator Saves" or child.Name == savesFolderName then
			queueProjectsList()
		end
	end

	connect(serverStorage.ChildAdded, rootChanged)
	connect(serverStorage.ChildRemoved, rootChanged)
	populateProjectsList()
end

local function onLinkedProjectOpened(rig, keyframeSequence)
	if keyframeSequence.Parent == rig:FindFirstChild("AnimSaves") then
		return
	end

	if
		state.currentRig ~= rig
		or state.currentProjectSequence ~= keyframeSequence
		or state.currentProjectSave
	then
		return
	end

	local projectId = getProjectId(keyframeSequence)
	local savesFolder = getSavesFolder(false)
	if not projectId or not savesFolder then
		return
	end

	local save
	for _, candidate in ipairs(savesFolder:GetChildren()) do
		if
			candidate:IsA("Folder")
			and candidate:GetAttribute("EclipseSave") == true
			and getProjectId(candidate) == projectId
		then
			if save then
				return
			end

			save = candidate
		end
	end

	if not save then
		return
	end

	local rigsFolder = save:FindFirstChild("Rigs")
	if not rigsFolder then
		return
	end

	local containsRig = false
	if state.ScreenEffects then
		state.ScreenEffects.restoreObjects(save)
	end

	local resolvedRigs = trackOrganizationStorage.resolveRigs(rigsFolder)
	for _, resolved in ipairs(resolvedRigs) do
		local sequence = resolved.entry:FindFirstChild("Animation")
		if sequence and sequence:IsA("KeyframeSequence") and not resolved.rig then
			return
		end

		if resolved.rig == rig then
			containsRig = true
		end
	end

	if not containsRig then
		return
	end

	state.currentProjectSave = save
	project.setProjectName(save.Name)
	project.batchStructure(function()
		for _, resolved in ipairs(resolvedRigs) do
			local entry = resolved.entry
			local sequence = entry:FindFirstChild("Animation")
			local otherRig = resolved.rig
			if
				otherRig
				and otherRig ~= rig
				and otherRig.Parent
				and sequence
				and sequence:IsA("KeyframeSequence")
			then
				project.activateObjectMotorsFromSequence(otherRig, sequence)
				project.addRigToTimeline(otherRig, { Loading = true })
				if table.find(state.extraRigs, otherRig) then
					project.importKeyframesFromSequence(otherRig, sequence)
				end
			end
		end

		trackOrganization.read(save, state.getAllRigs())
	end)
	if state.GreasePencil then
		state.GreasePencil.load(save)
	end

	if state.ScreenEffects then
		state.ScreenEffects.load(save)
	end

	if state.Physics then
		state.Physics.load(save)
	end

	state.currentProjectSaved = true
end

project.setProjectOpenedHook(onLinkedProjectOpened)
local autoSaveQueued = false

local function autoSaveBlocked()
	return projectWorkActive()
		or state.LoadingProject
		or require("workBudget").busy()
		or not state.Timeline
		or state.Timeline:IsExportLocked()
		or state.Rig ~= nil
			and (state.Rig._hierarchyBuildToken ~= nil or state.Rig._batchHold == true)
end

local function autoSaveReady()
	if
		autoSaveBlocked()
		or state.currentProjectSave
		or not state.currentRig
		or not ui.isAnimatorActive()
		or export.documentKind() ~= "Project"
	then
		return false
	end

	for _, rig in state.getProjectRigs() do
		if not rig.Parent then
			return false
		end
	end

	return true
end

project.structureChanged = function()
	if autoSaveQueued then
		return
	end

	autoSaveQueued = true
	task.defer(function()
		local deadline = os.clock() + 10
		while autoSaveBlocked() and os.clock() < deadline do
			task.wait(0.1)
		end

		autoSaveQueued = false
		if not autoSaveReady() then
			return
		end

		autoSaving = true
		local ok, problem = pcall(saveProject)
		autoSaving = false
		if not ok then
			warn(problem)
		end
	end)
end

export.buildLibraryPreview = function(rig, onPose)
	return buildKeyframeSequenceForRig(rig, "Library preview", true, onPose)
end

function export.saveActiveRigAnimation()
	return runProjectWork(function()
		project.finalizeCurrentManipulation()
		local rig = assert(state.currentRig, "Select a rig first.")
		assert(rig.Parent, "The selected rig is missing.")
		local destination = assert(dataModule.ensureAnimSaves(rig))
		local name = animationSaveName(
			nil,
			destination,
			dataModule.sanitizeExportName(project.getProjectExportName())
		)
		local sequence
		local ok, message = xpcall(function()
			sequence = rawProjectSequence(rig)
			sequence.Name = name
			sequence:SetAttribute("EclipseStandaloneAnimation", true)
			sequence:SetAttribute("EclipseAnimationId", httpService:GenerateGUID(false))
			sequence:SetAttribute(
				"EclipseAuthoredKeyCount",
				authoredCounts(state.Timeline:GetState(), { rig })[rig]
			)
			assert(
				state.currentRig == rig and rig.Parent and destination.Parent,
				"The selected rig changed while saving."
			)
			sequence.Parent = destination
		end, debug.traceback)
		if not ok then
			if sequence then
				sequence:Destroy()
			end
			error(message, 0)
		end
		notification.show(
			"ANIMATION SAVED",
			name
				.. " saved as editable keys in "
				.. rig.Name
				.. " > AnimSaves. Save your Studio place to keep it.",
			6,
			"saveSuccess"
		)
		return sequence
	end)
end
export.exportCurrentAnimation = exportCurrentAnimation

function export.createCameraRig(source)
	local sequence
	if source then
		assert(cameraRig.isRig(source), "Select an Eclipse camera.")
		assert(
			state.Timeline and not state.Timeline:GetState().Playing,
			"Pause playback before copying the camera."
		)
		assert(
			not state.LoadingProject and not state.Timeline:IsExportLocked(),
			"Wait for the current project operation to finish."
		)
		assert(
			not state.PhysicsSimulating,
			"Finish the physics simulation before copying the camera."
		)
		sequence =
			buildKeyframeSequenceForRig(source, project.getProjectExportName(), true, nil, true)
	end

	local view = sequence and sequence:GetAttribute("EclipseCameraRoot")
	local current = workspace.CurrentCamera
	local model = cameraRig.createTransfer(
		view
			or cameraRig.spawnFrame(
				cameraRig.spawnTarget(state),
				current and current.CFrame or CFrame.new(0, 5, 0)
			),
		"Camera Rig"
	)
	if sequence then
		sequence.Parent = model.AnimSaves
		local link = Instance.new("ObjectValue")
		link.Name = "EclipseCameraSource"
		link.Value = source
		link.Parent = model
		local reference = Instance.new("ObjectValue")
		reference.Name = "EclipseCameraSequence"
		reference.Value = sequence
		reference.Parent = model
	end

	return model
end

local function recoveryArmatureCopy(armature, budget)
	if not budget or not armature:IsA("Model") or armature:GetScale() ~= 1 then
		return armature:Clone()
	end

	local supported = {
		Part = true,
		Folder = true,
		StringValue = true,
		ObjectValue = true,
		WireframeHandleAdornment = true,
	}
	local all = armature:GetDescendants()
	for _, object in all do
		budget()
		if not supported[object.ClassName] then
			return armature:Clone()
		end
	end

	local copy = Instance.new("Model")
	local map = { [armature] = copy }

	local function metadata(source, target)
		target.Name = source.Name
		target.Archivable = source.Archivable
		for name, value in source:GetAttributes() do
			target:SetAttribute(name, value)
		end

		for _, tag in source:GetTags() do
			target:AddTag(tag)
		end
	end

	local function pair(source, target)
		map[source] = target
		local children = target:GetChildren()
		local index = 0
		for _, child in source:GetChildren() do
			if child.Archivable then
				index += 1
				local match = children[index]
				assert(
					match and match.ClassName == child.ClassName and match.Name == child.Name,
					"Armature changed during recovery"
				)
				pair(child, match)
			end
		end

		assert(index == #children, "Armature changed during recovery")
	end

	local function children(source, target)
		for _, child in source:GetChildren() do
			budget()
			if child.Archivable then
				if child:IsA("Folder") then
					local folder = Instance.new("Folder")
					metadata(child, folder)
					map[child] = folder
					folder.Parent = target
					children(child, folder)
				else
					local item = assert(child:Clone(), "Armature changed during recovery")
					item.Parent = target
					pair(child, item)
				end
			end
		end
	end

	local ok, err = xpcall(function()
		metadata(armature, copy)
		copy.ModelStreamingMode = armature.ModelStreamingMode
		copy.LevelOfDetail = armature.LevelOfDetail
		copy.WorldPivot = armature.WorldPivot
		children(armature, copy)
		for source, target in map do
			budget()
			if source:IsA("ObjectValue") then
				local value = source.Value
				target.Value = map[value] or value
			elseif source:IsA("WireframeHandleAdornment") then
				local value = source.Adornee
				target.Adornee = map[value] or value
			end
		end

		copy.PrimaryPart = map[armature.PrimaryPart]
		budget()
	end, debug.traceback)
	if not ok then
		copy:Destroy()
		error(err, 0)
	end

	return copy
end

function export.isRecoveredOpen()
	return state.ProjectLoadFailure ~= nil and state.ProjectLoadFailure == state.currentProjectSave
end

function export.buildProjectArchive()
	local archive = Instance.new("Folder")
	archive.Name = "ProjectArchive"
	archive:SetAttribute("EclipseRecoveredOpen", export.isRecoveredOpen())
	local ok, message = xpcall(function()
		state.Timeline:WriteProjectSettings(archive)
		archive:SetAttribute("Loop", state.Timeline:IsLooping())
		local rigs = presentRigs()
		trackOrganization.write(archive, rigs)
		animationEvents.writeSubtitles(archive)
		require("fxKeys").write(archive)
		if state.GreasePencil then
			state.GreasePencil.write(archive)
		end

		if state.ScreenEffects then
			state.ScreenEffects.write(archive)
		end

		if state.Physics then
			state.Physics.write(archive)
		end

		local folder = Instance.new("Folder")
		folder.Name = "Rigs"
		folder.Parent = archive
		for index, rig in rigs do
			local entry = Instance.new("Folder")
			entry.Name = rig.Name
			entry.Parent = folder
			rawProjectSequence(rig, entry).Parent = entry
			trackOrganizationStorage.writeRig(entry, rig, index)
			local armature = armatureImport.find(rig)
			if armature then
				local copy = recoveryArmatureCopy(armature, state.ProjectWorkStep)
				copy.Name = "Armature"
				copy.Parent = entry
			end
		end

		carryMissingRigs(folder, #rigs)
	end, debug.traceback)
	if not ok then
		archive:Destroy()
		error(message, 2)
	end

	return archive
end

function export.buildRecoveryArchive(budget)
	assert(
		not state.LoadingProject
			and not state.PhysicsSimulating
			and not state.Timeline:GetState().Exporting,
		"The project is busy"
	)
	local rigs = presentRigs()
	local step, owner = state.ProjectWorkStep, coroutine.running()
	local finished = false

	local function recoveryStep()
		if finished then
			if state.ProjectWorkStep == recoveryStep then
				state.ProjectWorkStep = step
			end

			if step then
				step()
			end

			return
		end

		if coroutine.running() ~= owner then
			return
		end

		assert(not state.LoadingProject, "A project operation interrupted recovery")
		if budget then
			budget()
		end

		assert(not state.LoadingProject, "A project operation interrupted recovery")
	end

	state.ProjectWorkStep = recoveryStep
	local success, archive = xpcall(export.buildProjectArchive, debug.traceback)
	finished = true
	if state.ProjectWorkStep == recoveryStep then
		state.ProjectWorkStep = step
	end

	if not success then
		error(archive, 0)
	end

	local ok, message = pcall(function()
		local current = presentRigs()
		assert(#current == #rigs, "Project rigs changed during recovery")
		for i, rig in rigs do
			assert(rig.Parent and current[i] == rig, "Project rigs changed during recovery")
		end

		for _, entry in archive.Rigs:GetChildren() do
			local sequence = entry:FindFirstChild("Animation")
			if sequence then
				sequence:SetAttribute("EclipseHadArmature", entry:FindFirstChild("Armature") ~= nil)
			end
		end
	end)
	if not ok then
		archive:Destroy()
		error(message, 0)
	end

	return archive
end

export.saveProject = saveProject
export.saveAndCloseProject = saveAndCloseProject
export.saveProjectAs = saveProjectAs
export.resolveSaveName = resolveSaveName
export.openProjectSave = openProjectSave
export.initProjectsList = initProjectsList

local bakeWindow

function export.bakeAnimation(rig, storeResult)
	assert(
		rig and rig.Parent and table.find(state.getAllRigs(), rig),
		"Select an animated rig in this project."
	)
	assert(not propertiesModule.propertyOnly(rig), "Select a character rig to bake a native animation.")
	local timeline = state.Timeline
	local refs = {
		State = state,
		Finalize = project.finalizeCurrentManipulation,
		Active = ui.isAnimatorActive,
	}
	local result
	require("bake").withExportLock(refs, {}, function()
		local raw = timeline:GetState()
		local snapshot = require("snapshot").new(state.getAllRigs(), raw, {})
		local ok, message = xpcall(function()
			result = buildKeyframeSequenceForRig(
				rig,
				project.getProjectExportName() .. " Baked",
				true,
				nil,
				nil,
				true,
				true
			)
			assert(result, "No animation could be baked.")
		end, debug.traceback)
		local restored, restoreError = pcall(function()
			snapshot:restore()
		end)
		if not ok or not restored then
			if result then
				result:Destroy()
				result = nil
			end

			error(not ok and message or restoreError)
		end
	end)
	if storeResult == false then
		return result
	end
	local stored, folder = pcall(dataModule.ensureAnimSaves, rig)
	if not stored then
		result:Destroy()
		error(folder)
	end

	result.Name = dataModule.getUniqueExportName(folder, result.Name)
	result:SetAttribute("EclipseDenseBake", true)
	result.Parent = folder
	return result
end

function export.openBake()
	if bakeWindow then
		bakeWindow:close()
		return
	end

	if not ui.isAnimatorActive() or not state.Timeline or require("blenderEdit").blocked() then
		return
	end

	local rig = require("selectedRig").resolve(state, false) or state.currentRig
	if not rig then
		return
	end

	local openedTimeline = state.Timeline
	local openedKeys = openedTimeline:GetState().Keyframes
	local tool = require("tool")
	local window = tool.new(
		{ ScreenGui = ui.EclipseGUI, Plugin = dataModule.getPlugin() },
		"EclipseBakeAnimation",
		"BAKE ANIMATION",
		Vector2.new(370, 212),
		false,

		function()
			bakeWindow = nil
		end
	)
	bakeWindow = window
	tool.label(window.frame, "Rig", rig.Name, UDim2.fromOffset(16, 40), UDim2.new(1, -32, 0, 24))
	local info = tool.label(
		window.frame,
		"Info",
		"Creates a pose at every frame in a new animation copy. Import it into Moon at "
			.. state.Timeline:GetState().FPS
			.. " FPS, or use it in Roblox Animator.",
		UDim2.fromOffset(16, 70),
		UDim2.new(1, -32, 0, 90)
	)
	info.TextWrapped = true
	tool.button(
		window.frame,
		"Bake",
		"BAKE COPY",
		UDim2.fromOffset(16, 174),
		UDim2.new(1, -32, 0, 26),

		function()
			if window.busy then
				return
			end

			if
				state.Timeline ~= openedTimeline
				or openedTimeline:GetState().Keyframes ~= openedKeys
			then
				window:close()
				return
			end

			window.busy = true
			local ok, result = pcall(export.bakeAnimation, rig)
			window.busy = false
			if ok then
				window:close()
				notification.show(
					"ANIMATION BAKED",
					result.Name .. " was saved in " .. rig.Name .. " / AnimSaves."
				)
			else
				notification.show("BAKE FAILED", tostring(result):gsub("^.-:%d+: ", ""))
			end
		end
	)
	require("theme").applyTree(window.frame)
end

return export
