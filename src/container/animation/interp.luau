--!native
-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local interp = {}

local defaults = require("defaults")
local easingModule = require("easing")
local bezier = require("bezier")
local quat = require("quaternion")
local channelEasing = require("channelEasing")
local poseCache = require("poseCache")
local graphCurves

local vectorHandles = { Vector = true, Free = true }
local rawTimeline

function interp.isFrameCut(prevD, nextD)
	if prevD and prevD.EclipseContinuousSample then
		return false
	end
	local prevTime, nextTime = prevD and prevD.Time, nextD and nextD.Time
	if type(prevTime) ~= "number" or type(nextTime) ~= "number" then
		return false
	end

	if not rawTimeline then
		local ok, raw = pcall(require, "rawState")
		rawTimeline = ok and raw and raw.Timeline or false
	end

	local fps = rawTimeline and rawTimeline.FPS
	if type(fps) ~= "number" or fps <= 0 then
		return false
	end

	local gap = nextTime - prevTime
	return gap > 0 and gap <= 1 / fps + 1e-6
end
local smoothHandles = { Automatic = true, Aligned = true, AutoClamped = true }
local fallbackHandle = "AutoClamped"
local handleNames = {}
local channelViews = {}
local fieldViews = {}
local automaticViews = {}

local function normalizeHandleName(name)
	if type(name) ~= "string" then
		return nil
	end

	local cached = handleNames[name]
	if cached == nil then
		local stripped = string.gsub(name, "%s+", "")
		cached = (vectorHandles[stripped] or smoothHandles[stripped]) and stripped or false
		handleNames[name] = cached
	end

	return cached or nil
end

local function viewName(field, channelId)
	if channelId then
		local name = channelViews[channelId]
		if not name then
			name = "channel:" .. channelId
			channelViews[channelId] = name
		end

		return name
	end

	if field then
		local name = fieldViews[field]
		if not name then
			name = "field:" .. field
			fieldViews[field] = name
		end

		return name
	end

	return "all"
end

local function automaticViewName(prefix, suffix)
	local names = automaticViews[prefix]
	if not names then
		names = {}
		automaticViews[prefix] = names
	end

	local name = names[suffix]
	if not name then
		name = prefix .. ":" .. suffix
		names[suffix] = name
	end

	return name
end

local function resolveHandleName(keyData)
	local own = keyData and normalizeHandleName(keyData.HandleType)
	if own then
		return own
	end

	return normalizeHandleName(defaults.HandleType) or fallbackHandle
end

local function clampedAxis(c, p, n, autoVal)
	if (c >= p and c >= n) or (c <= p and c <= n) then
		return 0
	end

	return autoVal
end

local function clampedTangent(curPos, leftPos, rightPos, autoTan)
	return Vector3.new(
		clampedAxis(curPos.X, leftPos.X, rightPos.X, autoTan.X),
		clampedAxis(curPos.Y, leftPos.Y, rightPos.Y, autoTan.Y),
		clampedAxis(curPos.Z, leftPos.Z, rightPos.Z, autoTan.Z)
	)
end

local function computeOutTangent(
	prevPrevD,
	prevPrevTime,
	prevD,
	nextD,
	segmentDt,
	handleName,
	field
)
	local curPos = prevD[field].Position
	local nextPos = nextD[field].Position

	if vectorHandles[handleName] or not prevPrevD then
		return nextPos - curPos
	end

	local farPos = prevPrevD[field].Position
	local span = nextD.Time - prevPrevTime
	local scale = (span > 0) and (segmentDt / span) or 0
	local autoTan = (nextPos - farPos) * scale

	if handleName == "AutoClamped" then
		return clampedTangent(curPos, farPos, nextPos, autoTan)
	end

	return autoTan
end

local function computeInTangent(prevD, nextD, nextNextD, nextNextTime, segmentDt, handleName, field)
	local prevPos = prevD[field].Position
	local curPos = nextD[field].Position

	if vectorHandles[handleName] or not nextNextD then
		return curPos - prevPos
	end

	local farPos = nextNextD[field].Position
	local span = nextNextTime - prevD.Time
	local scale = (span > 0) and (segmentDt / span) or 0
	local autoTan = (farPos - prevPos) * scale

	if handleName == "AutoClamped" then
		return clampedTangent(curPos, prevPos, farPos, autoTan)
	end

	return autoTan
end

