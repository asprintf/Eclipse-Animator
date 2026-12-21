-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local import = require("import")
local theme = require("theme")
local AnimationList = {}

function AnimationList.deleteSaved(saved)
	if not saved or not saved.Parent then
		return false
	end
	local state = require("state")
	if
		state.currentRig
		and (
			state.currentProjectSave == saved
			or state.currentProjectSequence == saved
			or state.exportSequences[state.currentRig] == saved
		)
	then
		require("notification").show(
			"CLOSE THE FILE FIRST",
			"Close this animation before deleting its saved copy."
		)
		return false
	end
	local parent = saved.Parent
	local ui = require("ui")
	require("confirm").open(
		ui.EclipseGUI,
		ui.RigItemTemplate,
		"DELETE SAVED FILE?",
		'Delete "' .. saved.Name .. '"? This removes this saved copy, not the rig.',
		"Delete",
		function()
			if saved.Parent ~= parent then
				return
			end
			if
				state.currentRig
				and (
					state.currentProjectSave == saved
					or state.currentProjectSequence == saved
					or state.exportSequences[state.currentRig] == saved
				)
			then
				require("notification").show(
					"CLOSE THE FILE FIRST",
					"The file was opened while this prompt was shown. Close it before deleting."
				)
				return
			end
			for rig, sequence in state.exportSequences do
				if sequence == saved then
					state.exportSequences[rig] = nil
				end
			end
			if state.currentProjectSave == saved then
				state.currentProjectSave = nil
			end
			if state.currentProjectSequence == saved then
				state.currentProjectSequence = nil
			end
			saved:Destroy()
		end
	)
	return true
end

local textService = game:GetService("TextService")
local savedLabels = setmetatable({}, { __mode = "k" })

