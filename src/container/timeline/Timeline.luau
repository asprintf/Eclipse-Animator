-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local state = require("rawState")

local Timeline = {}
Timeline.__index = Timeline

require("graphPhysics")(Timeline)
require("timelineScrubbing")(Timeline)
require("timelinePlayhead")(Timeline)
require("keyframeBaking")(Timeline)
require("timelineSelection")(Timeline)
require("cameraKeyframing")(Timeline)
require("propertyKeyframes")(Timeline)
require("graphDragging")(Timeline)
require("keyframeClipboard")(Timeline)
require("parentingKeyframes")(Timeline)
require("ikKeyframing")(Timeline)
require("timelineKeyframes")(Timeline)
require("motionPathKeyframes")(Timeline)
require("cameraGraph")(Timeline)
require("graphInput")(Timeline)
require("eventPlaybackInput")(Timeline)

require("selectionMenu")(Timeline)

require("graphExtras")(Timeline)

return Timeline