function interp.index(bucket, field, channelId)
	if not bucket then
		return nil
	end

	local cache = poseCache.poseCache()
	if not cache or not cache.persistent then
		return nil
	end

	cache.keyIndexes = cache.keyIndexes or setmetatable({}, { __mode = "k" })
	local views = cache.keyIndexes[bucket]
	if not views then
		views = {}
		cache.keyIndexes[bucket] = views
	end

	local name = viewName(field, channelId)
	if views[name] ~= nil then
		return views[name] or nil
	end

	local ordered = (field or channelId) and interp.index(bucket)
	if ordered then
		local filtered = {}
		for _, entry in ordered do
			local key = entry.key
			if channelId then
				local channel = key.Channels and key.Channels[channelId]
				if channel and channel.Value ~= nil then
					table.insert(filtered, entry)
				end
			elseif key[field] then
				table.insert(filtered, entry)
			end
		end

		views[name] = filtered
		return filtered
	end

	local index = {}
	for frame, key in bucket do
		if type(key) == "table" and type(key.Time) == "number" then
			local channel = channelId and key.Channels and key.Channels[channelId]
			if channelId and (not channel or channel.Value == nil) then
				continue
			end

			if not channelId and field and not key[field] then
				continue
			end

			if
				key.Time ~= key.Time
				or math.abs(key.Time) == math.huge
				or not field and not channelId and type(frame) ~= "number"
			then
				views[name] = false
				return nil
			end

			table.insert(index, { key = key, time = key.Time, frame = frame })
		end
	end

	table.sort(index, function(a, b)
		return a.time < b.time
	end)
	for i = 2, #index do
		if
			index[i].time == index[i - 1].time
			or not field and not channelId and index[i].frame <= index[i - 1].frame
		then
			views[name] = false
			return nil
		end
	end

	views[name] = index
	return index
end

function interp.search(index, time)
	local low, high, previous = 1, #index, 0
	while low <= high do
		local mid = (low + high) // 2
		if index[mid].time <= time then
			previous = mid
			low = mid + 1
		else
			high = mid - 1
		end
	end

	return previous,
		if previous > 0 and index[previous].time == time then previous else previous + 1
end

