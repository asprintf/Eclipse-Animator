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
local green = {}
local refs, gui, viewport, scene, connection
local enabled = false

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

local function clear()
	if scene then
		scene.destroy()
		scene = nil
	end
	if gui then
		gui:Destroy()
		gui, viewport = nil, nil
	end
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
	if not gui then
		gui = Instance.new("ScreenGui")
		gui.Name = "EclipseGreenScreen"
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		gui.DisplayOrder = refs.ScreenGui.DisplayOrder - 1
		gui:SetAttribute("EclipseOwnedUI", true)
		gui.Parent = refs.ScreenGui.Parent
		viewport = Instance.new("ViewportFrame")
		viewport.Name = "Subjects"
		viewport.AnchorPoint = Vector2.new(0.5, 0.5)
		viewport.Position = UDim2.fromScale(0.5, 0.5)
		viewport.Size = UDim2.fromScale(1, 1)
		viewport.BorderSizePixel = 0
		viewport.Active = false
		viewport.Interactable = false
		viewport.Parent = gui
		scene = green.attachViewport(viewport)
	end
	viewport.BackgroundColor3 = green.color()
	scene.update(camera.CFrame, camera.FieldOfView, refs.State.getAllRigs())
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
