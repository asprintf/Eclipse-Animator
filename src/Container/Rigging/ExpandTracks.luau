local require = require(script:FindFirstAncestor("Container").Require)
local Input = require("UserInputService")
local Expand = {}
local gesture
Input.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		gesture = nil
	end
end)
Input.WindowFocusReleased:Connect(function()
	gesture = nil
end)
local function apply(item)
	if
		not gesture
		or gesture.rig ~= item.rigModule
		or gesture.visited[item]
		or not item.moreButton.Active
		or not item.uiElement.Visible
	then
		return
	end
	gesture.visited[item] = true
	if item.openedState ~= gesture.open then
		item:setOpenState(gesture.open)
	end
end
function Expand.begin(item)
	if not item.moreButton.Active or Input:GetFocusedTextBox() then
		return
	end
	gesture = { rig = item.rigModule, open = not item.openedState, visited = {} }
	apply(item)
end
function Expand.enter(item)
	if not Input:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
		gesture = nil
		return
	end
	apply(item)
end
function Expand.collapse(rig)
	if not rig or rig._rebuilding then
		return
	end
	gesture = nil
	rig._rebuilding = true
	local ok, err = pcall(function()
		for _, item in rig._organizationItems or rig._orderedItems do
			if item:hasExpandableChildren() then
				item:setOpenState(false, true)
			end
		end
	end)
	rig._rebuilding = false
	rig:RefreshSelectionFilter()
	if not ok then
		error(err, 0)
	end
end
return Expand
