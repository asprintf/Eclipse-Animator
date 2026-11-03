-- riftkuro



local require = require(script:FindFirstAncestor("container").requireModule)



local data = require("soundData")

local audioModule = require("audio")

local state = require("state")

local localAudio = require("localAudio")

local notification = require("notification")

local timing = require("soundTiming")

local soundEditor = {}



function soundEditor.bind(refs)

	local page, label, box, button = refs.page, refs.label, refs.box, refs.button

	local index, painting = 1, false

	local paintedAudioText

	local editor = {}

	local count =

		label(page, "SoundCount", "Sound 1 / 1", UDim2.fromOffset(0, 0), UDim2.fromOffset(110, 24))

	local previous =

		button(page, "PreviousSound", "<", UDim2.fromOffset(112, 0), UDim2.fromOffset(24, 24))

	local nextSound =

		button(page, "NextSound", ">", UDim2.fromOffset(140, 0), UDim2.fromOffset(24, 24))

	local add =

		button(page, "AddSound", "+ Sound", UDim2.fromOffset(170, 0), UDim2.fromOffset(70, 24))

	local remove =

		button(page, "RemoveSound", "-", UDim2.fromOffset(246, 0), UDim2.fromOffset(44, 24))

	label(page, "AudioLabel", "Audio", UDim2.fromOffset(0, 30), UDim2.fromOffset(90, 16))

	local audio = box(page, "AudioId", "", UDim2.fromOffset(0, 49), UDim2.new(1, 0, 0, 26))

	audio.PlaceholderText = "Audio ID or local content path"

	audio.TextTruncate = Enum.TextTruncate.AtEnd

	local volumeLabel = label(

		refs.window,

		"VolumeLabel",

		"Volume",

		UDim2.fromOffset(118, refs.speedY),

		UDim2.fromOffset(42, 26)

	)

	local volume = box(

		refs.window,

		"Volume",

		".5",

		UDim2.fromOffset(164, refs.speedY),

		UDim2.fromOffset(54, 26)

	)

	volume.TextSize = 14

	volume.Position = UDim2.fromOffset(4, 2)

	volume.Size = UDim2.new(1, -8, 1, -4)

	local test =

		button(page, "TestSound", "Test", UDim2.fromOffset(0, 83), UDim2.fromOffset(64, 26))

	volume.TextXAlignment = Enum.TextXAlignment.Center

	volume.ClearTextOnFocus = true

	local library = button(

		page,

		"SoundLibrary",

		"Sound Library",

		UDim2.fromOffset(70, 83),

		UDim2.fromOffset(110, 26)

	)

	local localFile = button(

		page,

		"LocalAudio",

		"Local Audio",

		UDim2.fromOffset(186, 83),

		UDim2.fromOffset(104, 26)

	)



	local loopButton =

		button(page, "LoopSound", "Loop Off", UDim2.fromOffset(296, 83), UDim2.fromOffset(54, 26))

	loopButton.TextSize = 10

	loopButton:SetAttribute(

		"Tooltip",

		"Repeat this sound until its end frame or timeline playback stops"

	)

	local trimFields, paintedTrim = {}, {}

	for i, definition in

		{

			{ "StartOffset", "Trim start (s)" },

			{ "PlayDuration", "End frame" },

			{ "FadeIn", "Fade in (s)" },

			{ "FadeOut", "Fade out (s)" },

		}

	do

		local x, y = (i - 1) % 2 * 178, 115 + math.floor((i - 1) / 2) * 46

		label(

			page,

			definition[1] .. "Label",

			definition[2],

			UDim2.fromOffset(x, y),

			UDim2.fromOffset(170, 16)

		)

		local input =

			box(page, definition[1], "", UDim2.fromOffset(x, y + 18), UDim2.fromOffset(170, 24))

		input.PlaceholderText = definition[1] == "PlayDuration" and "Full sound" or "0"

		input:SetAttribute(

			"Tooltip",

			definition[1] == "PlayDuration"

					and "Timeline end frame; blank plays the full sound. Moves with the event."

				or definition[2]

		)

		trimFields[definition[1]] = input

	end

	local function current()

		local event = refs.event()

		return event and event.Sounds and event.Sounds[index] or data.new()

	end



	local function edit(field, value)

		if painting or refs.session.closing then

			return

		end



		local event = refs.event()

		if not event then

			return

		end



		local existing = event.Sounds and event.Sounds[index]

		if existing and existing[field] == value or not existing and data.new()[field] == value then

			return

		end



		local sounds = data.copy(event.Sounds)

		sounds[index] = sounds[index] or data.new()

		sounds[index][field] = value

		if field == "AudioId" and (existing and existing.AudioId) ~= value then

			sounds[index].Duration = 0

			sounds[index].StartOffset = 0

			sounds[index].PlayDuration = 0

			sounds[index].LocalName = nil

		end



		refs.change("Sounds", sounds)

	end



	local function paint()

		painting = true

		local sounds = refs.event().Sounds or {}

		index = math.clamp(index, 1, math.max(1, #sounds))

		local sound = current()

		count.Text = string.format("Sound %d / %d", index, math.max(1, #sounds))

		paintedAudioText = localAudio.is(sound.AudioId) and (sound.LocalName or "Local audio")

			or sound.AudioId

		audio.Text = paintedAudioText

		volume.Text = tostring(sound.Volume)

		for field, input in trimFields do

			local value = timing.seconds(sound[field])

			input.Text = field == "PlayDuration"

					and (value > 0 and tostring(

						math.round(refs.event().Frame + value * refs.timeline:GetState().FPS)

					) or "")

				or string.format("%.2f", value)

			paintedTrim[field] = input.Text

		end

		loopButton.Text = sound.Looped and "Loop On" or "Loop Off"

		localFile.Text = localAudio.is(sound.AudioId)

				and not localAudio.resolve(sound.AudioId)

				and "Reselect Audio"

			or "Local Audio"

		previous.Interactable = index > 1

		nextSound.Interactable = index < #sounds

		remove.Interactable = #sounds > 0

		previous.TextTransparency = index > 1 and 0 or 0.6

		nextSound.TextTransparency = index < #sounds and 0 or 0.6

		remove.TextTransparency = #sounds > 0 and 0 or 0.6

		painting = false

		refs.selected()

	end



	local function flushTrim(field)

		local input = trimFields[field]

		if input.Text == paintedTrim[field] then

			return

		end

		local value = tonumber(input.Text)

		if field == "PlayDuration" then

			if input.Text:match("^%s*$") then

				edit(field, 0)

			elseif value and value > refs.event().Frame and value < math.huge then

				edit(

					field,

					timing.seconds(

						(math.round(value) - refs.event().Frame) / refs.timeline:GetState().FPS

					)

				)

			end

		else

			if value and value == value and math.abs(value) < math.huge then

				edit(field, timing.seconds(value))

			end

		end

	end

	function editor.flush()

		if refs.session.closing then

			return

		end



		for field in trimFields do

			flushTrim(field)

		end

		local value = tonumber(volume.Text)

		if value and value == value and math.abs(value) < math.huge then

			edit("Volume", data.volume(value))

		end



		local duration = timing.seconds(current().PlayDuration)

		trimFields.PlayDuration.Text = duration > 0

				and tostring(

					math.round(refs.event().Frame + duration * refs.timeline:GetState().FPS)

				)

			or ""

		paintedTrim.PlayDuration = trimFields.PlayDuration.Text

		volume.Text = tostring(current().Volume)

		local id = audio.Text ~= paintedAudioText and data.asset(audio.Text)

		if id then

			edit("AudioId", id)

		end

	end



	function editor.speed()

		return current().Speed

	end



	function editor.setSpeed(value)

		edit("Speed", data.speed(value))

	end



	function editor.close()

		audioModule.stop(refs.session)

		if state.Library then

			state.Library.closeSounds(refs.session)

		end

	end



	function editor.setVisible(visible)

		volumeLabel.Visible = visible

		volume.Parent.Visible = visible

		if not visible then

			editor.close()

		end

	end



	for field, input in trimFields do

		require("numericInput").connect(

			input,

			{

				step = field == "PlayDuration" and 1 or 0.1,

				min = 0,

				integer = field == "PlayDuration",

			},

			function()

				flushTrim(field)

				refs.commit()

				paint()

			end

		)

	end

	loopButton.Activated:Connect(function()

		edit("Looped", not current().Looped)

		paint()

	end)

	test.Activated:Connect(function()

		if refs.session.closing then

			return

		end



		refs.beforeSelect()

		local sound = current()

		local id = data.playback(sound)

		if not id then

			if localAudio.is(sound.AudioId) then

				notification.show("LOCAL AUDIO", "Reselect this local audio file to preview it.")

			end



			return

		end



		audioModule.toggle(id, function(playing)

			if not refs.session.closing then

				test.Text = playing and "Stop" or "Test"

			end

		end, sound, refs.session)

	end)



	local function select(nextIndex)

		refs.beforeSelect()

		editor.close()

		index = nextIndex

		paint()

	end



	previous.Activated:Connect(function()

		select(math.max(1, index - 1))

	end)

	nextSound.Activated:Connect(function()

		select(math.min(#(refs.event().Sounds or {}), index + 1))

	end)

	add.Activated:Connect(function()

		refs.beforeSelect()

		editor.close()

		local sounds = data.copy(refs.event().Sounds)

		table.insert(sounds, data.new())

		index = #sounds

		refs.change("Sounds", sounds)

		paint()

		refs.commit()

	end)

	remove.Activated:Connect(function()

		refs.beforeSelect()

		editor.close()

		local sounds = data.copy(refs.event().Sounds)

		table.remove(sounds, index)

		refs.change("Sounds", sounds)

		paint()

		refs.commit()

	end)

	audio:GetPropertyChangedSignal("Text"):Connect(function()

		if audio.Text ~= paintedAudioText then

			edit("AudioId", audio.Text)

		end

	end)

	audio.FocusLost:Connect(function()

		editor.flush()

		refs.commit()

	end)

	require("numericInput").connect(volume, { step = 0.1, min = 0, max = 10 }, function()

		editor.flush()

		refs.commit()

	end)

	localFile.Activated:Connect(function()

		if refs.session.closing then

			return

		end



		refs.beforeSelect()

		editor.close()

		local event, selectedIndex = refs.event(), index

		local id, err, name = localAudio.prompt(current().AudioId, function()

			return not refs.session.closing

				and refs.timeline._eventEditor == refs.session

				and refs.event() == event

				and index == selectedIndex

		end)

		if

			refs.session.closing

			or refs.timeline._eventEditor ~= refs.session

			or refs.event() ~= event

			or index ~= selectedIndex

		then

			return

		end



		if err then

			notification.show("LOCAL AUDIO", err)

			return

		end



		if not id then

			return

		end



		edit("AudioId", id)

		edit("LocalName", name)

		edit("Duration", 0)

		paint()

		refs.commit()

	end)

	library.Activated:Connect(function()

		refs.beforeSelect()

		if not state.Library then

			return

		end



		state.Library.openSounds(refs.session, function(id, entry)

			if refs.session.closing or refs.timeline._eventEditor ~= refs.session then

				return

			end



			edit("AudioId", id)

			if entry and entry.duration then

				edit("Duration", entry.duration)

			end



			paint()

			refs.commit()

		end)

	end)

	paint()

	return editor

end



return soundEditor

