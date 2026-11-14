-- riftkuro & seven (from the VFX plugin Arc)
local function frameProbeConnect(label, signal, callback)
	local active = shared.EclipseFrameProbe
	if active then
		return active.connect(label, signal, callback)
	end

	return signal:Connect(callback)
end
local runService = game:GetService("RunService")

local Drawer = require(script.Parent.Drawer)
local flipbookTiming = require(script.Parent.flipbookTiming)

local FlipbookViewer = Drawer.extend()

FlipbookViewer.watched = { "Texture", "FlipbookLayout", "FlipbookFramerate", "FlipbookMode", "Lifetime", "Name" }
FlipbookViewer.rateText = "%d fps"
FlipbookViewer.stillText = "still frames"
FlipbookViewer.playText = "Play"
FlipbookViewer.pauseText = "Pause"
FlipbookViewer.noLayoutText = "Layout: None"

function FlipbookViewer.new(frame: Frame, root: GuiObject, templates: Instance, group: { any })
	local self = setmetatable({}, FlipbookViewer)

	Drawer.init(self, frame, root, group, frame.Header.CloseFlipbook)

	self.templates = templates
	self.sheet = frame.Sheet
	self.cell = frame.Cell
	self.info = frame.Info
	self.playButton = frame.Controls.PlayFlipbook
	self.hint = frame.Controls.Hint
	self.lines = {}
	self.emitter = nil
	self.grid = 1
	self.frameIndex = 0
	self.direction = 1
	self.playing = true
	self.elapsed = 0
	self.heartbeat = nil
	self.emitterConnections = {}

	self:bind()

	return self
end

function FlipbookViewer:bind()
	local controls = self.frame.Controls

	self:connect(self.playButton.Activated, function()
		self:setPlaying(not self.playing)
	end)

	self:connect(controls.StepBack.Activated, function()
		self:setPlaying(false)
		self:step(-1)
	end)

	self:connect(controls.StepForward.Activated, function()
		self:setPlaying(false)
		self:step(1)
	end)
end

function FlipbookViewer:getFrameCount(): number
	return self.grid * self.grid
end

function FlipbookViewer:getEmitterRate(): number
	return if self.emitter then flipbookTiming.getEmitterRate(self.emitter) else 0
end

function FlipbookViewer:getRate(): number
	return flipbookTiming.getPreviewRate(self:getEmitterRate())
end

function FlipbookViewer:getRateText(): string
	local rate = self:getEmitterRate()

	if rate <= 0 then
		return FlipbookViewer.stillText
	end

	return string.format(FlipbookViewer.rateText, math.max(1, math.round(rate)))
end

function FlipbookViewer:setPlaying(playing: boolean)
	self.playing = playing
	self.playButton.Label.Text = if playing then FlipbookViewer.pauseText else FlipbookViewer.playText
	self:updateHeartbeat()
end

function FlipbookViewer:updateHeartbeat()
	local needed = self:isOpen() and self.playing and self:getFrameCount() > 1

	if needed and not self.heartbeat then
		self.elapsed = 0

		self.heartbeat = frameProbeConnect("FlipbookViewer:94", runService.Heartbeat, function(delta)
			self:advance(delta)
		end)
	elseif not needed and self.heartbeat then
		self.heartbeat:Disconnect()
		self.heartbeat = nil
	end
end

function FlipbookViewer:advance(delta: number)
	local emitter = self.emitter

	if not emitter or not emitter.Parent then
		self:close()
		return
	end

	self.elapsed += delta

	local interval = 1 / self:getRate()

	if self.elapsed < interval then
		return
	end

	local steps = math.min(math.floor(self.elapsed / interval), self:getFrameCount())

	self.elapsed %= interval
	self:step(steps)
end

