-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)

local state = require("state")

local targetModule = require("target")

local cameraRig = require("cameraRig")

local history = require("history")

local tool = require("tool")

local theme = require("theme")

local edit = require("blenderEdit")

local preferences = require("preferences")

local parentingUi = require("parentingUi")

local rigTraversal = require("rigTraversal")

local targets = {}

local enableButtons = setmetatable({}, { __mode = "k" })

local rowButtons = setmetatable({}, { __mode = "k" })

local manualRig

local refs, window

local panel, panelRig, picking, dismissed

local parenter, pickingChild, parenterStamp, parenterRows, parenterOwner

local pickingOwner = false

local chosenParent

local hierarchyLinks = setmetatable({}, { __mode = "k" })

local hierarchyIndex

local properties = require("properties")

local masterModule = require("masterControl")

local ignorePickedUntil = 0



local function refresh(rig)

	state.Timeline:ApplyPoseAtTime(rig, state.Timeline:GetState().CurrentTime)

	state.currentProjectSaved = false

	require("cameraDisplay").refresh()

	require("motionPath").markDirty()

end



function targets.editWeight(keys, value)

	if

		not state.Timeline

		or edit.blocked()

		or typeof(value) ~= "number"

		or value ~= value

		or math.abs(value) == math.huge

		or #keys == 0

	then

		return false

	end



	local timeline = state.Timeline

	local raw = timeline:GetState()

	for _, key in keys do

		if

			not cameraRig.isTransform(key.Motor)

			or not raw.Keyframes[key.Motor]

			or raw.Keyframes[key.Motor][key.Frame] ~= key

		then

			return false

		end

	end



	local before, after = {}, {}

	for _, key in keys do

		if not before[key.Motor] then

			before[key.Motor] = timeline:_snapshotMotorBucket(key.Motor)

		end

	end



	for _, key in keys do

		key.CamTrackTo = math.clamp(value, 0, 1)

	end



	for motor in before do

		after[motor] = timeline:_snapshotMotorBucket(motor)

	end



	local function apply(buckets)

		for motor, bucket in buckets do

			if motor.Parent then

				timeline:_restoreMotorBucket(motor, bucket)

				refresh(cameraRig.owner(motor))

			end

		end

	end



	apply(after)

	history.record(function()

		apply(before)

	end, function()

		apply(after)

	end, "Camera Track to")

	return true

end



function targets.editEnabled(keys, value)

	if not state.Timeline or edit.blocked() or #keys == 0 then

		return false

	end



	local timeline = state.Timeline

	local raw = timeline:GetState()

	local before, after, optionsBefore, optionsAfter = {}, {}, {}, {}

	for _, key in keys do

		if

			not targetModule.is(key.Motor)

			or not raw.Keyframes[key.Motor]

			or raw.Keyframes[key.Motor][key.Frame] ~= key

		then

			return false

		end

	end



	for _, key in keys do

		if not before[key.Motor] then

			before[key.Motor] = timeline:_snapshotMotorBucket(key.Motor)

		end



		key.CamTargetEnabled = value == true

	end



	for motor in before do

		after[motor] = timeline:_snapshotMotorBucket(motor)

		local rig = cameraRig.owner(motor)

		local master, default =

			rig:GetAttribute("EclipseTrackTarget"),

			rig:GetAttribute("EclipseCamTargetDefaultEnabled")

		optionsBefore[rig] = { master = master, default = default }

		optionsAfter[rig] = { master = value and true or master, default = default }

		if value and default == nil then

			optionsAfter[rig].default = master == true

		end

	end



	local function apply(buckets, options)

		for rig, option in options do

			rig:SetAttribute("EclipseTrackTarget", option.master)

			rig:SetAttribute("EclipseCamTargetDefaultEnabled", option.default)

		end



		for motor, bucket in buckets do

			if motor.Parent then

				timeline:_restoreMotorBucket(motor, bucket)

				refresh(cameraRig.owner(motor))

			end

		end

	end



	apply(after, optionsAfter)

	history.record(function()

		apply(before, optionsBefore)

	end, function()

		apply(after, optionsAfter)

	end, "CamTarget enabled")

	return true

end



function targets.setEnabled(rig, value)

	local timeline = state.Timeline

	local raw = timeline:GetState()

	if edit.blocked() or raw.Playing then

		return false

	end



	if refs then

		refs.Finalize()

	end



	local motor = targetModule.ensure(rig)

	if not motor then

		return false

	end



	local before = timeline:_snapshotMotorBucket(motor)

	local old = rig:GetAttribute("EclipseTrackTarget")

	local oldDefault = rig:GetAttribute("EclipseCamTargetDefaultEnabled")

	local nextDefault = oldDefault

	if nextDefault == nil then

		nextDefault = old == true

	end



	local frame = timeline:TimeToFrame(raw.CurrentTime)

	timeline:RecordKeyframeForMotorAtCurrentTime(

		motor.Part1,

		motor,

		motor.C0,

		{ Frame = frame },

		state.UIHelpers.SanitizeName

	)

	raw.Keyframes[motor][frame].CamTargetEnabled = value == true

	local after = timeline:_snapshotMotorBucket(motor)



	local function apply(bucket, master, default)

		if motor.Parent then

			rig:SetAttribute("EclipseTrackTarget", master)

			rig:SetAttribute("EclipseCamTargetDefaultEnabled", default)

			timeline:_restoreMotorBucket(motor, bucket)

			refresh(rig)

		end

	end



	apply(after, true, nextDefault)

	history.record(function()

		apply(before, old, oldDefault)

	end, function()

		apply(after, true, nextDefault)

	end, "CamTarget enabled")

	targets.updateRows()

	return true

end



function targets.setOption(rig, attribute, value)

	assert(attribute == "EclipseTrackTarget" or attribute == "EclipseHideCamTarget")

	assert(not edit.blocked(), "Finish the current edit first")

	local before = rig:GetAttribute(attribute)



	local function apply(nextValue)

		if not rig.Parent then

			return

		end



		rig:SetAttribute(attribute, nextValue)

		if attribute == "EclipseHideCamTarget" and nextValue and state.Axis then

			local bone = state.Axis:GetSelectedBone()

			local source = bone and bone.Parent and bone.Parent:FindFirstChild("EclipseSourceRig")

			if

				source

				and source.Value == rig

				and bone:GetAttribute("SourcePartName") == "CamTarget"

			then

				state.Axis:ClearSelection()

			end

		end



		if refs then

			refs.RefreshStructure()

		end



		refresh(rig)

	end



	apply(value)

	history.record(function()

		apply(before)

	end, function()

		apply(value)

	end, "Camera target setting")

end



function targets.canParent(rig, object)

	object = object and require("rigPreview").localOf(object)

	return object == nil

		or typeof(object) == "Instance"

			and object.Parent ~= nil

			and (object:IsA("BasePart") or object:IsA("Bone"))

			and not object:IsDescendantOf(rig)

			and not cameraRig.owner(object)

			and not object:GetAttribute("EclipseCameraProxy")

			and not object:GetAttribute("EclipseNavigationOrigin")

			and object:IsDescendantOf(workspace)

end



