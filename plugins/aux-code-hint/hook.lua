return {
    on_filter = function(cands, ctx)
        if type(nova.annotate_tree) ~= "function" then return nil end
        nova.annotate_tree(ctx, (nova.settings or {}).show ~= "off")
        return nil
    end,
}
