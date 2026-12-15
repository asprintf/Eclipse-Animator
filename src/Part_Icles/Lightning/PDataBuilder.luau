--[[ 
    Explicit permission was granted to Eclipse Animator to use this emitter. The license remains intact for any other usage outside of Eclipse Animator. 
    Proof is here: https://postimg.cc/DWNMJYsh
    
    an absolute massive thank you to qwinkle for allowing this, best emitter of all time
]]

--[[
    Qwinkle's Part-Icles runtime, by Qwinkle (QwinkleTee).
    Copyright (C) 2026 Qwinkle. All rights reserved.
    Use is governed by the LICENSE script in this module: free in your own experiences,
    no redistribution, resale or repackaging; monetized experiences credit Qwinkle's Part-Icles.
]]

local GraphMod = require(script.Parent.Parent.Graph)
local RangeMod = require(script.Parent.Parent.Range)
local AxisLinksMod = require(script.Parent.Parent.AxisLinks)
local Constants = require(script.Parent.Parent.PartConstants)
local TurbulenceMod = require(script.Parent.Parent.Turbulence)
local EndpointsMod = require(script.Parent.Endpoints)

local DirectionVectors = Constants.DirectionVectors

local PDataBuilder = {}

function PDataBuilder.liveGraph(seq)
	if not seq then return nil end
	if GraphMod.IsStatic(seq) and GraphMod.GetStaticValue(seq, 0) == 0 then return nil end
	return seq
end

function PDataBuilder.liveColor(seq)
	if not seq or typeof(seq) ~= "ColorSequence" then return nil end
	local kp = seq.Keypoints
	if #kp <= 1 then
		local c = kp[1] and kp[1].Value
		if not c or (c.R > 0.999 and c.G > 0.999 and c.B > 0.999) then return nil end
	end
	return seq
end

function PDataBuilder.liveProfile(seq)
	if not seq or typeof(seq) ~= "NumberSequence" then return nil end
	if GraphMod.IsStatic(seq) and GraphMod.GetStaticValue(seq, 0) == 1 then return nil end
	return seq
end

function PDataBuilder.curveAt(pData, t)
	local graphs, seeds = pData.Graphs, pData.Seeds
	local x = graphs.CurveX and GraphMod.QueryPointsWithTime(t, graphs.CurveX, seeds.CurveX) or 0
	local y = graphs.CurveY and GraphMod.QueryPointsWithTime(t, graphs.CurveY, seeds.CurveY) or 0
	local angle = pData._curveAngle
	if angle ~= 0 then
		local cos, sin = math.cos(angle), math.sin(angle)
		x, y = x * cos - y * sin, x * sin + y * cos
	end
	return x, y
end

function PDataBuilder.applyCurve(pData, data, localAxis, turn)
	local curveX = PDataBuilder.liveGraph(data.CurveX)
	local curveY = PDataBuilder.liveGraph(data.CurveY)
	pData.Graphs.CurveX = curveX
	pData.Graphs.CurveY = curveY
	pData.Seeds.CurveX = GraphMod.GenerateSeed(curveX)
	pData.Seeds.CurveY = GraphMod.GenerateSeed(curveY)
	pData._curveAngle = math.rad(RangeMod.RandomValueFromRange(data.CurveAngle))
	local screws = RangeMod.RandomValueFromRange(data.Screws)
	local screwRadius = RangeMod.RandomValueFromRange(data.ScrewRadius)
	pData._screwTurns = (screws ~= 0 and screwRadius ~= 0) and screws * math.pi * 2 or nil
	pData._screwRadius = screwRadius
	pData._curveWorld = data.CurveSpace == "World"
	local up = math.abs(localAxis.Y) > 0.99 and Vector3.new(0, 0, -1) or Vector3.yAxis
	pData._curveDirLocal = turn and turn:VectorToWorldSpace(localAxis) or localAxis
	pData._curveUpLocal = turn and turn:VectorToWorldSpace(up) or up
	pData._curveAt = (curveX or curveY) and PDataBuilder.curveAt or nil
end

function PDataBuilder.growthAt(pData, life)
	local graphs, seeds = pData.Graphs, pData.Seeds
	local head = graphs.GrowthHead and GraphMod.QueryPointsWithTime(life, graphs.GrowthHead, seeds.GrowthHead) or 1
	local tail = graphs.GrowthTail and GraphMod.QueryPointsWithTime(life, graphs.GrowthTail, seeds.GrowthTail) or 0
	if head == pData._growHead and tail == pData._growTail then return false end
	pData._growHead = head
	pData._growTail = tail
	return true