function targets.setParent(rig, object)

	object = object and require("rigPreview").localOf(object)

	assert(not edit.blocked(), "Finish the current edit first")

	assert(not state.Timeline:GetState().Playing, "Pause playback before changing the parent")

	assert(targets.canParent(rig, object), "Choose a scene part or bone outside this camera")

	local timeline = state.Timeline

	local raw = timeline:GetState()

	local motor = targetModule.ensure(rig)

	assert(motor, "Camera target is unavailable")

	if refs then

		refs.Finalize()

	end



	timeline:ApplyPoseAtTime(rig, raw.CurrentTime)

	local pose = motor.C0

	local before = timeline:_snapshotMotorBucket(motor)

	local frame = timeline:TimeToFrame(raw.CurrentTime)

	timeline:RecordKeyframeForMotorAtCurrentTime(

		motor.Part1,

		motor,

		pose,

		{ Frame = frame },

		state.UIHelpers.SanitizeName

	)

	local key = assert(raw.Keyframes[motor][frame])

	key.CamTargetParent = targetModule.reference(object)

	targetModule.capture(motor, key)

	local after = timeline:_snapshotMotorBucket(motor)



	local function apply(bucket)

		if not motor.Parent then

			return

		end



		timeline:_restoreMotorBucket(motor, bucket)

		refresh(rig)

	end



	apply(after)

	history.record(function()

		apply(before)

	end, function()

		apply(after)

	end, "CamTarget parent")

	return key

end



function targets.close()

	if window then

		local old = window

		window = nil

		old:close()

	end

end



local function chooser(name, title, heading, chosen, canUse, noneLabel, commit, includeCameras)

	targets.close()

	window = tool.new(refs, name, title, Vector2.new(328, 280), false, function()

		window = nil

	end)

	local frame = window.frame

	tool.label(frame, "Time", heading, UDim2.fromOffset(12, 34), UDim2.new(1, -24, 0, 20))

	local shell = tool.make("Frame", frame, "Targets", {

		Position = UDim2.fromOffset(12, 57),

		Size = UDim2.new(1, -24, 1, -105),

		BorderSizePixel = 0,

	})

	shell:SetAttribute("ThemeBg", "TopBtn")

	local outline = tool.make(

		"UIStroke",

		shell,

		"Outline",

		{ Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }

	)

	outline:SetAttribute("ThemeStrk", "Strk")

	local list = tool.make("ScrollingFrame", shell, "List", {

		Position = UDim2.fromOffset(4, 4),

		Size = UDim2.new(1, -8, 1, -8),

		CanvasSize = UDim2.new(),

		AutomaticCanvasSize = Enum.AutomaticSize.Y,

		ScrollBarThickness = 3,

		BackgroundTransparency = 1,

		BorderSizePixel = 0,

	})

	tool.make(

		"UIListLayout",

		list,

		"Rows",

		{ Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }

	)

	local rows = {}

	local seen = {}



	local function update()

		for _, row in rows do

			row.button.BackgroundTransparency = row.object == chosen and 0 or 1

			row.button.BackgroundColor3 = theme.get("TopBtnHover", Color3.fromRGB(73, 46, 90))

		end

	end



	local function add(object, label)

		if object and (seen[object] or not canUse(object)) then

			return

		end



		if object then

			seen[object] = true

		end



		local button = tool.make("TextButton", list, "Target", {

			Text = "",

			Size = UDim2.new(1, -6, 0, 25),

			BorderSizePixel = 0,

			AutoButtonColor = false,

		})

		local text =

			tool.label(button, "Label", label, UDim2.fromOffset(7, 0), UDim2.new(1, -14, 1, 0))

		text.TextWrapped = false

		text.TextTruncate = Enum.TextTruncate.AtEnd

		button.Activated:Connect(function()

			chosen = object

			update()

		end)

		button.MouseEnter:Connect(function()

			if chosen ~= object then

				button.BackgroundTransparency = 0.55

			end

		end)

		button.LayoutOrder = #rows

		button:SetAttribute("ThemeBg", nil)

		table.insert(rows, { button = button, object = object })

		button.MouseLeave:Connect(update)

	end



	add(nil, noneLabel)

	for _, object in game:GetService("Selection"):Get() do

		if object:IsA("Model") then

			object = (masterModule.get(object) and masterModule.get(object).Part1) or object.PrimaryPart

		end



		if object then

			add(object, object.Name .. " . selected")

		end

	end



	for _, other in state.getAllRigs() do

		if includeCameras or not cameraRig.isRig(other) then

			local master = masterModule.get(other)

			if master then

				add(master.Part1, other.Name .. " / Master Control")

			end



			if other:IsA("BasePart") or other:IsA("Bone") then

				add(other, other.Name)

			end



			for _, object in rigTraversal.rigDescendants(other) do

				if object:IsA("BasePart") or object:IsA("Bone") then

					local names, ancestor = {}, object

					while ancestor and ancestor ~= other do

						table.insert(names, 1, ancestor.Name)

						ancestor = ancestor.Parent

					end



					table.insert(names, 1, other.Name)

					add(object, table.concat(names, " / "))

				end

			end

		end

	end



	if chosen then

		add(chosen, chosen.Name)

	end



	tool.button(

		frame,

		"Cancel",

		"CANCEL",

		UDim2.new(1, -192, 1, -36),

		UDim2.fromOffset(84, 24),

		targets.close

	)

	local apply, label = tool.button(

		frame,

		"Apply",

		"APPLY",

		UDim2.new(1, -100, 1, -36),

		UDim2.fromOffset(88, 24),



		function()

			local ok, err = pcall(commit, chosen)

			if ok then

				targets.close()

			else

				require("notification").show(title, (tostring(err):gsub("^.-:%d+: ", "")))

			end

		end

	)

	apply:SetAttribute("ThemeBg", "MenuSel")

	apply:SetAttribute("Primary", true)

	label.TextTransparency = 0

	theme.applyTree(frame)

	update()

end



function targets.canAttach(rig, object)

	return typeof(object) == "Instance"

		and object:IsDescendantOf(workspace)

		and (object:IsA("BasePart") or object:IsA("Bone"))

		and not object:IsDescendantOf(rig)

		and not object:GetAttribute("EclipseCameraProxy")

		and not object:GetAttribute("EclipseNavigationOrigin")

		and not (object.Parent and object.Parent:FindFirstChild("RootPart") and object.Parent.RootPart:FindFirstChild(

			"AttachToPart"

		) and object.Parent.RootPart.AttachToPart:IsA("Motor6D") and object.Parent.RootPart.AttachToPart.Part1 == object)

		and not targets.dynamicCycle(cameraRig.motor(rig, "CamPart"), object)

end



function targets.setCameraAttachment(rig, object, frame)

	assert(not edit.blocked(), "Finish the current edit first")

	local timeline = state.Timeline

	local raw = timeline:GetState()

	assert(not raw.Playing, "Pause playback before changing AttachToPart")

	assert(

		object == nil or targets.canAttach(rig, object),

		"Choose a part or bone outside this camera"

	)

	if state.CameraControls and state.CameraControls.isEditing() then

		state.CameraControls.finish(false)

	end



	if state.CameraPreview and state.CameraPreview.isViewRotating() then

		state.CameraPreview.finishViewRotation(false)

	end



	if refs then

		refs.Finalize()

	end



	local motor = assert(targetModule.ensureAttachment(rig), "Choose an Eclipse camera")

	raw.DefaultPose[motor] = raw.DefaultPose[motor] or CFrame.identity

	raw.MotorByPart[motor.Part1] = motor

	raw.ParentingDefaults[motor] = true

	frame = frame or timeline:TimeToFrame(raw.CurrentTime)

	local before = timeline:_snapshotMotorBucket(motor)

	timeline:RecordKeyframeForMotorAtCurrentTime(

		motor.Part1,

		motor,

		CFrame.identity,

		{ Frame = frame },

		state.UIHelpers.SanitizeName

	)

	local key = raw.Keyframes[motor][frame]

	key.CamAttachTarget = object and targetModule.reference(object) or false

	key.EasingStyle = "Constant"

	key.Channels = nil

	key.GraphCurves = nil

	local after = timeline:_snapshotMotorBucket(motor)



	local function apply(bucket)

		if motor.Parent then

			timeline:_restoreMotorBucket(motor, bucket)

			refresh(rig)

		end

	end



	apply(after)

	history.record(function()

		apply(before)

	end, function()

		apply(after)

	end, "Attach camera to part")



	if not targetModule.attachmentObject(rig, raw.CurrentTime) and state.Rig then

		local item

		for _, candidate in state.Rig._orderedItems or {} do

			if candidate.linkedRigInstance == rig.CamPart then

				item = candidate

				break

			end

		end



		if item then

			item.linkedBone = nil

			if state.Axis then

				state.Axis:ClearSelection()

			end



			state.Rig:SetSingleItemSelection(item)

		end

	end



	return true

