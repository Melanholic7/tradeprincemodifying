select(2, ...) 'tp.core.scan_sales'

local tp = require 'tp'
local outcomes = require 'tp.core.outcomes'

local type, pairs, tonumber, floor, min, max, format, strmatch, time = type, pairs, tonumber, floor, min, max, format, strmatch, time

-- Trade Prince (2026-11-26): what sells, learned from the player's own Full scans, for Trade Prince without
-- our data (the owner: "the addon can function entirely without the data from pluto, i.e. just from
-- accumulating data through full scans and deals scanning over a few days ... a public release version").
-- Without core/market.lua's file every sales figure was unknown, and the Deals tab gave no verdict at all.
--
-- It is the collector's method (tools/data/collect.py) on two Full scans of the same house: a listing gone
-- while its time-left band said it had time left sold (or was taken down and not listed again, which the
-- collector cannot tell either); one that could have run out ran out. Forever's Full scan gives no auction id
-- (Code: GetReplicateItemInfo), so listings are matched by item and unit price:
--   - fewer listings at a price: that many ended; those whose band could have run out within the gap
--     (Short always, Medium past half an hour) are counted as run out first, the rest as sold
--   - as many listings with fewer units: bought in part, a sale a buyer must have made (proven)
--   - the player's own listings are left out (the ledger has those)
-- (Until 2026-12-03 a listing gone at one price while as many came cheaper with the item's units the same was
-- counted reposted, not sold, as the collector's repost rule did. That rule went from both: the collector's match was
-- other sellers' listings as often as not. Counted as here on pairs of the collector's hourly files, house 110, a
-- fifth of its keys, 11-25 to 12-03, this share without the rule followed the collector's own closer than with it:
-- R2 .851 against .837 over 3,982 keys, gear .879 against .859.)
-- The share is not the collector's, though: no listing is followed from one pair to the next, so one of two hours,
-- which the collector leaves out, is counted, and one gone in its last half hour or two is run out. On those pairs it
-- read 29% where the collector's read 38% for the same keys (trade goods 30 and 47%), logit(collector's) = SCALE[1] +
-- SCALE[2] x logit(this). Trust's rule (core/outcomes.lua) is fit on the collector's, so the share is handed to it on
-- that scale (rate, in sales). Pairs nearer together than an hour see more sales: Unknown by how much (E12).
-- Two scans are compared only MIN_GAP to MAX_GAP apart (past two hours a Long band could have run out too),
-- of the same character and side, of the same house, and only when they look like it (SAME_HOUSE of the listings
-- kept): a pair across Blackwater and the faction house would read as a house sold out.
--
-- Each house's own (0.10, the roadmap's public version, item 5: "Blackwater without our data"): a Full scan keeps the
-- house open as it started (core/outcomes.lua, open_house: Blackwater's by the map) and pairs only with the last of the
-- same house; what it counts is kept by house (FIELDS): the faction's under the names it always had, so a saved file
-- from before is the faction's, and Blackwater's beside it. So a player without our data learns Blackwater's sales from
-- Full scans made there (blackwater, for core/price.lua), and the faction house's are never mixed in. SAME_HOUSE stays
-- behind the map: Blackwater's map numbers are Outside (E13), and a pair the map took for one house that is two is still
-- not compared.
--
-- Kept per price key in the faction's saved data, each count halving every HALF_LIFE days (as the usual
-- price does: core/history.lua): "t#sold#ran#units#value#proven#recent_units#recent_value", t when it was last
-- written; sold and ran listings, units sold, their value in copper, units bought in part; and the units sold and their
-- value again halving every RECENT_HALF_LIFE (since 0.12.0; a line from before has the first six, and gains the two at
-- its next sale). And how long the compared pairs spanned
-- ("watched"), which sales a day are counted over. A player at the auction house in the evening sees busier
-- hours than the day's mean, so sales a day read high (Unknown by how much: calibrate.py against our data).

