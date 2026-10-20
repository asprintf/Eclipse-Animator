--!nocheck
 
local require = require(script:FindFirstAncestor("Container").Require)
local Config = require("AfterimageConfig")
local Binding = require("AfterimageBinding")
local Visual = require("AfterimageGeometry")
local Export = {}

function Export.build(state, rigs, ids, root, current, lastFrame)
	local assets = Instance.new("Folder")
	assets.Name = "AfterimageAssets"
	assets.Parent = root
	local result = { Effects = {}, Geometry = {} }
	local assetIds, serial = {}, 0
	local yieldedAt = os.clock()
	local function asset(object, geometry)
		serial += 1
		local copy = Instance.fromExisting(object)
		copy.Name = tostring(serial)
		copy.Archivable = true
		copy.Parent = assets
		if geometry then
			result.Geometry[copy.Name] = geometry
		end
		return copy.Name
	end

	for _, model in rigs do
		if
			not Binding.is(model)
			or not ids[model]
			or not require("Organization").isEnabled(model)
		then
			continue
		end
		current()
		local target = Binding.target(model)
		local owner = target and Binding.owner(target, rigs)
		assert(owner, "Afterimage source is missing: " .. model.Name)
		local config = Config.read(model)
		local plan = Visual.plan(owner, target)
		local poses = {}
		local row = { Target = ids[model], Nodes = {}, Poses = {}, Settings = config }
		local ok, issue = xpcall(function()
			for _, node in plan.rows do
				table.insert(row.Nodes, { Asset = asset(node.prototype), Parent = node.parent })
			end
			for index = 1, config.Amount do
				if Config.birth(config, index) > lastFrame then
					break
				end
				current()
				 
				local pose = require("AfterimageSampler").capture(
					state,
					plan,
					Config.birth(config, index),
					true
				)
				table.insert(poses, pose)
				if pose.moving then
					Visual.finishPose(pose)
				end
				local meshes = {}
				for nodeIndex, entry in pose.moving and pose.meshes or {} do
					local id = assetIds[entry]
					if not id then
						id = asset(
							entry.prototype,
							entry.editable and require("Geometry").capture(entry.editable)
						)
						assetIds[entry] = id
					end
					meshes[nodeIndex] = id
				end
				table.insert(row.Poses, { Rows = pose.rows, Meshes = meshes, Moving = pose.moving })
				if os.clock() - yieldedAt >= 0.004 then
					task.wait()
					yieldedAt = os.clock()
				end
				current()
			end
			table.insert(result.Effects, row)
		end, debug.traceback)
		for _, pose in poses do
			Visual.destroyPose(pose)
		end
		Visual.destroyPlan(plan)
		assert(ok, issue)
	end
	return result
end

return Export
