-- riftkuro & seven (from the VFX plugin Arc)
local colorOps = require(script.Parent.Parent.colorOps)
local Tool = require(script.Parent.Tool)

local SwapColorTool = Tool.extend()

SwapColorTool.id = "SwapColor"
SwapColorTool.title = "Swap Colours"
SwapColorTool.keywords = "colour color replace swap palette find change"
SwapColorTool.maximumListed = 24
SwapColorTool.menuWidth = 170

SwapColorTool.messages = {
	noColors = "The selection has no colours to list.",
	noMatch = "That colour is not used in the selection. Use Colours In Selection to pick one that is.",
	done = "Colour swapped in %d place%s.",
}

function SwapColorTool.new(context)
	local self = setmetatable({}, SwapColorTool)

	Tool.init(self, context, {
		From = Color3.fromRGB(255, 255, 255),
		To = Color3.fromRGB(120, 200, 255),
		Tolerance = 2,
	})

	return self
end

function SwapColorTool:getFields()
	return {
		self:field("From", "Find", "color", { tip = "The colour to look for, in parts, particles, beams, trails, lights and decals." }),
		self:action("Pick", "Colours In Selection", function(anchor)
			self:openPalette(anchor)
		end, "List every colour the selection uses, most used first. Click one to find it."),
		self:field("To", "Replace With", "color"),
		self:field("Tolerance", "Tolerance %", "number", { minimum = 0, maximum = 100, clamp = true, range = { min = 0, max = 30 }, tip = "How close a colour must be to count as a match. 0 only swaps the exact colour." }),
		self:action("Apply", "Swap In Selection", function()
			self:apply()
		end, nil, true),
	}
end

function SwapColorTool:collect()
	local entries = {}
	local byHex = {}

	for _, instance in self:getAffected() do
		colorOps.visit(instance, function(color: Color3)
			local hex = color:ToHex()
			local entry = byHex[hex]

			if not entry then
				entry = { color = Color3.fromHex(hex), hex = hex, count = 0 }
				byHex[hex] = entry
				table.insert(entries, entry)
			end

			entry.count += 1
		end)
	end

	table.sort(entries, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end

		return a.hex < b.hex
	end)

	return entries
end

function SwapColorTool:openPalette(anchor: GuiObject?)
	if not self:requireRoots(false) then
		return
	end

	local entries = self:collect()

	if #entries == 0 then
		self.context.notify(SwapColorTool.messages.noColors)
		return
	end

	local items = {}

	for index, entry in entries do
		if index > SwapColorTool.maximumListed then
			break
		end

		table.insert(items, {
			text = string.format("#%s  (%d)", string.upper(entry.hex), entry.count),
			color = entry.color,
			callback = function()
				self.params.From = entry.color
				self.context.refreshTools()
			end,
		})
	end

	self.context.menu:toggle({ anchor = anchor, items = items, width = SwapColorTool.menuWidth, search = false })
end

function SwapColorTool:apply()
	local roots = self:requireRoots(false)

	if not roots then
		return
	end

	local params = self.params
	local tolerance = math.clamp(params.Tolerance, 0, 100) / 100
	local swapped = 0

	local transform = function(color: Color3): Color3
		if colorOps.getDistance(color, params.From) <= tolerance + 1e-4 then
			swapped += 1

			return params.To
		end

		return color
	end

	self:run("Swap Colours", function()
		for _, instance in self:getAffected() do
			colorOps.apply(instance, transform)
		end
	end)

	if swapped == 0 then
		self.context.notify(SwapColorTool.messages.noMatch)
	else
		self.context.notify(string.format(SwapColorTool.messages.done, swapped, if swapped == 1 then "" else "s"))
	end
end

return SwapColorTool
