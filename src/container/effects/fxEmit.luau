-- riftkuro & seven (from the VFX plugin Arc)
--@sevenqor
local emitLoop = require(script:FindFirstAncestor("container").Parent.Effects.Modules.Utility.emitLoop)
local require = require(script:FindFirstAncestor("container").requireModule)

local emitModule = require("eclipseEmit")
local fxEmit = {}

fxEmit.emitLoop = emitLoop

local activeHandles = setmetatable({}, { __mode = "k" })
local activeLoops = {}

function fxEmit.stopLoops()
	for runner in activeLoops do
		runner.active = false
	end
	table.clear(activeLoops)
end

function fxEmit.stop()
	fxEmit.stopLoops()
	for handle in activeHandles do
		handle:Cancel()
	end
	table.clear(activeHandles)
end

function fxEmit.isLooping()
	return next(activeLoops) ~= nil
end

local function scheduleLoop(offsets, replay)
	local runner = { active = true }
	activeLoops[runner] = true
	local started = os.clock()
	task.spawn(function()
		for index = 2, #offsets do
			local remaining = started + offsets[index] - os.clock()
			if remaining > 0 then
				task.wait(remaining)
			end

			if not runner.active then
				return
			end

			local ok, problem = pcall(replay)
			if not ok then
				warn("[Eclipse FX] " .. tostring(problem))
				break
			end
		end

		activeLoops[runner] = nil
	end)
end

local hiddenAttribute = "ArcHidden"
local skippedNames = {
	RenderTemplate = true,
	PartIcleProperties = true,
	GraphBlender = true,
	Organization = true,
}

local function isMeshPair(instance)
	return instance:IsA("Model") and instance:FindFirstChild("Start") ~= nil and instance:FindFirstChild("End") ~= nil
end

local function isConfigured(instance)
	return instance:FindFirstChild("PartIcleProperties") ~= nil
end

local function isMeshEffect(instance)
	if not instance:IsA("BasePart") or not (instance:IsA("MeshPart") or instance:FindFirstChildOfClass("SpecialMesh")) then
		return false
	end

	local enabled = instance:GetAttribute("MeshParticle_Enabled")
	if enabled ~= nil then
		return enabled == true
	end

	local scene = workspace:FindFirstChild("Eclipse FX")
	return scene ~= nil and instance:IsDescendantOf(scene)
end

function fxEmit.kind(instance)
	return emitModule.Classify(instance)
end

function fxEmit.isEmittable(instance)
	return fxEmit.kind(instance) ~= nil
end

local function skipped(instance)
	return (instance.Name == "AnimSaves" and instance:IsA("Folder"))
		or instance:IsA("AnimationClip")
		or instance:IsA("Keyframe")
		or instance:IsA("PoseBase")
		or skippedNames[instance.Name] == true
		or instance:GetAttribute(hiddenAttribute) == true
		or emitModule.IsRuntime(instance)
end

local function sealed(instance)
	return isConfigured(instance) or isMeshPair(instance) or isMeshEffect(instance) or fxEmit.kind(instance) == "Debris"
end

local function opens(instance)
	return not sealed(instance) or isMeshEffect(instance)
end

function fxEmit.contains(instance)
	if skipped(instance) then
		return false
	end

	if fxEmit.isEmittable(instance) then
		return true
	end

	for _, child in instance:GetChildren() do
		if fxEmit.contains(child) then
			return true
		end
	end

	return false
end

function fxEmit.count(instance)
	if skipped(instance) then
		return 0
	end

	local total = if fxEmit.isEmittable(instance) then 1 else 0
	if not opens(instance) then
		return total
	end

	for _, child in instance:GetChildren() do
		total += fxEmit.count(child)
	end

	return total
end

local vfxClasses = { "ParticleEmitter", "Beam", "Trail", "Fire", "Smoke", "Sparkles" }

local function vfxInstance(instance)
	for _, className in vfxClasses do
		if instance:IsA(className) then
			return true
		end
	end

	return fxEmit.isEmittable(instance)
end

local function isMeshVisual(instance)
	if not instance:IsA("BasePart") then
		return false
	end

	return instance:IsA("MeshPart")
		or instance:FindFirstChildOfClass("SpecialMesh") ~= nil
		or instance:FindFirstChildWhichIsA("Decal") ~= nil
end

