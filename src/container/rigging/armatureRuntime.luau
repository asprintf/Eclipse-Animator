--!native
-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local rigTraversal = require("rigTraversal")
local httpService = game:GetService("HttpService")
local m = require("m")
local bindingModule = require("binding")
local constraintsModule = require("constraints")
local drivers = require("drivers")
local geometry = require("distance")
local display = require("meshDisplay")
local skinningModule = require("skinning")
local rigidGeometry = require("rigidGeometry")
local objectGeometry = require("objectGeometry")
local armatureData = require("chunkStore")
local visibilityModule = require("armatureVisibility")
local boneIk = require("boneIk")
local preferences = require("preferences")
local masterControl = require("masterControl")
local rotationMode = require("poseCache")
local timelineState = require("rawState").Timeline
local runtime = {}
local interactiveDepth = 0
local samplingRigs = setmetatable({}, { __mode = "k" })

function runtime.withSampling(rig, callback)
	runtime.endDeferredEdit(rig)
	samplingRigs[rig] = (samplingRigs[rig] or 0) + 1
	local result = table.pack(xpcall(callback, debug.traceback))
	samplingRigs[rig] -= 1
	if samplingRigs[rig] == 0 then
		samplingRigs[rig] = nil
	end

	if not result[1] then
		error(result[2], 0)
	end

	return table.unpack(result, 2, result.n)
end

function runtime.deferInteractive(callback)
	interactiveDepth += 1
	local result = table.pack(xpcall(callback, debug.traceback))
	interactiveDepth -= 1
	if not result[1] then
		error(result[2], 0)
	end

	return table.unpack(result, 2, result.n)
end

local nextRevision = 0
local nextPropertyRevision = 0

local function propertiesChanged(entry)
	nextPropertyRevision += 1
	entry.propertyRevision = nextPropertyRevision
end

local entries = setmetatable({}, { __mode = "k" })
local deferredEdits = setmetatable({}, { __mode = "k" })

function runtime.beginDeferredEdit(snapshots)
	if preferences.get("DeferredArmatureUpdates") ~= true then
		return
	end

	for _, info in snapshots or {} do
		if info.edit then
			local rig = info.edit.rig
			deferredEdits[rig] = deferredEdits[rig] or {}
		end
	end
end

function runtime.endDeferredEdit(rig)
	local pending = deferredEdits[rig]
	if not pending then
		return
	end

	deferredEdits[rig] = nil
	for node, old in pending do
		if node.anchor and node.anchor.Parent then
			node.anchor.CFrame = old
			geometry.update(node.anchor, node.committedGeometry)
		end

		node.deferredWorld = nil
	end

	runtime.evaluate(rig)
end

function runtime.endDeferredEdits()
	local rigs = {}
	for rig in deferredEdits do
		table.insert(rigs, rig)
	end

	for _, rig in rigs do
		runtime.endDeferredEdit(rig)
	end
end

local anchorEntries = setmetatable({}, { __mode = "k" })
local stableAdapters = setmetatable({}, { __mode = "k" })
local nativeEntries = setmetatable({}, { __mode = "k" })
local absent = setmetatable({}, { __mode = "k" })
local recorder = nil
local recorderSkip = nil

local function depend(owner, key)
	local list = recorder
	if not list or recorderSkip[owner] then
		return
	end

	local n = #list
	list[n + 1] = owner
	list[n + 2] = key
	list[n + 3] = owner[key]
end

local function matricesEqual(a, b)
	if a == b then
		return a ~= nil
	end

	if not a or not b then
		return false
	end

	for i = 1, 12 do
		if a[i] ~= b[i] then
			return false
		end
	end

	return true
end

local function stableBase(node, base)
	local current = node.base
	if current and matricesEqual(base, current) then
		return current
	end

	local committed = node.committedBase
	if committed and matricesEqual(base, committed) then
		return committed
	end

	return base
end

local rigidDeltas = setmetatable({}, { __mode = "k" })

local function isRigid(a)
	local x, y, z = m.column(a, 1), m.column(a, 2), m.column(a, 3)
	return math.abs(x:Dot(x) - 1) < 1e-6
		and math.abs(y:Dot(y) - 1) < 1e-6
		and math.abs(z:Dot(z) - 1) < 1e-6
		and math.abs(x:Dot(y)) < 1e-6
		and math.abs(x:Dot(z)) < 1e-6
		and math.abs(y:Dot(z)) < 1e-6
		and x:Dot(y:Cross(z)) > 0
end

local function rigidDelta(current, committed)
	if not committed or not m.isFinite(current) or not m.isFinite(committed) then
		return false
	end

	local delta = m.mul(current, m.inverse(committed))
	if not m.isFinite(delta) then
		return false
	end

	if isRigid(delta) then
		rigidDeltas[delta] = true
	end

	return delta
end

local function deltaOf(node)
	local world, committed = node.world, node.committedWorld
	if world == committed then
		return nil
	end

	local delta = node.frameDelta
	if delta == nil then
		delta = rigidDelta(world, committed)
		node.frameDelta = delta
	end

	return delta
end

local function baseDeltaOf(node)
	local base, committed = node.base, node.committedBase
	if base == committed then
		return nil
	end

	if node.propagated then
		return node.frameDelta
	end

	local delta = node.baseDelta
	if delta == nil then
		local parent = node.parent
		if
			parent
			and parent.status == "done"
			and not node.laggedParent
			and node.inheritRotation ~= false
			and (node.data.inherit_scale or "FULL") == "FULL"
		then
			delta = deltaOf(parent) or false
		else
			delta = rigidDelta(base, committed)
		end

		node.baseDelta = delta
	end

	return delta
end

local function localSpace(space)
	return space == "LOCAL"
end

local function rigidSpace(space)
	return space == nil or space == "WORLD" or space == "LOCAL"
end

local function allAxes(c)
	return c.use_x ~= false
		and c.use_y ~= false
		and c.use_z ~= false
		and not c.invert_x
		and not c.invert_y
		and not c.invert_z
end

local function constraintPropagable(c)
	local kind = c.type
	if kind == "IK" then
		return true
	end

	local ownerSpace, targetSpace = c.owner_space, c.target_space
	if not rigidSpace(ownerSpace) or not rigidSpace(targetSpace) then
		return false
	end

	local ownerLocal, targetLocal = localSpace(ownerSpace), localSpace(targetSpace)
	local bothLocal = ownerLocal and targetLocal
	local sameKind = ownerLocal == targetLocal
	if kind == "COPY_TRANSFORMS" then
		return bothLocal or (sameKind and (c.mix_mode or "REPLACE") == "REPLACE")
	elseif kind == "COPY_LOCATION" then
		return bothLocal or (sameKind and allAxes(c) and not c.use_offset)
	elseif kind == "COPY_ROTATION" then
		local mode = c.mix_mode or (c.use_offset and "OFFSET" or "REPLACE")
		return bothLocal or (sameKind and mode == "REPLACE" and allAxes(c))
	elseif kind == "TRACK_TO" then
		return c.use_target_z == true
	elseif kind == "LIMIT_LOCATION" or kind == "LIMIT_ROTATION" or kind == "LIMIT_SCALE" then
		return ownerLocal
	elseif kind == "TRANSFORM" then
		return bothLocal
	end

	return kind == "COPY_SCALE"
		or kind == "DAMPED_TRACK"
		or kind == "LOCKED_TRACK"
		or kind == "STRETCH_TO"
		or kind == "LIMIT_DISTANCE"
		or kind == "MAINTAIN_VOLUME"
end

local function nodePropagable(node)
	local inherit = node.data.inherit_scale
	if inherit ~= nil and inherit ~= "FULL" then
		return false
	end

	for _, c in node.constraints do
		if not constraintPropagable(c) then
			return false
		end
	end

	return true
end

local function objectUniform(object)
	local matrix = object.matrix
	if object.uniformSource ~= matrix then
		local x, y, z = m.column(matrix, 1), m.column(matrix, 2), m.column(matrix, 3)
		local sx, sy, sz = x.Magnitude, y.Magnitude, z.Magnitude
		object.uniform = sx > 1e-12
			and math.abs(sx - sy) < 1e-9 * sx
			and math.abs(sx - sz) < 1e-9 * sx
			and math.abs(x:Dot(y)) < 1e-9 * sx * sx
			and math.abs(x:Dot(z)) < 1e-9 * sx * sx
			and math.abs(y:Dot(z)) < 1e-9 * sx * sx
		object.uniformSource = matrix
	end

	return object.uniform
end

local function dirty(entry)
	entry.inputRevision = (entry.inputRevision or 0) + 1
	entry.dirty = true
end

local function dispose(entry)
	if not entry or entry.disposed then
		return
	end

	entry.disposed = true
	if entries[entry.rig] == entry then
		entries[entry.rig] = nil
	end

	for _, connection in entry.connections or {} do
		connection:Disconnect()
	end

	skinningModule.cleanup(entry.skinning)
	rigidGeometry.cleanup(entry.rigidGeometry)
	objectGeometry.cleanup(entry.objectGeometry)
	for _, node in entry.list do
		if node.anchor then
			anchorEntries[node.anchor] = nil
		end
	end

	for _, target in entry.targets do
		nativeEntries[target] = nil
	end
end

local worldValue = { 1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1 }

local function findArm(rig)
	for _, item in rigTraversal.rigDescendants(rig) do
		if item:IsA("Model") and item:FindFirstChild("EclipseArmatureGraph") then
			return item
		end
	end
end

local function objectName(target)
	return target.object or typeof(target.id) == "table" and (target.id.object or target.id.id)
end

local function propertyAt(entry, object, path)
	local bone, key = path:match('^pose%.bones%["(.-)"%]%.?%["(.-)"%]$')
	if bone then
		local node = entry.nodes[object .. "::" .. bone]
		return node and node.properties[key]
	end

	local field, index
	bone, field, index = path:match('^pose%.bones%["(.-)"%]%.([%w_]+)%[(%d+)%]$')
	if not bone then
		local channel
		bone, field, channel = path:match('^pose%.bones%["(.-)"%]%.([%w_]+)%.([xyzw])$')
		if channel then
			index = tostring((field == "rotation_quaternion" and { w = 0, x = 1, y = 2, z = 3 } or {
				x = 0,
				y = 1,
				z = 2,
			})[channel])
		end
	end

	local node = bone and entry.nodes[object .. "::" .. bone]
	if node then
		local basis = node.effectiveBasis or node.basis
		local channels = node.drivenChannels
		local values
		if field == "location" then
			values = (channels and channels.location or m.position(basis))
				/ (tonumber(entry.data.scale) or 1)
		elseif field == "scale" then
			values = channels and channels.scale or m.scale(basis)
		elseif field == "rotation_euler" then
			values = channels and channels.rotation_euler
				or m.euler(m.toCFrame(basis), node.data.rotation_mode)
		elseif field == "rotation_quaternion" then
			local axis, angle = m.toCFrame(basis):ToAxisAngle()
			local xyz = axis * math.sin(angle * 0.5)
			return ({ math.cos(angle * 0.5), xyz.X, xyz.Y, xyz.Z })[tonumber(index) + 1]
		end

		if values then
			return ({ values.X, values.Y, values.Z })[tonumber(index) + 1]
		end
	end

	key = path:match('^%["(.-)"%]$') or path:match("^%['(.-)'%]$")
	return key and entry.objects[object] and entry.objects[object].properties[key]
end

local function quaternionOf(matrix)
	local axis, angle = m.toCFrame(matrix).Rotation:ToAxisAngle()
	local half = angle * 0.5
	local w, x, y, z =
		math.cos(half), axis.X * math.sin(half), axis.Y * math.sin(half), axis.Z * math.sin(half)
	if w < 0 then
		return -w, -x, -y, -z
	end

	return w, x, y, z
end

local function transformChannel(matrix, field, mode, order, sourceScale)
	local kind, axis = field:sub(1, 3), field:sub(-1)
	if kind == "LOC" then
		return m.position(matrix)[axis] / sourceScale
	end

	if field == "SCALE_AVG" then
		local s = m.scale(matrix)
		local volume = s.X * s.Y * s.Z
		return math.sign(volume) * math.abs(volume) ^ (1 / 3)
	end

	if kind ~= "ROT" then
		return m.scale(matrix)[axis]
	end

	if mode == "QUATERNION" then
		local w, x, y, z = quaternionOf(matrix)
		return ({ W = w, X = x, Y = y, Z = z })[axis]
	end

	local twistAxis = mode:match("^SWING_TWIST_([XYZ])$")
	if twistAxis then
		local w, x, y, z = quaternionOf(matrix)
		local q = { X = x, Y = y, Z = z }
		local twist = 2 * math.atan2(q[twistAxis], w)
		if axis == twistAxis then
			return twist
		end

		local c, sn = math.cos(twist * 0.5), math.sin(twist * 0.5)
		local tw = { X = 0, Y = 0, Z = 0 }
		tw[twistAxis] = -sn
		local sw = w * c - (x * tw.X + y * tw.Y + z * tw.Z)
		local sx = w * tw.X + x * c + (y * tw.Z - z * tw.Y)
		local sy = w * tw.Y + y * c + (z * tw.X - x * tw.Z)
		local sz = w * tw.Z + z * c + (x * tw.Y - y * tw.X)
		local sign = sw < 0 and -1 or 1
		if axis == "W" then
			return 2 * math.acos(math.clamp(sw * sign, -1, 1))
		end

		return 2 * math.asin(math.clamp(({ X = sx, Y = sy, Z = sz })[axis] * sign, -1, 1))
	end

	if axis == "W" then
		return 0
	end

	local euler = mode
	if euler == "AUTO" then
		euler = order
	end

	if euler == nil or euler == "QUATERNION" or euler == "AXIS_ANGLE" then
		euler = "XYZ"
	end

	return m.euler(m.toCFrame(matrix), euler)[axis]
end

local function report(entry, issue)
	if not entry.reported[issue] then
		entry.reported[issue] = true
		table.insert(entry.diagnostics, issue)
	end
end

local function fittedMatrix(entry, matrix)
	return m.mul(entry.fitMatrix, m.translationScaled(matrix, entry.scale))
