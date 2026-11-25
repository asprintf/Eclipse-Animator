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
local environment = require("environment")
local cameraRig = require("cameraRig")
local green = {}
local refs, connection
local anchor, backdrop, fill, added, removing, turned
local enabled = false
local depth = 44
local hidden = {}
local kept = {}
local subjects = {}

function green.color()
	return Color3.fromHex(preferences.get("GreenScreenColor") or "00FF00")
end

function green.isEnabled()
	return enabled
end

function green.projection(cf, fov, width, height, x, y, w, h)
	local tangent = math.tan(math.rad(fov) / 2)
	local desired = tangent * h / height
	local tileFov = math.clamp(math.deg(2 * math.atan(desired)), 1, 120)
	local scale = math.tan(math.rad(tileFov) / 2) / desired
	local cx = (2 * (x + w / 2) / width - 1) * tangent * width / height
	local cy = (1 - 2 * (y + h / 2) / height) * tangent
	return cf * CFrame.new(0, 0, 0, scale, 0, 0, 0, scale, 0, cx * scale, cy * scale, 1), tileFov
end

function green.attachViewport(target)

	local preview = environment.attach(target, nil, { SubjectsOnly = true })
	local alive = true
	local removed
	local function destroy()
		if not alive then
			return
		end
		alive = false
		if removed then
			removed:Disconnect()
		end
		preview.destroy()
	end
	removed = target.Destroying:Connect(destroy)
	return {
		update = function(cf, fov, rigs)
			if not alive then
				return
			end
			target.BackgroundColor3 = green.color()
			preview.update(cf, fov, rigs)
		end,
		setHideAccessories = preview.setHideAccessories,
		setShowDecals = preview.setShowDecals,
		destroy = destroy,
	}
end

local function hide(item)
	if
		(
			item:IsA("BasePart") and not item:IsA("Terrain")
			or item:IsA("Decal")
			or item:IsA("ParticleEmitter")
			or item:IsA("Beam")
			or item:IsA("Trail")
		) and item.LocalTransparencyModifier == 0
	then
		hidden[item] = true
		item.LocalTransparencyModifier = 1
	end
end

local function restore(item)
	if hidden[item] then
		hidden[item] = nil
		if item.LocalTransparencyModifier == 1 then
			item.LocalTransparencyModifier = 0
		end
	end
end

local function shown(item)
	return kept[item] or item:IsA("Camera") or cameraRig.isRig(item)
end

local function arrived(item)
	local node = item
	while node and node ~= workspace do
		if shown(node) then
			return
		end
		node = node.Parent
	end
	hide(item)
end

local function clear()
	if added then
		added:Disconnect()
		removing:Disconnect()
		turned:Disconnect()
		added, removing, turned = nil, nil, nil
	end
	for item in hidden do
		if item.LocalTransparencyModifier == 1 then
			item.LocalTransparencyModifier = 0
		end
	end
	table.clear(hidden)
	table.clear(kept)
	table.clear(subjects)
	if anchor then
		anchor:Destroy()
		anchor, backdrop, fill = nil, nil, nil
	end
end

local function open(camera, rigs)
	for index, root in rigs do
		subjects[index] = root
		kept[root] = true
	end
	anchor = Instance.new("Part")
	anchor.Name = "EclipseGreenScreen"
	anchor.Size = Vector3.one
	anchor.Anchored = true
	anchor.Locked = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Archivable = false
	anchor:SetAttribute("EclipseTransient", true)
	backdrop = Instance.new("BillboardGui")
	backdrop.Name = "Chroma"
	backdrop.Adornee = anchor
	backdrop.AlwaysOnTop = false
	backdrop.LightInfluence = 0
	backdrop.Brightness = 1
	backdrop.Active = false
	backdrop.ResetOnSpawn = false
	backdrop.Parent = anchor
	fill = Instance.new("Frame")
	fill.Name = "Color"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BorderSizePixel = 0
	fill.BackgroundColor3 = green.color()
	fill.Parent = backdrop
	anchor.CFrame = camera.CFrame * CFrame.new(0, 0, -depth)
	anchor.Parent = camera
	turned = camera:GetPropertyChangedSignal("CFrame"):Connect(function()
		anchor.CFrame = camera.CFrame * CFrame.new(0, 0, -depth)
	end)
	local stack = { workspace }
	while #stack > 0 do
		for _, child in table.remove(stack):GetChildren() do
			if not shown(child) then
				hide(child)
				table.insert(stack, child)
			end
		end
	end
	added = workspace.DescendantAdded:Connect(arrived)
	removing = workspace.DescendantRemoving:Connect(restore)
end

local function changed(rigs)
	if #rigs ~= #subjects then
		return true
	end
	for index, root in rigs do
		if subjects[index] ~= root then
			return true
		end
	end
	return false
end

local function update()
	local active = refs
		and refs.ScreenGui.Parent
		and refs.ScreenGui.Enabled
		and (
			refs.Active()
			or refs.State.PresentationHidden
			or refs.State.CameraPreview and refs.State.CameraPreview.isFull()
		)
	local camera = workspace.CurrentCamera
	if not enabled or not active or not camera then
		clear()
		return
	end
	local rigs = refs.State.getAllRigs()
	if anchor and (anchor.Parent ~= camera or changed(rigs)) then
		clear()
	end
	if not anchor then
		open(camera, rigs)
	end
	local cf = camera.CFrame
	local far = 32
	for _, root in subjects do
		local center, size
		if root:IsA("Model") then
			center, size = root:GetBoundingBox()
		elseif root:IsA("BasePart") then
			center, size = root.CFrame, root.Size
		end
		if center then
			far = math.max(far, (center.Position - cf.Position).Magnitude + size.Magnitude)
		end
	end
	local view = camera.ViewportSize
	depth = far + 12
	anchor.CFrame = cf * CFrame.new(0, 0, -depth)
	backdrop.Size = UDim2.fromOffset(math.ceil(view.X) * 3, math.ceil(view.Y) * 3)
	fill.BackgroundColor3 = green.color()
end

function green.set(value)
	enabled = value == true
	update()
	if refs and refs.State.CameraPreview then
		refs.State.CameraPreview.refresh()
	end
end

function green.toggle()
	green.set(not enabled)
end

function green.destroy()
	enabled = false
	if connection then
		connection:Disconnect()
		connection = nil
	end
	clear()
	refs = nil
end

function green.init(options)
	green.destroy()
	refs = options
	options.State.GreenScreen = green
	connection = frameProbeConnect("greenScreen:132", game:GetService("RunService").RenderStepped, update)
	options.ScreenGui.Destroying:Once(green.destroy)
	options.Plugin.Unloading:Once(green.destroy)
end

return green