end



function targets.openCameraAttachment(rig, selectedFrame)

	if not refs or not cameraRig.isRig(rig) or not refs.Active() then

		return

	end



	local raw = state.Timeline:GetState()

	local frame = selectedFrame or state.Timeline:TimeToFrame(raw.CurrentTime)

	chooser(

		"EclipseCameraAttachment",

		"ATTACH TO PART",

		"Camera source at frame " .. frame,

		targetModule.attachmentObject(rig, state.Timeline:FrameToTime(frame)),



		function(object)

			return targets.canAttach(rig, object)

		end,

		"Eclipse Camera . use camera CFrame",



		function(object)

			targets.setCameraAttachment(rig, object, frame)

		end,

		true

	)

end



function targets.openParent(rig)

	if not refs or not cameraRig.isRig(rig) or not refs.Active() then

		return

	end



	local raw = state.Timeline:GetState()

	local key = targetModule.previous(raw.Keyframes[targetModule.ensure(rig)], raw.CurrentTime)

	chooser(

		"EclipseCamTargetParent",

		"CAMTARGET PARENT",

		"Parent at frame " .. state.Timeline:TimeToFrame(raw.CurrentTime),

		key and targetModule.resolve(key.CamTargetParent),



		function(object)

			return targets.canParent(rig, object)

		end,

		"World . unparent",



		function(object)

			targets.setParent(rig, object)

		end

	)

end



local function follows(object, motor)

	if object == motor.Part1 or object:IsDescendantOf(motor.Part1) then

		return true

	end



	local byPart = state.Timeline:GetState().MotorByPart

	local part, steps = object, 0

	while part and steps < 512 do

		if part == motor.Part1 then

			return true

		end



		local joint = byPart[part]

		if not joint then

			break

		end



		part = typeof(joint) == "table" and joint.RealPart0 or joint.Part0

		steps += 1

	end



	return false

end



function targets.dynamicCycle(motor, object, time)

	return targetModule.dependsOn(object, motor, time or state.Timeline:GetState().CurrentTime)

end



function targets.canChild(motor, object, time)

	object = object and require("rigPreview").localOf(object)

	return typeof(object) == "Instance"

		and object.Parent ~= nil

		and (object:IsA("BasePart") or object:IsA("Bone"))

		and object:IsDescendantOf(workspace)

		and not object:GetAttribute("EclipseCameraProxy")

		and not object:GetAttribute("EclipseNavigationOrigin")

		and not cameraRig.owner(object)

		and not (properties.is(motor) and (object == motor.Rig or object:IsDescendantOf(motor.Rig)))

		and not follows(object, motor)

		and not targets.dynamicCycle(motor, object, time)

end



function targets.setChild(motor, rig, object, atFrame, worldMode)

	object = object and require("rigPreview").localOf(object)

	assert(not edit.blocked(), "Finish the current edit first")

	local timeline = state.Timeline

	local raw = timeline:GetState()

	assert(not raw.Playing, "Pause playback before changing Child Of")

	assert(motor and motor.Parent and not targetModule.is(motor), "Pick a joint first")

	assert(

		object == nil or targets.canChild(motor, object, atFrame and timeline:FrameToTime(atFrame)),

		"Choose a part or bone that doesn't follow this joint"

	)

	if refs then

		refs.Finalize()

	end



	local parenting = require("parenting")

	local frame = atFrame or timeline:TimeToFrame(raw.CurrentTime)

	local resume = raw.CurrentTime

	raw.CurrentTime = timeline:FrameToTime(frame)



	local changingTime = math.abs(raw.CurrentTime - resume) > 1e-9

	if changingTime then

		timeline:ApplyPoseAtTime(rig, raw.CurrentTime, { SkipControls = true })

	end



	local before = timeline:_snapshotMotorBucket(motor, nil, frame)

	local world = parenting.worldOf(motor, raw.MotorByPart)

	timeline:RecordKeyframeForMotorAtCurrentTime(

		motor.Part1,

		motor,

		motor.C0,

		{ Frame = frame, SkipChildCapture = true },

		state.UIHelpers.SanitizeName

	)

	local key = assert(raw.Keyframes[motor][frame])

	key.CamTargetParent = object and targetModule.reference(object) or false

	if object and worldMode then

		key.CamTargetParent.world = true

	end



	key.PathTangentIn, key.PathTangentOut = nil, nil

	if object then

		if properties.is(motor) then

			targetModule.captureProperty(motor, key)

		else

			targetModule.capture(motor, key, motor.C0)

		end

	else

		key.CamTargetAnchor = nil

		if not properties.is(motor) then

			local parented = not worldMode

				and parenting.keyIsParented(motor, nil, raw.ParentingDefaults[motor])

			key.Parented = parented

			key.WorldCFrame = not parented and world or nil

		end

	end



	key.MasterWorld = key.WorldCFrame and require("masterControl").worldDelta(motor) or nil

	require("graphCurves").invalidate(raw.Keyframes[motor])

	local after = timeline:_snapshotMotorBucket(motor, nil, frame)

	raw.CurrentTime = resume



	local function apply(bucket, alreadyApplied)

		if not motor.Parent then

			return

		end



		if not alreadyApplied then

			local saved = bucket[frame]

			local key = saved and table.clone(saved)

			if key then

				for name, value in key do

					if

						name ~= "Motor"

						and name ~= "Part"

						and name ~= "Template"

						and name ~= "SanitizeName"

					then

						key[name] = require("graphCurves").clone(value)

					end

				end

			end



			timeline:_applyLiveKeyPatch(motor, { [frame] = key or false })

		end



		raw._motorUniform[motor] = nil

		raw.LastPlaybackFrame = nil

		if alreadyApplied and not changingTime and not require("layers").has(raw) then

			if not properties.is(motor) then

				motor:SetAttribute("TrackParent", key.Parented == true)

			end



			state.currentProjectSaved = false

			timeline:RefreshParentingControls(resume)

			require("cameraDisplay").refresh()

			require("motionPath").markDirty()

		else

			refresh(rig)

		end



		if properties.is(motor) then

			targetModule.watchProperty(motor, resume)

		else

			targetModule.watchChild(motor, resume)

		end



		timeline:CreateOrUpdateTimelineKeyframeButton(

			motor.Part1,

			motor,

			frame,

			nil,

			state.UIHelpers.SanitizeName

		)

		timeline:RefreshAllChannelDiamondsForMotor(motor)

	end



	apply(after, true)

	history.record(function()

		apply(before)

	end, function()

		apply(after)

	end, object and "Child Of " .. object.Name or "Clear Child Of", frame)

	return key

end



