-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)
local codec = require("codec")
local catalog = script.Parent.Parent.effectCatalog
local parts = { "return function(require)\nreturn {\n" }

for _, group in
	{
		catalog.singleColors,
		catalog.lightingEffects,
		catalog.dualColors,
		catalog.miscEffects,
	}
do
	for _, record in require(group) do
		 
		table.insert(parts, codec.encode(record, nil, 1, true) .. ",\n")
	end
end

table.insert(parts, "}\nend\n")
return table.concat(parts)
