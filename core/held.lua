select(2, ...) 'tp.core.held'

local tp = require 'tp'
local info = require 'tp.util.info'
local results = require 'tp.core.results'
local outcomes = require 'tp.core.outcomes'

-- Trade Prince 0.11 (decision 40): what you hold from the Deals tab's purchases, each lot with the plan it was bought on.
-- The owner, 2026-12-05: "ideally all items in ones bag should be marked with a type that corresponds to the suggested
-- action and these should fully correlate with the deal types from the deals tab ... any arbitrage deal I buy from
-- blackwater should show "sell at normal AH" and any arbitrage deal I buy at normal AH should show "sell at blackwater",
-- however any resell deal I buy should show "sell at x" where x is whatever AH I bought it from ... we need to carry the
-- intention / deal type from the type of purchase".
--
-- A lot's plan is fixed at the click: the house it is to be sold at (the purchase log's kind: 'resell' the normal
-- house's, 'blackwater' Blackwater's; 'vendor' and 'disenchant' their own), the price its deal named there (resale), and
-- since 0.11 the house it was bought at (house) and the character who bought it (who). So the word it was bought as,
-- Resell or Arbitrage, is the Deals tab's at that moment and never flips with where the player stands (the Deals tab's
-- own word does: core/deal_rule.lua, show_key). A deal bought as Resell because Arbitrage was unticked stays Resell: the
-- log's kind is the way the Deals tab showed (tabs/deals/core.lua, show_ways).
--
-- The plan travels with the item. The purchase log is kept per realm and faction (faction_data.sniper_log), so every
-- character of the faction reads the same lots; who holds how many of a lot is kept beside it (faction_data.lot_holders,
-- moved by the mail helper and by a mail sent from the game's own form: gui/mailbox.lua, move). What a holder has left of
-- a lot: the units it holds, less what it posted since (the post log, oldest lots first), capped by what it holds now
-- (the bags and the bank; gear by its ending in the bags alone), the oldest lots first. A lot holds its plan while it is
-- in results.PURCHASE_DAYS (14 days, as the Results tab and the Sell tab read the log); after that, today's ways decide.
--
-- Nothing here is drawn: the Sell tab, Post all, the mail helper, the tooltip and the sheet read it. Worked out again
-- only when the logs, the bags or the holders changed (version), never per frame.

-- the house a lot is to be sold at, by its kind; vendor and disenchant are no auction house
SELL_HOUSE = {resell = 'faction', blackwater = 'neutral'}
M.SELL_HOUSE = SELL_HOUSE

-- the words of a lot's way, as bought: the Deals tab's (Show's words: tabs/deals/frame.lua)
AS_WORDS = {resell = 'Resell', arbitrage = 'Arbitrage', vendor = 'Vendor', disenchant = 'Disenchant'}
M.AS_WORDS = AS_WORDS

-- the character playing: who a purchase, a post and a lot's units are kept under (your own names only; never another
-- player's, CLAUDE.md)
-- (the whole name since 0.11.1, "Bæver Guld": main.lua, player_name)
function M.me()
    return tp.player_name()
end
-- what 0.11.0 wrote for the character playing: its first name alone ("Bæver"). Its lines count as this character's; once
-- one of that first name has claimed what was kept under it (main.lua, claim_first_name: the one whose professions they
-- were; the owner, 2026-12-05: "The old "Bæver" corresponds 1:1 with Bæver Curve"), as that one's alone, so the other's
-- own items are not taken for the first one's purchases (the 0.11.1 review). Before a claim both take them: 0.11.0 could not
-- tell them apart either.
local function first_name()
    local first, name = tp.player_first_name(), me()
    if first == name then
        return nil
    end
    local owner = tp.first_name_owner()
    if owner and owner ~= name then
        return nil
    end
    return first
end

-- A purchase log line's plan: {kind, sell (the house it sells at, or nil for a vendor or disenchant), bought (the house
-- it was bought at, nil on a line from before 0.11), as ('resell', 'arbitrage', or its kind for a vendor or disenchant;
-- nil where the house it was bought at is not known), price (the price its deal named there, nil for a vendor or
-- disenchant)}
function M.plan_of(entry)
    local kind = results.kind_of(entry)
    local sell = SELL_HOUSE[kind]
    local bought = entry.house and results.house_of(entry.house) or nil
    local as
    if not sell then
        as = kind
    elseif bought then
        as = bought == sell and 'resell' or 'arbitrage'
    end
    return {kind = kind, sell = sell, bought = bought, as = as, price = sell and entry.resale or nil}
