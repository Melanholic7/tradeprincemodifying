select(2, ...) 'tp.core.market'

local tp = require 'tp'
local info = require 'tp.util.info'

-- (read once, not through the module's environment on every call: the Sniper asks about every item)
local type, pairs, ipairs, tonumber, max, floor, time = type, pairs, ipairs, tonumber, max, floor, time

-- Trade Prince's own market data (tools/data/collect.py). Since 2026-11-25 the only source of
-- prices besides the player's own scans (core/history.lua): the owner, "remove dependencies now and
-- get the most out of our own data instead".
--
-- The collector on Pluto (tools/data/collect.py) reads every listing of every EU auction house from
-- Blizzard's web API each hour and follows each by its id until it is gone. From that it writes one
-- file, TradePrince_Data/Data.lua, which a scheduled task on the player's computer fetches; the game
-- reads it at login and /reload. Its layout (schema 1):
--   houses     A Alliance, H Horde, N Blackwater: the house numbers of the player's ruleset
--   items[key][side] = "market,lowest,units,listings,avg7,avg30,days,sold10,proven10,paid,rate1000,events[,paid3,yday]"
--              in base 36, empty when unknown. side A, H, N, and R: the region, every house together,
--              with the sale figures only (fields 7 to 12). The last two since 2026-12-08, left out where both are
--              empty: an older file has twelve, and an older addon reads twelve of a newer one.
--     market    now: the middle unit price of the cheapest 5% of the units (core/history.lua's rule)
--     lowest    now: the cheapest unit price, units under half the market skipped (bait)
--     units, listings  listed now
--     avg7, avg30   the mean of the daily markets over 7 and 30 days; days: days with a market. A day's
--                market is its middle hour's by the units listed (since 2026-12-02; the mean of its hours
--                until then, which the few hours a day with only dear listings left pulled up, measured
--                in tools/data/collect.py, middle)
--     sold10    sales a day x 10, over 14 days: listings gone while they still had time left
--               (their time-left band says so; one put up again the same within an hour is a sale too since
--               2026-12-03, tools/data/collect.py, ended)
--     proven10  of those, bought in part under the same listing: a buyer did that
--     paid      what those sales were listed at, per unit: the lower middle of the 14 days' prices by their units;
--               rate1000: the share of ended listings that sold x 1000; events: listings ended in the 14 days, sold
--               or run out
--     paid3     what buyers paid in the 72 hours before the file, each 24 hours' price the lower middle of the three by
--               their units (not for R); yday: yesterday's daily market
--   keys       the item ID, or "id:bonus" for gear with a random ending: the bonus ID in the item's link
--              is the ending ("4575:12726" is Medicine Staff of the Wolf; Seen 2026-10-20)
--   hist[key][side]   30 daily markets, the oldest first, day 1 starting at histFrom (midnight UTC)
--   sold[key][side]   (since 2026-12-02) the units sold each of the same 30 days, for every key that sold any (beside
--              a hist series only until 2026-12-07); not in older files (days, below, goes without)
--   paid[key][side]   (since 2026-12-08) what a unit sold for each of the same 30 days, beside each hist series
--   hours[key][side]  24 prices by the hour of the day (UTC) "/" 24 average units
--   snapshotAt the newest auction house file in it; made: when it was written
--
-- Thin at first: the collector began on 2026-11-25, so a figure says how much it rests on (days,
-- events), and the price layer (core/price.lua) gives way to the player's own scans where those
-- rest on more. Sales are seen from outside (tools/data/collect.py, ended): no file says a listing
-- sold, so the sale figures are a lower bound until the ledger sets the rules (the roadmap's 0.7).

SCHEMA = 1
-- Data older than this is not used: the collector or the fetch has stopped, and prices may have moved
STALE_SECONDS = 3 * 24 * 60 * 60
M.STALE_SECONDS = STALE_SECONDS
-- Its figures of now count as today's market while the file is under this old (it is hourly; the game
-- reads it at login and /reload, so in a long visit to the auction house it ages until the next one)
RECENT_SECONDS = 2 * 60 * 60
M.RECENT_SECONDS = RECENT_SECONDS
-- A market of fewer units than this is the cheapest listing itself, so a cheap listing that was in the
-- file would be its own "market" and never opened
DEPTH_UNITS = 5
M.DEPTH_UNITS = DEPTH_UNITS
-- Blackwater: listed there now in this number or more, its price there is today's
EVIDENCE_UNITS = 3
-- Listings ended (sold or run out) before the sale figures of a key say anything; under it, the
-- region's figures are used, and under it there too, nothing. The same number for the player's own Full scans
-- (core/scan_sales.lua, loaded first): one bar for what our data and your scans say sells.
ENOUGH_EVENTS = (require 'tp.core.scan_sales').ENOUGH_EVENTS
M.ENOUGH_EVENTS = ENOUGH_EVENTS
-- an ending the game has not named yet is asked about again after this long
RETRY_SECONDS = 5

local FIELDS = {'market', 'lowest', 'units', 'listings', 'avg7', 'avg30', 'days', 'sold10', 'proven10', 'paid', 'rate1000', 'events',
    'paid3', 'yday'}
-- the fields every file has; the rest (paid3, yday) only a newer file's line, and only where one of them is known
local REQUIRED = 12
local empty = {}

-- The game's rulesets on Forever, from its rules (it hides the realm's name; Code: Enum.GameRule)
local function rule(name)
    local id = Enum and Enum.GameRule and Enum.GameRule[name]
    return id ~= nil and C_GameRules ~= nil and C_GameRules.IsGameRuleActive ~= nil and C_GameRules.IsGameRuleActive(id) == true
