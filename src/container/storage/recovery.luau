-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)
local recovery = {}
local roots = setmetatable({}, { __mode = "k" })
local cameras = setmetatable({}, { __mode = "k" })
local typeValue = "EclipseCameraTypeBeforeControl"
local ownedValue = "EclipseCameraOwned"
local leaseValue = "EclipseCameraLease"
local fovValue = "EclipseCameraFOVBeforeControl"
local fovMode = "EclipseCameraFOVModeBeforeControl"
local previewFrame = "EclipseCameraFrameBeforePreview"
local previewFocus = "EclipseCameraFocusBeforePreview"

function recovery.captureView(camera)
	camera:SetAttribute(previewFrame, camera.CFrame)
	camera:SetAttribute(previewFocus, camera.Focus)
end

local function validFrame(frame)
	if typeof(frame) ~= "CFrame" then
		return false
	end
	for _, value in { frame:GetComponents() } do
		if not (math.abs(value) < math.huge) then
			return false
		end
	end
	return true
end

function recovery.releaseView(camera, restored)
	local frame = camera:GetAttribute(previewFrame)
	local focus = camera:GetAttribute(previewFocus)
	if frame == nil and focus == nil then
		return
	end
	if
		not restored
		and camera.Parent
		and camera.CameraType == Enum.CameraType.Scriptable
		and camera:GetAttribute(ownedValue) == true
		and validFrame(frame)
		and validFrame(focus)
	then
		camera.CFrame, camera.Focus = frame, focus
	end
	camera:SetAttribute(previewFrame, nil)
	camera:SetAttribute(previewFocus, nil)
end

local function leaseFor(camera, create, folderName)
	folderName = folderName or "EclipseCameraLeases"
	local core = game:GetService("CoreGui")
	local folder = core:FindFirstChild(folderName)
	if not folder and create then
		folder = Instance.new("Folder")
		folder.Name = folderName
		folder.Archivable = false
		folder.Parent = core
	end

	for _, lease in folder and folder:GetChildren() or {} do
		if lease:IsA("ObjectValue") and lease.Value == camera then
			return lease
		end
	end

	if create then
		local lease = Instance.new("ObjectValue")
		lease.Name = "CameraLease"
		lease.Value = camera
		lease.Parent = folder
		return lease
	end
end

local function discardLease(lease)
	local folder = lease.Parent
	lease:Destroy()
	if folder and #folder:GetChildren() == 0 then
		folder:Destroy()
	end
end

local projections = {}
local projectionLeases = "EclipseProjectionLeases"
local projectedFov = "EclipseNavigationProjectedFOV"
local originalFov = "EclipseNavigationPreviousFOV"
local originalFrame = "EclipseNavigationPreviousFrame"
local originalFocus = "EclipseNavigationPreviousFocus"

local function restoreProjection(camera)
	local expected = camera:GetAttribute(projectedFov)
	if expected == nil or leaseFor(camera, false, projectionLeases) then
		return false
	end
	local fov = camera:GetAttribute(originalFov)
	local frame = camera:GetAttribute(originalFrame)
	local focus = camera:GetAttribute(originalFocus)
	local restore = camera.Parent ~= nil
		and (camera.CameraType ~= Enum.CameraType.Scriptable or recovery.owns(camera))
		and typeof(expected) == "number" and math.abs(camera.FieldOfView - expected) < 0.01
		and typeof(fov) == "number" and fov >= 1 and fov <= 120
		and validFrame(frame) and validFrame(focus)
	if restore then
		camera.FieldOfView = fov
		camera.CFrame, camera.Focus = frame, focus
	end
	camera:SetAttribute(projectedFov, nil)
	camera:SetAttribute(originalFov, nil)
	camera:SetAttribute(originalFrame, nil)
	camera:SetAttribute(originalFocus, nil)
	return restore
end

function recovery.beginProjection(camera, fov)
	if leaseFor(camera, false, projectionLeases) then
		return nil
	end
	local lease = leaseFor(camera, true, projectionLeases)
	camera:SetAttribute(originalFov, camera.FieldOfView)
	camera:SetAttribute(originalFrame, camera.CFrame)
	camera:SetAttribute(originalFocus, camera.Focus)
	camera:SetAttribute(projectedFov, fov)
	local function release()
		if projections[camera] ~= release then
			return
		end
		projections[camera] = nil
		discardLease(lease)
		restoreProjection(camera)
	end
	projections[camera] = release
	return release
end

local unload
local poses = setmetatable({}, { __mode = "k" })
local joints = setmetatable({}, { __mode = "k" })
local restValue = "EclipsePoseBeforePreview"
local jointValue = "EclipseJointBeforePreview"

function recovery.restingCameraType(kind)
	local editing = not game:GetService("RunService"):IsRunning()
	if typeof(kind) ~= "EnumItem" or kind.EnumType ~= Enum.CameraType then
		return editing and Enum.CameraType.Fixed or Enum.CameraType.Custom
	end

	return kind
end

local function cameraType(name)
	for _, value in Enum.CameraType:GetEnumItems() do
		if value.Name == name then
			return value
		end
	end

	return recovery.restingCameraType(nil)
end

function recovery.captureJoint(joint)
	local part = joint.Part1
	if not part then
		return
	end

	if not poses[part] then
		if part:GetAttribute(restValue) == nil then
			part:SetAttribute(restValue, part.CFrame)
		end

		poses[part] = true
	end

	if not joints[joint] then
		if joint:GetAttribute(jointValue) == nil then
			joint:SetAttribute(jointValue, joint:GetAttribute("EclipseAnimatorDefaultC0") or joint.C0)
		end

		joints[joint] = true
	end
end

local armatureRigs = setmetatable({}, { __mode = "k" })
local armActive = "EclipseArmaturePreviewActive"
local armC0 = "EclipseArmaturePreviewC0"
local armTransform = "EclipseArmaturePreviewTransform"
local armWorld = "EclipseArmaturePreviewWorld"
local armSize = "EclipseArmaturePreviewSize"

local function stamp(object, name, value)
	if value ~= nil and object:GetAttribute(name) == nil then
		object:SetAttribute(name, value)
	end
end

function recovery.captureArmature(rig, bindings)
	local master = require("masterControl").get(rig, true)
	for _, binding in bindings do
		local target = binding.target
		if not target:IsDescendantOf(rig) then
			continue
		end

		if target:IsA("JointInstance") then
			local rest = binding.reference:GetAttribute("EclipseArmatureRestC0")
				or target:GetAttribute("EclipseAnimatorDefaultC0")
				or target.C0
			stamp(target, armC0, rest)
			if target:IsA("Motor6D") then
				stamp(target, armTransform, CFrame.identity)
			end
		elseif target:IsA("Bone") then
			stamp(target, armTransform, target.Transform)
		elseif target:IsA("BasePart") then
			stamp(
				target,
				armWorld,
				master and master.Part1 == target and master.Part0.CFrame or target.CFrame
			)
		end

		if binding.part and binding.part:IsDescendantOf(rig) then
			stamp(binding.part, armSize, binding.restSize)
		end
	end

	rig:SetAttribute(armActive, true)
	armatureRigs[rig] = true
end

