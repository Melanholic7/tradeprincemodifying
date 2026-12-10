select(2, ...) 'tp.core.post_price'

local tp = require 'tp'
local history = require 'tp.core.history'
local price = require 'tp.core.price'
local market = require 'tp.core.market'

-- The price to post at, one rule for the whole addon (0.11.3; the owner, 2026-12-07: "we shouldn't have the deals tab
-- name one price and the sell tab name another price. They should not implement these definitions in parallel but
-- should both derive directly from a shared core implementation"):
--   1. UNDER under the lower of the cheapest other listing of the same key at that house (cheapest_other: your own
--      listings and bait left out; for a lot bought, the first listing past its units; gear by its own ending, as every
--      price key) and what buyers paid there of late (resale_paid: the lower of 14 days' and the last 72 hours';
--      Blackwater's 14 days') (pick);
--   2. nobody else lists it: UNDER under what buyers paid there of late;
--   3. neither known: the usual price.
-- The player's floor and ceiling bound it after (bounded). The Deals tab names a resale by
-- it (tabs/deals/core.lua, resale_of and blackwater_counted), the Sell tab and Post all post by it, the Auctions tab's
-- repost hint, the Ways it pays (core/outcomes.lua, post_each: the Bids tab's resale, the tooltip, disenchant
-- materials) and the Professions guide's resale count by it.
-- 2% under the lower of the cheapest and what buyers paid of late, since 0.12.0 (the owner, 2026-12-08, asking for an
-- audit "using our actual data, our backtest, how our rivals are doing it": "They wont buy something that is clearly
-- overpriced compared to what it was yesterday. Similarly if we price above the "bought at" price we will very likely
-- be undercut immediately"; then "Build it for 0.12.0"). Measured that day on every seller's item listings at the
-- Alliance house, 11-25 to 12-08, with what became of each (tools/calibrate/post_price.py, M):
--   - what a listing asks against what buyers paid of late decides whether it sells, with an edge at what they paid:
--     put up as the cheapest at 0.95 to 1.00 times it, 63-66% sold; 1.00 to 1.05 times, 53-56%; 1.05 to 1.10, 46%; 1.10
--     to 1.25, 38%; 1.25 to 1.50, 31%. The same item on the same day: 71% at 0.90 to 0.98 times, 48% at 1.00 to 1.10, 31%
--     at 1.10 to 1.25. In a falling market a listing under the 14 days but over the 3 days sold 48%, under both 67%;
--   - how far under the cheapest hardly matters once clearly under it (the same item, day and price: matching it -6
--     points against 0.5 to 1.5% under, a copper to 0.5% -4, 1.5 to 3% +3, 3 to 6% 0, 6 to 12% +1): those who post after
--     post against our price, whatever it is. A listing undercut while it was up sold 20%, one never undercut 72%, and
--     what draws them is a price over what was paid (undercut within 2 hours: 17-19% just under it, 34% at 1.10 to 1.25
--     times, 39% at 1.25 to 1.50), not a shallow cut;
--   - E6: of several listings at one price where one sold, the newest sold in 91% (88,575 of 96,874), and matching still
--     sold less than going just under: the next seller to match, or to undercut the old cheapest, comes in ahead of it;
--   - the market's response applied to 550,000 real situations: 5% under at most 1.25 times the 14 days (0.12.0's
--     first rule) 52% sold in one posting, 75% in two; this rule 65% and 88%, and more gold a posting (0.58 of what
--     buyers paid against 0.49).
-- The backtest replaying the owner's posts (post_price.py, L) had picked 5% under and the 1.25 cap: nobody reacts to a
-- listing put into the past there, so a deeper cut stays ahead of undercutters who would have undercut it and a high
-- price draws none. 5% under from the first 0.12.0 build, 2% from 0.11.3 ("-2% is the sweet spot", the owner, 2026-12-07).
M.UNDER = .02

-- The price and which it is ('cheapest', 'paid' or 'usual'), from the cheapest other listing, what buyers paid of late
-- and the usual price (any of them nil), before pick holds a price from the cheapest under what buyers paid; nil when
-- none is known. In whole copper, at least one.
function M.of(cheapest, paid, usual)
    if cheapest and cheapest > 0 then
        return max(1, floor(cheapest * (1 - UNDER))), 'cheapest'
    elseif paid and paid > 0 then
        return max(1, floor(paid * (1 - UNDER))), 'paid'
    elseif usual and usual > 0 then
        return usual, 'usual'
    end
end

-- The cheapest other listing, from flat: the other sellers' listings only, unit price and units in turn
-- (history.market_price's form), any order. Bait passed over (history.bait_line, the addon's one rule; known: a market of
-- the item from elsewhere, for a thin listing: price.bait_known). above: only prices over it (a deal's own price, the
-- top of a lot it buys; an auction of yours). Second and third: the bait passed over, its lowest price and its units.
function M.cheapest_other(flat, known, above)
    local line = history.bait_line(flat, known) or 0
    local low, bait, bait_units
    for i = 1, #flat, 2 do
        local p = flat[i]
        if not above or p > above then
            if p < line then
                bait, bait_units = min(bait or p, p), (bait_units or 0) + flat[i + 1]
            elseif not low or p < low then
                low = p
            end
        end
    end
    return low, bait, bait_units
end

-- flat with the other sellers' units of listing rows added ({price, units, own}: core/item_facts.lua, listing_rows)
function M.others_flat(flat, rows)
    for _, row in ipairs(rows or empty) do
        if row.units > row.own then
            tinsert(flat, row.price)
            tinsert(flat, row.units - row.own)
        end
    end
    return flat
end

-- The cheapest other listing of a key as a tab last read it whole at a house (note_read: the Sell tab's read of an item,
-- the Auctions tab's check), so what posting pays where nothing was read just now (outcomes.post_each: the Ways it pays,
-- the bag list, the tooltip) is the price the Sell tab shows once it read the listings, not our data's older cheapest
-- (0.11.3: on the Sell tab "Price each 11s 50c" stood beside "Ways it pays: Normal AH 22s 79c", what buyers paid). Kept
-- READ_SECONDS while it is newer than our data's latest file; low false: nobody else lists it.
READ_SECONDS = 3600
local reads = {}
function M.note_read(key, low, house)
    if key then
        reads[key] = {low = low or false, at = time(), house = house}
    end
end
-- whether a read stands for the house, and its cheapest (nil: none listed)
local function read_of(key, house)
    local r = reads[key]
    local age = r and r.house == house and time() - r.at
    if age and age < READ_SECONDS and age < market.age() then
        return true, r.low or nil
    end
end
function M.forget_reads()
    reads = {}
end

-- What buyers paid of late, which a price stays under and a resale where nobody else lists the item counts on (figures;
-- the Deals tab's resale_of): the lower of what buyers paid over 14 days (paid) and of late (paid_recent). Since 0.12.0 (the owner, 2026-12-08, of
-- the study of Sold for: "Build the recommended changes"). Measured that day (tools/calibrate/post_price.py, L2, 1,755
-- Deals finds on the Alliance house 11-28 to 12-07, each bought and posted as the addon would): the lower of the data
-- file's 14 days and the rolling 72 hours made +222 g against the 14 days alone (95% +23 to +508 over the days) and sold
-- 80% of the units in 48 hours against 79%; it passed over 86 finds that made -171 g. What buyers paid over 14 days
-- lags a market that fell (a moment after a fall read 1.10 times what was paid next, sold_usual.py, S). Sold for itself,
-- Trust's price term, the deal reference, Blackwater and the Professions guide stay on the 14 days: steadier, and the
-- 3 days scored worse as a figure of what is paid next (S).
function M.resale_paid(price_key, item_id)
    local all, recent = price.paid(price_key, item_id), price.paid_recent(price_key, item_id)
    if all and recent and recent < all then
        return recent
    end
    return all
end

-- What is known of a house without its listings read by the caller, for an item (house: 'faction' or 'neutral'): the
-- cheapest listed there, what buyers paid there of late and its usual price there, any nil. The cheapest is a read made there (read_of) while it is newer than our data. Else the normal house: its
-- cheapest in our data's latest file (price.listed_low: the public build has none), resale_paid and price.usual;
-- Blackwater (plain items) by its own figures there (price.blackwater), nothing but a read where nothing says
-- Blackwater's.
function M.figures(key, item_id, house)
    local fresh, low = read_of(key, house)
    if house == 'neutral' then
        local there = price.plain(key) and price.blackwater(item_id)
        if there then
            if not fresh then
                low = there.lowest
            end
            return low, there.paid, there.usual
        end
        return low
    end
    if not fresh then
        low = price.listed_low(key, item_id)
    end
    return low, resale_paid(key, item_id), (price.usual(key, item_id))
end

-- Prices are whole copper when the auction house supports copper values (Forever does), for every item. Until 0.8.2.1
-- build 7 gear was kept in whole silver, because every gear listing seen was and a tester's 10s 50c post in Blizzard's
-- window did not go through (2026-10-19). Players then posted gear at copper prices in Blizzard's window (a white axe at
-- 1s 89c), and Blizzard's Sell window shows the copper box for gear and does not round it (Code, branch forever): Trade
-- Prince does not refuse what Blizzard's window allows. If the server ever refuses, the post says so. Prices are
-- rounded down, so the price shown is the price posted.
function M.step()
    if C_AuctionHouse.SupportsCopperValues() then
        return 1
    end
    return 100
