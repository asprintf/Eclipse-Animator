local samples = {}
local require = require(script:FindFirstAncestor("container").requireModule)
local function errorFrom(a, b)
	local d = a:ToObjectSpace(b)
	return math.max(
		d.Position.Magnitude,
		(d.XVector - Vector3.xAxis).Magnitude,
		(d.YVector - Vector3.yAxis).Magnitude,
		(d.ZVector - Vector3.zAxis).Magnitude
	)
end

local function scan(sequence, budget)
	local marked = sequence:GetAttribute("EclipseGameExport") == true
	local fps = sequence:GetAttribute("FPS")
	if type(fps) ~= "number" or fps <= 0 then
		return nil
	end
	if
		not marked
		and (
			not sequence.Parent
			or sequence.Parent.Name ~= "AnimSaves"
			or sequence:GetAttribute("EclipseBuild")
			or sequence:GetAttribute("EclipsePoseSpace")
			or sequence:GetAttribute("EclipseBaked") ~= nil
			or sequence:FindFirstChild("EclipseAnimationLayers")
		)
	then
		return nil
	end

	local frames = sequence:GetKeyframes()
	table.sort(frames, function(a, b)
		return a.Time < b.Time
	end)
	local tracks = {}
	local continuous, fractional = false, false
	local extra = { EclipseContinuousSample = true, EclipseEditAnchor = true }
	if marked then
		extra.EclipseEditStyle, extra.EclipseEditDirection, extra.EclipseEditEnd = true, true, true
	end
	for _, frame in frames do
		local n = frame:GetAttribute("EclipseExactFrame")
		if type(n) ~= "number" or math.abs(n - frame.Time * fps) > math.max(0.001, math.abs(n) * 0.000001) then
			return nil
		end
		for _, pose in frame:GetDescendants() do
			if budget then
				budget()
			end
			if not pose:IsA("Pose") or pose.Weight == 0 then
				continue
			end
			local linear = pose:GetAttribute("EclipseContinuousSample") == true
			local style = pose.EasingStyle
			if
				pose.Weight ~= 1
				or pose.EasingDirection ~= Enum.PoseEasingDirection.Out
				or not (
					linear and style == Enum.PoseEasingStyle.Linear
					or not linear and style == Enum.PoseEasingStyle.Constant
				)
			then
				return nil
			end
			for attr in pose:GetAttributes() do
				if not extra[attr] then
					return nil
				end
			end
			for _, child in pose:GetChildren() do
				if not child:IsA("Pose") then
					return nil
				end
			end
			local track = tracks[pose.Name]
			if not track then
				track = {}
				tracks[pose.Name] = track
			end
			if #track > 0 and track[#track].n >= n then
				return nil
			end
			local whole = math.abs(n - math.round(n)) < 0.00001
			continuous = continuous or linear
			fractional = fractional or not whole
			table.insert(
				track,
				{
					n = n,
					pose = pose,
					cf = pose.CFrame,
					anchor = whole or not linear or pose:GetAttribute("EclipseEditAnchor") == true,
					linear = linear,
				}
			)
		end
	end
	if not marked and not (continuous and fractional) then
		return nil
	end
	return tracks, fps, #frames > 0 and frames[#frames]:GetAttribute("EclipseExactFrame") / fps or 0
end

function samples.edit(sequence, budget)
	local tracks = scan(sequence, budget)
	if not tracks then
		return nil
	end
	local marked = sequence:GetAttribute("EclipseGameExport") == true
	local keep, eases = {}, {}
	for _, track in tracks do
		if marked then
			local reduced, index = {}, 1
			while index <= #track do
				local start = track[index]
				table.insert(reduced, start)
				local finish = start.pose:GetAttribute("EclipseEditEnd")
				local style = start.pose:GetAttribute("EclipseEditStyle")
				local direction = start.pose:GetAttribute("EclipseEditDirection")
				index += 1
				if type(finish) ~= "number" or type(style) ~= "string" or type(direction) ~= "string" then
					continue
				end
				local last = index
				while track[last] and track[last].n < finish do
					last += 1
				end
				local target = track[last]
				if not target or target.n ~= finish or target.n <= start.n then
					continue
				end
				local settings = { EasingStyle = style, EasingDirection = direction }
				local valid = true
				for j = index, last - 1 do
					budget()
					local row = track[j]
					local alpha = require("easing").apply((row.n - start.n) / (target.n - start.n), settings)
					if
						row.pose:GetAttribute("EclipseEditAnchor")
						or errorFrom(start.cf:Lerp(target.cf, alpha), row.cf) > 0.0005
					then
						valid = false
						break
					end
				end
				if valid then
					start.anchor, target.anchor = true, true
					eases[start.pose] = settings
					index = last
				end
			end
			track = reduced
		end
		local first = 1
		keep[track[1].pose] = true
		for i = 2, #track do
			if i ~= #track and not track[i].anchor and track[i - 1].linear then
				continue
			end
			keep[track[i].pose] = true
			local stack = { first, i }
			first = i
			while #stack > 0 do
				local last = table.remove(stack)
				local start = table.remove(stack)
				local a, b = track[start], track[last]
				local worst, split = 0.0005, nil
				for j = start + 1, last - 1 do
					budget()
					local sample = track[j]
					local value = a.cf:Lerp(b.cf, (sample.n - a.n) / (b.n - a.n))
					local errorValue = errorFrom(value, sample.cf)
					if errorValue > worst then
						worst, split = errorValue, j
					end
				end
				if split then
					keep[track[split].pose] = true
					table.insert(stack, start)
					table.insert(stack, split)
					table.insert(stack, split)
					table.insert(stack, last)
				end
			end
		end
	end
	return keep, eases
end

function samples.preview(sequence, joints)
	for _, child in sequence:GetChildren() do
		if not child:IsA("Keyframe") then
			return nil
		end
	end
	local tracks, fps, duration = scan(sequence)
	if not tracks then
		return nil
	end
	local result = {}
	local linear = { EasingStyle = Enum.PoseEasingStyle.Linear, EasingDirection = Enum.PoseEasingDirection.Out }
	local held = { EasingStyle = Enum.PoseEasingStyle.Constant, EasingDirection = Enum.PoseEasingDirection.Out }
	for name, track in tracks do
		if not joints[name] then
			return nil
		end
		local keys = table.create(#track)
		for i, row in track do
			keys[i] = { time = row.n / fps, value = row.cf, nativeEasing = if row.linear then linear else held }
		end
		result[name] = { localKeys = keys, worldKeys = {} }
	end
	return result, duration
end

return samples