end

-- the place a plan sells at in words: "Normal AH", "Blackwater AH", "Vendor", "Disenchant"
function M.sell_words(plan)
    if plan.sell then
        return outcomes.house_words(plan.sell)
    end
    return outcomes.WAY_WORDS[plan.kind] or plan.kind
end

-- a lot's key in lot_holders: when it was bought and the item (and from the second purchase of an item in one second
-- on, which one: two clicks on two listings shared one key until 0.11.1, and a mail moved both; work_out sets it)
local function lot_id(entry)
    return entry.lot_id or entry.time .. ':' .. entry.item_id
end
M.lot_id = lot_id

-- who holds how many of each lot, kept for the realm and faction; the lots older than the purchase log's days dropped as
-- it is read (prune)
local function holders_table()
    local data = tp.faction_data
    if type(data) ~= 'table' then
        return
    end
    if type(data.lot_holders) ~= 'table' then
        data.lot_holders = {}
    end
    -- (0.11.1) 0.11.0 knew your characters by their first names alone, so a mail to "Bæver Guld" went to a name not
    -- yours and the lot's units left every holder (Seen 2026-12-05: 8 such lots in the owner's saved file). Each lot left
    -- with no holder is forgotten once: back with its buyer, capped by what the bags hold (work_out).
    if not data.lot_holders_mended then
        for id, holders in pairs(data.lot_holders) do
            if type(holders) ~= 'table' or next(holders) == nil then
                data.lot_holders[id] = nil
            end
        end
        data.lot_holders_mended = true
    end
    return data.lot_holders
end

-- A lot's holders: {[name] = units}; '*' for units any character may hold (a line from before 0.11 names nobody). Read
-- from the saved moves where a mail moved some, else the buyer holds them all.
local function holders_of(entry, saved)
    local moved = saved and saved[lot_id(entry)]
    if type(moved) == 'table' then
        return moved
    end
    return {[entry.who or '*'] = entry.quantity or 1}
end

-- what changed since the lots were last worked out: the two logs, the ledger (what came back), the bags, the moves and
-- the house open (the plan a summary shows: summary)
local bags_version, moves_version = 0, 0
local seen = {}
local function house_now()
    return outcomes.house_is_known() and outcomes.open_house() or false
end
local function changed()
    local data = tp.faction_data
    local log = type(data) == 'table' and data.sniper_log or empty
    local posts = type(data) == 'table' and data.post_log or empty
    local ledger = type(data) == 'table' and type(data.ledger) == 'table' and data.ledger or empty
    if seen.log ~= log or seen.n ~= #log or seen.last ~= log[#log] or seen.posts ~= posts or seen.np ~= #posts or seen.lastp ~= posts[#posts]
        or seen.ledger ~= ledger or seen.nl ~= #ledger or seen.lastl ~= ledger[#ledger]
        or seen.bags ~= bags_version or seen.moves ~= moves_version or seen.me ~= me() or seen.house ~= house_now() then
        seen.log, seen.n, seen.last, seen.posts, seen.np, seen.lastp = log, #log, log[#log], posts, #posts, posts[#posts]
        seen.ledger, seen.nl, seen.lastl = ledger, #ledger, ledger[#ledger]
        seen.bags, seen.moves, seen.me, seen.house = bags_version, moves_version, me(), house_now()
        return true
    end
end

