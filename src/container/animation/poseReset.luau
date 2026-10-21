-- riftkuro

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

function reset.attach(frame, selection, state, gui)
	local connections = {}
	local elapsed = 0

	local function refresh()
		reset.refresh(frame.ResetPose, selection, state)
	end

	table.insert(connections, selection.SelectionChanged:Connect(refresh))
	table.insert(connections, gui:GetPropertyChangedSignal("Enabled"):Connect(refresh))

	table.insert(
		connections,
		run.Heartbeat:Connect(function(dt)
			elapsed += dt
			if gui.Enabled and elapsed >= 0.15 then
				elapsed = 0
				refresh()
			end
		end)
	)
	frame.Destroying:Once(function()
		for _, connection in connections do
			connection:Disconnect()
		end
	end)
	refresh()
end

return reset
