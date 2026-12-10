select(2, ...) 'tp.tabs.deals'

local tp = require 'tp'
local info = require 'tp.util.info'
local results = require 'tp.core.results'
local log_rows = require 'tp.util.log_rows'
local price_layer = require 'tp.core.price' -- (whether our data is in use: the report's words)

-- Trade Prince: the deal log. What the Sniper finds, and what becomes of it, kept so that the tags,
-- the Trust number and the gate can be set from data. Three logs,
-- each a list of lines in the saved data, per realm and faction; tools/results.lua reads them, and
-- tools/collect.sh keeps them outside the game before the oldest lines go.
--
-- 1. sniper_deal_log: one line for each listing found, written when its end is seen. Since 0.12.0 a row under the log's
--    header (util/log_rows.lua: the fields named once, at its top), before it a line that named each field; an old
--    saved file's lines are turned into rows at login, every value kept. The line holds
--    what was known when it was found (the purchase log's fields: core/results.lua, LOG_EXTRAS) and:
--      outcome  'gone'      no longer the cheapest of its item, nor under a cheaper one: bought, taken
--                           down by its seller, or run out
--               'bought'    the player bought it
--               'still'     the cheapest of its item WATCH_SECONDS after it was found
--               'undercut'  a cheaper one sits under it at that time: its own end cannot be seen
--               'reposted'  (since 2026-11-25) a cheaper one came while its item's units listed held:
--                           taken down and listed again cheaper, as like as not, so not demand (repost)
--               'lost'      no round could say for LOST_SECONDS (the Sniper watched something else)
--               'open'      lines before 2026-11-24 only: still listed when the game closed
--      seen, after   seconds from when it was found to the last round that saw it as the cheapest, and
--               to the round that saw its end: it happened between the two
--      under    seconds to the first round that saw a cheaper one, when one came
--      left, left_min   its time left when found, and the least that is in seconds: one gone sooner
--               than left_min cannot have run out (core/results.lua, deal_fate)
--    A listing is watched until its end is seen, across /reload and logout: what is still watched is
--    saved (sniper_watch) and taken up again. Until 2026-11-24 a /reload wrote every watched deal as
--    'open' and forgot it: 589 of the first 695 lines, a quarter of an hour after they were found.
--    Whether a listing is still there is read from the item list of each round, which costs nothing:
--    the cheapest price of its item, against the price it was found at.
--
-- 2. sniper_market_log: where the item of each deal stands, for WATCH_SECONDS after it was found:
--    "time;key;cheapest price;units listed;lowest price since the line before" (0;0 when none is
--    listed). At most one line an item every FOLLOW_GAP seconds, and only when something changed. It
--    answers what the deal log cannot: would one posted at the price the row named have sold?
--
-- 3. sniper_round_log: when the Sniper was looking, "start;end;rounds;scope" for each stretch of
--    rounds: between the lines of an item in the market log, nothing changed while it was watched,
--    and nothing is known while it was not.
--
-- 4. sniper_round_facts (since 2026-11-26): one line a round that got its item list, what it did:
--    "start;scope;ending;lists;items;list seconds;list requests;possible;opened;found;open seconds;seconds"
--      start      time when it began
--      ending     'done' (every possible deal opened), 'budget' (OPEN_SECONDS ran out: the rest waited for
--                 the next round), 'partial' (a list came in part, or the throttle stopped it), 'stopped'
--                 (stopped before its end: Pause, a purchase, a gear deal selected, the tab closed)
--      lists, items   how many item lists it read (one for the whole house) and the items on them
--      list seconds, list requests   what reading them took: how long the item list takes on Forever is
--                 Unknown until these say (core.lua, OPEN_SECONDS)
--      possible, opened, found   possible deals on the lists, how many were opened, and the new deals
--      open seconds, seconds     what opening took, and the whole round
--    tools/results.lua prints what they add up to.
--
-- Listings that only pass a looser bar (near misses: tabs/deals/core.lua, check_near) are logged and
-- followed the same way, with shown = 0. Nothing here is shown in the game or asks the auction house
-- for anything.
WATCH_SECONDS = 3 * 24 * 3600
LOST_SECONDS = 7 * 24 * 3600
-- the market log: a new price at most this often an item; a change of the units listed alone, at most
-- every UNITS_GAP (the units of a busy trade good change every round)
FOLLOW_GAP = 10 * 60
UNITS_GAP = 30 * 60
-- rounds this far apart, or over another scope, are another stretch
STRETCH_GAP = 5 * 60
-- The deal log is trimmed in the game, before the saved file is written at logout, so whatever a session
-- logs past this is lost before tools/collect.sh can keep it. 3000 until 2026-11-26, when a 12-minute
-- session wrote 522 lines (Seen 2026-11-26): an hour or so of rounds. 10000 holds about 3.5 hours at that pace; a row is
-- about 330 bytes (a line that named its fields, 660), so about 3.3 MB of the saved file (measured 2026-12-08). Nothing
-- in the game reads it back, only counts it.
DEAL_LOG_MAX = 10000
MARKET_LOG_MAX = 15000
ROUND_LOG_MAX = 400
ROUND_FACTS_MAX = 500 -- (a line is about 70 bytes; at a round a minute or two, a few evenings of play)
-- A log one line over its most is cut to this share of it in one sweep, in place: a full log of 10,000 deal lines moves
-- its lines once every 1,000 written, where dropping the oldest one at a time would move them all for every line, and
-- it never holds more than its most (until 0.12.0 a tenth more before a sweep: 10,883 deal lines and 16,479 market lines
-- in the owner's saved file, 2026-12-08). The owner, 2026-12-08: "maybe also improve performance, speed, overhead".
KEEP = .9
-- listings watched at once; over it the oldest is let go as lost
WATCH_MAX = 3000

-- The listings watched, by their item's key and price. Each is its line as it was when found, ready to
-- be saved, and the little that changes while it is watched (STATE, written behind the line): about
-- 0.7 KB a listing, where its fields kept as a table took 3 (measured 2026-11-24, 3,000 watched).
--   line, key, price, time, scope   what was known when it was found
--   size    how many were listed at its price when it was found (the line's at_price), for repost
--   round   the round during which its auctions were last read (that round's item list is older than
--           the read, and says nothing about it: a listing posted after the list arrived would count
--           as gone at once)
local open = {}
local watched = 0
local STATE = {'left_last', 'units', 'units_last', 'seen', 'under', 'mine'}
-- the round under way, by number, and when it began
local serial, began = 0, nil
-- the items followed, by key: {till, scope, at, price, units, low, now_at, now_price, now_units}
local follow = {}
-- the stretch of rounds under way: {start, last, rounds, scope}
local stretch
local loaded

-- a scope's id as the logs keep it (a pinned search's has ";" in it, which parts a line's fields)
local function scope_word(id)
    return id and (gsub(id, ';', ',')) or nil
end

local function saved_data()
    return tp.faction_data
end

-- a line at the end of a log; one over max, the oldest go in one sweep, down to KEEP of max. A header stays first
-- (util/log_rows.lua), and the log stays the same table.
local function add_line(name, line, max)
    local data = saved_data()
    local log = data[name]
    if type(log) ~= 'table' then
        log = {}
        data[name] = log
    end
    local last = #log + 1
    log[last] = line
    local first = log_rows.is_header(log[1]) and 2 or 1
    if last - first + 1 > max then
        local keep = floor(max * KEEP)
        local from = last - keep + 1
        for i = 0, keep - 1 do
            log[first + i] = log[from + i]
        end
        for i = last, first + keep, -1 do
            log[i] = nil
        end
    end
end

-- The deal log's header, read from its first line and kept while that line is the same. The log is made rows under one
-- header first where it is not (util/log_rows.lua, convert): at login (LOADED), or here should anything have put old
-- lines in since.
local header, header_line
local function deal_header()
    local data = saved_data()
    local log = type(data.sniper_deal_log) == 'table' and data.sniper_deal_log or {}
    if not (header and log[1] == header_line) then
        if not log_rows.whole(log) or #log == 0 then
            log = log_rows.convert(log)
        end
        header, header_line = log_rows.read_header(log[1]), log[1]
    end
    data.sniper_deal_log = log
    return header, log
end

-- a line of the deal log written as a row (util/log_rows.lua); as it is in the rare case a row cannot hold it exactly
local function add_deal(line)
    local header, log = deal_header()
    local size = #header.names
    local row = log_rows.as_row(line, header)
    if #header.names > size then
        header_line = log_rows.header_line(header)
        log[1] = header_line
    end
    add_line('sniper_deal_log', row or line, DEAL_LOG_MAX)
end

-- what was saved of the watches and the followed items at the last logout or /reload, taken up once
local function load()
    if loaded or not saved_data() then
        return loaded
    end
    loaded = true
    local data = saved_data()
    for _, line in ipairs(type(data.sniper_watch) == 'table' and data.sniper_watch or empty) do
        local fields = results.parse_line(line)
        local id = fields and type(fields.key) == 'string' and fields.price and fields.key .. '@' .. fields.price
        if id and not open[id] then
            local watch = {key = fields.key, price = fields.price, time = fields.time, scope = fields.scope, cat = fields.cat, quality = fields.quality, size = fields.at_price}
            for _, name in ipairs(STATE) do
                watch[name], fields[name] = fields[name], nil
            end
            watch.line = results.log_line(fields)
            open[id], watched = watch, watched + 1
        end
    end
    for _, line in ipairs(type(data.sniper_follow) == 'table' and data.sniper_follow or empty) do
        -- (the category and quality came on 2026-11-24, with Watch as a set: a line without them reads the same)
        local till, key, scope, at, price, units, cat, quality = strmatch(line, '^(%d+);([^;]*);([^;]*);(%d+);(%-?%d+);(%d+);?([^;]*);?(%d*)$')
        if till then
            follow[key] = {till = tonumber(till), scope = scope ~= '' and scope or nil, at = tonumber(at) > 0 and tonumber(at) or nil,
                price = tonumber(price) >= 0 and tonumber(price) or nil, units = tonumber(units), cat = cat ~= '' and cat or nil, quality = tonumber(quality)}
        end
    end
    data.sniper_watch, data.sniper_follow = nil, nil
    return true
end

-- a watch as a line: its line when found, what changed since, and its end when it has one
local function watch_line(watch, outcome, now)
    local parts = {watch.line}
    for _, name in ipairs(STATE) do
        if watch[name] ~= nil then
            parts[#parts + 1] = name .. '=' .. watch[name]
        end
    end
    if outcome then
        parts[#parts + 1] = 'outcome=' .. outcome
        parts[#parts + 1] = 'after=' .. max(0, now - watch.time)
    end
    return table.concat(parts, ';')
end

local function close(id, outcome, now)
    local watch = open[id]
    open[id], watched = nil, watched - 1
    add_deal(watch_line(watch, outcome, now))
end

-- where a followed item stands, as a line of the market log; the next line counts from it
local function log_point(key, item, at, price, units, low)
    -- (prices with %.0f, never %d: the game's %d stops at 32 bits, and a listing can ask 999,999,999,999 copper, Seen
    -- 2026-11-27: "integer overflow attempting to store 999999999999"; the same digits as %d gave)
    add_line('sniper_market_log', format('%d;%s;%.0f;%d;%.0f', at, key, price, units, low), MARKET_LOG_MAX)
    item.at, item.price, item.units, item.low = at, price, units, nil
end

local function follow_item(key, scope, now, cat, quality)
    local item = follow[key]
    if not item then
        item = {}
        follow[key] = item
    end
    item.till, item.scope, item.cat, item.quality = now + WATCH_SECONDS, scope, cat, quality
end

-- A listing found (check_item), or one read again at the price it was found at, which stays one
-- observation. near: a near miss (check_near), never shown. was: the lowest price of its item as the
-- Sniper last judged it (nil: not judged before in this visit); listed: how many of the item the
-- round's list had. With rounds, the rounds run in a row before this one, they say whether the
-- listing is new: found in a first round (rounds 0) it may have been there for hours, and those are
-- the ones nobody wanted; found later, at less than its item cost a round ago, it was posted since.
function M.deal_seen(record, same, now, near, was, listed)
    local key = record.deal_key
    if not key or not load() then
        return
    end
    now = now or time()
    local price = ceil(record.unit_buyout_price)
    local id = key .. '@' .. price
    local watch = open[id]
    if watch then
        watch.round = serial
        watch.left_last, watch.seen = record.duration, max(0, now - watch.time)
        return
    end
    local fields = log_fields(record, 1, now)
    fields.scope = scope_word(record.deal_scope)
    fields.shown = near and 0 or nil
    fields.left, fields.left_min = record.duration, info.time_left_least(record.duration)
    fields.was = was
    fields.cat = record.deal_class -- the category its round asked for, when it asked for one (scope_covers)
    fields.rounds = stretch and stretch.scope == fields.scope and now - stretch.last <= STRETCH_GAP and stretch.rounds or 0
    open[id], watched = {line = results.log_line(fields), key = key, price = price, time = now, scope = fields.scope, cat = fields.cat, quality = fields.quality,
        round = serial, units = listed, size = fields.at_price}, watched + 1
    follow_item(key, fields.scope, now, fields.cat, fields.quality)
    if watched > WATCH_MAX then
        local oldest
        for other, entry in pairs(open) do
            if not oldest or entry.time < open[oldest].time then
                oldest = other
            end
        end
        close(oldest, 'lost', now)
    end
end

-- The player bought from a watched listing (log_purchase): a listing the player took part of says
-- nothing about other buyers
function M.deal_bought_some(record, quantity)
    local watch = record.deal_key and open[record.deal_key .. '@' .. ceil(record.unit_buyout_price)]
    if watch then
        watch.mine = (watch.mine or 0) + (quantity or 1)
    end
end

-- A deal marked gone (set_gone). Only the player's own purchase is written here: whether a listing
-- left the auction house is for the rounds to say (deal_round), since a deal is also marked gone when
-- it stops passing the settings while its listing stays.
function M.deal_went(deal, now)
    local id = deal.deal_key and deal.deal_key .. '@' .. ceil(deal.unit_buyout_price)
    if id and open[id] and deal.deal_bought then
        close(id, 'bought', now or time())
    end
end

-- A round begins (start_round): its number, for deal_round
function M.deal_round_started(now)
    serial, began = serial + 1, now or time()
    return serial
end

-- Trade Prince (2026-11-25, roadmap 0.3 item 4): a repost. Forever Profiteer stopped counting a cancel and
-- repost as a sale (0.4.29); on our deal log such ends looked like 17% of the trade goods "taken" and
-- 3% of the gear (docs/roadmap.md). A cheaper listing came, the first round that saw one, while its item's units listed held:
-- had this one stayed, the units would have grown by the new listing's; had it been bought, they would
-- have dropped by its own. So it went and came back cheaper. Held: changed by less than half of what
-- was listed at its price (size) since the last round that saw it as the cheapest; for one piece of
-- gear, not at all. Its seller's name would settle it, and the item list does not give it: a sale
-- and a new listing of the same size by someone else read the same (the collector has the same
-- limit, tools/data/collect.py).
local function reposted(watch, now_units)
    local before = watch.units_last or watch.units
    return watch.size and before and now_units and 2 * abs(now_units - before) < watch.size or false
end

-- After a round that got its whole item list. seen: the cheapest price of each item on it; units: how
-- many of it are listed; scope_id: what the round watched (an item missing from a narrow round is not
-- gone); of_round: the round's number.
function M.deal_round(seen, units, scope_id, of_round, now)
    if not load() then
        return
    end
    now = now or time()
    local scope = scope_word(scope_id)
    for id, watch in pairs(open) do
        local age = now - watch.time
        if watch.round ~= of_round then
            local cheapest = seen[watch.key]
            if cheapest == watch.price then
                watch.seen, watch.units_last = age, units[watch.key]
                watch.units = watch.units or units[watch.key]
                if age >= WATCH_SECONDS then
                    close(id, 'still', now)
                end
            elseif cheapest and cheapest < watch.price and not watch.under and reposted(watch, units[watch.key]) then
                close(id, 'reposted', now)
            elseif cheapest and cheapest < watch.price then
                watch.under = watch.under or age
                if age >= WATCH_SECONDS then
                    close(id, 'undercut', now)
                end
            elseif cheapest or not watch.scope or scope_covers(scope, watch.scope, watch.cat, watch.quality) then
                close(id, 'gone', now)
            elseif age >= LOST_SECONDS then
                close(id, 'lost', now)
            end
        end
    end
    for key, item in pairs(follow) do
        if now >= item.till then
            follow[key] = nil
        else
            local cheapest = seen[key]
            if cheapest or not item.scope or scope_covers(scope, item.scope, item.cat, item.quality) then
                cheapest = cheapest or 0
                local count = cheapest > 0 and units[key] or 0
                item.now_at, item.now_price, item.now_units = now, cheapest, count
                item.low = min(item.low or cheapest, cheapest)
                local moved = cheapest ~= item.price
                if (moved or count ~= item.units) and (not item.at or now - item.at >= (moved and FOLLOW_GAP or UNITS_GAP)) then
                    log_point(key, item, now, cheapest, count, item.low)
                end
            end
        end
    end
    local data = saved_data()
    local log = data.sniper_round_log
    if stretch and stretch.scope == scope and now - stretch.last <= STRETCH_GAP and type(log) == 'table' and log[#log] == stretch.line then
        stretch.last, stretch.rounds = now, stretch.rounds + 1
        stretch.line = format('%d;%d;%d;%s', stretch.start, stretch.last, stretch.rounds, scope or 'all:1')
        log[#log] = stretch.line
    else
        stretch = {start = min(began or now, now), last = now, rounds = 1, scope = scope}
        stretch.line = format('%d;%d;%d;%s', stretch.start, stretch.last, stretch.rounds, scope or 'all:1')
        add_line('sniper_round_log', stretch.line, ROUND_LOG_MAX)
    end
end

-- A round ended (core.lua, end_round): its line of the round facts. run: the round (this_round's fields);
-- scope_id: what it watched. Its line as written is kept on it (run.line), for /prince log.
function M.round_facts(run, scope_id)
    run.line = format('%d;%s;%s;%d;%d;%.1f;%d;%d;%d;%d;%.1f;%.1f', run.at or time(), scope_word(scope_id) or 'all:1', run.ending or 'done',
        run.queries or 0, run.items or 0, run.list_seconds or 0, run.list_requests or 0, run.possible or 0, run.opened or 0, run.found or 0,
        run.open_seconds or 0, run.seconds or 0)
    add_line('sniper_round_facts', run.line, ROUND_FACTS_MAX)
end

-- A line of the round facts read back, by name; nil for one that is not
ROUND_FIELDS = {'start', 'scope', 'ending', 'lists', 'items', 'list_seconds', 'list_requests', 'possible', 'opened', 'found', 'open_seconds', 'seconds'}
function M.parse_round_facts(line)
    if type(line) ~= 'string' then
        return
    end
    local fields, i = {}, 0
    for part in string.gmatch(line .. ';', '([^;]*);') do
        i = i + 1
        local name = ROUND_FIELDS[i]
        if name then
            fields[name] = (name == 'scope' or name == 'ending') and part or tonumber(part)
        end
    end
    return fields.start and fields.seconds and fields or nil
end

-- The last round in words, for /prince log: "Last round (done): 29023 items read in 35.2 s over 58
-- requests; 312 possible deals, 60 opened in 45.0 s, 2 new deals; 81.0 s in all."
function M.round_facts_text(run)
    local f = run and parse_round_facts(run.line)
    if not f then
        return 'No round has ended yet in this session.'
    end
    return format('Last round (%s): %d items read in %.1f s over %d requests; %d possible deals, %d opened in %.1f s, %d new deals; %.1f s in all.',
        f.ending, f.items, f.list_seconds, f.list_requests, f.possible, f.opened, f.open_seconds, f.found, f.seconds)
end

-- The game is closing or reloading: what is still watched and followed is saved, to be taken up at
-- the next login. Where an item stood at the last round is written first, when the pause between
-- lines held it back.
function M.deal_log_save()
    if not load() then
        return
    end
    local data = saved_data()
    local watches, followed = {}, {}
    for _, watch in pairs(open) do
        watches[#watches + 1] = watch_line(watch)
    end
    for key, item in pairs(follow) do
        if item.now_at and (item.now_price ~= item.price or item.now_units ~= item.units) then
            log_point(key, item, item.now_at, item.now_price, item.now_units, item.low or item.now_price)
        end
        followed[#followed + 1] = format('%d;%s;%s;%d;%.0f;%d;%s;%s', item.till, key, item.scope or '', item.at or 0, item.price or -1, item.units or 0,
            item.cat or '', item.quality and tostring(item.quality) or '')
    end
    -- (in the order of their times, as every saved log is: main.lua, merge_store)
    sort(watches, function(a, b) return (tonumber(strmatch(a, '^%d+')) or 0) < (tonumber(strmatch(b, '^%d+')) or 0) end)
    sort(followed)
    data.sniper_watch, data.sniper_follow = watches, followed
end

-- how many listings are watched, how many items followed, and the lines kept of the four logs
function M.deal_log_counts()
    load()
    local data = saved_data() or empty
    return watched, tp.size(follow), log_rows.count(data.sniper_deal_log or empty), #(data.sniper_market_log or empty), #(data.sniper_round_log or empty),
        #(data.sniper_round_facts or empty)
end

function M.deal_log_open_count()
    return watched
end

-- /prince log: what is being kept, in a few lines
function M.deal_log_report()
    local watched, followed, deals, points, stretches, facts = deal_log_counts()
    local sampling = near_sample_on()
    return {
        format('Deal log: %d %s kept, %d listings watched now, %d items followed.', deals, deals == 1 and 'line' or 'lines', watched, followed),
        format('Market log: %d %s. Round log: %d %s, and %d of rounds\' facts. ', points, points == 1 and 'line' or 'lines', stretches, stretches == 1 and 'line' or 'lines', facts)
            .. round_facts_text(last_round),
        sampling and format('Near misses read today: %d of at most %d (one listing about every %d seconds; /prince log sample turns it off).', near_today(), NEAR_DAY, NEAR_GAP)
            or 'Near misses are not read (/prince log sample turns it on).',
        -- (on screen our scripts are never named: tools/collect.sh is the owner's)
        'The logs are saved at /reload and logout.',
        time_left_report(),
        sales_report(),
    }
end

-- What the logs keep as sold a day (core/price.lua, sales_estimate): our data's sales seen, on this house,
-- else on every EU house; without it what the player's own Full scans saw (core/scan_sales.lua)
function M.sales_report()
    if not price_layer.data_active() then
        return 'Sold a day, as the logs keep it: what your Full scans saw' .. (price_layer.tsm_active() and ', else TradeSkillMaster\'s' or '')
            .. ' (/prince data <item>).'
    end
    return 'Sold a day, as the logs keep it: sales seen in the Trade Prince data, this house\'s, else every EU house\'s (/prince data <item>).'
end

-- The steps of time left as the game gives them, in seconds (C_AuctionHouse.GetTimeLeftBandInfo: the
-- least and the most of each of its four), or that it does not say: "gone before it could have run
-- out" rests on them (info.time_left_least), and its own fallback reads the same as a usual answer.
function M.time_left_report()
    local parts = {}
    for band = 0, 3 do
        local ok, least, most = pcall(C_AuctionHouse.GetTimeLeftBandInfo, band)
        parts[#parts + 1] = ok and type(most) == 'number' and format('%s-%s', tostring(least), tostring(most)) or 'not given'
    end
    return 'Time left, the game\'s four steps in seconds: ' .. table.concat(parts, ', ') .. '.'
end

-- for the tests: forget what is watched and followed, and read the saved data again at the next use
function M.deal_log_forget()
    tp.wipe(open)
    tp.wipe(follow)
    watched, stretch, loaded, began = 0, nil, nil, nil
    header, header_line = nil, nil
end

-- An old saved file's deal log turned into rows, once, at login (util/log_rows.lua; about 0.3 s for 10,000 lines,
-- measured 2026-12-08); a log of rows is only looked at. Returns how many lines became rows, and how many stayed as
-- they were because a row cannot hold them exactly.
function M.deal_log_rows()
    local data = saved_data()
    local log = data and data.sniper_deal_log
    if type(log) ~= 'table' or log_rows.whole(log) then
        return 0, 0
    end
    local made, kept
    data.sniper_deal_log, made, kept = log_rows.convert(log)
    return made, kept
end

function tp.event.LOADED()
    tp.event_listener('PLAYER_LOGOUT', function() deal_log_save() end)
    deal_log_rows()
end
