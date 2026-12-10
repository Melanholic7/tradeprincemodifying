select(2, ...) 'tp.core.outcomes'

local tp = require 'tp'
local info = require 'tp.util.info'
local disenchant_table = require 'tp.core.disenchant'
local disenchant_log = require 'tp.core.disenchant_log'
local price = require 'tp.core.price'
local deposits = require 'tp.core.deposits'
local post_price = require 'tp.core.post_price' -- (0.11.3: the one price to post at)
local ledger = require 'tp.core.ledger'
local results = require 'tp.core.results'
local history = require 'tp.core.history' -- (0.10.1: what the scans read is kept by the house open)

-- Trade Prince (2026-11-23, step 2 of the 0.3 plan): the ways an item pays, worked out in one
-- place for every view that says so: posting it, selling it to a vendor, disenchanting it. The
-- Deals tab compares them for a listing (where Forever Profiteer has a page for each: "why have two
-- different panels for AH Disenchants and AH Vendors?", the owner, 2026-11-23), the tooltip's Best
-- line and the Sell tab for what you have.
--
-- What a disenchant is worth: for each material the table gives (core/disenchant.lua, upstream's,
-- from Classic), its chance × its average count × what buyers pay for it (what it sold for, else
-- its usual price), less the auction house's cut. Nothing when a material worth counting (a chance
-- of MISSING_CHANCE or more) has no price. The table is checked against the player's own
-- disenchants (core/disenchant_log.lua): a value is "confirmed" once CONFIRM_COUNT of them, of the
-- same group of the table, gave each material within CONFIRM_GAP of its chance. Forever Profiteer
-- ships a different table for Forever (Code, read for the approach: uncommon weapons of item level
-- 21 to 30, Forever's own rares), so an unconfirmed value is never a Buy now.
MISSING_CHANCE = .05
CONFIRM_COUNT, CONFIRM_GAP = 10, .15
-- the skill a disenchant needs, by item level, for uncommon and rare gear (Outside: Classic's
-- disenchanting tables; Unknown on Forever): {highest item level, skill}
local SKILL_STEPS = {{20, 1}, {25, 25}, {30, 50}, {35, 75}, {40, 100}, {45, 125}, {50, 150}, {55, 175}, {60, 200}, {math.huge, 225}}
ENCHANTING = 333 -- the skill line of Enchanting
-- how long the Enchanting skill read from the game is used before it is read again
SKILL_SECONDS = 10

-- Sales a day on this house at or under which a price may rest on a sale or two: the Deals tab's
-- doubt 'few' (tabs/deals/core.lua, VERDICT_SOLD, where its history is) and a disenchant's
-- materials (disenchant_sells). How surely a thing sells is read from the share of its listings
-- that sell (sells_share).
-- SELLS_DAILY was 3 until 2026-11-24 (the owner: "Yes, apply both"). TSM's figure is a sample: on the
-- owner's house about a fifth of what sells (docs/rivals/forever-profiteer.md), and the deal log's 1,403
-- deals break at 1, not at 3: plain deals under 1 a day were taken 18% of the time within ten minutes,
-- at 1 to 3 a day 43%, at 3 to 10 a day 45% (the deal log, 2026-11-24). The 41 deals held back
-- only for selling 1 to 3 a day were taken more often than the Fast ones.
-- More than 1, not 1: a figure of exactly 1 is the mark of a single sale (TSM's figures cluster at 1,
-- 0.5, 0.333: one or two sales over a few days), which is what Ragehammer was bought on (VERDICT_SOLD).
-- 2026-11-25: 5, from 1. The bar above was set on TSM's figure, a sample about a fifth of what sells
-- on the owner's house (Goldwright's estimate was 6.6 times it, its proven sales 4.4 times). Ours
-- counts every sale seen on the house, so more than 1 a day by TSM is about more than 5 by ours. To be
-- set again from Results once our figures have resales behind them.
local SELLS_DAILY = 5
M.SELLS_DAILY = SELLS_DAILY
-- A Blackwater deal is Fast from this many sales a day there (market.blackwater; set on Goldwright's
-- proven sales until 2026-11-25, which ours are close to)
M.BLACKWATER_DAILY = 3

-- the ways' names for what you have, as the tooltip and the Sell tab say them: each auction house by its name (0.10.1:
-- "Post" and "Blackwater" until then, Post counted at the open house's cut on the normal house's prices). A deal's ways
-- are the Deals tab's words: Resell and Arbitrage (carried, below).
M.WAY_WORDS = {post = 'Normal AH', vendor = 'Vendor', disenchant = 'Disenchant', blackwater = 'Blackwater AH'}

