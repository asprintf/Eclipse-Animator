-- riftkuro & seven (from the VFX plugin Arc)
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end
local runService = game:GetService("RunService")

local flipbookTiming = require(script.Parent.flipbookTiming)

local TexturePlayer = {}
TexturePlayer.__index = TexturePlayer

function TexturePlayer.new()
	local self = setmetatable({}, TexturePlayer)

	self.sprites = {}
	self.count = 0
	self.lifetime = flipbookTiming.defaultLifetime
	self.heartbeat = nil

	return self
end

function TexturePlayer:setLifetime(lifetime: number)
	self.lifetime = math.max(lifetime, flipbookTiming.minimumLifetime)
end

function TexturePlayer:getLifetime(): number
	return self.lifetime
end

function TexturePlayer:getRate(entry): number
	if entry.fps then
		return entry.fps
	end

	return flipbookTiming.getRate(entry.frames, entry.mode, entry.framerate, self.lifetime)
end

function TexturePlayer:getFrameAt(entry, elapsed: number): number
	return flipbookTiming.getIndexAt(entry.frames, entry.mode, self:getRate(entry), elapsed)
end

function TexturePlayer:getSpriteFrameAt(sprite, elapsed: number): number
	local entry = sprite:getEntry()
	local rate = sprite:getRate() or self:getRate(entry)

	return flipbookTiming.getIndexAt(sprite:getFrameCount(), entry.mode, rate, elapsed)
end

function TexturePlayer:isPlaying(sprite): boolean
	return self.sprites[sprite] ~= nil
end

function TexturePlayer:isRunning(): boolean
	return self.heartbeat ~= nil
end

function TexturePlayer:play(sprite)
	if not sprite:isAnimated() then
		self:stop(sprite)
		return
	end

	if not self.sprites[sprite] then
		self.count += 1
	end

	self.sprites[sprite] = os.clock()
	sprite:showFrame(0)
	self:updateHeartbeat()
end

function TexturePlayer:stop(sprite)
	if not self.sprites[sprite] then
		return
	end

	self.sprites[sprite] = nil
	self.count -= 1
	sprite:showPoster()
	self:updateHeartbeat()
end

function TexturePlayer:stopAll()
	for sprite in self.sprites do
		sprite:showPoster()
	end

	table.clear(self.sprites)
	self.count = 0
	self:updateHeartbeat()
end

function TexturePlayer:updateHeartbeat()
	local needed = self.count > 0

	if needed and not self.heartbeat then
		self.heartbeat = frameProbeConnect("TexturePlayer:95", runService.Heartbeat, function()
			self:update(os.clock())
		end)
	elseif not needed and self.heartbeat then
		self.heartbeat:Disconnect()
		self.heartbeat = nil
	end
end

function TexturePlayer:update(now: number)
	for sprite, started in self.sprites do
		if sprite:getEntry() then
			sprite:showFrame(self:getSpriteFrameAt(sprite, now - started))
		end
	end
end

function TexturePlayer:destroy()
	self:stopAll()
end

return TexturePlayer
