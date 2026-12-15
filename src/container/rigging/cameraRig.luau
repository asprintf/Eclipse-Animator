-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local cameraRig = {}
cameraRig.DEFAULT_FOV = 70
cameraRig.DEPTH = 1.2
cameraRig.ASPECT = 16 / 9
cameraRig.ICON = "rbxassetid://132110507088694"

function cameraRig.isRig(rig)
	if typeof(rig) ~= "Instance" or not rig:IsA("Model") then
		return false
	end

	local root = rig:FindFirstChild("RootPart")
	return root ~= nil
		and root:IsA("BasePart")
		and root:FindFirstChild("CamPart") ~= nil
		and root:FindFirstChild("FovPart") ~= nil
		and rig:FindFirstChild("CamPart") ~= nil
		and rig:FindFirstChild("FovPart") ~= nil
		and rig:FindFirstChild("FieldOfView") ~= nil
end

function cameraRig.owner(object)
	if typeof(object) ~= "Instance" then
		return nil
	end

	while object and object ~= workspace do
		if cameraRig.isRig(object) then
			return object
		end

		object = object.Parent
	end

	return nil
end

function cameraRig.motor(rig, name)
	local root = rig and rig:FindFirstChild("RootPart")
	local motor = root and root:FindFirstChild(name)
	return motor and motor:IsA("Motor6D") and motor.Part0 and motor.Part1 and motor or nil
end

function cameraRig.isFov(motor)
	return typeof(motor) == "Instance"
		and motor:IsA("Motor6D")
		and motor.Name == "FovPart"
		and cameraRig.owner(motor) ~= nil
end

function cameraRig.isTransform(motor)
	return typeof(motor) == "Instance"
		and motor:IsA("Motor6D")
		and motor.Name == "CamPart"
		and cameraRig.owner(motor) ~= nil
end

function cameraRig.displayDepth(fov)
	return math.tan(math.rad(cameraRig.DEFAULT_FOV) * 0.5)
		* cameraRig.DEPTH
		/ math.tan(math.rad(cameraRig.clamp(fov)) * 0.5)
end

function cameraRig.gizmoFrame(rig)
	return cameraRig.viewFrame(rig)
end

function cameraRig.clamp(value)
	return typeof(value) == "number"
			and value == value
			and math.abs(value) < math.huge
			and math.clamp(value, 1, 120)
		or 70
end

function cameraRig.default(rig)
	local folder = rig and rig:FindFirstChild("FieldOfView")
	local value = folder and folder:FindFirstChild("default")
	return cameraRig.clamp(value and value:IsA("NumberValue") and value.Value or 70)
end

function cameraRig.decode(motor, c0)
	return cameraRig.clamp(cameraRig.default(cameraRig.owner(motor)) + c0.Y)
end

function cameraRig.encode(motor, value)
	return CFrame.new(0, cameraRig.clamp(value) - cameraRig.default(cameraRig.owner(motor)), 0)
end

function cameraRig.attachedImportedFov(target, time)
	if not target or not target:IsA("BasePart") or target.Name ~= "Camera" then
		return nil
	end

	local rig = target.Parent
	local root = rig and rig:IsA("Model") and rig:FindFirstChild("HumanoidRootPart")
	local view = root and root:FindFirstChild("Camera")
	local motor = root and root:FindFirstChild("FovPart")
	local part = rig and rig:FindFirstChild("FovPart")
	if
		not root
		or not root:IsA("BasePart")
		or not view
		or not view:IsA("Motor6D")
		or view.Part0 ~= root
		or view.Part1 ~= target
		or not motor
		or not motor:IsA("Motor6D")
		or motor.Part0 ~= root
		or motor.Part1 ~= part
		or not part
		or not part:IsA("BasePart")
		or motor:GetAttribute("EclipseDisabled")
	then
		return nil
	end

	local raw = require("rawState").Timeline
	local state = require("state")
	local layers = require("layers")
	local value = motor.C0
	if time ~= nil and state.Timeline then
		value = layers.has(raw) and layers.c0(state.Timeline, motor, time)
			or state.Timeline:EvaluateMotorC0(motor, time, raw.Keyframes[motor])
	end

	local rest = raw.DefaultPose[motor]
		or motor:GetAttribute("EclipseAnimatorDefaultC0")
		or CFrame.identity
	local degrees = -(rest:ToObjectSpace(value)).Y
	if degrees <= 0 or degrees ~= degrees or degrees == math.huge then
		return nil
	end

	return cameraRig.clamp(degrees)
