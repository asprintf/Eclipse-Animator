-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local state = {}
state.PresentationHidden = false

state.currentRig = nil :: Instance?
state.extraRigs = {} :: { Instance }
state.activeObjectMotors = {} :: { [Instance]: boolean }
state.currentAnimations = {} :: { [Instance]: any }
state.animButtons = {} :: { Instance }
state.lastCFrames = {} :: { [Instance]: CFrame }

state.GizmoMode = "Position" :: string
state.manipulationStartC0 = nil :: CFrame?
state.manipulationMotor = nil :: Instance?
state.manipulationMotors = nil :: any
state.ignoreSelectionChanged = false
state.currentProjectSaved = false
state.currentProjectSave = nil :: Instance?
state.currentProjectSequence = nil :: Instance?
state.exportSequences = {} :: { [Instance]: KeyframeSequence }

state.currentPlayButton = nil :: Instance?
state.currentPlayingTrack = nil :: any
state.currentPlayingRig = nil :: Instance?

state.PreviewWorldModel = nil :: Instance?
state.PreviewCamera = nil :: Instance?

state.mouseDownTime = 0
state.mouseDownAxisPart = nil :: Instance?
state.mouseDownSelectedBone = nil :: Instance?
state.mouseDownMousePos = nil :: Vector2?
state.pendingScoreHoldConnection = nil :: RBXScriptConnection?
state.scoreDragStarted = false

state.UIHelpers = nil :: any
state.Timeline = nil :: any
state.Rig = nil :: any
state.Axis = nil :: any
state.OnionSkin = nil :: any
state.mouse = nil :: any

local function getRig(): Instance?
	return state.currentRig
end

local function getAllRigs(): { Instance }
	local rigs = {}
	if state.currentRig then
		table.insert(rigs, state.currentRig)
	end

	for _, rig in ipairs(state.extraRigs) do
		if rig and rig.Parent and rig ~= state.currentRig then
			table.insert(rigs, rig)
		end
	end

	return rigs
end

function state.isCameraTimelineShown(): boolean
	return state.CameraPoseMode == true and state.CameraAnimatorVisible == true and not state.HUDHidden
end

function state.isTimelineSuppressed(): boolean
	return state.PresentationHidden == true and not state.isCameraTimelineShown()
end

function state.getProjectRigs(): { Instance }
	local rigs = {}
	if state.currentRig then
		table.insert(rigs, state.currentRig)
	end

	for _, rig in state.extraRigs do
		if rig and not table.find(rigs, rig) then
			table.insert(rigs, rig)
		end
	end

	return rigs
end

state.getRig = getRig
state.getAllRigs = getAllRigs

return state