M.MIN_GAP = 5 * 60
M.MAX_GAP = 2 * 60 * 60
M.SAME_HOUSE = .5
M.HALF_LIFE = 7
-- What buyers paid of late (sales' paid3): the units sold and their value counted again, halving every day, read while
-- RECENT_UNITS or more are left: one unit sold three days ago weighs an eighth. The scans' stand-in for our data's last
-- 72 hours (core/post_price.lua, resale_paid: with nobody else listing, a resale counts the lower of it and paid). 0.12.0, the
-- owner, 2026-12-08: "Build the recommended changes", of which the public build's was the same figure from the scans.
-- The 72 hours were measured on our data (tools/calibrate/post_price.py, L2); this count is their shape, not measured
-- on scans (no player's scans were kept to replay).
M.RECENT_HALF_LIFE = 1
M.RECENT_UNITS = .125
M.ENOUGH_EVENTS = 5
-- this share on the collector's scale (the header): logit(collector's) = SCALE[1] + SCALE[2] x logit(this)
M.SCALE = {.400, .957}
-- the least time a listing had left in each band (Enum.AuctionHouseTimeLeftBand 0 to 3: Short, Medium,
-- Long, Very long; Code, Forever's interface); the collector's LEAST
M.BAND_LEAST = {[0] = 0, [1] = 1800, [2] = 7200, [3] = 43200}
-- a line whose counts have all faded under this is forgotten (forget)
FADED = .05
-- the saved data's fields of each house ('faction' or 'neutral', core/outcomes.lua's words): what is counted by key,
-- what the pairs spanned, and the last Full scan kept through a /reload
FIELDS = {
    faction = {lines = 'scan_sales', watched = 'scan_sales_watched', last = 'scan_sales_last'},
    neutral = {lines = 'scan_sales_neutral', watched = 'scan_sales_neutral_watched', last = 'scan_sales_neutral_last'},
}
local function fields(house)
    return FIELDS[house] or FIELDS.faction
end
-- a house as kept here: 'neutral', else 'faction'
local function house_of(house)
    return house == 'neutral' and 'neutral' or 'faction'
end

local previous = {} -- by house, the last Full scan's snapshot there: this session's, or one kept through a /reload (restore)
local generation = 0 -- moves at every write: sales' answers are kept until then
local answers, answers_at, answers_minute = {faction = {}, neutral = {}, blackwater = {}}, nil, nil
local by_item, by_item_at = {}, nil

-- a house's lines (price key -> "t#sold#ran#units#value#proven"), and the saved data they are in; nil where none are
-- kept, unless make (finish: the saved file gets Blackwater's only once a pair there is counted)
local function store(house, make)
    local data = tp.faction_data
    if not data then
        return
    end
    local name = fields(house).lines
    if make and type(data[name]) ~= 'table' then
        data[name] = {}
    end
    return type(data[name]) == 'table' and data[name] or nil, data
end

local function fade(value, from, now, half_life)
    if not value or value == 0 or not from or now <= from then
        return value or 0
    end
    return value * .5 ^ ((now - from) / ((half_life or HALF_LIFE) * 86400))
end

-- a saved line read: t, sold, ran, units, value, proven, recent_units, recent_value (the last two 0 on a line from before
-- 0.12.0)
local LINE = '^(%d+)#([%d.]+)#([%d.]+)#([%d.]+)#([%d.]+)#([%d.]+)'
function M.read_line(line)
    if type(line) ~= 'string' then
        return
    end
    local t, sold, ran, units, value, proven, recent_units, recent_value = strmatch(line, LINE .. '#([%d.]+)#([%d.]+)$')
    if not t then
        t, sold, ran, units, value, proven = strmatch(line, LINE .. '$')
        if not t then
            return
        end
    end
    return tonumber(t), tonumber(sold), tonumber(ran), tonumber(units), tonumber(value), tonumber(proven),
        tonumber(recent_units) or 0, tonumber(recent_value) or 0
end

local function write_line(t, sold, ran, units, value, proven, recent_units, recent_value)
    return format('%d#%.3f#%.3f#%.3f#%.0f#%.3f#%.3f#%.0f', t, sold, ran, units, value, proven, recent_units, recent_value)
end

-- what the compared pairs at a house spanned: seconds (faded), the pairs compared, and when it was last written
local function watched(data, now, house)
    local t, seconds, pairs_seen = strmatch(data[fields(house).watched] or '', '^(%d+)#([%d.]+)#(%d+)$')
    if not t then
        return 0, 0
    end
    return fade(tonumber(seconds), tonumber(t), now or time()), tonumber(pairs_seen)
end

-- A Full scan as it is read: new_snapshot, add for every listing, finish at its end. A whole house is about
-- 200,000 listings over 20,000 keys, kept until the next Full scan: so per key one table, of unit price ->
-- one number holding the listings at that price, how many of them were in the Short and the Medium band, and
-- their units (pack, unpack); 39 MB as four tables a key, 16 as one, in a test of that size (2026-11-26).
local SHORT, MEDIUM, UNITS = 1024, 1048576, 1073741824
local function unpack_counts(v)
    if not v then
        return 0, 0, 0, 0
    end
    return v % SHORT, floor(v / SHORT) % 1024, floor(v / MEDIUM) % 1024, floor(v / UNITS)
end
M.unpack_counts = unpack_counts

-- house: the one open as the scan starts ('faction' when not given)
function M.new_snapshot(house)
    return {prices = {}, item = {}, units = {}, listings = 0, house = house_of(house)}
end

-- one listing: its price key, item ID, unit price in copper, units, time-left band (0 to 3, nil when not
-- known: counted as one that could run out) and whether it is the player's own
function M.add(snap, key, item_id, unit_price, units, band, own)
    if own or not key or not unit_price or unit_price <= 0 then
        return
    end
    local t = snap.prices[key]
    if not t then
        t = {}
        snap.prices[key], snap.item[key], snap.units[key] = t, item_id, 0
    end
    local v = t[unit_price] or 0
    -- (a thousand listings of one key at one price are counted as 1,023: the count has ten bits)
    if v % SHORT < SHORT - 1 then
        local add = 1 + (units or 1) * UNITS
        if band == nil or band == 0 then
            add = add + SHORT
        elseif band == 1 then
            add = add + MEDIUM
        end
        t[unit_price] = v + add
    end
    snap.units[key] = snap.units[key] + (units or 1)
    snap.listings = snap.listings + 1
end

-- What one key did between two snapshots, gap seconds apart (its prices and units in each; nil when it was not
-- listed): sold listings, run out, units sold, their value, units bought in part, and how many of its earlier
-- listings are still there (for SAME_HOUSE).
function M.compare_key(was, was_units, now, now_units, gap)
    local sold, ran, units, value, proven, kept = 0, 0, 0, 0, 0, 0
    for price, v1 in pairs(was) do
        local n1, short, medium, u1 = unpack_counts(v1)
        local n2, _, _, u2 = unpack_counts(now and now[price])
        kept = kept + min(n1, n2)
        if n2 < n1 then
            local ended = n1 - n2
            local could_run_out = short + (gap > BAND_LEAST[1] and medium or 0)
            local out = min(ended, could_run_out)
            local gone = ended - out
            ran = ran + out
            if gone > 0 then
                sold = sold + gone
                local each = max(0, u1 - u2) / ended
                units = units + each * gone
                value = value + each * gone * price
            end
        elseif n2 == n1 and u2 < u1 then
            proven = proven + (u1 - u2)
            units = units + (u1 - u2)
            value = value + (u1 - u2) * price
        end
    end
    return sold, ran, units, value, proven, kept
end

-- (a snapshot no later one can pair with any more is let go: half the memory of a scan, until logout; and the
-- form kept for a /reload with it)
local function let_go(snap)
    return function()
        if previous[snap.house] == snap then
            previous[snap.house] = nil
            local data, name = tp.faction_data, fields(snap.house).last
            if data and data[name] and data[name].at == snap.at then
                data[name] = nil
            end
        end
    end
end

-- Trade Prince (2026-11-26, the owner's /prince test: two Full scans with a /reload between were never compared;
-- the snapshot lived in memory only): the last Full scan is also kept in the saved data while one could still
-- pair with it, as one line a key, "price:counts;price:counts" in whole numbers (this Lua reads no other base
-- past 32 bits), written in the scan's thread (it pauses). At login it is the one the next Full scan is compared
-- with when it is under MAX_GAP old, its lines unpacked only then; at logout one past MAX_GAP goes. About 3 to 5 MB
-- of the saved file while it is kept (the owner: "keep the last scan through a /reload while it's under 2 hours").
function M.keep(snap)
    local data = tp.faction_data
    if not data then
        return
    end
    local keys, i = {}, 0
    for key, prices in pairs(snap.prices) do
        i = i + 1
        local parts = {}
        for price, v in pairs(prices) do
            -- (%.0f, never %d: the game's %d stops at 32 bits, and a listing at its highest price, 999,999,999,999
            -- copper, stopped the Full scan: "integer overflow attempting to store 999999999999", Seen 2026-11-27)
            parts[#parts + 1] = format('%.0f:%.0f', price, v)
        end
        keys[key] = table.concat(parts, ';')
        tp.coro_slice(i, 200)
    end
    data[fields(snap.house).last] = {at = snap.at, listings = snap.listings, keys = keys}
end

-- a kept key's line: its prices (unit price -> packed counts) and its units
function M.unpack_line(text)
    local prices, units = {}, 0
    for price, v in string.gmatch(text or '', '(%d+):(%d+)') do
        v = tonumber(v)
        prices[tonumber(price)] = v
        units = units + floor(v / UNITS)
    end
    return prices, units
end

-- a house's kept scan as a snapshot to compare with: its keys' lines unpacked as they are compared (finish)
local function restore(data, house)
    house = house_of(house)
    local name = fields(house).last
    local last = data and data[name]
    if type(last) ~= 'table' or type(last.at) ~= 'number' or type(last.keys) ~= 'table' or time() - last.at > MAX_GAP then
        if data then
            data[name] = nil
        end
        return nil
    end
    return {kept = last.keys, at = last.at, faction = data, listings = last.listings or 0, partial = {}, house = house}
end
M.restore = restore

-- The end of a Full scan: compared with the last one of its house (snap.house, new_snapshot's) when they make a pair,
-- its counts kept by that house; then it is the one the next there is compared with. at: when it was read (time);
-- partial: item IDs not every listing of which loaded (left out of both). Runs in the scan's thread: it pauses
-- (tp.coro_slice). Returns what it counted ({keys, sold, ran, gap, house}), or nil and why not.
-- Returns a third value with 'gap': how far apart the two were, in seconds.
function M.finish(snap, at, partial)
    local data = tp.faction_data
    local house = house_of(snap.house)
    snap.house, snap.at, snap.faction, snap.partial = house, at, data, partial or {}
    local was = previous[house]
    previous[house] = snap
    if C_Timer and C_Timer.After then
        C_Timer.After(MAX_GAP + 60, let_go(snap))
    end
    -- (kept for a /reload before anything else: whatever the comparison says, this is the next one's)
    keep(snap)
    if not was or not data then
        return nil, 'first'
    elseif was.faction ~= data then
        return nil, 'other character'
    end
    local gap = at - was.at
    if gap < MIN_GAP or gap > MAX_GAP then
        return nil, 'gap', gap
    end
    local found, kept_all, i = {}, 0, 0
    for key, value in pairs(was.kept or was.prices) do
        i = i + 1
        local prices, units, item_id
        if was.kept then
            prices, units = unpack_line(value)
            item_id = tonumber(strmatch(key, '^(%d+)'))
        else
            prices, units, item_id = value, was.units[key], was.item[key]
        end
        if not (was.partial[item_id] or snap.partial[item_id]) then
            local sold, ran, units, value, proven, kept = compare_key(prices, units, snap.prices[key], snap.units[key], gap)
            kept_all = kept_all + kept
            if sold > 0 or ran > 0 or proven > 0 then
                found[key] = {sold, ran, units, value, proven}
            end
        end
        tp.coro_slice(i, 200)
    end
    if was.listings == 0 or kept_all / was.listings < SAME_HOUSE then
        return nil, 'not the same house'
    end
    local lines = store(house, true)
    local total = {keys = 0, sold = 0, ran = 0, gap = gap, house = house}
    i = 0
    for key, f in pairs(found) do
        i = i + 1
        local t, sold, ran, units, value, proven, recent_units, recent_value = read_line(lines[key])
        lines[key] = write_line(at, fade(sold, t, at) + f[1], fade(ran, t, at) + f[2], fade(units, t, at) + f[3], fade(value, t, at) + f[4],
            fade(proven, t, at) + f[5], fade(recent_units, t, at, RECENT_HALF_LIFE) + f[3], fade(recent_value, t, at, RECENT_HALF_LIFE) + f[4])
        total.keys, total.sold, total.ran = total.keys + 1, total.sold + f[1], total.ran + f[2]
        tp.coro_slice(i, 200)
    end
    local seconds, pairs_seen = watched(data, at, house)
    data[fields(house).watched] = format('%d#%.0f#%d', at, seconds + gap, pairs_seen + 1)
    generation = generation + 1
    return total
end

-- (the last scans are let go: a test, or the player on another character)
function M.reset()
    previous = {}
    generation = generation + 1
end

-- whether any pair of Full scans has been compared for this character's side, at a house ('faction' when not given,
-- or 'neutral')
function M.known(house)
    local data = tp.faction_data
    return data ~= nil and (select(2, watched(data, nil, house))) > 0
end

-- a house's price keys by item ID, made again after a write
local function keys_of(item_id, house)
    if by_item_at ~= generation then
        by_item, by_item_at = {}, generation
    end
    local of_house = by_item[house]
    if not of_house then
        of_house = {}
        by_item[house] = of_house
        for key in pairs(store(house) or of_house) do
            local id = tonumber(strmatch(key, '^(%d+):'))
            if id then
                local list = of_house[id]
                if not list then
                    list = {}
                    of_house[id] = list
                end
                list[#list + 1] = key
            end
        end
    end
    return of_house[item_id]
end

-- What sells, for an item, as core/market.lua's sales gives it: {sold (a day), proven (a day), events (listings
-- ended), rate (the share of them that sold), paid (per unit), paid3 (of late: RECENT_HALF_LIFE), where = 'scans'}; nil
-- under ENOUGH_EVENTS ended.
-- price_key: that key's own (an ending, or the plain item's "id:0"); without one, every key of the item. house: whose
-- ('faction' when not given, the player's faction's house, which the price layer calls this house; or 'neutral').
-- Asked on the Deals tab's paths, so an answer is kept (until the next write, or a minute: the counts fade by
-- the day) and asking again builds nothing.
local sum = {}
local function count(lines, key, now)
    local t, s, r, u, v, p, ru, rv = read_line(lines[key])
    if t then
        sum.sold, sum.ran, sum.units = sum.sold + fade(s, t, now), sum.ran + fade(r, t, now), sum.units + fade(u, t, now)
        sum.value, sum.proven = sum.value + fade(v, t, now), sum.proven + fade(p, t, now)
        sum.recent_units = sum.recent_units + fade(ru, t, now, RECENT_HALF_LIFE)
        sum.recent_value = sum.recent_value + fade(rv, t, now, RECENT_HALF_LIFE)
    end
end
-- (the answers of this minute and generation, by house; started over when either moves)
local function answers_now(now)
    local minute = floor(now / 60)
    if answers_at ~= generation or answers_minute ~= minute then
        answers, answers_at, answers_minute = {faction = {}, neutral = {}, blackwater = {}}, generation, minute
    end
    return answers
end
-- a share counted here on the collector's scale (SCALE)
function M.on_scale(share)
    return outcomes.logistic(SCALE[1] + SCALE[2] * outcomes.logit(share))
end

function M.sales(item_id, price_key, house)
    local data = tp.faction_data
    if type(item_id) ~= 'number' or not data then
        return
    end
    house = house_of(house)
    local now = time()
    local of_house = answers_now(now)[house]
    local of_item = of_house[item_id]
    local slot = price_key or 0
    if of_item then
        local known = of_item[slot]
        if known ~= nil then
            return known or nil
        end
    else
        of_item = {}
        of_house[item_id] = of_item
    end
    local lines = store(house)
    local seconds = watched(data, now, house)
    local found = false
    if lines and seconds > 0 then
        sum.sold, sum.ran, sum.units, sum.value, sum.proven, sum.recent_units, sum.recent_value = 0, 0, 0, 0, 0, 0, 0
        if price_key then
            count(lines, price_key, now)
        else
            local keys = keys_of(item_id, house)
            for i = 1, keys and #keys or 0 do
                count(lines, keys[i], now)
            end
        end
        local events = sum.sold + sum.ran
        if events >= ENOUGH_EVENTS then
            local days = seconds / 86400
            found = {sold = sum.units / days, proven = sum.proven / days, events = events, rate = on_scale(sum.sold / events),
                paid = sum.units > 0 and sum.value / sum.units or nil, where = 'scans',
                paid3 = sum.recent_units >= RECENT_UNITS and sum.recent_value / sum.recent_units or nil}
        end
    end
    of_item[slot] = found
    return found or nil
end

-- An item at Blackwater from the player's own Full scans there (plain items), in core/market.lua's blackwater shape, for
-- the price layer to give where our data has none (core/price.lua, blackwater):
--   paid          what buyers paid there, per unit, which the price counted there is (core/post_price.lua: nothing
--                 listed there is known). The scans alone know no usual price there, no cheapest listing there now and
--                 nothing of the other faction's house, so usual, lowest and units are nil, and seen (listed there
--                 today) is not known: nil
--   sold, proven, rate, events   as sales gives them, there
--   where         'scans'
-- nil under ENOUGH_EVENTS ended there, or while none sold there (nothing says what one brings). Kept as sales' answers
-- are, and asked again builds nothing: the Deals table asks for its Blackwater deals at each redraw and sort.
function M.blackwater(item_id)
    -- (nothing asked, nothing kept, while no pair there was compared: the Deals rounds ask for every item)
    local data = tp.faction_data
    if type(item_id) ~= 'number' or not data or not data[FIELDS.neutral.watched] then
        return
    end
    local known = answers_now(time()).blackwater
    local found = known[item_id]
    if found == nil then
        found = false
        local sold = sales(item_id, item_id .. ':0', 'neutral')
        if sold and sold.paid then
            found = {paid = sold.paid, sold = sold.sold, proven = sold.proven, rate = sold.rate,
                events = sold.events, where = 'scans'}
        end
        known[item_id] = found
    end
    return found or nil
