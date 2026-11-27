-- X4Native
-- Lua module loaded via ui.xml (v7.5+)
-- Note: Players must disable Protected UI Mode in Settings > Extensions.
--
-- Multi-stage lifecycle:
--   Stage 1 (game start):    DLL loads immediately, extensions register via x4native_init()
--   Stage 2a (save loaded):  MD cue fires raise_lua_event → Lua forwards "on_game_loaded"
--   Stage 2b (world ready):  MD cue fires raise_lua_event → Lua forwards "on_game_started"
--                             NOTE: event_game_started only fires for NEW GAME, not save loads
--   Stage 2c (universe gen):  MD cue fires raise_lua_event → Lua forwards "on_universe_ready"
--                             event_universe_generated fires for BOTH new game and save loads
--   Stage 3 (runtime):       MD signals game_saved; per-frame via SetScript("onUpdate")
--
-- DLL lifecycle (two-DLL architecture):
--   package.loadlib() loads x4native_64.dll (thin proxy, ~100 lines).
--   The proxy copies x4native_core.dll → x4native_core_live.dll and loads
--   the copy — so the on-disk core is never file-locked by Windows.
--   /reloadui destroys the Lua state, but the proxy stays loaded (file locked
--   = irrelevant, it rarely changes). The proxy detects if x4native_core.dll
--   is newer, unloads the old core, copies the new one, and reloads it.
--   Result: new native code running without restarting X4.
--
-- Event wiring:
--   MD → raise_lua_event("x4native.game_loaded")    → RegisterEvent → DLL raise_event("on_game_loaded")
--   MD → raise_lua_event("x4native.game_started")   → RegisterEvent → DLL raise_event("on_game_started")
--   MD → raise_lua_event("x4native.universe_ready")  → RegisterEvent → DLL raise_event("on_universe_ready")
--   MD → raise_lua_event("x4native.game_saved")     → RegisterEvent → DLL raise_event("on_game_save")
--   Per-frame → SetScript("onUpdate") → DLL raise_event("on_frame_update")
--   UI reload → Lua file re-executes, DLL receives on_ui_reload + fresh lua_State*

-- FFI: access to game C functions (IsPlayerValid, GetPlayerID, etc.)
local ffi = require("ffi")
local C = ffi.C
-- pcall to tolerate redefinition if another addon already declared these
pcall(ffi.cdef, [[
    typedef uint64_t UniverseID;
    bool IsPlayerValid(void);
    UniverseID GetPlayerID(void);
]])

local x4native_api = nil

-- ============================================================
-- Stage 1: Load the core DLL immediately at game start.
-- Extensions get x4native_init() here — they register events
-- but must NOT call game functions yet.
-- ============================================================
local function load_dll()
    if x4native_api then return true end

    -- Must be Windows with protected mode disabled
    if package == nil
       or package.config:sub(1,1) ~= "\\"
       or GetUISafeModeOption() ~= false then
        DebugError("X4Native: Requires Windows with Protected UI Mode disabled.")
        return false
    end

    local dll_path = ".\\extensions\\x4native\\native\\x4native_64.dll"
    local loader = package.loadlib(dll_path, "luaopen_x4native")
    if not loader then
        DebugError("X4Native: Failed to locate DLL at " .. dll_path)
        return false
    end

    local success, result = pcall(loader)
    if not success then
        DebugError("X4Native: DLL init failed: " .. tostring(result))
        return false
    end

    x4native_api = result

    -- Expose to other X4Native UI files (e.g. x4n_settings_menu.lua).
    -- Single well-known global; consumers should treat it as read-only.
    _G.__X4NATIVE_API = x4native_api

    return true
end

-- Load DLL right away (game start)
load_dll()

-- Listeners were registered by x4n_lifecycle.lua before the platform loader.
-- Discovery must precede ordered replay to freshly initialized consumers.
if x4native_api then
    if _G.__X4NATIVE_LIFECYCLE then
        _G.__X4NATIVE_LIFECYCLE.start(x4native_api)
    else
        DebugError("X4Native: missing lifecycle bridge; check matching ui.xml/package.")
    end
end
