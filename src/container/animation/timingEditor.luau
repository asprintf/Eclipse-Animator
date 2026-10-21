-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local tool = require("tool")
local curve = require("timing")
local motion = require("motion")
local inputModule = require("userInputService")
local theme = require("theme")
local notice = require("notification")
local editor = {}
local window

function editor.hasFocus()
	if not window or window.closed then
		return false
	end

	local point = inputModule:GetMouseLocation()
	local frame = window.frame
	local pos, size = frame.AbsolutePosition, frame.AbsoluteSize
	return point.X >= pos.X
		and point.X <= pos.X + size.X
		and point.Y >= pos.Y
		and point.Y <= pos.Y + size.Y
end

function editor.close()
	if window then
		local old = window
		window = nil
		old:close()
	end
end

function editor.open(refs, value, onApply)
	editor.close()
	refs.State.PathEasingEditor = editor
	local draft = curve.copy(value)
	local selected = 1
	window = tool.new(
		refs,
		"EclipsePathEasing",
		"PATH TIMING",
		Vector2.new(440, 394),
		false,
		function()
			window = nil
		end
	)
	local host, frame = window, window.frame
	local repaint
	local modes = {}
	for i, entry in
		{
			{ "Linear", "LINEAR" },
			{ "QuadIn", "QUAD IN" },
			{ "QuadOut", "QUAD OUT" },
			{
				"Custom",
				"CUSTOM",
			},
		}
	do
		modes[entry[1]] = tool.button(
			frame,
			entry[1],
			entry[2],
			UDim2.fromOffset(12 + (i - 1) * 107, 36),
			UDim2.fromOffset(95, 26),

			function()
				if entry[1] ~= "Custom" or draft.mode ~= "Custom" then
					draft = curve.new(entry[1])
					selected = 1
				end

				repaint()
			end
		)
	end

	local graph = tool.make("TextButton", frame, "Graph", {
		Text = "",
		AutoButtonColor = false,
		Active = true,
		Position = UDim2.fromOffset(36, 94),
		Size = UDim2.fromOffset(388, 180),
		BorderSizePixel = 0,
		ClipsDescendants = false,
		ZIndex = 12,
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.7,
	})

	local gradient = tool.make(
		"UIGradient",
		graph,
		"UIGradient",
		{ Rotation = 90, Transparency = NumberSequence.new(1, 0) }
	)
	gradient:SetAttribute("ThemeGrad", "MenuSel")
	local stroke = tool.make("UIStroke", graph, "UIStroke", { Thickness = 1 })
	stroke:SetAttribute("ThemeStrk", "Strk")
	tool.make("ImageLabel", graph, "Grid", {
		BackgroundTransparency = 1,
		Image = "rbxassetid://131801242728904",
		Size = UDim2.fromScale(1, 1),
		ScaleType = Enum.ScaleType.Tile,
		TileSize = UDim2.fromOffset(142, 62),
		ZIndex = 13,
		Active = false,
	})
	for i = 0, 4 do
		local y = tool.label(
			frame,
			"Distance" .. i,
			tostring(100 - i * 25),
			UDim2.fromOffset(4, 86 + i * 45),
			UDim2.fromOffset(27, 16)
		)
		y.TextSize = 10
		y.TextXAlignment = Enum.TextXAlignment.Right
		local x = tool.label(
			frame,
			"Time" .. i,
			tostring(i * 25),
			UDim2.fromOffset(24 + i * 97, 276),
			UDim2.fromOffset(26, 16)
		)
		x.TextSize = 10
		x.TextXAlignment = Enum.TextXAlignment.Center
	end

	local segments, nodes = {}, {}
	tool.label(frame, "TimeLabel", "Time (%)", UDim2.fromOffset(12, 300), UDim2.fromOffset(120, 18))
	tool.label(
		frame,
		"DistanceLabel",
		"Speed (%)",
		UDim2.fromOffset(152, 300),
		UDim2.fromOffset(128, 18)
	)
	local time =
		tool.field(frame, "TimeValue", "0", UDim2.fromOffset(12, 320), UDim2.fromOffset(128, 26))
	local distance = tool.field(
		frame,
		"DistanceValue",
		"0",
		UDim2.fromOffset(152, 320),
		UDim2.fromOffset(128, 26)
	)
	tool.button(
		frame,
		"AddPoint",
		"ADD POINT",
		UDim2.fromOffset(292, 294),
		UDim2.fromOffset(136, 22),

		function()
			local at, width = 0.5, -1
			for i = 2, #draft.points do
				local a, b = draft.points[i - 1][1], draft.points[i][1]
				if b - a > width then
					width = b - a
					at = (a + b) / 2
				end
			end

			selected = curve.add(draft, at, curve.speed(draft, at))
			repaint()
		end
	)
	local remove = tool.button(
		frame,
		"RemovePoint",
		"REMOVE POINT",
		UDim2.fromOffset(292, 320),
		UDim2.fromOffset(136, 26),

		function()
			if curve.remove(draft, selected) then
				selected = math.max(1, selected - 1)
				repaint()
			end
		end
	)

	local function coordinates(point)
		local size = graph.AbsoluteSize
		return math.clamp((point.X - graph.AbsolutePosition.X) / math.max(1, size.X), 0, 1),
			1 - math.clamp((point.Y - graph.AbsolutePosition.Y) / math.max(1, size.Y), 0, 1)
	end

	graph.InputBegan:Connect(function(input)
		if
			input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.MouseButton2
			and input.UserInputType ~= Enum.UserInputType.Touch
		then
			return
		end

		local x, y = coordinates(input.Position)
		local nearest, best = nil, 100
		for i, point in draft.points do
			local delta = Vector2.new(
				(point[1] - x) * graph.AbsoluteSize.X,
				(point[2] - y) * graph.AbsoluteSize.Y
			).Magnitude
			if delta < best then
				nearest, best = i, delta
			end
		end

		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			if nearest and best <= 10 then
				curve.remove(draft, nearest)
				selected = 1
				repaint()
			end

			return
		end

		selected = nearest and best <= 10 and nearest or curve.add(draft, x, y)
		repaint()
		motion.begin(frame, input, function(point)
			local t, d = coordinates(point)
			curve.move(draft, selected, t, d)
			repaint()
		end, nil, "graph")
	end)

	local function setValue()
		local t, d = tonumber(time.Text), tonumber(distance.Text)
		if t and d and t == t and d == d then
			curve.move(draft, selected, t / 100, d / 100)
		end

		repaint()
	end

	require("numericInput").connect(time, { step = 1, min = 0, max = 100 }, setValue)
	require("numericInput").connect(distance, { step = 1, min = 0, max = 100 }, setValue)
	tool.button(
		frame,
		"Cancel",
		"CANCEL",
		UDim2.fromOffset(12, 356),
		UDim2.fromOffset(202, 26),
		editor.close
	)
	tool.button(
		frame,
		"Apply",
		"APPLY TIMING",
		UDim2.fromOffset(226, 356),
		UDim2.fromOffset(202, 26),

		function()
			local ok, err = pcall(function()
				curve.validate(draft)
				onApply(curve.copy(draft))
			end)
			if ok then
				editor.close()
			else
				notice.show("PATH TIMING", (tostring(err):gsub("^.-:%d+: ", "")))
			end
		end
	)
	repaint = function()
		if host.closed then
			return
		end

		local points = curve.polyline(draft)
		for i = #segments, #points, -1 do
			segments[i]:Destroy()
			segments[i] = nil
		end

		for i = 1, #points - 1 do
			local line = segments[i]
			if not line then
				line = tool.make(
					"Frame",
					graph,
					"Curve" .. i,
					{ AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = 14 }
				)
				line:SetAttribute("ThemeBg", "Ph")
				theme.applyInstance(line)
				segments[i] = line
			end

			local a, b = points[i], points[i + 1]
			local delta = Vector2.new((b.X - a.X) * 388, (b.Y - a.Y) * 180)
			line.Position = UDim2.fromScale((a.X + b.X) / 2, (a.Y + b.Y) / 2)
			line.Size = UDim2.new(delta.Magnitude / 388, 1, 0, 2)
			line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		end

		for i = #nodes, #draft.points + 1, -1 do
			nodes[i]:Destroy()
			nodes[i] = nil
		end

		for i, point in draft.points do
			if not nodes[i] then
				nodes[i] = tool.make(
					"Frame",
					graph,
					"Point" .. i,
					{ AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = 15 }
				)
				tool.make("UICorner", nodes[i], "Round", { CornerRadius = UDim.new(1, 0) })
			end

			local node = nodes[i]
			node.Position = UDim2.fromScale(point[1], 1 - point[2])
			node.Size = UDim2.fromOffset(i == selected and 11 or 8, i == selected and 11 or 8)
			node:SetAttribute("ThemeBg", i == selected and "MenuSel" or "Ph")
			theme.applyInstance(node)
		end

		for mode, button in modes do
			button:SetAttribute("ThemeBg", mode == draft.mode and "MenuSel" or "TopBtn")
			theme.applyInstance(button)
		end

		selected = math.clamp(selected, 1, #draft.points)
		time.Text = string.format("%.2f", draft.points[selected][1] * 100)
		distance.Text = string.format("%.2f", draft.points[selected][2] * 100)
		time.TextEditable = true
		distance.TextEditable = true
		remove.Interactable = #draft.points > 2
	end

	local key = inputModule.InputBegan:Connect(function(input)
		if
			not host.closed
			and not inputModule:GetFocusedTextBox()
			and input.KeyCode == Enum.KeyCode.Delete
		then
			local point = inputModule:GetMouseLocation()
			local pos, size = frame.AbsolutePosition, frame.AbsoluteSize
			if
				point.X >= pos.X
				and point.X <= pos.X + size.X
				and point.Y >= pos.Y
				and point.Y <= pos.Y + size.Y
			then
				if curve.remove(draft, selected) then
					selected = 1
					repaint()
				end
			end
		end
	end)
	table.insert(host.connections, key)
	repaint()
	theme.applyTree(frame)
	return frame
end

return editor
