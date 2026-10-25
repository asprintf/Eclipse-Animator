-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local r6Controls = require("r6Controls")
local limbIk = require("limbIk")

local limbControls = {}
local proxies = setmetatable({}, { __mode = "k" })
local proxyChains = setmetatable({}, { __mode = "k" })
local root = {
	CFrame = CFrame.identity,
	Name = "IK",
	IsA = function(_, class)
		return class == "BasePart"
	end,
}
local colorValue = Color3.fromRGB(145, 90, 255)
local poleColor = Color3.fromRGB(255, 170, 60)
local diameter = 22
local hitRadius = diameter * 0.5 + 4
local maxRadius = 0.3

local function makeMarker(folder, chain, kind)
	local part = Instance.new("Part")
	part.Name = chain.owner.Part1.Name .. "_IK_" .. kind
	part.Size = Vector3.one * 0.2
	part.Shape = Enum.PartType.Ball
	part.Anchored, part.Locked = true, true
	part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
	part.CastShadow = false
	part.Transparency = 1
	part:SetAttribute("SourcePartName", chain.owner.Part1.Name)
	part:SetAttribute("EclipseLimbControl", kind)
	local color = kind == "roll" and Color3.fromRGB(98, 218, 168)
		or chain.kind == "R15" and kind == "root" and Color3.fromRGB(100, 190, 255)
		or kind == "pole" and poleColor
		or colorValue
	part:SetAttribute("MarkerColor", color)
	local owner = Instance.new("ObjectValue")
	owner.Name, owner.Value, owner.Parent =
		"EclipseLimbOwner", r6Controls.ownerInstance(chain.owner), part
	local rectangular = chain.kind == "R6" and chain.limb == "Leg" and kind == "pole"
	local handle = Instance.new(rectangular and "BoxHandleAdornment" or "SphereHandleAdornment")
	handle.Name = "Handle"
	handle.Adornee = part
	handle.AlwaysOnTop = true
	handle.ZIndex = 1
	if rectangular then
		handle.Size = Vector3.new(0.16, 0.12, 0.36)
	else
		handle.Radius = 0.1
	end

	handle.Color3 = color
	handle.Transparency = 0.3
	handle.Visible = false
	handle.Parent = part
	if kind == "pole" then
		local link = Instance.new("LineHandleAdornment")
		link.Name = "Link"
		link.Adornee = part
		link.AlwaysOnTop = true
		link.ZIndex = 0
		link.Thickness = 1.5
		link.Color3 = color
		link.Transparency = 0.45
		link.Visible = false
		link.Parent = part
	end

	part.Parent = folder
	return part
end

function limbControls.create(rig, folder)
	local entry = limbIk.getRig(rig)
	if not entry then
		return
	end

	for _, chain in entry.chains do
		if chain.kind == "Torso" then
			makeMarker(folder, chain, "spine")
			makeMarker(folder, chain, "upper")
		elseif chain.kind == "R15" then
			makeMarker(folder, chain, "target")
			makeMarker(folder, chain, "pole")
			makeMarker(folder, chain, "root")
			if chain.limb == "Leg" then
				makeMarker(folder, chain, "roll")
			end
		else
			makeMarker(folder, chain, "target")
			makeMarker(folder, chain, chain.kind == "R15" and "pole" or "root")
			if chain.kind == "R6" and chain.limb == "Leg" then
				makeMarker(folder, chain, "pole")
			end
		end
	end
end

function limbControls.update(rig, folder, camera)
	local entry = limbIk.getRig(rig)
	if not entry then
		return
	end

	local states = {}
	for _, part in folder:GetChildren() do
		local kind = part:GetAttribute("EclipseLimbControl")
		local reference = kind and part:FindFirstChild("EclipseLimbOwner")
		local chain = reference and entry.owners[r6Controls.resolveOwner(reference.Value)]
		if not chain then
			continue
		end

		local state = states[chain]
		if state == nil then
			state = limbIk.state(chain) or false
			states[chain] = state
		end

		if state == false then
			state = nil
		end

		local handle = part:FindFirstChild("Handle")
		local control = state and limbIk.controlMotor(chain, kind)
		local visible = state ~= nil
			and limbIk.isEnabled(chain.owner, state.time)
			and not folder:GetAttribute("EclipsePlaybackHidden")
			and not chain.owner:GetAttribute("EclipseDisabled")
			and not (control and control:GetAttribute("EclipseDisabled"))
			and not (
				chain.kind == "R6"
				and kind == "pole"
				and require("preferences").get("R6IKLegPole") == false
			)
		part.CanQuery = visible
		if handle then
			handle.Visible = visible
		end

		local link = part:FindFirstChild("Link")
		if link then
			link.Visible = visible
		end

		if visible then
			part.CFrame = limbIk.controlFrame(chain, kind, state)
			local depth = math.max(1, camera.CFrame:PointToObjectSpace(part.Position).Z * -1)
			local radius = math.max(
				0.01,
				depth
					* math.tan(math.rad(camera.FieldOfView * 0.5))
					* diameter
					/ math.max(camera.ViewportSize.Y, 1)
			)
			radius = math.min(radius, maxRadius)
			part.Size = Vector3.one * radius * 2.4
			if handle then
				if handle:IsA("BoxHandleAdornment") then
					part.Shape = Enum.PartType.Block
					part.Size = Vector3.new(radius * 1.6, radius * 1.2, radius * 3.6)
					handle.Size = part.Size
				else
					handle.Radius = radius
				end
			end

			if link then
				link.Thickness = 1.5
				local _, knee = limbIk.geometry(chain)
				local offset = part.CFrame:PointToObjectSpace(knee)
				link.Visible = offset.Magnitude > 1e-3
				if link.Visible then
					link.CFrame = CFrame.lookAt(Vector3.zero, offset)
					link.Length = offset.Magnitude
				end
			end
		end
	end