end

local function fitted(entry, matrix)
	return m.toCFrame(fittedMatrix(entry, matrix))
end

local function nativeState(binding)
	local target = binding.target
	return {
		cframe = target:IsA("BasePart") and target.CFrame,
		transform = target:IsA("Bone") and target.Transform,
		c0 = target:IsA("JointInstance") and target.C0,
		partFrame = binding.part and binding.part.CFrame,
		size = binding.part and binding.part.Size,
	}
end

local function restoreNativeState(binding)
	local target, state = binding.target, binding.committedNative
	if not state or not target.Parent then
		return
	end

	if state.cframe then
		target.CFrame = state.cframe
	end

	if state.transform then
		target.Transform = state.transform
	end

	if state.c0 then
		target.C0 = state.c0
	end

	if binding.part and binding.part.Parent then
		if state.partFrame then
			binding.part.CFrame = state.partFrame
		end

		if state.size then
			binding.part.Size = state.size
		end
	end
end

local function worldFrame(node)
	local source = node.committedWorld or node.initialWorld
	if node.frameSource ~= source or node.frameFit ~= node.entry.fitMatrix then
		if
			not node.frameSource
			or node.frameFit ~= node.entry.fitMatrix
			or m.error(node.frameSource, source) > 0
		then
			node.outputFrame = fitted(node.entry, source)
		end

		node.frameSource = source
		node.frameFit = node.entry.fitMatrix
	end

	return node.outputFrame
end

local function restoreStoredInputs(entry)
	for _, node in entry.list do
		if node.anchor then
			local c0 = node.anchor:GetAttribute("EclipseArmatureInputC0")
			local scale = node.anchor:GetAttribute("EclipseArmatureInputScale")
			if typeof(c0) == "CFrame" then
				local ok, basis = pcall(function()
					assert(
						m.isRigidCFrame(c0) and (scale == nil or m.isFiniteVector(scale)),
						"Invalid saved armature input"
					)
					local saved = node.anchor:GetAttribute("EclipseArmatureLastValidBasis")
					if
						typeof(saved) == "string"
						and c0 == node.anchor:GetAttribute("EclipseArmatureLastValidInputC0")
						and scale
							== node.anchor:GetAttribute("EclipseArmatureLastValidInputScale")
					then
						return m.readStrict(httpService:JSONDecode(saved))
					end

					local localPose = m.compose(
						c0,
						typeof(scale) == "Vector3" and scale
							or m.scale(m.mul(node.restLocal, node.basis))
					)
					return m.mul(m.inverse(node.restLocal), localPose)
				end)
				if ok then
					node.basis = basis
				else
					local saved = node.anchor:GetAttribute("EclipseArmatureLastValidBasis")
					local restored, last = pcall(function()
						local value = httpService:JSONDecode(saved)
						return m.readStrict(value)
					end)
					if restored then
						node.basis = last
					end

					local pose = m.mul(node.restLocal, node.basis)
					node.anchor:SetAttribute("EclipseArmatureInputC0", m.toCFrame(pose))
					node.anchor:SetAttribute("EclipseArmatureInputScale", m.scale(pose))
					report(entry, "Recovered invalid saved input for " .. node.id)
				end
			end
		end
	end
end

local function placementPart(entry)
	local driven, carriers = {}, {}
	for _, binding in entry.bindings do
		if binding.part then
			driven[binding.part] = true
		end
	end
	for _, binding in entry.bindings do
		local target = binding.target
		local carrier = target:IsA("JointInstance") and target.Part0 or target.Parent
		while carrier and carrier ~= entry.rig and not carrier:IsA("BasePart") do
			carrier = carrier.Parent
		end
		if carrier and carrier:IsA("BasePart") and not driven[carrier] then
			carriers[carrier] = true
		end
	end
	local single = next(carriers)
	if single and next(carriers, single) == nil then
		return single
	end
	local root = masterControl.root(entry.rig)
	return root and not driven[root] and root or nil
end

local function capturePlacement(entry, explicitFit)
	local part = placementPart(entry)
	if not part or not part:IsDescendantOf(entry.rig) then
		return
	end
	local saved = entry.arm:FindFirstChild("EclipseArmaturePlacement")
	if saved and not saved:IsA("ObjectValue") then
		return
	end
	local origin = saved and saved:GetAttribute("Origin")
	local fit = saved and saved:GetAttribute("Fit")
	if not explicitFit and saved and saved.Value == part and typeof(origin) == "CFrame" and typeof(fit) == "CFrame" then
		entry.fit = (part.CFrame * origin:Inverse() * fit):Orthonormalize()
		entry.fitMatrix = m.fromCFrame(entry.fit)
	else
		if not saved then
			saved = Instance.new("ObjectValue")
			saved.Name = "EclipseArmaturePlacement"
			saved.Parent = entry.arm
		end
		saved.Value = part
		saved:SetAttribute("Origin", part.CFrame)
		saved:SetAttribute("Fit", entry.fit)
	end
	entry.placementPart, entry.placementFrame = part, part.CFrame
end

