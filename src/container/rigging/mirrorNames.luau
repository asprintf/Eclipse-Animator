-- riftkuro

local names = {}
local opposite = { l = "r", r = "l", L = "R", R = "L" }
local words = { { "left", "right" }, { "right", "left" } }

local function separator(char)
	return char == "" or char:match("[^%w]") ~= nil
end

local function replacement(word, value)
	if word == word:upper() then
		return value:upper()
	elseif word:sub(1, 1):match("%u") then
		return value:sub(1, 1):upper() .. value:sub(2)
	end
	return value
end

function names.flip(name)
	local base, suffix = name:match("^(.*)(%.%d+)$")
	base, suffix = base or name, suffix or ""
	local lower = base:lower()
	for index = #base, 1, -1 do
		local before = base:sub(index - 1, index - 1)
		local char = base:sub(index, index)
		local starts = index == 1 or separator(before)
			or char:match("%u") and before:match("[%l%d]")
		if starts then
			for _, pair in words do
				local last = index + #pair[1] - 1
				local after = base:sub(last + 1, last + 1)
				if lower:sub(index, last) == pair[1]
					and (separator(after) or after:match("[%u%d]") or index == 1) then
					return base:sub(1, index - 1) .. replacement(base:sub(index, last), pair[2])
						.. base:sub(last + 1) .. suffix
				end
			end
		end
	end
	for index = #base, 1, -1 do
		local before = base:sub(index - 1, index - 1)
		local char = base:sub(index, index)
		local after = base:sub(index + 1, index + 1)
		if opposite[char] and (
			(index == 1 or separator(before)) and (separator(after) or after:match("[%u%d]"))
			or char:match("%u") and before:match("%l") and separator(after)
		) then
			return base:sub(1, index - 1) .. opposite[char] .. base:sub(index + 1) .. suffix
		end
	end
	return name
end

return names
