--!native

-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)

local state = require("state")

local raw = require("rawState").Timeline

local interp = require("interp")

local graphCurves = require("graphCurves")

local http = game:GetService("HttpService")

local targetValue = {}

targetValue.COLOR = Color3.fromRGB(184, 142, 239)

local objects = setmetatable({}, { __mode = "kv" })

local lastWorld = {}

local live = setmetatable({}, { __mode = "k" })



local completedPose, renderingPose



function targetValue.beginPose()

	completedPose = nil

end



function targetValue.completePose(rigs, time)

	if not raw.Playing or raw.Exporting then

		return

	end

	local owners = {}

	for _, rig in rigs do

		owners[rig] = true

	end

	completedPose = { time = time, revision = require("poseCache").revision(), owners = owners }

end



function targetValue.withRenderPose(time, callback)

	local previous = renderingPose

	local pose = completedPose

	if

		raw.Playing

		and not raw.Exporting

		and not state.LoadingProject

		and pose

		and pose.time == time

		and pose.revision == require("poseCache").revision()

	then

		renderingPose = pose

	else

		renderingPose = nil

	end

	local results = table.pack(pcall(callback))

	renderingPose = previous

	if not results[1] then

		error(results[2], 0)

	end

	return table.unpack(results, 2, results.n)

end



function targetValue.is(motor)

	return typeof(motor) == "Instance"

		and motor:IsA("Motor6D")

		and motor:GetAttribute("EclipseCamTarget") == true

end



function targetValue.isAttachment(motor)

	return typeof(motor) == "Instance"

		and motor:GetAttribute("EclipseCameraAttachmentTrack") == true

end



function targetValue.ensureAttachment(rig)

	local root = rig:FindFirstChild("RootPart")

	if not root or not root:FindFirstChild("CamPart") or not root:FindFirstChild("FovPart") then

		return

	end



	local motor = root:FindFirstChild("AttachToPart")

	if not motor then

		local part = Instance.new("Part")

		part.Name = "AttachToPart"

		part.Size = Vector3.one * 0.1

		part.Transparency = 1

		part.CanCollide = false

		part.CanTouch = false

		part.CanQuery = false

		part.CastShadow = false

		part.Parent = rig

		motor = Instance.new("Motor6D")

		motor.Name = "AttachToPart"

		motor.Part0 = root

		motor.Part1 = part

		motor.Parent = root

	end



	motor:SetAttribute("EclipseCameraAttachment", true)

	motor:SetAttribute("EclipseCameraAttachmentTrack", true)

	motor:SetAttribute("EclipseAnimatorDefaultC0", CFrame.identity)

	require("cameraParts").ensureMotor(rig)

	return motor

end



function targetValue.attachmentKey(rig, time)

	local root = rig and rig:FindFirstChild("RootPart")

	local motor = root and root:FindFirstChild("AttachToPart")

	if not motor or not targetValue.isAttachment(motor) or motor:GetAttribute("EclipseDisabled") then

		return

	end



	local bucket = require("layers").metadataBucket(raw, motor, time, "CamAttachTarget")

	local key = targetValue.previous(bucket, time)



	if key and key.Time <= time and key.CamAttachTarget ~= nil then

		return key, motor

	end

end



function targetValue.attachmentObject(rig, time)

	local key = targetValue.attachmentKey(rig, time or raw.CurrentTime)

	local object = key and targetValue.resolve(key.CamAttachTarget)

	if

		object

		and object.Parent

		and (object:IsA("BasePart") or object:IsA("Bone"))

		and not object:IsDescendantOf(rig)

	then

		return object, key.CamAttachTarget

	end

end



local attaching = {}



function targetValue.attachmentFrame(rig, time)

	local object, link = targetValue.attachmentObject(rig, time)

	if not object or attaching[rig] then

		return

	end



	local motor = rig.RootPart:FindFirstChild("AttachToPart")

	local offset = require("pivotSpace").get(motor) or Vector3.zero

	local cameraRig = require("cameraRig")

	local camera = cameraRig.owner(object)

	if camera and camera:FindFirstChild("CamPart") ~= object then

		camera = nil

	end

	local function attached(world)

		if camera then

			attaching[rig] = true

			local ok, result = xpcall(function()

				local depth = camera:GetAttribute("EclipseCameraTransferRig") and 0

					or cameraRig.DEPTH

				return targetValue.frame(camera, world * CFrame.new(0, 0, -depth), time)

			end, debug.traceback)

			attaching[rig] = nil

			if not ok then

				error(result, 0)

			end

			world = result

		end

		return world * CFrame.new(offset)

	end

	if time == nil then

		local world = camera and cameraRig.poseFrame(camera)

			or object:IsA("Bone") and object.TransformedWorldCFrame

			or object.CFrame

		return attached(world)

	end



	local parenting = require("parenting")

	local worldAt = parenting.newEvaluator(

		{},

		raw.Keyframes,

		raw.DefaultPose,

		raw.DefaultWorldPose,

		raw.ParentingDefaults,



		function(motor, at)

			return state.Timeline:EvaluateMotorC0(motor, at)

		end

	).worldAt

	return attached(targetValue.linkWorld(link, time, targetValue.parentSampler(worldAt)))

end