function targets.openChild(motor, rig)

	if not refs or not refs.Active() or not motor or targetModule.is(motor) then

		return

	end



	local raw = state.Timeline:GetState()

	local link = targetModule.childAt(motor, raw.CurrentTime)

	chooser(

		"EclipseChildOf",

		"CHILD OF",

		motor.Part1.Name .. " follows from frame " .. state.Timeline:TimeToFrame(raw.CurrentTime),

		link and targetModule.resolve(link) or nil,



		function(object)

			return targets.canChild(motor, object)

		end,

		"None . normal parent",



		function(object)

			targets.setChild(motor, rig, object)

		end

	)

end



function targets.selectedRig()

	local bone = state.Axis and state.Axis:GetSelectedBone()

	local object = bone

	if bone and bone:GetAttribute("SourcePartName") == "CamTarget" then

		local source = bone.Parent and bone.Parent:FindFirstChild("EclipseSourceRig")

		if source then

			return source.Value

		end

	end



	for item in state.Rig and state.Rig._selectedItems or {} do

		if item.itemKind == "camtarget" then

			object = item.linkedRigInstance

			break

		end

	end



	local rig = object and cameraRig.owner(object)

	return rig and object == rig:FindFirstChild("CamTarget") and rig or nil

end



local function panelAllowed()

	return refs and refs.Active() and refs.ScreenGui.Enabled and not state.PresentationHidden

end



local function over(frame, point)

	if

		not frame

		or not frame.Parent

		or not frame.Visible

		or require("motion").isFloatingHidden(frame)

	then

		return false

	end



	local p, s = frame.AbsolutePosition, frame.AbsoluteSize

	return point.X >= p.X and point.Y >= p.Y and point.X < p.X + s.X and point.Y < p.Y + s.Y

end



function targets.isPointOverUI(point)

	return over(window and window.frame, point)

		or over(panel and panel.frame, point)

		or over(parenter and not parenter.docked and parenter.frame, point)

end



function targets.cancelPick()

	pickingOwner = false

	picking = nil

end



local function commitPick(object)

	if pickingOwner then

		local ok, accepted = pcall(targets.pickChild, object)

		if not ok then

			require("notification").show("CHILD OF", tostring(accepted):gsub("^.-:%d+: ", ""))

			return false

		end



		if not accepted then

			return false

		end



		pickingOwner = false

		ignorePickedUntil = os.clock() + 0.2

		targets.updateParenter()

		return true

	end



	if pickingChild then

		local target = pickingChild

		if not object or not targets.canChild(target.motor, object) then

			return false

		end



		local ok, err = pcall(targets.setChild, target.motor, target.rig, object)

		if not ok then

			require("notification").show("DYNAMIC PARENTER", (tostring(err):gsub("^.-:%d+: ", "")))

			return false

		end



		pickingChild = nil

		ignorePickedUntil = os.clock() + 0.2

		return true

	end



	local rig = picking

	if not rig or not targets.canParent(rig, object) then

		return false

	end



	local ok, err = pcall(targets.setParent, rig, object)

	if not ok then

		require("notification").show("CAMTARGET", (tostring(err):gsub("^.-:%d+: ", "")))

		return false

	end



	picking = nil

	ignorePickedUntil = os.clock() + 0.2

	return true

end



function targets.beginPick(rig)

	if not panelAllowed() or state.Timeline:GetState().Playing then

		return false

	end



	picking = rig or targets.selectedRig()

	return picking ~= nil

end



function targets.pickTimelineChild(item)

	if not pickingOwner or not panelAllowed() or state.Timeline:GetState().Playing then

		return false

	end



	local motor = targets.trackMotor(item)

	local object = motor and (properties.is(motor) and motor.Rig or motor.Part1)

		or item.linkedRigInstance

	return object ~= nil and commitPick(object)

end



function targets.selectionChanged(selected)

	if not panelAllowed() then

		return false

	end



	if os.clock() < ignorePickedUntil then

		return true

	end



	if not (picking or pickingChild or pickingOwner) or #selected ~= 1 then

		return false

	end



	local object = selected[1]

	return commitPick(object)

end



function targets.input(input, processed)

	if not panelAllowed() then

		return false

	end



	local inputModule = require("userInputService")

	local point = (pickingOwner and not (inputModule.pointerInWidget and inputModule.pointerInWidget()))

			and game:GetService("UserInputService"):GetMouseLocation()

		or inputModule:GetMouseLocation()

	if input.UserInputType == Enum.UserInputType.MouseButton1 and targets.isPointOverUI(point) then

		return true

	end



	if not (picking or pickingChild or pickingOwner) then

		return false

	end



	if

		input.KeyCode == Enum.KeyCode.Escape

		or input.UserInputType == Enum.UserInputType.MouseButton2

	then

		picking = nil

		pickingChild = nil

		pickingOwner = false

		return true

	end



	if input.UserInputType ~= Enum.UserInputType.MouseButton1 then

		return false

	end



	if

		(inputModule.pointerInWidget and inputModule.pointerInWidget())

		or (inputModule.isUIInput and inputModule.isUIInput(input))

		or (inputModule.pointerOverUI and inputModule.pointerOverUI())

	then

		return false

	end



	local bone = state.Axis and state.Axis:GetBoneUnderMouse()

	local object = bone and state.Rig and state.Rig:GetPartFromBone(state.currentRig, bone)



	if pickingOwner then

		if object then

			commitPick(object)

			return true

		end



		local camera = workspace.CurrentCamera

		if not camera then

			return true

		end



		local mouse = game:GetService("UserInputService"):GetMouseLocation()

		local ray = camera:ScreenPointToRay(mouse.X, mouse.Y)

		local params = RaycastParams.new()

		params.FilterType = Enum.RaycastFilterType.Exclude

		local excluded = { camera }

		params.FilterDescendantsInstances = excluded

		for _ = 1, 8 do

			local hit = workspace:Raycast(ray.Origin, ray.Direction * 10000, params)

			if not hit then

				break

			end



			if targets.objectTarget(hit.Instance) then

				commitPick(hit.Instance)

				break

			end



			table.insert(excluded, hit.Instance)

			params.FilterDescendantsInstances = excluded

		end



		return true

	end



	if not object then

		local camera = workspace.CurrentCamera

		if camera then

			local ray = camera:ViewportPointToRay(point.X, point.Y)

			local params = RaycastParams.new()

			params.FilterType = Enum.RaycastFilterType.Exclude

			params.FilterDescendantsInstances = pickingChild

					and { camera, pickingChild.motor.Part1 }

				or { camera, picking }

			local hit = workspace:Raycast(ray.Origin, ray.Direction * 10000, params)

			object = hit and hit.Instance

		end

	end



	if object then

		commitPick(object)

	end



	return true

end



function targets.updateRows()

	local timeline = state.Timeline

	if not timeline then

		return

	end



	local raw = timeline:GetState()

	for button, motor in enableButtons do

		if not button.Parent or not motor.Parent then

			enableButtons[button] = nil

			continue

		end



		local enabled = targetModule.enabledAt(cameraRig.owner(motor), raw.CurrentTime)

		button.Text = enabled and "E" or "D"

		button.TextColor3 = enabled and Color3.fromRGB(97, 255, 197)

			or Color3.fromRGB(255, 198, 103)

		button.Active = not raw.Playing

		button.AutoButtonColor = not raw.Playing

	end



	for button, motor in rowButtons do

		if not button.Parent or not motor.Parent then

			rowButtons[button] = nil

			continue

		end



		button.Visible = preferences.get("CamTargetParentButton") == true

		local key = targetModule.previous(raw.Keyframes[motor], raw.CurrentTime)

		parentingUi.paint(

			button,

			key ~= nil and key.CamTargetParent ~= nil and key.CamTargetParent ~= false

		)

	end

