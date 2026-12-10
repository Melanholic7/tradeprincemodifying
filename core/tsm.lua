select(2, ...) 'tp.core.tsm'

local tp = require 'tp'
local outcomes = require 'tp.core.outcomes'

-- (read once, not through the module's environment on every call: the Sniper asks about every item)
local type, pairs, ipairs, tonumber, max, min, floor, time, pcall = type, pairs, ipairs, tonumber, max, min, floor, time, pcall

-- Trade Prince: TradeSkillMaster's prices, read from the player's own TSM when it is loaded (decision 23, 2026-12-02;
-- the owner: "add TSM data on top and keep the private and public releases separate, i.e. with the private release
-- using both our private data collected on pluto as well as the TSM data + scans where useful and for the public they
-- will only use TSM data + scans"). The price layer (core/price.lua) asks here after our data (core/market.lua) and
-- the player's own scans; it is the public build's only source besides those scans.
--
-- Why on top and not in our data's place (measured 2026-12-02 on the owner's house, TSM's file against the collector's
-- of the same hour): its prices are the same Blizzard snapshot (the latest market: median ratio 1.00, rank correlation
-- 1.00); its share that sells, from its users' own sales, ranked the owner's purchases that resold within two days
-- better (.68 against .55, 75 purchases, the margins overlapping), but ranked worse which of the listings posted as the
-- cheapest sold within 6 hours (.62 against .69 on 881,936 on the owner's house, .61 against .70 on 265,807 on the
-- Horde house, held out). And our data alone has Blackwater, gear by its ending (TSM has one price for every ending:
-- Seen in its file, 2026-11-15) and prices by the hour (TSM has none: Code, 4.15.11's AuctionDB takes five blocks of
-- data, none by the hour, and none of its price sources is).
--
-- Read through TSM_API, the interface TSM gives other addons (Code: 4.15.11, App/API.lua), never its files:
-- TSM_API.GetCustomPriceValue(source, "i:<item ID>") with its AuctionDB sources (LibTSMApp/Source/Config/
-- AuctionDBConfig.lua):
--   DBMarket            this house's market value (Outside: TSM's mean over 14 days, the recent counting more)
--   DBRecent            the market of TSM's latest snapshot of this house; DBMinBuyout its cheapest listing;
--                       DBNumAuctions how many auctions it had
--   DBRegionSaleAvg     what buyers paid, from TSM's users' own sales over the region
--   DBRegionSaleRate    the share of those users' auctions that sold, 0 to 1 (TSM divides its thousandths by 1000)
--   DBRegionSoldPerDay  how many those users sold a day, for one house of the region
-- A value of 0 comes back as nothing (Code: CustomString.GetValue without allowZero), so "never sells" reads as not
-- known. The two shares are asked times 1000, as TSM's own tooltip asks for DBRegionSoldPerDay (Code:
-- Tooltip/Internal/AuctionDB.lua), so no rounding on the way can take their decimals.
--
-- How old the data is: TSM_API does not say. TSM's AppHelper hands each block to the global TSM_APPHELPER_LOAD_DATA
-- as the game loads it (Code: LibTSMService/Source/AppHelper/AppHelper.lua; until PLAYER_LOGIN), each block's text
-- starting "return {downloadTime=<Unix seconds>,". A hook after that function (hooksecurefunc: TSM's own runs as
-- before) reads the time and nothing else. It is in place only if Trade Prince loads after TradeSkillMaster (its
-- OptionalDeps) and before TradeSkillMaster_AppHelper (Outside: the game loads addons in the order of their names,
-- dependencies first; Unknown on Forever until seen in game: /prince data says whether the age is known). Without
-- it the age is not known: the prices are used, but TSM's latest snapshot never counts as today's market (recent).

