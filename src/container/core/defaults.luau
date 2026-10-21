-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local defaults = {
	ProjectName = "Eclipse Project",
	AnimationName = "Animation",
	AnimSavesFolderName = "AnimSaves",
	AlertHeader = "WARNING",
	AlertUnsavedMessage = "Unsaved changes will be lost. Are you sure you want to quit?",
	EasingStyle = "Bezier",
	EasingDirection = "Automatic",
	BezierPoints = { 0.42, 0.0, 0.58, 1.0 },
	HandleType = "AutoClamped",
}

return defaults
