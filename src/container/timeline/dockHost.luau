-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local host = {}
local owners = setmetatable({}, { __mode = "k" })
local widgets = setmetatable({}, { __mode = "k" })

local suppressed = false
local hidden = {}

local function suppress(widget, restore)
	if hidden[widget] then
		return
	end
	local entry = { enabled = restore == true }
	hidden[widget] = entry
	entry.connection = widget:GetPropertyChangedSignal("Enabled"):Connect(function()
		if suppressed and widget.Enabled then
			widget.Enabled = false
		end
	end)
	widget.Enabled = false
end

function host.setSuppressed(value)
	value = value == true
	if suppressed == value then
		return
	end
	suppressed = value
	if value then
		for widget in widgets do
			suppress(widget, widget.Enabled)
		end
	else
		local previous = hidden
		hidden = {}
		for widget, entry in previous do
			entry.connection:Disconnect()
			if widgets[widget] then
				pcall(function()
					widget.Enabled = entry.enabled
				end)
			end
		end
	end
end

function host.acquire(plugin, id, info)
	local owner = owners[plugin]
	if not owner then
		owner = { slots = {}, closed = false }
		owners[plugin] = owner
		plugin.Unloading:Once(function()
			owner.closed = true
			for _, slot in owner.slots do
				if slot.widget then
					slot.widget:Destroy()
				end
			end

			owners[plugin] = nil
		end)
	end

	assert(not owner.closed, "Plugin is unloading")
	local slot = owner.slots[id]
	if not slot then
		slot = { version = 0 }
		owner.slots[id] = slot
	end

	while slot.creating and not owner.closed do
		task.wait()
	end

	assert(not owner.closed, "Plugin is unloading")
	if not slot.widget then
		slot.creating = true
		local ok, result = pcall(plugin.CreateDockWidgetPluginGuiAsync, plugin, id, info)
		slot.creating = false
		if not ok then
			error(result)
		end

		if owner.closed then
			result:Destroy()
			error("Plugin is unloading")
		end

		slot.widget = result
		widgets[result] = slot
		if suppressed then
			suppress(result, false)
		end
		result.Destroying:Once(function()
			if slot.widget == result then
				slot.widget = nil
			end

			local entry = hidden[result]
			if entry then
				entry.connection:Disconnect()
				hidden[result] = nil
			end
			widgets[result] = nil
		end)
	end

	slot.version += 1
	return slot.widget
end

function host.ready(widget)
	return widget and widget.Enabled and widget.AbsoluteSize.X > 0 and widget.AbsoluteSize.Y > 0
end

function host.show(widget, current)
	local slot = widgets[widget]
	local version = slot and slot.version

	local function valid()
		return not suppressed
			and (not slot or slot.widget == widget and slot.version == version)
			and (not current or current())
	end

	for attempt = 1, 3 do
		if not valid() then
			return false
		end

		if attempt > 1 then
			widget.Enabled = false
			task.wait()
		end

		if not valid() then
			return false
		end

		widget.Enabled = true
		pcall(function()
			widget:RequestRaise()
		end)
		local deadline = os.clock() + (attempt == 1 and 2 or 1)
		repeat
			task.wait()
			if not valid() then
				return false
			end

			if host.ready(widget) then
				return true
			end
		until os.clock() >= deadline
	end

	return false
end

function host.release(widget)
	if not widget then
		return
	end

	local slot = widgets[widget]
	if not slot then
		return
	end

	slot.version += 1
	if hidden[widget] then
		hidden[widget].enabled = false
	end
	widget:BindToClose(function()
		widget.Enabled = false
	end)
	widget.Enabled = false

	for _, child in widget:GetChildren() do
		child:Destroy()
	end
end

return host