-- TSM's data older than this is not used: its desktop app has stopped, and prices may have moved
STALE_SECONDS = 3 * 24 * 60 * 60
M.STALE_SECONDS = STALE_SECONDS
-- Its latest snapshot counts as today's market while it is under this old (TSM's app brings this house's about every
-- hour: Seen 2026-12-02, a block 25 minutes old; the game reads it at login and /reload only)
RECENT_SECONDS = 2 * 60 * 60
M.RECENT_SECONDS = RECENT_SECONDS
-- A market of fewer auctions than this is the cheapest listing itself (the bar TSM's market was held to until
-- 2026-11-25), so a cheap listing that was in the snapshot would be its own "market" and never opened
DEPTH_LISTINGS = 5
M.DEPTH_LISTINGS = DEPTH_LISTINGS
-- The days DBMarket counts as (Outside: TSM's market value is its mean over 14 days): the usual price of the player's
-- own scans wins only when it rests on more
TSM_DAYS = 14
M.TSM_DAYS = TSM_DAYS

-- TSM's sale figures on the scale the Deals rule was fit on (our collector's, every listing followed:
-- core/outcomes.lua, posting_sells), measured 2026-12-02 (tools/calibrate's G1 with TSM's share in place of ours: TSM's
-- file of 2026-11-25 against the collector's listings of 2026-11-25 to 12-01):
--   the share   one posting as the cheapest at 0.85 to 1.05 of what buyers paid (TSM's) sold within 6 hours
--               .088 + .352 x TSM's share (881,936 listings on the owner's house, 110; gear .091 + .244, trade goods
--               .111 + .392). Held out on the Horde house (113, 265,807): said 16, 25, 33 and 42%, sold 14, 21, 31 and
--               38%. The rule's own line is .065 + .83 x ours, so TSM's share reaches the rule as at most .45 of
--               ours: TSM's share tells one posting's chance less sharply. It is handed to the rule as the share of
--               ours its line gives that same chance at (rule_share).
--   sold a day  TSM's figure is a sample, its users' sales: on the owner's house every sale seen was 3.65 times it at
--               the median (5,452 items, the same day). The bars on sales a day (outcomes.SELLS_DAILY, the Deals
--               tab's supply) were set on that house's figures, so TSM's is counted at SOLD_SCALE times. Other houses
--               sell more or less than the owner's: Unknown by how much, until the player's own scans are held
--               against it.
--   the new count (2026-12-03): the collector's count of what went was mended (tools/data/collect.py: no repost rule,
--               and the listings too short to be seen selling left out) and Trust's rule fit again on it
--               (core/outcomes.lua). The rule's line of the time, OLD_BASE + OLD_SLOPE x our share, gives the share TSM's
--               chance came to on the old count; the shares the Deals tab logged on that count from 2026-11-29 against
--               the new count of the same items at the same moment (1,891 deals, 50 or more ended both ways) give
--               logit(new) = OLD_TO_NEW[1] + OLD_TO_NEW[2] x logit(old): old 6% is 31% now, 15% 39%, 25% 44%, 35% 52%.
--               TSM's share reaches the rule through both, so on the new count it spans about 26% (TSM's 2%) to 52%
--               (TSM's 90%): it still tells a posting's chance less sharply than ours.
TSM_POSTING_BASE, TSM_POSTING_SLOPE = .088, .352
OLD_BASE, OLD_SLOPE = .065, .83
OLD_TO_NEW = {.230, .396}
SOLD_SCALE = 3.65
M.TSM_POSTING_BASE, M.TSM_POSTING_SLOPE, M.SOLD_SCALE = TSM_POSTING_BASE, TSM_POSTING_SLOPE, SOLD_SCALE

-- the download time of each of TSM's blocks the hook saw, by its tag and where it is for ("PvP-Alliance",
-- "Forever-EU"): {[tag] = {[where] = Unix seconds}}. The module's own, not a local, so a test can start from nothing;
-- reset leaves it (the blocks come once, before PLAYER_LOGIN resets the rest).
seen_blocks = {}
local REALM_BLOCKS = {AUCTIONDB_NON_COMMODITY_DATA = true, AUCTIONDB_NON_COMMODITY_SCAN_STAT = true}
local REGION_BLOCKS = {AUCTIONDB_REGION_SALE = true}

-- every item's figures read so far (false: TSM has none), whether TSM has data for this house at all, and data()'s
-- answer, kept for a minute (it is asked for every item the Deals tab judges)
local prices_of, sales_of = {}, {}
local has_data
local state, state_why, state_for
-- changes whenever everything is forgotten or a block's time is read: whoever caches what this says starts over
local generation = 0
function M.generation()
    return generation
end

-- everything read and found so far forgotten (a test starts from nothing; a new login)
function M.reset()
    prices_of, sales_of, has_data, state_for = {}, {}, nil, nil
    generation = generation + 1
end

function tp.event.PLAYER_LOGIN()
    reset()
end

