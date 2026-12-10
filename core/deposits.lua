select(2, ...) 'tp.core.deposits'

local tp = require 'tp'
local price = require 'tp.core.price'
local own_sales = require 'tp.core.own_sales'
local outcomes = require 'tp.core.outcomes'
local results = require 'tp.core.results'

-- Trade Prince (2026-11-23, the selling loop): what posting an item costs in deposits, so a profit is
-- after them, as CLAUDE.md says a profit is. The deposit comes back when the auction sells (Code:
-- the invoice adds it, MailFrame.lua; Seen 2026-11-25, 5 of 5) and is lost when it expires (Seen
-- 2026-11-25: an expired auction's mail brought no money, 7 of 7; E4); so what posting costs is
-- the deposit of each posting that does not sell: 1 / (share of listings that sell) - 1 of them, at
-- most MAX_RELISTS.
--
-- How much a deposit is, only the game can say, and only at the auction house (Code:
-- C_AuctionHouse.CalculateItemDeposit and CalculateCommodityDeposit; its floor went from 1 silver
-- to 1 copper on 2026-11-18: a few copper for cheap items, Seen 2026-11-20). So it is learned: each
-- time the Sell tab shows an item's deposit, what it is a unit is kept for that item (per realm and
-- faction). An item never seen on the Sell tab costs nothing here, which is right within a few copper
-- for most items.
MAX_RELISTS = 4
-- What a deposit is has been seen on five items of the owner's (2026-11-24, the Sell tab's deposit for
-- 24 hours against the vendor's price): 60% of what a vendor pays (Dreamwalker Armor 2g 00s 32c of
-- 3g 33s 87c; Braided Seer Stones, Azure Windraveled Cover, Dragonmaw Battle Shroud, Recipe: Draught
-- of Water Walking: each 0.600). It is not used to guess a deposit not seen yet, for two reasons.
-- That an auction which runs out loses its deposit was Outside until 2026-11-25 (now Seen, E4).
-- And the region's share of listings that sell is a hard guess at the chance of the player's own
-- posting, which is at the lowest price. On armor a vendor pays gold for, the two together take
-- most of a profit away: Dreamwalker Armor, 18% selling, was counted at 8g of deposits against 9g
-- 50s from buyers. The owner, 2026-11-24, of the note that came of it: "remember that deposit is
-- something you get back, however the 5% auction house cut is not". So the count stays as it was,
-- for an item the Sell tab has shown; it is said in words wherever it is counted (the Sell tab's
-- note, the Deals panel); and it is not widened until an auction running out has been seen to
-- cost its deposit. (Seen 2026-11-25; widening it waits on what purchases resell for, roadmap 0.7.)
-- the share of listings that sell when neither our data nor the player's own sales say
DEFAULT_RATE = .5

-- Kept by house since 0.10 (roadmap 0.7 item 3): the faction's house's as they always were (faction_data.deposits),
-- Blackwater's apart (deposits_neutral), so each house's own is used once the Sell tab has shown it there. The game
-- works a deposit out at the house open (Code: CalculateItemDeposit takes no house). Blackwater's is five times the
-- faction's (Seen 2026-12-06 and 07 in the owner's post log, two items posted for 8 hours at both, each a unit: Eagle
-- Owl 2s 50c at the Alliance house and 12s 50c at Blackwater, Runecloth Boots 19s 10c and 95s 53c), so a house with
-- none of its own for an item takes the other's at that ratio (NEUTRAL_TIMES, results.NEUTRAL_DEPOSIT_TIMES, which the
-- Results tab's lost deposits count with too): a posting always pays one. Until 0.11.2 it took the other's as it was
-- (whether the two differed was Unknown), and a Blackwater deal's profit took off none.
-- house: 'faction' or 'neutral'; the open one when not given (core/outcomes.lua, open_house), as its cut.
local FIELDS = {faction = 'deposits', neutral = 'deposits_neutral'}
local OTHER = {faction = 'neutral', neutral = 'faction'}
M.NEUTRAL_TIMES = results.NEUTRAL_DEPOSIT_TIMES
local FROM_OTHER = {faction = 1 / NEUTRAL_TIMES, neutral = NEUTRAL_TIMES}
local function house_or_open(house)
    house = house or outcomes.open_house()
    return FIELDS[house] and house or 'faction'
end

-- the Sell tab's deposit for units of an item (tabs/sell/core.lua, deposit_amount), at the house open
function M.remember(key, deposit, units, house)
    if key and deposit and units and deposit > 0 and units > 0 then
        local data, field = tp.faction_data, FIELDS[house_or_open(house)]
        data[field] = data[field] or {}
        data[field][key] = deposit / units
    end
end

