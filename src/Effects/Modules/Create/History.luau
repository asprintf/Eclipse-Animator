-- riftkuro & seven (from the VFX plugin Arc)
local changeHistoryService = game:GetService("ChangeHistoryService")

local History = {}
History.__index = History

History.prefix = "Arc Create: "

function History.new()
	local self = setmetatable({}, History)

	self.recording = nil
	self.depth = 0

	return self
end

function History:isRecording(): boolean
	return self.depth > 0
end

function History:begin(name: string)
	self.depth += 1

	if self.depth > 1 then
		return
	end

	local success, recording = pcall(function()
		return changeHistoryService:TryBeginRecording(History.prefix .. name)
	end)

	self.recording = if success then recording else nil
end

function History:finish(cancel: boolean?)
	if self.depth == 0 then
		return
	end

	self.depth -= 1

	if self.depth > 0 then
		return
	end

	local recording = self.recording

	self.recording = nil

	if not recording then
		return
	end

	pcall(function()
		local operation = if cancel then Enum.FinishRecordingOperation.Cancel else Enum.FinishRecordingOperation.Commit

		changeHistoryService:FinishRecording(recording, operation)
	end)
end

function History:run(name: string, action: () -> ...any): ...any
	self:begin(name)

	local results = table.pack(pcall(action))

	self:finish(not results[1])

	if not results[1] then
		warn(results[2])
		return nil
	end

	return table.unpack(results, 2, results.n)
end

function History:destroy()
	while self.depth > 0 do
		self:finish()
	end
end

return History