end

function cameraRig.fov(rig, time, visited, livePose)
	visited = visited or {}
	if visited[rig] then
		return cameraRig.default(rig)
	end

	visited[rig] = true
	local rawValue = require("rawState").Timeline
	local stateModule = require("state")
	local motor = cameraRig.motor(rig, "FovPart")
	if (livePose or time == nil) and motor and stateModule.CameraControls and stateModule.CameraControls.isEditing(rig) then
		return cameraRig.decode(motor, motor.C0)
	end
	local layersModule = require("layers")
	local bucket = motor and rawValue.Keyframes[motor]
	local authored = false
	local buckets = { bucket or {} }
	if motor and layersModule.has(rawValue) then
		buckets = {}
		for _, layer in layersModule.stack(rawValue, rig) do
			if not layer.muted then
				table.insert(buckets, layer.keys[motor] or {})
			end
		end
	end

	for _, keys in buckets do
		for _, key in keys do
			if not key.Disabled and (key.Frame ~= 0 or key.C0 ~= CFrame.identity) then
				authored = true
				break
			end
		end
	end

	if not authored then
		local target = require("target").attachmentObject(rig, time)
		local source = target and cameraRig.owner(target)
		if source and source ~= rig then
			return cameraRig.fov(source, time, visited, livePose)
		end

		local imported = cameraRig.attachedImportedFov(target, if livePose then nil else time)
		if imported then
			return imported
		end
	end

	if not livePose and time ~= nil and motor and stateModule.Timeline then
		local value = layersModule.has(rawValue) and layersModule.c0(stateModule.Timeline, motor, time)
			or stateModule.Timeline:EvaluateMotorC0(motor, time, bucket)
		return cameraRig.decode(motor, value)
	end

	return motor and cameraRig.decode(motor, motor.C0) or cameraRig.default(rig)
end

function cameraRig.usesPartOrigin(rig)
	return rig:GetAttribute("EclipseCamera") ~= true
		or rig:GetAttribute("EclipseCameraTransferRig") == true
		or rig:GetAttribute("EclipseCameraPartOrigin") == true
end

function cameraRig.viewFromPose(rig, pose)
	return cameraRig.usesPartOrigin(rig) and pose or pose * CFrame.new(0, 0, -cameraRig.DEPTH)
end

function cameraRig.poseFrame(rig)
	local motor = cameraRig.motor(rig, "CamPart")
	return motor and motor.Part0.CFrame * motor.C0 * motor.C1:Inverse() or CFrame.identity
end

function cameraRig.frame(rig)
	return require("target").frame(rig, cameraRig.poseFrame(rig))
end

function cameraRig.viewFrame(rig, fov, time)
	local front = cameraRig.viewFromPose(rig, cameraRig.poseFrame(rig))
	return require("target").frame(rig, front, time)
end

function cameraRig.displayFrame(rig, fov)
	return cameraRig.viewFrame(rig, fov)
end

function cameraRig.authoredFromView(rig, view)
	return cameraRig.usesPartOrigin(rig) and view or view * CFrame.new(0, 0, cameraRig.DEPTH)
end

