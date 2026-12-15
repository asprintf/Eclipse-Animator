-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)

local preferences = require("preferences")
local targetModule = require("selectedRig")
local cameraRig = require("cameraRig")
local cameraDisplay = require("cameraDisplay")
local onionSkin = {}
local snapshotModule = require("keyframeCleanup")

local function ghostColor()
	return preferences.color("OnionSkinColor")
end

local function ghostTransparency()
	return preferences.get("OnionSkinTransparency") / 100
end

local ghostMaterial = Enum.Material.Neon
local ghostSizeScale = 1.005
local layerName = "_EclipseAnimator_OnionLayer"
local ghostNamePrefix = "_EclipseOnion_"

local state = nil
local ui = nil
local history = nil
local motorMath = nil

local captures = {}
local capturedRig
local lifetime = {}
local watcher
local partLockState = {}

local function selectedTarget()
	local selected = state.Axis and state.Axis:GetSelectedBone()
	if selected then
		local rig = targetModule.resolve({ Axis = state.Axis, getAllRigs = state.getAllRigs }, false)
		if rig then
			return rig
		end
	end

	return targetModule.resolve(state, false) or capturedRig or state.currentRig
end

local function getCamera()
	return workspace.CurrentCamera or workspace:FindFirstChildOfClass("Camera")
end

local function getSanitizeName()
	return (state and state.UIHelpers and state.UIHelpers.SanitizeName)
		or function(s)
			return tostring(s or ""):gsub("%s+", "")
		end
end

local function stripPartChildren(clone)
	for _, child in ipairs(clone:GetChildren()) do
		if child:IsA("Bone") then
			stripPartChildren(child)
		elseif child:IsA("DataModelMesh") then
			if child:IsA("FileMesh") then
				pcall(function()
					child.TextureId = ""
				end)
			end
		elseif child:IsA("HandleAdornment") then
			pcall(function()
				child:SetAttribute("EclipseOnionOriginalTransparency", child.Transparency)
				child.Color3 = ghostColor()
				if child.Transparency > 0 then
					child.Transparency = 1 - ((1 - child.Transparency) * (1 - ghostTransparency()))
				end

				child.ZIndex = math.max(child.ZIndex - 1, 0)
			end)
		else
			child:Destroy()
		end
	end
end

local function copyBones(source, parent)
	for _, child in source:GetChildren() do
		if child:IsA("Bone") then
			local bone = Instance.fromExisting(child)
			bone.Transform = child.Transform
			bone.Parent = parent
			copyBones(child, bone)
		end
	end
end

local function buildGhost(part, parent)
	local archivable = part.Archivable
	part.Archivable = true
	local ok, clone = pcall(function()
		return part:Clone()
	end)
	part.Archivable = archivable
	if not ok then
		error(clone, 0)
	end
	assert(clone, "Could not copy onion skin part")
	if clone:IsA("MeshPart") then
		pcall(function()
			clone.TextureID = ""
		end)
	end

	stripPartChildren(clone)
	for _, child in clone:GetChildren() do
		if child:IsA("Bone") then child:Destroy() end
	end
	copyBones(part, clone)
	pcall(function()
		clone.Size = clone.Size * ghostSizeScale
	end)
	for _, child in ipairs(clone:GetChildren()) do
		if child:IsA("DataModelMesh") then
			pcall(function()
				child.Scale = child.Scale * ghostSizeScale
			end)
		end
	end

	clone.Locked = false
	clone.Anchored = true
	clone.Massless = true
	clone.CanCollide = false
	clone.CanTouch = false
	clone.CanQuery = false
	clone.Archivable = false
	clone.Material = ghostMaterial
	clone.Transparency = ghostTransparency()
	clone.Color = ghostColor()
	clone.Parent = parent
	return clone
end

