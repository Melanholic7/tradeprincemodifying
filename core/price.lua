select(2, ...) 'tp.core.price'

local tp = require 'tp'
local history = require 'tp.core.history'
local market = require 'tp.core.market'
local scan_sales = require 'tp.core.scan_sales'
local tsm = require 'tp.core.tsm'

-- (the price lookups are on the Search tab's sort path: these are read once, not through the module's
-- environment on every call)
local type, floor, time = type, floor, time

-- Trade Prince: the price layer. One place decides which number counts as an item's usual price, and
-- what is known of its sales, from three sources, in this order:
--   our data    (core/market.lua) every listing of every EU auction house, hour by hour, from
--               Blizzard's API through the collector on Pluto: the market of each item and ending on
--               each house, and the sales seen (listings gone before they could run out); the private build's
--   your scans  (core/history.lua) the player's Full scans and looks, per ending
--   TSM         (core/tsm.lua, since 2026-12-02, decision 23) TradeSkillMaster's prices for this house and its users'
--               sales over the region, from the player's own TSM; plain items only. After our data for the usual
--               price, and after both for what sells: where neither has an item, and in the public build in place
--               of our data (the owner: "the private release using both our private data collected on pluto as well
--               as the TSM data + scans where useful and for the public they will only use TSM data + scans")
-- Until 2026-11-25 TSM's and Goldwright's files were the sources; the owner: "remove dependencies now
-- and get the most out of our own data instead". Our data began on 2026-11-25 and is thin at first:
-- every figure says what it rests on, and your scans stand in where they rest on more.
--
-- The usual price (usual): our data's mean daily market on this house, unless your scans rest on more
-- days. Every part of the addon goes by it: the Sniper through reference, and through history.value,
-- which asks here, the Search tab's percent and its filters, the percent on tooltips and recipe
-- costs, the Sell tab's percents and the price it suggests when nothing is listed, and disenchant
-- values. history.own_value is your scans alone (the panel's "your usual"; the public API too).
--
-- What the Sniper measures an item against is decided here too (reference): the usual price, unless
-- the item is not selling or buyers paid less than sellers ask.
--
-- Measured 2026-11-30 (tools/calibrate, H; the rivals' ways beside ours, docs/rivals): the usual price is what
-- sellers ask, and alone it ran 1.22 times what buyers paid the next day at the median (gear 1.27, trade goods
-- 1.01). The Deals rule lowers it to what buyers paid and to the latest market (core/deal_rule.lua, judge), and
-- there it was 1.01 times, off by 13.4%, with 80% of the deals it flagged reselling at a profit, the same whether
-- the days are averaged (as here) or their median taken (80.4%); Forever Profiteer's median of daily lows read 0.92
-- times and flagged half as many. So the mean stays; whether the lower of 7 and 30 days does better waits on 30
-- days of the collector (it began 2026-11-25).

-- whether our data is loaded, for this region and ruleset, and not too old
function M.data_active()
    return market.data() ~= nil
end

-- whether TSM's prices are in use: TSM loaded, with prices for this house, and not too old (core/tsm.lua)
function M.tsm_active()
    return tsm.data() ~= nil
end

-- Whether sale figures can be asked for at all: our data or TSM's in use, or two Full scans compared
-- (core/scan_sales.lua). An item's own may still be nil: too few of its listings have ended yet to say
-- (market.ENOUGH_EVENTS), and TSM has none of it.
function M.sales_known()
    return data_active() or tsm_active() or scan_sales.known()
end

-- Words that name what our data alone gives (the hours; Blackwater's, since 0.10, by blackwater_words), and the same
-- without it: the public build never has it (2026-11-29), so what it shows never names it. A function that says the
-- one or the other as the words are shown (a tip, a column's header).
function M.data_words(with, without)
    return function()
        return data_active() and with or without
    end
end

-- Blackwater, the neutral house (0.10, the roadmap's public version, item 5: "Blackwater without our data"): an item
-- there, plain items only, as core/market.lua's blackwater gives it (its price there, the price counted, which that is,
-- what sells there): our data's, else what the player's own Full scans made there have seen (core/scan_sales.lua,
-- blackwater: their pairs kept apart from the faction house's, so its sales are Blackwater's own; the price counted is
-- what buyers paid there, basis 'sold'). nil where neither has the item there. The Blackwater way and verdict
-- (core/outcomes.lua, blackwater_each), the sheet's Prices (core/item_facts.lua) and the tooltip all ask here.
function M.blackwater(item_id)
    return market.blackwater(item_id) or scan_sales.blackwater(item_id)
end

-- whether anything says what sells at Blackwater: our data in use, or a pair of the player's own Full scans compared
-- there. What offers Blackwater (the Deals tab's Show, the settings' row, the tooltip's line) asks it.
function M.blackwater_known()
    return data_active() or scan_sales.known('neutral')
end

-- Words that name Blackwater, and the same without: as data_words, by whether anything says what sells there
-- (blackwater_known)
function M.blackwater_words(with, without)
    return function()
        return blackwater_known() and with or without
    end
end

-- What Only what sells needs, in words (the Deals tab's box and the settings' row): what sells comes from our
-- data while it is in use, else from two Full scans (core/scan_sales.lua; the public build has only those)
function M.sells_needs()
    if data_active() then
        return 'What sells comes from the Trade Prince data.'
    elseif tsm_active() then
        return 'What sells comes from your Full scans, else TradeSkillMaster.'
    end
    return 'Needs two Full scans 15 minutes to 2 hours apart.'
end

-- What sells, for a price key (market.sales' table): our data's, else what the player's own Full scans have seen
-- (Trade Prince without our data, 2026-11-26: the owner's public version), else TSM's (core/tsm.lua: its share and
-- sales a day put on the rule's scale, plain items only). Everything that asks goes by any of them; 'where' says
-- which ('house', 'region', 'scans' or 'tsm'). The scans before TSM: they are this house's, counted the way the rule
-- was fit, and TSM's share ranked one posting's sale less sharply than ours (core/tsm.lua's header).
-- The key first and needed, as every figure of this layer (2026-11-30: without one, the item's every key
-- together, which read every ending of gear as one where a caller forgot its key): nil without a key.
local function sales_of(price_key, item_id)
    if type(price_key) == 'string' then
        return market.sales(item_id, price_key) or scan_sales.sales(item_id, price_key) or tsm.sales(item_id, price_key)
    end
end
M.sales_of = sales_of

-- a price key without an ending: "2589:0" (not "4575:of the wolf")
M.plain = market.plain

-- The usual price of an item, in copper per item.
-- Returns the price, how many days of history it rests on, and where it comes from: 'data' (our
-- data), 'tsm' (TSM's market value, where our data has none) or 'scan' (your scans). nil, 0 when none has one.
-- item_id is read from the price key when not given. Your scans win when they rest on more days.
local data_usual
function M.usual(price_key, item_id)
    local value, days, source = data_usual(price_key, item_id)
    local own, own_days = history.value_and_complete_days(price_key)
    if value and not (own and own_days > days) then
        return value, days, source
    end
    return own, own_days or 0, own and 'scan' or nil
end

-- Trade Prince (2026-11-29): what a thin item's bait line is drawn from (history.bait_line) when too few units
-- are listed for a market of their own: our data's market of now, else the usual price. It was our data's alone,
-- so without it (the public build) a listing at 10c under a robe at 2g counted as the price to undercut, and
-- Cancel undercut offered to cancel a fair auction. The usual price only when it
-- rests on past days: today's own look is the very listings the line is drawn over, bait and all.
function M.bait_known(price_key, item_id)
    local now = market.recent(price_key, item_id) or tsm.recent(price_key, item_id) or data_usual(price_key, item_id)
    if now then
        return now
    end
    local own, days = history.value_and_days(price_key)
    if own and days > 0 then
        return own
    end
end

-- Our data's answer for a price key, else TSM's (and which: 'data' or 'tsm'), kept while the data stays the same:
-- history.value asks for every row a Search sort compares, and a lookup through two modules cost 1.7 µs a call
-- against 0.03 for the cached price (measured 2026-11-19: a fifth of a second more to sort 5,000 rows). Started over
-- when other data is read, and every minute for its age (hours, so a minute late changes nothing).
local known, known_for = {}, {}
function data_usual(price_key, item_id)
    if type(price_key) ~= 'string' then
        return
    end
    local now, generation, tsm_generation = floor(time() / 60), market.generation(), tsm.generation()
    if known_for.now ~= now or known_for.generation ~= generation or known_for.tsm ~= tsm_generation then
        known, known_for = {}, {now = now, generation = generation, tsm = tsm_generation}
    end
    local found = known[price_key]
    if found == nil then
        item_id = item_id or tonumber(strmatch(price_key, '^(%d+):') or '')
        local value, days = market.usual(price_key, item_id)
        local source = 'data'
        if not value then
            value, days = tsm.usual(price_key, item_id)
            source = 'tsm'
        end
        found = value and {value, days, source} or false
        known[price_key] = found
    end
    if found then
        return found[1], found[2], found[3]
    end
end

-- Today's market for an item: the latest hour's market on this house (market.recent: while the data
-- counts as today's, and with market.DEPTH_UNITS or more listed), else TSM's latest snapshot's (tsm.recent),
-- in copper per item; nil otherwise.
--
-- Why the Sniper needs it (measured on the developer's realm, 2026-11-15, 11 days after launch):
-- prices were falling, and the lowest listing of 1,217 of 6,432 items was at or under 60% of the
-- 14-day market value. Against the lower of the two values only 13 were. The rest were not deals,
-- just where the market had gone, and each would have cost a request to find that out.
function M.recent(price_key, item_id)
    return market.recent(price_key, item_id) or tsm.recent(price_key, item_id)
end

-- The cheapest listed at the player's own faction's house in our data's latest file, units far under the rest (bait)
-- skipped (market.item; an ending's versions as one), in copper per item; nil without our data or a listing. What a
-- deal carried there from Blackwater, its Arbitrage, is posted under (tabs/deals/core.lua, resale_of; 0.11.1), as
-- Blackwater's cheapest caps a deal carried the other way (market.blackwater). By our data alone: without it the
-- player's own scans of that house are as old as their last visit there, so the public build leaves it uncapped.
function M.listed_low(price_key, item_id)
    local e = market.item(price_key, item_id)
    local low = e and e.lowest
    return low and low > 0 and low or nil
end

-- the days of daily markets a usual price needs before it is more than a few asking prices (trend; the side
-- panel's "thin")
M.ENOUGH_DAYS = 3

-- 2026-11-23: how today's market stands against the usual price, as a share (-.15 is 15% under it),
-- or nil. Only from a market that counts as today's (recent) and a usual price of ENOUGH_DAYS. The
-- tooltip's Sold for line and the Deals tab's "falling" reason (tabs/deals/core.lua).
function M.trend(price_key, item_id)
    local now = recent(price_key, item_id)
    local usual, days = data_usual(price_key, item_id)
    if now and usual and usual > 0 and (days or 0) >= ENOUGH_DAYS then
        return now / usual - 1
    end
end

-- What the prices of the moment rest on, as a word: it changes when the data comes or goes, or stops
-- counting as today's (the Sniper judges items again then)
function M.state()
    return format('%s:%s:%s:%s', tostring(market.snapshot()), tostring(market.fresh()), tostring(tsm.snapshot()), tostring(tsm.fresh()))
end

-- How old our data is, else TSM's prices, in seconds; nil when neither is in use, or TSM's does not say how old
-- (core/tsm.lua). Whoever says how old the prices are words it from here (the window's title row, the Deals tab), and
-- names where they come from by source_name: 'data', 'tsm' or nil.
function M.source_name()
    return data_active() and 'data' or tsm_active() and 'tsm' or nil
end
function M.source_age()
    local source = source_name()
    if source == 'data' then
        return market.age()
    elseif source == 'tsm' then
        return tsm.age()
    end
end

-- The line for the Sniper when our data or TSM's is in use but too old to say what today's market is: more
-- items then need opening, and rounds get slow. nil while it is fresh, or of an age not known.
function M.stale_notice()
    local age = source_age()
    if not age or age < market.RECENT_SECONDS then
        return
    end
    if source_name() == 'tsm' then
        return 'TSM\'s prices are ' .. market.age_text(age, true) .. ' old, so more items need checking. /reload reads newer ones once its app has them.', 'data'
    end
    return 'The prices are ' .. market.age_text(age, true) .. ' old, so more items need checking. /reload reads the newest the fetch has brought.', 'data'
end

-- What sells, for a price key: sales a day, and the share of listings that sell (0 to 1). nil when too few of its
-- listings have ended to say (market.sales). Gear with an ending by its ending, as any item (2026-11-30: every
-- ending of the item together until then, while its price was its own).
function M.sold_per_day(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    return sales and sales.sold
end

function M.sale_rate(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    return sales and sales.rate
end

-- how many of its listings have ended, which sale_rate rests on (outcomes.shrunk_share); nil as sale_rate
function M.sale_events(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    return sales and sales.events
end

-- What a share resting on few ended listings is drawn toward (outcomes.shrunk_share, measured there): TSM's share for
-- the item on the rule's scale, when what sells comes from our data or the player's scans and TSM has the item; nil
-- otherwise (TSM's own figures are not drawn toward themselves, and the rule's .3 stands without TSM). A cached table's
-- field: nothing is built (the Deals table asks it for its rows).
function M.sale_prior(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    if sales and sales.where ~= 'tsm' then
        local own = tsm.sales(item_id, price_key)
        return own and own.rate
    end
end

-- Sales a day of an item and where the figure comes from ('house' or 'region'), for the logs: the
-- deal log keeps it with every deal, to be held against what is taken.
function M.sales_estimate(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    if sales then
        return sales.sold, sales.where
    end
end

-- Whether the item is selling: some of its listings sold while enough ended to tell. true or false;
-- nil when there is nothing to go by yet. Unknown is not "not selling": in the first days of our data
-- most items have too few ended listings to say, and they keep their usual price.
function M.sells(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    if sales then
        return sales.sold > 0
    end
end

-- What the item was actually paid for: the average price of its sales seen, in copper per item. nil
-- when none has sold, or too few ended to say. price_key: an ending's own sales, or the plain item's.
--
-- Asking prices can sit far above this. Seen in game, 2026-11-15, Cuergo's Treasure Map: 82 listed
-- at 6g 80s, the market value 2g 90s, and an average sale price of 76s with one in three listings
-- selling. Two at 70s looked like "10% of usual, 5g 76s profit each"; against the sale price they
-- are no deal at all.
function M.paid(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    return sales and sales.paid
end

-- What buyers paid of late: the last 72 hours' (our data, market.sales' paid3), else the scans' recent mean (scan_sales,
-- paid3); nil where neither knows (TSM has none). Shown beside Sold for on the sheet (core/item_facts.lua); a resale with
-- nobody else listing counts the lower of it and paid (core/post_price.lua, resale_paid).
function M.paid_recent(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    return sales and sales.paid3
end

-- What the Sniper measures an item against, in copper per item: the usual price, with two
-- corrections from what is known of sales. Returns the price, the days it rests on, and where it
-- comes from: 'data', 'tsm', 'scan', or 'sale'. The price is nil when there is none to go by.
--
-- The sale guard (the Sniper's "Only what sells" box): an item seen not selling (enough listings
-- ended, none sold) has no price to be measured against, so it can only be a deal below vendor
-- price. Its usual price is what sellers ask; nothing says a buyer ever paid it.
--
-- Whatever the box says, an item is measured against what buyers paid when that is less than what
-- sellers ask (paid has the case that showed why); the source is then 'sale'. Across the realm's
-- 6,072 listed items with a sale price on 2026-11-15, the sale price was at the median 96% of the
-- lowest listing and 77% of the 14-day market value: buyers pay about the lowest price asked.
--
-- Gear with a random ending ("of the Owl") by its own key, as any item (the owner, 2026-11-30: "I don't want any
-- differentiation of how we handle items and everything should be build on data"). Until then it had rules of
-- its own, after three deals of 2026-11-23 that did not hold up in game, each measured against what sellers
-- asked for that ending (Heroic Gauntlets of the Beast, 64% of an ending listed cheaper that morning; Carving
-- Knife of Frost Protection, "1% vs usual" against one seller asking 10g; Ranger Gloves of the Owl, "+1g 30s" at
-- 41s where the gloves sell for 46s): it was measured against what buyers paid for the item with any ending, or
-- this ending's own usual price when lower. That usual price was the next asking price to go wrong: on
-- 2026-11-30 the Deals tab was full of endings at a few silver "worth" gold (Defender Bracers of Frost
-- Protection at 7s 95c against 3g 39s, the mean of six days one of which had a listing at 49g 93s). Now an
-- ending's own sales name its price, as any item's do (market.sales, by the ending's name), and none of the
-- three would be a deal: the gloves and the knife by what that ending sold for, the gauntlets under the
-- cheaper one listed (the Deals tab's next listing). And what was paid is the lower middle of the days, not
-- the mean of every sale (tools/data/collect.py, lower_median).
function M.reference(price_key, item_id)
    local value, days, source = usual(price_key, item_id)
    if value and tp.account_data.sniper_sells_only ~= false and sells(price_key, item_id) == false then
        value, source = nil, nil
    end
    if value then
        local sale = paid(price_key, item_id)
        if sale and sale < value then
            value, source = sale, 'sale'
        end
    end
    return value, days, source
end

-- /prince price <item>: what the Sniper measures the item against, in plain words. Said from
-- reference's own answer: said from the usual price alone it told of a price the Sniper did not go by,
-- for an item the sale guard had taken out.
function M.report(price_key, item_id, money_text)
    local value, days, source = usual(price_key, item_id)
    local measured, _, measured_by = reference(price_key, item_id)
    local sales = sales_of(price_key, item_id)
    local lines = {}
    if source == 'data' then
        tinsert(lines, format('Usual price on this house: %s, the market of %d %s (prices %s old).', money_text(value), days,
            days == 1 and 'day: thin' or 'days', market.age_text(market.age())))
    elseif source == 'tsm' then
        local age = tsm.age()
        tinsert(lines, format('Usual price on this house: %s, TradeSkillMaster\'s market value (%s).', money_text(value),
            age and 'prices ' .. market.age_text(age) .. ' old' or 'TSM does not say how old'))
    elseif source == 'scan' then
        -- (said of our data only where it is there: the public build never has it, 2026-11-29)
        local why = ''
        if data_active() then
            why = ' The Trade Prince data has fewer days of it, or none.'
        elseif select(2, market.data()) ~= 'missing' then
            why = ' No Trade Prince data is in use (/prince data).'
        end
        tinsert(lines, format('Usual price from your own scans: %s.%s', money_text(value), why))
    end
    if not value then
        tinsert(lines, 'The Deals tab has no usual price for this item.')
    elseif measured_by == 'sale' then
        tinsert(lines, format('It sold for %s on average, less than that: the Deals tab compares with what it sold for.', money_text(measured)))
    elseif measured then
        tinsert(lines, 'The Deals tab compares with that.')
    else
        tinsert(lines, 'None of its listings sold while enough ended to tell, so with "Only what sells" ticked the Deals tab compares it with nothing: only a price under vendor is a deal.')
    end
    if sales then
        if sales.where == 'scans' then
            tinsert(lines, format('Sales seen in your Full scans: %s a day while you scanned, %d%% of listings sell (%d ended, the newest counting most).',
                market.sold_text(sales.sold), floor(sales.rate * 100 + .5), floor(sales.events + .5)))
        elseif sales.where == 'tsm' then
            tinsert(lines, format('Sales by TradeSkillMaster\'s users over the region: %s a day a house, %d%% of their auctions sell; counted as %s a day here and %d%% of listings.',
                market.sold_text(sales.tsm_sold), floor(sales.tsm_rate * 100 + .5), market.sold_text(sales.sold), floor(sales.rate * 100 + .5)))
        else
            tinsert(lines, format('Sales on %s: %s a day, %d%% of listings sell (%d ended in 14 days).', sales.where == 'region' and 'all EU houses' or 'this house',
                market.sold_text(sales.sold), floor(sales.rate * 100 + .5), sales.events))
        end
    elseif sales_known() then
        tinsert(lines, format('Too few of its listings have ended yet to say what sells (fewer than %d)%s.', market.ENOUGH_EVENTS,
            tsm_active() and ', and TradeSkillMaster has none of its sales' or ''))
    end
    return lines
end

-- An item's price a day over the last `range` days at a house (house: 'neutral' for Blackwater's, the normal house's when
-- nil): {{age = days ago, value}, ...}, the oldest first, and where it is from: 'market' (our data), 'scans' or 'both';
-- nil when neither has a day in the range. The sheet's price chart draws it (core/item_facts.lua, chart_spec).
-- Each day is our data's where it has one, else your scans' (0.10.1, 2026-12-04: the owner, of Rugged Leather's chart,
-- "how can we know how many Rugged Leather sold today, so far, but not the price? There is price data missing for the
-- "here" category both for Nov 28 and Today": the line was your scans' days, as they had more of them, and the bars our
-- data's, so a day your scans missed had sales and no price). From 2026-12-02 until then the whole line was the one
-- source with more days in the last 30, so each range drew one line (the owner, of a Skinning Knife whose 7 days were
-- our data's at 29s today and its 30 days their scans' at 2s 55c: "this is not intuitive"); a day at a time keeps that,
-- the same day the same price in both ranges. Our data's day is its middle hour by the units listed (tools/data/collect.py,
-- middle), your scans' the cheap end of what they read that day: both what sellers ask, not what sold.
local none = {}
local function within(points, days)
    local list, seen = {}, {}
    for _, point in ipairs(points or none) do
        if point.age >= 0 and point.age < days and point.value and point.value > 0 and not seen[point.age] then
            seen[point.age] = true
            tinsert(list, {age = point.age, value = point.value})
        end
    end
    sort(list, function(a, b) return a.age > b.age end)
    return list
end
function M.history_days(price_key, item_id, range, house)
    local which = house == 'neutral' and 'neutral' or nil
    local own = {}
    local today = history.today()
    for _, point in ipairs(history.data_points(price_key, which) or none) do
        tinsert(own, {age = today - point.day, value = point.value})
    end
    -- today's own price, when the item was seen today
    local latest, age = history.latest(price_key, which)
    if latest and age == 0 then
        tinsert(own, {age = 0, value = latest})
    end
    local list, taken, from_data, from_scans = within(market.daily(price_key, item_id, which and 'N' or nil), range), {}, 0, 0
    for _, point in ipairs(list) do
        taken[point.age], from_data = true, from_data + 1
    end
    for _, point in ipairs(within(own, range)) do
        if not taken[point.age] then
            tinsert(list, point)
            from_scans = from_scans + 1
        end
    end
    if #list == 0 then
        return
    end
    sort(list, function(a, b) return a.age > b.age end)
    return list, from_data == 0 and 'scans' or from_scans == 0 and 'market' or 'both'
end
