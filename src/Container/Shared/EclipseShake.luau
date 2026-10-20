-- riftkuro

return function(env, libraries)
	env = env or {}
	local run = (env.game or game):GetService("RunService")
	local clock = env.time or (env.os or os).clock
	local random = (env.Random or Random).new()
	local bound = {}
	local sequence = 0
	local zero = Vector3.zero
	local modulus = 4294967296
	local settings = {
		Amplitude = 1,
		Frequency = 1,
		FadeInTime = 1,
		FadeOutTime = 1,
		SustainTime = 0,
		Sustain = false,
		PositionInfluence = Vector3.one,
		RotationInfluence = Vector3.one,
	}
	local methods = {}
	local objectType = { __index = methods }

	local function finite(value, fallback)
		if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then
			return fallback
		end
		return value
	end

	local function seconds(value)
		return math.max(0, finite(value, 0))
	end

	local function smooth(value)
		value = math.clamp(value, 0, 1)
		return value * value * value * (value * (value * 6 - 15) + 10)
	end

	local function controlPoint(seed, cell, channel)
		local word = (seed + (cell % modulus) * 67 + channel * 104729) % modulus
		word = bit32.bxor(word, bit32.lshift(word, 13))
		word = (word * 1664525 + 1013904223) % modulus
		word = bit32.bxor(word, bit32.rshift(word, 17))
		word = (word * 1664525 + 1013904223) % modulus
		return word / 2147483647.5 - 1
	end

	local function channelAt(seed, phase, channel)
		local cell = math.floor(phase)
		local blend = smooth(phase - cell)
		local first = controlPoint(seed, cell, channel)
		return first + (controlPoint(seed, cell + 1, channel) - first) * blend
	end

	local function vectorAt(seed, phase, first)
		return Vector3.new(
			channelAt(seed, phase, first),
			channelAt(seed, phase + 0.37, first + 1),
			channelAt(seed, phase + 0.73, first + 2)
		)
	end

	local function influence(value)
		if typeof(value) ~= "Vector3" then
			return zero
		end
		return Vector3.new(finite(value.X, 0), finite(value.Y, 0), finite(value.Z, 0))
	end

	local function gainAt(self, elapsed)
		if elapsed < 0 then
			return 0, false
		end
		local attack = seconds(self.FadeInTime)
		local attackGain = attack == 0 and 1 or smooth(elapsed / attack)
		local release = self.releaseAt
		local level = self.releaseGain
		if release == nil then
			if self.Sustain then
				return attackGain, false
			end
			release = attack + seconds(self.SustainTime)
			level = 1
		end
		if elapsed < release then
			return attackGain, false
		end
		local duration = seconds(self.FadeOutTime)
		if duration == 0 or elapsed >= release + duration then
			return 0, true
		end
		return level * (1 - smooth((elapsed - release) / duration)), false
	end

	local function disconnect(self)
		local pending = self.subscriptions
		self.subscriptions = {}
		for release in pending do
			release()
		end
	end

	local function stop(self)
		self.active = false
		disconnect(self)
	end

	local function start(self)
		if self.disposed then
			return
		end
		self.origin = finite(self.TimeFunction(), 0)
		self.releaseAt, self.releaseGain = nil, nil
		self.active = true
	end

	local function releaseSustain(self)
		if not self.active or self.releaseAt ~= nil then
			return
		end
		local elapsed = seconds(self.TimeFunction() - self.origin)
		local gain = gainAt(self, elapsed)
		self.releaseAt, self.releaseGain = elapsed, gain
		self.Sustain = false
	end

	local function update(self)
		if not self.active then
			return zero, zero, true
		end
		local now = finite(self.TimeFunction(), self.origin)
		local elapsed = now - self.origin
		local gain, finished = gainAt(self, elapsed)
		if finished then
			stop(self)
			return zero, zero, true
		end
		local interval = math.abs(finite(self.Frequency, 0))
		local phase = interval > 0 and finite(elapsed / interval, 0) or 0
		local scale = interval > 0 and finite(self.Amplitude, 0) * gain * 0.5 or 0
		local seed = math.floor(finite(self.Seed, 0)) % modulus
		return vectorAt(seed, phase, 1) * influence(self.PositionInfluence) * scale,
			vectorAt(seed, phase, 4) * influence(self.RotationInfluence) * scale,
			false
	end

	local function dispatch(self, callback)
		local position, rotation, finished = update(self)
		local ok, issue = pcall(callback, position, rotation, finished)
		if not ok then
			stop(self)
			error(issue, 0)
		end
	end

	local function onSignal(self, signal, callback)
		assert(not self.disposed, "Cannot connect a destroyed EclipseShake")
		assert(type(callback) == "function", "EclipseShake callback must be a function")
		local connection = signal:Connect(function()
			dispatch(self, callback)
		end)
		self.subscriptions[function()
			connection:Disconnect()
		end] = true
		return connection
	end

	local function bindRender(self, name, priority, callback)
		assert(not self.disposed, "Cannot bind a destroyed EclipseShake")
		assert(type(callback) == "function", "EclipseShake callback must be a function")
		if bound[name] then
			bound[name]()
		end
		local release
		release = function()
			self.subscriptions[release] = nil
			if bound[name] == release then
				bound[name] = nil
				run:UnbindFromRenderStep(name)
			end
		end
		run:BindToRenderStep(name, priority, function()
			dispatch(self, callback)
		end)
		bound[name] = release
		self.subscriptions[release] = true
	end

	local function create(seed)
		local self = setmetatable({
			Seed = finite(seed, random:NextInteger(0, 2147483647)),
			TimeFunction = clock,
			origin = 0,
			active = false,
			disposed = false,
			subscriptions = {},
		}, objectType)
		for key, value in settings do
			self[key] = value
		end
		return self
	end

	local function clone(self)
		local copy = create(self.Seed)
		for key in settings do
			copy[key] = self[key]
		end
		copy.TimeFunction = self.TimeFunction
		return copy
	end

	local function destroy(self)
		stop(self)
		self.disposed = true
	end

	local function isShaking(self)
		return self.active
	end

	local function distanceScale(value, distance)
		distance = math.max(1, math.abs(finite(distance, 1)))
		return value / distance / distance
	end

	local function renderName()
		sequence += 1
		return "EclipseShake_" .. tostring(sequence)
	end

	methods.Start = start
	methods.Stop = stop
	methods.Update = update
	methods.StopSustain = releaseSustain
	methods.IsShaking = isShaking
	methods.OnSignal = onSignal
	methods.BindToRenderStep = bindRender
	methods.Clone = clone
	methods.Destroy = destroy

	return { new = create, InverseSquare = distanceScale, NextRenderName = renderName }
end