function FlipbookViewer:step(amount: number)
	local count = self:getFrameCount()
	local emitter = self.emitter

	if count <= 1 or not emitter then
		self.frameIndex = 0
		self:render()
		return
	end

	local mode = emitter.FlipbookMode

	if mode == Enum.ParticleFlipbookMode.Random and self.playing then
		self.frameIndex = math.random(0, count - 1)
	elseif mode == Enum.ParticleFlipbookMode.PingPong and self.playing then
		for _ = 1, math.abs(amount) do
			local nextIndex = self.frameIndex + self.direction

			if nextIndex >= count or nextIndex < 0 then
				self.direction = -self.direction
				nextIndex = self.frameIndex + self.direction
			end

			self.frameIndex = math.clamp(nextIndex, 0, count - 1)
		end
	else
		self.frameIndex = (self.frameIndex + amount) % count
	end

	self:render()
end

function FlipbookViewer:buildLines()
	for _, line in self.lines do
		line:Destroy()
	end

	table.clear(self.lines)

	for index = 1, self.grid - 1 do
		local horizontal = self.templates.GridLine:Clone()

		horizontal.Position = UDim2.fromScale(0, index / self.grid)
		horizontal.Size = UDim2.new(1, 0, 0, 1)
		horizontal.Parent = self.sheet.Lines
		table.insert(self.lines, horizontal)

		local vertical = self.templates.GridLine:Clone()

		vertical.Position = UDim2.fromScale(index / self.grid, 0)
		vertical.Size = UDim2.new(0, 1, 1, 0)
		vertical.Parent = self.sheet.Lines
		table.insert(self.lines, vertical)
	end
end

function FlipbookViewer:render()
	local emitter = self.emitter

	if not emitter then
		return
	end

	local grid = self.grid
	local count = self:getFrameCount()
	local index = math.clamp(self.frameIndex, 0, count - 1)
	local column = index % grid
	local row = math.floor(index / grid)
	local cellImage = self.cell.Image

	self.sheet.Image.Image = emitter.Texture
	self.sheet.Cursor.Visible = grid > 1
	self.sheet.Cursor.Position = UDim2.fromScale(column / grid, row / grid)
	self.sheet.Cursor.Size = UDim2.fromScale(1 / grid, 1 / grid)
	cellImage.Image = emitter.Texture
	cellImage.Size = UDim2.fromScale(grid, grid)
	cellImage.Position = UDim2.fromScale(-column, -row)

	if grid > 1 then
		self.info.Text = string.format("Frame %d / %d   %s", index + 1, count, self:getRateText())
		self.hint.Text = emitter.FlipbookMode.Name
	else
		self.info.Text = "Single image"
		self.hint.Text = FlipbookViewer.noLayoutText
	end
end

function FlipbookViewer:refresh()
	local emitter = self.emitter

	if not emitter then
		return
	end

	local grid = flipbookTiming.getGrid(emitter.FlipbookLayout)

	if grid ~= self.grid then
		self.grid = grid
		self.frameIndex = 0
		self.direction = 1
		self:buildLines()
	end

	self.frame.Header.Title.Text = "Flipbook: " .. emitter.Name
	self:render()
	self:updateHeartbeat()
end

function FlipbookViewer:unwatch()
	for _, connection in self.emitterConnections do
		connection:Disconnect()
	end

	table.clear(self.emitterConnections)
end

function FlipbookViewer:open(options)
	local emitter = options.emitter

	self:unwatch()
	self:show(options.owner)

	self.emitter = emitter
	self.grid = 0
	self.playing = true
	self.playButton.Label.Text = FlipbookViewer.pauseText

	for _, name in FlipbookViewer.watched do
		table.insert(self.emitterConnections, emitter:GetPropertyChangedSignal(name):Connect(function()
			self:refresh()
		end))
	end

	self:refresh()
end

function FlipbookViewer:toggle(options)
	if self:isOpen() and self.owner == options.owner then
		self:close()
		return
	end

	self:open(options)
end

function FlipbookViewer:close()
	self:unwatch()
	self.emitter = nil
	self:hide()
	self:updateHeartbeat()
end

function FlipbookViewer:destroy()
	for _, line in self.lines do
		line:Destroy()
	end

	table.clear(self.lines)
	Drawer.destroy(self)
end

return FlipbookViewer
