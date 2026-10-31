-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local behavior = require("behavior")
local windowFx = require("windowFx")
local motion = require("motion")

local notificationFrame
local theme = require("theme")
local state = require("state")
local notification = {}
local layer, container, dockContainer

local function host()
	local screen = notificationFrame:FindFirstAncestorWhichIsA("ScreenGui")
	if not screen then
		return notificationFrame.Parent
	end

	if not layer or not layer.Parent then
		layer = Instance.new("ScreenGui")
		layer.Name = "EclipseNotifications"
		layer.DisplayOrder = 2147483646
		layer.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		layer.ResetOnSpawn = false
		layer.IgnoreGuiInset = screen.IgnoreGuiInset
		layer.ScreenInsets = screen.ScreenInsets
		layer:SetAttribute("EclipseOwnedUI", true)
		layer.Parent = screen.Parent
		local scale = screen:FindFirstChildOfClass("UIScale")
		if scale then
			local copy = scale:Clone()
			copy.Parent = layer
			local changed = scale:GetPropertyChangedSignal("Scale"):Connect(function()
				copy.Scale = scale.Scale
			end)
			layer.Destroying:Once(function()
				changed:Disconnect()
			end)
		end

		screen.Destroying:Once(function()
			if layer then
				layer:Destroy()
				layer = nil
			end

			if dockContainer then
				dockContainer:Destroy()
				dockContainer = nil
			end
		end)
		theme.addRoot(layer)
	end

	local widget = state.AnimatorDock and state.AnimatorDock.presentationWidget()
	local docked = widget and widget.Enabled
	local current = docked and dockContainer or container
	local parent = docked and widget or layer
	if not current or not motion.isFloatingChildOf(current, parent) then
		if current then
			current:Destroy()
		end

		current = notificationFrame.Parent:Clone()
		for _, child in current:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end

		current.Name = "EclipseNotificationStack"
		current.BackgroundTransparency = 1
		current.ZIndex = 100000
		current.Visible = true
		current.Active = false
		current.Parent = parent
		if docked then
			dockContainer = current
			theme.addRoot(current)
		else
			container = current
		end
	end

	return current
end

local active = {}
local closing = {}
local shownOnce = {}

function notification.showOnce(header, description, duration, category)
	local key = header .. "\0" .. description
	if shownOnce[key] then
		return
	end

	local notice = notification.show(header, description, duration, category)
	if notice then
		shownOnce[key] = true
	end

	return notice
end

function notification.setNotificationFrame(frame)
	notificationFrame = frame
end

local function forget(notif)
	local index = table.find(active, notif)
	if index then
		table.remove(active, index)
	end

	closing[notif] = nil
	windowFx.clear(notif)
end

function notification.remove(notif)
	if not notif or not notif.Parent or closing[notif] then
		return
	end

	closing[notif] = true
	local dismiss = notif.Content.Buttons.Dismiss
	dismiss.Interactable = false
	windowFx.shrink(notif, function()
		forget(notif)
		local slot = notif.Parent
		notif:Destroy()
		if slot and slot.Name == "NotificationSlot" then
			slot:Destroy()
		end
	end)
end

function notification.clearCategory(category)
	for _, notice in table.clone(active) do
		if notice:GetAttribute("EclipseNoticeCategory") == category then
			local slot = notice.Parent
			notice:Destroy()
			if slot and slot.Parent and slot.Name == "NotificationSlot" then
				slot:Destroy()
			end
		end
	end
end

local noticePreferences = {
	["AXIS SPACE"] = "NotifyAxisSpace",
	["RIG ADDED"] = "NotifyRigAdded",
	["OBJECT ADDED"] = "NotifyRigAdded",
	["Animation imported"] = "NotifyImportSuccess",
	["ARMATURE ADDED"] = "NotifyImportSuccess",
	["SET UPDATED"] = "NotifyPivotChanges",
	["PIVOTS SAVED"] = "NotifyPivotChanges",
	["PIVOTS LOADED"] = "NotifyPivotChanges",
	["PIVOTS UPDATED"] = "NotifyPivotChanges",
	["PIVOT SET"] = "NotifyPivotChanges",
	["PIVOT RESET"] = "NotifyPivotChanges",
	["BLENDER CAMERA"] = "NotifyCameraTips",
	["BLENDER FAMILIAR CAMERA"] = "NotifyCameraTips",
	["CAMERA MOVEMENT"] = "NotifyCameraTips",
	["CAMERA KEY"] = "NotifyCameraTips",
	["LEGACY ARMATURE ADDED"] = "NotifyImportSuccess",
}

 
 