function cameraRig.renderFrame(rig, fov, unshaken, time)
	local liveRender = time == nil
	local timeline = require("state").Timeline
	if timeline and timeline.GetPoseTime then
		time = timeline:GetPoseTime(time or timeline:GetState().CurrentTime)
	end

	local function render()
		local view = cameraRig.viewFrame(rig, nil, time)
		if not unshaken and cameraRig.viewOffset then
			view *= cameraRig.viewOffset(rig, time)
		end

		-- Paused previews follow the applied pose, including uncommitted FOV edits.
		local raw = require("rawState").Timeline
		local livePose = liveRender and not (raw.Playing or raw.Exporting)
		local authoredFov = cameraRig.clamp(fov or cameraRig.fov(rig, time, nil, livePose))
		local cf, renderFov, focus = require("fov").render(
			view,
			authoredFov,
			rig:GetAttribute("EclipseOrthographic") == true
		)
		return cf, renderFov, focus, authoredFov, view
	end
	if liveRender then
		return require("target").withRenderPose(time, render)
	end
	return render()
end

function cameraRig.spawnTarget(state)
	local selected = require("selectedRig").resolve(state)

	local function usable(rig)
		return typeof(rig) == "Instance"
			and rig.Parent
			and (rig:IsA("Model") or rig:IsA("BasePart"))
			and not cameraRig.owner(rig)
	end

	if usable(selected) then
		return selected
	end

	for _, rig in state.getAllRigs() do
		if usable(rig) then
			return rig
		end
	end

	return nil
end

function cameraRig.spawnFrame(scope, view)
	if
		typeof(scope) == "Instance"
		and scope ~= workspace
		and not cameraRig.owner(scope)
		and (scope:IsA("Model") or scope:IsA("BasePart"))
	then
		local root = scope:IsA("BasePart") and scope
			or scope:FindFirstChild("HumanoidRootPart")
			or scope.PrimaryPart
		local pivot = root and root:IsA("BasePart") and root.CFrame or scope:GetPivot()
		local forward = Vector3.new(pivot.LookVector.X, 0, pivot.LookVector.Z)
		if forward.Magnitude < 0.001 then
			forward = Vector3.yAxis:Cross(pivot.RightVector)
		end

		if forward.Magnitude < 0.001 then
			forward = Vector3.new(0, 0, -1)
		end

		forward = forward.Unit
		local basis = CFrame.lookAt(pivot.Position, pivot.Position + forward, Vector3.yAxis)
		local low, high

		local function include(part)
			if not part:IsA("BasePart") or part.Transparency >= 1 then
				return
			end

			local frame = basis:ToObjectSpace(part.CFrame)
			for x = -1, 1, 2 do
				for y = -1, 1, 2 do
					for z = -1, 1, 2 do
						local point =
							frame:PointToWorldSpace(part.Size * Vector3.new(x, y, z) * 0.5)
						low = low and low:Min(point) or point
						high = high and high:Max(point) or point
					end
				end
			end
		end

		if scope:IsA("BasePart") then
			include(scope)
		end

		for _, part in require("rigTraversal").rigDescendants(scope) do
			include(part)
		end

		if low then
			local size = high - low
			local center = basis:PointToWorldSpace((low + high) * 0.5)
			local halfFrame = math.max(size.Y * 0.5, size.X * 0.5 / cameraRig.ASPECT)
			local distance = math.max(
				6,
				size.Z * 0.5
					+ halfFrame / math.tan(math.rad(cameraRig.DEFAULT_FOV) * 0.5) * 1.15
					+ cameraRig.DEPTH
			)
			local position = center + forward * distance
			return CFrame.lookAt(position, center, Vector3.yAxis)
		end
	end

	local direction = Vector3.new(view.LookVector.X, 0, view.LookVector.Z)
	if direction.Magnitude < 0.001 then
		direction = Vector3.yAxis:Cross(view.RightVector)
	end

	if direction.Magnitude < 0.001 then
		direction = Vector3.new(0, 0, -1)
	end

	direction = direction.Unit
	local position = view.Position + view.LookVector * 12
	return CFrame.lookAt(position, position + direction, Vector3.yAxis)
end

function cameraRig.timelineName(rig)
	if not cameraRig.isRig(rig) then
		return rig.Name
	end

	local index = rig:GetAttribute("EclipseCameraIndex")
	if typeof(index) == "number" and index >= 1 then
		return index == 1 and "Camera" or "Camera " .. index
	end

	return (rig.Name:gsub(" %- .*$", ""))
