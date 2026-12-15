-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local http = game:GetService("HttpService")
local theme = require("theme")
local video = {}
local url = "http://127.0.0.1:49185"

local listeners = {}
local refs, session, token, response
local accessError
local connected, enabled, busy, closed = false, true, false, true
local ownsSession = false
local companionVersion
local sequence, offset, bestRoundTrip = 0, 0, math.huge
local lastHello = 0
local lastSuccess = 0
local reconnectDelay = 2
local authFailed = false
local lastStart
local themeDirty = true
local unsubscribe
local nextSend = 0
local lastSend, lastPushPosition = 0, nil
local handled = 0
local receiveControl
local generation = 0
local lifetime = {}
local pendingCommand

local function active()
	return refs
		and not refs.State.LimbPointSetupActive
		and refs.ScreenGui.Enabled
		and (
			refs.AnimatorFrame.Visible
			or refs.State.CameraPreview and refs.State.CameraPreview.isFull()
		)
end

local function changed()
	for callback in listeners do
		callback()
	end
end

local function request(path, body)
	local requestGeneration = generation
	local began = os.clock()
	local headers = {}
	if body then
		headers["Content-Type"] = "application/json"
		headers["X-Eclipse-Token"] = token
	end

	local ok, result = pcall(http.RequestAsync, http, {
		Url = url .. path,
		Method = body and "POST" or "GET",
		Headers = headers,
		Body = body and http:JSONEncode(body) or nil,
	})
	if requestGeneration ~= generation then
		return nil
	end

	if not ok or not result.Success then
		if not ok then
			local message = string.lower(tostring(result))
			if
				string.find(message, "permission", 1, true)
				or string.find(message, "denied", 1, true)
				or string.find(message, "not allowed", 1, true)
			then
				accessError =
					"Allow Eclipse Animator HTTP access to 127.0.0.1 in Studio's plugin permissions, then retry."
			elseif string.find(message, "connectfail", 1, true) then
				accessError =
					"No connection to Eclipse Video on port 49185. Open the companion, then retry."
			elseif
				string.find(message, "timedout", 1, true)
				or string.find(message, "timeout", 1, true)
			then
				accessError = "Eclipse Video did not respond. Restart the companion, then retry."
			else
				accessError =
					"Studio could not reach Eclipse Video. Check the companion and plugin HTTP permissions, then retry."
			end
		end

		if ok then
			accessError = "Eclipse Video returned HTTP "
				.. tostring(result.StatusCode)
				.. ". Retry the connection."
		end
		if ok and (result.StatusCode == 403 or result.StatusCode == 401) then
			accessError = "The companion rejected the connection. Restart it, then retry."
			local parsed, data = pcall(http.JSONDecode, http, result.Body)
			if parsed and typeof(data) == "table" and typeof(data.error) == "string" then
				accessError = data.error
			end
		end

		if
			not connected
			or os.clock() - lastSuccess >= 6
			or ok and (result.StatusCode == 403 or result.StatusCode == 401)
		then
			connected = false
			response = nil
			changed()
		end
		return nil
	end

	local parsed, data = pcall(http.JSONDecode, http, result.Body)
	if not parsed or typeof(data) ~= "table" then
		accessError =
			"The local service returned an invalid response. Restart Eclipse Video, then retry."
		connected = false
		response = nil
		changed()
		return nil
	end

	lastSuccess = os.clock()
	accessError = nil
	local elapsed = os.clock() - began

	if path == "/hello" and typeof(data.now) == "number" then
		if elapsed <= bestRoundTrip * 1.5 or elapsed < 0.01 then
			offset = data.now - (began + elapsed * 0.5)
		end

		bestRoundTrip = math.min(bestRoundTrip, elapsed)
	end

	return data
end