end

-- What has been learned at a house ('faction' when not given, or 'neutral'), for /prince data: pairs compared, hours
-- they spanned, items with sales seen
function M.status(house)
    local data = tp.faction_data
    if not data then
        return 0, 0, 0
    end
    local seconds, pairs_seen = watched(data, nil, house)
    local items = 0
    for _ in pairs(store(house) or empty) do
        items = items + 1
    end
    return pairs_seen, seconds / 3600, items
end

-- What has been learned in a line: for /prince data, and (short) the settings' Prices row without our data,
-- under its name, Your scans (gui/settings.lua: one short line, "3 pairs compared, sales seen of 1240 items.").
-- Says how to start while no pair has been compared. The long form adds Blackwater's, once a pair there is.
function M.status_line(short)
    local pairs_seen, hours, items = status()
    if pairs_seen == 0 then
        return short and 'No pair yet: two Full scans 15 minutes to 2 hours apart show what sells.'
            or 'Your Full scans: none compared yet. Two Full scans 15 minutes to 2 hours apart show what sells, which Good, Maybe and Skip go by.'
    end
    if short then
        return format('%s compared, sales seen of %s.', tp.count_text(pairs_seen, 'pair'), tp.count_text(items, 'item'))
    end
    local said = format('%s compared (%s), sales seen of %s', tp.count_text(pairs_seen, 'pair'), tp.count_text(floor(hours * 10 + .5) / 10, 'hour'), tp.count_text(items, 'item'))
    local there_pairs, _, there_items = status('neutral')
    if there_pairs > 0 then
        said = said .. format('; at Blackwater %s, of %s', tp.count_text(there_pairs, 'pair'), tp.count_text(there_items, 'item'))
    end
    return 'Your Full scans: ' .. said .. '. Each pair 15 minutes to 2 hours apart adds to it.'
