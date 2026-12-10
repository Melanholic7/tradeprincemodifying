select(2, ...) 'tp.core.deal_rule'

local tp = require 'tp'
local info = require 'tp.util.info'
local history = require 'tp.core.history'
-- (not "price": several functions here have a price of their own under that name)
local prices = require 'tp.core.price'
local outcomes = require 'tp.core.outcomes' -- Trade Prince: disenchanting and Blackwater as ways a listing pays
local scan = require 'tp.core.scan'
local our_data = require 'tp.core.market' -- (not "market": the rule's functions take a market of their own)

-- The Deals rule: whether a listing is a deal, why, and what it makes. The Deals tab's rounds judge every
-- item of the auction house by it (tabs/deals/core.lua: the rounds, the deal list, the sounds, the deal
-- log and Trust stay there), and the Search tab counts the deals in what it found by it
-- (tabs/search/results.lua, count_under). It was the Deals tab's own until 2026-11-25, which the Search
-- tab reached into.
--
-- The rule's settings are the player's: at most this % of usual, the least profit (settings), the ways
-- unticked in the Deals tab's Show dropdown (way_off) and "Only what sells" (in core/price.lua, reference).
-- version moves forward whenever one of them changes (changed: the Deals tab calls it with its
-- settings), and when a Full scan has changed the usual prices it rests on; what was counted by the rule
-- is counted again when it moved. (The watch list moved it too, until it went on 2026-11-26.)

-- (and with what the rule judges by besides them: the day, and whether our data still counts as today's
-- market, core/market.lua fresh. Either changing moves it, looked at once a minute at most, so what was
-- counted while the Search tab was closed is counted again when it opens; every opening counted again
-- before the rule came here.)
local serial, context, next_look = 0, nil, 0
function M.version()
    if GetTime() >= next_look then
        next_look = GetTime() + 60
        local now = date('%Y-%m-%d') .. (our_data.fresh() and ' fresh' or '')
        if now ~= context then
            context, serial = now, serial + 1
        end
    end
    return serial
end
function M.changed()
    serial = serial + 1
end
scan.on_full_scan_done(function()
    changed()
end)

M.MIN_DAYS = 3 -- days of price history needed before a price can be a deal against the usual price
-- Trust's verdicts (tabs/deals/core.lua, deal_verdict): Good from TRUST_BUY, Maybe from TRUST_MAYBE, Skip under. Here, not
-- in the Deals tab, since 0.10: the sheet draws them on every tab.
M.TRUST_BUY = 70
M.TRUST_MAYBE = 40

-- The deal rule. unit_price: lowest price per item; usual: the usual price (nil without history);
-- vendor: what a vendor pays for one; days: days of price history; margin, min_profit: the
-- player's settings. Returns why it is a deal ('vendor' or 'usual'), the profit per item and the
-- percent of the usual price; nil when it is not a deal.
-- Below vendor price is a deal without any history (a sure profit). Otherwise the profit after the
-- cut must be at least margin percent of the price and the usual price must rest on MIN_DAYS days of
-- history, so a thin price history does not fake deals. Either way the profit per item (after the
-- auction house cut when reselling) must be at least min_profit, which hides trivial finds.
-- Trade Prince (2026-11-27, the owner: "we have both a max % of usual and a min margin, aren't these two
-- sides of the same coin? can we consolidate and combine?"): at most a percent of the usual price until
-- then, beside a Min margin that only filtered the list. Of 1,141 resales in the deal log, 151 at 86% of
-- usual or under made less than 10% at the price they named (the next listing just above them): the
-- margin says what the player makes. One box, Min margin, is both since: this rule, and the list's filter
-- at the price each deal names (tabs/deals/core.lua, shown_deals). The percent is still said, never a gate.
-- The usual price used here is never below the vendor price.
-- market is today's market for the item, from its listings
-- just read (market_now; nil when they say nothing). The usual price is a slow average of past days,
-- and after Forever launched prices fell faster than it follows: a material listed by hundreds at
-- one price showed as "4% of usual", and a "deal" bought there could only be relisted at a loss.
-- When today's market is lower, the deal is judged against it instead, and the reason is 'market'.
function M.judge(unit_price, usual, vendor, days, margin, min_profit, market)
    vendor = vendor or 0
    if not unit_price or unit_price <= 0 then
        return
    end
    local reference = usual and usual > 0 and max(usual, vendor) or nil
    if vendor > 0 and unit_price < vendor then
        if vendor - unit_price >= min_profit then
            return 'vendor', vendor - unit_price, reference and tp.round(100 * unit_price / reference) or nil
        end
        return
    end
    if not reference or (days or 0) < MIN_DAYS then
        return
    end
    local reason = 'usual'
    if market and market > 0 and max(market, vendor) < reference then
        reference, reason = max(market, vendor), 'market'
    end
    -- (resold on the player's faction's house, whichever house is open: its cut)
    local profit = outcomes.after_cut(reference, 'faction') - unit_price
    local pct = 100 * unit_price / reference
    if profit * 100 >= margin * unit_price and profit >= min_profit then
        return reason, profit, tp.round(pct)
    end
end

-- today's market for one item, from its listings. The units at the cheapest price
-- are the possible deal; the market is what the units above it ask: the middle price of their
-- cheapest quarter (MARKET_NOW_SHARE). Hundreds listed just above the cheapest price make that the
-- market; a few cheap units next to a normal market do not (price history's market price uses the
-- cheapest 5%, where 2 cheap units in a small listing already set it).
-- Review:
-- - finding 1: a price that 3 or more sellers ask is the market, whatever is listed above it. It
--   was only checked when nothing was listed above, so 80 units from 6 sellers at 2s 10c next to one
--   at 22s were a "deal".
-- - finding 4: fewer than 3 units above the cheapest price are not a market. Two cheap listings 1c
--   apart, nothing else, hid a deal that adding 100 units at the usual price showed.
-- cheapest: the cheapest unit price; sellers: how many sellers ask it (0 when not known); others:
-- {price, units} of the units above it, any order (sorted here); total: their units. nil when the
-- listings say nothing more: one cheap auction alone is judged against the usual price, as before.
-- Trade Prince (2026-11-27): buyable, true when the units at the cheapest price are a lot the player can buy
-- out (market_now): then they are the deal, not the market, however many sellers ask it.
MARKET_NOW_SHARE = .25
MARKET_SELLERS = 3
MARKET_MIN_UNITS = 3
function M.rest_market(cheapest, sellers, others, total, buyable)
    if sellers >= MARKET_SELLERS and not buyable then
        return cheapest
    end
    if total < MARKET_MIN_UNITS then
        return
    end
    sort(others, function(a, b) return a.price < b.price end)
    local middle = ceil(max(1, ceil(total * MARKET_NOW_SHARE)) / 2)
    local seen = 0
    for _, other in ipairs(others) do
        seen = seen + other.units
        if seen >= middle then
            return other.price
        end
    end
end

-- today's market from records just read (one item, every version of its name read; the player's own
-- left out). Costs no request: the Deals tab reads a candidate's auctions anyway, and a search has read
-- them.
-- Trade Prince (2026-11-27): the owner, of an Imperial Plate Belt with 4 at 1g 43s, then 4 at 2g, 2 at 3g 20s
-- and 15 at 3g 75s, which buyers pay 2g 65s for and 15 of sell a day: it left the Deals table when Blackwater
-- was unticked, while the side panel said "Resell +47s" ("I would expect a deal to be both buying the 4
-- cheapest ones and reselling at 2g"). The 4 auctions counted as 4 sellers (a gear auction is one row each),
-- so 1g 43s was the market and the resale made nothing, while the panel posted under the next listing. A deal
-- is every unit at its price up to what sells in LOT_DAYS (lot_most): when the units at the cheapest price are
-- no more than that, buying them out is the deal and the listings above are the market. More than that, or an
-- item whose sales are not known, and a price 3 or more sellers ask is the market, as before (: 80 from
-- 6 sellers at 2s 10c).
function M.market_now(records)
    local cheapest, item_id, key
    for _, record in ipairs(records or empty) do
        if not record.own and (record.buyout_price or 0) > 0 then
            local unit = ceil(record.unit_buyout_price)
            if not cheapest or unit < cheapest then
                cheapest = unit
            end
            -- (and its price key: what sells, gear with an ending by its ending, since 2026-11-30)
            item_id, key = item_id or record.item_id, key or record.price_key
        end
    end
    if not cheapest then
        return
    end
    local others, total, sellers, at_cheapest = {}, 0, 0, 0
    for _, record in ipairs(records) do
        if not record.own and (record.buyout_price or 0) > 0 then
            local unit = ceil(record.unit_buyout_price)
            local units = history.record_units(record)
            if unit > cheapest then
                tinsert(others, {price = unit, units = units})
                total = total + units
            else
                sellers = sellers + max(1, record.seller_count or 1)
                at_cheapest = at_cheapest + units
            end
        end
    end
    local sold = item_id and prices.sold_per_day(key, item_id)
    local buyable = sold and sold > 0 and at_cheapest <= lot_most(key, item_id)
    return rest_market(cheapest, sellers, others, total, buyable)
end

-- Trade Prince: our data's market of the latest hour on this house is today's market too, by the same
-- rule: the lower of it and market (today's market as read from listings; nil: none) when price is at
-- or under it, and needs no Full scan. It is what keeps a Deals round short: an item at the price the
-- whole market has moved to is not opened (prices.recent says how much that saves). Second value: our
-- data's market, when it counted. The Search tab's deals figure goes by it too (tabs/search/results.lua).
function M.with_data_market(market, price, price_key, item_id)
    local recent = price_key and prices.recent(price_key, item_id)
    if recent and price <= recent then
        return market and min(market, recent) or recent, recent
    end
    return market
end

-- usual price, vendor price, days of history; nil when the client has not loaded the item yet
-- (fifth: how many stack in one, for the lot: deal_lot)
-- Runs for every item whose price changed (all of them in a Deals tab's first round), so it builds no
-- tables: the vendor price straight from the game, the history from its cache.
-- the Sniper is for making money, so
-- - gray (poor) items are never a deal: "gray items definitely cannot be in the sniper". They get
--   no usual price and no vendor price, so judge finds nothing, below vendor price included.
-- - the days counted are days of complete looks only (history.value_and_complete_days), so a usual
--   price resting on a few old asking prices cannot make a deal.
POOR = 0
-- the most days of complete looks any item has, seen while judging
-- items (no extra work), for the Deals tab's notice of how far the price history is from MIN_DAYS
-- (history_notice there)
history_days = 0
function M.history_days_seen()
    return history_days
end
function M.item_facts(key, item_id)
    local name, _, quality, _, _, _, _, stack, _, _, sell_price = GetItemInfo(item_id)
    if not name then
        -- the game drops item data now and then; Trade Prince's own saved item list still has the vendor price
        info.request_item(item_id)
        local saved = info.item_info(item_id)
        if not saved then
            return
        end
        quality, sell_price, stack = saved.quality, saved.sell_price, saved.max_stack
    end
    if quality == POOR then
        return nil, 0, 0
    end
    -- Trade Prince: what an item is measured against is the price layer's to say (core/price.lua,
    -- reference): our data's usual price on this house, or your scans' where they rest on more days;
    -- nothing for an item that is not selling while "Only what sells" is ticked; and what buyers paid
    -- when that is less. The fourth value says which: 'data', 'scan' or 'sale'. history_days counts
    -- days of Full scans only, as the notice about them says.
    local usual, days, source = prices.reference(key, item_id)
    if source == 'scan' and days > history_days then
        history_days = days
    end
    return usual, sell_price or 0, days, source, stack
end

-- the player's settings: the least margin, a percent of the price, and the least profit (the Deals tab's
-- two boxes)
function M.settings()
    return tp.account_data.sniper_margin or 0, tp.account_data.sniper_profit
end

-- The Deals tab's Show dropdown, as saved: the ways a deal pays (ways) and the tags (tags) unticked in it,
-- each way or tag -> true (account_data.deals_hidden). What is hidden is saved, so a way or tag added later
-- shows. The tags only filter the Deals table; the ways count here too (way_off).
function M.hidden()
    local data = tp.account_data
    local h = data.deals_hidden
    if type(h) ~= 'table' then
        h = {}
        data.deals_hidden = h
    end
    h.ways = type(h.ways) == 'table' and h.ways or {}
    h.tags = type(h.tags) == 'table' and h.tags or {}
    -- Skip unticked by default (0.10, item 17, decision 32: "26 of 34 rows were Skips"), once for every account, one from
    -- before 0.10 too (deals_skips_default marks it done: a Skip ticked again stays ticked). Until 2026-12-03 a link of
    -- the Deals tab's own hid them for the session, beside this box (the owner: "we already have this filter in the
    -- "Show" dropdown")
    if not data.deals_skips_default then
        data.deals_skips_default = true
        h.tags.skip = true
    end
    -- the settings page's own switches for disenchanting and Blackwater (until 2026-11-24) are the
    -- dropdown's ticks now: what was switched off there stays off
    for _, way in ipairs{'disenchant', 'blackwater'} do
        if data['deals_' .. way] == false then
            h.ways[way] = true
        end
        data['deals_' .. way] = nil
    end
    -- Blackwater is Arbitrage since 0.10.1 (show_key): at the normal house, where every Show was set until then, the same
    -- deals; what was unticked stays unticked
    if h.ways.blackwater ~= nil then
        h.ways.arbitrage = h.ways.arbitrage or h.ways.blackwater
        h.ways.blackwater = nil
    end
    return h
end

-- Show's key for a deal's way (0.10.1): a way sold at an auction house is Resell at the house open and Arbitrage at the
-- other kind (core/outcomes.lua, carried); vendor and disenchant their own. A way is kept by the house it sells at
-- ('resell' the normal house's, 'blackwater' Blackwater's), what Show ticks by what it is to the player where they stand.
function M.show_key(kind)
    if kind == 'resell' or kind == 'blackwater' then
        return outcomes.carried(kind) and 'arbitrage' or 'resell'
    end
    return kind
end

-- Trade Prince (2026-11-24): a way of making money unticked in the Show dropdown does not count. The
-- owner: "if Blackwater is disabled in the show dropdown then we don't just filter the item out but
-- we rather disable Blackwater as an option, i.e. an item still might be a resell opportunity even
-- if it would be better priced at Blackwater". Until then an unticked way hid the deals that paid
-- best by it, and the settings page had a switch of its own that did what the owner asks (two of
-- them, for disenchanting and Blackwater): now the two are one (hidden, above).
-- Since 2026-11-25 (the owner: "what is selected in 'show' should never block any deals, just
-- filter") the Deals rounds judge with every way (every_way below): a deal kept by any way stays kept,
-- and the table shows it by its best ticked way, or not at all (tabs/deals/core.lua: shown_deals,
-- show_ways). Ticking a way back shows what it pays at once, with no round in between.
-- (read for every item of a round: three lookups, no table made). way: a deal's way ('resell', 'vendor', 'disenchant',
-- 'blackwater'), asked by its Show key (show_key)
local ways_read
function M.way_off(way)
    if not ways_read then
        ways_read = true
        hidden() -- (once: what the settings page's own switches had off is taken over)
    end
    local h = tp.account_data.deals_hidden
    local ways = type(h) == 'table' and h.ways
    return type(ways) == 'table' and ways[show_key(way)] == true
end

-- Trade Prince (step 2 of the 0.3 plan): a listing is also a deal when disenchanting it pays: its
-- materials (core/outcomes.lua) bring min_profit or more over its price, and the character can
-- disenchant it (or the game does not say). Off with the Deals setting for it.
function M.judge_disenchant(unit_price, item_id, min_profit, every_way)
    if not every_way and way_off('disenchant') or not unit_price or unit_price <= 0 then
        return
    end
    local de = outcomes.disenchant(item_id)
    if not de or outcomes.can_disenchant(item_id) == false then
        return
    end
    local profit = de.value - unit_price
    if profit >= min_profit then
        return 'disenchant', profit, nil
    end
end

-- Trade Prince (2026-11-23): a listing is also a deal when carrying it to Blackwater, the neutral house,
-- pays: what it sells for there after that house's cut (core/outcomes.lua, blackwater_each) brings
-- min_profit or more over its price. Plain items only. Off with the Deals setting for it.
function M.judge_blackwater(unit_price, item_id, min_profit, price_key, every_way)
    if not every_way and way_off('blackwater') or not unit_price or unit_price <= 0 or (price_key and not prices.plain(price_key)) then
        return
    end
    local each = outcomes.blackwater_each(item_id)
    if each and each - unit_price >= min_profit then
        return 'blackwater', each - unit_price, nil
    end
end

-- Trade Prince: the best of judge's answer, disenchanting and Blackwater, by profit; under vendor price
-- stays a vendor deal (certain). Of the ways that count (way_off): with selling to a vendor unticked,
-- a listing under vendor price is judged as a resale like any other; with reselling unticked, only
-- what a vendor, disenchanting or Blackwater brings is left.
-- every_way: the ways unticked in Show count too (the Deals rounds: a deal is kept by any way)
function M.judge_outcomes(unit_price, usual, vendor, days, margin, min_profit, market, item_id, price_key, every_way)
    local reason, profit, pct = judge(unit_price, usual, vendor, days, margin, min_profit, market)
    if reason == 'vendor' and not every_way and way_off('vendor') then
        reason, profit, pct = judge(unit_price, usual, 0, days, margin, min_profit, market)
    end
    if reason == 'vendor' then
        return reason, profit, pct
    elseif reason and not every_way and way_off('resell') then
        reason, profit, pct = nil, nil, nil
    end
    -- (no tables: this runs for every item of a round, thousands in the first)
    local other, gain = judge_disenchant(unit_price, item_id, min_profit, every_way)
    if other and (not reason or gain > profit) then
        reason, profit, pct = other, gain, nil
    end
    other, gain = judge_blackwater(unit_price, item_id, min_profit, price_key, every_way)
    if other and (not reason or gain > profit) then
        reason, profit, pct = other, gain, nil
    end
    return reason, profit, pct
end

-- Trade Prince (2026-11-25, roadmap 0.3 item 7): trade goods by the lot. The minimum profit (the player's
-- Min profit) is what buying the deal's lot must bring, not each unit: the units its buy bar
-- starts at, which for a trade good is every unit at a deal price up to a stack
-- (buy_bar.show_commodity, whole_deal) and for gear the one auction a click buys. The profit was
-- counted for one unit, so a stack of cheap cloth a few copper under its price was never a deal
-- however many there were (the owner, 2026-11-24: "flipping cheap cloth for example could be very
-- profitable but the margins would be slim"). Each unit still has to make its share of the minimum
-- over a whole stack (judge_record, each), so a lot is not padded out with units that pay a copper.
-- Gear stacks to one: nothing changes for it, nor for disenchanting, which is gear's alone.
--   deal_lot, deal_lot_cost   on a trade good's deal: the units of its lot, and what they cost in all
--                             (set_lot, whenever the units it offers change)
-- Up to a stack until 2026-11-26, when the owner's /prince test found SAF-T Jumbo Dynamite with 31 listed at
-- the deal's price counted as a lot of 20 ("There are actually 31 in stock for this item despite the table
-- showing 20"). Since then every unit at a deal price, up to what sells in LOT_DAYS (Trust's horizon: two
-- days of the item's sales a day), and never fewer than a stack: a busy item's whole offer counts, a slow
-- item's lot is what it was, and no lot runs to thousands of cloth that would take a week to sell. The sales
-- are the item's on the player's own house for every way: a deal's way is judged after its lot (check_item), so
-- a Blackwater resale's lot is capped by them too (Blackwater's own sales would be stricter: not done).
M.LOT_DAYS = 2
-- (price_key first, as the price layer's: an ending's lot by its own sales, since 2026-11-30; it was the item's
-- every ending together, 61 a day where the ending sold a few a week)
function M.lot_most(price_key, item_id)
    local stack = max(1, (info.item(item_id) or empty).max_stack or 1)
    local sold = item_id and prices.sold_per_day(price_key, item_id)
    return max(stack, floor((sold or 0) * LOT_DAYS))
end
-- deal_lot_above: the price the lot's resale posts above (tabs/deals/core.lua, next_listing; 0.11.3): its dearest unit's,
-- or a copper under it where units at that price are left past the lot, so those count as the next listing up (what
-- the Sell tab would post under once the lot is bought: core/post_price.lua)
function M.set_lot(record, tiers)
    local most = lot_most(record.price_key or record.item_key, record.item_id)
    local left, cost, above = most, 0, nil
    for _, tier in ipairs(tiers or empty) do
        local count = tier.count or 1
        local n = min(left, count)
        cost, left = cost + n * ceil(tier.unit_buyout_price), left - n
        above = ceil(tier.unit_buyout_price) - (n < count and 1 or 0)
        if left <= 0 then
            break
        end
    end
    record.deal_lot, record.deal_lot_cost, record.deal_lot_above = most - left, cost, above
end
-- what the lot brings when one unit at the deal's own price brings each (the dearer units of the lot
-- bring less); each itself without a lot (asked for every row of the Deals table: nothing is built)
function M.lot_profit(record, each)
    local lot = record.deal_lot
    if not lot or lot <= 1 then
        return each
    end
    return lot * (each + ceil(record.unit_buyout_price)) - record.deal_lot_cost
end
-- Whether a deal makes the player's minimum: by its lot; the rest of a deal the player bought from (deal_rest)
-- unit by unit, each its share of the minimum over a stack, as a unit of a lot is. (2026-11-26, the owner: 53 were
-- listed at a deal's price, and after buying part of them "the deal disappeared and I only discovered when I was
-- about to post them that 3 still remained at the deal price": what was left was judged as a deal of its own,
-- its lot of 3 under Min profit. The minimum is whether a deal is worth starting; once started, its units at its
-- price stay offered.)
function M.meets_minimum(record, profit, min_profit)
    if record.deal_rest then
        local stack = max(1, (info.item(record.item_id) or empty).max_stack or 1)
        return profit >= min_profit / stack
    end
    return lot_profit(record, profit) >= min_profit
end

-- the least one unit at the deal's own price must bring for its lot to bring min_profit
local function unit_floor(record, min_profit)
    local lot = record.deal_lot
    if not lot or lot <= 1 then
        return min_profit
    end
    return (min_profit + record.deal_lot_cost) / lot - ceil(record.unit_buyout_price)
end

-- A record (an auction read, or a deal found) judged by the rule: why it is a deal, its profit and its %
-- of usual (judge_outcomes); nil when it is none. market: today's market (nil: the one a deal was found
-- with); each: one unit alone, as a unit of a deal's lot is judged (its share of the minimum over a
-- stack); every_way: by the ways unticked in Show too (judge_outcomes)
function M.judge_record(record, market, each, every_way)
    local usual, vendor, days, _, stack = item_facts(record.price_key or record.item_key, record.item_id)
    if usual == nil and vendor == nil then
        if not record.deal_key then
            return
        end
        -- a deal already found keeps the facts it was judged with while the game reloads the item
        -- (without this, every deal could vanish from the table at once and come back later)
        usual, vendor, days = record.deal_history, record.deal_vendor, record.deal_days
    end
    local margin, min_profit = settings()
    -- (the rest of a deal the player bought from, deal_rest, is judged unit by unit too: meets_minimum)
    local least = (each or record.deal_rest) and min_profit / max(1, stack or 1) or unit_floor(record, min_profit) -- Trade Prince: by the lot
    -- a deal already found is judged again (shown_deals) with the market it was found with
    return judge_outcomes(ceil(record.unit_buyout_price), usual, vendor, days, margin, least, market or record.deal_market, record.item_id, record.price_key or record.item_key, every_way) -- Trade Prince: and disenchanting, Blackwater
