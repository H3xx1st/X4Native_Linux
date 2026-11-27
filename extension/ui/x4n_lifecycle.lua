-- Shared Windows/Linux lifecycle bridge. Loaded before the platform loader so
-- MD notifications arriving during native discovery cannot be lost.
-- Only the MD query reply proves second-pass readiness; player polling remains
-- a first-pass compatibility signal. Consume readiness on the UI update path.
local ffi = require("ffi")
local api, attached = nil, false
local pending_loaded, loaded, ready = false, false, false
local reply, token = nil, nil
local serial, frames = 0, 0
local autoreload_frames, autoreload_pending = 0, false
local instance = tostring({}):gsub("[^%w]", "") .. "_" .. tostring(getElapsedTime())

local function invalidate()
    serial = serial + 1
    token = instance .. "_" .. tostring(serial)
    reply, ready, frames = nil, false, 0
end
invalidate()

RegisterEvent("x4native.game_loaded", function()
    -- The separate root MD listener clears restored readiness for this load.
    -- Rotate the token immediately so queued replies from the old load fail.
    invalidate()
    pending_loaded = true
end)
RegisterEvent("x4native.readiness_reset", function()
    invalidate()
    -- ResetOnStart is not first-pass proof. Wait for the real loaded signal,
    -- compatibility player poll, or ordered replay after generation completes.
    pending_loaded, loaded = false, false
end)
RegisterEvent("x4native.universe_ready", function()
    -- The notification can be dropped during UI destruction. Query the latch
    -- instead of treating delivery of this one-shot notification as mandatory.
    frames = 0
end)
RegisterEvent("x4native.readiness_reply", function(_, value)
    if type(value) == "string" and value == token .. "|ready" then
        reply = value
    end
end)

local function forward(name, native)
    RegisterEvent(name, function(_, value)
        if attached then api.raise_event(native, value ~= nil and tostring(value) or nil) end
    end)
end
forward("x4native.game_started", "on_game_started")
forward("x4native.game_saved", "on_game_save")
forward("x4native_event_test.ping", "on_event_test_pong")

local function fire_loaded()
    if loaded then return end
    loaded = true
    api.raise_event("on_game_loaded")
end

local function update()
    if not attached then return end
    if pending_loaded then
        pending_loaded, loaded = false, false
        fire_loaded()
    end
    if not loaded then
        local ok, id = pcall(ffi.C.GetPlayerID)
        if ok and id and tonumber(id) ~= 0 then fire_loaded() end
    end
    if not ready then
        -- Re-query after a lost reply, with the same current token. This is
        -- transport retry only: elapsed time/frame count can never imply ready.
        if frames == 0 and type(AddUITriggeredEvent) == "function" then
            AddUITriggeredEvent("X4Native", "readiness_query", token)
        end
        frames = (frames + 1) % 60
        if reply == token .. "|ready" then
            ready, reply = true, nil
            fire_loaded() -- ordered replay for newly discovered consumers
            api.log(1, "on_universe_ready replayed from confirmed MD state")
            api.raise_event("on_universe_ready")
        end
    end
    api.raise_event("on_frame_update")
    if api.should_autoreload and not autoreload_pending then
        autoreload_frames = autoreload_frames + 1
        if autoreload_frames >= 60 then
            autoreload_frames = 0
            if api.should_autoreload() then
                autoreload_pending = true
                ScheduleReloadUI()
            end
        end
    end
end

_G.__X4NATIVE_LIFECYCLE = {
    start = function(native)
        if not native or attached then return end
        api = native
        -- Listeners already exist, while attached stays false until every
        -- consumer has been reinitialized. MD callbacks only capture state.
        api.discover_extensions()
        attached = true
        api.raise_event("on_ui_reload")
        SetScript("onUpdate", update)
    end,
}