end



function targets.openPanel(rig)

	if not panelAllowed() or not cameraRig.isRig(rig) then

		return false

	end



	manualRig = rig

	dismissed = nil

	targets.updatePanel()

	return panelRig == rig

end



function targets.bindRow(item)

	if item.camTargetParentButton then

		return

	end



	local motor = cameraRig.motor(cameraRig.owner(item.linkedRigInstance), "CamTarget")

	if not motor then

		return

	end



	local toggle = parentingUi.modeButton(item.appearDetails.RightDiv, "CamTargetEnabled")

	toggle.AnchorPoint = Vector2.new(0.5, 0.5)

	toggle.LayoutOrder = -2

	enableButtons[toggle] = motor

	item.camTargetEnabledButton = toggle

	local tooltip = item.rigModule.refs.UIHelpers.hoverDialog

	if tooltip then

		tooltip:latchToInstance(toggle, "Enable / disable camera tracking at this frame")

	end



	table.insert(

		item.connections,

		toggle.MouseButton1Click:Connect(function()

			local rig = cameraRig.owner(motor)

			targets.setEnabled(

				rig,

				not targetModule.enabledAt(rig, state.Timeline:GetState().CurrentTime)

			)

		end)

	)

	local button = parentingUi.modeButton(item.appearDetails.RightDiv, "CamTargetParent")

	button.LayoutOrder = -1

	item.camTargetParentButton = button

	parentingUi.paint(button, false)

	rowButtons[button] = motor

	button.Visible = preferences.get("CamTargetParentButton") == true

	local hover = item.rigModule.refs.UIHelpers.hoverDialog

	if hover then

		hover:latchToInstance(button, "Dynamic Parenter")

	end



	table.insert(

		item.connections,

		button.MouseButton1Click:Connect(function()

			item.rigModule:SetSingleItemSelection(item)

			targets.openPanel(cameraRig.owner(item.linkedRigInstance))

		end)

	)

	targets.updateRows()

end



function targets.closePanel()

	picking = nil

	panelRig = nil

	if panel then

		local old = panel

		panel = nil

		old:close()

	end

end



function targets.setFirstPersonHead(rig, value)

	assert(not edit.blocked(), "Finish the current edit first")

	local timeline = state.Timeline

	local raw = timeline:GetState()

	assert(not raw.Playing, "Pause playback first")

	local source = rig:FindFirstChild("EclipseFPVSource")

	local model = source and source.Value

	if not model then

		local motor = cameraRig.motor(rig, "CamPart")

		local link = motor and targetModule.childAt(motor, math.huge)

		local object = link and targetModule.resolve(link)

		for _, other in state.getAllRigs() do

			if object and object:IsDescendantOf(other) then

				model = other

				break

			end

		end

	end



	assert(model and model.Parent, "The viewmodel for this camera is gone")

	local eye = assert(targetModule.eye(model, value), "Couldn't find that part on the viewmodel")

	local motor = assert(cameraRig.motor(rig, "CamPart"), "Camera is broken")

	if refs then

		refs.Finalize()

	end



	local before = timeline:_snapshotMotorBucket(motor)

	local was = rig:GetAttribute("EclipseFPVHead")

	local link = targetModule.reference(eye)

	for _, key in raw.Keyframes[motor] or {} do

		if key.CamTargetParent then

			key.CamTargetParent = link

		end

	end



	local after = timeline:_snapshotMotorBucket(motor)



	local function apply(bucket, flag)

		if not motor.Parent then

			return

		end



		rig:SetAttribute("EclipseFPVHead", flag)

		timeline:_restoreMotorBucket(motor, bucket)

		raw._motorUniform[motor] = nil

		raw.LastPlaybackFrame = nil

		refresh(rig)

	end



	apply(after, value == true)

	history.record(function()

		apply(before, was)

	end, function()

		apply(after, value == true)

	end, "First person lock")

end



local function ownerRig(object)

	local owner

	for _, rig in state.getAllRigs() do

		if object == rig then

			return rig

		end

		if object:IsDescendantOf(rig) and (not owner or rig:IsDescendantOf(owner)) then

			owner = rig

		end

	end

	return owner

end



local function propertyTransform(rig)

	for _, motor in properties.list(rig, true) do

		if motor.PropertyId == "CFrame" then

			return motor

		end

	end

end



function targets.objectTarget(object)

	if

		typeof(object) == "Instance"

		and (object:IsA("Model") or object:IsA("Tool") or object:IsA("Accessory"))

	then

		local master = object:IsA("Model") and masterModule.get(object)

		object = master and master.Part1

			or object:IsA("Model") and object.PrimaryPart

			or object:FindFirstChild("Handle")

			or object:FindFirstChildWhichIsA("BasePart", true)

	end



	if not object or not object.Parent then

		return nil

	end



	if object:IsA("Motor6D") then

		object = object.Part1

	end



	if

		not object

		or object:GetAttribute("EclipseR6Control")

		or object:GetAttribute("EclipseLimbControl")

		or object:GetAttribute("SourcePartName")

	then

		return nil

	end



	local rig = ownerRig(object)

	local raw = state.Timeline:GetState()

	local motor = raw.MotorByPart[object]

	if

		rig

		and motor

		and not targetModule.is(motor)

		and not properties.is(motor)

		and not (typeof(motor) == "table" and (motor.IsEclipseR6Control or motor.IsEclipseIKHandle))

	then

		return {

			kind = "motor",

			motor = motor,

			rig = rig,

			label = rig.Name

				.. " / "

				.. (

					typeof(motor) == "table"

						and motor.IsEclipseMasterControl

						and "Master Control"

					or object.Name

				),

		}

	end



	if

		object:IsA("BasePart")

		and (not rig or rig == object or not motor)

		and object:IsDescendantOf(workspace)

	then

		local transform = rig == object and propertyTransform(rig)

		return transform

				and { kind = "object", motor = transform, rig = object, label = object.Name }

			or { kind = "pending", object = object, rig = object, label = object.Name }

	end



	return nil

end



function targets.selectedParent()

	local current = targets.parenterTarget()

	local child = current

		and (properties.is(current.motor) and current.rig or current.motor and current.motor.Part1)



	local function valid(object)

		if typeof(object) ~= "Instance" then

			return nil

		end



		if object:IsA("Model") then

			object = (masterModule.get(object) and masterModule.get(object).Part1) or object.PrimaryPart

		end



		if object and object ~= child and targets.objectTarget(object) then

			return object

		end

	end



	local row = state.Rig and state.Rig._lastClickedItem

	if row and state.Rig._selectedItems[row] then

		local motor = targets.trackMotor(row)

		local object = valid(

			motor and (properties.is(motor) and motor.Rig or motor.Part1) or row.linkedRigInstance

		)

		if object then

			return object

		end

	end



	local bone = state.Axis and state.Axis:GetSelectedBone()

	if

		bone

		and not bone:GetAttribute("EclipseLimbControl")

		and not bone:GetAttribute("EclipseR6Control")

	then

		local object = valid(state.Rig and state.Rig:GetPartFromBone(state.currentRig, bone))

		if object then

			return object

		end

	end



	local selected = game:GetService("Selection"):Get()

	if #selected == 1 then

		return valid(selected[1])

	end

end



function targets.parenterTarget()

	if parenterOwner and parenterOwner.rig and parenterOwner.rig.Parent then

		return parenterOwner

	end



	parenterOwner = nil

	return nil

end