local function fitSavedLabel(label, fullText, suffix)
	local data = savedLabels[label]
	if not data then
		data = { full = label.Text, displayed = label.Text, revision = 0 }
		savedLabels[label] = data
		label:GetPropertyChangedSignal("Text"):Connect(function()
			if label.Text ~= data.displayed then
				data.full = label.Text
				fitSavedLabel(label)
			end
		end)
		for _, property in { "AbsoluteSize", "FontFace", "TextSize" } do
			label:GetPropertyChangedSignal(property):Connect(function()
				fitSavedLabel(label)
			end)
		end
	end
	if fullText ~= nil then
		data.full, data.displayed, data.suffix = fullText, fullText, suffix
		label.Text = fullText
	end
	data.revision += 1
	if data.pending then
		return
	end
	data.pending = true
	task.defer(function()
		repeat
			if label.Text ~= data.displayed then
				data.full = label.Text
			end
			local revision, full, tail = data.revision, data.full, data.suffix or ""
			local scale, ancestor = 1, label
			while ancestor do
				for _, child in ancestor:GetChildren() do
					if child:IsA("UIScale") then
						scale *= child.Scale
					end
				end
				ancestor = ancestor.Parent
			end
			local width = math.max(0, label.AbsoluteSize.X / math.max(scale, 0.001) - 1)
			local params = Instance.new("GetTextBoundsParams")
			params.Font, params.Size, params.Width = label.FontFace, label.TextSize, 1000000
			local ok, fitted = pcall(function()
				local function measure(text)
					params.Text = text
					return textService:GetTextBoundsAsync(params).X
				end
				if measure(full) <= width then
					return full
				end
				local ending = "..." .. tail
				if measure(ending) > width then
					return tail ~= "" and measure(tail) <= width and tail or ""
				end
				local title = full:sub(1, #full - #tail)
				local ends = { 0 }
				for _, last in utf8.graphemes(title) do
					table.insert(ends, last)
				end
				local low, high = 1, #ends
				while low < high do
					local mid = math.ceil((low + high) / 2)
					if measure((title:sub(1, ends[mid]):gsub("%s+$", "")) .. ending) <= width then
						low = mid
					else
						high = mid - 1
					end
				end
				return (title:sub(1, ends[low]):gsub("%s+$", "")) .. ending
			end)
			params:Destroy()
			if not label.Parent then
				break
			end
			if label.Text ~= data.displayed and label.Text ~= full then
				data.full = label.Text
				data.revision += 1
			end
			if revision == data.revision then
				data.displayed = ok and fitted or full
				label.TextTruncate = ok and Enum.TextTruncate.None or Enum.TextTruncate.AtEnd
				label.Text = data.displayed
				break
			end
		until not label.Parent
		data.pending = false
	end)
end

local function layoutSavedRow(row)
	local label = row:FindFirstChild("Title") or row:FindFirstChild("Name")
	local remove = row:FindFirstChild("DeleteSaved")
	local reserved = 6
	if remove and remove.Visible then
		reserved = -remove.Position.X.Offset + remove.Size.X.Offset * remove.AnchorPoint.X + 4
	end
	if label and label:IsA("TextLabel") then
		label.TextWrapped = false
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.Size = UDim2.new(1 - label.Position.X.Scale, -label.Position.X.Offset - reserved, label.Size.Y.Scale, label.Size.Y.Offset)
		fitSavedLabel(label)
	end
end

function AnimationList.attachDelete(row, selected, offset)
	local button = Instance.new("ImageButton")
	button.Name = "DeleteSaved"
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.Position = UDim2.new(1, -(offset or 14), 0.5, 0)
	button.Size = UDim2.fromOffset(22, 22)
	button.BackgroundTransparency = 1
	button.ZIndex = row.ZIndex + 8
	button.Visible = false
	button.Parent = row
	require("libraryIcons").dynamic(button, "trash")
	local function refresh()
		layoutSavedRow(row)
	end
	button:GetPropertyChangedSignal("Visible"):Connect(refresh)
	row.MouseEnter:Connect(function()
		button.Visible = true
		refresh()
	end)
	row.MouseLeave:Connect(function()
		button.Visible = false
		refresh()
	end)
	refresh()
	button.Activated:Connect(function()
		AnimationList.deleteSaved(selected())
	end)
	return button
end

local function actionButton(template, name, text, image, attribute)
	local button = Instance.new("TextButton")
	button.Name = name
	button.Text = ""
	button.Size = UDim2.new(1, 0, 0, 24)
	button.BackgroundColor3 = template.BackgroundColor3
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.ZIndex = template.ZIndex
	button:SetAttribute("ThemeBg", "MenuSel")
	button:SetAttribute("ThemeShade", -0.15)
	button:SetAttribute(attribute, true)
	local corner = template:FindFirstChildOfClass("UICorner"):Clone()
	corner.Parent = button
	local outline = template:FindFirstChildOfClass("UIStroke"):Clone()
	outline.Parent = button
	local icon = Instance.new("ImageLabel")
	icon.Name = "ImportIcon"
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 5, 0.5, 0)
	icon.Size = UDim2.fromOffset(18, 18)
	icon.BackgroundTransparency = 1
	icon.Image = image
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = button.ZIndex + 1
	icon:SetAttribute("ThemeImg", "MenuSel")
	icon:SetAttribute("ThemeShade", 0.35)
	icon.Parent = button
	local label = Instance.new("TextLabel")
	label.Name = "Name"
	label.Text = text
	label.Position = UDim2.fromOffset(29, 0)
	label.Size = UDim2.new(1, -35, 1, 0)
	label.BackgroundTransparency = 1
	label.FontFace = template:FindFirstChild("Name").FontFace
	label.TextSize = 13
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.ZIndex = button.ZIndex + 2
	label:SetAttribute("ThemeTxt", "Txt")
	label.Parent = button
	theme.applyTree(button)
	return button
end

local previewed = setmetatable({}, { __mode = "k" })

AnimationList.__index = AnimationList

function AnimationList.isProjectComponent(animation)
	return animation:GetAttribute("EclipseProjectComponent") == true
end

function AnimationList.isPreview(button, animation)
	return previewed[button] == animation
end

function AnimationList.setPreview(button, active, animation)
	if not button or not button.Parent then
		return
	end

	previewed[button] = active and animation or nil
	button:SetAttribute("EclipsePreviewing", active and true or nil)
	button:SetAttribute("ThemeBg", active and "MenuSel" or "TopBtn")
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke:SetAttribute("ThemeStrk", active and "MenuSel" or "Strk")
		stroke:SetAttribute("ThemeShade", active and 0.35 or nil)
	end

	theme.applyTree(button)
end

local function disconnectAll(connections)
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end

	table.clear(connections)