function onionSkin:Initialize(deps)
	self:Clear()
	for _, connection in lifetime do
		connection:Disconnect()
	end

	table.clear(lifetime)
	state = deps.State
	ui = deps.UI
	history = deps.History
	motorMath = deps.MotorMath
	self:InitializeAutomatic()
	local unsubscribeAppearance = preferences.subscribe(function(key)
		if
			key == "OnionSkinColor"
			or key == "OnionSkinTransparency"
			or key == "PoseGhostPreviousColor"
			or key == "PoseGhostNextColor"
			or key == "PoseGhostTransparency"
		then
			self:RefreshAppearance()
		end
	end)
	table.insert(lifetime, { Disconnect = unsubscribeAppearance })
	table.insert(
		lifetime,
		ui.AnimatorFrame:GetPropertyChangedSignal("Visible"):Connect(function()
			if not ui.AnimatorFrame.Visible then
				self:Clear()
			end
		end)
	)
	table.insert(
		lifetime,
		ui.EclipseGUI:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not ui.EclipseGUI.Enabled then
				self:Clear()
			end
		end)
	)
	table.insert(
		lifetime,
		ui.EclipseGUI.Destroying:Connect(function()
			self:Clear()
			for _, c in lifetime do
				c:Disconnect()
			end

			table.clear(lifetime)
		end)
	)
end

function onionSkin:IsActive()
	return next(captures) ~= nil
end

local function clearRig(rig)
	local capture = captures[rig]
	if not capture then
		return
	end

	captures[rig] = nil
	for part in capture.locks do
		local lock = partLockState[part]
		if lock then
			lock.count -= 1
			if lock.count == 0 then
				if part.Parent then
					pcall(function()
						part.Locked = lock.wasLocked
					end)
				end

				partLockState[part] = nil
			end
		end
	end

	capture.layer:Destroy()
	if capturedRig == rig then
		capturedRig = next(captures)
	end

	if next(captures) == nil and watcher then
		watcher:Disconnect()
		watcher = nil
	end
end

function onionSkin:Clear()
	self:ClearAutomatic()
	while next(captures) do
		clearRig(next(captures))
	end

	capturedRig = nil
end

function onionSkin:Toggle(recapture)
	if not state or not ui then
		return
	end

	if not state.currentRig or not ui.AnimatorFrame.Visible then
		return
	end

	local target = selectedTarget()
	if not target or not target.Parent then
		return
	end

	if captures[target] then
		clearRig(target)
		if not recapture then
			return
		end
	end

	capturedRig = target
	local capturedFov = cameraRig.isRig(target) and cameraRig.fov(target) or nil

	local parent = getCamera() or workspace

	local onionLayer = Instance.new("Folder")
	local motorGhosts = {}
	local capture = { layer = onionLayer, ghosts = motorGhosts, fov = capturedFov, locks = {} }
	captures[target] = capture
	onionLayer.Name = layerName
	require("recovery").mark(onionLayer)
	onionLayer.Parent = parent
	local source = Instance.new("ObjectValue")
	source.Name = "EclipseSourceRig"
	source.Value = target
	source.Parent = onionLayer

	for _, descendant in ipairs(target:GetDescendants()) do
		if descendant:IsA("BasePart") then
			local lock = partLockState[descendant]
			if not lock then
				lock = { count = 0, wasLocked = descendant.Locked }
				partLockState[descendant] = lock
			end

			lock.count += 1
			capture.locks[descendant] = true
			descendant.Locked = true
		end
	end

	for _, descendant in ipairs(target:GetDescendants()) do
		if
			descendant:IsA("Motor6D")
			and descendant.Part1
			and descendant.Part0
			and not cameraRig.isFov(descendant)
		then
			local ghost = buildGhost(descendant.Part1, onionLayer)
			ghost.Name = ghostNamePrefix .. descendant.Part1.Name
			ghost.CFrame = descendant.Part1.CFrame
			motorGhosts[descendant] = ghost
			if cameraRig.isTransform(descendant) then
				ghost.Transparency = 1
				ghost.CFrame = cameraRig.displayFrame(target)
				for i, pair in cameraDisplay.segments(capturedFov) do
					local line = Instance.new("LineHandleAdornment")
					line.Name = "OnionCamera" .. i
					line.Adornee = ghost
					line.CFrame = CFrame.lookAt(pair[1], pair[2])
					line.Length = (pair[2] - pair[1]).Magnitude
					line.Color3 = ghostColor()
					line.Thickness = 3
					line.Transparency = ghostTransparency()
					line.AlwaysOnTop = true
					line.Parent = ghost
				end
			end
		end
	end

	if not watcher then
		local elapsed = 0
		watcher = frameProbeConnect("onionSkinStatic:327", game:GetService("RunService").Heartbeat, function(dt)
			elapsed += dt
			if elapsed < 0.1 then
				return
			end

			elapsed = 0
			local stale = {}
			for rig, capture in captures do
				if not rig.Parent or not capture.layer.Parent then
					table.insert(stale, rig)
				end
			end

			for _, rig in stale do
				clearRig(rig)
			end
		end)
	end