-- (asked for every item of a Deals round: nothing built)
function M.per_unit(key, house)
    if not key then
        return
    end
    house = house_or_open(house)
    local data = tp.faction_data
    local own, other = data[FIELDS[house]], data[FIELDS[OTHER[house]]]
    if own and own[key] then
        return own[key]
    end
    local theirs = other and other[key]
    return theirs and theirs * FROM_OTHER[house] or nil
end

-- this realm and faction's post log by item, each list oldest first {post, left} as results.ended_posting reads it
-- (left: all its units, nothing having come back), read again only when the log changed
local posts_seen, posts_by_id = {}, {}
local function postings(id)
    local data = tp.faction_data
    local log = type(data) == 'table' and type(data.post_log) == 'table' and data.post_log or empty
    if posts_seen.log ~= log or posts_seen.n ~= #log or posts_seen.last ~= log[#log] then
        posts_seen.log, posts_seen.n, posts_seen.last = log, #log, log[#log]
        posts_by_id = {}
        for _, post in ipairs(results.read_posts(log)) do
            posts_by_id[post.id] = posts_by_id[post.id] or {}
            tinsert(posts_by_id[post.id], {post = post, left = post.quantity or 1})
        end
    end
    return posts_by_id[id]
end

-- Trade Prince 0.11.3 (the owner, 2026-12-07: "core definitions of what constitutes each value ... shared across the
-- addon"): what an auction up now holds in deposit, lost if it is cancelled (tabs/auctions/core.lua, cancel_loss), by
-- Results' one count of a deposit lost (core/results.lua, ended_posting and end_deposit) as if it were cancelled now:
-- its posting's own deposit, the share of the units still up (the newest posting of the item at this price still up at
-- the house), else the one learned for those units (as per_unit). Until 0.11.3 always the one learned, the Sell tab's
-- last at the duration chosen then, which was off for 144 of 366 postings that came back (Seen 2026-12-07). units: how
-- many are up; each: its buyout each; key: its price key. Second: whether it was its posting's own.
-- (asked for an auction as its row is drawn: the end and the learned tables are kept, not built each time)
local cancel_end, cancel_learned = {kind = 'cancelled'}, {}
function M.held_by(id, units, each, key, house)
    local e = cancel_end
    e.time, e.id, e.quantity, e.house, e.each, e.key = time(), id, units, house_or_open(house), each, key
    local found = id and results.ended_posting(e, postings(id))
    local data = tp.faction_data
    cancel_learned.faction, cancel_learned.neutral = data and data[FIELDS.faction], data and data[FIELDS.neutral]
    return results.end_deposit(e, found, cancel_learned), found ~= nil
end

-- the share of an item's listings that sell at a house: Blackwater's there (price.blackwater: our data's, else the
-- player's Full scans there; plain items), the faction's house's as every resale is judged (price.sale_rate)
local function house_rate(key, item_id, house)
    if house == 'neutral' then
        local there = price.plain(key) and price.blackwater(item_id)
        return there and there.rate
    end
    return price.sale_rate(key, item_id)
end

-- What posting one costs in deposits lost to postings that do not sell, in copper (0 when unknown);
-- and what that is made of, for whoever says it: the deposit of one posting, and how many postings
-- are expected not to sell. house: whose deposit and share (the open one when not given). rate: the share that sells
-- there when the caller has it (false: none known there), so a Blackwater deal asks for its figures there once.
function M.expected_loss(key, item_id, house, rate)
    house = house_or_open(house)
    local each = per_unit(key, house)
    if not each then
        return 0
    end
    -- (the key's own share: gear with an ending its ending's, as any item, since 2026-11-30; at the house it is posted
    -- at, Blackwater's there since 0.11.2, where the faction's house's counted until then)
    if rate == nil then
        rate = house_rate(key, item_id, house)
    end
    rate = rate or own_sales.sell_through(item_id) or DEFAULT_RATE
    rate = max(rate, 1 / (MAX_RELISTS + 1))
    local failed = 1 / rate - 1
    return each * failed, each, failed
end

-- How many postings are counted as running out unsold, in words, for each place that says what the
-- deposits come to (the Sell tab's note, the Deals side panel): "if 36% of postings run out unsold".
-- failed is expected_loss's: the postings expected to run out for each one that sells, so of every
-- failed + 1 postings, failed run out. Both places rounded failed itself and said "about 1 in 2" where
-- 64% of listings sell and 36% run out (the owner, 2026-11-25). A percentage, as the Trust line beside
-- it says how many sell. At MAX_RELISTS the count stops, and more may run out: it says so.
function M.run_out_text(failed)
    if failed >= MAX_RELISTS - 1e-9 then
        return format('if %d postings run out unsold for each that sells (the most counted)', MAX_RELISTS)
    end
    return format('if %d%% of postings run out unsold', tp.round(100 * failed / (failed + 1)))
end
