return {
    on_filter = function(cands, ctx)
        local show = (nova.settings or {}).show ~= "off"
        if not show then return nil end
        -- 编号候选（1/2/3/4）走 comment 通道；词块树的备选走树显示通道。
        if type(nova.annotate_candidates) == "function" then nova.annotate_candidates(cands) end
        if type(nova.annotate_tree) == "function" then nova.annotate_tree(ctx, show) end
        return nil
    end,
}
