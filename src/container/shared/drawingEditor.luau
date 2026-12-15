-- riftkuro

local drawing = require(script.Parent.drawing)
local editor = {}

function editor.new(deps)
	local refs, tool, history, picker, path =
		deps.refs, deps.Tool, deps.History, deps.Picker, deps.Path
	local input = game:GetService("UserInputService")
	local http = game:GetService("HttpService")
	local self = {
		brush = drawing.style(),
		mode = nil,
		shape = "Brush",
		depth = 12,
		smoothing = 35,
		duration = 12,
		onion = false,
		visible = false,
		advanced = false,
		layer = nil,
		selected = nil,
		stop = 1,
		connections = {},
		revision = 0,
	}
	self.brush.stops[2].color = self.brush.stops[1].color
	self.brush.gradient = "Linear"

	local function raw()
		return refs.State.Timeline:GetState()
	end

	local emptyDocument = drawing.empty()

	local function get()
		return raw().GreaseDrawings or emptyDocument
	end

	local function frame()
		return math.max(0, math.round(raw().CurrentTime * raw().FPS))
	end

	local function editable()
		assert(
			refs.Active()
				and not raw().Exporting
				and not raw().Playing
				and not refs.State.PhysicsSimulating,
			"Pause playback or simulation before editing drawings"
		)
	end

	local function layerOf(doc)
		for _, layer in doc.layers do
			if layer.id == self.layer then
				return layer
			end
		end

		return doc.layers[1]
	end

	local function ensure(doc)
		local layer = layerOf(doc)
		if not layer then
			layer = {
				id = http:GenerateGUID(false),
				name = "Layer 1",
				visible = true,
				locked = false,
				opacity = 1,
				keys = {},
			}
			table.insert(doc.layers, layer)
		end

		self.layer = layer.id
		assert(not layer.locked, "Unlock this drawing layer first")
		return layer
	end

	local function current(layer, create)
		local at = frame()
		for _, key in layer.keys do
			if key.frame == at then
				return key
			end
		end

		if not create then
			return drawing.keyAt(layer, at)
		end

		local key = { frame = at, duration = self.duration, strokes = {} }
		table.insert(layer.keys, key)
		table.sort(layer.keys, function(a, b)
			return a.frame < b.frame
		end)
		return key
	end

	function self:status(message)
		self.message = tostring(message):gsub("^.-:%d+: ", "")
		if self.onStatus then
			pcall(self.onStatus, self.message)
		end
	end

	function self:run(callback)
		local ok, err = xpcall(callback, debug.traceback)
		if not ok then
			self:cancel()
			self:status(tostring(err):match("^[^\n]+") or err)
			if deps.notify then
				deps.notify(self.message)
			end
		end

		return ok
	end

	function self:commit(label, mutate)
		editable()
		local state = raw()
		local before = drawing.copy(get())
		local after = drawing.copy(before)
		mutate(after)
		drawing.validate(after)

		local function restore(value)
			if raw() ~= state then
				return
			end

			state.GreaseDrawings = drawing.copy(value)
			refs.State.currentProjectSaved = false
			refs.State.Timeline._playbackEndAt = nil
			self.revision += 1
			self:refresh()
			self:step()
		end

		restore(after)
		history.record(function()
			restore(before)
		end, function()
			restore(after)
		end, label)
	end

	function self:addLayer()
		self:commit("Add drawing layer", function(doc)
			self.layer = http:GenerateGUID(false)
			table.insert(doc.layers, {
				id = self.layer,
				name = "Layer " .. (#doc.layers + 1),
				visible = true,
				locked = false,
				opacity = 1,
				keys = {},
			})
		end)
	end

	function self:newKey(duplicate)
		self:commit(duplicate and "Duplicate drawing" or "Add blank drawing", function(doc)
			local layer = ensure(doc)
			for _, key in layer.keys do
				assert(key.frame ~= frame(), "A drawing already starts at this frame")
			end

			local previous = drawing.keyAt(layer, frame())
			if duplicate and not previous then
				for _, key in layer.keys do
					if key.frame < frame() then
						previous = key
					end
				end
			end

			local key = current(layer, true)
			if duplicate and previous then
				key.strokes = drawing.copy(previous.strokes)
				for _, stroke in key.strokes do
					stroke.id = http:GenerateGUID(false)
				end
			end
		end)
	end

	function self:deleteKey()
		self:commit("Delete drawing", function(doc)
			local layer = ensure(doc)
			local key = current(layer, false)
			assert(key, "No drawing at the playhead")
			table.remove(layer.keys, table.find(layer.keys, key))
		end)
	end

	function self:seek(at)
		editable()
		self:cancel()
		local timeline = refs.State.Timeline
		if timeline.SeekToTime then
			timeline:SeekToTime(at / raw().FPS, function()
				return refs.State.currentRig
			end)
		else
			raw().CurrentTime = at / raw().FPS
			timeline:UpdatePlayhead()
		end

		self:refresh()
		self:step()
	end

	function self:applyBrush(all)
		self:commit("Change drawing brush", function(doc)
			local key = current(ensure(doc), false)
			assert(key, "Select a drawing first")
			local found = false
			for _, stroke in key.strokes do
				if all or stroke.id == self.selected then
					local space = stroke.style.space
					stroke.style = drawing.copy(self.brush)
					stroke.style.space = space
					found = true
				end
			end

			assert(found, "Select a stroke in the viewport first")
		end)
	end

	function self:cancel()
		self.pending = nil
		if self.releaseCamera then
			self.releaseCamera()
			self.releaseCamera, self.holdCamera = nil, nil
		end
		if self.preview then
			self.preview:destroy()
			self.preview = nil
		end
	end

	function self:setVisible(visible)
		if self.visible == visible then
			return
		end

		self.visible = visible
		self:cancel()
		if not visible then
			self.mode = nil
			self:closeColor()
		end

		self:refresh()
	end

	function self:isDrawing()
		return self.visible and self.mode ~= nil or self.pending ~= nil
	end

	local function mousePoint()
		return input:GetMouseLocation()
	end

	local function worldPoint(camera, point, origin, normal)
		return path.intersect(camera:ScreenPointToRay(point.X, point.Y), origin, normal)
	end

	function self:pick(point)
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end

		local layer = layerOf(get())
		if not layer or not layer.visible then
			return
		end

		local key = current(layer, false)
		if not key then
			return
		end

		local best, distance = nil, 14
		for _, stroke in key.strokes do
			for i = 2, #stroke.points do
				local cf = stroke.style.space == "Camera" and camera.CFrame or CFrame.identity
				local a = camera:WorldToScreenPoint(cf:PointToWorldSpace(stroke.points[i - 1]))
				local b = camera:WorldToScreenPoint(cf:PointToWorldSpace(stroke.points[i]))
				if a.Z <= 0 or b.Z <= 0 then
					continue
				end

				local av, bv = Vector2.new(a.X, a.Y), Vector2.new(b.X, b.Y)
				local delta = bv - av
				local t = delta:Dot(delta) > 1e-8
						and math.clamp((point - av):Dot(delta) / delta:Dot(delta), 0, 1)
					or 0
				local d = (point - av - delta * t).Magnitude
				if d < distance then
					distance = d
					best = stroke
				end
			end
		end

		return best
	end

	function self:begin(point)
		if
			not self.visible
			or not self.mode
			or refs.State.HUDHidden == true
			or not refs.Active()
			or raw().Playing
			or raw().Exporting
			or (if deps.typing then deps.typing() else input:GetFocusedTextBox() ~= nil)
			or picker.isOpen()
		then
			return
		end

		point = point or mousePoint()
		if deps.overUI(point) then
			return
		end

		self:run(function()
			editable()
			self:cancel()
			local camera = workspace.CurrentCamera
			if not camera then
				return
			end

			local layer = layerOf(get())
			assert(not layer or not layer.locked, "Unlock this drawing layer first")
			assert(not layer or layer.visible, "Show this drawing layer before editing it")
			local picked = self:pick(point)
			if self.mode == "Erase" then
				if picked then
					self:commit("Erase drawing stroke", function(doc)
						local key = current(ensure(doc), false)
						for i, stroke in key.strokes do
							if stroke.id == picked.id then
								table.remove(key.strokes, i)
								break
							end
						end
					end)
				end

				return
			end

			local cameraFrame = camera.CFrame
			if self.mode == "Select" then
				self.selected = picked and picked.id or nil
				if picked then
					self.brush = drawing.copy(picked.style)
					self.stop = 1
					local cf = picked.style.space == "Camera" and cameraFrame or CFrame.identity
					local origin = cf:PointToWorldSpace(picked.points[1])
					local hit = worldPoint(camera, point, origin, cameraFrame.LookVector)
					if hit then
						self.pending = {
							kind = "Move",
							camera = camera,
							view = cameraFrame,
							origin = origin,
							normal = cameraFrame.LookVector,
							start = hit,
							last = point,
							original = picked,
							strokes = drawing.copy(current(layer, false).strokes),
							points = drawing.copy(picked.points),
							at = frame(),
							state = raw(),
							document = get(),
						}
						self.releaseCamera, self.holdCamera = deps.lockCamera(camera)
					end

					self:status(
						"Drag to move this drawing. Brush edits apply to the selected stroke."
					)
				end

				self:refresh()
				return
			end

			local origin = cameraFrame.Position + cameraFrame.LookVector * self.depth
			local hit = worldPoint(camera, point, origin, cameraFrame.LookVector)
			if not hit then
				return
			end

			self.pending = {
				kind = "Draw",
				camera = camera,
				view = cameraFrame,
				origin = origin,
				normal = cameraFrame.LookVector,
				start = hit,
				points = { hit },
				last = point,
				at = frame(),
				state = raw(),
				document = get(),
				style = drawing.copy(self.brush),
			}
			self.releaseCamera, self.holdCamera = deps.lockCamera(camera)
		end)
	end

	function self:move(point)
		if self.holdCamera then
			self.holdCamera()
		end
		local p = self.pending
		if not p then
			return
		end

		if
			raw() ~= p.state
			or get() ~= p.document
			or frame() ~= p.at
			or workspace.CurrentCamera ~= p.camera
			or raw().Playing
			or raw().Exporting
			or p.camera.CFrame ~= p.view
		then
			self:cancel()
			return
		end

		point = point or mousePoint()
		if (point - p.last).Magnitude < 2 then
			return
		end

		local hit = worldPoint(p.camera, point, p.origin, p.normal)
		if not hit then
			return
		end

		if p.kind == "Move" then
			p.delta = hit - p.start
			local delta = p.delta
			if p.original.style.space == "Camera" then
				delta = p.view:VectorToObjectSpace(delta)
			end

			for i, v in p.original.points do
				p.points[i] = v + delta
			end
		elseif self.shape == "Line" then
			p.points = { p.start, hit }
		elseif self.shape == "Circle" then
			local radius = (hit - p.start).Magnitude
			p.points = {}
			for i = 0, 64 do
				local a = i / 64 * math.pi * 2
				table.insert(
					p.points,
					p.start
						+ (p.view.RightVector * math.cos(a) + p.view.UpVector * math.sin(a))
							* radius
				)
			end
		else
			if #p.points >= 512 then
				p.points = path.resample(p.points, 256)
			end

			table.insert(p.points, hit)
		end

		p.last = point
		p.moved = true
		self.previewDirty = true
	end

	function self:previewStroke()
		local p = self.pending
		if not p or #p.points < 2 then
			return
		end

		if not self.preview then
			self.preview = drawing.new(workspace.CurrentCamera)
		end

		local style = drawing.copy(p.style or p.original.style)
		if p.kind == "Draw" then
			style.space = "World"
		end

		style.reveal = 0
		style.fadeIn = 0
		style.fadeOut = 0
		local strokes = { { id = "preview", points = p.points, style = style } }
		if p.kind == "Move" then
			strokes = drawing.copy(p.strokes)
			for _, stroke in strokes do
				local delta = p.delta or Vector3.zero
				if stroke.style.space == "Camera" then
					delta = p.view:VectorToObjectSpace(delta)
				end
				for i, point in stroke.points do stroke.points[i] = point + delta end
				stroke.style.reveal, stroke.style.fadeIn, stroke.style.fadeOut = 0, 0, 0
			end
		end
		self.preview:step({
			layers = {
				{
					id = "preview",
					visible = true,
					opacity = 0.85,
					keys = {
						{
							frame = 0,
							duration = 1,
							strokes = strokes,
						},
					},
				},
			},
		}, 0, p.view, true)
	end

	function self:finish()
		if self.holdCamera then
			self.holdCamera()
		end
		local p = self.pending
		if not p then
			return
		end

		self:cancel()
		if
			raw() ~= p.state
			or get() ~= p.document
			or frame() ~= p.at
			or workspace.CurrentCamera ~= p.camera
			or p.camera.CFrame ~= p.view
			or not p.moved
			or #p.points < 2
		then
			return
		end

		self:run(function()
			self:commit(
				p.kind == "Move" and "Move drawing" or "Draw Grease Pencil stroke",
				function(doc)
					local layer = ensure(doc)
					if p.kind == "Move" then
						local key = current(layer, false)
						assert(key, "Drawing changed while dragging")
						assert(#key.strokes == #p.strokes, "Drawing changed while dragging")
						for i, s in key.strokes do
							local original = p.strokes[i]
							assert(s.id == original.id, "Drawing changed while dragging")
							local delta = p.delta or Vector3.zero
							if s.style.space == "Camera" then delta = p.view:VectorToObjectSpace(delta) end
							for n, point in original.points do s.points[n] = point + delta end
						end
						return
					end

					local points = self.shape == "Brush" and path.smooth(p.points, self.smoothing)
						or p.points
					if p.style.space == "Camera" then
						for i, v in points do
							points[i] = p.view:PointToObjectSpace(v)
						end
					end

					local key = current(layer, true)
					self.selected = http:GenerateGUID(false)
					table.insert(key.strokes, {
						id = self.selected,
						points = points,
						style = p.style,
						plane = p.style.space == "Camera" and CFrame.identity or p.view,
					})
				end
			)
			self:status("Drawing saved in the project. It will appear in cutscene exports.")
		end)
	end

	function self:step()
		if self.previewDirty then
			self.previewDirty = false
			self:previewStroke()
		end

		if self.destroyed then
			return
		end

		local camera = workspace.CurrentCamera
		local enabled = (if deps.viewActive then deps.viewActive() else refs.Active()
			and refs.ScreenGui.Enabled
			and refs.AnimatorFrame.Visible)
			and not raw().Exporting
		if not camera or not enabled then
			if self.renderer then
				self.renderer:destroy()
				self.renderer = nil
			end

			self:cancel()
			return
		end

		if self.renderer and self.renderer.root.Parent ~= camera then
			self.renderer:destroy()
			self.renderer = nil
		end

		if not self.renderer then
			self.renderer = drawing.new(camera)
		end

		if refs.State.HUDHidden == true and self.pending then
			self:cancel()
		end

		self.renderer:step(
			get(),
			raw().CurrentTime * raw().FPS,
			camera.CFrame,
			true,
			self.visible and self.onion and not raw().Playing and refs.State.HUDHidden ~= true and self.layer or nil
		)
		if self.lastFrame ~= frame() or self.lastDocument ~= get() then
			self.lastDocument = get()
			self.lastFrame = frame()
			if self.visible then
				self:refresh()
			end
		end
	end

	function self:refresh()
		if self.onRefresh then
			local ok, err = pcall(self.onRefresh)
			if not ok then
				warn("[Grease Pencil] " .. tostring(err))
			end
		end
	end

	function self:document()
		return get()
	end

	function self:frame()
		return frame()
	end

	function self:currentLayer()
		return layerOf(get())
	end

	function self:currentKey()
		local layer = layerOf(get())
		return layer and current(layer, false) or nil
	end

	function self:selectedStroke()
		local layer = layerOf(get())
		local key = layer and current(layer, false)
		if not key or not self.selected or layer.locked or not layer.visible then
			return nil
		end

		for _, stroke in key.strokes do
			if stroke.id == self.selected then
				return stroke
			end
		end

		return nil
	end

	function self:keyStartsAt(layer, at)
		for _, key in layer and layer.keys or {} do
			if key.frame == at then
				return key
			end

			if key.frame > at then
				break
			end
		end

		return nil
	end

	function self:setMode(mode)
		self:cancel()
		if mode then
			editable()
			if deps.claimViewport then
				deps.claimViewport()
			end
		end

		self.mode = mode
		self:status(
			mode == "Draw" and "Drag in the view to draw. Esc puts the pencil down."
				or mode == "Erase" and "Click a stroke to erase it. Esc puts the pencil down."
				or mode == "Select" and "Click a drawing, then drag to move it. Esc puts the pencil down."
				or "Pick a tool to start: Z draws, O erases, Esc puts the pencil down."
		)
		self:refresh()
	end

	function self:setShape(shape)
		self.shape = shape
		self:refresh()
	end

	function self:setSpace(space)
		self.brush.space = space
		self:status("New strokes use " .. (space == "Camera" and "screen space: they stay on the camera." or "world space: they stay in the scene."))
		self:refresh()
	end

	function self:setLayer(id)
		self:cancel()
		self.layer = id
		self:refresh()
	end

	local function layerById(doc, id)
		for index, layer in doc.layers do
			if layer.id == id then
				return layer, index
			end
		end

		return nil
	end

	function self:toggleLayerVisible(id)
		self:commit("Toggle drawing visibility", function(doc)
			local layer = assert(layerById(doc, id), "That layer no longer exists")
			layer.visible = not layer.visible
		end)
	end

	function self:toggleLayerLock(id)
		self:commit("Toggle drawing lock", function(doc)
			local layer = assert(layerById(doc, id), "That layer no longer exists")
			layer.locked = not layer.locked
		end)
	end

	function self:renameLayer(name)
		name = string.gsub(tostring(name or ""), "^%s*(.-)%s*$", "%1")
		assert(#name > 0 and #name <= 96, "Layer names need 1-96 characters")
		self:commit("Rename drawing layer", function(doc)
			ensure(doc).name = name
		end)
	end

	function self:setLayerOpacity(percent)
		self:commit("Drawing layer opacity", function(doc)
			ensure(doc).opacity = math.clamp(percent, 0, 100) / 100
		end)
	end

	function self:deleteLayer()
		self:commit("Delete drawing layer", function(doc)
			local layer = ensure(doc)
			table.remove(doc.layers, table.find(doc.layers, layer))
			self.layer = doc.layers[1] and doc.layers[1].id or nil
		end)
	end

	function self:jump(direction)
		local layer = layerOf(get())
		assert(layer and #layer.keys > 0, "This layer has no drawings yet")
		local at = frame()
		local target
		if direction > 0 then
			for _, key in layer.keys do
				if key.frame > at then
					target = key.frame
					break
				end
			end
		else
			for _, key in layer.keys do
				if key.frame < at then
					target = key.frame
				end
			end
		end

		assert(target, direction > 0 and "No later drawing on this layer" or "No earlier drawing on this layer")
		self:seek(target)
	end

	function self:nudge(by)
		self:seek(math.max(0, frame() + by))
	end

	function self:setHold(frames)
		self.duration = frames
		local layer = layerOf(get())
		if layer and current(layer, false) then
			self:commit("Drawing duration", function(doc)
				current(ensure(doc), false).duration = frames
			end)
		else
			self:refresh()
		end
	end

	function self:moveKey(to)
		self:commit("Move drawing frame", function(doc)
			local layer = ensure(doc)
			local key = current(layer, false)
			assert(key, "No drawing at the playhead")
			for _, other in layer.keys do
				assert(other == key or other.frame ~= to, "A drawing already starts at frame " .. to)
			end

			key.frame = to
			table.sort(layer.keys, function(a, b)
				return a.frame < b.frame
			end)
		end)
		self:seek(to)
	end

	function self:fitTimeline()
		if refs.State.Timeline.FitTimeline then
			refs.State.Timeline:FitTimeline()
		end
	end

	function self:openColor(anchor)
		local brush = self.brush
		local value = {
			stops = {},
			positions = {},
			alphas = {},
			rot = brush.angle,
			mode = brush.gradient,
		}
		for _, stop in brush.stops do
			table.insert(value.stops, stop.color)
			table.insert(value.positions, stop.at)
			table.insert(value.alphas, stop.alpha)
		end

		if #value.stops == 2 and value.stops[1] == value.stops[2] and value.alphas[1] == value.alphas[2] then
			value.stops = { value.stops[1] }
			value.positions = { 0 }
			value.alphas = { value.alphas[1] }
		end

		self.colorAnchor = anchor
		picker.open(refs, anchor, value, function(result)
			if self.brush ~= brush then
				return
			end

			local stops = {}
			for i, color in result.stops do
				table.insert(stops, { at = result.positions[i], color = color, alpha = result.alphas[i] })
			end

			if #stops == 1 then
				table.insert(stops, { at = 1, color = stops[1].color, alpha = stops[1].alpha })
			end

			brush.stops = stops
			brush.angle = result.rot or 0
			brush.gradient = result.mode or "Path"
			self.stop = 1
			self:refresh()
			if self.onBrushChanged then
				pcall(self.onBrushChanged, true)
			end
		end, {
			drawing = true,
			commitOnDone = true,
			alive = function()
				return self.visible and self.brush == brush
			end,
		})
	end

	function self:closeColor()
		if self.colorAnchor and picker.isOpen(self.colorAnchor) then
			picker.close(true)
		end
	end

	function self:unmount()
		self:cancel()
		self:closeColor()
		for _, connection in self.connections do
			connection:Disconnect()
		end

		table.clear(self.connections)
	end

	function self:destroy()
		self.destroyed = true
		self:unmount()
		if self.renderer then
			self.renderer:destroy()
			self.renderer = nil
		end
	end

	return self
end

return editor
