-- riftkuro & seven (from the VFX plugin Arc)
local Organizer = {}
Organizer.__index = Organizer

Organizer.containerName = "Organization"
Organizer.folderAttribute = "ArcFolder"
Organizer.anchorName = "Anchor"
Organizer.memberName = "Member"
Organizer.indexAttribute = "Index"
Organizer.defaultName = "Folder"
Organizer.particleGroupAttribute = "ArcParticleGroup"

function Organizer.new(project: Instance)
	local self = setmetatable({}, Organizer)

	self.project = project
	self.container = nil
	self.owners = {}
	self.members = {}
	self.anchors = {}
	self.knownParents = setmetatable({}, { __mode = "k" })

	self:load()

	return self
 end

function Organizer:getContainer(create: boolean): Folder?
	if self.container and self.container.Parent == self.project then
		return self.container
	end

	local container = self.project:FindFirstChild(Organizer.containerName)

	if not container and create then
		container = Instance.new("Folder")
		container.Name = Organizer.containerName
		container.Parent = self.project
	end

	self.container = container

	return container
end

function Organizer:isFolder(instance: Instance?): boolean
	return instance ~= nil and instance:IsA("Folder") and instance:GetAttribute(Organizer.folderAttribute) == true
end

function Organizer:isParticleGroup(instance: Instance?): boolean
	return self:isFolder(instance) and instance:GetAttribute(Organizer.particleGroupAttribute) == true
end

function Organizer:getParticleGroup(item: Instance): Folder?
	local record = self.owners[item]
	local guard = 0

	while record and guard < 64 do
		if self:isParticleGroup(record) then
			return record
		end

		record = self.owners[record]
		guard += 1
	end

	return nil
end

function Organizer:getParticleGroups(): { Folder }
	local groups = {}

	for record in self.members do
		if record.Parent and self:isParticleGroup(record) then
			table.insert(groups, record)
		end
	end

	return groups
end

function Organizer:isAlive(instance: Instance?): boolean
	if not instance or not instance.Parent then
		return false
	end

	return instance:IsDescendantOf(self.project)
end

function Organizer:getRecords(): { Folder }
	local container = self:getContainer(false)
	local records = {}

	if container then
		for _, child in container:GetChildren() do
			if self:isFolder(child) then
				table.insert(records, child)
			end
		end
	end

	return records
end

function Organizer:readMembers(record: Folder): { Instance }
	local values = {}

	for _, child in record:GetChildren() do
		if child:IsA("ObjectValue") and child.Name == Organizer.memberName then
			table.insert(values, child)
		end
	end

	table.sort(values, function(a, b)
		return (a:GetAttribute(Organizer.indexAttribute) or 0) < (b:GetAttribute(Organizer.indexAttribute) or 0)
	end)

	local members = {}

	for _, value in values do
		if self:isAlive(value.Value) then
			table.insert(members, value.Value)
		end
	end

	return members
end

function Organizer:readAnchor(record: Folder): Instance?
	local anchor = record:FindFirstChild(Organizer.anchorName)

	if anchor and anchor:IsA("ObjectValue") and self:isAlive(anchor.Value) then
		return anchor.Value
	end

	return nil
end

function Organizer:load()
	table.clear(self.owners)
	table.clear(self.members)
	table.clear(self.anchors)

	for _, record in self:getRecords() do
		self.members[record] = self:readMembers(record)
		self.anchors[record] = self:readAnchor(record)
	end

	for record, members in self.members do
		for _, member in members do
			if not self.owners[member] then
				self.owners[member] = record
			end
		end
	end

	self:releaseMoved()
end

function Organizer:releaseMoved()
	for record, members in self.members do
		local changed = false

		for index = #members, 1, -1 do
			local member = members[index]
			local known = self.knownParents[member]

			if known ~= nil and known ~= member.Parent and not self:isFolder(member) then
				table.remove(members, index)

				if self.owners[member] == record then
					self.owners[member] = nil
				end

				self.knownParents[member] = nil
				changed = true
			end
		end

		if changed then
			self:write(record)
		end
	end

	table.clear(self.knownParents)

	for member in self.owners do
		if not self:isFolder(member) then
			self.knownParents[member] = member.Parent
		end
	end
end

function Organizer:write(record: Folder)
	for _, child in record:GetChildren() do
		if child:IsA("ObjectValue") then
			child:Destroy()
		end
	end

	local anchor = self.anchors[record]

	if anchor then
		local value = Instance.new("ObjectValue")
		value.Name = Organizer.anchorName
		value.Value = anchor
		value.Parent = record
	end

	for index, member in self.members[record] or {} do
		local value = Instance.new("ObjectValue")
		value.Name = Organizer.memberName
		value.Value = member
		value:SetAttribute(Organizer.indexAttribute, index)
		value.Parent = record
	end
end

function Organizer:getOwner(item: Instance): Folder?
	return self.owners[item]
end

function Organizer:getMembers(record: Folder): { Instance }
	local members = {}

	for _, member in self.members[record] or {} do
		if self:isAlive(member) then
			table.insert(members, member)
		end
	end

	return members
end

function Organizer:getTopRecord(item: Instance): Folder?
	local record = self.owners[item]
	local guard = 0

	while record and self.owners[record] and guard < 64 do
		record = self.owners[record]
		guard += 1
	end

	return record
end

