-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local state = require("state")
local ui = require("ui")
local history = require("history")

local editActions = {}

local function getTimeline()
	if not ui.isAnimatorActive() then
		return nil
	end

	local timeline = state.Timeline
	if not timeline or timeline:IsBlenderKeyframeTransformActive() then
		return nil
	end

	local axis = state.Axis
	if
		axis and (axis:IsHoldingAxis() or axis:IsBlenderGrabMode() or axis:IsBlenderRotateMode())
	then
		return nil
	end

	return timeline
end

function editActions.Undo()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	timeline:GetState().Playing = false
	local changed = history.undo()
	if changed then
		state.currentProjectSaved = false
	end

	return changed
end

function editActions.Redo()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	timeline:GetState().Playing = false
	local changed = history.redo()
	if changed then
		state.currentProjectSaved = false
	end

	return changed
end

function editActions.CopyKeys()
	local timeline = getTimeline()
	return timeline ~= nil and timeline:CopySelectedKeyframes()
end

function editActions.PasteKeys()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	timeline:GetState().Playing = false
	local changed = timeline:PasteKeyframes()
	if changed then
		state.currentProjectSaved = false
	end

	return changed
end

function editActions.PasteFlipped()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	timeline:GetState().Playing = false
	local changed = timeline:PasteKeyframesFlipped()
	if changed then
		state.currentProjectSaved = false
	end

	return changed
end

function editActions.ReverseKeys()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	local changed, reason = timeline:ReverseSelectedKeyframes()
	if reason then
		warn("Eclipse: " .. reason)
	end

	return changed
end

function editActions.ReversePaste()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	timeline:GetState().Playing = false
	local changed = timeline:PasteKeyframes(true)
	if changed then
		state.currentProjectSaved = false
	end

	return changed
end

function editActions.SelectAll()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	timeline:SelectAllKeyframes()
	return true
end

function editActions.DeselectAll()
	local timeline = getTimeline()
	if not timeline then
		return false
	end

	timeline:ClearSelectedKeyframes()
	return true
end

return editActions