end

function cameraRig.nextName(rigs)
	local used = {}
	for _, rig in rigs do
		if rig.Parent then
			local name = string.lower(rig.Name)
			local index = rig:GetAttribute("EclipseCameraIndex")
				or (name == "camera" and 1 or tonumber(string.match(name, "^camera (%d+)$")))
			if index then
				used[index] = true
			end
		end
	end

	local index = 1
	while used[index] do
		index += 1
	end

	return index == 1 and "Camera" or "Camera " .. index
end

function cameraRig.create(cf, name)
	local model = Instance.new("Model")

	model.Name = name or "Camera"
	model:SetAttribute("EclipseCamera", true)

	local function part(name)
		local item = Instance.new("Part")

		item.Name, item.CFrame = name, cf
		item.Size = Vector3.new(0.35, 0.35, 0.35)
		item.Anchored = name == "RootPart"
		item.CanCollide, item.CanTouch, item.CanQuery = false, false, false
		item.Transparency = 1
		item.CastShadow = false
		item.Parent = model
		return item
	end

	local root = part("RootPart")
	model.PrimaryPart = root
	for _, name in { "CamPart", "FovPart" } do
		local target = part(name)
		local motor = Instance.new("Motor6D")

		motor.Name, motor.Part0, motor.Part1 = name, root, target
		motor.Parent = root
	end

	local values = Instance.new("Folder")

	values.Name, values.Parent = "FieldOfView", model
	local default = Instance.new("NumberValue")

	default.Name, default.Value, default.Parent = "default", 70, values
	local controller = Instance.new("AnimationController")

	controller.Parent = model
	local animator = Instance.new("Animator")

	animator.Parent = controller
	local saves = Instance.new("ObjectValue")

	saves.Name, saves.Parent = "AnimSaves", model
	require("target").ensure(model)
	model:SetAttribute("EclipseTrackTarget", true)
	model:SetAttribute("EclipseCamTargetDefaultEnabled", false)
	return model
end

function cameraRig.createTransfer(view, name)
	local model = cameraRig.create(view, name or "Camera Rig")
	model:SetAttribute("EclipseCameraTransferRig", true)
	model:SetAttribute("EclipseTrackTarget", false)
	local body = model.CamPart
	body.Size = Vector3.new(1.1, 0.7, 0.65)
	body.Color = Color3.fromRGB(62, 64, 74)
	body.Material = Enum.Material.SmoothPlastic
	body.Transparency = 0
	body.CanQuery = true
	model.FovPart.Size = Vector3.new(0.22, 0.22, 0.22)
	model.FovPart.Color = Color3.fromRGB(168, 108, 255)
	model.FovPart.Transparency = 0.3
	model.FovPart.CanQuery = true
	local lens = Instance.new("Part")
	lens.Name = "Lens"
	lens.Size = Vector3.new(0.55, 0.4, 0.15)
	lens.Color = Color3.fromRGB(81, 185, 210)
	lens.Material = Enum.Material.Glass
	lens.CanCollide, lens.CanTouch, lens.CanQuery = false, false, false
	lens.Massless = true
	lens.CFrame = view * CFrame.new(0, 0, -0.4)
	lens.Parent = model
	local weld = Instance.new("Weld")
	weld.Name = "LensWeld"
	weld.Part0 = body
	weld.Part1 = lens
	weld.C0 = CFrame.new(0, 0, -0.4)
	weld.Parent = lens
	return model
end

