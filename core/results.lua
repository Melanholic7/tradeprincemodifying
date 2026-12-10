select(2, ...) 'tp.core.results'

local tp = require 'tp'

-- Trade Prince: results. What the Sniper's purchases turned into, worked out from two records:
--   the purchase log   Trade Prince's own (log_purchase in tabs/deals/core.lua): each purchase made from
--                      the Sniper, with the tag it had and the price and profit the Sniper named
--   the ledger         Trade Prince's own since 2026-11-25 (core/ledger.lua): what you sold and bought
--                      at the auction house, and what came back expired or cancelled, read from the
--                      mailbox. Until then TSM's accounting (TradeSkillMasterDB), whose history of this
--                      realm the ledger took in once (from 2026-11-25 until 0.10.0).
-- and, for the date a purchase was put up for sale again:
--   the post log       Trade Prince's own (core/posts.lua): each auction the player posted
-- Shown in the Results tab (tabs/results/frame.lua) and by tools/results.lua outside the game, both
-- from the functions here. How to read the outcome: tools/results.lua.
--
-- A sale counts once its mail is in the mailbox and the mailbox has been opened; the saved data has it
-- from the next /reload or logout. A purchase made since is in the purchase log only and counts as
-- bought, with its sales still to come.
--
-- A sale is kept at what the seller received, after the auction house's cut, per unit (as TSM kept
-- it; seen 2026-11-15: a sale announced at 91s was 86s 45c, exactly 95%).
--
-- Nothing here is game API: plain text and tables, so the same code runs outside the game. Other
-- players' names are never kept or returned.

local outcomes = require 'tp.core.outcomes'

-- Trade Prince's one number for the cut at the player's faction's house (main.lua); outside the game, where
-- tools/results.lua loads this file without the addon, the same 5%
M.CUT = tp.AUCTION_CUT or .05
-- and Blackwater's, the neutral house's: 15% (Seen: the owner, 2026-11-25, "blackwater auctions take 15% while normal
-- auctions take only 5%"). Here, in the file the tool reads too, and core/outcomes.lua counts with it.
M.NEUTRAL_CUT = .15
-- and its deposit: five times the faction's house's (Seen 2026-12-06 and 07 in the owner's post log, two items posted for
-- 8 hours at both; core/deposits.lua counts with it), for a house with none learned for an item (lost_deposits, here)
M.NEUTRAL_DEPOSIT_TIMES = 5

-- Which house a line names, in core/outcomes.lua's words: 'neutral' for Blackwater's (the ledger's and the post log's
-- N; a sale in the mail's own 'neutral'), else 'faction' (A or H, and a line that names none: every post log line from
-- before 0.10, a ledger line from before 2026-11-25 or one of TSM's, a mail that did not say)
function M.house_of(word)
    return (word == 'N' or word == 'neutral') and 'neutral' or 'faction'
end

-- The cut of a house ('faction' or 'neutral'), as the game's tabs count it (core/outcomes.lua, cut: what the player's
-- own sales there took, once enough do); outside the game, where that module is not loaded, the constants above
function M.cut_of(house)
    if outcomes.cut then
        return outcomes.cut(house)
    end
    return house == 'neutral' and NEUTRAL_CUT or CUT
end

-- What a sale's units sold for each before the cut (0.10, roadmap 0.7 item 3: the price named is before it, at whichever
-- house): the mail's own cut where the ledger kept it (for the whole mail, the invoice's consignment), else worked back
-- by its house's cut (a ledger line from before 2026-11-25 or one of TSM's, a sale whose money is still in the mail)
function M.sold_each(sale)
    if sale.cut and (sale.quantity or 0) > 0 then
        return sale.price + sale.cut / sale.quantity
    end
    return sale.price / (1 - cut_of(house_of(sale.house)))
end
-- seconds between a log line and the ledger's record of the same purchase
TAG_WINDOW = 180
-- The tags in words and colors (names of tp.color), for everything that shows one: the Sniper's
-- Verdict column, the Results tab and the tool outside the game.
-- The words say what a deal is worth doing: Good, Maybe, Skip (the owner, 2026-11-24: "some sort of
-- value and indication I can use and sort by in order to guide what deals I buy"; tabs/deals/core.lua
-- has what each rests on). They were Buy now, Slow, Skip, then Fast, Slow, Skip beside a Trust level
-- of High, Med, Low: two scales for one thing. The top one is Good and not Buy for the reason Buy
-- now went (2026-11-23: it "clashed with the Buy button"). The saved logs keep the keys buy,
-- slow and skip, so a line from any of those days reads in today's words. Maybe is orange, not the
-- grey Slow was: grey is how a deal that is gone is drawn.
-- watch: bought from the Deals tab as an item of the watch list, at the player's own max: not a flip, so
-- kept out of what the tags are judged by. The watch list went on 2026-11-26; its purchases' lines are
-- history and read as they were.
M.TAG_WORDS = {buy = 'Good', slow = 'Maybe', skip = 'Skip', none = 'no verdict', mixed = 'mixed', other = 'not from the Deals tab', near = 'near miss', watch = 'Watch list'}
TAG_COLORS = {buy = 'green', slow = 'orange', skip = 'red'}
-- A tag in its word and color, for a table cell or a line of text; without a color of its own
-- (none, mixed, other) it is fallback, or nil when none is given. One for the Deals and Results tabs
-- (2026-11-24: each had its own). In the game only: the colors are the addon's.
-- text: the whole text to color, when more than the word ("Good 86").
function M.tag_text(tag, fallback, text)
    local color = tag and TAG_COLORS[tag]
    if color then
        return tp.color[color](text or TAG_WORDS[tag])
    end
    return fallback
end