end

function AnimationList.new(template, container, onActivate, buttons)
	for _, child in container:GetChildren() do
		if
			child ~= template
			and (
				child:GetAttribute("EclipseAnimationRow") == true
				or child:GetAttribute("EclipseAnimationImport") == true
				or child:GetAttribute("EclipseAnimationCycle") == true
			)
		then
			child:Destroy()
		end
	end

	local self = setmetatable({
		template = template,
		templateLabel = template:FindFirstChild("Name"),
		lifetimeConnections = {},
		container = container,
		onActivate = onActivate,
		buttons = buttons,
		byAnimation = {},
		groupRows = {},
		rigConnections = {},
		saveConnections = {},
		generation = 0,
		pending = false,
	}, AnimationList)
	self.importButtons = {}
	for index, entry in
		{
			{ "Roblox", "rbxassetid://137836958686320" },
			{ "Avatar Shop", "rbxassetid://104660482215747" },
			{ "FBX", "rbxassetid://104487897747120" },
		}
	do
		local kind = entry[1]
		local button = actionButton(template, "Import" .. kind, kind .. "...", entry[2], "EclipseAnimationImport")
		button.Visible = false
		button.LayoutOrder = -10 + index
		button.Parent = container
		button.MouseButton1Click:Connect(function()
			import.open(self.rig, kind, function()
				self:queueRefresh()
			end)
		end)
		table.insert(self.importButtons, button)
	end

	for _, object in { container, template, self.templateLabel } do
		table.insert(
			self.lifetimeConnections,
			object.Destroying:Connect(function()
				self:Destroy()
			end)
		)
	end

	return self
end

function AnimationList:isLive()
	if self.destroyed then
		return false
	end

	if
		not self.container.Parent
		or self.templateLabel.Parent ~= self.template
		or self.template:FindFirstChild("Name") ~= self.templateLabel
	then
		self:Destroy()
		return false
	end

	return true
end

function AnimationList:queueRefresh()
	if not self:isLive() or self.pending then
		return
	end

	self.pending = true
	local generation = self.generation
	task.defer(function()
		if self.destroyed or generation ~= self.generation then
			return
		end

		self.pending = false
		self:refresh()
	end)
end

