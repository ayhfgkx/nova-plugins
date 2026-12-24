local function manual_settings()
    if type(nova.read_file) ~= "function" then return {} end
    local raw = nova.read_file("aux-code-hint.ini")
    if type(raw) ~= "string" then return {} end
    local out = {}
    for line in raw:gsub("\r", ""):gmatch("[^\n]+") do
        line = line:gsub("^%s+", "")
        if line ~= "" and not line:match("^[#;]") and not line:match("^%[.*%]$") then
            local key, value = line:match("^([^=]+)=(.*)$")
            if key then out[key:gsub("%s+$", "")] = value end
        end
    end
    return out
end

return {
    on_filter = function(cands, ctx)
        local s = nova.settings or {}
        if type(nova.annotate_tree) ~= "function" then return nil end
        local formats = {
            plain = "[{pairs}]",
            dot = "[{pairs}]",
            split = "[{code}] {parts}",
            square = "【{pairs}】",
        }
        local pair_seps = { plain = "", dot = "·", split = "", square = "" }
        local style = s.style or "plain"
        local format = formats[style] or "[{pairs}]"
        local pair_sep = pair_seps[style] or ""
        local group_sep = " "
        if style == "manual" then
            local manual = manual_settings()
            format = manual.format or "[{pairs}]"
            pair_sep = manual.pair_sep or ""
            group_sep = (manual.group_sep or " "):gsub("{space}", " ")
        end
        nova.annotate_tree(ctx, s.show ~= "off", tonumber(s.aux_size) or 12, s.aux_color or "dim",
            format, pair_sep, group_sep, s.code_count == "two" and 2 or 1)
        return nil
    end,
}
