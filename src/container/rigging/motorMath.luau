-- riftkuro

local require = require(script:FindFirstAncestor("container").requireModule)

local parenting = require("parenting")
local armatureRuntime = require("armatureRuntime")

local motorMath = {}
local parentCompensation = setmetatable({}, { __mode = "k" })
local parentCompensationStart = setmetatable({}, { __mode = "k" })

function motorMath.consumeParentCompensation(motor, c0, previous)
	local applied = parentCompensation[motor]
	local start = parentCompensationStart[motor]
	parentCompensation[motor] = nil
	parentCompensationStart[motor] = nil
	return applied ~= nil and applied == c0 and start == previous
end

function motorMath.buildMotorByPart1(rig)
	return rig and parenting.buildMotorMap(parenting.collectMotors(rig)) or {}
end

function motorMath.getPart1WorldCFrame(motor, motorByPart)
	if not motor or not motor.Part0 or not motor.Part1 then
		return nil
	end

	return parenting.worldOf(motor, motorByPart)
end

local function usableCFrame(value)
	if typeof(value) ~= "CFrame" then
		return false
	end

	for index, number in { value:GetComponents() } do
		if number ~= number or math.abs(number) == math.huge then
			return false
		end

		if index <= 3 and math.abs(number) > 1e6 then
			return false
		end
	end

	return true
end

motorMath.usableCFrame = usableCFrame

function motorMath.solveMotorC0ForWorldCFrame(motor, targetWorldCf, motorByPart, skipInputLocks)
	if not motor or not motor.Part0 or not usableCFrame(targetWorldCf) then
		return
	end

	local imported = typeof(motor) == "table" and motor.IsEclipseArmatureControl
	if imported then
		local edit = armatureRuntime.captureEdit(motor)
		local value = edit
			and armatureRuntime.solveEditC0(motor, targetWorldCf * motor.C1, edit, skipInputLocks)
		if value and usableCFrame(value) then
			motor.C0 = value
		end

		return
	end

	local parent = motorByPart and motorByPart[parenting.realPart0(motor)]
	local parentWorld = parent and parenting.worldOf(parent, motorByPart) or motor.Part0.CFrame
	local solved = parentWorld:Inverse() * targetWorldCf * motor.C1
	if usableCFrame(solved) then
		motor.C0 = solved
	end
end

function motorMath.isDescendantMotor(rig, ancestorMotor, testMotor, prebuiltMotorByPart1)
	if not rig or not ancestorMotor or not testMotor then
		return false
	end

	local map = prebuiltMotorByPart1 or motorMath.buildMotorByPart1(rig)
	local current = map[parenting.realPart0(testMotor)]
	local visited = {}
	while current and not visited[current] do
		if current == ancestorMotor then
			return true
		end

		visited[current] = true
		current = map[parenting.realPart0(current)]
	end

	return false
end

function motorMath.buildLockedDescendantMotorList(rig, movedMotor, movedSnapshots, prebuiltMap)
	local result = {}
	if not rig or not movedMotor then
		return result
	end

	local map = prebuiltMap or motorMath.buildMotorByPart1(rig)
	local moved = {}
	if movedSnapshots then
		for _, snapshot in ipairs(movedSnapshots) do
			moved[snapshot.motor] = true
		end
	else
		moved[movedMotor] = true
	end

	for _, motor in pairs(map) do
		if moved[motor] or motor:GetAttribute("TrackParent") ~= false then
			continue
		end

		for ancestor in pairs(moved) do
			if typeof(ancestor) == "table" and ancestor.IsEclipseMasterControl then
				continue
			end

			if motorMath.isDescendantMotor(rig, ancestor, motor, map) then
				table.insert(result, motor)
				break
			end
		end
	end

	return result
end

function motorMath.captureWorldCFForMotorList(motors, rig, prebuiltMap)
	local result = { MotorByPart = prebuiltMap or motorMath.buildMotorByPart1(rig) }
	for _, motor in ipairs(motors or {}) do
		if motor.Parent and motor.Part1 and motor.Part1.Parent then
			table.insert(result, {
				Motor = motor,
				WorldCF = parenting.worldOf(motor, result.MotorByPart),
				ChildLock = require("target").captureChildLock(
					motor,
					parenting.worldOf(motor, result.MotorByPart)
				),
			})
		end
	end

	return result
end

function motorMath.collectTrackParentLockedDescendants(rig, movedMotor)
	return motorMath.captureWorldCFForMotorList(
		motorMath.buildLockedDescendantMotorList(rig, movedMotor),
		rig
	)
end

function motorMath.restoreTrackParentLockedDescendants(cachedList)
	local map = cachedList.MotorByPart or {}
	local targets, restored, held, childLocks = {}, {}, {}, {}
	for _, item in ipairs(cachedList) do
		targets[item.Motor] = item.WorldCF
		held[item.Motor] = true
		childLocks[item.Motor] = item.ChildLock
	end

	for _, info in cachedList.MovedSnapshots or {} do
		if
			not info.edit
			and info.targetWorldCF
			and info.motor.Parent
			and info.motor.Part0
			and map[info.motor.Part1] == info.motor
		then
			targets[info.motor] = info.targetWorldCF
		end
	end

	local function restore(motor)
		if not motor or restored[motor] then
			return
		end

		restored[motor] = true
		restore(map[parenting.realPart0(motor)])
		local lock = childLocks[motor]
		if lock then
			restore(map[lock.object])
			targets[motor] = require("target").restoreChildLock(motor, lock) or targets[motor]
		end

		if targets[motor] then
			if held[motor] and parentCompensation[motor] ~= motor.C0 then
				parentCompensationStart[motor] = motor.C0
			end

			motorMath.solveMotorC0ForWorldCFrame(motor, targets[motor], map, true)
			if held[motor] then
				parentCompensation[motor] = motor.C0
			end
		end
	end

	for motor in pairs(targets) do
		restore(motor)
	end
end

return motorMath
