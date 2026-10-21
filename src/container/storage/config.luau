-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local keybinds = require("bindings")
local ui = require("uiConfig")
local behavior = require("behavior")
local assets = require("assetIds")
local defaults = require("defaults")
local easingStyles = require("easingStyles")

return {
	Keybinds = keybinds,
	UI = ui,
	Behavior = behavior,
	Assets = assets,
	Defaults = defaults,
	EasingStyles = easingStyles,
}
