--!nocheck
-- riftkuro

local require = require(script:FindFirstAncestor("Container").Require)
local Codec = require("Codec")
local catalog = script.Parent.Parent.EffectCatalog
local parts = { "return function(require)\nreturn {\n" }

for _, group in
	{
		catalog.EclipseEffectCatalogSingularColors,
		catalog.EclipseEffectCatalogLighting,
		catalog.EclipseEffectCatalogDoubleColors,
		catalog.EclipseEffectCatalogMisc,
	}
do
	local records = group:GetChildren()
	table.sort(records, function(a, b)
		return a.Name < b.Name
	end)
	for _, record in records do
		 
		table.insert(parts, Codec.encode(require(record), nil, 1, true) .. ",\n")
	end
end

table.insert(parts, "}\nend\n")
return table.concat(parts)
