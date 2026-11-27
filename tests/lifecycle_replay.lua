-- LuaJIT, from repository root. Run actual packaged loader + shared lifecycle;
-- only the game/MD/native ABI boundaries are stubbed. No game or socket starts.
local function check(value, message) assert(value, message) end
local function boot(root, loader, md, during_discovery)
    local events, scripts, raised, requests = {}, {}, {}, {}
    local native = {loaded = false, ready = false}
    local env = setmetatable({}, {__index = _G})
    env._G = env
    local function send(name, value)
        if events[name] then events[name](name, value) end
    end
    local api = {log = function() end}
    api.discover_extensions = function()
        native.loaded, native.ready = false, false
        if during_discovery then during_discovery(send) end
    end
    api.raise_event = function(name)
        raised[#raised + 1] = name
        if name == "on_game_loaded" then native.loaded, native.ready = true, false end
        if name == "on_universe_ready" then
            check(native.loaded, "readiness replay preceded first-pass replay")
            native.ready = true
        end
    end
    env.RegisterEvent = function(name, fn) events[name] = fn end
    env.UnregisterEvent = function(name) events[name] = nil end
    env.SetScript = function(name, fn) scripts[name] = fn end
    env.DebugError = function(message) error(message) end
    env.GetUISafeModeOption = function() return false end
    env.getElapsedTime = function() return md.clock end
    env.package = {config = "\\", loadlib = function() return function() return api end end}
    env.require = function(name)
        if name == "ffi" then return {cdef = function() end, C = {
            GetPlayerID = function() return md.player end,
            IsPlayerValid = function() return md.player ~= 0 end,
        }} end
        return require(name)
    end
    env.AddUITriggeredEvent = function(screen, control, token)
        check(screen == "X4Native" and control == "readiness_query", "query contract")
        requests[#requests + 1] = token
        if not md.drop then send("x4native.readiness_reply", token .. (md.ready and "|ready" or "|pending")) end
    end
    local function file(relative)
        local chunk = loadfile(root .. "/" .. relative)
        check(chunk, "missing actual source: " .. relative)
        setfenv(chunk, env)()
    end
    -- Optional only so the first failing case also exercises the pre-fix loader.
    local helper = io.open(root .. "/ui/x4n_lifecycle.lua", "r")
    if helper then helper:close(); file("ui/x4n_lifecycle.lua") end
    file(loader or "ui/x4native.lua")
    return {
        tick = function(n) for _ = 1, n or 1 do scripts.onUpdate() end end,
        send = send, native = native, requests = requests, raised = raised,
        count = function(name)
            local total = 0
            for _, event in ipairs(raised) do if event == name then total = total + 1 end end
            return total
        end,
    }
end

local variants = arg and arg[1] == "payload" and {{arg[2]}} or arg and arg[1] == "release" and {
    {"extensions/x4native"}, {"x4mp_linux/extensions/x4native"}, {"x4mp_windows/extensions/x4native"},
} or {{"extension"}, {"extension", "ui/x4native_linux.lua"}}
for _, variant in ipairs(variants) do
    local root, loader = variant[1], variant[2]
    local md = {clock = 100, player = 7, ready = true}
    -- Definitive event happened before Lua existed, so only MD remembers it.
    local first = boot(root, loader, md)
    first.tick(2)
    check(first.native.ready, "lost pre-bootstrap universe event was not replayed: " .. root)
    first.tick(120)
    first.send("x4native.universe_ready")
    first.tick()
    check(first.count("on_universe_ready") == 1, "duplicate readiness delivery")

    md.clock = 101
    local reload = boot(root, loader, md) -- new Lua + native consumers, same MD
    reload.tick(2)
    check(reload.native.ready and reload.count("on_game_loaded") == 1, "UI rediscovery replay")

    md.ready, md.drop = false, true
    local waiting = boot(root, loader, md)
    waiting.tick(180)
    check(waiting.native.loaded and not waiting.native.ready, "player ID/time bypassed second pass")
    check(#waiting.requests == 3, "unbounded or missing reply retries")
    local old = waiting.requests[#waiting.requests]
    waiting.send("x4native.universe_ready")
    waiting.tick()
    check(not waiting.native.ready, "raw notification bypassed MD query")
    -- MD invalidates saved state before signalling a new load; reject queued reply.
    waiting.send("x4native.game_loaded")
    waiting.send("x4native.readiness_reply", old .. "|ready")
    waiting.tick()
    check(not waiting.native.ready, "reply from prior load admitted client")
    local current = waiting.requests[#waiting.requests]
    check(current ~= old, "load failed to rotate query identity")
    waiting.send("x4native.readiness_reply", current .. "|pending")
    waiting.send("x4native.readiness_reply", current .. "|ready|extra")
    waiting.tick()
    check(not waiting.native.ready, "malformed/pending reply admitted client")
    md.ready, md.drop = true, false
    waiting.send("x4native.universe_ready")
    waiting.tick(2)
    check(waiting.native.ready, "real generation after load did not complete gate")
    waiting.send("x4native.readiness_reset")
    waiting.send("x4native.readiness_reply", current .. "|ready")
    md.ready = false
    waiting.tick()
    check(not waiting.native.ready, "saved proof survived authoritative MD reset")
    md.ready = true

    -- No player poll needed when the real MD reply is available. Notifications
    -- arriving during extension discovery are retained but not dispatched there.
    md.player = 0
    local during = boot(root, loader, md, function(send)
        send("x4native.game_loaded")
        send("x4native.universe_ready")
    end)
    check(not during.native.ready, "game mutation during extension discovery")
    during.tick(2)
    check(during.native.ready, "event during discovery was lost")
    during.send("x4native.readiness_reply", current .. "|ready")
    during.tick()
    check(during.count("on_universe_ready") == 1, "previous UI reply admitted twice")
    md.ready = false
    local starting = boot(root, loader, md)
    starting.send("x4native.readiness_reset")
    starting.tick(2)
    check(starting.count("on_game_loaded") == 0 and not starting.native.ready,
        "new-game reset invented first-pass completion")
    md.ready = true
    starting.send("x4native.universe_ready")
    starting.tick(2)
    check(starting.native.ready, "new-game generation did not release the gate")
    print("PASS: definitive MD replay, rediscovery, invalidation, retries and strict gating: " .. root .. "/" .. (loader or "ui/x4native.lua"))
end