local function ensureChild(target)

	if target.kind ~= "pending" then

		return target

	end



	local object = target.object

	local project = require("project")

	project.addObjectToTimeline(object)

	object = require("rigPreview").localOf(object)

	assert(ownerRig(object) == object, "Could not add the picked child to the timeline")

	local motor = propertyTransform(object)

	if not motor then

		properties.enable(object, "CFrame", true, state.Timeline:GetState())

		state.Timeline:CaptureDefaultPoseAdditive(object)

		project.refreshTimelineAfterStructureChange()

		motor = propertyTransform(object)

	end



	assert(motor, "The picked child has no transform track")

	return { kind = "object", motor = motor, rig = object, label = object.Name }

end



function targets.pickChild(object)

	local target = targets.objectTarget(object)

	if not target then

		return false

	end



	parenterOwner = ensureChild(target)

	parenterStamp = nil

	return true

end



local function parentLabel(link, target)

	if typeof(link) == "table" then

		return link.label or "Part"

	end



	if target.kind == "camera" or target.kind == "object" then

		return "World"

	end



	return "Rig parent"

end



local function switchesFor(target)

	local raw = state.Timeline:GetState()

	local motor = target.kind == "camera" and targetModule.ensure(target.rig) or target.motor

	local list = {}

	for _, key in raw.Keyframes[motor] or {} do

		if not key.Disabled and not key.GraphOnly then

			table.insert(list, key)

		end

	end



	table.sort(list, function(a, b)

		return a.Time < b.Time

	end)

	local rows = {}

	local last

	for _, key in list do

		local link = key.CamTargetParent

		local id = typeof(link) == "table" and (link.id .. (link.world and ":world" or ":parent"))

			or (link == false and "none")

			or nil

		if id ~= nil and id ~= last then

			table.insert(rows, {

				frame = key.Frame or state.Timeline:TimeToFrame(key.Time),

				label = parentLabel(link, target),

				world = typeof(link) == "table" and link.world

					or target.kind == "motor" and key.Parented == false and not link,

			})

			last = id

		end

	end



	return rows

end



function targets.setInverse(target, clear)

	if not target then

		return false

	end



	local timeline = state.Timeline

	local raw = timeline:GetState()

	assert(

		not edit.blocked() and not raw.Playing,

		"Pause playback and finish the current edit first"

	)

	local motor = target.kind == "camera" and targetModule.ensure(target.rig) or target.motor

	local previous = motor and targetModule.previous(raw.Keyframes[motor], raw.CurrentTime)

	local object = previous and targetModule.resolve(previous.CamTargetParent)

	if not object then

		return false

	end



	if not clear then

		if target.kind == "camera" then

			targets.setParent(target.rig, object)

		else

			targets.setChild(motor, target.rig, object)

		end



		return true

	end



	if refs then

		refs.Finalize()

	end



	local frame = timeline:TimeToFrame(raw.CurrentTime)

	timeline:ApplyPoseAtTime(target.rig, raw.CurrentTime)

	local before = timeline:_snapshotMotorBucket(motor)

	if not raw.Keyframes[motor][frame] then

		timeline:RecordKeyframeForMotorAtCurrentTime(

			motor.Part1,

			motor,

			motor.C0,

			{ Frame = frame },

			state.UIHelpers.SanitizeName

		)

	end



	raw.Keyframes[motor][frame].CamTargetAnchor = CFrame.identity

	local after = timeline:_snapshotMotorBucket(motor)



	local function apply(bucket)

		timeline:_restoreMotorBucket(motor, bucket)

		require("policy").invalidate(raw.Keyframes[motor])

		require("graphCurves").invalidate(raw.Keyframes[motor])

		raw._motorUniform[motor] = nil

		raw.LastPlaybackFrame = nil

		refresh(target.rig)

		timeline:RefreshAllKeyframeVisuals()

	end



	apply(after)

	history.record(function()

		apply(before)

	end, function()

		apply(after)

	end, "Clear Child Of inverse", frame)

	return true

end



function targets.parenterAction(kind)

	if not state.Timeline or state.Timeline:GetState().Playing then

		return

	end



	local ok, err = pcall(function()

		if kind == "pick" then

			pickingOwner = not pickingOwner

			pickingChild = nil

			picking = nil

			if pickingOwner then

				local selected = game:GetService("Selection"):Get()

				if #selected == 1 and selected[1] ~= chosenParent then

					commitPick(selected[1])

				end

			end

			return

		elseif kind == "selected" then

			chosenParent = assert(

				targets.selectedParent(),

				"Select the parent master control, bone or part first"

			)

			return

		elseif kind == "browse" then

			chooser(

				"EclipseChooseDynamicParent",

				"PARENT",

				"Parent",

				chosenParent,



				function(object)

					local child = targets.parenterTarget()

					return targets.objectTarget(object) ~= nil

						and (not child or targets.canChild(child.motor, object))

				end,

				"None",



				function(object)

					chosenParent = object

					targets.updateParenter()

				end

			)

			return

		end



		local target =

			assert(targets.parenterTarget(), "Pick the child master control, bone or part first")

		if kind == "parent" then

			assert(chosenParent and chosenParent.Parent, "Choose the parent first")

			targets.setChild(target.motor, target.rig, chosenParent)

			pickingOwner = false

		elseif kind == "world" then

			targets.setChild(target.motor, target.rig, nil, nil, true)

		elseif kind == "inverse" or kind == "clearInverse" then

			targets.setInverse(target, kind == "clearInverse")

		end

	end)

	if not ok then

		require("notification").show("DYNAMIC PARENTING", (tostring(err):gsub("^.-:%d+: ", "")))

	end



	parenterStamp = nil

	targets.updateHierarchy()

	targets.updateParenter()

end



function targets.trackMotor(item)

	if item.trackIsMaster and typeof(item.linkedRigInstance) == "Instance" then

		if item.linkedRigInstance:IsA("Model") then

			return masterModule.get(item.linkedRigInstance)

		elseif item.linkedRigInstance:IsA("BasePart") then

			return propertyTransform(item.linkedRigInstance)

		end

	end



	return item.fetchMotor and item:fetchMotor()

end



function targets.switchSpace(motor, rig)

	local link = targetModule.childAt(motor, state.Timeline:GetState().CurrentTime)

	if not link then

		return false

	end



	local parent = targetModule.resolve(link)

	if not parent then

		return false

	end



	targets.setChild(motor, rig, parent, nil, not link.world)

	return true

end



function targets.bindObjectRow(item)

	if not item.trackIsMaster or item.dynamicParentButton then

		return

	end



	local motor = targets.trackMotor(item)

	if not motor then

		return

	end



	local button = parentingUi.modeButton(item.appearDetails.RightDiv, "DynamicParenting")

	button.LayoutOrder = -1

	item.dynamicParentButton = button

	local timeline = state.Timeline

	timeline:RegisterParentingControl(button, motor, function()

		local link = targetModule.childAt(motor, timeline:GetState().CurrentTime)

		button.Visible = link ~= nil

		parentingUi.paint(button, link ~= nil and not link.world)

	end, item.linkedRigInstance)

	table.insert(

		item.connections,

		button.MouseButton1Click:Connect(function()

			targets.switchSpace(motor, item.linkedRigInstance)

		end)

	)

	local hover = item.rigModule.refs.UIHelpers.hoverDialog

	if hover then

		hover:latchToInstance(button, "Parent / World")

	end

end



