-- From the repository root: lua tests/pairsym.lua
-- Regression: mapped letters are not commands until the leader has been pressed.
local file = arg[1] or "plugins/pairsym/hook.lua"
local info, blocks, settings, added
nova = {
    layout = function() return info end,
    get_setting = function(k, fallback)
        if settings[k] == nil then return fallback end
        return settings[k]
    end,
    request_idle = function() return true end,
    tree = {
        blocks = function() return blocks end,
        add_alts = function() added = true; return true end,
    },
}
local function key(hook, ctx, code)
    return hook.on_key({keycode=code}, ctx)
end
local function reset()
    info, settings, added = {input="ni"}, {}, false
    blocks = {{index=1, from=0, to=2, text="你"}}
    return dofile(file), {input=info.input}
end
for _, flag in ipairs({"aux", "typo", "focused", "is_table", "cursor", "upper", "grave"}) do
    for _, pending in ipairs({false,true}) do
        local hook, ctx = reset()
        if pending then assert(key(hook, ctx, 92)) end
        if flag == "is_table" then info.is_table = true
        elseif flag == "cursor" then info.focused = true
        elseif flag == "upper" then ctx.input = "niA"; info.input = ctx.input
        elseif flag == "grave" then ctx.input = "ni" .. string.char(96); info.input = ctx.input
        else blocks[1][flag] = true end
        local cands = {"你"}
        assert(hook.on_filter(cands,ctx) == cands and cands[1] == "你")
        for ch in ("sdjklqweb "):gmatch(".") do
            assert(not key(hook, ctx, ch:byte()), flag .. " swallowed " .. ch)
        end
        for _, code in ipairs({92, 0xff08, 0xff0d}) do assert(not key(hook, ctx, code)) end
        assert(not added)
    end
end
local hook, ctx = reset()
settings.writing_enabled = false
assert(not key(hook, ctx, 92))
settings.markdown_enabled = true
assert(key(hook, ctx, 92) and key(hook, ctx, string.byte("a")))
print("PASS pairsym native keys and guards")