function targetValue.hasAttachment(rig, keys)

	local root = rig:FindFirstChild("RootPart")

	local motor = root and root:FindFirstChild("AttachToPart")

	for _, key in motor and (keys or raw.Keyframes)[motor] or {} do

		if key.CamAttachTarget ~= nil then

			return true

		end

	end



	return false

end



function targetValue.ensure(rig)

	targetValue.ensureAttachment(rig)

	local root = rig:FindFirstChild("RootPart")

	if not root or not root:FindFirstChild("CamPart") or not root:FindFirstChild("FovPart") then

		return

	end



	local motor = root:FindFirstChild("CamTarget")

	if motor then

		return motor

	end



	local part = Instance.new("Part")

	part.Name = "CamTarget"

	part.Size = Vector3.one * 0.45

	part.Transparency = 1

	part.CanCollide = false

	part.CanTouch = false

	part.CanQuery = false

	part.CastShadow = false

	part.Parent = rig

	motor = Instance.new("Motor6D")

	motor.Name = "CamTarget"

	motor.Part0 = root

	motor.Part1 = part

	motor.C0 = root.CamPart.C0 * CFrame.new(0, 0, -2)

	motor.Parent = root

	motor:SetAttribute("EclipseCamTarget", true)

	motor:SetAttribute("EclipseAnimatorDefaultC0", motor.C0)

	part.CFrame = root.CFrame * motor.C0

	return motor

end



local function path(object, root)

	local out = {}

	while object and object ~= root do

		local parent = object.Parent

		if not parent then

			return

		end



		local index = 0

		for _, child in parent:GetChildren() do

			if child.Name == object.Name and child.ClassName == object.ClassName then

				index += 1

			end



			if child == object then

				break

			end

		end



		table.insert(out, 1, { name = object.Name, class = object.ClassName, index = index })

		object = parent

	end



	return object == root and out or nil

end



local function walk(root, steps)

	for _, step in steps or {} do

		local count, found = 0, nil

		for _, child in root:GetChildren() do

			if child.Name == step.name and child.ClassName == step.class then

				count += 1

				if count == step.index then

					found = child

					break

				end

			end

		end



		if not found then

			return

		end



		root = found

	end



	return root

end



function targetValue.reference(object, owner)

	if not object then

		return false

	end



	object = require("rigPreview").localOf(object)

	owner = owner and require("rigPreview").localOf(owner)

	local original = require("rigPreview").original(object)

	assert(object:IsA("BasePart") or object:IsA("Bone"), "Choose a part or bone")

	local id = object:GetAttribute("EclipseCameraTargetId")

		or original:GetAttribute("EclipseCameraTargetId")

	if not id then

		id = http:GenerateGUID(false)

	end

	object:SetAttribute("EclipseCameraTargetId", id)

	if original ~= object then

		original:SetAttribute("EclipseCameraTargetId", id)

	end



	local rigId, steps

	for _, rig in owner and { owner } or state.getAllRigs() do

		if object == rig or object:IsDescendantOf(rig) then

			rigId = rig:GetAttribute("EclipseTrackId")

			if not rigId then

				rigId = http:GenerateGUID(false)

				rig:SetAttribute("EclipseTrackId", rigId)

			end



			steps = path(object, rig)

			break

		end

	end



	local link = {

		id = id,

		rigId = rigId,

		path = steps,

		scene = path(original, workspace),

		rest = object:IsA("Bone") and object.TransformedWorldCFrame or object.CFrame,

		label = object.Name,

	}

	objects[link] = object

	return link

end



local misses = {}



local function within(object, id)

	local node = object

	while node and node ~= game do

		if node:GetAttribute("EclipseTrackId") == id then

			return true

		end



		node = node.Parent

	end



	return false

end



local function tagged(object, link)

	return object ~= nil

		and object:GetAttribute("EclipseCameraTargetId") == link.id

		and (not link.rigId or within(object, link.rigId))

end



function targetValue.resolve(link)

	if typeof(link) ~= "table" then

		return

	end



	local object = objects[link]

	if object and object:IsDescendantOf(workspace) and tagged(object, link) then

		return require("rigPreview").localOf(object)

	end



	local scene = link.scene and walk(workspace, link.scene) or nil

	object = if tagged(scene, link) then scene else nil

	local fallback

	if not object then

		for _, rig in state.getAllRigs() do

			if link.rigId and rig:GetAttribute("EclipseTrackId") == link.rigId then

				local found = walk(rig, link.path)

				if tagged(found, link) then

					object = found

					break

				end



				fallback = fallback or found

			end

		end

	end



	if not object and link.id and (misses[link.id] or 0) < os.clock() then

		local matches = {}

		for _, candidate in workspace:GetDescendants() do

			if (candidate:IsA("BasePart") or candidate:IsA("Bone")) and tagged(candidate, link) then

				table.insert(matches, candidate)

			end

		end



		if #matches == 1 then

			object = matches[1]

		else

			misses[link.id] = os.clock() + 2

		end

	end



	object = object or fallback or scene

	if object and link.id then

		objects[link] = object

	end



	return object and require("rigPreview").localOf(object)

end