end

function M.round(amount)
    local s = step()
    return max(s, floor(amount / s) * s)
end

-- The player's floor and ceiling (2026-11-23, the selling loop), shares of the usual price: a price picked by itself
-- from a listing under the floor (someone dumping, a mistake) posts at the floor, one over the ceiling (nobody but a
-- greedy seller) at the ceiling. A price the player types or clicks is the player's. Settings (Options > AddOns > Trade
-- Prince > Prices, deals and gear); false is off. The floor on at 50% by default: it stops a dumped or mistaken listing
-- from pricing yours, and seldom gets in the way of a market that has really moved (half the usual price held 2% under
-- back on 9 of 154 posts and changed nothing: post_price.py, L5, 2026-12-07); the ceiling off until chosen.
M.FLOOR_CHOICES = {false, 50, 60, 70, 75, 80, 90}
M.CEILING_CHOICES = {false, 150, 200, 300, 500}
DEFAULT_FLOOR, DEFAULT_CEILING = 50, false

local function setting(name, default)
    local value = tp.account_data[name]
    if value == nil then
        value = default
    end
    return value or nil
end

function M.floor_share()
    return setting('post_floor', DEFAULT_FLOOR)
end

function M.ceiling_share()
    return setting('post_ceiling', DEFAULT_CEILING)