end

function onionSkin:Capture()
	if not state or not ui or not state.currentRig or not ui.AnimatorFrame.Visible then
		return
	end

	local target = selectedTarget()
	if not target or not target.Parent then
		return
	end

	self:Toggle(true)
end

function onionSkin:ApplyToRig()
	if not self:IsActive() then
		return
	end

	if not state or not ui or not history then
		return
	end

	if not state.currentRig or not ui.AnimatorFrame.Visible then
		return
	end

	if not state.Timeline then
		return
	end

	local target = selectedTarget()
	local capture = target and captures[target]
	if not capture then
		return
	end

	local motorGhosts, capturedFov = capture.ghosts, capture.fov
	if not target or not target.Parent then
		return
	end

	local timelineValue = state.Timeline
	local sanitizeName = getSanitizeName()
	local timeline = timelineValue:GetState()
	local frameNumber = timelineValue:TimeToFrame(timeline.CurrentTime)
	local records = {}

	local poses = {}
	local ghostParts = {}
	for motor, ghost in motorGhosts do
		if ghost and ghost.Parent and motor.Part1 then
			ghostParts[motor.Part1] = ghost.CFrame
		end
	end

	for motor, ghost in motorGhosts do
		if ghost and ghost.Parent and motor.Part0 then
			local parentPose = ghostParts[motor.Part0] or motor.Part0.CFrame
			poses[motor] = parentPose:Inverse() * ghost.CFrame * motor.C1
		end
	end

	local fovMotor = capturedFov and cameraRig.motor(target, "FovPart")
	if fovMotor then
		poses[fovMotor] = cameraRig.encode(fovMotor, capturedFov)
	end

	for motor, pose in pairs(poses) do
		if motor.Parent and motor.Part0 and motor.Part1 then
			local prevC0 = motor.C0
			local newC0 = pose

			local bucket = timelineValue:GetMotorKeyframeBucket(motor)
			local hadKeyframe = bucket and bucket[frameNumber] ~= nil
			local prevKeyframeC0 = hadKeyframe and bucket[frameNumber].C0 or nil
			local before = snapshotModule.copy(bucket or {})

			local locked = motorMath.collectTrackParentLockedDescendants(target, motor)
			motor.C0 = newC0
			motorMath.restoreTrackParentLockedDescendants(locked)

			timelineValue:RecordKeyframeForMotorAtCurrentTime(
				motor.Part1,
				motor,
				newC0,
				ui.TrackContainer,
				sanitizeName
			)

			table.insert(records, {
				part = motor.Part1,
				motor = motor,
				frame = frameNumber,
				newC0 = newC0,
				prevC0 = prevC0,
				hadKeyframe = hadKeyframe,
				prevKeyframeC0 = prevKeyframeC0,
				before = before,
				after = snapshotModule.copy(timelineValue:GetMotorKeyframeBucket(motor)),
			})
		end
	end

	if #records == 0 then
		return
	end

	state.currentProjectSaved = false

	local captured = records
	local capturedFrame = frameNumber

	local description
	if #records == 1 then
		description = "Onion skin apply (" .. records[1].part.Name .. ")"
	else
		description = "Onion skin apply (" .. #records .. " bones)"
	end

	history.record(function()
		for _, r in ipairs(captured) do
			if r.motor and r.motor.Parent then
				local locked = motorMath.collectTrackParentLockedDescendants(target, r.motor)
				r.motor.C0 = r.prevC0
				motorMath.restoreTrackParentLockedDescendants(locked)
			end
		end

		for _, r in captured do
			if r.motor and r.motor.Parent then
				timelineValue:_restoreMotorBucket(r.motor, r.before)
			end
		end

		if state.currentRig then
			timelineValue:ApplyPoseAtTime(target, timelineValue:GetState().CurrentTime)
		end

		if state.Axis and state.Axis:GetSelectedBone() then
			state.Axis:RefreshAxis()
			state.Axis:RefreshBoneFade()
		end
	end, function()
		for _, r in ipairs(captured) do
			if r.motor and r.motor.Parent then
				local locked = motorMath.collectTrackParentLockedDescendants(target, r.motor)
				r.motor.C0 = r.newC0
				motorMath.restoreTrackParentLockedDescendants(locked)
			end
		end

		for _, r in captured do
			if r.motor and r.motor.Parent then
				timelineValue:_restoreMotorBucket(r.motor, r.after)
			end
		end

		if state.currentRig then
			timelineValue:ApplyPoseAtTime(target, timelineValue:GetState().CurrentTime)
		end

		if state.Axis and state.Axis:GetSelectedBone() then
			state.Axis:RefreshAxis()
			state.Axis:RefreshBoneFade()
		end
	end, description, capturedFrame)

	if state.Axis and state.Axis:GetSelectedBone() then
		state.Axis:RefreshAxis()
		state.Axis:RefreshBoneFade()
	end