local function findFlankingData(bucket, prevTime, nextTime, field, loopEndTime, channelId)
	local index = interp.index(bucket, field, channelId)
	if index then
		local p = interp.search(index, prevTime)
		if p > 0 and index[p].time == prevTime then
			p -= 1
		end

		local _, n = interp.search(index, nextTime)
		if index[n] and index[n].time == nextTime then
			n += 1
		end

		local before, after = index[p], index[n]
		local bt, nt = before and before.time, after and after.time
		if loopEndTime and loopEndTime > 0 then
			if not before and #index >= 2 then
				before = index[#index - 1]
				bt = before.time - loopEndTime
			end

			if not after and #index >= 2 then
				after = index[2]
				nt = after.time + loopEndTime
			end
		end

		if bt and bt >= prevTime then
			before = nil
			bt = nil
		end

		if nt and nt <= nextTime then
			after = nil
			nt = nil
		end

		return before and before.key, bt, after and after.key, nt
	end

	local prevPrevD = nil
	local prevPrevTime = nil
	local nextNextD = nil
	local nextNextTime = nil

	local firstD, firstT = nil, nil
	local secondD, secondT = nil, nil
	local lastD, lastT = nil, nil
	local secondLastD, secondLastT = nil, nil
	local wrap = loopEndTime ~= nil and loopEndTime > 0

	for _, data in bucket do
		if not data or data.Time == nil then
			continue
		end

		if channelId then
			local channel = data.Channels and data.Channels[channelId]
			if not channel or channel.Value == nil then
				continue
			end
		elseif not data[field] then
			continue
		end

		local t = data.Time

		if t < prevTime and (not prevPrevTime or t > prevPrevTime) then
			prevPrevTime = t
			prevPrevD = data
		end

		if t > nextTime and (not nextNextTime or t < nextNextTime) then
			nextNextTime = t
			nextNextD = data
		end

		if wrap then
			if not firstT or t < firstT then
				secondD, secondT = firstD, firstT
				firstD, firstT = data, t
			elseif not secondT or t < secondT then
				secondD, secondT = data, t
			end

			if not lastT or t > lastT then
				secondLastD, secondLastT = lastD, lastT
				lastD, lastT = data, t
			elseif not secondLastT or t > secondLastT then
				secondLastD, secondLastT = data, t
			end
		end
	end

	if wrap then
		if not prevPrevD and secondLastD then
			prevPrevD = secondLastD
			prevPrevTime = secondLastT - loopEndTime
		end

		if not nextNextD and secondD then
			nextNextD = secondD
			nextNextTime = secondT + loopEndTime
		end
	end

	if prevPrevTime and prevPrevTime >= prevTime then
		prevPrevD, prevPrevTime = nil, nil
	end

	if nextNextTime and nextNextTime <= nextTime then
		nextNextD, nextNextTime = nil, nil
	end

	return prevPrevD, prevPrevTime, nextNextD, nextNextTime
end

local function hermiteCubic(p0, p1, m0, m1, t)
	local t2 = t * t
	local t3 = t2 * t
	local h00 = 2 * t3 - 3 * t2 + 1
	local h10 = t3 - 2 * t2 + t
	local h01 = -2 * t3 + 3 * t2
	local h11 = t3 - t2
	return p0 * h00 + m0 * h10 + p1 * h01 + m1 * h11
end

local autoHandles = { Automatic = true, AutoClamped = true }
local defaultBezier = { 0.42, 0, 0.58, 1 }
local quaternionChannels = { qrot_w = "w", qrot_x = "x", qrot_y = "y", qrot_z = "z" }

function interp.usesAutomaticBezier(prevD, nextD)
	if not prevD or not nextD or prevD.PathTangentOut or nextD.PathTangentIn then
		return false
	end

	local style = prevD.EasingStyle or defaults.EasingStyle
	if (typeof(style) == "EnumItem" and style.Name or style) ~= "Bezier" then
		return false
	end

	local prevHandle, nextHandle = resolveHandleName(prevD), resolveHandleName(nextD)
	if
		not (autoHandles[prevHandle] or prevHandle == "Vector")
		or not (autoHandles[nextHandle] or nextHandle == "Vector")
		or not (autoHandles[prevHandle] or autoHandles[nextHandle])
	then
		return false
	end

	local points = prevD.BezierPoints or defaults.BezierPoints
	if points then
		for i, value in defaultBezier do
			if type(points[i]) ~= "number" or math.abs(points[i] - value) > 1e-7 then
				return false
			end
		end
	end

	return true
end

local function automaticSegment(before, beforeTime, prevD, nextD, after, afterTime, alpha)
	local prevTime, nextTime = prevD.Time, nextD.Time
	if not prevTime or not nextTime or nextTime <= prevTime then
		return nil
	end

	local prevHandle, nextHandle = resolveHandleName(prevD), resolveHandleName(nextD)
	local prevLeft, prevRight = bezier.lengths(beforeTime, prevTime, nextTime, prevHandle)
	local nextLeft, nextRight = bezier.lengths(prevTime, nextTime, afterTime, nextHandle)
	local duration = nextTime - prevTime
	return {
		beforeTime = beforeTime,
		prevTime = prevTime,
		nextTime = nextTime,
		afterTime = afterTime,
		prevHandle = prevHandle,
		nextHandle = nextHandle,
		prevLeft = prevLeft,
		prevRight = prevRight,
		nextLeft = nextLeft,
		nextRight = nextRight,
		u = bezier.parameter(alpha, prevRight / duration, 1 - nextLeft / duration),
	}
end

local function automaticControls(segment, before, previous, following, after)
	local _, outgoing = bezier.handles(
		before,
		previous,
		following,
		segment.beforeTime,
		segment.prevTime,
		segment.nextTime,
		segment.prevLeft,
		segment.prevRight,
		segment.prevHandle
	)
	local incoming = bezier.handles(
		previous,
		following,
		after,
		segment.prevTime,
		segment.nextTime,
		segment.afterTime,
		segment.nextLeft,
		segment.nextRight,
		segment.nextHandle
	)
	return outgoing, incoming
end

local function automaticValue(segment, before, previous, following, after)
	local outgoing, incoming = automaticControls(segment, before, previous, following, after)
	return bezier.cubic(previous, outgoing, incoming, following, segment.u)
end

local function automaticPosition(segment, before, previous, following, after)
	return Vector3.new(
		automaticValue(segment, before and before.X, previous.X, following.X, after and after.X),
		automaticValue(segment, before and before.Y, previous.Y, following.Y, after and after.Y),
		automaticValue(segment, before and before.Z, previous.Z, following.Z, after and after.Z)
	)
end

local function legacyAutomaticRotation(segment, beforeCf, prevCf, nextCf, afterCf)
	local previous = quat.fromCFrame(prevCf)
	local following = quat.alignSign(previous, quat.fromCFrame(nextCf))
	local before = beforeCf and quat.alignSign(previous, quat.fromCFrame(beforeCf))
	local after = afterCf and quat.alignSign(following, quat.fromCFrame(afterCf))
	return quat.normalize({
		w = automaticValue(
			segment,
			before and before.w,
			previous.w,
			following.w,
			after and after.w
		),
		x = automaticValue(
			segment,
			before and before.x,
			previous.x,
			following.x,
			after and after.x
		),
		y = automaticValue(
			segment,
			before and before.y,
			previous.y,
			following.y,
			after and after.y
		),
		z = automaticValue(
			segment,
			before and before.z,
			previous.z,
			following.z,
			after and after.z
		),
	})
end

local function automaticRotation(segment, beforeCf, prevCf, nextCf, afterCf, version, bucket)
	if version == 1 then
		return legacyAutomaticRotation(segment, beforeCf, prevCf, nextCf, afterCf)
	end

	local cache = poseCache.poseCache()
	if bucket and cache and cache.persistent then
		cache.rotationControls = cache.rotationControls or setmetatable({}, { __mode = "k" })
		local saved = cache.rotationControls[bucket]
		local prior = saved and saved.segment
		if
			not saved
			or saved.before ~= beforeCf
			or saved.previous ~= prevCf
			or saved.following ~= nextCf
			or saved.after ~= afterCf
			or prior.beforeTime ~= segment.beforeTime
			or prior.prevTime ~= segment.prevTime
			or prior.nextTime ~= segment.nextTime
			or prior.afterTime ~= segment.afterTime
			or prior.prevLeft ~= segment.prevLeft
			or prior.prevRight ~= segment.prevRight
			or prior.nextLeft ~= segment.nextLeft
			or prior.nextRight ~= segment.nextRight
			or prior.prevHandle ~= segment.prevHandle
			or prior.nextHandle ~= segment.nextHandle
		then
			local p, q, a, b = quat.automaticControls(
				segment,
				beforeCf and quat.fromCFrame(beforeCf),
				quat.fromCFrame(prevCf),
				quat.fromCFrame(nextCf),
				afterCf and quat.fromCFrame(afterCf)
			)
			saved = {
				segment = segment,
				before = beforeCf,
				previous = prevCf,
				following = nextCf,
				after = afterCf,
				p = p,
				q = q,
				a = a,
				b = b,
			}
			cache.rotationControls[bucket] = saved
		end
		return quat.evaluateAutomatic(saved.p, saved.q, saved.a, saved.b, segment.u)
	end

	return quat.automaticBezier(
		segment,
		beforeCf and quat.fromCFrame(beforeCf),
		quat.fromCFrame(prevCf),
		quat.fromCFrame(nextCf),
		afterCf and quat.fromCFrame(afterCf)
	)
end

local function channelQuaternion(data)
	local channels = data.Channels
	if not channels then
		return nil
	end

	local w, x, y, z = channels.qrot_w, channels.qrot_x, channels.qrot_y, channels.qrot_z
	if
		not w
		or not x
		or not y
		or not z
		or type(w.Value) ~= "number"
		or type(x.Value) ~= "number"
		or type(y.Value) ~= "number"
		or type(z.Value) ~= "number"
	then
		return nil
	end

	return { w = w.Value, x = x.Value, y = y.Value, z = z.Value }
end

local function automaticFieldSamples(bucket, field, views, checkpoint)
	local name = automaticViewName(field, "samples")
	if views and views[name] ~= nil then
		return views[name]
	end

	local keys = {}
	for _, key in bucket do
		if
			type(key) == "table"
			and type(key.Time) == "number"
			and typeof(key[field]) == "CFrame"
		then
			table.insert(keys, key)
		end
	end
	table.sort(keys, function(a, b)
		return a.Time < b.Time
	end)
	local samples = { keys = keys, handles = {} }
	for i, key in keys do
		if checkpoint and i % 256 == 0 then
			checkpoint()
		end
		if
			key.QuaternionInterpolationVersion == 1
			or not interp.usesAutomaticBezier(key, key)
			or i > 1 and key.Time <= keys[i - 1].Time
		then
			if views then
				views[name] = false
			end
			return false
		end
		samples.handles[i] = resolveHandleName(key)
	end
	if views then
		views[name] = samples
	end
	return samples
end

local unevenSpacing = 5

local function cutRuns(keys)
	local runs, first = {}, 1
	local uneven = false
	local previousGap
	for i = 2, #keys do
		if interp.isFrameCut(keys[i - 1], keys[i]) then
			table.insert(runs, { first = first, last = i - 1 })
			first = i
			previousGap = nil
		else
			local gap = keys[i].Time - keys[i - 1].Time
			if
				previousGap
				and gap > 0
				and previousGap > 0
				and math.max(gap / previousGap, previousGap / gap) > unevenSpacing
			then
				uneven = true
			end

			previousGap = gap
		end
	end

	table.insert(runs, { first = first, last = #keys })
	return runs, uneven
end

local function runAt(runs, keys, time)
	for _, run in runs do
		if time <= keys[run.last].Time then
			return run
		end
	end

	return runs[#runs]
end

local function smoothedAutomaticValue(
	bucket,
	time,
	field,
	channelId,
	component,
	loopEndTime,
	checkpoint
)
	local cache = poseCache.poseCache()
	local views
	local name = automaticViewName(field or "channel", channelId or component)
	if cache and cache.persistent then
		cache.automaticBezier = cache.automaticBezier or setmetatable({}, { __mode = "k" })
		views = cache.automaticBezier[bucket]
		if not views then
			views = {}
			cache.automaticBezier[bucket] = views
		end
	end
	local prepared = field and automaticFieldSamples(bucket, field, views, checkpoint)
	if prepared == false then
		if views then
			views[name] = false
		end
		return nil
	end

	if rawTimeline == nil then
		local ok, raw = pcall(require, "rawState")
		rawTimeline = ok and raw and raw.Timeline or false
	end

	local runsName = name .. "#runs" .. tostring(rawTimeline and rawTimeline.FPS)
	local layout = views and views[runsName]
	if not layout then
		local keys = prepared and prepared.keys or {}
		for _, key in not prepared and bucket or {} do
			if type(key) == "table" and type(key.Time) == "number" then
				if
					field and typeof(key[field]) == "CFrame"
					or not field and key.Channels and key.Channels[channelId]
				then
					table.insert(keys, key)
				end
			end
		end
		if not prepared then
			table.sort(keys, function(a, b)
				return a.Time < b.Time
			end)
		end

		local runs, uneven = cutRuns(keys)
		layout = { keys = keys, runs = runs, uneven = uneven }
		if views then
			views[runsName] = layout
		end
	end

	if layout.uneven then
		return nil
	end

	local allKeys, runs = layout.keys, layout.runs
	local run = #allKeys > 0 and runAt(runs, allKeys, time) or { first = 1, last = #allKeys }
	local split = #runs > 1
	if split then
		name ..= "#" .. run.first
		loopEndTime = nil
	end

	local channel = views and views[name]
	if channel == nil then
		local keys = allKeys
		local offset = 0
		if split then
			keys = table.move(allKeys, run.first, run.last, 1, {})
			offset = run.first - 1
		end
		channel = {}
		if
			prepared
			and component
			and (component == "w" or component == "x" or component == "y" or component == "z")
			and not prepared.quaternions
		then
			local quaternions, previous = {}, nil
			for i, key in allKeys do
				if checkpoint and i % 256 == 0 then
					checkpoint()
				end
				local q = quat.fromCFrame(key[field])
				if previous then
					q = quat.alignSign(previous, q)
				end
				quaternions[i], previous = q, q
			end
			prepared.quaternions = quaternions
		end
		if prepared and #keys >= 2 then
			local quaternion = component == "w"
				or component == "x"
				or component == "y"
				or component == "z"
			local firstValue = quaternion and prepared.quaternions[1 + offset][component]
				or keys[1][field].Position[component]
			local constant = firstValue == firstValue and math.abs(firstValue) < math.huge
			for i = 2, #keys do
				if checkpoint and i % 256 == 0 then
					checkpoint()
				end
				local value = quaternion and prepared.quaternions[i + offset][component]
					or keys[i][field].Position[component]
				if value ~= firstValue then
					constant = false
					break
				end
			end
			if constant then
				if views then
					views[name] = { constant = firstValue }
				end
				return firstValue
			end
		end
		local previousQuaternion
		local constant, firstValue = true, nil
		for i, key in keys do
			if checkpoint and i % 256 == 0 then
				checkpoint()
			end
			local easing = not field and channelEasing.resolve(key, channelId) or key
			local handle = prepared and prepared.handles[i + offset] or resolveHandleName(easing)
			if
				not prepared
				and (
					key.QuaternionInterpolationVersion == 1
					or not interp.usesAutomaticBezier(easing, easing)
					or i > 1 and key.Time <= keys[i - 1].Time
				)
			then
				channel = false
				break
			end
			local value
			if
				component
				and (component == "w" or component == "x" or component == "y" or component == "z")
			then
				local q = prepared and prepared.quaternions[i + offset]
					or field and quat.fromCFrame(key[field])
					or channelQuaternion(key)
				if not q then
					channel = false
					break
				end
				if not prepared and previousQuaternion then
					q = quat.alignSign(previousQuaternion, q)
				end
				previousQuaternion = q
				value = q[component]
			else
				value = field and key[field].Position[component] or key.Channels[channelId].Value
			end
			if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then
				channel = false
				break
			end
			if firstValue == nil then
				firstValue = value
			elseif value ~= firstValue then
				constant = false
			end
			table.insert(
				channel,
				{
					time = key.Time,
					key = {},
					point = {
						Value = value,
						Interpolation = "Bezier",
						HandleType = handle,
					},
				}
			)
		end

		if channel and constant then
			channel.constant = firstValue
		end
		if channel and #channel < 2 then
			channel = false
		end
		if views then
			views[name] = channel
		end
	end
	if channel then
		if channel.constant ~= nil then
			return channel.constant
		end
		graphCurves = graphCurves or require("graphCurves")
		if checkpoint then
			graphCurves.prepare(channel, loopEndTime, checkpoint)
		end
		return graphCurves.value(channel, time, loopEndTime)
	end
	return nil
end

local function smoothedAutomaticQuaternion(bucket, time, field, loopEndTime)
	local values = {}
	for id, component in quaternionChannels do
		local value =
			smoothedAutomaticValue(bucket, time, field, field and nil or id, component, loopEndTime)
		if value == nil then
			return nil
		end
		values[component] = value
	end
	return quat.normalize(values)
end

function interp.channel(bucket, prevD, nextD, alpha, channelId, previous, following, loopEndTime)
	prevD = channelEasing.resolve(prevD, channelId)
	nextD = channelEasing.resolve(nextD, channelId)
	local component = quaternionChannels[channelId]
	if component then
		local a, b = channelQuaternion(prevD), channelQuaternion(nextD)
		if a and b then
			previous = a[component]
			following = quat.alignSign(a, b)[component]
		end
	end

	if alpha < 1 and interp.isFrameCut(prevD, nextD) then
		return previous
	end

	if interp.usesAutomaticBezier(prevD, nextD) then
		local before, beforeTime, after, afterTime =
			findFlankingData(bucket, prevD.Time, nextD.Time, nil, loopEndTime, channelId)
		local segment = automaticSegment(before, beforeTime, prevD, nextD, after, afterTime, alpha)
		if segment then
			local beforeValue = before and before.Channels[channelId].Value
			local afterValue = after and after.Channels[channelId].Value
			local component = quaternionChannels[channelId]
			if component then
				local prevQuat, nextQuat = channelQuaternion(prevD), channelQuaternion(nextD)
				if prevQuat and nextQuat then
					local coupled = true
					for _, key in { prevD, nextD, before or prevD, after or nextD } do
						if not channelQuaternion(key) then
							coupled = false
							break
						end

						for id in quaternionChannels do
							local ch = key.Channels[id]
							if
								not channelEasing.equal(
									ch.Easing or {},
									key.Channels[channelId].Easing or {}
								)
								or ch.Disabled
								or (key.GraphCurves and key.GraphCurves[id])
							then
								coupled = false
								break
							end
						end
					end

					if coupled and prevD.QuaternionInterpolationVersion == 4 then
						local smoothed = smoothedAutomaticQuaternion(
							bucket,
							prevD.Time + alpha * (nextD.Time - prevD.Time),
							nil,
							loopEndTime
						)
						if smoothed then
							return smoothed[component]
						end
					end
					if coupled and prevD.QuaternionInterpolationVersion ~= 1 then
						return quat.automaticBezier(
							segment,
							before and channelQuaternion(before),
							prevQuat,
							nextQuat,
							after and channelQuaternion(after)
						)[component]
					end

					nextQuat = quat.alignSign(prevQuat, nextQuat)
					previous, following = prevQuat[component], nextQuat[component]
					local beforeQuat = before and channelQuaternion(before)
					local afterQuat = after and channelQuaternion(after)
					if beforeQuat then
						beforeValue = quat.alignSign(prevQuat, beforeQuat)[component]
					end

					if afterQuat then
						afterValue = quat.alignSign(nextQuat, afterQuat)[component]
					end
				end
			end

			if not component then
				local smoothed = smoothedAutomaticValue(
					bucket,
					prevD.Time + alpha * (nextD.Time - prevD.Time),
					nil,
					channelId,
					nil,
					loopEndTime
				)
				if smoothed ~= nil then
					return smoothed
				end
			end
			return automaticValue(segment, beforeValue, previous, following, afterValue)
		end
	end

	return previous + (following - previous) * easingModule.apply(alpha, prevD)
end

local function validTangent(value)
	return typeof(value) == "Vector3" and value.Magnitude < 1e6
end

local function sanitizeTangents(key)
	if key.PathTangentOut ~= nil and not validTangent(key.PathTangentOut) then
		key.PathTangentOut = nil
	end

	if key.PathTangentIn ~= nil and not validTangent(key.PathTangentIn) then
		key.PathTangentIn = nil
	end
end

function interp.tangents(bucket, prevD, nextD, loopEndTime, field)
	field = field or "C0"
	sanitizeTangents(prevD)
	sanitizeTangents(nextD)
	local prevTime = prevD.Time
	local nextTime = nextD.Time
	local segmentDt = (nextTime or 0) - (prevTime or 0)

	local prevPrevD, prevPrevTime, nextNextD, nextNextTime =
		findFlankingData(bucket, prevTime, nextTime, field, loopEndTime)

	local prevHandle = resolveHandleName(prevD)
	local nextHandle = resolveHandleName(nextD)

	if interp.usesAutomaticBezier(prevD, nextD) then
		local segment =
			automaticSegment(prevPrevD, prevPrevTime, prevD, nextD, nextNextD, nextNextTime, 0)
		if segment then
			local before = prevPrevD and prevPrevD[field].Position
			local after = nextNextD and nextNextD[field].Position
			local previous, following = prevD[field].Position, nextD[field].Position
			local outX, inX = automaticControls(
				segment,
				before and before.X,
				previous.X,
				following.X,
				after and after.X
			)
			local outY, inY = automaticControls(
				segment,
				before and before.Y,
				previous.Y,
				following.Y,
				after and after.Y
			)
			local outZ, inZ = automaticControls(
				segment,
				before and before.Z,
				previous.Z,
				following.Z,
				after and after.Z
			)
			return (Vector3.new(outX, outY, outZ) - previous) * 3,
				(following - Vector3.new(inX, inY, inZ)) * 3
		end
	end

	local m0 = prevD.PathTangentOut
		or computeOutTangent(prevPrevD, prevPrevTime, prevD, nextD, segmentDt, prevHandle, field)
	local m1 = nextD.PathTangentIn
		or computeInTangent(prevD, nextD, nextNextD, nextNextTime, segmentDt, nextHandle, field)

	return m0, m1
end

function interp.cframe(bucket, prevD, nextD, rawAlpha, field, loopEndTime)
	field = field or "C0"
	if not prevD or not nextD then
		return nil
	end

	local prevCf = prevD[field]
	local nextCf = nextD[field]
	if not prevCf or not nextCf then
		return nil
	end

	sanitizeTangents(prevD)
	sanitizeTangents(nextD)

	if rawAlpha < 1 and interp.isFrameCut(prevD, nextD) then
		return prevCf
	end

	if
		prevCf == nextCf
		and prevD.Time
		and nextD.Time
		and not prevD.PathTangentOut
		and not nextD.PathTangentIn
	then
		local before, _, after =
			findFlankingData(bucket, prevD.Time, nextD.Time, field, loopEndTime)
		if (not before or before[field] == prevCf) and (not after or after[field] == prevCf) then
			return prevCf
		end
	end

	local style = prevD.EasingStyle or defaults.EasingStyle
	local styleName = typeof(style) == "EnumItem" and style.Name or style
	if
		styleName == "Linear"
		or styleName == "Constant"
		or (styleName ~= "Bezier" and not prevD.PathTangentOut and not nextD.PathTangentIn)
	then
		return prevCf:Lerp(nextCf, easingModule.apply(rawAlpha, prevD))
	end

	local prevHandle = resolveHandleName(prevD)
	local nextHandle = resolveHandleName(nextD)
	local manualTangents = (prevD.PathTangentOut ~= nil) or (nextD.PathTangentIn ~= nil)
	local smooth = manualTangents or not (vectorHandles[prevHandle] and vectorHandles[nextHandle])

	if
		interp.usesAutomaticBezier(prevD, nextD)
		and prevD.Time
		and nextD.Time
		and nextD.Time > prevD.Time
	then
		local time = prevD.Time + rawAlpha * (nextD.Time - prevD.Time)
		local x = smoothedAutomaticValue(bucket, time, field, nil, "X", loopEndTime)
		local y = smoothedAutomaticValue(bucket, time, field, nil, "Y", loopEndTime)
		local z = smoothedAutomaticValue(bucket, time, field, nil, "Z", loopEndTime)
		local position = x ~= nil and y ~= nil and z ~= nil and Vector3.new(x, y, z) or nil
		local rotation = prevD.QuaternionInterpolationVersion == 4
				and smoothedAutomaticQuaternion(bucket, time, field, loopEndTime)
			or nil
		local segment = true
		if not position or not rotation then
			local prevPrevD, prevPrevTime, nextNextD, nextNextTime =
				findFlankingData(bucket, prevD.Time, nextD.Time, field, loopEndTime)
			segment = automaticSegment(
				prevPrevD,
				prevPrevTime,
				prevD,
				nextD,
				nextNextD,
				nextNextTime,
				rawAlpha
			)
			if segment then
				local beforeCf = prevPrevD and prevPrevD[field]
				local afterCf = nextNextD and nextNextD[field]
				position = position
					or automaticPosition(
						segment,
						beforeCf and beforeCf.Position,
						prevCf.Position,
						nextCf.Position,
						afterCf and afterCf.Position
					)
				rotation = rotation
					or automaticRotation(
						segment,
						beforeCf,
						prevCf,
						nextCf,
						afterCf,
						prevD.QuaternionInterpolationVersion,
						bucket
					)
			end
		end

		if segment then
			return CFrame.new(
				position.X,
				position.Y,
				position.Z,
				rotation.x,
				rotation.y,
				rotation.z,
				rotation.w
			)
		end
	end

	local easedAlpha = easingModule.apply(rawAlpha, prevD)

	local style = prevD.EasingStyle or defaults.EasingStyle
	local styleName = typeof(style) == "EnumItem" and style.Name or style
	if styleName == "Linear" or styleName == "Constant" then
		smooth = false
	end

	if not smooth then
		return prevCf:Lerp(nextCf, easedAlpha)
	end

	local prevTime = prevD.Time
	local nextTime = nextD.Time
	if not prevTime or not nextTime then
		return prevCf:Lerp(nextCf, easedAlpha)
	end

	local segmentDt = nextTime - prevTime
	if segmentDt <= 0 then
		return prevCf:Lerp(nextCf, easedAlpha)
	end

	local prevPrevD, prevPrevTime, nextNextD, nextNextTime =
		findFlankingData(bucket, prevTime, nextTime, field, loopEndTime)

	local m0 = prevD.PathTangentOut
		or computeOutTangent(prevPrevD, prevPrevTime, prevD, nextD, segmentDt, prevHandle, field)
	local m1 = nextD.PathTangentIn
		or computeInTangent(prevD, nextD, nextNextD, nextNextTime, segmentDt, nextHandle, field)

	local prevPos = prevCf.Position
	local nextPos = nextCf.Position
	local splinedPos = hermiteCubic(prevPos, nextPos, m0, m1, easedAlpha)

	local q1 = quat.fromCFrame(prevCf)
	local q2 = quat.fromCFrame(nextCf)
	local rotQuat = quat.slerp(q1, q2, easedAlpha)

	return CFrame.new(
		splinedPos.X,
		splinedPos.Y,
		splinedPos.Z,
		rotQuat.x,
		rotQuat.y,
		rotQuat.z,
		rotQuat.w
	)
end

function interp.prepare(bucket, loopEndTime, checkpoint)
	if not bucket or not next(bucket) then
		return true
	end
	local cancelled = {}
	local function budget()
		if not checkpoint() then
			error(cancelled, 0)
		end
	end
	local ok, result = pcall(function()
		local fields = {}
		interp.index(bucket)
		if not checkpoint() then
			return false
		end
		for _, key in bucket do
			if type(key) == "table" and interp.usesAutomaticBezier(key, key) then
				for _, field in { "C0", "IKTarget", "IKPole" } do
					if typeof(key[field]) == "CFrame" then
						fields[field] = true
					end
				end
			end
		end
		for field in fields do
			local ordered = interp.index(bucket, field)
			if ordered and #ordered > 1 then
				local time = (ordered[1].time + ordered[2].time) * 0.5
				for _, component in { "X", "Y", "Z", "w", "x", "y", "z" } do
					local id = (
						component == "w"
						or component == "x"
						or component == "y"
						or component == "z"
					)
							and "qrot_" .. component
						or nil
					smoothedAutomaticValue(bucket, time, field, id, component, loopEndTime, budget)
					if not checkpoint() then
						return false
					end
				end
			end
		end
		graphCurves = graphCurves or require("graphCurves")
		local compiled = graphCurves.compile(bucket)
		if compiled.legacy ~= bucket then
			interp.index(compiled.legacy)
		end
		if not checkpoint() then
			return false
		end
		for _, channel in compiled.channels do
			if #channel > 1 then

				graphCurves.prepare(channel, loopEndTime, budget)
				graphCurves.value(channel, (channel[1].time + channel[2].time) * 0.5, loopEndTime)
				if not checkpoint() then
					return false
				end
			end
		end
		return true
	end)
	if not ok then
		if result == cancelled then
			return false
		end
		error(result, 0)
	end
	return result
end

return interp