-- Blackwater, the neutral house (core/price.lua, blackwater: our data's, else the player's own Full scans there):
-- what an item brings when carried there and sold. Its cut is NEUTRAL_CUT, 15% (core/results.lua, where the tool
-- reads it too, loaded before this file by TradePrince.toc; Seen: the owner, 2026-11-25); the player's own sales
-- there, once there are enough, are counted instead (cut, below), as a check. It counts as a way only where it sells
-- there: BLACKWATER_SALES or more a day (sales seen there).
NEUTRAL_CUT = results.NEUTRAL_CUT
BLACKWATER_SALES = 1
M.NEUTRAL_CUT, M.BLACKWATER_SALES = NEUTRAL_CUT, BLACKWATER_SALES

-- Which auction house is open (2026-11-30, roadmap 0.7 item 3): the player's faction's, or Blackwater's,
-- so the cut counted where the player sells is that house's. Blackwater's houses are the only auction
-- houses of Stranglethorn Vale (Booty Bay), Tanaris (Gadgetzan) and Winterspring (Everlook), so the map the
-- player stands on as the auction house opens tells it (Outside: the approach of Forever Profiteer 0.6.3,
-- Pricing/Market.lua, read 2026-11-30, docs/rivals/forever-profiteer.md). The map is the game's
-- C_Map.GetBestMapForUnit('player') (Code: Forever's Blizzard_APIDocumentationGenerated/MapDocumentation.lua),
-- asked once as the auction house opens (main.lua, house_opened) and let go as it closes (house_closed):
-- nothing asks it during the visit. BLACKWATER_MAPS are those three zones' map numbers as Forever Profiteer
-- has them (Outside, not checked by us; Unknown on Forever until the number read there is seen in game,
-- E13). Forever Profiteer also knows one goblin auctioneer by its NPC number; not here:
-- the map names all three houses.
-- 0.10.1 (2026-12-04, the owner, at Gadgetzan's house: "if a player is in one of the following we assume they are at a
-- "Blackwater" AH, otherwise it's a normal Horde or Alliance AH: Booty Bay (Stranglethorn Vale), Gadgetzan (Tanaris),
-- Everlook (Winterspring), Valanaar (Zephris Isle)"): the fourth zone's map, 2521, is Outside (EllesmereUI's map
-- travel data names 2521 "Zephras Isle (Valanaar)"; not checked by us). The map's parents are asked too (Code:
-- C_Map.GetMapInfo's parentMapID), so a town's own map under its zone tells it, where the game gives one (Unknown on
-- Forever whether it does). And the place's name tells it on its own (BLACKWATER_PLACES): the town or the zone the game
-- names (Code: GetSubZoneText, GetRealZoneText, documented on Forever), so a map number that is not the one read in
-- game still finds the house. The names are the English client's: on another language the map alone tells it.
BLACKWATER_MAPS = {[1434] = true, [1446] = true, [1452] = true, [2521] = true}
M.BLACKWATER_MAPS = BLACKWATER_MAPS
-- the four towns, and their zones (the zone's own name both ways the island is spelt: the owner's and EllesmereUI's)
BLACKWATER_PLACES = {['Booty Bay'] = true, ['Gadgetzan'] = true, ['Everlook'] = true, ['Valanaar'] = true,
    ['Stranglethorn Vale'] = true, ['Tanaris'] = true, ['Winterspring'] = true, ['Zephris Isle'] = true, ['Zephras Isle'] = true}
M.BLACKWATER_PLACES = BLACKWATER_PLACES
-- how many maps up from the player's a Blackwater zone's is looked for (a town's map, its zone, the continent)
MAP_PARENTS = 3
-- while the auction house is open: which house it is ('faction' or 'neutral'), the map it was told by, and the place's
-- name (the town, else the zone) as the game gave it
local open_house_now, open_map, open_place

-- whether a map or one of its parents is a Blackwater zone's
local function blackwater_map(map)
    for _ = 0, MAP_PARENTS do
        if type(map) ~= 'number' then
            return false
        elseif BLACKWATER_MAPS[map] then
            return true
        end
        local ok, info = pcall(C_Map.GetMapInfo, map)
        map = ok and type(info) == 'table' and info.parentMapID or nil
        if map == 0 then
            return false
        end
    end
    return false
end

-- a place's name as the game gives it, or nil (asked apart: a game without the function leaves it unknown)
local function place_name(ask)
    if type(ask) ~= 'function' then
        return
    end
    local ok, name = pcall(ask)
    return ok and type(name) == 'string' and name ~= '' and name or nil
end

-- the auction house opened: which one it is, from the map and the place's name. Each asked apart, so a game that
-- answers otherwise (no map, no C_Map) leaves the faction's house and never keeps the window from opening.
function M.house_opened()
    local ok, map = pcall(C_Map.GetBestMapForUnit, 'player')
    open_map = ok and type(map) == 'number' and map or nil
    local town, zone = place_name(GetSubZoneText), place_name(GetRealZoneText)
    open_place = town or zone
    local there = blackwater_map(open_map) or BLACKWATER_PLACES[town or ''] or BLACKWATER_PLACES[zone or '']
    open_house_now = there and 'neutral' or 'faction'
    -- (the player's own scans keep what they read at each house apart: core/history.lua)
    history.set_house(open_house_now)
    -- (0.11: where this character last sold, for what is suggested away from any house: home_house)
    if type(tp.character_data) == 'table' then
        tp.character_data.last_house = open_house_now
    end
end

function M.house_closed()
    open_house_now, open_map, open_place = nil, nil, nil
    history.set_house('faction')
end

-- The house open now: 'neutral' at Blackwater's, else 'faction', which it also is while none is open; the map it was
-- told by (nil while none is open, or when the game gave none); and the place's name (the town, else the zone).
function M.open_house()
    return open_house_now or 'faction', open_map, open_place
end

-- whether an auction house is open, and which it is
function M.house_is_known()
    return open_house_now ~= nil
end

-- A deal sold at an auction house (0.10.1, the owner: rename the Blackwater way "to something else that communicates that
-- it's a flip between the two types of AH and not just from normal to blackwater, like "Arbitrage""): Resell where it is
-- sold at the house open, Arbitrage where it is carried to the other kind. Its way is kept by the house it is sold at,
-- 'resell' the normal house's and 'blackwater' Blackwater's (the deal log's words, read by the tools), so at Blackwater's
-- house a 'resell' is the Arbitrage and a 'blackwater' the Resell. Whether a way is carried to the other house; with
-- no house open, the normal one counts as open (open_house).
function M.carried(kind)
    local house = open_house()
    return kind == 'blackwater' and house ~= 'neutral' or kind == 'resell' and house == 'neutral'
end

-- The Deals tab's Arbitrage tick as one switch everywhere (0.11, decision 40; the owner's pick, 2026-12-05): unticked,
-- it means "I sell where I buy", and nothing suggests carrying an item to the other house: not the Deals tab (as since
-- 0.10.1, core/deal_rule.lua, way_off), not the ways an item you have pays (ways, below: the Sell tab, the tooltip, the
-- sheet), Post all or the mail helper. A deal bought with it unticked is a Resell, and its plan (core/held.lua) and the
-- ways then agree. Read from the saved Show (account_data.deals_hidden, deal_rule.hidden; its Blackwater from before
-- 0.10.1 too).
function M.crossing_off()
    local h = type(tp.account_data) == 'table' and tp.account_data.deals_hidden
    local ways = type(h) == 'table' and h.ways
    return type(ways) == 'table' and (ways.arbitrage == true or ways.blackwater == true)
end

-- Where the player sells from: the house open, else the one this character opened last, else the normal one
function M.home_house()
    return open_house_now or type(tp.character_data) == 'table' and tp.character_data.last_house == 'neutral' and 'neutral' or 'faction'
end

-- the way of an item you have that is posting it at the house open (ways' kinds: 'post' the normal house's, 'blackwater'
-- Blackwater's)
function M.here_kind()
    return open_house() == 'neutral' and 'blackwater' or 'post'
end

-- What each house is called on screen (0.10.1, the owner: "rename it to "Normal AH" and "Blackwater AH" to clear
-- confusion, instead of anything "here""): the player's faction's house is the normal one, Horde's or Alliance's.
M.HOUSE_WORDS = {faction = 'Normal AH', neutral = 'Blackwater AH'}
function M.house_words(house)
    return HOUSE_WORDS[house == 'neutral' and 'neutral' or 'faction']
end

-- The cut on a sale, at the player's own faction's house or at Blackwater: what the player's own
-- sales there took, once enough of them show it (core/ledger.lua, cut; since 2026-11-25), else the
-- constants above (tp.AUCTION_CUT for a faction's house). house: 'faction' or 'neutral'; when not given,
-- the house open now (open_house), where the player sells: the Sell tab, the Auctions tab, your own
-- auctions. What means the faction's house whichever is open (the Deals tab judges a resale there) says so.
function M.cut(house)
    house = house or open_house()
    return ledger.cut(house) or (house == 'neutral' and NEUTRAL_CUT or tp.AUCTION_CUT)
end

-- that cut in words, "5%", to a tenth where it has one (house: the open one when not given)
function M.cut_text(house)
    return format('%g%%', floor(cut(house) * 1000 + .5) / 10)
end

-- what a sale of amount brings after that cut, in whole copper (house: the open one when not given)
function M.after_cut(amount, house)
    return floor(amount * (1 - cut(house)))
end

-- What one sold at Blackwater nets: after its cut and its deposits expected to be lost there (posted_net, as a resale on
-- the normal house), and the house's figures (price.blackwater); nil where it does not sell there. The price counted
-- (third; which it is, fourth: 'cheapest' or 'paid'; what moved it, fifth: post_price.pick's 'cap', 'floor' or
-- 'ceiling') is the one price to post at (core/post_price.lua, known): 2% under the lower of the cheapest listed there by
-- our data and what buyers paid there, else 2% under what buyers paid there (0.11.3; what buyers paid capped by that
-- cheapest in 0.11.2); by the player's own Full scans there, 2% under what buyers paid there. Never without what buyers paid there, as a
-- resale.
function M.blackwater_each(item_id)
    local there = price.blackwater(item_id)
    if not there or not there.paid or there.sold < BLACKWATER_SALES then
        return
    end
    local key = item_id .. ':0'
    local counted, basis, rule = post_price.known(key, item_id, 'neutral')
    return posted_net(counted, key, item_id, 'neutral', there.rate or false), there, counted, basis, rule
end

-- How surely a thing sells, as a chance: the backbone of the Deals tab's Trust number (tabs/deals/core.lua, where the
-- doubts are), a disenchant's materials (disenchant_sells) and the Professions guide's resale. Refit 2026-12-03 (the
-- owner: "Make sure our trust score methodology is as accurate as possible"), once the collector counted what went as
-- it is (tools/data/collect.py: no repost rule, and the listings too short to be seen selling left out of the share).
-- Until then one posting's chance was a line on the share, .065 + .83 x it, at most .52, a posting of six hours, three
-- of them over two days; fit on the collector's count of the time, which threw away about two in three early ends and
-- counted every listing of two hours as run out. Held against the owner's own ledger it said 44% where 62% of their
-- postings sold whole, and 65 for the lots they bought from the Deals tab where 44% sold.
--
-- One posting of 24 hours as the cheapest, the chance it sells whole within its run (posting_sells), a logistic line:
--   POSTING_BASE + POSTING_SHARE x logit(the share of listings that sell, drawn by how few ended: shrunk_share)
--   + PRICE_OVER x ln(the price over what buyers paid, when over) + PRICE_UNDER x ln(the same, when under: price_term)
--   + GOODS for a trade good + LOT x ln(the lot)
-- Measured 2026-12-03 (dist/trust-review, its scripts; tools/calibrate counts the share as the collector now does):
--   - The market: every listing put up as the cheapest of its key on houses 110 and 116 for 8 or 24 hours, 11-25 to
--     12-03, by only what the data file knew when it went up (its key's listings ended in the 14 days before). Fit on
--     the 1,955,699 up to 12-01; on the 1,028,609 after, never fit on, it said 48% where 47% sold whole (gear 41 and
--     40%, trade goods 65 and 62%, Blackwater 51 and 47%; each tenth within 3 points); log-loss .565 where the line
--     before said .607, AUC .779 against .757. The share drawn toward SHARE_PRIOR as if SHARE_PRIOR_N more had ended
--     was best of .3 to .5 and 2 to 16. Neither sales a day nor one listing's size added anything once the share was
--     known, as on 2026-11-26.
--   - Its level, and a lot: the files miss a sale in a run's last two hours (it reads as run out), so the owner's own
--     postings, read from the ledger, set where it stands: 168 postings of 8 and 24 hours, 110 items, sold whole 70%.
--     POSTING_BASE is the market's 24-hour line raised .83 on the logit by them, and LOT -.74 a log unit of the lot: a
--     lot goes up as several stacks and sells whole less often (of the owner's postings, one 82%, 2 to 4 57%, 5 to 20
--     79%, over 20 28%; the lot against two days of sales fit far worse). With both, log-loss .554 against the line
--     before's .617 (gain .064, 95% .003 to .125, a bootstrap over items).
-- Over two days (sells_share): 1 - (1 - p) ^ TWO_DAYS. What did not sell the first day mostly did not sell the second:
-- on the owner's 92 Deals purchases two days old (62 items), TWO_DAYS .67 with the doubts counted; said 72 and sold
-- 72 (single items 77 and 78, lots 52 and 44), log-loss .635 against .653 for Trust as it was. 92 are too few to
-- prove the gain alone; the market and the postings above do.
-- So Trust reads as the chance in 100 that it sells, the whole lot, at the price named within two days of buying it.
SHARE_PRIOR, SHARE_PRIOR_N = .4, 16
--   Toward TSM (2026-12-02, decision 23): where TradeSkillMaster has the item, a share is drawn toward TSM's (on this
--   rule's scale: core/tsm.lua, rule_share) as if TSM_PRIOR_N more listings had ended, not toward SHARE_PRIOR. Measured
--   with the share as the data file knew it when each listing went up (its key's listings ended in the 14 days before),
--   TSM's file of 2026-11-25, one posting as the cheapest at 0.85 to 1.05 of what buyers paid sold within 6 hours: on
--   the owner's house (110, 1,196,503 listings, the fit) the rule's line ranked .644 (Brier .1713) drawn toward .3 and
--   .652 (.1695) toward TSM's at 128, best of 32 to 1,024; on the Horde house (113, 375,907, held out) .645 (.1697) and
--   .647 (.1688). Where few had ended it is most of the gain: with none ended before .500 and .624 (110), .500 and .586
--   (113); 1 to 4, .520 and .606, .519 and .538; 5 to 19, .572 and .613, .592 and .592; at 100 or more ended, the same
--   (.649 and .651). So a player's own Full scans, which rest on few, lean on TSM; our data, on hundreds, much less.
--   (Measured on the count before 2026-12-03; TSM's share is put on the new one by rule_share.)
TSM_PRIOR_N = 128
M.TSM_PRIOR_N = TSM_PRIOR_N
POSTING_BASE, POSTING_SHARE, PRICE_OVER, PRICE_UNDER, GOODS, LOT = 1.977, 1.112, -2.02, -.218, .285, -.741
TWO_DAYS = .67
-- a share is counted between these (its logit is finite)
SHARE_LEAST = .001
-- a price over this many times what buyers paid is said on the Deals tab's Trust (tabs/deals/core.lua, sells_at)
PLACE_OVER = 1.05
M.PLACE_OVER, M.TWO_DAYS = PLACE_OVER, TWO_DAYS
M.SHARE_PRIOR, M.SHARE_PRIOR_N, M.POSTING_BASE, M.POSTING_SHARE, M.PRICE_OVER, M.PRICE_UNDER, M.GOODS, M.LOT =
    SHARE_PRIOR, SHARE_PRIOR_N, POSTING_BASE, POSTING_SHARE, PRICE_OVER, PRICE_UNDER, GOODS, LOT
function M.logit(share)
    share = min(1 - SHARE_LEAST, max(SHARE_LEAST, share))
    return math.log(share / (1 - share))
end
function M.logistic(x)
    return 1 / (1 + math.exp(-x))
end
-- the share that sells (0 to 1), drawn by how few ended listings it rests on toward prior (TSM's share on this rule's
-- scale, price.sale_prior) as if TSM_PRIOR_N more had ended, else toward SHARE_PRIOR as if SHARE_PRIOR_N (events: as
-- market.sales and market.blackwater count them; nil when not known: the share as it is)
function M.shrunk_share(rate, events, prior)
    rate = min(1, max(0, rate or 0))
    if not events or events < 0 then
        return rate
    end
    if prior then
        return (rate * events + prior * TSM_PRIOR_N) / (events + TSM_PRIOR_N)
    end
    return (rate * events + SHARE_PRIOR * SHARE_PRIOR_N) / (events + SHARE_PRIOR_N)
end
-- what a price against what buyers paid adds to one posting's line: less the dearer over it, a little more under it;
-- resale and paid in copper, 0 without both
function M.price_term(resale, paid)
    if not (resale and paid and paid > 0 and resale > 0) then
        return 0
    end
    local ratio = resale / paid
    return ratio > 1 and PRICE_OVER * math.log(ratio) or PRICE_UNDER * math.log(ratio)
end
-- the chance one posting of 24 hours as the cheapest sells whole within its run (term: price_term's, 0 when nil;
-- prior: shrunk_share's; lot: the units, 1 when nil; goods: true for a trade good)
function M.posting_sells(rate, events, term, prior, lot, goods)
    local x = POSTING_BASE + POSTING_SHARE * logit(shrunk_share(rate, events, prior)) + (term or 0) + (goods and GOODS or 0)
    if lot and lot > 1 then
        x = x + LOT * math.log(lot)
    end
    return logistic(x)
end
-- the chance it sells within two days; 0 when the share is not known
function M.sells_share(rate, events, term, prior, lot, goods)
    if not rate then
        return 0
    end
    return 1 - (1 - posting_sells(rate, events, term, prior, lot, goods)) ^ TWO_DAYS
end
-- The chance one of an item sells within two days posted at the normal house at a price (each, in copper; nil: at what
-- buyers paid), by its own figures there: the share that sells, the ended listings it rests on, TSM's share where TSM is
-- there (price.sale_prior) and the price against what buyers paid, as the Deals tab's Trust counts a resale
-- (tabs/deals/core.lua, sells_at); lot and goods as sells_share's; 0 when the share is not known. The Professions guide's
-- resale and a disenchant's materials ask it (2026-12-07, the owner: "They should not implement these definitions in
-- parallel but should both derive directly from a shared core implementation"; the guide counted the share alone until
-- then, without the price, TSM's share or a trade good's term).
function M.item_sells(key, item_id, each, lot, goods)
    local rate = price.sale_rate(key, item_id)
    if not rate then
        return 0
    end
    return sells_share(rate, price.sale_events(key, item_id), each and price_term(each, price.paid(key, item_id)) or 0,
        price.sale_prior(key, item_id), lot, goods)
end
-- The same for a disenchant: how its materials sell, each by its part of the value. A material
-- nobody sells counts for nothing; one that sells SELLS_DAILY a day or under for FEW_SHARE of its
-- own figure, as the Deals tab's doubt 'few' does (.6 until 2026-12-03, when the doubt was measured again). Materials
-- are trade goods (sells_share's goods).
FEW_SHARE = .85
function M.disenchant_sells(de)
    local worth, sells = 0, 0
    for _, material in ipairs(de.materials) do
        if material.each then
            local part = material.chance * material.count * material.each
            local sold = price.sold_per_day(material.key, material.item_id) or 0
            worth = worth + part
            if sold > 0 then
                sells = sells + part * item_sells(material.key, material.item_id, nil, nil, true) * (sold <= SELLS_DAILY and FEW_SHARE or 1)
            end
        end
    end
    return worth > 0 and sells / worth or 0
end

function M.enchanting_needed(level)
    for _, step in ipairs(SKILL_STEPS) do
        if (level or 0) <= step[1] then
            return step[2]
        end
    end
end

-- the character's Enchanting skill: a number (0 without the profession), or nil when the game does
-- not say (Code: C_TradeSkillUI.GetProfessionInfoBySkillLineID is documented on Forever, and Forever's
-- own professions book, Blizzard_ProfessionsBook, reads a skill line's level with it, with no
-- profession window open; Unknown until seen in game whether it answers before one has been opened).
-- Read at most every SKILL_SECONDS, and at once after a change of skills: the Sniper asks for every
-- gear item of a round.
local skill, skill_at
function M.enchanting_skill()
    if not skill_at or GetTime() - skill_at >= SKILL_SECONDS then
        skill, skill_at = nil, GetTime()
        local get = C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoBySkillLineID
        local ok, profession = pcall(get or error, ENCHANTING)
        if ok and type(profession) == 'table' and type(profession.skillLevel) == 'number' then
            skill = profession.skillLevel
        end
    end
    return skill
end

-- What one nets posted at a price: after the house's cut and its deposits of the postings expected not to sell
-- (core/deposits.lua). The one sum for a post (post_each) and a deal's resale (tabs/deals/core.lua, resale_of); each
-- wrote its own until 0.10. house: 'faction' or 'neutral', the open one when not given, as cut (0.10, roadmap 0.7 item
-- 3: the faction's whichever was open until then; the Deals tab names the faction's, where it judges a resale). rate:
-- the share that sells at that house, where the caller has it (deposits.expected_loss). Then the deposits counted as
-- lost, the deposit of one posting, and how many postings are expected not to sell.
function M.posted_net(each, key, item_id, house, rate)
    local lost, deposit, failed = deposits.expected_loss(key, item_id, house, rate)
    return floor(each * (1 - cut(house)) - lost), lost, deposit, failed
end

-- The least price at which posting one brings back what was paid: posted_net turned around, with the same deposits
-- counted as lost, after the cut of the house it is posted at (house: the open one when not given, as cut: the Sell
-- tab's, Blackwater's there). The Sell tab's break-even (tabs/sell/rules.lua). Until 0.10.0 it counted the deposit of
-- one posting where the Deals tab's profit counted the deposits of the postings expected not to sell, so an item could
-- go up at its break-even at a price the Deals tab counted a loss (the roadmap's 0.7, item 8). Second: those deposits.
function M.break_even(paid, key, item_id, house)
    local lost = deposits.expected_loss(key, item_id, house)
    return ceil((paid + lost) / (1 - cut(house))), lost
end

-- What one brings when posted at house (the open one when not given: the Sell tab's ways, where the player sells): the
-- one price to post at by what is known without a read of its own (core/post_price.lua, known: at the normal house 2%
-- under the lower of what buyers paid of late and the cheapest the Sell or Auctions tab last read there, else in our
-- data, else 2% under what buyers paid, else the usual
-- price; at Blackwater its own), after the cut and the
-- deposits of the postings expected not to sell (posted_net). Until 0.11.3 it was what buyers paid, else the usual
-- price, where the Deals tab and the Sell tab named others.
-- Second value: what that is made of ({price, lost, deposit, failed, basis}: the price posted at, the deposits counted
-- as lost, the deposit of one posting, how many postings are expected not to sell, and which price it is), for whoever
-- says where the figure comes from.
function M.post_each(key, item_id, house)
    house = house or open_house()
    -- (gear with an ending by its own key, as any item, since 2026-11-30: price.reference)
    local each, basis = post_price.known(key, item_id, house)
    if not each then
        return
    end
    local net, lost, deposit, failed = posted_net(each, key, item_id, house)
    return max(0, net), {price = each, lost = lost, deposit = deposit, failed = failed, basis = basis}
end

-- whether the disenchants of the player's own log confirm a group of the table (by its key), worked
-- out again only when the log changes
local confirmed_groups, confirmed_log, confirmed_last
local function confirmed(key)
    local log = tp.account_data.disenchant_log
    local last = log and log[#log]
    if not confirmed_groups or log ~= confirmed_log or last ~= confirmed_last then
        confirmed_groups, confirmed_log, confirmed_last = {}, log, last
        for _, group in ipairs(disenchant_log.report(log)) do
            local good = group.count >= CONFIRM_COUNT
            for _, material in ipairs(group.materials) do
                good = good and math.abs(material.seen - material.chance) <= CONFIRM_GAP
            end
            confirmed_groups[group.key] = good
        end
    end
    return confirmed_groups[key] == true
end

-- An item's group of the table: {rows, key, needs}, shared by the items of one group (some seventy
-- in all), or false for an item that does not disenchant. Kept for good: what decides it (slot,
-- quality, item level) never changes. nil while the game has not loaded the item.
local groups, item_groups = {}, {}
local function group_for(rows)
    local key = disenchant_log.group_key(rows)
    groups[key] = groups[key] or {rows = rows, key = key}
    return groups[key]
end

local function group_of(item_id, item)
    local known = item_groups[item_id]
    if known == nil then
        item = item or info.item(item_id)
        if not item then
            return
        end
        local rows = disenchant_table.distribution(item.slot, item.quality, item.level)
        known = false
        if #rows > 0 then
            known = group_for(rows)
            known.needs = known.needs or enchanting_needed(item.level)
        end
        item_groups[item_id] = known
    end
    return known or nil
end

-- each group's value, worked out again when the price sources change (price.state, read at most
-- once a second) and once a minute for the prices themselves
local values, values_for, state, state_at = {}, nil, nil, nil
local function value_of(group)
    if not state_at or GetTime() - state_at >= 1 then
        state, state_at = price.state(), GetTime()
    end
    local now = state .. ':' .. floor(GetTime() / 60)
    if now ~= values_for then
        values, values_for = {}, now
    end
    local known = values[group.key]
    if known == nil then
        known = false
        local value, materials = 0, {}
        for _, row in ipairs(group.rows) do
            -- (the materials sold at the faction's house, where the Deals tab judges a disenchant, whichever is open:
            -- what is worked out here is kept by the minute, not by the house)
            local each = post_each(row.item_id .. ':0', row.item_id, 'faction')
            local count = (row.min_quantity + row.max_quantity) / 2
            if not each and row.probability >= MISSING_CHANCE then
                value = nil
                break
            end
            value = value + row.probability * count * (each or 0)
            -- (its price key kept, made once: what sells is asked by it, for every row of the Deals table)
            tinsert(materials, {item_id = row.item_id, key = row.item_id .. ':0', chance = row.probability, count = count, each = each})
        end
        if value then
            known = {value = floor(value), materials = materials}
        end
        values[group.key] = known
    end
    return known or nil
end

-- An item's disenchant: {value, materials = {{item_id, chance, count, each}}, needs, confirmed}, or
-- nil when it does not disenchant (not uncommon-or-better armor or weapons) or a material has no
-- price. item: its info.item, when the caller has it.
function M.disenchant(item_id, item)
    local group = group_of(item_id, item)
    local de = group and value_of(group)
    if de then
        de.needs, de.confirmed = group.needs, confirmed(group.key)
    end
    return de
end

-- what a group of the table's rows (core/disenchant.lua, distribution) is worth, or nil: the value the
-- Search tab's disenchant filters and the tooltip's Disenchant line show
function M.rows_value(rows)
    local de = value_of(group_for(rows))
    return de and de.value
end

-- forget what was worked out (the tests; the game's answers are taken up within the times above)
function M.forget()
    values_for, skill_at, confirmed_groups, state_at = nil, nil, nil, nil
end

-- whether the character can disenchant it: true, false, or nil when the skill cannot be told
function M.can_disenchant(item_id, item)
    local de = disenchant(item_id, item)
    local level = enchanting_skill()
    if not de or level == nil then
        return de and nil
    end
    return level >= de.needs
end

-- what the character can do first, then the most money
local function better(a, b)
    if (a.short == nil) ~= (b.short == nil) then
        return a.short == nil
    end
    return a.amount > b.amount
end
M.better = better

-- The ways an item pays when you have it, for quantity of them, after every cost:
-- {{kind = 'post' | 'vendor' | 'disenchant', amount, short = the Enchanting it needs, de}}, best
-- first (better). auctionable false leaves posting out (bound items); item: its info.item, when
-- the caller has it.
function M.ways(item_id, key, quantity, auctionable, item)
    quantity = quantity or 1
    item = item or info.item(item_id)
    local list = {}
    if auctionable ~= false then
        -- (at the normal house, its prices at its cut, whichever is open: 0.10.1; Blackwater's is its own way, below)
        local each, parts = post_each(key or (item_id .. ':0'), item_id, 'faction')
        if each then
            tinsert(list, {kind = 'post', amount = each * quantity, parts = parts})
        end
    end
    if item and (item.sell_price or 0) > 0 then
        tinsert(list, {kind = 'vendor', amount = item.sell_price * quantity})
    end
    local de = disenchant(item_id, item)
    if de and de.value > 0 then
        tinsert(list, {kind = 'disenchant', amount = de.value * quantity, de = de, short = can_disenchant(item_id, item) == false and de.needs or nil})
    end
    -- plain items only: Blackwater has no prices per ending
    local neutral_each, there, neutral_price
    if not key or price.plain(key) then
        neutral_each, there, neutral_price = blackwater_each(item_id)
    end
    if neutral_each then
        tinsert(list, {kind = 'blackwater', amount = neutral_each * quantity, there = there, price = neutral_price})
    end
    -- with Arbitrage unticked, the other house's way goes (crossing_off): only where you sell from (home_house)
    if crossing_off() then
        local other = home_house() == 'neutral' and 'post' or 'blackwater'
        for i = #list, 1, -1 do
            if list[i].kind == other then
                tremove(list, i)
            end
        end
    end
    sort(list, better)
    return list
end

function tp.event.LOADED()
    tp.event_listener('SKILL_LINES_CHANGED', function() skill_at = nil end)
    tp.event_listener('TRADE_SKILL_SHOW', function() skill_at = nil end)
end
