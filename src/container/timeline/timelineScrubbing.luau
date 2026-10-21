-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local userInputService = require("userInputService")
local runService = game:GetService("RunService")

local state = require("rawState")
local timelineState = state.Timeline
local timelineConfig = state.Config
local playheadDrag = state.PlayheadDrag
local keyframeDrag = state.KeyframeDrag
local selectionState = state.Selection
local keyframeDefaultColor = state.Colors.KEYFRAME_DEFAULT_COLOR
local keyframeHoverColor = state.Colors.KEYFRAME_HOVER_COLOR
local keyframeSelectedColor = state.Colors.KEYFRAME_SELECTED_COLOR
local loopActiveColor = state.Colors.LOOP_ACTIVE_COLOR
local loopInactiveColor = state.Colors.LOOP_INACTIVE_COLOR

return function(Timeline)
	function Timeline:TimeToFrame(t)
		return math.floor(t * timelineState.FPS + 0.5)
	end

	function Timeline:FrameToTime(frame)
		return frame / timelineState.FPS
	end

	function Timeline:PixelToTime(pixelX)
		local width = self:GetVisibleTimelineWidth()

		if width <= 0 then
			return 0
		end

		local alpha = math.clamp(pixelX / width, 0, 1)
		return alpha * timelineConfig.Length
	end

	function Timeline:PixelToFrame(pixelX)
		local t = self:PixelToTime(pixelX)
		return self:TimeToFrame(t)
	end

	function Timeline:GetTimelineWidth()
		return math.max(0, math.floor(timelineConfig.Length * timelineConfig.PixelsPerSecond))
	end

	function Timeline:GetMajorTickStep(pixelsPerFrame)
		pixelsPerFrame = pixelsPerFrame
			or self:GetVisibleTimelineWidth() / math.max(1, self:GetMaxFrame())
		local wantedSpacing = 45

		local rawStep = wantedSpacing / math.max(1e-6, pixelsPerFrame)

		local steps = { 1, 2, 5, 10, 15, 30, 60, 120, 300 }

		for _, step in ipairs(steps) do
			if step >= rawStep then
				return step
			end
		end

		return math.ceil(rawStep / 300) * 300
	end

	function Timeline:GetMaxFrame()
		return self:TimeToFrame(timelineConfig.Length)
	end

	function Timeline:VisibleXToFrame(x)
		return self:TimeToFrame(self:VisibleXToTime(x))
	end

	function Timeline:VisibleXToTime(x)
		local width = self:GetVisibleTimelineWidth()
		if width <= 0 then
			return 0
		end

		local alpha = math.clamp(x / width, 0, 1)
		return alpha * timelineConfig.Length
	end

	function Timeline:FrameToVisibleX(frame)
		frame = math.max(0, math.floor(frame + 0.5))
		local maxFrame = self:GetMaxFrame()
		local width = self:GetVisibleTimelineWidth()

		if maxFrame <= 0 then
			return 0
		end

		return math.floor((frame / maxFrame) * width + 0.5)
	end
end
