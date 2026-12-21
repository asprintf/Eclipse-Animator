-- riftkuro & seven (from the VFX plugin Arc)
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end
local runService = game:GetService("RunService")

local configuration = require(script.Parent.Parent.Utility.configuration)
local ParticleSnapshot = require(script.Parent.ParticleSnapshot)

local ParticleClock = {}
ParticleClock.__index = ParticleClock

ParticleClock.epsilon = 1 / 240
ParticleClock.startWindow = 0.25
ParticleClock.timeScaleAttribute = "ArcClockTimeScale"
ParticleClock.transparencyAttribute = "ArcClockTransparency"
ParticleClock.enabledAttribute = "ArcClockEnabled"
ParticleClock.overridden = { TimeScale = true, Enabled = true }

function ParticleClock.repair(emitter: Instance)
	if not emitter:IsA("ParticleEmitter") then
		return
	end

	local storedTimeScale = emitter:GetAttribute(ParticleClock.timeScaleAttribute)
	local storedTransparency = emitter:GetAttribute(ParticleClock.transparencyAttribute)

	if typeof(storedTimeScale) == "number" then
		emitter.TimeScale = storedTimeScale
	end

	if typeof(storedTransparency) == "NumberSequence" then
		emitter.Transparency = storedTransparency
	end

	local storedEnabled = emitter:GetAttribute(ParticleClock.enabledAttribute)

	if typeof(storedEnabled) == "boolean" then
		emitter.Enabled = storedEnabled
	end

	emitter:SetAttribute(ParticleClock.timeScaleAttribute, nil)
	emitter:SetAttribute(ParticleClock.transparencyAttribute, nil)
	emitter:SetAttribute(ParticleClock.enabledAttribute, nil)
end

function ParticleClock.recover(root: Instance)
	ParticleSnapshot.recover()

	for _, descendant in root:GetDescendants() do
		if descendant:IsA("ParticleEmitter") and descendant:GetAttribute(ParticleClock.timeScaleAttribute) ~= nil then
			ParticleClock.repair(descendant)
		end
	end
end

function ParticleClock.repairAll(root: Instance)
	for _, descendant in root:GetDescendants() do
		if descendant:IsA("ParticleEmitter") then
			ParticleClock.repair(descendant)
		end
	end
end

function ParticleClock.countBefore(event, time: number): number
	local count = math.max(0, math.round(event.count))

	if count == 0 or time <= event.start then
		return 0
	end

	if event.duration <= 0 then
		return count
	end

	local exact = count * (time - event.start) / event.duration

	return math.clamp(math.ceil(exact - 1e-9) - 1, 0, count)
end

function ParticleClock.new()
	local self = setmetatable({}, ParticleClock)

	self.tracks = {}
	self.order = {}
	self.connection = nil
	self.targetProvider = nil
	self.eventsProvider = nil
	self.playingProvider = nil
	self.frameDurationProvider = nil
	self.scrubbingProvider = nil
	self.poseSampler = nil
	self.settledHandler = nil
	self.snapshot = ParticleSnapshot.new()
	self.renderConnection = nil
	self.dirty = true
	self.wasPlaying = false
	self.lastTarget = nil
	self.lastAdvance = 0
	self.frozenValid = false

	self.snapshot:setSampler(function(emitter, time)
		if self.poseSampler then
			self.poseSampler(emitter, time)
		end
	end)

	self.snapshot:setRestorer(function()
		if self.settledHandler then
			self.settledHandler()
		end
	end)

	return self
end

function ParticleClock:setPoseSampler(sampler: ((ParticleEmitter, number) -> ())?)
	self.poseSampler = sampler
end

function ParticleClock:setScaleSampler(sampler)
	self.snapshot:setScaleSampler(sampler)
end

function ParticleClock:setSettledHandler(handler: (() -> ())?)
	self.settledHandler = handler
end

function ParticleClock:isCatchingUp(): boolean
	return false
end

function ParticleClock:setTargetProvider(provider: () -> number)
	self.targetProvider = provider
end

function ParticleClock:setEventsProvider(provider: () -> { any })
	self.eventsProvider = provider
end

function ParticleClock:setPlayingProvider(provider: () -> boolean)
	self.playingProvider = provider
end

function ParticleClock:setFrameDurationProvider(provider: () -> number)
	self.frameDurationProvider = provider
end

function ParticleClock:setScrubbingProvider(provider: () -> boolean)
	self.scrubbingProvider = provider
end

function ParticleClock:isPlaying(): boolean
	return self.playingProvider ~= nil and self.playingProvider()
end

function ParticleClock:getTarget(): number
	return if self.targetProvider then self.targetProvider() else 0
end

function ParticleClock:getTolerance(): number
	local frameDuration = if self.frameDurationProvider then self.frameDurationProvider() else 1 / 60
	return frameDuration + ParticleClock.epsilon
end

