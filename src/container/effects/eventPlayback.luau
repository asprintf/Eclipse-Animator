-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local events = require("events")
local previewModule = require("eventPreview")
local realtime = require("realtime")
local preferences = require("preferences")
local organization = require("organization")
local soundsModule = require("sounds")
local studioAudio = require("studioAudio")
local libraryAudio = require("audio")
local playback = {}
local playing = false
local normalActive = false
local closed = false
local preparationVersion = 0
local scrubRequest, scrubWorker
local scrubSerial = 0
local processedTime

local function cancelScrub()
	scrubSerial += 1
	scrubRequest = nil
end

function playback.scrub(timeline, time)
	processedTime = nil
	if closed or timeline:GetState().Playing or timeline:IsExportLocked() then
		return
	end

	playback.pause()
	libraryAudio.stop()
	scrubSerial += 1
	local request = {
		timeline = timeline,
		time = time,
		at = os.clock(),
		serial = scrubSerial,
		version = preparationVersion,
	}
	scrubRequest = request

	local function playLatest()
		local latest = scrubRequest
		if
			not latest
			or latest.version ~= preparationVersion
			or closed
			or playing
			or latest.timeline:GetState().Playing
			or os.clock() - latest.at > 0.2
		then
			return
		end

		soundsModule.scrub(latest.timeline, latest.time)
		task.delay(0.12, function()
			if
				scrubRequest == latest
				and not playing
				and not latest.timeline:GetState().Playing
			then
				soundsModule.stop()
			end
		end)
	end

	if soundsModule.isPrepared() then
		playLatest()
		return
	end

	if scrubWorker then
		return
	end

	local worker = {}
	scrubWorker = worker
	task.spawn(function()
		local ok, ready = pcall(soundsModule.prepare, timeline, function()
			return not closed
				and request.version == preparationVersion
				and not playing
				and not timeline:GetState().Playing
		end)
		if scrubWorker == worker then
			scrubWorker = nil
		end

		if not ok then
			warn("Eclipse audio scrub: " .. tostring(ready))
			return
		end

		if ready then
			playLatest()
		end
	end)
end

local lifecycleConnections = {}
local lastTimeline, lastTime, lastPlaying, lastContinuous, lastRig, lastPose
local activePreview
local seeking = false
local unsubscribe, unsubscribeOrganization, unsubscribeEvents
local enabledTracks = {}
local vfxSignature, soundSignature

local function contentSignature(sounds)
	local parts = {}
	for rig, track in events.all() do
		local content = events.runtimeSignature(track, sounds)
		if content ~= "" and rig.Parent and events.isEnabled(track) then
			table.insert(parts, tostring(rig) .. content)
		end
	end

	table.sort(parts)
	return table.concat(parts, "|")
end

local function rememberEnabledTracks()
	for rig, track in events.all() do
		enabledTracks[rig] = events.isEnabled(track)
	end
end

function playback.attach(plugin, gui)
	studioAudio.attach(plugin)

	local function close()
		closed = true
		playback.clear()
		libraryAudio.stop()
		studioAudio.destroy()
		for _, connection in lifecycleConnections do
			connection:Disconnect()
		end

		table.clear(lifecycleConnections)
		if unsubscribe then
			unsubscribe()
			unsubscribe = nil
		end

		if unsubscribeOrganization then
			unsubscribeOrganization()
			unsubscribeOrganization = nil
		end

		if unsubscribeEvents then
			unsubscribeEvents()
			unsubscribeEvents = nil
		end
	end

	table.insert(lifecycleConnections, plugin.Unloading:Connect(close))
	table.insert(lifecycleConnections, gui.Destroying:Connect(close))
	table.insert(
		lifecycleConnections,
		gui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not gui.Enabled then
				playback.clear()
			end
		end)
	)
end

local reached = Instance.new("BindableEvent")
playback.MarkerReached = reached.Event

function playback.pause()
	if not normalActive then
		return
	end

	normalActive = false
	playing = false
	preparationVersion += 1
	cancelScrub()
	soundsModule.stop()
end

