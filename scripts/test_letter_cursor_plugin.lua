-- Run from repository root: lua scripts/test_letter_cursor_plugin.lua
local source = (arg and arg[0] or "scripts/test_letter_cursor_plugin.lua"):gsub("\\", "/")
local root = source:match("^(.*)scripts/[^/]+$") or ""
local hook_path = root .. "plugins/keymap-letter-cursor/hook.lua"
local checks = 0
local function eq(actual, expected, label)
    checks = checks + 1
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function key(letter, modifier, flags)
    flags = flags or {}
    return { keycode = type(letter) == "number" and letter or letter:byte(), modifier = modifier or 4,
        release = function() return flags.release == true end,
        shift = function() return flags.shift == true end,
        super = function() return flags.super == true end }
end
local function context(raw, segments)
    return { nav = { raw = raw, cursor = #raw, focused = false, segments = segments or {} },
        ascii = false, composing = true,
        get_option = function(self) return self.ascii end,
        is_composing = function(self) return self.composing end }
end
local function fixture(settings)
    local moves, captures, logs = {}, {}, {}
    local api = {
        settings = settings or {mode = "any"},
        navigation = function(ctx) return ctx.nav end,
        move_cursor = function(ctx, position, before)
            moves[#moves + 1] = { ctx = ctx, position = position, before = before }
            if ctx.fail_move then return false end
            ctx.nav.cursor, ctx.nav.focused = position, true
            return true
        end,
        capture_keys = function(ctx, options)
            captures[#captures + 1] = { ctx = ctx, options = options }
        end,
        trace = function(event, fields)
            assert(event:match("^[a-z_]+$"), "safe trace event")
            for name, value in pairs(fields) do
                assert(name ~= "raw" and name ~= "input" and name ~= "text", "no text in trace")
                if name == "scope" then assert(type(value) == "number", "numeric trace scope") end
                assert(type(value) == "string" or type(value) == "number" or type(value) == "boolean", "scalar trace")
            end
            logs[#logs + 1] = { event = event, fields = fields }
        end,
    }
    local env = setmetatable({ nova = api }, { __index = _G })
    local plugin = assert(loadfile(hook_path, "t", env))()
    return plugin, api, moves, captures, logs
end

-- All three modes use raw positions; before/after both match segment initials.
local segments = { {from = 0, to = 2}, {from = 2, to = 4}, {from = 4, to = 7} }
for _, case in ipairs({ {mode = "any", position = 5}, {mode = "before", position = 4}, {mode = "after", position = 7} }) do
    local plugin, _, moves, captures = fixture({mode = case.mode})
    local ctx = context("nihcabc", segments)
    local candidate = {text = "unchanged"}
    local cands = {candidate}
    eq(plugin.on_filter(cands, ctx), nil, case.mode .. " filter return")
    eq(cands[1], candidate, "candidate identity")
    eq(#moves, 0, "filter cannot move")
    eq(captures[1].options.modifier, 4, "default ctrl")
    eq(captures[1].options.scope, 0, "default matched")
    eq(captures[1].options.hook, false, "default hook")
    eq(captures[1].options.elevated, nil, "elevated is never requested")
    eq(plugin.on_key(key("a"), ctx), true, case.mode .. " handled")
    eq(moves[1].position, case.position, case.mode .. " raw target")
    eq(moves[1].before, case.mode == "before", case.mode .. " affinity")
    if case.mode ~= "any" then
        eq(plugin.on_key(key("b"), ctx), 0, "noninitial b rejected to app")
        eq(plugin.on_key(key("c"), ctx), 0, "noninitial c rejected to app")
        eq(captures[1].options.mask, 2^13 + 2^7 + 1, "initial-only mask")
    end
end

local defaults, _, default_moves = fixture({})
eq(defaults.on_key(key("a"), context("nihcabc", segments)), true, "default mode handled")
eq(default_moves[1].position, 4, "default mode is before")
eq(default_moves[1].before, true, "default before affinity")

-- No focus starts left, then moves right and wraps, including raw position zero.
for _, case in ipairs({ {mode = "any", positions = {1, 3, 5, 1}},
    {mode = "before", positions = {0, 2, 4, 0}}, {mode = "after", positions = {2, 4, 6, 2}} }) do
    local plugin, _, moves = fixture({mode = case.mode})
    local ctx = context("ababab", { {from = 0,to = 2}, {from = 2,to = 4}, {from = 4,to = 6} })
    for index, position in ipairs(case.positions) do
        eq(plugin.on_key(key("a"), ctx), true, "cycle handled")
        eq(moves[index].position, position, case.mode .. " cycle")
    end
end

local plugin, api, moves, captures, logs = fixture()
local ctx = context("aba")
eq(plugin.on_key(key("z"), ctx), 0, "matched miss returns zero")
api.settings.scope = "all"
eq(plugin.on_key(key("z"), ctx), true, "all miss swallowed")
plugin.on_filter({}, ctx)
eq(captures[#captures].options.scope, 1, "all scope snapshot")
for _, event in ipairs({key("a",0), key("a",8), key("a",12), key("a",5,{shift=true}),
    key("a",4,{shift=true}), key("a",4,{super=true}), key("a",68), key("A"), key(0xff51)}) do
    eq(plugin.on_key(event,ctx),nil,"unrelated key falls through")
end
eq(#moves,0,"unrelated keys do not move")
eq(plugin.on_key(key("a",1073741828,{release=true}),ctx),nil,"release falls through")
eq(logs[#logs].event,"key_release","release trace")
eq(#moves,0,"release does not move")
ctx.fail_move = true
eq(plugin.on_key(key("a"),ctx),0,"move failure goes to app")
eq(logs[#logs].event,"navigation_requested","move trace")
eq(logs[#logs].fields.moved,false,"failed move trace")
ctx.fail_move = false
api.settings = {modifier="alt",mode="any",hook="off"}
plugin.on_filter({},ctx)
eq(captures[#captures].options.hook,false,"hook stays off")
eq(captures[#captures].options.elevated,false,"elevated stays off")
api.settings = {modifier="alt",mode="any",hook="normal"}
eq(plugin.on_key(key("a",8),ctx),true,"alt handled")
plugin.on_filter({},ctx)
eq(captures[#captures].options.modifier,8,"alt capture")
eq(captures[#captures].options.hook,true,"hook opt in")
eq(captures[#captures].options.elevated,false,"normal keeps elevated off")
api.settings = {modifier="alt",mode="any",hook="elevated"}
plugin.on_filter({},ctx)
eq(captures[#captures].options.hook,true,"elevated implies the hook")
eq(captures[#captures].options.elevated,true,"elevated opt in")
api.settings = {modifier="alt",mode="any",hook="normal"}
api.trace = nil
eq(plugin.on_key(key("a",8),ctx),true,"optional trace absent")

-- Invalid/off configuration disables snapshots and keys, without cached settings.
for _, settings in ipairs({{modifier="off"},{modifier="ctrl_alt"},{mode="invalid"},{scope="invalid"}}) do
    api.settings = settings
    eq(plugin.on_key(key("a"),ctx),nil,"disabled/invalid setting")
    plugin.on_filter({},ctx)
    eq(captures[#captures].options,nil,"disabled capture cleared")
end
api.settings = {mode="any"}
for _, state in ipairs({"ascii", "not_composing", "empty", "missing_navigation"}) do
    local other = context("a")
    if state == "ascii" then other.ascii = true end
    if state == "not_composing" then other.composing = false end
    if state == "empty" then other.nav.raw = "" end
    if state == "missing_navigation" then other.nav = nil end
    eq(plugin.on_key(key("a"),other),nil,state .. " no side effects")
    plugin.on_filter({},other)
    eq(captures[#captures].options,nil,state .. " capture cleared")
end

-- One plugin object can serve different contexts with no cross-session cursor/cache.
local first, second = context("aba"), context("ba")
eq(plugin.on_key(key("a"),first),true,"session one")
eq(moves[#moves].position,1,"session one first a")
eq(plugin.on_key(key("a"),second),true,"session two")
eq(moves[#moves].position,2,"session two own raw")
eq(plugin.on_key(key("a"),first),true,"session one resumes")
eq(moves[#moves].position,3,"session one own cursor")

-- Missing any bridge API must not call even the remaining side-effect APIs.
for _, missing in ipairs({"navigation","move_cursor","capture_keys"}) do
    local old_plugin, old_api, old_moves, old_captures = fixture()
    old_api[missing] = nil
    eq(old_plugin.on_filter({},ctx),nil,"old host filter")
    eq(old_plugin.on_key(key("a"),ctx),nil,"old host key")
    eq(#old_moves,0,"old host no moves")
    eq(#old_captures,0,"old host no capture side effect")
end

-- Mask is deduplicated and remains a 26-bit set even for uppercase raw/aux letters.
local masks, _, _, publications = fixture()
masks.on_filter({},context("aAzza'"))
eq(publications[1].options.mask,1+2^25,"deduplicated 26-bit mask")
print("letter cursor plugin: " .. checks .. " assertions passed")