end

-- The price the bounds give instead of candidate, and which set it ('floor' or 'ceiling'); nil when none applies.
-- usual: the usual price (nil: no floor or ceiling, as for a price that is not a listing's).
-- No break-even bound since 0.11.4 (the owner, 2026-12-07: "lets remove the "break even" floor, we have to simply follow
-- the market and move fast, if the price has dropped its better we get rid of that item now, i.e. same rule as
-- everything else, -2% of lowest (unless it's bait)"). Measured on the owner's 154 posts it made no
-- clear difference (+15g, 95% range -11 to +48, post_price.py), and the 1,719 Deals finds' 2,181g were posted without it.
function M.bounded(candidate, usual)
    if not candidate then
        return
    end
    local p, rule = candidate
    local floor_pct, ceiling_pct = floor_share(), ceiling_share()
    if usual and usual > 0 then
        if floor_pct and p < usual * floor_pct / 100 then
            p, rule = round(ceil(usual * floor_pct / 100)), 'floor'
        elseif ceiling_pct and p > usual * ceiling_pct / 100 then
            p, rule = round(floor(usual * ceiling_pct / 100)), 'ceiling'
        end
    end
    if rule then
        return p, rule
    end
end

-- The price to post at, whole: the rule (of), rounded to the house's step, a price from the cheapest held at UNDER under
-- what buyers paid of late where that is lower (paid), then the bounds (bounded: the floor and ceiling only on a price
-- from a listing). Every caller names its price by this, so the Deals tab's resale, the Sell tab's and Post all's price,
-- the Auctions repost hint and the Ways it pays are one price for one item, a Deals purchase's too, whatever it cost.
-- Returns the price, which it is ('cheapest', 'paid' or 'usual'), what moved it ('cap': what buyers paid held it under
-- the cheapest; 'floor', 'ceiling' or nil), the price before that moved it, and whether what buyers paid held it down
-- (true also where a bound moved it after); nil when nothing is known.
function M.pick(cheapest, paid, usual)
    local candidate, basis = of(cheapest, paid, usual)
    if not candidate then
        return
    end
    candidate = round(candidate)
    local capped
    if basis == 'cheapest' and paid and paid > 0 then
        local under_paid = round(floor(paid * (1 - UNDER)))
        if under_paid < candidate then
            capped = under_paid
        end
    end
    local ruled, rule = bounded(capped or candidate, basis == 'cheapest' and usual or nil)
    if ruled then
        return ruled, basis, rule, capped or candidate, capped and true
    elseif capped then
        return capped, basis, 'cap', candidate, true
    end
    return candidate, basis, nil, candidate
end

-- pick from what is known of a house (figures): the Ways it pays, Post all's rows not read yet, the Professions guide
function M.known(key, item_id, house)
    return pick(figures(key, item_id, house))
end

-- the rule in words, for a sheet or a hint: "2% under", "2% under the cheapest other listing" (a price the cheapest
-- set), "2% under what buyers pay" (one what buyers paid set: held under the cheapest, or nobody else lists it) and the
-- whole rule
function M.under_words()
    return format('%g%% under', UNDER * 100)
end
function M.rule_words()
    return under_words() .. ' the cheapest other listing'
end
function M.paid_words()
    return under_words() .. ' what buyers pay'
end
function M.whole_words()
    return under_words() .. ' the cheapest other listing or what buyers pay, whichever is lower'
end