function playback.stop()
	processedTime = nil
	cancelScrub()
	normalActive = false
	playing = false
	preparationVersion += 1
	soundsModule.clear()
end

function playback.disable()
	processedTime = nil
	cancelScrub()
	preparationVersion += 1
	soundsModule.clear()
	realtime.clear()
	previewModule.invalidate()
end

function playback.suspend()
	playback.clear()
end

function playback.preview(timeline, time, isPlaying, continuous, posedRig, posedTime)
	if timeline._eventEditor and timeline._eventEditor.codeEditing then
		return true
	end

	if closed then
		return
	end

	if vfxSignature == nil then
		vfxSignature = contentSignature(false)
	end

	if soundSignature == nil then
		soundSignature = contentSignature(true)
	end

	rememberEnabledTracks()
	if isPlaying or continuous == true then
		seeking = false
	elseif lastTimeline ~= timeline or lastTime == nil or time ~= lastTime then
		seeking = true
	end

	local enabled = preferences.get(seeking and "VFXScrubberPreview" or "VFXPausePreview")
	local preview = if enabled then previewModule elseif seeking then nil else realtime
	if activePreview and activePreview ~= preview then
		activePreview.clear()
	end

	activePreview = preview
	lastTimeline, lastTime, lastPlaying, lastContinuous, lastRig, lastPose =
		timeline, time, isPlaying, continuous, posedRig, posedTime
	if not preview then
		return true
	end

	local ok, err =
		pcall(preview.update, timeline, time, isPlaying, continuous, posedRig, posedTime)
	if not ok then
		preview.clear()
		warn("Eclipse event preview: " .. tostring(err))
	end

	return ok
end

function playback.prepare(timeline, time, posedRig, posedTime, isCurrent)
	if timeline._eventEditor and timeline._eventEditor.codeEditing then
		return false
	end

	cancelScrub()
	normalActive = true
	libraryAudio.stop()
	rememberEnabledTracks()
	local version = preparationVersion
	if
		not soundsModule.prepare(timeline, function()
			return not closed and version == preparationVersion and isCurrent()
		end)
	then
		return false
	end

	if not preferences.get("VFXPausePreview") then
		if closed or not isCurrent() then
			return false
		end

		if activePreview and activePreview ~= realtime then
			activePreview.clear()
		end

		activePreview = realtime
		seeking = false
		lastTimeline, lastTime, lastPlaying, lastContinuous, lastRig, lastPose =
			timeline, time, true, true, posedRig, posedTime
		local ok, ready = pcall(realtime.prepare, timeline, time)
		if not ok then
			realtime.clear()
			warn("Eclipse event playback: " .. tostring(ready))
			return false
		end

		return ready and not closed and version == preparationVersion and isCurrent()
	end

	local lastProgress = os.clock()
	local simulatedTime, availableVisuals
	while not closed and version == preparationVersion and isCurrent() do
		if not playback.preview(timeline, time, true, true, posedRig, posedTime) then
			return false
		end

		local status = previewModule.status()
		if not status or status.ready then
			return not closed and version == preparationVersion and isCurrent()
		end
		if status.simulatedTime ~= simulatedTime or status.availableVisuals ~= availableVisuals then
			simulatedTime, availableVisuals = status.simulatedTime, status.availableVisuals
			lastProgress = os.clock()
		elseif os.clock() - lastProgress >= 5 then
			require("notification").show("VFX PREVIEW", "Playback paused while effects were preparing. Try Play again.", 5)
			return false
		end

		task.wait()
	end

	return false
end