function cameraRig.write(entry, rig)
	if not cameraRig.isRig(rig) then
		return
	end

	entry:SetAttribute("EclipseCamera", true)
	entry:SetAttribute("EclipseCameraTransferRig", rig:GetAttribute("EclipseCameraTransferRig"))
	entry:SetAttribute("EclipseCameraPartOrigin", cameraRig.usesPartOrigin(rig) or nil)
	entry:SetAttribute("CameraRoot", rig.RootPart.CFrame)
	entry:SetAttribute("CameraDefaultFOV", cameraRig.default(rig))
	entry:SetAttribute("CameraProject", rig:GetAttribute("EclipseCameraProject"))
	entry:SetAttribute("CameraIndex", rig:GetAttribute("EclipseCameraIndex"))
	entry:SetAttribute("CameraTrackTarget", rig:GetAttribute("EclipseTrackTarget") == true)
	entry:SetAttribute(
		"CameraTargetDefaultEnabled",
		rig:GetAttribute("EclipseCamTargetDefaultEnabled")
	)
	entry:SetAttribute("CameraHideTarget", rig:GetAttribute("EclipseHideCamTarget") == true)
	entry:SetAttribute("CameraOrthographic", rig:GetAttribute("EclipseOrthographic") == true)
	entry:SetAttribute("CameraFPV", rig:GetAttribute("EclipseFPV"))
	entry:SetAttribute("CameraFPVHead", rig:GetAttribute("EclipseFPVHead"))
	local target = cameraRig.motor(rig, "CamTarget")
	if target then
		entry:SetAttribute(
			"CameraTargetDefault",
			target:GetAttribute("EclipseAnimatorDefaultC0") or target.C0
		)
	end
end

local cameraStorage = "EclipseCameras"
local parkedParent = "EclipseCameraParkedParent"

function cameraRig.park(rig)
	if cameraRig.isRig(rig) then
		rig:SetAttribute("EclipseCameraInactive", true)
	end
	return false
end

function cameraRig.resume(rig, scope)
	if cameraRig.isRig(rig) then
		rig:SetAttribute("EclipseCameraInactive", nil)
	end
	if not cameraRig.isRig(rig) or rig:GetAttribute("EclipseCameraParked") ~= true then
		return rig
	end

	local storage = require("root").get(cameraStorage, false)
	if not storage or rig.Parent ~= storage then
		return rig
	end

	local reference = rig:FindFirstChild(parkedParent)
	local parent = reference and reference:IsA("ObjectValue") and reference.Value
	if not parent or parent ~= workspace and not parent:IsDescendantOf(workspace) then
		parent = workspace
	end

	rig.Parent = scope or parent
	rig:SetAttribute("EclipseCameraParked", nil)
	if reference and reference:IsA("ObjectValue") then
		reference:Destroy()
	end

	return rig
end

function cameraRig.restore(entry, scope)
	if entry:GetAttribute("EclipseCamera") ~= true then
		return nil
	end

	local storage = require("root").get(cameraStorage, false)
	local id = entry:GetAttribute("RigId")
	local found
	if storage and type(id) == "string" and id ~= "" then
		for _, candidate in storage:GetChildren() do
			if
				cameraRig.isRig(candidate)
				and candidate:GetAttribute("EclipseCameraParked") == true
				and candidate:GetAttribute("EclipseTrackId") == id
			then
				if found then
					found = nil
					break
				end

				found = candidate
			end
		end
	end

	if found then
		return cameraRig.resume(found, scope ~= workspace and scope or nil)
	end

	local cf = entry:GetAttribute("CameraRoot")
	local create = entry:GetAttribute("EclipseCameraTransferRig") and cameraRig.createTransfer
		or cameraRig.create
	local rig = create(
		typeof(cf) == "CFrame" and cf or CFrame.identity,
		entry:GetAttribute("RigName") or entry.Name
	)
	rig:SetAttribute("EclipseCameraPartOrigin", entry:GetAttribute("EclipseCameraPartOrigin"))
	rig.FieldOfView.default.Value = cameraRig.clamp(entry:GetAttribute("CameraDefaultFOV"))
	rig:SetAttribute("EclipseTrackId", entry:GetAttribute("RigId"))
	rig:SetAttribute("EclipseCameraProject", entry:GetAttribute("CameraProject"))
	rig:SetAttribute("EclipseCameraIndex", entry:GetAttribute("CameraIndex"))
	rig:SetAttribute("EclipseTrackTarget", entry:GetAttribute("CameraTrackTarget") == true)
	rig:SetAttribute(
		"EclipseCamTargetDefaultEnabled",
		entry:GetAttribute("CameraTargetDefaultEnabled")
	)
	rig:SetAttribute("EclipseHideCamTarget", entry:GetAttribute("CameraHideTarget") == true)
	rig:SetAttribute("EclipseOrthographic", entry:GetAttribute("CameraOrthographic") == true)
	rig:SetAttribute("EclipseFPV", entry:GetAttribute("CameraFPV"))
	rig:SetAttribute("EclipseFPVHead", entry:GetAttribute("CameraFPVHead"))
	local target = cameraRig.motor(rig, "CamTarget")
	local targetDefault = entry:GetAttribute("CameraTargetDefault")
	if typeof(targetDefault) == "CFrame" then
		target.C0 = targetDefault
		target:SetAttribute("EclipseAnimatorDefaultC0", targetDefault)
	end

	local animation = entry:FindFirstChild("Animation")
	if animation and animation:IsA("KeyframeSequence") then
		local copy = animation:Clone()
		local project = entry.Parent and entry.Parent.Parent
		copy.Name = project and project:GetAttribute("EclipseSave") == true and project.Name
			or animation.Name
		copy.Parent = rig.AnimSaves
	end

	rig.Parent = scope or workspace
	local project = entry.Parent and entry.Parent.Parent
	cameraRig.organize(
		rig,
		project and project:GetAttribute("EclipseSave") and project.Name or nil,
		scope
	)
	return rig
