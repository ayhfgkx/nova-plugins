return {
    on_filter = function(cands, ctx)
        if (nova.settings or {}).show == "off" then return nil end
        if type(nova.annotate_candidates) ~= "function" then return nil end
        nova.annotate_candidates(cands)
        return nil
    end,
}
