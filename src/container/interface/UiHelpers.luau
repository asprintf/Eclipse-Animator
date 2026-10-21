-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local theme = require("theme")

local UiHelpers = {}
UiHelpers.__index = UiHelpers

function UiHelpers.new(refs)
	local self = setmetatable({}, UiHelpers)

	self.caches = {
		rigListItemList = {},
	}
	self.refs = refs
	self.connections = {}
	self.draggableWindow = require("sizeableWindows")
	self.coloredButton = theme.get("Sel", Color3.fromRGB(104, 10, 255))
	theme.onChanged(function()
		self.coloredButton = theme.get("Sel", Color3.fromRGB(104, 10, 255))
	end)

	self.hoverDialog = require("HoverDialog").initialize(
		self.refs.PluginGui.Hover,
		require("userInputService").mouse(self.refs.mouse)
	)
	self.zoom = require("Zoom")

	return self
end

function UiHelpers.SanitizeName(str)
	return (tostring(str or ""):gsub("%s+", ""))
end

function UiHelpers:spitData(values)
	local output = ""

	for i, v in values do
		if i ~= 1 then
			output = output .. "\n"
		end

		if v == "_DIV_" then
			output = output .. "----"
			continue
		end

		output = output .. `<i>{v[1]}:  </i><b>{tostring(v[2])}</b>`
	end

	return output
end

function UiHelpers:retrieveIdlePropertiesComparedOthers(element, comparisons)
	local neededProperteies = {}

	for _, comp in comparisons do
		for index, _ in comp do
			neededProperteies[index] = true
		end
	end

	local propertyOutput = {}

	for i, _ in neededProperteies do
		propertyOutput[i] = element[i]
	end

	return propertyOutput
end

function UiHelpers:applyProperties(element, propertyList)
	for i, v in propertyList do
		if typeof(v) == "function" then
			element[i] = v(element)
		else
			element[i] = v
		end
	end
end

function UiHelpers:bindToUIStates(element: GuiObject, guiStateProperties)
	guiStateProperties["Idle"] =
		self:retrieveIdlePropertiesComparedOthers(element, guiStateProperties)

	local connection = element:GetPropertyChangedSignal("GuiState"):Connect(function()
		local propList = guiStateProperties[element.GuiState.Name]
		if not propList then
			return
		end

		self:applyProperties(element, propList)
	end)
	self.connections[connection] = true

	element.Destroying:Once(function()
		connection:Disconnect()
		self.connections[connection] = nil
	end)
end

local function setButtonState(self, button, selected)
	if selected then
		button.BackgroundTransparency = 0.15
		button.BackgroundColor3 = self.coloredButton
	else
		button.BackgroundTransparency = 1
		button.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	end
end

function UiHelpers:SetSelected(button, idName, selected)
	if not button then
		return
	end

	if selected == nil then
		selected = true
	end

	self.caches[idName] = self.caches[idName] or {}

	local previous = self.caches[idName]["selected"]
	local target = button or previous

	if previous ~= target and previous then
		setButtonState(self, previous, false)
	end

	setButtonState(self, target, selected)

	if selected then
		self.caches[idName]["selected"] = target
	end
end

function UiHelpers:Destroy()
	for connection in pairs(self.connections) do
		connection:Disconnect()
	end

	self.connections = {}
end

return UiHelpers
