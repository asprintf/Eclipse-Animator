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

local GraphMod = require(script.Parent.Graph)
local Constants = require(script.Parent.PartConstants)

local K0, K1, K2 = 0.17, 137.7, 291.3

local Turbulence = {}

function Turbulence.isLive(seq)
	if not seq then return nil end
	if GraphMod.IsStatic(seq) and GraphMod.GetStaticValue(seq, 0) == 0 then return nil end
	return seq
end

function Turbulence.sampleRaw(ampGraph, ampSeed, turbSeed, freq, lifeTime, i)
	local amp = GraphMod.QueryPointsWithTime(i, ampGraph, ampSeed)
	if amp == 0 then return Vector3.zero end
	local t = i * lifeTime * freq
	return Vector3.new(
		amp * math.noise(t, turbSeed, K0),
		amp * math.noise(t, turbSeed, K1),
		amp * math.noise(t, turbSeed, K2))
end

local function resolvedAt(pData, i)
	return Constants.resolveDisplacement(
		Turbulence.sampleRaw(pData.Graphs.Turbulence, pData.Seeds.Turbulence,
			pData._turbSeed, pData.TurbulenceFrequency, pData.LifeTime, i),
		pData.DisplacementMode or "Global", pData.SpawnRotation, pData.SpawnEmitterRotation)
end

function Turbulence.frameDelta(pData, steppedI)
	local worldOff = resolvedAt(pData, steppedI)
	local delta = worldOff - pData._prevTurbOff
	pData._prevTurbOff = worldOff
	return delta
end

function Turbulence.buildInto(pData, data)
	local seq = Turbulence.isLive(data.Turbulence)
	pData.HasTurbulence = seq ~= nil
	if not seq then
		pData.Graphs.Turbulence = nil
		return
	end
	pData.Graphs.Turbulence = seq
	pData.Seeds.Turbulence = pData.Seeds.Turbulence or GraphMod.GenerateSeed(seq)
	pData.TurbulenceFrequency = data.TurbulenceFrequency or 1
	pData._turbSeed = pData.Seeds._turbSeed or (math.random() * 997 + 0.5)
	pData._prevTurbOff = resolvedAt(pData, 0)
end

function Turbulence.reprime(pData)
	if not pData.HasTurbulence then return end
	pData._prevTurbOff = resolvedAt(pData, 0)
end

return Turbulence