function notification.message(value)
	local text = tostring(value or "")
	for _ = 1, 8 do
		local previous = text
		text = text:gsub('^%s*%[string ".-"%]:%d+:%s*', "")
		text = text:gsub("^%s*[%w_%. /\\%-]+:%d+:%s*", "")
		text = text:gsub("^%s*ECLIPSE_ANIMATOR::[%w_%. /\\%-]+:%s*", "")
		if text == previous then
			break
		end
	end
	local stack = text:find("\nstack traceback:", 1, true)
	if stack then
		text = text:sub(1, stack - 1)
	end
	return text
end

function notification.show(header, description, duration, category)
	local preference = category == "saveSuccess" and "notifySaveSuccess"
		or category == "KeyframeAction" and "NotifyKeyframeActions"
		or noticePreferences[header]
	if preference and require("preferences").get(preference) == false then
		return
	end

	if not notificationFrame or not notificationFrame.Parent then
		return
	end

	local persistent = category == "saveFailure" or category == "recoveryFailure"
	if persistent then
		for _, notice in active do
			if notice.Parent and not closing[notice] and notice:GetAttribute("EclipseNoticeCategory") == category then
				local content = notice.Content.Information.Container.VerticalContent
				content.Header.Header.Text = notification.message(header)
				content.Description.Text = notification.message(description)
				notice.Parent.Parent = host()
				return notice
			end
		end
	end

	local notif = notificationFrame:Clone()
	notif:SetAttribute("EclipseNoticeCategory", category)
	local offset = Vector2.new(0.5, 0.5) - notif.AnchorPoint
	local size = notif.Size
	if persistent then
		size = UDim2.new(0, 300, 0, size.Y.Offset)
	end
	notif.Position += UDim2.new(
		size.X.Scale * offset.X,
		size.X.Offset * offset.X,
		size.Y.Scale * offset.Y,
		size.Y.Offset * offset.Y
	)
	notif.AnchorPoint = Vector2.new(0.5, 0.5)
	local information = notif.Content.Information.Container.VerticalContent
	local heading = information.Header.Header
	heading.TextWrapped = true
	heading.TextScaled = false
	heading.AutomaticSize = Enum.AutomaticSize.Y
	heading.Size = UDim2.new(1, 0, 0, heading.TextSize)
	information.Header.AutomaticSize = Enum.AutomaticSize.Y
	information.Header.Size = UDim2.new(1, 0, 0, heading.TextSize)
	information.Header.Header.Text = notification.message(header)
	information.Description.Text = notification.message(description)
	if persistent then
		information.Description.TextSize = 14
	end
	notif.Visible = true

	local slot = Instance.new("Frame")
	slot.Name = "NotificationSlot"
	slot.BackgroundTransparency = 1
	slot.BorderSizePixel = 0
	slot.AnchorPoint = Vector2.new(0.5, 0.5)
	slot.Size = size
	slot.ZIndex = 100001
	slot.Parent = host()
	notif.Size = UDim2.new(1, 0, 0, size.Y.Offset)
	notif.Position = UDim2.fromScale(0.5, 0.5)
	notif.Parent = slot

	local function fit()
		if not notif.Parent or not slot.Parent then
			return
		end

		local animation = notif:FindFirstChildOfClass("UIScale")
		local scale = motion.scale(notif) * (animation and animation.Scale or 1)
		local height = math.max(size.Y.Offset, notif.AbsoluteSize.Y / math.max(0.001, scale))
		if math.abs(slot.Size.Y.Offset - height) > 0.5 or slot.Size.Y.Scale ~= 0 then
			slot.Size = UDim2.new(size.X.Scale, size.X.Offset, 0, height)
		end
	end

	local sizeChanged = notif:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	local disposing = false
	slot.Destroying:Once(function()
		disposing = true
	end)
	notif.Destroying:Once(function()
		sizeChanged:Disconnect()
		if not disposing then
			disposing = true
			task.defer(function()
				if slot.Parent then
					slot:Destroy()
				end
			end)
		end
	end)
	task.defer(fit)
	notif.ZIndex = 100001
	theme.applyTree(notif)
	table.insert(active, notif)
	notif.Destroying:Once(function()
		forget(notif)
	end)
	notif.Content.Buttons.Dismiss.MouseButton1Click:Connect(function()
		notification.remove(notif)
	end)
	windowFx.pop(notif)
	local lifetime = type(duration) == "number"
			and duration == duration
			and duration > 0
			and duration < math.huge
			and duration
		or behavior.NotificationDuration
	if persistent then
		return notif
	end
	task.delay(
		math.min(
			lifetime,
			(category == "GreasePencilFirstOpen" or category == "UpdateAvailable") and 7 or 5
		),
		function()
			notification.remove(notif)
		end
	)
	return notif
end

return notification
