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

local TypeRegistry = require(script.Parent.TypeRegistry)

local EventsSchema = {}

local EVENTS_FOLDER_NAME = "Events"
local EVENT_NAMES = { "OnEmit", "OnDeath", "OnDestruction", "OnHit" }
EventsSchema.EVENT_NAMES = EVENT_NAMES
EventsSchema.EVENTS_FOLDER_NAME = EVENTS_FOLDER_NAME

local EMIT_MODES = { AtPosition = true, AtSource = true, AtTarget = true, AtCFrame = true }
EventsSchema.EMIT_MODES = EMIT_MODES

EventsSchema.EMIT_MODE_HINTS = {
	AtPosition = "Spawns where the event happened (emit, death or hit point).",
	AtSource = "Spawns at the source emitter's current position.",
	AtTarget = "Spawns at the target's own authored placement.",
	AtCFrame = "Spawns at the event position and rotation.",
}

local COLLISION_MODES = { Off = true, Kill = true, Stop = true, Bounce = true }
EventsSchema.COLLISION_MODES = COLLISION_MODES

local function clampDepthValue(v)
	local n = tonumber(v)
	if not n then return 4 end
	return math.clamp(math.floor(n), 1, 32)
end

local function safeEmitMode(v)
	if type(v) == "string" and EMIT_MODES[v] then return v end
	return "AtPosition"
end

local function safeCollisionMode(v)
	if type(v) == "string" and COLLISION_MODES[v] then return v end
	return "Off"
end

local function clampUnit(v, lo, hi, default)
	local n = tonumber(v)
	if not n then return default end
	if n < lo then return lo end
	if n > hi then return hi end
	return n
end

EventsSchema.clampChainDepth = clampDepthValue
EventsSchema.safeEmitMode = safeEmitMode
EventsSchema.safeCollisionMode = safeCollisionMode
EventsSchema.clampUnit = clampUnit

local VALID_PER_TYPE = {
	Part        = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = true  },
	Beam        = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Attachment  = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = true  },
	Model       = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = true  },
	PointLight  = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Sound       = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Highlight   = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	TrailEmitter = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Atmosphere  = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Blur        = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Bloom       = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	ColorCorrection = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	ImageLabel  = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Lightning   = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = true },
	CameraShake = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Rocks       = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = true },
	Rope        = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
	Distortion  = { OnEmit = true, OnDeath = true, OnDestruction = true, OnHit = false },
}

local function getConfig(item)
	if not item then return nil end
	local typeDef = TypeRegistry.getTypeFor(item)
	if not typeDef or typeDef.directAccess then return nil end
	return TypeRegistry.getConfig(item)
end

local function getTypeName(item)
	local _, typeName = TypeRegistry.getTypeFor(item)
	return typeName
end

function EventsSchema.read(item)
	local config = getConfig(item)
	if not config then return nil end
	local folder = config:FindFirstChild(EVENTS_FOLDER_NAME)
	if folder and folder:IsA("Folder") then return folder end
	return nil
end

function EventsSchema.isValidForItem(item, eventName)
	local typeName = getTypeName(item)
	if not typeName then return false end
	return EventsSchema.isValidForTypeName(typeName, eventName)
end

function EventsSchema.isValidForTypeName(typeName, eventName)
	local valid = VALID_PER_TYPE[typeName]
	return valid and valid[eventName] == true or false
end

function EventsSchema.emitCapabilityReason(target)
	if not target then return "no target" end
	if target:IsA("Folder") then
		for _, child in ipairs(target:GetChildren()) do
			if EventsSchema.emitCapabilityReason(child) == nil then return nil end
		end
		return "the folder holds nothing with a position"
	end
	if target:GetAttribute("Transformed") and (target:GetAttribute("EmissionMode") or "Emit") == "Animate" then
		return "Animate-mode targets animate their own instance"
	end
	if target:IsA("BasePart") or target:IsA("Attachment") or target:IsA("Model") or target:IsA("ParticleEmitter") then
		return nil
	end
	if target:GetAttribute("Transformed") and (target:IsA("Light") or target:IsA("Sound")) then
		local emitInto = target:FindFirstChild("EmitParent")
		if emitInto and emitInto:IsA("ObjectValue") and emitInto.Value then
			return "it plays in its Emit Into"
		end
		local config = TypeRegistry.getConfig(target)
		if target:IsA("Sound") and config and config:GetAttribute("Local2D") == true then
			return "a 2D sound has no position"
		end
		local holder = target.Parent
		if holder and (holder:IsA("BasePart") or holder:IsA("Attachment")) then
			return nil
		end
		return target.ClassName .. " is not inside a part or an attachment"
	end
	return target.ClassName .. " has no position to move"
end

function EventsSchema.emitCapability(target)
	return EventsSchema.emitCapabilityReason(target) == nil
end

function EventsSchema.readEvent(item, eventName)
	local folder = EventsSchema.read(item)
	if not folder then return nil end
	local cfg = folder:FindFirstChild(eventName)
	if cfg and cfg:IsA("Configuration") then return cfg end
	return nil
end

function EventsSchema.readEnabled(item)
	local folder = EventsSchema.read(item)
	if not folder then return nil end
	local out
	for _, name in ipairs(EVENT_NAMES) do
		if not EventsSchema.isValidForItem(item, name) then continue end
		local cfg = folder:FindFirstChild(name)
		if cfg and cfg:IsA("Configuration") and cfg:GetAttribute("Enabled") == true
			and not cfg:GetAttribute("ImportedUntrusted")
		then
			local et = cfg:FindFirstChild("EmitTarget")
			out = out or {}
			out[name] = {
				Enabled         = true,
				EventName       = name,
				EmitMode        = safeEmitMode(cfg:GetAttribute("EmitMode")),

				ChainDepthLimit = clampDepthValue(cfg:GetAttribute("ChainDepthLimit")),
				EmitTarget      = et and et:IsA("ObjectValue") and et.Value or nil,

				Collision       = safeCollisionMode(cfg:GetAttribute("Collision")),
				Bounciness      = clampUnit(cfg:GetAttribute("Bounciness"), 0, 1, 0.7),
				Friction        = clampUnit(cfg:GetAttribute("Friction"), 0, 1, 0.2),
				Spin            = clampUnit(cfg:GetAttribute("Spin"), 0, 2, 0.5),
				HitCheckInterval = clampUnit(cfg:GetAttribute("HitCheckInterval"), 0, 0.5, 0),
			}
		end
	end
	return out
end

return EventsSchema
