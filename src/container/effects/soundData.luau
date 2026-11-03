-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)



local data = {}

local localAudio = require("localAudio")

local timing = require("soundTiming")



local function number(value, fallback, minimum, maximum)

	value = tonumber(value)

	if not value or value ~= value or math.abs(value) == math.huge then

		return fallback

	end



	return math.clamp(value, minimum, maximum)

end



function data.asset(value)

	local text = tostring(value or ""):match("^%s*(.-)%s*$")

	if text:match("^rbxasset://.+$") and not text:find("[%c]") then

		return text

	end

	local path = text:gsub("\\", "/")

	local extension = path:match("%.([%a%d]+)$")

	if

		extension

		and ({ mp3 = true, ogg = true, wav = true })[extension:lower()]

		and not path:find("[:%c?#]")

		and path:sub(1, 1) ~= "/"

	then

		for segment in path:gmatch("[^/]+") do

			if segment == ".." then

				return nil

			end

		end

		return "rbxasset://" .. path

	end

	local id = text:match("^rbxassetid://(%d+)$")

		or text:match("^(%d+)$")

		or text:match("^https?://www%.roblox%.com/library/(%d+)")

		or text:match("[?&]id=(%d+)")

	return id and tonumber(id) > 0 and "rbxassetid://" .. id or nil

end



function data.volume(value)

	return number(value, 0.5, 0, 10)

end



function data.speed(value)

	return number(value, 1, 0.01, 20)

end



function data.playback(sound)

	return localAudio.is(sound.AudioId) and localAudio.resolve(sound.AudioId)

		or data.asset(sound.AudioId)

end



function data.new()

	return {

		AudioId = "",

		Volume = 0.5,

		Speed = 1,

		Duration = 0,

		Looped = false,

		StartOffset = 0,

		PlayDuration = 0,

		FadeIn = 0,

		FadeOut = 0,

	}

end



function data.copy(sounds)

	local result = {}

	for _, sound in sounds or {} do

		if typeof(sound) == "table" then

			table.insert(result, {

				AudioId = tostring(sound.AudioId or ""),

				LocalName = localAudio.is(sound.AudioId) and tostring(

					sound.LocalName or "Local audio"

				) or nil,

				StartOffset = timing.seconds(sound.StartOffset),

				PlayDuration = timing.seconds(sound.PlayDuration),

				FadeIn = timing.seconds(sound.FadeIn),

				FadeOut = timing.seconds(sound.FadeOut),

				Volume = data.volume(sound.Volume),

				Speed = data.speed(sound.Speed),

				Duration = number(sound.Duration, 0, 0, 86400),

				Looped = sound.Looped == true,

			})

		end

	end



	return result

end



function data.has(sounds)

	for _, sound in sounds or {} do

		if data.asset(sound.AudioId) or localAudio.is(sound.AudioId) then

			return true

		end

	end



	return false

end



function data.write(parent, sounds)

	local folder = Instance.new("Folder")



	folder.Name = "Sounds"

	for index, sound in data.copy(sounds) do

		local item = Instance.new("Folder")



		item.Name = string.format("%06d", index)

		item:SetAttribute("AudioId", sound.AudioId)

		item:SetAttribute("LocalName", sound.LocalName)

		item:SetAttribute("StartOffset", sound.StartOffset)

		item:SetAttribute("PlayDuration", sound.PlayDuration)

		item:SetAttribute("FadeIn", sound.FadeIn)

		item:SetAttribute("FadeOut", sound.FadeOut)

		item:SetAttribute("Volume", sound.Volume)

		item:SetAttribute("Speed", sound.Speed)

		item:SetAttribute("Duration", sound.Duration)

		item:SetAttribute("Looped", sound.Looped == true)

		item.Parent = folder

	end



	folder.Parent = parent

end



function data.read(parent)

	local folder = parent:FindFirstChild("Sounds")

	local items = folder and folder:GetChildren() or {}

	table.sort(items, function(a, b)

		return a.Name < b.Name

	end)

	local result = {}

	for _, item in items do

		table.insert(result, {

			AudioId = item:GetAttribute("AudioId") or "",

			LocalName = item:GetAttribute("LocalName"),

			StartOffset = timing.seconds(item:GetAttribute("StartOffset")),

			PlayDuration = timing.seconds(item:GetAttribute("PlayDuration")),

			FadeIn = timing.seconds(item:GetAttribute("FadeIn")),

			FadeOut = timing.seconds(item:GetAttribute("FadeOut")),

			Volume = data.volume(item:GetAttribute("Volume")),

			Speed = data.speed(item:GetAttribute("Speed")),

			Duration = number(item:GetAttribute("Duration"), 0, 0, 86400),

			Looped = item:GetAttribute("Looped") == true,

		})

	end



	return result

end



function data.frames(sounds, fps)

	local frames = 0

	for _, sound in sounds or {} do

		if data.asset(sound.AudioId) or localAudio.is(sound.AudioId) then

			frames = math.max(frames, math.ceil(timing.duration(sound, nil, true) * fps))

		end

	end



	return frames

end



return data