end
function M.ruleset()
    local rp, pvp = rule('RPRuleset'), rule('PvPRuleset')
    if rule('HardcoreRuleset') then
        return 'Hardcore'
    elseif rp and pvp then
        return 'Roleplay PvP'
    elseif rp then
        return 'Roleplay'
    elseif pvp then
        return 'PvP'
    end
    return 'Normal'
end

-- "4.2", "37", "1.3k": a number of sales a day
function M.sold_text(n)
    if n >= 1000 then
        return format('%.1fk', n / 1000)
    elseif n >= 10 then
        return tostring(floor(n + .5))
    end
    return format('%.1f', n)
end

-- "20 min", "3.5 h"; short: "20m", "4h"
function M.age_text(seconds, short)
    if seconds < 3600 then
        return floor(seconds / 60) .. (short and 'm' or ' min')
    end
    -- (whole hours down, as the minutes: the title bar rounded 2.6 hours up to "3h" while the Deals tab's
    -- note said "2 h", the owner's screenshot, 2026-11-25)
    return short and (floor(seconds / 3600) .. 'h') or format('%.1f h', seconds / 3600)
end

-- Parsed entries, the keys of each item, and the endings found per item, for the data they were read
-- from. A new file (a /reload after Pluto wrote a newer one) starts them over.
local read_from, entries, by_item, endings = nil, {}, nil, {}
-- market.sales' answers for plain items and whole items, by "id:price_key" (false: none): the Sniper
-- asks for every deal it judges; market.blackwater's by item ID, which the Deals table asks for its Blackwater
-- deals at each redraw and sort
local sales_known, blackwater_known = {}, {}
local load_tried, here
-- changes whenever other data is read or everything is forgotten: whoever caches what this says
-- starts over when it changes
local generation = 0
function M.generation()
    return generation
end

-- seconds since the newest auction house file in the data read last
function M.age()
    return max(0, time() - ((read_from or empty).snapshotAt or 0))
end

-- The data in use, or nil and why: 'missing' (TradePrince_Data not installed, or not fetched yet),
-- 'schema' (a file this version cannot read), 'other' (it is for another region or ruleset), 'stale'
-- (and the data, for what it can still say).
function M.data()
    local data = _G.TradePrinceData
    if type(data) ~= 'table' and not load_tried then
        load_tried = true
        local load = C_AddOns and C_AddOns.LoadAddOn
        if load then
            pcall(load, 'TradePrince_Data')
        end
        data = _G.TradePrinceData
    end
    if type(data) ~= 'table' or type(data.items) ~= 'table' then
        return nil, 'missing'
    elseif data.schema ~= SCHEMA then
        return nil, 'schema'
    end
    if not here then -- (the ruleset and region do not change within a session; this is asked per price)
        local region = type(GetCurrentRegionName) == 'function' and GetCurrentRegionName()
        here = {ruleset = ruleset(), region = type(region) == 'string' and region ~= '' and strupper(region) or nil}
    end
    if data.ruleset ~= here.ruleset or here.region and data.region ~= here.region then
        return nil, 'other', data
    end
    if data ~= read_from then
        read_from, entries, by_item, endings, sales_known, blackwater_known = data, {}, nil, {}, {}, {}
        generation = generation + 1
    end
    if age() >= STALE_SECONDS then
        return nil, 'stale', data
    end
    return data
end

-- everything read and found so far forgotten (a test starts from nothing; a new login)
function M.reset()
    load_tried, here, read_from, entries, by_item, endings, sales_known, blackwater_known = nil, nil, nil, {}, nil, {}, {}, {}
    generation = generation + 1
end

function tp.event.PLAYER_LOGIN()
    reset()
end

-- which data is in use (its newest file's time; nil: none), for whoever judged items by it
function M.snapshot()
    local in_use = data()
    return in_use and in_use.snapshotAt
end

-- whether its figures of now still count as today's market (RECENT_SECONDS)
function M.fresh()
    return data() ~= nil and age() < RECENT_SECONDS
end

-- the player's own house: its side in the file
local function side()
    local faction = UnitFactionGroup('player')
    return faction == 'Horde' and 'H' or faction == 'Alliance' and 'A' or nil
end
M.side = side

-- One entry of the data: its FIELDS by name (copper, counts), or nil. Parsed once, and kept as an
-- array of its numbers and its key, named through ENTRY: the Sniper asks for nearly every item,
-- and a table of twelve named fields kept per entry was 37 MB over 25,000 items (TP_BENCH, 2026-11-25).
local INDEX = {}
for i, name in ipairs(FIELDS) do INDEX[name] = i end
INDEX.key = #FIELDS + 1
local ENTRY = {__index = function(t, name) local i = INDEX[name]; return i and rawget(t, i) end}
-- REQUIRED fields, then up to two more: a line of twelve leaves those two empty (an optional comma and nothing)
local PATTERN = '^' .. string.rep('([^,]*),', REQUIRED - 1) .. '([^,]*),?([^,]*),?([^,]*)'
local function n36(field)
    return field ~= '' and tonumber(field, 36) or nil
end
-- a price key without an ending: "2589:0" (not "4575:of the wolf"); price.plain for the rest of the addon
local function plain(price_key)
    return type(price_key) == 'string' and strsub(price_key, -2) == ':0'
end
M.plain = plain
local function entry(data, key, which)
    local side_entries = entries[which]
    if not side_entries then
        side_entries = {}
        entries[which] = side_entries
    end
    local cached = side_entries[key]
    if cached ~= nil then
        return cached or nil
    end
    local sides = data.items[key]
    local text = type(sides) == 'table' and sides[which]
    local parsed = false
    if type(text) == 'string' then
        local a, b, c, d, e, f, g, h, i, j, k, l, m, n = strmatch(text, PATTERN)
        if a then
            parsed = setmetatable({n36(a), n36(b), n36(c), n36(d), n36(e), n36(f), n36(g), n36(h), n36(i), n36(j), n36(k), n36(l),
                n36(m), n36(n), key}, ENTRY)
        end
    end
    side_entries[key] = parsed
    return parsed or nil
end

-- the entries the data has of a list of its keys, on one side
local function entries_of(data, keys, which)
    local list = {}
    for _, key in ipairs(keys) do
        local e = entry(data, key, which)
        if e then tinsert(list, e) end
    end
    return list
end

-- An entry's usual price: the lower of the mean daily market of the last 7 days and yesterday's market, else the 7 days'
-- mean, else 30 days'; nil when none. Yesterday's since 0.12.0 (the owner, 2026-12-08, of the study of Sold for and
-- Usual: "Build the recommended changes"). Measured that day (tools/calibrate/sold_usual.py, U; houses 110, 113 and 116,
-- 11-28 to 12-07, against the cheapest end of what was listed the next two days): the mean |log| fell by 0.012, 0.016
-- and 0.032 on the three houses, every range under 0, and the days named a quarter too high or more from 28-33% to
-- 15-23%; 0.97 to 1.00 times at the middle. Best on every house, kind and trend but a falling market's, where it came
-- close. Goldwright's market value takes the lower of its recent and longer figures the same way.
local function usual_of(e)
    local avg7 = e.avg7 and e.avg7 > 0 and e.avg7 or nil
    if avg7 then
        local yday = e.yday
        return yday and yday > 0 and yday < avg7 and yday or avg7
    end
    return e.avg30 and e.avg30 > 0 and e.avg30 or nil
end
M.usual_of = usual_of

-- the data's keys of an item: its plain key (the item ID) and every "id:bonus" of its endings. Kept
-- only for items with endings (most items have none, and a list each was megabytes); for the rest a
-- list of the one key, filled anew on each call and to be read before the next.
local only = {}
local function item_keys(data, item_id)
    if not by_item then
        by_item = {}
        for key in pairs(data.items) do
            local id = tonumber(strmatch(type(key) == 'string' and key or '', '^(%d+):%d+$') or '')
            if id then
                by_item[id] = by_item[id] or {id}
                tinsert(by_item[id], key)
            end
        end
    end
    if by_item[item_id] then
        return by_item[item_id]
    end
    only[1] = item_id
    return only
end

-- An item's link with only a bonus ID in it: what the game names that ending ("item:4575" and the
-- eleven fields before the bonus count, as a gear link has them; Seen 2026-10-20: Medicine Staff of
-- the Wolf: item:4575::::::::24:1487::1:1:12726:1:28:5254::::, the suffix field empty, the ending 12726)
local function bonus_link(item_id, bonus)
    return 'item:' .. item_id .. '::::::::::::1:' .. bonus
end

-- the middle of a list of numbers (the lower one of the two middles), nil when empty
local function median(values)
    if #values == 0 then
        return
    end
    sort(values)
    return values[floor((#values + 1) / 2)]
end

-- Several versions of one ending (bonus IDs of the same name, as on the auction house, where versions
-- of one name have the same stats: Seen 2026-10-20) as one entry, as Trade Prince's price key counts them as
-- one: the middle of their prices, the cheapest lowest, the counts added up, the greatest days.
local function merge(list)
    if #list == 1 then
        return list[1]
    end
    local merged = {key = list[1].key, versions = #list, units = 0, listings = 0}
    local by = {market = {}, avg7 = {}, avg30 = {}, yday = {}}
    for _, e in ipairs(list) do
        for name, values in pairs(by) do
            if e[name] then tinsert(values, e[name]) end
        end
        if e.lowest and (not merged.lowest or e.lowest < merged.lowest) then
            merged.lowest = e.lowest
        end
        merged.units = merged.units + (e.units or 0)
        merged.listings = merged.listings + (e.listings or 0)
        merged.days = max(merged.days or 0, e.days or 0)
    end
    for name, values in pairs(by) do
        merged[name] = median(values)
    end
    return merged
end

-- The data's keys of an item's endings, by Trade Prince's price key ("4575:of the wolf"). The game is
-- asked for each ending's name; one it has not loaded yet is asked again RETRY_SECONDS later.
local function ending_keys(data, item_id, price_key)
    local known = endings[item_id]
    if not known then
        known = {unnamed = {}, by_price_key = {}, merged = {}, sales = {}, next_try = 0}
        for _, key in ipairs(item_keys(data, item_id)) do
            local bonus = type(key) == 'string' and strmatch(key, ':(%d+)$')
            if bonus then
                known.unnamed[key] = bonus
            end
        end
        endings[item_id] = known
    end
    if next(known.unnamed) and GetTime() >= known.next_try then
        for key, bonus in pairs(known.unnamed) do
            local name = GetItemInfo(bonus_link(item_id, bonus))
            local its = type(name) == 'string' and info.price_key(item_id, name)
            -- (":0": the item's own name not loaded yet, so the ending cannot be told: asked again)
            if its and not plain(its) then
                known.by_price_key[its] = known.by_price_key[its] or {}
                tinsert(known.by_price_key[its], key)
                known.unnamed[key] = nil
                known.merged, known.sales = {}, {}
            end
        end
        known.next_try = GetTime() + RETRY_SECONDS
    end
    return known.by_price_key[price_key]
end

-- What the data says about an item on a side (the player's house when none is given), as one entry,
-- or nil. Gear with an ending: by the ending's name in the price key, its versions as one.
function M.item(price_key, item_id, which)
    which = which or side()
    if type(price_key) ~= 'string' or type(item_id) ~= 'number' or not which then
        return
    end
    local data = data()
    if not data then
        return
    end
    if plain(price_key) then
        return entry(data, item_id, which)
    end
    local keys = ending_keys(data, item_id, price_key)
    local merged = endings[item_id].merged
    local id = which .. price_key
    if merged[id] == nil then
        local list = entries_of(data, keys or empty, which)
        merged[id] = #list > 0 and merge(list) or false
    end
    return merged[id] or nil
end

-- The usual price on the player's house (usual_of: the lower of the 7 days' mean market and yesterday's, else 30 days'),
-- and how many days the data has a market for it; nil, 0 when none.
function M.usual(price_key, item_id)
    local e = item(price_key, item_id)
    local value = e and usual_of(e)
    if not value then
        return nil, 0
    end
    return value, e.days or 1
end

-- Today's market: the latest hour's, while the data counts as today's (RECENT_SECONDS) and the market
-- rests on DEPTH_UNITS or more listed; else nil.
function M.recent(price_key, item_id)
    local e = item(price_key, item_id)
    if e and e.market and e.market > 0 and (e.units or 0) >= DEPTH_UNITS and fresh() then
        return e.market
    end
end

-- The sale figures of a list of entries together: sold and proven a day, what was paid (by the
-- sales), the share that sells (by the listings ended), the listings ended. nil without any ended.
local function pooled(list)
    local sold, proven, events, paid_sum, rate_sum, recent_sum, recent_sold = 0, 0, 0, 0, 0, 0, 0
    for _, e in ipairs(list) do
        local n = e.events or 0
        if n > 0 then
            local s = (e.sold10 or 0) / 10
            sold, proven, events = sold + s, proven + (e.proven10 or 0) / 10, events + n
            paid_sum = paid_sum + (e.paid or 0) * s
            rate_sum = rate_sum + (e.rate1000 or 0) / 1000 * n
            -- (the last 3 days' by the versions' 14 days' sales: the file has no 3 days' count)
            if e.paid3 and e.paid3 > 0 then
                recent_sum, recent_sold = recent_sum + e.paid3 * s, recent_sold + s
            end
        end
    end
    if events == 0 then
        return
    end
    return {sold = sold, proven = proven, events = events, rate = rate_sum / events, paid = sold > 0 and paid_sum / sold or nil,
        paid3 = recent_sold > 0 and recent_sum / recent_sold or nil}
end

-- What sells, for an item: on the player's house, else (fewer than ENOUGH_EVENTS ended there) in the
-- region, every house together; nil when neither has seen enough end. A table:
--   sold      sales a day; proven: of those, bought in part (a buyer must have)
--   paid      what they sold for, per unit (nil when none sold); paid3: the same over the last 3 days (nil when none
--             sold in them)
--   rate      the share of listings that sold, 0 to 1; events: how many ended, for how sure that is
--   where     'house' or 'region'
-- price_key: the figures of that key (an ending by its name, or the plain item); without one, every
-- key of the item together, endings and all (as one item).
function M.sales(item_id, price_key)
    local data = type(item_id) == 'number' and data()
    local own = data and side()
    if not own then
        return
    end
    -- plain and whole-item answers are kept until other data is read; an ending's until the game names another
    -- version of the item's endings too (ending_keys; kept since 2026-11-30, when the Deals tab began to ask an
    -- ending's own figures for every row at each sort). An item without endings has one answer for both, kept once.
    if plain(price_key) and item_keys(data, item_id) == only then
        price_key = nil
    end
    local cacheable = price_key == nil or plain(price_key)
    local id = cacheable and item_id .. ':' .. tostring(price_key)
    if cacheable and sales_known[id] ~= nil then
        return sales_known[id] or nil
    end
    local keys
    if price_key == nil then
        keys = item_keys(data, item_id)
    elseif plain(price_key) then
        keys = {item_id}
    else
        ending_keys(data, item_id, price_key)
        local known = endings[item_id]
        local kept = known.sales[price_key]
        if kept ~= nil then
            return kept or nil
        end
        keys = known.by_price_key[price_key] or empty
    end
    local found
    for _, which in ipairs({own, 'R'}) do
        local figures = pooled(entries_of(data, keys, which))
        if figures and figures.events >= ENOUGH_EVENTS then
            figures.where = which == 'R' and 'region' or 'house'
            found = figures
            break
        end
    end
    if cacheable then
        sales_known[id] = found or false
    else
        endings[item_id].sales[price_key] = found or false
    end
    return found
end

-- An item at Blackwater, or nil when the data has nothing for it there. Plain items only.
--   paid      what buyers paid there a unit: the lower middle of the 14 days' prices, by their units (the data file's
--             field 10, as on the normal house; nil when none sold there). The price one is counted to sell for there
--             is the one price to post at, from these (core/outcomes.lua, blackwater_each; core/post_price.lua)
--   usual     the usual price there (usual_of, as on the normal house): what sellers asked. Shown, never counted (0.11.2)
--   lowest    the cheapest real listing there now; units: how many are listed
--   seen      EVIDENCE_UNITS or more are listed there now: its price there is today's
--   sold      sold a day there: listings gone while they had time left, a repost too since 2026-12-03 (close
--             to Goldwright's "proven", which counted partial buys and sweeps); proven: of those,
--             bought in part
--   rate      the share of its listings there that sold, 0 to 1; nil while fewer than ENOUGH_EVENTS
--             have ended there (events: how many have), as market.sales goes by
-- Until 0.11.2 the price was the lowest of what sellers usually ask there (usual), the cheapest listed there and the
-- other faction's own house's market now (the owner, 2026-11-23, of Dark Iron Bar shown at twice what both houses sold
-- it for), never what buyers paid there; the owner, 2026-12-07: "please make sure we treat the normal AH and blackwater
-- the same". Measured that day (tools/calibrate, K; houses 110, 113 and 116, 11-28 to 12-05): what sellers ask there
-- was 1.17 times what buyers paid there the next two days (off 32.6% at the median, against 23.3% for what buyers paid
-- before), and of the deals it found carried there from the Alliance house, with each capped by the cheapest there, 83%
-- paid against 95%; the other faction's house as a ceiling read 0.80 of what was paid there, and found 2,123 of those
-- deals where what buyers paid found 5,528. Of the owner's own 21 resales there, 12-04 to 12-06, the 6 Eagle Owls
-- (asked 1g 51s there, paid 90s) would not have been deals. Kept as sales' answers are: the Deals table asks at each
-- redraw and sort.
function M.blackwater(item_id)
    local data = type(item_id) == 'number' and data()
    if not data then
        return
    end
    local found = blackwater_known[item_id]
    if found ~= nil then
        return found or nil
    end
    found = false
    local e = entry(data, item_id, 'N')
    if e then
        local events = e.events or 0
        found = {usual = usual_of(e), lowest = e.lowest, units = e.units or 0, paid = e.paid and e.paid > 0 and e.paid or nil,
            seen = (e.units or 0) >= EVIDENCE_UNITS, sold = (e.sold10 or 0) / 10, proven = (e.proven10 or 0) / 10,
            rate = events >= ENOUGH_EVENTS and (e.rate1000 or 0) / 1000 or nil, events = events}
    end
    blackwater_known[item_id] = found
    return found or nil
end

-- The data's hour profiles, for the player's own house: for every tab's Best time to post (core/item_facts.lua,
-- post_hours), for plain items and for gear with an ending (the first of its keys: an hour profile is not added up across
-- versions).
local function series_text(section, price_key, item_id, which)
    local data = data()
    local house = which or side()
    if not (data and house and type(data[section]) == 'table' and type(item_id) == 'number') then
        return
    end
    local key = item_id
    if type(price_key) == 'string' and not plain(price_key) then
        local e = item(price_key, item_id)
        key = e and e.key
    end
    local sides = key and data[section][key]
    local text = type(sides) == 'table' and sides[house]
    if type(text) == 'string' then
        return text, data
    end
end
-- the numbers of a line of the data, in order; false where one is not known
local function numbers(text)
    local out, n = {}, 0
    for field in string.gmatch(text .. ',', '([^,]*),') do
        n = n + 1
        out[n] = n36(field) or false
    end
    return out, n
end

-- The data's day sections (hist, sold, paid) of an item on a house, every version of an ending's name as one: an
-- ending's keys are every version whose name has the ending, a plain item's its own (the list is the module's, read
-- before the next call). Until 2026-12-08 the market and what buyers paid were the first version's alone, beside every
-- version's sales; that day every key with a figure got its lines (tools/data/collect.py; the owner: "If we have the data
-- it should be used and exposed to the user, even if thin"), so an ending's versions each have theirs.
local own_key = {}
local function day_keys(data, price_key, item_id)
    if type(price_key) == 'string' and not plain(price_key) then
        return ending_keys(data, item_id, price_key) or empty
    end
    own_key[1] = item_id
    return own_key
end
-- a key's line of a day section on a house: its numbers and how many; nil without one
local function day_line(data, section, key, house)
    local sides = type(data[section]) == 'table' and data[section][key]
    local text = type(sides) == 'table' and sides[house]
    if type(text) == 'string' then
        return numbers(text)
    end
end
-- the day's market, {[day of the series] = copper}: the lower middle of the versions' that day, as merge takes their
-- usual prices; and how many days the lines hold
local function day_markets(data, keys, house)
    local by_day, n = {}, 0
    for _, key in ipairs(keys) do
        local values, count = day_line(data, 'hist', key, house)
        for i = 1, count or 0 do
            if values[i] and values[i] > 0 then
                by_day[i] = by_day[i] or {}
                tinsert(by_day[i], values[i])
            end
        end
        n = max(n, count or 0)
    end
    local markets = {}
    for i, list in pairs(by_day) do
        markets[i] = median(list)
    end
    return markets, n
end
-- What sold each day, {[day of the series] = units}, every version added up as its sales a day are (sales), nil where no
-- version's line knows the day; what a unit sold for that day, {[day] = copper}, the versions' by the units each sold
-- (their sold value over their units, as the collector's own day is); and how many days the lines hold. Every key that
-- sold has its sales a day since 2026-12-07 (the owner, of a cloak's chart without bars: "please add day-by-day sales
-- for everything") and what buyers paid since 2026-12-08.
local function day_sales(data, keys, house)
    local sold, paid, value, weight, n = {}, {}, {}, {}, 0
    for _, key in ipairs(keys) do
        local units, sold_n = day_line(data, 'sold', key, house)
        for i = 1, sold_n or 0 do
            if units[i] then
                sold[i] = (sold[i] or 0) + units[i]
            end
        end
        local each, paid_n = day_line(data, 'paid', key, house)
        for i = 1, paid_n or 0 do
            if each[i] and each[i] > 0 then
                -- (a day paid always has its units sold in the collector's file; one without counts once)
                local w = units and units[i] and units[i] > 0 and units[i] or 1
                value[i], weight[i] = (value[i] or 0) + each[i] * w, (weight[i] or 0) + w
            end
        end
        n = max(n, sold_n or 0, paid_n or 0)
    end
    for i, w in pairs(weight) do
        paid[i] = value[i] / w
    end
    return sold, paid, n
end

-- an item's daily markets: {{age = days ago, value}, ...}, the oldest first; nil without any (which: 'A', 'H' or 'N', the
-- player's own house when nil)
function M.daily(price_key, item_id, which)
    local data, house = data(), which or side()
    if not (data and house and type(item_id) == 'number' and type(data.histFrom) == 'number') then
        return
    end
    local markets, n = day_markets(data, day_keys(data, price_key, item_id), house)
    local today = floor((time() - data.histFrom) / 86400) -- which day of the series today is, from 0
    local list = {}
    for i = 1, n do
        if markets[i] then
            tinsert(list, {age = today - (i - 1), value = markets[i]})
        end
    end
    return #list > 0 and list or nil
end

-- An item's days on a house, for the side panel's price chart (2026-12-02, the owner: "give the option to open up the
-- price graph both for our AH and for the Blackwater so the user can compare the price movements of each, overlay with
-- volume if possible"): which is 'A', 'H' or 'N', the player's own house when nil. {{age = days ago, value = the day's
-- market (nil when none), sold = units sold that day (nil when not known), paid = what a unit sold for that day (nil when
-- none sold or the file has no paid section)}, ...}, a point for each of the 30 days with any, the oldest first; nil
-- without any. The last day's sold is so far. A file made before 2026-12-08 has a price a day and what buyers paid only
-- for items with five or more listed: the chart's line is then your scans'. paid since 0.12.0 (the study of 2026-12-08:
-- what sellers ask and what buyers pay part on a falling market, and the chart showed only the one).
function M.days(price_key, item_id, which)
    local data, house = data(), which or side()
    if not (data and house and type(item_id) == 'number' and type(data.histFrom) == 'number') then
        return
    end
    local keys = day_keys(data, price_key, item_id)
    local markets, n = day_markets(data, keys, house)
    local sold, paid, sales_n = day_sales(data, keys, house)
    local today = floor((time() - data.histFrom) / 86400)
    local list = {}
    for i = 1, max(n, sales_n) do
        local value, units, each = markets[i], sold[i], paid[i]
        if value or units or each then
            tinsert(list, {age = today - (i - 1), value = value, sold = units, paid = each})
        end
    end
    return #list > 0 and list or nil
end

-- an item's prices and how many were listed, by the hour of the day in UTC: prices[hour + 1] and
-- units[hour + 1] for the hours 0 to 23 (false where not known); nil without any
function M.hourly(price_key, item_id)
    local text = series_text('hours', price_key, item_id)
    local prices_text, units_text = string.match(text or '', '^([^/]*)/(.*)$')
    if not prices_text then
        return
    end
    return numbers(prices_text), numbers(units_text)
end

-- /prince data: what was loaded, in plain words. Nothing without it (the public build, 2026-11-29: it can never
-- have it, so it is not named): /prince data then says what the player's own scans have learned, and only that
-- (core/slash.lua).
function M.status_lines()
    local data, why, other = data()
    if why == 'missing' then
        return {}
    elseif why == 'schema' then
        return {'The Trade Prince data is in a format this version cannot read: install the newest Trade Prince.'}
    elseif why == 'other' then
        return {format('The Trade Prince data is for %s %s; this character is on %s. Only your own scans are used.', other.region or '?', other.ruleset or '?', ruleset())}
    end
    data = data or other
    local lines = {format('Trade Prince data, %s %s: newest prices %s old, %d items.', data.region or '?', data.ruleset or '?', age_text(age()), tp.size(data.items))}
    if why == 'stale' then
        tinsert(lines, 'It is more than 3 days old and not used: is its fetch running? Until it is, prices come from your own scans.')
    elseif not fresh() then
        tinsert(lines, '/reload reads a newer one, if the fetch has brought it.')
    end
    return lines
end
