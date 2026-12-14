-- mode-switch -- 简繁转换与模式快捷键（全角 / 中英 / 标点）
-- 需要 Nova 1.0.7+（capabilities: toggle_mode, transform_text）。
--
-- 设计要点：
--   1. 简繁转换复用 librime 内置 C++ OpenCC（s2t/s2tw/s2twp/s2hk），零大词表、零卡顿；
--      仅对输出文字做纯显示映射，不改 ctx.input、不改词块边界与排序。
--   2. 快捷键（简繁 / 全角 / 标点 / 中英）全部可在插件设置页开关或更换；
--      全角切换默认禁用，避免误触导致全角英文。

local CONFIG_MAP = {
    s2t = "s2t.json",
    s2tw = "s2tw.json",
    s2twp = "s2twp.json",
    s2hk = "s2hk.json",
}

-- 支持的快捷键规格：{ ctrl, alt, shift, codes = { keycode, ... } }
-- 兼容 Shift 按下时 Rime 传入大写字母或 Shift 符号键码（如 Ctrl+Shift+3 -> '3' 或 '#'）。
local HOTKEYS = {
    ["ctrl+shift+f"] = { ctrl = true, alt = false, shift = true, codes = { [0x46] = true, [0x66] = true } },
    ["ctrl+shift+2"] = { ctrl = true, alt = false, shift = true, codes = { [0x32] = true, [0x40] = true } },
    ["ctrl+shift+3"] = { ctrl = true, alt = false, shift = true, codes = { [0x33] = true, [0x23] = true } },
    ["ctrl+shift+4"] = { ctrl = true, alt = false, shift = true, codes = { [0x34] = true, [0x24] = true } },
    ["ctrl+shift+5"] = { ctrl = true, alt = false, shift = true, codes = { [0x35] = true, [0x25] = true } },
    ["alt+shift+t"]  = { ctrl = false, alt = true, shift = true, codes = { [0x54] = true, [0x74] = true } },
    ["shift+space"]  = { ctrl = false, alt = false, shift = true, codes = { [0x20] = true } },
    ["ctrl+comma"]   = { ctrl = true, alt = false, shift = false, codes = { [0x2c] = true } },
    ["ctrl+period"]  = { ctrl = true, alt = false, shift = false, codes = { [0x2e] = true } },
}

local function match_hotkey(key, spec_name)
    if not spec_name or spec_name == "" or spec_name == "off" then return false end
    local spec = HOTKEYS[spec_name]
    if not spec then return false end
    if (key.release and key:release()) or (key.super and key:super()) then return false end
    local ctrl = (key.ctrl and key:ctrl()) and true or false
    local alt = (key.alt and key:alt()) and true or false
    local shift = (key.shift and key:shift()) and true or false
    if ctrl ~= spec.ctrl or alt ~= spec.alt or shift ~= spec.shift then return false end
    return spec.codes[key.keycode] == true
end

local function current_trad_mode()
    local setting_mode = nova.get_setting("trad_mode", "off")
    if setting_mode ~= "off" and not CONFIG_MAP[setting_mode] then
        setting_mode = "off"
    end
    local last_setting = nova.storage.get("last_setting_trad_mode")
    if last_setting ~= setting_mode then
        -- 用户在设置页更改了简繁模式：立即以设置页为准并同步持久态。
        nova.storage.set("last_setting_trad_mode", setting_mode)
        nova.storage.set("runtime_trad_mode", setting_mode)
        return setting_mode
    end
    local runtime = nova.storage.get("runtime_trad_mode")
    if runtime == "off" or CONFIG_MAP[runtime] then
        return runtime
    end
    return setting_mode
end

local function toggle_trad_mode()
    local cur = current_trad_mode()
    local next_mode
    if cur ~= "off" then
        next_mode = "off"
    else
        local variant = nova.get_setting("trad_variant", "s2t")
        next_mode = CONFIG_MAP[variant] and variant or "s2t"
    end
    nova.storage.set("runtime_trad_mode", next_mode)
    return next_mode
end

local function has_non_ascii(s)
    return type(s) == "string" and s:find("[\128-\255]") ~= nil
end

return {
    on_key = function(key, ctx)
        if not key or (key.release and key:release()) then return nil end

        if match_hotkey(key, nova.get_setting("trad_key", "ctrl+shift+f")) then
            toggle_trad_mode()
            nova.refresh(ctx)
            return true
        end

        if match_hotkey(key, nova.get_setting("full_shape_key", "off")) then
            nova.set_option(ctx, "full_shape", not ctx:get_option("full_shape"))
            nova.refresh(ctx)
            return true
        end

        if match_hotkey(key, nova.get_setting("punct_key", "ctrl+period")) then
            nova.set_option(ctx, "ascii_punct", not ctx:get_option("ascii_punct"))
            nova.refresh(ctx)
            return true
        end

        if match_hotkey(key, nova.get_setting("ascii_key", "off")) then
            nova.set_option(ctx, "ascii_mode", not ctx:get_option("ascii_mode"))
            return true
        end

        return nil
    end,

    on_filter = function(cands, ctx)
        local mode = current_trad_mode()
        local cfg = CONFIG_MAP[mode]
        if not cfg then return nil end
        if ctx:get_option("ascii_mode") then return nil end

        local function convert(text)
            if not has_non_ascii(text) then return text end
            return nova.opencc(cfg, text)
        end

        nova.tree.map_text(ctx, convert)

        if not cands or #cands == 0 then return nil end
        local changed = false
        local out = {}
        for i = 1, #cands do
            local c = cands[i]
            if c.type ~= "english" and has_non_ascii(c.text) then
                local mapped = convert(c.text)
                if mapped ~= c.text then
                    changed = true
                    out[i] = {
                        text = mapped,
                        comment = c.comment,
                        type = c.type,
                        start = c.start,
                        _end = c._end,
                        preedit = c.preedit,
                    }
                else
                    out[i] = c
                end
            else
                out[i] = c
            end
        end
        if not changed then return nil end
        return out
    end,
}
