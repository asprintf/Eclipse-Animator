--!nocheck
-- riftkuro
local require = require(script:FindFirstAncestor("Container").Require)
local State = require("State")
local Runtime = require("ArmatureRuntime")
local Layers = require("Layers")
local Mirror = {}
local enabled = false
local pairs = {}

function Mirror.isEnabled()
	return enabled
end
function Mirror.toggle()
	require("Project").finalizeCurrentManipulation()
	enabled = not enabled
	return enabled
end

 
 
function Mirror.flipName(name)
	if #name < 3 then
		return name
	end
	local base, suffix = name:match("^(.*)(%.%d+)$")
	base, suffix = base or name, suffix or ""
	local sides = { l = "r", r = "l", L = "R", R = "L" }
	if base:sub(-2, -2):match("[._ %-]") and sides[base:sub(-1)] then
		return base:sub(1, -2) .. sides[base:sub(-1)] .. suffix
	end
	if base:sub(2, 2):match("[._ %-]") and sides[base:sub(1, 1)] then
		return sides[base:sub(1, 1)] .. base:sub(2) .. suffix
	end
	if #base > 5 then
		for _, side in { { "right", "left" }, { "left", "right" } } do
			local first, last = base:lower():find(side[1], 1, true)
			if first and (first == 1 or last == #base) then
				local replacement = side[2]
				if base:sub(first, first):match("%u") then
					replacement = base:sub(first + 1, first + 1):match("%u") and replacement:upper()
						or replacement:sub(1, 1):upper() .. replacement:sub(2)
				end
				return base:sub(1, first - 1) .. replacement .. base:sub(last + 1) .. suffix
			end
		end
	end
	return name
end

local function editable(motor, timeline)
	return motor
		and motor.Parent
		and motor.Part1
		and motor.Part0
		and not motor:GetAttribute("EclipseDisabled")
		and not Layers.active(timeline:GetState(), motor).locked
end

function Mirror.begin(snapshots, capture)
	table.clear(pairs)
	local all = table.clone(snapshots or {})
	local timeline = State.Timeline
	if not enabled or not timeline then
		return all
	end
	local present, used = {}, {}
	for _, info in all do
		present[info.motor] = true
	end
	for _, info in snapshots or {} do
		local source, rig = info.motor, info.rig or State.currentRig
		if not rig or used[source] or not editable(source, timeline) then
			continue
		end
		local target = timeline:FindPoseMirror(source, rig, Mirror.flipName)
		if target == source or used[target] or not editable(target, timeline) then
			continue
		end
		local before = capture(target, rig)
		used[source], used[target] = true, true
		table.insert(
			pairs,
			{
				source = source,
				target = target,
				rig = rig,
				before = before,
				start = source.C0,
				changed = false,
			}
		)
		if not present[target] then
			present[target] = true
			table.insert(all, before)
		end
	end
	return all
end

function Mirror.append(list)
	local present = {}
	for _, info in list do
		present[info.motor] = true
	end
	for _, pair in pairs do
		if not present[pair.target] then
			present[pair.target] = true
			table.insert(
				list,
				{ motor = pair.target, part = pair.target.Part1, startC0 = pair.before.startC0 }
			)
		end
	end
end

function Mirror.apply()
	local timeline = State.Timeline
	if not timeline or #pairs == 0 then
		return
	end
	local evaluate = {}
	for _, pair in pairs do
		local source, target = pair.source, pair.target
		if not editable(source, timeline) or not editable(target, timeline) then
			continue
		end
		pair.changed = pair.changed or source.C0 ~= pair.start
		if not pair.changed then
			continue
		end
		local value = timeline:MirrorPoseValue(source.C0, source, target, pair.rig)
		if typeof(target) == "table" and target.IsEclipseArmatureControl then
			value = Runtime.constrainC0(target, value)
			evaluate[pair.rig] = true
		end
		target.C0 = value
		if State.lastCFrames then
			State.lastCFrames[target] = target.C0
		end
	end
	for rig in evaluate do
		Runtime.evaluate(rig)
	end
end

function Mirror.finish()
	table.clear(pairs)
end
return Mirror