function targetValue.retargetKey(key, rig, sequence)

	local authored = sequence:GetAttribute("EclipseAuthoredRigId")

	if not authored then

		return

	end

	for _, field in { "CamTargetParent", "CamAttachTarget" } do

		local link = key[field]

		if type(link) == "table" and not link.world and link.rigId == authored and link.path then

			local object = walk(rig, link.path)

			if

				object

				and (object:IsA("BasePart") or object:IsA("Bone"))

				and (authored ~= rig:GetAttribute("EclipseTrackId") or targetValue.resolve(link) ~= object)

			then

				key[field] = targetValue.reference(object, rig)

			end

		end

	end

	if type(key.PhysicsLead) == "table" then

		targetValue.retargetKey(key.PhysicsLead, rig, sequence)

	end

end



local rigidLayouts = setmetatable({}, { __mode = "k" })



local function rigidLayout(root)

	local entry = rigidLayouts[root]

	if entry and not entry.dirty then

		return entry.links

	end



	if entry then

		for _, connection in entry.connections do

			connection:Disconnect()

		end

	end



	entry = { links = {}, connections = {}, dirty = false }

	rigidLayouts[root] = entry



	local function dirty()

		entry.dirty = true

	end



	local function watch(signal)

		table.insert(entry.connections, signal:Connect(dirty))

	end



	local function edge(a, b, joint, kind)

		if not a or not b or a == b or not a:IsA("BasePart") or not b:IsA("BasePart") then

			return

		end



		local link = { a = a, b = b, joint = joint, kind = kind }

		if kind == "constraint" then

			link.offset = a.CFrame:ToObjectSpace(b.CFrame)

		end



		entry.links[a] = entry.links[a] or {}

		table.insert(entry.links[a], link)

		entry.links[b] = entry.links[b] or {}

		table.insert(entry.links[b], link)

	end



	for _, object in require("rigTraversal").rigDescendants(root) do

		if object:IsA("Weld") or object:IsA("ManualWeld") or object:IsA("WeldConstraint") then

			for _, property in { "Part0", "Part1", "Enabled" } do

				watch(object:GetPropertyChangedSignal(property))

			end



			if object.Enabled then

				edge(

					object.Part0,

					object.Part1,

					object,

					object:IsA("WeldConstraint") and "constraint" or "joint"

				)

			end

		elseif object:IsA("RigidConstraint") then

			for _, property in { "Attachment0", "Attachment1", "Enabled" } do

				watch(object:GetPropertyChangedSignal(property))

			end



			local a, b = object.Attachment0, object.Attachment1

			if a then

				watch(a.AncestryChanged)

			end



			if b then

				watch(b.AncestryChanged)

			end



			if object.Enabled and a and b then

				edge(a.Parent, b.Parent, object, "attachment")

			end

		end

	end



	watch(root.DescendantAdded)

	watch(root.DescendantRemoving)

	table.insert(

		entry.connections,

		root.Destroying:Connect(function()

			for _, connection in entry.connections do

				connection:Disconnect()

			end



			rigidLayouts[root] = nil

		end)

	)

	return entry.links

end



local function rigidLayoutsFor(object)

	local layouts, roots = {}, {}

	for _, rig in state.getAllRigs() do

		if not roots[rig] then

			roots[rig] = true

			table.insert(layouts, rigidLayout(rig))

		end

	end



	local owner = object:FindFirstAncestorOfClass("Model") or object

	if not roots[owner] then

		table.insert(layouts, rigidLayout(owner))

	end



	return layouts

end



local function rigidWorld(object, time, worldAt)

	if not worldAt or not object:IsA("BasePart") then

		return nil

	end



	local layouts = rigidLayoutsFor(object)

	local visited = {}



	local function resolve(part)

		if not part.Parent or visited[part] then

			return nil

		end



		visited[part] = true

		local motor = raw.MotorByPart[part]

		if motor then

			return worldAt(motor, time)

		end



		for _, links in layouts do

			for _, link in links[part] or {} do

				local joint = link.joint

				if not joint.Parent or not joint.Enabled then

					continue

				end



				local parent = part == link.b and link.a or link.b

				local frame = resolve(parent)

				if frame then

					local offset = link.offset

					if link.kind == "joint" then

						offset = joint.C0 * joint.C1:Inverse()

					elseif link.kind == "attachment" then

						offset = joint.Attachment0.CFrame * joint.Attachment1.CFrame:Inverse()

					end



					return frame * (part == link.b and offset or offset:Inverse())

				end

			end

		end



		return nil

	end



	return resolve(object)

end



function targetValue.dependsOn(object, motor, time)

	if not object then

		return false

	end



	local properties = require("properties")

	local parenting = require("parenting")

	local child = properties.is(motor) and motor.Rig or motor.Part1

	local layouts, seen = rigidLayoutsFor(object), {}



	local function visit(part)

		if not part or not part.Parent then

			return false

		end



		if part == child or part:IsDescendantOf(child) then

			return true

		end



		if seen[part] then

			return false

		end



		seen[part] = true

		local joint = raw.MotorByPart[part]

		if joint then

			local link = targetValue.childAt(joint, time)

			if link then

				if not link.world and visit(targetValue.resolve(link)) then

					return true

				end

			elseif not properties.is(joint) and visit(parenting.realPart0(joint)) then

				return true

			end

		end



		local ancestor = part

		while ancestor and ancestor ~= workspace do

			for _, property in properties.list(ancestor, true, true) do

				if

					property.PropertyId == "CFrame" and not property:GetAttribute("EclipseDisabled")

				then

					local link = targetValue.childAt(property, time)

					if link and not link.world and visit(targetValue.resolve(link)) then

						return true

					end

				end

			end

			ancestor = ancestor.Parent

		end



		for _, links in layouts do

			for _, link in links[part] or {} do

				if

					link.joint.Parent

					and link.joint.Enabled

					and visit(part == link.b and link.a or link.b)

				then

					return true

				end

			end

		end



		if part:IsA("Bone") then

			return visit(part.Parent)

		end



		return false

	end



	return visit(object)

