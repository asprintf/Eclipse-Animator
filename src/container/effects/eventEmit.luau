-- riftkuro

local container = script:FindFirstAncestor("container")
local particles = require(container.Parent.Part_Icles.Particles)
local rollLock = require(container.Parent.Part_Icles.RollLock)
local configured = require(container.utility.effectBridge.particlePreview)
local require = require(container.requireModule)
local events = require("events")
local fx = require("fxEmit")
local bridge = require("effectBridge")
local preferences = require("preferences")
local organization = require("organization")

local eventEmit = {}
eventEmit.__index = eventEmit

function eventEmit.isNative(source)
	return source:IsA("ParticleEmitter") or source:IsA("Beam") or source:IsA("Trail") or source:IsA("Light")
end

local function excluded(item)
	return item.Name == "_ArcParticleSnapshot" or item:IsA("LuaSourceContainer")
		or item:GetAttribute("EclipseVFXOutput") == true or fx.skipped(item)
end

local function hierarchy(root, paths, hidden)
	local rows = {}
	local function visit(item, parentIndex, depth, ordinal)
		if excluded(item) then
			if hidden and item:GetAttribute("ArcHidden") == true and not bridge.IsRuntime(item) then
				table.insert(hidden, item)
			end
			return
		end
		local kind = fx.kind(item) or (item:IsA("Light") and "Light" or "Group")
		local index = #rows + 1
		local node = {
			instance = item, depth = depth, parentIndex = parentIndex,
			count = 1, kind = kind, ordinal = ordinal,
		}
		rows[index] = node
		if kind == "Group" then
			node.count = 0
			local ordinals = {}
			for _, child in item:GetChildren() do
				local key = child.ClassName .. "/" .. child.Name
				local number = (ordinals[key] or 0) + 1
				ordinals[key] = number
				local branch = visit(child, index, depth + 1, number)
				if branch then node.count += branch.count end
			end
			if node.count == 0 then
				rows[index] = nil
				return
			end
		end
		node.last = #rows
		return node
	end
	if root then visit(root, 0, 0, 1) end
	if paths then
		for _, row in rows do
			local parent = rows[row.parentIndex]
			row.path = parent and table.clone(parent.path) or {}
			if parent then
				table.insert(row.path, { Name = row.instance.Name, Class = row.instance.ClassName, Index = row.ordinal })
			end
		end
	end
	return rows
end

function eventEmit.tree(root)
	return hierarchy(root, true)
end

local function indexTree(root, hidden)
	local tree = hierarchy(root, false, hidden)
	for i, node in tree do
		local parent = tree[node.parentIndex]
		if parent then
			local source = node.instance
			local key = source.ClassName .. "/" .. source.Name
			local children = parent.children or {}
			parent.children = children
			local names = children[key] or {}
			children[key] = names
			names[node.ordinal] = i
		end
	end
	return tree
end

local function resolve(tree, path)
	local i = 1
	for _, step in path do
		local parent = tree[i]
		if not parent or not parent.children then return end
		local siblings = parent.children[step.Class .. "/" .. step.Name]
		i = siblings and siblings[step.Index]
		if not i then return end
	end
	return tree[i] and i
end

