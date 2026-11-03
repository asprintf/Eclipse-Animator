-- riftkuro & seven (from the VFX plugin Arc)
local userInputService = require(script.Parent.Parent.Utility.inputHub)

local Drawer = require(script.Parent.Drawer)
local MeshView = require(script.Parent.MeshView)
local Slider = require(script.Parent.Slider)

local MeshDrawer = Drawer.extend()

MeshDrawer.title = "Mesh"
MeshDrawer.rotateSpeed = math.rad(0.5)
MeshDrawer.wheelStep = 1.15
MeshDrawer.noIdText = "No mesh id"

function MeshDrawer.new(frame: Frame, root: GuiObject, group: { any }, parts)
	local self = setmetatable({}, MeshDrawer)

	Drawer.init(self, frame, root, group, frame.Header.CloseMesh)

	self.catalog = parts.catalog
	self.inserter = parts.inserter
	self.view = MeshView.new(frame.Preview.View)
	self.orbitButton = frame.Preview.OrbitMesh
	self.slider = Slider.new(frame.ZoomTrack)
	self.resetButton = frame.ResetMeshView
	self.titleLabel = frame.Header.Title
	self.nameLabel = frame.MeshName
	self.infoLabel = frame.Info
	self.idBox = frame.MeshId
	self.targetLabel = frame.Target
	self.insertButton = frame.Actions.InsertMesh
	self.entry = nil
	self.rotating = false
	self.lastPoint = Vector2.zero
	self.actions = {}

	self:bind()
	self:syncSlider()

	return self
end

function MeshDrawer:isPressInput(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

function MeshDrawer:isMoveInput(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch
end

function MeshDrawer:bind()
	self:connect(self.orbitButton.InputBegan, function(input)
		if self:isPressInput(input) then
			self:beginRotate(Vector2.new(input.Position.X, input.Position.Y))
		end
	end)

	self:connect(self.orbitButton.InputChanged, function(input)
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			self:zoomBy(input.Position.Z)
		end
	end)

	self:connect(userInputService.InputChanged, function(input)
		if self.rotating and self:isMoveInput(input) then
			self:rotateTo(Vector2.new(input.Position.X, input.Position.Y))
		end
	end)

	self:connect(userInputService.InputEnded, function(input)
		if self:isPressInput(input) then
			self:endRotate()
		end
	end)

	self.slider:setChangedHandler(function(value)
		self.view:setZoomAlpha(value)
	end)

	self:connect(self.resetButton.Activated, function()
		self:resetView()
	end)

	self:connect(self.insertButton.Activated, function()
		self:run("insert")
	end)

	self:connect(self.idBox.Focused, function()
		self.idBox.SelectionStart = 1
		self.idBox.CursorPosition = #self.idBox.Text + 1
	end)
end

function MeshDrawer:setActions(actions)
	self.actions = actions
end

function MeshDrawer:run(name: string)
	local action = self.actions[name]

	if action and self.entry then
		action(self.entry)
	end
end

function MeshDrawer:getEntry()
	return self.entry
end

function MeshDrawer:getView()
	return self.view
end

function MeshDrawer:getSlider()
	return self.slider
end

function MeshDrawer:isRotating(): boolean
	return self.rotating
end

function MeshDrawer:syncSlider()
	self.slider:setValue(self.view:getZoomAlpha(), true)
end

function MeshDrawer:beginRotate(point: Vector2)
	self.rotating = true
	self.lastPoint = point
end

function MeshDrawer:rotateTo(point: Vector2)
	local delta = point - self.lastPoint
	local speed = MeshDrawer.rotateSpeed

	self.lastPoint = point
	self.view:rotate(-delta.X * speed, delta.Y * speed)
end

function MeshDrawer:endRotate()
	self.rotating = false
end

function MeshDrawer:zoomBy(steps: number)
	self.view:setZoom(self.view:getZoom() * MeshDrawer.wheelStep ^ steps)
	self:syncSlider()
end

function MeshDrawer:resetView()
	self.view:reset()
	self:syncSlider()
end

function MeshDrawer:refreshDetails()
	local entry = self.entry

	if not entry then
		return
	end

	self.titleLabel.Text = MeshDrawer.title
	self.nameLabel.Text = entry.name
	self.infoLabel.Text = self.catalog:describe(entry)
	self.idBox.Text = if entry.meshId ~= "" then entry.meshId else MeshDrawer.noIdText
end

function MeshDrawer:refresh()
	if not self.entry or not self:isOpen() then
		return
	end

	self.targetLabel.Text = self.inserter:getTargetText()
end

function MeshDrawer:open(entry)
	local changed = self.entry ~= entry

	self.entry = entry
	self:show(entry.key)
	self.view:setSource(entry.source)

	if changed then
		self:resetView()
	end

	self:refreshDetails()
	self:refresh()
end

function MeshDrawer:close()
	self.rotating = false
	self.slider:stop()
	self.view:setSource(nil)
	self:hide()
end

function MeshDrawer:destroy()
	self.actions = {}
	Drawer.destroy(self)
	self.slider:destroy()
	self.view:destroy()
	self.entry = nil
end

return MeshDrawer
