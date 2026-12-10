select(2, ...) 'tp.tabs.search'

local tp = require 'tp'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local history = require 'tp.core.history'
local outcomes = require 'tp.core.outcomes'

-- recipe search: the items of a recipe in one search, the bottom bar adding up the
-- cost. Since 0.6.2 crafting is gone (the owner, 2026-11-25: the Professions window's button and cost
-- line, Alt-click on a recipe, the Craft tab); what stays is what the Waylaid Crates search with
-- (tabs/search/crate.lua: search_parts, the bottom bar, recipe_usual_cost) and the saved searches
-- that remember a recipe or a crate.

local pending_recipe

-- the search being started belongs to this recipe (read by execute)
function M.take_pending_recipe()
    local parts = pending_recipe
    pending_recipe = nil
    return parts
end

-- one search for every item named (lower case), the parts kept with it (a recipe, or since 0.8 a
-- crate) so the bottom bar can add up the cost
function M.search_parts(parts, names)
    local queries = {}
    for _, name in ipairs(names) do
        -- a slash or semicolon would break the search text; no such item names are known
        if name and not strfind(name, '[/;]') then
            tinsert(queries, name .. '/exact')
        end
    end
    -- (none away from the auction house, where the Search tab cannot be opened: 2026-11-30, tp.set_tab)
    if #queries == 0 or not tp.set_tab(1) then
        return
    end
    pending_recipe = parts
    set_filter(table.concat(queries, ';'))
    execute(nil, false)
    -- taken by execute; never left for an unrelated later search
    pending_recipe = nil
end

-- coin letters in their colors, numbers in the color given (or the line's own)
local function plain_money(amount, color)
    return money.to_string(amount, true, nil, color)
end

-- Cost of a recipe from a search's records: materials (each the cheapest auction or the vendor
-- price, whichever is lower; cost counts only those with a price, missing lists the item IDs of
-- the others, nil when none is missing) and what the made item sells for after the cut (nil when
-- none is for sale or the recipe makes no item).
function M.recipe_costs(parts, records)
    local cheapest = {}
    for _, record in ipairs(records or empty) do
        if not record.own and (record.buyout_price or 0) > 0 then
            local unit = record.unit_buyout_price
            if not cheapest[record.item_id] or unit < cheapest[record.item_id] then
                cheapest[record.item_id] = unit
            end
        end
    end
    local cost, missing = 0, nil
    for _, part in ipairs(parts.reagents) do
        local price = cheapest[part.item_id]
        local vendor, limited = info.merchant_buy_info(part.item_id)
        if vendor and not limited and (not price or vendor < price) then
            price = vendor
        end
        if price then
            cost = cost + ceil(price) * part.count
        else
            missing = missing or {}
            tinsert(missing, part.item_id)
        end
    end
    local sell = parts.output and cheapest[parts.output.item_id]
    -- (the cut of the house searched, the open one: core/outcomes.lua, open_house)
    local net = sell and outcomes.after_cut(ceil(sell) * parts.output.count) or nil
    return cost, missing, net
end

-- The line in the bottom bar: "Simple Kilt   materials 6s 10c   sells 42s 75c after cut   profit
-- 36s 65c". A material with no auction and no known vendor price is named (Trade Prince learns vendor prices
-- when you open a vendor that sells it): "materials 8s 63c + Gray Dye (no price)", and the profit
-- becomes a bound ("profit at most", "loss at least").
local GAP = '   '
function M.recipe_summary(search)
    local parts = search.recipe
    if parts.crate then
        return crate_summary(search)
    end
    local cost, missing, net = recipe_costs(parts, search.records)
    local text = tp.color.label.enabled(parts.name or 'Recipe') .. GAP .. 'materials ' .. plain_money(cost)
    if missing then
        local names = {}
        for _, item_id in ipairs(missing) do
            local item_info = info.item(item_id)
            tinsert(names, item_info and item_info.name or 'a material')
        end
        text = text .. ' + ' .. table.concat(names, ', ') .. ' (no price)'
    end
    if parts.output then
        if not net then
            text = text .. GAP .. 'none for sale'
        else
            text = text .. GAP .. 'sells ' .. plain_money(net) .. ' after cut' .. GAP
            if net >= cost then
                text = text .. tp.color.green(missing and 'profit at most ' or 'profit ') .. plain_money(net - cost, tp.color.green)
            else
                text = text .. tp.color.red(missing and 'loss at least ' or 'loss ') .. plain_money(cost - net, tp.color.red)
            end
        end
    end
    return text
end

-- Saved and Recent searches keep the recipe of a recipe search, so running one again (from either
-- list, the quick menu, the history arrows or typed) shows the cost line again.
function M.saved_recipe(filter_string)
    for _, list in ipairs{recent_searches or empty, favorite_searches or empty} do
        for _, entry in ipairs(list) do
            if entry.recipe and entry.filter_string == filter_string then
                return entry.recipe
            end
        end
    end
end

-- a recipe search in the lists: "Recipe  Colorful Kilt  (3 materials)" instead of its search text
function M.recipe_entry_name(entry)
    if entry.recipe.crate then
        local n = #(entry.recipe.bundles or empty)
        return tp.color.label.enabled('Crate') .. '  ' .. (entry.filter_name or entry.recipe.name or '?')
            .. '  ' .. tp.color.label.enabled('(' .. n .. (n == 1 and ' bundle)' or ' bundles)'))
    end
    local n = #(entry.recipe.reagents or empty)
    return tp.color.label.enabled('Recipe') .. '  ' .. (entry.filter_name or entry.recipe.name or '?')
        .. '  ' .. tp.color.label.enabled('(' .. n .. (n == 1 and ' material)' or ' materials)'))
end

-- what one craft's materials cost, anywhere in the world, from prices Trade Prince
-- already keeps. Each material at its vendor price when a vendor sells it without limit for less,
-- else at its latest price (the latest look at it, as in tooltips; build 3, was the usual price).
-- Returns the cost of the priced ones, how many have no price, and a row per material for the
-- tooltip: {item_id, count, cost, source = 'vendor' | 'latest', age}.
function M.recipe_usual_cost(parts)
    local total, missing, rows = 0, 0, {}
    for _, part in ipairs(parts.reagents) do
        local usual, age = history.latest(part.item_id .. ':0')
        local vendor, limited = info.merchant_buy_info(part.item_id)
        local row = {item_id = part.item_id, count = part.count}
        if vendor and not limited and (not usual or vendor <= usual) then
            row.cost, row.source = ceil(vendor) * part.count, 'vendor'
        elseif usual then
            row.cost, row.source, row.age = ceil(usual) * part.count, 'latest', age
            row.latest = usual
        end
        if row.cost then
            total = total + row.cost
        else
            missing = missing + 1
        end
        tinsert(rows, row)
    end
    return total, missing, rows
end