end

function PDataBuilder.applyGrowth(pData, data)
	local head = PDataBuilder.liveProfile(data.GrowthHead)
	local tail = PDataBuilder.liveGraph(data.GrowthTail)
	pData.Graphs.GrowthHead = head
	pData.Graphs.GrowthTail = tail
	pData.Seeds.GrowthHead = GraphMod.GenerateSeed(head)
	pData.Seeds.GrowthTail = GraphMod.GenerateSeed(tail)
	pData._growWindow = head ~= nil or tail ~= nil
	local growthSpeed = pData._growWindow and 0 or RangeMod.RandomValueFromRange(data.GrowthSpeed)
	pData._lSpeed = growthSpeed
	pData._growReversed = growthSpeed < 0
	pData._tipDist = 0
	pData._revealPtr = 0
	pData._growHead = nil
	PDataBuilder.growthAt(pData, 0)
end

function PDataBuilder.rollLaunch(pData, data, emitCtx)
	local dirInfo = DirectionVectors[data.EmissionDirection] or DirectionVectors[Enum.NormalId.Top]
	local localAxis = CFrame.new()[dirInfo.vector] * dirInfo.multiplier
	local spread = data.SpreadAngle or Vector2.new(0, 0)
	local rotS = AxisLinksMod.sampleRangeAxes(data, data.AxisLinks, {"RotX","RotY","RotZ"}, RangeMod, emitCtx)
	local rotXYZ = Constants.composeRotation(data.RotOrder or "Global", rotS.RotX or 0, rotS.RotY or 0, rotS.RotZ or 0)
	local turn = data.DirMode == "Local" and rotXYZ or nil
	local cf = CFrame.lookAt(Vector3.zero, turn and turn:VectorToWorldSpace(localAxis) or localAxis)
	if spread.X > 0 or spread.Y > 0 then
		cf = cf * CFrame.Angles(
			math.rad((math.random() * 2 - 1) * spread.X),
			math.rad((math.random() * 2 - 1) * spread.Y), 0)
	end
	pData._dirLocalVec = cf.LookVector
	pData._dirGlobal = data.DirMode == "Global"
	PDataBuilder.applyCurve(pData, data, localAxis, turn)
	pData._originRot = rotXYZ
	local posS = AxisLinksMod.sampleRangeAxes(data, data.AxisLinks, {"PosX","PosY","PosZ"}, RangeMod, emitCtx)
	local px, py, pz = posS.PosX or 0, posS.PosY or 0, posS.PosZ or 0
	if px ~= 0 or py ~= 0 or pz ~= 0 then
		pData._originOffset = Vector3.new(px, py, pz)
		pData._originOffsetGlobal = data.PosMode == "Global"
	else
		pData._originOffset = nil
	end
end