end



local samplingProperties = {}



local propertyEvaluation



local function propertyWorld(object, time)

	if not object:IsA("BasePart") or samplingProperties[object] then

		return nil

	end

	local cached = propertyEvaluation and propertyEvaluation[object]

	if cached and cached[time] ~= nil then

		return cached[time] or nil

	end

	local properties = require("properties")

	for _, motor in properties.list(object, true, true) do

		if motor.PropertyId ~= "CFrame" or motor:GetAttribute("EclipseDisabled") then

			continue

		end

		local bucket = raw.Keyframes[motor]

		if not next(bucket or {}) then

			continue

		end

		samplingProperties[object] = true

		local ok, value = pcall(function()

			if targetValue.hasChild(bucket) then

				return targetValue.childWorld(time, bucket, function(key)

					return properties.decode(motor, key.C0, key.PropertyValue)

				end)

			end

			local timeline = state.Timeline

			local loopEnd = timeline and timeline:IsLooping() and timeline:GetPlaybackEndTime() or nil

			return properties.evaluate(motor, bucket, time, loopEnd)

		end)

		samplingProperties[object] = nil

		if not ok then

			error(value, 0)

		end

		if propertyEvaluation then

			cached = cached or {}

			propertyEvaluation[object] = cached

			cached[time] = value or false

		end

		return value

	end

	return nil

end



function targetValue.linkWorld(link, time, worldAt)

	if typeof(link) ~= "table" or link.world == true then

		return CFrame.identity

	end



	local object = targetValue.resolve(link)

	if not object then

		return lastWorld[link.id] or link.rest or CFrame.identity

	end



	local motor = raw.MotorByPart[object]

	local world = motor and worldAt and worldAt(motor, time)

		or propertyWorld(object, time)

		or rigidWorld(object, time, worldAt)

		or object:IsA("Bone") and object.TransformedWorldCFrame

		or object.CFrame

	lastWorld[link.id] = world

	return world

end



local poseMode = require("poseCache")

local indexes = setmetatable({}, { __mode = "k" })



local function keyIndex(bucket)

	if not bucket then

		return nil

	end



	local revision = poseMode.revision()

	local entry = indexes[bucket]

	if entry and entry.revision == revision then

		return entry

	end



	entry = { revision = revision, keys = {}, enabled = {}, hasChild = false }

	for _, key in bucket do

		if key.Disabled then

			continue

		end



		if

			type(key.Time) ~= "number"

			or key.Time ~= key.Time

			or math.abs(key.Time) == math.huge

		then

			entry.invalid = true

			continue

		end



		local row = { key = key, time = key.Time }

		if not key.GraphOnly then

			table.insert(entry.keys, row)

			entry.hasChild = entry.hasChild or not not key.CamTargetParent

		end



		if typeof(key.CamTargetEnabled) == "boolean" then

			table.insert(entry.enabled, row)

		end

	end



	for _, rows in { entry.keys, entry.enabled } do

		table.sort(rows, function(a, b)

			return a.time < b.time

		end)

		for n = 2, #rows do

			if rows[n].time == rows[n - 1].time then

				entry.invalid = true

				break

			end

		end

	end



	indexes[bucket] = entry

	return entry

end



function targetValue.previous(bucket, time)

	local entry = keyIndex(bucket)

	if entry and not entry.invalid then

		local p, n = interp.search(entry.keys, time)

		return entry.keys[p] and entry.keys[p].key, entry.keys[n] and entry.keys[n].key

	end



	local previous, following

	for _, key in bucket or {} do

		if key.Disabled or key.GraphOnly then

			continue

		end



		if key.Time <= time and (not previous or key.Time > previous.Time) then

			previous = key

		end



		if key.Time >= time and (not following or key.Time < following.Time) then

			following = key

		end

	end



	return previous, following

end



local sampling = {}



local function canSharePropertySamples(rig, context)

	if context.eligible[rig] ~= nil then

		return context.eligible[rig]

	end



	local source = require("limbIk").getRig(rig)

	local eligible = source ~= nil

	for _, motor in source and source.motors or {} do

		local seen = {}

		local current = motor

		while current and not seen[current] do

			seen[current] = true

			local part = require("parenting").realPart0(current)

			if part and (typeof(part) ~= "Instance" or not part:IsDescendantOf(rig)) then

				eligible = false

				break

			end



			if targetValue.hasChild(raw.Keyframes[current]) then

				eligible = false

			end



			if not eligible then

				break

			end



			current = part and raw.MotorByPart[part]

		end



		if not eligible then

			break

		end

	end



	context.eligible[rig] = eligible

	return eligible

end



function targetValue.propertySampleCache()

	return { poses = {}, eligible = {} }

end



function targetValue.invalidatePropertySamples(context, target)

	if not context then

		return

	end



	for rig in context.poses do

		if rig == target or rig:IsDescendantOf(target) or target:IsDescendantOf(rig) then

			context.poses[rig] = nil

		end

	end

end