end

-- Only the units of a deal that are each a deal by themselves stay in tiers (judge_record, each); every_way as there.
-- The Deals tab's rounds, its Show and its read of a deal picked, and every tab's sheet (judge_listed) keep them by it.
function M.keep_deal_units(tiers, market, every_way)
    for i = #tiers, 1, -1 do
        if not judge_record(tiers[i], market, true, every_way) then
            tremove(tiers, i)
        end
    end
end

-- A listing judged as a deal by its lot, the one way a deal is judged wherever it is seen (0.11.3; the owner, 2026-12-07:
-- "we shouldn't have the deals tab name one price and the sell tab name another price ... They should not implement these
-- definitions in parallel but should both derive directly from a shared core implementation"): of tiers, the item's other
-- sellers' auctions at its price and over, cheapest first, the units that are each a deal (keep_deal_units) make a trade
-- good's lot (set_lot), and the listing is judged by that lot (judge_record): why it is a deal, its profit, its % of usual.
-- every_way as judge_record. The Deals tab's rounds and Show judge by it, and every tab's sheet (judge_listed).
function M.judge_lot(record, tiers, market, every_way)
    keep_deal_units(tiers, market, every_way)
    if record.commodity and tiers[1] then
        set_lot(record, tiers)
    end
    return judge_record(record, market, nil, every_way)
end

-- A row of any other tab judged as the Deals table judges a deal (judge_lot), from what is listed of its item: records, its
-- auctions as read (the player's own left out here), nil when none were read. Today's market from them (market_now) and our
-- data's latest hour (with_data_market, as a round's list is judged before an item is opened), the lot from the units at
-- the row's price and over. A fast search's row (info.browse_record: every unit of an item at its cheapest price) says
-- nothing of either and is left out: two endings of one name read fast gave a market from the dearer one's cheapest.
-- On record: deal_market and the lot's fields (set_lot); returns judge_record's three values.
-- Until 0.11.3 another tab's sheet judged a row against the usual price alone, Min profit by one unit: of the deal log's
-- 12,192 deals shown, 3,278 were trade goods whose lot made Min profit and one unit did not, which the Deals table called
-- Good (795) or Maybe (1,427) and the Search tab's sheet a Skip, "Under your Min profit"; and Search's Deals figure counted
-- a trade good by a stack's share of it, a third way. (2026-12-07)
local function cheaper_unit(a, b) return a.unit_buyout_price < b.unit_buyout_price end
function M.judge_listed(record, records)
    record.deal_lot, record.deal_lot_cost, record.deal_lot_above, record.deal_market = nil, nil, nil, nil
    local price = ceil(record.unit_buyout_price or 0)
    if price <= 0 then
        return
    end
    local read = {}
    for _, other in ipairs(records or empty) do
        if not other.fast then
            tinsert(read, other)
        end
    end
    local market = with_data_market(market_now(read), price, record.price_key or record.item_key, record.item_id)
    local tiers = {}
    if record.commodity then
        for _, other in ipairs(read) do
            if not other.own and (other.buyout_price or 0) > 0 and ceil(other.unit_buyout_price) >= price then
                tinsert(tiers, other)
            end
        end
        sort(tiers, cheaper_unit)
    end
    record.deal_market = market
    return judge_lot(record, tiers, market)
end