local function inspectVfx(instance, includeRig, allowMesh, checkpoint)
	if typeof(instance) ~= "Instance" or skipped(instance) then
		return false
	end

	if instance:GetAttribute("EclipseEffectObject") == 1 then
		return true
	end

	local pending = { instance }
	local character, effect, mesh = false, false, false
	while #pending > 0 do
		local current = table.remove(pending)
		if checkpoint then checkpoint() end
		if current:IsA("Humanoid") or current:IsA("AnimationController") then
			character = true
			if not includeRig then
				return false
			end
		elseif vfxInstance(current) then
			effect = true
			if includeRig then
				return true
			end
		elseif allowMesh and not character and not mesh then
			mesh = isMeshVisual(current)
		end
		for _, child in current:GetChildren() do
			if checkpoint then checkpoint() end
			if not skipped(child) then
				table.insert(pending, child)
			end
		end
	end
	return effect or (allowMesh and mesh and not character)
end

function fxEmit.isVfxObject(instance, includeRig)
	return inspectVfx(instance, includeRig, false)
end

function fxEmit.isTimelineVfx(instance, checkpoint)
	return inspectVfx(instance, true, true, checkpoint)
end

function fxEmit.tree(root)
	local rows = {}

	local function visit(instance, depth)
		for _, child in instance:GetChildren() do
			if not fxEmit.contains(child) then
				continue
			end

			table.insert(rows, {
				instance = child,
				depth = depth,
				kind = fxEmit.kind(child) or "Group",
				count = fxEmit.count(child),
			})
			if opens(child) then
				visit(child, depth + 1)
			end
		end
	end

	visit(root, 0)
	return rows
end

local function emitNative(emitter, preview)
	if preview and preview:isBurst(emitter) then
		preview:emitInstances({ emitter })
		return
	end

	local handle = emitModule.Emit(emitter)
	activeHandles[handle] = true
end

local fireOne

fireOne = function(instance, preview, emitModule, skipNative, replaying)
	if skipped(instance) then
		return 0
	end
	if skipNative and skipNative(instance) then
		return 0
	end

	if not replaying then
		local offsets = emitLoop.offsets(instance)
		if #offsets > 1 then
			local fired = fireOne(instance, preview, emitModule, skipNative, true)
			if fired > 0 then
				scheduleLoop(offsets, function()
					if instance.Parent then
						fireOne(instance, preview, emitModule, skipNative, true)
					end
				end)
			end

			return fired
		end
	end

	if instance:IsA("ParticleEmitter") then
		emitNative(instance, preview)
		return 1
	end

	if fxEmit.isEmittable(instance) then
		local ok, problem = pcall(emitModule.Emit, instance)
		if not ok then
			warn("[Eclipse FX] " .. tostring(problem))
			return 0
		end

		if type(problem) == "table" and type(problem.Cancel) == "function" then
			activeHandles[problem] = true
		end
		return 1
	end

	local fired = 0
	for _, child in instance:GetChildren() do
		fired += fireOne(child, preview, emitModule, skipNative)
	end

	return fired
end

local function topRoots(targets)
	local roots = {}
	local seen = {}
	for _, target in targets do
		local covered = false
		for _, other in targets do
			if other ~= target and target:IsDescendantOf(other) then
				covered = true
				break
			end
		end

		if not covered and not seen[target] then
			seen[target] = true
			table.insert(roots, target)
		end
	end

	return roots
end

function fxEmit.targetCount(targets)
	local count = 0
	for _, root in topRoots(targets) do count += fxEmit.count(root) end
	return count
end

function fxEmit.nativeEmitters(targets)
	local result = {}

	local function visit(instance)
		if skipped(instance) then
			return
		end

		if instance:IsA("ParticleEmitter") then
			table.insert(result, instance)
			return
		end

		if fxEmit.isEmittable(instance) then
			return
		end

		for _, child in instance:GetChildren() do
			visit(child)
		end
	end

	for _, root in topRoots(targets) do
		if root.Parent then
			visit(root)
		end
	end

	return result
end

function fxEmit.meshEffects(targets)
	local result = {}

	local function visit(instance)
		if skipped(instance) then
			return
		end

		if isMeshEffect(instance) then
			table.insert(result, instance)
			return
		end

		if fxEmit.isEmittable(instance) then
			return
		end

		for _, child in instance:GetChildren() do
			visit(child)
		end
	end

	for _, root in topRoots(targets) do
		if root.Parent then
			visit(root)
		end
	end

	return result
end

function fxEmit.beamEffects(targets)
	local result = {}
	local function visit(instance)
		if skipped(instance) or sealed(instance) then return end
		if instance:IsA("Beam") then
			table.insert(result, instance)
			return
		end
		if fxEmit.isEmittable(instance) then return end
		for _, child in instance:GetChildren() do visit(child) end
	end
	for _, root in topRoots(targets) do
		if root.Parent then visit(root) end
	end
	return result
end

function fxEmit.fire(targets, preview, skipNative)
	local fired = 0
	for _, root in topRoots(targets) do
		if root.Parent then
			fired += fireOne(root, preview, emitModule, skipNative)
		end
	end

	return fired
end

return fxEmit
