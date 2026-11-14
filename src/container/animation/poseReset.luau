-- riftkuro
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end

local require = require(script:FindFirstAncestor("container").requireModule)

local pose = require("rigPose")
local run = game:GetService("RunService")
local reset = {}

function reset.refresh(button, selection, state)
	local rig, multiple = pose.resolve(selection:Get(), state.Rig and state.Rig._selectedItems)
	local enabled = rig ~= nil and rig.Parent ~= nil and not multiple
	button.Interactable = enabled
	local text = button:FindFirstChildOfClass("TextLabel")
	if text then
		text.TextTransparency = enabled and 0 or 0.55
	end

	button:SetAttribute("Ready", enabled)
	return enabled
end

function reset.attach(button, selection, state, gui)
	local frame = button.Parent
	local connections = {}
	local elapsed = 0
	local active = true

	local function detach()
		active = false
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
	end

	local function attached()
		if active and (button.Parent ~= frame or not frame:IsDescendantOf(gui)) then
			detach()
		end
		return active
	end

	local function refresh()
		if attached() then
			reset.refresh(button, selection, state)
		end
	end

	table.insert(connections, selection.SelectionChanged:Connect(refresh))
	table.insert(connections, gui:GetPropertyChangedSignal("Enabled"):Connect(refresh))

	table.insert(
		connections,
		frameProbeConnect("poseReset:35", run.Heartbeat, function(dt)
			elapsed += dt
			if elapsed >= 0.15 then
				elapsed = 0
				if attached() and gui.Enabled then
					reset.refresh(button, selection, state)
				end
			end
		end)
	)
	table.insert(connections, button.Destroying:Connect(detach))
	refresh()
	return detach
end

return reset