function targetValue.parentSampler(worldAt, propertySamples)

	local sampled, owners = {}, {}



	local function parentAt(parent, sampleTime)

		local rig = owners[parent]

		if rig == nil then

			rig = false

			for _, candidate in state.getAllRigs() do

				if parent.Part1:IsDescendantOf(candidate) then

					rig = candidate

					break

				end

			end



			owners[parent] = rig

		end



		 

		 

		if renderingPose and renderingPose.time == sampleTime and renderingPose.owners[rig] then

			return require("parenting").worldOf(parent, raw.MotorByPart)

		end



		if rig and state.Timeline and state.Timeline.EvaluateMotorC0 then

			if sampling[rig] and sampling[rig][sampleTime] then

				return worldAt(parent, sampleTime)

			end



			local cache = propertySamples

					and canSharePropertySamples(rig, propertySamples)

					and propertySamples.poses

				or sampled

			cache[rig] = cache[rig] or {}

			local atTime = cache[rig][sampleTime]

			if not atTime then

				atTime = {}

				cache[rig][sampleTime] = atTime

			end



			local poses = atTime[parent]

			if poses == nil then

				local active = sampling[rig] or {}

				sampling[rig] = active

				active[sampleTime] = true

				local ok, result = xpcall(function()

					return require("limbIk").evaluate(rig, sampleTime, function(motor, at)

						return state.Timeline:EvaluateMotorC0(motor, at)

					end, parent)

				end, debug.traceback)

				active[sampleTime] = nil

				if next(active) == nil then

					sampling[rig] = nil

				end



				if not ok then

					error(result, 0)

				end



				poses = result or false

				atTime[parent] = poses

			end



			if poses and poses[parent] then

				return poses[parent]

			end

		end



		return worldAt(parent, sampleTime)

	end



	return parentAt

end



local function blendValues(time, bucket, keyWorld, parentAt, worldFrameAt, owner)

	local function frameAt(link, at, anchor)

		if link and link.world and worldFrameAt then

			return worldFrameAt(at)

		end



		if

			owner

			and link

			and not link.world

			and targetValue.dependsOn(targetValue.resolve(link), owner, at)

		then

			return anchor or link.rest or CFrame.identity

		end



		return targetValue.linkWorld(link, at, parentAt)

	end



	local a, b = targetValue.previous(bucket, time)

	local active = a and a.CamTargetParent or false

	local activeAnchor = a and a.CamTargetAnchor

	local frame = frameAt(active, time, activeAnchor)

	local converted = {}



	local function convert(key)

		if not key then

			return

		end



		local copy = table.clone(key)

		local world = keyWorld(key)

		if key.CamTargetParent then

			local anchor = key.CamTargetParent.world and worldFrameAt and key.MasterWorld

				or key.CamTargetAnchor

			world = frameAt(key.CamTargetParent, key.Time, key.CamTargetAnchor)

				* (anchor or CFrame.identity):Inverse()

				* world

		end



		copy.C0 = frameAt(active, key.Time, activeAnchor):ToObjectSpace(world)

		copy.Channels = nil

		copy.GraphCurves = nil

		copy.PathTangentIn = nil

		copy.PathTangentOut = nil

		converted[key.Frame or key.Time] = copy

		return copy

	end



	convert(a)

	convert(b)

	local before, after

	local entry = keyIndex(bucket)

	if entry and not entry.invalid then

		local p, n = interp.search(entry.keys, time)

		before = entry.keys[p - 1] and entry.keys[p - 1].key

		after = entry.keys[n + 1] and entry.keys[n + 1].key

	else

		for _, key in bucket do

			if key.Disabled or key.GraphOnly then

				continue

			end



			if a and key.Time < a.Time and (not before or key.Time > before.Time) then

				before = key

			end



			if b and key.Time > b.Time and (not after or key.Time < after.Time) then

				after = key

			end

		end

	end



	convert(before)

	convert(after)

	local pose

	if a and b and a ~= b then

		pose = interp.cframe(

			converted,

			converted[a.Frame or a.Time],

			converted[b.Frame or b.Time],

			(time - a.Time) / (b.Time - a.Time),

			"C0"

		)

	else

		local key = a or b

		pose = key and converted[key.Frame or key.Time].C0

	end



	return frame, pose

end



local function blend(...)

	if propertyEvaluation then

		return blendValues(...)

	end

	propertyEvaluation = {}

	local result = table.pack(pcall(blendValues, ...))

	propertyEvaluation = nil

	if not result[1] then

		error(result[2], 0)

	end

	return table.unpack(result, 2, result.n)

end



function targetValue.evaluate(motor, time, keys, defaults, worldAt, parentAt)

	local frame, pose = blend(time, keys[motor] or {}, function(key)

		return motor.Part0.CFrame * (key.C0 or defaults[motor] or motor.C0) * motor.C1:Inverse()

	end, parentAt or targetValue.parentSampler(worldAt), nil, motor)

	return frame

		* (

			pose

			or frame:ToObjectSpace(

				motor.Part0.CFrame * (defaults[motor] or motor.C0) * motor.C1:Inverse()

			)

		)

end



function targetValue.hasChild(bucket)

	local entry = keyIndex(bucket)

	if entry and not entry.invalid then

		return entry.hasChild

	end



	for _, key in bucket or {} do

		if key.CamTargetParent and not key.Disabled and not key.GraphOnly then

			return true

		end

	end



	return false