end

local cameraMarks = {
	"EclipseCameraOwned",
	"EclipseCameraTypeBeforeControl",
	"EclipseCameraFOVBeforeControl",
	"EclipseCameraFOVModeBeforeControl",
	"EclipseCameraLease",
}

local function enumNamed(enum, name, fallback)
	for _, value in enum:GetEnumItems() do
		if value.Name == name then
			return value
		end
	end

	return fallback
end

local function leased(camera)
	local folder = game:GetService("CoreGui"):FindFirstChild("EclipseCameraLeases")
	for _, lease in folder and folder:GetChildren() or {} do
		if lease:IsA("ObjectValue") and lease.Value == camera then
			return true
		end
	end

	return false
end

function cameraRig.releaseCamera(camera)
	if
		typeof(camera) ~= "Instance"
		or not camera:IsA("Camera")
		or not camera.Parent
		or camera.CameraType ~= Enum.CameraType.Scriptable
	then
		return false
	end

	if require("recovery").owns(camera) or leased(camera) then
		return false
	end

	local marked = false
	for _, name in cameraMarks do
		if camera:GetAttribute(name) ~= nil then
			marked = true
			break
		end
	end
	if not marked then return false end

	local recovery = require("recovery")
	local kind = enumNamed(
		Enum.CameraType,
		camera:GetAttribute("EclipseCameraTypeBeforeControl"),
		recovery.restingCameraType(nil)
	)
	recovery.releaseView(camera)
	camera.CameraType = kind
	local fov = camera:GetAttribute("EclipseCameraFOVBeforeControl")
	if typeof(fov) == "number" and fov == fov and fov >= 1 and fov <= 120 then
		camera.FieldOfViewMode = enumNamed(
			Enum.FieldOfViewMode,
			camera:GetAttribute("EclipseCameraFOVModeBeforeControl"),
			camera.FieldOfViewMode
		)
		camera.FieldOfView = fov
	end

	for _, name in cameraMarks do
		camera:SetAttribute(name, nil)
	end

	return true
end