function recovery.restoreArmature(rig)
	if not rig then
		return false
	end

	require("skinning").restoreOrphans(rig)
	if rig:GetAttribute(armActive) ~= true then
		armatureRigs[rig] = nil
		return false
	end

	local master = require("masterControl").get(rig, true)
	if master then
		master.C0 = master.DefaultC0
	end

	local objects = require("rigTraversal").rigDescendants(rig)
	table.insert(objects, rig)
	for _, object in objects do
		local c0, transform, world, size =
			object:GetAttribute(armC0),
			object:GetAttribute(armTransform),
			object:GetAttribute(armWorld),
			object:GetAttribute(armSize)
		if object:IsA("JointInstance") and typeof(c0) == "CFrame" then
			object.C0 = c0
			require("rigPose").rememberRest(object, c0)
		end

		if (object:IsA("Motor6D") or object:IsA("Bone")) and typeof(transform) == "CFrame" then
			object.Transform = transform
		end

		if object:IsA("BasePart") then
			if typeof(size) == "Vector3" then
				object.Size = size
			end

			if typeof(world) == "CFrame" then
				object.CFrame = world
			end
		end
	end

	require("rigPose").assemble(rig)

	for _, object in objects do
		for _, name in { armC0, armTransform, armWorld, armSize } do
			if object:GetAttribute(name) ~= nil then
				object:SetAttribute(name, nil)
			end
		end
	end

	rig:SetAttribute(armActive, nil)
	armatureRigs[rig] = nil
	return true
end

function recovery.parkForce(part)
	if not part.Parent or part:GetAttribute("EclipsePhysicsForce") ~= true then
		return
	end

	local folder = require("root").get("EclipsePhysicsForces", true)
	part.Parent = folder
end

function recovery.forgetRig(rig)
	for _, object in require("rigTraversal").descendants(rig) do
		if poses[object] or object:GetAttribute(restValue) ~= nil then
			object:SetAttribute(restValue, nil)
			poses[object] = nil
		end

		if joints[object] or object:GetAttribute(jointValue) ~= nil then
			object:SetAttribute(jointValue, nil)
			joints[object] = nil
		end
	end
end

local function restorePose(object)
	local cf = object:GetAttribute(restValue)
	if object:IsA("BasePart") and typeof(cf) == "CFrame" then
		object.CFrame = cf
		object:SetAttribute(restValue, nil)
	end

	local c0 = object:GetAttribute(jointValue)
	if object:IsA("Motor6D") and typeof(c0) == "CFrame" then
		object.C0 = c0
		object.Transform = CFrame.identity
		object:SetAttribute(jointValue, nil)
	end
end

function recovery.mark(object)
	object.Archivable = false
	object:SetAttribute("EclipseTransient", true)
	roots[object] = true
	return object
end

local function restore(camera, expected)
	local lease = leaseFor(camera, false)
	if expected and (not lease or lease:GetAttribute("Token") ~= expected) then
		return false
	end

	if not expected and lease then
		return false
	end

	if not expected and camera:GetAttribute(ownedValue) ~= true then
		return false
	end

	recovery.releaseView(camera)
	if camera.Parent and camera.CameraType == Enum.CameraType.Scriptable then
		camera.CameraType = recovery.restingCameraType(
			cameraType(lease and lease:GetAttribute("Before") or camera:GetAttribute(typeValue))
		)
	end

	local fov = camera:GetAttribute(fovValue)
	if camera.Parent and typeof(fov) == "number" and fov == fov and fov >= 1 and fov <= 120 then
		local mode = camera:GetAttribute(fovMode)
		for _, value in Enum.FieldOfViewMode:GetEnumItems() do
			if value.Name == mode then
				camera.FieldOfViewMode = value
				break
			end
		end
		camera.FieldOfView = fov
	end
	camera:SetAttribute(fovValue, nil)
	camera:SetAttribute(fovMode, nil)
	camera:SetAttribute(ownedValue, nil)
	camera:SetAttribute(typeValue, nil)
	camera:SetAttribute(leaseValue, nil)
	if lease then
		discardLease(lease)
	end

	return true
end

function recovery.acquire(camera)
	local entry = cameras[camera]
	if entry and (not entry.lease.Parent or entry.lease:GetAttribute("Token") ~= entry.token) then
		entry = nil
	end
	if not entry then
		local lease = leaseFor(camera, true)
		local previous = lease:GetAttribute("Before")
			or camera:GetAttribute(ownedValue) == true and camera:GetAttribute(typeValue)
		entry = {
			count = 0,
			kind = previous and cameraType(previous) or camera.CameraType,
			token = game:GetService("HttpService"):GenerateGUID(false),
			lease = lease,
		}
		lease:SetAttribute("Token", entry.token)
		lease:SetAttribute("Before", entry.kind.Name)
		cameras[camera] = entry
		if camera:GetAttribute(fovValue) == nil then
			camera:SetAttribute(fovValue, camera.FieldOfView)
		end
		if camera:GetAttribute(fovMode) == nil then
			camera:SetAttribute(fovMode, camera.FieldOfViewMode.Name)
		end
		camera:SetAttribute(typeValue, entry.kind.Name)
		camera:SetAttribute(ownedValue, true)
		camera:SetAttribute(leaseValue, entry.token)
	end

	entry.lease:SetAttribute("Control", nil)
	entry.count += 1
	local released = false
	return function()
		if released then
			return
		end

		released = true
		entry.count -= 1
		if entry.count ~= 0 or cameras[camera] ~= entry then
			return
		end

		cameras[camera] = nil
		restore(camera, entry.token)
	end, function()
		return not released and cameras[camera] == entry and entry.lease.Parent ~= nil
			and entry.lease:GetAttribute("Token") == entry.token
	end
end

function recovery.control(camera)
	local release, valid = recovery.acquire(camera)
	local lease = cameras[camera].lease
	local token = game:GetService("HttpService"):GenerateGUID(false)
	lease:SetAttribute("Control", token)
	local function owns()
		return valid() and lease:GetAttribute("Control") == token
	end
	return function()
		if owns() then
			lease:SetAttribute("Control", nil)
		end
		release()
	end, owns
end

function recovery.owns(camera)
	local entry = cameras[camera]
	return entry ~= nil
		and entry.lease.Parent ~= nil
		and entry.lease:GetAttribute("Token") == entry.token
end

function recovery.maintain(camera)
	local entry = cameras[camera]
	if not entry then
		return false
	end

	if not recovery.owns(camera) then
		return false
	end

	if camera:GetAttribute(leaseValue) ~= entry.token then
		camera:SetAttribute(leaseValue, entry.token)
	end

	if camera:GetAttribute(ownedValue) ~= true then
		camera:SetAttribute(ownedValue, true)
	end

	if camera:GetAttribute(typeValue) ~= entry.kind.Name then
		camera:SetAttribute(typeValue, entry.kind.Name)
	end

	return true
end

