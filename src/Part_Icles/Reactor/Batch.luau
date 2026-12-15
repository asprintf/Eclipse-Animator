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

local Batch = {}

Batch.LONGEST = 3

local depth = 0
local current = nil

local function release(batch, late)
	if batch.answered then
		return
	end
	batch.answered = true
	local held = batch.held
	batch.held = {}
	for _, answer in ipairs(held) do
		task.spawn(answer, late)
	end
end

local function inPass()
	if depth == 0 then
		return nil
	end
	if not current then
		current = { waits = 0, held = {}, closed = false, answered = false }
	end
	return current
end

function Batch.pass(work, ...)
	depth += 1
	local ok, problem = xpcall(work, debug.traceback, ...)
	depth -= 1
	if depth == 0 then
		local batch = current
		current = nil
		if batch then
			batch.closed = true
			if batch.waits == 0 then
				release(batch, false)
			else
				task.delay(Batch.LONGEST, release, batch, true)
			end
		end
	end
	if not ok then
		error(problem, 0)
	end
end

function Batch.take()
	local batch = inPass()
	if batch then
		batch.waits += 1
	end
	return batch
end

function Batch.give(ticket, answer)
	if not ticket then
		answer(false)
		return
	end
	if ticket.answered then
		answer(true)
		return
	end
	ticket.waits -= 1
	table.insert(ticket.held, answer)
	if ticket.waits == 0 and ticket.closed then
		release(ticket, true)
	end
end

function Batch.hold(answer)
	local batch = inPass()
	if not batch then
		answer(false)
		return
	end
	table.insert(batch.held, answer)
end

return Batch
