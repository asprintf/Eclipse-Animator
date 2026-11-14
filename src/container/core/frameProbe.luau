local probe = {}

local function install()
	local existing = shared.EclipseFrameProbe
	if type(existing) == "table" and existing.version == 1 then
		return existing
	end

	local stats = {}
	local started = os.clock()
	local api = { version = 1, stats = stats }

	function api.record(label, elapsed)
		local row = stats[label]
		if not row then
			row = { calls = 0, total = 0, peak = 0 }
			stats[label] = row
		end

		row.calls += 1
		row.total += elapsed
		if elapsed > row.peak then
			row.peak = elapsed
		end
	end

	function api.connect(label, signal, callback)
		return signal:Connect(function(...)
			local at = os.clock()
			callback(...)
			api.record(label, os.clock() - at)
		end)
	end

	function api.reset()
		table.clear(stats)
		started = os.clock()
	end

	function api.report(limit)
		local window = math.max(1e-3, os.clock() - started)
		local rows = {}
		for label, row in stats do
			table.insert(rows, { label = label, row = row })
		end

		table.sort(rows, function(a, b)
			return a.row.total > b.row.total
		end)
		local lines = { string.format("window %.1fs", window) }
		for index = 1, math.min(limit or 25, #rows) do
			local entry = rows[index]
			table.insert(lines, string.format(
				"%6.2f ms/s  %6.3f ms avg  %6.2f ms peak  %6d calls  %s",
				entry.row.total * 1000 / window,
				entry.row.total * 1000 / math.max(1, entry.row.calls),
				entry.row.peak * 1000,
				entry.row.calls,
				entry.label
			))
		end

		return table.concat(lines, "\n")
	end

	shared.EclipseFrameProbe = api
	return api
end

function probe.install()
	return install()
end

function probe.connect(label, signal, callback)
	return install().connect(label, signal, callback)
end

return probe