end

-- Lines that have faded to nothing are forgotten at login (in a thread: it pauses), at each house.
-- now: given by tests. Returns how many went.
function M.forget(now)
    now = now or time()
    local gone, i = 0, 0
    for _, house in ipairs{'faction', 'neutral'} do
        local lines = store(house)
        for key, line in pairs(lines or {}) do
            i = i + 1
            local t, sold, ran, units = read_line(line)
            if not t or fade(sold + ran + units, t, now) < FADED then
                lines[key] = nil
                gone = gone + 1
            end
            tp.coro_slice(i, 500)
        end
    end
    generation = generation + 1
    return gone
end

-- at login: the last Full scan of each house, kept through a /reload while one could still pair with it; the
-- faction's, and Blackwater's
function M.restore_previous()
    local data = tp.faction_data
    previous = {faction = restore(data, 'faction'), neutral = restore(data, 'neutral')}
    return previous.faction, previous.neutral
end

-- at logout: one past MAX_GAP is not written into the saved file
function M.drop_stale(now)
    local data = tp.faction_data
    for _, house in ipairs{'faction', 'neutral'} do
        local name = fields(house).last
        local last = data and data[name]
        if last and (type(last.at) ~= 'number' or (now or time()) - last.at > MAX_GAP) then
            data[name] = nil
        end
    end
