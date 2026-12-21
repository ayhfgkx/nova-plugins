-- pairsym 0.9.6.15（测试版）：反斜杠 leader、偷懒/显式范围与嵌套树内备选；
--
-- 边界：只挂 nova.tree.add_alts；不改 ctx.input，不拦截 Space/Enter，
-- 不主动 commit_text/clear_composition。Option 与 / 完全交还原生通道。
--
-- `\X` 先尝试包裹当前末块，同时登记潜在显式起点；裸 `\` 由短暂 leader
-- 立即预演裸闭合候选；下一映射键改为新命令，其他键确认闭合后交还原生路径。

local KEY_BACKSLASH = 0x5c
local KEY_ESCAPE = 0xff1b
local KEY_BACKSPACE = 0xff08
local MAX_ITEMS = 16
local REFRESH_IDLE_MS = 50

local SYMBOLS = {
    [0x73] = { left = "“", right = "”", layer = "writing", name = "中文双引号" }, -- s
    [0x64] = { left = "‘", right = "’", layer = "writing", name = "中文单引号" }, -- d
    [0x6a] = { left = "<", right = ">", layer = "writing", name = "ASCII尖括号" }, -- j
    [0x6b] = { left = "《", right = "》", layer = "writing", name = "书名号外层" }, -- k
    [0x6c] = { left = "〈", right = "〉", layer = "writing", name = "书名号内层" }, -- l
    [0x71] = { left = "(", right = ")", layer = "writing", name = "半角圆括号" }, -- q
    [0x77] = { left = "（", right = "）", layer = "writing", name = "中文圆括号" }, -- w
    [0x65] = { left = "〔", right = "〕", layer = "writing", name = "六角括号" }, -- e
    [0x62] = { left = "【", right = "】", layer = "writing", name = "方头括号" }, -- b
    [0x61] = { left = "**", right = "**", layer = "markdown", name = "Markdown粗体" }, -- a
    [0x74] = { left = "~~", right = "~~", layer = "markdown", name = "Markdown删除线" }, -- t
    [0x76] = { left = "［", right = "］", layer = "writing", setting = "opt_v", name = "中文方括号" }, -- v
    [0x67] = { left = "「", right = "」", layer = "writing", setting = "opt_g", name = "直角单引号" }, -- g
    [0x68] = { left = "『", right = "』", layer = "writing", setting = "opt_h", name = "直角双引号" }, -- h
    [0x3b] = { left = "\"", right = "\"", layer = "writing", setting = "opt_ascii_double", name = "ASCII直双引号" }, -- ;
    [0x27] = { left = "'", right = "'", layer = "writing", setting = "opt_ascii_single", name = "ASCII直单引号" }, -- '
}

-- entries 只装尚未解决的命令；ranges 装已产生左右符号的范围。
-- entry.id 与最终 range.id 相同，parent_id 表达范围树，避免同跨度闭合顺序歧义。
local entries = {}
local ranges = {}
local history = {}
local next_id = 0
local leader_pending = false
local snapshot = { input = nil, info = nil, blocks = {} }
local stale_focus_refresh_requested = false
local stale_focus_refresh_input = nil

local function clone(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = clone(v) end
    return out
end

local function save_history(position, input)
    history[#history + 1] = {
        entries = clone(entries), ranges = clone(ranges), next_id = next_id,
        pos = position, input = input,
    }
    if #history > 24 then table.remove(history, 1) end
end

local function clear_plugin_state()
    entries = {}
    ranges = {}
    history = {}
    leader_pending = false
    stale_focus_refresh_requested = false
    stale_focus_refresh_input = nil
end

local function reset_all()
    clear_plugin_state()
    snapshot = { input = nil, info = nil, blocks = {} }
end

local function undo_plugin_action(position, input)
    -- 组合键相当于位于 pos 的虚拟字符；后面还有普通输入时必须交还 Nova。
    -- 文本指纹防止删改后凑巧回到同一长度时恢复旧范围。
    local last = history[#history]
    if not last or last.pos ~= position or last.input ~= input then return false end
    if snapshot.input ~= input then return false end
    history[#history] = nil
    entries = clone(last.entries)
    ranges = clone(last.ranges)
    next_id = last.next_id
    return true
end

local function request_refresh(ctx, delay)
    -- 返回宿主是否真正接受本次 idle 请求；宿主幂等门拒绝时调用方不得当作已请求。
    local ok, accepted = pcall(function() return nova.request_idle(ctx, delay or REFRESH_IDLE_MS) end)
    return ok and accepted == true
end

local function ascii_mode(ctx)
    local ok, value = pcall(function()
        return ctx and ctx.get_option and ctx:get_option("ascii_mode") or false
    end)
    return ok and value or false
end

local function safe_layout(ctx)
    local ok, value = pcall(function() return nova.layout(ctx) end)
    return ok and value or nil
end

-- 宿主 nova_hooks.lua 把 nova_cursor（非空=有焦点）和其字节偏移暴露为
-- layout.focused / layout.cursor（缺省 #input）；只有无焦点且光标在末尾时，
-- Backspace 才按输入末尾的位置模型处理，否则交还宿主原生删字。
local function caret_at_tail(ctx, input_len)
    local info = safe_layout(ctx)
    if type(info) ~= "table" then return true end
    if info.focused then return false end
    local cursor = tonumber(info.cursor)
    if cursor ~= nil and cursor ~= input_len then return false end
    return true
end

local function safe_blocks(ctx)
    local ok, value = pcall(function() return nova.tree.blocks(ctx) end)
    if ok and type(value) == "table" then return value end
    return {}
end

local function has_stale_block_focus(info, blocks)
    if type(info) ~= "table" or info.is_table or info.focused then return false end
    local input = info.input or ""
    if input:gsub("V", ""):find("%u") then return false end
    if input:find("`", 1, true) then return false end
    local found = false
    for _, block in ipairs(blocks or {}) do
        if block.aux or block.typo then return false end
        if block.focused then found = true end
    end
    return found