local function selectVariant(row, index)
	row.index = index
	row.selected = index and row.animations[index]
	local suffix = index and (" | " .. index .. "/" .. #row.animations) or ""
	local text = row.base .. suffix
	if row.text ~= text then
		row.text = text
		fitSavedLabel(row.button:FindFirstChild("Name"), text, suffix)
	end
end

function AnimationList:activate(animation, cycle)
	local item = self.byAnimation[animation]
	if not item or not self:isLive() or not self.rig or not animation.Parent then
		return
	end
	if AnimationList.isProjectComponent(animation) or (cycle and item.name ~= animation.Name) then
		return
	end
	local saves = self.rig:FindFirstChild("AnimSaves")
	local linked = saves and saves:IsA("ObjectValue") and saves.Value
	if animation.Parent ~= saves and animation.Parent ~= linked then
		return
	end
	if item.group then
		selectVariant(item.group, item.index)
	end
	local open = not cycle and AnimationList.isPreview(item.button, animation)
	self.onActivate(self.rig, animation, item.button, open and "open" or "preview")
end

function AnimationList:refresh()
	if not self:isLive() then
		return
	end

	disconnectAll(self.saveConnections)
	local animations, seen = {}, {}
	local rig = self.rig
	for _, button in self.importButtons do
		button.Visible = rig ~= nil and not self.multi
	end

	local saves = rig and rig:FindFirstChild("AnimSaves")
	local sources = {}
	if saves then
		table.insert(sources, saves)
		if saves:IsA("ObjectValue") then
			table.insert(
				self.saveConnections,
				saves:GetPropertyChangedSignal("Value"):Connect(function()
					self:queueRefresh()
				end)
			)
			if saves.Value and saves.Value ~= saves then
				table.insert(sources, saves.Value)
			end
		end
	end

	for _, source in ipairs(sources) do
		table.insert(
			self.saveConnections,
			source.ChildAdded:Connect(function(child)
				if
					child:IsA("KeyframeSequence")
					and child:GetAttribute("EclipseAnimationModified") == nil
				then
					child:SetAttribute(
						"EclipseAnimationModified",
						DateTime.now().UnixTimestampMillis
					)
				end

				self:queueRefresh()
			end)
		)
		table.insert(
			self.saveConnections,
			source.ChildRemoved:Connect(function()
				self:queueRefresh()
			end)
		)
		for _, animation in ipairs(source:GetChildren()) do
			if animation:IsA("KeyframeSequence") then
				table.insert(
					self.saveConnections,
					animation
						:GetAttributeChangedSignal("EclipseProjectComponent")
						:Connect(function()
							self:queueRefresh()
						end)
				)
				if AnimationList.isProjectComponent(animation) then
					continue
				end

				table.insert(
					self.saveConnections,
					animation
						:GetAttributeChangedSignal("EclipseAnimationModified")
						:Connect(function()
							self:queueRefresh()
						end)
				)
				table.insert(
					self.saveConnections,
					animation:GetPropertyChangedSignal("Name"):Connect(function()
						self:queueRefresh()
					end)
				)
				if not seen[animation] then
					seen[animation] = true
					table.insert(animations, animation)
				end
			end
		end
	end

	import.sortSequences(animations)
	local groups, groupOrder, bases, suffixes = {}, {}, {}, {}
	for position, animation in ipairs(animations) do
		local base, number = string.match(animation.Name, "^(.-)%s+(%d+)$")
		if not base or base == "" then
			base, number = animation.Name, nil
		end

		bases[animation], suffixes[animation] = base, { tonumber(number) or 0, position }
		local group = groups[base]
		if not group then
			group = {}
			groups[base] = group
			table.insert(groupOrder, group)
		end

		table.insert(group, animation)
	end

	table.clear(self.buttons)
	for animation, item in self.byAnimation do
		if not seen[animation] then
			item.button:Destroy()
			self.byAnimation[animation] = nil
		end
	end
	for base, row in self.groupRows do
		if not groups[base] or #groups[base] < 2 then
			row.button:Destroy()
			self.groupRows[base] = nil
		end
	end

	for position, animation in animations do
		local item = self.byAnimation[animation]
		if not item then
			local button = self.template:Clone()
			button:SetAttribute("EclipseAnimationRow", true)
			button.Visible = true
			button.Parent = self.container
			item = { button = button }
			self.byAnimation[animation] = item
			AnimationList.attachDelete(button, function()
				return animation
			end)
			button.MouseButton1Click:Connect(function()
				if self.rig == rig and self.byAnimation[animation] == item then
					self:activate(animation, false)
				end
			end)
		end
		item.group, item.index = nil, nil
		item.button.LayoutOrder = #groupOrder + position
		if item.name ~= animation.Name then
			item.name = animation.Name
			item.button.Name = animation.Name
			fitSavedLabel(item.button:FindFirstChild("Name"), animation.Name)
		end
		table.insert(self.buttons, item.button)
	end

	local icon = self.template:FindFirstChild("Icon", true)
	for order, group in groupOrder do
		if #group < 2 then
			continue
		end
		table.sort(group, function(a, b)
			local x, y = suffixes[a], suffixes[b]
			return x[1] == y[1] and x[2] < y[2] or x[1] < y[1]
		end)
		local base = bases[group[1]]
		local row = self.groupRows[base]
		if not row then
			local button = actionButton(
				self.template,
				"Cycle" .. base,
				base,
				icon and icon.Image or "",
				"EclipseAnimationCycle"
			)
			button.Parent = self.container
			row = { button = button, base = base }
			self.groupRows[base] = row
			button.MouseButton1Click:Connect(function()
				if self.rig == rig and self.groupRows[base] == row then
					local index = (row.index or 0) % #row.animations + 1
					self:activate(row.animations[index], true)
				end
			end)
		end
		row.animations = group
		row.button.LayoutOrder = order
		local selected
		for index, animation in group do
			local item = self.byAnimation[animation]
			item.group, item.index = row, index
			if AnimationList.isPreview(item.button, animation) then
				selected = index
			end
		end
		selectVariant(row, selected or table.find(group, row.selected))
		table.insert(self.buttons, row.button)
	end
end

local function clearRows(self)
	for _, item in self.byAnimation do
		item.button:Destroy()
	end
	for _, row in self.groupRows do
		row.button:Destroy()
	end
	table.clear(self.byAnimation)
	table.clear(self.groupRows)
	table.clear(self.buttons)
end

function AnimationList:clearSections()
	for _, section in self.sections or {} do
		section.list:Destroy()
		section.frame:Destroy()
	end

	self.sections = nil
end

function AnimationList:setRigs(rigs)
	if not self:isLive() then
		return
	end

	if #rigs <= 1 then
		self:clearSections()
		self:setRig(rigs[1])
		return
	end

	local same = self.sections and #self.sections == #rigs
	if same then
		for i, rig in rigs do
			if self.sections[i].rig ~= rig then
				same = false
				break
			end
		end
	end

	if same then
		return
	end

	self:clearSections()
	self:setRig(nil)
	self.sections = {}
	for order, rig in rigs do
		local frame = Instance.new("Frame")
		frame.Name = "RigAnimations"
		frame.BackgroundTransparency = 1
		frame.Size = UDim2.new(1, 0, 0, 0)
		frame.AutomaticSize = Enum.AutomaticSize.Y
		frame.LayoutOrder = order
		frame.Parent = self.container
		local layout = Instance.new("UIListLayout")
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0, 3)
		layout.Parent = frame
		local header = Instance.new("TextButton")
		header.Name = "RigHeader"
		header.Text = "v " .. rig.Name
		header.TextXAlignment = Enum.TextXAlignment.Left
		header.FontFace = self.template:FindFirstChild("Name").FontFace
		header.TextSize = 13
		header.Size = UDim2.new(1, 0, 0, 28)
		header.LayoutOrder = -20
		header.Parent = frame
		header:SetAttribute("ThemeBg", "MenuSel")
		header:SetAttribute("ThemeTxt", "Txt")
		local content = Instance.new("Frame")
		content.Name = "Animations"
		content.BackgroundTransparency = 1
		content.Size = UDim2.new(1, 0, 0, 0)
		content.AutomaticSize = Enum.AutomaticSize.Y
		content.Parent = frame
		local rows = layout:Clone()
		rows.Parent = content
		local list = AnimationList.new(self.template, content, self.onActivate, {})
		list.multi = true
		list:setRig(rig)
		local section = { rig = rig, list = list, frame = frame }
		table.insert(self.sections, section)
		header.MouseButton1Click:Connect(function()
			content.Visible = not content.Visible
			header.Text = (content.Visible and "v " or "> ") .. rig.Name
		end)
		local hint = Instance.new("TextLabel")
		hint.Name = "PreviewHint"
		hint.Text = "Click to preview / click selected to open"
		hint.FontFace = header.FontFace
		hint.TextSize = 10
		hint.BackgroundTransparency = 1
		hint.Size = UDim2.new(1, 0, 0, 18)
		hint.LayoutOrder = -19
		hint.Parent = content
		hint:SetAttribute("ThemeTxt", "Txt")
		theme.applyTree(frame)
	end
