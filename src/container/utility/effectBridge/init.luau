-- riftkuro & seven (from the VFX plugin Arc)
--@sevenqor
local arcFormats = require(script.arcFormats)
local particlePreview = require(script.particlePreview)
local playback = require(script.playback)
local utilities = require(script.utilities)
local meshParticle = require(script.meshParticle)
local fragments = require(script.fragments)

local effectBridge = {}

local function classify(instance)
    if fragments.accepts(instance) then
        return "Debris"
    elseif meshParticle.isMeshParticle(instance) then
        return "Mesh Particle"
    elseif instance:IsA("ParticleEmitter") then
        return "Particles"
    elseif instance:IsA("RayValue") and instance:GetAttribute("_END_VALUE") ~= nil then
        return "Property"
    elseif instance:FindFirstChild("PartIcleProperties") then
        return "Configured"
    elseif instance:IsA("Model") and instance:FindFirstChild("Start") and instance:FindFirstChild("End") then
        return "Mesh"
    elseif instance:IsA("Beam") then
        return "Beam"
    elseif instance:IsA("Trail") then
        return "Trail"
    end
    if instance:IsA("Light") or instance:IsA("PostEffect") then
        for _, child in instance:GetChildren() do
            if child:IsA("RayValue") and child:GetAttribute("_END_VALUE") ~= nil then
                return "Property Group"
            end
        end
    end
    return nil
end

function effectBridge.Classify(instance)
    if typeof(instance) ~= "Instance" or utilities.isRuntime(instance) then return nil end
    return classify(instance)
end

function effectBridge.Emit(root, options)
    assert(typeof(root) == "Instance", "effectBridge.Emit expects an Instance")

    local context = playback.Create(root, options)
    local handle = context.Handle
    local visit
    context.Walk = function(instance, duration)
        visit(instance, duration)
    end

    local handlers = arcFormats.Create(context)

    local actions = {
        Debris = function(item) fragments.emit(context, item) end,
        ["Mesh Particle"] = function(item) meshParticle.emit(context, item) end,
        Configured = function(item) particlePreview.emit(context, item) end,
        Particles = handlers.NativeParticle,
        Property = handlers.PropertyValue,
        Mesh = handlers.MeshPair,
        Beam = handlers.StandardBeam,
        Trail = handlers.Trail,
    }

    visit = function(instance, duration)
        if instance:GetAttribute(utilities.runtimeAttribute) == true or instance:IsA("LuaSourceContainer") then
            return
        end
        local name = instance.Name
        if name == "RenderTemplate" or name == "PartIcleProperties" or name == "GraphBlender" then
            return
        end

        local kind = classify(instance)
        local action = actions[kind]
        if action then
            local ok, message = pcall(action, instance, duration)
            if not ok then context.ReportError(instance, message) end
        end
        if context.NativePreview then return end
        if kind == "Configured" or kind == "Mesh" or kind == "Mesh Particle" or kind == "Debris" then return end
        for _, child in instance:GetChildren() do
            visit(child, duration)
        end
    end

    local success, message = pcall(function()
        if not utilities.isRuntime(root) then
            visit(root)
        end
    end)

    if not success then
        context.ReportError(root, message)
        handle:Cancel()
        return handle
    end

    context.Start()
    return handle
end

effectBridge.IsRuntime = utilities.isRuntime
effectBridge.Play = effectBridge.Emit
effectBridge.DecodeCurve = utilities.decode
effectBridge.EvaluateCurve = utilities.curve
effectBridge.EvaluateSequence = utilities.sequence
effectBridge.MeshParticle = meshParticle

return effectBridge
