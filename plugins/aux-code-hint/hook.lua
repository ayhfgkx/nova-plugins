return {
    on_filter = function(cands, ctx)
        local show = (nova.settings or {}).show ~= "off"
        if not show then return nil end
        -- 只给词块树的编号候选标注；普通列表（单字）不显示。
        if type(nova.annotate_tree) == "function" then nova.annotate_tree(ctx, show) end
        return nil
    end,
}
