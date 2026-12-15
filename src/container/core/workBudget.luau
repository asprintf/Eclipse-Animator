-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local state = require("state")
local workBudget = {}
local runs = {}
local steps = setmetatable({}, { __mode = "kv" })
local watcher

local stall = 5
local watchValue = 0.25

local function dead(thread)
	return type(thread) == "thread" and coroutine.status(thread) == "dead"
end

local function release(run)
	run.finished = true
	if runs[run.thread] == run then
		runs[run.thread] = nil
	end

	if state.ProjectWorkStep == run.step then
		state.ProjectWorkStep = nil
	end

	if run.holding and state.LoadingProject == true and state.ProjectLoadThread == run.thread then
		state.LoadingProject, state.ProjectLoadThread = run.loading, run.owner
	end

	run.holding = false
end

local function watch()
	if watcher then
		return
	end

	watcher = true
	task.spawn(function()
		repeat
			task.wait(watchValue)
			workBudget.settle()
		until next(runs) == nil and not state.LoadingProject
		watcher = nil
	end)
end

function workBudget.settle()
	for thread, run in runs do
		if run.finished or dead(thread) then
			release(run)
		end
	end

	local step = state.ProjectWorkStep
	local owner = step and steps[step]
	if owner and (owner.finished or dead(owner.thread)) then
		state.ProjectWorkStep = nil
	end

	if state.LoadingProject and dead(state.ProjectLoadThread) then
		local live = state.ProjectWorkStep and steps[state.ProjectWorkStep]
		if not live then
			state.ProjectWorkStep = nil
		end

		state.LoadingProject, state.ProjectLoadThread = nil, nil
	end

	if state.LoadingProject then
		watch()
	end
end

function workBudget.busy()
	workBudget.settle()
	local current = coroutine.running()
	local now = os.clock()
	for thread, run in runs do
		if thread ~= current and now - run.progressed < stall then
			return true
		end
	end

	return false
end

function workBudget.wait(timeout, stop)
	local deadline = os.clock() + timeout
	while
		coroutine.isyieldable()
		and os.clock() < deadline
		and not (stop and stop())
		and workBudget.busy()
	do
		task.wait()
	end

	return not workBudget.busy()
end

local function runWithBudget(grace, sliceValue, callback, ...)
	if not coroutine.isyieldable() then
		return callback(...)
	end

	workBudget.settle()
	local thread = coroutine.running()
	local existing = runs[thread]
	if existing then
		if not state.ProjectWorkStep then
			state.ProjectWorkStep = existing.step
		end

		return callback(...)
	end

	if state.ProjectWorkStep then
		return callback(...)
	end

	local run = { thread = thread, started = os.clock(), holding = false }
	run.progressed = run.started
	local slice = run.started
	local function step()
		if coroutine.running() ~= thread then
			return
		end

		local now = os.clock()
		run.progressed = now
		if now - run.started < grace or now - slice < sliceValue or not coroutine.isyieldable() then
			return
		end

		local claim = not state.LoadingProject
		if claim then
			run.loading, run.owner = state.LoadingProject, state.ProjectLoadThread
			state.LoadingProject, state.ProjectLoadThread = true, thread
			run.holding = true
		end

		task.wait()
		if claim and run.holding then
			run.holding = false
			if state.LoadingProject == true and state.ProjectLoadThread == thread then
				state.LoadingProject, state.ProjectLoadThread = run.loading, run.owner
			end
		end

		slice = os.clock()
		run.progressed = slice
	end

	run.step = step
	steps[step] = run
	runs[thread] = run
	state.ProjectWorkStep = step
	watch()
	local result = table.pack(pcall(callback, ...))
	release(run)
	if not result[1] then
		error(result[2], 0)
	end

	return table.unpack(result, 2, result.n)
end

function workBudget.run(callback, ...)
	return runWithBudget(0.08, 1 / 30, callback, ...)
end

function workBudget.runInteractive(callback, ...)
	return runWithBudget(0.005, 0.004, callback, ...)
end

return workBudget