function targets.updateHierarchy()

	local rig = state.Rig

	if not rig or not rig._hierarchyOrganization then

		hierarchyIndex = nil

		table.clear(hierarchyLinks)

		return

	end



	if rig._rebuilding or rig._batchHold then

		return

	end



	local raw = state.Timeline:GetState()



	local items = rig._organizationItems

	local revision = require("poseCache").revision()

	local index = hierarchyIndex

	if

		not index

		or index.rig ~= rig

		or index.items ~= items

		or index.organization ~= rig._hierarchyOrganization

		or index.keys ~= raw.Keyframes

		or index.revision ~= revision

	then

		index = {

			rig = rig,

			items = items,

			organization = rig._hierarchyOrganization,

			keys = raw.Keyframes,

			revision = revision,

			motors = {},

		}

		for _, item in items or {} do

			local motor = targets.trackMotor(item)

			if motor and targetModule.hasChild(raw.Keyframes[motor]) then

				table.insert(index.motors, motor)

			end

		end



		hierarchyIndex = index

	end



	local now = {}

	local changed = false



	for _, motor in index.motors do

		if motor.Parent then

			local link = targetModule.childAt(motor, raw.CurrentTime)

			local parent = (link and targetModule.resolve(link)) or nil

			if parent then

				now[motor] = parent

			end



			if hierarchyLinks[motor] ~= parent then

				changed = true

			end

		end

	end



	for motor, parent in hierarchyLinks do

		if now[motor] ~= parent then

			changed = true

		end

	end



	if changed and not require("hierarchy").refreshDynamic(rig) then

		return

	end



	hierarchyLinks = now

end



function targets.closeParenter()

	pickingOwner = false

	parenterOwner = nil

	pickingChild = nil

	if parenter then

		local old = parenter

		parenter = nil

		old:close()

	end

end



function targets.openParenter()

	if not refs or not refs.Active() then

		return

	end



	if parenter then

		return

	end



	parenterOwner = nil

	pickingOwner = false

	chosenParent = targets.selectedParent()

	parenter = tool.new(

		refs,

		"EclipseDynamicParenterWindow",

		"DYNAMIC PARENTING",

		Vector2.new(340, 320),

		true,



		function()

			parenter = nil

			pickingChild = nil

			parenterOwner = nil

			pickingOwner = false

		end

	)

	local frame = parenter.frame

	tool.label(frame, "Owner", "", UDim2.fromOffset(12, 68), UDim2.new(1, -92, 0, 20)).TextTruncate =

		Enum.TextTruncate.AtEnd

	tool.button(

		frame,

		"Pick",

		"PICK",

		UDim2.new(1, -72, 0, 68),

		UDim2.fromOffset(60, 20),

		function()

			targets.parenterAction("pick")

		end

	)

	tool.label(frame, "TargetLabel", "Parent", UDim2.fromOffset(12, 34), UDim2.fromOffset(48, 24))

	local browse = tool.button(

		frame,

		"Browse",

		"None",

		UDim2.fromOffset(66, 32),

		UDim2.fromOffset(154, 28),



		function()

			targets.parenterAction("browse")

		end

	)

	browse.TextLabel.TextTruncate = Enum.TextTruncate.AtEnd

	tool.button(

		frame,

		"UseSelected",

		"USE SELECTED",

		UDim2.fromOffset(226, 32),

		UDim2.fromOffset(102, 28),



		function()

			targets.parenterAction("selected")

		end

	)

	tool.button(

		frame,

		"SetInverse",

		"SET INVERSE",

		UDim2.fromOffset(12, 132),

		UDim2.fromOffset(154, 26),



		function()

			targets.parenterAction("inverse")

		end

	)

	tool.button(

		frame,

		"ClearInverse",

		"CLEAR INVERSE",

		UDim2.fromOffset(174, 132),

		UDim2.fromOffset(154, 26),



		function()

			targets.parenterAction("clearInverse")

		end

	)

	tool.button(

		frame,

		"Attach",

		"PARENT",

		UDim2.fromOffset(12, 98),

		UDim2.fromOffset(154, 26),

		function()

			targets.parenterAction("parent")

		end

	)

	tool.button(

		frame,

		"World",

		"UNPARENT",

		UDim2.fromOffset(174, 98),

		UDim2.fromOffset(154, 26),

		function()

			targets.parenterAction("world")

		end

	)

	tool.label(

		frame,

		"Heading",

		"KEYED SWITCHES",

		UDim2.fromOffset(12, 168),

		UDim2.new(1, -100, 0, 18)

	).TextTransparency =

		0.35

	local current = tool.make("Frame", frame, "Current", {

		Position = UDim2.new(1, -90, 0, 166),

		Size = UDim2.fromOffset(78, 20),

		BackgroundTransparency = 1,

	})

	tool.label(current, "Label", "", UDim2.new(), UDim2.fromScale(1, 1)).TextXAlignment =

		Enum.TextXAlignment.Right

	local shell = tool.make("Frame", frame, "Switches", {

		Position = UDim2.fromOffset(12, 190),

		Size = UDim2.new(1, -24, 1, -202),

		BorderSizePixel = 0,

	})

	shell:SetAttribute("ThemeBg", "TopBtn")

	local outline = tool.make(

		"UIStroke",

		shell,

		"Outline",

		{ Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }

	)

	outline:SetAttribute("ThemeStrk", "Strk")

	local list = tool.make("ScrollingFrame", shell, "List", {

		Position = UDim2.fromOffset(4, 4),

		Size = UDim2.new(1, -8, 1, -8),

		CanvasSize = UDim2.new(),

		AutomaticCanvasSize = Enum.AutomaticSize.Y,

		ScrollBarThickness = 3,

		BackgroundTransparency = 1,

		BorderSizePixel = 0,

	})

	tool.make(

		"UIListLayout",

		list,

		"Rows",

		{ Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }

	)

	theme.applyTree(frame)

	parenterStamp = nil

	targets.updateParenter()

end



function targets.toggleParenter()

	if parenter then

		targets.closeParenter()

	else

		targets.openParenter()

	end

end



