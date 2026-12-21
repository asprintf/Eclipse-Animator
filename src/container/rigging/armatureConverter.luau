-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local armatureData = require("chunkStore")
local httpService = game:GetService("HttpService")
local binding = require("binding")
local m = require("m")
local geometryModule = require("distance")
local visibilityModule = require("armatureVisibility")
local runtime = require("armatureRuntime")
local converter = {}

local function vector(value)
	return Vector3.new(value[1], value[2], value[3])
end

local function color(value, fallback)
	return value and Color3.new(value[1], value[2], value[3]) or fallback
end

local function geometry(bone)
	local display = bone.display
	if not display or not display.vertices then
		return bone.edges or {}, bone.tris or {}, false
	end

	local edges, triangles = {}, {}
	for _, edge in display.edges or {} do
		table.insert(edges, { display.vertices[edge[1] + 1], display.vertices[edge[2] + 1] })
	end

	for _, triangle in display.triangles or {} do
		table.insert(triangles, {
			display.vertices[triangle[1] + 1],
			display.vertices[triangle[2] + 1],
			display.vertices[triangle[3] + 1],
		})
	end

	return edges, triangles, true
end

local function storeRest(reference, target, plan)
	if target:IsA("JointInstance") then
		reference:SetAttribute(
			"EclipseArmatureRestC0",
			plan.restWorlds[target.Part0]:Inverse() * plan.restWorlds[target]
		)
	elseif target:IsA("Bone") then
		reference:SetAttribute("EclipseArmatureRestC0", target.CFrame)
	end
end

local function bindOffset(arm, plan, bone, rest, target)
	local world = plan.restWorlds[target]
	if target:IsA("Bone") and arm:GetAttribute("EclipseAffineBoneBind") == true then
		local matrix = m.mul(m.fromCFrame(plan.frame), m.translationScaled(m.read(bone.rest_matrix), plan.scale))
		if (m.scale(matrix) - Vector3.one).Magnitude > 1e-5 then
			local position = m.vector(m.inverse(matrix), world.Position - m.position(matrix))
			local rotation = m.toCFrame(matrix).Rotation:Inverse() * world.Rotation
			return CFrame.new(position) * rotation
		end
	end
	return rest:Inverse() * world
end