function recovery.recover(scope, localOnly)
	local removed, restored = 0, 0
	local functionScan = function(parent)
		local legacy = false
		for _, object in parent:GetChildren() do
			if roots[object] then
				continue
			end

			local boneDisplay = object:IsA("Folder")
				and object:GetAttribute("EclipseAnimator_BonesFolder") == true
			if
				boneDisplay
				or object:GetAttribute("EclipseTransient") == true
				or object:GetAttribute("EclipseLocalLivePreview") == true
			then
				legacy = legacy or boneDisplay
				if object:GetAttribute("EclipseLocalLivePreview") == true then
					require("rigPreview").recover(object)
				end

				object:Destroy()
				removed += 1
			end
		end

		return legacy
	end

	if not localOnly then
		functionScan(scope)
	end
	for _, object in scope:GetChildren() do
		if not object:IsA("Camera") then
			continue
		end

		local legacy = functionScan(object)
		if cameras[object] or leaseFor(object, false) then
			continue
		end

		local recovered = restore(object)
		if restoreProjection(object) or recovered then
			restored += 1
		elseif legacy and object.CameraType == Enum.CameraType.Scriptable then
			object.CameraType = recovery.restingCameraType(nil)
			restored += 1
		end
	end

	if localOnly then
		return { removed = removed, restored = restored }
	end

	for _, object in require("rigTraversal").descendants(scope) do
		if not poses[object] and not joints[object] then
			restorePose(object)
		end

		if object:IsA("BasePart") and object:GetAttribute("EclipsePhysicsForce") == true then
			recovery.parkForce(object)
		end
	end

	for _, object in require("rigTraversal").descendants(scope) do
		if
			object:IsA("MeshPart")
			and object:GetAttribute("EclipseArmatureSkinOriginalMesh")
			and not armatureRigs[object:FindFirstAncestorOfClass("Model")]
		then
			require("skinning").restoreOrphans(object)
		end

		if object:GetAttribute(armActive) == true and not armatureRigs[object] then
			recovery.restoreArmature(object)
		end
	end

	if scope:GetAttribute(armActive) == true and not armatureRigs[scope] then
		recovery.restoreArmature(scope)
	end

	return { removed = removed, restored = restored }
end

function recovery.cleanup()
	pcall(function()
		require("armatureRuntime").clear()
	end)
	for joint in joints do
		if joint.Parent then
			restorePose(joint)
		end

		joints[joint] = nil
	end

	for part in poses do
		if part.Parent then
			restorePose(part)
		end

		poses[part] = nil
	end

	for _, part in workspace:GetChildren() do
		if part:IsA("BasePart") and part:GetAttribute("EclipsePhysicsForce") == true then
			recovery.parkForce(part)
		end
	end

	for rig in armatureRigs do
		if rig.Parent then
			recovery.restoreArmature(rig)
		else
			armatureRigs[rig] = nil
		end
	end

	for camera, entry in cameras do
		restore(camera, entry.token)
		cameras[camera] = nil
	end

	for _, release in projections do
		release()
	end

	for object in roots do
		object:Destroy()
		roots[object] = nil
	end
end

local stampToken = "EclipseAnimatorStampToken"
local restC0 = "EclipseAnimatorDefaultC0"
local restSize = "EclipseAnimatorDefaultSize"
local homeC1 = "EclipseAnimatorDefaultC1"
local loadedC1 = "EclipseAnimatorLoadedC1"

local function inUse(model)
	local stateModule = require("state")
	for _, rig in stateModule.getAllRigs and stateModule.getAllRigs() or {} do
		if rig == model or rig:IsDescendantOf(model) or model:IsDescendantOf(rig) then
			return true
		end
	end

	return false
end

function recovery.applyRest(scope, state)
	if typeof(scope) ~= "Instance" or not scope.Parent then
		return nil
	end

	local owner = scope:IsA("Model") and scope or scope:FindFirstAncestorOfClass("Model") or scope
	local token = owner:GetAttribute(stampToken)
	local objects = require("rigTraversal").descendants(scope)
	table.insert(objects, 1, scope)
	local changes = {}
	for _, object in objects do
		if
			object:GetAttribute("EclipseArmatureSkinningHelper")
			or object:GetAttribute(stampToken) ~= token
		then
			continue
		end

		if object:IsA("Motor6D") and not (state and state.DefaultPose[object]) then
			local rest = object:GetAttribute(restC0)
			if typeof(rest) == "CFrame" and not object.C0:FuzzyEq(rest, 1e-6) then
				table.insert(changes, { object, "C0", rest })
			end

			local home, loaded = object:GetAttribute(homeC1), object:GetAttribute(loadedC1)
			if
				typeof(home) == "CFrame"
				and (typeof(loaded) ~= "CFrame" or object.C1:FuzzyEq(loaded, 1e-5))
				and not object.C1:FuzzyEq(home, 1e-6)
			then
				table.insert(changes, { object, "C1", home })
			end
		elseif object:IsA("BasePart") and not (state and state.DefaultSize[object]) then
			local size = object:GetAttribute(restSize)
			if typeof(size) == "Vector3" and (object.Size - size).Magnitude > 1e-6 then
				table.insert(changes, { object, "Size", size })
			end
		end
	end

	if #changes == 0 then
		return nil
	end

	local snapshot = { values = {}, parts = {}, frames = {} }
	for _, object in require("rigTraversal").descendants(owner) do
		if object:IsA("BasePart") then
			table.insert(snapshot.parts, object)
			table.insert(snapshot.frames, object.CFrame)
		end
	end

	for _, change in changes do
		table.insert(snapshot.values, { change[1], change[2], change[1][change[2]] })
		change[1][change[2]] = change[3]
	end

	if owner:IsA("Model") then
		require("rigPose").assemble(owner)
	end

	return snapshot
end

function recovery.restoreSnapshot(snapshot)
	if type(snapshot) ~= "table" then
		return
	end

	for index = #snapshot.values, 1, -1 do
		local entry = snapshot.values[index]
		if entry[1].Parent then
			entry[1][entry[2]] = entry[3]
		end
	end

	local parts, frames = {}, {}
	for index, part in snapshot.parts do
		if part.Parent then
			table.insert(parts, part)
			table.insert(frames, snapshot.frames[index])
		end
	end

	if #parts > 0 then
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function recovery.settleRig(rig)
	if
		typeof(rig) ~= "Instance"
		or not rig:IsA("Model")
		or not rig:IsDescendantOf(workspace)
		or inUse(rig)
	then
		return nil
	end

	return recovery.applyRest(rig, nil)
end

function recovery.init(plugin)
	if unload then
		unload:Disconnect()
	end

	recovery.recover(workspace, true)
	unload = plugin.Unloading:Connect(recovery.cleanup)
end

local http = game:GetService("HttpService")
local encoding = game:GetService("EncodingService")
local serialization = game:GetService("SerializationService")
local limit = 24000000
local slots = 8

local function encode(text)
	return buffer.tostring(encoding:Base64Encode(buffer.fromstring(text)))
end

local function decode(text)
	return buffer.tostring(encoding:Base64Decode(buffer.fromstring(text)))
end

local function externalPath(object)
	local path = {}
	while object and object ~= game do
		local parent = object.Parent
		if not parent then
			return
		end

		local matches = 0
		for _, sibling in parent:GetChildren() do
			if sibling.Name == object.Name and sibling.ClassName == object.ClassName then
				matches += 1
			end
		end

		if matches ~= 1 then
			return
		end

		table.insert(path, 1, { name = object.Name, class = object.ClassName })
		object = parent
	end

	return object == game and path or nil
end

local function externalObject(path, id)
	local object = game
	for _, segment in path do
		local match
		for _, child in object:GetChildren() do
			if child.Name == segment.name and child.ClassName == segment.class then
				if match then
					return
				end

				match = child
			end
		end

		if not match then
			return
		end

		object = match
	end

	if
		id
		and object:GetAttribute("EclipseTrackId")
		and object:GetAttribute("EclipseTrackId") ~= id
	then
		return
	end

	return object
