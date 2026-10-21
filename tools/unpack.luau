--!strict
--[[
    Unpacks Core.rbxm, Geometry.rbxm, and Rigging.rbxm into standard directory
    hierarchies of .luau files, allowing case-sensitive files (e.g. Cache/cache)
    to be tracked as diffable source code.
]]

local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local function writeInstance(inst: any, targetDir: string)
    local name = inst.Name
    local className = inst.ClassName
    local children = inst:GetChildren()

    if className == "ModuleScript" then
        if #children == 0 then
            fs.writeFile(targetDir .. "/" .. name .. ".luau", inst.Source)
        else
            local subDir = targetDir .. "/" .. name
            if not fs.isDir(subDir) then
                fs.writeDir(subDir)
            end
            fs.writeFile(subDir .. "/init.luau", inst.Source)
            for _, child in ipairs(children) do
                writeInstance(child, subDir)
            end
        end
    elseif className == "Folder" then
        local subDir = targetDir .. "/" .. name
        if not fs.isDir(subDir) then
            fs.writeDir(subDir)
        end
        for _, child in ipairs(children) do
            writeInstance(child, subDir)
        end
    elseif className == "Script" then
        if #children == 0 then
            fs.writeFile(targetDir .. "/" .. name .. ".server.luau", inst.Source)
        else
            local subDir = targetDir .. "/" .. name
            if not fs.isDir(subDir) then
                fs.writeDir(subDir)
            end
            fs.writeFile(subDir .. "/init.server.luau", inst.Source)
            for _, child in ipairs(children) do
                writeInstance(child, subDir)
            end
        end
    elseif className == "LocalScript" then
        if #children == 0 then
            fs.writeFile(targetDir .. "/" .. name .. ".client.luau", inst.Source)
        else
            local subDir = targetDir .. "/" .. name
            if not fs.isDir(subDir) then
                fs.writeDir(subDir)
            end
            fs.writeFile(subDir .. "/init.client.luau", inst.Source)
            for _, child in ipairs(children) do
                writeInstance(child, subDir)
            end
        end
    else
        local modelData = roblox.serializeModel({ inst })
        fs.writeFile(targetDir .. "/" .. name .. ".rbxm", modelData)
    end
end

local function unpackContainer(rbxmPath: string, targetDir: string)
    if not fs.isFile(rbxmPath) then
        return
    end
    print("Unpacking " .. rbxmPath .. "...")
    local data = fs.readFile(rbxmPath)
    local roots = roblox.deserializeModel(data)
    for _, root in ipairs(roots) do
        local folderDir = targetDir .. "/" .. root.Name
        if not fs.isDir(folderDir) then
            fs.writeDir(folderDir)
        end
        for _, child in ipairs(root:GetChildren()) do
            writeInstance(child, folderDir)
        end
    end
    fs.removeFile(rbxmPath)
    print("  -> Unpacked and removed " .. rbxmPath)
end

for _, c in ipairs({ "src/container", "src/Container" }) do
    for _, name in ipairs({ "Core.rbxm", "core.rbxm", "Geometry.rbxm", "geometry.rbxm", "Rigging.rbxm", "rigging.rbxm" }) do
        unpackContainer(c .. "/" .. name, c)
    end
end
print("Unpack complete!")