local function hello()
	lastHello = os.clock()
	authFailed = false
	local data = request("/hello")
	if not data then
		return connected and typeof(token) == "string"
	end
	if data.app ~= "Eclipse Video" or data.protocol ~= 1 then
		connected = false
		ownsSession = false
		accessError = "Port 49185 is not responding as Eclipse Video. Check which app is using it."
		changed()
		return false
	end

	if token ~= data.token then
		connected = false
		ownsSession = false
		handled = 0
		bestRoundTrip = math.huge
		themeDirty = true
	end

	token = data.token
	companionVersion = data.version
	if data.authorization == 1 then
		accessError = "This companion needs an update for this Eclipse build."
		connected = false
		authFailed = true
		return false
	end
	accessError = nil

	return typeof(token) == "string"
end

local function state(action, timeline, position)
	sequence += 1
	local current = timeline and timeline:GetState()
	local data = {
		action = action,
		session = session,
		seq = sequence,
		ack = handled,
		controllable = timeline ~= nil and active(),
		at = os.clock() + offset,
		position = position or current and current.CurrentTime or 0,
		playing = current and current.Playing and not timeline._playbackPreparation or false,
		preparing = current and current.Playing and timeline._playbackPreparation ~= nil or false,
		fps = current and current.FPS or 60,
		endTime = timeline and timeline:GetPlaybackEndTime() or 0,
		loop = timeline and timeline:IsLooping() or false,
	}
	if action == "state" and data.playing then
		local sampled = timeline._playbackReadyAt or timeline._videoSampleAt
		if sampled then
			data.at = sampled + offset
		end
	end

	if themeDirty then
		data.theme = theme.videoPalette()
		themeDirty = false
	end

	return data
end

local function send(data)
	lastSend = os.clock()
	local result = request("/command", data)
	if result and not closed and data.session == session then
		response = result
		connected = not result.error
		ownsSession = connected and data.action ~= "disconnect"
		if receiveControl then
			receiveControl(result.control)
		end

		changed()
	end

	return result
end

receiveControl = function(control)
	if closed or not enabled or typeof(control) ~= "table" then
		return
	end

	local id = control.id
	if typeof(id) ~= "number" or id ~= id or id % 1 ~= 0 or id <= handled or id > 2 ^ 53 then
		return
	end

	handled = id
	local timeline = refs.State.Timeline
	if not timeline or not active() or timeline:IsExportLocked() then
		return
	end

	local current = timeline:GetState()
	if control.action == "play" then
		task.defer(function()
			while timeline._playbackPreparation and not closed and handled == id do
				task.wait()
			end

			if closed or not enabled or handled ~= id or refs.State.Timeline ~= timeline then
				return
			end

			if not active() or timeline:IsExportLocked() then
				return
			end

			timeline:StartPlayback(true)
		end)
	elseif control.action == "pause" or control.action == "seek" then
		current.Playing = false
		if
			control.action == "seek"
			and typeof(control.position) == "number"
			and control.position == control.position
		then
			current.CurrentTime = math.clamp(control.position, 0, timeline:GetPlaybackEndTime())
			local rig = timeline.refs.GetCurrentRig and timeline.refs.GetCurrentRig()
			if rig then
				timeline:ApplyPoseAtTime(rig, current.CurrentTime)
			end

			timeline:UpdatePlayhead()
		end
	end

	nextSend = 0
end

function video.status()
	return {
		connected = connected,
		enabled = enabled,
		version = companionVersion,
		file = response and response.file or "",
		ready = connected and response and response.ready or false,
		drift = response and response.driftMs or 0,
		error = accessError or response and response.error,
	}
end

function video.subscribe(callback)
	listeners[callback] = true
	return function()
		listeners[callback] = nil
	end
end

function video.retry()
	if closed then
		return
	end
	enabled = true
	connected = false
	accessError = nil
	lastHello = 0
	nextSend = 0
	refs.Plugin:SetSetting("EclipseVideoSync", true)
	changed()
end

function video.setEnabled(value)
	enabled = value
	if not enabled then
		lastStart = nil
		accessError = nil
	end

	refs.Plugin:SetSetting("EclipseVideoSync", enabled)
	if not enabled and connected then
		pendingCommand = state("disconnect", refs.State.Timeline)
	end

	nextSend = 0
	changed()
end

