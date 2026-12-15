local packageRoot = script:FindFirstAncestor("container").Parent.Part_Icles
local particlePreview = {}
local engine, registry, PlayHandle, visualHost
local plays = 0

local function loadEngine()
	if not engine then
		engine = require(packageRoot)
		registry = require(packageRoot.TypeRegistry)
		PlayHandle = require(packageRoot.PlayHandle)
		visualHost = require(packageRoot.VisualHost)
	end
	return engine
end

local function prepare(item, config, random)
	local definition = registry.getTypeFor(item)
	if not definition or definition.directAccess then
		error("Unsupported Part_Icles emitter " .. item.ClassName)
	end
	local legacy = not item:GetAttribute("Transformed") or not item:FindFirstChild("RenderTemplate")
	item:SetAttribute("Transformed", true)
	item:SetAttribute("AnimateLoop", false)
	for _, key in { "EmitCount", "EmitDelay", "EmitDuration" } do
		local raw = item:GetAttribute(key)
		if typeof(raw) == "NumberRange" then
			item:SetAttribute(key, raw.Min + (random and random:NextNumber() or math.random()) * (raw.Max - raw.Min))
		end
	end
	local rate = config:GetAttribute("Rate")
	if typeof(rate) == "NumberRange" then
		config:SetAttribute("Rate", rate.Min + (random and random:NextNumber() or math.random()) * (rate.Max - rate.Min))
	end
	if legacy then
		local life = if item:IsA("Beam") then "BeamLifetime" else "Lifetime"
		if config:GetAttribute(life) == nil then
			config:SetAttribute(life, config:GetAttribute("Lifetime") or NumberRange.new(0.5))
		end
		local time = definition.properties.Timescale
		if time and time.attrName and config:GetAttribute(time.attrName) == nil then
			config:SetAttribute(time.attrName, config:GetAttribute("Timescale"))
		end
	end
	local template = item:FindFirstChild("RenderTemplate")
	if not template then
		template = item:Clone()
		template.Name = "RenderTemplate"
		template:SetAttribute("Transformed", nil)
		for _, child in template:GetChildren() do
			if child.Name == "PartIcleProperties" or child:IsA("ObjectValue") then
				child:Destroy()
			end
		end
		template.Parent = item
	end
	for key, property in definition.properties do
		local name = property.attrName or key
		local value = config:GetAttribute(name)
		if value == nil and not property.optional then
			if name == "Color" and template:IsA("BasePart") then
				value = template.Color
			elseif name == "PLColor" and template:IsA("Light") then
				value = template.Color
			elseif property.type == "NumberSequence" and key ~= "Timescale"
				and (template:IsA("Beam") or template:IsA("Trail") or template:IsA("Highlight")) then
				value = template[key]
			elseif property.type == "ColorSequence" and template:IsA("Highlight") then
				value = template[key]
			end
			if value == nil and (property.type == "NumberSequence" or property.type == "ColorSequence") then
				config:SetAttribute(name, property.default)
			end
		end
		if type(value) == "number" then
			if property.type == "NumberRange" then
				config:SetAttribute(name, NumberRange.new(value))
			elseif property.type == "NumberSequence" then
				config:SetAttribute(name, NumberSequence.new(value))
			end
		elseif typeof(value) == "Color3" and property.type == "ColorSequence" then
			config:SetAttribute(name, ColorSequence.new(value))
		end
	end
end

local function isolatePart(part)
	part.Anchored = true
	part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
end

local function stageNative(context, source, copy)
	if copy:IsA("ParticleEmitter") or copy:IsA("Attachment") then
		local anchor = source.Parent
		if anchor and (anchor:IsA("BasePart") or anchor:IsA("Attachment")) then
			local carrier = context.Own(visualHost.acquireCarrier(anchor))
			if copy:IsA("ParticleEmitter") then copy.Enabled = false end
			copy.Parent = carrier
			return
		end
	end
	local function isolate(node)
		if node:GetAttribute("Transformed") then return end
		if node:IsA("BasePart") then
			node.Transparency = 1
		elseif node:IsA("Decal") then
			node.Transparency = 1
		elseif node:IsA("ParticleEmitter") or node:IsA("Beam") or node:IsA("Trail") then
			node.Enabled = false
		end
		for _, child in node:GetChildren() do isolate(child) end
	end
	isolate(copy)
	copy.Parent = context.Container
