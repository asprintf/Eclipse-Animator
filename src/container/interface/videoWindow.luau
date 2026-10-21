-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local chrome = require("chrome")
local surface = require("surface")
local fx = require("windowFx")
local theme = require("theme")
local bridge = require("bridge")
local video = {}
local refs, window, unsubscribe

function video.isOpen()
	return window ~= nil
end

function video.close()
	local previous = window
	window = nil
	if unsubscribe then
		unsubscribe()
		unsubscribe = nil
	end

	if previous then
		fx.shrink(previous, function()
			previous:Destroy()
		end)
	end

	if refs.State.Timeline then
		refs.State.Timeline:RefreshNavigation()
	end
end

function video.open()
	if window then
		return window
	end

	local frame = Instance.new("Frame")

	frame.Name = "EclipseVideo"
	frame.Size = UDim2.fromOffset(346, 200)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.ZIndex = 210
	frame.Active = true
	frame.Parent = refs.ScreenGui
	window = frame
	surface.fill(frame)
	local outline = Instance.new("UIStroke")

	outline.Color = theme.panelOutlineDefault()
	outline:SetAttribute("ThemeStrk", "Strk")
	outline.Parent = frame
	local header, _, drag = chrome.header(frame, "ECLIPSE VIDEO", 211, 44)
	chrome.close(header, nil, 215).Activated:Connect(video.close)

	local function label(name, y)
		local text = Instance.new("TextLabel")

		text.Name = name
		text.Position = UDim2.fromOffset(14, y)
		text.Size = UDim2.new(1, -28, 0, 22)
		text.BackgroundTransparency = 1
		text.FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json")
		text.TextSize = 12
		text.TextXAlignment = Enum.TextXAlignment.Left
		text.TextTruncate = Enum.TextTruncate.AtEnd
		text.ZIndex = 213
		text:SetAttribute("ThemeTxt", "Txt")
		text.Parent = frame
		return text
	end

	local status, file = label("Status", 43), label("File", 69)
	local sync, title = chrome.menuButton(
		frame,
		"Sync",
		"SYNC ON",
		UDim2.fromOffset(14, 130),
		UDim2.new(1, -28, 0, 30),
		213
	)
	local download = label("Download", 168)
	download.Text = "Companion download: Community Server\nFind its link on our Creator Store page."
	download.TextSize = 11
	download.TextWrapped = true
	download.TextTruncate = Enum.TextTruncate.None
	download.Size = UDim2.new(1, -28, 0, 28)
	local wasConnected = bridge.status().connected

	local function refresh()
		if window ~= frame then
			return
		end

		local current = bridge.status()
		status.Text = not current.enabled and "Eclipse Video Sync Off"
			or current.connected and "Eclipse Connected"
			or "Eclipse Not Connected"
		file.Text = not current.enabled and "Connect to resume syncing with Eclipse Video."
			or current.error
			or (current.file ~= "" and current.file or "No video selected")
		file.TextWrapped = current.error ~= nil
		file.TextTruncate = current.error and Enum.TextTruncate.None or Enum.TextTruncate.AtEnd
		file.Size = UDim2.new(1, -28, 0, current.error and 54 or 24)
		title.Text = not current.enabled and "CONNECT"
			or current.connected and "SYNC ON"
			or "RETRY CONNECTION"
		local synced = current.connected and not wasConnected and current.enabled
		wasConnected = current.connected
		if synced then
			video.close()
		end
	end

	sync.Activated:Connect(function()
		local current = bridge.status()
		if not current.connected or not current.enabled then
			bridge.retry()
			refresh()
			return
		end
		local enabled = not current.enabled
		bridge.setEnabled(enabled)
		if enabled and bridge.status().connected then
			video.close()
		else
			refresh()
		end
	end)
	unsubscribe = bridge.subscribe(refresh)
	local pattern = surface.halftone(frame)
	pattern.AnchorPoint = Vector2.new(1, 0)
	pattern.Position = UDim2.new(1, -16, 0, 38)
	pattern.Size = UDim2.fromOffset(128, 64)
	for _, dot in pattern:GetChildren() do
		if dot:IsA("Frame") then
			dot.Position =
				UDim2.new(1, dot.Position.X.Offset * 0.82, 0, -dot.Position.Y.Offset * 0.58)
		end
	end

	chrome.bindDrag(frame, drag, { clamp = true, margin = 8 })
	theme.addRoot(frame)
	theme.applyTree(frame)
	refresh()
	fx.pop(frame)
	if refs.State.Timeline then
		refs.State.Timeline:RefreshNavigation()
	end

	return frame
end

function video.toggle()
	if window then
		video.close()
	else
		video.open()
	end
end

function video.init(options)
	refs = options
	refs.State.VideoWindow = video
	bridge.init(refs)
	refs.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not refs.ScreenGui.Enabled then
			video.close()
		end
	end)
	refs.ScreenGui.Destroying:Once(function()
		video.close()
		bridge.destroy()
	end)
end

return video