end

function AnimationList:setRig(rig)
	if not self:isLive() then
		return false
	end

	if self.rig == rig then
		return
	end

	self.generation += 1
	self.pending = false
	disconnectAll(self.rigConnections)
	disconnectAll(self.saveConnections)
	clearRows(self)
	self.rig = rig
	if rig then
		table.insert(
			self.rigConnections,
			rig.ChildAdded:Connect(function(child)
				if child.Name == "AnimSaves" then
					self:queueRefresh()
				end
			end)
		)
		table.insert(
			self.rigConnections,
			rig.ChildRemoved:Connect(function(child)
				if child.Name == "AnimSaves" then
					self:queueRefresh()
				end
			end)
		)
		table.insert(
			self.rigConnections,
			rig.Destroying:Connect(function()
				self:setRig(nil)
			end)
		)
	end

	self:refresh()
end

function AnimationList:Destroy()
	if self.destroyed then
		return
	end

	self.destroyed = true
	self.generation += 1
	self.pending = false
	disconnectAll(self.lifetimeConnections)
	disconnectAll(self.rigConnections)
	disconnectAll(self.saveConnections)
	self:clearSections()
	for _, button in self.importButtons do
		button:Destroy()
	end

	table.clear(self.importButtons)
	clearRows(self)
	self.rig = nil
end

return AnimationList
