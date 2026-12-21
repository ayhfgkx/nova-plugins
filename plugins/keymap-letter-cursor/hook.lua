-- 导航桥是宿主扩展；原版 1.0.6 缺少它时保持无副作用。
local MODIFIERS = { ctrl = 4, alt = 8 }
local PRIORITIES = { left = true, uncertain = true }

-- 返回 (生效配置, 导航桥是否完整)：设置无效时配置为 nil，两个回调各自按需处理。
local function config()
    local s = nova.settings or {}
    local modifier, mode, scope = s.modifier or "ctrl", s.mode or "before", s.scope or "matched"
    local priority = s.priority or "left"
    local ok = type(nova.navigation) == "function" and type(nova.move_cursor) == "function"
        and type(nova.capture_keys) == "function"
    if not (ok and MODIFIERS[modifier] and (mode == "any" or mode == "before" or mode == "after")
        and (scope == "matched" or scope == "all") and PRIORITIES[priority]) then return nil, ok end
    return { modifier = MODIFIERS[modifier], mode = mode, scope = scope, priority = priority,
        hook = s.hook == "on" }, ok
end

-- 逐个交回可定位字母、原始位置与所在片段：任意字母模式遍历原始输入，其余模式只看片段首字母。
local function each(info, mode, visit)
    local function segment_at(position)
        for _, segment in ipairs(info.segments) do
            if segment.from <= position and position < segment.to then return segment end
        end
    end
    local function emit(index, position, segment)
        local letter = info.raw:sub(index + 1, index + 1):lower()
        if letter:match("^[a-z]$") then visit(letter, position, segment) end
    end
    if mode == "any" then
        for index = 1, #info.raw do emit(index - 1, index, segment_at(index - 1)) end
    else
        for _, segment in ipairs(info.segments) do
            emit(segment.from, mode == "before" and segment.from or segment.to, segment)
        end
    end
end



-- 数字越小越先跳：解码器拿不准 > 词频较低 > 词频比例低；无标记时按从左到右。
local function rank(segment)
    if not segment then return 3, 101 end
    if segment.uncertain then return 1, segment.ratio or 0 end
    if segment.low then return 2, segment.ratio or 0 end
    return 3, segment.ratio or 100
end

return {
    on_filter = function(_, ctx)
        local options, ok = config()
        if not ok then return nil end
        local info = options and nova.navigation(ctx)
        if not info then nova.capture_keys(ctx, nil) return nil end
        local mask, seen = 0, {}
        each(info, options.mode, function(letter)
            if not seen[letter] then seen[letter] = true
                mask = mask + 2 ^ (letter:byte() - 97) end
        end)
        nova.capture_keys(ctx, { modifier = options.modifier,
            scope = options.scope == "all" and 1 or 0, mask = mask, hook = options.hook })
        return nil
    end,

    on_key = function(key, ctx)
        local options = config()
        if not options then return nil end
        local code = key.keycode
        if type(code) ~= "number" or code < 97 or code > 122 or key:release()
            or key.modifier ~= options.modifier or key:shift()
            or (type(key.super) == "function" and key:super()) then return nil end
        local info = nova.navigation(ctx)
        if not info then return nil end
        local letter = string.char(code)
        if options.priority == "uncertain" then
            local list = {}
            each(info, options.mode, function(found, position, segment)
                if found ~= letter then return end
                local cls, ratio = rank(segment)
                list[#list + 1] = { position = position, cls = cls, ratio = ratio }
            end)
            if #list == 0 then return options.scope == "all" or 0 end
            table.sort(list, function(a, b)
                if a.cls ~= b.cls then return a.cls < b.cls end
                if a.ratio ~= b.ratio then return a.ratio < b.ratio end
                return a.position < b.position
            end)
            local pick = list[1]
            if info.focused then
                for index, item in ipairs(list) do
                    if item.position == info.cursor then pick = list[index % #list + 1] break end
                end
            end
            return nova.move_cursor(ctx, pick.position, options.mode == "before") and true or 0
        end
        local first, next_target = nil, nil
        each(info, options.mode, function(found, position)
            if found ~= letter then return end
            if not first or position < first then first = position end
            if info.focused and position > info.cursor
                and (not next_target or position < next_target) then next_target = position end
        end)
        local position = next_target or first
        if position then return nova.move_cursor(ctx, position, options.mode == "before") and true or 0 end
        return options.scope == "all" or 0
    end,
}
