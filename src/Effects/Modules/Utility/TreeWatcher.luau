local TreeWatcher = {}
TreeWatcher.__index = TreeWatcher

function TreeWatcher.new(root: Instance, onChanged: (Instance) -> (), ignore: ((Instance) -> boolean)?)
	local self = setmetatable({}, TreeWatcher)

	self.root = root
	self.onChanged = onChanged
	self.ignore = ignore
	self.tracked = {}
	self.sweepPending = false
	self.destroyed = false

	self:track(root)

	return self
end

function TreeWatcher:isIgnored(instance: Instance): boolean
	if instance == self.root or not self.ignore then
		return false
	end

	local ok, ignored = pcall(self.ignore, instance)

	return ok and ignored == true
end

function TreeWatcher:contains(instance: Instance): boolean
	return instance == self.root or instance:IsDescendantOf(self.root)
end

function TreeWatcher:track(instance: Instance)
	if self.destroyed or self.tracked[instance] or self:isIgnored(instance) then
		return
	end

	local ok, connections = pcall(function()
		return {
			instance.ChildAdded:Connect(function(child)
				self:onAdded(child)
			end),
			instance.ChildRemoved:Connect(function(child)
				self:onRemoved(child)
			end),
		}
	end)

	if not ok then
		return
	end

	self.tracked[instance] = connections

	for _, child in instance:GetChildren() do
		self:track(child)
	end
end

function TreeWatcher:untrack(instance: Instance)
	local connections = self.tracked[instance]

	if not connections then
		return
	end

	self.tracked[instance] = nil

	for _, connection in connections do
		connection:Disconnect()
	end
end

function TreeWatcher:onAdded(child: Instance)
	if self.destroyed or self:isIgnored(child) then
		return
	end

	self:track(child)
	self:changed(child)
end

function TreeWatcher:onRemoved(child: Instance)
	if self.destroyed or self:isIgnored(child) then
		return
	end

	self:scheduleSweep()
	self:changed(child)
end

function TreeWatcher:changed(instance: Instance)
	local ok, problem = pcall(self.onChanged, instance)

	if not ok then
		warn(problem)
	end
end

function TreeWatcher:scheduleSweep()
	if self.sweepPending then
		return
	end

	self.sweepPending = true

	task.defer(function()
		self.sweepPending = false
		self:sweep()
	end)
end

function TreeWatcher:sweep()
	if self.destroyed then
		return
	end

	local stale = {}

	for instance in self.tracked do
		if not self:contains(instance) then
			table.insert(stale, instance)
		end
	end

	for _, instance in stale do
		self:untrack(instance)
	end
end

function TreeWatcher:count(): number
	local total = 0

	for _ in self.tracked do
		total += 1
	end

	return total
end

function TreeWatcher:destroy()
	if self.destroyed then
		return
	end

	self.destroyed = true

	for _, connections in self.tracked do
		for _, connection in connections do
			connection:Disconnect()
		end
	end

	table.clear(self.tracked)
end

TreeWatcher.Disconnect = TreeWatcher.destroy

return TreeWatcher
