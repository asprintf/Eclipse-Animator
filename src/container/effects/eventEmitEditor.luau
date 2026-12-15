-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local eventEmit = require("eventEmit")
local events = require("events")
local emitRuntime = require("emitRuntime")
local paths = require("clipboardRows")
local theme = require("theme")
local editor = {}
local rowHeight, pageSize = 22, 8

local function isBurst(row)
	return row.Action == nil or row.Action == "Emit"
end

local function stepKey(step)
	return step.Class .. "/" .. step.Index .. "/" .. step.Name
end

local function indexTree(tree)
	local children, titles = {}, {}
	for index, item in tree do
		local step = item.path[#item.path]
		local title = item.instance.Name
		if step then
			local siblings = children[item.parentIndex] or {}
			children[item.parentIndex] = siblings
			siblings[stepKey(step)] = index
			if step.Index > 1 then
				local first = siblings[step.Class .. "/1/" .. step.Name]
				if first then
					titles[first] = "[1] " .. title
				end
				title = "[" .. step.Index .. "] " .. title
			end
		end
		titles[index] = title
	end
	return children, titles
end

local function targetsFor(tree, children, row)
	local index = 1
	for position, step in row.Path do
		local siblings = children[index]
		local parent = tree[index]
		if not siblings and parent and parent.kind == "Property Group"
			and step.Class == "RayValue" and position == #row.Path
		then
			local property = paths.resolve(parent.instance, { step })
			if property and property:GetAttribute("_END_VALUE") ~= nil then
				return { index }, true
			end
		end
		index = siblings and siblings[stepKey(step)]
		if not index then
			return nil
		end
	end
	local item = tree[index]
	if not item then
		return nil
	end
	if row.Mode == "All" or item.kind ~= "Group" then
		return { index }
	end
	if row.Mode == "Selected" then
		local direct = {}
		local child = index + 1
		while child <= item.last do
			local entry = tree[child]
			if entry.kind ~= "Group" and eventEmit.isNative(entry.instance) then
				table.insert(direct, child)
			end
			child = entry.last + 1
		end
		if #direct > 0 then
			return direct
		end
	end
	return nil
end

local function selection(tree, children, rows)
	local targets, covered, totals = {}, {}, table.create(#tree, 0)
	local properties = {}
	local armed, missing, custom = false, 0, false
	for _, row in rows or {} do
		if not isBurst(row) then
			continue
		end
		armed = true
		local matches, property = targetsFor(tree, children, row)
		if matches then
			targets[row] = matches
			custom = custom or row.Count ~= nil
			for _, index in matches do
				if property then
					properties[index] = true
				else
					covered[index] = true
				end
			end
		else
			missing += 1
		end
	end
	for index, item in tree do
		if covered[item.parentIndex] then
			covered[index] = true
		end
		if covered[index] then
			properties[index] = nil
		end
		if item.kind ~= "Group" and (covered[index] or properties[index]) then
			totals[index] = 1
		end
	end
	for index = #tree, 2, -1 do
		local parent = tree[index].parentIndex
		totals[parent] += totals[index]
	end
	return { targets = targets, totals = totals, armed = armed, missing = missing, custom = custom, properties = properties }
end

local function edit(tree, state, rows, first, selectTarget)
	local result = {}
	local last = first and tree[first].last
	local replace = selectTarget and not state.custom
	local tooDeep = false
	local function include(index, source)
		local item = tree[index]
		if #item.path > 128 then
			tooDeep = true
			return
		end
		local entry = source and table.clone(source) or { Action = "Emit" }
		entry.Mode = if index == 1 or item.kind == "Group" then "All" else "Exact"
		entry.Path = item.path
		table.insert(result, entry)
	end

	for _, row in rows or {} do
		local targets = state.targets[row]
		if not first then
			if not isBurst(row) then
				table.insert(result, row)
			end
			continue
		end
		if not targets or (selectTarget and not replace) then
			table.insert(result, row)
			continue
		end
		local touches = false
		for _, target in targets do
			if target <= last and tree[target].last >= first then
				touches = true
				break
			end
		end
		if not touches then
			table.insert(result, row)
			continue
		end
		for _, target in targets do
			local index = target
			while index <= tree[target].last do
				local finish = tree[index].last
				if finish < first or index > last then
					include(index, row)
					index = finish + 1
				elseif index >= first then
					index = last + 1
				else
					index += 1
				end
			end
		end
	end
	if selectTarget then
		local index = first
		while index <= last do
			local item = tree[index]
			if replace or state.totals[index] == 0 then
				include(index)
				index = item.last + 1
			elseif state.totals[index] == item.count then
				index = item.last + 1
			else
				index += 1
			end
		end
	end
	if tooDeep then
		return nil
	end
	return paths.copy(result)
end

function editor.bind(ui)
	local session, page = ui.session, ui.page
	local track = session.track
	local make, tag, label, button = ui.make, ui.tag, ui.label, ui.button
	local offset = UDim2.fromOffset
	local arm = button(page, "ToggleEmit", "Add Emit", UDim2.new(), offset(96, 25))
	local search = ui.box(page, "Search", "", offset(103, 0), offset(146, 25))
	search.PlaceholderText = "Find effects..."
	local all = button(page, "All", "All", offset(256, 0), offset(43, 25))
	local none = button(page, "None", "None", offset(304, 0), offset(46, 25))
	local summary = label(page, "Summary", "", offset(1, 212), offset(348, 18))
	summary.TextTruncate = Enum.TextTruncate.AtEnd
	local list = tag(make("ScrollingFrame", page, "Hierarchy", {
		Position = offset(0, 32),
		Size = offset(350, rowHeight * pageSize),
		CanvasSize = UDim2.new(),
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		BackgroundColor3 = Color3.fromRGB(15, 12, 19),
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 103,
	}), "ThemeBg", "Pnl")
	tag(list, "ThemeScr", "Scr")
	ui.round(list, 4)
	ui.outline(list, 0.35)
	local message = label(list, "Empty", "", UDim2.new(), UDim2.fromScale(1, 1))
	message.TextXAlignment = Enum.TextXAlignment.Center
	message.TextTransparency = 0.25
	message.ZIndex = 104

	local tree, titles, children, visible, folded = {}, {}, {}, {}, {}
	local slots, watchers = {}, {}
	local active, pending = false, false
	local state
	local function current()
		return active and not session.closing and track.Events[session.id]
	end

	local defaultRows = { { Mode = "All", Path = {}, Action = "Emit" } }
	local cleared = {}
	local function selectedRows(event)
		if tree[1] and not cleared[event.Id] and #(event.Emits or {}) == 0 then
			return defaultRows
		end
		return event.Emits
	end

	local function updateStatus()
		local event = current()
		if not event or not state then
			return
		end
		local count = state.totals[1] or 0
		local total = tree[1] and tree[1].count or 0
		arm.Text = state.armed and "Remove Emit" or "Add Emit"
		arm.Interactable = state.armed or total > 0
		all.Interactable = count < total
		none.Interactable = count > 0
		for _, control in { arm, all, none } do
			control.AutoButtonColor = control.Interactable
			control.TextTransparency = control.Interactable and 0 or 0.5
		end
		local status = {}
		if event.Enabled == false then
			table.insert(status, "Event muted")
		elseif not events.isEnabled(track) then
			table.insert(status, "Track muted")
		end
		if state.missing > 0 then
			table.insert(status, state.missing .. " missing")
		end
		if state.armed then
			table.insert(status, string.format("%d / %d selected", count, total))
		elseif total > 0 then
			table.insert(status, count == total and "All selected  |  Add Emit to apply" or "No effects selected")
		else
			table.insert(status, "Add an effect to this hierarchy")
		end
		summary.Text = table.concat(status, "  |  ")
	end

	local function draw()
		if not current() or not state then
			return
		end
		local start = 0
		local canvas = list.AbsoluteCanvasSize.Y
		if #visible > pageSize and canvas > 0 then
			start = math.clamp(math.floor(list.CanvasPosition.Y * #visible / canvas), 0, #visible - pageSize)
		end
		for n, slot in slots do
			local index = visible[start + n]
			local item = index and tree[index]
			slot.index = index
			slot.row.Visible = item ~= nil
			if not item then
				continue
			end
			local indent = 5 + math.min(item.depth, 9) * 12
			local group = item.kind == "Group"
			local selected = state.totals[index]
			slot.row.Position = offset(0, (start + n - 1) * rowHeight)
			slot.row.BackgroundTransparency = if selected == 0 then 1 else 0.62
			slot.fold.Visible = group and search.Text == ""
			slot.fold.Position = offset(indent, 0)
			slot.fold.Text = if folded[item.instance] then ">" else "v"
			slot.box.Position = offset(indent + 17, 4)
			slot.check.Visible = selected == item.count
			slot.partial.Visible = selected > 0 and selected < item.count
			slot.name.Position = offset(indent + 37, 0)
			slot.name.Size = UDim2.new(1, -indent - 129, 1, 0)
			slot.name.Text = titles[index]
			slot.detail.Text = if group then selected .. " / " .. item.count
				elseif state.properties[index] then "Property"
				else item.kind
		end
	end

	local function filter()
		if not current() then
			return
		end
		local term = search.Text:lower()
		local matched = {}
		if term ~= "" then
			for index = #tree, 1, -1 do
				local item = tree[index]
				if matched[index] or titles[index]:lower():find(term, 1, true)
					or item.kind:lower():find(term, 1, true)
				then
					matched[index] = true
					matched[item.parentIndex] = true
				end
			end
		end
		table.clear(visible)
		local index = 1
		while index <= #tree do
			local item = tree[index]
			if term == "" or matched[index] then
				table.insert(visible, index)
			end
			index = if term == "" and folded[item.instance] then item.last + 1 else index + 1
		end
		list.CanvasSize = offset(0, #visible * rowHeight)
		message.Visible = #visible == 0
		message.Text = #tree > 0 and "No matching effects" or "No effects in this hierarchy"
		draw()
	end

	local function refresh()
		local event = current()
		if not event then
			return
		end
		tree = eventEmit.tree(track.Rig)
		children, titles = indexTree(tree)
		local rows = selectedRows(event)
		state = selection(tree, children, rows)
		if rows == defaultRows then state.armed = false end
		filter()
		updateStatus()
	end

	local function change(index, enabled)
		local event = current()
		if not event then
			return
		end
		if pending then
			refresh()
			return
		end
		ui.commit()
		local rows = selectedRows(event)
		local result = edit(tree, selection(tree, children, rows), rows, index, enabled)
		if not result then
			summary.Text = "Selection exceeds 128 levels. Pick a parent."
			return
		end
		cleared[event.Id] = if #result == 0 then true else nil
		if rows ~= defaultRows or #result > 0 then
			ui.change("Emits", result)
			ui.commit()
		end
		state = selection(tree, children, result)
		draw()
		updateStatus()
	end

	for index = 1, pageSize + 1 do
		local row = button(list, "Target", "", UDim2.new(), UDim2.new(1, -5, 0, rowHeight))
		row.ZIndex = 104
		row.Visible = false
		tag(row, "ThemeBg", "MenuSel")
		local fold = button(row, "Fold", "v", UDim2.new(), offset(15, rowHeight))
		fold.ZIndex = 106
		fold.BackgroundTransparency = 1
		local box = tag(make("Frame", row, "Box", {
			Size = offset(14, 14),
			BorderSizePixel = 0,
			Active = false,
			ZIndex = 105,
		}), "ThemeBg", "TopBtn")
		ui.round(box, 3)
		ui.outline(box, 0.2)
		local check = tag(make("ImageLabel", box, "Mark", {
			Position = offset(1, 2),
			Size = offset(12, 10),
			BackgroundTransparency = 1,
			Image = "rbxasset://studio_svg_textures/Shared/Ribbon/Dark/Standard/Checkmark@3x.png",
			ImageRectOffset = Vector2.new(10, 12),
			ImageRectSize = Vector2.new(28, 24),
			ZIndex = 106,
		}), "ThemeImg", "Txt")
		local partial = tag(make("Frame", box, "Partial", {
			Position = offset(3, 6),
			Size = offset(8, 2),
			BorderSizePixel = 0,
			ZIndex = 106,
		}), "ThemeBg", "Txt")
		local name = label(row, "Title", "", UDim2.new(), UDim2.new())
		name.TextTruncate = Enum.TextTruncate.AtEnd
		name.ZIndex = 105
		local detail = label(row, "Kind", "", UDim2.new(1, -90, 0, 0), offset(84, rowHeight))
		detail.TextXAlignment = Enum.TextXAlignment.Right
		detail.TextTruncate = Enum.TextTruncate.AtEnd
		detail.TextSize = 10
		detail.TextTransparency = 0.25
		detail.ZIndex = 105
		local slot = {
			index = nil,
			row = row,
			box = box,
			check = check,
			partial = partial,
			name = name,
			detail = detail,
			fold = fold,
		}
		slots[index] = slot
		row.Activated:Connect(function()
			local item = tree[slot.index]
			if item and current() then
				change(slot.index, state.totals[slot.index] < item.count)
			end
		end)
		fold.Activated:Connect(function()
			local item = tree[slot.index]
			if item and current() then
				folded[item.instance] = not folded[item.instance]
				filter()
			end
		end)
	end
	arm.Activated:Connect(function()
		if state.armed then
			change(nil, false)
		elseif tree[1] then
			change(1, true)
		end
	end)
	all.Activated:Connect(function()
		if tree[1] and all.Interactable then
			change(1, true)
		end
	end)
	none.Activated:Connect(function()
		if tree[1] and none.Interactable then
			change(1, false)
		end
	end)
	search:GetPropertyChangedSignal("Text"):Connect(function()
		list.CanvasPosition = Vector2.zero
		filter()
	end)
	list:GetPropertyChangedSignal("CanvasPosition"):Connect(draw)
	list:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(draw)

	local function schedule(instance)
		if not active or pending or emitRuntime.is(instance) then
			return
		end
		pending = true
		task.defer(function()
			pending = false
			refresh()
		end)
	end
	local function stop()
		active = false
		for _, connection in watchers do
			connection:Disconnect()
		end
		table.clear(watchers)
	end
	table.insert(session.connections, { Disconnect = stop })
	theme.applyTree(page)
	return {
		updateStatus = updateStatus,
		setVisible = function(show)
			stop()
			if not show then
				return
			end
			active = true
			local rig = track.Rig
			table.insert(watchers, rig.DescendantAdded:Connect(schedule))
			table.insert(watchers, rig.DescendantRemoving:Connect(schedule))
			refresh()
		end,
	}
end

return editor
