-- X4Native
-- Lua module loaded via ui.xml (Linux port)
-- Note: Players must disable Protected UI Mode in Settings > Extensions.
--
-- Multi-stage lifecycle:
--   Stage 1 (game start):    shared object loads immediately, extensions register via x4native_init()
--   Stage 2a (save loaded):  MD cue fires raise_lua_event -> Lua forwards "on_game_loaded"
--   Stage 2b (world ready):  MD cue fires raise_lua_event -> Lua forwards "on_game_started"
--                             NOTE: event_game_started only fires for NEW GAME, not save loads
--   Stage 2c (universe gen):  MD cue fires raise_lua_event -> Lua forwards "on_universe_ready"
--                             event_universe_generated fires for BOTH new game and save loads
--   Stage 3 (runtime):       MD signals game_saved; per-frame via SetScript("onUpdate")
--
-- Shared-object lifecycle (two-.so architecture):
--   package.loadlib() loads libx4native_64.so (thin proxy).
--   The proxy copies x4native_core.so -> x4native_core_live.so and loads
--   the copy so the on-disk core is never file-locked.
--   /reloadui destroys the Lua state, but the proxy stays loaded. The proxy
--   detects if x4native_core.so is newer, unloads the old core, copies the
--   new one, and reloads it. Result: new native code without restarting X4.
--
-- Event wiring:
--   MD -> raise_lua_event("x4native.game_loaded")    -> RegisterEvent -> DLL raise_event("on_game_loaded")
--   MD -> raise_lua_event("x4native.game_started")   -> RegisterEvent -> DLL raise_event("on_game_started")
--   MD -> raise_lua_event("x4native.universe_ready")  -> RegisterEvent -> DLL raise_event("on_universe_ready")
--   MD -> raise_lua_event("x4native.game_saved")     -> RegisterEvent -> DLL raise_event("on_game_save")
--   Per-frame -> SetScript("onUpdate") -> DLL raise_event("on_frame_update")
--   UI reload -> Lua file re-executes, DLL receives on_ui_reload + fresh lua_State*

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
-- X4's embedded LuaJIT strips the `package` global, which breaks
-- package.loadlib() below. Recover it so the native .so can load.
-- (require("ffi") already works, so require("package") is safe.)
-- ============================================================
if not package then
    local ok, pkg = pcall(require, "package")
    if ok and type(pkg) == "table" and type(pkg.loadlib) == "function" then
        package = pkg
    else
        -- Last-resort: build a minimal package table with an ffi-based loadlib.
        local ffi = require("ffi")
        ffi.cdef [[ void* dlopen(const char* filename, int flags); void* dlsym(void* handle, const char* symbol); ]]
        package = {
            loadlib = function(path, sym)
                local h = ffi.C.dlopen(path, 1) -- RTLD_LAZY
                if h == nil then return nil, "dlopen failed: " .. tostring(path) end
                local fp = ffi.C.dlsym(h, sym)
                if fp == nil then return nil, "dlsym failed: " .. tostring(sym) end
                -- Return a closure that, when called by Lua, invokes the C
                -- function with the current lua_State (Lua VM supplies it).
                return function(...) return fp(...) end
            end
        }
    end
end

-- ============================================================
-- Stage 1: Load the core shared object immediately at game start.
-- Extensions get x4native_init() here -- they register events
-- but must NOT call game functions yet.
-- ============================================================
local function load_so()
    if x4native_api then return true end

    -- Linux: forward slashes, no protected-mode restriction needed.
    local so_path = "./extensions/x4native/native/libx4native_64.so"
    local loader = package.loadlib(so_path, "luaopen_x4native")
    if not loader then
        DebugError("X4Native: Failed to locate shared object at " .. so_path)
        return false
    end

    local success, result = pcall(loader)
    if not success then
        DebugError("X4Native: shared object init failed: " .. tostring(result))
        return false
    end

    x4native_api = result

    -- Expose to other X4Native UI files (e.g. x4n_settings_menu.lua).
    -- Single well-known global; consumers should treat it as read-only.
    _G.__X4NATIVE_API = x4native_api

    return true
end

-- Load shared object right away (game start)
load_so()

-- Listeners were registered by x4n_lifecycle.lua before the platform loader.
-- Discovery must precede ordered replay to freshly initialized consumers.
if x4native_api then
    if _G.__X4NATIVE_LIFECYCLE then
        _G.__X4NATIVE_LIFECYCLE.start(x4native_api)
    else
        DebugError("X4Native: missing lifecycle bridge; check matching ui.xml/package.")
    end
end
