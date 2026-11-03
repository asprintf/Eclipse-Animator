-- riftkuro & seven (from the VFX plugin Arc)
local style = {}

style.family = "rbxasset://fonts/families/RobotoMono.json"
style.bodyFont = Font.new(style.family, Enum.FontWeight.Bold)
style.boldFont = Font.new(style.family, Enum.FontWeight.Bold)
style.lightFont = Font.new(style.family, Enum.FontWeight.Regular)
style.measureFont = Enum.Font.RobotoMono
style.keptFamilies = { "Inconsolata", "RobotoMono", "SourceCodePro", "Ubuntu", "rbxassetid" }
style.radius = {
	window = UDim.new(0, 0),
	header = UDim.new(0, 3),
	panel = UDim.new(0, 3),
	button = UDim.new(0, 3),
	input = UDim.new(0, 3),
	well = UDim.new(0, 3),
	label = UDim.new(0, 3),
	separator = UDim.new(0, 8),
	icon = UDim.new(1, 0),
}
style.windowStroke = 2
style.buttonStroke = 1.5
style.inputStroke = 1
style.windowRotation = 90
style.panelRotation = -90
style.wellTransparency = 0.25
style.imageTransparency = 0.35
style.halftone = {
	window = { image = "rbxassetid://102931515444473", color = Color3.fromRGB(0, 0, 0), transparency = 0.75 },
	panel = { image = "rbxassetid://136119639819015", color = Color3.fromRGB(60, 60, 66), transparency = 0.8, ratio = 205 / 243 },
	tile = { image = "rbxassetid://133977531594555", color = Color3.fromRGB(60, 60, 66), transparency = 0.8 },
}
style.halftoneName = "ArcHalfTone"
style.styledAttribute = "ArcStyled"
style.skipAttribute = "ArcStyleSkip"
style.solidAttribute = "ArcStyleSolid"

return style
