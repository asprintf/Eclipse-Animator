--[[ 
    Explicit permission was granted to Eclipse Animator to use this emitter. The license remains intact for any other usage outside of Eclipse Animator. 
    Proof is here: https://postimg.cc/DWNMJYsh
    
    an absolute massive thank you to qwinkle for allowing this, best emitter of all time
]]

--[[
    Qwinkle's Part-Icles runtime, by Qwinkle (QwinkleTee).
    Copyright (C) 2026 Qwinkle. All rights reserved.
    Use is governed by the LICENSE script in this module: free in your own experiences,
    no redistribution, resale or repackaging; monetized experiences credit Qwinkle's Part-Icles.
]]

local RunService = game:GetService("RunService")

local EmitterBursts = {}

local END_TOLERANCE_SECONDS = 1e-6

local trains = {}
local heartbeat = nil

function EmitterBursts.running()
	return #trains
end

function EmitterBursts.step(dt)
	local index = #trains
	while index >= 1 do
		local train = trains[index]
		local ended = not train.stillCurrent()
		if not ended then
			train.elapsed += dt
			ended = train.elapsed >= train.duration - END_TOLERANCE_SECONDS
		end
		if ended then
			trains[index] = trains[#trains]
			trains[#trains] = nil
		else
			local emitter = train.emitter
			train.owed += dt * emitter.Rate * math.clamp(emitter.TimeScale, 0, 1)
			local due = math.floor(train.owed)
			if due > 0 then
				train.owed -= due
				train.emit(emitter, train.count * due)
			end
		end
		index -= 1
	end
	if #trains == 0 and heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
end

local function emitNative(emitter, count)
	emitter:Emit(count)
end

function EmitterBursts.start(emitter, count, duration, stillCurrent, emit, skipFirst)
	if count <= 0 then
		return
	end
	emit = emit or emitNative
	if not skipFirst then
		emit(emitter, count)
	end
	if duration <= 0 then
		return
	end
	table.insert(trains, {
		emitter = emitter,
		count = count,
		duration = duration,
		elapsed = 0,
		owed = 0,
		stillCurrent = stillCurrent,
		emit = emit,
	})
	if not heartbeat then
		heartbeat = RunService.Heartbeat:Connect(EmitterBursts.step)
	end
end

return EmitterBursts