end

function tp.event.PLAYER_LOGIN()
    restore_previous()
    tp.coro_thread(function()
        forget()
    end)
end

function tp.event.LOADED()
    tp.event_listener('PLAYER_LOGOUT', function() drop_stale() end)
end

-- What a Full scan's comparison came to, as a line for the chat after the scan's own (frame.lua): what sold and
-- ran out since the last, or why it was not compared and what would make a pair. nil for nothing worth saying.
-- house: the scan's (new_snapshot's); at Blackwater's the line says so, and that the last there is what it pairs with.
function M.result_line(total, why, gap, house)
    local head, there = 'Full scan: ', ''
    if house_of(house or total and total.house) == 'neutral' then
        head, there = 'Full scan at Blackwater: ', ' there'
    end
    if total then
        return format('%sagainst the one%s %d min before, %s sold and %s ran out, of %s. /prince data says what your Full scans add up to.', head, there,
            floor(total.gap / 60 + .5), tp.count_text(floor(total.sold + .5), 'listing'), tp.count_text(floor(total.ran + .5), 'listing'), tp.count_text(total.keys, 'item'))
    elseif why == 'first' then
        return format('%snothing to compare it with yet. Another%s 15 minutes to 2 hours from now shows what sells%s.', head, there, there)
    elseif why == 'gap' and gap then
        return gap < MIN_GAP and format('%sthe last%s was only %d min before, so they were not compared (from 5 minutes apart).', head, there, floor(gap / 60))
            or format('%sthe last%s was %d min before, so they were not compared (up to 2 hours apart).', head, there, floor(gap / 60 + .5))
    elseif why == 'not the same house' then
        return head .. 'not compared with the last, which read another auction house.'
    end
end
