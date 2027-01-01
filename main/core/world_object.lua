-- Generic base module for all world objects (submarines, ships, torpedoes, decoys)
-- Handles registration, live telemetry sync, underwater shader uniforms, damage, and cleanup
-- with the central game_controller / registry.
local registry = require("main.core.registry")
local level_loader = require("main.levels.level_loader")

local M = {}

function M.init(self, cfg)
    cfg = cfg or {}
    self.obj_id = cfg.id or tostring(go.get_id())
    self.obj_class = cfg.class or "unknown"
    self.obj_kind = cfg.kind or "SUB"
    self.obj_faction = cfg.faction or "neutral"
    self.hull = cfg.hull or 100.0
    self.destroyed = false

    -- Reuse entry pre-registered by game_controller from the level file, or register dynamically
    local entry = registry.get(self.obj_id)
    if entry then
        entry.go_id = entry.go_id or go.get_id()
        if entry.hull == nil then entry.hull = self.hull end
        if entry.destroyed == nil then entry.destroyed = false end
        if cfg.apply_level_pos ~= false and entry.x then
            go.set_position(vmath.vector3(entry.x, entry.y or -400.0, entry.z))
        end
    else
        local p = go.get_position()
        local x, y, z = p.x, p.y, p.z
        if cfg.pos == "random" then
            x, y, z = level_loader.resolve_pos({ pos = "random" }, _G.level_state)
            go.set_position(vmath.vector3(x, y, z))
        end
        entry = registry.register(self.obj_id, {
            id = self.obj_id,
            go_id = go.get_id(),
            class = self.obj_class,
            kind = self.obj_kind,
            faction = self.obj_faction,
            role = cfg.role or "ai",
            posture = cfg.posture or "patrol",
            x = x,
            y = y,
            z = z,
            heading_deg = cfg.heading_deg or 0.0,
            speed_kts = 0.0,
            cavitation = 0.0,
            transient = nil,
            snorkeling = false,
            degradation_level = cfg.degradation_level or 0.0,
            hull = self.hull,
            destroyed = false,
        })
    end
    self.registry_entry = entry
    return entry
end

function M.get_entry(self_or_id)
    if type(self_or_id) == "string" then
        return registry.get(self_or_id)
    elseif self_or_id ~= nil then
        local live = self_or_id.obj_id and registry.get(self_or_id.obj_id) or nil
        if live then
            self_or_id.registry_entry = live
            return live
        end
        return self_or_id.registry_entry or self_or_id
    end
    return nil
end

function M.is_destroyed(self_or_id)
    local entry = M.get_entry(self_or_id)
    if entry and (entry.destroyed or (entry.hull ~= nil and entry.hull <= 0.0)) then
        return true
    end
    if self_or_id ~= nil and type(self_or_id) ~= "string" and (self_or_id.destroyed or (self_or_id.hull ~= nil and self_or_id.hull <= 0.0)) then
        return true
    end
    return false
end

-- Universal damage-cripple speed multiplier: 0% when destroyed, 50% when hull < 50%, 100% otherwise
function M.speed_multiplier(self_or_id)
    if M.is_destroyed(self_or_id) then
        return 0.0
    end
    local entry = M.get_entry(self_or_id)
    local hull = (entry and entry.hull) or (self_or_id ~= nil and type(self_or_id) ~= "string" and self_or_id.hull) or 100.0
    if hull < 50.0 then
        return 0.50
    end
    return 1.0
end

-- Push live object telemetry into the central engine registry
function M.sync(self, state)
    local entry = M.get_entry(self)
    if not entry then return end
    if entry.go_id == nil then
        entry.go_id = go.get_id()
    end
    local p = go.get_world_position()
    entry.x, entry.y, entry.z = p.x, p.y, p.z
    if _G.free_look and _G.free_look_lock_id == self.obj_id then
        msg.post("/camera", "sync_reg_pos", { id = self.obj_id, pos = p })
    end
    if state then
        if state.heading_deg ~= nil then entry.heading_deg = state.heading_deg end
        if state.speed_kts ~= nil then entry.speed_kts = state.speed_kts end
        if state.turn_rate_dps ~= nil then entry.turn_rate_dps = state.turn_rate_dps end
        if state.pitch_deg ~= nil then entry.pitch_deg = state.pitch_deg end
        if state.cavitation ~= nil then entry.cavitation = state.cavitation end
        entry.transient = state.transient
        if state.snorkeling ~= nil then entry.snorkeling = state.snorkeling end
        if state.degradation_level ~= nil then entry.degradation_level = state.degradation_level end
        if state.open_silos ~= nil then entry.open_silos = state.open_silos end
        if state.open_shutters ~= nil then entry.open_shutters = state.open_shutters end
        if state.open_mast_lids ~= nil then entry.open_mast_lids = state.open_mast_lids end
        if state.raised_masts ~= nil then entry.raised_masts = state.raised_masts end
        if state.posture ~= nil then entry.posture = state.posture end
        if state.player_track_prob ~= nil then entry.player_track_prob = state.player_track_prob end
        if state.hull ~= nil and not entry.destroyed then entry.hull = state.hull end
    end
    if entry.destroyed then
        entry.hull = 0.0
        entry.speed_kts = 0.0
        entry.cavitation = 0.0
    end
end

-- Apply hull damage and enforce 0% speed when destroyed (accepts script self or registry id)
function M.damage(self_or_id, amount)
    local entry = M.get_entry(self_or_id)
    local is_obj = (self_or_id ~= nil and type(self_or_id) ~= "string")
    local cur_hull = (entry and entry.hull) or (is_obj and self_or_id.hull) or 100.0
    local new_hull = math.max(0.0, cur_hull - (amount or 0.0))
    local destroyed = (new_hull <= 0.0)
    if is_obj and self_or_id.obj_id then
        self_or_id.hull = new_hull
        if destroyed then self_or_id.destroyed = true end
    end
    if entry then
        entry.hull = new_hull
        if destroyed then
            entry.destroyed = true
            entry.speed_kts = 0.0
            entry.cavitation = 0.0
            entry.throttle = 0.0
        end
    end
    return destroyed, new_hull, entry
end

-- Push shared underwater shader uniforms to this object's own child #model components
function M.apply_underwater_uniforms(part_models, decal_models)
    local u = _G.underwater_uniforms
    if not u then return end
    local sr0, sr1, sr2 = _G.shadow_r0, _G.shadow_r1, _G.shadow_r2
    if part_models then
        for _, url in ipairs(part_models) do
            go.set(url, "time", u.time)
            go.set(url, "cam_pos", u.cam_pos)
            go.set(url, "depth_light", u.depth_light)
            go.set(url, "ping_wave", u.ping_wave)
            if sr0 then
                pcall(go.set, url, "shadow_r0", sr0)
                pcall(go.set, url, "shadow_r1", sr1)
                pcall(go.set, url, "shadow_r2", sr2)
            end
        end
    end
    if decal_models then
        for _, url in ipairs(decal_models) do
            go.set(url, "time", u.time)
            go.set(url, "cam_pos", u.cam_pos)
            go.set(url, "depth_light", u.depth_light)
        end
    end
end

-- Cleanly unregister when the GameObject is deleted (guard against deferred delete wiping a freshly respawned replacement)
function M.final(self)
    if self.obj_id then
        local entry = registry.get(self.obj_id)
        if entry and (entry.go_id == nil or entry.go_id == go.get_id()) then
            registry.unregister(self.obj_id)
        end
    end
end

return M