function converter.build(data, rig)
	local plan = binding.plan(data, rig)
	local visibility = visibilityModule.classify(data)
	local arm = Instance.new("Model")
	arm.Name = "Armature"
	arm:SetAttribute("EclipseArmature", true)
	arm:SetAttribute("EclipseArmatureVersion", 4)
	arm:SetAttribute("EclipseAffineBoneBind", true)
	arm:SetAttribute("EclipseArmatureFit", plan.frame)
	arm:SetAttribute("EclipseArmatureScale", plan.scale)
	arm:SetAttribute("EclipseArmatureFitError", plan.errorDistance)
	local ok, message = xpcall(function()
		armatureData.write(arm, "EclipseArmatureGraph", httpService:JSONEncode(data))
		local lastYield = os.clock()

		local function point(value)
			return plan.frame * (value * plan.scale)
		end

		for _, bone in data.bones do
			local presentation = visibility[bone.id]
			local edges, triangles, rawDisplay = geometry(bone)
			local emptyDisplay = rawDisplay and #edges == 0 and #triangles == 0
			local entry = plan.entries[bone.id]
			local pose = plan.frame * binding.matrix(bone.pose_matrix, plan.scale)
			local minimum, maximum

			local function include(raw)
				local localPoint = rawDisplay and vector(raw)
					or pose:PointToObjectSpace(point(vector(raw)))
				minimum = minimum and minimum:Min(localPoint) or localPoint
				maximum = maximum and maximum:Max(localPoint) or localPoint
			end

			for _, edge in edges do
				include(edge[1])
				include(edge[2])
			end

			for _, triangle in triangles do
				for _, v in triangle do
					include(v)
				end
			end

			if not minimum then
				if rawDisplay then
					include({ 0, 0, 0 })
					include({ 0, bone.display.length or 0, 0 })
				else
					include(bone.head)
					include(bone.tail)
				end
			end

			local center, size = (minimum + maximum) * 0.5, maximum - minimum
			local anchor = Instance.new("Part")
			anchor.Name = bone.name
			anchor.Anchored, anchor.CanCollide, anchor.CanTouch, anchor.CanQuery, anchor.CastShadow =
				true, false, false, not presentation.hidden and not presentation.unselectable, false
			anchor.Transparency = 1
			anchor.Size =
				Vector3.new(math.max(0.05, size.X), math.max(0.05, size.Y), math.max(0.05, size.Z))
			anchor.CFrame = pose * CFrame.new(center)
			anchor:SetAttribute("EclipseArmatureVisualRest", anchor.CFrame)
			if rawDisplay then
				anchor:SetAttribute("EclipseArmatureRawDisplay", true)
				anchor:SetAttribute("EclipseArmatureRawCenter", center)
				anchor:SetAttribute("EclipseArmatureRawSize", size)
			end

			anchor.PivotOffset = CFrame.new(-center)
			anchor:SetAttribute("EclipseArmatureBone", true)
			anchor:SetAttribute("EclipseArmatureControl", presentation.control)
			if emptyDisplay then
				anchor:SetAttribute("EclipseArmatureEmptyDisplay", true)
			end

			anchor:SetAttribute("EclipseArmatureBoneId", bone.id)
			anchor:SetAttribute("EclipseArmatureVisualOffset", CFrame.new(center))
			anchor:SetAttribute("EclipseDesignRot", pose.Rotation)
			anchor:SetAttribute("ParentBone", bone.parent)
			anchor:SetAttribute("Head", point(vector(bone.head)))
			anchor:SetAttribute("Tail", point(vector(bone.tail)))
			anchor:SetAttribute("Hidden", presentation.hidden)
			anchor:SetAttribute("Solid", geometryModule.isSolid(bone))
			anchor:SetAttribute("EclipseDeform", bone.deform == true)
			anchor:SetAttribute("BoneColor", color(bone.color, Color3.new(0.5, 0.5, 0.5)))
			anchor:SetAttribute("SelectColor", color(bone.select, Color3.new(1, 1, 1)))
			anchor:SetAttribute("ActiveColor", color(bone.active, Color3.new(1, 1, 1)))
			anchor.Parent = arm
			if entry.targets then
				local rest = plan.frame * binding.matrix(bone.rest_matrix, plan.scale)
				local first = entry.targets[1]
				local target = Instance.new("ObjectValue")
				target.Name, target.Value, target.Parent = "EclipseArmatureTarget", first, anchor
				storeRest(target, first, plan)
				anchor:SetAttribute(
					"EclipseArmatureBindOffset",
					bindOffset(arm, plan, bone, rest, first)
				)
				if #entry.targets > 1 then
					local copies = Instance.new("Folder")
					copies.Name, copies.Parent = "EclipseArmatureTargets", anchor
					for index, object in entry.targets do
						local ref = Instance.new("ObjectValue")
						ref.Name, ref.Value, ref.Parent = tostring(index), object, copies
						ref:SetAttribute("BindOffset", bindOffset(arm, plan, entry.data, rest, object))
						storeRest(ref, object, plan)
					end
				end
			end

			if presentation.control then
				local lines = {}
				for _, edge in edges do
					table.insert(
						lines,
						rawDisplay and vector(edge[1])
							or anchor.CFrame:PointToObjectSpace(point(vector(edge[1])))
					)
					table.insert(
						lines,
						rawDisplay and vector(edge[2])
							or anchor.CFrame:PointToObjectSpace(point(vector(edge[2])))
					)
				end

				for _, selected in { false, true } do
					local wire = Instance.new("WireframeHandleAdornment")
					wire.Name = selected and "XRayEdgesSelect" or "XRayEdges"
					wire.Adornee, wire.AlwaysOnTop, wire.ZIndex, wire.Visible =
						anchor, presentation.inFront, 1, not selected
					wire.Color3 = anchor:GetAttribute(selected and "SelectColor" or "BoneColor")
					wire.Parent = anchor
				end

				geometryModule.setLines(anchor, lines)
				if geometryModule.isSolid(bone) and #triangles > 0 then
					geometryModule.solid(anchor, triangles, point, rawDisplay)
				end

				geometryModule.setVisible(anchor, not presentation.hidden)
			end

			if os.clock() - lastYield > 0.012 then
				task.wait()
				lastYield = os.clock()
			end
		end
	end, debug.traceback)
	if not ok then
		for _, anchor in arm:GetChildren() do
			if anchor:IsA("BasePart") then
				geometryModule.clear(anchor)
			end
		end

		arm:Destroy()
		error(message, 0)
	end

	return arm, plan
end