end

local function stage(context, source, copies, holder)
	if copies[source] then return copies[source] end
	assert(source ~= workspace and not source:IsA("LuaSourceContainer"), "Invalid effect target")
	local copy = assert(source:Clone(), "Effect source must be archivable")
	copies[source] = copy
	copy.Parent = holder
	if copy:IsA("BasePart") then isolatePart(copy) end
	local external = {}
	for _, child in copy:GetDescendants() do
		if child:IsA("LuaSourceContainer") or child:GetAttribute("EclipseEmitRuntime") then
			child:Destroy()
		elseif child:IsA("BasePart") then
			isolatePart(child)
		elseif child:IsA("Constraint") or child:IsA("JointInstance") or child:IsA("WeldConstraint") then
			child.Enabled = false
		elseif child:IsA("ObjectValue") and child.Name == "EmitTarget" and child.Value
			and child.Parent and child.Parent:GetAttribute("Enabled") == true
			and not child.Parent:GetAttribute("ImportedUntrusted")
			and child.Value ~= copy and not child.Value:IsDescendantOf(copy) then
			table.insert(external, child)
		end
	end
	for _, ref in external do
		local target = ref.Value
		if target and target.Parent then
			ref.Value = stage(context, target, copies, holder)
		end
	end
	for _, child in copy:GetDescendants() do
		if child.Name == "PartIcleProperties" and child.Parent then
			prepare(child.Parent, child, context.Manual and context.Random)
		end
	end
	if not copy:GetAttribute("Transformed") then
		stageNative(context, source, copy)
	elseif copy:IsA("Light") or copy:IsA("Sound") or copy:IsA("Highlight") or copy:IsA("Attachment")
		or copy:GetAttribute("EmissionMode") == "Animate" then
		if copy:IsA("Light") or copy:IsA("Highlight") then
			copy.Enabled = false
		elseif copy:IsA("BasePart") then
			copy.Transparency = 1
		end
		context.Own(copy)
		copy.Parent = source.Parent
	end
	return copy
end

local previewTypes = {
	Part = true, Model = true, Attachment = true, Beam = true,
	TrailEmitter = true, PointLight = true, Highlight = true,
	Blur = true, Bloom = true, ColorCorrection = true, Atmosphere = true,
}

function particlePreview.canAdvance(source)
	loadEngine()
	local definition = registry.getTypeFor(source)
	if not definition or not previewTypes[definition.pDataType] then return false end
	if definition.pDataType == "PointLight" and source:GetAttribute("EmissionMode") == "Animate" then return false end
	local events = source:FindFirstChild("Events")
	if events then
		for _, event in events:GetChildren() do
			if event:GetAttribute("Enabled") == true then return false end
		end
	end
	return true
end

local function sampleFields(fields)
	local names = {}
	for key, value in fields do
		if typeof(value) == "NumberRange" and value.Min ~= value.Max and not fields[key .. "Even"] then
			table.insert(names, key)
		elseif typeof(value) == "NumberSequence" then
			for _, point in value.Keypoints do
				if point.Envelope > 0 then
					table.insert(names, key)
					break
				end
			end
		end
	end
	table.sort(names)
	return names
end

