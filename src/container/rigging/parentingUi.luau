-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local parentingUi = {}

local font = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Bold)
local parentColor = Color3.fromRGB(97, 255, 197)
local worldColor = Color3.fromRGB(255, 198, 103)

function parentingUi.paint(button, parented)
	button.Text = parented and "P" or "W"
	button.TextColor3 = parented and parentColor or worldColor
	button.BackgroundTransparency = parented and 1 or 0.45
end

function parentingUi.modeButton(parent, name)
	local button = Instance.new("TextButton")
	button.Name = name
	button.Size = UDim2.new(0, 18, 1, 0)
	button.BorderSizePixel = 0
	button.BackgroundColor3 = Color3.fromRGB(51, 0, 77)
	button:SetAttribute("ThemeBg", "TopBtn")
	button.FontFace = font
	button.TextSize = 10
	parentingUi.paint(button, true)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.AspectType = Enum.AspectType.ScaleWithParentSize
	aspect.DominantAxis = Enum.DominantAxis.Height
	aspect.Parent = button
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 2)
	corner.Parent = button
	button.Parent = parent
	return button
end

return parentingUi