-- TSM's hook: a block's time, read from the start of its text (the rest is never read here)
function M.note_block(tag, where, data)
    if (REALM_BLOCKS[tag] or REGION_BLOCKS[tag]) and type(where) == 'string' and type(data) == 'string' then
        local at = tonumber(strmatch(strsub(data, 1, 64), 'downloadTime=(%d+)') or '')
        if at then
            seen_blocks[tag] = seen_blocks[tag] or {}
            seen_blocks[tag][where] = at
            generation = generation + 1
        end
    end
end
if type(_G.TSM_APPHELPER_LOAD_DATA) == 'function' then
    hooksecurefunc('TSM_APPHELPER_LOAD_DATA', function(tag, where, data) note_block(tag, where, data) end)
end

-- the newest time of the blocks of a kind for this house: a realm block is keyed by ruleset and faction
-- ("PvP-Alliance"), so one naming the player's faction first; nil when the hook saw none
local function block_time(kinds)
    local faction = UnitFactionGroup('player')
    local best, best_mine
    for tag in pairs(kinds) do
        for where, at in pairs(seen_blocks[tag] or empty) do
            if faction and strfind(where, faction, 1, true) then
                best_mine = max(best_mine or 0, at)
            end
            best = max(best or 0, at)
        end
    end
    return best_mine or best
end

-- seconds since TSM's latest snapshot of this house was made; nil when not known (the hook saw no block)
function M.age()
    local at = block_time(REALM_BLOCKS)
    return at and max(0, time() - at) or nil
end

-- seconds since TSM's region sale figures were made; nil when not known
function M.sales_age()
    local at = block_time(REGION_BLOCKS)
    return at and max(0, time() - at) or nil
end

-- whether TSM_API is there to ask
local function api_here()
    local api = _G.TSM_API
    return type(api) == 'table' and type(api.GetCustomPriceValue) == 'function'
end

-- One of TSM's figures for an item, or nil (none for it, 0, or an error from TSM: it raises one for an item string it
-- does not know, which must not stop a Deals round; TSM_API never waits, so the pcall is safe)
local function ask(source, item_string)
    local ok, value = pcall(_G.TSM_API.GetCustomPriceValue, source, item_string)
    if ok and type(value) == 'number' then
        return value
    end
end

-- items nearly every house lists (Linen, Wool, Silk and Mageweave Cloth, Copper Ore, Light Leather): TSM has data
-- for this house when it has a market value for any of them
local PROBES = {2589, 2592, 4306, 4338, 2770, 2318}

-- TSM's data in use: a table {at = the snapshot's time or nil, sales_age}, or nil and why: 'missing' (TSM is not
-- loaded), 'empty' (TSM has no prices for this house: its desktop app has brought none), 'stale' (older than
-- STALE_SECONDS; and the table, for what it can still say)
function M.data()
    if not api_here() then
        return nil, 'missing'
    end
    local now = floor(time() / 60) .. ':' .. generation
    if state_for == now then
        if state_why then
            return nil, state_why, state
        end
        return state
    end
    state_for, state, state_why = now, nil, nil
    if has_data == nil then
        has_data = false
        for _, id in ipairs(PROBES) do
            if ask('DBMarket', 'i:' .. id) then
                has_data = true
                break
            end
        end
    end
    if not has_data then
        state_why = 'empty'
        return nil, state_why
    end
    local seconds = age()
    state = {at = seconds and time() - seconds or nil, sales_age = sales_age()}
    if seconds and seconds >= STALE_SECONDS then
        state_why = 'stale'
        return nil, state_why, state
    end
    return state
end