function targets.updateParenter()

	if not parenter or not parenter.frame.Parent then

		return

	end



	if not state.Timeline then

		return

	end



	local frame = parenter.frame

	local raw = state.Timeline:GetState()

	local target = targets.parenterTarget()

	if pickingChild and not pickingChild.motor.Parent then

		pickingChild = nil

	end



	local frameNumber = state.Timeline:TimeToFrame(raw.CurrentTime)

	local link

	if target then

		local motor = target.kind == "camera" and targetModule.ensure(target.rig) or target.motor

		local key = motor and targetModule.previous(raw.Keyframes[motor], raw.CurrentTime)

		link = key and key.CamTargetParent

		if target.kind == "motor" and not link and key and key.Parented == false then

			link = "world"

		end

	end



	frame.Owner.Text = target and ("Child: " .. target.label) or "Child: None"

	local selected = chosenParent and chosenParent.Parent and targets.objectTarget(chosenParent)

	frame.Browse.TextLabel.Text = selected and selected.label

		or chosenParent and chosenParent.Parent and chosenParent.Name

		or "None"

	frame.Current.Label.Text = "Frame " .. frameNumber

	local pickingValue = pickingChild ~= nil or (picking ~= nil and target and target.kind == "camera")

	frame.Pick.TextLabel.Text = pickingOwner and "CANCEL" or "PICK"

	for _, name in

		{ "Pick", "UseSelected", "Browse", "Attach", "World", "SetInverse", "ClearInverse" }

	do

		local ready = (name == "Pick" or name == "UseSelected" or name == "Browse" or target ~= nil)

			and (name ~= "Attach" or chosenParent ~= nil)

			and not raw.Playing

			and ((name ~= "SetInverse" and name ~= "ClearInverse") or typeof(link) == "table")

		frame[name].Active = ready

		frame[name]:SetAttribute("Ready", ready)

		frame[name].TextLabel.TextTransparency = ready and 0.1 or 0.6

	end



	local motor = target and (target.kind == "camera" and targetModule.ensure(target.rig) or target.motor)

	local count = 0

	for _ in motor and raw.Keyframes[motor] or {} do

		count += 1

	end



	local stamp = tostring(motor)

		.. ":"

		.. count

		.. ":"

		.. tostring(link and (typeof(link) == "table" and link.id or link))

	if stamp == parenterStamp then

		return

	end



	parenterStamp = stamp

	local list = frame.Switches.List

	for _, child in list:GetChildren() do

		if child:IsA("GuiObject") then

			child:Destroy()

		end

	end



	local rows = target and switchesFor(target) or {}

	if #rows == 0 then

		tool.label(list, "Empty", "-", UDim2.new(), UDim2.new(1, -6, 0, 24)).TextTransparency =

			0.45

		theme.applyTree(list)

		return

	end



	for index, row in rows do

		local button = tool.make("TextButton", list, "Switch", {

			Text = "",

			Size = UDim2.new(1, -6, 0, 24),

			BorderSizePixel = 0,

			AutoButtonColor = false,

			BackgroundTransparency = 1,

			LayoutOrder = index,

		})

		local text = tool.label(

			button,

			"Label",

			string.format("Frame %d   ->   %s", row.frame, row.world and "World" or row.label),

			UDim2.fromOffset(7, 0),

			UDim2.new(1, -14, 1, 0)

		)

		text.TextWrapped = false

		text.TextTruncate = Enum.TextTruncate.AtEnd

		button.MouseEnter:Connect(function()

			button.BackgroundTransparency = 0.55

			button.BackgroundColor3 = theme.get("TopBtnHover", Color3.fromRGB(73, 46, 90))

		end)

		button.MouseLeave:Connect(function()

			button.BackgroundTransparency = 1

		end)

		button.Activated:Connect(function()

			if raw.Playing then

				return

			end



			raw.CurrentTime = state.Timeline:FrameToTime(row.frame)

			if state.currentRig then

				state.Timeline:ApplyPoseAtTime(state.currentRig, raw.CurrentTime)

			end



			state.Timeline:UpdatePlayhead()

		end)

	end



	theme.applyTree(list)

end



function targets.updatePanel()

	local timeline = state.Timeline
	local raw = timeline and timeline:GetState()
	if not raw or raw.Exporting or state.LoadingProject then return end

	targets.updateHierarchy()

	targetModule.syncChildren()

	targets.updateParenter()

	targets.updateRows()

	local selected = targets.selectedRig()

	if manualRig ~= selected then

		manualRig = nil

	end



	local rig = panelAllowed() and (picking or selected) or nil

	if preferences.get("CamTargetParentButton") == true and manualRig ~= rig then

		rig = nil

	end



	if rig and (not rig.Parent or rig:GetAttribute("EclipseHideCamTarget") == true) then

		rig = nil

	end



	if dismissed and dismissed ~= rig then

		dismissed = nil

	end



	if dismissed == rig then

		rig = nil

	end



	if rig ~= panelRig then

		local requested, requestedManual = picking, manualRig

		targets.closePanel()

		picking = rig and requested or nil

		manualRig = rig and requestedManual or nil

		if rig then

			panelRig = rig

			panel = tool.new(

				refs,

				"EclipseDynamicParenter",

				"DYNAMIC PARENTER",

				Vector2.new(304, 164),

				false,



				function()

					dismissed = panelRig

					panel = nil

					panelRig = nil

					picking = nil

					manualRig = nil

				end

			)

			local frame = panel.frame

			frame.AnchorPoint = Vector2.one

			frame.Position = UDim2.new(1, -16, 1, -16)

			tool.label(

				frame,

				"Camera",

				rig.Name .. " / CamTarget",

				UDim2.fromOffset(12, 34),

				UDim2.new(1, -24, 0, 20)

			)

			local parent = tool.make("Frame", frame, "Binding", {

				Position = UDim2.fromOffset(12, 62),

				Size = UDim2.new(1, -24, 0, 28),

				BorderSizePixel = 0,

			})

			parent:SetAttribute("ThemeBg", "TopBtn")

			local text =

				tool.label(parent, "Label", "", UDim2.fromOffset(8, 0), UDim2.new(1, -16, 1, 0))

			text.TextWrapped = false

			text.TextTruncate = Enum.TextTruncate.AtEnd



			local function action(callback)

				if state.Timeline:GetState().Playing then

					return

				end



				local ok, err = pcall(callback)

				if not ok then

					require("notification").show("CAMTARGET", (tostring(err):gsub("^.-:%d+: ", "")))

				end

			end



			tool.button(

				frame,

				"Pick",

				"PICK OBJECT",

				UDim2.fromOffset(12, 100),

				UDim2.fromOffset(112, 26),



				function()

					action(function()

						if picking then

							targets.cancelPick()

						else

							targets.beginPick(rig)

						end

					end)

				end

			)

			tool.button(

				frame,

				"Browse",

				"BROWSE",

				UDim2.fromOffset(132, 100),

				UDim2.fromOffset(77, 26),



				function()

					action(function()

						targets.cancelPick()

						targets.openParent(rig)

					end)

				end

			)

			tool.button(

				frame,

				"World",

				"WORLD",

				UDim2.fromOffset(217, 100),

				UDim2.fromOffset(75, 26),



				function()

					action(function()

						targets.cancelPick()

						targets.setParent(rig, nil)

					end)

				end

			)

			tool.label(frame, "Time", "", UDim2.fromOffset(12, 137), UDim2.new(1, -24, 0, 19))

			theme.applyTree(frame)

		end

	end



	if not panel or not rig then

		return

	end



	local raw = state.Timeline:GetState()

	local key = targetModule.previous(raw.Keyframes[targetModule.ensure(rig)], raw.CurrentTime)

	panel.frame.Binding.Label.Text = "Parent: "

		.. (key and key.CamTargetParent and key.CamTargetParent.label or "World")

	panel.frame.Pick.TextLabel.Text = picking and "CANCEL PICK" or "PICK OBJECT"

	panel.frame.Time.Text = "Change at frame " .. state.Timeline:TimeToFrame(raw.CurrentTime)

	for _, name in { "Pick", "Browse", "World" } do

		local button = panel.frame[name]

		button.Active = not raw.Playing

		button:SetAttribute("Ready", not raw.Playing)

	end

end



function targets.init(options)

	if refs == options then

		return

	end



	refs = options

	options.State.CameraTargets = targets

	local connection = game:GetService("RunService").RenderStepped:Connect(function()
		local ancestor = options.AnimatorFrame
		while ancestor do
			if ancestor:IsA("GuiObject") and not ancestor.Visible then return end
			if ancestor:IsA("LayerCollector") and not ancestor.Enabled then return end
			ancestor = ancestor.Parent
		end
		if options.AnimatorFrame.Parent then targets.updatePanel() end
	end)



	local function closeAll()

		connection:Disconnect()

		targets.close()

		targets.closePanel()

		targets.closeParenter()

	end



	options.ScreenGui.Destroying:Once(closeAll)

	options.Plugin.Unloading:Once(closeAll)

	options.AnimatorFrame:GetPropertyChangedSignal("Visible"):Connect(function()

		if not options.AnimatorFrame.Visible then

			targets.close()

			targets.closePanel()

			targets.closeParenter()

		end

	end)

end



return targets