function converter.attach(arm, rig, data)
	data = data or httpService:JSONDecode(armatureData.read(arm.EclipseArmatureGraph))
	local needsRebind = false
	for _, anchor in arm:GetChildren() do
		local ref = anchor:FindFirstChild("EclipseArmatureTarget")
		if ref and (not ref.Value or not ref.Value:IsDescendantOf(rig)) then
			needsRebind = true
			break
		end
	end

	if needsRebind then
		local plan = binding.plan(data, rig)
		local ratio = plan.scale / (arm:GetAttribute("EclipseArmatureScale") or plan.scale)
		arm:SetAttribute("EclipseArmatureFit", plan.frame)
		arm:SetAttribute("EclipseArmatureScale", plan.scale)
		for _, anchor in arm:GetChildren() do
			local id = anchor:GetAttribute("EclipseArmatureBoneId")
			local entry = id and plan.entries[id]
			if entry then
				local offset = anchor:GetAttribute("EclipseArmatureVisualOffset")
				offset = CFrame.new(offset.Position * ratio) * offset.Rotation
				anchor:SetAttribute("EclipseArmatureVisualOffset", offset)
				anchor.Size *= ratio
				anchor.PivotOffset = CFrame.new(anchor.PivotOffset.Position * ratio)
					* anchor.PivotOffset.Rotation
				anchor.CFrame = plan.frame
					* binding.matrix(entry.data.pose_matrix, plan.scale)
					* offset
				anchor:SetAttribute("EclipseArmatureVisualRest", anchor.CFrame)
				geometryModule.clear(anchor)
				local old = anchor:FindFirstChild("EclipseArmatureTarget")
				if old then
					old:Destroy()
				end

				local copies = anchor:FindFirstChild("EclipseArmatureTargets")
				if copies then
					copies:Destroy()
				end

				if entry.targets then
					local rest = plan.frame * binding.matrix(entry.data.rest_matrix, plan.scale)
					local target = Instance.new("ObjectValue")
					target.Name, target.Value, target.Parent =
						"EclipseArmatureTarget", entry.targets[1], anchor
					storeRest(target, entry.targets[1], plan)
					anchor:SetAttribute(
						"EclipseArmatureBindOffset",
						bindOffset(arm, plan, entry.data, rest, entry.targets[1])
					)
					if #entry.targets > 1 then
						copies = Instance.new("Folder")
						copies.Name, copies.Parent = "EclipseArmatureTargets", anchor
						for index, object in entry.targets do
							local ref = Instance.new("ObjectValue")
							ref.Name, ref.Value, ref.Parent = tostring(index), object, copies
							ref:SetAttribute("BindOffset", bindOffset(arm, plan, entry.data, rest, object))
							storeRest(ref, object, plan)
						end
					end
				end
			end
		end
	end

	converter.restoreShapes(arm, data)
	local entry = runtime.attach(arm, rig, data)
	assert(runtime.evaluate(rig, true), "The armature could not be evaluated")
	return entry
end

function converter.restoreShapes(arm, data)
	data = data or httpService:JSONDecode(armatureData.read(arm.EclipseArmatureGraph))
	local visibility = visibilityModule.classify(data)
	local fit, scale =
		arm:GetAttribute("EclipseArmatureFit"), arm:GetAttribute("EclipseArmatureScale")
	local byId = {}
	for _, anchor in arm:GetChildren() do
		local id = anchor:IsA("BasePart") and anchor:GetAttribute("EclipseArmatureBoneId")
		if id ~= nil then
			byId[id] = anchor
		end
	end

	local skipped = 0
	local function restoreBone(bone)
		local anchor = type(bone) == "table" and bone.id ~= nil and byId[bone.id]
		if anchor then
			local solid = geometryModule.isSolid(bone)
			if anchor:GetAttribute("Solid") ~= solid then
				geometryModule.clear(anchor)
				anchor:SetAttribute("Solid", solid)
			end

			local presentation = visibility[bone.id] or {}
			for _, name in { "XRayEdges", "XRayEdgesSelect" } do
				local wire = anchor:FindFirstChild(name)
				if wire then
					wire.AlwaysOnTop = presentation.inFront ~= false
				end
			end
			anchor:SetAttribute("EclipseArmatureControl", presentation.control)
			if not presentation.control then
				anchor:SetAttribute("Hidden", true)
				anchor.CanQuery = false
				geometryModule.clear(anchor)
				geometryModule.setVisible(anchor, false)
				return
			end

			local current = anchor.CFrame
			local original = anchor:GetAttribute("EclipseArmatureVisualRest")
				or fit
					* binding.matrix(bone.pose_matrix, scale)
					* anchor:GetAttribute("EclipseArmatureVisualOffset")
			if not geometryModule.has(anchor) then
				anchor:SetAttribute("Hidden", true)
				anchor.CanQuery = false
				geometryModule.setVisible(anchor, false)
				local edges, triangles, rawDisplay = geometry(bone)
				local lines = {}
				for _, edge in edges do
					table.insert(
						lines,
						rawDisplay and vector(edge[1])
							or original:PointToObjectSpace(fit * (vector(edge[1]) * scale))
					)
					table.insert(
						lines,
						rawDisplay and vector(edge[2])
							or original:PointToObjectSpace(fit * (vector(edge[2]) * scale))
					)
				end

				geometryModule.setLines(anchor, lines)
				if solid and #triangles > 0 then
					geometryModule.solid(anchor, triangles, function(point)
						return current * original:PointToObjectSpace(fit * (point * scale))
					end, rawDisplay)
				end
			end
		end
	end

	for _, bone in type(data.bones) == "table" and data.bones or {} do
		local ok, problem = pcall(restoreBone, bone)
		if not ok then
			skipped += 1
			if skipped == 1 then
				warn(
					"[Eclipse] Armature bone shape could not be restored for "
						.. tostring(type(bone) == "table" and bone.id or bone)
						.. ": "
						.. tostring(problem)
				)
			end
		end
	end

	return skipped
end

return converter