end

function limbControls.hitTest(camera, mouse, folders)
	local nearest, best = nil, math.huge
	for _, folder in folders do
		for _, part in folder:GetChildren() do
			if not part:GetAttribute("EclipseLimbControl") then
				continue
			end

			local handle = part:FindFirstChild("Handle")
			if not handle or not handle.Visible then
				continue
			end

			local point, visible = camera:WorldToViewportPoint(part.Position)
			if not visible then
				continue
			end

			local distance = (Vector2.new(point.X, point.Y) - mouse).Magnitude
			if distance <= hitRadius and distance < best then
				nearest, best = part, distance
			end
		end
	end

	return nearest
end

function limbControls.getMotor(rig, bone, motor)
	local reference = bone and bone:FindFirstChild("EclipseLimbOwner")
	local r6Control = typeof(motor) == "table" and motor.IsEclipseR6Control
	local chain = limbIk.chain(
		rig,
		r6Control and motor.Owner or reference and r6Controls.resolveOwner(reference.Value) or motor
	)
	local upperFk = false
	if not chain and motor then
		local driven = limbIk.drivingChain(motor, require("rawState").Timeline.CurrentTime)
		if driven and driven.kind == "R15" and driven.motors[1] == motor then
			chain, upperFk = driven, true
		end
	end

	local state = chain and limbIk.state(chain)
	if not state or not limbIk.isEnabled(chain.owner, state.time) then
		return nil
	end

	local kind = upperFk and "upperFK"
		or r6Control and motor:GetAttribute("EclipseR6Control")
		or bone:GetAttribute("EclipseLimbControl")
		or "target"
	if chain.kind == "Torso" and kind == "target" then
		kind = "fk"
	end

	local proxy = proxies[bone]
	if proxy and proxyChains[proxy] == chain and proxy.ControlKind == kind then
		return proxy
	end

	proxy = setmetatable({}, {
		__index = function(_, key)
			if key == "ControlKind" then
				return kind
			elseif key == "C0" then
				local state = limbIk.state(chain)
				return state and limbIk.controlFrame(chain, kind, state) or bone.CFrame
			elseif key == "C1" then
				return CFrame.identity
			elseif key == "Part0" then
				return root
			elseif key == "Part1" then
				return bone
			elseif key == "RealPart0" then
				return nil
			elseif key == "Parent" then
				return chain.owner.Parent
			elseif key == "Name" then
				return bone.Name
			elseif key == "IsTranslationOnly" then
				return kind == "root" or kind == "pole"
			elseif key == "Enabled" or key == "IsEclipseIKHandle" then
				return true
			elseif key == "IsA" then
				return function(_, class)
					return class == "Motor6D"
				end
			elseif key == "GetAttribute" then
				return function(_, attr)
					return chain.owner:GetAttribute(attr)
				end
			elseif key == "SetAttribute" then
				return function(_, attr, value)
					chain.owner:SetAttribute(attr, value)
				end
			elseif key == "GetFullName" then
				return function()
					return bone:GetFullName()
				end
			end
		end,
		__newindex = function(_, key, value)
			if key == "C0" then
				limbIk.setDisplayControl(chain, kind, value)
			end
		end,
	})
	proxies[bone] = proxy
	proxyChains[proxy] = chain
	return proxy
end

function limbControls.captureEdit(proxy)
	local chain = proxyChains[proxy]
	if not chain or chain.kind ~= "Torso" or proxy.ControlKind == "fk" then
		return nil
	end

	local state = limbIk.state(chain)
	return state and { chain = chain, kind = proxy.ControlKind, root = state.root, target = state.target }
end

function limbControls.applyEdit(edit, value)
	limbIk.setDisplayControl(edit.chain, edit.kind, value, edit)
end

return limbControls