end



function targetValue.childAt(motor, time)

	if targetValue.is(motor) or not targetValue.hasChild(raw.Keyframes[motor]) then

		return nil

	end



	local key = targetValue.previous(raw.Keyframes[motor], time)

	return key and key.CamTargetParent or nil

end



function targetValue.evaluateChild(time, bucket, keyWorld, worldAt, parentAt, worldFrameAt, owner)

	local frame, pose = blend(

		time,

		bucket,

		keyWorld,

		parentAt or targetValue.parentSampler(worldAt),

		worldFrameAt,

		owner

	)

	return pose and frame * pose

end



function targetValue.cameraPart(model)

	for _, item in model:GetDescendants() do

		if item.Name ~= "Render_Target" then

			continue

		end



		if

			item:IsA("ObjectValue")

			and item.Value

			and (item.Value:IsA("BasePart") or item.Value:IsA("Bone"))

		then

			return item.Value

		end



		if item:IsA("StringValue") and item.Parent:IsA("BasePart") then

			return item.Parent

		end

	end



	local named = model:FindFirstChild("CameraPart", true)

	if named and named:IsA("BasePart") then

		return named

	end



	return nil

end



function targetValue.eye(model, head)

	if head then

		local part = model:FindFirstChild("Head", true)

		if part and (part:IsA("BasePart") or part:IsA("Bone")) then

			return part

		end

	end



	local explicit = targetValue.cameraPart(model)

	if explicit then

		return explicit

	end



	local root = model:FindFirstChild("HumanoidRootPart")

	if root and root:IsA("BasePart") then

		return root

	end



	return model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)

end



local followed = setmetatable({}, { __mode = "k" })



local function objectWorld(object)

	local motor = raw.MotorByPart[object]

	if motor then

		return require("parenting").worldOf(motor, raw.MotorByPart)

	end



	return object:IsA("Bone") and object.TransformedWorldCFrame or object.CFrame

end



function targetValue.captureChildLock(motor, world)

	local link = targetValue.childAt(motor, raw.CurrentTime)

	local object = link and not link.world and targetValue.resolve(link)

	if not object or targetValue.dependsOn(object, motor, raw.CurrentTime) then

		return nil

	end



	return { object = object, relative = objectWorld(object):ToObjectSpace(world) }

end



function targetValue.restoreChildLock(motor, lock)

	if not lock or not lock.object.Parent then

		return nil

	end



	local world = objectWorld(lock.object)

	followed[motor] = {

		object = lock.object,

		world = world,

		master = require("masterControl").worldDelta(motor) or CFrame.identity,

	}

	return world * lock.relative

end



local function follow(motor, from, to, carried)

	local parenting = require("parenting")

	local parent = raw.MotorByPart[parenting.realPart0(motor)]

	local base = parent and parenting.worldOf(parent, raw.MotorByPart) or motor.Part0.CFrame

	motor.C0 = base:Inverse()

		* to

		* from:Inverse()

		* (carried or CFrame.identity):Inverse()

		* base

		* motor.C0

	state.lastCFrames[motor] = motor.C0

end



function targetValue.appliedChildren(motors, time, evaluator)

	for motor, entry in followed do

		if not entry.property then

			followed[motor] = nil

		elseif entry.time == time and entry.object.Parent then

			entry.world = objectWorld(entry.object)

		end

	end



	if raw.Playing and not evaluator then

		return

	end



	local parentAt = evaluator.parentAt or targetValue.parentSampler(evaluator.worldAt)

	for _, motor in motors do

		if

			(

				typeof(motor) ~= "Instance"

				and not (

					typeof(motor) == "table"

					and (

						motor.IsEclipseR6Control

						or motor.IsEclipseMasterControl

						or motor.IsEclipseBoneMotor

					)

				)

			) or not evaluator.childAt(motor, time)

		then

			continue

		end



		local link = targetValue.childAt(motor, time)

		local object = link and not link.world and targetValue.resolve(link)

		if

			not object

			or not object:IsDescendantOf(workspace)

			or targetValue.dependsOn(object, motor, time)

		then

			continue

		end



		local evaluated = targetValue.linkWorld(link, time, parentAt)

		local actual = objectWorld(object)

		if

			(evaluated.Position - actual.Position).Magnitude > 1e-4

			or evaluated.LookVector:Dot(actual.LookVector) < 0.99999

			or evaluated.UpVector:Dot(actual.UpVector) < 0.99999

		then

			follow(motor, evaluated, actual)

		end



		followed[motor] = {

			object = object,

			world = actual,

			master = require("masterControl").worldDelta(motor) or CFrame.identity,

		}

	end

end



function targetValue.watchChild(motor, time)

	local link = targetValue.childAt(motor, time)

	local object = link and not link.world and targetValue.resolve(link)

	followed[motor] = object

			and not targetValue.dependsOn(object, motor, time)

			and {

				object = object,

				world = objectWorld(object),

				master = require("masterControl").worldDelta(motor) or CFrame.identity,

			}

		or nil

end



function targetValue.watchProperty(motor, time)

	if math.abs(time - raw.CurrentTime) > 1e-6 then

		return

	end



	local link = targetValue.childAt(motor, time)

	local object = link and not link.world and targetValue.resolve(link)

	if not object or targetValue.dependsOn(object, motor, time) then

		followed[motor] = nil

		return

	end



	followed[motor] = { object = object, world = objectWorld(object), property = true, time = time }