local function sampleValues(fields, names, random)
	for _, key in names do
		local value = fields[key]
		if typeof(value) == "NumberRange" then
			fields[key] = NumberRange.new(random:NextNumber(value.Min, value.Max))
		else
			local level = random:NextNumber(-1, 1)
			local points = value.Keypoints
			local samples = table.create(#points)
			for i, point in points do
				samples[i] = NumberSequenceKeypoint.new(point.Time, point.Value + level * point.Envelope)
			end
			fields[key] = NumberSequence.new(samples)
		end
	end
end

local function nonnegative(value, fallback)
	value = tonumber(value)
	return if value and value >= 0 and value < math.huge then value else fallback
end

local previewCount = 0

local function manualPreview(context, source, particle)
	local holder = context.Own(Instance.new("Folder"))
	local item = stage(context, source, {}, holder)
	local animateParent
	if item:GetAttribute("EmissionMode") == "Animate" and item.Parent ~= holder then
		animateParent = item.Parent
		item.Parent = holder
	end
	local random = context.Random or Random.new(0)
	local streams, fields, active = {}, {}, {}
	local token = { Alive = true, Loops = {}, Clones = {}, pending = 0 }
	local cap = particle.MAX_ACTIVE_PARTICLES or 1000
	local elapsed, birth = 0, 0
	local engine = setmetatable({
		ActiveEmits = active, ActiveAnimates = {}, ActiveLoops = {}, ActiveChainLoops = {},
		_evenCycleStore = {}, _engineGen = 1, _lingerVisualCount = 0, Connection = true,
		_previewSample = function() return random:NextNumber() end,
	}, { __index = particle })

	function engine:GetFolder()
		return context.Container
	end

	function engine:GetEmitData(node, options)
		local data = particle.GetEmitData(self, node, options)
		if not data then return nil end
		data.Pool = false
		data.Reactor = nil
		data.Events = nil
		if node == item and not data.EmitParent then
			if node:IsA("Light") and not data.Link then
				data.EmitParent = source.Parent
			elseif node:IsA("Attachment") then
				data.EmitParent = source:FindFirstAncestorWhichIsA("BasePart")
				if not data.EmitParent then
					data.EmitParent = visualHost.newCarrier("World", Vector3.one, CFrame.identity, context.Container)
				end
			end
		end
		local plan = fields[node]
		if not plan then
			plan = { values = sampleFields(data), beam = data.BeamProps and sampleFields(data.BeamProps) }
			fields[node] = plan
		end
		sampleValues(data, plan.values, random)
		if plan.beam then sampleValues(data.BeamProps, plan.beam, random) end
		return data
	end

	function engine:_registerEmit(data, options)
		data.StartTime = birth
		data._previewLast = birth
		data._noPool = true
		if data.HasTurbulence then
			data._turbSeed = random:NextNumber(.5,997.5)
			require(packageRoot.Turbulence).reprime(data)
		end
		particle._registerEmit(self, data, options)
		if not data._reclaimed then previewCount += 1 end
	end

	function engine:EnableEmit(node, link, options)
		if not token.Alive or #streams >= cap or not particlePreview.canAdvance(node) then return end
		local config = registry.getConfig(node)
		if not config then return end
		local start = birth + nonnegative(node:GetAttribute("EmitDelay"), 0)
		local duration = nonnegative(node:GetAttribute("EmitDuration"), 0)
		local count = node == item and context.Count or node:GetAttribute("EmitCount")
		local animate = node:GetAttribute("EmissionMode") == "Animate"
		local rate = math.min(nonnegative(config:GetAttribute("Rate"), 10), cap)
		if node == item and context.Hold then
			start, duration, count = birth, context.Hold, 0
		end
		table.insert(streams, {
			node = node, link = link, options = options, start = start,
			count = math.min(cap, math.floor(nonnegative(count, 1))),
			burst = node:GetAttribute("EmitMode") == "Burst",
			animate = animate, duration = duration, rate = if animate then 0 else rate,
			nextIndex = 0,
		})
	end

	local function release(index)
		local data = active[index]
		previewCount = math.max(0, previewCount - 1)
		particle._releaseOrDestroy(engine, data, data.VisualPart)
		if not data._reclaimed then particle._reclaimPData(engine, data) end
		if active[index] == data then
			active[index] = active[#active]
			active[#active] = nil
		end
	end

	local function close()
		token.Alive = false
		engine.Connection = false
		engine._engineGen += 1
		for _, thread in token.Loops do pcall(task.cancel, thread) end
		for index = #active, 1, -1 do release(index) end
		for _, clone in token.Clones do clone:Destroy() end
		table.clear(streams)
	end

	local function alive()
		return source.Parent ~= nil and (#active > 0 or #streams > 0)
	end

	local function emit(stream, at, count)
		birth = at
		local options = stream.options
		if stream.animate then
			if previewCount + #particle.ActiveEmits < cap then
				if stream.node == item and animateParent then item.Parent = animateParent end
				engine:EmitAnimate(stream.node, stream.link, options)
				local animation = engine.ActiveAnimates[stream.node]
				if animation then animation._previewLoopEnd = at + stream.duration end
			end
			return
		end
		for index = 1, count do
			if previewCount + #particle.ActiveEmits >= cap then break end
			local args = table.clone(options)
			args.EmitIndex, args.EmitCount = index, count
			engine:Emit(stream.node, stream.link, args)
		end
	end

	local function advance(delta)
		if not source.Parent then return end
		elapsed += delta
		if item:IsA("BasePart") and item.CFrame ~= source.CFrame then
			item.CFrame = source.CFrame
		elseif item:IsA("Model") and item:GetPivot() ~= source:GetPivot() then
			item:PivotTo(source:GetPivot())
		elseif item:IsA("Attachment") and item.CFrame ~= source.CFrame then
			item.CFrame = source.CFrame
		end
		local index, budget = 1, cap
		while index <= #streams do
			local stream = streams[index]
			local age = elapsed - stream.start
			local parent = stream.options._parentAlive
			local stop = not stream.node.Parent or (parent and not parent[1])
			if not stop and age >= -1e-8 then
				local last = math.min(2^48, math.floor(math.min(math.max(age, 0), stream.duration) * stream.rate + 1e-7))
				local size = if stream.burst then math.max(1, stream.count) else 1
				local first = math.max(stream.nextIndex, last - math.ceil(budget / size) + 1)
				for tick = first, last do
					if budget <= 0 or previewCount + #particle.ActiveEmits >= cap then break end
					local count = math.min(budget, if tick == 0 then stream.count else size)
					budget -= math.max(1, count)
					emit(stream, stream.start + (tick == 0 and 0 or tick / stream.rate), count)
				end
				stream.nextIndex = last + 1
				stop = stream.rate == 0 or age >= stream.duration - 1e-8
			end
			if stop then
				streams[index] = streams[#streams]
				streams[#streams] = nil
			else
				index += 1
			end
		end
		local camera = workspace.CurrentCamera
		local cameraPosition = camera and camera.CFrame.Position
		for i = #active, 1, -1 do
			local data = active[i]
			local dt = math.max(0, elapsed - data._previewLast)
			data._previewLast = elapsed
			local detached = data._forceDead or (data._parentAlive and not data._parentAlive[1])
			if detached or data._previewExpiry then
				if detached or elapsed >= data._previewExpiry then release(i) end
			else
				local update = if data.Type == "TrailEmitter" then engine.UpdateTrail else engine["Update" .. data.Type]
				local loopEnd = data._previewLoopEnd
				if loopEnd and loopEnd > data.StartTime + data.LifeTime and elapsed >= data.StartTime + data.LifeTime then
					local cycles = math.floor((math.min(elapsed, loopEnd - 1e-8) - data.StartTime) / data.LifeTime)
					if cycles > 0 then
						birth = data.StartTime + cycles * data.LifeTime
						engine:_replayAnimateCycle(data, birth)
						dt = math.max(0, elapsed - birth)
					end
				end
				if update(engine, data, dt, elapsed) then
					local expiry = data.StartTime + data.LifeTime + (data.PartLife or 0)
					if elapsed < expiry then data._previewExpiry = expiry else release(i) end
				else
					if data.Link then engine:ReapplyLink(data) end
					if data.Orientation and data.Orientation ~= "None" then engine:ApplyOrientation(data, dt, cameraPosition) end
					if data.ZOffset and data.ZOffset ~= 0 then engine:ApplyZOffset(data, cameraPosition) end
				end
			end
		end
	end

	context.Watch(alive, close, advance)
	engine:EnableEmit(item, nil, { _playToken = token })
	context.Handle.Stats.Custom += 1
end

function particlePreview.emit(context, source)
	local particle = loadEngine()
	if context.Manual and particlePreview.canAdvance(source) then
		manualPreview(context, source, particle)
		return
	end
	local holder = context.Own(Instance.new("Folder"))
	local item
	local token = { Alive = true, Loops = {}, Clones = {}, pending = 0 }
	local play = PlayHandle.new(particle, token)
	plays += 1
	context.Watch(function()
		if not item or not source.Parent then return false end
		if item:IsA("BasePart") and item.CFrame ~= source.CFrame then
			item.CFrame = source.CFrame
		elseif item:IsA("Model") and item:GetPivot() ~= source:GetPivot() then
			item:PivotTo(source:GetPivot())
		elseif item:IsA("Attachment") and item.CFrame ~= source.CFrame then
			item.CFrame = source.CFrame
		end
		return token.pending > 0 or play:IsAlive()
	end, function()
		plays -= 1
		play:Disable()
		if plays == 0 then particle:Deactivate() end
	end)
	particle:Activate()
	item = stage(context, source, {}, holder)
	particle:EnableEmit(item, nil, { _playToken = token })
	context.Handle.Stats.Custom += 1
end

return particlePreview

