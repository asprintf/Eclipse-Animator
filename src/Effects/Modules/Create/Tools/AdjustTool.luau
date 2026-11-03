-- riftkuro & seven (from the VFX plugin Arc)
local Tool = require(script.Parent.Tool)

local AdjustTool = Tool.extend()

AdjustTool.id = "Adjust"
AdjustTool.title = "Adjust Properties"
AdjustTool.keywords = "multiply divide add subtract shift math bulk change every property"
AdjustTool.operations = { "Multiply", "Divide", "Add", "Subtract" }
AdjustTool.minimumDivisor = 1e-6

AdjustTool.kinds = {
	number = true,
	NumberRange = true,
	NumberSequence = true,
	Vector3 = true,
	Vector2 = true,
}

AdjustTool.excluded = {
	Position = true,
	Orientation = true,
	ZIndex = true,
}

AdjustTool.messages = {
	noProperty = "Pick a property first. The list shows what the selection has.",
	nothing = "Nothing in the selection has %s.",
	done = "%s changed on %d object%s.",
	divideByZero = "Dividing by zero is not possible. Change the amount.",
}

function AdjustTool.new(context)
	local self = setmetatable({}, AdjustTool)

	Tool.init(self, context, {
		Property = "",
		Operation = "Multiply",
		Amount = 2,
	})

	self.access = context.access

	return self
end

function AdjustTool:isAdjustable(name: string, value): boolean
	return AdjustTool.kinds[typeof(value)] == true and not AdjustTool.excluded[name]
end

function AdjustTool:getPropertyOptions()
	local options = {}
	local seen = {}

	for _, instance in self:getAffected() do
		for _, name in self.access:getPropertyNames(instance) do
			if not seen[name] then
				local success, value = self.access:read(instance, name)

				if success and self:isAdjustable(name, value) then
					seen[name] = true
					table.insert(options, { value = name, label = self.access:getLabel(name) })
				end
			end
		end
	end

	table.sort(options, function(a, b)
		return a.label < b.label
	end)

	return options
end

function AdjustTool:getFields()
	local property = self:field("Property", "Property", "choice", { placeholder = "Choose", tip = "Every property of this name in the selection is changed, on any kind of object." })

	property.getOptions = function()
		return self:getPropertyOptions()
	end

	return {
		property,
		self:choice("Operation", "Operation", AdjustTool.operations),
		self:field("Amount", "Amount", "number", { range = { min = 0, max = 4 }, tip = "Ranges, curves and vectors are changed as a whole, so a curve keeps its shape." }),
		self:action("Apply", "Adjust Selection", function()
			self:apply()
		end, nil, true),
	}
end

function AdjustTool:compute(number: number, operation: string, amount: number): number
	if operation == "Multiply" then
		return number * amount
	elseif operation == "Divide" then
		return number / amount
	elseif operation == "Add" then
		return number + amount
	end

	return number - amount
end

function AdjustTool:adjustSequence(sequence: NumberSequence, operation: string, amount: number): NumberSequence
	local keypoints = {}
	local scales = operation == "Multiply" or operation == "Divide"

	for _, keypoint in sequence.Keypoints do
		local envelope = keypoint.Envelope

		if scales then
			envelope = math.abs(self:compute(envelope, operation, amount))
		end

		table.insert(keypoints, NumberSequenceKeypoint.new(keypoint.Time, self:compute(keypoint.Value, operation, amount), envelope))
	end

	return NumberSequence.new(keypoints)
end

function AdjustTool:adjust(value, operation: string, amount: number)
	local kind = typeof(value)

	if kind == "number" then
		return self:compute(value, operation, amount)
	elseif kind == "NumberRange" then
		local first = self:compute(value.Min, operation, amount)
		local second = self:compute(value.Max, operation, amount)

		return NumberRange.new(math.min(first, second), math.max(first, second))
	elseif kind == "NumberSequence" then
		return self:adjustSequence(value, operation, amount)
	elseif kind == "Vector3" then
		return Vector3.new(self:compute(value.X, operation, amount), self:compute(value.Y, operation, amount), self:compute(value.Z, operation, amount))
	elseif kind == "Vector2" then
		return Vector2.new(self:compute(value.X, operation, amount), self:compute(value.Y, operation, amount))
	end

	return nil
end

function AdjustTool:apply()
	local roots = self:requireRoots(false)

	if not roots then
		return
	end

	local params = self.params
	local name = params.Property
	local messages = AdjustTool.messages

	if name == "" then
		self.context.notify(messages.noProperty)
		return
	end

	if params.Operation == "Divide" and math.abs(params.Amount) < AdjustTool.minimumDivisor then
		self.context.notify(messages.divideByZero)
		return
	end

	local label = self.access:getLabel(name)
	local changed = 0

	self:run("Adjust " .. label, function()
		for _, instance in self:getAffected() do
			if table.find(self.access:getPropertyNames(instance), name) then
				local success, value = self.access:read(instance, name)

				if success and self:isAdjustable(name, value) then
					local adjusted = nil

					pcall(function()
						adjusted = self:adjust(value, params.Operation, params.Amount)
					end)

					if adjusted ~= nil and self.access:write(instance, name, adjusted) then
						changed += 1
					end
				end
			end
		end
	end)

	if changed == 0 then
		self.context.notify(string.format(messages.nothing, label))
	else
		self.context.notify(string.format(messages.done, label, changed, if changed == 1 then "" else "s"))
	end
end

return AdjustTool