function ParticleClock:isControlling(emitter: Instance): boolean
	return self.tracks[emitter] ~= nil
end

function ParticleClock:isOverriding(emitter: Instance, name: string): boolean
	return ParticleClock.overridden[name] == true and self.tracks[emitter] ~= nil
end

function ParticleClock:getOriginal(emitter: Instance, name: string)
	local track = self.tracks[emitter]
	return track and track.original[name]
end

function ParticleClock:setOriginal(emitter: Instance, name: string, value)
	local track = self.tracks[emitter]

	if track then
		track.original[name] = value
	end
end

function ParticleClock:start(emitters: { ParticleEmitter })
	self:stop(true)

	for _, emitter in emitters do
		if emitter.Parent and emitter:IsA("ParticleEmitter") and not self.tracks[emitter] then
			ParticleClock.repair(emitter)
			emitter:SetAttribute(ParticleClock.timeScaleAttribute, emitter.TimeScale)
			emitter:SetAttribute(ParticleClock.enabledAttribute, emitter.Enabled)

			local track = {
				emitter = emitter,
				original = {
					TimeScale = emitter.TimeScale,
					Enabled = emitter.Enabled,
				},
				restEnabled = emitter.Enabled,
				events = {},
				progress = {},
			}

			self.tracks[emitter] = track
			table.insert(self.order, track)
			emitter.TimeScale = 0
			emitter.Enabled = false
			emitter:Clear()
		end
	end

	self.dirty = true
	self.wasPlaying = false
	self.lastTarget = nil
	self.lastAdvance = 0
	self.frozenValid = false
	self.connection = frameProbeConnect("ParticleClock:221", runService.Heartbeat, function()
		self:update()
	end)
	self.renderConnection = frameProbeConnect("ParticleClock:224", runService.RenderStepped, function(deltaTime)
		self.snapshot:setFrameTime(deltaTime)
	end)
end

function ParticleClock:invalidate()
	self.dirty = true
end

function ParticleClock:refreshEvents()
	self.dirty = false
	self.snapshot:requestPrebuild()

	local grouped = {}
	self.hasBursts = false
	for _, track in self.tracks do track.eventBurst = false end

	for _, event in (if self.eventsProvider then self.eventsProvider() else {}) do
		if self.tracks[event.emitter] then
			grouped[event.emitter] = grouped[event.emitter] or {}
			table.insert(grouped[event.emitter], event)
			if event.burst then
				self.tracks[event.emitter].eventBurst = true
				self.hasBursts = true
			end
		end
	end

	for emitter, track in self.tracks do
		track.events = grouped[emitter] or {}
		track.firstPending = 1
		track.ordered = true
		local last = -math.huge
		for _, event in track.events do
			if not (event.start >= last) then
				track.ordered = false
				break
			end
			last = event.start
		end
	end
end

function ParticleClock:getPlayScale(): number
	return math.min(configuration.Settings.playbackSpeed or 1, 1)
end

function ParticleClock:applyTimeScale(track, rate: number)
	local scale = track.original.TimeScale or 1
	local value = math.clamp(rate * (scale > 0 and scale or 1), 0, 1)

	if track.emitter.Parent and track.emitter.TimeScale ~= value then
		track.emitter.TimeScale = value
	end
end

function ParticleClock:skipTo(track, time: number)
	table.clear(track.progress)
	track.firstPending = 1

	for index, event in track.events do
		track.progress[index] = ParticleClock.countBefore(event, time)
	end
end

function ParticleClock:emitUntil(track, time: number)
	local first = track.firstPending or 1
	for index = first, #track.events do
		local event = track.events[index]
		if track.ordered and event.start > time then
			break
		end
		local count = math.max(0, math.round(event.count))
		local emitted = track.progress[index] or 0

		if emitted < count and time >= event.start then
			local goal = count

			if event.duration > 0 then
				goal = math.floor(count * math.clamp((time - event.start) / event.duration, 0, 1) + (event.burst and 1e-9 or 0))
			end

			if goal > emitted then
				pcall(function()
					if event.burst then
						track.clearBurst = event.clearBurst
						event.burst(track.emitter, (goal - emitted) * (event.perTick or 1))
					else
						track.emitter:Emit(goal - emitted)
					end
				end)

				track.progress[index] = goal
				emitted = goal
			end
		end
		if index == first and emitted >= count then
			first += 1
		end
	end
	track.firstPending = first
end

function ParticleClock:getLiveTracks()
	local tracks = {}

	for _, track in self.order do
		if track.emitter.Parent then
			table.insert(tracks, track)
		end
	end

	return tracks
end

function ParticleClock:limitTracks(tracks, before: number)
	local limited = {}

	for _, track in tracks do
		local events = {}

		for _, event in track.events do
			if event.start < before - (event.burst and 1e-7 or ParticleClock.epsilon) then
				table.insert(events, event)
			end
		end

		table.insert(limited, { emitter = track.emitter, events = events, before = before })
	end

	return limited