end

function recovery.newJournal(store, scope)
	assert(type(scope) == "string" and scope:match("^[%w_]+$"), "Invalid recovery scope")
	local journal = { store = store, scope = scope, seen = {}, slots = {} }
	local cached = {}

	local function copyRow(value)
		if type(value) ~= "table" then
			return value
		end

		local copy = {}
		for k, v in value do
			copy[k] = copyRow(v)
		end

		return copy
	end

	local function key(slot, bank)
		return "EclipseRecoveryV1_" .. scope .. "_" .. slot .. "_" .. bank
	end

	function journal:read(slot, bank, budget)
		if budget then
			budget()
		end

		local setting = key(slot, bank)
		local value = self.store.get(setting)
		if value == nil then
			task.wait(0.05)
			value = self.store.get(setting)
			assert(
				value ~= nil or not self.seen[setting],
				"A known recovery copy is temporarily unavailable"
			)
		end

		if value == nil or value == "EclipseRecoveryDeletedV1" then
			return nil
		end

		self.seen[setting] = true
		assert(type(value) == "string" and #value <= limit, "Unreadable recovery entry")
		for index, item in cached do
			if item.key == setting then
				table.remove(cached, index)
				if item.value == value then
					table.insert(cached, 1, item)
					if budget then
						budget()
					end

					return copyRow(item.row)
				end

				break
			end
		end

		local row = http:JSONDecode(decode(value))
		assert(
			type(row) == "table"
				and row.schema == 1
				and row.scope == scope
				and type(row.id) == "string"
				and type(row.name) == "string"
				and type(row.time) == "number"
				and type(row.data) == "string"
				and row.time >= 0
				and row.time < 4102444800000
				and #row.name <= 512
				and #row.id <= 128
				and #row.data <= limit
				and type(row.links) == "table"
				and type(row.token) == "string"
				and (row.compression == nil or row.compression == "zstd"),
			"Invalid recovery entry"
		)
		row.slot = slot
		row.bank = bank
		table.insert(cached, 1, { key = setting, value = value, row = copyRow(row) })
		if #cached > 2 then
			table.remove(cached)
		end

		if budget then
			budget()
		end

		return row
	end

	function journal:list(budget)
		local rows, errors, unreadable = {}, 0, {}
		for slot = 1, slots do
			for bank = 1, 2 do
				if budget then
					budget()
				end

				local ok, row = pcall(self.read, self, slot, bank)
				if budget then
					budget()
				end

				if not ok then
					errors += 1
					unreadable[slot] = true
				elseif row then
					table.insert(rows, row)
				end
			end
		end

		table.sort(rows, function(a, b)
			return a.time > b.time
		end)
		return rows, errors, unreadable
	end

	function journal:write(id, name, archive, budget)
		local rows, errors, unreadable
		local owned = self.slots[id]
		if owned then
			rows = {}
			errors = 0
			unreadable = {}
			for bank = 1, 2 do
				if budget then
					budget()
				end

				local good, row = pcall(self.read, self, owned, bank)
				if budget then
					budget()
				end

				if not good then
					rows = nil
					break
				end

				if row then
					table.insert(rows, row)
				end
			end

			if rows then
				table.sort(rows, function(a, b)
					return a.time > b.time
				end)
			end

			if not rows or not rows[1] or rows[1].id ~= id then
				rows = nil
			end
		end

		if not rows then
			rows, errors, unreadable = self:list(budget)
		end

		if budget then
			budget()
		end

		local latest = {}
		local slot
		for _, row in rows do
			latest[row.slot] = latest[row.slot] or row
			if row.id == id and not slot then
				slot = row.slot
			end
		end

		if not slot then
			for i = 1, slots do
				if not latest[i] and not unreadable[i] then
					slot = i
					break
				end
			end
		end

		if not slot then
			local oldest = math.huge
			for i, row in latest do
				if row.time < oldest then
					oldest = row.time
					slot = i
				end
			end
		end

		assert(slot, "Local recovery is unreadable. Previous copies were retained; retry shortly.")
		local previous = latest[slot]
		local bank = previous and (3 - previous.bank) or 1
		local links, linkIds = {}, {}
		for _, value in archive:GetDescendants() do
			if budget then
				budget()
			end

			if
				value:IsA("ObjectValue")
				and value.Value
				and not value.Value:IsDescendantOf(archive)
				and value.Value ~= archive
			then
				local index = linkIds[value.Value]
				if index == nil then
					local path = externalPath(value.Value)
					index = path and #links + 1 or false
					linkIds[value.Value] = index
					if index then
						links[index] =
							{ path = path, id = value.Value:GetAttribute("EclipseTrackId") }
					end
				end

				if index then
					value:SetAttribute("EclipseRecoveryLink", index)
				end
			end
		end

		local bytes = serialization:SerializeInstancesAsync({ archive })
		if budget then
			budget()
		end

		assert(
			buffer.len(bytes) <= 12000000,
			"Recovery copy exceeds the local size limit. Save the project and Studio place manually."
		)
		bytes = encoding:CompressBuffer(bytes, Enum.CompressionAlgorithm.Zstd, 3)
		local row = {
			schema = 1,
			compression = "zstd",
			scope = scope,
			id = id,
			name = name,
			placeName = game.Name,
			time = math.max(
				DateTime.now().UnixTimestampMillis,
				previous and previous.time + 1 or 0
			),
			token = http:GenerateGUID(false),
			data = buffer.tostring(encoding:Base64Encode(bytes)),
			links = links,
		}
		local text = encode(http:JSONEncode(row))
		assert(#text <= limit, "Recovery copy exceeds the local size limit")

		local function commit()
			if budget then
				budget()
			end

			local now = self:read(slot, previous and previous.bank or bank)
			assert(
				(not previous and not now) or previous and now and previous.token == now.token,
				"Another Studio window updated recovery; retrying later."
			)
			self.store.set(key(slot, bank), text)
			assert(
				self.store.get(key(slot, bank)) == text,
				"Recovery write could not be verified. The preceding copy was retained."
			)
			self.seen[key(slot, bank)] = true
			if not previous or previous.id ~= id then
				local other = 3 - bank
				local old = self:read(slot, other)
				assert(
					not previous and not old or previous and old and old.token == previous.token,
					"Another window claimed this recovery slot"
				)
				self.store.set(key(slot, other), text)
				assert(
					self.store.get(key(slot, other)) == text,
					"The second recovery copy could not be verified"
				)
				self.seen[key(slot, other)] = true
			end
		end

		if self.store.transaction then
			self.store.transaction(commit)
		else
			commit()
		end

		self.slots[id] = slot
		row.slot, row.bank = slot, bank
		return row
	end

	function journal:remove(row)
		local function commit()
			local current = self:read(row.slot, row.bank)
			assert(
				current and current.token == row.token,
				"This recovery copy changed; reopen Recovery"
			)
			self.store.set(key(row.slot, row.bank), "EclipseRecoveryDeletedV1")
			assert(
				self.store.get(key(row.slot, row.bank)) == "EclipseRecoveryDeletedV1",
				"Recovery deletion could not be verified"
			)
		end

		if self.store.transaction then
			self.store.transaction(commit)
		else
			commit()
		end

		self.slots[row.id] = nil
	end

	function journal:restore(row)
		local bytes = encoding:Base64Decode(buffer.fromstring(row.data))
		if row.compression == "zstd" then
			bytes = encoding:DecompressBuffer(bytes, Enum.CompressionAlgorithm.Zstd)
		end

		assert(buffer.len(bytes) <= 12000000, "Recovery archive exceeds the local size limit")
		local roots = serialization:DeserializeInstancesAsync(bytes)
		local archive = roots[1]
		local ok, message = pcall(function()
			assert(
				#roots == 1 and archive:IsA("Folder") and archive:FindFirstChild("Rigs"),
				"Invalid recovery archive"
			)
			for _, value in archive:GetDescendants() do
				local index = value:GetAttribute("EclipseRecoveryLink")
				if value:IsA("ObjectValue") and index then
					local link = row.links[index]
					if link then
						value.Value = externalObject(link.path, link.id)
					end

					value:SetAttribute("EclipseRecoveryLink", nil)
				end
			end

			archive:SetAttribute("EclipseSave", true)
			archive:SetAttribute("EclipseProjectId", http:GenerateGUID(false))
			archive:SetAttribute("EclipseLiveProject", true)
			archive:SetAttribute("EclipseCompleteSave", false)
			archive:SetAttribute("EclipseRecoveredAt", row.time)
			archive.Name = row.name .. " (Recovered)"
		end)
		if not ok then
			for _, root in roots do
				root:Destroy()
			end

			error(message, 0)
		end

		return archive
	end

	return journal
end

function recovery.newPlaceJournal(parent)
	local journal = {}

	local function read(entry)
		if not entry:IsA("Folder") or entry:GetAttribute("Complete") ~= true then
			return nil
		end

		local archive = entry:FindFirstChild("Archive")
		local id, token, time =
			entry:GetAttribute("ProjectId"), entry:GetAttribute("Token"), entry:GetAttribute("Time")
		local slot, bank = entry:GetAttribute("Slot"), entry:GetAttribute("Bank")
		if
			not archive
			or not archive:IsA("Folder")
			or not archive:FindFirstChild("Rigs")
			or type(id) ~= "string"
			or type(token) ~= "string"
			or type(time) ~= "number"
			or time ~= time
			or type(slot) ~= "number"
			or slot % 1 ~= 0
			or slot < 1
			or slot > slots
			or (bank ~= 1 and bank ~= 2)
		then
			return nil
		end

		return {
			id = id,
			token = token,
			time = time,
			name = entry:GetAttribute("Title") or "Animation",
			placeName = entry:GetAttribute("PlaceName") or game.Name,
			archive = archive,
			entry = entry,
			slot = entry:GetAttribute("Slot"),
			bank = entry:GetAttribute("Bank"),
		}
	end

	function journal:list()
		local rows, errors = {}, 0
		local entries = parent:GetChildren()
		local legacy = parent:FindFirstChild("ImportedRecovery")
		if legacy then
			for _, entry in legacy:GetChildren() do
				table.insert(entries, entry)
			end
		end

		for _, entry in entries do
			local row = read(entry)
			if row then
				table.insert(rows, row)
			elseif entry:GetAttribute("Complete") == true then
				errors += 1
			end
		end

		table.sort(rows, function(a, b)
			return a.time > b.time
		end)
		return rows, errors
	end

	function journal:write(id, name, archive, budget)
		assert(archive:IsA("Folder") and archive:FindFirstChild("Rigs"), "Invalid recovery archive")
		if budget then
			budget()
		end

		local rows, errors = self:list()
		local latest, slot = {}, nil
		for _, row in rows do
			if row.entry.Parent ~= parent then
				continue
			end

			latest[row.slot] = latest[row.slot] or row
			if row.id == id then
				slot = slot or row.slot
			end
		end

		if not slot then
			for n = 1, slots do
				if
					not latest[n]
					and not parent:FindFirstChild("Copy" .. n .. "_1")
					and not parent:FindFirstChild("Copy" .. n .. "_2")
				then
					slot = n
					break
				end
			end
		end

		if not slot then
			local oldest = math.huge
			for n, row in latest do
				if row.time < oldest then
					oldest = row.time
					slot = n
				end
			end
		end

		assert(slot, "Recovery contains unreadable copies; save the place and retry")
		local previous = latest[slot]
		local bank = previous and 3 - previous.bank or 1
		assert(
			not parent:FindFirstChild("Pending" .. slot),
			"Recovery is already writing this slot; retrying later"
		)
		local lock = Instance.new("Folder")
		lock.Name = "Pending" .. slot
		lock.Archivable = false
		lock.Parent = parent
		local entry = Instance.new("Folder")
		entry.Name = "Copy" .. slot .. "_" .. bank
		entry.Archivable = false
		entry:SetAttribute("Slot", slot)
		entry:SetAttribute("Bank", bank)
		entry:SetAttribute("ProjectId", id)
		entry:SetAttribute("Title", name)
		entry:SetAttribute("Token", http:GenerateGUID(false))
		entry:SetAttribute(
			"Time",
			math.max(DateTime.now().UnixTimestampMillis, previous and previous.time + 1 or 0)
		)
		entry:SetAttribute("EclipseRecoveryArchive", true)
		local replaced = parent:FindFirstChild(entry.Name)
		local oldName = archive.Name
		local detached = {}
		local ok, err = pcall(function()
			if budget then
				local queue = { archive }
				local index = 1
				while index <= #queue do
					local object = queue[index]
					index += 1
					for _, child in object:GetChildren() do
						table.insert(detached, { child, object })
						table.insert(queue, child)
					end

					budget()
				end

				if #detached > 256 then
					for _, pair in detached do
						pair[1].Parent = nil
						budget()
					end
				else
					table.clear(detached)
				end
			end

			archive.Name = "Archive"
			archive.Parent = entry
			entry.Parent = parent
			for _, pair in detached do
				pair[1].Parent = pair[2]
				budget()
			end

			if budget then
				budget()
			end

			entry:SetAttribute("Complete", true)
			assert(read(entry), "Could not verify recovery copy")
			assert(entry.Parent == parent and archive.Parent == entry, "Recovery commit failed")
			entry.Archivable = true
		end)
		if not ok then
			archive.Parent = nil
			archive.Name = oldName
			for _, pair in detached do
				pair[1].Parent = pair[2]
			end

			entry:Destroy()
			lock:Destroy()
			error(err, 0)
		end

		if replaced then
			replaced:Destroy()
		end

		lock:Destroy()
		return assert(read(entry))
	end

	function journal:ownsArchive(archive)
		return archive.Parent
			and archive.Parent.Parent == parent
			and archive.Parent:GetAttribute("Complete") == true
	end

	function journal:remove(row)
		local current = row.entry and row.entry:IsDescendantOf(parent) and read(row.entry)
		assert(current and current.token == row.token, "Recovery changed; reopen Recovery")
		row.entry:Destroy()
	end

	function journal:restore(row)
		local current = row.entry and row.entry:IsDescendantOf(parent) and read(row.entry)
		assert(current and current.token == row.token, "Recovery changed; reopen Recovery")
		local archive = current.archive:Clone()
		archive.Name = row.name .. " (Recovered)"
		archive:SetAttribute("EclipseSave", true)
		archive:SetAttribute("EclipseProjectId", http:GenerateGUID(false))
		archive:SetAttribute("EclipseLiveProject", true)
		archive:SetAttribute("EclipseCompleteSave", false)
		archive:SetAttribute("EclipseRecoveredAt", row.time)
		return archive
	end

	function journal:importLegacy(row, archive)
		local folder = parent:FindFirstChild("ImportedRecovery")
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = "ImportedRecovery"
			folder.Parent = parent
		end

		for _, entry in folder:GetChildren() do
			if entry:GetAttribute("Token") == row.token then
				archive:Destroy()
				return assert(read(entry))
			end
		end

		local entry = Instance.new("Folder")
		entry.Name = "Legacy" .. row.slot .. "_" .. row.bank
		entry:SetAttribute("Slot", row.slot)
		entry:SetAttribute("Bank", row.bank)
		entry:SetAttribute("ProjectId", row.id)
		entry:SetAttribute("Title", row.name)
		entry:SetAttribute("Time", row.time)
		entry:SetAttribute("Token", row.token)
		entry:SetAttribute("PlaceName", row.placeName)
		archive.Name = "Archive"
		archive.Parent = entry
		entry:SetAttribute("Complete", true)
		local valid = read(entry)
		if not valid then
			archive.Parent = nil
			entry:Destroy()
			error("Invalid legacy recovery copy")
		end

		entry.Parent = folder
		return valid
	end

	return journal
end

function recovery.newRecentJournal(store, scope)
	local current = recovery.newJournal(store, "Recent")
	local journals = { current, recovery.newJournal(store, scope) }
	if scope ~= "Place_0" then
		table.insert(journals, recovery.newJournal(store, "Place_0"))
	end

	local journal = {}

	function journal:list()
		local rows, errors, seen = {}, 0, {}
		for _, source in journals do
			local entries, issues = source:list()
			errors += issues
			for _, row in entries do
				if not seen[row.token] then
					seen[row.token] = true
					row.journal = source
					table.insert(rows, row)
				end
			end
		end

		table.sort(rows, function(a, b)
			return a.time > b.time
		end)
		return rows, errors
	end

	function journal:write(id, name, archive, budget)
		local row = current:write(id, name, archive, budget)
		row.journal = current
		return row
	end

	function journal:restore(row)
		return assert(row.journal):restore(row)
	end

	function journal:remove(row)
		return assert(row.journal):remove(row)
	end

	return journal
end

function recovery.newPlaceRecoveryJournal(parent, store, scope)
	local place = recovery.newPlaceJournal(parent)
	local legacy = parent:FindFirstChild("LegacySettings")
	if not legacy then
		legacy = Instance.new("Folder")
		legacy.Name = "LegacySettings"
		legacy.Parent = parent
	end

	local runtime = parent:FindFirstChild("RecoveryRuntime")
	if not runtime then
		runtime = Instance.new("Folder")
		runtime.Name = "RecoveryRuntime"
		runtime.Archivable = false
		runtime:SetAttribute("Session", http:GenerateGUID(false))
		runtime.Parent = parent
	end

	assert(
		runtime.Archivable == false and type(runtime:GetAttribute("Session")) == "string",
		"Invalid recovery session"
	)
	local session = runtime:GetAttribute("Session")
	local journal = {}

	local function parseKey(key)
		if type(key) ~= "string" then
			return
		end

		local name, slot, bank = key:match("^EclipseRecoveryV1_(.+)_(%d+)_(%d+)$")
		slot, bank = tonumber(slot), tonumber(bank)
		if
			name
			and (name == "Recent" or name:match("^Place_%d+$"))
			and slot
			and slot >= 1
			and slot <= slots
			and (bank == 1 or bank == 2)
		then
			return name, slot, bank
		end
	end

	local function payload(entry)
		assert(
			entry:IsA("Folder")
				and entry.Parent == legacy
				and entry:GetAttribute("Complete") == true,
			"Incomplete legacy copy"
		)
		local length, count = entry:GetAttribute("Length"), entry:GetAttribute("Chunks")
		assert(type(length) == "number" and length > 0 and length <= limit, "Invalid legacy size")
		assert(
			type(count) == "number"
				and count >= 1
				and count <= math.ceil(limit / 100000)
				and count % 1 == 0,
			"Invalid legacy chunks"
		)
		local chunks = {}
		for index = 1, count do
			local chunk = entry:FindFirstChild(tostring(index))
			assert(chunk and chunk:IsA("StringValue") and chunk.Archivable, "Missing legacy chunk")
			chunks[index] = chunk.Value
		end

		local text = table.concat(chunks)
		assert(#text == length, "Incomplete legacy data")
		return text
	end

	local function decoded(entry)
		local name, slot, bank = parseKey(entry:GetAttribute("Setting"))
		assert(name, "Invalid legacy setting")
		local text = payload(entry)
		local reader = recovery.newJournal({
			get = function()
				return text
			end,
		}, name)
		local row = assert(reader:read(slot, bank), "Invalid legacy copy")
		row.storage, row.entry, row.reader, row.encoded = journal, entry, reader, text
		return row
	end

	local function migrate(budget)
		local imported, errors, cleared = 0, 0, 0
		local keys, known = {}, {}

		local function add(key)
			if parseKey(key) and not known[key] then
				known[key] = true
				table.insert(keys, key)
			end
		end

		for _, name in { "Recent", scope, "Place_0" } do
			for slot = 1, slots do
				for bank = 1, 2 do
					add("EclipseRecoveryV1_" .. name .. "_" .. slot .. "_" .. bank)
				end
			end
		end

		for _, entry in legacy:GetChildren() do
			add(entry:GetAttribute("Setting"))
		end

		for _, key in keys do
			if budget then
				budget()
			end

			local ok = pcall(function()
				local text = store.get(key)
				if text == nil or text == "EclipseRecoveryDeletedV1" then
					return
				end

				assert(type(text) == "string" and #text <= limit, "Invalid legacy settings value")
				local existing
				for _, entry in legacy:GetChildren() do
					if entry:GetAttribute("Setting") == key then
						local valid, value = pcall(payload, entry)
						if valid and value == text then
							existing = entry
							break
						end
					end
				end

				local function clear(entry)
					local function commit()
						assert(
							entry.Archivable and payload(entry) == text,
							"Legacy place copy changed"
						)
						assert(store.get(key) == text, "Legacy setting changed")
						store.set(key, "EclipseRecoveryDeletedV1")
						assert(
							store.get(key) == "EclipseRecoveryDeletedV1",
							"Legacy cleanup could not be verified"
						)
					end

					if store.transaction then
						store.transaction(commit)
					else
						commit()
					end

					cleared += 1
				end

				if existing then
					clear(existing)
					return
				end

				local entry = Instance.new("Folder")
				entry.Name = http:GenerateGUID(false)
				entry.Archivable = false
				entry:SetAttribute("Setting", key)
				entry:SetAttribute("CapturedSession", session)
				entry:SetAttribute("Length", #text)
				local count = 0
				local success, issue = pcall(function()
					entry.Parent = legacy
					for first = 1, #text, 100000 do
						count += 1
						local chunk = Instance.new("StringValue")
						chunk.Name = tostring(count)
						chunk.Value = text:sub(first, first + 99999)
						chunk.Parent = entry
						if budget then
							budget()
						end
					end

					entry:SetAttribute("Chunks", count)
					entry:SetAttribute("Complete", true)
					assert(payload(entry) == text, "Legacy copy verification failed")
					entry.Archivable = true
				end)
				if not success then
					entry:Destroy()
					error(issue, 0)
				end

				imported += 1
				clear(entry)
			end)
			if not ok then
				errors += 1
			end

			if budget then
				budget()
			end
		end

		return imported, errors, cleared
	end

	function journal:migrate(budget)
		if runtime:FindFirstChild("Migration") then
			return 0, 1, 0
		end

		local lock = Instance.new("Folder")
		lock.Name = "Migration"
		lock.Parent = runtime
		local ok, count, errors, cleared = pcall(migrate, budget)
		lock:Destroy()
		assert(ok, count)
		return count, errors, cleared
	end

	function journal:list()
		local rows, errors = place:list()
		for _, row in rows do
			row.storage = place
		end

		for _, entry in legacy:GetChildren() do
			local ok, row = pcall(decoded, entry)
			if ok then
				table.insert(rows, row)
			else
				errors += 1
			end
		end

		table.sort(rows, function(a, b)
			return a.time > b.time
		end)
		return rows, errors
	end

	function journal:write(id, name, archive, budget)
		return place:write(id, name, archive, budget)
	end

	function journal:ownsArchive(archive)
		return place:ownsArchive(archive)
	end

	function journal:restore(row)
		if row.storage == place then
			return place:restore(row)
		end

		assert(payload(row.entry) == row.encoded, "Legacy copy changed")
		return row.reader:restore(row)
	end

	function journal:remove(row)
		if row.storage == place then
			return place:remove(row)
		end

		assert(payload(row.entry) == row.encoded, "Legacy copy changed")
		local key = row.entry:GetAttribute("Setting")

		local function clear()
			if store.get(key) == row.encoded then
				store.set(key, "EclipseRecoveryDeletedV1")
				assert(
					store.get(key) == "EclipseRecoveryDeletedV1",
					"Legacy deletion could not be verified"
				)
			end
		end

		if store.transaction then
			store.transaction(clear)
		else
			clear()
		end

		row.entry:Destroy()
	end

	return journal
end

local autosave, recoveryWindow

function recovery.migrateSession(session)
	if
		session.stopped
		or not session.journal
		or session.legacyImported
		or session.migratingLegacy
	then
		return
	end

	session.migratingLegacy = true

	local function budget()
		game:GetService("RunService").Heartbeat:Wait()
		assert(not session.stopped, "Recovery migration was interrupted; old copies are retained")
	end

	local ok, count, errors = pcall(session.journal.migrate, session.journal, budget)
	session.migratingLegacy = false
	session.legacyCount = ok and count or 0
	session.legacyErrors = ok and errors or 1
	session.legacyImported = ok and errors == 0
	return ok and count or 0, session.legacyErrors
end

function recovery.checkpoint()
	local session = autosave
	if not session or session.busy or session.stopped or not session.journal then
		return false
	end

	local refs = session.refs
	local state = refs.State
	local timeline = state.Timeline
	require("workBudget").settle()
	if
		not timeline
		or not refs.Active()
		or state.LoadingProject
		or state.PhysicsSimulating
		or state.LiveSession
			and state.LiveSession.recoveryToken
			and state.LiveSession.recoveryToken() == nil
	then
		return false
	end

	local raw = timeline:GetState()

	if
		raw.Exporting
		or raw.Playing
		or timeline:IsExportLocked()
		or timeline.IsBlenderKeyframeTransformActive and timeline:IsBlenderKeyframeTransformActive()
		or require("history").isApplying()
	then
		return false
	end

	local interaction = require("rawState")
	if
		state.scoreDragStarted
		or interaction.KeyframeDrag.draggingKeyframe
		or interaction.KeyframeTransform.active
		or game:GetService("UserInputService"):IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
	then
		return false
	end

	local axis = state.Axis
	if
		axis and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
	then
		return false
	end

	if state.PropertyGizmo and state.PropertyGizmo.isEditing() then
		return false
	end

	session.busy = coroutine.running()
	local archive
	local revision = session.revision
	local keyframes = raw.Keyframes
	local live = state.LiveSession
	local liveToken = live and live.recoveryToken and live.recoveryToken()
	local cancelled = false
	local ok, result = xpcall(function()
		local identity = state.currentProjectSave
				and state.currentProjectSave:GetAttribute("EclipseProjectId")
			or state.currentProjectSequence and state.currentProjectSequence:GetAttribute(
				"EclipseAnimationId"
			)
			or raw.Keyframes
		local recoveredOpen = state.ProjectLoadFailure ~= nil and state.ProjectLoadFailure == state.currentProjectSave
		if recoveredOpen and type(identity) == "string" then
			identity = string.sub(identity, 1, 110) .. "_recovered"
		end
		if session.identity ~= identity then
			session.identity = identity
			session.document = type(identity) == "string"
					and #identity > 0
					and #identity <= 128
					and identity
				or http:GenerateGUID(false)
		end

		local function current()
			local valid = not session.stopped
				and (not live or not live.recoveryToken or live.recoveryToken() == liveToken)
				and session.revision == revision
				and state.Timeline == timeline
				and timeline:GetState().Keyframes == keyframes
				and not state.LoadingProject
				and not state.PhysicsSimulating
				and not raw.Playing
				and not raw.Exporting
				and not timeline:IsExportLocked()
				and not state.scoreDragStarted
				and not interaction.KeyframeDrag.draggingKeyframe
				and not interaction.KeyframeTransform.active
				and not (state.PropertyGizmo and state.PropertyGizmo.isEditing())
				and not game:GetService("UserInputService")
					:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
				and not (
					axis
					and (
						axis:IsHoldingAxis()
						or axis:IsBlenderGrabMode()
						or axis:IsBlenderRotateMode()
					)
				)
			if not valid then
				cancelled = true
			end

			assert(valid, "Recovery changed; retrying")
		end

		local deadline = os.clock() + 0.002

		local function budget()
			if os.clock() < deadline then
				return
			end

			game:GetService("RunService").Heartbeat:Wait()
			current()
			deadline = os.clock() + 0.002
		end

		archive = refs.Archive(budget)
		current()
		local name = tostring(refs.Name())
		if recoveredOpen then
			name ..= " (recovered)"
		end

		return session.journal:write(session.document, name, archive, budget)
	end, debug.traceback)
	if archive and not (session.journal.ownsArchive and session.journal:ownsArchive(archive)) then
		archive:Destroy()
	end

	session.busy = false
	session.lastWrite = os.clock()
	if not ok and cancelled then
		session.due = os.clock() + 5
		return false, result
	end

	session.due = if ok and session.revision == revision then math.huge else os.clock() + 30
	if ok then
		session.status = "Last place copy: "
			.. DateTime.fromUnixTimestampMillis(result.time):FormatLocalTime("HH:mm:ss", "en-us")
		session.warned = false
		require("notification").clearCategory("recoveryFailure")
	else
		local reason = require("notification").message(result):match("[^\n]+") or "Unknown error"
		session.status = "Automatic recovery copy failed: " .. reason
			.. "\nExisting recovery copies were kept. Use Save in Eclipse, then save the Studio place. Automatic recovery will retry."
		if not session.stopped then
			if not session.warned then
				warn("[Eclipse recovery] " .. tostring(result))
			end
			session.warned = true
			require("notification").show("RECOVERY COPY NOT SAVED", session.status, nil, "recoveryFailure")
		end
	end

	return ok, result
end

function recovery.openAutosaves()
	if recoveryWindow then
		recoveryWindow:close()
		return
	end

	local session = autosave
	if not session then
		return
	end

	local tool = require("tool")
	local refs = session.refs
	local w = tool.new(refs, "EclipseRecovery", "RECOVERY", Vector2.new(500, 360), false, function()
		recoveryWindow = nil
	end, { AllowMainMenu = true })
	recoveryWindow = w
	local status = tool.label(
		w.frame,
		"Status",
		"Copies are stored in this place. Crash recovery uses Studio Auto-Recovery.",
		UDim2.fromOffset(12, 38),
		UDim2.new(1, -24, 0, 44)
	)
	status.TextWrapped = true
	status.TextSize = 18
	local list = tool.make("ScrollingFrame", w.frame, "Copies", {
		Position = UDim2.fromOffset(12, 90),
		Size = UDim2.new(1, -24, 1, -136),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ZIndex = 12,
	})
	while session.migratingLegacy and not session.stopped do
		task.wait()
	end

	if session.stopped then
		return
	end

	recovery.migrateSession(session)
	if (session.legacyCount or 0) > 0 then
		status.Text = "Older backups moved into this place and removed from plugin data."
	end

	local legacyErrors = session.legacyErrors or 0
	local rows, errors = {}, 0
	if session.journal then
		local listed, found, issues = pcall(session.journal.list, session.journal)
		if listed then
			rows, errors = found, issues
		else
			errors = 1
			warn("[Eclipse recovery] " .. tostring(found))
		end
	else
		status.Text = session.status
	end

	errors += legacyErrors
	local seen = {}
	local count = 0
	for _, row in rows do
		if seen[row.token] then
			continue
		end

		seen[row.token] = true
		count += 1
		local title = "RESTORE  "
			.. DateTime.fromUnixTimestampMillis(row.time):FormatLocalTime("MMM D HH:mm:ss", "en-us")
			.. "  "
			.. row.name
		if type(row.placeName) == "string" then
			title ..= " [" .. row.placeName .. "]"
		end

		local b, label = tool.button(
			list,
			"Copy" .. count,
			title,
			UDim2.fromOffset(0, (count - 1) * 32),
			UDim2.new(1, -80, 0, 28),

			function()
				if w.busy then
					return
				end

				w.busy = true
				local restored
				local ok, message = pcall(function()
					restored = session.journal:restore(row)
					local parent = require("root").get("EclipseAnimator_Saves", true)
					local base = restored.Name
					local index = 2
					while parent:FindFirstChild(restored.Name) do
						restored.Name = base .. " " .. index
						index += 1
					end

					restored.Parent = parent
				end)
				w.busy = false
				if ok then
					require("notification").show(
						"PROJECT RECOVERED",
						"Open " .. restored.Name .. " from Home > Projects."
					)
				else
					if restored then
						restored:Destroy()
					end

					require("notification").show(
						"RECOVERY FAILED",
						"Could not restore this copy. Try the earlier copy."
					)
					warn(message)
				end
			end
		)
		label.TextTruncate = Enum.TextTruncate.AtEnd
		tool.button(
			list,
			"Delete" .. count,
			"DELETE",
			UDim2.new(1, -74, 0, (count - 1) * 32),
			UDim2.fromOffset(68, 28),

			function()
				if w.busy then
					return
				end

				w.busy = true
				local ok, message = pcall(function()
					for _, copy in rows do
						if copy.token == row.token then
							session.journal:remove(copy)
						end
					end
				end)
				w.busy = false
				if ok then
					w:close()
					recovery.openAutosaves()
				else
					require("notification").show("RECOVERY", tostring(message))
				end
			end
		)
	end

	list.CanvasSize = UDim2.fromOffset(0, count * 32)
	if errors > 0 then
		require("notification").show(
			"RECOVERY NEEDS ATTENTION",
			count == 0 and "Local recovery could not be read. Retry shortly."
				or "Some copies could not be read. Earlier readable copies are shown."
		)
	end

	tool.button(
		w.frame,
		"Close",
		"CLOSE",
		UDim2.new(1, -112, 1, -36),
		UDim2.fromOffset(100, 26),
		function()
			w:close()
		end
	)
	require("theme").applyTree(w.frame)
	return w
end

function recovery.initAutosave(refs)
	if autosave then
		autosave.stop()
	end

	local session = {
		refs = refs,
		due = os.clock() + 30,
		revision = 0,
		lastWrite = -math.huge,
		status = "Automatic recovery saves in this place after editing settles.",
	}
	autosave = session
	local opened, journal = xpcall(function()
		return recovery.newPlaceRecoveryJournal(require("root").get("EclipseRecovery", true), {
			get = function(key)
				return refs.Plugin:GetSetting(key)
			end,
			set = function(key, value)
				assert(
					value == "EclipseRecoveryDeletedV1",
					"Recovery snapshots cannot be written to plugin settings"
				)
				refs.Plugin:SetSetting(key, value)
			end,
			transaction = require("projectData").withSettingsWriter,
		}, "Place_" .. tostring(game.PlaceId))
	end, debug.traceback)
	if opened then
		session.journal = journal
	else
		session.due = math.huge
		session.status =
			"Recovery copies could not be opened in this place. Save the project and the Studio place manually."
		warn("[Eclipse recovery] " .. tostring(journal))
	end

	local unsubscribe = require("history").subscribe(function()
		session.revision += 1
		session.due = math.min(session.due, math.max(os.clock() + 5, session.lastWrite + 30))
	end)
	local connection = frameProbeConnect("recovery:2084", game:GetService("RunService").Heartbeat, function()
		if type(session.busy) == "thread" and coroutine.status(session.busy) == "dead" then
			session.busy = false
		end

		if session.stopped or session.busy or os.clock() < session.due then
			return
		end

		session.due = os.clock() + 1
		task.spawn(recovery.checkpoint)
	end)
	local unloading, destroying
	local settings = refs.HomeMenu:FindFirstChild("SettingsButton")
	local button = assert(settings, "Home Settings button is missing"):Clone()
	button.Name = "RecoveryButton"
	button.LayoutOrder = settings.LayoutOrder - 1
	local label = assert(button:FindFirstChildWhichIsA("TextLabel"))
	label.Text = "RECOVERY"
	button.Parent = refs.HomeMenu
	button.Activated:Connect(recovery.openAutosaves)
	local styled, issue = pcall(function()
		local style = require("style").bind(button, label)
		button.MouseEnter:Connect(style.hover)
		button.MouseLeave:Connect(style.idle)
		button.MouseButton1Down:Connect(style.open)
		button.Activated:Connect(style.hover)
		require("theme").applyTree(button)
		style.idle()
	end)
	if not styled then
		warn("[Eclipse recovery] " .. tostring(issue))
	end

	function session.stop()
		if session.stopped then
			return
		end

		session.stopped = true
		connection:Disconnect()
		unsubscribe()
		button:Destroy()
		if unloading then
			unloading:Disconnect()
		end

		if destroying then
			destroying:Disconnect()
		end

		if recoveryWindow then
			recoveryWindow:close(true)
			recoveryWindow = nil
		end
	end

	unloading = refs.Plugin.Unloading:Connect(session.stop)
	destroying = refs.ScreenGui.Destroying:Once(session.stop)

	task.defer(function()
		recovery.migrateSession(session)
	end)
end

return recovery
