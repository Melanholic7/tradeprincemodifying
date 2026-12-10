select(2, ...) 'tp.core.own_sales'

local tp = require 'tp'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local results = require 'tp.core.results'
local ledger = require 'tp.core.ledger'

-- Trade Prince (2026-11-23, step 9 of the 0.3 plan): how well an item sells for the player, from
-- the auctions of this realm and faction that ended in the last DAYS days: how many sold against how
-- many expired (cancels are left out: they say nothing of buyers). The ledger keeps both, read from the
-- mailbox (core/ledger.lua; TSM's accounting until 2026-11-25). Under MIN_ENDED ended auctions it says
-- nothing. Forever Profiteer shows the same figure and warns under 35% (Code, read for the approach,
-- docs/rivals/forever-profiteer.md); here it also makes a paying deal Slow (tabs/deals/core.lua) and
-- the Sell tab says it beside the price.
local DAYS, MIN_ENDED, LOW_SHARE = 60, 2, .35
M.DAYS, M.MIN_ENDED, M.LOW_SHARE = DAYS, MIN_ENDED, LOW_SHARE
-- looked at again after this long, and read again only when the ledger or the post log has grown; at once after the
-- mailbox was read (0.10: a sale read from the mail is in the tooltip's Your trades straight away)
READ_SECONDS = 300

-- by_item[id] = {sold, expired, sold_at (when the newest sale was), expiries (the time of each)};
-- posted[id] = the post log's postings of it ({time, price, duration});
-- by_key[price key] = your trades of it (trades, below)
local by_item, posted, by_key, read_at, read_lines, read_count, read_last, read_posts, read_post_count, read_post_last
local empty = {}
local stale

-- Trade Prince 0.10 (roadmap 0.7, item 13): your own trades of an item by its price key, gear with an ending by its
-- ending as prices are kept (the ledger's lines keep the ending since 0.10; a line from before has none and counts as the
-- plain item's, "4575:0", which no piece of gear with an ending is asked by), over the same DAYS: {sold (the newest sale's
-- price each, after the cut), sold_cut (that mail's cut, for all its units, where it kept it), sold_units, sold_house,
-- sold_at, bought (the newest purchase's price each), bought_at, back (your auctions of it that came back unsold since the
-- newest sale, or in DAYS when none sold; cancels are your own doing, left out), back_at (the newest of those)}. Read with
-- the rest, one walk of the ledger; core/item_facts.lua says them (own_trades).
local function trade_of(e)
    local key = e.id .. ':' .. (e.ending or '0')
    local trade = by_key[key]
    if not trade then
        trade = {sold_at = 0, bought_at = 0, back = 0, back_at = 0, expiries = {}}
        by_key[key] = trade
    end
    return trade
end

local function read()
    read_at, stale = GetTime(), nil
    local data = tp.faction_data or empty
    local lines, posts = data.ledger or empty, data.post_log or empty
    -- (a full post log keeps its length as a line is added: its last line says it changed)
    if by_item and lines == read_lines and #lines == read_count and lines[#lines] == read_last and posts == read_posts
        and #posts == read_post_count and posts[#posts] == read_post_last then
        return
    end
    read_lines, read_count, read_last, read_posts, read_post_count, read_post_last = lines, #lines, lines[#lines], posts, #posts, posts[#posts]
    by_item, posted, by_key = {}, {}, {}
    local since = time() - DAYS * 86400
    for _, e in ipairs(results.ledger_entries(lines)) do
        if e.time >= since and (e.kind == 'sold' or e.kind == 'expired') then
            local item = by_item[e.id] or {sold = 0, expired = 0, sold_at = 0, expiries = {}}
            item[e.kind] = item[e.kind] + e.quantity
            if e.kind == 'sold' then
                item.sold_at = max(item.sold_at, e.time)
            else
                tinsert(item.expiries, e.time)
            end
            by_item[e.id] = item
        end
        if e.time >= since and e.kind ~= 'cancelled' then
            local trade = trade_of(e)
            if e.kind == 'sold' and e.price and e.time >= trade.sold_at then
                trade.sold, trade.sold_cut, trade.sold_units, trade.sold_house, trade.sold_at = e.price, e.cut, e.quantity, e.house, e.time
            elseif e.kind == 'bought' and e.price and e.time >= trade.bought_at then
                trade.bought, trade.bought_at = e.price, e.time
            elseif e.kind == 'expired' then
                tinsert(trade.expiries, e.time)
            end
        end
    end
    for _, trade in pairs(by_key) do
        for _, t in ipairs(trade.expiries) do
            if t > trade.sold_at then
                trade.back, trade.back_at = trade.back + 1, max(trade.back_at, t)
            end
        end
        trade.expiries = nil
    end
    for _, post in ipairs(results.post_entries({data})) do
        if post.time >= since and (post.price or 0) > 0 then
            posted[post.id] = posted[post.id] or {}
            tinsert(posted[post.id], post)
        end
    end
end

local function fresh()
    if not by_item or stale or GetTime() - read_at >= READ_SECONDS then
        read()
    end
end

-- (ledger.read_mailbox hands every reading of the box here: the ledger may have grown. Only marked: read when next asked)
ledger.on_mailbox(function() stale = true end)

function M.forget()
    by_item, posted, by_key, read_at, read_lines, read_count, read_last, read_posts, read_post_count, read_post_last = nil, nil, nil, nil, nil, nil, nil, nil, nil, nil
end

-- your trades of an item by its price key (trade_of), or nil when the ledger has none of it in DAYS. Asked on every
-- mouse over of an item: a look in the index.
function M.trades(key)
    fresh()
    return by_key[key]
end

-- share sold (0 to 1), units sold, units ended; nil when fewer than MIN_ENDED ended
function M.sell_through(item_id)
    fresh()
    local item = by_item[item_id]
    local ended = item and item.sold + item.expired or 0
    if ended < MIN_ENDED then
        return
    end
    return item.sold / ended, item.sold, ended
end

-- the low share in words, or nil when it is not low ("you sold 1 of 6 in 60 days")
function M.low_text(item_id)
    local share, sold, ended = sell_through(item_id)
    if share and share < LOW_SHARE then
        return format('you sold %d of %d in %d days', sold, ended, DAYS)
    end
end

-- Trade Prince (2026-11-25, roadmap 0.3 item 5): your postings of an item that ended unsold since the
-- last that sold (the ledger's expiries newer than its newest sale), and the prices they were posted
-- at: a hint to step the price down before another deposit is lost. A posting's price is the post
-- log's (core/posts.lua): of the item's postings made before the expiry, the one whose end (its
-- duration after it) is nearest it. ponytail: an expiry's time is worked out from the mail's days left
-- (core/ledger.lua, MAIL_DAYS, Outside), so two postings of one item ending close together can trade
-- prices; the range said covers both.
-- How many ended unsold, and the lowest and highest of their prices; nil when none did, or none of
-- their prices is known.
function M.unsold_postings(item_id)
    fresh()
    local item = by_item[item_id]
    local count, low, high = 0, nil, nil
    for _, t in ipairs(item and item.expiries or empty) do
        if t > item.sold_at then
            count = count + 1
            local price, gap
            for _, post in ipairs(posted[item_id] or empty) do
                local d = math.abs(post.time + (info.duration_hours(post.duration) or 0) * 3600 - t)
                if post.time <= t and (not gap or d < gap) then
                    price, gap = post.price, d
                end
            end
            if price then
                low, high = min(low or price, price), max(high or price, price)
            end
        end
    end
    if low then
        return count, low, high
    end
end

-- That in words for the Sell tab and Trust, in color (one of tp.color), the prices as coins: "Your last
-- 2 postings at 1g 20s did not sell"; nil when there is nothing to say
function M.unsold_text(item_id, color)
    local count, low, high = unsold_postings(item_id)
    if not count then
        return
    end
    local prices = money.to_string(low, true) .. (high > low and color(' to ') .. money.to_string(high, true) or '')
    return color(count == 1 and 'Your last posting at ' or format('Your last %d postings at ', count)) .. prices .. color(' did not sell')
end