local function eachTarget(tree, rows, add)
	local seen, properties = {}, {}
	for _, row in rows do
		local first = resolve(tree, row.Path)
		if not first then
			local step = row.Path[#row.Path]
			if step and step.Class == "RayValue" and (not row.Action or row.Action == "Emit") then
				local path = table.clone(row.Path)
				table.remove(path)
				local parent = tree[resolve(tree, path)]
				if parent and parent.kind == "Property Group" then
					local value = require("clipboardRows").resolve(parent.instance, { step })
					if value and value:GetAttribute("_END_VALUE") ~= nil then
						properties[value] = { parent = parent, ordinal = step.Index }
					end
				end
			end
			continue
		end
		local branch = tree[first]
		local action = row.Action or "Emit"
		local done = seen[action]
		if not done then
			done = {}
			seen[action] = done
		end
		local last = row.Mode == "Exact" and first or branch.last
		local i = first
		while i <= last do
			local node = tree[i]
			if node.kind ~= "Group" and not done[i] and
				(row.Mode ~= "Selected" or i == first or eventEmit.isNative(node.instance)) then
				done[i] = true
				add(node, action, row.Count)
			end
			i = if row.Mode == "Selected" and i > first then node.last + 1 else i + 1
		end
	end
	for value, info in properties do
		if not (seen.Emit and seen.Emit[info.parent.last]) then
			add({ instance = value, kind = "Property", ordinal = info.ordinal }, "Emit", nil)
		end
	end
end

local function positive(value, fallback, random)
	if typeof(value) == "NumberRange" then
		value = random and random:NextNumber(value.Min, value.Max) or value.Max
	end
	local n = tonumber(value)
	return if n and n == n and math.abs(n) < math.huge then math.max(n, 0) else fallback
end

local function seedFor(key)
	local seed = 0
	for i = 1, #key do seed = (seed * 31 + key:byte(i)) % 2147483647 end
	return seed
end

local function originAt(emitter, time, cache)
	local parent = emitter.Parent
	local attachment = parent and parent:IsA("Attachment") and not parent:IsA("Bone") and parent
	local part = if attachment then attachment.Parent else parent
	if not part or not part:IsA("BasePart") then return end

	local raw = require("rawState").Timeline
	local timeline = require("state").Timeline
	if not cache.properties then
		cache.properties, cache.frames = {}, {}
		cache.loopEnd = if timeline:IsLooping() then timeline:GetPlaybackEndTime() else nil
		for motor, bucket in raw.Keyframes do
			if type(motor) == "table" and motor.IsEclipseProperty and motor.PropertyId == "CFrame"
				and motor.Parent and motor:GetAttribute("Enabled") ~= false and not motor:GetAttribute("EclipseDisabled")
				and next(bucket) and not require("target").hasChild(bucket) then
				cache.properties[motor.Rig] = motor
			end
		end
	end

	local function sample(item)
		local property = cache.properties[item]
		local motor = raw.MotorByPart[item]
		if not property and not motor then return item.CFrame end
		local samples = cache.frames[item] or {}
		cache.frames[item] = samples
		if samples[time] then return samples[time] end
		local frame
		if property then
			frame = require("properties").evaluate(property, raw.Keyframes[property], time, cache.loopEnd)
		elseif typeof(motor) == "Instance" and motor:IsA("Motor6D") and motor.Enabled and not motor:GetAttribute("EclipseDisabled") then
			if not cache.evaluator then
				cache.evaluator = require("parenting").newEvaluator(
					{}, require("policy").activeTracks(raw.Keyframes), raw.DefaultPose, raw.DefaultWorldPose,
					raw.ParentingDefaults, function(joint, at)
						return timeline:EvaluateMotorC0(joint, at, nil, cache.loopEnd)
					end, cache.loopEnd
				)
			end
			frame = cache.evaluator.parentAt(motor, time)
		end
		samples[time] = if typeof(frame) == "CFrame" then frame else item.CFrame
		return samples[time]
	end

	local frame = sample(part)
	return if attachment then frame * sample(attachment) else frame
end

local function addNative(self, source, time, speed, amount, seed, continuous)
	local random = Random.new(seed)
	local count = math.clamp(math.floor(amount or positive(source:GetAttribute("EmitCount"), 1, random)), 0, 100000)
	local start = time
	if not continuous then
		start += positive(source:GetAttribute("EmitDelay"), 0, random) / speed
	end
	local function append(n, duration, perTick)
		if n > 0 then
			table.insert(self.native, {
				emitter = source, start = start, count = n, duration = duration,
				burst = particles.burst, clearBurst = rollLock.clear, origin = originAt, perTick = perTick,
			})
		end
	end
	if not continuous then append(count, 0) end
	local duration = continuous or positive(source:GetAttribute("EmitDuration"), 0, random) / speed
	local scale = positive(source:GetAttribute("ArcClockTimeScale"), source.TimeScale)
	local rate = source.Rate * math.clamp(scale, 0, 1) * speed
	if duration > 0 and rate > 0 then
		local ticks = math.min(math.ceil(duration * rate - 1e-6) - 1, 1000000000)
		local multiple = not continuous and source:GetAttribute("EmitMode") == "Burst" and count or 1
		if ticks > 0 and multiple > 0 then append(ticks, ticks / rate, multiple) end
	end
end

local function disconnect(self)
	for _, connection in self.connections do connection:Disconnect() end
	table.clear(self.connections)
end

local function clear(self)
	for job, handle in self.active do
		handle:Cancel()
		self.active[job] = nil
	end
	self.time, self.playing, self.nextJob = nil, nil, 1
end

function eventEmit.new()
	local self = setmetatable({
		connections = {}, native = {}, emitters = {}, jobs = {}, active = {}, nextJob = 1,
	}, eventEmit)
	local function dirty() self.dirty = true end
	self.unwatch = organization.subscribe(dirty)
	self.pref = preferences.subscribe(function(name)
		if name == "DefaultFPS" or name == "VFXFollowsFPS" then dirty() end
	end)
	return self
end

local function watch(self, rig, tree, hidden)
	local function dirty() self.dirty = true end
	local function connect(signal, callback)
		table.insert(self.connections, signal:Connect(callback))
	end
	local function changed(item)
		if self.dirty then return end
		if item.Name == "PartIcleProperties" or item:GetAttribute("ArcHidden") == true then
			if not bridge.IsRuntime(item) then dirty() end
		elseif not excluded(item) then
			dirty()
		end
	end
	connect(rig.DescendantAdded, changed)
	connect(rig.DescendantRemoving, changed)
	connect(rig.AncestryChanged, dirty)
	for _, item in hidden do
		connect(item:GetAttributeChangedSignal("ArcHidden"), dirty)
	end
	for _, node in tree do
		local item = node.instance
		connect(item:GetPropertyChangedSignal("Name"), dirty)
		connect(item.AttributeChanged, function(name)
			if name:sub(1, 8) == "ArcClock" or name:sub(1, 7) == "Eclipse" then return end
			if node.kind ~= "Group" or name == "ArcHidden" or name:sub(1, 8) == "EmitLoop" then dirty() end
		end)
		if item:IsA("ParticleEmitter") then
			connect(item:GetPropertyChangedSignal("Rate"), dirty)
		end
		local config = item:FindFirstChild("PartIcleProperties")
		if config then connect(config.AttributeChanged, dirty) end
	end
end

local function addJob(self, node, event, fps, offset, count, span)
	local source, kind = node.instance, node.kind
	local speed = events.speed(event, fps)
	local time = event.Frame / fps + offset / speed
	local seed = seedFor(event.Id .. "/" .. node.ordinal .. "/" .. source.Name .. "/" .. offset)
	if kind == "Particles" then
		addNative(self, source, time, speed, count, seed, span)
		return
	end
	local realtime = kind == "Configured" and not configured.canAdvance(source)
	local job = {
		source = source, start = time, kind = kind, realtime = realtime,
		options = { Manual = not realtime, Seed = seed, Speed = speed, Count = count, Event = true },
	}
	if span then
		job.stop = time + span
		job.options.Hold = span * speed
	elseif kind == "Light" then
		local delay = positive(source:GetAttribute("EmitDelay"), 0)
		local duration = positive(source:GetAttribute("EmitDuration"), positive(source:GetAttribute("EffectDuration"), 0.25))
		job.start += delay / speed
		job.stop = job.start + duration / speed
	end
	table.insert(self.jobs, job)
end

local function compile(self, rig, track, fps)
	local sorted = {}
	for _, event in track.Events do
		if event.Enabled ~= false and event.Emits and #event.Emits > 0 then
			table.insert(sorted, event)
		end
	end
	if #sorted == 0 then return end
	table.sort(sorted, function(a, b) return a.Frame < b.Frame end)
	local hidden = {}
	local tree = indexTree(rig, hidden)
	watch(self, rig, tree, hidden)
	local enabled = {}
	for _, event in sorted do
		eachTarget(tree, event.Emits, function(node, action, count)
			if action == "Emit" then
				node.offsets = node.offsets or fx.emitLoop.chain(node.instance, rig)
				for _, offset in node.offsets do
					addJob(self, node, event, fps, offset, count)
				end
			else
				local previous = enabled[node]
				if previous and event.Frame > previous.Frame then
					addJob(self, node, previous, fps, 0, nil, (event.Frame - previous.Frame) / fps)
				end
				enabled[node] = action == "Enable" and event or nil
			end
		end)
	end
	for node, event in enabled do
		addJob(self, node, event, fps, 0, nil, 1e6)
	end
end

function eventEmit:prepare(fps, enabled)
	local revision = events.emitRevision()
	if self.enabled == enabled and self.fps == fps and self.revision == revision and not self.dirty then return false end
	local changed = #self.jobs > 0 or #self.native > 0
	self.enabled, self.fps, self.revision, self.dirty = enabled, fps, revision, false
	disconnect(self)
	clear(self)
	self.native = {}
	table.clear(self.emitters)
	table.clear(self.jobs)
	if enabled then
		for rig, track in events.all() do
			if not track.ProjectSubtitles and rig.Parent and events.isEnabled(track) then
				compile(self, rig, track, fps)
			end
		end
		table.sort(self.jobs, function(a, b) return a.start < b.start end)
		table.sort(self.native, function(a, b) return a.start < b.start end)
		for _, row in self.native do self.emitters[row.emitter] = true end
	end
	return changed or #self.jobs > 0 or #self.native > 0
end

local function advance(handle, delta)
	local ok, problem = pcall(handle.Advance, handle, delta)
	if not ok then
		handle:Cancel()
		warn("[Eclipse FX] " .. tostring(problem))
	end
end

local function startJob(job, age)
	local source = job.source
	if job.kind == "Light" then
		local light = source:Clone()
		if not light then return end
		light:ClearAllChildren()
		light:SetAttribute("EclipseEmitRuntime", true)
		light.Archivable = false
		light.Enabled = true
		light.Parent = source.Parent
		return { Cancel = function() light:Destroy() end }
	end
	local handle = bridge.Emit(source, job.options)
	if not job.realtime then advance(handle, age) end
	if not job.realtime and handle.Completed and age > 0 then job.expired = age end
	if not handle.Cancelled and not handle.Completed then return handle end
end

local function launch(self, job, age)
	local ok, handle = pcall(startJob, job, age)
	if ok then
		self.active[job] = handle
	else
		warn("[Eclipse FX] " .. tostring(handle))
	end
end

function eventEmit:step(now, playing, allowed)
	if not allowed or #self.jobs == 0 then
		if self.time then clear(self) end
		return
	end
	if now == self.time and playing == self.playing then return end
	local last = self.time
	if last and now < last - 1e-7 then clear(self) end
	for job, handle in self.active do
		if not job.source.Parent or job.stop and now >= job.stop or job.realtime and not playing then
			handle:Cancel()
			self.active[job] = nil
		else
			if handle.Advance and not job.realtime then advance(handle, math.max(0, now - last)) end
			if not job.realtime and handle.Completed and now > job.start then job.expired = now - job.start end
			if handle.Completed or handle.Cancelled then self.active[job] = nil end
		end
	end
	if playing and self.time and not self.playing then
		for i = self.nextJob - 1, 1, -1 do
			local job = self.jobs[i]
			if job.start < self.time - 1e-7 then break end
			if job.realtime and job.source.Parent and (not job.stop or now < job.stop) then
				launch(self, job, math.max(0, now - job.start))
			end
		end
	end
	while self.nextJob <= #self.jobs do
		local job = self.jobs[self.nextJob]
		if job.start > now + 1e-7 then break end
		self.nextJob += 1
		if not job.source.Parent or job.stop and now >= job.stop then continue end
		local age = math.max(0, now - job.start)
		if job.expired and age >= job.expired then continue end
		if job.realtime and (not playing or age > math.max(0.25, now - (self.time or now))) then continue end
		launch(self, job, age)
	end
	self.time, self.playing = now, playing
end

function eventEmit:destroy()
	clear(self)
	disconnect(self)
	self.unwatch()
	self.pref()
	table.clear(self.native)
	table.clear(self.emitters)
	table.clear(self.jobs)
end

return eventEmit
