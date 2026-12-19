-- 导航桥是宿主扩展；原版 1.0.6 缺少它时保持无副作用。
local MODIFIERS = { ctrl = 4, alt = 8 }

-- 返回 (生效配置, 导航桥是否完整)：设置无效时配置为 nil，两个回调各自按需处理。
local function config()
    local s = nova.settings or {}
    local modifier, mode, scope = s.modifier or "ctrl", s.mode or "before", s.scope or "matched"
    local ok = type(nova.navigation) == "function" and type(nova.move_cursor) == "function"
        and type(nova.capture_keys) == "function"
    if not (ok and MODIFIERS[modifier] and (mode == "any" or mode == "before" or mode == "after")
        and (scope == "matched" or scope == "all")) then return nil, ok end
    return { modifier = MODIFIERS[modifier], mode = mode, scope = scope, hook = s.hook == "on" }, ok
end

-- 逐个交回可定位字母与原始位置：任意字母模式遍历原始输入，其余模式只看片段首字母。
local function each(info, mode, visit)
    local function emit(index, position)
        local letter = info.raw:sub(index + 1, index + 1):lower()
        if letter:match("^[a-z]$") then visit(letter, position) end
    end
    if mode == "any" then for index = 1, #info.raw do emit(index - 1, index) end
    else for _, segment in ipairs(info.segments) do
        emit(segment.from, mode == "before" and segment.from or segment.to) end
    end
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
        local letter, first, next_target = string.char(code), nil, nil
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