end

local automaticGhosts, automaticStamp, automaticRevision
local automaticUnsubscribe
local automaticFrames, automaticRetry = nil, 0
local automaticContext, automaticPending
local automaticCache, automaticUse = {}, 0

local function sameStamp(a, b)
	if not a or not b then
		return false
	end

	for i = 1, 8 do
		if a[i] ~= b[i] then
			return false
		end
	end

	return true
end

function onionSkin:ClearAutomatic()
	for _, entry in automaticCache do
		entry.model:Destroy()
	end

	table.clear(automaticCache)
	if automaticGhosts then
		automaticGhosts:Destroy()
		automaticGhosts = nil
	end

	automaticStamp, automaticContext, automaticPending = nil, nil, nil
end

function onionSkin:UpdateAutomatic(deferBuild)
	local timeline = state and state.Timeline
	local raw = timeline and timeline:GetState()
	if
		not raw
		or not require("preferences").get("AutomaticOnionSkin")
		or not ui.AnimatorFrame.Visible
		or not ui.EclipseGUI.Enabled
		or state.PresentationHidden
		or raw.Playing
	then
		self:ClearAutomatic()
		return
	end

	if
		state.LoadingProject
		or state.PhysicsSimulating
		or raw.Exporting
		or history.isApplying()
		or state.scoreDragStarted
		or state.PropertyGizmo and state.PropertyGizmo.isEditing()
	then
		return
	end

	local axis = state.Axis
	if
		axis and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
	then
		return
	end

	local interaction = require("rawState")
	if interaction.KeyframeDrag.draggingKeyframe or interaction.KeyframeTransform.active then
		return
	end

	local rig = selectedTarget()
	if not rig or not rig.Parent then
		self:ClearAutomatic()
		return
	end

	if os.clock() < automaticRetry then
		return
	end

	local geometry = require("ghostGeometry")
	local scope = geometry.scope(rig)
	if not scope then
		self:ClearAutomatic()
		return
	end

	local transparency = require("preferences").get("PoseGhostTransparency") / 100
	local frame = raw.CurrentTime * raw.FPS
	local before, after
	if
		not automaticFrames
		or automaticFrames.rig ~= rig
		or automaticFrames.keys ~= raw.Keyframes
		or automaticFrames.revision ~= automaticRevision
	then
		local set = {}
		local owners = { rig }

		for _, other in state.getAllRigs() do
			if other ~= rig and (other == scope or other:IsDescendantOf(scope)) then
				table.insert(owners, other)
			end
		end

		for _, owner in owners do
			local motors = require("parenting").collectMotors(owner)
			for _, motor in require("properties").list(owner, true) do
				table.insert(motors, motor)
			end

			for _, motor in motors do
				for at, key in raw.Keyframes[motor] or {} do
					if not require("policy").isDisabled(key) then
						set[at] = true
					end
				end
			end
		end

		local frames = {}
		for at in set do
			table.insert(frames, at)
		end

		table.sort(frames)
		automaticFrames =
			{ rig = rig, keys = raw.Keyframes, revision = automaticRevision, frames = frames }
	end

	local frames = automaticFrames.frames
	local low, high = 1, #frames + 1
	while low < high do
		local mid = math.floor((low + high) / 2)
		if frames[mid] < frame - 1e-5 then
			low = mid + 1
		else
			high = mid
		end
	end

	before = frames[low - 1]
	while frames[low] and frames[low] <= frame + 1e-5 do
		low += 1
	end

	after = frames[low]
	if not before and not after then
		self:ClearAutomatic()
		return
	end

	local stamp = { rig, raw.Keyframes, before, after, raw.FPS, automaticRevision, 0, scope }
	if sameStamp(automaticStamp, stamp) and automaticGhosts and automaticGhosts.Parent then
		return
	end

	local context = { rig, raw.Keyframes, raw.FPS, automaticRevision, 0, scope }
	if not sameStamp(automaticContext, context) then
		self:ClearAutomatic()
		automaticContext = context
	end

	local missing = {}
	for _, at in { before or false, after or false } do
		if at ~= false and not automaticCache[at] then
			table.insert(missing, at)
		end
	end

	if #missing > 0 and deferBuild then
		if automaticGhosts then
			automaticGhosts.Parent = nil
		end

		if not automaticPending or not sameStamp(automaticPending.stamp, stamp) then
			automaticPending = { stamp = stamp, at = os.clock() }
			return
		end

		if os.clock() - automaticPending.at < 0.08 then
			return
		end
	end

	automaticPending = nil
	local root = automaticGhosts
	if not root then
		root = Instance.new("Folder")
		root.Name = "_EclipseAdjacentPoses"
		require("recovery").mark(root)
		automaticGhosts = root
	end

	local created = {}
	if #missing > 0 then
		local snapshot
		local resume = raw.CurrentTime
		local lastCFrames = state.lastCFrames and table.clone(state.lastCFrames)
		local lastApply = raw.LastPoseApplyClock
		local restoreTargets = require("target").previewSnapshot()
		local ok, message = xpcall(function()
			snapshot = require("snapshot").new(
				state.getAllRigs(),
				raw,
				getCamera() and { getCamera() } or {}
			)
			snapshot:capture(scope)
			for _, object in scope:GetDescendants() do
				snapshot:capture(object)
			end

			local rigs = state.getAllRigs()

			local function sample(index)
				if index <= #rigs then
					return require("armatureRuntime").withSampling(rigs[index], function()
						sample(index + 1)
					end)
				end

				for _, at in missing do
					raw.CurrentTime = at / raw.FPS

					timeline:ApplyPoseAtTime(rig, at / raw.FPS, { SkipControls = true })
					local clone = geometry.capture(rig, scope, Color3.new(1, 1, 1), transparency)
					created[at] = { model = clone }
				end
			end

			sample(1)
		end, debug.traceback)
		raw.CurrentTime = resume
		local restored, restoreError = pcall(function()
			if snapshot then
				snapshot:restore()
			end
		end)
		if lastCFrames then
			table.clear(state.lastCFrames)
			for motor, value in lastCFrames do
				state.lastCFrames[motor] = value
			end
		end

		raw.LastPoseApplyClock = lastApply
		restoreTargets()
		if not ok or not restored then
			for _, entry in created do
				entry.model:Destroy()
			end

			self:ClearAutomatic()
			automaticRetry = os.clock() + 5
			warn("[Eclipse pose ghosts] " .. tostring(not ok and message or restoreError))
			return
		end

		for at, entry in created do
			automaticCache[at] = entry
		end
	end

	for at, entry in automaticCache do
		if at ~= before and at ~= after then
			entry.model.Parent = nil
		end
	end

	for _, pose in
		{
			{ before, preferences.color("PoseGhostPreviousColor"), "Previous" },
			{ after, preferences.color("PoseGhostNextColor"), "Next" },
		}
	do
		if pose[1] == nil then
			continue
		end

		local entry = automaticCache[pose[1]]
		if entry.color ~= pose[2] then
			entry.tintTargets = geometry.tint(entry.model, pose[2], entry.tintTargets)
			entry.color = pose[2]
		end

		automaticUse += 1
		entry.used = automaticUse
		entry.model.Name = pose[3]
		entry.model.Parent = root
	end

	local count = 0
	for _ in automaticCache do
		count += 1
	end

	while count > 4 do
		local oldest, age
		for at, entry in automaticCache do
			if at ~= before and at ~= after and (not age or (entry.used or 0) < age) then
				oldest, age = at, entry.used or 0
			end
		end

		automaticCache[oldest].model:Destroy()
		automaticCache[oldest] = nil
		count -= 1
	end

	root.Parent = getCamera() or workspace
	automaticStamp = stamp
