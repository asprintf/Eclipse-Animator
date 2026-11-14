-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)

local state = require("state")
local tracks = require("properties")
local handles = {}
local refs, connection, folder
local markers = {}

function handles.clear()
	if folder then
		folder:Destroy()
		folder = nil
	end

	table.clear(markers)
end

function handles.available()
	return refs
		and refs.Active()
		and refs.ScreenGui.Enabled
		and refs.AnimatorFrame.Visible
		and not state.PresentationHidden
		and not (state.Timeline and state.Timeline:GetState().Playing)
end

function handles.step()
	if not handles.available() then
		handles.clear()
		return
	end

	local camera = workspace.CurrentCamera
	if not camera then
		handles.clear()
		return
	end

	local wanted = {}
	for _, rig in state.getAllRigs() do
		if rig:IsA("Attachment") and not rig:IsA("Bone") and rig:IsDescendantOf(workspace) then
			wanted[rig] = true
		end
	end

	for rig, marker in markers do
		if not wanted[rig] then
			marker.part:Destroy()
			markers[rig] = nil
		end
	end

	if not next(wanted) then
		handles.clear()
		return
	end

	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "EclipseAttachmentHandles"
		folder.Archivable = false
		require("recovery").mark(folder)
	end

	folder.Parent = camera
	local unit = 2
		* math.tan(math.rad(camera.FieldOfView) * 0.5)
		/ math.max(1, camera.ViewportSize.Y)
	for rig in wanted do
		local marker = markers[rig]
		if not marker then
			local part = Instance.new("Part")
			part.Name = "AttachmentCircle"
			part.Anchored = true
			part.Transparency = 1
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			part.Archivable = false
			part.Size = Vector3.one
			part.Parent = folder
			local circle = Instance.new("SphereHandleAdornment")
			circle.Name = "Circle"
			circle.Adornee = part
			circle.AlwaysOnTop = true
			circle.ZIndex = 4
			circle.Transparency = 0.15
			circle.Color3 = Color3.fromRGB(85, 230, 155)
			circle.Parent = part
			marker = { part = part, circle = circle }
			markers[rig] = marker
		end

		marker.part.CFrame = rig.WorldCFrame
		local depth = -camera.CFrame:PointToObjectSpace(rig.WorldPosition).Z
		marker.circle.Radius = math.max(0.005, depth * unit * 5)
		marker.circle.Visible = depth > 0
	end
end

function handles.hit(camera, mouse)
	if not handles.available() then
		return nil
	end

	local closest, gap = nil, 9
	for rig, marker in markers do
		if rig.Parent and marker.circle.Visible then
			local p, visible = camera:WorldToViewportPoint(rig.WorldPosition)
			local distance = (Vector2.new(p.X, p.Y) - mouse).Magnitude
			if visible and distance < gap then
				closest, gap = rig, distance
			end
		end
	end

	return closest
end

function handles.select(camera, mouse, extend)
	local rig = handles.hit(camera, mouse)
	if not rig then
		return false
	end

	local item = state.Rig:PropertyItem(rig, "CFrame")
	if not item then
		return false
	end

	if extend then
		state.Rig:ToggleItemSelection(item)
	else
		state.Rig:SetSingleItemSelection(item)
	end

	return true
end

function handles.destroy()
	if connection then
		connection:Disconnect()
		connection = nil
	end

	handles.clear()
end

function handles.init(options)
	handles.destroy()
	refs = options
	connection = frameProbeConnect("markerHandles:154", game:GetService("RunService").RenderStepped, handles.step)
	options.Plugin.Unloading:Once(handles.destroy)
	options.ScreenGui.Destroying:Once(handles.destroy)
end

return handles