end



function targetValue.remapLive(mapping)

	for id, object in objects do

		if mapping[object] then

			objects[id] = mapping[object]

		end

	end



	for motor, entry in followed do

		if mapping[motor] or mapping[entry.object] then

			followed[motor] = nil

		end

	end



	table.clear(live)

	table.clear(lastWorld)

end



function targetValue.releaseRig(rig)

	for motor in followed do

		local part = motor.Part1

		if

			motor.Parent == rig

			or typeof(part) == "Instance" and (part == rig or part:IsDescendantOf(rig))

		then

			followed[motor] = nil

		end

	end



	live[rig] = nil

end



function targetValue.syncChildren()

	if raw.Playing or raw.Exporting or state.LoadingProject then

		return

	end



	for motor, entry in followed do

		if

			not motor.Parent

			or not entry.object.Parent

			or targetValue.dependsOn(entry.object, motor, raw.CurrentTime)

		then

			followed[motor] = nil

			continue

		end



		local world = objectWorld(entry.object)

		local master = not entry.property

			and (require("masterControl").worldDelta(motor) or CFrame.identity)

		if world ~= entry.world or master and master ~= entry.master then

			if entry.property then

				require("properties").setValue(motor, world * entry.world:Inverse() * motor.C0)

				state.lastCFrames[motor] = motor.C0

			else

				follow(motor, entry.world, world, master * (entry.master or master):Inverse())

			end



			entry.world = world

			entry.master = master

		end

	end

end



function targetValue.enabledAt(rig, time)

	if rig:GetAttribute("EclipseTrackTarget") == false then

		return false

	end



	local motor = rig.RootPart:FindFirstChild("CamTarget")

	local latest

	local source = require("layers").metadataBucket(raw, motor, time, "CamTargetEnabled")

	local entry = keyIndex(source)

	if entry and not entry.invalid then

		local p = interp.search(entry.enabled, time)

		latest = entry.enabled[p] and entry.enabled[p].key

	else

		for _, key in source or {} do

			if

				not key.Disabled

				and typeof(key.CamTargetEnabled) == "boolean"

				and key.Time <= time

				and (not latest or key.Time > latest.Time)

			then

				latest = key

			end

		end

	end



	if latest then

		return latest.CamTargetEnabled

	end



	local value = rig:GetAttribute("EclipseCamTargetDefaultEnabled")

	if value ~= nil then

		return value

	end



	return rig:GetAttribute("EclipseTrackTarget") == true

end



local function evaluatorWorld()

	local parenting = require("parenting")

	if state.Timeline and state.Timeline.EvaluateMotorC0 then

		return parenting.newEvaluator(

			{},

			raw.Keyframes,

			raw.DefaultPose,

			raw.DefaultWorldPose,

			raw.ParentingDefaults,



			function(parent, time)

				return state.Timeline:EvaluateMotorC0(parent, time)

			end

		).worldAt

	end



	return function(parent)

		return parenting.worldOf(parent, raw.MotorByPart)

	end

end



local function captureParentAt(time)

	if

		not raw.Exporting

		and not state.LoadingProject

		and type(time) == "number"

		and math.abs(time - raw.CurrentTime) < 1e-7

	then

		local parenting = require("parenting")

		return function(parent)

			return parenting.worldOf(parent, raw.MotorByPart)

		end

	end



	return targetValue.parentSampler(evaluatorWorld())

end



function targetValue.captureProperty(motor, key)

	if key.CamTargetParent == nil then

		local previous = targetValue.previous(raw.Keyframes[motor], key.Time - 1e-7)

		if not (previous and previous.CamTargetParent) then

			return

		end



		key.CamTargetParent = previous.CamTargetParent

	end



	if not key.CamTargetParent then

		key.CamTargetAnchor = nil

		return

	end



	key.CamTargetAnchor = targetValue.linkWorld(key.CamTargetParent, key.Time, captureParentAt(key.Time))

end



function targetValue.childWorld(time, bucket, keyWorld, propertySamples)

	local worldAt = evaluatorWorld()

	return targetValue.evaluateChild(

		time,

		bucket,

		keyWorld,

		worldAt,

		targetValue.parentSampler(worldAt, propertySamples)

	)

end



function targetValue.captureChild(motor, key, c0)

	if key.CamTargetParent == nil then

		local previous = targetValue.previous(raw.Keyframes[motor], key.Time - 1e-7)

		if not (previous and previous.CamTargetParent) then

			return

		end



		key.CamTargetParent = previous.CamTargetParent

	end



	if not key.CamTargetParent then

		key.CamTargetAnchor = nil

		return

	end



	local parenting = require("parenting")

	local parentMotor = raw.MotorByPart[parenting.realPart0(motor)]

	local parentWorld = parentMotor and parenting.worldOf(parentMotor, raw.MotorByPart)

		or motor.Part0.CFrame

	key.Parented = false

	key.WorldCFrame = parentWorld * (c0 or key.C0 or motor.C0) * motor.C1:Inverse()

	key.CamTargetAnchor = targetValue.linkWorld(key.CamTargetParent, key.Time, captureParentAt(key.Time))

end



