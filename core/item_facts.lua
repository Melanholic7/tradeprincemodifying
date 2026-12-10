select(2, ...) 'tp.core.item_facts'

local tp = require 'tp'
local gui = require 'tp.gui'
local money = require 'tp.util.money'
local info = require 'tp.util.info'
local history = require 'tp.core.history'
local market = require 'tp.core.market'
local price = require 'tp.core.price'
local results = require 'tp.core.results'
local own_sales = require 'tp.core.own_sales'
local outcomes = require 'tp.core.outcomes'
local held = require 'tp.core.held' -- Trade Prince 0.11: a Deals purchase's plan (decision 40)
local tries = require 'tp.core.tries'

-- Trade Prince 0.10 (the owner, 2026-12-03: the Sell tab and the side panel "share a lot of the same functionality but
-- are implemented in parallel ... ensure we don't do duplicate implementations of identical features"): what is known
-- of an item, worked out once for every place that says it. The sheet's sections (the side panel until 0.10), the
-- Sell tab and the tooltip read these; none works its own copy. What is a deal stays the deal rule's
-- (core/deal_rule.lua, tabs/deals/core.lua); these are the facts it and they rest on.
--
--   said              a tooltip's lines, those given
--   per_day           how many sell a day, in words
--   where_words       where a figure of the normal house comes from, in words
--   price_rows        the Prices section's lines: the normal house's and Blackwater's, then your own trades
--   own_trades        what one cost you (what you hold from the Deals tab, else the last you bought), what one sold for
--                     last, how many came back unsold since; ago_text
--   price_age_text    how old the prices are
--   day_words         a day of a chart's axis; no_days_text: a chart with none
--   chart_spec        the price chart's figures (gui/chart.lua, compare)
--   item_line_text    what a row is, under the item's name
--   the hours         post_hours, buy_hours, post_time_text, hour_text: when to post and to buy, from our data's hours,
--                     else your own scans'
--   listing rows      add_units, sort_rows, listing_rows: what is listed, a row per unit price

-- the mark of a value that is not known (gui.MISSING)
local MISSING = gui.MISSING
local empty = {}

-- how long ago a time was, in words: "just now", "12s ago", "3m ago", "2h ago"
function M.ago(t)
    local seconds = time() - t
    if seconds < 5 then
        return 'just now'
    elseif seconds < 60 then
        return seconds .. 's ago'
    elseif seconds < 3600 then
        return floor(seconds / 60) .. 'm ago'
    end
    return floor(seconds / 3600) .. 'h ago'
end

-- the same for what may be days ago, a day or more by the day: "just now", "3m ago", "5h ago", "1 day ago", "9 days
-- ago" (your trades: a mail's time is worked out from its days left, so the minutes are not exact)
function M.ago_text(t)
    local seconds = time() - t
    if seconds < 86400 then
        return ago(t)
    end
    return history.age_text(floor(seconds / 86400))
end

-- an amount with its coin icons
local function coins(amount)
    return money.to_string(amount, true)
end

-- the lines of a tooltip, those given: a figure that is not known leaves its line out (a hole would end the list there:
-- gui.show_hint walks it with ipairs)
function M.said(...)
    local out = {}
    for i = 1, select('#', ...) do
        local line = select(i, ...)
        if line then
            tinsert(out, line)
        end
    end
    return out
end

-- how many sell a day, in words: "8", "2.5", "73", "1.3k" (market.sold_text without a ".0": "8.0/day" read as
-- more exact than the figure is)
-- The Trust section's line for a price you set (the Sell tab, your own auction; 0.10, item 10): Trust answers how surely a
-- deal sells at a price named, and the rule is measured on deals bought, not on posts. It answers a price you set only
-- once the calibration shows it holds for a posting (the roadmap's What does not change); until then the section says
-- the share of the item's listings that sell, and says why. nil where that share is not known.
function M.share_row(record)
    local key, id = record.price_key or record.item_key or record.key, record.item_id
    if type(id) ~= 'number' or not key then
        return
    end
    local sales = price.sales_of(key, id)
    if not (sales and sales.rate) then
        return
    end
    local share = tp.round(100 * sales.rate)
    return {'Sells', format('%d%%', share), mark = true, share = share, tip = {'Sells', said(
        format('%d%% of its listings sold: of the %d that ended, sold or ran out, over 14 days. From %s.', share, tp.round(sales.events or 0), where_words(sales)),
        gui.note('Trust for a price you set comes once it is measured on posts; until then, the share that sells.'))}}
end

-- a count with its thousands apart, "5,095" (For sale now's most at one price)
function M.units_text(n)
    local text = tostring(floor(n))
    local done
    repeat
        text, done = gsub(text, '^(%d+)(%d%d%d)', '%1,%2')
    until done == 0
    return text
end

function M.per_day(sold)
    return (gsub(market.sold_text(sold), '%.0$', ''))
end

-- Where a figure of the normal house (the player's faction's) comes from, in words, for a tooltip: our data's house or region, the player's Full scans,
-- TradeSkillMaster's users (price.sales_of's where)
function M.where_words(sales)
    local where = sales and sales.where
    if where == 'region' then
        return 'every EU house together (too few ended on the normal AH), from the Trade Prince data'
    elseif where == 'scans' then
        return 'your Full scans: listings gone between two of them'
    elseif where == 'tsm' then
        return 'TradeSkillMaster\'s users\' sales over the region, on the normal AH\'s scale'
    end
    return 'the normal AH, from the Trade Prince data'
end

-- Your own trades of an item (roadmap 0.7, item 13: Goldwright and Forever Profiteer show them), by its price key as
-- prices are kept, for the tooltip's Your trades and the sheet's Prices:
--   paid, paid_at, paid_from   what one cost you, when, and from where: 'held', what one of the units you hold from the
--                              Deals tab cost (core/held.lua, summary: its plan's lots, the newest of them bought then),
--                              as Post all's Paid, the Sell tab's purchases and break-even count it; else your newest
--                              purchase of it, by any of your characters: 'deals', the purchase log (what the lot cost
--                              over its units), or 'mail', the ledger's purchases (every one at the auction house, once
--                              its mail is read)
--                              (0.11.3: the newest purchase alone until then, so the tooltip said 5g for an item Post all
--                              and break-even counted at the 6g its lots in the bags cost: 3 of the 11 items held in the
--                              owner's saved file of 2026-12-07; the owner, that day: "They should not implement these
--                              definitions in parallel but should both derive directly from a shared core
--                              implementation")
--   sold, sold_at, got         what the buyer paid for one at your newest sale of it, when, and what you got for one
--                              after the cut (the ledger keeps that: the cut is worked back in, the mail's own where it
--                              kept it, else the cut the house takes, outcomes.cut)
--   back, back_at              how many of your auctions of it came back unsold since that sale (in own_sales.DAYS when
--                              none sold), and when the newest did
-- each nil when not known; over own_sales.DAYS, and the purchase log's results.PURCHASE_DAYS. Asked on every mouse over
-- of an item: from the indexes (own_sales.trades, held.summary, results.newest_purchase), no table made.
function M.own_trades(key, item_id)
    if type(key) ~= 'string' then
        return
    end
    local trade = own_sales.trades(key)
    local paid, paid_at, paid_from
    local lots = held.summary(key)
    if lots and lots.paid then
        paid, paid_at, paid_from = lots.paid, lots.entry.time, 'held'
    else
        if trade and trade.bought then
            paid, paid_at, paid_from = trade.bought, trade.bought_at, 'mail'
        end
        -- (a purchase on the Deals tab is in the purchase log at once, in the ledger once its mail is read; the newer counts)
        local entry = type(item_id) == 'number' and results.newest_purchase(item_id)
        if entry and not entry.unconfirmed and entry.time > (paid_at or 0) and info.price_key(entry.item_id, entry.name) == key then
            paid, paid_at, paid_from = results.cost(entry) / max(1, entry.quantity or 1), entry.time, 'deals'
        end
    end
    local sold, sold_at, got
    if trade and trade.sold then
        got, sold_at = trade.sold, trade.sold_at
        sold = trade.sold_cut and got + trade.sold_cut / max(1, trade.sold_units or 1)
            or got / (1 - outcomes.cut(trade.sold_house == 'N' and 'neutral' or 'faction'))
        sold = floor(sold + .5)
    end
    local back, back_at
    if trade and trade.back > 0 then
        back, back_at = trade.back, trade.back_at
    end
    return paid and ceil(paid), paid_at, paid_from, sold, sold_at, got, back, back_at
end

-- the rows of your own trades under Prices' (price_rows), at most TRADE_ROWS: what you paid, what it sold for, what came
-- back. How long ago after the name, in gray, and the amount in two coins at the right, lined up with the prices over it
-- (as the tooltip's lines, 2026-12-02); the rest on mouse over.
M.TRADE_ROWS = 3
-- an item's try in a sentence (core/tries.lua, item): which try it is on, its 1st try's price and when, and the deposits
-- its unit lost
function M.try_sentence(t)
    local unit = t.unit
    local line = t.up and t.up > 1 and format('One of it is up now on its %s try', tries.word(t.up))
        or format('Its next posting is its %s try', tries.word(t.next))
    if unit.first_price then
        line = line .. format('; its 1st went up at %s each, %s', coins(unit.first_price), ago_text(unit.first))
    end
    if unit.lost and unit.lost > 0 then
        line = line .. format('. It lost %s in deposits', coins(tp.round(unit.lost)))
    end
    return line .. '.'
end
local function trade_rows(rows, key, id)
    local paid, paid_at, paid_from, sold, sold_at, got, back, back_at = own_trades(key, id)
    local function when(name, t) return name .. tp.color.gray('  ' .. ago_text(t)) end
    local white = tp.color.text.enabled
    -- (0.11, decision 40) a Deals purchase you hold: where it was bought to sell, first (core/held.lua)
    local lots = held.summary(key)
    if lots then
        local sell, as, step = held.words(lots)
        local plan = lots.plan
        tinsert(rows, {sell .. tp.color.gray('  ' .. (plan.as and plan.sell and held.AS_WORDS[plan.as] or 'bought')),
            lots.price and money.to_short(lots.price, white) or '',
            tip = {'Your plan', said(format('%s. %s: %s of yours.', as, sell, tp.count_text(lots.units, 'unit')) .. (lots.price and ' Its deal named ' .. coins(lots.price) .. ' there.' or ''),
                step and step .. '.' or nil, gui.note('Kept from the moment you bought it, through the mail too, for 14 days or until it is posted.'))}})
    end
    -- (your trades are every character's of the realm and faction: the ledger and the purchase log are kept for it;
    -- what you hold is this character's, as its bags are. The owner, 2026-12-05: "Gold reports and results should be
    -- shared across characters")
    if paid then
        tinsert(rows, {when('You paid', paid_at), money.to_short(paid, white), tip = {'You paid', said(
            paid_from == 'held' and format('What one of those you hold from the Deals tab cost you; the newest bought %s.', ago_text(paid_at))
                or format('What one cost you when you last bought it, %s.', ago_text(paid_at)),
            gui.note(paid_from == 'held' and 'Break-even and Post all\'s Paid count with this price.'
                or paid_from == 'deals' and 'From the Deals tab\'s purchases, by any of your characters.'
                or 'From your characters\' mailboxes: every purchase at the auction house, once its mail is read.'))}})
    end
    if sold then
        tinsert(rows, {when('You sold for', sold_at), money.to_short(sold, white), tip = {'You sold for', said(
            format('What the buyer paid for one when it last sold for you, %s: you got %s after the cut.', ago_text(sold_at), coins(got)),
            gui.note(format('From your characters\' mailboxes, over %d days.', own_sales.DAYS)))}})
    end
    if back then
        -- (the try its units are on, in place of how long ago, where the post log knows it: core/tries.lua; the owner,
        -- 2026-12-09: "we need to communicate better to the user how many "failed auctions" / "resales" each item has gone
        -- through")
        local t = tries.item(id)
        local words = tries.item_words(t)
        tinsert(rows, {words and 'Came back unsold' .. '  ' .. words or when('Came back unsold', back_at), tostring(back), tip = {'Came back unsold', said(
            format(sold and '%s of it came back unsold since it last sold for you, the newest %s.' or '%s of it came back unsold in the last %d days, and none sold.',
                tp.count_text(back, 'auction'), sold and ago_text(back_at) or own_sales.DAYS), words and try_sentence(t) or nil,
            gui.note('From your characters\' mailboxes' .. (words and ' and your post log.' or '.') .. ' Cancelled ones are not counted.'))}})
    end
end

-- What is known of a deal's item's prices (our data, else the player's own scans: core/price.lua), as the panel's lines
-- of a name and a value, and Blackwater's value beside this house's where our data knows the item there, else the
-- player's own Full scans made there (price.blackwater, since 0.10; plain items):
-- {name, value, there = Blackwater's, tip = {title, lines}} each, at most PRICE_ROWS, then your own trades (trade_rows),
-- at most TRADE_ROWS; nil for a row with no item.
-- What buyers paid comes first, since the verdict rests on it; then how it sells; then what sellers ask, named so
-- ("Usual", "Listed last hour") so it is not read as what the item is worth. Gear with an ending: that ending's own,
-- as any item's (2026-11-30). Short since 2026-12-02 (the owner: "we can make the content of the sidebar more simple as
-- well and explain further in the hovers"): where a figure comes from and what it rests on are in its tooltip.
--   Sold for       what its sales seen were listed at, per unit (this house, else every EU house)
--   Sold for, 3 days  the last 3 days' (price.paid_recent), only when lower: a resale with nobody else listing counts it
--                  (post_price.resale_paid)
--   Sells          the share of its listings that sell
--   Sold a day     how many sell a day
--   Usual          the lower of the mean daily market on this house over 7 days and yesterday's (market.usual_of),
--                  "(thin)" under price.ENOUGH_DAYS
--   Listed last hour  how many are listed on this house in our data's latest hour, from the cheapest real one (with our
--                  data only); the cheapest hours to buy in its tooltip, where our data's hours tell
-- (2026-11-29, the public build's review: the rows were our data's alone, so without it the section was blank on
-- every tab while the tooltip had what the player's Full scans saw: what sells now comes through the price layer,
-- as in the tooltip, and the usual price is the player's own scans' without our data.)
M.LAST_HOUR = 'Listed last hour'
M.RECENT = 'Sold for, 3 days'
M.PRICE_ROWS = 6
function M.price_rows(record)
    local key, id = record.price_key or record.item_key, record.item_id
    if type(id) ~= 'number' then
        return
    end
    local data = market.data() ~= nil
    local rows = {}
    -- (its key's own: gear with an ending its ending's, as any item, since 2026-11-30)
    local sales = price.sales_of(key, id)
    -- Blackwater's, where our data or the player's Full scans there know the plain item there
    local there = price.plain(key) and price.blackwater(id) or nil
    local function bw(value)
        return there and (value or MISSING) or nil
    end
    local function there_line(words)
        return there and words and gui.note(outcomes.house_words('neutral') .. ': ' .. words) or nil
    end
    -- (how a figure there was had: as this house's by our data, or by the scans there, which know no usual price there)
    local same_way = there and (there.where == 'scans' and ', from your Full scans there.' or ', the same way.')
    local sold_for
    -- (the last 3 days' under it where lower, the figure a resale counts with nobody else listing: post_price.resale_paid;
    -- 0.12.0, the owner, 2026-12-08: "Build the recommended changes", whose first was "Sold for 73g 65s, 59g 50s the
    -- last 3 days" on the sheet. A row of its own, not beside: beside Blackwater's column a gold figure and a second
    -- pushed the row's name out, 2026-12-08's drawing.)
    local recent = sales and sales.paid and sales.paid3
    local lower = recent and recent < sales.paid and recent or nil
    if sales and sales.paid then
        sold_for = coins(sales.paid)
    elseif sales then
        sold_for = tp.color.orange('none sold')
    elseif price.sales_known() then
        sold_for = tp.color.gray('too few ended')
    else
        sold_for = tp.color.gray('needs two Full scans')
    end
    tinsert(rows, {'Sold for', sold_for, there = bw(there and there.paid and coins(there.paid)), tip = {'Sold for', said(
        sales and sales.paid and ('What one of its sales was listed at on a usual day of the last 14, the busier days counting more. From '
            .. where_words(sales) .. '.')
            .. (recent and not lower and format(' The last 3 days: %s.', coins(recent)) or '')
            or sales and (sales.where == 'scans' and 'None sold in your Full scans.' or sales.where == 'tsm' and 'None sold by TradeSkillMaster\'s users.' or 'None sold in 14 days.')
            or price.sales_known() and 'Too few of its listings have ended yet to say what it sells for.'
            or 'Two Full scans 15 minutes to 2 hours apart show what sells and for how much.',
        there_line(there and (there.paid and coins(there.paid) .. same_way or 'none sold there in 14 days.')))}})
    if lower then
        tinsert(rows, {RECENT, coins(lower), tip = {RECENT, said(
            format('What one of its sales was listed at over the last 3 days, under the 14 days\' %s: it has been selling for less of late.', coins(sales.paid)),
            'Where nobody else lists it, a resale counts this lower one.')}})
    end
    if sales or there then
        tinsert(rows, {'Sells', sales and format('%d%%', tp.round(100 * sales.rate)) or MISSING,
            there = bw(there and there.rate and format('%d%%', tp.round(100 * there.rate))), tip = {'Sells', said(
            sales and format('%d%% of its listings sold: of the %d that ended, sold or ran out, over 14 days. From %s.', tp.round(100 * sales.rate),
                tp.round(sales.events or 0), where_words(sales)) or 'Too few of its listings have ended at the normal AH to say.',
            there_line(there and (there.rate and format('%d%% of its %d ended there sold.', tp.round(100 * there.rate), tp.round(there.events or 0))
                or format('only %d of its listings there have ended: too few to say.', tp.round(there.events or 0)))))}})
        tinsert(rows, {'Sold a day', sales and per_day(sales.sold) or MISSING, there = bw(there and per_day(there.sold)), tip = {'Sold a day', said(
            sales and format('%s a day over 14 days: listings gone before their time ran out (some taken down count too). From %s.', per_day(sales.sold), where_words(sales))
                or 'Too few of its listings have ended at the normal AH to say.',
            there_line(there and per_day(there.sold) .. ' a day' .. same_way))}})
    end
    -- (the price layer's, which the verdict is judged by, since 0.10: the panel took our data's and the Sell tab and the
    -- tooltip the layer's, so one item could show two)
    local usual, days, usual_from = price.usual(key, id)
    if usual or there then
        local thin = usual and days < price.ENOUGH_DAYS
        -- (amount: a price a tab may take on a click, the Sell tab's post at the usual price)
        tinsert(rows, {'Usual', usual and (coins(usual) .. (thin and tp.color.orange(' (thin)') or '')) or MISSING, there = bw(there and there.usual and coins(there.usual)), amount = usual,
            tip = {'Usual', said(
                usual and (usual_from == 'data' and format('Its daily price at the normal AH: the average of the last 7 days, or yesterday\'s where lower; %s in all. Each day the cheap end of what was listed, not what sold.',
                    tp.count_text(days, 'day')) or usual_from == 'tsm' and 'TradeSkillMaster\'s market value on the normal AH.'
                    or format('Your own scans\' usual price, over %s.', tp.count_text(days, 'day'))) or 'No usual price at the normal AH yet.',
                thin and tp.color.orange(format('Thin: under %d days, so it may be a few asking prices.', price.ENOUGH_DAYS)) or nil,
                there_line(there and there.usual and coins(there.usual) .. same_way))}})
    end
    -- (named for what it is since the final critique: our data's latest hour, not For sale now's read; it was
    -- "Listed now: none in the latest hour", then "Last hour (our data)" until 2026-11-29)
    if data then
        local now = market.item(key, id) or empty
        local cheap, under = buy_hours{key = key, item_id = id}
        -- (how many alone since 2026-12-02, "382 from 2s" until then: the cheapest is in its tooltip, and For sale now)
        local listed = (now.units or 0) > 0 and tostring(now.units) or tp.color.gray('none')
        tinsert(rows, {LAST_HOUR, listed, there = bw(there and ((there.units or 0) > 0 and tostring(there.units) or tp.color.gray('none'))),
            tip = {LAST_HOUR, said(
                'How many were listed in the Trade Prince data\'s latest hour' .. ((now.units or 0) > 0 and now.lowest and (', from ' .. coins(now.lowest)) or '')
                    .. ' (bait skipped).',
                cheap and format('Cheapest hours to buy: %s, %d%% under the day\'s average.', cheap, under) or nil,
                there_line(there and ((there.units or 0) > 0 and there.lowest and format('%d from %s.', there.units, coins(there.lowest)) or 'none listed.')))}})
    end
    while #rows > PRICE_ROWS do
        tremove(rows)
    end
    -- then your own trades of it (0.10), where there are any
    trade_rows(rows, key, id)
    return rows, there ~= nil
end

-- Beside the title: how old the figures are
function M.price_age_text(record)
    local age = price.source_age()
    return age and tp.color.label.enabled(market.age_text(age, true) .. ' old') or ''
end

-- The price chart's figures for an item (gui/chart.lua, compare): the normal house's price a day and Blackwater's
-- (price.history_days: each day our data's, else your own scans' at that house), each with what sold a day there and
-- what a unit sold for that day (our data's, market.days); nil without an item. range: 7 or 30 days. Both houses always (0.10.1, the owner: "always show the volume charts
-- and price charts for both normal ah and blackwater, not just the one "currently open""), Blackwater's empty where
-- nothing knows its days (none_known); until then it was left out, and the one line was named "Here" whichever house was
-- open, though it was always the normal house's.
-- ('today' at the right end; the day's date before it: "Nov 17")
function M.day_words(age)
    return age == 0 and 'today' or date('%b %d', time() - age * 86400)
end

-- with no day known in the range
function M.no_days_text(range)
    return format('No price a day is known of this item in the last %d days.', range)
end
-- a house's line: {prices, sold, color, name, house, none_known (nothing in the range)}, and where its prices come from
local function chart_series(key, id, range, house)
    local one = {prices = {}, color = house == 'neutral' and tp.color.chart.neutral or tp.color.chart.normal, name = outcomes.house_words(house), house = house}
    local points, source = price.history_days(key, id, range, house)
    for _, point in ipairs(points or empty) do
        one.prices[range - point.age] = point.value
    end
    local days = price.data_active() and market.days(key, id, house == 'neutral' and 'N' or nil)
    for _, day in ipairs(days or empty) do
        if day.age >= 0 and day.age < range then
            if day.sold then
                one.sold = one.sold or {}
                one.sold[range - day.age] = day.sold
            end
            if day.paid then
                one.paid = one.paid or {}
                one.paid[range - day.age] = day.paid
            end
        end
    end
    one.none_known = not (next(one.prices) or one.sold or one.paid)
    return one, source
end
function M.chart_spec(record, range)
    local key, id = record.price_key or record.item_key, record.item_id
    if type(id) ~= 'number' then
        return
    end
    local normal, source = chart_series(key, id, range, 'faction')
    local series = {normal, (chart_series(key, id, range, 'neutral'))}
    local function short(amount) return money.to_short(ceil(amount), tp.color.text.enabled) end
    return {
        n = range, series = series, source = source,
        x_text = function(i) return day_words(range - i) end,
        y_text = function(value) return money.to_short(ceil(value)) end,
        end_text = short,
        bars_words = 'Sold a day',
        empty = no_days_text(range),
        tip = function(i)
            local age = range - i
            local lines = {}
            for _, one in ipairs(series) do
                tinsert(lines, {one.name, one.prices[i] and coins(one.prices[i]) or MISSING})
                if one.paid then
                    tinsert(lines, {'    buyers paid', one.paid[i] and coins(one.paid[i]) or MISSING})
                end
                if one.sold then
                    tinsert(lines, {'    sold', one.sold[i] and tostring(one.sold[i]) or MISSING})
                end
            end
            return age == 0 and 'Today, so far' or date('%A %b %d', time() - age * 86400), lines
        end,
    }
end

-- Under the item's name on top: what the row selected is. "3 at 2g 10s each" for a row with a buyout
-- (as its table counts them: a trade good's units at that price, or the auctions of a piece of gear
-- one row stands for), "3 for sale, bid only" for auctions without one, and nothing for a row that
-- is no auction (the item in the bags on the Sell tab, a row of Results).
function M.item_line_text(record)
    local each = ceil(record.unit_buyout_price or 0)
    local count = (record.group_count or record.auction_count or 1) * (record.count or 1)
    if each > 0 then
        return tp.color.gray(count .. ' at ') .. money.to_short(each, tp.color.text.enabled) .. tp.color.gray(' each')
    elseif record.buyout_price or record.bid_price then
        return tp.color.gray(count .. ' for sale, bid only')
    end
    return ''
end

-- Trade Prince: when to post and when to buy, from our data's hours (roadmap 0.6, item 2; the Sell tab's until 0.10), else
-- from your own scans' (0.10: the public version, item 6; core/history.lua, hourly)
M.WINDOW = 4 -- hours in a run: the best to post (lit on the chart), the cheapest to buy

-- When to post and when to buy (roadmap 0.6, item 2), from the same hours. A post matches the
-- cheapest listing when it goes up, so an hour when the price stands higher is gold in hand; an hour
-- with fewer listed is only a better chance to sell, since others post after you. So an hour's
-- score is how much dearer it is than the day's average, plus UNITS_WEIGHT times how much fewer are
-- listed: 4% dearer and 10% fewer listed is 4 + 5 = 9 points. Buying goes by the price alone.
M.UNITS_WEIGHT = .5
-- Nothing is said, and nothing lit, unless it rests on enough: MIN_HOURS of the 24 known, MIN_DAYS
-- with a market (the collector's hours are a running average that starts at an item's first day and
-- gives each day after a seventh, so one day's chance moves would read as hours of the day), and a
-- best run of hours at least MIN_SPREAD better than the day's average (the cut alone is 5%).
M.MIN_HOURS = 18
M.MIN_DAYS = 3
M.MIN_SPREAD = .05

-- the player's clock against UTC, in whole hours
function M.utc_offset()
    local here, utc = date('*t'), date('!*t')
    local hours = here.hour - utc.hour
    if hours > 12 then hours = hours - 24 elseif hours < -12 then hours = hours + 24 end
    return hours
end

-- An item by the hour of the day, in the player's own time: {prices = {[1..24]}, units = {[1..24]}
-- (index 1 is midnight to 1am; false where not known), peak (the hour with the highest price),
-- from, to (the WINDOW hours best to post, by UNITS_WEIGHT: from that hour up to that one), buy =
-- {from, to, under} (the WINDOW hours cheapest to buy, and the share they are under the day's
-- average), thin (too few hours or days to tell), known (how many hours are known), source ('data' or 'scans'),
-- version (what they were read from: drawn again when it changes)}. from and buy only where they clear MIN_SPREAD;
-- nil without any hourly figures: our data's where it has the item's, else your scans' (0.10), on the same rules. The
-- scans see only the hours you are at the house, so they seldom know MIN_HOURS of them: until they do, thin, and the
-- sheet says to scan at other hours (gui/sheet.lua, hours_words).
function M.post_hours(record, offset)
    local prices_utc, units_utc = market.hourly(record.key, record.item_id)
    local source, version = 'data', market.generation()
    if not prices_utc then
        prices_utc, units_utc = history.hourly(record.key)
        source, version = 'scans', history.hours_line(record.key)
    end
    if not prices_utc then
        return
    end
    offset = offset or utc_offset()
    local hours = {prices = {}, units = {}, source = source, version = version}
    for hour = 0, 23 do
        local here = (hour + offset) % 24
        hours.prices[here + 1] = prices_utc[hour + 1] or false
        hours.units[here + 1] = units_utc[hour + 1] or false
    end
    local high
    for hour = 0, 23 do
        local value = hours.prices[hour + 1]
        if value and (not high or value > high) then
            high, hours.peak = value, hour
        end
    end
    -- the day's average, over the hours known
    local known, price_sum, units_sum = 0, 0, 0
    for i = 1, 24 do
        if hours.prices[i] and hours.units[i] then
            known, price_sum, units_sum = known + 1, price_sum + hours.prices[i], units_sum + hours.units[i]
        end
    end
    -- (the days the hours rest on: our data's days with a market, or your scans' days with a complete look at it)
    local days
    if source == 'data' then
        days = select(2, market.usual(record.key, record.item_id))
    else
        days = select(2, history.value_and_complete_days(record.key))
    end
    hours.known = known
    if known < MIN_HOURS or days < MIN_DAYS or price_sum <= 0 then
        hours.thin = true
        return hours
    end
    local mean_price, mean_units = price_sum / known, units_sum / known
    -- the run of WINDOW hours, every one known, with the highest score, and its score an hour
    local function best_run(score)
        local best, best_sum
        for start = 0, 23 do
            local sum = 0
            for i = 0, WINDOW - 1 do
                local value = score((start + i) % 24 + 1)
                if not value then sum = nil break end
                sum = sum + value
            end
            if sum and (not best_sum or sum > best_sum) then
                best, best_sum = start, sum
            end
        end
        return best, best and best_sum / WINDOW
    end
    local function dearer(i)
        return hours.prices[i] and hours.units[i] and hours.prices[i] / mean_price - 1
    end
    local from, gain = best_run(function(i)
        local share = dearer(i)
        return share and share + UNITS_WEIGHT * (mean_units > 0 and 1 - hours.units[i] / mean_units or 0)
    end)
    if from and gain >= MIN_SPREAD then
        hours.from, hours.to = from, (from + WINDOW) % 24
    end
    local cheap, under = best_run(function(i) local share = dearer(i) return share and -share end)
    if cheap and under >= MIN_SPREAD then
        hours.buy = {from = cheap, to = (cheap + WINDOW) % 24, under = under}
    end
    return hours
end

-- an hour as the game's clock says it: 0 is 12am, 13 is 1pm
function M.hour_text(hour)
    hour = hour % 24
    return (hour % 12 == 0 and 12 or hour % 12) .. (hour < 12 and 'am' or 'pm')
end

-- a run of hours: "6pm to 10pm"
function M.run_text(from, to)
    return hour_text(from) .. ' to ' .. hour_text(to)
end

-- The Sell tab's line under the price: "Posts sell best 6pm to 10pm; now is 2pm, 4 h to go." now:
-- the hour it is (the clock's when nil). nil when the hours do not tell.
function M.post_time_text(record, now)
    local hours = post_hours(record)
    if not (hours and hours.from) then
        return
    end
    now = now or tonumber(date('%H'))
    local wait = (hours.from - now) % 24
    local gray = tp.color.gray -- (the note gray: the dimmest is for what cannot be used or is gone)
    return gray('Posts sell best ') .. tp.color.text.enabled(run_text(hours.from, hours.to))
        .. gray((wait == 0 or wait > 24 - WINDOW) and '; now is one of them.' or format('; now is %s, %d h to go.', hour_text(now), wait))
end

-- The hours an item is cheapest to buy, "3am to 7am", and how much cheaper than the day's average,
-- in whole percent: for the side panel's Prices and the tooltip. nil when the hours do not tell.
function M.buy_hours(record)
    local hours = post_hours(record)
    local buy = hours and hours.buy
    if buy then
        return run_text(buy.from, buy.to), tp.round(100 * buy.under)
    end
end

-- Listings as the panel keeps them: one small row per unit price, cheapest first, numbers only (a
-- deal keeps them while it is listed; whole auction records would be a hundred times the memory).
-- price: per unit; units: for sale at that price; own: how many of those are the player's; duration: the longest time
-- left of them, a code 1 to 4 (info.time_left_label), where the read had it (0.10: For sale now says it where it differs).
-- Units at a price added to such rows (by_price: the row of each price so far); sort_rows puts them
-- cheapest first. Every builder of listing rows goes by these two (the Sell tab's too).
function M.add_units(rows, by_price, price, units, own, duration)
    local row = by_price[price]
    if not row then
        row = {price = price, units = 0, own = 0}
        by_price[price] = row
        tinsert(rows, row)
    end
    row.units, row.own = row.units + units, row.own + own
    if duration and duration > (row.duration or 0) then
        row.duration = duration
    end
end
local function cheaper(a, b) return a.price < b.price end
function M.sort_rows(rows)
    sort(rows, cheaper)
    return rows
end

function M.listing_rows(records)
    local rows, by_price = {}, {}
    for _, record in ipairs(records or empty) do
        -- (rows.commodity: bought by quantity, the Professions tab's Buy under a material's sheet)
        if record.commodity then
            rows.commodity = true
        end
        if (record.buyout_price or 0) > 0 then
            local units = history.record_units(record)
            if record.own then
                -- a row of the player's own: every unit of it
                add_units(rows, by_price, ceil(record.unit_buyout_price), units, units, record.duration)
            else
                -- a trade good row counts what others sell; the player's units in it come on top
                local mine = record.commodity and record.own_count or 0
                add_units(rows, by_price, ceil(record.unit_buyout_price), units + mine, mine, record.duration)
            end
        end
    end
    return sort_rows(rows)
end