end

function onionSkin:RefreshAppearance()
	for _, capture in captures do
		for motor, ghost in capture.ghosts do
			ghost.Color = ghostColor()
			ghost.Transparency = cameraRig.isTransform(motor) and 1 or ghostTransparency()
			for _, child in ghost:GetChildren() do
				if child:IsA("HandleAdornment") then
					child.Color3 = ghostColor()
					local original = child:GetAttribute("EclipseOnionOriginalTransparency")
					child.Transparency = original and 1 - (1 - original) * (1 - ghostTransparency())
						or ghostTransparency()
				end
			end
		end
	end

	local geometry = require("ghostGeometry")
	for _, entry in automaticCache do
		local key = entry.model.Name == "Previous" and "PoseGhostPreviousColor"
			or "PoseGhostNextColor"
		entry.color = preferences.color(key)
		entry.tintTargets = geometry.tint(entry.model, entry.color, entry.tintTargets)
		geometry.opacity(entry.model, preferences.get("PoseGhostTransparency") / 100)
	end
end

function onionSkin:InitializeAutomatic()
	self:ClearAutomatic()
	if automaticUnsubscribe then
		automaticUnsubscribe()
	end

	automaticRevision = 0
	automaticFrames = nil
	automaticRetry = 0
	automaticUnsubscribe = history.subscribe(function()
		automaticRevision += 1
	end)
	local elapsed = 0
	table.insert(
		lifetime,
		frameProbeConnect("onionSkinStatic:877", game:GetService("RunService").Heartbeat, function(dt)
			elapsed += dt
			if elapsed < 0.03 then
				return
			end

			elapsed = 0
			self:UpdateAutomatic(true)
		end)
	)
	table.insert(
		lifetime,
		ui.EclipseGUI.Destroying:Connect(function()
			self:ClearAutomatic()
			if automaticUnsubscribe then
				automaticUnsubscribe()
				automaticUnsubscribe = nil
			end
		end)
	)
end

return onionSkin