function targetValue.capture(motor, key, c0)

	local camera = require("cameraRig")

	if camera.isTransform(motor) and key.CamTrackTo == nil then

		local previous = targetValue.previous(raw.Keyframes[motor], key.Time - 1e-7)

		key.CamTrackTo = previous and previous.CamTrackTo or 1

	end



	if not targetValue.is(motor) then

		return targetValue.captureChild(motor, key, c0)

	end



	if key.CamTargetEnabled == nil then

		key.CamTargetEnabled = targetValue.enabledAt(camera.owner(motor), key.Time - 1e-7)

	end



	if key.CamTargetParent == nil then

		local previous = targetValue.previous(raw.Keyframes[motor], key.Time - 1e-7)

		key.CamTargetParent = previous and previous.CamTargetParent or false

	end



	key.CamTargetAnchor = targetValue.linkWorld(key.CamTargetParent, key.Time, captureParentAt(key.Time))

	key.Parented = true

	key.WorldCFrame = nil

end



function targetValue.keyEnabled(key)

	if typeof(key.CamTargetEnabled) == "boolean" then

		return key.CamTargetEnabled

	end



	return targetValue.enabledAt(require("cameraRig").owner(key.Motor), key.Time)

end



local weightMemo = {}



function targetValue.weight(rig, time)

	local motor = rig.RootPart:FindFirstChild("CamPart")

	local tick = os.clock()

	local source = require("layers").metadataBucket(raw, motor, time, "CamTrackTo")

	local compiled = source and graphCurves.compile(source) or nil

	local revision = poseMode.revision()

	if

		weightMemo.rig == rig

		and weightMemo.time == time

		and weightMemo.source == source

		and weightMemo.compiled == compiled

		and weightMemo.revision == revision

		and tick - weightMemo.at < 1 / 240

	then

		return weightMemo.value

	end



	local entry = keyIndex(source)

	local bucket = entry and entry.weights

	if not bucket then

		bucket = {}

		for frame, key in source or {} do

			if not key.Disabled and not key.GraphOnly then

				local copy = table.clone(key)

				copy.C0 = CFrame.new(math.clamp(key.CamTrackTo or 1, 0, 1), 0, 0)

				copy.Channels = nil

				copy.GraphCurves = nil

				bucket[frame] = copy

			end

		end



		if entry then

			entry.weights = bucket

		end

	end



	local a, b = targetValue.previous(bucket, time)

	local value = 1

	if a and b and a ~= b then

		value = math.clamp(

			interp.cframe(bucket, a, b, (time - a.Time) / (b.Time - a.Time), "C0").X,

			0,

			1

		)

	elseif a or b then

		value = (a or b).C0.X

	end



	weightMemo.rig, weightMemo.time, weightMemo.source, weightMemo.compiled, weightMemo.at, weightMemo.value =

		rig, time, source, compiled, tick, value

	weightMemo.revision = revision

	return value

end



local function liveParent(rig, time)

	local root = rig:FindFirstChild("RootPart")

	local motor = root and root:FindFirstChild("CamTarget")

	if not motor then

		return

	end



	local source = require("layers").metadataBucket(raw, motor, time, "CamTargetParent")

	local key = targetValue.previous(source, time)

	local link = key and key.CamTargetParent

	if not link then

		return motor

	end



	local parenting = require("parenting")

	return motor,

		link,

		targetValue.linkWorld(link, time, function(parent)

			return parenting.worldOf(parent, raw.MotorByPart)

		end)

end



function targetValue.applied(rig, time)

	local motor, link, world = liveParent(rig, time)

	live[rig] = link and { motor = motor, id = link.id, time = time, world = world } or nil

end



function targetValue.syncLive(rig)

	if raw.Exporting or state.LoadingProject then

		return

	end

	local time = raw.CurrentTime

	local motor, link, world = liveParent(rig, time)

	local previous = live[rig]

	if

		previous

		and link

		and previous.id == link.id

		and previous.time == time

		and previous.world ~= world

	then

		motor.C0 = motor.Part0.CFrame:Inverse()

			* world

			* previous.world:Inverse()

			* motor.Part0.CFrame

			* motor.C0

	end



	live[rig] = link and { motor = motor, id = link.id, time = time, world = world } or nil

end



function targetValue.frame(rig, base, time)

	base = targetValue.attachmentFrame(rig, time) or base

	if time == nil then

		targetValue.syncLive(rig)

	end



	if not targetValue.enabledAt(rig, time or raw.CurrentTime) then

		return base

	end



	local motor = rig.RootPart:FindFirstChild("CamTarget")

	if not motor or motor:GetAttribute("EclipseDisabled") == true then

		return base

	end



	local world = motor.Part0.CFrame * motor.C0 * motor.C1:Inverse()

	local delta = world.Position - base.Position

	if delta.Magnitude < 1e-5 then

		return base

	end



	local up = base.UpVector

	if math.abs(up:Dot(delta.Unit)) > 0.999 then

		up = base.RightVector

	end



	return base:Lerp(

		CFrame.lookAt(base.Position, world.Position, up),

		targetValue.weight(rig, time or raw.CurrentTime)

	)

end



function targetValue.previewSnapshot()

	local a, b, c = table.clone(lastWorld), table.clone(live), table.clone(followed)

	return function()

		for dest, source in { [lastWorld] = a, [live] = b, [followed] = c } do

			table.clear(dest)

			for key, value in source do

				dest[key] = value

			end

		end

	end

end



return targetValue