function cameraRig.startView(rig, getCamera)
	getCamera = getCamera or function()
		return workspace.CurrentCamera
	end

	local saved = {}
	local live = true
	local session = {}
	local hidden = {}
	local hiddenRig

	local function showControls()
		for object, previous in hidden do
			if object.Parent then object.LocalTransparencyModifier = previous end
		end
		table.clear(hidden)
		hiddenRig = nil
	end

	local function hideControls()
		if hiddenRig == rig then return end
		showControls()
		hiddenRig = rig
		for _, name in { "RootPart", "CamPart", "FovPart", "CamTarget", "Lens" } do
			local part = rig:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				hidden[part] = part.LocalTransparencyModifier
				part.LocalTransparencyModifier = 1
				for _, decal in part:GetChildren() do
					if decal:IsA("Decal") then
						hidden[decal] = decal.LocalTransparencyModifier
						decal.LocalTransparencyModifier = 1
					end
				end
			end
		end
	end

	function session.setRig(nextRig)
		if not live or not cameraRig.isRig(nextRig) or not nextRig.Parent then
			return false
		end

		rig = nextRig
		return true
	end

	function session.step(fov)
		if not live or not rig.Parent then
			return false
		end

		local camera = getCamera()
		if not camera then
			return false
		end

		if not saved[camera] then
			local recovery = require("recovery")
			if camera.CameraType == Enum.CameraType.Scriptable and not recovery.owns(camera) then
				cameraRig.releaseCamera(camera)
			end

			local release, owns = recovery.acquire(camera)
			recovery.captureView(camera)
			saved[camera] = {
				release = release,
				owns = owns,
				CameraType = camera.CameraType,
				CFrame = camera.CFrame,
				Focus = camera.Focus,
				FieldOfView = camera.FieldOfView,
				FieldOfViewMode = camera.FieldOfViewMode,
				CameraSubject = camera.CameraSubject,
			}
		end

		if not saved[camera].owns() then
			return false
		end
		hideControls()
		local cf, renderFov, focus, authoredFov = cameraRig.renderFrame(rig, fov)
		camera.CameraType = Enum.CameraType.Scriptable
		camera.FieldOfViewMode = Enum.FieldOfViewMode.Vertical
		camera.CFrame, camera.Focus = cf, focus
		camera.FieldOfView = renderFov
		local projection = require("fov")
		projection.setViewing(camera, rig, authoredFov)
		if rig:GetAttribute("EclipseOrthographic") == true then
			local view = cameraRig.viewFrame(rig)
			projection.cullBehind(view, (cf.Position - view.Position).Magnitude)
		else
			projection.cullBehind(nil)
		end

		return true
	end

	function session.stop()
		if not live then
			return
		end

		live = false
		require("fov").cullBehind(nil)
		showControls()
		for camera, values in saved do
			require("fov").setViewing(camera, nil)
			if not values.owns() then
				values.release()
				continue
			end
			local restored = pcall(function()
				camera.CFrame, camera.Focus = values.CFrame, values.Focus
				camera.FieldOfViewMode, camera.FieldOfView =
					values.FieldOfViewMode, values.FieldOfView
				camera.CameraSubject, camera.CameraType = values.CameraSubject, values.CameraType
			end)
			require("recovery").releaseView(camera, restored)
			values.release()
			pcall(cameraRig.releaseCamera, camera)
		end

		table.clear(saved)
	end

	return session
end

