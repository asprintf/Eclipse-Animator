-- riftkuro & seven (from the VFX plugin Arc)
--@sevenqor
local particles = require(script:FindFirstAncestor("container").Parent.Part_Icles.Particles)
local utilities = require(script.Parent.utilities)
local curve = utilities.curve
local mix = utilities.mix
local setProperty = utilities.setProperty
local cleanClone = utilities.cleanClone
local rotation = utilities.rotation
local zero = utilities.ZERO

local handlers = {}

function handlers.Create(context)
    local sample, randomVector = utilities.sampling(context)
    local handle, own, schedule, animate = context.Handle, context.Own, context.Schedule, context.Animate
    local container, playbackSpeed = context.Container, context.Speed
    local visit = context.Walk

    local function interpolateAttribute(attributes, key, progress, default)
        local startValue = sample(attributes[key .. "_Start"], default)
        local endValue = sample(attributes[key .. "_End"], startValue)
        return mix(startValue, endValue, curve(attributes[key .. "_Curve"], progress))
    end

    local function emitParticle(instance)
        local effect = utilities.isRuntime(instance) and instance or own(instance:Clone())
        cleanClone(effect)
        handle._propertyCopies[instance] = effect
        effect.Enabled = false
        effect.Parent = instance.Parent
        local attributes = instance:GetAttributes()
        local preview = context.NativePreview
        if preview then
            attributes.EmitDelay = preview.delay
            attributes.EmitDuration = preview.duration
            attributes.EmitCount = preview.count
        end
        local delay = sample(attributes.EmitDelay, 0)
        local duration = math.max(0, sample(attributes.EmitDuration, 0))
        local nativeTimeScale = effect.TimeScale
        effect.Rate *= playbackSpeed
        effect.TimeScale = math.clamp(nativeTimeScale * playbackSpeed, 0, 1)
        schedule(delay, function()
            if not effect.Parent then
                return
            end
            handle.Stats.Particles += 1
            if attributes.TimeScale_Start ~= nil then
                effect.TimeScale = math.clamp(attributes.TimeScale_Start * playbackSpeed, 0, 1)
            end
            local burst = attributes.EmitMode == "Burst"
            local count = math.max(0, math.floor(sample(attributes.EmitCount, 1)))
            if preview and duration > 0 and not burst then
                count = 0
                if instance.Enabled then duration = 0 end
            end
            effect:SetAttribute("EmitCount", count)
            effect:SetAttribute("EmitDelay", 0)
            effect:SetAttribute("EmitDuration", if context.Manual then 0 else duration / playbackSpeed)
            particles.fireEmitter(effect)
            if context.Manual and duration > 0 then
                effect.Enabled = true
                schedule(duration, function()
                    if effect.Parent then effect.Enabled = false end
                end, instance)
            end
            if attributes.TimeScale_Start ~= nil or attributes.TimeScale_End ~= nil then
                local start = attributes.TimeScale_Start or nativeTimeScale
                animate(attributes.TimeScale_Duration or 0.1, function(progress)
                    if effect.Parent then
                        effect.TimeScale = math.clamp(mix(
                            start,
                            attributes.TimeScale_End or start,
                            curve(attributes.TimeScale_Curve, progress)
                        ) * playbackSpeed, 0, 1)
                    end
                end, nil, instance)
            end
            local minScale = math.min(
                math.clamp((attributes.TimeScale_Start or nativeTimeScale) * playbackSpeed, 0, 1),
                math.clamp((attributes.TimeScale_End or nativeTimeScale) * playbackSpeed, 0, 1)
            )
            local tail = effect.Lifetime.Max / math.max(minScale, 0.01) * playbackSpeed
            schedule(duration + tail + 0.1, function()
                effect:Destroy()
            end, instance)
        end, instance)
    end

    local function animateProperty(instance)
        local target = instance.Parent
        local property = instance.Name
        local attributes = instance:GetAttributes()
        local success, initial = pcall(function()
            return target[property]
        end)
        if not success or attributes._END_VALUE == nil then
            return
        end
        local copy = handle._propertyCopies[target]
        if not copy and utilities.isRuntime(target) then
            copy = target
            handle._propertyCopies[target] = copy
        end
        if not copy then
            copy = own(target:Clone())
            cleanClone(copy)
            for _, child in copy:GetChildren() do
                if child:IsA("RayValue") then
                    child:Destroy()
                end
            end
            copy.Parent = target.Parent
            handle._propertyCopies[target] = copy
        end
        schedule(attributes.EmitDelay or 0, function()
            handle.Stats.Properties += 1
            if typeof(initial) == "boolean" then
                copy[property] = attributes._END_VALUE
            end
            local firstSpeed = sample(attributes.Speed_Start, 1)
            local lastSpeed = sample(attributes.Speed_End, firstSpeed)
            local ramp = math.max(sample(attributes.Speed_Duration, 0.1), 0.001)
            animate(sample(attributes.Duration, 0.5), function(progress)
                if not copy.Parent then
                    return
                end
                if typeof(initial) ~= "boolean" then
                    setProperty(copy, property, mix(
                        initial,
                        attributes._END_VALUE,
                        curve(attributes.Easing_Curve, progress)
                    ))
                end
            end, function()
                if attributes.ResetOnFinish then
                    copy[property] = initial
                end
            end, instance, function(_, elapsed)
                return mix(firstSpeed, lastSpeed, curve(attributes.Speed_Curve, math.min(elapsed / ramp, 1)))
            end)
        end, instance)
    end

    local function emitMeshPair(model)
        local start, finish = model:FindFirstChild("Start"), model:FindFirstChild("End")
        if not start or not finish or not start:IsA("BasePart") or not finish:IsA("BasePart") then
            return
        end
        local attributes = model:GetAttributes()
        local count = math.max(0, math.floor(context.Count or sample(attributes.EmitCount, 1)))
        if context.Event then count = math.min(1000, count) end
        local times = table.create(count, sample(attributes.EmitDelay, 0))
        local duration = math.max(0, sample(attributes.EmitDuration, 0))
        local rate = math.max(0, sample(attributes.Rate, 0))
        if rate > 0 then
            local repetitions = math.floor(duration * rate)
            if context.Event then repetitions = math.min(1000 - count, repetitions) end
            for index = 1, repetitions do
                table.insert(times, sample(attributes.EmitDelay, 0) + index / rate)
            end
        end
        for _, delay in times do
            schedule(delay, function()
                local attributes = table.clone(attributes)
                for key, value in attributes do
                    if typeof(value) == "NumberRange" then
                        attributes[key] = sample(value, 0)
                    end
                end
                local effect = own(start:Clone())
                cleanClone(effect)
                effect.Name = model.Name .. "_Emitted"
                effect.Anchored = true
                effect.CanCollide = false
                effect.CanTouch = false
                effect.CanQuery = false
                local startCFrame, endCFrame = start.CFrame, finish.CFrame
                local initialAngles = randomVector(attributes.MinInitRot or zero, attributes.MaxInitRot or zero)
                local spread = attributes.SpreadAngle or zero
                initialAngles += randomVector(- spread, spread)
                local initialRotation = rotation(initialAngles)
                local startRotationSpeed = sample(attributes.Part_RotSpeed_Start, 0)
                local endRotationSpeed = sample(attributes.Part_RotSpeed_End, startRotationSpeed)
                local angle = 0
                local startMesh = effect:FindFirstChildOfClass("SpecialMesh")
                local endMesh = finish:FindFirstChildOfClass("SpecialMesh")
                local meshScale = startMesh and startMesh.Scale
                local meshOffset = startMesh and startMesh.Offset
                local decals = {}
                for _, decal in effect:GetChildren() do
                    if decal:IsA("Decal") or decal:IsA("Texture") then
                        local endDecal = finish:FindFirstChild(decal.Name)
                        table.insert(decals, {
                            instance = decal,
                            attributes = decal:GetAttributes(),
                            startValue = decal.Transparency,
                            endValue = endDecal and endDecal.Transparency or 1
                        })
                    end
                end
                effect.Parent = container
                local lifetime = sample(attributes.EffectDuration, 0.5)
                local branch = { finished = false, after = {} }
                for _, child in effect:GetChildren() do
                    visit(child, branch)
                end
                handle.Stats.Meshes += 1
                local origin = model:GetPivot()
                local firstSpeed = sample(attributes.Speed_Start, 1)
                local lastSpeed = sample(attributes.Speed_End, firstSpeed)
                animate(lifetime, function(progress, deltaTime)
                    angle += mix(
                        startRotationSpeed,
                        endRotationSpeed,
                        curve(attributes.Part_RotSpeed_Curve, progress)
                    ) * deltaTime
                    local position = startCFrame:Lerp(endCFrame, curve(attributes.Part_CFrame_Curve, progress))
                    if attributes.SyncPosition then
                        position = model:GetPivot() * origin:Inverse() * position
                    end
                    local rotationAngles = initialRotation * CFrame.Angles(0, angle, 0)
                    if attributes.RotAroundOrigin then
                        position = origin * rotationAngles * origin:Inverse() * position
                    else
                        position = position * rotationAngles
                    end
                    effect.CFrame = position
                    effect.Size = start.Size:Lerp(finish.Size, curve(attributes.Part_Size_Curve, progress)):Max(Vector3.one * 0.001)
                    effect.Color = start.Color:Lerp(finish.Color, progress)
                    effect.Transparency = math.clamp(
                        interpolateAttribute(attributes, "Part_Transparency", progress, start.Transparency),
                        0,
                        1
                    )
                    if startMesh and endMesh then
                        startMesh.Scale = meshScale:Lerp(endMesh.Scale, curve(attributes.Mesh_Scale_Curve, progress))
                        startMesh.Offset = meshOffset:Lerp(endMesh.Offset, curve(attributes.Mesh_Offset_Curve, progress))
                    end
                    for _, decal in decals do
                        local startValue = decal.attributes.Transparency_Start
                        if startValue == nil then
                            startValue = decal.startValue == 1 and 0 or decal.startValue
                        end
                        local endValue = decal.attributes.Transparency_End
                        if endValue == nil then
                            endValue = decal.endValue
                        end
                        decal.instance.Transparency = math.clamp(mix(startValue, endValue, curve(
                            decal.attributes.Transparency_Curve or attributes.Part_Transparency_Curve,
                            progress
                        )), 0, 1)
                    end
                end, function()
                    utilities.closeBranch(branch)
                    utilities.hideGeometry(effect)
                end, model, function(_, elapsed)
                    local ramp = math.max(sample(attributes.Speed_Duration, 0.1), 0.001)
                    return mix(firstSpeed, lastSpeed, curve(attributes.Speed_Curve, math.min(elapsed / ramp, 1)))
                end)
            end, model)
        end
    end

    local function emitBeam(instance)
        local attributes = instance:GetAttributes()
        local beam = own(instance:Clone())
        handle._propertyCopies[instance] = beam
        cleanClone(beam)
        beam.Enabled = false
        beam.Parent = instance.Parent
        local baseTransparency = beam.Transparency
        local baseProperties = {}
        for _, prop in { "Width0", "Width1", "CurveSize0", "CurveSize1", "TextureSpeed", "TextureLength" } do
            baseProperties[prop] = beam[prop]
        end
        local attachments = {}
        for _, prop in { "Attachment0", "Attachment1" } do
            local att = beam[prop]
            if att then
                local child = own(att:Clone())
                cleanClone(child)
                child.Parent = att.Parent
                beam[prop] = child
                attachments[prop] = child
            end
        end
        local source0, source1 = instance.Attachment0, instance.Attachment1
        local sampled = {}
        local names = {}
        for k in attributes do table.insert(names, k) end
        table.sort(names)
        for _, k in names do
            local v = attributes[k]
            sampled[k] = typeof(v) == "NumberRange" and (context.Random and context.Random:NextNumber(v.Min, v.Max) or sample(v, 1)) or v
        end
        attributes = sampled
        schedule(attributes.EmitDelay or 0, function()
            beam.Enabled = true
            local life = context.Hold or (context.Event and sample(attributes.EmitDuration, 0) or 0)
            animate(if life > 0 then life else sample(attributes.EffectDuration, 0.5), function(progress)
                for key, prop in {
                    Width0 = "Width0",
                    Width1 = "Width1",
                    CurveSize0 = "CurveSize0",
                    CurveSize1 = "CurveSize1",
                    Speed_Texture = "TextureSpeed",
                    Length_Texture = "TextureLength"
                } do
                    if attributes[key .. "_Start"] ~= nil or attributes[key .. "_End"] ~= nil then
                        setProperty(beam, prop, interpolateAttribute(attributes, key, progress, baseProperties[prop]))
                    end
                end
                local transparencyScale = interpolateAttribute(attributes, "Transparency_Scale", progress, 1)
                local points = {}
                for _, k in baseTransparency.Keypoints do
                    table.insert(
                        points,
                        NumberSequenceKeypoint.new(k.Time, math.clamp(k.Value * transparencyScale, 0, 1), 0)
                    )
                end
                beam.Transparency = NumberSequence.new(points)
                if source0 and source0.Parent and source1 and source1.Parent and attachments.Attachment1 then
                    local scale = interpolateAttribute(attributes, "Length_Scale", progress, 1)
                    local start0, start1 = source0.WorldPosition, source1.WorldPosition
                    if attachments.Attachment0 then attachments.Attachment0.WorldCFrame = source0.WorldCFrame end
                    attachments.Attachment1.WorldCFrame = source1.WorldCFrame
                    attachments.Attachment1.WorldPosition = start0 + (start1 - start0) * scale
                end
            end, function()
                beam:Destroy()
            end, instance)
        end, instance)
    end

    local function revealTrail(instance, duration)
        local trail = utilities.isRuntime(instance) and instance or own(instance:Clone())
        cleanClone(trail)
        handle._propertyCopies[instance] = trail
        trail.Enabled = false
        trail.Parent = instance.Parent
        local attributes = instance:GetAttributes()
        schedule(sample(attributes.EmitDelay, 0), function()
            if not trail.Parent then
                return
            end
            local branch = type(duration) == "table" and duration or nil
            local linked = branch and attributes.EmitDuration == nil and attributes.EffectDuration == nil
            if linked and branch.finished then
                trail:Destroy()
                return
            end
            local function stop()
                if trail.Parent then
                    trail.Enabled = false
                    schedule(trail.Lifetime * playbackSpeed, function()
                        trail:Destroy()
                    end, instance)
                end
            end
            trail.Enabled = true
            handle.Stats.Trails += 1
            if linked then
                table.insert(branch.after, stop)
            else
                local fallback = typeof(duration) == "number" and duration or trail.Lifetime
                local onTime = context.Hold or sample(attributes.EmitDuration, sample(attributes.EffectDuration, fallback))
                schedule(math.max(onTime, 0), stop, instance)
            end
        end, instance)
    end
    return {
        NativeParticle = emitParticle,
        PropertyValue = animateProperty,
        MeshPair = emitMeshPair,
        StandardBeam = emitBeam,
        Trail = revealTrail,
    }
end

return handlers
