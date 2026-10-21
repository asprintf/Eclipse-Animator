-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local defaults = require("config").Defaults
local windowFx = require("windowFx")

local alert = {}
local alertFrame, animatorFrame, headerLabel, descriptionLabel
local closing = false

function alert.setRefs(refs)
	alertFrame, animatorFrame = refs.alertFrame, refs.animatorFrame
	headerLabel, descriptionLabel = refs.headerLabel, refs.descriptionLabel
end

local function enableButtons(enabled)
	for _, button in alertFrame.Buttons:GetChildren() do
		if button:IsA("GuiButton") then
			button.Interactable = enabled
		end
	end
end

function alert.showReturnWarning()
	if not alertFrame or not animatorFrame or not headerLabel or not descriptionLabel then
		return
	end

	closing = false
	enableButtons(true)
	headerLabel.Text = defaults.AlertHeader
	descriptionLabel.Text = defaults.AlertUnsavedMessage
	alertFrame.Visible = true
	animatorFrame.Visible = false
	windowFx.pop(alertFrame)
end

function alert.hideReturnWarning(done)
	if closing then
		return
	end

	if not alertFrame or not alertFrame.Visible then
		if done then
			done()
		end

		return
	end

	closing = true
	enableButtons(false)
	windowFx.shrink(alertFrame, function()
		alertFrame.Visible = false
		closing = false
		enableButtons(true)
		if done then
			done()
		end
	end)
end

return alert
