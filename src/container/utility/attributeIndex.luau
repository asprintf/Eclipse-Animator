local AttributeIndex = {}
AttributeIndex.__index = AttributeIndex

local indexes = {}

function AttributeIndex.get(name)
	local index = indexes[name]
	if not index then
		index = setmetatable({
			name = name,
			byValue = {},
			ready = false,
			connections = {},
		}, AttributeIndex)
		indexes[name] = index
	end

	return index
end

function AttributeIndex.note(name, instance)
	local index = indexes[name]
	if index and index.ready then
		index:add(instance)
	end
end

function AttributeIndex:add(instance)
	local value = instance:GetAttribute(self.name)
	if value == nil then
		return
	end

	local set = self.byValue[value]
	if not set then
		set = setmetatable({}, { __mode = "k" })
		self.byValue[value] = set
	end

	set[instance] = true
end

function AttributeIndex:remove(instance)
	local value = instance:GetAttribute(self.name)
	local set = value ~= nil and self.byValue[value]
	if set then
		set[instance] = nil
		if next(set) == nil then
			self.byValue[value] = nil
		end
	end
end

function AttributeIndex:ensure()
	if self.ready then
		return
	end

	self.ready = true
	for _, descendant in workspace:GetDescendants() do
		self:add(descendant)
	end

	table.insert(self.connections, workspace.DescendantAdded:Connect(function(descendant)
		self:add(descendant)
	end))
	table.insert(self.connections, workspace.DescendantRemoving:Connect(function(descendant)
		self:remove(descendant)
	end))
end

function AttributeIndex:find(value, accept)
	self:ensure()
	local matches = {}
	local set = self.byValue[value]
	if not set then
		return matches
	end

	for instance in set do
		if instance.Parent and instance:IsDescendantOf(workspace) and instance:GetAttribute(self.name) == value then
			if not accept or accept(instance) then
				table.insert(matches, instance)
			end
		else
			set[instance] = nil
		end
	end

	return matches
end

function AttributeIndex:destroy()
	for _, connection in self.connections do
		connection:Disconnect()
	end

	table.clear(self.connections)
	table.clear(self.byValue)
	self.ready = false
	indexes[self.name] = nil
end

return AttributeIndex
