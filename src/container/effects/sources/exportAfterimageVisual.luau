--!native
-- riftkuro
return function(require)
	local geometry = {}
	local function safe(copy)
		copy.Archivable = false
		if copy:IsA("Model") then
			copy.PrimaryPart = nil
		end
		if copy:IsA("BasePart") then
			copy.Anchored = true
			copy.CanCollide = false
			copy.CanQuery = false
			copy.CanTouch = false
			copy.CastShadow = false
			copy.Locked = true
		elseif copy:IsA("Humanoid") then
			copy.EvaluateStateMachine = false
			copy.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			copy.BreakJointsOnDeath = false
			copy.RequiresNeck = false
		end
	end

	function geometry.slot(plan)
		local root = Instance.new("Model")
		root.Name = "Afterimage"
		root.Archivable = false
		root:SetAttribute("EclipseAfterimageGhost", true)
		local slot = { model = root, copies = {}, fades = {}, meshes = {}, birth = nil }
		for index, row in plan.rows do
			local copy = Instance.fromExisting(row.prototype)
			safe(copy)
			copy.Parent = row.parent and slot.copies[row.parent] or root
			slot.copies[index] = copy
			if copy:IsA("BasePart") or copy:IsA("Decal") then
				table.insert(
					slot.fades,
					{ object = copy, index = index, part = copy:IsA("BasePart") }
				)
			end
		end
		local highlight = Instance.new("Highlight")
		highlight.Adornee = root
		highlight.Parent = root
		slot.highlight = highlight
		return slot
	end

	function geometry.apply(slot, pose, birth)
		for index, copy in slot.copies do
			local mesh = pose.meshes[index]
			if mesh and slot.meshes[index] ~= mesh.prototype then
				copy:ApplyMesh(mesh.prototype)
				slot.meshes[index] = mesh.prototype
			end
			for key, value in pose.rows[index] do
				if copy[key] ~= value then
					copy[key] = value
				end
			end
		end
		for _, row in slot.fades do
			local values = pose.rows[row.index]
			row.opacity = (1 - values.Transparency) * (1 - (values.LocalTransparencyModifier or 0))
			row.color = row.part and values.Color or nil
			row.object.LocalTransparencyModifier = 0
		end
		slot.birth = birth
		slot.alpha = nil
		slot.opacity = nil
		slot.color = nil
	end

	function geometry.paint(slot, config, alpha, color)
		local opacity = alpha * config.Opacity
		local bodyChanged = slot.opacity ~= opacity
			or slot.tint ~= config.TintBody
			or config.TintBody and slot.color ~= color
		if bodyChanged then
			for _, row in slot.fades do
				local transparency = 1 - row.opacity * opacity
				if row.object.Transparency ~= transparency then
					row.object.Transparency = transparency
				end
				if row.part then
					local body = config.TintBody and color or row.color
					if row.object.Color ~= body then
						row.object.Color = body
					end
				end
			end
		end
		slot.opacity, slot.tint, slot.color = opacity, config.TintBody, color
		local h = slot.highlight
		local fill, outline = 1 - alpha * config.FillOpacity, 1 - alpha * config.OutlineOpacity
		if h.FillTransparency ~= fill then
			h.FillTransparency = fill
		end
		if h.OutlineTransparency ~= outline then
			h.OutlineTransparency = outline
		end
		if h.FillColor ~= color then
			h.FillColor = color
		end
		if h.OutlineColor ~= config.OutlineColor then
			h.OutlineColor = config.OutlineColor
		end
		local depth = config.AlwaysOnTop and Enum.HighlightDepthMode.AlwaysOnTop
			or Enum.HighlightDepthMode.Occluded
		if h.DepthMode ~= depth then
			h.DepthMode = depth
		end
	end

	return geometry
end