local function process(timeline, first, last, inclusive)
	local state = require("state")
	local effects = state.EclipseFXKeys
	if state.Timeline == timeline and effects and effects.advance then
		playback.didFire = effects.advance(first, last, inclusive) > 0 or playback.didFire
	end
	if not preferences.get("VFXPausePreview") then
		realtime.queue(timeline, first, last, inclusive)
	end

	local fps = timeline:GetState().FPS
	local due = {}
	for _, track in events.all() do
		if not events.isEnabled(track) or not track.Rig.Parent then
			continue
		end

		for _, entry in events.range(track, first, last, inclusive, fps, false) do
			table.insert(due, entry)
		end
	end

	table.sort(due, function(a, b)
		return a.time < b.time or a.time == b.time and a.event.Id < b.event.Id
	end)
	playback.didFire = #due > 0 or playback.didFire
	for _, entry in due do
		soundsModule.play(entry.rig, entry.event, math.max(0, last - entry.time), timeline)
		for _, marker in events.markers(entry.event) do
			if marker.Name ~= "" then
				reached:Fire(entry.rig, marker.Name, marker.Parameter)
			end
		end
	end
end

function playback.advance(timeline, startTime, dt, finish, looping, first)
	if timeline._eventEditor and timeline._eventEditor.codeEditing then
		return
	end

	first = math.clamp(first or 0, 0, math.max(0, finish - 1e-6))
	normalActive = true
	playback.didFire = false
	local inclusive = not playing
		and (processedTime == nil or math.abs(startTime - processedTime) > 1e-7)
	if not playing then
		soundsModule.resume(timeline, startTime, not inclusive)
	end

	playing = true
	local stop = startTime + dt
	if not looping or finish <= 0 then
		process(timeline, startTime, math.min(stop, finish), inclusive)
		soundsModule.update(math.min(stop, finish))
		processedTime = math.min(stop, finish)
		if stop >= finish then
			playing = false
		end

		return
	end

	local from = startTime
	if stop >= finish and preferences.get("VFXPausePreview") then
		previewModule.invalidate()
	end

	while stop >= finish do
		process(timeline, from, finish, inclusive)
		soundsModule.stop()
		stop -= finish - first
		from = first
		inclusive = true
	end

	process(timeline, from, stop, inclusive)
	soundsModule.update(stop)
	processedTime = stop
end

function playback.clear()
	processedTime = nil
	cancelScrub()
	normalActive = false
	playing = false
	preparationVersion += 1
	soundsModule.clear()
	realtime.clear()
	previewModule.clear()
	activePreview = nil
	seeking = false
	lastTimeline, lastTime, lastPlaying, lastContinuous, lastRig, lastPose =
		nil, nil, nil, nil, nil, nil
end

unsubscribeEvents = events.subscribe(function()
	if closed then
		return
	end

	local vfx, sounds = contentSignature(false), contentSignature(true)
	if vfxSignature ~= nil and vfx ~= vfxSignature then
		realtime.clear()
		previewModule.invalidate()
	end

	if soundSignature ~= nil and sounds ~= soundSignature then
		preparationVersion += 1
		soundsModule.clear()
	end

	vfxSignature, soundSignature = vfx, sounds
end)
unsubscribe = preferences.subscribe(function(key)
	if
		closed
		or (
			key ~= "VFXScrubberPreview"
			and key ~= "VFXPausePreview"
			and key ~= "VFXFollowsFPS"
			and key ~= "DefaultFPS"
		)
	then
		return
	end

	playing = false
	preparationVersion += 1
	soundsModule.clear()
	realtime.clear()
	previewModule.clear()
	if lastTimeline then
		playback.preview(lastTimeline, lastTime, lastPlaying, lastContinuous, lastRig, lastPose)
	end
end)
unsubscribeOrganization = organization.subscribe(function()
	local nextEnabled, changed = {}, false
	for rig, track in events.all() do
		local enabled = events.isEnabled(track)
		nextEnabled[rig] = enabled
		local previous = enabledTracks[rig]
		if previous == nil then
			previous = track.Enabled ~= false
		end

		if previous ~= enabled then
			changed = true
		end
	end

	for rig, enabled in enabledTracks do
		if enabled and nextEnabled[rig] == nil then
			changed = true
		end
	end

	enabledTracks = nextEnabled
	if changed and not closed then
		preparationVersion += 1
		soundsModule.clear()
		realtime.clear()
		previewModule.invalidate()
		if lastTimeline then
			playback.preview(lastTimeline, lastTime, lastPlaying, lastContinuous, lastRig, lastPose)
		end
	end
end)
return playback