function Organizer:getDisplayChildren(parent: Instance): { Instance }
	if self:isFolder(parent) then
		return self:getMembers(parent)
	end

	local children = {}
	local emitted = {}

	for _, child in parent:GetChildren() do
		local top = self:getTopRecord(child)

		if not top then
			table.insert(children, child)
		elseif self.anchors[top] == parent and not emitted[top] then
			emitted[top] = true
			table.insert(children, top)
		end
	end

	for record, anchor in self.anchors do
		if anchor == parent and not emitted[record] and not self.owners[record] and record.Parent then
			emitted[record] = true
			table.insert(children, record)
		end
	end

	return children
end

function Organizer:getListParent(item: Instance): Instance?
	return self.owners[item] or item.Parent
end

function Organizer:containsRecord(record: Folder, target: Instance): boolean
	if record == target then
		return true
	end

	for _, member in self.members[record] or {} do
		if self:isFolder(member) and self:containsRecord(member, target) then
			return true
		end
	end

	return false
end

function Organizer:removeFromOwner(item: Instance)
	local owner = self.owners[item]

	if not owner then
		return
	end

	local members = self.members[owner]
	local index = members and table.find(members, item)

	if index then
		table.remove(members, index)
	end

	self.owners[item] = nil
	self:write(owner)
end

function Organizer:filterItems(items: { Instance }): { Instance }
	local filtered = {}
	local seen = {}

	for _, item in items do
		if not seen[item] and self:isAlive(item) then
			seen[item] = true
			table.insert(filtered, item)
		end
	end

	local result = {}

	for _, item in filtered do
		local covered = false

		for _, other in filtered do
			if other ~= item and not self:isFolder(other) and item:IsDescendantOf(other) and not self.owners[item] then
				covered = true
				break
			end
		end

		if not covered then
			table.insert(result, item)
		end
	end

	return result
end

function Organizer:createFolder(items: { Instance }, options): Folder?
	options = options or {}

	local members = self:filterItems(items)

	if #members == 0 then
		return nil
	end

	local first = members[1]
	local owner = self.owners[first]
	local container = self:getContainer(true)
	local record = Instance.new("Folder")

	record.Name = options.name or Organizer.defaultName
	record:SetAttribute(Organizer.folderAttribute, true)

	if options.particleGroup then
		record:SetAttribute(Organizer.particleGroupAttribute, true)
	end

	local insertIndex = nil

	if owner then
		insertIndex = table.find(self.members[owner], first)
	else
		self.anchors[record] = first.Parent
	end

	for _, member in members do
		self:removeFromOwner(member)
	end

	self.members[record] = members

	for _, member in members do
		self.owners[member] = record
	end

	record.Parent = container
	self:write(record)

	if owner then
		local ownerMembers = self.members[owner]
		table.insert(ownerMembers, math.clamp(insertIndex or #ownerMembers + 1, 1, #ownerMembers + 1), record)
		self.owners[record] = owner
		self:write(owner)
	end

	return record
end

function Organizer:ungroup(record: Folder): { Instance }?
	if not self:isFolder(record) or not self.members[record] then
		return nil
	end

	local members = self:getMembers(record)
	local owner = self.owners[record]
	local anchor = self.anchors[record]

	if owner then
		local ownerMembers = self.members[owner]
		local index = table.find(ownerMembers, record) or #ownerMembers + 1

		if ownerMembers[index] == record then
			table.remove(ownerMembers, index)
		end

		for offset, member in members do
			table.insert(ownerMembers, math.min(index + offset - 1, #ownerMembers + 1), member)
			self.owners[member] = owner
		end

		self:write(owner)
	else
		for _, member in members do
			self.owners[member] = nil

			if self:isFolder(member) then
				self.anchors[member] = anchor
				self:write(member)
			end
		end
	end

	self.owners[record] = nil
	self.members[record] = nil
	self.anchors[record] = nil
	record:Destroy()

	return members
end

function Organizer:canMoveInto(item: Instance, record: Folder): boolean
	if item == record or not self:isAlive(item) or self.owners[item] == record then
		return false
	end

	if self:isFolder(item) and self:containsRecord(item, record) then
		return false
	end

	if self:isParticleGroup(record) and not item:IsA("ParticleEmitter") then
		return false
	end

	return true
end

function Organizer:moveInto(items: { Instance }, record: Folder): boolean
	if not self:isFolder(record) or not self.members[record] then
		return false
	end

	local moved = false

	for _, item in items do
		if self:canMoveInto(item, record) then
			self:removeFromOwner(item)

			if self:isFolder(item) then
				self.anchors[item] = nil
			end

			table.insert(self.members[record], item)
			self.owners[item] = record

			if self:isFolder(item) then
				self:write(item)
			end

			moved = true
		end
	end

	if moved then
		self:write(record)
	end

	return moved
end

function Organizer:moveOut(items: { Instance }): boolean
	local moved = false

	for _, item in items do
		if self.owners[item] then
			local top = self:getTopRecord(item)
			local anchor = top and self.anchors[top]

			self:removeFromOwner(item)

			if self:isFolder(item) then
				self.anchors[item] = anchor
				self:write(item)
			end

			moved = true
		end
	end

	return moved
end

function Organizer:rename(record: Folder, name: string)
	local trimmed = string.gsub(name, "^%s+", "")
	trimmed = string.gsub(trimmed, "%s+$", "")

	if trimmed ~= "" and self:isFolder(record) then
		record.Name = trimmed
	end
end

function Organizer:collectInstances(record: Folder, into: { Instance }?): { Instance }
	local result = into or {}

	for _, member in self:getMembers(record) do
		if self:isFolder(member) then
			self:collectInstances(member, result)
		else
			table.insert(result, member)
		end
	end

	return result
end

return Organizer
