select(2, ...) 'tp.tabs.deals'

local tp = require 'tp'
local info = require 'tp.util.info'
local scan = require 'tp.core.scan'
local history = require 'tp.core.history'
local buy_bar = require 'tp.gui.buy_bar'
-- (not "price": several functions here have a price of their own under that name)
local prices = require 'tp.core.price'
local market = require 'tp.core.market' -- Trade Prince: our own market data
local scan_sales = require 'tp.core.scan_sales' -- Trade Prince: what sells, from the player's own Full scans
local tsm = require 'tp.core.tsm' -- Trade Prince: TradeSkillMaster's prices (decision 23)
local results = require 'tp.core.results' -- Trade Prince: the purchase log's line
local own_sales = require 'tp.core.own_sales' -- Trade Prince: the player's own sell-through
local outcomes = require 'tp.core.outcomes' -- Trade Prince: disenchanting as a way a listing pays
local deposits = require 'tp.core.deposits' -- Trade Prince: deposits lost to postings that do not sell
local filter_util = require 'tp.util.filter'
local deal_rule = require 'tp.core.deal_rule' -- Trade Prince: how a listing is judged a deal, which the Search tab counts by too
local item_facts = require 'tp.core.item_facts' -- Trade Prince 0.10: what is known of an item, once for every place
local sheet = require 'tp.gui.sheet' -- Trade Prince 0.10: the sheet beside the table
local guard = require 'tp.core.guard' -- Trade Prince 0.10: the gold a buy may spend (the Buy column's orange)
local posts = require 'tp.core.posts' -- Trade Prince 0.11: the house a purchase was made at (house_word)
local post_price = require 'tp.core.post_price' -- Trade Prince 0.11.3: the one price to post at
local listing_rows, add_units, sort_rows = item_facts.listing_rows, item_facts.add_units, item_facts.sort_rows

local tab = tp.tab 'Sniper'

-- the Sniper. It reads the item list of the whole auction house again and again (one
-- round took 8.5 seconds for 7718 items on Forever, a tester's /prince debug list, 2026-10-04) and lists
-- the items whose lowest price is a deal. The list only knows each item's lowest price, which may
-- be a bid, so an item that looks like a deal is opened (one request) to check its real auctions.
-- Only checked auctions are listed, and they are what the buy bar buys.
-- It runs only while its tab is open: the Sniper, searches and posting share the game's request
-- limit. Closing the tab holds it; closing the auction house stops it.
-- Trade Prince (2026-11-25): what is a deal is the Deals rule's to say (core/deal_rule.lua), which the
-- Search tab counts by too; the rounds, the deal list, its sounds, the deal log and Trust are here.

-- seconds between rounds. 2.5 from 0.4.1, 1
-- since 0.8.2.2: a round is mostly waiting on the auction house (20 to 50 ms of Trade Prince's
-- own work for 8,000 items, measured in the test harness), and new deals were seen too late
ROUND_PAUSE = 1
MAX_DEALS = 100
ALERT_GAP = 10 -- seconds: at most one sound per this long, however many deals turn up
-- a deal read this many seconds ago or less goes straight to the buy bar when
-- clicked, without reading its auctions again (one request less between the sound and the purchase;
-- a player reported over 30 seconds). Buying still never spends more than shown: a trade good's
-- price is confirmed only at or below it, and an item's auction has a fixed buyout.
FRESH_SECONDS = 15

-- Trade Prince: gear with a random ending ("of the Eagle", "of Strength") can be left out of the Sniper
-- (account_data.sniper_hide_endings, the box next to Ignore item). Each ending is priced apart
-- (info.price_key) from very few listings, so they fill the deal list with usual prices that rest
-- on one or two asking prices. The auction house lists such gear under an item key with a version
-- number (itemSuffix: Ritual Belt of Arcane Protection under four, Seen 2026-10-17), which the
-- round's item list already carries: telling them apart needs no name and no request. Not yet seen in game: whether any gear
-- with a fixed name carries a version number too (it would be hidden with them).
function M.has_ending(item_key)
    return type(item_key) == 'table' and (item_key.itemSuffix or 0) ~= 0
end

-- whether the box is ticked (the Good now figure counts what it keeps out: frame.lua, deal_counts)
function M.hiding_endings()
    return tp.account_data.sniper_hide_endings == true
end

-- Trade Prince (0.7, item 14, built in 0.10.0): a deal whose one costs more than you may spend (your gold less what
-- Settings keeps back: core/guard.lua) shows its Buy in orange (since 2026-11-30, frame.lua). Show had a box for it,
-- "Dearer than your gold", that kept such deals out; gone before 0.10.0 went out (the owner, in game, 2026-12-03: "this is
-- not a common enough term for us to use for a filter, just remove it entirely").
-- whether one of a deal costs more than you may spend now; can_spend: what guard.spendable() says, when the caller
-- asked it once for many deals
function M.dearer_than_gold(deal, can_spend)
    return ceil(deal.unit_buyout_price or 0) > (can_spend or guard.spendable())
end

running = false -- Start was pressed
active = false -- a round is under way
round = 0
last_count, last_seconds = nil, nil
deals = {} -- one record per item: the cheapest checked auction, with deal_* fields

-- Trade Prince (2026-11-26): the most seconds a round spends opening its possible deals, one request
-- each, after its item list. The owner's session that evening found 95 deals in nine minutes and no
-- round ended (Seen 2026-11-26, the deal log and the round log): a first round knows nothing and opens
-- every possible deal, and a tab switch, a click on a deal or a purchase stopped it, so the next round
-- began again from the item list. Now they are opened best first (check_list), and what this time leaves is judged
-- and ordered again by the next round, from its fresh list. A round is its item list and at most this:
-- about as long as the whole house's item list took (25,706 items over 52 requests in 37.7 s, Seen
-- 2026-11-17), so a round spends about half its time looking for new listings,
-- and a stop loses at most this much opening. How long the item list takes now (29,023 items on
-- 2026-11-26, in evenings whose rounds took 90 to 300 s) is Unknown: the round log's lines settle it
-- (round_facts, deal_log.lua; /prince log says the last round's).
OPEN_SECONDS = 45

-- Trade Prince (2026-11-26, the owner: "only 2 deals found after many minutes of scanning and the text
-- doesn't show how many deals are being scanned, what round we are on, etc."): a round as the status
-- line and its mouse over say it (status; frame.lua, round_text) and as the round log keeps it
-- (deal_log.lua, round_facts). this_round is the one under way, last_round the last one that got its
-- item list; they change places when a round ends, so no table is made a round. Their fields:
--   number          counted from 1: every round started this session, stopped ones too (rounds_started)
--   phase           'list' (reading an item list), 'judge' (judging its items), 'open' (opening the
--                   possible deals, best first); nil once it ended
--   query, queries  which of its item lists it reads, of how many (one for the whole house)
--   items, judging  the items its lists had so far, and on the list being judged
--   list_seconds, list_requests   what reading its item lists took
--   possible, opened, found       its possible deals, how many were opened, and the deals found by
--                   opening them (check_item: new ones, not one read again at the price it was found at)
--   open_seconds    what opening them took (OPEN_SECONDS at most), left: the possible deals it left
--   at, started, seconds   time and GetTime at its start, and how long it took
--   ending          'done', 'budget' (OPEN_SECONDS ran out with possible deals left for the next round),
--                   'partial' (an item list came in part, or not at all), 'stopped' (stopped before
--                   its end: Pause, a purchase, a click on a gear deal, the tab closed)
local function new_round()
    return {number = 0, query = 0, queries = 0, items = 0, judging = 0, list_seconds = 0, list_requests = 0,
        possible = 0, opened = 0, found = 0, open_seconds = 0, left = 0, seconds = 0}
end
this_round, last_round = new_round(), new_round()

local known = {} -- item key text -> the lowest price already judged
-- item key text -> {market, at}: today's market as last read (market_now), so the
-- next rounds do not open an item again and again while its price only moves along a flat market
local markets = {}
MARKET_MEMORY = 15 * 60 -- seconds a read market is trusted for that
local seen_items = {} -- during a round: item key text -> lowest price on the list
-- Trade Prince: and how many of it are listed in all, for the deal log (deal_log.lua, deal_round)
local seen_units = {}
-- during a round, item ID -> the list's entry for
-- a gear version (an item key with a suffix number), or a list of them when one ID has several.
-- Versions of one name have the same stats (Seen 2026-10-20, one case), so when one is opened as
-- a possible deal, the others are read too and count toward today's market. One table every round.
local versions = {}
-- price key -> today's market from the last Full scan, the
-- same rule as market_now with the cheapest price left out (rest_market), so the round's check on the
-- item list need not open an item whose price is the normal one. It replaced price history's latest
-- price, which counts the cheapest listing as the market for items with 40 units or fewer (a snipe
-- already up during the Full scan was hidden all day) and was rewritten by the Sniper's own reads.
local scan_markets = {}
local scan_markets_at -- GetTime of the Full scan they come from
SCAN_MARKET_TRUST = 2 * 60 * 60 -- seconds a Full scan's markets are trusted for that
local next_round_at
local judged_day -- the day (history.today) the items in known were judged on
local last_alert -- GetTime of the last sound
local checked -- the selected deal, as the buy bar shows it
local show_deal -- the buy bar for a deal (below, with the buying)

-- 0.8.2 build 7 (, a tester: "I find it very jarring that we stop the entire search when
-- someone highlights something"): only a live gear deal holds the rounds while it is selected. Its
-- purchase is taken from the item's latest search (0.4.1: Buy did nothing after the rounds
-- had searched other items), so no other search may run between its read and the click. Trade
-- goods are bought by item ID and the buy bar asks the server for a price first (rounds searched
-- other items while they were bought in 0.4.1, and that worked), and a gone deal cannot be bought:
-- with those selected the rounds go on.
local function holding()
    return checked and not checked.commodity and not checked.deal_gone
end

-- the item key text of the selected deal while it can still be bought: the rounds do not open it
-- again, which would put a new record in its place and drop the player's selection
local function selected_live_key()
    return checked and not checked.deal_gone and checked.deal_key
end
deals_changed = false -- the table is redrawn soon (throttled) while a round finds deals

-- whether a whole round has been judged, so the notice below can say
-- how far the price history is from MIN_DAYS (the most days of complete looks any item judged rests on:
-- deal_rule.history_days_seen, seen there while judging items)
history_days_known = false
STALE_SECONDS = scan.FULL_SCAN_OLD -- (the window's title bar turns orange by it too, without our data)

-- The line next to the deal count: a warning when the last Full scan is more than two days old
-- (usual prices may be out of date), or, while the price history is too short for deals against
-- the usual price, how far along it is. nil when all is well. A warning, not a lock: below vendor
-- deals need no history, and the game allows a Full scan only once every 15 minutes.
-- Third value (2026-11-26): the same in a few words, for the filter row at the smallest window.
function M.history_notice(now, last_scan, days, known)
    if last_scan and last_scan > 0 and now - last_scan > STALE_SECONDS then
        local ago = floor((now - last_scan) / (24 * 60 * 60))
        return 'Your last Full scan was ' .. tp.count_text(ago, 'day') .. ' ago. Usual prices may be out of date.', 'stale',
            'Last Full scan ' .. tp.count_text(ago, 'day') .. ' ago'
    end
    if (known or not last_scan or last_scan <= 0) and days < deal_rule.MIN_DAYS then
        return 'Deals against the usual price start after ' .. deal_rule.MIN_DAYS .. ' days of Full scans; you have ' .. days .. ' so far.', 'thin',
            format('Full scans: %d of %d days', days, deal_rule.MIN_DAYS)
    end
    -- Trade Prince (2026-11-26): without our data the tags wait for what sells, which two Full scans show
    -- (core/scan_sales.lua; with our data the window replaces this line: tabs/deals/frame.lua)
    if not prices.sales_known() then
        return 'Good, Maybe and Skip start once two Full scans 15 minutes to 2 hours apart have shown what sells. Each pair adds to it.', 'sales',
            'Verdicts: after two Full scans'
    end
end

-- whether Show has any way unticked
function M.any_way_off()
    for _, way in ipairs(SHOW_WAYS) do
        if not showing('ways', way) then
            return true
        end
    end
    return false
end

local function find_deal(key)
    for i, deal in ipairs(deals) do
        if deal.deal_key == key then
            return deal, i
        end
    end
end

-- One sound for a burst of finds: the first round with a loose setting can find dozens of deals,
-- each opened one by one (about half a second each), and a sound per deal played over and over.
function M.alert()
    local now = GetTime()
    if last_alert and now - last_alert < ALERT_GAP then
        return
    end
    last_alert = now
    if tp.account_data.sniper_sound then
        -- Prefer the user's custom sound; fall back cleanly when no file is installed.
        local played = false
        if type(PlaySoundFile) == 'function' then
            local ok, result = pcall(PlaySoundFile, 'Interface\\AddOns\\TradePrince\\sounds\\alert.ogg', 'Master')
            played = ok and result and true or false
            if not played then
                ok, result = pcall(PlaySoundFile, 'Interface\\AddOns\\TradePrince\\sounds\\alert.mp3', 'Master')
                played = ok and result and true or false
            end
        end
        if not played then
            PlaySound(SOUNDKIT.RAID_WARNING or 8959, 'Master')
        end
    end
    if type(FlashClientIcon) == 'function' then
        FlashClientIcon()
    end
end

-- a deal no longer matching the settings (or no longer listed) stays in the list as gone
local function set_gone(deal)
    if deal and not deal.deal_gone then
        deal.deal_gone = true
        deals_changed = true
        deal_went(deal) -- Trade Prince: what became of it, for the deal log (deal_log.lua)
    end
end

-- the cheapest of an item's auctions that can be bought here: not the player's own, with a buyout,
-- and passing the round's check (validator); tiers, when given, takes every one of them
local function cheapest_of(records, validator, tiers)
    local cheapest
    for _, record in ipairs(records) do
        if not record.own and record.buyout_price > 0 and (not validator or validator(record)) then
            if tiers then
                tinsert(tiers, record)
            end
            if not cheapest or record.unit_buyout_price < cheapest.unit_buyout_price then
                cheapest = record
            end
        end
    end
    return cheapest
end

-- What the table shows of a deal the rounds kept by every way (Show only filters, way_off): its best
-- way among those ticked in Show (a Blackwater deal that also pays resold here shows as Resell), its
-- lot from the units that pay by those ways, taken from a copy (the deal keeps every unit, so ticking
-- the way back shows it whole): judged by that lot as every deal is (deal_rule.judge_lot). true when it pays by a ticked
-- way; nil when only by unticked ones: then it is kept, not shown (shown_deals).
function M.show_ways(deal)
    local shown = {}
    for _, tier in ipairs(deal.deal_tiers or empty) do
        tinsert(shown, tier)
    end
    local reason, profit, pct = deal_rule.judge_lot(deal, shown, deal.deal_market)
    if reason then
        deal.deal_reason, deal.deal_profit, deal.deal_percent = reason, profit, pct
        return true
    end
end

-- Open one item (inside the round) and keep its cheapest auction when it is a deal. price: its
-- lowest price on the list, which counts as judged once the item is open.
-- round_reads caches each version read during the round so K versions of the same gear ending
-- take K requests instead of K*K.
function check_item(item_key, key, price, other_keys, round_reads, validator, round_scope_id, was, class)
    local function read_cached(ik)
        if not round_reads then
            return scan.read_item(ik)
        end
        local k = scan.item_key_string(ik)
        local cached = round_reads[k]
        if cached ~= nil then
            return cached or nil
        end
        local recs = scan.read_item(ik)
        round_reads[k] = recs or false
        return recs
    end
    local records = read_cached(item_key)
    if not records then
        known[key] = nil -- no answer: try again next round
        return
    end
    known[key] = price
    -- review, finding 3: the other versions of a gear name are read too, so their real buyouts
    -- and amounts count toward today's market (the item list only knows each one's lowest price,
    -- which may be a bid or the player's own). Only the version opened can be bought from this deal.
    local listed = records
    if other_keys then
        listed = {}
        for _, record in ipairs(records) do tinsert(listed, record) end
        for _, other_key in ipairs(other_keys) do
            if scan.is_throttled() then
                known[key] = nil
                return
            end
            local other_records = read_cached(other_key)
            if scan.is_throttled() then
                known[key] = nil
                return
            end
            for _, record in ipairs(other_records or empty) do
                tinsert(listed, record)
            end
        end
    end
    local tiers = {}
    local cheapest = cheapest_of(records, validator, tiers)
    local old = find_deal(key)
    if not cheapest then
        set_gone(old)
        return
    end
    local market = deal_rule.market_now(listed)
    markets[key] = market and {market = market, at = GetTime()} or nil
    sort(tiers, function(a, b) return a.unit_buyout_price < b.unit_buyout_price end)
    -- (read again, the rest of a deal the player bought from stays one, its units judged one by one, while they are
    -- at its price or under: deal_rule.meets_minimum)
    if old and old.deal_rest and not old.deal_gone and ceil(cheapest.unit_buyout_price) <= ceil(old.unit_buyout_price) then
        cheapest.deal_rest = true
    end
    -- only the units that are a deal can be bought here (the buy bar offered 20 Ironweb Spider Silk where 7 were below
    -- vendor price and the rest cost more), and a trade good is judged by the lot its buy bar starts at, which they make:
    -- deal_rule.judge_lot, as every tab's sheet judges a listing (by every way: Show only filters, show_ways)
    local reason, profit, pct = deal_rule.judge_lot(cheapest, tiers, market, true)
    if not reason then
        -- the list showed a bid, or the cheap one sold meanwhile
        set_gone(old)
        return
    end
    -- the usual price is only shown when it rests on enough history to be trusted
    local usual, vendor, days, source = deal_rule.item_facts(cheapest.price_key or cheapest.item_key, cheapest.item_id)
    cheapest.deal_history, cheapest.deal_vendor, cheapest.deal_days = usual, vendor, days
    cheapest.deal_source = source -- Trade Prince: 'data' when the usual price is our data's, 'scan' your scans'
    if (days or 0) < deal_rule.MIN_DAYS then
        usual = nil
    end
    cheapest.deal_key = key
    cheapest.deal_item_key = item_key -- to read the item again when the deal is selected
    cheapest.deal_scope = round_scope_id
    cheapest.deal_class = class -- Trade Prince: the category its round asked for (scope_covers)
    cheapest.deal_reason = reason
    cheapest.deal_market = market
    cheapest.deal_read_at = GetTime()
    cheapest.deal_profit = profit
    cheapest.deal_percent = pct
    cheapest.deal_usual = usual and max(usual, vendor or 0) or nil
    cheapest.deal_tiers = cheapest.commodity and tiers or nil
    -- Trade Prince: gear listed more than once at the deal's price: the others wait their turn, so Buy
    -- goes on to the next without a round in between (next_at_price)
    cheapest.deal_queue = not cheapest.commodity and same_price_queue(tiers, cheapest) or nil
    -- Trade Prince: for the hide box (shown_deals) and the listings panel (deal_listings)
    cheapest.deal_ending = has_ending(item_key)
    cheapest.deal_listings, cheapest.deal_listings_at = listing_rows(records), time()
    if listed ~= records then
        -- the other versions of this gear name, read just now for today's market
        local others = {}
        for i = #records + 1, #listed do tinsert(others, listed[i]) end
        cheapest.deal_other_listings = listing_rows(others)
    end
    local same = old and not old.deal_gone and ceil(old.unit_buyout_price) == ceil(cheapest.unit_buyout_price)
    cheapest.deal_found = same and old.deal_found or time()
    -- Trade Prince (2026-11-26): the round's finds, for the status line, its mouse over and the round log
    -- (one read again at the price it was found at is not a new find)
    if not same then
        this_round.found = this_round.found + 1
    end
    -- Trade Prince: the deal log (deal_log.lua); was: the item's lowest price as last judged
    deal_seen(cheapest, same, nil, nil, was, seen_units[key])
    -- (the log has it by every way; the table by the ways ticked in Show, or kept unshown)
    -- (with a way unticked in Show, its lot and profit by the ways ticked, as the table shows it: show_ways)
    if any_way_off() then
        show_ways(cheapest)
    end
    -- a row kept in place while a deal is selected stays there with the new read
    cheapest.row_pin = old and old.row_pin
    -- (and one read again at the price it was found at keeps the light it came in with: arrived)
    cheapest.row_arrival = same and old.row_arrival or nil
    if old then
        tremove(deals, tp.key(deals, old))
    end
    local stayed = add_deal(cheapest)
    deals_changed = true
    -- (a sound only for a find the table shows: shows)
    if stayed and not same and shows(cheapest) then
        alert()
        arrived(cheapest)
    end
end

-- Trade Prince (2026-11-26, the delight pass): a new Good deal lights its row as it comes in, so the eye
-- finds among the rows the deal the sound and the taskbar announced (gui.light_arrival; its Listed words
-- were green for ten seconds, and green is for money made). Only a Good one: the deals to buy, as the tab's
-- count and Best now; a Maybe or a Skip comes in quietly.
function M.arrived(deal)
    if kept_verdict(deal) == 'buy' then
        deal.row_arrival = GetTime()
    end
end

-- A found deal into the list, at its end (the newest), then the list trimmed: whether it stayed. One of lower Trust than
-- every row a full list keeps goes at once, and no sound is played for it.
function M.add_deal(deal)
    tinsert(deals, deal)
    trim_deals()
    return deals[#deals] == deal
end

-- A deal's Trust as the table last showed it (kept_verdict, its Trust column), worked out now for one it has not shown
-- yet (a deal just found); -1 for one without a verdict, so it goes before a Skip.
local function trim_score(deal)
    local score
    if deal.deal_kept_serial ~= nil then
        score = deal.deal_kept_score
    else
        score = select(3, kept_verdict(deal))
    end
    return score or -1
end

-- At most MAX_DEALS. Over it, deals kept unshown (by ways unticked in Show) go first, then the lowest Trust, the oldest
-- of equals; never the selected deal or a row kept in place above it. (2026-12-07, the owner: "drop lowest trust deals
-- first instead of oldest first". Until then the oldest went first whatever their Trust: Master's Cloak of Shadow
-- Wrath, a Maybe 65 found early and not read again while its price held, left the table that morning while the Skips
-- found after it stayed.)
function M.trim_deals()
    -- (deals kept unshown, by ways unticked in Show, go first: they must not push out the shown)
    if #deals > MAX_DEALS and any_way_off() then
        for i = #deals, 1, -1 do
            if #deals <= MAX_DEALS then
                break
            end
            local deal = deals[i]
            if deal ~= checked and not deal.row_pin and not deal_rule.judge_record(deal) then
                tremove(deals, i)
            end
        end
    end
    while #deals > MAX_DEALS do
        local drop, least
        for i, deal in ipairs(deals) do
            if deal ~= checked and not deal.row_pin then
                local score = trim_score(deal)
                if not least or score < least then
                    drop, least = i, score
                end
            end
        end
        if not drop then
            break
        end
        tremove(deals, drop)
    end
end

-- One round's item list: judge every item whose lowest price changed, then open the ones that
-- look like a deal
-- the Full scan's prices of one item -> its market by the Sniper's rule (rest_market, the cheapest
-- price left out; how many sellers ask it is not kept by the scan, so that rule is not used here)
scan.on_full_scan_view(function(at, key, flat)
    if at ~= scan_markets_at then
        tp.wipe(scan_markets)
        scan_markets_at = at
        -- a Full scan changes what items are judged against (today
        -- becomes a day of complete looks, and its markets are new), but an item was judged again
        -- only when its listed price changed. On the third day of scans, the day deals against the
        -- usual price start, nothing already listed became a deal after the scan. The rounds wait
        -- while a Full scan runs, so everything is judged afresh in the round after it.
        tp.wipe(known)
    end
    local cheapest
    for i = 1, #flat, 2 do
        if not cheapest or flat[i] < cheapest then
            cheapest = flat[i]
        end
    end
    if not cheapest then
        return
    end
    local others, total = {}, 0
    for i = 1, #flat, 2 do
        if flat[i] > cheapest then
            tinsert(others, {price = flat[i], units = flat[i + 1]})
            total = total + flat[i + 1]
        end
    end
    scan_markets[key] = deal_rule.rest_market(cheapest, 0, others, total)
end)

-- today's market as far as the Sniper remembers it, for the round's check on the item list: the
-- market read when the item was last opened (kept MARKET_MEMORY) and the last Full scan's market for
-- its price key (kept SCAN_MARKET_TRUST). The lower counts. Review, finding 5: a remembered
-- market is dropped as soon as the list's lowest price is above it, since the units that made it are
-- gone (a 55c snipe was refused against an 87c wall that had sold out).
local function remembered_market(key, price_key, price, item_id)
    local market
    local memory = markets[key]
    if memory then
        if GetTime() - memory.at >= MARKET_MEMORY or price > memory.market then
            markets[key] = nil
        else
            market = memory.market
        end
    end
    local scanned = price_key and scan_markets[price_key]
    if scanned and scan_markets_at and GetTime() - scan_markets_at < SCAN_MARKET_TRUST and price <= scanned then
        market = market and min(market, scanned) or scanned
    end
    -- (second value: our data's market alone, which lasts until the source changes: an item refused
    -- against it is not judged again every round; check_list, forget_on_new_sources)
    return deal_rule.with_data_market(market, price, price_key, item_id)
end

-- the other versions on this round's list of a gear candidate's name (item keys; nil: none)
local function other_versions(result, price_key)
    local entry = versions[result.itemKey.itemID]
    if type(entry) ~= 'table' or entry.itemKey then
        return
    end
    local keys
    for _, other in ipairs(entry) do
        if other ~= result and info.item_key_price_key(other.itemKey) == price_key then
            keys = keys or {}
            tinsert(keys, other.itemKey)
        end
    end
    return keys
end

-- Narrower Sniper scopes and minimum quality.
-- Whole-AH browsing on Forever takes ~38s+ per round (Seen 2026-11-17); narrowing to a category,
-- a minimum quality, or a Search Favorite drops rounds to ~1-3s.
--
-- Trade Prince (2026-11-24, the owner: "make the watch and quality dropdown menus multi select like the
-- show menu so we can pick and chose what we want on demand"): what is watched is any of the
-- categories and of the favorite searches, and any of the qualities, each a check box.
--   account_data.sniper_watch      {all = true} for the whole house, else {cats = {[name] = true},
--                                  favs = {[filter string] = its name}} (names in lower case)
--   account_data.sniper_qualities  nil for every quality, else {[1 to 4] = true}; 4 is epic and better
-- A round asks once for the whole house, or once for each category and favorite ticked. Until then it
-- was one choice of each (sniper_scope, sniper_quality: taken over once, below).
M.QUALITIES = {{1, 'Common'}, {2, 'Uncommon'}, {3, 'Rare'}, {4, 'Epic'}}

local function strip_colors(text)
    if type(text) ~= 'string' then return '' end
    return gsub(gsub(text, '|c%x%x%x%x%x%x%x%x', ''), '|r', '')
end

local function find_category_index(name)
    if not (AuctionCategories and type(name) == 'string' and name ~= '') then
        return nil
    end
    local target = strlower(name)
    for i, cat in ipairs(AuctionCategories) do
        if not (cat.flags and cat.flags.WOW_TOKEN_FLAG) and type(cat.name) == 'string' and strlower(cat.name) == target then
            return i
        end
    end
end

function M.available_categories()
    local names = {}
    for _, cat in ipairs(AuctionCategories or empty) do
        if not (cat.flags and cat.flags.WOW_TOKEN_FLAG) and type(cat.name) == 'string' and cat.name ~= '' then
            tinsert(names, cat.name)
        end
    end
    return names
end

function M.favorite_scopes()
    local list = {}
    for _, entry in ipairs(tp.realm_data and tp.realm_data.favorite_searches or empty) do
        if type(entry.filter_string) == 'string' and entry.filter_string ~= '' then
            local clean = tp.trim(strip_colors(entry.prettified or entry.filter_string))
            tinsert(list, {
                kind = 'favorite',
                name = clean ~= '' and clean or entry.filter_string,
                filter_string = entry.filter_string,
            })
        end
    end
    return list
end

-- what is watched for one thing alone: the whole house, a category or a favorite search ({kind = 'all' |
-- 'category' | 'favorite'}, as a choice of one was kept until 2026-11-24)
local function watch_of(scope)
    if type(scope) == 'table' and scope.kind == 'category' and type(scope.name) == 'string' and scope.name ~= '' then
        return {cats = {[strlower(scope.name)] = true}}
    elseif type(scope) == 'table' and scope.kind == 'favorite' and type(scope.filter_string) == 'string' and scope.filter_string ~= '' then
        return {favs = {[scope.filter_string] = strip_colors(scope.name or scope.filter_string)}}
    end
    return {all = true}
end

-- what is watched, as saved; the one choice of each kept until 2026-11-24 is taken over once
local function watch_state()
    local data = tp.account_data
    local w = data.sniper_watch
    if type(w) ~= 'table' then
        w = watch_of(data.sniper_scope)
        local least = tonumber(data.sniper_quality)
        if least and least > 1 and data.sniper_qualities == nil then
            data.sniper_qualities = {}
            for q = max(1, min(4, floor(least))), 4 do
                data.sniper_qualities[q] = true
            end
        end
        data.sniper_watch, data.sniper_scope, data.sniper_quality = w, nil, nil
    end
    w.cats = type(w.cats) == 'table' and w.cats or {}
    w.favs = type(w.favs) == 'table' and w.favs or {}
    if type(data.sniper_qualities) ~= 'table' then
        data.sniper_qualities = nil
    end
    return w
end

function M.watching_category(name)
    local w = watch_state()
    return w.all == true or w.cats[strlower(name or '')] == true
end

function M.watching_favorite(filter_string)
    return watch_state().favs[filter_string or ''] ~= nil
end

-- every quality (nil in the saved data), or the ones ticked
function M.watching_quality(q)
    watch_state()
    local set = tp.account_data.sniper_qualities
    return set == nil or set[q] == true
end

-- the names of the categories watched, as the auction house orders them
function M.watched_categories()
    local names = {}
    for _, name in ipairs(available_categories()) do
        if watching_category(name) then
            tinsert(names, name)
        end
    end
    return names
end

-- the favorite searches watched, by name: {kind = 'favorite', name, filter_string}
function M.watched_favorites()
    local list = {}
    for filter_string, name in pairs(watch_state().favs) do
        tinsert(list, {kind = 'favorite', name = name, filter_string = filter_string})
    end
    sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.filter_string < b.filter_string
    end)
    return list
end

function M.watched_qualities()
    local list = {}
    for _, quality in ipairs(QUALITIES) do
        if watching_quality(quality[1]) then
            tinsert(list, quality[1])
        end
    end
    return list
end

-- the least quality watched (1 with none ticked): what a single choice of quality was
function M.get_quality()
    return watched_qualities()[1] or 1
end

-- whether the qualities ticked (watched_qualities) are one and every one better
local function one_and_better(list)
    return #list > 0 and list[#list] == 4 and list[#list] - list[1] == #list - 1
end

-- "Common+" for a quality and everything better
function M.quality_label(q)
    q = max(1, min(4, floor(tonumber(q) or get_quality())))
    return QUALITIES[q][2] .. '+'
end

-- The qualities watched in a few words: "All", "Rare+" (it and better), "Common, Rare", "None";
-- short: "2 qualities" for more than fits a button
function M.quality_text(short)
    local list = watched_qualities()
    if #list == #QUALITIES then
        return 'All'
    elseif #list == 0 then
        return 'None'
    elseif one_and_better(list) then
        return quality_label(list[1])
    elseif short and #list > 1 then
        return #list .. ' qualities'
    end
    local names = {}
    for _, q in ipairs(list) do
        tinsert(names, QUALITIES[q][2])
    end
    return table.concat(names, ', ')
end

-- What is watched in a few words: "All", "Trade Goods", "Armor, Weapons", "Nothing"; short: "3 chosen"
-- for more than fits a button
function M.watch_text(short)
    local w = watch_state()
    if w.all then
        return 'All'
    end
    local names = watched_categories()
    for _, fav in ipairs(watched_favorites()) do
        tinsert(names, fav.name)
    end
    if #names == 0 then
        return 'Nothing'
    elseif short and #names > 1 then
        return #names .. ' chosen'
    end
    return table.concat(names, ', ')
end

-- for a sentence: "the whole auction house", "all Rare+ items", "Trade Goods (Rare+)"
function M.watch_summary()
    local every_quality = #watched_qualities() == #QUALITIES
    if watch_state().all then
        return every_quality and 'the whole auction house' or ('all ' .. quality_text() .. ' items')
    end
    return watch_text() .. (every_quality and '' or ' (' .. quality_text() .. ')')
end

-- The qualities as the end of a scope's name: "2" for that quality and better, as it was while quality
-- was one choice ("all:1" is the whole house), else "q13" for those ticked
local function quality_word()
    local list = watched_qualities()
    if one_and_better(list) then
        return tostring(list[1])
    end
    return 'q' .. table.concat(list)
end

-- What a round watches, as one word: "all:1", "cat:armor:2" and "fav:<filter>:1" as before, and
-- "set:armor+weapons|<filter>:q13" for several. A deal keeps the one it was found under (deal_scope)
-- and the deal log writes it; scope_covers reads it back. (Until 2026-11-26 the watch list was "@watch"
-- among the favorites: old lines of the deal log may have it.)
function M.scope_id()
    local w = watch_state()
    if w.all then
        return 'all:' .. quality_word()
    end
    local cats, favs = {}, {}
    for _, name in ipairs(watched_categories()) do
        tinsert(cats, strlower(name))
    end
    sort(cats)
    for _, fav in ipairs(watched_favorites()) do
        tinsert(favs, fav.filter_string)
    end
    if #cats == 1 and #favs == 0 then
        return 'cat:' .. cats[1] .. ':' .. quality_word()
    elseif #cats == 0 and #favs == 1 then
        return 'fav:' .. favs[1] .. ':' .. quality_word()
    end
    return 'set:' .. table.concat(cats, '+') .. (#favs > 0 and '|' .. table.concat(favs, '|') or '') .. ':' .. quality_word()
end

-- Whether a round over one scope would have listed an item found under another, had it still been
-- for sale: a deal missing from a round that does not watch it is not gone. class: the category the
-- item was found under, in lower case, when the round that found it asked for one (nil when it was
-- found in the whole house or by a favorite search: then only the whole house is known to hold it);
-- quality: the item's.
function M.scope_covers(round_id, found_id, class, quality)
    if not round_id or round_id == found_id then
        return true
    end
    local body, word = strmatch(round_id, '^(.*):([^:]*)$')
    if not body then
        return false
    end
    local least = tonumber(word)
    if least then
        if least > 1 and not (quality and quality >= least) then
            return false
        end
    else
        local ticked = strmatch(word, '^q(%d*)$')
        if not (ticked and quality and strfind(ticked, tostring(min(quality, 4)), 1, true)) then
            return false
        end
    end
    if body == 'all' then
        return true
    end
    local cats = strmatch(body, '^cat:(.*)$') or strmatch(body, '^set:([^|]*)')
    if cats and class then
        for name in string.gmatch(cats, '[^+]+') do
            if name == class then
                return true
            end
        end
    end
    return false
end

-- The auction house queries of a round: one for the whole house, or one for each category and
-- favorite search ticked (a favorite's own search may be several). Each carries the qualities
-- ticked; a category's also says which it is (watch_class), for scope_covers. None with nothing or
-- no quality ticked.
function M.scope_queries()
    local w = watch_state()
    local qualities = tp.account_data.sniper_qualities -- nil: every quality
    local queries = {}
    -- the qualities of a query: the ones ticked, and of a favorite search only those its own
    -- search asks for (its least)
    local function with_qualities(query, own_least)
        own_least = own_least or 1
        local list = {}
        for q = max(1, own_least), 4 do
            if not qualities or qualities[q] then
                tinsert(list, q)
            end
        end
        if #list == 0 then
            return nil
        elseif list[#list] == 4 and list[#list] - list[1] == #list - 1 then
            -- a quality and everything better (up to epic and better): asked for as it always was
            query.quality, query.qualities = list[1], nil
        else
            query.quality, query.qualities = nil, {}
            for _, q in ipairs(list) do
                query.qualities[q] = true
            end
        end
        return query
    end
    if #watched_qualities() == 0 then
        return queries, scope_id()
    end
    if w.all then
        tinsert(queries, {blizzard_query = with_qualities({})})
        return queries, scope_id()
    end
    for _, name in ipairs(watched_categories()) do
        local class_index = find_category_index(name)
        if class_index then
            tinsert(queries, {blizzard_query = with_qualities({class = class_index}), watch_class = strlower(name)})
        end
    end
    for _, fav in ipairs(watched_favorites()) do
        for _, parsed in ipairs(filter_util.queries(fav.filter_string) or empty) do
            local query = {}
            for k, v in pairs(parsed.blizzard_query or empty) do
                query[k] = v
            end
            query = with_qualities(query, query.quality)
            if query then
                tinsert(queries, {blizzard_query = query, validator = parsed.validator})
            end
        end
    end
    return queries, scope_id()
end

-- How many queries a round asks, for the status line (status), which is read five times a second while the
-- rounds run. It built the round's queries at each reading, a favorite search's parsed anew (TP_BENCH, 0.10.0:
-- 66 ms and 11 MB made for 1000 readings, four categories and a favorite watched; the roadmap's 0.7, item 7).
-- Kept, and worked out again when what it reads changes: a tick under Look in or Quality (scope_changed), the
-- tables it reads being others (the saved data at a login, the house's categories once its window has loaded),
-- and each round's own start, which counts the queries it asks (start_round).
local query_count, counted_data, counted_watch, counted_qualities, counted_categories
local function counted(queries)
    local data = tp.account_data
    query_count, counted_data, counted_watch, counted_qualities, counted_categories
        = #queries, data, data.sniper_watch, data.sniper_qualities, AuctionCategories
end
function M.scope_query_count()
    local data = tp.account_data
    if not query_count or data ~= counted_data or data.sniper_watch ~= counted_watch
        or data.sniper_qualities ~= counted_qualities or AuctionCategories ~= counted_categories then
        counted((scope_queries()))
    end
    return query_count
end

local function scope_changed()
    query_count = nil
    tp.wipe(known)
    tp.wipe(markets)
    -- If currently running (mid-round or pausing between rounds), restart immediately so the player
    -- does not wait ~35s for an Everything round to finish before their narrow scope starts.
    if running then
        if active then
            scan.abort()
        end
        next_round_at = GetTime()
    end
    if update_scope_controls then
        update_scope_controls()
    end
    update_deals()
    update_controls()
end

-- a category ticked or unticked. With every category ticked and no favorite search, it is the whole
-- house again, which is one question to the auction house, not one a category.
function M.watch_category(name, on)
    local w = watch_state()
    if w.all then
        w.all = nil
        for _, other in ipairs(available_categories()) do
            w.cats[strlower(other)] = true
        end
    end
    w.cats[strlower(name)] = on and true or nil
    local every = next(w.favs) == nil
    for _, other in ipairs(available_categories()) do
        every = every and w.cats[strlower(other)] == true
    end
    if every then
        w.all, w.cats = true, {}
    end
    scope_changed()
end

-- A favorite search ticked or unticked. Ticked while the whole house is watched, it is watched alone:
-- the whole house holds it already, so adding it would change nothing.
function M.watch_favorite(fav, on)
    local w = watch_state()
    if w.all and on then
        w.all, w.cats = nil, {}
    end
    w.favs[fav.filter_string] = on and strip_colors(fav.name or fav.filter_string) or nil
    scope_changed()
end

function M.watch_everything()
    tp.account_data.sniper_watch = {all = true}
    scope_changed()
end

function M.watch_nothing()
    tp.account_data.sniper_watch = {}
    scope_changed()
end

-- a quality ticked or unticked; all four ticked is every quality again
function M.watch_quality(q, on)
    watch_state()
    local data = tp.account_data
    local set = data.sniper_qualities
    if not set then
        set = {}
        for _, quality in ipairs(QUALITIES) do
            set[quality[1]] = true
        end
    end
    set[q] = on and true or nil
    local every = true
    for _, quality in ipairs(QUALITIES) do
        every = every and set[quality[1]] == true
    end
    data.sniper_qualities = not every and set or nil
    scope_changed()
end

-- One thing alone (watch_of), and one quality and everything better.
function M.set_scope(scope)
    tp.account_data.sniper_watch = watch_of(scope)
    scope_changed()
end

function M.set_quality(q)
    q = max(1, min(4, floor(tonumber(q) or 1)))
    watch_state()
    tp.account_data.sniper_qualities = nil
    if q > 1 then
        tp.account_data.sniper_qualities = {}
        for quality = q, 4 do
            tp.account_data.sniper_qualities[quality] = true
        end
    end
    scope_changed()
end

-- what is watched when it is one thing: {kind = 'all'}, a category or a favorite search; {kind =
-- 'several'} otherwise
function M.get_scope()
    local w = watch_state()
    if w.all then
        return {kind = 'all'}
    end
    local cats, favs = watched_categories(), watched_favorites()
    if #cats == 1 and #favs == 0 then
        return {kind = 'category', name = cats[1]}
    elseif #cats == 0 and #favs == 1 then
        return favs[1]
    end
    return {kind = 'several'}
end

-- Trade Prince (2026-11-26): the order the possible deals of a list are opened in, best first: those a way
-- ticked in Show pays before those only an unticked way pays (the rounds keep a deal by every way, and Show
-- only filters: the owner, 2026-11-25), then by what the lot would make, as the item list puts it (the
-- profit of the way that counts at its lowest price, times its units up to a stack: the list does not say
-- how many are at that price). On the owner's evening of 2026-11-26, 93 of the 95 deals found paid only at
-- Blackwater, which Show hid, and they were opened in the list's order among the two it showed (Seen
-- 2026-11-26, the deal log). One table each, kept: they are the list's candidates by their place in it
-- (candidates), and the order is their places sorted (order_of).
local candidate_shown, candidate_value, candidate_order = {}, {}, {}
local function better_candidate(a, b)
    if candidate_shown[a] ~= candidate_shown[b] then
        return candidate_shown[a]
    elseif candidate_value[a] ~= candidate_value[b] then
        return candidate_value[a] > candidate_value[b]
    end
    return a < b -- (as the list has them)
end
function M.order_of(count)
    tp.wipe(candidate_order)
    for i = 1, count do
        candidate_order[i] = i
    end
    sort(candidate_order, better_candidate)
    return candidate_order
end

function check_list(results, seen, validator, round_scope_id, class)
    local run = this_round
    run.phase, run.judging = 'judge', #results
    local margin, min_profit = deal_rule.settings()
    -- (the rule's three asked of every item: taken once a list)
    local item_facts, judge_outcomes, judge = deal_rule.item_facts, deal_rule.judge_outcomes, deal_rule.judge
    local candidates, candidate_keys = {}, {}
    -- Trade Prince: each one's lowest price as last judged (known), for the deal log: a deal whose item
    -- cost more a round ago is a listing posted since; one found in a first round may be hours old
    local candidate_was = {}
    -- Trade Prince (2026-11-26): what orders them (order_of); with every way ticked each one is shown
    tp.wipe(candidate_shown)
    tp.wipe(candidate_value)
    local ways_off = any_way_off()
    -- Trade Prince: of the listings refused, one that passes the looser bar (near_miss), picked at
    -- random, for the deal log
    local near, near_key, nears, near_was = nil, nil, 0, nil
    -- Trade Prince: and one of the trade goods among them (near_good, below)
    local good, good_key, goods, good_was = nil, nil, 0, nil
    local sampling = sampling_near()
    -- Trade Prince: with the hide box ticked, gear with an ending is neither judged nor opened, and not
    -- marked as judged either, so the first round after the box is cleared judges it
    local hide_endings = hiding_endings()
    tp.wipe(versions)
    for i, result in ipairs(results) do
        local price = result.minPrice or 0
        if (result.totalQuantity or 0) > 0 and price > 0 then
            local key = scan.item_key_string(result.itemKey)
            seen[key] = price
            seen_units[key] = result.totalQuantity
            -- gear versions by item ID
            if (result.itemKey.itemSuffix or 0) ~= 0 and not hide_endings then
                local id = result.itemKey.itemID
                local entry = versions[id]
                if not entry then
                    versions[id] = result
                elseif entry.itemKey then
                    versions[id] = {entry, result}
                else
                    tinsert(entry, result)
                end
            end
            -- the selected deal is not opened while it can be bought, and not marked judged: the
            -- first round after it is let go opens it
            if not tp.account_data.sniper_ignored[key] and known[key] ~= price and key ~= selected_live_key()
                and not (hide_endings and has_ending(result.itemKey)) then
                -- prices are kept per ending (info.price_key), the list's key is a version
                local price_key = info.item_key_price_key(result.itemKey)
                local usual, vendor, days, _, stack
                local was = known[key]
                if price_key and price_key ~= key and tp.account_data.sniper_ignored[price_key] then
                    -- ignored by name (another version of an ignored gear name)
                    known[key] = price
                elseif price_key then
                    usual, vendor, days, _, stack = item_facts(price_key, result.itemKey.itemID)
                end
                if usual ~= nil or vendor ~= nil then
                    -- a possible deal counts as judged only once it is opened (check_item): a round
                    -- stopped by a click on a deal left the rest marked judged, never opened, so
                    -- those deals were missed until their price changed (found with the slow test
                    -- auction house)
                    local market, lasting = remembered_market(key, price_key, price, result.itemKey.itemID)
                    -- Trade Prince: the minimum profit is the lot's (set_lot); the list does not say how
                    -- many are at a deal price, so here as if every one listed were, up to a stack
                    local units = max(1, min(stack or 1, result.totalQuantity))
                    local least = min_profit / units
                    local reason, profit = judge_outcomes(price, usual, vendor, days, margin, least, market, result.itemKey.itemID, price_key, true) -- Trade Prince: and disenchanting, Blackwater
                    if reason then
                        tinsert(candidates, result)
                        local n = #candidates
                        candidate_keys[n] = price_key
                        candidate_was[n] = was
                        -- (by the ways Show ticks too, only while one is unticked: a candidate is a few
                        -- in a thousand of the items judged)
                        if ways_off then
                            local shown_reason, shown_profit = judge_outcomes(price, usual, vendor, days, margin, least, market, result.itemKey.itemID, price_key)
                            candidate_shown[n] = shown_reason ~= nil
                            profit = shown_reason and shown_profit or profit
                        else
                            candidate_shown[n] = true
                        end
                        candidate_value[n] = profit * units
                    elseif not (market and judge(price, usual, vendor, days, margin, least, lasting)) then
                        -- review, finding 5: an item refused only because of a remembered
                        -- market is judged again next round (that memory may be gone by then);
                        -- one refused against the usual price waits for its price to change.
                        -- Trade Prince: so does one refused against our data's market
                        -- market (lasting), until a source changes (forget_on_new_sources)
                        known[key] = price
                        -- (judge alone, which is arithmetic: asking for disenchanting and Blackwater
                        -- too made a round that judges every item half as long again, measured 2026-11-24)
                        if sampling and judge(price, usual, vendor, days, NEAR_MARGIN, NEAR_PROFIT, market) then
                            nears = nears + 1
                            if math.random(nears) == 1 then
                                near, near_key, near_was = result, key, was
                            end
                            if near_good(result.itemKey) then
                                goods = goods + 1
                                if math.random(goods) == 1 then
                                    good, good_key, good_was = result, key, was
                                end
                            end
                        end
                    end
                end
            end
        end
        -- by the clock, every 200 items without one
        tp.coro_slice(i, 200)
    end
    -- each one is a request (and one per other version of a gear name), the best first (order_of), for
    -- at most OPEN_SECONDS a round across its lists: the status line says how far ("checking 45 of 312")
    run.phase = 'open'
    run.possible = run.possible + #candidates
    local began, spent = GetTime(), run.open_seconds
    local left = 0
    local round_reads = {}
    for n, i in ipairs(order_of(#candidates)) do
        if scan.is_throttled() then
            break
        elseif spent + GetTime() - began >= OPEN_SECONDS then
            -- not opened, so not marked judged (known): the next round judges and orders them again
            left = #candidates - n + 1
            break
        end
        local result = candidates[i]
        local key = scan.item_key_string(result.itemKey)
        -- selected while the round opened the ones before it
        if key ~= selected_live_key() then
            check_item(result.itemKey, key, result.minPrice, other_versions(result, candidate_keys[i]), round_reads, validator, round_scope_id, candidate_was[i], class)
        end
        run.opened = run.opened + 1
    end
    run.open_seconds = spent + GetTime() - began
    run.left = run.left + left
    -- after the deals, so a near miss never holds one up (nor takes a request while some wait)
    if left > 0 then
        return
    end
    if near and near_key ~= selected_live_key() and not scan.is_throttled() then
        check_near(near.itemKey, near_key, validator, round_scope_id, near_was, class)
    end
    if good and good ~= near and good_key ~= selected_live_key() and not scan.is_throttled() then
        check_near(good.itemKey, good_key, validator, round_scope_id, good_was, class)
    end
end

-- Trade Prince (2026-11-24): near misses, for the deal log. A score can only be set from data when the
-- log also holds listings the gate refused: with deals alone nothing says whether 60% is the right
-- bar. So about every NEAR_GAP seconds one listing that passes a looser bar only (a NEAR_MARGIN margin
-- against the usual price, about 90% of it, as NEAR_PERCENT 90 was until 2026-11-27; any profit at all)
-- is read as a deal is, logged with shown = 0 and followed like a deal. It
-- is never shown, and so is one trade good among them (near_good). One request each, at most NEAR_DAY
-- a day; `/prince log sample` turns it off.
-- (Today's market is read from the listing's own auctions alone: the other versions of a gear name,
-- which a deal's market takes in, are not read for it.)
NEAR_MARGIN, NEAR_PROFIT = 5, 1
NEAR_GAP, NEAR_DAY = 20, 400

-- Trade goods (bought by the unit: cloth, ore, potions) get a near miss of their own each time. The
-- profit a deal must make was counted for one item, so a stack of cheap cloth a few copper under its
-- price was never a deal however many there were, and next to gear it was rarely the one picked: of the
-- first 161 deals logged, 15 were trade goods (2026-11-24, the owner: "flipping cheap cloth for example
-- could be very profitable but the margins would be slim"). Since 2026-11-25 it is counted for the lot
-- (set_lot); the near misses among trade goods are kept, for the log to say whether the lots pay.
function M.near_good(item_key)
    local ok, key_info = pcall(C_AuctionHouse.GetItemKeyInfo, item_key)
    return ok and type(key_info) == 'table' and key_info.isCommodity == true
end
local near_at

-- How many were read today, kept in the saved data: counted in memory, a /reload started the day's
-- count again (seen in game, 2026-11-24: "2 of at most 200" after fourteen had been read), so the
-- most a day was the most between two reloads.
local function near_tally()
    local data, today = tp.account_data, history.today()
    if data.near_day ~= today then
        data.near_day, data.near_count = today, 0
    end
    return data
end

-- Whether near misses are read at all: the player's /prince log sample, else on with our data and off without
-- (2026-11-29, the public build: up to NEAR_DAY reads a day, which only the calibration from our data's logs uses)
function M.near_sample_on()
    local setting = tp.account_data.deals_sample
    if setting == nil then
        return prices.data_active()
    end
    return setting ~= false
end

function M.sampling_near()
    if not near_sample_on() then
        return false
    end
    return near_tally().near_count < NEAR_DAY and (not near_at or GetTime() - near_at >= NEAR_GAP)
end

function M.near_today()
    return near_tally().near_count
end

function check_near(item_key, key, validator, round_scope_id, was, class)
    near_at = GetTime()
    local records = scan.read_item(item_key)
    if not records then
        return
    end
    local cheapest = cheapest_of(records, validator)
    if not cheapest then
        return
    end
    local price_key, id = cheapest.price_key or cheapest.item_key, cheapest.item_id
    local usual, vendor, days, source, stack = deal_rule.item_facts(price_key, id)
    if usual == nil and vendor == nil then
        return
    end
    local price, market = ceil(cheapest.unit_buyout_price), deal_rule.market_now(records)
    local margin, min_profit = deal_rule.settings()
    -- (by the lot, as the round's list was judged: check_list)
    if deal_rule.judge_outcomes(price, usual, vendor, days, margin, min_profit / max(1, min(stack or 1, seen_units[key] or 1)), market, id, price_key, true) then
        -- its auctions say it is a deal after all (the list had another price): the next round opens it
        known[key] = nil
        return
    end
    local reason, profit, pct = deal_rule.judge_outcomes(price, usual, vendor, days, NEAR_MARGIN, NEAR_PROFIT, market, id, price_key, true)
    if not reason then
        return
    end
    cheapest.deal_key, cheapest.deal_scope, cheapest.deal_class = key, round_scope_id, class
    cheapest.deal_reason, cheapest.deal_profit, cheapest.deal_percent = reason, profit, pct
    cheapest.deal_history, cheapest.deal_vendor, cheapest.deal_days, cheapest.deal_source = usual, vendor, days, source
    cheapest.deal_market = market
    cheapest.deal_listings, cheapest.deal_listings_at = listing_rows(records), time()
    local tally = near_tally()
    tally.near_count = tally.near_count + 1
    deal_seen(cheapest, false, nil, true, was, seen_units[key])
end

-- after a round: a deal whose item is gone from the list, or whose lowest price went up, sold.
-- If an item IS seen at a higher price, always mark it gone; when missing from a narrow round,
-- only mark deals from that scope (or all deals when watching Everything Common+) gone so narrowing
-- to Trade Goods does not falsely mark earlier Armor deals gone.
local function mark_gone(seen, round_scope_id)
    local was_gone = checked and checked.deal_gone
    for _, deal in ipairs(deals) do
        local price = seen[deal.deal_key]
        if price then
            if price > ceil(deal.unit_buyout_price) then
                set_gone(deal)
            end
        elseif not deal.deal_scope or scope_covers(round_scope_id, deal.deal_scope, deal.deal_class, deal.quality) then
            set_gone(deal)
        end
    end
    -- the rounds go on while a trade good is selected: when it sold meanwhile, the buy bar says so
    -- at once instead of offering it
    if checked and checked.deal_gone and not was_gone and not buy_bar.busy() and not tp.bid_in_progress() then
        show_deal(checked)
    end
end

-- the day the items in known were judged on. The usual prices take
-- in the day that ended at midnight, so on a new day everything is judged again.
function M.forget_on_new_day(day)
    if day ~= judged_day then
        judged_day = day
        tp.wipe(known)
    end
end

-- Trade Prince: the same when the prices of the moment rest on something else (price.state): our
-- data loaded, renewed, or past counting as today's.
-- Items judged against the old prices were judged against prices no longer used.
local judged_sources
function M.forget_on_new_sources(state)
    if state ~= judged_sources then
        judged_sources = state
        tp.wipe(known)
        tp.wipe(markets)
    end
end

-- Trade Prince (2026-11-26): rounds started this session, the one under way too, stopped ones too: the
-- number the status line and its mouse over give a round (a round the owner's evening stopped again and again
-- would otherwise have kept one number)
rounds_started = 0

-- a round ended: how (this_round.ending), kept in the round log, and it becomes last_round
local function end_round(ending, scope_id)
    local run = this_round
    run.phase, run.ending, run.seconds = nil, ending, GetTime() - run.started
    round_facts(run, scope_id) -- (deal_log.lua)
    this_round, last_round = last_round, run
end

function start_round()
    -- Trade Prince: with nothing ticked under Look in, or no quality, there is nothing to ask for: the next
    -- try is a pause later, and the status line says what is missing (status)
    local queries, round_scope_id = scope_queries()
    counted(queries)
    if #queries == 0 then
        next_round_at = GetTime() + ROUND_PAUSE
        return
    end
    active = true
    next_round_at = nil
    local t0 = GetTime()
    local serial = deal_round_started() -- Trade Prince: for the deal log (deal_round)
    -- one table for every round: a new one per round was 7000+ entries of garbage each time
    tp.wipe(seen_items)
    tp.wipe(seen_units)
    local seen = seen_items
    forget_on_new_day(history.today())
    forget_on_new_sources(prices.state()) -- Trade Prince
    -- Trade Prince (2026-11-26): the round as the status line, its mouse over and the round log say it
    rounds_started = rounds_started + 1
    local run = this_round
    for name, value in pairs(new_round()) do
        run[name] = value
    end
    run.number, run.phase, run.queries, run.at, run.started, run.ending = rounds_started, 'list', #queries, time(), t0, nil
    local list_began, requests_before
    local got_list
    local round_count = 0
    local started = scan.start{
        type = 'list',
        priority = scan.PRIORITY_WATCH,
        quiet = true,
        -- common quality and up; 0.9 build 4: narrowable by
        -- category, minimum quality, or Search Favorite.
        queries = queries,
        on_start_query = function(index)
            run.query, run.phase = index, 'list'
            list_began, requests_before = GetTime(), scan.request_count()
        end,
        on_item_list = function(results, query)
            got_list = true
            round_count = round_count + #results
            last_count = round_count
            -- (what the list took: its requests, one for each 500 items or so, and its seconds)
            run.items = round_count
            run.list_seconds = run.list_seconds + GetTime() - (list_began or t0)
            run.list_requests = run.list_requests + scan.request_count() - (requests_before or scan.request_count())
            check_list(results, seen, query and query.validator, round_scope_id, query and query.watch_class)
        end,
        on_complete = function(result)
            active = false
            -- only a round that got the whole item list says
            -- what is gone. A round the auction house did not answer has seen nothing, and marked
            -- every deal gone; they stayed gone, since an item is opened again only when its price
            -- changes. A list that arrived in part did the same to the deals past its end.
            local whole = got_list and not (result and (result.no_list or result.partial_list))
            if got_list then
                round = round + 1
                history_days_known = true
                last_seconds = GetTime() - t0
            end
            if whole then
                mark_gone(seen, round_scope_id)
                -- Trade Prince: what became of every deal found, and where its item's market stands
                deal_round(seen, seen_units, round_scope_id, serial)
            end
            if got_list then
                end_round((not whole or result and result.throttled) and 'partial' or run.left > 0 and 'budget' or 'done', round_scope_id)
            else
                run.phase = nil
            end
            next_round_at = GetTime() + ROUND_PAUSE
            deals_changed = true
        end,
        on_abort = function()
            active = false
            -- (kept when its item list came: what it had read and opened before it stopped is a fact too)
            if got_list and run == this_round then
                end_round('stopped', round_scope_id)
            else
                run.phase = nil
            end
            next_round_at = running and GetTime() + ROUND_PAUSE or nil
        end,
    }
    -- (refused while a search of the player's runs: no round was started)
    if not started then
        rounds_started = rounds_started - 1
    end
end

function M.start()
    running = true
    next_round_at = GetTime()
    update_controls()
end

function M.stop()
    running = false
    next_round_at = nil
    if active then
        scan.abort()
    end
    active = false
    update_controls()
end

-- every item is judged again, by the next round, and the deals listed at once
function judge_again()
    tp.wipe(known)
    tp.wipe(markets)
    update_deals()
end

-- the settings of the Deals rule changed: its version moves forward (what the Search tab counted by it is
-- counted again; core/deal_rule.lua), and every item is judged again
function M.settings_changed()
    deal_rule.changed()
    judge_again()
end

-- Trade Prince: the "Only what sells" box (the sale guard in core/price.lua, reference)
function M.set_sells_only(on)
    tp.account_data.sniper_sells_only = on and true or false
    settings_changed()
end

-- Trade Prince: the hide box. Every item is judged again, so clearing it finds the endings in the next
-- round and ticking it hides the ones already listed at once. (The tab's own: the Deals rule does not
-- leave endings out.)
function M.set_hide_endings(hide)
    tp.account_data.sniper_hide_endings = hide and true or false
    judge_again()
end

-- The Show dropdown (the owner, 2026-11-23, when the design's Deals tab came without it: "we lost the
-- dropdown where we could select what tag to filter on ... as well as the reason like disenchant,
-- vendor, and resell, etc. please add this back"): which deals the list shows, by how they pay
-- (SHOW_WAYS) and by their tag (SHOW_TAGS). What is hidden is saved (core/deal_rule.lua, hidden: the
-- ways count in the Deals rule too), so a way or tag added later shows. Everything shows until it is
-- unticked.
-- (Arbitrage, a deal carried to the other kind of house, was Blackwater until 0.10.1: core/deal_rule.lua, show_key)
SHOW_WAYS = {'resell', 'vendor', 'disenchant', 'arbitrage'}
SHOW_TAGS = {'buy', 'slow', 'skip', 'none'}
function M.showing(group, key)
    return not deal_rule.hidden()[group][key]
end

-- The deals already listed, judged again by the ways that count now: one that paid best by a way just
-- unticked is shown by its next best (a Blackwater deal that also pays when resold here becomes
-- Resell), with only the units that are still a deal; one that pays by no way left is not shown
-- (shown_deals). The rounds then judge every item again (settings_changed).
local function rejudge_deals()
    for _, deal in ipairs(deals) do
        -- Trade Prince: the units still a deal by the ticked ways first, then the deal by their lot
        -- (set_lot): judged by the lot of the way just unticked, it was dropped where it paid by another.
        -- Since 2026-11-25 from a copy of its units (show_ways): ticking the way back brings them back.
        show_ways(deal)
    end
    settings_changed()
end

function M.set_showing(group, key, on)
    deal_rule.hidden()[group][key] = not on or nil
    if group == 'ways' then
        rejudge_deals()
    else
        update_deals()
    end
end
function M.show_everything()
    local h = deal_rule.hidden()
    h.ways, h.tags = {}, {}
    rejudge_deals()
end
-- whether some deals are hidden by it
function M.filtering()
    local h = deal_rule.hidden()
    return next(h.ways) ~= nil or next(h.tags) ~= nil
end

-- Trade Prince: the purchase log. Every purchase made from the Sniper is kept with what the Sniper
-- said about it at that moment: the tag, the price it said to resell at, and the profit it
-- expected. What happened next (did it sell, for how much, how soon) is in the ledger, read from
-- the mailbox (core/ledger.lua); the Results tab and tools/results.lua put the two side by
-- side, so the rules can be judged by results.
--
-- One line of text per purchase. Kept per realm and faction, newest last, at most LOG_MAX lines. A
-- few dozen bytes each, written only when something is bought.
LOG_MAX = 1000
-- Trade Prince: what a deal's price was measured against: 'vendor', 'market' (judge's reasons), else
-- where its usual price came from ('data', 'scan', 'sale'; 'tsm' and 'goldwright' before 2026-11-25;
-- core/price.lua). The purchase
-- log keeps it as why; the Why column says it in a word (basis_word).
-- (the reasons that are a way of their own; 'usual' and 'market' are a resale on this house)
local OWN_WAYS = {vendor = true, disenchant = true, blackwater = true}
function M.measured_by(record)
    local reason = record.deal_reason
    return (OWN_WAYS[reason] or reason == 'market') and reason or record.deal_source
end

-- Trade Prince (step 2): the outcome of a deal, by the house it sells at ('resell' the normal house's, 'blackwater'
-- Blackwater's: the deal log keeps it)
function M.outcome_of(record)
    local reason = record.deal_reason
    return OWN_WAYS[reason] and reason or 'resell'
end
-- the same as Show and the Type column name it where the player stands (0.10.1): Resell, Vendor, Disenchant or
-- Arbitrage (core/deal_rule.lua, show_key)
function M.shown_way(record)
    return deal_rule.show_key(outcome_of(record))
end

-- Trade Prince (step 2): every way a deal pays, for the panel, best first (outcomes.better):
-- {{kind = 'resell' | 'vendor' | 'disenchant', amount = the profit, short, de}}. Resell as the tag
-- has it (resale_of); vendor and disenchant as the other views have them (outcomes.ways).
function M.deal_outcomes(record)
    local price = ceil(record.unit_buyout_price or 0)
    local list = outcomes.ways(record.item_id or 0, record.price_key or record.item_key, 1, false)
    for _, way in ipairs(list) do
        way.amount = way.amount - price
    end
    local _, _, net = resale_of(record)
    if net then
        tinsert(list, {kind = 'resell', amount = net - price})
    end
    sort(list, outcomes.better)
    return list
end

-- the doubts of a deal as one word for the logs: "recent+flood", nil when there is none
local function doubt_kinds(trust)
    if not trust or #trust.doubts == 0 then
        return
    end
    local kinds = {}
    for _, line in ipairs(trust.doubts) do
        tinsert(kinds, line.kind)
    end
    return table.concat(kinds, '+')
end

-- what was known of a deal at the moment it was bought, as the fields of a line of the purchase log
-- (core/results.lua has the line's format and reads it back); the deal log (deal_log.lua) adds its own.
-- paid: what the purchase cost in all, where the buy bar says (0.6.2: a trade good's lot is bought
-- across the prices of its units, and price, the deal's own, is only the cheapest of them)
function M.log_fields(record, quantity, now, unconfirmed, paid)
    local verdict, profit, basis, resale, reason = deal_verdict(record)
    local id = record.item_id
    local price = ceil(record.unit_buyout_price or 0)
    local key = record.price_key or record.item_key
    local now_here = market.item(key, id) or empty -- our data: this house now
    local usual_here = (market.usual(key, id)) -- and its usual price here
    local sales = id and market.sales(id, key) or empty -- our data: its key's sales (an ending's own since 2026-11-30)
    -- and what the player's own Full scans have seen of them (core/scan_sales.lua), kept beside ours so the two
    -- can be held against each other before a version without our data goes out (tools/calibrate)
    local seen = id and scan_sales.sales(id, key) or empty
    -- and TSM's own figures (2026-12-02, decision 23), beside both, so its scale (core/tsm.lua, rule_share and
    -- SOLD_SCALE) can be fit again on what the deals did
    local by_tsm = id and tsm.sales(id, key) or empty
    -- (2026-12-01) on how many of the days the player scanned it was listed: the doubts swing and seldom, for the calibration
    local seen_days, scan_days = history.own_seen(key)
    -- Trade Prince (2026-11-24): what the gate and the tag went by, as numbers (core/results.lua, LOG_EXTRAS)
    local item = id and info.item(id) or empty
    local trust = deal_trust(record)
    local gate_margin, gate_min = deal_rule.settings()
    local whole = function(n) return n and floor(n + .5) or nil end
    local at_price, listed = 0, 0
    for _, row in ipairs(record.deal_listings or empty) do
        local units = row.units - row.own
        listed = listed + units
        if row.price == price then
            at_price = at_price + units
        end
    end
    -- what sells a day, and whether that is this house's figure or the region's (core/price.lua)
    local sold_est, sold_by
    if id then
        sold_est, sold_by = prices.sales_estimate(key, id)
    end
    -- a Blackwater deal is judged by its figures there (blackwater_verdict)
    local there = record.deal_reason == 'blackwater' and id and market.blackwater(id) or empty
    return {
        time = now or time(), item_id = id or 0, quantity = quantity or 1, price = price,
        verdict = verdict, resale = resale, basis = basis, profit = profit,
        why = measured_by(record),
        percent = record.deal_percent,
        sale = sales.paid, rate = sales.rate, daily = sales.sold,
        name = record.name,
        unconfirmed = unconfirmed and 1 or nil,
        reason = reason ~= 'unsold' and reason or nil,
        at_price = listed > 0 and at_price or nil, listed = listed > 0 and listed or nil,
        next = next_listing(record),
        realm_low = now_here.lowest, realm_recent = now_here.market,
        past_low = past_low(record),
        gw_typical = usual_here, gw_units = now_here.units,
        gw_sold = sales.sold, gw_proven = sales.proven, sold_est = sold_est, sold_by = sold_by,
        key = record.deal_key, kind = outcome_of(record), scope = record.deal_scope,
        usual = whole(record.deal_history), days = record.deal_days, market = whole(record.deal_market),
        vendor = (record.deal_vendor or 0) > 0 and record.deal_vendor or nil,
        mv = usual_here, auctions = now_here.listings,
        trend = key and id and prices.trend(key, id) or nil, usual_listed = usually_listed(record),
        own_share = id and (own_sales.sell_through(id)) or nil,
        tsm_age = market.snapshot() and whole(market.age()) or nil,
        quality = record.quality or item.quality, level = item.level, stack = record.commodity and 1 or nil,
        deposit = whole(deposits.per_unit(key, 'faction')),
        score = trust and trust.score or nil, sells = trust and trust.sells or nil, doubts = doubt_kinds(trust),
        gate_margin = gate_margin, gate_min = gate_min,
        lot = (record.deal_lot or 1) > 1 and record.deal_lot or nil,
        bw_rate = there.rate, bw_sold = there.sold, bw_units = there.units,
        events = sales.events, bw_events = there.events, bw_paid = there.paid and whole(there.paid) or nil,
        sellers = record.seller_count,
        paid = paid,
        scan_rate = seen.rate, scan_sold = seen.sold, scan_events = whole(seen.events), scan_paid = whole(seen.paid),
        tsm_rate = by_tsm.tsm_rate, tsm_sold = by_tsm.tsm_sold, tsm_paid = whole(by_tsm.paid),
        swing = (history.own_swing(key)),
        seen_days = seen_days, scan_days = scan_days,
        -- (0.11, decision 40) where it was bought and by which of your characters: the lot's plan and holder (core/held.lua)
        house = posts.house_word(), who = tp.player_name(),
    }
end

-- the same as a line of the purchase log
function M.log_line(record, quantity, now, unconfirmed, paid)
    return results.log_line(log_fields(record, quantity, now, unconfirmed, paid))
end

-- unconfirmed: the auction house had not answered in time. The purchase may still go through, and
-- its line is kept so the tag is known if it did (core/results.lua, match). paid: what it cost in all.
function M.log_purchase(record, quantity, unconfirmed, paid)
    if not record or (quantity or 0) <= 0 then
        return
    end
    local data = tp.faction_data
    data.sniper_log = data.sniper_log or {}
    results.append(data.sniper_log, log_line(record, quantity, nil, unconfirmed, paid), LOG_MAX)
    deal_bought_some(record, quantity) -- the deal log: the player took part in this listing's end
    deals_changed = true -- the figures follow (Bought today), at the table's next update
end

-- A row bought with another tab's Buy (the Search tab's; gui/sheet.lua, bought), as the sheet judged it: a deal by the
-- Deals rule (why it is one: deal_reason, Show's ways as on this tab) goes in the purchase log as a deal bought here does,
-- its plan with it (core/held.lua); any other row stays yours. Until 2026-12-07 only this tab's Buy wrote the log. Seen
-- 2026-12-07 in the owner's saved file: 14 Recipe: Heavy Crocolisk Stew, a deal found at Blackwater for the Normal AH,
-- bought on the Search tab seconds after its search there (a right-click on its row does that search), and 2 of a cloak
-- the Deals tab had at the Normal AH, searched by name, had no line, and Post all on the character they were mailed to
-- called them Yours: "I believe they are all arbitrage so the tag got lost somewhere?" (the owner, 2026-12-07).
function M.bought_elsewhere(subject, quantity, paid, unconfirmed)
    if subject and subject.deal_reason and not subject.panel_own then
        -- (its key as this tab keeps a deal's, the item and its ending's number: the deal log's watch)
        log_purchase(setmetatable({deal_key = subject.deal_key or subject.item_key}, {__index = subject}), quantity, unconfirmed, paid)
    end
end

-- Trade Prince (0.6.2, the Deals tab's Bought today figure): what the purchase log says was bought today
-- on this realm and faction (results.bought_since: the units, what they cost and the Good ones among
-- them, the purchases the auction house did not confirm left out). Midnight is worked out once a day.
local today, midnight
function M.bought_today()
    local day = history.today()
    if day ~= today then
        local t = date('*t')
        t.hour, t.min, t.sec = 0, 0, 0
        today, midnight = day, time(t)
    end
    return results.bought_since(midnight)
end

function M.clear_deals()
    tp.wipe(deals)
    update_deals()
end

-- Clear, the button (0.12.1; a player on CurseForge, 2026-12-07: "after scanning with deals for a while a button to clear
-- the list would be nice"): the table emptied but for the deal picked, which the sheet and the buy bar hold, and every
-- item judged again, so the next round lists anew whatever is still a deal (an item judged at its price is not opened
-- again otherwise: known). clearable: whether there is anything to clear.
function M.clear_list()
    for i = #deals, 1, -1 do
        if deals[i] ~= checked then
            tremove(deals, i)
        end
    end
    judge_again()
end
function M.clearable()
    return #deals > (checked and tp.key(deals, checked) and 1 or 0)
end

-- an item is ignored by its price key, which for gear is its name
-- with the ending. It was the auction house's version key, and one name can sit under several
-- versions with the same stats, so the other versions of an ignored staff kept showing. Entries
-- saved before (version keys) still count.
function M.ignore(record)
    if not record then return end
    local price_key = record.price_key or record.deal_key
    tp.account_data.sniper_ignored[price_key] = record.name
    for i = #deals, 1, -1 do
        if deals[i].deal_key == record.deal_key or (deals[i].price_key or deals[i].deal_key) == price_key then
            tremove(deals, i)
        end
    end
    update_deals()
end

function M.unignore_all()
    tp.wipe(tp.account_data.sniper_ignored)
    tp.wipe(known)
    update_deals()
end

function M.ignored_count()
    return tp.size(tp.account_data.sniper_ignored)
end

-- the margin filter (the Deals tab's Min margin, which is the rule's too: deal_rule.settings): the least
-- share at the price each deal names, nil when off
function M.margin_floor()
    local pct = deal_rule.settings()
    return type(pct) == 'number' and pct > 0 and pct / 100 or nil
end

-- The deals shown: those that pass the current settings, gone ones too (a 1c find from a looser
-- setting no longer clutters the list once the profit is set back to 5s). Second value: how many of
-- those still to buy Show hides, and by what (hidden_by_show).
-- Trade Prince (2026-11-26): the owner's Deals now read "2 / 0 Good · 0 Maybe" after nine minutes, while
-- the rounds had found 95: Show hid the 93 that pay only at Blackwater, and only the "of the ..." gear
-- was counted as hidden. Now every deal Show keeps out is counted, where it is kept out:
--   ways      it pays only by ways unticked in Show (the rounds keep it by every way: show_ways)
--   tags      its tag is unticked
--   endings   "of the ..." gear, unticked
-- (the margin filter is not Show's: what it leaves out is not counted)
M.hidden_by_show = {ways = 0, tags = 0, endings = 0}
-- Why a deal is kept out of the table: 'endings', 'ways' or 'tags' (Show's, as above), 'rule' (it pays by no way now) or
-- 'margin' (under Min margin); nil when the table shows it. The settings come from the caller, read once a pass
-- (shown_deals); shows asks it of one deal. The one test for the table and for the sound of a find (alert), which until
-- 0.12.1 asked only the ways and the margin, so a Skip, hidden by default, played the sound with nothing new in the
-- table (a player on CurseForge, 2026-12-05: "it gives u sound as if something was found, but nothing is").
function M.kept_out(deal, least_margin, hide_endings, tags, ways_off)
    -- Trade Prince: deals found before the hide box was ticked are kept, not shown
    if hide_endings and deal.deal_ending then
        return 'endings'
    end
    -- (a way unticked in Show does not count: judge_record leaves it out, way_off)
    if not deal_rule.judge_record(deal) then
        -- (and one that pays by none, unticked or not, is no deal by the rule now: not Show's)
        return ways_off and deal_rule.judge_record(deal, nil, nil, true) and 'ways' or 'rule'
    end
    if next(tags) ~= nil and tags[deal_verdict(deal) or 'none'] then
        return 'tags'
    end
    if least_margin and margin_of(deal) < least_margin then
        return 'margin'
    end
end
function M.shows(deal)
    return not kept_out(deal, margin_floor(), hiding_endings(), deal_rule.hidden().tags, any_way_off())
end
function M.shown_deals()
    rows_changed() -- (every deal's verdict is worked out again for the table's columns: kept_verdict)
    local shown, hidden = {}, hidden_by_show
    hidden.ways, hidden.tags, hidden.endings = 0, 0, 0
    local least_margin = margin_floor()
    local hide_endings = hiding_endings()
    local tags = deal_rule.hidden().tags -- the Show dropdown's tags
    local ways_off = any_way_off()
    for _, deal in ipairs(deals) do
        local why = kept_out(deal, least_margin, hide_endings, tags, ways_off)
        if not why then
            tinsert(shown, deal)
        elseif hidden[why] and not deal.deal_gone then -- (one gone is not counted as hidden)
            hidden[why] = hidden[why] + 1
        end
    end
    return shown, hidden
end

-- Rows moved under the cursor while a tester tried to pick one (0.4.1), so upstream's table waited
-- while the mouse was over its rows, and while a deal is selected it and the rows above it keep
-- their places (pin_rows), so new deals could show while the mouse rests on the row just clicked
--.
-- Trade Prince: while the mouse is on the rows, every row keeps its place and new deals go in below them;
-- when it leaves, the table sorts as usual again. The table no longer waits for the mouse at all.
-- With nothing selected it waited for as long as the mouse rested anywhere on the list, an empty
-- list too, or stayed there while the game was in the background: the deals of round after round
-- then showed up together, "found 4 min ago" (seen by the owner, 2026-11-18).
local hovering, hover_since = false, nil
local paused_since -- Trade Prince: GetTime since the rounds wait for a selected gear deal (holding)

-- the mouse is on the rows or the space under them; not on the header, whose clicks sort the table,
-- and not on the buy bar under the table
local function on_rows()
    if not frame.listing.list:IsMouseOver() then
        return false
    end
    for _, cell in pairs(listing.headCells or empty) do
        if cell:IsMouseOver() then
            return false
        end
    end
    return true
end

function follow_mouse()
    local over = on_rows()
    if over == hovering then
        return
    end
    hovering, hover_since = over, over and time() or nil
    repin()
    if not over then
        deals_changed = true -- sorted as usual again
    end
end

-- since when (time) the rows have kept their places for the mouse; nil when they do not
function M.held_since()
    return hover_since
end

-- Trade Prince (2026-11-25): the Deals tab is shown and the player is in the middle of nothing on it:
-- no deal selected, nothing being bought or read for buying. Only then may the Sell tab open by itself
-- on a purchase that reached the bags (tabs/sell/core.lua, open_waiting_purchase).
function M.idle()
    return frame:IsShown() and not checked and not refreshing and not buy_bar.busy() and not tp.bid_in_progress()
end

-- every frame while the tab is shown
function M.update()
    -- Trade Prince: since when the rounds have waited for a selected gear deal (status)
    if holding() then
        paused_since = paused_since or GetTime()
    else
        paused_since = nil
    end
    -- the Sniper owns the request limit while its tab is open: a search still running elsewhere stops
    if running and (buy_bar.busy() or tp.bid_in_progress() or refreshing or holding()) then
        -- a purchase talks to the auction house too: the round stops, and the next one waits until
        -- the purchase is done; a selected gear deal holds them too (holding, above)
        if active then
            scan.abort()
        end
        next_round_at = GetTime() + ROUND_PAUSE
    elseif running and not active and next_round_at and GetTime() >= next_round_at then
        if scan.is_full_scan() then
            -- a round would stop the Full scan; the next try is a pause later
            next_round_at = GetTime() + ROUND_PAUSE
        else
            start_round()
        end
    end
    if GetTime() >= (next_controls or 0) then
        next_controls = GetTime() + .2
        update_controls()
    end
    follow_mouse() -- Trade Prince
    update_selection()
    -- deals found during a round show up at once, at most twice a second, and never move the row
    -- under the mouse (Trade Prince: follow_mouse)
    if deals_changed and GetTime() >= (next_deals or 0) then
        next_deals = GetTime() + .5
        deals_changed = false
        update_deals()
        if hovering then
            repin() -- Trade Prince: the rows just added keep their places too
        end
    end
    -- "found 20s ago" keeps counting
    if GetTime() >= (next_refresh or 0) then
        next_refresh = GetTime() + 1
        listing:UpdateRows()
        sheet.update_details_age() -- Trade Prince: "read 12s ago" on the sheet
    end
end

function tp.event.CLOSE()
    running = false
    active = false
    next_round_at = nil
    -- review, finding 5: markets read are for this visit only
    tp.wipe(markets)
end

function tab.OPEN()
    frame:Show()
    if running and not active then
        next_round_at = GetTime()
    end
    update_deals()
    update_controls()
end

function tab.CLOSE()
    -- held: the rounds carry on when the tab is open again
    if active or refreshing then
        scan.abort()
    end
    refreshing = nil
    active = false
    next_round_at = nil
    listing:SetSelectedRecord()
    frame:Hide()
end

-- The status next to Start / Stop: the state in a word and what it means for the player, or what the
-- round does. Since 0.6.2 the items a round read, how long it took and what it found, and how long the
-- rounds have waited for a selected gear deal (held: that many seconds; nil otherwise), are said apart:
-- in the This round figure until 2026-11-26, on the line's mouse over since (frame.lua, round_text). It
-- said "round 3, 7200 items in 14.1s · new deals appear at the top", and with the gear deal's wait in it
-- ran to three lines at the smallest window. Since 2026-11-26 (the critique's issue 6) it keeps to one,
-- its longest beside the deal rule's few words (the page test's "fits"): what is looked in is said by
-- Look in under it, not here, where several categories ran long.
function M.status()
    if not running then
        if round == 0 then
            return 'Not started', 'press Start to look for deals'
        end
        -- (as Not started says it: the button's name after "press"; "Resume to look" read as half a sentence)
        return 'Paused', 'press Resume to look for new deals'
    end
    if scope_query_count() == 0 then
        return 'Waiting', #watched_qualities() == 0 and 'tick a quality under Quality' or 'tick something under Look in'
    end
    if buy_bar.busy() or tp.bid_in_progress() then
        -- (the rounds wait: said as Waiting, as the other waits are; "Scanning · waits while you buy" said both)
        return 'Waiting', 'while you buy'
    elseif refreshing then
        return 'Scanning', 'checking the selected deal...'
    elseif holding() then
        -- Trade Prince: said plainly, and for how long. "Holding while this item is selected" read as if
        -- the rounds went on behind it (the owner, 2026-11-18); they do not: nothing new is found
        -- until the deal is let go. (With nothing selected, or a trade good, the rounds go on.) Held since
        -- 2026-11-26 (the second critique's issue 9): "Paused" stood beside the Pause button, which still
        -- pauses them, and read as if it had been pressed.
        return 'Held', 'while this gear deal is selected; click it again to go on', floor(GetTime() - (paused_since or GetTime()))
    end
    -- Trade Prince (2026-11-26, the owner: "the text doesn't show how many deals are being scanned, what
    -- round we are on"): the round under way, counted from 1, and what it does, in numbers. It said
    -- "first round, reading the item list..." for as long as a first round ran, and a first round that
    -- was stopped and began again said it for nine minutes.
    local run = this_round
    if active and run.phase == 'list' then
        if run.queries > 1 then
            return 'Scanning', format('round %d: reading item list %d of %d...', run.number, run.query, run.queries)
        end
        return 'Scanning', format('round %d: reading the item list...', run.number)
    elseif active and run.phase == 'judge' then
        return 'Scanning', format('round %d: judging %s', run.number, tp.count_text(run.judging, 'item'))
    elseif active and run.phase == 'open' then
        return 'Scanning', format('round %d: checking %d of %d, best first · %d found', run.number, run.opened, run.possible, run.found)
    elseif scan.is_full_scan() then
        -- (a round would stop it: update)
        return 'Waiting', 'until the Full scan is done'
    elseif running and not active and scan.is_scanning() then
        -- (0.11.1) a read of the player's runs, which a round gives way to (scan.start's priority): which, when it says
        return 'Waiting', 'until ' .. (scan.holder() or 'another read of the auction house') .. ' is done'
    end
    -- between two rounds (ROUND_PAUSE), or as Start is pressed
    return 'Scanning', format('round %d in %ds', rounds_started + 1, max(0, ceil((next_round_at or GetTime()) - GetTime())))
end

-- "12s", "3m": how long, short
function M.short_seconds(seconds)
    return seconds < 60 and (seconds .. 's') or (floor(seconds / 60) .. 'm')
end

-- how many rounds have run this session (Start becomes Resume once one has)
function M.round_count()
    return round
end

-- buying

refreshing = nil -- the gear deal being read again before it can be bought

-- gear deals could not be bought from the Sniper (the button did nothing), while gear
-- from the Search tab and trade goods from the Sniper could. Likely cause: the rounds search other
-- items between finding a deal and the click, and the auction house takes a purchase of an auction
-- from the latest search of its item. So a selected gear deal is read again first (one request),
-- the rounds hold while a gear deal is selected (holding, at the top), and the purchase itself stays
-- on the player's click.

local show_item_bar, show_commodity_bar

-- what a deal takes over from another auction of its item found at the shown price or lower
PRICE_FIELDS = {'auction_id', 'auction_count', 'buyout_price', 'unit_buyout_price', 'bid_price', 'unit_bid_price',
    'blizzard_bid', 'unit_blizzard_bid', 'start_price', 'high_bid', 'min_increment', 'raw_min_bid', 'raw_bid', 'raw_buyout',
    'high_bidder', 'owner', 'seller_count', 'duration', 'item_search_key'}

-- Trade Prince: buying every auction at a deal's price. The Sniper kept one auction per deal, so after
-- a purchase the deal was greyed out while more sat at the same price, until a later round found
-- the next (the owner, 2026-11-18). The others at that price are now kept with the deal as they
-- were read (deal_queue), and after each purchase the next is offered at once. One click still
-- buys one auction, by its own ID and at its own buyout, which is what the button shows: the game
-- takes one purchase per click, and nothing here buys without one.

-- a deal takes on another auction of its item, prices included
local function take_auction(record, auction)
    for _, field in ipairs(PRICE_FIELDS) do
        record[field] = auction[field]
    end
    info.signatures(record)
end

-- the auctions in list at first's price, first itself left out
function M.same_price_queue(list, first)
    local price, queue = ceil(first.unit_buyout_price), {}
    for _, auction in ipairs(list) do
        if auction.auction_id ~= first.auction_id and not auction.own and (auction.buyout_price or 0) > 0 and ceil(auction.unit_buyout_price) == price then
            tinsert(queue, auction)
        end
    end
    return queue
end

-- How many are for sale at a deal's price: the auctions its own row stands for and those waiting
-- behind it. (The bar said "1 for sale, the last one" for a row of two identical auctions.)
function M.units_at_price(record)
    local n = record.auction_count or 1
    for _, auction in ipairs(record.deal_queue or empty) do
        n = n + (auction.auction_count or 1)
    end
    return n
end

-- Trade Prince (2026-11-27, the owner, of a Formula with 3 at 46s showing "+62s 36c" where a potion beside it showed
-- "+22s 25c ×3": "Shouldn't this show profit x3 since there are 3 available at this price?"): how many a deal offers
-- at its price. A trade good: its lot, which the buy bar starts at (deal_rule.set_lot). Gear and other items sold an
-- auction at a time: the auctions at its price (units_at_price), up to what sells in two days as a lot is
-- (deal_rule.lot_most); each is a click and a posting of its own, so Min profit stays each one's (judge_record)
-- and this only says how many there are. For the Profit column, the side panel and the figures (frame.lua).
function M.deal_units(record)
    if record.deal_lot or record.commodity then
        return record.deal_lot or 1
    end
    local n = units_at_price(record)
    return n > 1 and min(n, deal_rule.lot_most(record.price_key or record.item_key, record.item_id)) or 1
end
-- what a deal's units bring together, when one at its price brings each (a trade good's dearer units bring less:
-- deal_rule.lot_profit)
function M.deal_total(record, each)
    if record.deal_lot or record.commodity then
        return deal_rule.lot_profit(record, each)
    end
    return each * deal_units(record)
end

-- After a purchase: move the deal on to the next auction at its price. Returns whether there was one.
function M.next_at_price(record)
    local auction = record.deal_queue and tremove(record.deal_queue, 1)
    if not auction then
        return false
    end
    take_auction(record, auction)
    -- the panel: one fewer at this price
    local price = ceil(record.unit_buyout_price)
    for i, row in ipairs(record.deal_listings or empty) do
        if row.price == price and row.units > row.own then
            row.units = row.units - 1
            if row.units == 0 then
                tremove(record.deal_listings, i)
            end
            break
        end
    end
    known[record.deal_key] = nil -- the next round reads the item again
    deals_changed = true
    if checked == record then
        show_item_bar(record)
        sheet.update_details(record)
    end
    return true
end

-- Read a deal's item again when it is selected; the buy bar offers it once that answer is in.
-- Gear: the same auction, or another one at the shown price or lower. Trade goods: the units that
-- are still a deal, at today's counts (4 of 5 trade good buys failed with "Internal auction error"
-- on deals found minutes earlier, 0.4.1).
local function refresh_deal(record)
    local item_key = record.deal_item_key or record.item_search_key
    -- review, finding 6: gear only when nothing else was searched since (see scan.last_read_is)
    local fresh = record.deal_read_at and GetTime() - record.deal_read_at <= FRESH_SECONDS
        and (record.commodity or scan.last_read_is(item_key))
    if not item_key or fresh then
        if record.commodity then show_commodity_bar(record) else show_item_bar(record) end
        return
    end
    if active then
        scan.abort()
    end
    refreshing = record
    buy_bar.show_note(record.name, record.commodity and 'Checking what is left...' or 'Checking the auction...')
    local fresh = {}
    local read = {} -- Trade Prince: every listing, the player's own too, for the listings panel
    scan.start{
        type = 'list',
        quiet = true,
        no_view = true,
        queries = {{item_keys = {item_key}}},
        on_auction = function(auction)
            tinsert(read, auction)
            if not auction.own and auction.buyout_price > 0 then
                tinsert(fresh, auction)
            end
        end,
        on_complete = function(result)
            if refreshing ~= record then return end
            refreshing = nil
            -- Trade Prince: the panel shows what was just read (the other versions of a gear name keep
            -- the round's read: reading them here would come between this read and the purchase)
            record.deal_listings, record.deal_listings_at = listing_rows(read), time()
            if checked == record then
                sheet.update_details(record)
            end
            if record.commodity then
                local tiers = {}
                for _, tier in ipairs(fresh) do
                    tinsert(tiers, tier)
                end
                deal_rule.keep_deal_units(tiers, deal_rule.market_now(fresh))
                sort(tiers, function(a, b) return a.unit_buyout_price < b.unit_buyout_price end)
                if tiers[1] then
                    record.deal_tiers = tiers
                    deal_rule.set_lot(record, tiers)
                    if checked == record then
                        show_commodity_bar(record)
                    end
                    return
                end
            else
                -- the same auction, or another one at the shown price or lower (never more than shown)
                local found
                for _, auction in ipairs(fresh) do
                    if auction.auction_id == record.auction_id then
                        found = auction
                        break
                    elseif not found and ceil(auction.unit_buyout_price) <= ceil(record.unit_buyout_price) then
                        found = auction
                    end
                end
                if found then
                    -- the deal takes on the auction found, prices
                    -- included. Only its auction ID was taken, so when the one found was cheaper,
                    -- Buy sent the old, higher buyout with the new ID: more than that auction asks.
                    -- The button now shows and sends exactly what the auction found costs.
                    if found.auction_id ~= record.auction_id then
                        take_auction(record, found)
                        -- the profit and the percent shown belong to the new price
                        local reason, profit, pct = deal_rule.judge_record(record)
                        if reason then
                            record.deal_reason, record.deal_profit, record.deal_percent = reason, profit, pct
                        end
                        deals_changed = true
                        -- Trade Prince: the panel was filled above, at the old price; its marked row and
                        -- its tag line are about the price the button now shows
                        if checked == record then
                            sheet.update_details(record)
                        end
                    end
                    -- Trade Prince: the others at that price, as just read (next_at_price), and how many
                    -- identical auctions the one found stands for now
                    record.deal_queue = same_price_queue(fresh, found)
                    record.auction_count = found.auction_count
                    if checked == record then
                        show_item_bar(record)
                    end
                    return
                end
            end
            -- a timed-out or throttled read did not prove the deal sold; leave it clickable
            if not scan.saw_everything(result) then
                if checked == record then
                    buy_bar.show_note(record.name, 'The auction house did not answer in time. Click the row to try again.', tp.color.orange)
                end
                return
            end
            set_gone(record)
            if checked == record then
                buy_bar.show_note(record.name, 'Sold before you could buy it', tp.color.orange)
            end
        end,
        on_abort = function()
            if refreshing == record then
                refreshing = nil
            end
        end,
    }
end

local keep_bought_message

function show_deal(record)
    if record.deal_gone then
        buy_bar.show_note(record.name, record.deal_bought and 'Bought' or 'Gone: sold or relisted')
    else
        refresh_deal(record)
    end
end

function show_commodity_bar(record)
        local item_info = info.item(record.item_id)
        buy_bar.show_commodity{
            item_id = record.item_id,
            name = record.name,
            texture = record.texture,
            quality = record.quality,
            max_stack = item_info and item_info.max_stack or 1,
            -- the bar starts at the deal's units, not at 1 as on the Search tab (0.8.2.2): its lot, which Min
            -- profit counts (deal_rule.set_lot; up to a stack until 2026-11-26)
            whole_deal = record.deal_lot or true,
            tiers = function() return record.deal_gone and {} or record.deal_tiers or {record} end,
            on_success = function(n, paid)
                log_purchase(record, n, nil, paid) -- Trade Prince: what was bought, what it cost, and what the tag said
                -- the cheapest units went first; check the item again in the next round
                known[record.deal_key] = nil
                local left, rest = n, {}
                for _, tier in ipairs(record.deal_tiers or {}) do
                    local taken = min(left, tier.count)
                    left = left - taken
                    if taken < tier.count then
                        info.set_commodity_count(tier, tier.count - taken)
                        tinsert(rest, tier)
                    end
                end
                record.deal_tiers = rest
                deal_rule.set_lot(record, rest) -- Trade Prince: the lot of what is left
                -- (what is left is the rest of a deal the player started: its units count one by one, not by a lot
                -- that must make Min profit again: deal_rule.meets_minimum)
                record.deal_rest = true
                if not rest[1] or ceil(rest[1].unit_buyout_price) > ceil(record.unit_buyout_price) or not deal_rule.judge_record(record) then
                    -- the deal's own price is bought up, or what is left of it no longer pays: the rounds go on
                    record.deal_bought = true
                    set_gone(record)
                    if checked == record then
                        keep_bought_message = true
                        listing:SetSelectedRecord()
                    end
                end
                update_deals()
            end,
            on_refresh = function()
                known[record.deal_key] = nil
                set_gone(record)
                update_deals()
            end,
            -- Trade Prince: what the units bought are expected to make, said once they are (frame.lua)
            outlook = function(n, paid) return purchase_outlook(record, n, paid) end,
        }
end

function show_item_bar(record)
        buy_bar.show_item{
            record = record,
            name = record.name,
            texture = record.texture,
            quality = record.quality,
            own = false,
            busy = function()
                return record.deal_gone or record.deal_bought or tp.bid_in_progress() or refreshing ~= nil
            end,
            -- Trade Prince: how many are for sale at this price: this one and those waiting behind it
            at_price = function()
                return units_at_price(record)
            end,
            on_buy = function(on_bought)
                tp.place_bid(record.auction_id, record.buyout_price, function()
                    log_purchase(record, 1) -- Trade Prince: what was bought, and what the tag said
                    do (on_bought or pass)() end
                    -- Trade Prince: another at this price is offered at once; the deal stays. One row of
                    -- the auction house can be several identical auctions (auction_count, util/info.lua):
                    -- after buying one, the rest carry on under a new auction ID, so the item is read
                    -- again before the next click can buy, as the Search tab does (sync_bucket).
                    if (record.auction_count or 1) > 1 then
                        record.auction_count = record.auction_count - 1
                        reread_deal(record)
                        return
                    elseif next_at_price(record) then
                        return
                    end
                    -- the next one at this price has a new auction ID: the next round finds it
                    record.deal_bought = true
                    known[record.deal_key] = nil
                    set_gone(record)
                    update_deals()
                    -- bought: the rounds go on, without wiping the green "Bought ..." message
                    if checked == record then
                        keep_bought_message = true
                        listing:SetSelectedRecord()
                    end
                end, function(error)
                    -- Trade Prince: no answer in time is not a failed purchase (the message below
                    -- says so); what the tag said is kept for when it shows in the ledger
                    if error == 'timeout' then
                        log_purchase(record, 1, true)
                    elseif next_at_price(record) then
                        -- Trade Prince: that auction went to someone else; the next at this price may not have
                        buy_bar.show_message('That one was sold', 'The next one at this price is selected', tp.color.orange)
                        return
                    end
                    set_gone(record)
                    update_deals()
                    if error == 'timeout' then
                        buy_bar.show_message('No answer from the auction house yet', 'It may still go through: check your mail before buying again', tp.color.orange)
                    end
                end)
            end,
            on_bid = function()
                tp.place_bid(record.auction_id, record.bid_price, function()
                    known[record.deal_key] = nil
                    set_gone(record)
                    update_deals()
                end)
            end,
            outlook = function(n, paid) return purchase_outlook(record, n, paid) end,
        }
end

-- a click on the deal that is already selected lets it go, and the rounds go on
function M.click_deal(record)
    if record and record == checked then
        listing:SetSelectedRecord()
    end
end

-- the rounds go on while a deal is selected, so new deals and
-- sold ones change the table. The selected row and every row above it keep their places (row_pin:
-- 1, 2, ..., whatever the table is sorted by; a row above that sells dims where it is), and new
-- deals go in below it. When it is let go, the table sorts as usual again.
local function pin_rows(record)
    for _, deal in ipairs(deals) do
        deal.row_pin = nil
    end
    if not record then
        return
    end
    for i, row in ipairs(listing.rowInfo or empty) do
        local shown = row.children[1].record
        shown.row_pin = i
        if shown == record then
            return
        end
    end
end

-- Trade Prince: the rows that keep their places: all of them while the mouse is on the rows
-- (follow_mouse), else the selected one and those above it
function repin()
    if not hovering then
        pin_rows(checked)
        return
    end
    for _, deal in ipairs(deals) do
        deal.row_pin = nil
    end
    for i, row in ipairs(listing.rowInfo or empty) do
        row.children[1].record.row_pin = i
    end
end

function update_selection()
    local selection = listing:GetSelection()
    if selection and selection.record ~= checked then
        keep_bought_message = nil
        checked = selection.record
        repin() -- Trade Prince: was pin_rows(checked)
        show_deal(checked)
        sheet.show_details(checked, sheet_host) -- Trade Prince: the sheet, next to the table (gui/sheet.lua)
    elseif not selection and checked then
        checked = nil
        repin() -- Trade Prince: was pin_rows
        deals_changed = true
        if keep_bought_message then
            -- a purchase that let go of its deal: the sheet stays on it, saying what was bought (with "Sell it"),
            -- until another row is picked or its cross is clicked (0.10: the bar under the table kept the message)
            keep_bought_message = nil
            buy_bar.clear_keeping_message()
        else
            buy_bar.clear()
            sheet.hide_details(sheet_host)
        end
    end
end

-- Trade Prince: the listings panel (frame.lua). Selecting a deal shows, next to the table, everything
-- listed for that item right now and the days its usual price rests on, so a "20% of usual" can be
-- checked without leaving the Sniper: is the rest of the market really up there, and was the usual
-- price ever more than one seller's asking price? The game tells an addon what is listed, never
-- what sold, so this is evidence about asking prices only.

-- Trade Prince: Refresh on a deal (the panel's button): read its item again now, as selecting it does
-- when the last read is old. The buy bar follows, since what can be bought may have changed.
function M.reread_deal(record)
    if record.deal_gone or refreshing then
        return
    end
    record.deal_read_at = nil
    show_deal(record)
end

-- Trade Prince: what the one panel shows for a row that is not a Sniper deal: a row of the Search tab,
-- one of the player's own auctions, the item being posted, a row of Results
-- (gui/sheet.lua). A deal is its auction's record with what the Sniper found written on it
-- (check_item); this is the same for any other row: the row itself, seen through, with the same
-- facts and the same judging on top. So the panel reads one kind of record in every tab, and what
-- it learns to show of a deal it shows everywhere.
-- (Until 2026-11-24 it was a copy of the fields the panel read when this was written. The item on
-- top came later, read the name and icon, and showed on Deals only; the owner: "I don't see the
-- selected item on top in the sidebar of the search panel". A vendor deal's profit was missing the
-- same way.)
-- own: the row is the player's auction. A row without a name, icon or quality of its own (the Sell
-- tab's, Results': sheet.item_row) gets them from the game.
function M.panel_subject(record, own)
    local key = record.price_key or record.item_key
    local usual, vendor, days, source = deal_rule.item_facts(key, record.item_id)
    local subject = setmetatable({
        item_search_key = record.item_search_key or record.browse_key,
        deal_history = usual, deal_vendor = vendor, deal_days = days, deal_source = source,
        deal_usual = usual and (days or 0) >= deal_rule.MIN_DAYS and max(usual, vendor or 0) or nil,
        panel_own = (own or record.own) and true or nil,
    }, {__index = record})
    judge_subject(subject)
    if record.item_id and not (record.name and record.texture and record.quality) then
        local known = info.item(record.item_id) or empty
        subject.name, subject.link = record.name or known.name, record.link or known.link
        subject.texture, subject.quality = record.texture or known.texture, record.quality or known.quality
    end
    return subject
end

-- A subject judged as the Deals table judges a deal (core/deal_rule.lua, judge_listed: under vendor price a Good
-- (vendor), today's market and a trade good's lot from what is listed of it), and again whenever that changes: the sheet
-- reads it after the row is picked and hands it over (gui/sheet.lua, listed). What is listed: the auctions as read
-- (deal_records: the sheet's own read, a tab's records), else its rows (deal_listings, one seller a price: a tab that
-- keeps no more, item_facts.listing_rows).
local function rows_as_records(subject)
    local out, key = {}, subject.price_key or subject.item_key
    for _, row in ipairs(subject.deal_listings) do
        local units = row.units - (row.own or 0)
        if units > 0 then
            tinsert(out, {item_id = subject.item_id, price_key = key, commodity = subject.commodity, unit_buyout_price = row.price,
                buyout_price = row.price * units, count = units})
        end
    end
    return out
end
function M.judge_subject(subject)
    local records = subject.deal_records or subject.deal_listings and rows_as_records(subject) or nil
    subject.deal_reason, subject.deal_profit, subject.deal_percent = deal_rule.judge_listed(subject, records) -- Trade Prince: and disenchanting, Blackwater
end


-- What is listed for a deal's item now: its own version as last read (when it was found, or again
-- when it was selected) and the other versions of its gear name as the round read them. Rows as
-- above, plus deal = true on the price the deal is offered at. Second value: when its own version
-- was read (time).
function M.deal_listings(record)
    local rows, by_price = {}, {}
    for _, list in ipairs{record.deal_listings or empty, record.deal_other_listings or empty} do
        for _, row in ipairs(list) do
            add_units(rows, by_price, row.price, row.units, row.own, row.duration)
        end
    end
    sort_rows(rows)
    local deal_price = ceil(record.unit_buyout_price or 0)
    for _, row in ipairs(rows) do
        row.deal = row.price == deal_price or nil
    end
    return rows, record.deal_listings_at
end

-- The days behind a deal's usual price, newest first. age: days ago (0: today); price: that day's
-- market price (its lowest when no complete look was had); units: how many were listed that day,
-- nil when only a lowest price was kept. Today is listed but is not part of the usual price yet.
function M.deal_days(record)
    local key = record.price_key or record.item_key
    local rows = {}
    if not key or not history.loaded() then
        return rows
    end
    local market, units = history.today_market(key)
    local low = history.market_value(key)
    if market or low then
        tinsert(rows, {age = 0, price = market or low, units = market and units or nil})
    end
    local today = history.today()
    for _, point in ipairs(history.data_points(key) or empty) do
        if point.value then
            tinsert(rows, {age = today - point.day, price = point.value, units = point.units})
        end
    end
    return rows
end

-- Trade Prince: THE VERDICT AND THE TRUST NUMBER, one scale for a deal (the owner, 2026-11-24: "The
-- entire idea is to have some sort of value and indication I can use and sort by in order to guide
-- what deals I buy and what deals I don't buy ... In the ideal world I buy every 'High' / 'Fast' /
-- 'Buy now' ... and resell and that should generate me gold."). Until then a deal had a tag (Fast,
-- Slow, Skip) and a Trust level (High, Med, Low) whose number followed the tag: the first guard that
-- held set the level, and within it the number counted a few points. On the deal log's 1,403 deals
-- that number ranked what was taken at 0.59, where the share of listings that sell alone ranked at
-- 0.77 (the deal log, 2026-11-24).
--
-- Now there is one number, Trust, from 0 to 100, and the verdict is read from it:
--   'buy'   Good   TRUST_BUY and over: it pays, it sells, and little puts its price in doubt: the ones to buy
--   'slow'  Maybe  TRUST_MAYBE and over: it pays, but it sells seldom or something is in doubt
--   'skip'  Skip   under that, or buyers pay too little for a profit, or it is not selling at all
-- (the keys are what the logs have kept since 2026-11-15; the words are core/results.lua's.)
-- nil when there is nothing to judge by: no data, too few of the item's listings ended yet to say what
-- sells, or gear with an ending nobody has a sale of.
--
-- Trust = 100 x how surely it sells x every doubt about its price that holds.
--
-- How surely it sells (outcomes.sells_share; a measured chance since 2026-11-26, fit again 2026-12-03 on the
-- collector's mended count and the owner's own ledger, where the fit is): one posting of 24 hours as the cheapest
-- sells whole by a logistic line on the share of the item's listings that sell (price.sale_rate, drawn toward 40%
-- when few have ended: price.sale_events), the price against what buyers paid, whether it is a trade good and the
-- lot; over two days 1 - (1 - that) ^ .67. One piece of gear: a share of 30% gives 58 in 100, 40% 67, 50% 75; a lot
-- of 5 of a trade good at 50%, 59. So Trust reads as the chance in 100 that it sells, the whole lot, at the price
-- named within two days of buying it. The share is the backbone because nothing else in a deal's line said as much
-- about what was taken (0.77 against 0.78 for a fit of every figure, 2026-11-24), and listing by listing, sales a day
-- add nothing once it is known (2026-11-26, and again 2026-12-03).
--
-- The doubts (DOUBTS: what each leaves of the number). A doubt is a reason the price named may not
-- be had, or not soon. Each was measured again 2026-12-03 on the deal log's resales, with the new chance beside it
-- (DOUBTS: what stays, and why the rest went). The deal log can test only half of them, since "taken" is someone wanting
-- the thing at the deal's price, not a resale: thin, few and supply showed there too (plain deals
-- with 30% or more selling, taken within ten minutes with and without: thin 54% and 78%, few 55%
-- and 72%; supply 11% and 57% of all paying deals). Falling, flood and recent did not (74% and 68%,
-- 80% and 64%, 71% and 70%): they are about what comes after the purchase, and what they are worth
-- is a judgement until purchases have resold. So none of them forbids Good by itself any more, as
-- each did while the tag was the first guard that held; each takes its share, and two together
-- take more. Of the owner's 23 resold purchases the two that lost money were Beaststalker's Belt
-- (the next listing at 53% of what buyers paid, a profit of 11% of the price: under and thin, 54
-- here) and Recipe: Draught of Water Walking (nothing in its line said so: 81 here).
-- Measured again on the deal log by tools/deal_analysis.py, whose copy of these rules is to be kept
-- in step with them.
--
-- Second value: the profit per item after the cut (nil for a vendor deal), at the price it can be
-- resold for: the one price to post at (core/post_price.lua, resale_of), 2% under the next listing up or what buyers
-- paid, whichever is lower (nobody pays 76s while three sit at 70s: seen in game, Cuergo's Treasure Map, 2026-11-15). Third and fourth
-- values: which it was ('next', 'cheapest' or 'paid'; a way's own for the others) and that price. Fifth: why it is
-- not Good: 'unsold'; nil when it does not pay; else the doubt that takes the most, or how it
-- sells when that takes more ('rate'; 'neutral' at Blackwater; 'materials' for a disenchant).
-- A deal below vendor price is a 'buy' whatever the sale figures say: the vendor pays at once.
--
-- Until 2026-11-25 VERDICT_SOLD was measured in TSM's "Region Avg Daily Sold" (since then in our sales
-- a day on this house, and five times as high: core/outcomes.lua, SELLS_DAILY). That figure is not how many sell: it
-- is worked out from the sales of TSM users who share their accounting data (TSM's help: "collected
-- from TSM Accounting data via the TSM Desktop Application"), a sample of unknown size, and TSM
-- calls it an average. It ranks items by how often they sell; it does not say how many sell.
-- This was got wrong once. The bar was raised from 1 to 6 on the reasoning that the figure was a
-- region's total and a region has six auction houses, and a note warned that 12 Runecloth Bags
-- were "about 11 days of sales" at 6.8 a day. The owner bought some at 2g 99s and three sold at
-- 4g 99s the same hour (2026-11-15). The bar is back at 1 and the note is gone: no quantity can be
-- worked out from this figure. The sale rate, a share and so free of the sample's size, is the
-- better sign of the two.
--
-- What the figure does say is how much is behind the sale price. Its values cluster at 0.5, 1,
-- 0.333, 0.666, 0.25: one or two sales over a few days. Ragehammer was bought for 19g 99s on a Buy
-- now tag (2026-11-15) with a sale price of exactly 38g, a figure of exactly 1 and a sale rate of
-- exactly 50%: one sale and one listing that expired, by all appearances. A price one buyer paid
-- once is little better than an asking price, and the tag gave it the same trust as Runecloth
-- Bags at 6.8. So Buy now needs a figure of VERDICT_SOLD or more; under it the tag is Slow, and
-- the panel says the sale price rests on few sales. (2,861 of 5,852 items with a figure reach 3.)
--
-- 2026-11-24: the bar is "more than 1" (it was 3), this time from data. The deal log's first 1,403 deals: plain deals at
-- 1 to 3 a day by this figure were taken within ten minutes as often as those at 3 to 10 (43% and
-- 45%), and those under 1 far less (18%); and by Goldwright's proven sales the figure is about a fifth
-- of what sells on the owner's house (core/outcomes.lua, SELLS_DAILY). What Ragehammer
-- showed still holds: a figure of exactly 1 with a sale rate of exactly 50% is one sale, so the bar is
-- over 1, not at it. The share of listings that sell says more than this figure, and the Trust
-- number now weighs it more (deal_trust).
--
-- 2026-11-24, later the same day: the figure is no bar any more. At VERDICT_SOLD or under it is the
-- doubt 'few' (the price rests on a sale or two), and how surely a thing sells is read from the
-- share of its listings that sell (above).
VERDICT_SOLD = outcomes.SELLS_DAILY -- sales a day (kept in core/outcomes.lua)

-- From the first number up a deal is Good, and from the second a Maybe. 70 is about 70 in 100 selling at the
-- price named within two days (outcomes.sells_share): since 2026-12-03 a share of about 43% for one piece of gear
-- with nothing in doubt, 38% for one of a trade good, 63% for a lot of 5 of it; with a doubt of .85 (few), 58% for
-- one piece of gear. (Until then 70 took 37% on the old count, which read lower: core/outcomes.lua.)
-- Measured 2026-11-26 from the collector and the deal log (tools/calibrate.py, G4): on the 2,149 deals
-- that logged their Trust, the item of a Good deal sold at the price named within three hours (among
-- the deals followed that long) 80% of the time, a Maybe 46%, a Skip 42%; by the rule before, 65%, 41%
-- and 59%. Until then, on the deal log's lines that carry every figure (371 plain deals), taken within
-- ten minutes and within the hour, by this number: 85 and over, 60% and 84% (26 found); 70 to 84, 69% and 94% (24); 55 to 69, 72% and 91% (34); 40 to 54,
-- 54% and 83% (70); 20 to 39, 40% and 61% (66); under 20, 14% and 52% (48). So what is taken does
-- not part Good from a Maybe (64% and 88% against 60% and 86%): both are wanted. What parts them
-- is a doubt about the price, which only resales can test; both stand well clear of a Skip (30%
-- and 54%).
M.TRUST_BUY = deal_rule.TRUST_BUY
M.TRUST_MAYBE = deal_rule.TRUST_MAYBE
-- What each doubt leaves of the number. In words: tabs/deals/frame.lua, doubt_text.
-- Measured again 2026-12-03 on the deal log's resales (each deal that paid, followed a day by the collector: whether
-- buyers paid the price named or more for the item within it), with the chance as fit that day beside them and each
-- doubt's share fit as Trust multiplies it (a bootstrap over items for the 95% bounds): 982 resales, 76% resold; 6,900
-- Blackwater deals, 75%. What stays is what that said; the doubts it did not see (yours, stale, unconfirmed) as before,
-- and swing and seldom, each measured on its own (below), too few here (73 and 28) to overturn that.
M.DOUBTS = {
    few = .85,            -- VERDICT_SOLD a day or under: the sale price may rest on one sale (Ragehammer); for
                          -- Blackwater, outcomes.BLACKWATER_DAILY a day there or under. .6 until 2026-12-03: .84
                          -- (95% .76 to .92, 492 deals with it) on resales, .86 (.79 to .91, 2,135) at Blackwater
    recent = .8,          -- no cheaper than this realm's own price a day or two ago (recent_day). .6 until 2026-12-03:
                          -- .82 (.68 to .96, 125 deals with it)
                          -- (falling, today's market 15% or more under its 14-day value here, .95, left Trust on
                          -- 2026-12-03: 1.04 (.97 to 1.13, 174 deals with it); it was .75, a judgement, until 2026-12-01,
                          -- when such deals resold more often than without.)
                          -- (under, the next listing under 75% of what buyers paid, .75, a judgement since the owner's
                          -- Beaststalker's Belt of 2026-11-18, left Trust on 2026-12-03: 1.03 (.87 to 1.28, 45 deals).)
                          -- (supply, over 6 days of sales listed, .8, left Trust on 2026-12-03: .99 (.84 to 1.19, 109
                          -- deals) on resales, 1.06 (.97 to 1.17, 229) at Blackwater.)
                          -- (flood, twice the usual number listed or more, .9, left Trust on 2026-12-01: such deals
                          -- resold more often, not less (the resale test, 153 deals with it: 69% within a day against 58%;
                          -- the owner's purchases, 13 lines: 85% within two days against 68%); taken more often too since
                          -- 2026-11-24. tools/calibrate and tools/deal_analysis.py still mark it, at no weight.)
                          -- (thin, a profit under THIN_SHARE of the price, left Trust on 2026-11-26: it is about the
                          -- profit, not the sale. Deals with it sold at the price named within three hours 40% of the
                          -- time against 26% without, and were taken 47% against 40%. The expected profit, Trust x
                          -- profit, counts it now: expected_profit, and the side panel says it.)
                          -- (margin, a resale over 3 times the price, .6, "a bait listing or a mistake as often as a
                          -- find", a judgement never measured, went on 2026-11-27. The owner, of a Superior Frenzy
                          -- Potion at 1s that buyers pay 58s for, Skip 31: "Seems like obvious mispricing that we should
                          -- take advantage of". What is paid does not change how surely the item sells, and a buy
                          -- confirms only at the price shown; the deal log said the other way: such deals were taken
                          -- within the hour 60% against 30% (10 deals), and the owner's 4 units bought with it all
                          -- sold within a day, 3 at the price named (White Wolf Gloves at 42s, a third of it, on 15s
                          -- paid); only the resale test leaned to it, 18% against 34% (11 deals, no difference shown). tools/calibrate and tools/deal_analysis.py still mark it, at
                          -- no weight, so it stays measured.)
    yours = .5,           -- under own_sales.LOW_SHARE of the player's own auctions of it sold
    stale = .9,           -- the prices over OLD_PRICE_SECONDS old
    -- (gear with an ending had three doubts of its own until 2026-11-30, none measured: 'ending' .7, how often it sells
    -- read from every ending together, which kept it from Good, 62 at the most; 'unknown_ending' .5, a usual price of
    -- under 3 days; 'listed_lower' .5, listed for less in the latest hour. Each ending is judged by its own key as any
    -- item now (assess), which tools/calibrate measured first (I; house 110, the collector's first 5 days): 218,869
    -- postings as the cheapest of their ending at 0.85-1.05 of what that ending's buyers paid sold within 6 hours 32%,
    -- where its own share says 28.7% (5-9 of it ended 34 > 35%, 10-19 29 > 32%, 20+ 28 > 31%); and its own paid price
    -- at 5-9 sales held within 25% from one half of the days to the other 61% of the time, a plain item's 65%. Its
    -- deals themselves are to be measured: none was logged from 2026-11-25 to 11-30.)
    -- Measured 2026-11-26 from the collector and the deal log (tools/calibrate.py, F and G9): of the Blackwater
    -- deals with their Trust logged and three hours of the collector's files after them, the share whose
    -- item sold there at the price named within those hours, with the doubt and without:
                          -- (neutral_houses, Blackwater counted at the other faction's house's price, left Trust on
                          -- 2026-12-01: .6, then .9 on 50% with and 52% without (1,200 deals, 2026-11-26); with 2,258
                          -- deals with it, 72% resold within a day against 64% without. Its price is said in the side
                          -- panel still; tools/calibrate and tools/deal_analysis.py mark it, at no weight.)
    neutral_unseen = .6,  -- Blackwater, none listed there in today's data: 21% with (136), 54% without; taken
                          -- 43% and 51%. It was .7, then .5; .6 since 2026-12-03: .62 (.55 to .69, 1,377 deals with it).
                          -- (far, counted at over twice what buyers pay on this house, .5 since 2026-11-26, left Trust on
                          -- 2026-12-03: 1.02 (.96 to 1.07, 1,038 deals with it). What it saw, a price there over what
                          -- sells, the chance's own price term now counts: outcomes.price_term.)
    unconfirmed = .7,     -- a disenchant whose chances the player's own disenchants have not confirmed
    swing = .3,           -- its price swings from day to day in the player's own scans: the least it leaves; the
                          -- share is its own (swing_share, SWING_FROM)
    seldom = .5,          -- listed on few of the days the player scanned: what it leaves at none; the share is its
                          -- own (seldom_share, SEEN_FULL)
}
-- The doubt swing (2026-12-01; the owner, of Duskstalker's Hide at 52s, Maybe 52, against a resale of 1g 66s while
-- their scans had seen it at 35s, 55s and 54s and once at 1g 75s: "this should probably lower the trust score ... I'm
-- thinking we can simply discount the trust score by some measure of the volatility of the price of an item ... Do what
-- proves best in quantitative analysis"). The measure is history.own_swing: the standard deviation of the logarithms of
-- the past days' prices in the player's own scans, on 3 days or more. Measured on the deal log's resale test (tools/
-- calibrate/calibrate.py, F: the item sold at the price named on this house after the deal), 511 plain deals that paid,
-- 2026-11-25 to 11-30, on the local copies of 2026-11-30: sold within a day 85% at a swing under .25, 72% at .25 to .5,
-- 55% at .5 to .8 and 36% over (within 6 hours 56, 44, 36 and 17%), and so within every band of the Trust number logged
-- (40 to 69: 93, 86 and 58% under .3, .3 to .6, over); added to the Trust number in a logistic fit, p < .001 within 6
-- hours and a day. Trust x exp(-SWING_RATE x (swing - SWING_FROM)), at least DOUBTS.swing, ranked the resales within a
-- day at .755 against .731 (6 hours .685 against .664), and so in each half of the days (.723 against .700, .802
-- against .779); of the 49 Good deals 43 stay Good, and Maybe's resold within a day went from 84% to 90%. It touches
-- 40% of the deals that pay. Tried and dropped: the price named against the middle of those days (2 times or more:
-- 1 of 17 resold within 6 hours, but too few deals to rank by, .53), and the swing taken from .3 (74% touched, no
-- better ranked). The owner's purchases are too few to say (4 units at a resale over twice the middle; 3 sold at it).
-- Measured on plain items; gear with an ending is judged by its own key like any item.
SWING_FROM, SWING_RATE = .5, 2
-- what the doubt swing leaves of the number, or nil when the price swings less than SWING_FROM
local function swing_share(swing)
    if swing and swing > SWING_FROM then
        return max(DOUBTS.swing, math.exp(-SWING_RATE * (swing - SWING_FROM)))
    end
end
M.swing_share = swing_share

-- The doubt seldom (2026-12-01; the owner, of the same analysis over every figure kept over several days: "are we using
-- all the data we have available ... can we use these measurements to influence our trust score"): on how many of the
-- days the player scanned in the two weeks before (history.own_seen: a day with 1,000 items or more priced) the item was
-- listed, on 3 such days or more. Measured as swing was, on the resale test with the collector's copies of 2026-12-01
-- (634 plain deals that paid, 2026-11-25 to 12-01): sold at the price named within 6 hours 3% when listed on under a
-- quarter of the scan days, 13% on a quarter to a half, 18% to three quarters and 43% over, where the Trust number
-- with swing stood at 27, 20, 17 and 32; over sales a day and units listed, a logistic fit gave a likelihood ratio of
-- 24 within a day (both halves of the days 9 and 16), and the collector's 224,000 listings posted near what buyers paid
-- said the same (47). Trust x swing x min(1, DOUBTS.seldom + the share x (1 - DOUBTS.seldom) / SEEN_FULL) ranked the
-- resales within a day at .735 against .720 (halves .728 against .723, .716 against .693; 6 hours .663 against .660,
-- .707 against .680). It touches about 13% of the deals. It shares much with how often the item sells (.6): a day it
-- was not listed is often a day it sold out. Days seen out of 14 alone ranked as well on the owner's daily scans, but
-- would doubt every item of a player who scans less often.
SEEN_FULL = .5
-- what the doubt seldom leaves of the number, or nil when it was listed on SEEN_FULL of the scan days or more
local function seldom_share(listed, scanned)
    if listed and scanned and scanned > 0 and listed / scanned < SEEN_FULL then
        return DOUBTS.seldom + (1 - DOUBTS.seldom) * listed / scanned / SEEN_FULL
    end
end
M.seldom_share = seldom_share
THIN_SHARE, OLD_PRICE_SECONDS = .15, 12 * 3600
-- A Blackwater deal while too few of its listings there have ended to give the share that sells
-- (blackwater_verdict) is counted as if BLACKWATER_NO_SHARE of them sold: 15 in 100, a Skip. Until
-- 2026-11-26 it was read from its sales a day there (.25 with none, up to .9 at three a day), which
-- in our data's first hours rested on a sale or two. Measured 2026-11-26 from the collector and the deal
-- log (tools/calibrate.py, G9): 302 such deals, a mean Trust of 61 and 43 of them Good, sold there at the
-- price named within three hours 12% of the time (275 followed), against 62% of those with a share
-- (925); in each half of the day, 13% and 11%; taken within the hour 37% against 54%.
BLACKWATER_NO_SHARE = .05

-- One deal is assessed at a time, and nothing is built for it: the table asks for every row at each
-- redraw and sort. The doubts multiply into doubt_share; the one that takes the most is kept; and
-- only when the panel or the log asks (deal_trust) is each written down, in doubt_lines.
local doubt_lines, doubt_share, doubt_worst, doubt_worst_share
-- and how the price stands against what buyers pay where it sells, when it is over outcomes.PLACE_OVER times it: what
-- it leaves of the chance at their price, and the price's times what they pay, for the panel (deal_trust)
local assessed_place, assessed_over
-- How surely a deal sells (outcomes.sells_share): the share, the ended listings it rests on and what it is drawn
-- toward, the price named against what buyers pay where it sells, and the deal's lot (since 2026-12-03: a lot sells
-- whole less often) and kind (a trade good sells more often at a share)
local function sells_at(record, rate, events, prior, resale, paid)
    local lot, goods = record.deal_lot or 1, record.commodity and true or nil
    local sells = outcomes.sells_share(rate, events, outcomes.price_term(resale, paid), prior, lot, goods)
    if rate and resale and paid and paid > 0 and resale > outcomes.PLACE_OVER * paid then
        local at_paid = outcomes.sells_share(rate, events, 0, prior, lot, goods)
        if at_paid > 0 then
            assessed_place, assessed_over = sells / at_paid, resale / paid
        end
    end
    return sells
end
local function doubt(kind, a, b, share)
    -- (share: a doubt whose share is its own, swing; the rest take DOUBTS')
    share = share or DOUBTS[kind]
    doubt_share = doubt_share * share
    if share < doubt_worst_share then
        doubt_worst, doubt_worst_share = kind, share
    end
    if doubt_lines then
        tinsert(doubt_lines, {kind = kind, share = share, a = a, b = b})
    end
end
-- the verdict from how surely it sells and the doubts counted: the five values of deal_verdict,
-- then the number and the first of its two factors. slow_word: the reason when how it sells takes
-- more than any doubt.
local function conclude(profit, basis, resale, sells, slow_word)
    local trust = floor(100 * sells * doubt_share + .5)
    local verdict = trust >= TRUST_BUY and 'buy' or trust >= TRUST_MAYBE and 'slow' or 'skip'
    local why
    if verdict ~= 'buy' then
        why = doubt_worst and doubt_worst_share <= sells and doubt_worst or slow_word
    end
    return verdict, profit, basis, resale, why, trust, sells
end

-- Trade Prince: a deal no cheaper than this realm's own price a day or two before is not a Buy now. The
-- tag measures a deal against what buyers paid in the whole region, and on 2026-11-16 it called
-- Bindings of Elements at 7g 88s 99c a Buy now against a sale price of 15g 55s, while Trade Prince had seen
-- it listed here for 7g 50s the day before (17 listed). That is the realm's going price, not a
-- price someone got wrong, and whoever listed it at 7g 50s can undercut a resale again. The day's
-- price is Trade Prince's own (its market price, or its lowest when no complete look was had that day);
-- RECENT_SHARE leaves room for a deal a little under it, which is still the same price.
RECENT_DAYS = 2 -- how many days back the realm's last price still counts
RECENT_SHARE = .9 -- a deal at this share of that price or more is no cheaper than it

-- The realm's price on the last day before today that Trade Prince saw the item, if that was at most
-- RECENT_DAYS ago: {price, age}, or nil. Kept on the deal for the day (past days do not change),
-- since the table asks for the verdict on every refresh and every sort.
function M.recent_day(record)
    local today = history.today()
    if record.deal_recent_on ~= today then
        record.deal_recent, record.deal_recent_on = false, today
        local key = record.price_key or record.item_key
        local point = key and history.loaded() and (history.data_points(key) or empty)[1]
        local age = point and point.value and today - point.day
        if age and age >= 1 and age <= RECENT_DAYS then
            record.deal_recent = {price = point.value, age = age}
        end
    end
    return record.deal_recent or nil
end

-- The lowest price Trade Prince saw for the item on a past day at most RECENT_DAYS ago, or nil. For the
-- purchase log only: recent_day goes by the newest of those days alone, and whether it should go
-- by the lowest is a question the log is kept to answer (2026-11-18).
function M.past_low(record)
    local key = record.price_key or record.item_key
    if not key or not history.loaded() then
        return
    end
    local today, lowest = history.today(), nil
    for _, point in ipairs(history.data_points(key) or empty) do
        local age = today - point.day
        if point.value and age >= 1 and age <= RECENT_DAYS and (not lowest or point.value < lowest) then
            lowest = point.value
        end
    end
    return lowest
end

-- The next listing up from a deal, the one its resale posts under (core/post_price.lua, cheapest_other: the player's own
-- left out, bait passed over), of every version of its name just read: over its own price (gear listed more than once at
-- it waits its turn: deal_queue), and for a trade good's lot past what the lot buys (deal_lot_above: core/deal_rule.lua,
-- set_lot; 0.11.3, it could be a listing inside the lot until then). nil when nothing else is listed or nothing was read.
-- Asked for every row of the table at each redraw and sort: worked out once for each read and lot, and kept.
function M.next_listing(record)
    local listings = record.deal_listings
    if not listings then
        return
    end
    local above = record.deal_lot_above or ceil(record.unit_buyout_price or 0)
    if record.deal_next_of ~= listings or record.deal_next_above ~= above then
        local flat = post_price.others_flat(post_price.others_flat({}, listings), record.deal_other_listings)
        record.deal_next_of, record.deal_next_above = listings, above
        record.deal_next = post_price.cheapest_other(flat, prices.bait_known(record.price_key or record.item_key, record.item_id), above)
    end
    return record.deal_next
end

-- (supply, listed over 6 days of sales, and falling, today's market 15% under its usual price, were doubts from the
-- 0.3 plan, Forever Profiteer's Trust's questions, until 2026-12-03: DOUBTS)

-- the usual number listed here: the middle of the past days' counts (own Full scans), or nil
function M.usually_listed(record)
    -- past days do not change within a day: worked out once a day for a deal
    local today = history.today()
    if record.deal_usual_day == today then
        return record.deal_usual_listed
    end
    local counts = {}
    for _, day in ipairs(deal_days(record)) do
        if day.age > 0 and day.units then
            tinsert(counts, day.units)
        end
    end
    sort(counts)
    record.deal_usual_day, record.deal_usual_listed = today, counts[floor((#counts + 1) / 2)]
    return record.deal_usual_listed
end

-- The doubts of a resale on this house after how few sell, each counted when it holds (doubt): the
-- realm's own price a day or two ago, how its price swings and how seldom it is listed in the player's own scans,
-- the player's own sales of it, and how old the prices are. The same for every
-- item, gear with an ending by its own key (since 2026-11-30: it had doubts of its own, 'ending',
-- 'unknown_ending' and 'listed_lower', none measured, and none of the others).
local function resale_doubts(record, resale, basis, profit, each)
    local id = record.item_id
    local key = record.price_key or record.item_key
    -- Trade Prince: listed here for about this price a day or two ago (RECENT_SHARE)
    local recent = recent_day(record)
    if recent and each >= recent.price * RECENT_SHARE then
        doubt('recent', recent.price, recent.age)
    end
    -- its price swings from day to day in the player's own scans (DOUBTS, swing)
    local swing, low, high = history.own_swing(key)
    local share = swing_share(swing)
    if share then
        doubt('swing', low, high, share)
    end
    -- listed on few of the days the player scanned (DOUBTS, seldom)
    local listed_days, scan_days = history.own_seen(key)
    share = seldom_share(listed_days, scan_days)
    if share then
        doubt('seldom', listed_days, scan_days, share)
    end
    -- (supply, falling and under went on 2026-12-03: DOUBTS)
    -- step 9: under LOW_SHARE of the player's own auctions of it sold (core/own_sales.lua)
    local share, sold_own, ended = own_sales.sell_through(id)
    if share and share < own_sales.LOW_SHARE then
        doubt('yours', sold_own, ended)
    end
    local age = prices.source_age()
    if age and age > OLD_PRICE_SECONDS then
        doubt('stale', age)
    end
end

-- Trade Prince (step 2): a disenchant deal. How surely it sells is how its materials sell, each by its
-- part of the value (outcomes.disenchant_sells); the one doubt is chances the player's own
-- disenchants have not confirmed yet.
local function disenchant_verdict(record)
    local de = outcomes.disenchant(record.item_id)
    if not de then
        return
    end
    local _, min_profit = deal_rule.settings()
    local profit = de.value - ceil(record.unit_buyout_price)
    if not deal_rule.meets_minimum(record, profit, min_profit) then
        return 'skip', profit, 'disenchant', de.value
    end
    if not de.confirmed then
        doubt('unconfirmed')
    end
    return conclude(profit, 'disenchant', de.value, outcomes.disenchant_sells(de), 'materials')
end

-- Trade Prince: what a deal resells for on the normal house, before the cut: the one price to post at (core/post_price.lua,
-- 2% under the lower of the cheapest other listing and what buyers paid of late), from what buyers paid
-- for its key (core/price.lua; gear
-- with an ending by that ending) and the listing it would be posted under; and which that is: 'next' (the next listing
-- up just read, of any version of its name, the player's own left out: next_listing), 'cheapest' (carried there from
-- Blackwater, its Arbitrage: the cheapest listed there in our data's latest file, price.listed_low, since the listings
-- read at Blackwater are Blackwater's; the public build has none) or 'paid' (nothing else listed). Third: what one nets
-- after the cut and the deposits expected to be lost (core/deposits.lua). Fourth: what moved the price (post_price.pick:
-- 'cap', 'floor', 'ceiling' or nil). nil without what buyers paid: a verdict rests on what buyers paid (2026-11-30), and
-- Trust's price term is measured against it.
-- Until 0.11.3 it was what buyers paid capped by the next listing, while the Sell tab matched the cheapest capped at 1.3
-- times what buyers paid: two prices for one item (the owner, 2026-12-07). Both made less than 2% under
-- (tools/calibrate/post_price.py: on 1,719 finds, 876g against 2,181g).
function M.resale_of(record)
    local key, id = record.price_key or record.item_key, record.item_id
    local paid = prices.paid(key, id)
    if not paid then
        return
    end
    local cheapest, where
    if outcomes.open_house() == 'neutral' then
        cheapest, where = prices.listed_low(key, id), 'cheapest'
    else
        cheapest, where = next_listing(record), 'next'
    end
    -- (the player's floor and ceiling on the usual price, as the Sell tab posts it; what buyers paid of late, the lower of
    -- the 14 days and the last 72 hours, as every post price: core/post_price.lua, resale_paid)
    local resale, basis, rule = post_price.pick(cheapest, post_price.resale_paid(key, id), prices.usual(key, id))
    -- (at the faction's house, whichever is open: core/outcomes.lua, cut)
    return resale, basis == 'cheapest' and where or basis, (outcomes.posted_net(resale, key, id, 'faction')), rule
end

-- Trade Prince (2026-11-23): a Blackwater deal. Profit after that house's cut and its deposits expected to be lost there
-- (0.11.2, as a resale's here), at the price outcomes.blackwater_each counts (fourth value here, which the panel says).
-- 2026-11-25 (roadmap 0.3 item 6): judged by how it sells at Blackwater, as a resale is judged by how
-- it sells here. Forever Profiteer judges a flip at the house it is sold at; until now this rested on
-- the sales a day there alone. How surely it sells is the share of its listings there that sell
-- (outcomes.sells_share, the reason 'rate' when that takes the most), and the doubts:
--   'few'             outcomes.BLACKWATER_DAILY sales a day there or fewer
--   ('supply', over 6 days of its sales there listed there, until 2026-12-03: DOUBTS)
--   ('neutral_houses', counted at what the other faction's house sells it for, until 2026-12-01: DOUBTS)
--   'neutral_unseen'  under EVIDENCE_UNITS listed there in today's data: its price is from past days (by our data only:
--                     the player's Full scans there do not say what is listed there today, and an unknown is not an
--                     absence; price.blackwater, since 0.10)
--   ('far', counted at over twice what buyers pay on this house, 2026-11-26 to 12-03: DOUBTS)
-- The share there is drawn toward 40% by how few of its listings there have ended (there.events). While
-- too few have ended to give a share (market.blackwater), it counts as BLACKWATER_NO_SHARE, and
-- 'neutral' is the reason: whether it sells there is not known. Its figures there are our data's, else the player's
-- own Full scans made there (core/price.lua, blackwater; 0.10), as a resale's are this house's by either.
-- What one of a Blackwater deal brings there (outcomes.blackwater_each's five values: posted there at the one price to
-- post at, core/post_price.lua, after its cut and its deposits expected to be lost there; the fifth what moved it): carried there from the normal
-- house, under Blackwater's cheapest in our data's latest file (how 'cheapest'), else at what buyers paid there
-- ('paid'); sold where it is bought, standing at Blackwater with its listings read, under the next listing up there
-- instead ('next': the player's own left out; the data's cheapest there is up to an hour older, and may be this very
-- listing). The verdict and the sheet ask it.
function M.blackwater_counted(record)
    local each, there, counted, how, rule = outcomes.blackwater_each(record.item_id)
    if not each or outcomes.open_house() ~= 'neutral' or not record.deal_listings then
        return each, there, counted, how, rule
    end
    counted, how, rule = post_price.pick(next_listing(record), there.paid, there.usual)
    if how == 'cheapest' then
        how = 'next'
    end
    return (outcomes.posted_net(counted, record.item_id .. ':0', record.item_id, 'neutral', there.rate or false)), there, counted, how,
        rule
end

local function blackwater_verdict(record)
    local each, there, counted = blackwater_counted(record)
    if not each then
        return
    end
    local _, min_profit = deal_rule.settings()
    local profit = each - ceil(record.unit_buyout_price)
    if not deal_rule.meets_minimum(record, profit, min_profit) then
        return 'skip', profit, 'blackwater', counted
    end
    -- (counted at the other faction's house's price was the doubt neutral_houses until 2026-12-01: DOUBTS; that price
    -- went in 0.11.2. Kept at the next listing up there, how == 'next', 0.11.1: measured on few listed there, which it
    -- still is)
    if there.seen == false then
        doubt('neutral_unseen')
    end
    -- (the price counted there against what buyers pay there, since 2026-11-29: core/outcomes.lua, price_term)
    local sells
    if there.rate then
        sells = sells_at(record, there.rate, there.events, nil, counted, there.paid)
        if there.sold <= outcomes.BLACKWATER_DAILY then
            doubt('few', there.sold)
        end
    else
        sells = sells_at(record, BLACKWATER_NO_SHARE, nil, nil, counted, there.paid)
    end
    return conclude(profit, 'blackwater', counted, sells, there.rate and 'rate' or 'neutral')
end

-- every value of a deal's verdict (conclude); the doubts are counted from nothing each time
local function assess(record)
    doubt_share, doubt_worst, doubt_worst_share, assessed_place, assessed_over = 1, nil, 1, 1, nil
    if record.deal_reason == 'vendor' then
        return 'buy', nil, nil, nil, nil, 100, 1
    elseif record.deal_reason == 'disenchant' then
        return disenchant_verdict(record)
    elseif record.deal_reason == 'blackwater' then
        return blackwater_verdict(record)
    end
    local item_id = record.item_id
    -- every figure by the deal's own key: gear with an ending by its ending, as any item (2026-11-30, the owner: "I
    -- don't want any differentiation of how we handle items and everything should be build on data"; until then
    -- how often it sold was every ending's together, and the doubt 'ending' took 30% of the number)
    local key = record.price_key or record.item_key
    -- Trade Prince (2026-11-25): no verdict while too few of its listings have ended to say what sells
    -- (our data is thin at first): unknown is not "not selling", and the row keeps its profit against
    -- the usual price, as it did without sale figures
    if not prices.sales_known() or prices.sold_per_day(key, item_id) == nil then
        return
    end
    local resale, basis, net = resale_of(record)
    if not resale then
        -- (our data has no price paid for an item none of which sold: a Skip for not selling, as below)
        return 'skip', nil, nil, nil, prices.sold_per_day(key, item_id) == 0 and 'unsold' or nil
    end
    local each = ceil(record.unit_buyout_price)
    local _, min_profit = deal_rule.settings()
    -- Trade Prince: after the cut and the deposits expected to be lost (core/deposits.lua)
    local profit = net - each
    local sold = prices.sold_per_day(key, item_id) or 0
    if sold <= 0 then
        return 'skip', profit, basis, resale, 'unsold'
    elseif not deal_rule.meets_minimum(record, profit, min_profit) then -- Trade Prince: by the lot (set_lot)
        return 'skip', profit, basis, resale
    end
    if sold <= VERDICT_SOLD then
        doubt('few', sold)
    end
    resale_doubts(record, resale, basis, profit, each)
    -- (the share drawn by how few have ended toward TSM's share, else toward 40%; against what buyers paid for this key,
    -- as the line was measured: outcomes.sells_share)
    return conclude(profit, basis, resale, sells_at(record, prices.sale_rate(key, item_id), prices.sale_events(key, item_id),
        prices.sale_prior(key, item_id), resale, prices.paid(key, item_id)), 'rate')
end

function M.deal_verdict(record)
    doubt_lines = nil
    local verdict, profit, basis, resale, why = assess(record)
    return verdict, profit, basis, resale, why
end

-- Trade Prince (2026-11-26): the Deals table's own verdict, profit and Trust number of a deal (its Sell,
-- Profit, Margin and Trust columns, its order, Show's tags), worked out once per change and kept on the
-- deal. Sorted by Trust, each comparison judged both deals again: 18 ms to fill and sort a table of 100
-- (TP_BENCH, 2026-11-26). Kept with what they were made from: the deal's price, lot, reason and listings
-- and whether it is gone (read again, bought, gone, Show's ways: show_ways), and the table's serial,
-- which moves with the Deals rule's version (its settings, Show's ways, a Full scan, the day, our
-- data), every minute, and whenever shown_deals runs (rows_changed: the table's every update, so
-- whatever else a verdict rests on, the player's own sales, deposits, today's data, comes in with the
-- next). Within one sort nothing moves (the game's clock stands still in a frame). The side panel and
-- the logs ask deal_verdict, worked out each time: a purchase logs what holds at that moment.
local kept_serial, kept_version, kept_minute = 0, nil, nil
function M.rows_changed()
    kept_serial = kept_serial + 1
end
function M.kept_verdict(record)
    local version, minute = deal_rule.version(), floor(GetTime() / 60)
    if version ~= kept_version or minute ~= kept_minute then
        kept_version, kept_minute, kept_serial = version, minute, kept_serial + 1
    end
    if record.deal_kept_serial ~= kept_serial or record.deal_kept_price ~= record.unit_buyout_price or record.deal_kept_lot ~= record.deal_lot
        or record.deal_kept_cost ~= record.deal_lot_cost or record.deal_kept_reason ~= record.deal_reason or record.deal_kept_gone ~= record.deal_gone
        or record.deal_kept_listings ~= record.deal_listings then
        record.deal_kept_serial, record.deal_kept_price, record.deal_kept_lot, record.deal_kept_cost = kept_serial, record.unit_buyout_price, record.deal_lot, record.deal_lot_cost
        record.deal_kept_reason, record.deal_kept_gone, record.deal_kept_listings = record.deal_reason, record.deal_gone, record.deal_listings
        doubt_lines = nil
        local verdict, profit, _, _, _, trust = assess(record)
        record.deal_kept_verdict, record.deal_kept_profit, record.deal_kept_score = verdict, profit, verdict and (trust or 0) or nil
    end
    return record.deal_kept_verdict, record.deal_kept_profit, record.deal_kept_score
end

-- The Trust number and the verdict, for the table's column and its order: nothing is built. The
-- number is nil when there is no verdict, and 0 for a deal that does not pay.
function M.deal_score(record)
    doubt_lines = nil
    local verdict, _, _, _, _, trust = assess(record)
    return verdict and (trust or 0) or nil, verdict
end

-- Trade Prince (2026-11-26): the expected profit of one, Trust in 100 of the profit: what the Deals table
-- orders a verdict's deals by (frame.lua, the Trust column) and the side panel says. A thin profit counts
-- here and not in Trust (DOUBTS). nil without both.
function M.expected_profit(score, profit)
    if score and profit then
        return floor(score * profit / 100 + .5)
    end
end

-- The same with what it is made of, for the side panel and the logs: {verdict, score, word, sells
-- (how surely it sells, 0 to 1; nil when it does not pay), doubts (each {kind, share, a, b}: what
-- it leaves of the number and the figures its sentence needs), why, basis}. nil without a verdict.
function M.deal_trust(record)
    local lines = {}
    doubt_lines = lines
    local verdict, _, basis, _, why, trust, sells = assess(record)
    doubt_lines = nil
    if not verdict then
        return
    end
    return {verdict = verdict, score = trust or 0, word = results.TAG_WORDS[verdict], sells = sells, doubts = lines, why = why, basis = basis,
        place = assessed_place < 1 and assessed_place or nil, over = assessed_over}
end


-- One line on how far those days can be trusted, and its kind: 'none' (no past day), 'thin' (never
-- more than THIN_UNITS listed on a past day: the usual price is a few asking prices) or 'ok'.
THIN_UNITS = 2
function M.days_verdict(days)
    local past, most, counted = 0, 0, 0
    for _, day in ipairs(days) do
        if day.age > 0 then
            past = past + 1
            if day.units then
                counted = counted + 1
                most = max(most, day.units)
            end
        end
    end
    if past == 0 then
        return 'No past days recorded yet.', 'none'
    elseif counted == 0 then
        return 'Past days kept a lowest price only, not how many were listed.', 'thin'
    elseif most <= THIN_UNITS then
        return format('Thin: at most %d listed on any past day. That is an asking price.', most), 'thin'
    end
    return format('Listed on %s, up to %d at a time.', tp.count_text(past, 'past day'), most), 'ok'
end

-- /prince memory detail: what the Sniper keeps
function M.memory_counts()
    return tp.size(known), tp.size(seen_items), #deals, tp.size(markets) + tp.size(scan_markets)
end
