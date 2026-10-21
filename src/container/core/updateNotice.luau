-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local marketplace = game:GetService("MarketplaceService")
local notification = require("notification")
local noticeValue = {}
local assetId = 86116556258301

function noticeValue.version(text)
	if type(text) ~= "string" then
		return nil
	end
	local version = text:match("^%s*[vV](%d+%.%d+[%.%d]*)%s*$")
	if not version or version:find("%.%.") or version:sub(-1) == "." then
		return nil
	end
	local parts = {}
	for part in version:gmatch("%d+") do
		local value = tonumber(#parts == 1 and "0." .. part or part)
		if not value or value == math.huge then
			return nil
		end
		table.insert(parts, value)
	end
	return parts
end

function noticeValue.newer(current, info)
	local installed = noticeValue.version(current)
	if
		not installed
		or type(info) ~= "table"
		or info.AssetId ~= assetId
		or info.AssetTypeId ~= 38
	then
		return false
	end
	if type(info.Description) ~= "string" then
		return false
	end
	local published
	for line in info.Description:gmatch("[^\r\n]+") do
		local candidate = noticeValue.version(line)
		if candidate then
			if published then
				return false
			end
			published = candidate
		end
	end
	if not published then
		return false
	end
	for i = 1, math.max(#installed, #published) do
		local a, b = installed[i] or 0, published[i] or 0
		if a ~= b then
			return b > a
		end
	end
	return false
end

function noticeValue.start(screen, source)
	local current = require("pluginShell").ReleaseVersion
	if not noticeValue.version(current) then
		return
	end
	local alive, checking = true, false
	local opened, shown = 1, nil
	local last = -math.huge
	local connection
	local function check(force)
		if
			not alive
			or not screen.Enabled
			or checking
			or shown == opened
			or not force and os.clock() - last < 900
		then
			return
		end
		checking, last = true, os.clock()
		task.spawn(function()
			local ok, info =
				pcall(marketplace.GetProductInfoAsync, marketplace, assetId, Enum.InfoType.Asset)
			checking = false
			if not alive or not screen.Enabled or not ok or not noticeValue.newer(current, info) then
				return
			end
			local notice = notification.show(
				"NEW UPDATE AVAILABLE!",
				'Go to Plugins > Manage Plugins > find "Eclipse Animator" > Update',
				7,
				"UpdateAvailable"
			)
			if notice then
				shown = opened
			end
		end)
	end
	connection = screen:GetPropertyChangedSignal("Enabled"):Connect(function()
		if screen.Enabled then
			opened += 1
			check(true)
		end
	end)
	screen.Destroying:Once(function()
		alive = false
		connection:Disconnect()
	end)
	task.defer(check)
	task.spawn(function()
		while alive do
			task.wait(60)
			if alive and screen.Enabled then
				check()
			end
		end
	end)
end

return noticeValue
