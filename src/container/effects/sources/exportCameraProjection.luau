-- riftkuro

return function(require)
	local p = {}
	function p.viewing()
		if p.Enabled then
			return p.View, p.FOV
		end
	end
	return p
end
