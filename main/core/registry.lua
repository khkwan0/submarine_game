-- Central engine object registry (tracks all active vessels/objects in the world)
local M = {}

local objects = {}

function M.register(id, data)
    local entry = data or {}
    entry.id = id
    objects[id] = entry
    return entry
end

function M.unregister(id)
    objects[id] = nil
end

function M.get(id)
    return objects[id]
end

function M.all()
    return objects
end

function M.by_faction(faction)
    local out = {}
    for id, obj in pairs(objects) do
        if obj.faction == faction then
            out[id] = obj
        end
    end
    return out
end

function M.by_kind(kind)
    local out = {}
    for id, obj in pairs(objects) do
        if obj.kind == kind then
            out[id] = obj
        end
    end
    return out
end

return M