function PDataBuilder.build(item, data, model, rig, lifeTime, emitCtx)
	data.ThicknessProfile = PDataBuilder.liveProfile(data.ThicknessProfile)
	data.Speed = PDataBuilder.liveGraph(data.Speed)
	data.PosOffsetX = PDataBuilder.liveGraph(data.PosOffsetX)
	data.PosOffsetY = PDataBuilder.liveGraph(data.PosOffsetY)
	data.PosOffsetZ = PDataBuilder.liveGraph(data.PosOffsetZ)
	data.Turbulence = TurbulenceMod.isLive(data.Turbulence)
	local seeds = {
		Brightness = GraphMod.GenerateSeed(data.Brightness),
		Transparency = GraphMod.GenerateSeed(data.Transparency),
		Thickness = GraphMod.GenerateSeed(data.Thickness),
		ThicknessProfile = GraphMod.GenerateSeed(data.ThicknessProfile),
		Timescale = GraphMod.GenerateSeed(data.Timescale),
		Speed = GraphMod.GenerateSeed(data.Speed),
		PosOffsetX = GraphMod.GenerateSeed(data.PosOffsetX),
		PosOffsetY = GraphMod.GenerateSeed(data.PosOffsetY),
		PosOffsetZ = GraphMod.GenerateSeed(data.PosOffsetZ),
		Turbulence = GraphMod.GenerateSeed(data.Turbulence),
	}
	AxisLinksMod.applyGraphAxisAliases(data, seeds, data.AxisLinks)
	local accel = data.Acceleration or Vector3.zero
	local pData = {
		Type = "Lightning",
		VisualPart = model,
		_rig = rig,
		Events = data.Events,
		StartTime = os.clock(),
		TotalKeyFrames = math.max(1, data.TotalKeyFrames),
		CurrentStep = 0,
		LifeTime = lifeTime,
		PartLife = data.PartLife or 0,
		_sourceItem = item,

		Graphs = {
			Color = data.Color,
			Gradient = PDataBuilder.liveColor(data.Gradient),
			Brightness = data.Brightness,
			Transparency = data.Transparency,
			Thickness = data.Thickness,
			ThicknessProfile = data.ThicknessProfile,
			Timescale = data.Timescale,
			Speed = data.Speed,
			PosOffsetX = data.PosOffsetX,
			PosOffsetY = data.PosOffsetY,
			PosOffsetZ = data.PosOffsetZ,
			Turbulence = data.Turbulence,
		},
		Seeds = seeds,
		_effectiveElapsed = GraphMod.InitialEffectiveElapsed(data.Timescale, seeds.Timescale, lifeTime),

		_endpointMode = data.TargetMode == "Seek" and "Seek"
			or ((data.TargetMode == "Point" and data.Target and data.Target.Parent) and "Point" or "Directional"),
		_target = data.Target,
		_userLink = data.Link,
		_parentOffset = emitCtx and emitCtx._rigPlace or nil,
		_drive = emitCtx and emitCtx._containerDrive or nil,
		LinkMode = data.LinkMode,
		LinkAxes = data.LinkAxes,
		_seekRadius = math.max(RangeMod.RandomValueFromRange(data.SeekRadius), 1),
		_seekRetarget = data.SeekRetarget == true,
		_seekBias = math.clamp(data.SeekBias or 0, 0, 1),
		_retargetSpeed = math.max(data.RetargetSpeed or 0, 0),
		_ownsOnHit = true,
		_length = math.max(0.1, RangeMod.RandomValueFromRange(data.Length)),
		_segCount = math.clamp(math.floor(RangeMod.RandomValueFromRange(data.SegmentCount) + 0.5), 2, rig.mainSegs),
		_amplitude = RangeMod.RandomValueFromRange(data.Amplitude),
		_decay = RangeMod.RandomValueFromRange(data.AmplitudeDecay),
		_forkChance = RangeMod.RandomValueFromRange(data.ForkChance),
		_forkDepth = math.floor(RangeMod.RandomValueFromRange(data.ForkDepth) + 0.5),
		_forkLenScale = RangeMod.RandomValueFromRange(data.ForkLengthScale),
		_sag = RangeMod.RandomValueFromRange(data.Sag),
		_sagShape = RangeMod.RandomValueFromRange(data.SagShape),
		_shapeMode = data.ShapeMode or "Jitter",
		_scrollSpeed = RangeMod.RandomValueFromRange(data.ScrollSpeed),
		_waves = math.max(0.25, RangeMod.RandomValueFromRange(data.Waves)),
		_scrollPhase = 0,
		_noiseSeedA = math.random() * 1000,
		_noiseSeedB = 500 + math.random() * 1000,
		_jitterAccum = 0,
		_nestedAlive = { true },

		_accel = accel,
		_drag = data.Drag or 0,
		_dispMode = data.DisplacementMode or "Global",
		_motionOffset = Vector3.zero,
		_motionAccelVel = Vector3.zero,
		_hasMotion = data.Speed ~= nil or accel.Magnitude > 0,
		_hasDisp = data.PosOffsetX ~= nil or data.PosOffsetY ~= nil or data.PosOffsetZ ~= nil,
		_hasTurb = data.Turbulence ~= nil,
		_turbFreq = data.TurbulenceFrequency or 1,
		_turbSeed = math.random() * 997 + 0.5,
		_turbRaw = nil,
	}
	local jitterHz = RangeMod.RandomValueFromRange(data.JitterRate)
	pData._jitterInterval = jitterHz > 0 and 1 / jitterHz or math.huge

	PDataBuilder.applyGrowth(pData, data)
	PDataBuilder.rollLaunch(pData, data, emitCtx)
	EndpointsMod.sampleShape(pData, data, item)
	return pData
end

return PDataBuilder