function runtime.attach(arm, rig, data, fit, scale)
	require("organization").registerArmatureCollections(arm, data)
	if not arm or not rig or typeof(data) ~= "table" or tonumber(data.version) < 4 then
		return nil
	end

	dispose(entries[rig])

	require("armatureConverter").restoreShapes(arm, data)
	local entry = {
		arm = arm,
		rig = rig,
		data = data,
		fit = fit or arm:GetAttribute("EclipseArmatureFit") or CFrame.identity,
		scale = scale or arm:GetAttribute("EclipseArmatureScale") or 1,
		nodes = {},
		list = {},
		objects = {},
		groups = {},
		drivers = {},
		diagnostics = {},
		reported = {},
		dirty = true,
		motors = {},
		targets = {},
		bindings = {},
		overrides = {},
	}
	entry.cycleParents = {}
	entry.cycleTargets = {}
	local schedule = data.evaluation_schedule
	entry.hasCycleSchedule = typeof(schedule) == "table" and schedule.version == 1
	if entry.hasCycleSchedule then
		for _, edge in schedule.cycle_breaks or {} do
			local from, to = edge.from, edge.to
			if
				typeof(from) == "table"
				and typeof(to) == "table"
				and typeof(from.bone) == "string"
				and typeof(to.bone) == "string"
			then
				if from.op == "BONE_DONE" and to.op == "BONE_POSE_PARENT" then
					entry.cycleParents[to.bone] = from.bone
				elseif from.op == "BONE_DONE" and to.op == "BONE_CONSTRAINTS" then
					entry.cycleTargets[to.bone] = entry.cycleTargets[to.bone] or {}
					entry.cycleTargets[to.bone][from.bone] = true
				else
					report(
						entry,
						"Unsupported cyclic evaluation link "
							.. tostring(from.op)
							.. " -> "
							.. tostring(to.op)
					)
				end
			end
		end
	end

	entry.masterMovement = masterControl.movement(rig)
	local masterOrigin = arm:GetAttribute("EclipseArmatureMasterOrigin")
	if typeof(masterOrigin) ~= "CFrame" then
		masterOrigin = entry.masterMovement
		arm:SetAttribute("EclipseArmatureMasterOrigin", masterOrigin)
	end

	if entry.masterMovement ~= masterOrigin then
		entry.fit = (entry.masterMovement * masterOrigin:Inverse() * entry.fit):Orthonormalize()
	end

	entry.fitMatrix = m.fromCFrame(entry.fit)
	propertiesChanged(entry)
	entry.preparing = true
	entry.inputRevision = 0
	local visibility = visibilityModule.classify(data)
	local anchors = {}
	for _, anchor in arm:GetChildren() do
		local id = anchor:GetAttribute("EclipseArmatureBoneId")
		if typeof(id) == "string" and anchor:IsA("BasePart") then
			anchors[id] = anchor
		end
	end

	entry.armatureObjects = {}
	local armatureProperties = {}
	for _, armature in data.armatures or {} do
		if typeof(armature) == "table" and typeof(armature.name) == "string" then
			armatureProperties[armature.name] = armature.properties
			entry.armatureObjects[armature.data_name or armature.name] = armature.name
		end
	end

	for _, object in data.objects or {} do
		local defaults = table.clone(object.properties or {})
		for key, value in armatureProperties[object.name] or {} do
			if defaults[key] == nil then
				defaults[key] = value
			end
		end

		entry.objects[object.name] = {
			data = object,
			matrix = m.read(object.matrix),
			original = m.read(object.matrix),
			defaults = defaults,
			properties = table.clone(defaults),
		}
	end

	for _, bone in data.bones do
		local constraints = {}
		for _, constraint in bone.constraints or {} do
			local copy = table.clone(constraint)
			if constraint.targets then
				copy.targets = {}
				for _, target in constraint.targets do
					table.insert(copy.targets, table.clone(target))
				end
			end

			table.insert(constraints, copy)
		end

		local node = {
			id = bone.id,
			data = bone,
			entry = entry,
			anchor = anchors[bone.id],
			rest = m.read(bone.rest_matrix),
			restLocal = m.read(bone.rest_local_matrix),
			basis = m.read(bone.basis_matrix),
			properties = table.clone(bone.properties or {}),
			constraints = constraints,
		}
		node.defaultDisplay = display.state(bone)
		node.visibility = visibility[bone.id]
		if node.anchor then
			node.anchor:SetAttribute("EclipseArmatureControl", node.visibility.control)
		end

		node.initialWorld = m.read(bone.pose_matrix)
		node.defaultScale = m.scale(node.basis)
		entry.nodes[node.id] = node
		table.insert(entry.list, node)
		if node.anchor then
			anchorEntries[node.anchor] = entry
			node.committedVisual = {
				cframe = node.anchor.CFrame,
				size = node.anchor.Size,
				pivot = node.anchor.PivotOffset,
				hidden = node.anchor:GetAttribute("Hidden"),
				canQuery = node.anchor.CanQuery,
			}
			local seenTargets = {}

			local function bind(target, offset, reference)
				if not target or seenTargets[target] or typeof(offset) ~= "CFrame" then
					return
				end

				seenTargets[target] = true
				nativeEntries[target] = entry
				node.target = node.target or target
				table.insert(entry.targets, target)
				local binding = {
					node = node,
					target = target,
					offset = m.fromCFrame(offset),
					reference = reference,
				}
				local part = target:IsA("JointInstance") and target.Part1
					or target:IsA("BasePart") and target
				if part then
					binding.part = part
					local saved = reference:GetAttribute("EclipseArmatureRestSize")
					binding.restSize = typeof(saved) == "Vector3" and saved or part.Size
					if not saved then
						reference:SetAttribute("EclipseArmatureRestSize", binding.restSize)
					end

					local rest = m.mul(fittedMatrix(entry, node.rest), binding.offset)
					if target:IsA("JointInstance") then
						rest = m.mul(rest, m.fromCFrame(target.C1:Inverse()))
					end

					binding.affineRest = rest
					binding.committedAffine = rest
					binding.restScale = m.scale(rest)
				end

				binding.committedNative = nativeState(binding)
				table.insert(entry.bindings, binding)
			end

			local target = node.anchor:FindFirstChild("EclipseArmatureTarget")
			if target and target:IsA("ObjectValue") and target.Value then
				bind(target.Value, node.anchor:GetAttribute("EclipseArmatureBindOffset"), target)
			end

			local copies = node.anchor:FindFirstChild("EclipseArmatureTargets")
			if copies then
				for _, copy in copies:GetChildren() do
					if copy:IsA("ObjectValue") then
						bind(copy.Value, copy:GetAttribute("BindOffset"), copy)
					end
				end
			end
		end
	end

	for _, node in entry.list do
		node.parent = entry.nodes[node.data.parent]
	end

	for _, node in entry.list do
		node.object = entry.objects[node.data.armature]
		if not node.object then
			error("Missing exported armature object " .. tostring(node.data.armature))
		end

		node.restObject = m.mul(m.inverse(node.object.original), node.rest)
		node.restRelative = node.parent and m.mul(m.inverse(node.parent.rest), node.rest)
		node.propagable = nodePropagable(node)
		node.visualOwner = entry.nodes[node.data.visual_owner] or node
		if node.anchor then
			local visual = node.anchor:GetAttribute("EclipseArmatureVisualOffset")
			if typeof(visual) == "CFrame" then
				local original = node.anchor:GetAttribute("EclipseArmatureVisualRest")
				node.visualOriginal = m.fromCFrame(
					typeof(original) == "CFrame" and original
						or fitted(entry, m.read(node.data.pose_matrix)) * visual
				)
				node.visualInitialInverse =
					m.inverse(fittedMatrix(entry, m.read(node.visualOwner.data.pose_matrix)))
			end
		end

		for index, c in node.constraints do
			if c.type == "IK" then
				local chain = {}
				local cursor = node
				if c.type == "IK" and c.use_tail == false then
					cursor = node.parent
				end

				local count = tonumber(c.chain_count) or 0
				while cursor and (#chain < count or count == 0) do
					table.insert(chain, 1, cursor)
					cursor = cursor.parent
				end

				if #chain == 0 then
					continue
				end

				local group = { owner = node, constraint = c, index = index, chain = chain }
				table.insert(entry.groups, group)
				for _, member in chain do
					member.groups = member.groups or {}
					table.insert(member.groups, group)
				end
			end
		end
	end

	local followBone = bindingModule.followers(data)
	for name, object in entry.objects do
		local node = object.data.type == "ARMATURE" and entry.nodes[followBone(name) or ""]
		if node and node.object ~= object then
			object.follow =
				{ node = node, offset = m.mul(m.inverse(node.initialWorld), object.original) }
		end
	end

	entry.shapeKeys = {}
	for _, mesh in data.skin_meshes or {} do
		local keys = entry.shapeKeys[mesh.object] or {}
		entry.shapeKeys[mesh.object] = keys
		for _, key in mesh.shape_keys or {} do
			keys[key.name] =
				{ value = key.value or 0, min = key.min or 0, max = key.max or 1, mute = key.mute }
		end
	end

	for _, driver in data.drivers or {} do
		if driver.valid == false then
			continue
		end

		local prepared = drivers.prepare(driver)
		local bone, constraint, constraintField =
			driver.data_path:match('^pose%.bones%["(.-)"%]%.constraints%["(.-)"%]%.([%w_]+)$')
		local weightBone, weightConstraint, weightIndex = driver.data_path:match(
			'^pose%.bones%["(.-)"%]%.constraints%["(.-)"%]%.targets%[(%d+)%]%.weight$'
		)
		if driver.scope and driver.scope.type == "SHAPE_KEYS" then
			local keys = entry.shapeKeys[driver.scope.object]
			local key = keys and keys[driver.shape_key]
			if key then
				prepared.kind, prepared.shapeKey = "shapeKey", key
				table.insert(entry.drivers, prepared)
			else
				report(entry, "Missing exported shape key " .. driver.data_path)
			end
		elseif weightBone and driver.scope then
			local node = entry.nodes[driver.scope.object .. "::" .. weightBone]
			local constraint
			if node then
				for _, c in node.constraints do
					if c.name == weightConstraint then
						constraint = c
						break
					end
				end
			end

			local target = constraint
				and constraint.targets
				and constraint.targets[tonumber(weightIndex) + 1]
			if target then
				prepared.node, prepared.kind, prepared.constraintObject, prepared.targetObject =
					node, "constraintTarget", constraint, target
				table.insert(entry.drivers, prepared)
			else
				report(entry, "Unsupported armature target driver " .. driver.data_path)
			end
		elseif bone and driver.scope then
			local node = entry.nodes[driver.scope.object .. "::" .. bone]
			local target
			if node then
				for _, candidate in node.constraints do
					if candidate.name == constraint then
						target = candidate
						break
					end
				end
			end

			if
				target
				and (typeof(target[constraintField]) == "number" or typeof(target[constraintField]) == "boolean")
				and constraintField ~= "chain_count"
			then
				prepared.node, prepared.constraint, prepared.kind = node, constraint, "constraint"
				prepared.constraintObject, prepared.field = target, constraintField
				prepared.boolean = typeof(target[constraintField]) == "boolean"
				table.insert(entry.drivers, prepared)
			else
				report(entry, "Unsupported constraint driver " .. driver.data_path)
			end
		elseif driver.scope and driver.valid ~= false then
			local field
			bone, field = driver.data_path:match('^pose%.bones%["(.-)"%]%.([%w_]+)$')
			if not bone then
				bone, field = driver.data_path:match('^bones%["(.-)"%]%.([%w_]+)$')
			end

			local node = bone and entry.nodes[driver.scope.object .. "::" .. bone]
			if
				node
				and (
					field == "hide"
					or field == "hide_select"
					or field == "use_inherit_rotation"
					or field == "location"
					or field == "scale"
					or field == "rotation_euler"
					or field == "rotation_quaternion"
					or field == "custom_shape_scale_xyz"
					or field == "custom_shape_translation"
					or field == "custom_shape_rotation_euler"
				)
			then
				prepared.node, prepared.field, prepared.kind = node, field, "channel"
				table.insert(entry.drivers, prepared)
				if field:sub(1, 13) == "custom_shape_" then
					node.hasDisplayDrivers = true
				end
			elseif
				not bone
				and (driver.data_path == "hide_viewport" or driver.data_path == "hide_render")
			then
				prepared.object, prepared.field, prepared.kind =
					entry.objects[driver.scope.object], driver.data_path, "objectVisibility"
				table.insert(entry.drivers, prepared)
			else
				report(
					entry,
					"Unsupported driver output " .. driver.scope.object .. " / " .. driver.data_path
				)
			end
		end
	end

	entry.usesFrame = false
	for _, driver in entry.drivers do
		if not driver.mute and drivers.usesFrame(driver) then
			entry.usesFrame = true
		end
	end

	local incoming = {}
	for _, binding in entry.bindings do
		local target = binding.target
		if target:IsA("JointInstance") and target.Part1 then
			incoming[target.Part1] = target
		end
	end

	local depths, visiting = {}, {}

	local function depth(target)
		if depths[target] then
			return depths[target]
		end

		if visiting[target] then
			return 0
		end

		visiting[target] = true

		local parent
		if target:IsA("JointInstance") then
			parent = target.Part0
		elseif target:IsA("BasePart") then
			parent = incoming[target] or target.Parent
		else
			parent = target.Parent
		end

		local value = parent and parent ~= rig and depth(parent) + 1 or 0
		visiting[target] = nil
		depths[target] = value
		return value
	end

	table.sort(entry.bindings, function(a, b)
		return depth(a.target) < depth(b.target)
	end)
	capturePlacement(entry, fit ~= nil)
	local storedProperties = arm:FindFirstChild("EclipseArmaturePropertyValues")
	if storedProperties then
		local ok, properties =
			pcall(httpService.JSONDecode, httpService, armatureData.read(storedProperties))
		if ok and typeof(properties) == "table" then
			for _, property in properties do
				local owner = property.bone
						and entry.nodes[property.object .. "::" .. property.bone]
					or entry.objects[property.object]
				if owner and owner.properties[property.key] ~= nil then
					owner.properties[property.key] = property.value
					entry.overrides[httpService:JSONEncode({
						property.object,
						property.bone or "",
						property.key,
					})] =
						property
				end
			end
		end
	end

	entries[rig] = entry
	entry.connections = {
		arm.Destroying:Connect(function()
			dispose(entry)
		end),
		rig.Destroying:Connect(function()
			dispose(entry)
		end),
	}
	if absent[rig] then
		absent[rig]:Disconnect()
		absent[rig] = nil
	end

	restoreStoredInputs(entry)
	for _, node in entry.list do
		node.c0 = m.toCFrame(m.translationScaled(m.mul(node.restLocal, node.basis), entry.scale))
	end

	local prepared, issue = pcall(function()
		local skinning = skinningModule.attach(entry)
		if entry.disposed then
			skinningModule.cleanup(skinning)
			return
		end

		entry.skinning = skinning
		for _, message in skinning.diagnostics do
			report(entry, message)
		end

		entry.rigidGeometry = rigidGeometry.attach(entry)
		entry.objectGeometry = objectGeometry.attach(entry)
		for _, message in entry.objectGeometry.diagnostics do
			report(entry, message)
		end
	end)
	entry.preparing = false
	if not prepared then
		dispose(entry)
		entries[rig] = nil
		error(issue)
	end

	if entry.disposed then
		return nil
	end

	for _, node in entry.list do
		local cached = node.anchor and stableAdapters[node.anchor]
		if cached and cached.rig == rig then
			cached.bind(node, entry)
		end
	end

	return entry
end

local brokenArms = setmetatable({}, { __mode = "k" })

local function getEntry(rig)
	if not rig then
		return nil
	end

	local entry = entries[rig]
	if entry and not entry.disposed and entry.arm:IsDescendantOf(rig) then
		return entry
	end

	if entry then
		dispose(entry)
		entries[rig] = nil
	end

	if absent[rig] then
		return nil
	end

	local arm = rig and findArm(rig)
	if not arm then
		if rig then
			local connection
			connection = rig.DescendantAdded:Connect(function(item)
				if item.Name == "EclipseArmatureGraph" or item:GetAttribute("EclipseArmature") then
					absent[rig] = nil
					connection:Disconnect()
				end
			end)
			absent[rig] = connection
		end

		return nil
	end

	local value = arm:FindFirstChild("EclipseArmatureGraph")
	local ok, data = pcall(function()
		return httpService:JSONDecode(armatureData.read(value))
	end)
	if not ok then
		return nil
	end

	if brokenArms[arm] then
		return nil
	end

	local attached, result = pcall(runtime.attach, arm, rig, data)
	if not attached then
		brokenArms[arm] = true
		warn(
			"[Eclipse] The armature of "
				.. rig.Name
				.. " could not be prepared and is ignored until it is fixed: "
				.. tostring(result)
		)
		return nil
	end

	return result
end

function runtime.withPlacement(rig, callback)
	local entry = getEntry(rig)
	local carrier = entry and entry.placementPart
	if not entry or carrier and carrier:IsDescendantOf(rig) then
		return callback()
	end
	local before = rig:GetPivot()
	local result = table.pack(pcall(callback))
	local after = rig:GetPivot()
	if not after:FuzzyEq(before, 1e-6) then
		local delta = after * before:Inverse()
		entry.fit = (delta * entry.fit):Orthonormalize()
		entry.fitMatrix = m.fromCFrame(entry.fit)
		local origin = entry.arm:GetAttribute("EclipseArmatureMasterOrigin") or CFrame.identity
		local movement = masterControl.movement(rig)
		entry.arm:SetAttribute("EclipseArmatureFit", origin * movement:Inverse() * entry.fit)
		dirty(entry)
	end
	if not result[1] then
		error(result[2], 0)
	end
	return table.unpack(result, 2, result.n)
end

function runtime.isRig(rig)
	return getEntry(rig) ~= nil
end

function runtime.isAnchor(anchor)
	return typeof(anchor) == "Instance"
		and typeof(anchor:GetAttribute("EclipseArmatureBoneId")) == "string"
end

function runtime.isDriven(target)
	local entry = nativeEntries[target]
	return entry ~= nil and entry.arm:IsDescendantOf(entry.rig)
end

local function objectInverse(object)
	if object.inverseSource ~= object.matrix then
		object.inverseMatrix = m.inverse(object.matrix)
		object.inverseSource = object.matrix
	end

	return object.inverseMatrix
end

local function parentWorldFor(node)
	local parent = node.parent
	if node.laggedParent then
		depend(parent, "constraintPrevious")
		return parent.constraintPrevious or parent.initialWorld
	end

	depend(parent, "world")
	return parent.world
end

local function basisFor(entry, node)
	if node.rotationOverride ~= nil then
		node.inheritRotation = node.rotationOverride
	end

	local parent = node.parent
	if not parent then
		depend(node.object, "matrix")
		return m.mul(node.object.matrix, node.restObject)
	end

	local parentWorld = parentWorldFor(node)
	local relative = node.restRelative
	local parentBasis = parentWorld
	local inherit = node.data.inherit_scale or "FULL"
	if inherit == "FULL" and node.inheritRotation ~= false then
		local result = m.mul(parentWorld, relative)
		node.locationBase = result
		return result
	end

	depend(node.object, "matrix")
	depend(parent.object, "matrix")
	local parentPose = (inherit ~= "FULL" or node.inheritRotation == false)
		and m.mul(objectInverse(parent.object), parentWorld)
	if inherit == "NONE_LEGACY" then
		parentBasis = m.mul(parent.object.matrix, m.normalizedColumns(parentPose))
	elseif inherit == "NONE" then
		parentBasis = m.mul(parent.object.matrix, m.orthogonalizedY(parentPose))
	elseif inherit == "AVERAGE" then
		local s = m.scale(parentPose)
		parentBasis = m.mul(
			parent.object.matrix,
			m.compose(m.toCFrame(parentPose), Vector3.one * math.abs(s.X * s.Y * s.Z) ^ (1 / 3))
		)
	elseif inherit == "FIX_SHEAR" or inherit == "ALIGNED" then
		parentBasis =
			m.mul(parent.object.matrix, m.compose(m.toCFrame(parentPose), m.scale(parentPose)))
	end

	local result = m.mul(parentBasis, relative)

	node.locationBase = m.mul(parentWorld, relative)
	result = m.withPosition(result, m.position(node.locationBase))
	if node.inheritRotation == false then
		local restParent = parent.restObject
		local inheritedScale = (inherit == "NONE" or inherit == "NONE_LEGACY") and Vector3.one
			or m.scale(parentPose)
		local rotationParent = m.compose(m.toCFrame(restParent), inheritedScale)
		local rotationBase = m.mul(m.mul(parent.object.matrix, rotationParent), relative)
		node.locationBase = m.mul(parentWorld, relative)
		result = m.withPosition(rotationBase, m.position(node.locationBase))
	end

	return result
end

local function applyBasis(node)
	local basis = node.effectiveBasis or node.basis
	local world = m.mul(node.base, basis)
	if node.locationBase then
		world = m.withPosition(world, m.point(node.locationBase, m.position(basis)))
	end

	if node.data.connected then
		world = m.withPosition(world, m.position(node.base))
	end

	if node.data.local_location == false then
		local parent = node.parent and parentWorldFor(node) or node.object.matrix
		world = m.withPosition(world, m.position(node.base) + m.vector(parent, m.position(basis)))
	end

	return world
end

local function writeInput(node, preparedPose, preparedFrame)
	local localPose = preparedPose or m.mul(node.restLocal, node.basis)
	assert(m.isFinite(localPose), "Invalid authored armature pose")
	node.c0 = preparedFrame or m.toCFrame(m.translationScaled(localPose, node.entry.scale))
	if not node.anchor then
		return
	end

	local inputFrame = if preparedFrame
		then preparedFrame.Rotation + m.position(localPose)
		else m.toCFrame(localPose)
	node.anchor:SetAttribute("EclipseArmatureInputC0", inputFrame)
	node.anchor:SetAttribute("EclipseArmatureInputScale", m.scale(localPose))
end

local function rememberInput(node)
	local entry = node.entry
	entry.pendingInputs = entry.pendingInputs or {}
	if not entry.pendingInputs[node] then
		entry.pendingInputs[node] = {
			basis = node.basis,
			c0 = node.c0,
			lastC0Input = node.lastC0Input,
			lastScaleInput = node.lastScaleInput,
			properties = table.clone(node.properties),
		}
	end
end

local function setNodeBasis(node, basis, c0, scaleInput)
	local ok, result, localPose = pcall(function()
		assert(m.isFinite(basis), "Invalid armature input")
		local localPose = m.mul(node.restLocal, basis)
		local frame = m.toCFrame(m.translationScaled(localPose, node.entry.scale))
		return frame, localPose
	end)
	if not ok then
		report(node.entry, "Rejected input for " .. node.id .. ": " .. tostring(result))
		return false
	end

	rememberInput(node)
	node.basis = basis
	node.lastC0Input = c0
	node.lastScaleInput = scaleInput
	writeInput(node, localPose, result)

	if c0 then
		node.c0 = c0:Orthonormalize()
	end

	dirty(node.entry)
	return true
end

function runtime.setBasis(rig, id, basis)
	local entry = getEntry(rig)
	local node = entry and entry.nodes[id]
	if not node then
		return false
	end

	local ok, parsed = pcall(m.readStrict, basis)
	if not ok then
		report(entry, "Rejected invalid basis for " .. id)
		return false
	end

	return setNodeBasis(node, parsed)
end

function runtime.setProperty(rig, object, key, value, boneName, transient)
	local entry = getEntry(rig)
	if not entry then
		return false
	end

	local owner = boneName and entry.nodes[object .. "::" .. boneName] or entry.objects[object]
	if not owner then
		return false
	end

	if owner.properties[key] == value then
		return true
	end

	if typeof(value) == "number" and (value ~= value or math.abs(value) == math.huge) then
		return false
	end

	if owner.entry then
		rememberInput(owner)
	else
		entry.pendingObjects = entry.pendingObjects or {}
		if not entry.pendingObjects[owner] then
			entry.pendingObjects[owner] =
				{ matrix = owner.matrix, properties = table.clone(owner.properties) }
		end
	end

	owner.properties[key] = value
	dirty(entry)
	propertiesChanged(entry)
	if transient then
		return true
	end

	entry.pendingOverrides = entry.pendingOverrides or table.clone(entry.overrides)
	entry.overrides[httpService:JSONEncode({ object, boneName or "", key })] =
		{ object = object, bone = boneName, key = key, value = value }
	local records = {}
	for _, record in entry.overrides do
		table.insert(records, record)
	end

	local previous = entry.arm:FindFirstChild("EclipseArmaturePropertyValues")
	if previous then
		previous:Destroy()
	end

	armatureData.write(entry.arm, "EclipseArmaturePropertyValues", httpService:JSONEncode(records))
	return true
end

function runtime.propertyRevision(rig)
	local entry = entries[rig]
	return entry and not entry.disposed and entry.propertyRevision or 0
end

function runtime.properties(rig)
	local entry = getEntry(rig)
	local out = {}
	if not entry then
		return out
	end

	local function append(owner, object, bone)
		for key, value in owner.properties do
			if typeof(value) == "number" or typeof(value) == "boolean" then
				table.insert(out, {
					object = object,
					bone = bone,
					key = key,
					value = value,
					default = (owner.defaults or owner.data.properties or {})[key],
				})
			end
		end
	end

	for name, object in entry.objects do
		append(object, name)
	end

	for _, node in entry.list do
		append(node, node.data.armature, node.data.name)
	end

	table.sort(out, function(a, b)
		return a.object .. (a.bone or "") .. a.key < b.object .. (b.bone or "") .. b.key
	end)
	return out
end

function runtime.setObjectMatrix(rig, object, matrix)
	local entry = getEntry(rig)
	local owner = entry and entry.objects[object]
	if not owner then
		return false
	end

	local ok, parsed = pcall(m.readStrict, matrix)
	if not ok then
		return false
	end

	entry.pendingObjects = entry.pendingObjects or {}
	if not entry.pendingObjects[owner] then
		entry.pendingObjects[owner] =
			{ matrix = owner.matrix, properties = table.clone(owner.properties) }
	end

	owner.matrix = parsed
	dirty(entry)
	return true
end

function runtime.reset(rig)
	local entry = getEntry(rig)
	if not entry then
		return
	end

	for _, node in entry.list do
		rememberInput(node)
		node.basis = m.read(node.data.basis_matrix)
		node.lastC0Input, node.lastScaleInput = nil, nil
		node.properties = table.clone(node.data.properties or {})
		writeInput(node)
	end

	entry.pendingObjects = entry.pendingObjects or {}
	for _, object in entry.objects do
		if not entry.pendingObjects[object] then
			entry.pendingObjects[object] =
				{ matrix = object.matrix, properties = table.clone(object.properties) }
		end

		object.matrix = table.clone(object.original)
		object.properties = table.clone(object.defaults)
	end

	entry.pendingOverrides = entry.pendingOverrides or table.clone(entry.overrides)
	table.clear(entry.overrides)
	local values = entry.arm:FindFirstChild("EclipseArmaturePropertyValues")
	if values then
		values:Destroy()
	end

	propertiesChanged(entry)
	dirty(entry)
	for _, node in entry.list do
		node.constraintPrevious = node.initialWorld
	end

	entry.constraintRevision = entry.inputRevision
end

local function sameMatrix(a, b)
	if not a or not b then
		return false
	end

	if a == b then
		return true
	end

	for i = 1, 12 do
		if a[i] ~= b[i] then
			return false
		end
	end

	return true
end

local function sameDisplay(a, b)
	return a == b
		or a
			and b
			and a.custom_shape_scale_xyz == b.custom_shape_scale_xyz
			and a.custom_shape_translation == b.custom_shape_translation
			and a.custom_shape_rotation_euler == b.custom_shape_rotation_euler
end

local function sameInput(a, b)
	if typeof(a) ~= "table" or typeof(b) ~= "table" then
		return a == b
	end

	for key, value in a do
		if not sameInput(value, b[key]) then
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

function runtime.evaluate(rig, force)
	if deferredEdits[rig] then
		if
			not force
			and not samplingRigs[rig]
			and preferences.get("DeferredArmatureUpdates") == true
		then
			return false
		end

		runtime.endDeferredEdit(rig)
	end

	if interactiveDepth > 0 and not force then
		return false
	end

	local entry = getEntry(rig)
	if not entry or entry.disposed or entry.preparing or entry.evaluating then
		return false
	end

	local repaired = not samplingRigs[rig] and geometry.repair(entry.arm)
	local pendingPresentation = not samplingRigs[rig] and entry.sampledPresentation
	local movement = masterControl.movement(rig)
	local placement = entry.placementPart
	local delta
	if placement and placement:IsDescendantOf(rig) then
		if not placement.CFrame:FuzzyEq(entry.placementFrame, 1e-6) then
			delta = placement.CFrame * entry.placementFrame:Inverse()
			entry.placementFrame = placement.CFrame
		end
	elseif movement ~= entry.masterMovement then
		delta = movement * entry.masterMovement:Inverse()
	end
	entry.masterMovement = movement
	if delta then
		entry.fit = (delta * entry.fit):Orthonormalize()
		entry.fitMatrix = m.fromCFrame(entry.fit)
		dirty(entry)
	end

	if entry.rotationRevision ~= rotationMode.revision() then
		entry.rotationRevision = rotationMode.revision()
		dirty(entry)
	end

	local presentationOnly = not force and not entry.dirty and pendingPresentation
	if pendingPresentation then
		entry.dirty = true
	end

	if not force and not entry.dirty then
		return repaired == true
	end

	entry.evaluating = true
	if force or not entry.memoEpoch then
		entry.memoEpoch = (entry.memoEpoch or 0) + 1
	end

	local memoEpoch = entry.memoEpoch
	local inputRevision = entry.inputRevision
	if entry.constraintRevision ~= inputRevision then
		for _, node in entry.list do
			node.constraintPrevious = node.committedWorld or node.initialWorld
		end

		entry.constraintRevision = inputRevision
	end

	local previousShapes = {}
	for _, keys in entry.shapeKeys do
		for _, key in keys do
			previousShapes[key] = key.value
		end
	end

	local function run()
		if not presentationOnly then
			local evaluateNode, solveGroup
			local driverValues = {}
			local transformMemo = entry.transformMemo
			if not transformMemo then
				transformMemo = {}
				entry.transformMemo = transformMemo
			end

			local function sameInfluence(a, b)
				if a == b then
					return true
				end

				if not a or not b then
					return false
				end

				for key, value in a do
					if b[key] ~= value then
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

			local function inputsUnchanged(node, memo)
				if
					not memo
					or memo.epoch ~= memoEpoch
					or memo.basis ~= node.basis
					or memo.rotationOverride ~= node.rotationOverride
					or memo.inheritRotation ~= node.inheritRotation
					or memo.laggedParent ~= node.laggedParent
					or not sameInfluence(memo.influence, driverValues[node])
				then
					return false
				end

				local effective = node.effectiveBasis
				if effective == node.basis then
					if memo.effective ~= memo.basis then
						return false
					end
				elseif
					memo.effective == memo.basis or not matricesEqual(effective, memo.effective)
				then
					return false
				end

				local revisions = entry.constraintRevisions
				local remembered = memo.revisions
				for index, c in node.constraints do
					if (revisions[c] or 0) ~= remembered[index] then
						return false
					end
				end

				return true
			end

			local function snapshotInputs(node, memo)
				if not memo then
					memo = { revisions = {} }
				end

				memo.epoch = nil
				memo.world = nil
				memo.basis = node.basis
				memo.effective = node.effectiveBasis
				memo.rotationOverride = node.rotationOverride
				memo.inheritRotation = node.inheritRotation
				memo.laggedParent = node.laggedParent
				memo.influence = driverValues[node]
				local revisions = entry.constraintRevisions
				local remembered = memo.revisions
				table.clear(remembered)
				for index, c in node.constraints do
					remembered[index] = revisions[c] or 0
				end

				return memo
			end

			local function restoreNode(node)
				node.world = node.committedWorld
				node.editWorld = node.committedEditWorld
				node.base = node.committedBase
				node.locationBase = node.committedLocationBase
				node.status = "done"
			end

			local function analyzeDeps(deps)
				if not deps then
					return true, false
				end

				local outerRecorder, outerSkip = recorder, recorderSkip
				recorder, recorderSkip = nil, nil
				local unchanged, common, static = true, nil, false
				for i = 1, #deps, 3 do
					local owner, key, remembered = deps[i], deps[i + 1], deps[i + 2]
					local value = owner[key]
					local delta
					if key == "world" then
						if owner.status == nil then
							evaluateNode(owner)
						end

						if owner.status ~= "done" then
							unchanged, common = false, false
							break
						end

						value = owner.world
						if value ~= remembered then
							delta = deltaOf(owner)
						end
					elseif key == "base" then
						if value == nil then
							if owner.parent then
								evaluateNode(owner.parent)
							end

							owner.base = stableBase(owner, basisFor(entry, owner))
							value = owner.base
						end

						if value ~= remembered then
							delta = baseDeltaOf(owner)
						end
					end

					if value ~= remembered then
						unchanged = false
						if common ~= false then
							if not delta or (common and common ~= delta) then
								common = false
							else
								common = delta
							end
						end
					elseif key ~= "matrix" then
						static = true
					end
				end

				recorder, recorderSkip = outerRecorder, outerSkip
				if unchanged or static or not common then
					return unchanged, false
				end

				return false, common
			end

			local function refreshDeps(deps)
				if not deps then
					return
				end

				for i = 1, #deps, 3 do
					deps[i + 2] = deps[i][deps[i + 1]]
				end
			end

			local function propagateNode(node, delta)
				node.world = m.mul(delta, node.committedWorld)
				node.editWorld = m.mul(delta, node.committedEditWorld)
				local locationBase = node.committedLocationBase
				node.locationBase = locationBase and m.mul(delta, locationBase) or nil
				node.frameDelta = delta
				node.propagated = true
				node.status = "done"
				refreshDeps(node.deps)
			end

			local function groupClean(group, influence)
				local memo = group.memo
				if not memo or memo.epoch ~= memoEpoch or memo.influence ~= influence then
					return false, false
				end

				for node, world in memo.outputs do
					if node.committedWorld ~= world then
						return false, false
					end
				end

				local propagable = objectUniform(group.owner.object)
				for node, inputs in memo.inputs do
					if not inputsUnchanged(node, inputs) then
						return false, false
					end

					if not node.propagable or node.inheritRotation == false then
						propagable = false
					end
				end

				local unchanged, common = analyzeDeps(group.deps)
				if unchanged then
					return true, false
				end

				return false, propagable and common and rigidDeltas[common] == true
			end
			for _, object in entry.objects do
				object.hide_viewport = object.data.hide_viewport == true
				object.followed = nil
			end

			for _, node in entry.list do
				node.status = nil
				node.world = nil
				node.base = nil
				node.locationBase = nil
				node.laggedParent = entry.hasCycleSchedule
						and node.parent
						and entry.cycleParents[node.id] == node.parent.id
					or false
				if not entry.hasCycleSchedule then
					for _, c in node.parent and node.parent.constraints or {} do
						if
							c.type == "DAMPED_TRACK"
							and c.target_id == node.id
							and c.enabled ~= false
							and not c.mute
							and (tonumber(c.influence) or 1) > 0
						then
							node.laggedParent = true
							break
						end
					end
				end

				node.effectiveBasis = node.basis
				node.frameDelta = nil
				node.baseDelta = nil
				node.propagated = nil
				node.drivenChannels = nil
				node.inheritRotation = node.data.inherit_rotation
				node.rotationOverride = nil
				if node.adapter then
					local value, found = rotationMode.authored(
						node.adapter,
						timelineState.Keyframes[node.adapter],
						entry.time or 0
					)
					if found then
						node.rotationOverride = value
					end
				end

				node.hidden = node.visibility.boneHidden
				node.unselectable = node.visibility.unselectable
				node.display = node.defaultDisplay
					and (
						node.hasDisplayDrivers and table.clone(node.defaultDisplay)
						or node.defaultDisplay
					)
			end

			for _, group in entry.groups do
				group.status = nil
			end

			entry.constraintCache = entry.constraintCache or {}
			entry.constraintRevisions = entry.constraintRevisions or {}
			local ctx = {
				worldSpace = worldValue,
				sourceScale = tonumber(entry.data.scale) or 1,
				constraintCache = entry.constraintCache,
				constraintRevisions = entry.constraintRevisions,
			}
			local inverses = {}
			ctx.inverse = function(matrix)
				local inverse = inverses[matrix]
				if not inverse then
					inverse = m.inverse(matrix)
					inverses[matrix] = inverse
				end

				return inverse
			end

			ctx.unsupported = function(node, c, detail)
				report(entry, node.id .. " / " .. c.name .. ": " .. detail)
			end

			ctx.influence = function(node, c)
				local values = driverValues[node]
				return values and values[c.name] or tonumber(c.influence) or 1
			end

			local function readVariable(variable)
				local t = (variable.targets or {})[1]
				if not t then
					return nil
				end

				local object = objectName(t)
				if t.id_type == "ARMATURE" then
					object = entry.armatureObjects[object] or object
				end

				if variable.type == "SINGLE_PROP" then
					local value = propertyAt(entry, object, t.data_path or "")
					if value ~= nil then
						return value
					end

					report(
						entry,
						"Unsupported driver property "
							.. tostring(object)
							.. " / "
							.. tostring(t.data_path)
					)
				elseif variable.type == "TRANSFORMS" then
					local node = entry.nodes[t.target_id or (tostring(object) .. "::" .. tostring(
						t.bone_target
					))]
					local objectEntry = not node and entry.objects[object]
					if node or objectEntry then
						local matrix, order, source, extra, space
						if node then
							space = t.transform_space
							if space == "WORLD_SPACE" then
								source = evaluateNode(node)
							elseif space == "LOCAL_SPACE" then
								source = evaluateNode(node)
								extra = node.base
							else
								source = node.effectiveBasis or node.basis
								space = nil
							end

							order = node.data.rotation_mode
						else
							local basis = objectEntry.data.matrix_basis
							if
								t.transform_space ~= "WORLD_SPACE"
								and typeof(basis) == "table"
								and #basis == 16
							then
								source = basis
								space = "BASIS"
							else
								source = objectEntry.matrix
								space = "WORLD_SPACE"
							end

							order = objectEntry.data.rotation_mode
						end

						local memo = transformMemo[t]
						if
							memo
							and memo.source == source
							and memo.extra == extra
							and memo.order == order
							and memo.space == space
						then
							return memo.value
						end

						if space == "WORLD_SPACE" then
							matrix = m.mul(m.inverse(worldValue), source)
						elseif space == "LOCAL_SPACE" then
							matrix = m.mul(m.inverse(extra), source)
						elseif space == "BASIS" then
							matrix = m.read(source)
						else
							matrix = source
						end

						local value = transformChannel(
							matrix,
							t.transform_type or "LOC_X",
							t.rotation_mode or "AUTO",
							order,
							tonumber(entry.data.scale) or 1
						)
						transformMemo[t] = {
							source = source,
							extra = extra,
							order = order,
							space = space,
							value = value,
						}
						return value
					end
				else
					report(entry, "Unsupported driver variable type " .. tostring(variable.type))
				end

				if t.evaluated_value ~= nil then
					return t.evaluated_value
				end

				return t.use_fallback_value and t.fallback_value or nil
			end

			local function targetOf(c, owner)
				local node = entry.nodes[c.target_id]
				if node then
					local delayed = owner
						and entry.cycleTargets[owner.id]
						and entry.cycleTargets[owner.id][node.id]
					local world
					if delayed then
						depend(node, "constraintPrevious")
						world = node.constraintPrevious
					end

					if not world then
						world = evaluateNode(node)
					end

					if c.weight ~= nil then
						depend(node.object, "matrix")
					end
					local offset = (tonumber(c.head_tail) or 0) * (tonumber(node.data.length) or 0)
					if offset ~= 0 then
						world = m.withPosition(world, m.point(world, Vector3.new(0, offset, 0)))
					end

					return node, world, node.data.rotation_mode
				end

				local name = c.target and (c.target.object or c.target.id)
				local object = entry.objects[name]
				if object then
					depend(object, "matrix")
				end

				return nil, object and object.matrix, object and object.data.rotation_mode
			end

			ctx.target = targetOf
			ctx.space = function(node, space, c)
				if space == "CUSTOM" then
					local custom = entry.nodes[c.space_target_id]
					if custom then
						return evaluateNode(custom)
					end

					local name = c.space_object and (c.space_object.object or c.space_object.id)
					local object = entry.objects[name]
					if object then
						depend(object, "matrix")
						return object.matrix
					end

					return worldValue
				end

				if not node or space == nil or space == "WORLD" then
					return worldValue
				end

				if space == "POSE" then
					depend(node.object, "matrix")
					return node.object.matrix
				end

				if space == "LOCAL_WITH_PARENT" then
					depend(node.object, "matrix")
					return m.mul(node.object.matrix, node.restObject)
				end

				if space == "LOCAL" or space == "LOCAL_OWNER_ORIENT" then
					if not node.base then
						if node.parent then
							evaluateNode(node.parent)
						end

						node.base = stableBase(node, basisFor(entry, node))
					end

					depend(node, "base")
					return node.base
				end

				return worldValue
			end

			local function applyConstraints(node, world, first, last)
				for i = first or 1, last or #node.constraints do
					world = constraintsModule.apply(ctx, node, world, node.constraints[i])
					node.world = world
				end

				return world
			end

			local function connectedHead(node, world)
				if node.data.connected and node.parent then
					return m.withPosition(
						world,
						m.point(parentWorldFor(node), Vector3.new(0, node.parent.data.length, 0))
					)
				end

				return world
			end

			local function preNode(node, group)
				if node.parent then
					evaluateNode(node.parent, group)
				end

				node.base = stableBase(node, basisFor(entry, node))
				local world = applyBasis(node)
				node.world = world
				local last = group.ends and group.ends[node] and group.ends[node].index - 1
					or node == group.owner and group.index - 1
					or #node.constraints
				local input = applyConstraints(node, world, 1, last)
				node.editWorld = input
				return input
			end

			solveGroup = function(group)
				if group.sharedGroup then
					return solveGroup(group.sharedGroup)
				end

				if group.status == "done" then
					return
				end

				if group.status == "running" then
					return
				end

				group.status = "running"
				local chain = {}
				local relative = {}
				local indices = {}
				for i, node in group.chain do
					indices[node] = i
				end

				local groupInfluence = ctx.influence(group.owner, group.constraint)
				local checkRecorder, checkSkip = recorder, recorderSkip
				recorder, recorderSkip = nil, nil
				for _, node in group.chain do
					node.status = "running"
					preNode(node, group)
				end

				local clean, common = groupClean(group, groupInfluence)
				recorder, recorderSkip = checkRecorder, checkSkip
				if clean or common then
					local outputs = group.memo.outputs
					for node in outputs do
						if clean then
							restoreNode(node)
						else
							propagateNode(node, common)
							outputs[node] = node.world
						end
					end

					if common then
						refreshDeps(group.deps)
					end

					group.status = "done"
					for _, member in group.members or { group } do
						member.status = "done"
					end

					return
				end

				local groupMemo = group.memo
				if not groupMemo then
					groupMemo = { outputs = {}, inputs = {} }
					group.memo = groupMemo
				end

				groupMemo.epoch = nil
				local skip = table.clone(indices)
				local groupInputs = groupMemo.inputs
				for _, node in group.chain do
					groupInputs[node] = snapshotInputs(node, groupInputs[node])
				end

				for _, member in group.members or { group } do
					local owner = member.owner
					skip[owner] = skip[owner] or true
					if not indices[owner] then
						groupInputs[owner] = snapshotInputs(owner, groupInputs[owner])
					end
				end

				local outerRecorder, outerSkip = recorder, recorderSkip
				local deps = group.deps
				if deps then
					table.clear(deps)
				else
					deps = {}
					group.deps = deps
				end

				recorder, recorderSkip = deps, skip
				depend(group.owner.object, "matrix")
				local objectMatrix = group.owner.object.matrix
				local objectInverse = objectInverse(group.owner.object)
				local solverRoot, solverInverse

				local function normalizedColumns(matrix)
					local result = m.withPosition(matrix, Vector3.zero)
					for column = 1, 3 do
						local length = m.column(result, column).Magnitude
						if length > 1e-15 then
							result[column] /= length
							result[column + 4] /= length
							result[column + 8] /= length
						end
					end

					return result
				end

				local function rawFrame(matrix)
					return CFrame.new(
						0,
						0,
						0,
						matrix[1],
						matrix[2],
						matrix[3],
						matrix[5],
						matrix[6],
						matrix[7],
						matrix[9],
						matrix[10],
						matrix[11]
					)
				end

				for i, node in group.chain do
					node.status = "running"
					local world = preNode(node, group)
					local pose = m.mul(objectInverse, world)
					local parentPose = node.parent and m.mul(objectInverse, node.parent.world)
						or m.identity()
					relative[i] = m.mul(m.inverse(parentPose), pose)
					local parentRotation = normalizedColumns(parentPose)
					local poseRotation = normalizedColumns(pose)
					if i == 1 then
						solverRoot = m.withPosition(parentRotation, m.position(pose))
						solverInverse = m.inverse(solverRoot)
					end

					local restRotation =
						m.withPosition(node.restRelative or node.restObject, Vector3.zero)
					local inverseParent = m.inverse(parentRotation)
					local sourceBasis =
						m.mul(m.inverse(restRotation), m.mul(inverseParent, poseRotation))
					local start = Vector3.zero
					if i > 1 then
						local parentTail = m.position(parentPose)
							+ m.column(parentPose, 2) * (tonumber(node.parent.data.length) or 0)
						start = m.vector(inverseParent, m.position(pose) - parentTail)
					end

					chain[i] = {
						head = m.point(solverInverse, m.position(pose)),
						rot = rawFrame(m.mul(solverInverse, poseRotation)),
						solverRestBasis = rawFrame(restRotation),
						solverBasis = rawFrame(sourceBasis),
						solverStart = start,
						length = (tonumber(node.data.length) or 0) * m.column(pose, 2).Magnitude,
						minStretchLength = 0.001 * (tonumber(entry.data.scale) or 1),
						solverParent = group.members and (indices[node.parent] or 0) or nil,
					}
				end

				local c = group.constraint
				local _, target = targetOf(c)
				local influence = groupInfluence
				if target and influence > 0 and c.enabled ~= false and not c.mute then
					local pole = entry.nodes[c.pole_target_id]
					local polePosition = pole
						and m.point(
							solverInverse,
							m.point(objectInverse, m.position(evaluateNode(pole)))
						)
					local weights, stretchWeights = {}, {}
					for i, node in group.chain do
						local ik = node.data.ik_settings or node.data.ik or {}
						local stretch = tonumber(ik.ik_stretch or node.data.ik_stretch) or 0
						stretchWeights[i] = c.use_stretch
								and stretch > 0
								and math.clamp(stretch * stretch, 0.01, 1)
							or 0
						local unlocked, hinge = 0, nil
						for d, axis in { "x", "y", "z" } do
							local lock = ik["lock_ik_" .. axis] or node.data["lock_ik_" .. axis]
							local stiffness = tonumber(
								ik["ik_stiffness_" .. axis] or node.data["ik_stiffness_" .. axis]
							) or 0
							weights[(i - 1) * 3 + d] = lock and 0
								or 1 - math.clamp(stiffness, 0, 0.99)
							if not lock then
								unlocked += 1
								hinge = d
							end
						end

						if unlocked == 1 then
							chain[i].solverHinge = hinge
						end
					end

					local goal = m.point(solverInverse, m.point(objectInverse, m.position(target)))
					local angle, iterations =
						tonumber(c.pole_angle) or 0, tonumber(c.iterations) or 500
					local soft = 100

					local goals
					if group.members then
						goals = {}
						for _, member in group.members do
							local _, matrix = targetOf(member.constraint)
							if matrix then
								goals[#goals + 1] = {
									index = indices[member.owner],
									position = m.point(
										solverInverse,
										m.point(objectInverse, m.position(matrix))
									),
								}
							end
						end
					end

					local inputs = {
						chain,
						goal,
						polePosition or false,
						angle,
						iterations,
						weights,
						influence,
						stretchWeights,
						soft,
						goals or false,
					}
					local solution = group.solution
					if not solution or not sameInput(inputs, group.solutionInputs) then
						solution = goals
								and boneIk.solveRigidTree(chain, goals, iterations, weights)
							or boneIk.solveRigidChain(
								chain,
								goal,
								polePosition,
								angle,
								iterations,
								weights,
								influence,
								stretchWeights,
								soft
							)
						group.solutionInputs, group.solution = inputs, solution
					end

					local function columnLength(matrix, index, length)
						local current = m.column(matrix, index).Magnitude
						local factor = current > 1e-15 and length / current or 0
						matrix[index] *= factor
						matrix[index + 4] *= factor
						matrix[index + 8] *= factor
					end

					for i, node in group.chain do
						local parentPose = node.parent and m.mul(objectInverse, node.parent.world)
							or m.identity()
						local posed = m.mul(parentPose, relative[i])
						local originalScale = m.scale(posed)
						local delta = solution[i].delta
						if not delta then
							local before = i == 1 and chain[i].rot
								or chain[i - 1].rot:Inverse() * chain[i].rot
							local after = i == 1 and solution[i].rot
								or solution[i - 1].rot:Inverse() * solution[i].rot
							delta = before:Inverse() * after
						end

						local parentIndex = group.members and (indices[node.parent] or 0) or i - 1
						local parentStretch = parentIndex > 0
								and (solution[parentIndex].stretch or 1)
							or 1
						local stretch = parentStretch ~= 0
								and (solution[i].stretch or 1) / parentStretch
							or 1
						local blend = solution[i].resultInfluence
							or (polePosition and influence or 1)
						stretch = 1 + (stretch - 1) * blend

						columnLength(posed, 1, originalScale.Y)
						columnLength(posed, 3, originalScale.Y)
						local deltaMatrix = solution[i].deltaMatrix
								and table.clone(solution[i].deltaMatrix)
							or m.fromCFrame(delta)
						for column = 1, 3 do
							deltaMatrix[column] *= stretch
							deltaMatrix[column + 4] *= stretch
							deltaMatrix[column + 8] *= stretch
						end

						posed = m.mul(posed, deltaMatrix)
						columnLength(posed, 1, originalScale.X * m.column(deltaMatrix, 1).Magnitude)
						columnLength(posed, 3, originalScale.Z * m.column(deltaMatrix, 3).Magnitude)
						node.world = m.mul(objectMatrix, posed)
					end
				end

				for _, node in group.chain do
					node.status = "done"
				end

				group.status = "done"
				for _, member in group.members or { group } do
					member.status = "done"
					if member.constraint.use_tail == false then
						member.owner.world = preNode(member.owner, member)
					end

					member.owner.world = connectedHead(
						member.owner,
						applyConstraints(member.owner, member.owner.world, member.index + 1)
					)
				end

				recorder, recorderSkip = outerRecorder, outerSkip
				local outputs = groupMemo.outputs
				table.clear(outputs)
				for _, node in group.chain do
					local committed = node.committedWorld
					if
						committed
						and node.world ~= committed
						and matricesEqual(node.world, committed)
					then
						node.world = committed
					end

					outputs[node] = node.world
				end

				groupMemo.influence = groupInfluence
				groupMemo.epoch = memoEpoch
			end

			local function followObject(object)
				local follow = object.follow
				if follow and not object.followed then
					object.followed = true
					local matrix = m.mul(evaluateNode(follow.node), follow.offset)
					if not matricesEqual(matrix, object.matrix) then
						object.matrix = matrix
					end
				end
			end

			evaluateNode = function(node, skipGroup)
				if node.status == "done" then
					depend(node, "world")
					return node.world
				end

				if node.status == "running" then
					if node.world then
						depend(node, "world")
						return node.world
					end

					report(entry, "Cyclic dependency at " .. node.id)
					return m.read(node.data.pose_matrix)
				end

				followObject(node.object)

				for _, group in node.groups or {} do
					if
						group ~= skipGroup
						and (not skipGroup or group.sharedGroup ~= skipGroup)
						and not group.constraint.mute
						and group.constraint.enabled ~= false
						and ctx.influence(group.owner, group.constraint) > 0
					then
						solveGroup(group)
						if node.world then
							depend(node, "world")
							return node.world
						end
					end
				end

				local memo = node.memo
				local clean = memo ~= nil
					and node.committedWorld ~= nil
					and node.committedWorld == memo.world
					and inputsUnchanged(node, memo)
				if not clean then
					memo = snapshotInputs(node, memo)
					node.memo = memo
				end

				local selfSet = node.selfSet
				if not selfSet then
					selfSet = { [node] = true }
					node.selfSet = selfSet
				end

				local outerRecorder, outerSkip = recorder, recorderSkip
				local scratch = node.scratch
				if scratch then
					table.clear(scratch)
				else
					scratch = {}
					node.scratch = scratch
				end

				recorder, recorderSkip = scratch, selfSet
				node.status = "running"
				if node.parent and not node.laggedParent then
					evaluateNode(node.parent, skipGroup)
				end

				node.base = stableBase(node, basisFor(entry, node))
				local world = applyBasis(node)
				node.world = world
				if clean then
					local unchanged, common = analyzeDeps(node.deps)
					if unchanged then
						recorder, recorderSkip = outerRecorder, outerSkip
						restoreNode(node)
						depend(node, "world")
						return node.world
					end

					if
						common
						and node.propagable
						and node.inheritRotation ~= false
						and (rigidDeltas[common] or #node.constraints == 0)
					then
						recorder, recorderSkip = outerRecorder, outerSkip
						propagateNode(node, common)
						memo.world = node.world
						depend(node, "world")
						return node.world
					end
				end

				recorder, recorderSkip = scratch, selfSet
				world = applyConstraints(node, world)
				node.editWorld = world
				world = connectedHead(node, world)
				local committed = node.committedWorld
				if committed and world ~= committed and matricesEqual(world, committed) then
					world = committed
				end

				node.world, node.status = world, "done"
				node.deps, node.scratch = scratch, node.deps
				recorder, recorderSkip = outerRecorder, outerSkip
				memo.world = world
				memo.epoch = memoEpoch
				depend(node, "world")
				return world
			end

			local function component(vector, index, value)
				return Vector3.new(
					index == 0 and value or vector.X,
					index == 1 and value or vector.Y,
					index == 2 and value or vector.Z
				)
			end

			local function booleanDriver(value)
				return math.abs(Vector3.new(value, 0, 0).X) >= 1
			end

			for _, driver in entry.drivers do
				if not driver.mute then
					local value, err = drivers.evaluate(
						driver,
						readVariable,
						(entry.time or 0) * (tonumber(entry.data.fps) or 24)
					)
					if typeof(value) == "number" and value == value then
						local node, field = driver.node, driver.field
						if driver.kind == "shapeKey" then
							local key = driver.shapeKey
							key.value = math.clamp(value, key.min, key.max)
						elseif driver.kind == "constraintTarget" then
							local target = driver.targetObject
							value = math.clamp(value, 0, 1)
							if target.weight ~= value then
								target.weight = value
								local constraint = driver.constraintObject
								entry.constraintRevisions[constraint] = (
									entry.constraintRevisions[constraint] or 0
								) + 1
							end
						elseif driver.kind == "constraint" then
							if field == "influence" then
								driverValues[node] = driverValues[node] or {}
								driverValues[node][driver.constraint] = value
							else
								local constraint = driver.constraintObject
								local nextValue = value
								if driver.boolean then
									nextValue = booleanDriver(value)
								end

								if constraint[field] ~= nextValue then
									constraint[field] = nextValue
									if field == "mute" then
										constraint.enabled = not nextValue
											and constraint.is_valid ~= false
									end

									entry.constraintRevisions[constraint] = (
										entry.constraintRevisions[constraint] or 0
									) + 1
								end
							end
						elseif driver.kind == "objectVisibility" then
							if driver.object then
								driver.object[field] = booleanDriver(value)
							end
						elseif field == "hide" then
							node.hidden = booleanDriver(value)
						elseif field == "hide_select" then
							node.unselectable = booleanDriver(value)
						elseif field == "use_inherit_rotation" then
							node.inheritRotation = booleanDriver(value)
						elseif field:sub(1, 13) == "custom_shape_" then
							if node.display then
								if field == "custom_shape_translation" then
									value *= tonumber(entry.data.scale) or 1
								end

								node.display[field] =
									component(node.display[field], driver.array_index, value)
							end
						else
							local order = node.data.rotation_mode
							if order == "QUATERNION" or order == "AXIS_ANGLE" then
								order = "XYZ"
							end

							local channels = node.drivenChannels
							if not channels then
								channels = {
									location = m.position(node.basis),
									scale = m.scale(node.basis),
									rotation_euler = m.euler(m.toCFrame(node.basis), order),
								}
								node.drivenChannels = channels
							end

							if field == "location" then
								value *= tonumber(entry.data.scale) or 1
							end

							if field == "rotation_quaternion" then
								if not channels.rotation_quaternion then
									channels.rotation_quaternion = { quaternionOf(node.basis) }
								end

								channels.rotation_quaternion[(driver.array_index or 0) + 1] = value
								channels.quaternionDriven = true
							else
								channels[field] =
									component(channels[field], driver.array_index, value)
							end

							local rotation
							if channels.quaternionDriven then
								local q = channels.rotation_quaternion
								local length =
									math.sqrt(q[1] * q[1] + q[2] * q[2] + q[3] * q[3] + q[4] * q[4])
								rotation = if length > 1e-12
									then CFrame.new(
										0,
										0,
										0,
										q[2] / length,
										q[3] / length,
										q[4] / length,
										q[1] / length
									)
									else CFrame.identity
							else
								rotation = m.fromEuler(channels.rotation_euler, order)
							end

							node.effectiveBasis =
								m.compose(CFrame.new(channels.location) * rotation, channels.scale)
						end
					else
						report(entry, "Driver " .. driver.data_path .. ": " .. tostring(err))
					end
				end
			end

			local roots = {}
			for _, group in entry.groups do
				group.sharedGroup = nil
				local c = group.constraint
				if not c.mute and c.enabled ~= false and ctx.influence(group.owner, c) == 1 then
					local root = group.chain[1]
					roots[root] = roots[root] or {}
					table.insert(roots[root], group)
				end
			end

			entry.mergedGroups = entry.mergedGroups or {}
			for root, members in roots do
				if #members < 2 then
					continue
				end

				local seen, ends, chain = {}, {}, {}
				local eligible = true
				local key = {}
				for _, member in members do
					local c = member.constraint
					if
						ends[member.owner]
						or c.pole_target_id
						or c.use_tail == false
						or c.use_rotation
					then
						eligible = false
						break
					end

					ends[member.owner] = member
					key[#key + 1] = member.owner.id .. ":" .. member.index
					for _, node in member.chain do
						if
							c.use_stretch
							and (tonumber((node.data.ik_settings or {}).ik_stretch) or 0) > 0
						then
							eligible = false
						end

						if not seen[node] then
							seen[node] = true
							chain[#chain + 1] = node
						end
					end
				end

				if not eligible then
					continue
				end

				local id = table.concat(key, "|")
				local merged = entry.mergedGroups[id]
				if not merged then
					merged = {
						owner = members[1].owner,
						index = members[1].index,
						constraint = members[1].constraint,
						chain = chain,
						members = members,
						ends = ends,
					}
					entry.mergedGroups[id] = merged
				end

				merged.status = nil
				for _, member in members do
					member.sharedGroup = merged
				end
			end

			for _, node in entry.list do
				evaluateNode(node)
			end
		end

		for _, node in entry.list do
			assert(m.isFinite(node.world), "Invalid solved pose for " .. node.id)
			node.candidateFrame = node.frameFit == entry.fitMatrix
					and sameMatrix(node.world, node.committedWorld)
					and node.outputFrame
				or fitted(entry, node.world)
		end

		for _, binding in entry.bindings do
			local c1 = binding.target:IsA("JointInstance") and binding.target.C1 or nil
			local affine
			if
				binding.affineFit == entry.fitMatrix
				and binding.affineC1 == c1
				and sameMatrix(binding.affineSource, binding.node.world)
			then
				affine = binding.candidateAffine
			else
				affine = m.mul(fittedMatrix(entry, binding.node.world), binding.offset)
				if c1 then
					affine = m.mul(affine, m.fromCFrame(c1:Inverse()))
				end

				local frame = m.toCFrame(affine)
				binding.candidateAffine, binding.candidateFrame = affine, frame
				binding.affineFit, binding.affineC1, binding.affineSource =
					entry.fitMatrix, c1, binding.node.world
			end

			if binding.part then
				local ratio = m.scale(affine) / binding.restScale
				assert(m.isFiniteVector(ratio), "Invalid native part scale")
			end
		end

		for _, node in entry.list do
			local visible = node.visibility
			node.candidateHidden = not visible.control
				or visible.collectionHidden
				or visible.objectHidden
				or node.hidden
				or node.object.hide_viewport == true
				or (node.display and node.display.custom_shape_scale_xyz.Magnitude < 1e-8)
				or false
			if
				not samplingRigs[rig]
				and node.anchor
				and not node.candidateHidden
				and geometry.prepareVisible
			then
				geometry.prepareVisible(node.anchor)
			end

			if entry.disposed or inputRevision ~= entry.inputRevision then
				return false
			end
		end

		if rigidGeometry.preparePending then
			rigidGeometry.preparePending(entry.rigidGeometry)
		end

		objectGeometry.prepare(entry.objectGeometry)
		if entry.disposed or inputRevision ~= entry.inputRevision then
			return false
		end

		local visibilityChanged = false
		for _, node in entry.list do
			local anchor = node.anchor
			if not samplingRigs[rig] and anchor and anchor.Parent then
				local hidden = node.candidateHidden
				local visual = node.visualCache
				if hidden and not force then
					if visual then
						node.visualCache = nil
						node.visualPending = nil
					end
				elseif
					force
					or not visual
					or visual.fit ~= entry.fitMatrix
					or anchor.CFrame ~= visual.cframe
					or not sameMatrix(node.visualOwner.world, visual.owner)
					or not sameMatrix(node.world, visual.bone)
					or not sameDisplay(node.display, visual.display)
				then
					local localShape
					if anchor:GetAttribute("EclipseArmatureRawDisplay") and node.display then
						local shape = display.matrix(
							node.data,
							node.visualOwner.world,
							entry.fit,
							entry.scale,
							entry.data.scale,
							node.display
						)
						local unscaled = table.clone(node.display)
						unscaled.custom_shape_scale_xyz = Vector3.one
						local rotationFrame, rotationMatrix = m.toCFrameAndRotation(
							display.matrix(
								node.data,
								node.visualOwner.world,
								entry.fit,
								entry.scale,
								entry.data.scale,
								unscaled
							)
						)
						local rotation = rotationFrame.Rotation
						local rawCenter = anchor:GetAttribute("EclipseArmatureRawCenter")
							or Vector3.zero
						anchor.CFrame = CFrame.new(m.point(shape, rawCenter)) * rotation
						localShape =
							m.mul(m.inverse(rotationMatrix), m.withPosition(shape, Vector3.zero))
						localShape = m.withPosition(localShape, -m.vector(localShape, rawCenter))
						local rawSize = anchor:GetAttribute("EclipseArmatureRawSize")
						if typeof(rawSize) == "Vector3" then
							local x, y, z =
								m.column(localShape, 1),
								m.column(localShape, 2),
								m.column(localShape, 3)
							local size = Vector3.new(
								math.max(
									0.05,
									math.abs(x.X) * rawSize.X
										+ math.abs(y.X) * rawSize.Y
										+ math.abs(z.X) * rawSize.Z
								),
								math.max(
									0.05,
									math.abs(x.Y) * rawSize.X
										+ math.abs(y.Y) * rawSize.Y
										+ math.abs(z.Y) * rawSize.Z
								),
								math.max(
									0.05,
									math.abs(x.Z) * rawSize.X
										+ math.abs(y.Z) * rawSize.Y
										+ math.abs(z.Z) * rawSize.Z
								)
							)
							if (anchor.Size - size).Magnitude > 1e-6 then
								anchor.Size = size
							end
						end
					elseif node.visualOriginal then
						local shape = m.mul(
							m.mul(
								fittedMatrix(entry, node.visualOwner.world),
								node.visualInitialInverse
							),
							node.visualOriginal
						)
						local frame, rotationMatrix = m.toCFrameAndRotation(shape)
						anchor.CFrame = frame
						localShape = m.mul(
							m.inverse(m.withPosition(rotationMatrix, m.position(shape))),
							shape
						)
					end

					anchor.PivotOffset = anchor.CFrame:ToObjectSpace(node.candidateFrame)
					if not hidden then
						geometry.update(anchor, localShape)
						node.visualPending = nil
					else
						node.visualPending = localShape
					end

					node.pendingGeometry = localShape
					node.pendingVisualCache = {
						fit = entry.fitMatrix,
						cframe = anchor.CFrame,
						owner = node.visualOwner.world,
						bone = node.world,
						display = node.display,
					}
				end

				if not hidden and node.visualPending then
					geometry.update(anchor, node.visualPending)
					node.visualPending = nil
				end

				local unselectable = node.unselectable or node.object.data.hide_select == true
				if
					force
					or node.appliedHidden ~= hidden
					or node.appliedUnselectable ~= unselectable
					or node.appliedAnchor ~= anchor
				then
					node.appliedHidden, node.appliedUnselectable, node.appliedAnchor =
						hidden, unselectable, anchor
					node.visualTouched = true
					if anchor:GetAttribute("Hidden") ~= hidden then
						anchor:SetAttribute("Hidden", hidden)
						visibilityChanged = true
					end

					if anchor:GetAttribute("EclipseArmatureUnselectable") ~= unselectable then
						anchor:SetAttribute("EclipseArmatureUnselectable", unselectable)
						visibilityChanged = true
					end

					if geometry.setVisible then
						geometry.setVisible(anchor, not hidden)
					end
				end
			end
		end

		if visibilityChanged then
			entry.arm:SetAttribute(
				"EclipseArmatureVisibilityVersion",
				(entry.arm:GetAttribute("EclipseArmatureVisibilityVersion") or 0) + 1
			)
		end

		if
			not samplingRigs[rig]
			and (
				not entry.previewCaptured
				or rig:GetAttribute("EclipseArmaturePreviewActive") ~= true
			)
		then
			require("recovery").captureArmature(rig, entry.bindings)
			entry.previewCaptured = true
		end

		local nativeWorlds = {}

		local function nativeWorld(target)
			if not target:IsA("Bone") then
				return target.CFrame
			end

			local frame = nativeWorlds[target]
			if not frame then
				frame = nativeWorld(target.Parent) * target.CFrame * target.Transform
				nativeWorlds[target] = frame
			end

			return frame
		end

		for _, binding in entry.bindings do
			local target = binding.target
			if target.Parent then
				local affine = binding.candidateAffine
				local desired = binding.candidateFrame
				if target:IsA("Bone") then
					target.Transform = (nativeWorld(target.Parent) * target.CFrame):Inverse()
						* desired
					nativeWorlds[target] = nil
				elseif target:IsA("JointInstance") and target.Part0 and target.Part1 then
					local partWorld = desired
					target.C0 = target.Part0.CFrame:Inverse() * partWorld * target.C1
					target.Part1.CFrame = partWorld
					table.clear(nativeWorlds)
				elseif target:IsA("BasePart") then
					target.CFrame = desired
					table.clear(nativeWorlds)
				end

				if binding.part and binding.part.Parent then
					binding.affineWorld = affine
					local current = m.scale(affine)
					local ratio = current / binding.restScale
					local size = binding.restSize
						* Vector3.new(math.abs(ratio.X), math.abs(ratio.Y), math.abs(ratio.Z))
					size = Vector3.new(
						math.max(0.001, size.X),
						math.max(0.001, size.Y),
						math.max(0.001, size.Z)
					)
					if binding.part.Size ~= size then
						binding.part.Size = size
					end
				end
			end
		end

		skinningModule.update(entry.skinning, entry.nodes, force, entry.shapeKeys, deltaOf)
		rigidGeometry.update(entry.rigidGeometry, entry.nodes, force)
		objectGeometry.update(entry.objectGeometry)
		for _, node in entry.list do
			node.committedWorld = node.world
			node.committedEditWorld = node.editWorld or node.world
			node.committedBase = node.base
			node.committedLocationBase = node.locationBase
			node.outputFrame = node.candidateFrame
			node.frameSource = node.world
			node.frameFit = entry.fitMatrix
			local touched = node.visualTouched
				or node.pendingVisualCache ~= nil
				or node.committedVisual == nil
			node.visualTouched = nil
			if node.pendingVisualCache then
				node.visualCache = node.pendingVisualCache
				node.pendingVisualCache = nil
			end

			if node.pendingGeometry then
				node.committedGeometry = node.pendingGeometry
				node.pendingGeometry = nil
			end

			local anchor = node.anchor
			if touched and anchor and anchor.Parent then
				node.committedVisual = {
					cframe = anchor.CFrame,
					size = anchor.Size,
					pivot = anchor.PivotOffset,
					hidden = anchor:GetAttribute("Hidden"),
					canQuery = anchor.CanQuery,
				}
			end
		end

		for _, binding in entry.bindings do
			if binding.target.Parent then
				binding.committedNative = nativeState(binding)
				binding.committedAffine = binding.affineWorld
			end
		end

		for node in entry.pendingInputs or {} do
			if not samplingRigs[rig] and node.anchor then
				node.anchor:SetAttribute(
					"EclipseArmatureLastValidBasis",
					httpService:JSONEncode(node.basis)
				)
				node.anchor:SetAttribute(
					"EclipseArmatureLastValidInputC0",
					node.anchor:GetAttribute("EclipseArmatureInputC0")
				)
				node.anchor:SetAttribute(
					"EclipseArmatureLastValidInputScale",
					node.anchor:GetAttribute("EclipseArmatureInputScale")
				)
			end
		end

		entry.sampledPresentation = samplingRigs[rig] ~= nil
		entry.pendingInputs = nil
		entry.pendingObjects = nil
		entry.pendingOverrides = nil
		entry.dirty = false
		entry.lastFailure = nil
		nextRevision += 1
		entry.revision = nextRevision
		return true
	end

	local ok, result = pcall(run)
	recorder, recorderSkip = nil, nil
	entry.evaluating = false
	if entry.disposed then
		return false
	end

	if not ok then
		entry.memoEpoch = memoEpoch + 1
		for key, value in previousShapes do
			key.value = value
		end

		propertiesChanged(entry)
		for node, saved in entry.pendingInputs or {} do
			node.basis = saved.basis
			node.properties = saved.properties
			writeInput(node)
			node.c0 = saved.c0
			node.lastC0Input = saved.lastC0Input
			node.lastScaleInput = saved.lastScaleInput
		end

		for object, saved in entry.pendingObjects or {} do
			object.matrix = saved.matrix
			object.properties = saved.properties
		end

		if entry.pendingOverrides then
			entry.overrides = entry.pendingOverrides
			local values = entry.arm:FindFirstChild("EclipseArmaturePropertyValues")
			if values then
				values:Destroy()
			end

			local records = {}
			for _, record in entry.overrides do
				table.insert(records, record)
			end

			armatureData.write(
				entry.arm,
				"EclipseArmaturePropertyValues",
				httpService:JSONEncode(records)
			)
		end

		entry.pendingInputs = nil
		entry.pendingObjects = nil
		entry.pendingOverrides = nil
		for _, node in entry.list do
			node.world = node.committedWorld or node.initialWorld
			node.pendingVisualCache = nil
			local anchor, visual = node.anchor, node.committedVisual
			if anchor and anchor.Parent and visual then
				anchor.CFrame = visual.cframe
				anchor.Size = visual.size
				anchor.PivotOffset = visual.pivot
				anchor.CanQuery = visual.canQuery
				anchor:SetAttribute("Hidden", visual.hidden)
				if geometry.setVisible then
					geometry.setVisible(anchor, visual.hidden ~= true)
				end

				pcall(geometry.update, anchor, node.committedGeometry)
			end

			node.pendingGeometry = nil
			node.visualPending = nil
			node.appliedHidden = nil
		end

		for _, binding in entry.bindings do
			binding.affineWorld = binding.committedAffine
			restoreNativeState(binding)
		end

		pcall(skinningModule.update, entry.skinning, entry.nodes, true, entry.shapeKeys)
		pcall(rigidGeometry.update, entry.rigidGeometry, entry.nodes, true)
		pcall(function()
			objectGeometry.prepare(entry.objectGeometry)
			objectGeometry.update(entry.objectGeometry)
		end)
		entry.dirty = false
		report(entry, tostring(result))
		if entry.lastFailure ~= tostring(result) then
			warn("[Eclipse Armature] " .. tostring(result))
			entry.lastFailure = tostring(result)
		end

		return false
	end

	return result
end

function runtime.setTime(rig, seconds)
	local entry = getEntry(rig)
	if not entry or entry.time == seconds then
		return
	end

	entry.time = seconds
	if entry.usesFrame then
		dirty(entry)
	end
end

function runtime.revision(rig)
	local entry = getEntry(rig)
	return entry and entry.revision or 0
end

function runtime.controls(rig)
	local entry = getEntry(rig)
	if not entry then
		return {}
	end

	if not entry.controls then
		entry.controls = {}
		for _, node in entry.list do
			if node.anchor and node.visibility.control then
				table.insert(entry.controls, node.anchor)
			end
		end
	end

	return entry.controls
end

function runtime.worldCFrame(anchor, rig)
	local entry = anchorEntries[anchor] or getEntry(rig)
	local node = entry and entry.nodes[anchor:GetAttribute("EclipseArmatureBoneId")]
	return node and (node.deferredWorld or worldFrame(node))
end

function runtime.getMatrix(rig, id)
	local entry = getEntry(rig)
	local node = entry and entry.nodes[id]
	if not node then
		return nil
	end

	if entry.dirty then
		runtime.evaluate(rig)
	end

	return node.world and table.clone(node.world)
end

function runtime.getBasis(rig, id)
	local entry = getEntry(rig)
	local node = entry and entry.nodes[id]
	return node and table.clone(node.basis)
end

function runtime.getDisplay(rig, id)
	local entry = getEntry(rig)
	local node = entry and entry.nodes[id]
	if not node then
		return nil
	end

	if entry.dirty then
		runtime.evaluate(rig)
	end

	return node.display
		and {
			matrix = display.matrix(
				node.data,
				node.visualOwner.world,
				CFrame.identity,
				1,
				entry.data.scale,
				node.display
			),
			hidden = node.hidden or node.object.hide_viewport == true,
			scale = node.display.custom_shape_scale_xyz,
			translation = node.display.custom_shape_translation,
			rotation = node.display.custom_shape_rotation_euler,
		}
end

function runtime.snapshot(rig)
	local entry = getEntry(rig)
	if not entry then
		return nil
	end

	local out = { basis = {}, properties = {}, objects = {}, constraintPrevious = {} }
	if not entry.placementPart then
		out.placement = { fit = entry.fit, storedFit = entry.arm:GetAttribute("EclipseArmatureFit") }
	end
	for _, node in entry.list do
		out.basis[node.id] = table.clone(node.basis)
		out.properties[node.id] = table.clone(node.properties)
		out.constraintPrevious[node.id] = table.clone(node.constraintPrevious or node.initialWorld)
	end

	for name, object in entry.objects do
		out.objects[name] =
			{ matrix = table.clone(object.matrix), properties = table.clone(object.properties) }
	end

	return out
end

function runtime.exportSurfaces(rig)
	local entry = getEntry(rig)
	if not entry then
		return {}
	end

	local surfaces = rigidGeometry.prepareExport(entry.rigidGeometry)
	for _, surface in objectGeometry.prepareExport(entry.objectGeometry) do
		table.insert(surfaces, surface)
	end

	for _, state in entry.skinning and entry.skinning.meshes or {} do
		table.insert(surfaces, state.part)
	end

	return surfaces
end

function runtime.restore(rig, snapshot)
	local entry = getEntry(rig)
	if not entry or not snapshot then
		return false
	end

	local ok, prepared = pcall(function()
		local out = { nodes = {}, objects = {} }
		if snapshot.placement and not entry.placementPart then
			assert(m.isRigidCFrame(snapshot.placement.fit), "Invalid saved armature placement")
			out.placement = snapshot.placement
		end

		local function properties(value)
			local copy = table.clone(value)
			for _, v in copy do
				assert(
					typeof(v) ~= "number" or v == v and math.abs(v) < math.huge,
					"Invalid saved property"
				)
			end

			return copy
		end

		for id, basis in snapshot.basis do
			local node = entry.nodes[id]
			if node then
				local parsed = m.readStrict(basis)
				m.toCFrame(m.mul(node.restLocal, parsed))
				out.nodes[node] = {
					basis = parsed,
					properties = properties(snapshot.properties[id] or node.properties),
					constraintPrevious = snapshot.constraintPrevious
						and snapshot.constraintPrevious[id]
						and m.readStrict(snapshot.constraintPrevious[id]),
				}
			end
		end

		for name, object in snapshot.objects do
			local current = entry.objects[name]
			if current then
				out.objects[current] = {
					matrix = m.readStrict(object.matrix),
					properties = properties(object.properties),
				}
			end
		end

		return out
	end)
	if not ok then
		report(entry, "Rejected invalid undo pose: " .. tostring(prepared))
		return false
	end

	local function same(a, b)
		if a == b then
			return true
		end

		if typeof(a) ~= "table" or typeof(b) ~= "table" then
			return false
		end

		for key, v in a do
			if b[key] ~= v then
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

	if prepared.placement then
		entry.fit = prepared.placement.fit
		entry.fitMatrix = m.fromCFrame(entry.fit)
		entry.masterMovement = masterControl.movement(rig)
		entry.arm:SetAttribute("EclipseArmatureFit", prepared.placement.storedFit)
	end
	for node, value in prepared.nodes do
		if not same(node.basis, value.basis) then
			setNodeBasis(node, value.basis)
		end

		if not same(node.properties, value.properties) then
			node.properties = value.properties
		end
	end

	for current, value in prepared.objects do
		runtime.setObjectMatrix(rig, current.data.name, value.matrix)
		current.properties = value.properties
	end

	propertiesChanged(entry)
	dirty(entry)
	for node, value in prepared.nodes do
		node.constraintPrevious = value.constraintPrevious or node.initialWorld
	end

	entry.constraintRevision = entry.inputRevision
	return true
end

function runtime.diagnostics(rig)
	local entry = getEntry(rig)
	return entry and table.clone(entry.diagnostics) or {}
end

function runtime.gatherDriven(rig)
	local entry = getEntry(rig)
	return entry and table.clone(entry.targets) or {}
end

function runtime.nativeRestPose(rig)
	local result, sizes = {}, {}
	local arm = rig and findArm(rig)
	if not arm then
		return result, sizes
	end

	for _, reference in arm:GetDescendants() do
		if reference:IsA("ObjectValue") then
			local target = reference.Value
			local rest = reference:GetAttribute("EclipseArmatureRestC0")
			if
				target
				and target:IsA("Motor6D")
				and target:IsDescendantOf(rig)
				and typeof(rest) == "CFrame"
			then
				result[target] = rest
			end

			if target then
				local part = target:IsA("JointInstance") and target.Part1
					or target:IsA("BasePart") and target
				local size = reference:GetAttribute("EclipseArmatureRestSize")
				if part and part:IsDescendantOf(rig) and typeof(size) == "Vector3" then
					sizes[part] = size
				end
			end
		end
	end

	return result, sizes
end

function runtime.nativeRestC0(rig, target)
	local entry = getEntry(rig)
	if not entry then
		return nil
	end

	for _, binding in entry.bindings do
		if binding.target == target then
			if target:IsA("Bone") then
				return target.CFrame
			end

			local value = binding.reference
				and binding.reference:GetAttribute("EclipseArmatureRestC0")
			return typeof(value) == "CFrame" and value or nil
		end
	end

	return nil
end

local function editNode(adapter)
	local anchor = adapter and adapter.Part1
	local entry = anchor and anchorEntries[anchor]
	return entry and entry.nodes[anchor:GetAttribute("EclipseArmatureBoneId")]
end

function runtime.inheritsRotation(adapter)
	local node = editNode(adapter)
	if not node then
		return true
	end

	if node.rotationOverride ~= nil then
		return node.rotationOverride
	end

	return node.inheritRotation ~= false
end

local function keepLocked(value, original, locks)
	locks = locks or {}
	return Vector3.new(
		locks[1] and original.X or value.X,
		locks[2] and original.Y or value.Y,
		locks[3] and original.Z or value.Z
	)
end

function runtime.constrainC0(adapter, value)
	local node = editNode(adapter)
	if not node then
		return value
	end

	if not m.isRigidCFrame(value) then
		report(node.entry, "Rejected invalid drag for " .. node.id)
		return node.c0
	end

	local locations = node.data.lock_location or {}
	local rotations = node.data.lock_rotation or {}
	if
		not (
			locations[1]
			or locations[2]
			or locations[3]
			or rotations[1]
			or rotations[2]
			or rotations[3]
			or node.data.rotation_mode == "QUATERNION" and node.data.lock_rotation_w
		)
	then
		return value
	end

	local desired = m.mul(
		m.inverse(node.restLocal),
		m.translationScaled(m.fromCFrame(value), 1 / node.entry.scale)
	)
	local old = m.toCFrame(node.basis)
	local position = keepLocked(m.position(desired), old.Position, node.data.lock_location)
	local locks = node.data.lock_rotation or {}
	local rotation = m.toCFrame(desired).Rotation
	if locks[1] and locks[2] and locks[3] then
		rotation = old.Rotation
	elseif
		locks[1]
		or locks[2]
		or locks[3]
		or node.data.rotation_mode == "QUATERNION" and node.data.lock_rotation_w
	then
		local order = node.data.rotation_mode
		if order == "QUATERNION" and node.data.lock_rotations_4d then
			local function quaternion(cf)
				local axis, angle = cf:ToAxisAngle()
				return math.cos(angle * 0.5), axis * math.sin(angle * 0.5)
			end

			local w, v = quaternion(rotation)
			local oldW, oldV = quaternion(old)
			if w * oldW + v:Dot(oldV) < 0 then
				w, v = -w, -v
			end

			v = keepLocked(v, oldV, locks)
			if node.data.lock_rotation_w then
				w = oldW
			end

			rotation = v.Magnitude > 1e-10
					and CFrame.fromAxisAngle(v.Unit, 2 * math.atan2(v.Magnitude, w))
				or CFrame.identity
		else
			rotation =
				m.fromEuler(keepLocked(m.euler(rotation, order), m.euler(old, order), locks), order)
		end
	end

	local localPose =
		m.mul(node.restLocal, m.compose(CFrame.new(position) * rotation, m.scale(node.basis)))
	return m.toCFrame(m.translationScaled(localPose, node.entry.scale))
end

function runtime.constrainScale(adapter, value)
	local node = editNode(adapter)
	if node and not m.isFiniteVector(value) then
		return adapter.InputScale
	end

	return node and keepLocked(value, adapter.InputScale, node.data.lock_scale) or value
end

function runtime.captureEdit(adapter)
	local node = editNode(adapter)
	if not node then
		return nil
	end

	local world = worldFrame(node)
	local input =
		fitted(node.entry, node.committedEditWorld or node.committedWorld or node.initialWorld)
	local location = node.data.local_location == false
			and (node.parent and parentWorldFor(node) or node.object.matrix)
		or node.locationBase
		or node.base
	return {
		id = node.id,
		rig = node.entry.rig,
		c0 = node.c0,
		scale = adapter.InputScale,
		basis = table.clone(node.basis),
		world = world,
		inputWorld = input,
		bridge = (input * node.c0:Inverse()):Orthonormalize(),
		locationInverse = location and m.inverse(location),
		fit = node.entry.fit,
	}
end

function runtime.solveEditC0(adapter, targetWorld, snapshot, skipInputLocks)
	local node = editNode(adapter)
	if not node then
		return nil
	end

	if
		not snapshot
		or snapshot.id ~= node.id
		or snapshot.rig ~= node.entry.rig
		or not m.isRigidCFrame(targetWorld)
	then
		return node.c0
	end

	local target = targetWorld * snapshot.world:Inverse() * (snapshot.inputWorld or snapshot.world)
	local value = snapshot.bridge:ToObjectSpace(target)
	if snapshot.locationInverse then
		local delta = snapshot.fit:VectorToObjectSpace(
			target.Position - (snapshot.inputWorld or snapshot.world).Position
		) / node.entry.scale
		local inputDelta = m.vector(node.restLocal, m.vector(snapshot.locationInverse, delta))
			* node.entry.scale
		value = CFrame.new(snapshot.c0.Position + inputDelta) * value.Rotation
	end

	value = skipInputLocks and value or runtime.constrainC0(adapter, value)
	local pending = deferredEdits[node.entry.rig]
	if pending then
		local anchor = node.anchor
		pending[node] = pending[node] or anchor.CFrame
		local constrainedWorld = (snapshot.bridge * value)
			* (snapshot.inputWorld or snapshot.world):Inverse()
			* snapshot.world
		node.deferredWorld = constrainedWorld
		anchor.CFrame = constrainedWorld * snapshot.world:Inverse() * pending[node]
		geometry.update(anchor, node.committedGeometry)
		nextRevision += 1
		node.entry.revision = nextRevision
	end

	return value
end

function runtime.restoreEdit(adapter, snapshot)
	local node = editNode(adapter)
	if not node or not snapshot or snapshot.id ~= node.id or snapshot.rig ~= node.entry.rig then
		return false
	end

	return setNodeBasis(node, table.clone(snapshot.basis), snapshot.c0, snapshot.scale)
end

function runtime.restoreNativeGeometry(rig)
	local entry = entries[rig]
	if entry then
		skinningModule.cleanup(entry.skinning)
		rigidGeometry.cleanup(entry.rigidGeometry)
		objectGeometry.cleanup(entry.objectGeometry)
		for _, binding in entry.bindings do
			if binding.part and binding.part.Parent then
				binding.part.Size = binding.restSize
			end
		end
	end
end

function runtime.invalidate(rig)
	runtime.endDeferredEdit(rig)
	local entry = entries[rig]
	entries[rig] = nil
	dispose(entry)
	if absent[rig] then
		absent[rig]:Disconnect()
		absent[rig] = nil
	end
end

function runtime.suspend(rig)
	local entry = entries[rig]
	local arm = entry and entry.arm or (rig and findArm(rig))
	runtime.invalidate(rig)
	if entry then
		for _, binding in entry.bindings do
			if binding.part and binding.part.Parent then
				binding.part.Size = binding.restSize
			end
		end
	end

	require("recovery").restoreArmature(rig)
	if arm and geometry.releaseArm then
		geometry.releaseArm(arm)
	end
end

function runtime.clear()
	require("meshAccess").clear()
	runtime.endDeferredEdits()
	local rigs = {}
	for rig in entries do
		table.insert(rigs, rig)
	end

	for _, rig in rigs do
		runtime.suspend(rig)
	end

	for rig, connection in absent do
		connection:Disconnect()
		absent[rig] = nil
	end
end

function runtime.get(anchor, rig, joint)
	if not runtime.isAnchor(anchor) then
		return nil
	end

	local entry = anchorEntries[anchor] or getEntry(rig)
	local node = entry and entry.nodes[anchor:GetAttribute("EclipseArmatureBoneId")]
	if not node then
		return nil
	end

	if node.adapter then
		return node.adapter
	end

	local part0 = setmetatable({}, {
		__index = function(_, key)
			if key == "CFrame" then
				local output = worldFrame(node)
				if node.proxyOutput ~= output or node.proxyInput ~= node.c0 then
					node.proxyOutput, node.proxyInput = output, node.c0
					node.proxyFrame = (output * node.c0:Inverse()):Orthonormalize()
				end

				return node.proxyFrame
			elseif key == "Name" then
				return node.parent and node.parent.data.name or "ArmatureRoot"
			elseif key == "IsA" then
				return function(_, class)
					return class == "BasePart"
				end
			end
		end,
	})

	local members = {
		C1 = CFrame.identity,
		Part0 = part0,
		Part1 = anchor,
		RealPart0 = node.parent and node.parent.anchor,
		Enabled = true,
		IsEclipseArmatureControl = true,
		IsEclipseIKHandle = true,
		IsA = function(_, class)
			return class == "Motor6D" or class == "JointInstance"
		end,
		GetAttribute = function(_, attribute)
			return anchor:GetAttribute(attribute)
		end,
		SetAttribute = function(_, attribute, value)
			anchor:SetAttribute(attribute, value)
		end,
		GetAttributes = function()
			return anchor:GetAttributes()
		end,
		GetFullName = function()
			return anchor:GetFullName()
		end,
	}
	node.adapter = setmetatable({}, {
		__index = function(_, key)
			if members[key] ~= nil then
				return members[key]
			end

			if key == "C0" then
				return node.c0
			elseif key == "DefaultC0" then
				return m.toCFrame(m.translationScaled(m.mul(node.restLocal, m.read(node.data.basis_matrix)), entry.scale))
			elseif key == "RestC0" then
				if not node.restFrame then
					node.restFrame = m.toCFrame(m.translationScaled(node.restLocal, entry.scale))
				end

				return node.restFrame
			elseif key == "InputScale" then
				return node.lastScaleInput or m.scale(node.basis) / node.defaultScale
			elseif key == "C1" then
				return CFrame.identity
			elseif key == "Part0" then
				return part0
			elseif key == "Part1" then
				return anchor
			elseif key == "RealPart0" then
				return node.parent and node.parent.anchor
			elseif key == "Name" then
				return anchor.Name
			elseif key == "Parent" then
				return anchor.Parent
			elseif
				key == "Enabled"
				or key == "IsEclipseArmatureControl"
				or key == "IsEclipseIKHandle"
			then
				return true
			elseif key == "IsA" then
				return function(_, class)
					return class == "Motor6D" or class == "JointInstance"
				end
			elseif key == "GetAttribute" then
				return function(_, attribute)
					return anchor:GetAttribute(attribute)
				end
			elseif key == "SetAttribute" then
				return function(_, attribute, value)
					anchor:SetAttribute(attribute, value)
				end
			elseif key == "GetAttributes" then
				return function()
					return anchor:GetAttributes()
				end
			elseif key == "GetFullName" then
				return function()
					return anchor:GetFullName()
				end
			end
		end,
		__newindex = function(_, key, value)
			if key == "C0" then
				if value == node.c0 or value == node.lastC0Input then
					return
				end

				if not m.isRigidCFrame(value) then
					report(entry, "Rejected invalid input for " .. node.id)
					return
				end

				local pose = m.translationScaled(m.fromCFrame(value), 1 / entry.scale)
				pose = m.compose(m.toCFrame(pose), m.scale(m.mul(node.restLocal, node.basis)))
				if not node.restLocalInverse then
					node.restLocalInverse = m.inverse(node.restLocal)
				end

				setNodeBasis(node, m.mul(node.restLocalInverse, pose), value, node.lastScaleInput)
			elseif key == "InputScale" and typeof(value) == "Vector3" then
				if not m.isFiniteVector(value) then
					report(entry, "Rejected non-finite scale for " .. node.id)
					return
				end

				if value == node.lastScaleInput then
					return
				end

				local desired = node.defaultScale * value
				if (m.scale(node.basis) - desired).Magnitude < 1e-7 then
					node.lastScaleInput = value
					return
				end

				setNodeBasis(node, m.compose(m.toCFrame(node.basis), desired), nil, value)
			end
		end,
	})
	local adapter = node.adapter
	stableAdapters[anchor] = {
		rig = rig,
		bind = function(nextNode, nextEntry)
			node, entry = nextNode, nextEntry
			node.adapter = adapter
			members.RealPart0 = node.parent and node.parent.anchor
		end,
	}
	return adapter
end

function runtime.collectMotors(rig)
	local entry = getEntry(rig)
	local out = {}
	if entry then
		for _, node in entry.list do
			if node.anchor then
				table.insert(out, runtime.get(node.anchor, rig))
			end
		end
	end

	return out
end

return runtime