end

function ParticleClock:rebuild(target: number, playing: boolean, liveFrom: number?)
	local skipTime = if liveFrom and liveFrom < target then liveFrom else target

	for _, track in self.order do
		if track.clearBurst then
			track.clearBurst(track.emitter)
			track.clearBurst = nil
		end
		if track.emitter.Parent then
			track.emitter:Clear()
			self:applyTimeScale(track, 0)
		end

		self:skipTo(track, skipTime)
	end

	local scale = if playing then self:getPlayScale() else 0
	local tracks = self:getLiveTracks()

	if skipTime < target then
		tracks = self:limitTracks(tracks, skipTime)
	end

	local success, problem = pcall(function()
		self.snapshot:build(tracks, target, not playing, scale)
	end)

	if not success then
		warn(problem)
	end
end

function ParticleClock:isFrozen(): boolean
	return self.frozenValid and not self.wasPlaying
end

function ParticleClock:canFreeze(target: number, changed: boolean): boolean
	if not self.wasPlaying or not self.frozenValid or changed or self.lastTarget == nil then
		return false
	end

	return math.abs(target - self.lastTarget) <= self:getTolerance() + self.lastAdvance * 2
end

function ParticleClock:freeze(target: number)
	for _, track in self.order do
		if track.emitter.Parent then
			self:emitUntil(track, target)
			self:applyTimeScale(track, 0)
		end
	end

	self.snapshot:setTimeScale(0)
end

function ParticleClock:claimEnabled()
	for _, track in self.order do
		local emitter = track.emitter

		if emitter.Parent and emitter.Enabled then
			track.original.Enabled = true
			emitter.Enabled = false
			self.dirty = true
		end
	end
end

function ParticleClock:update()
	if #self.order == 0 then
		return
	end

	self:claimEnabled()

	local changed = self.dirty

	if changed then
		self:refreshEvents()
	end

	local refreshed = self.snapshot:consumeReady()
	local target = self:getTarget()
	local playing = self:isPlaying()
	local tolerance = self:getTolerance()
	local epsilon = if self.hasBursts then 1e-7 else ParticleClock.epsilon
	local moved = self.lastTarget == nil or math.abs(target - self.lastTarget) > epsilon
	local rewind = self.hasBursts and self.lastTarget ~= nil and target < self.lastTarget - epsilon

	if playing then
		local jumped = rewind or self.lastTarget ~= nil and target < self.lastTarget - tolerance
		local resumed = not self.wasPlaying and self.frozenValid and not changed and self.lastTarget ~= nil and math.abs(target - self.lastTarget) <= tolerance

		if (not self.wasPlaying and not resumed) or jumped or changed then
			local liveFrom = target

			if not self.wasPlaying and not jumped and self.lastTarget ~= nil and self.lastTarget <= target and target - self.lastTarget <= ParticleClock.startWindow then
				liveFrom = self.lastTarget
			end

			self:rebuild(target, true, liveFrom)
		end

		local scale = self:getPlayScale()

		for _, track in self.order do
			if track.emitter.Parent then
				self:applyTimeScale(track, scale)
				self:emitUntil(track, target)
			end
		end

		self.snapshot:setTimeScale(scale, self.snapshot:refreshFactors(target))
		self.lastAdvance = if self.wasPlaying and self.lastTarget then math.max(target - self.lastTarget, 0) else 0
		self.frozenValid = true
	elseif not rewind and self:canFreeze(target, changed) then
		self:freeze(target)
	elseif self.wasPlaying or moved or changed or (refreshed and not self.frozenValid) then
		self:rebuild(target, false)
		self.frozenValid = false
	end

	self.wasPlaying = playing
	self.lastTarget = target
end

function ParticleClock:stop(keepCache: boolean?)
	if self.connection then
		self.connection:Disconnect()
		self.connection = nil
	end

	if self.renderConnection then
		self.renderConnection:Disconnect()
		self.renderConnection = nil
	end

	for _, track in self.order do
		local emitter = track.emitter

		if track.clearBurst then
			track.clearBurst(track.emitter)
			track.clearBurst = nil
		end
		if emitter.Parent then
			emitter:Clear()
		end
		emitter.TimeScale = track.original.TimeScale or 1
		emitter.Enabled = track.restEnabled
		emitter:SetAttribute(ParticleClock.timeScaleAttribute, nil)
		emitter:SetAttribute(ParticleClock.transparencyAttribute, nil)
		emitter:SetAttribute(ParticleClock.enabledAttribute, nil)
	end

	if keepCache then
		self.snapshot:reset()
	else
		self.snapshot:destroy()
	end

	table.clear(self.tracks)
	table.clear(self.order)
	self.dirty = true
	self.wasPlaying = false
	self.lastTarget = nil
	self.lastAdvance = 0
	self.frozenValid = false
end

return ParticleClock