-- What this character holds of each price key: in the bags (each key, from the slots), and in the bags and the bank (a
-- plain item's by the game's count; gear by its ending in the bags alone, as the bank's slots are not read)
local function holdings()
    local bags = {}
    for slot in info.inventory() do
        local key, count = info.container_price_key(slot[1], slot[2])
        if key then
            bags[key] = (bags[key] or 0) + (count or 1)
        end
    end
    return bags
end
local function held_count(key, item_id, bags)
    local in_bags = bags[key] or 0
    if strsub(key, -2) == ':0' and C_Item and C_Item.GetItemCount then
        local all = C_Item.GetItemCount(item_id, true)
        if type(all) == 'number' and all > in_bags then
            return all, in_bags
        end
    end
    return in_bags, in_bags
end

-- What this character did with its lots, by item, in the order it happened: its posts (the post log; those from before
-- 0.11, which name nobody, too) and its auctions that came back unsold (0.11.1: the ledger's expired and cancelled, read
-- from its own mailbox, who; before 0.11.1 nobody), each {time, post} or {time, back}. The owner, 2026-12-05: "these will
-- sometimes expire, sometimes we will have to post multiple times before they sell, sometimes from differing
-- characters": a lot's units went with a post and come back with the mail of one that ran out, its plan and price with
-- them. The ledger's part is read again only when the ledger changed (a mailbox read), not at each bag change.
local back_seen, back_by_item = {}, {}
local function my_backs(name, first, since)
    local data = tp.faction_data
    local ledger = type(data) == 'table' and type(data.ledger) == 'table' and data.ledger or empty
    if back_seen.ledger == ledger and back_seen.n == #ledger and back_seen.last == ledger[#ledger] and back_seen.name == name
        and back_seen.first == first and back_seen.since == since then
        return back_by_item
    end
    back_seen.ledger, back_seen.n, back_seen.last, back_seen.name, back_seen.first, back_seen.since = ledger, #ledger, ledger[#ledger], name, first, since
    back_by_item = {}
    for _, kind in ipairs{'expired', 'cancelled'} do
        for _, e in ipairs(results.ledger_records({data}, kind)) do
            if e.time >= since and (e.who == nil or e.who == name or first and e.who == first) then
                local list = back_by_item[e.id]
                if not list then
                    list = {}
                    back_by_item[e.id] = list
                end
                list[#list + 1] = e
            end
        end
    end
    return back_by_item
end
local function by_moment(a, b)
    if a.time ~= b.time then
        return a.time < b.time
    end
    return a.post ~= nil and b.post == nil -- (a post before what came back of it, in one second)
end
local function my_events(name, first, since)
    local by_item = {}
    local function add(id, event)
        local list = by_item[id]
        if not list then
            list = {}
            by_item[id] = list
        end
        list[#list + 1] = event
    end
    local data = tp.faction_data
    for _, post in ipairs(results.read_posts(type(data) == 'table' and data.post_log)) do
        if post.time >= since and (post.who == nil or post.who == name or first and post.who == first) then
            add(post.id, {time = post.time, post = post})
        end
    end
    for id, list in pairs(my_backs(name, first, since)) do
        for _, e in ipairs(list) do
            add(id, {time = e.time, back = e})
        end
    end
    for _, list in pairs(by_item) do
        sort(list, by_moment)
    end
    return by_item
end

-- One item's lots through its events: a post takes from the lots bought before it, those planned for the house it went
-- up at first (a post at the Normal AH does not take a lot bought for Blackwater: the 0.11.1 review), the oldest first;
-- what came back is given back to the lots of the posting it was, with the deposit each lost (lot.lost, copper; lot.back,
-- units come back). Which posting that was, and what it lost, is Results' one count (core/results.lua: ended_posting,
-- the one that fell due at its time; end_deposit, its own deposit's share, else the one learned). Until 0.11.3 the
-- oldest posting still out was taken, another for 79 of 406 expiries of the owner's (Seen 2026-12-07), and a posting
-- without its deposit in the log lost none. One that fits no posting of this character's gives nothing back (a mail the
-- ledger holds twice, a posting from before the lots), and the units of it posted from outside the lots stay outside.
-- learned: results.learned_deposits of this realm and faction's.
local function play_events(lots, events, learned)
    local postings = {}
    for _, event in ipairs(events or empty) do
        local post, back = event.post, event.back
        if post then
            local left = post.quantity or 1
            local posting = {post = post, left = left, outs = {}}
            postings[#postings + 1] = posting
            for pass = 1, 2 do
                for _, lot in ipairs(lots) do
                    if left <= 0 then break end
                    if lot.entry.time <= post.time and lot.units > 0 and (pass == 2 or lot.plan.sell == post.house) then
                        local take = min(left, lot.units)
                        lot.units, left = lot.units - take, left - take
                        tinsert(posting.outs, {lot = lot, n = take})
                    end
                end
            end
        else
            local posting = results.ended_posting(back, postings)
            if posting then
                local units = back.quantity or 1
                local each = (results.end_deposit(back, posting, learned) or 0) / units
                local left = units
                posting.left = posting.left - units
                for _, o in ipairs(posting.outs) do
                    if left <= 0 then break end
                    if o.n > 0 then
                        local give = min(left, o.n)
                        o.n, left = o.n - give, left - give
                        local lot = o.lot
                        lot.units, lot.back = lot.units + give, (lot.back or 0) + give
                        lot.lost = (lot.lost or 0) + each * give
                    end
                end
            end
        end
    end
end

-- The lots this character holds, by price key, each list oldest first: {entry, plan, units (left: in the bags and the
-- bank), bags (of them in the bags)}; and by key the summary (summary_of). Worked out again when changed.
local by_key, summaries = {}, {}
local function work_out()
    by_key, summaries = {}, {}
    local name, first = me(), first_name()
    local saved = holders_table()
    local purchases = results.recent_purchases() -- (the newest first, PURCHASE_DAYS)
    if #purchases == 0 then
        return
    end
    -- the moves of lots gone from the log's days go
    if saved then
        local oldest = purchases[#purchases].time
        for id in pairs(saved) do
            local t = tonumber(strmatch(id, '^(%d+):'))
            if not t or t < oldest then
                saved[id] = nil
            end
        end
    end
    -- each lot's key, oldest first (lot_id)
    local ids = {}
    for i = #purchases, 1, -1 do
        local entry = purchases[i]
        local id = entry.time .. ':' .. entry.item_id
        local n = (ids[id] or 0) + 1
        ids[id] = n
        entry.lot_id = n > 1 and id .. ':' .. n or id
    end
    local events = my_events(name, first, purchases[#purchases].time)
    local data = tp.faction_data
    local learned = results.learned_deposits(type(data) == 'table' and data.deposits, type(data) == 'table' and data.deposits_neutral)
    local bags = holdings()
    -- each item's lots of this character, oldest first
    local lots_of_item = {}
    for i = #purchases, 1, -1 do
        local entry = purchases[i]
        local holders = holders_of(entry, saved)
        local mine = (name and holders[name] or 0) + (holders['*'] or 0) + (first and holders[first] or 0)
        if mine > 0 then
            local list = lots_of_item[entry.item_id]
            if not list then
                list = {}
                lots_of_item[entry.item_id] = list
            end
            list[#list + 1] = {entry = entry, plan = plan_of(entry), units = mine, key = info.price_key(entry.item_id, entry.name)}
        end
    end
    for item_id, lots in pairs(lots_of_item) do
        -- what was posted since takes from the lots, and what came back unsold gives back (play_events)
        play_events(lots, events[item_id], learned)
        -- then what is held now caps them, by price key, the oldest lots first
        local keys = {}
        for _, lot in ipairs(lots) do
            local k = keys[lot.key]
            if not k then
                local all, in_bags = held_count(lot.key, item_id, bags)
                k = {all = all, bags = in_bags, sum = 0, lots = {}}
                keys[lot.key] = k
            end
            k.sum = k.sum + lot.units
            tinsert(k.lots, lot)
        end
        for key, k in pairs(keys) do
            local over = k.sum - k.all
            local bags_left = k.bags
            -- the newest lots are the ones in the bags; the oldest are what went (sold, vendored, banked away)
            for _, lot in ipairs(k.lots) do
                if over > 0 then
                    local take = min(over, lot.units)
                    lot.units, over = lot.units - take, over - take
                end
            end
            for i = #k.lots, 1, -1 do
                local lot = k.lots[i]
                lot.bags = min(lot.units, bags_left)
                bags_left = bags_left - lot.bags
            end
            local kept = {}
            for _, lot in ipairs(k.lots) do
                if lot.units > 0 then
                    kept[#kept + 1] = lot
                end
            end
            if #kept > 0 then
                by_key[key] = kept
            end
        end
    end
end

local function fresh()
    if changed() then
        work_out()
    end
end

-- This character's lots of a price key, oldest first (empty when none)
function M.lots(key)
    fresh()
    return by_key[key] or empty
end

-- What the lots of a price key say together: {units, bags, plan, price (what that plan's newest lot named there), paid
-- (what one cost, over that plan's lots), lost and back (the deposits its postings that came back lost, copper, and the
-- units come back: play_events), lots}; nil when none. The plan: at a house, the one for that house where a lot has it
-- (an item bought for both houses is posted here as the lots for here say: the 0.11.1 review); else the one holding the
-- most units, the newest on a tie.
function M.summary(key)
    if type(key) ~= 'string' then
        return
    end
    fresh()
    local cached = summaries[key]
    if cached ~= nil then
        return cached or nil
    end
    local lots = by_key[key]
    if not lots then
        summaries[key] = false
        return
    end
    local units, bags, by_sell = 0, 0, {}
    local main, main_units
    for _, lot in ipairs(lots) do
        units, bags = units + lot.units, bags + (lot.bags or 0)
        local where = lot.plan.sell or lot.plan.kind
        by_sell[where] = (by_sell[where] or 0) + lot.units
        -- (oldest first: a later lot with as many wins the tie)
        if not main_units or by_sell[where] >= main_units then
            main, main_units = lot, by_sell[where]
        end
    end
    local house = house_now()
    if house and by_sell[house] and (main.plan.sell or main.plan.kind) ~= house then
        for _, lot in ipairs(lots) do
            if lot.plan.sell == house then
                main = lot
            end
        end
    end
    local plan = main.plan
    local where = plan.sell or plan.kind
    local cost, own, lost, back = 0, 0, 0, 0
    for _, lot in ipairs(lots) do
        if (lot.plan.sell or lot.plan.kind) == where then
            cost = cost + results.cost(lot.entry) / max(1, lot.entry.quantity or 1) * lot.units
            own, lost, back = own + lot.units, lost + (lot.lost or 0), back + (lot.back or 0)
        end
    end
    local s = {units = units, bags = bags, plan = plan, price = plan.price, paid = own > 0 and cost / own or nil, lost = lost > 0 and floor(lost + .5) or nil,
        back = back > 0 and back or nil, lots = lots, entry = main.entry}
    summaries[key] = s
    return s
end

-- Every price key this character holds lots of, each its summary, in no order
function M.all()
    fresh()
    local out = {}
    for key in pairs(by_key) do
        out[key] = summary(key)
    end
    return out
end

-- Units of a price key this character sends away, in two steps, as a mail goes in two (gui/mailbox.lua, core/mail_send.lua):
-- which units of which lots, worked out as the mail is sent, while the bags still hold them; then moved once the game says
-- the mail went, when the bags no longer do. A plan: {{entry, take}, ...}. The lots in the bags first (the newest: work_out),
-- and of them those accept(lot) keeps (the mail helper's: the ways ticked), then those in the bank: a mail of the
-- Arbitrage lot moves the Arbitrage lot, not an older Resell one of the same item (the 0.11.1 review).
local PASSES = {{true, true}, {true, false}, {false, true}, {false, false}} -- {accepted only, the bags only}
function M.move_plan(key, units, accept)
    local list, left, taken = lots(key), units or 0, {}
    for _, pass in ipairs(PASSES) do
        for i = #list, 1, -1 do
            if left <= 0 then break end
            local lot = list[i]
            if not pass[1] or not accept or accept(lot) then
                local room = (pass[2] and (lot.bags or 0) or lot.units) - (taken[lot] or 0)
                local take = min(left, room)
                if take > 0 then
                    taken[lot], left = (taken[lot] or 0) + take, left - take
                end
            end
        end
    end
    local plan = {}
    for _, lot in ipairs(list) do
        if taken[lot] then
            tinsert(plan, {entry = lot.entry, take = taken[lot]})
        end
    end
    return plan
end

-- The units of a move plan leave this character's lots and join to's (another of your characters); to nil: they leave
-- you (a mail to a name that is not yours keeps no name: CLAUDE.md). Returns how many moved.
function M.apply_move(plan, to)
    local name, saved, first = me(), holders_table(), first_name()
    if not (name and saved) or to == name or to == '' then
        return 0
    end
    local moved = 0
    for _, step in ipairs(plan or empty) do
        local id = lot_id(step.entry)
        local holders = saved[id]
        if type(holders) ~= 'table' then
            holders = {}
            for who, n in pairs(holders_of(step.entry, nil)) do
                holders[who] = n
            end
            saved[id] = holders
        end
        -- this character's own units first, then those 0.11.0 kept under its first name, then those any character may hold
        local left = step.take
        for _, who in ipairs{name, first or name, '*'} do
            local own = min(left, holders[who] or 0)
            holders[who] = (holders[who] or 0) - own
            left = left - own
        end
        local take = step.take
        for who, n in pairs(holders) do
            if n <= 0 then holders[who] = nil end
        end
        if to then
            holders[to] = (holders[to] or 0) + take
        end
        moved = moved + take
    end
    if moved > 0 then
        moves_version = moves_version + 1
    end
    return moved
end

-- Both steps at once, for units moved now (the bags still holding them)
function M.move(key, units, to)
    if type(to) ~= 'string' or (units or 0) <= 0 then
        return 0
    end
    return apply_move(move_plan(key, units), to)
end

-- What to do next with a lot's plan, from where the player stands (a house open, its kind; else nil): 'here' at the
-- house it is to be sold at, 'carry' at the other one; nil for a vendor or disenchant plan, or away from any house.
function M.next_step(plan)
    if not (plan and plan.sell and outcomes.house_is_known()) then
        return
    end
    return outcomes.open_house() == plan.sell and 'here' or 'carry'
end

-- The plan in words, for the tooltip, the sheet and the bag list:
--   sell   "Sell at Normal AH"
--   as     "Bought as Arbitrage at Blackwater AH" ("Bought on the Deals tab" before 0.11's lines knew the house)
--   step   "Mail it or take it to the Normal AH" at the other house; nil elsewhere
function M.words(s)
    local plan = s.plan
    local where = sell_words(plan)
    local sell = plan.sell and 'Sell at ' .. where or AS_WORDS[plan.kind] or where
    local as
    if plan.as and plan.bought then
        as = format('Bought as %s at %s', AS_WORDS[plan.as], outcomes.house_words(plan.bought))
    else
        as = 'Bought on the Deals tab'
    end
    local step
    if next_step(plan) == 'carry' then
        step = 'Mail it or take it to the ' .. where
    end
    return sell, as, step
end

-- The bags and the bank change in bursts; a count is read only when a reader next asks. Registered as the file loads,
-- before any tab's listener, and on BAG_UPDATE too (the game sends it for each bag before BAG_UPDATE_DELAYED, Code):
-- the Sell tab opens on a purchase at BAG_UPDATE_DELAYED (tabs/sell/core.lua) and must read the bags as they are.
do
    local function bags_changed() bags_version = bags_version + 1 end
    tp.event_listener('BAG_UPDATE', bags_changed)
    tp.event_listener('BAG_UPDATE_DELAYED', bags_changed)
    tp.event_listener('PLAYERBANKSLOTS_CHANGED', bags_changed)
end