end

local function blocked(info, blocks)
    if type(info) ~= "table" then return true end
    if info.is_table or info.focused then return true end
    local input = info.input or ""
    if input:gsub("V", ""):find("%u") then return true end
    if input:find("`", 1, true) then return true end
    for _, block in ipairs(blocks or {}) do
        if block.aux or block.typo or block.focused then return true end
    end
    return false
end

local function enabled_symbol(code)
    local symbol = SYMBOLS[code]
    if not symbol then return nil end
    if symbol.layer == "writing" and not nova.get_setting("writing_enabled", true) then return nil end
    if symbol.layer == "markdown" and not nova.get_setting("markdown_enabled", false) then return nil end
    if symbol.setting and not nova.get_setting(symbol.setting, false) then return nil end
    return symbol
end

local function find_range(id)
    if not id then return nil end
    for _, r in ipairs(ranges) do
        if r.id == id then return r end
    end
    return nil
end

local function find_entry(id)
    for _, e in ipairs(entries) do
        if e.id == id then return e end
    end
    return nil
end

local function remove_entry_at(i)
    table.remove(entries, i)
end

local function range_crosses(start_code, end_code, ignore_id)
    for _, r in ipairs(ranges) do
        if r.id ~= ignore_id and start_code < r.end_code and end_code > r.start_code then
            local disjoint = end_code <= r.start_code or start_code >= r.end_code
            local contains = start_code <= r.start_code and end_code >= r.end_code
            local contained = r.start_code <= start_code and r.end_code >= end_code
            if not (disjoint or contains or contained) then return true end
        end
    end
    return false
end

local function node_depth(id, seen)
    local node = find_range(id) or find_entry(id)
    if not node or not node.parent_id then return 0 end
    seen = seen or {}
    if seen[id] then return 0 end
    seen[id] = true
    return 1 + node_depth(node.parent_id, seen)
end

-- 末尾单元 = 最后一个以输入末尾为终点的词块，以及所有在同点闭合、包含它的范围。
local function trailing_unit(blocks, input_len)
    local last = nil
    for _, b in ipairs(blocks or {}) do
        local from, to = tonumber(b.from), tonumber(b.to)
        if from and to and to == input_len and from < to then last = b end
    end
    if not last then return nil end
    local last_from = tonumber(last.from)
    local outer = nil
    for _, r in ipairs(ranges) do
        if r.end_code == input_len and r.start_code <= last_from then
            if not outer or r.start_code < outer.start_code
                or (r.start_code == outer.start_code and node_depth(r.id) > node_depth(outer.id)) then
                outer = r
            end
        end
    end
    return {
        start_code = outer and outer.start_code or last_from,
        end_code = input_len,
        outer = outer,
    }