-- (the game has date and time as globals; outside it they are os.date and os.time. time is looked up
-- at each call, as the tabs' code does)
local date_of = date or _G.os.date
local function now_time()
    return (time or _G.os.time)()
end

-- oldest first: the order every list here is sorted in
function by_time(a, b)
    return a.time < b.time
end

-- Every line of one of the logs the saved data keeps per realm and faction (field: 'ledger',
-- 'post_log', 'sniper_log', ...), every realm and faction together. factions: the saved data's
-- faction table (realm and faction -> {[field] = {lines}}).
function saved_lines(factions, field)
    local out = {}
    for _, faction in pairs(type(factions) == 'table' and factions or {}) do
        local lines = type(faction) == 'table' and faction[field]
        for _, line in ipairs(type(lines) == 'table' and lines or {}) do
            out[#out + 1] = line
        end
    end
    return out
end

-- Each log read once. The owner, 2026-12-08: "do things similarly to simplify, use a proven approach and maybe also
-- improve performance, speed, overhead". A log's lines are parsed into entries kept by the log's own table, and a later
-- reading parses only the lines added at its end since. Every log grows only at its end (core/ledger.lua's record,
-- append, the purchase log's), or is made anew whole (the ledger's old lines let go once a session, a log merged in at
-- login, a full log's first line dropped): a log whose first line, or whose line where the last reading ended, is not
-- what it was is read whole again. Measured on the owner's saved file (tests/tools/logs_bench.lua, 2026-12-08): every
-- reader after one new mail read 18,560 ledger lines, eight times the 2,319 it held, in 93 ms.
-- The entries are shared by every reader: read them, never write into them. A list handed out to be worked on (records,
-- log_entries, post_entries, which match and lost_deposits add to) holds copies.
local reads = setmetatable({}, {__mode = 'k'})
function read_log(log, parse)
    if type(log) ~= 'table' then
        return {}
    end
    local seen, n = reads[log], #log
    if not (seen and seen.parse == parse and seen.first == log[1] and seen.n <= n and (seen.n == 0 or log[seen.n] == seen.last)) then
        seen = {parse = parse, list = {}, n = 0}
        reads[log] = seen
    end
    if seen.n < n then
        local list = seen.list
        for i = seen.n + 1, n do
            local entry = parse(log[i])
            if entry then
                list[#list + 1] = entry
            end
        end
        seen.n, seen.first, seen.last = n, log[1], log[n]
    end
    return seen.list
end
-- the entries of one log across the saved data's realms and factions (as saved_lines), each a copy, oldest first; keep:
-- which of them, all when nil
local function copied_entries(factions, field, parse, keep)
    local out = {}
    for _, faction in pairs(type(factions) == 'table' and factions or {}) do
        local lines = type(faction) == 'table' and faction[field]
        for _, entry in ipairs(read_log(lines, parse)) do
            if keep == nil or keep(entry) then
                local copy = {}
                for k, v in pairs(entry) do
                    copy[k] = v
                end
                out[#out + 1] = copy
            end
        end
    end
    table.sort(out, by_time)
    return out
end

-- a sum over how many it is of; nil when that is none
local function per(sum, over)
    return over > 0 and sum / over or nil
end

-- how long something took: "12 min", "3.5 h", "2.1 days"
function M.wait_text(seconds)
    if seconds < 3600 then
        return math.max(1, math.floor(seconds / 60 + .5)) .. ' min'
    elseif seconds < 48 * 3600 then
        return string.format('%.1f h', seconds / 3600)
    end
    return string.format('%.1f days', seconds / 86400)
end

-- when something happened, short enough for a column: "11-18 09:05"; the day with its year once
-- that is most of a year ago
function M.date_text(t, now)
    if (now or now_time()) - t > 300 * 86400 then
        return date_of('%Y-%m-%d', t)
    end
    return date_of('%m-%d %H:%M', t)
end

-- A purchase is judged on whether it sold once it is this old (seconds). The share sold counts
-- only those: on 2026-11-18 "Buy now: 43% sold" was six of six from three days before and eight
-- bought within the hour.
M.SETTLE = 24 * 3600
-- The resale side (resale_report): sold within two days of the purchase, and the price the Deals tab
-- named come back within three, which is as long as the market log follows an item after a deal
-- (tabs/deals/deal_log.lua, WATCH_SECONDS).
RESALE_SECONDS = 2 * 86400
BACK_SECONDS = 3 * 86400
-- The purchase log's line, written and read here and nowhere else: LOG_FIELDS in this order, then
-- the item's name, then those of LOG_EXTRAS that have a value, each as "key=value". The extras
-- came later, and a line without them reads the same, so old lines and new ones sit in one log.
--   why           what the price was measured against: 'tsm' (until 2026-11-25), 'sale', 'scan',
--                 'market' (today's market), 'data' (our data's usual price; since 2026-11-25), 'vendor',
--                 'goldwright' (Goldwright's typical price for an ending; since 2026-11-19), 'disenchant'
--                 (what its materials bring; since 2026-11-23, and then resale is that value)
--   sale, rate, daily   what buyers paid, the share of listings that sell, sales a day: TSM's region
--                 figures until 2026-11-25, ours since (core/market.lua: this house, else all EU houses)
--   unconfirmed   1 when the auction house had not answered the purchase in time (match)
--   reason        why a deal that pays was not a Buy now: 'few', 'rate', 'recent', and since
--                 2026-11-23 'supply', 'flood', 'falling', 'margin', 'yours' (tabs/deals/core.lua, deal_warning),
--                 and for a disenchant 'unconfirmed', 'materials' (disenchant_verdict)
--   at_price, listed, next   units at the deal's own price and in all (the player's own left out),
--                 and the next price up, as last read
--   realm_low, realm_recent   the lowest listing and the market on this house now (TSM's until
--                 2026-11-25, ours since)
--   past_low      the lowest price Trade Prince saw here in the two days before
--   gw_typical, gw_units   the usual price of the key and its units listed on this house: Goldwright's
--                 for gear with an ending from 2026-11-19, ours for every item since 2026-11-25
--   gw_sold, gw_proven   sales a day on this house and the proven part of them: Goldwright's for a
--                 plain item until 2026-11-25, ours since
--   sold_est, sold_by, sold_factor   units a day and what it rests on: until 2026-11-25 TSM's and
--                 Goldwright's put together ('goldwright', 'tsm_scaled', 'tsm', 'stock', with the factor
--                 TSM's was multiplied by); since then ours, 'house' or 'region', and no factor
-- Since 2026-11-24, in both logs: what the gate and the tag went by, as numbers, so that another
-- rule or score can be tried on the same deals (tools/deal_analysis.py does):
--   key, kind, scope, cat   the deal's key on the item list, how it pays ('resell', 'vendor',
--                 'disenchant', 'blackwater'), what the Sniper was watching, and the category its
--                 round asked for when it asked for one (tabs/deals/core.lua, scope_covers)
--   usual, days, market, vendor   what the price was measured against: the usual price and the days
--                 it rests on, today's market from the listings read, a vendor's price
--   mv, auctions, region_mv   the usual price and the listings on this house now: TSM's 14-day market
--                 value, its snapshot's auctions and its region's market value until 2026-11-25; ours
--                 since (no region_mv)
--   trend, usual_listed, own_share   the tag's other inputs: today's market against the 14-day value
--                 (-.15: 15% under), the usual number listed here, the share of the player's own
--                 auctions of it that sold
--   tsm_age, sale_age, gw_age   seconds since the prices were made: TSM's realm prices, its sale
--                 figures and Goldwright's snapshot until 2026-11-25; since then tsm_age is our data's
--   quality, level, stack   the item's quality and item level; stack is 1 for a trade good
--   deposit       what posting one costs in deposit, where the Sell tab has seen it
--   trust         the Trust number shown until 2026-11-24, when it followed the tag's level (High
--                 75 and over, Med 50, Low 25): another scale than score, and not written any more
--   score, sells, doubts   the Trust number since then (tabs/deals/core.lua, deal_trust): the number,
--                 how surely it sells (0 to 1), and the doubts counted, "recent+flood"
--   gate_pct, gate_min   the player's settings then: at most this percent of usual, this profit;
--   gate_margin   since 2026-11-27 in gate_pct's place: a profit after the cut of at least this percent
--                 of the price (core/deal_rule.lua, judge)
--   lot           (since 2026-11-25) a trade good's lot, when more than one: the units its buy bar
--                 started at, which the minimum profit was checked on (core/deal_rule.lua, set_lot);
--                 profit stays the profit of one
--   bw_rate, bw_sold, bw_units   (since 2026-11-25) a Blackwater deal's figures there: the share of
--                 its listings that sell (none while too few ended), sold a day, units listed
--   events, bw_events, bw_paid   (since 2026-11-26) how many of its listings had ended, which the share
--                 that sells rests on (rate: here or the region's, as market.sales took it; bw_rate:
--                 Blackwater's), and what its sales at Blackwater fetched, per unit: the Trust number draws
--                 a share resting on few toward 30% (core/outcomes.lua, shrunk_share), and the doubt far
--                 sets Blackwater's price against this house's. tools/calibrate.py rebuilt them from the
--                 collector before.
--   sellers       how many sellers the cheapest auction read stands for
--   paid          (since 0.6.2) what the purchase cost in all, as the buy bar was charged: a trade good's
--                 lot is bought across the prices of its units, and price is only the cheapest of them
--   shown         0 for a near miss: a listing that passed a looser bar only and was never shown
--   was, rounds   (the deal log) the lowest price of its item as the Sniper last judged it, and how
--                 many rounds had run in a row before the one that found it. rounds 0: found in a first
--                 round, so it may have been listed for hours; rounds above 0 and was above its price
--                 (or was missing): posted since the round before
--   scan_rate, scan_sold, scan_events, scan_paid   (since 2026-11-26) what the player's own Full scans had seen
--                 sell of the item (core/scan_sales.lua): the share of ended listings that sold, sales a
--                 day while scanned, ended listings (faded), what they fetched; kept beside our data's
--                 (rate, daily, events, sale) so the two can be held against each other
--   tsm_rate, tsm_sold, tsm_paid   (since 2026-12-02) TradeSkillMaster's own figures for the item (core/tsm.lua):
--                 its users' share that sold, sold a day for one house, what buyers paid; TSM's scale, not the
--                 rule's, so its scale can be fit again
--   swing         (since 2026-12-01) how much its price swings from day to day in the player's own scans
--                 (core/history.lua, own_swing), which the doubt swing counts (tabs/deals/core.lua)
--   seen_days, scan_days   (since 2026-12-01) on how many of the days the player scanned in the two weeks before it
--                 was listed, and how many days that was (core/history.lua, own_seen): the doubt seldom
--   house, who    (since 0.11, decision 40) the house it was bought at, in the ledger's letters (N Blackwater's, A or H
--                 the faction's: core/posts.lua, house_word), and which of your characters bought it: a lot's plan,
--                 Resell or Arbitrage as bought, and who holds it (core/held.lua). Your own names only.
-- The deal log only (tabs/deals/deal_log.lua), what became of the listing:
--   left, left_min, left_last   its time left when found (the game's step, 1 to 4), the least that
--                 is in seconds, and its step when last read
--   units, units_last   how many of the item were listed in all at the first and the last round
--                 that saw this listing as the cheapest
--   seen          seconds from when it was found to the last round that saw it as the cheapest
--   under         seconds from when it was found to the first round that saw a cheaper one
--   mine          how many of it the player bought, when not all of it
--   outcome, after   what became of it, and how many seconds after it was found that was seen (so
--                 it happened between seen and after)
-- The extras are what a rule could have known at that moment, kept so a change to the rules can be
-- tried against what the purchases turned into (2026-11-18).
LOG_FIELDS = {'time', 'item_id', 'quantity', 'price', 'verdict', 'resale', 'basis', 'profit', 'why', 'percent', 'sale', 'rate', 'daily'}
LOG_EXTRAS = {'unconfirmed', 'reason', 'at_price', 'listed', 'next', 'realm_low', 'realm_recent', 'past_low', 'gw_typical', 'gw_units', 'gw_sold', 'gw_proven', 'sold_est', 'sold_by', 'sold_factor',
    'key', 'kind', 'house', 'who', 'scope', 'cat', 'usual', 'days', 'market', 'vendor', 'mv', 'auctions', 'region_mv', 'trend', 'usual_listed', 'own_share',
    'tsm_age', 'sale_age', 'gw_age', 'quality', 'level', 'stack', 'deposit', 'trust', 'score', 'sells', 'doubts', 'gate_pct', 'gate_margin', 'gate_min', 'lot', 'bw_rate', 'bw_sold', 'bw_units',
    'events', 'bw_events', 'bw_paid', 'sellers', 'shown', 'was', 'rounds', 'paid',
    'left', 'left_min', 'left_last', 'units', 'units_last', 'seen', 'under', 'mine', 'outcome', 'after',
    'scan_rate', 'scan_sold', 'scan_events', 'scan_paid', 'swing', 'seen_days', 'scan_days', 'tsm_rate', 'tsm_sold', 'tsm_paid'}
-- the fields that are words; the rest are numbers
local LOG_WORDS = {verdict = true, basis = true, why = true}

-- a value as the log keeps it: no ";" (the fields' separator), and a number without the long tail
-- a division leaves (.153846153846 as .1538)
local function log_text(value)
    if type(value) == 'number' and value ~= math.floor(value) then
        return (string.gsub(string.gsub(string.format('%.4f', value), '0+$', ''), '%.$', ''))
    end
    return (string.gsub(tostring(value), ';', ','))
end

-- one purchase as a line: entry holds the fields by name, and the item's name
function M.log_line(entry)
    local parts = {}
    for _, name in ipairs(LOG_FIELDS) do
        local value = entry[name]
        parts[#parts + 1] = value == nil and '' or log_text(value)
    end
    parts[#parts + 1] = (string.gsub(entry.name or '', ';', ','))
    for _, name in ipairs(LOG_EXTRAS) do
        if entry[name] ~= nil then
            parts[#parts + 1] = name .. '=' .. log_text(entry[name])
        end
    end
    return table.concat(parts, ';')
end

-- A line at the end of a log kept in the saved data; the oldest lines go when it is over max.
function M.append(log, line, max)
    log[#log + 1] = line
    while #log > max do
        table.remove(log, 1)
    end
end

-- one line of a log read back: its fields by name; nil for a line that is not one
-- The ledger's line (core/ledger.lua): "kind;time;item_id;quantity;price;deposit;cut;house;money"
--   kind     sold, bought, expired or cancelled
--   price    per unit in copper: sold, what you received after the cut; bought, what you paid; empty
--            for the others
-- and since the evening of 2026-11-25, where the mail gives them (LEDGER_EXTRAS; empty ones at the end
-- are left off, so a line from before, and one of TSM's taken in, reads the same with them nil):
--   deposit  the deposit a sale's mail gave back, for the whole mail (the invoice's deposit)
--   cut      the auction house's cut of that sale, for the whole mail (the invoice's consignment)
--   house    which house the mail came from: A, H or N (core/ledger.lua, house_word)
--   money    the money an expired or cancelled auction's mail brought (E4: Seen 2026-11-25, a deposit does not come back)
-- and since 0.10:
--   ending   gear's ending, as its price key has it ("of the wolf"; info.price_key), where the mail's name has one, so
--            your trades of one ending are told from another's (core/own_sales.lua, trades); none on a line from before
-- and since 0.11.1:
--   who      whose mailbox it came from, your character's whole name (core/ledger.lua, record): the same sale's mail in two
--            of your characters' boxes is two sales
LEDGER_EXTRAS = {'deposit', 'cut', 'house', 'money', 'ending', 'who'}
-- the extras that are words; the rest are numbers
local LEDGER_WORDS = {house = true, ending = true, who = true}
function M.ledger_line(kind, t, id, quantity, price, extra)
    local parts, last = {kind, t, id, quantity, price or ''}, 0
    for i, name in ipairs(LEDGER_EXTRAS) do
        if extra and extra[name] ~= nil then last = i end
    end
    for i = 1, last do
        parts[#parts + 1] = extra[LEDGER_EXTRAS[i]] or ''
    end
    return table.concat(parts, ';')
end
function M.parse_ledger_line(line)
    local kind, t, id, quantity, price, rest = string.match(line or '', '^(%a+);(%d+);(%d+);(%d+);(%d*)(.*)$')
    if kind and (rest == '' or string.sub(rest, 1, 1) == ';') then
        local e = {kind = kind, time = tonumber(t), id = tonumber(id), quantity = tonumber(quantity), price = tonumber(price)}
        local i = 0
        for value in string.gmatch(rest, ';([^;]*)') do
            i = i + 1
            local name = LEDGER_EXTRAS[i]
            if name and value ~= '' then
                e[name] = LEDGER_WORDS[name] and value or tonumber(value)
            end
        end
        return e
    end
end
-- The ledger's records of one kind across the saved data's realms and factions, oldest first:
-- {id, quantity, price, time}, as TSM's records were, and the fields above a line has
function M.ledger_records(factions, kind)
    return copied_entries(factions, 'ledger', parse_ledger_line, function(e) return e.kind == kind end)
end
-- one ledger's entries (read_log): shared, to read only
function M.ledger_entries(lines)
    return read_log(lines, parse_ledger_line)
end

-- The cut the auction houses took, from the ledger's sales that keep it: by house, 'faction' (the
-- player's own faction's house, A or H: one realm and faction's ledger has no other) and 'neutral'
-- (N, Blackwater), how many sales, their cut and what buyers paid for them in all, and the share
-- taken once CUT_SALES sales show it (core/outcomes.lua counts with it then, and with its constants
-- until then). What buyers paid is worked back from the price after the cut, rounded to the copper a
-- unit, so the share is off by under half a copper a unit.
M.CUT_SALES = 10
function M.ledger_cuts(lines)
    local out = {faction = {sales = 0, cut = 0, paid = 0}, neutral = {sales = 0, cut = 0, paid = 0}}
    for _, e in ipairs(read_log(lines, parse_ledger_line)) do
        if e.kind == 'sold' and e.cut and e.price and e.house then
            local house = out[house_of(e.house)]
            house.sales, house.cut = house.sales + 1, house.cut + e.cut
            house.paid = house.paid + e.price * e.quantity + e.cut
        end
    end
    for _, house in pairs(out) do
        house.share = house.sales >= CUT_SALES and house.paid > 0 and house.cut / house.paid or nil
    end
    return out
end

-- What a ledger holds, for /prince ledger and the tool: lines of each kind, and whether deposits come
-- back: deposit = {sales that gave one back, sales that keep the deposit}, money = {expired auctions
-- whose mail brought money, expired auctions that keep it} (E1 and E4: whether a deposit comes back)
function M.ledger_summary(lines)
    local out = {count = {sold = 0, bought = 0, expired = 0, cancelled = 0}, deposit = {0, 0}, money = {0, 0}}
    for _, e in ipairs(read_log(lines, parse_ledger_line)) do
        out.count[e.kind] = (out.count[e.kind] or 0) + 1
        if e.kind == 'sold' and e.deposit then
            out.deposit[1], out.deposit[2] = out.deposit[1] + (e.deposit > 0 and 1 or 0), out.deposit[2] + 1
        elseif e.kind == 'expired' and e.money then
            out.money[1], out.money[2] = out.money[1] + (e.money > 0 and 1 or 0), out.money[2] + 1
        end
    end
    return out
end

function M.parse_line(line)
    local entry, rest = {}, line
    for _, name in ipairs(LOG_FIELDS) do
        local value, after = string.match(rest, '^([^;]*);(.*)$')
        if not value then break end
        entry[name] = LOG_WORDS[name] and value or tonumber(value)
        rest = after
    end
    -- the name, then the extras (a name has no ";")
    local name, extras = string.match(rest, '^([^;]*);?(.*)$')
    entry.name = name
    for key, value in string.gmatch(extras or '', '([%a_]+)=([^;]*)') do
        if entry[key] == nil then
            entry[key] = tonumber(value) or value
        end
    end
    if entry.time and entry.item_id then
        return entry
    end
end

-- Trade Prince's purchase log read back, oldest first. factions: the saved data's faction table
-- (realm and faction -> {sniper_log = {lines}}). which: another log of the same format
-- ('sniper_deal_log', the deal log); the purchase log when not given.
function M.log_entries(factions, which)
    return copied_entries(factions, which or 'sniper_log', parse_line)
end

-- In game, the purchase log of the realm and faction played, for what the tabs show of it: the Sell
-- tab's purchases and break-even, the mailbox's made and the Deals tab's Bought today. Its lines are in
-- the order of the purchases (a realm's stray log is sorted in when it is merged: main.lua,
-- merge_store), so a reader of the newest ones stops at the first older line.
-- Each answer is worked out again only when the log changed: its length, or its last line (a full log
-- keeps its length).
function M.purchase_log()
    local data = tp.faction_data
    local log = type(data) == 'table' and data.sniper_log
    return type(log) == 'table' and log or empty
end
local function log_changed(log, seen)
    return seen.log ~= log or seen.n ~= #log or seen.last ~= log[#log]
end
local function log_seen(log, seen)
    seen.log, seen.n, seen.last = log, #log, log[#log]
end

-- what a purchase cost in all: what was paid, where the line keeps it (since 0.6.2), else its price
-- each times its units
function M.cost(entry)
    return entry.paid or (entry.price or 0) * (entry.quantity or 1)
end

-- The purchases of the last PURCHASE_DAYS, the newest first, each line's fields (parse_line); a line
-- without a price is left out. The newest of each item is kept by its ID as they are read (the Sell
-- tab asks it for every item in the bags each time its bag list is filled: newest_purchase).
M.PURCHASE_DAYS = 14
local recent, newest, recent_seen = {}, {}, {}
function M.recent_purchases()
    local log = purchase_log()
    if log_changed(log, recent_seen) then
        log_seen(log, recent_seen)
        recent, newest = {}, {}
        local since = now_time() - PURCHASE_DAYS * 86400
        for i = #log, 1, -1 do
            local entry = parse_line(log[i])
            if entry and entry.time < since then
                break
            elseif entry and (entry.price or 0) > 0 then
                recent[#recent + 1] = entry
                newest[entry.item_id] = newest[entry.item_id] or entry
            end
        end
    end
    return recent
end

-- the newest purchase of an item among recent_purchases, or nil
function M.newest_purchase(item_id)
    recent_purchases()
    return newest[item_id]
end

-- What was bought since a time (seconds, as time gives): the units, what they cost (cost) and the
-- units of them the tag called Good. A purchase the auction house did not confirm in time is left out:
-- it may not have gone through, and the ledger says once its mail is read. Read from the newest line
-- back to the first before since, and again only when the log or since changed.
local since_units, since_cost, since_good, since_seen = 0, 0, 0, {}
function M.bought_since(since)
    local log = purchase_log()
    if not log_changed(log, since_seen) and since_seen.since == since then
        return since_units, since_cost, since_good
    end
    log_seen(log, since_seen)
    since_seen.since = since
    since_units, since_cost, since_good = 0, 0, 0
    for i = #log, 1, -1 do
        local entry = parse_line(log[i])
        if entry and entry.time < since then
            break
        elseif entry and not entry.unconfirmed then
            local units = entry.quantity or 1
            since_units, since_cost = since_units + units, since_cost + cost(entry)
            if entry.verdict == 'buy' then
                since_good = since_good + units
            end
        end
    end
    return since_units, since_cost, since_good
end

-- What became of a deal the Sniper found (a line of the deal log, tabs/deals/deal_log.lua), in a word:
--   'taken'     gone before it could have run out: bought by someone, or taken down by its seller
--               (the auction house does not say which)
--   'gone'      gone, and it may have run out
--   'still'     still the cheapest of its item three days on: nobody wanted it at that price
--   'undercut'  a cheaper one sits under it: whether this one sold cannot be seen from the item list
--   'reposted'  (since 2026-11-25) taken down and listed again cheaper: not taken, not demand
--               (tabs/deals/deal_log.lua, reposted). Lines before it have none: such ends are among
--               their 'taken' and 'undercut'.
--   'bought'    the player bought it
--   nil         not known: lost from sight, or (lines before 2026-11-24) still listed when the game
--               closed, which was a quarter of an hour after it was found at the middle
-- A line from before 2026-11-24 has no left_min; its step of time left then counts as the least the
-- addon takes a step for when the game does not say (LEFT_LEAST; util/info.lua, time_left_least).
LEFT_LEAST = {0, 30 * 60, 2 * 3600, 12 * 3600}
function M.deal_fate(entry)
    local outcome = entry.outcome
    if entry.mine and outcome == 'gone' then
        return 'bought' -- the player took part of it: its end says nothing about other buyers
    elseif outcome == 'gone' then
        local least = entry.left_min or LEFT_LEAST[entry.left or 0] or 0
        return (entry.after or math.huge) < least and 'taken' or 'gone'
    elseif outcome == 'still' or outcome == 'undercut' or outcome == 'reposted' or outcome == 'bought' then
        return outcome
    end
end

-- a found deal went: gone from the auction house within day seconds of being found (not bought by you)
local function went_within(entry, day)
    return entry.outcome == 'gone' and (entry.after or math.huge) <= day
end

-- How long a listing is known to have stayed after it was found, in seconds: to the last round that
-- saw it as the cheapest of its item. A line from before 2026-11-24 has no such field (nor a key): one
-- written while its listing was still there ('open', 'undercut') stayed until it was written.
local function stayed(entry)
    if entry.seen or entry.key then
        return entry.seen or 0
    end
    return (entry.outcome == 'open' or entry.outcome == 'undercut') and entry.after or 0
end

-- The share of listings taken within a time of being found, allowing for the ones that stopped being
-- watched before it (a /reload, a purchase by the player, a cheaper one above them): each counts for
-- as long as it was watched and no longer (the Kaplan-Meier estimate). Counting such a deal as "not
-- taken", or leaving it out, both give a wrong share: the first too low, the second too high.
-- times: {seconds, taken or not} of each listing, sorted by seconds. Returns the share, how many were
-- seen taken by then, and how many were still watched after it (what the share rests on).
local function taken_within(times, horizon)
    local staying, left, taken, i = 1, #times, 0, 1
    while i <= #times and times[i][1] <= horizon do
        local at, went, dropped = times[i][1], 0, 0
        while i <= #times and times[i][1] == at do
            if times[i][2] then went = went + 1 else dropped = dropped + 1 end
            i = i + 1
        end
        if went > 0 then
            staying = staying * (1 - went / left)
        end
        taken, left = taken + went, left - went - dropped
    end
    return 1 - staying, taken, left
end

-- The deal log in groups (group_of: an entry's group, nil to leave it out). Per group:
--   found, and by deal_fate: taken, gone (may have run out), still, undercut, reposted, bought, unknown
--   horizons   for each of HORIZONS (ten minutes, an hour, a day): share, the share taken within it
--              (taken_within); taken, how many were seen taken by then; on, how many were still
--              watched after it
--   wait_middle   the middle of how long the taken ones lasted at most
-- In the order given, else the most found first.
HORIZONS = {10 * 60, 3600, 24 * 3600}
function fate_report(entries, group_of, order)
    local by, keys = {}, {}
    for _, entry in ipairs(entries or {}) do
        local key = group_of(entry)
        if key ~= nil then
            local group = by[key]
            if not group then
                group = {key = key, found = 0, taken = 0, gone = 0, still = 0, undercut = 0, reposted = 0, bought = 0, unknown = 0, waits = {}, times = {}}
                by[key], keys[#keys + 1] = group, key
            end
            group.found = group.found + 1
            local fate = deal_fate(entry)
            group[fate or 'unknown'] = group[fate or 'unknown'] + 1
            if fate == 'taken' then
                group.waits[#group.waits + 1] = entry.after
                group.times[#group.times + 1] = {entry.after, true}
            else
                group.times[#group.times + 1] = {stayed(entry), false}
            end
        end
    end
    if not order then
        table.sort(keys, function(a, b)
            if by[a].found ~= by[b].found then return by[a].found > by[b].found end
            return tostring(a) < tostring(b)
        end)
    end
    local out = {}
    for _, key in ipairs(order or keys) do
        local group = by[key]
        if group then
            table.sort(group.waits)
            group.wait_middle = group.waits[math.floor((#group.waits + 1) / 2)]
            -- (at one moment the ones taken come before the ones that stopped being watched)
            table.sort(group.times, function(a, b)
                if a[1] ~= b[1] then return a[1] < b[1] end
                return a[2] and not b[2]
            end)
            group.horizons = {}
            for i, seconds in ipairs(HORIZONS) do
                local share, taken, on = taken_within(group.times, seconds)
                group.horizons[i] = {seconds = seconds, share = share, taken = taken, on = on}
            end
            group.times = nil
            out[#out + 1] = group
        end
    end
    return out
end

-- a near miss: logged for the comparison, never shown as a deal (tabs/deals/core.lua, check_near)
local function near_miss(entry)
    return entry.shown == 0
end

-- By tag: Good, Maybe, Skip, no tag, and the near misses as a group of their own.
DEAL_TAGS = {'buy', 'slow', 'skip', 'none', 'near'}
function M.deal_report(entries)
    return fate_report(entries, function(entry)
        return near_miss(entry) and 'near' or entry.verdict ~= '' and entry.verdict or 'none'
    end, DEAL_TAGS)
end

-- By the Trust number (lines since the evening of 2026-11-24 keep it as score; the trust of the
-- lines before was on another scale and is left out): in the bands the verdict is read from, each
-- in two, and the deals that do not pay.
SCORE_BANDS = {{85, '85 and over'}, {70, '70 to 84'}, {55, '55 to 69'}, {40, '40 to 54'}, {20, '20 to 39'}, {1, 'under 20'}, {0, 'does not pay'}}
function M.score_band(score)
    for _, band in ipairs(SCORE_BANDS) do
        if score >= band[1] then
            return band[2]
        end
    end
end
SCORE_ORDER = {}
for i, band in ipairs(SCORE_BANDS) do
    SCORE_ORDER[i] = band[2]
end
function M.level_report(entries)
    return fate_report(entries, function(entry)
        if entry.score and not near_miss(entry) then
            return score_band(entry.score)
        end
    end, SCORE_ORDER)
end

-- By any one field of the shown deals (reason: why a deal was not Good; kind: how it pays)
function M.field_report(entries, field)
    return fate_report(entries, function(entry)
        if not near_miss(entry) then
            return entry[field]
        end
    end)
end

-- 2026-11-23 (step 8 of the 0.3 plan): Trust, decided by data. Forever Profiteer scores a deal
-- 100 less fixed penalties (Code, its Scanning/Analyzer.lua, read for the approach only;
-- docs/rivals/forever-profiteer.md).
-- The same is worked out here from what the deal log kept of each deal, to see whether
-- such a score picks the deals that go better than the tags do. Its penalties the log has nothing for
-- (days of history, the week's trends, the price's age, every house's average) are left out. Nothing
-- in the game shows it: it is shown only if this test says it ranks deals better.
TRUST_HIGH, TRUST_LOW = 75, 45
-- Fast deals with a known end before the comparison says anything. It sets as many deals picked by the
-- score beside them, and two shares of about a half from n deals each differ by chance by up to
-- 2.8 x sqrt(.25 x 2 / n): 10 points at n = 400, 19 at the 56 of 2026-11-24 (when "52% against 57%"
-- was printed as if it said something; the plan's 300 deals in all was too few).
TRUST_MIN_DEALS = 400
function M.trust_score(entry)
    local score, daily = 100, entry.daily
    if entry.sale == nil and daily == nil then
        score = score - 30 -- no sales data
    elseif (daily or 0) <= 0 then
        score = score - 35
    elseif daily < 1 then
        score = score - 15
    end
    if daily and daily > 0 and entry.listed and entry.listed / daily > 30 then
        score = score - 15 -- over 30 days of supply listed
    end
    if entry.rate then
        if entry.rate < .3 then score = score - 20 elseif entry.rate < .5 then score = score - 10 end
    end
    if entry.resale and entry.price and entry.price > 0 then
        local margin = (entry.resale - entry.price) / entry.price
        if margin > 5 then score = score - 35 elseif margin > 2 then score = score - 15 end
    end
    return math.max(0, score)
end
function M.trust_band(score)
    return score >= TRUST_HIGH and 'high' or score >= TRUST_LOW and 'med' or 'low'
end

-- Per Trust band, as deal_report per tag; and the test: the Good deals against as many deals
-- picked by the score (the highest first, the larger profit first among equals), each with the share
-- that went within a day. Deals the player bought, or still open, are left out of the test.
TRUST_BANDS = {'high', 'med', 'low'}
function M.trust_report(entries, day)
    day = day or 86400
    local bands, judged = {}, {}
    for _, key in ipairs(TRUST_BANDS) do
        bands[key] = {key = key, seen = 0, went = 0}
    end
    for _, entry in ipairs(entries or {}) do
        local score = trust_score(entry)
        local went = went_within(entry, day)
        local band = bands[trust_band(score)]
        band.seen = band.seen + 1
        band.went = band.went + (went and 1 or 0)
        -- (the ones whose end was seen, a repost as one that did not go; near misses were never tagged for the player)
        if (entry.outcome == 'gone' or entry.outcome == 'still' or entry.outcome == 'undercut' or entry.outcome == 'reposted') and not near_miss(entry) then
            judged[#judged + 1] = {score = score, profit = entry.profit or 0, went = went, buy = entry.verdict == 'buy'}
        end
    end
    local out = {bands = {}, judged = #judged}
    for _, key in ipairs(TRUST_BANDS) do
        local band = bands[key]
        band.went_share = band.seen > 0 and band.went / band.seen or nil
        out.bands[#out.bands + 1] = band
    end
    local tags = {count = 0, went = 0}
    for _, deal in ipairs(judged) do
        if deal.buy then
            tags.count, tags.went = tags.count + 1, tags.went + (deal.went and 1 or 0)
        end
    end
    table.sort(judged, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.profit > b.profit
    end)
    local trust = {count = tags.count, went = 0}
    for i = 1, tags.count do
        trust.went = trust.went + (judged[i].went and 1 or 0)
    end
    tags.share = tags.count > 0 and tags.went / tags.count or nil
    trust.share = trust.count > 0 and trust.went / trust.count or nil
    out.tags, out.trust = tags, trust
    return out
end

-- The post log: one line of text for each auction the player posted, written by core/posts.lua
-- with post_line and read back here with post_entries. Fields apart by ";" in the order of
-- POST_FIELDS: when, the item, how many, the buyout for one (0 for an auction with a bid only), the
-- duration as the game numbers it (1, 2, 3), and since 2026-11-27 the deposit the posting cost in all, as
-- the game worked it out then (left off when it could not, as on every line before: read as nil). A posting
-- that runs out or is cancelled keeps it (lost_deposits). Since 0.10 (roadmap 0.7 item 3) the house it went up at, in
-- the ledger's letters (core/ledger.lua, house_word): A or H for the faction's, N for Blackwater's
-- (core/posts.lua, by core/outcomes.lua's open_house); a line without it, every one from before, reads as the
-- faction's (house_of). After an empty deposit where the game did not say it: "time;id;quantity;price;duration;;N".
-- Since 0.11 (decision 40) which of your characters posted it (who), so a lot's units come off its holder's
-- (core/held.lua); a line without it, every one from before, is anyone's.
POST_FIELDS = {'time', 'id', 'quantity', 'price', 'duration', 'deposit', 'house', 'who'}
function M.post_line(when, id, quantity, price, duration, deposit, house, who)
    local fields = {when, id, quantity or 1, price or 0, duration or 0}
    for i, value in ipairs(fields) do
        fields[i] = string.format('%.0f', tonumber(value) or 0)
    end
    fields[6] = tonumber(deposit) and string.format('%.0f', tonumber(deposit)) or ''
    fields[7] = type(house) == 'string' and string.match(house, '^%u$') or ''
    fields[8] = type(who) == 'string' and string.gsub(who, ';', '') or ''
    -- (the empty ones at the end left off, as on every line before: one without either reads as it always did)
    while fields[#fields] == '' do
        fields[#fields] = nil
    end
    return table.concat(fields, ';')
end

-- the post log read back, oldest first: {time, id, quantity, price, duration, deposit, house}, house in
-- core/outcomes.lua's words ('faction' or 'neutral': house_of). factions: the saved data's faction table, as for
-- log_entries (realm and faction -> {post_log = {lines}}).
-- one line of the post log read back, or nil for a line that is not one
function M.parse_post_line(line)
    local entry, i = {}, 0
    for value in string.gmatch(tostring(line) .. ';', '([^;]*);') do
        i = i + 1
        local name = POST_FIELDS[i]
        if name == 'house' then
            entry.house = value
        elseif name == 'who' then
            entry.who = value ~= '' and value or nil
        elseif name then
            entry[name] = tonumber(value)
        end
    end
    entry.house = house_of(entry.house)
    if entry.time and entry.id then
        return entry
    end
end
function M.post_entries(factions)
    return copied_entries(factions, 'post_log', parse_post_line)
end
-- one post log's entries (read_log), in the log's order: shared, to read only
function M.read_posts(log)
    return read_log(log, parse_post_line)
end

-- How long an auction runs, by the duration the post log keeps (the game's 1 to 3: core/posts.lua): the client's own
-- labels in game (util/info.lua, duration_hours); outside it, where that module is not loaded, Forever's 2, 8 and 24
-- hours (Seen: the Sell tab's choices, as util/info.lua's own stand-in says)
local info = require 'tp.util.info'
DURATION_HOURS = {2, 8, 24}
local function hours_of(duration)
    return info.duration_hours and info.duration_hours(duration) or DURATION_HOURS[duration]
end

-- Trade Prince 0.11.3 (the owner, 2026-12-07: "Make sure we have core definitions of what constitutes each value and
-- that those are shared across the addon"): which posting an auction that came back unsold was, the one rule for every
-- place that counts the deposit it lost (lost_deposits here, for Results and the mailbox; core/held.lua, whose lots get
-- the units back; core/deposits.lua, what a cancel loses). An auction that ran out ends when its duration is over after
-- it was posted, and its mail comes then (Seen 2026-12-07 in the owner's ledger and post log: of 414 expiries with a
-- posting of theirs in the log, 405 came within a minute of that posting's time and duration, every one within
-- ENDS_WITHIN), so it is the posting of its item that fell due at its time. Until 0.11.3 Results took the newest
-- posting before it and the lots the oldest still out: of the 406 this rule places, the newest was another posting 20
-- times (one with another deposit, 10s 67c) and the oldest 79 times (34 with another deposit, 1g 75s 13c in all). One cancelled was
-- still up then: of those, the newest (12 of 12 in the log agree with any other rule). Either way at the house its mail
-- names (core/ledger.lua, house_word; either when it names none) and with the units left out of what came back before
-- (a posting whose units all came back is not chosen again: the ledger holds the odd mail twice, a few minutes apart,
-- and its twin then fits nothing, where the newest rule charged it another posting's deposit).
--   e     the end: {kind ('expired' or 'cancelled'), time, id, quantity, house (the ledger's letter or 'faction' /
--         'neutral'), each (its buyout each, for an auction still up: only the postings at it; core/deposits.lua)}
--   list  the item's postings oldest first, each {post (post_entries'), left (its units not yet come back)}
-- Returns the entry of list, or nil when none fits (a posting from before the log, or a mail seen twice).
M.ENDS_WITHIN = 15 * 60
function M.ended_posting(e, list)
    local units = e.quantity or 1
    local house = e.house and house_of(e.house)
    local best, gap
    for _, p in ipairs(list or {}) do
        local post = p.post
        local hours = hours_of(post.duration)
        if post.time <= e.time and p.left >= units and (not house or post.house == house) and hours
            and (not e.each or math.floor(post.price or 0) == math.floor(e.each + .5)) then
            local due = post.time + hours * 3600
            if e.kind == 'cancelled' then
                if due + ENDS_WITHIN >= e.time and (not best or post.time >= best.post.time) then
                    best = p
                end
            else
                local off = math.abs(due - e.time)
                if off <= ENDS_WITHIN and (not gap or off < gap) then
                    best, gap = p, off
                end
            end
        end
    end
    return best
end

-- The deposits learned a unit, as lost_deposits and core/deposits.lua look them up for an end without its posting:
-- {faction = by price key, neutral = by price key, faction_item = by item ID, neutral_item = by item ID} (the ledger
-- keeps a plain item's ID alone, and gear's ending since 0.10: an ending's learned deposit stands in for its item's)
function M.learned_deposits(learned, learned_neutral)
    local function by_item(kept)
        local each_of = {}
        for key, each in pairs(kept or {}) do
            local id, rest = string.match(tostring(key), '^(%d+):(.*)$')
            id = tonumber(id)
            if id and type(each) == 'number' and (rest == '0' or not each_of[id]) then
                each_of[id] = each
            end
        end
        return each_of
    end
    return {faction = learned or {}, neutral = learned_neutral or {}, faction_item = by_item(learned), neutral_item = by_item(learned_neutral)}
end

-- What an end lost in deposit, the one count (lost_deposits; the mailbox and the Auctions tab through it): its posting's
-- own deposit, its share for the units (found: ended_posting's), else the one learned for that many units at its house
-- (learned: learned_deposits'), else nil. The learned one in core/deposits.lua's order (per_unit: the price key at its
-- house, then at the other at NEUTRAL_DEPOSIT_TIMES), then by the item where the price key was not learned. A deposit
-- learned is the Sell tab's last, at the duration chosen then: an estimate, off on 144 of 366 expiries whose posting kept
-- its own (Seen 2026-12-07, the owner's post log: by 12g 28s in all, mostly over, each posted at another duration than
-- the one last shown, a deposit 4 times as much at 8 hours as at 2 and 3 times at 24 as at 8).
function M.end_deposit(e, found, learned)
    local units = e.quantity or 1
    if found and found.post.deposit then
        return math.floor(found.post.deposit * units / math.max(1, found.post.quantity or 1) + .5)
    end
    local house = e.house and house_of(e.house) or 'faction'
    local other = house == 'neutral' and 'faction' or 'neutral'
    local times = house == 'neutral' and NEUTRAL_DEPOSIT_TIMES or 1 / NEUTRAL_DEPOSIT_TIMES
    local key = e.key or e.ending and e.id .. ':' .. e.ending
    learned = learned or {}
    local each = key and learned[house] and learned[house][key]
    if not each and key and learned[other] and learned[other][key] then
        each = learned[other][key] * times
    end
    if not each then
        each = learned[house .. '_item'] and learned[house .. '_item'][e.id]
    end
    if not each and learned[other .. '_item'] and learned[other .. '_item'][e.id] then
        each = learned[other .. '_item'][e.id] * times
    end
    return each and math.ceil(each * units) or nil
end

-- Trade Prince (2026-11-27, the owner, of two battle axes undercut with a steep deposit: "if we don't factor this
-- in, we might get the impression that our resell deals are making us a lot of gold when in reality a lot is lost
-- in deposits from expired / cancelled auctions"): the deposit each auction that ran out or was cancelled kept.
-- One that ran out loses it (Seen 2026-11-25, E4: its mail brings no money); one cancelled too (Code: Blizzard's
-- dialog, "Canceling this auction will cost you your deposit"; Seen 2026-12-07: the one cancel in the owner's ledger
-- that kept its mail's money brought none). ends: the ledger's expired and cancelled records, oldest first; posts:
-- post_entries; learned: the deposit a unit the Sell tab learned at the faction's house, by price key
-- (core/deposits.lua; saved_deposits), and learned_neutral the same at Blackwater's. Each end is given
--   deposit   what it lost (end_deposit): its posting's (ended_posting), its share of its deposit, else the one learned
--   posted    when that posting went up, where it was found
-- By house since 0.10 (roadmap 0.7 item 3): an end whose mail names its house is matched to the postings at that house
-- only, and given that house's learned deposit; one whose mail names none (a ledger line from before 2026-11-25) to a
-- posting at either, and the faction's learned deposit. Returns ends.
function M.lost_deposits(ends, posts, learned, learned_neutral)
    local by_id = {}
    for _, post in ipairs(posts or {}) do
        by_id[post.id] = by_id[post.id] or {}
        table.insert(by_id[post.id], {post = post, left = post.quantity or 1})
    end
    local each_of = learned_deposits(learned, learned_neutral)
    for _, e in ipairs(ends or {}) do
        local found = ended_posting(e, by_id[e.id])
        e.posted = nil
        if found then
            found.left = found.left - (e.quantity or 1)
            e.posted = found.post.time
        end
        e.deposit = end_deposit(e, found, each_of)
    end
    return ends
end

-- the deposits learned a unit at a house ('faction' when not given, or 'neutral'), by price key, every realm and
-- faction's (core/deposits.lua keeps them per realm and faction: the faction's house's as faction_data.deposits,
-- Blackwater's as deposits_neutral)
function M.saved_deposits(factions, house)
    local out = {}
    local field = house == 'neutral' and 'deposits_neutral' or 'deposits'
    for _, faction in pairs(type(factions) == 'table' and factions or {}) do
        local kept = type(faction) == 'table' and faction[field]
        for key, each in pairs(type(kept) == 'table' and kept or {}) do
            if type(each) == 'number' and out[key] == nil then
                out[key] = each
            end
        end
    end
    return out
end

-- The auctions that ended without selling, oldest first, with the deposit each lost (lost_deposits): for match.
function M.ended_auctions(factions)
    local ends = ledger_records(factions, 'expired')
    for _, e in ipairs(ledger_records(factions, 'cancelled')) do
        ends[#ends + 1] = e
    end
    table.sort(ends, by_time)
    return lost_deposits(ends, post_entries(factions), saved_deposits(factions), saved_deposits(factions, 'neutral'))
end

-- Puts purchases and sales together. buys, sales: from ledger_records (TSM's records until 2026-11-25);
-- log: from log_entries.
--
-- Tags: a log line claims the records of the same item within TAG_WINDOW seconds, nearest first,
-- up to the quantity it logged (one purchase of trade goods can be several records, one a seller;
-- two purchases a minute apart must not both claim the same records). A log line that finds no
-- record becomes a purchase itself: its mail has not been read yet.
--
-- A line marked unconfirmed was written when the auction house had not answered the purchase in
-- time. Such a purchase often goes through all the same, and until 2026-11-18 it then had no line
-- and so no tag. The line names the tag of a record the ledger has at that price, after the other lines
-- took theirs; without a record nothing was bought, and it is never a purchase by itself.
--
-- Sales: each is taken from the oldest purchase of that item still unsold and made before the sale
-- (first bought, first sold).
--
-- pending: sales the ledger cannot have yet, the player's own auctions that sold with the money still
-- in the mail (the ledger records a sale when the mailbox is read), as {id, quantity, price after the
-- cut, time, house: whose cut, 'faction' or 'neutral'}. They are matched after the ledger's, and counted in a
-- purchase's pending as well as its sold.
--
-- ends (since 2026-11-27): the auctions that ran out or were cancelled, with the deposit each lost
-- (ended_auctions). Each is charged, as a sale is taken, to the oldest purchases of the item still unsold
-- when it ended and bought before it went up; the sales and the ends in the order they happened.
--
-- Returns the purchases, oldest first, each with:
--   tag     'buy', 'slow', 'skip', 'none' (from the Sniper, without a tag) or nil (not from the Sniper)
--   resale, predicted   the price the tag said to post at (named_price: nil for a deal not to be
--           resold here), and the profit per item it expected
--   sold, received, wait   units sold, copper received for them after the cut, seconds they took
--   gross   copper they sold for before the cut, at whichever house each sold (sold_each; since 0.10)
--   quick   the units among sold that sold within RESALE_SECONDS of the purchase
--   day     the units among sold that sold within SETTLE (a day) of the purchase: what the Results
--           tab's "In a day" counts (0.6.2)
--   sold_time   when the newest of its sales was (for one in the mail: the time it was given, now);
--           nil while none of it has sold
--   pending the units among sold whose money is still in the mail
--   lost, ended   deposits lost on its postings that ran out or were cancelled (copper), and how many of its
--           units those postings held; lost_unknown: of those units, how many lost a deposit not known
--   steps   each of its sales and deposits lost, {time, what it made (less for a deposit), the sale or the end}
--   name    the item's name, when the log has it
--   score, doubts, key   the Trust number, the doubts counted and the deal's key, when the log has
--           them (since 2026-11-24): what the resale report groups by (resale_report)
-- How a purchase pays, as the log keeps it: 'resell' (at the normal house), 'blackwater' (at Blackwater's), 'vendor',
-- 'disenchant'. Lines before 2026-11-24 have no kind: their why says it.
function M.kind_of(entry)
    return entry.kind or (entry.why == 'vendor' or entry.why == 'disenchant' or entry.why == 'blackwater') and entry.why or 'resell'
end

-- The price a purchase's deal named to post at (a log line's resale); nil when it was not to be
-- resold at the normal house: a vendor, disenchant or Blackwater deal, whose resale is another value.
-- The resale side counts by it (a lot's plan, core/held.lua, has the price named at either house).
function M.named_price(entry)
    return kind_of(entry) == 'resell' and entry.resale or nil
end

function M.match(buys, sales, log, pending, ends)
    local by_item = {}
    local function add(buy)
        buy.sold, buy.received, buy.wait, buy.pending, buy.quick, buy.day, buy.gross = 0, 0, 0, 0, 0, 0, 0
        buy.lost, buy.ended, buy.lost_unknown, buy.batches = 0, 0, 0, {}
        -- (each sale's and each deposit lost's moment, what it made and its record, for the profit over time,
        -- profit_steps, and what a mail made, mail_made)
        buy.steps = {}
        by_item[buy.id] = by_item[buy.id] or {}
        table.insert(by_item[buy.id], buy)
    end
    for _, buy in ipairs(buys or {}) do
        if buy.price then
            add(buy)
        end
    end
    local unsaved = {}
    -- what a log line says of a purchase: its tag and what the tag expected
    local function tag(buy, entry)
        buy.tag = entry.verdict ~= '' and entry.verdict or 'none'
        buy.resale, buy.predicted, buy.basis, buy.name = named_price(entry), entry.profit, entry.basis, entry.name
        buy.score, buy.doubts, buy.key = entry.score, entry.doubts, entry.key
        return buy
    end
    local function claim(entry, late)
        local near = {}
        for _, buy in ipairs(by_item[entry.item_id] or {}) do
            if buy.tag == nil and math.abs(buy.time - entry.time) <= TAG_WINDOW and (not late or buy.price == entry.price) then
                near[#near + 1] = buy
            end
        end
        table.sort(near, function(a, b) return math.abs(a.time - entry.time) < math.abs(b.time - entry.time) end)
        local claimed = 0
        for _, buy in ipairs(near) do
            if claimed >= (entry.quantity or 1) then break end
            tag(buy, entry)
            claimed = claimed + buy.quantity
        end
        return claimed
    end
    -- (a purchase whose mail is not read yet costs what its line says it cost, cost: a lot bought across prices is
    -- more than its cheapest price each, as the Sell tab and Post all count it; 0.11.3, where its price each counted)
    for _, entry in ipairs(log or {}) do
        if not entry.unconfirmed and claim(entry) == 0 and entry.price then
            local units = entry.quantity or 1
            unsaved[#unsaved + 1] = tag({id = entry.item_id, quantity = units, price = cost(entry) / math.max(1, units), time = entry.time, unsaved = true}, entry)
        end
    end
    for _, entry in ipairs(log or {}) do
        if entry.unconfirmed then
            claim(entry, true)
        end
    end
    for _, buy in ipairs(unsaved) do
        add(buy)
    end
    for _, list in pairs(by_item) do
        table.sort(list, by_time)
    end
    local function take(sale, in_the_mail)
        local left = sale.quantity
        for _, buy in ipairs(by_item[sale.id] or {}) do
            if left <= 0 then break end
            local open = buy.quantity - buy.sold
            if open > 0 and buy.time <= sale.time and sale.price then
                local units = math.min(open, left)
                buy.sold = buy.sold + units
                buy.received = buy.received + units * sale.price
                buy.gross = buy.gross + units * sold_each(sale)
                buy.wait = buy.wait + units * (sale.time - buy.time)
                if sale.time - buy.time <= RESALE_SECONDS then
                    buy.quick = buy.quick + units
                end
                if sale.time - buy.time <= SETTLE then
                    buy.day = buy.day + units
                end
                buy.sold_time = math.max(buy.sold_time or 0, sale.time)
                buy.steps[#buy.steps + 1] = {sale.time, units * (sale.price - buy.price), sale}
                if in_the_mail then
                    buy.pending = buy.pending + units
                end
                left = left - units
            end
        end
    end
    -- an auction that ran out or was cancelled: its deposit, charged to what was still held then. Units posted
    -- together (the same moment: ended.posted, else when it ended) end once each: two axes posted side by side
    -- and run out are the two purchases', not the first one's twice (buy.batches). Each purchase's share in whole
    -- copper, a step down at the moment it ended (0.11.3: the profit over time ends at Made, profit_steps)
    local function lose(ended)
        local quantity = math.max(1, ended.quantity or 1)
        local left = quantity
        local batch = ended.posted or ended.time
        for _, buy in ipairs(by_item[ended.id] or {}) do
            if left <= 0 then break end
            local open = buy.quantity - buy.sold - (buy.batches[batch] or 0)
            if open > 0 and buy.time <= batch then
                local units = math.min(open, left)
                buy.batches[batch] = (buy.batches[batch] or 0) + units
                buy.ended = buy.ended + units
                if ended.deposit then
                    local share = math.floor(ended.deposit * units / quantity + .5)
                    buy.lost = buy.lost + share
                    buy.steps[#buy.steps + 1] = {ended.time, -share, ended}
                else
                    buy.lost_unknown = buy.lost_unknown + units
                end
                left = left - units
            end
        end
    end
    -- the sales and the ends in the order they happened (an end charges the units unsold at that moment)
    local events = {}
    for i, sale in ipairs(sales or {}) do
        events[#events + 1] = {time = sale.time, n = i, sale = sale}
    end
    for i, ended in ipairs(ends or {}) do
        events[#events + 1] = {time = ended.time, n = #(sales or {}) + i, ended = ended}
    end
    table.sort(events, function(a, b)
        if a.time ~= b.time then return a.time < b.time end
        return a.n < b.n
    end)
    for _, event in ipairs(events) do
        if event.sale then take(event.sale) else lose(event.ended) end
    end
    for _, sale in ipairs(pending or {}) do
        take(sale, true)
    end
    local out = {}
    for _, list in pairs(by_item) do
        for _, buy in ipairs(list) do
            out[#out + 1] = buy
        end
    end
    table.sort(out, by_time)
    return out
end

-- Totals over a set of purchases:
--   bought, sold, unsold      units (pending: those of sold whose money is still in the mail)
--   resale, resale_named      the price the tags said to post at, summed, and over how many units
--   spent                     paid for all of them
--   lost, ended, lost_unknown deposits lost on their postings that ran out or were cancelled, the units those
--                             held, and of them how many lost a deposit not known (match; since 2026-11-27)
--   profit                    received for what sold, less what those cost (after the cut), less every
--                             deposit lost (lost: on what sold and what is still held, as it was paid);
--                             before_deposits the same without them
--   tied_up                   paid for what has not sold
--   wait                      seconds waited, summed over the units sold
--   predicted, predicted_units   the profit the tags expected, summed, and over how many units
--   predicted_sold, predicted_sold_units   the same over the units that sold: what to set beside
--                             the profit made (what was expected of everything bought, beside what
--                             the sold part made, compares two different sets of purchases)
--   settled_bought, settled_sold   units bought at least SETTLE before now, and how many of those
--                             sold. Only with now (seconds, as time gives): the share sold says
--                             little about what was bought an hour ago
--   settled_day               of settled_bought, how many sold within SETTLE of being bought
--   resale_gap, resale_units  how far the price they sold at (before the cut) was from the price
--                             the tag named, summed, and over how many units
function M.totals(purchases, now)
    local t = {purchases = 0, bought = 0, sold = 0, pending = 0, spent = 0, cost_of_sold = 0, received = 0, wait = 0, predicted = 0, predicted_units = 0, resale_gap = 0, resale_units = 0, resale = 0, resale_named = 0,
        predicted_sold = 0, predicted_sold_units = 0, settled_bought = 0, settled_sold = 0, settled_day = 0, lost = 0, ended = 0, lost_unknown = 0}
    for _, buy in ipairs(purchases) do
        t.purchases = t.purchases + 1
        t.bought = t.bought + buy.quantity
        t.sold = t.sold + buy.sold
        t.pending = t.pending + (buy.pending or 0)
        t.spent = t.spent + buy.quantity * buy.price
        if buy.resale then
            -- the price the tags named, over the units they named it for
            t.resale = t.resale + buy.quantity * buy.resale
            t.resale_named = t.resale_named + buy.quantity
        end
        t.cost_of_sold = t.cost_of_sold + buy.sold * buy.price
        t.received = t.received + buy.received
        t.lost, t.ended, t.lost_unknown = t.lost + (buy.lost or 0), t.ended + (buy.ended or 0), t.lost_unknown + (buy.lost_unknown or 0)
        t.wait = t.wait + buy.wait
        if buy.predicted then
            t.predicted = t.predicted + buy.quantity * buy.predicted
            t.predicted_units = t.predicted_units + buy.quantity
            t.predicted_sold = t.predicted_sold + buy.sold * buy.predicted
            t.predicted_sold_units = t.predicted_sold_units + buy.sold
        end
        if now and now - buy.time >= SETTLE then
            t.settled_bought = t.settled_bought + buy.quantity
            t.settled_sold = t.settled_sold + buy.sold
            t.settled_day = t.settled_day + (buy.day or 0)
        end
        if buy.resale and buy.sold > 0 then
            t.resale_gap = t.resale_gap + buy.gross - buy.sold * buy.resale
            t.resale_units = t.resale_units + buy.sold
        end
    end
    t.lost = math.floor(t.lost + .5)
    t.before_deposits = t.received - t.cost_of_sold
    t.profit = t.before_deposits - t.lost
    t.unsold = t.bought - t.sold
    t.tied_up = t.spent - t.cost_of_sold
    -- What the tab and the tool both show, divided out once (nil when there is nothing to divide
    -- by; they had each their own divisions, and had come to disagree):
    --   sold_share     of what is a day old, the share that sold (0 to 1)
    --   day_share      of what is a day old, the share that sold within a day of being bought: the
    --                  Results tab's "In a day" (0.6.2; sold_share counts a sale of any day after)
    --   expected_each, made_each   per unit sold: what the tags expected, and what was made
    --   wait_each      seconds a sold unit took
    --   paid_each, got_each        per unit bought, and per unit sold after the cut
    --   said_each      what the tags expected per unit, of everything bought
    --   named_each     the price the tags said to post at, per unit
    t.sold_share = per(t.settled_sold, t.settled_bought)
    t.day_share = per(t.settled_day, t.settled_bought)
    t.expected_each = per(t.predicted_sold, t.predicted_sold_units)
    t.made_each = per(t.profit, t.sold)
    t.wait_each = per(t.wait, t.sold)
    t.paid_each = per(t.spent, t.bought)
    t.got_each = per(t.received, t.sold)
    t.said_each = per(t.predicted, t.predicted_units)
    t.named_each = per(t.resale, t.resale_named)
    return t
end

-- the purchases grouped by tag, in the order to read them: {key, totals}. key is the tag, or
-- 'other' for what was not bought from the Sniper ('watch': the watch list's, in lines before 2026-11-26).
TAG_ORDER = {'buy', 'slow', 'skip', 'none', 'watch', 'other'}
function M.by_tag(purchases, now)
    local groups = {}
    for _, buy in ipairs(purchases) do
        local key = buy.tag or 'other'
        groups[key] = groups[key] or {}
        table.insert(groups[key], buy)
    end
    local out = {}
    for _, key in ipairs(TAG_ORDER) do
        if groups[key] then
            out[#out + 1] = {key = key, totals = totals(groups[key], now)}
        end
    end
    return out
end

-- The purchases grouped by item, the newest purchase first: {id, key, name, time, first, listed,
-- sold_time, totals}.
-- One row an item (two rows for an item bought once from the Sniper and once elsewhere read as a
-- purchase counted twice). key is the tag its Sniper purchases had, 'mixed' when they had
-- different ones, 'other' when none was from the Sniper.
--   time, first   when the newest and the oldest of its purchases were made
--   listed        when the item was last posted, from posts (post_entries): the newest post of the
--                 item made at or after the oldest of these purchases. nil when there is none on
--                 record, which is so for everything posted before Trade Prince kept the post log.
--   sold_time     when the newest sale of these purchases was; nil while none has sold
function M.by_item(purchases, posts)
    local posted = {}
    for _, post in ipairs(posts or {}) do
        if not posted[post.id] or post.time > posted[post.id] then
            posted[post.id] = post.time
        end
    end
    local groups, order = {}, {}
    for i = #purchases, 1, -1 do
        local buy = purchases[i]
        local group = groups[buy.id]
        if not group then
            group = {id = buy.id, time = buy.time, first = buy.time, list = {}}
            groups[buy.id] = group
            order[#order + 1] = buy.id
        end
        group.name = group.name or buy.name
        group.first = math.min(group.first, buy.time)
        if buy.sold_time and (not group.sold_time or buy.sold_time > group.sold_time) then
            group.sold_time = buy.sold_time
        end
        if buy.tag then
            group.key = (group.key == nil or group.key == buy.tag) and buy.tag or 'mixed'
        end
        table.insert(group.list, buy)
    end
    local out = {}
    for _, id in ipairs(order) do
        local group = groups[id]
        out[#out + 1] = {
            id = group.id, key = group.key or 'other', name = group.name, time = group.time, first = group.first,
            listed = posted[id] and posted[id] >= group.first and posted[id] or nil,
            sold_time = group.sold_time, totals = totals(group.list),
        }
    end
    return out
end

-- the order to sort tags in, as by_item names them: Good, Maybe, Skip, no tag, mixed, not from
-- the Sniper
M.TAG_RANK = {buy = 1, slow = 2, skip = 3, none = 4, mixed = 5, other = 6}

-- The purchases of one kind: 'sniper' for what was bought from the Sniper, with or without a tag,
-- 'other' for everything else bought at the auction house. Any other value: all of them.
function M.filter(purchases, which)
    if which ~= 'sniper' and which ~= 'other' then
        return purchases
    end
    local out = {}
    for _, buy in ipairs(purchases) do
        if (buy.tag ~= nil) == (which == 'sniper') then
            out[#out + 1] = buy
        end
    end
    return out
end

-- The purchases bought at or after since (seconds, as time gives), in their order; all of them when
-- since is nil. The Results tab's period (the owner, 2026-11-26: "if we do 7 days filter the 'best
-- flips', 'losses' etc. should also only be from those 7 days"): a purchase is in a period by when it
-- was bought, and its sales count with it whenever they came. match puts the purchases and sales
-- together over the whole ledger first, so a sale is taken from the oldest purchase it can be, in the
-- period or not, and a period never moves a sale onto another purchase.
function M.in_period(purchases, since)
    if not since then
        return purchases
    end
    local out = {}
    for _, buy in ipairs(purchases) do
        if buy.time >= since then
            out[#out + 1] = buy
        end
    end
    return out
end

-- the purchases made from the Sniper, with or without a tag: what the headline sums. Hides, cloth
-- and anything else bought at the auction house are not flips, and "holding 1,274" was mostly
-- leather long since made into bracers (2026-11-18).
function M.from_sniper(purchases)
    return filter(purchases, 'sniper')
end

-- The market log (tabs/deals/deal_log.lua: "time;key;cheapest;units;lowest since", cheapest 0 when
-- none is listed) of every realm and faction, by the deal's key, oldest first: {time, cheapest}.
-- ponytail: one realm's key is read as another's; per realm and faction if the owner plays several.
-- Made again only when a market log changed (read_log's test: the table, its first, its length and its last line); the
-- Results tab's reading spent 20 of its 34 ms here on the owner's 16,479 lines (logs_bench, 2026-12-08). Shared: read
-- it, never write into it.
local function parse_market_line(line)
    local t, key, cheapest = string.match(line, '^(%d+);(.+);(%d+);%d+;%-?%d+$')
    if t then
        return {time = tonumber(t), key = key, cheapest = tonumber(cheapest)}
    end
end
local market_seen, market_by = {}, nil
function M.market_index(factions)
    local logs = {}
    for _, faction in pairs(type(factions) == 'table' and factions or {}) do
        local lines = type(faction) == 'table' and faction.sniper_market_log
        if type(lines) == 'table' then
            logs[#logs + 1] = lines
        end
    end
    local same = market_by ~= nil and #logs == #market_seen
    for i, lines in ipairs(logs) do
        local seen = market_seen[i]
        same = same and seen.log == lines and seen.n == #lines and seen.first == lines[1] and seen.last == lines[#lines]
    end
    if same then
        return market_by
    end
    local by = {}
    market_seen = {}
    for i, lines in ipairs(logs) do
        market_seen[i] = {log = lines, n = #lines, first = lines[1], last = lines[#lines]}
        for _, at in ipairs(read_log(lines, parse_market_line)) do
            by[at.key] = by[at.key] or {}
            table.insert(by[at.key], at)
        end
    end
    for _, list in pairs(by) do
        table.sort(list, by_time)
    end
    market_by = by
    return by
end

-- Whether the price named came back within BACK_SECONDS of the purchase made at from: true once the
-- market log has the item listed at it or above, or none listed (a listing at the price named would
-- have been the cheapest); false once that time is over with the item seen and never so; nil while
-- it is not over, or when the item was not followed then (no line). ponytail: a line says where the
-- item stood when the Sniper looked; while it was not looking nothing is known (the round log says
-- when it was), so "false" can rest on a short look.
local function named_back(lines, from, named, now)
    local seen
    for _, at in ipairs(lines or {}) do
        if at.time > from + BACK_SECONDS then
            break
        elseif at.time >= from then
            if at.cheapest == 0 or at.cheapest >= named then
                return true
            end
            seen = true
        end
    end
    if seen and now - from >= BACK_SECONDS then
        return false
    end
end
M.named_back = named_back

-- one group of the resale report: its sums, and what they come to (resale_shares)
local function resale_group(key)
    return {key = key, bought = 0, settled = 0, quick = 0, sold = 0, wait = 0, named = 0, got = 0, posted = 0, posted_named = 0, back = 0, judged = 0,
        promised = 0, promised_units = 0}
end
local function resale_add(group, buy, now)
    group.bought = group.bought + buy.quantity
    group.sold, group.wait = group.sold + buy.sold, group.wait + buy.wait
    if now - buy.time >= RESALE_SECONDS then
        group.settled, group.quick = group.settled + buy.quantity, group.quick + buy.quick
        -- the promise (0.10, item 19): the Trust number given when bought, the chance in 100 that it sells within the
        -- same two days, over the same units
        if buy.score then
            group.promised, group.promised_units = group.promised + buy.score * buy.quantity, group.promised_units + buy.quantity
        end
    end
    if (buy.resale or 0) > 0 then
        if buy.sold > 0 then
            group.named = group.named + buy.sold * buy.resale
            group.got = group.got + buy.gross
        end
        if buy.posted then
            group.posted = group.posted + buy.quantity * buy.posted
            group.posted_named = group.posted_named + buy.quantity * buy.resale
        end
    end
    if buy.back ~= nil then
        group.judged = group.judged + 1
        group.back = group.back + (buy.back and 1 or 0)
    end
end
local function resale_shares(group)
    group.quick_share = per(group.quick, group.settled)
    group.promise = per(group.promised, group.promised_units)
    group.wait_each = per(group.wait, group.sold)
    group.sold_vs_named = per(group.got, group.named)
    group.posted_vs_named = per(group.posted, group.posted_named)
    group.back_share = per(group.back, group.judged)
    return group
end

-- The profit over time (0.10, item 19: "profit over time where gold on hand stood"): every sale and every deposit lost
-- of these purchases (from match: buy.steps) from since on, in order, each step the profit so far, {time, total}; and
-- the lowest and highest the total stood at (0 among them: the line starts there). What a sale made is what it brought
-- after the cut, less what it cost; a deposit lost is a step down at the moment its auction ended. So the line ends at
-- the Made figure (totals' profit) of the same purchases (0.11.3, the owner, 2026-12-07: "core definitions of what
-- constitutes each value ... shared across the addon"): until then deposits were not steps, and the line's Profit stood
-- above Made by every deposit lost (Seen 2026-12-07 on the owner's Deals purchases: 438g 60s against 398g 24s, all
-- days; 315g 90s against 293g 81s, the last 7).
function M.profit_steps(purchases, since)
    local events = {}
    for _, buy in ipairs(purchases or {}) do
        for _, sale in ipairs(buy.steps or {}) do
            if not since or sale[1] >= since then
                events[#events + 1] = sale
            end
        end
    end
    table.sort(events, function(a, b) return a[1] < b[1] end)
    local steps, total, low, high = {}, 0, 0, 0
    for i, sale in ipairs(events) do
        total = total + sale[2]
        steps[i] = {sale[1], total}
        low, high = math.min(low, total), math.max(high, total)
    end
    return steps, low, high
end
-- the total of steps at t: the last step at or before it (0 before the first)
function M.profit_at(steps, t)
    local lo, hi, found = 1, #steps, 0
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        if steps[mid][1] <= t then
            found, lo = steps[mid][2], mid + 1
        else
            hi = mid - 1
        end
    end
    return found
end

-- The resale side (docs/roadmap.md, 0.3 item 3): what the Deals tab's purchases did once bought,
-- by tag, by the Trust number when bought (SCORE_BANDS) and by each doubt counted. "Taken" in the deal
-- log says someone wanted a listing; this says whether the price named was had. purchases: from match;
-- posts: post_entries; market: market_index; now: seconds, as time gives. Each purchase from the
-- Deals tab is given posted (the price it was first listed at after it was bought, by the post log)
-- and back (named_back). Returns {tags, bands, doubts}: tags and bands lists of groups, each with
--   bought, settled, quick   units; those bought at least RESALE_SECONDS ago, and how many of those
--                     sold within RESALE_SECONDS (quick_share: the share)
--   sold, wait_each   units sold, and the seconds one took
--   sold_vs_named     what they sold for (before the cut) against the price named: 1 is at it
--   posted_vs_named   what they were first listed at against the price named
--   back, judged      purchases whose price named came back, of those that can say (back_share)
-- and doubts a list of {key = the doubt, with, without}: the same groups over the purchases with a
-- Trust number that had that doubt and that did not. What a reweighing of DOUBTS
-- (tabs/deals/core.lua) reads; tools/results.lua says how.
RESALE_TAGS = {'buy', 'slow', 'skip', 'none'}
function M.resale_report(purchases, posts, market, now)
    local posted_by = {}
    for _, post in ipairs(posts or {}) do
        if (post.price or 0) > 0 then
            posted_by[post.id] = posted_by[post.id] or {}
            table.insert(posted_by[post.id], post)
        end
    end
    local tags, bands, scored, kinds, seen = {}, {}, {}, {}, {}
    for _, buy in ipairs(purchases or {}) do
        if buy.tag then
            buy.posted = nil
            for _, post in ipairs(posted_by[buy.id] or {}) do
                if post.time >= buy.time then
                    buy.posted = post.price
                    break
                end
            end
            buy.back = nil
            if buy.key and (buy.resale or 0) > 0 then
                buy.back = named_back((market or {})[tostring(buy.key)], buy.time, buy.resale, now)
            end
            tags[buy.tag] = tags[buy.tag] or resale_group(buy.tag)
            resale_add(tags[buy.tag], buy, now)
            if buy.score then
                local band = score_band(buy.score)
                bands[band] = bands[band] or resale_group(band)
                resale_add(bands[band], buy, now)
                scored[#scored + 1] = buy
                for kind in string.gmatch(tostring(buy.doubts or ''), '[^+]+') do
                    if not seen[kind] then
                        seen[kind], kinds[#kinds + 1] = true, kind
                    end
                end
            end
        end
    end
    local out = {tags = {}, bands = {}, doubts = {}}
    for _, key in ipairs(RESALE_TAGS) do
        out.tags[#out.tags + 1] = tags[key] and resale_shares(tags[key])
    end
    for _, key in ipairs(SCORE_ORDER) do
        out.bands[#out.bands + 1] = bands[key] and resale_shares(bands[key])
    end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do
        local with, without = resale_group(kind), resale_group(kind)
        for _, buy in ipairs(scored) do
            local had = string.find('+' .. tostring(buy.doubts or '') .. '+', '+' .. kind .. '+', 1, true)
            resale_add(had and with or without, buy, now)
        end
        out.doubts[#out.doubts + 1] = {key = kind, with = resale_shares(with), without = resale_shares(without)}
    end
    return out
end

-- In game: the purchases as of now, from the ledger and the purchase log, and what they rest on:
--   ledger  whether the ledger has anything yet (the mailbox read since 2026-11-25, or TSM's history)
--   buys, sales, logged   how many records of each kind
--   posts   the post log (post_entries), for by_item
--   market  the market log (market_index), for resale_report
-- pending: the player's sold auctions whose money is still in the mail (see match). All of them, every
-- period: in_period keeps a period's (the Results tab asks for them anew with each period chosen,
-- without reading the ledger again).
function M.current(pending)
    local factions = tp.saved_stores and tp.saved_stores('faction') -- (every faction's: the account's pooled)
    local log = log_entries(factions)
    local buys, sales = ledger_records(factions, 'bought'), ledger_records(factions, 'sold')
    return match(buys, sales, log, pending, ended_auctions(factions)), {ledger = #buys + #sales > 0, buys = #buys, sales = #sales, logged = #log, posts = post_entries(factions),
        market = market_index(factions)}
end

-- A sale's price each after the cut as the ledger keeps it, from its mail (core/ledger.lua, read_mailbox): what the
-- invoice's amount less its cut comes to a unit, to the copper
function M.sale_each(amount, cut, quantity)
    return math.floor(((amount or 0) - (cut or 0)) / math.max(1, quantity or 1) + .5)
end

-- Trade Prince 0.11.3 (the owner, 2026-12-07: "They should not implement these definitions in parallel but should both
-- derive directly from a shared core implementation"): what each auction mail in the box made, as Results counts it,
-- for the mailbox (gui/mailbox.lua). rows: the box's (core/ledger.lua, mailbox). Returns {[row] = {made, deals,
-- deposit}}, for the rows the ledger has a line of:
--   made, deals   what the units of it bought on the Deals tab made, and whether any were (match: a sale is taken from
--                 the oldest purchase of the item still unsold, at what that cost; a deposit lost is borne by what was
--                 held when it ended); made is less for a deposit
--   deposit       for an auction that came back, the deposit it lost (lost_deposits), whatever it was bought as
-- Until 0.11.3 the mailbox took a sale against the newest Deals purchase of the item, at its cheapest price each, and an
-- expiry's deposit as the one the Sell tab last showed: on the owner's ledger (Seen 2026-12-07), of 420 sales it called
-- a flip 32 that Results did not (sold from what was not bought on the Deals tab, or after those had sold) and another
-- 19 made 7g 02s apart from what Results counts; of 366 expiries 144 lost another deposit than it said. A mail is found
-- by its line's kind, item, units and price each, within MAIL_SECONDS of its time (the ledger's line is its first
-- reading, core/ledger.lua: SAME_SECONDS). Worked out from the saved data once the ledger, the purchase log or the post
-- log changed (a Results reading, current's, a few tens of milliseconds), not at each reading of the box. A deposit the
-- Sell tab learns meanwhile counts from the next change, for an end without its posting in the log only.
MAIL_SECONDS = 180
local mail_seen, mail_lines = {}, {}
local function mail_key(kind, id, quantity, price)
    return kind .. ';' .. tostring(id) .. ';' .. tostring(quantity or 1) .. ';' .. tostring(price or '')
end
local function mail_lines_now()
    local data = tp.faction_data
    data = type(data) == 'table' and data or empty
    local ledger, log, posts = data.ledger or empty, data.sniper_log or empty, data.post_log or empty
    local s = mail_seen
    if s.ledger == ledger and s.nl == #ledger and s.last == ledger[#ledger] and s.log == log and s.nlog == #log and s.lastlog == log[#log]
        and s.posts == posts and s.np == #posts and s.lastp == posts[#posts] then
        return mail_lines
    end
    s.ledger, s.nl, s.last, s.log, s.nlog, s.lastlog = ledger, #ledger, ledger[#ledger], log, #log, log[#log]
    s.posts, s.np, s.lastp = posts, #posts, posts[#posts]
    local factions = tp.saved_stores and tp.saved_stores('faction')
    local ends, sales = ended_auctions(factions), ledger_records(factions, 'sold')
    local made = {}
    for _, buy in ipairs(match(ledger_records(factions, 'bought'), sales, log_entries(factions), nil, ends)) do
        if buy.tag then
            for _, step in ipairs(buy.steps) do
                made[step[3]] = (made[step[3]] or 0) + step[2]
            end
        end
    end
    mail_lines = {}
    local function add(record, line)
        local key = mail_key(record.kind, record.id, record.quantity, record.price)
        mail_lines[key] = mail_lines[key] or {}
        line.time, line.made, line.deals = record.time, made[record], made[record] ~= nil
        table.insert(mail_lines[key], line)
    end
    for _, sale in ipairs(sales) do
        add(sale, {})
    end
    for _, e in ipairs(ends) do
        add(e, {deposit = e.deposit})
    end
    return mail_lines
end
function M.mail_made(rows)
    local out, taken = {}, {}
    for _, mail in ipairs(rows or empty) do
        local kind = mail.kind
        if mail.id and (kind == 'sold' or kind == 'expired' or kind == 'cancelled') then
            local price = kind == 'sold' and sale_each(mail.amount, mail.cut, mail.quantity) or nil
            local best, gap
            for _, line in ipairs(mail_lines_now()[mail_key(kind, mail.id, mail.quantity, price)] or empty) do
                local off = math.abs(line.time - (mail.time or line.time))
                if not taken[line] and off <= MAIL_SECONDS and (not gap or off < gap) then
                    best, gap = line, off
                end
            end
            if best then
                taken[best] = true
                out[mail] = best
            end
        end
    end
    return out
end