-- which data is in use (its snapshot's time, 0 when not known; nil: none), for whoever judged items by it
function M.snapshot()
    local in_use = data()
    return in_use and (in_use.at or 0) or nil
end

-- whether its latest snapshot still counts as today's market (RECENT_SECONDS; never while its age is not known)
function M.fresh()
    local seconds = data() and age()
    return seconds ~= nil and seconds < RECENT_SECONDS
end

-- a price key without an ending: "2589:0" (not "4575:of the wolf")
local function plain(price_key)
    return type(price_key) == 'string' and strsub(price_key, -2) == ':0'
end

-- What TSM says of an item on this house, or nil: {usual (DBMarket), days (TSM_DAYS), market (DBRecent), lowest
-- (DBMinBuyout), listings (DBNumAuctions)}. Plain items only: TSM has one price for every ending of gear, which read
-- every ending as one until 2026-11-30, so an ending's price is our data's or the player's own scans'.
function M.item(price_key, item_id)
    if not (plain(price_key) and type(item_id) == 'number' and api_here()) then
        return
    end
    -- (what was read first: TSM's data stays the same all session, and data() is asked only for what is new)
    local known = prices_of[item_id]
    if known == nil then
        if not data() then
            return
        end
        local item_string = 'i:' .. item_id
        local usual = ask('DBMarket', item_string)
        local market = ask('DBRecent', item_string)
        local lowest = ask('DBMinBuyout', item_string)
        known = (usual or market or lowest) and {usual = usual, days = usual and TSM_DAYS or 0, market = market, lowest = lowest,
            listings = ask('DBNumAuctions', item_string) or 0} or false
        prices_of[item_id] = known
    end
    return known or nil
end

-- The usual price on the player's house: TSM's market value, and the days it counts as; nil, 0 when none.
function M.usual(price_key, item_id)
    local e = item(price_key, item_id)
    if e and e.usual and e.usual > 0 then
        return e.usual, e.days
    end
    return nil, 0
end

-- Today's market: TSM's latest snapshot's, while it counts as today's (fresh) and rests on DEPTH_LISTINGS or more
-- auctions; else nil.
function M.recent(price_key, item_id)
    local e = item(price_key, item_id)
    if e and e.market and e.market > 0 and e.listings >= DEPTH_LISTINGS and fresh() then
        return e.market
    end
end

-- TSM's share that sells on the scale of the Deals rule's own (the header): the share of ours on the old count whose
-- chance of one posting, by the rule's line of the time, is what TSM's line gives TSM's share; then that on the new
-- count (the header's "the new count")
function M.rule_share(tsm_share)
    local chance = TSM_POSTING_BASE + TSM_POSTING_SLOPE * min(1, max(0, tsm_share))
    local old = (chance - OLD_BASE) / OLD_SLOPE
    return outcomes.logistic(OLD_TO_NEW[1] + OLD_TO_NEW[2] * outcomes.logit(old))
end

-- What sells, for an item, from TSM's region sale figures; nil when TSM has none for it (or an ending's key: TSM has
-- none of an ending's own). A table as core/market.lua's and core/scan_sales.lua's, so everything that asks goes by
-- any of them:
--   sold      sales a day on a house like the owner's (TSM's figure times SOLD_SCALE); tsm_sold: TSM's own
--   rate      the share of listings that sell, on the rule's scale (rule_share); tsm_rate: TSM's own share
--   paid      what buyers paid, per unit
--   events    nil: TSM does not say how many it rests on, so the share is taken as it is (outcomes.shrunk_share)
--   where     'tsm'
function M.sales(item_id, price_key)
    if type(item_id) ~= 'number' or price_key ~= nil and not plain(price_key) or not api_here() then
        return
    end
    local known = sales_of[item_id]
    if known == nil then
        if not data() then
            return
        end
        local item_string = 'i:' .. item_id
        local rate = ask('DBRegionSaleRate * 1000', item_string)
        known = false
        if rate then
            rate = min(1, rate / 1000)
            local sold = (ask('DBRegionSoldPerDay * 1000', item_string) or 0) / 1000
            known = {sold = sold * SOLD_SCALE, tsm_sold = sold, rate = rule_share(rate), tsm_rate = rate,
                paid = ask('DBRegionSaleAvg', item_string), where = 'tsm'}
        end
        sales_of[item_id] = known
    end
    return known or nil
end

-- "20 min", "3.5 h"
local function age_text(seconds)
    if seconds < 3600 then
        return floor(seconds / 60) .. ' min'
    end
    return format('%.1f h', seconds / 3600)
end

-- /prince data: what TSM gives, in plain words; nothing without TSM loaded
function M.status_lines()
    local _, why = data()
    if why == 'missing' then
        return {}
    elseif why == 'empty' then
        return {'TradeSkillMaster has no prices for this house: is its desktop app running?'}
    end
    local seconds, sales = age(), sales_age()
    local lines = {format('TradeSkillMaster: this house\'s prices %s, what its users sold over the region %s.',
        seconds and age_text(seconds) .. ' old' or 'of an age TSM does not say', sales and age_text(sales) .. ' old' or 'of an age TSM does not say')}
    if why == 'stale' then
        tinsert(lines, 'They are more than 3 days old and not used: is TSM\'s desktop app running?')
    elseif not seconds then
        tinsert(lines, 'How old they are is not known, so TSM\'s latest prices never count as today\'s market.')
    end
    return lines
end