end

local function active_parent_id()
    for i = #entries, 1, -1 do
        if not entries[i].lazy_id then return entries[i].id end
    end
    return nil
end

local function accept_lazy_at(i)
    local e = entries[i]
    local r = find_range(e.lazy_id)
    if r then r.accepted = true end
    remove_entry_at(i)
end

-- 新符号命令会确定此前的偷懒项；无偷懒的显式外层继续留在栈中。
local function settle_lazy_for_command()
    for i = #entries, 1, -1 do
        if entries[i].lazy_id then accept_lazy_at(i) end
    end
end

local function create_or_update_range(e, start_code, end_code, accepted, outer)
    if start_code >= end_code then return nil end
    if range_crosses(start_code, end_code, e.id) then return nil end
    local r = find_range(e.id)
    if not r then
        r = { id = e.id, parent_id = e.parent_id, order = e.id }
        ranges[#ranges + 1] = r
    end
    r.start_code = start_code
    r.end_code = end_code
    r.left = e.symbol.left
    r.right = e.symbol.right
    r.accepted = accepted and true or false
    e.lazy_id = r.id

    -- 同一末尾单元上的新偷懒范围是新外层；若有显式祖父层则保留该祖父层。
    if outer and outer.id ~= r.id then
        r.parent_id = outer.parent_id
        outer.parent_id = r.id
    end
    return r
end

local function realize_lazy(e, blocks, input_len)
    if e.lazy_id or input_len ~= e.anchor then return end
    local unit = trailing_unit(blocks, input_len)
    if not unit then return end
    create_or_update_range(e, unit.start_code, input_len, false, unit.outer)
end

local function command_symbol(symbol, blocks, input_len, input_text)
    if #entries + #ranges >= MAX_ITEMS then return end
    local unit = trailing_unit(blocks, input_len)
    if unit and unit.outer and unit.outer.right == symbol.right then
        -- A2：完全无操作，不登记锚点、不消耗后续裸反斜杠。
        return
    end

    save_history(input_len, input_text)
    settle_lazy_for_command()
    unit = trailing_unit(blocks, input_len)
    next_id = next_id + 1
    local e = {
        id = next_id,
        symbol = clone(symbol),
        anchor = input_len,
        parent_id = active_parent_id(),
        lazy_id = nil,
    }
    entries[#entries + 1] = e
    if unit then realize_lazy(e, blocks, input_len) end
end

-- 一次裸反斜杠最多实际闭合一个范围；接受偷懒和丢弃空项会继续向外。
local function resolve_close(input_len)
    if #entries == 0 then return false end
    save_history(input_len, snapshot.input)
    local changed = false
    for i = #entries, 1, -1 do
        local e = entries[i]
        if e.lazy_id and input_len == e.anchor then
            accept_lazy_at(i) -- A3：接受后锚点随 entry 作废。
            changed = true
        elseif input_len > e.anchor then
            local r = create_or_update_range(e, e.anchor, input_len, true, nil)
            if not r then
                -- 无法安全构造时保留原状，不静默丢文本；已发生的偷懒接受仍可撤销。
                if not changed then history[#history] = nil end
                return changed
            end
            remove_entry_at(i)
            return true
        else
            -- A1：空显式锚点不生成空对，丢弃后继续向外。
            remove_entry_at(i)
            changed = true
        end
    end
    return changed
end

local function boundary_set(blocks, input_len)
    local out = { [0] = true, [input_len] = true }
    local expected = 0
    for _, b in ipairs(blocks) do
        local from, to = tonumber(b.from), tonumber(b.to)
        if not from or not to or from ~= expected or to <= from then return nil end
        out[from] = true
        out[to] = true
        expected = to
    end
    if expected ~= input_len then return nil end
    return out
end

local function build_candidate(blocks, input_len)
    if #blocks == 0 then return nil end
    local boundaries = boundary_set(blocks, input_len)
    if not boundaries then return nil end
    local opens, closes = {}, {}
    local decorated = false

    local function add_open(pos, node)
        if not boundaries[pos] then return false end
        opens[pos] = opens[pos] or {}
        opens[pos][#opens[pos] + 1] = node
        return true
    end
    local function add_close(pos, node)
        if not boundaries[pos] then return false end
        closes[pos] = closes[pos] or {}
        closes[pos][#closes[pos] + 1] = node
        return true
    end

    for _, r in ipairs(ranges) do
        if r.start_code < 0 or r.end_code > input_len or r.start_code >= r.end_code then return nil end
        if range_crosses(r.start_code, r.end_code, r.id) then return nil end
        if not add_open(r.start_code, r) or not add_close(r.end_code, r) then return nil end
        decorated = true
    end
    for _, e in ipairs(entries) do
        if not find_range(e.id) then
            if e.anchor < 0 or e.anchor > input_len then return nil end
            local node = { id = e.id, parent_id = e.parent_id, left = e.symbol.left }
            if not add_open(e.anchor, node) then return nil end
            decorated = true
        end
    end
    if not decorated then return nil end

    for _, list in pairs(opens) do
        table.sort(list, function(a, b)
            local da, db = node_depth(a.id), node_depth(b.id)
            if da ~= db then return da < db end
            return a.id < b.id
        end)
    end
    for _, list in pairs(closes) do
        table.sort(list, function(a, b)
            local da, db = node_depth(a.id), node_depth(b.id)
            if da ~= db then return da > db end
            return a.id > b.id
        end)
    end

    local parts = {}
    local function emit(pos)
        for _, r in ipairs(closes[pos] or {}) do parts[#parts + 1] = r.right end
        for _, r in ipairs(opens[pos] or {}) do parts[#parts + 1] = r.left end
    end
    local plain = {}
    for _, b in ipairs(blocks) do
        local from = tonumber(b.from)
        emit(from)
        parts[#parts + 1] = b.text or ""
        plain[#plain + 1] = b.text or ""
    end
    emit(input_len)
    local text = table.concat(parts)
    if text == "" or text == table.concat(plain) then return nil end
    return text
end

local function build_display_candidate(blocks, input_len)
    if not leader_pending then return build_candidate(blocks, input_len) end
    local saved_entries, saved_ranges, saved_history = entries, ranges, history
    entries, ranges, history = clone(entries), clone(ranges), clone(history)
    local ok, text = pcall(function()
        local changed = resolve_close(input_len)
        return changed and build_candidate(blocks, input_len) or nil
    end)
    entries, ranges, history = saved_entries, saved_ranges, saved_history
    if not ok then return nil end
    return text
end

local function add_whole_alt(ctx, block, text, input_len)
    -- 宿主对空树/辅助码/满额/重复备选等普通拒绝路径返回 false 而非抛错，必须一并检查。
    local ok, accepted = pcall(function()
        return nova.tree.add_alts(ctx, block.index, {
            { text = text, from = 0, to = input_len },
        }, { max_alts = 9, open_overview = true })
    end)
    return ok and accepted == true
end

local function refresh_now(ctx)
    local input = (ctx and ctx.input) or ""
    if input == "" or snapshot.input ~= input or blocked(snapshot.info, snapshot.blocks) then return false end
    local text = build_candidate(snapshot.blocks, #input)
    local target = snapshot.blocks[#snapshot.blocks]
    if not text or not target then return false end
    return add_whole_alt(ctx, target, text, #input)
end

local function fresh_snapshot(input)
    return snapshot.input == input and not blocked(snapshot.info, snapshot.blocks)
end

local function preview_close(ctx)
    local input = (ctx and ctx.input) or ""
    if #entries == 0 or snapshot.input ~= input or blocked(snapshot.info, snapshot.blocks) then return false end
    local text = build_display_candidate(snapshot.blocks, #input)
    local target = snapshot.blocks[#snapshot.blocks]
    if not text or not target then return false end
    return add_whole_alt(ctx, target, text, #input)
end

local function begin_leader(ctx)
    leader_pending = true
    preview_close(ctx)
    request_refresh(ctx)
end

local function finish_leader_as_close(ctx)
    leader_pending = false
    local input = (ctx and ctx.input) or ""
    -- 没有鲜活、可显示的树时只取消引导；不得在 blocked 状态暗中推进范围。
    if not fresh_snapshot(input) then
        request_refresh(ctx)
        return
    end
    local changed = resolve_close(#input)
    refresh_now(ctx)
    if changed then request_refresh(ctx) end
end

return {
    on_filter = function(cands, ctx)
        if ascii_mode(ctx) then
            clear_plugin_state()
            snapshot = { input = "", info = nil, blocks = {} }
            return cands
        end
        local input = (ctx and ctx.input) or ""
        local previous_input = snapshot.input
        if input == "" then
            if previous_input and previous_input ~= "" then clear_plugin_state() end
            snapshot = { input = "", info = safe_layout(ctx), blocks = {} }
            return cands
        end

        local info = safe_layout(ctx)
        local blocks = safe_blocks(ctx)
        snapshot = { input = input, info = info, blocks = blocks }
        if has_stale_block_focus(info, blocks) then
            -- 宿主已清掉布局焦点但序列化树块仍带 f：本输入代次至多请求一次
            -- 停顿刷新，让 nova_sentences 按 nova_cursor="" 重建树；期间不挂备选。
            if not stale_focus_refresh_requested or stale_focus_refresh_input ~= input then
                -- 仅当宿主接受请求后才置位；被幂等门拒绝时不锁死同一输入下的重试。
                if request_refresh(ctx) then
                    stale_focus_refresh_requested = true
                    stale_focus_refresh_input = input
                end
            end
            return cands
        end
        stale_focus_refresh_requested = false
        stale_focus_refresh_input = nil
        if blocked(info, blocks) then return cands end

        -- 若按键发生时没有鲜活树，只在同次 filter 且尚未追加文本时补登记 lazy。
        for _, e in ipairs(entries) do
            if not e.lazy_id and #input == e.anchor then realize_lazy(e, blocks, #input) end
        end

        local text = build_display_candidate(blocks, #input)
        local target = blocks[#blocks]
        if text and target then add_whole_alt(ctx, target, text, #input) end
        return cands
    end,

    on_key = function(key, ctx)
        if type(key) ~= "table" and type(key) ~= "userdata" then return nil end
        if ascii_mode(ctx) then
            if leader_pending or #entries > 0 or #ranges > 0 then clear_plugin_state() end
            return nil
        end
        if key.release and key:release() then
            return leader_pending and true or nil
        end
        if (key.ctrl and key:ctrl()) or (key.alt and key:alt()) or (key.shift and key:shift())
            or (key.super and key:super()) then
            if leader_pending then
                leader_pending = false
                request_refresh(ctx)
            end
            return nil
        end

        local code = key.keycode
        local input = (ctx and ctx.input) or ""
        if code == KEY_BACKSLASH and not nova.get_setting("writing_enabled", true)
            and not nova.get_setting("markdown_enabled", false) then return nil end
        local symbol = leader_pending and enabled_symbol(code)

        -- 市场维护版：未触发引导时不拦截映射字母。阻断态下也放行空格和退格。
        if code == KEY_BACKSLASH or leader_pending or (code == KEY_BACKSPACE and #history > 0) then
            if blocked(safe_layout(ctx), safe_blocks(ctx)) then
                leader_pending = false
                return nil
            end
        end

        if code == KEY_ESCAPE then
            -- Escape 优先直接清插件状态并消费，保留原生 composition；
            -- 避免 leader 待定时先走闭合推演再清空。
            if leader_pending or #entries > 0 or #ranges > 0 then
                clear_plugin_state()
                request_refresh(ctx)
                return true
            end
            return nil
        end

        if leader_pending then
            if code == KEY_BACKSPACE then
                -- 只取消本次引导，并重建树以移除预演候选。
                leader_pending = false
                request_refresh(ctx)
                return true
            end
            if code == KEY_BACKSLASH then
                -- 连续裸反斜杠：前一个确认闭合，当前一个继续等待。
                finish_leader_as_close(ctx)
                begin_leader(ctx)
                return true
            end
            if symbol then
                leader_pending = false
                local blocks = fresh_snapshot(input) and snapshot.blocks or {}
                command_symbol(symbol, blocks, #input, input)
                refresh_now(ctx)
                request_refresh(ctx)
                return true
            end
            -- 非映射键：前一个反斜杠按裸闭合解释，当前键继续走原生路径。
            finish_leader_as_close(ctx)
        end

        if code == KEY_BACKSLASH then
            begin_leader(ctx)
            return true
        end
        if code == KEY_BACKSPACE and caret_at_tail(ctx, #input) and undo_plugin_action(#input, input) then
            refresh_now(ctx)
            request_refresh(ctx)
            return true
        end
        return nil
    end,

    on_idle = function(_ctx)
        -- idle 只负责触发宿主重建树；leader 由下一键消歧，不使用计时器改状态。
    end,

    on_commit = function()
        reset_all()
    end,
}