function video.prepare(timeline, position, isCurrent)
	if
		closed
		or not active()
		or not enabled
		or not connected
		or not response
		or not response.ready
		or response.sync == false
		or not isCurrent()
	then
		return nil
	end

	local trip = bestRoundTrip < 1 and bestRoundTrip or 0.03
	local deadline = os.clock() + math.clamp(trip * 1.5 + 0.02, 0.035, 0.12)
	local command = state("start", timeline, position)
	command.deadline = deadline + offset
	command.playing = true
	command.preparing = false
	local marker = {}
	lastStart = marker
	pendingCommand = command
	nextSend = 0
	return deadline
end

function video.push(urgent)
	if closed or not enabled then
		return
	end

	local timeline = refs.State.Timeline
	local current = timeline and timeline:GetState()
	if lastStart and current and not current.Playing then
		lastStart = nil
		local command = state("stop", timeline)
		pendingCommand = command
		nextSend = 0
	end

	if urgent and current and lastPushPosition ~= current.CurrentTime then
		lastPushPosition = current.CurrentTime
		nextSend = math.min(nextSend, lastSend + 0.04)
	end
end

function video.destroy()
	if closed then
		return
	end

	closed = true
	for _, connection in lifetime do
		connection:Disconnect()
	end

	table.clear(lifetime)
	generation += 1
	pendingCommand = nil
	lastStart = nil
	if unsubscribe then
		unsubscribe()
		unsubscribe = nil
	end

	if ownsSession then
		local command = state("disconnect", refs.State.Timeline)
		local savedToken = token
		task.spawn(function()
			pcall(http.RequestAsync, http, {
				Url = url .. "/command",
				Method = "POST",
				Headers = {
					["Content-Type"] = "application/json",
					["X-Eclipse-Token"] = savedToken,
				},
				Body = http:JSONEncode(command),
			})
		end)
	end

	connected = false
	ownsSession = false
	response = nil
	companionVersion = nil
	token = nil
	accessError = nil
	changed()
end

function video.init(options)
	video.destroy()
	refs = options
	session = http:GenerateGUID(false)
	handled = 0
	lastStart = nil
	closed = false
	generation += 1
	local currentGeneration = generation
	busy = false
	pendingCommand = nil
	token = nil
	response = nil
	ownsSession = false
	companionVersion = nil
	sequence = 0
	nextSend = 0
	bestRoundTrip = math.huge
	lastSuccess = 0
	enabled = true
	reconnectDelay = 2
	accessError = nil
	refs.State.VideoBridge = video
	unsubscribe = theme.onChanged(function()
		themeDirty = true
		nextSend = 0
	end)
	table.insert(lifetime, refs.Plugin.Unloading:Once(video.destroy))
	table.insert(lifetime, refs.ScreenGui.Destroying:Once(video.destroy))
	task.spawn(function()
		while not closed and currentGeneration == generation do
			local now = os.clock()
			if not enabled or not active() then
				if ownsSession then
					send(state("disconnect", refs.State.Timeline))
					ownsSession = false
				end
				if connected or response then
					connected = false
					response = nil
					ownsSession = false
					accessError = nil
					changed()
				end
				pendingCommand = nil
				lastStart = nil
				nextSend = 0
				task.wait(0.1)
				continue
			end
			if (enabled or pendingCommand) and not busy and now >= nextSend then
				busy = true
				nextSend = math.huge
				local available = connected
				if not connected or now - lastHello > 4 then
					available = hello()
				end

				if currentGeneration ~= generation then
					return
				end

				if available and enabled and active() then
					local timeline = refs.State.Timeline
					local data = pendingCommand or state("state", timeline)
					pendingCommand = nil
					if not active() then
						data.playing = false
						data.preparing = false
					end

					send(data)
				end

				if currentGeneration ~= generation then
					return
				end

				busy = false
				reconnectDelay = connected and 2 or authFailed and 10 or 3
				nextSend = pendingCommand and 0
					or math.min(
						nextSend,
						os.clock() + (connected and (active() and 0.2 or 1) or reconnectDelay)
					)
			end

			task.wait(0.015)
		end
	end)
end

return video