local cameraFolder = "Eclipse Cameras"
function cameraRig.organize(rig, projectName, scope)
	scope = scope or workspace
	if not cameraRig.isRig(rig) or rig:GetAttribute("EclipseCamera") ~= true then
		return rig
	end

	if rig.Parent and not rig:IsDescendantOf(scope) then
		return rig
	end

	local folder = scope:FindFirstChild(cameraFolder)
	if folder and not folder:IsA("Folder") then
		return rig
	end

	if not folder then
		folder = Instance.new("Folder")
		folder.Name = cameraFolder
		folder.Parent = scope
	end

	local source = rig:FindFirstChild("EclipseCameraSource")
	source = source and source:IsA("ObjectValue") and source.Value
	local linkedName = cameraRig.isRig(source) and source:GetAttribute("EclipseCameraProject")
	projectName = type(projectName) == "string" and projectName:match("%S") and projectName
		or linkedName
		or rig:GetAttribute("EclipseCameraProject")
	if type(projectName) ~= "string" or not projectName:match("%S") then
		projectName = nil
	end

	if not projectName then
		local names = {}
		local saves = rig:FindFirstChild("AnimSaves")
		for _, s in saves and saves:GetChildren() or {} do
			if s:IsA("KeyframeSequence") then
				table.insert(names, s.Name)
			end
		end

		table.sort(names)
		projectName = names[1] or "Eclipse Project"
	end

	local index = rig:GetAttribute("EclipseCameraProject") == projectName
			and rig:GetAttribute("EclipseCameraIndex")
		or nil
	local used = {}
	for _, other in folder:GetChildren() do
		if other ~= rig and other:GetAttribute("EclipseCameraProject") == projectName
			and other:GetAttribute("EclipseCameraInactive") ~= true
		then
			local i = other:GetAttribute("EclipseCameraIndex")
			if i then
				used[i] = true
			end
		end
	end

	if type(index) ~= "number" or index < 1 or index % 1 ~= 0 or used[index] and rig:GetAttribute("EclipseCameraInactive") ~= true
	then
		index = 1
		while used[index] do
			index += 1
		end
	end

	if not rig:GetAttribute("EclipseCameraOriginalName") then
		rig:SetAttribute("EclipseCameraOriginalName", rig.Name)
	end

	rig:SetAttribute("EclipseCameraProject", projectName)
	rig:SetAttribute("EclipseCameraIndex", index)
	rig.Name = (index == 1 and "Camera" or "Camera " .. index) .. " - " .. projectName
	rig.Parent = folder

	return rig
end

function cameraRig.organizeAll(scope)
	scope = scope or workspace
	local names = {}
	if scope == workspace then
		local storage = game:GetService("ServerStorage")
		local root = storage:FindFirstChild("Eclipse Animator Saves")
		local saves = root and root:FindFirstChild("EclipseAnimator_Saves")
			or storage:FindFirstChild("EclipseAnimator_Saves")
		for _, entry in saves and saves:GetDescendants() or {} do
			local id = entry:GetAttribute("RigId")
			local project = entry.Parent and entry.Parent.Parent
			if
				id
				and entry:GetAttribute("EclipseCamera")
				and project
				and project:GetAttribute("EclipseSave")
			then
				if names[id] == nil then
					names[id] = project.Name
				elseif names[id] ~= project.Name then
					names[id] = false
				end
			end
		end
	end

	local count = 0
	for _, rig in scope:GetDescendants() do
		if cameraRig.isRig(rig) and rig:GetAttribute("EclipseCamera") == true then
			local source = rig:FindFirstChild("EclipseCameraSource")
			source = source and source:IsA("ObjectValue") and source.Value
			cameraRig.organize(
				rig,
				names[rig:GetAttribute("EclipseTrackId")]
					or source and names[source:GetAttribute("EclipseTrackId")],
				scope
			)
			count += 1
		end
	end

	return count
end

function cameraRig.nativeCopy(sequence, rig, defaults, budget, inPlace)
	local origin = sequence:GetAttribute("EclipseCameraRoot")
	assert(typeof(origin) == "CFrame", "Export the evaluated camera first")
	local motor = assert(cameraRig.motor(rig, "CamPart"))
	local rest = defaults and defaults[motor]
		or motor:GetAttribute("EclipseRigRestC0")
		or CFrame.identity
	local base = motor.Part0.CFrame * rest
	local copy = if inPlace then sequence else sequence:Clone()
	copy:SetAttribute("EclipseCameraRoot", base)
	copy:SetAttribute("EclipseCameraNativeC1", motor.C1)
	copy:SetAttribute("EclipseCameraExportVersion", 2)
	for _, frame in copy:GetKeyframes() do
		for _, pose in frame:GetDescendants() do
			if pose:IsA("Pose") and pose.Name == "CamPart" then
				pose.CFrame = (base:ToObjectSpace(origin * pose.CFrame) * motor.C1):Orthonormalize()
			end
		end

		if budget then
			budget()
		end
	end

	return copy
end

return cameraRig
