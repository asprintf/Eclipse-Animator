--[[
	Reports the latest published Eclipse Animator build without leaving traces.

	Loads the Creator Store asset into a temporary folder, reads the plugin's
	version attributes, then destroys the folder. Nothing is left in the place
	and no files on disk are touched, so it is safe to run as often as you like.

	Usage: paste into Studio's command bar (View > Command Bar) and run, or ask
	your agent to run it over MCP.

	Asset id 86116556258301 must be owned by the running account; if it is not,
	LoadAsset fails and the error is reported below.
]]

local ASSET_ID = 86116556258301

local InsertService = game:GetService("InsertService")

local probe = Instance.new("Folder")
probe.Name = "__EclipseVersionProbe"
probe.Parent = game:GetService("ServerStorage")

-- Ordered list of { label, value } pairs so output stays stable between runs.
local function report(fields)
	local parts = {}
	for _, field in ipairs(fields) do
		table.insert(parts, ("%s=%s"):format(field[1], tostring(field[2])))
	end
	return "Eclipse Animator " .. table.concat(parts, "  ")
end

local ok, asset = pcall(function()
	return InsertService:LoadAsset(ASSET_ID)
end)

if not ok then
	probe:Destroy()
	return "Eclipse Animator probe failed: " .. tostring(asset)
end

asset.Parent = probe

local script, moduleCount
for _, descendant in ipairs(asset:GetDescendants()) do
	if descendant:IsA("ModuleScript") then
		moduleCount = (moduleCount or 0) + 1
	end

	if descendant.Name == "Eclipse Animator" and descendant:IsA("LuaSourceContainer") then
		script = descendant
	end
end

if not script then
	probe:Destroy()
	return "Eclipse Animator probe found no plugin script in the asset."
end

local attributes = script:GetAttributes()
local result = report({
	{ "version", attributes.EclipseBuildVersion },
	{ "build", attributes.EclipseBuild },
	{ "schema", attributes.EclipseBuildSchema },
	{ "layout", attributes.EclipseLayoutRevision },
	{ "modules", moduleCount },
})

probe:Destroy()
return result