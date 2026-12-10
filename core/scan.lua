select(2, ...) 'tp.core.scan'

-- Forever: rewritten for the modern auction house (C_AuctionHouse).
--
-- Classic aux paged through results 50 auctions at a time. The modern auction house works in two steps:
--   1. a browse query returns one row per distinct item ("item key") matching the search
--   2. a search query per item key returns the individual auctions (or, for commodities, price tiers)
-- Trade Prince's scan callbacks are kept, with one "page" now meaning one item key. A full scan ("get_all")
-- uses C_AuctionHouse.ReplicateItems, which the server allows once every 15 minutes (Outside:
-- retail's rule; Trade Prince waits that long itself, so Forever's own limit is Unknown). Other addons'
-- Full scans share it (Outside: Goldwright's notes, an account's one answer a quarter of an hour, whichever
-- addon asks): since 0.10.0 they are counted, and the list they bring is read as our own (watch_replicate).

local tp = require 'tp'
local info = require 'tp.util.info'
local history = require 'tp.core.history'
local scan_sales = require 'tp.core.scan_sales'
local outcomes = require 'tp.core.outcomes'

M.REPLICATE_COOLDOWN = 15 * 60
-- A Full scan older than this and the usual prices may be out of date (0.6 build 9): the Deals
-- tab's notice says so (tabs/deals/core.lua, history_notice), and without our data the title bar's age turns
-- orange (frame.lua, price_status_text)
M.FULL_SCAN_OLD = 2 * 24 * 60 * 60
-- how long a Full scan waits for the server's first answer. It was 2 minutes;
-- since Forever launched a player saw the list take more than 5 minutes to arrive, so the scan gave
-- up before the server answered. On the owner's house (Seen 2026-11-26,
-- /prince test): 240,476 auctions in 1 min 0 s, the server 17.2 s to answer, 2.0 s to send the list, 41.8 s to read.
M.REPLICATE_WAIT = 10 * 60
-- Forever's AH throttle can freeze (IsThrottledMessageSystemReady stuck false, Seen 2026-11-20).
-- Give up after THROTTLE_TIMEOUT seconds with a clear message instead of hanging forever.
M.THROTTLE_TIMEOUT = 10
M.THROTTLE_TEXT = 'The auction house stopped accepting requests (its throttle is stuck). Try again in a moment, or /reload if Blizzard\'s auction house is stuck too.'

-- scan priority so background/watch scans never kill an explicit user action or Full scan.
M.PRIORITY_BACKGROUND = 1 -- auto Full scan, background row refill
M.PRIORITY_WATCH = 2      -- Sniper rounds, Live auto-refreshes
M.PRIORITY_USER = 3       -- explicit Search, Post, Auctions, Buy refresh (default)

local TIMEOUT = 20

local state
-- A Full scan another addon asks for (watch_replicate, below): whether a ReplicateItems call is our own, when
-- another addon's was seen (GetTime, until its list is read), the list read last (list_mark) and the last look at it;
-- what reads it (on_others_full_scan) and the look again once a scan ends (complete). (The first four the module's,
-- for the tests; false rather than nil, so the event's every look is one plain read: list_came.)
own_request, others_asked, read_mark, follow_tried = false, false, false, false
local follow_handler, follow_soon

-- search timing log (/prince debug). While it is on, each search records where its time
-- goes and prints a summary when it ends, so slow searches can be measured instead of guessed.
local timing

local function timing_add(field, amount)
    if timing then
        timing[field] = timing[field] + (amount or 1)
    end
end

local function format_seconds(seconds)
    if seconds >= 60 then
        return format('%dm %02ds', floor(seconds / 60), floor(seconds % 60))
    end
    return format('%.1fs', seconds)
end

-- the summary lines for a finished (or stopped) search
function M.timing_report(t, total, stopped)
    local lines = {}
    local head = 'Search timing' .. (stopped and ' (stopped)' or '') .. ': ' .. format_seconds(total)
    if t.items > 0 then
        head = head .. format(' for %d %s, %.2fs each', t.items, t.items == 1 and 'item' or 'items', total / t.items)
    end
    tinsert(lines, head)
    local other = max(0, total - t.browse - t.answer - t.throttle - t.item_data)
    tinsert(lines, format('Waiting: item list %s, server answers %s, throttle %s, item data %s, other %s',
        format_seconds(t.browse), format_seconds(t.answer), format_seconds(t.throttle), format_seconds(t.item_data), format_seconds(other)))
    tinsert(lines, format('Answers: %d on time, %d after the 1s fallback, %d timed out (20s each), %d dropped and resent',
        t.event, t.cached, t.timeout, t.dropped))
    -- the game has an event of its own for "results arrived"
    -- (AUCTION_HOUSE_NEW_RESULTS_RECEIVED, made for addons: Code, Blizzard's documentation, build
    -- 70888; not seen in game). Trade Prince does not act on it yet. Counted here so that one /prince debug
    -- line says whether it also comes for the answers Trade Prince takes after its 1 second wait; if it
    -- does, Trade Prince can wait for it instead of guessing.
    if (t.requests or 0) > 0 then
        tinsert(lines, format('The game announced %d of %d answers itself, %d of the %d taken after the 1s fallback',
            t.signal or 0, t.requests, t.cached_signal or 0, t.cached))
    end
    if #t.slow > 0 then
        sort(t.slow, function(a, b) return a.seconds > b.seconds end)
        local parts = {}
        for i = 1, min(3, #t.slow) do
            tinsert(parts, format('%s %s', t.slow[i].name, format_seconds(t.slow[i].seconds)))
        end
        tinsert(lines, 'Slowest: ' .. table.concat(parts, ', '))
    end
    return lines
end

-- the chat line when a Full scan ends, with how long it took and how much of that was
-- the auction house's answer, so slow scans can be measured in game without /prince debug. nil when
-- the scan got no answer (it printed why already).
function M.full_scan_summary(result, recorded)
    local full = result and result.full
    if not full or full.failed then
        return
    end
    local total = (full.server or 0) + (full.arriving or 0) + (full.reading or 0) + (full.items or 0)
    if full.follow then
        -- (another addon asked for it: how long the auction house took is its, not ours to say)
        return format('Full scan complete, another addon\'s: %d auctions recorded in %s.', recorded or full.auctions or 0,
            format_seconds((full.arriving or 0) + (full.reading or 0) + (full.items or 0)))
    end
    return format('Full scan complete: %d auctions recorded in %s (the auction house took %s to answer, %s to send the list; reading took %s).',
        recorded or full.auctions or 0, format_seconds(total), format_seconds(full.server or 0), format_seconds(full.arriving or 0),
        format_seconds((full.reading or 0) + (full.items or 0)))
end

function M.new_timing()
    return {t0 = GetTime(), items = 0, event = 0, cached = 0, timeout = 0, dropped = 0,
        browse = 0, answer = 0, throttle = 0, item_data = 0, slow = {}, requests = 0, signal = 0, cached_signal = 0}
end

local function timing_finish(stopped)
    if timing then
        for _, line in ipairs(timing_report(timing, GetTime() - timing.t0, stopped)) do
            tp.print(line)
        end
        timing = nil
    end
end

local SORTS = {
    {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
    {sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false},
}

local SEARCH_SORTS = {
    {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
}

local QUALITY_FILTERS = {
    [0] = Enum.AuctionHouseFilter.PoorQuality,
    Enum.AuctionHouseFilter.CommonQuality,
    Enum.AuctionHouseFilter.UncommonQuality,
    Enum.AuctionHouseFilter.RareQuality,
    Enum.AuctionHouseFilter.EpicQuality,
    Enum.AuctionHouseFilter.LegendaryQuality,
}

function tp.event.CLOSE()
	abort()
    others_asked = false -- (a list another addon asked for is read only while the house is open)
end

function M.is_scanning()
    return state ~= nil
end

-- 0.11.1: what the running read is, in words, from its label ("the Auctions tab's check"), for a tab that waits on it
-- (the Deals tab's rounds give way to a read of the player's: the owner, 2026-12-05, "This is just stuck at "round 1 in
-- 1s"" while the Auctions tab's check went on behind it); nil when none runs or it has no label
function M.holder()
    return state and state.params.label or nil
end

function M.is_throttled()
    return state ~= nil and state.result ~= nil and state.result.throttled == true
end

-- code that wants every item's prices from a Full scan (the
-- Sniper) registers f(at, key, flat): at is the same for every item of one scan, flat the unit prices
-- and units as history.market_price takes them
local view_handlers = {}
function M.on_full_scan_view(f)
    tinsert(view_handlers, f)
end
-- Trade Prince: and f(at) once every item of that Full scan was handed over (the Deals rule's version moves)
local done_handlers = {}
function M.on_full_scan_done(f)
    tinsert(done_handlers, f)
end

-- a Full scan is running. Since launch the server can take minutes to answer one,
-- so scans that start by themselves (Sniper rounds, the Auctions tab's price check) wait for it
-- instead of stopping it.
function M.is_full_scan()
    return state ~= nil and state.params.get_all == true
end

-- the player's bids as the game lists them, in its order (every one: info.bid_record lists a bid whose item is not loaded)
function M.bidder_auctions()
    local auctions = {}
    for i = 1, C_AuctionHouse.GetNumBids() do
        local bid = C_AuctionHouse.GetBidInfo(i)
        local record = bid and info.bid_record(bid)
        if record then
            tinsert(auctions, record)
        end
    end
    return ipairs(auctions)
end

function M.start(params)
    local priority = params.priority or PRIORITY_USER
    if state then
        -- a lower-priority scan (background refill, Sniper/Live round) never kills a running
        -- higher-priority scan (explicit user search, Post, Buy refresh, or Full scan).
        if priority < (state.priority or PRIORITY_USER) then
            do (params.on_abort or pass)() end
            return false
        end
        -- a Full scan stopped before it finished leaves its prices incomplete, and the
        -- game still counts it; say so instead of losing it without a word
        if state.params.get_all and not params.get_all then
            tp.print('Full scan stopped by a new search before it finished, so its prices are incomplete. Run it again once the title bar\'s Full scan can be clicked.')
        end
        abort()
    end
    do (params.on_scan_start or pass)() end
    local scan_state
    tp.coro_thread(function()
        state = {
            id = tp.coro_id(),
            params = params,
            priority = priority,
            listener_ids = {},
            views = {}, -- price key -> unit prices and counts seen so far in this scan
        }
        scan_state = state
        -- background scans (Sniper rounds, the Auctions tab's price check) set quiet: no chat lines
        timing = tp.account_data.debug_timing and not params.quiet and new_timing() or nil
        scan()
    end, function()
        -- an error stopped the scan: end it as if stopped, so nothing waits for it forever
        if state and state == scan_state then
            for id in pairs(state.listener_ids) do
                tp.kill_listener(id)
            end
            local on_abort = state.params.on_abort
            state = nil
            timing = nil
            tp.print('The search stopped because of an error. Type /prince bug for what a bug report needs.')
            do (on_abort or pass)() end
        end
    end)
    return true
end

function M.abort()
    if state then
        tp.coro_kill(state.id)
        for id in pairs(state.listener_ids) do
            tp.kill_listener(id)
        end
        local on_abort = state.params.on_abort
        state = nil
        timing_finish(true)
        do (on_abort or pass)() end
    end
end

-- What a finished scan hands to on_complete: how it went,
-- so the caller does not take part of the auction house for all of it.
--   no_list       an item list was asked for and the auction house did not answer
--   partial_list  an item list arrived only in part (a request for more of it failed)
--   unread        how many single items could not be read (nil: none)
--   throttled     the auction house throttle froze before a request could be sent
--   full          the Full scan's timings (replicate)
function complete()
    local on_complete = state.params.on_complete
    local unread, quiet, result = state.unread, state.params.quiet, state.result or {}
    result.unread = unread
    state = nil
    timing_finish()
    if not quiet then
        if result.throttled then
            tp.print(THROTTLE_TEXT)
        else
            if result.partial_list then
                tp.print(PARTIAL_LIST_TEXT)
            end
            if unread then
                tp.print(unread_text(unread))
            end
        end
    end
    do (on_complete or pass)(result) end
    -- a list another addon asked for that came while this scan ran: read once it is done (follow_others)
    if others_asked then
        follow_soon = follow_soon or tp.once_after(0, function() follow_others() end)
        follow_soon()
    end
end

M.PARTIAL_LIST_TEXT = 'The auction house sent only part of the item list (it was slow to answer), so some items are missing. Search again (on the Sell tab: Refresh) to read them all.'

-- whether a finished scan saw everything it asked for (result: what on_complete is handed)
function M.saw_everything(result)
    return not (result and (result.no_list or result.partial_list or result.unread or result.throttled))
end

-- an item list that did not arrive, or only in part, is noted on the scan's result
local function note_list(results, whole)
    state.result = state.result or {}
    if not results then
        state.result.no_list = true
        -- quiet scans (Sniper rounds, the Auctions tab's check) say nothing in chat
        if not state.params.quiet and not state.result.throttled then
            tp.print('the auction house did not respond to the search')
        end
    elseif not whole then
        state.result.partial_list = true
    end
end

-- an item the search could not read (the auction house did not
-- answer, or the game had not loaded the item in time) used to be skipped without a word, so a
-- search could miss items Blizzard's window shows. Now the search says so when it ends.
function note_unread()
    if state then
        state.unread = (state.unread or 0) + 1
    end
end

function M.unread_text(count)
    return format('%d %s could not be read in time (the auction house or the game was slow to answer). Search again to include %s.',
        count, count == 1 and 'item' or 'items', count == 1 and 'it' or 'them')
end

function get_query()
	return state.params.queries[state.query_index]
end

-- A callback may abort the scan (or start a new one). The aborted coroutine is killed at its next
-- yield, so yield right away instead of touching the state again.
function check_aborted(scan_state)
    if state ~= scan_state then
        tp.coro_wait()
    end
end

-- Starts listening for any of the given events before a request is sent; the returned
-- function waits until one arrives (and passes the optional predicate), the optional stop
-- function returns true, or the timeout runs out.
function listen(events, predicate)
    local received
    local ids = {}
    for _, event in ipairs(events) do
        local id = tp.event_listener(event, function(...)
            if not received and (not predicate or predicate(...)) then
                received = event
            end
        end)
        ids[id] = true
        state.listener_ids[id] = true
    end
    return function(timeout, stop)
        local t0 = GetTime()
        while not received and GetTime() - t0 < (timeout or TIMEOUT) and not (stop and stop(GetTime() - t0)) do
            tp.coro_wait()
        end
        for id in pairs(ids) do
            tp.kill_listener(id)
            state.listener_ids[id] = nil
        end
        return received
    end
end

-- Sends a request and waits for its answer; returns the event that answered it (or true when
-- cached results were used). A request the throttle system drops is sent again. The client does
-- not always fire the results event again for results it already holds, so if no event arrives
-- within a second but cached reports results, those are used.
local requests_sent = 0
-- Trade Prince (2026-11-26): how many have been sent since the game loaded, for the Deals tab's round log
-- (what its item lists took: tabs/deals/core.lua, start_round)
function M.request_count()
    return requests_sent
end

function request(send, events, match, cached)
    for _ = 1, 3 do
        requests_sent = requests_sent + 1
        local t_throttle = GetTime()
        if not wait_throttle() then
            timing_add('throttle', GetTime() - t_throttle)
            state.result = state.result or {}
            state.result.throttled = true
            return false
        end
        timing_add('throttle', GetTime() - t_throttle)
        local t_answer = GetTime()
        local dropped
        local drop_id = tp.event_listener('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', function()
            dropped = true
        end)
        state.listener_ids[drop_id] = true
        -- only counted, and only while the timing log is on (see timing_report)
        local signalled, signal_id
        if timing then
            signal_id = tp.event_listener('AUCTION_HOUSE_NEW_RESULTS_RECEIVED', function()
                signalled = true
            end)
            state.listener_ids[signal_id] = true
        end
        local wait = listen(events, match)
        send()
        local received = wait(TIMEOUT, function(elapsed)
            return dropped or (cached and elapsed > 1 and cached())
        end)
        tp.kill_listener(drop_id)
        state.listener_ids[drop_id] = nil
        if signal_id then
            tp.kill_listener(signal_id)
            state.listener_ids[signal_id] = nil
        end
        timing_add('answer', GetTime() - t_answer)
        timing_add('requests')
        if signalled then
            timing_add('signal')
        end
        if received then
            timing_add('event')
            return received
        elseif not dropped then
            local from_cache = cached and cached() or false
            timing_add(from_cache and 'cached' or 'timeout')
            if from_cache and signalled then
                timing_add('cached_signal')
            end
            return from_cache
        end
        timing_add('dropped')
    end
    return false
end

function wait_throttle()
    local t0 = GetTime()
    while not C_AuctionHouse.IsThrottledMessageSystemReady() do
        if GetTime() - t0 >= THROTTLE_TIMEOUT then
            return false
        end
        tp.coro_wait()
    end
    return true
end

function wait_item(item_id)
    if C_Item.IsItemDataCachedByID(item_id) then
        return true
    end
    info.request_item(item_id)
    local t0 = GetTime()
    while not C_Item.IsItemDataCachedByID(item_id) and GetTime() - t0 < 3 do
        tp.coro_wait()
    end
    timing_add('item_data', GetTime() - t0)
    return C_Item.IsItemDataCachedByID(item_id)
end

function same_item_key(a, b)
    return a and b
        and a.itemID == b.itemID
        and (a.itemLevel or 0) == (b.itemLevel or 0)
        and (a.itemSuffix or 0) == (b.itemSuffix or 0)
        and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

function item_key_info(item_key)
    local key_info = C_AuctionHouse.GetItemKeyInfo(item_key)
    if not key_info then
        local t0 = GetTime()
        listen({'ITEM_KEY_ITEM_INFO_RECEIVED'}, function(item_id) return item_id == item_key.itemID end)(3)
        timing_add('item_data', GetTime() - t0)
        key_info = C_AuctionHouse.GetItemKeyInfo(item_key)
    end
    return key_info
end

function category_filters(blizzard_query)
    if not AuctionCategories or not blizzard_query.class then
        return {}
    end
    local category = AuctionCategories[blizzard_query.class]
    if category and blizzard_query.subclass then
        category = category.subCategories and category.subCategories[blizzard_query.subclass]
        if category and blizzard_query.slot then
            category = category.subCategories and category.subCategories[blizzard_query.slot]
        end
    end
    return category and category.filters or {}, category and category.implicitFilter
end

function browse_query(blizzard_query)
    local filters = {}
    if blizzard_query.qualities then
        -- Trade Prince (2026-11-24): the qualities ticked under Look in on the Deals tab, each by itself
        -- (1 to 4; 4 is epic and everything better); never gray
        for quality = 1, 5 do
            if blizzard_query.qualities[min(quality, 4)] then
                tinsert(filters, QUALITY_FILTERS[quality])
            end
        end
    else
        for quality = blizzard_query.quality or 0, 5 do
            tinsert(filters, QUALITY_FILTERS[quality])
        end
    end
    if blizzard_query.usable then
        tinsert(filters, Enum.AuctionHouseFilter.UsableOnly)
    end
    -- as in Classic aux, exact matching is not used for weapons and armor because of random suffixes
    if blizzard_query.exact and blizzard_query.class ~= 1 and blizzard_query.class ~= 2 then
        tinsert(filters, Enum.AuctionHouseFilter.ExactMatch)
    end
    local item_class_filters, implicit_filter = category_filters(blizzard_query)
    if implicit_filter then
        tinsert(filters, implicit_filter)
    end
    return {
        searchString = blizzard_query.name or '',
        minLevel = blizzard_query.min_level or 0,
        maxLevel = blizzard_query.max_level or 0,
        filters = filters,
        itemClassFilters = item_class_filters,
        sorts = SORTS,
    }
end

-- the item list of a query, one entry per item with only itemKey, totalQuantity,
-- minPrice and containsOwnerItem. Returns nil if the auction house did not answer, and as a second
-- value whether the whole list arrived: when a request for more of it fails, what came so far is
-- returned with false.
-- the item key of the last item search sent (nil after an
-- item list). In 0.4.1 a gear deal could not be bought once other items had been searched after it
-- (Seen); the Sniper reads a gear deal again first unless its own search was the last one.
local last_read
function M.last_read_is(item_key)
    return same_item_key(last_read, item_key)
end

function browse_results(blizzard_query)
    local events = {'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED', 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED', 'AUCTION_HOUSE_BROWSE_FAILURE'}
    local query = browse_query(blizzard_query)
    last_read = nil
    local answer = request(function() C_AuctionHouse.SendBrowseQuery(query) end, events)
    if not answer or answer == 'AUCTION_HOUSE_BROWSE_FAILURE' then
        return
    end
    local whole = true
    while not C_AuctionHouse.HasFullBrowseResults() do
        answer = request(function() C_AuctionHouse.RequestMoreBrowseResults() end, events)
        if not answer or answer == 'AUCTION_HOUSE_BROWSE_FAILURE' then
            whole = false
            break
        end
    end
    return C_AuctionHouse.GetBrowseResults(), whole
end

-- Returns the list of item keys matching the query, or nil if the auction house did not answer.
function browse(blizzard_query)
    local results = browse_results(blizzard_query)
    if not results then
        return
    end
    local item_keys = {}
    for _, result in ipairs(results) do
        tinsert(item_keys, result.itemKey)
    end
    return item_keys
end

-- an item key as text, the same form as a record's item_key ("item:suffix")
function M.item_key_string(item_key)
    return item_key.itemID .. ':' .. (item_key.itemSuffix or 0)
end

-- the records of one item's rows, and how many rows could not be made because the game has not
-- loaded the item yet
local function read_rows(count, get, make)
    local records, missing = {}, 0
    for i = 1, count do
        local result = get(i)
        local record = result and make(result)
        if record then
            tinsert(records, record)
        elseif result then
            missing = missing + 1
        end
    end
    return records, missing
end

-- Returns the auction records for one item key, or nil if the auction house did not answer, and
-- whether every auction of the item was read (a failed request for more leaves the view incomplete:
-- 0.5, only complete views give a market price).
function search(item_key)
    local key_info = item_key_info(item_key)
    if not key_info then
        note_unread()
        return
    end
    last_read = item_key
    wait_item(item_key.itemID)

    local records, rows
    local complete = true
    if key_info.isCommodity then
        local item_id = item_key.itemID
        local function match(id) return id == item_id end
        local events = {'COMMODITY_SEARCH_RESULTS_UPDATED', 'COMMODITY_SEARCH_RESULTS_ADDED'}
        local function cached()
            return C_AuctionHouse.HasFullCommoditySearchResults(item_id) or C_AuctionHouse.GetCommoditySearchResultsQuantity(item_id) > 0
        end
        if not request(function() C_AuctionHouse.SendSearchQuery(item_key, SEARCH_SORTS, true) end, events, match, cached) then
            note_unread()
            return
        end
        while not C_AuctionHouse.HasFullCommoditySearchResults(item_id) do
            if not request(function() C_AuctionHouse.RequestMoreCommoditySearchResults(item_id) end, events, match) then
                complete = false
                break
            end
        end
        rows = function()
            return read_rows(C_AuctionHouse.GetNumCommoditySearchResults(item_id), function(i)
                return C_AuctionHouse.GetCommoditySearchResultInfo(item_id, i)
            end, info.commodity_record)
        end
    else
        local function match(key) return same_item_key(key, item_key) end
        local events = {'ITEM_SEARCH_RESULTS_UPDATED', 'ITEM_SEARCH_RESULTS_ADDED'}
        local function cached()
            return C_AuctionHouse.HasSearchResults(item_key)
                and (C_AuctionHouse.HasFullItemSearchResults(item_key) or C_AuctionHouse.GetItemSearchResultsQuantity(item_key) > 0)
        end
        if not request(function() C_AuctionHouse.SendSearchQuery(item_key, SEARCH_SORTS, true) end, events, match, cached) then
            note_unread()
            return
        end
        while not C_AuctionHouse.HasFullItemSearchResults(item_key) do
            if not request(function() C_AuctionHouse.RequestMoreItemSearchResults(item_key) end, events, match) then
                complete = false
                break
            end
        end
        rows = function()
            return read_rows(C_AuctionHouse.GetNumItemSearchResults(item_key), function(i)
                return C_AuctionHouse.GetItemSearchResultInfo(item_key, i)
            end, info.item_search_record)
        end
    end
    local missing
    records, missing = rows()
    if missing > 0 then
        -- the game had not loaded the item yet (one it has never seen, on a busy server): wait up
        -- to 5 more seconds, reading the rows again twice a second
        info.request_item(item_key.itemID)
        local t0, next_try = GetTime(), GetTime() + .5
        while missing > 0 and GetTime() - t0 < 5 do
            tp.coro_wait()
            if GetTime() >= next_try then
                next_try = GetTime() + .5
                records, missing = rows()
            end
        end
        timing_add('item_data', GetTime() - t0)
    end
    if missing > 0 then
        note_unread()
        complete = false
    end
    return records, complete
end

-- a complete view of one item is its market price for the day
-- one gear name can be listed under several versions, each read as a
-- search of its own. A scan adds up the views of one name (state.views), so the last version read
-- no longer replaces the others. A single version read on its own (a fast row opened, a Sniper
-- candidate) is not a complete look at gear with an ending, so it records only today's lowest.
local function has_ending(record)
    return record.price_key and record.price_key ~= record.item_id .. ':0'
end

local function record_view(records, complete, one_version)
    if not (complete and records and #records > 0) then
        return
    end
    if one_version and has_ending(records[1]) then
        return
    end
    history.record_view_of(records, state and state.views)
end

function process_auction(auction, page, total, collector)
    -- a fast mode row only knows the lowest price, which may be a bid: it is not price history
    if not auction.fast then
        history.process_auction(auction)
        if collector then
            history.collect(collector, auction)
        end
    end
    auction.page = page
    auction.blizzard_query = get_query().blizzard_query
    -- Trade Prince (2026-11-24): a condition may not be able to tell yet (gui/upgrade.lua: whether an
    -- item is an upgrade, while the game has not loaded it). It marks the row undecided and lets it
    -- fail; a scan that asks for them (on_undecided) is handed such rows with the query's check, to ask
    -- again later. They were only counted, and the whole search was run again to get them.
    local validator = get_query().validator
    auction.undecided = nil
    if not validator or validator(auction) then
        do (state.params.on_auction or pass)(auction, total) end
    elseif auction.undecided then
        do (state.params.on_undecided or pass)(auction, validator) end
    end
end

function scan_item_keys(item_keys)
    local scan_state = state
    local blizzard_query = get_query().blizzard_query or empty
    local first_page = blizzard_query.first_page or 0
    local last_page = min(blizzard_query.last_page or math.huge, #item_keys - 1)
    -- the versions of one item add up to one price, written once the
    -- item's last version is in (an item ID whose versions are not all complete writes none)
    local left, held, partial = {}, {}, {}
    for page = first_page, last_page do
        local id = item_keys[page + 1].itemID
        left[id] = (left[id] or 0) + 1
    end
    for page = first_page, last_page do
        local t_item = GetTime()
        local item_id = item_keys[page + 1].itemID
        local records, complete = search(item_keys[page + 1])
        -- params.no_view: a read that is not a look at the whole item (the Sniper reading one version
        -- of a deal again before it is bought, review) records no day price
        if complete and records and #records > 0 and not state.params.no_view then
            local key = history.record_view_of(records, state.views, true)
            if key then
                held[item_id] = held[item_id] or {}
                held[item_id][key] = true
            end
        elseif not complete then
            partial[item_id] = true
        end
        left[item_id] = left[item_id] - 1
        if left[item_id] == 0 and not partial[item_id] then
            for key in pairs(held[item_id] or empty) do
                history.write_view(state.views, key)
            end
        end
        if timing then
            timing.items = timing.items + 1
            local seconds = GetTime() - t_item
            if seconds > 1.5 then
                local key_info = C_AuctionHouse.GetItemKeyInfo(item_keys[page + 1])
                tinsert(timing.slow, {name = key_info and key_info.itemName or ('item ' .. item_keys[page + 1].itemID), seconds = seconds})
            end
        end
        do
            (state.params.on_page_loaded or pass)(
                page - first_page + 1,
                last_page - first_page + 1,
                max(0, #item_keys - 1),
                records and #records or 0
            )
        end
        check_aborted(scan_state)
        for _, record in ipairs(records or empty) do
            process_auction(record, page)
            check_aborted(scan_state)
        end
        do (state.params.on_page_scanned or pass)() end
        check_aborted(scan_state)
        if state.result and state.result.throttled then
            break
        end
    end
end

-- fast mode. Each item of the list becomes one row with its lowest price and how many
-- are for sale, without opening it. Items in params.open (item key strings) are read in full
-- instead. Items the client has not loaded yet are asked for and added as they arrive.
function scan_item_list(results)
    local scan_state = state
    local open = state.params.open or empty
    local validator = get_query().validator
    local tooltip_text = get_query().tooltip_text
    local pending = {}
    local function read_full(item_key)
        local records, complete = search(item_key)
        record_view(records, complete, true)
        for _, record in ipairs(records or empty) do
            process_auction(record)
            check_aborted(scan_state)
        end
        -- the table shows what was found at once;
        -- it was redrawn only every 100 items of the list, and a full read takes a request
        do (state.params.on_page_scanned or pass)() end
    end
    -- random-suffix greens with Equip: stats ("of the Channeler",
    -- "of Healing", "of Shadow Protection") can come back from SetItemKey with 4+ lines (name, slot,
    -- required level) and no stat line. Only fall back to read_full when a suffixed item has no + or
    -- Equip: stat line (or shows <Random enchantment>) and has not already matched the validator.
    local function needs_suffix_tooltip(record)
        if (record.suffix_id or 0) == 0 and not has_ending(record) then
            return false
        end
        local lines = record.tooltip
        if not lines or #lines <= 1 then
            return true
        end
        local equip = ITEM_SPELL_TRIGGER_ONEQUIP or 'Equip:'
        local random_text = _G.ITEM_RANDOM_ENCHANT
        local has_stat = false
        for i = 2, #lines do
            local line = lines[i]
            if (random_text and strfind(line, random_text, 1, true)) or strfind(line, 'Random enchantment', 1, true) then
                return true
            end
            if strfind(line, '+', 1, true) or strfind(line, equip, 1, true) then
                has_stat = true
            end
        end
        return not has_stat
    end
    local function add(result)
        local record = info.browse_record(result)
        if not record then
            return false
        end
        -- 0.8.2 and 0.9 build 4: check tooltip text on the fast row first; only
        -- read individual auctions for suffixed gear whose fast tooltip is missing suffix stats.
        if tooltip_text and needs_suffix_tooltip(record) and not (validator and validator(record)) then
            read_full(result.itemKey)
            return true
        end
        record.validator = validator
        process_auction(record)
        return true
    end
    for i, result in ipairs(results) do
        if (result.totalQuantity or 0) > 0 then
            if open[item_key_string(result.itemKey)] then
                read_full(result.itemKey)
            elseif not add(result) then
                info.request_item(result.itemKey.itemID)
                tinsert(pending, result)
            end
            check_aborted(scan_state)
            if state.result and state.result.throttled then
                break
            end
        end
        if i % 100 == 0 then
            do (state.params.on_page_scanned or pass)() end
            tp.coro_wait()
            check_aborted(scan_state)
        end
    end
    local t0 = GetTime()
    while #pending > 0 and GetTime() - t0 < 5 do
        tp.coro_wait()
        check_aborted(scan_state)
        for i = #pending, 1, -1 do
            if add(pending[i]) then
                tremove(pending, i)
                check_aborted(scan_state)
            end
        end
    end
    for _ = 1, #pending do
        note_unread()
    end
    timing_add('items', #results)
    do (state.params.on_page_scanned or pass)() end
    check_aborted(scan_state)
end

-- one item's auctions, for code running inside a scan (the sniper). They count as
-- price history like any search.
function M.read_item(item_key)
    local records, complete = search(item_key)
    for _, record in ipairs(records or empty) do
        history.process_auction(record)
    end
    record_view(records, complete, true)
    return records
end

-- Full scans other addons ask for (0.10.0, the roadmap's 0.7, item 12). The auction house answers one ReplicateItems
-- an account a quarter of an hour, whichever addon asks, every addon is sent the list it answers with, and one asked
-- sooner gets no answer and no error (Outside: Goldwright's notes, 0.7.12). No Blizzard window asks for it (Code:
-- nothing in Forever's interface calls it, .reference/wow-ui-source-forever; AuctionHouseDocumentation.lua: no
-- arguments, and REPLICATE_ITEM_LIST_UPDATE carries none). So a request by any addon is watched (hooksecurefunc: never
-- written into C_AuctionHouse, which taints the game's interface; core/bug.lua watches it the same way). Each starts the
-- 15 minutes again (account_data.replicate_asked: the title bar's Scan is faded while the house would not answer, frame.lua;
-- Unknown whether a request it does not answer starts its clock again: counted as if, so ours waits rather than asks in
-- vain). The age of the last Full scan (replicate_time: the title bar's Scan, the Deals tab's notice) moves only with a
-- list read, ours or another addon's, so a request left unanswered does not pass for fresh prices. Another addon's list,
-- once it comes, is read by the one reader of our own (replicate, params.follow: into history and scan_sales, pausing as
-- ours does), unless ours is running, which reads the same list. An addon that kept its own copy of the function before
-- this file loaded calls past the hook and is not seen (Outside: Auctionator's, Goldwright's and DaylightUI's copies in
-- .reference call it through C_AuctionHouse each time).
function M.replicate_asked()
    if tp.account_data then
        tp.account_data.replicate_asked = time()
    end
    if own_request then
        own_request = false
    else
        others_asked = GetTime()
    end
end
function M.watch_replicate()
    if type(hooksecurefunc) ~= 'function' or type(C_AuctionHouse) ~= 'table' then
        return
    end
    -- (pcall: hooksecurefunc raises an error for a function the game does not have; what goes wrong in the watcher
    -- stays in it, so no request fails by it)
    pcall(hooksecurefunc, C_AuctionHouse, 'ReplicateItems', function() pcall(replicate_asked) end)
end

-- f() starts a Full scan that reads the list another addon asked for (frame.lua, start_full_scan)
function M.on_others_full_scan(f)
    follow_handler = f
end

-- What tells one list from another: how many listings, and the first and the last (item, units, buyout). The game
-- fires REPLICATE_ITEM_LIST_UPDATE again and again for one list as its items load (Outside: Goldwright's notes, tens of
-- thousands of times in 20 seconds), and keeps the last list after a request it does not answer (Unknown); the list
-- read last is not read again. (Unknown whether the game orders the list the same way each time; two lists 15
-- minutes apart, of a house where listings end and are posted all day, differ in these as a rule.)
local function list_mark()
    local C = C_AuctionHouse
    local count = C.GetNumReplicateItems()
    if not count or count <= 0 then
        return nil
    end
    local function one(index)
        local _, _, units, _, _, _, _, _, _, buyout, _, _, _, _, _, _, item_id = C.GetReplicateItemInfo(index)
        return format('%s/%s/%.0f', tostring(item_id), tostring(units), buyout or 0)
    end
    return count .. ':' .. one(0) .. ':' .. one(count - 1)
end

-- the list another addon asked for, read when it has come and nothing else is reading: a list not read yet, no Full
-- scan of ours running (it reads the same one), the house open (start_full_scan)
function follow_others()
    if not (others_asked and follow_handler) or is_full_scan() then
        return
    end
    local mark = list_mark()
    if mark and mark ~= read_mark then
        follow_handler()
    end
end

-- REPLICATE_ITEM_LIST_UPDATE: fired again and again for one list, so nothing while no other addon has asked (one
-- comparison), and a look at most once a second while one has. Given up once REPLICATE_WAIT has gone by without a list
-- (the auction house did not answer it).
local function list_came()
    if not others_asked then
        return
    end
    local now = GetTime()
    if now - others_asked > REPLICATE_WAIT then
        others_asked = false
    elseif not follow_tried or now - follow_tried >= 1 then
        follow_tried = now
        follow_others()
    end
end

function tp.event.LOADED()
    tp.event_listener('REPLICATE_ITEM_LIST_UPDATE', list_came)
end

function replicate()
    local scan_state = state
    -- what the Full scan's parts took, for its closing line
    local result = {full = {}}
    state.result = result
    -- (params.follow: the list another addon asked for has come; nothing is asked, and nothing waited for)
    if state.params.follow then
        result.full.follow = true
        tp.account_data.replicate_time = time()
    else
        local wait = listen({'REPLICATE_ITEM_LIST_UPDATE'})
        local t_request = GetTime()
        own_request = true -- (the hook's: this request is ours, watch_replicate)
        C_AuctionHouse.ReplicateItems()
        own_request = false
        tp.account_data.replicate_time = time()
        -- the seconds waited so far, once a second, so a long wait does not look stuck
        local shown
        local answered = wait(REPLICATE_WAIT, function(elapsed)
            local second = floor(elapsed)
            if second ~= shown then
                shown = second
                do (state.params.on_wait or pass)(second) end
            end
        end)
        if not answered then
            result.full.failed = true
            tp.print(format('Full scan: the auction house did not answer within %d minutes, so nothing was recorded. It may be busy, or a Full scan ran recently, perhaps another addon\'s. A Full scan can start again 15 minutes after this try.', REPLICATE_WAIT / 60))
            return
        end
        result.full.server = GetTime() - t_request
    end
    -- the list can arrive in several parts; wait until it stops growing
    local t_arriving = GetTime()
    local count, t0 = C_AuctionHouse.GetNumReplicateItems(), GetTime()
    while GetTime() - t0 < 2 do
        tp.coro_wait()
        if C_AuctionHouse.GetNumReplicateItems() ~= count then
            count, t0 = C_AuctionHouse.GetNumReplicateItems(), GetTime()
        end
    end
    result.full.arriving = GetTime() - t_arriving
    result.full.auctions = count
    -- this list is read: not again for another addon's request (follow_others), whoever asked for it
    read_mark, others_asked = list_mark() or false, false
    local t_reading = GetTime()

    -- each item's prices are gathered while the list is read and recorded once at
    -- the end (core/history.lua); the gathered numbers are dropped after that
    -- 0.8.2.1:
    -- - the read pauses by the clock (tp.coro_due), not every 100 auctions
    -- - without an on_auction callback no auction record is built: info.replicate_reader gives the
    --   price key, buyout and count, which is all the price history takes. on_progress(done, total)
    --   says how far it is, once per pause (the bar was redrawn for every auction).
    -- - listings the game has not loaded yet are asked about a share at a time, going round, not
    --   all of them every frame
    local collector = history.new_collector()
    -- Trade Prince (2026-11-26): every listing also into the sales learned from Full scans (core/scan_sales.lua), kept
    -- by the house open as it started (since 0.10: Blackwater's apart, core/outcomes.lua, open_house)
    local snapshot = scan_sales.new_snapshot((outcomes.open_house()))
    local on_auction, on_progress = state.params.on_auction, state.params.on_progress or pass
    local read = info.replicate_reader()
    local pending, waiting, done = {}, {}, 0
    -- reads one listing; false while the game has not loaded it
    local function take(index, first)
        local item_id
        if on_auction then
            local record
            record, item_id = info.replicate_record(index)
            if record then
                process_auction(record, nil, count, collector)
                done = done + 1
                return true
            end
        else
            local key, buyout, units, band, own
            key, buyout, units, item_id, band, own = read(index)
            if key then
                if buyout > 0 then
                    history.process_price(key, buyout, units)
                    history.collect_price(collector, key, ceil(buyout / units), units)
                    scan_sales.add(snapshot, key, item_id, ceil(buyout / units), units, band, own)
                end
                done = done + 1
                return true
            end
            item_id = buyout -- read returns nil and the item ID
        end
        if first then
            pending[index] = item_id or true
            tinsert(waiting, index)
            if item_id then
                info.request_item(item_id)
            end
        end
        return false
    end
    for index = 0, count - 1 do
        take(index, true)
        check_aborted(scan_state)
        if tp.coro_due(index, 100) then
            on_progress(done, count)
            check_aborted(scan_state)
            tp.coro_wait()
        end
    end
    on_progress(done, count)
    check_aborted(scan_state)
    result.full.reading = GetTime() - t_reading
    -- items the client had not cached yet
    local t1 = GetTime()
    local at_index = 1
    while #waiting > 0 and GetTime() - t1 < 30 do
        tp.coro_wait()
        for i = 1, min(#waiting, 200) do
            if at_index > #waiting then
                at_index = 1
            end
            local index = waiting[at_index]
            if take(index) then
                pending[index] = nil
                waiting[at_index] = waiting[#waiting]
                waiting[#waiting] = nil
            else
                at_index = at_index + 1
            end
            check_aborted(scan_state)
            if tp.coro_due(i, 200) then
                break
            end
        end
        on_progress(done, count)
        check_aborted(scan_state)
    end
    result.full.items = GetTime() - t1
    result.full.recorded = done
    -- an item with auctions that never loaded was not seen completely: no market price for it
    for _, item_id in pairs(pending) do
        if item_id ~= true then
            collector.partial[item_id] = true
        end
    end
    local partial = collector.partial -- (finish_collector starts a new one)
    local at = GetTime()
    history.finish_collector(collector, #view_handlers > 0 and function(key, flat)
        for _, f in ipairs(view_handlers) do
            f(at, key, flat)
        end
    end or nil)
    check_aborted(scan_state)
    for _, f in ipairs(done_handlers) do
        f(at)
    end
    -- What sells, from this Full scan and the last (core/scan_sales.lua): after its prices are kept, so nothing it does
    -- can cost the scan its prices (2026-11-27: before them, an error of its own lost a Full scan's prices). A Full
    -- scan read with on_auction builds records and fills no snapshot: nothing to compare.
    if not on_auction then
        result.full.sales, result.full.sales_why, result.full.sales_gap = scan_sales.finish(snapshot, time(), partial)
        result.full.sales_house = snapshot.house
    end
end

-- /prince debug list. Times the item list of the whole auction house without opening any
-- item, which is what fast mode and the sniper would do: how long it takes and how big it is.
function M.measure_item_list()
    if state then
        tp.print('A search is running; try again when it is done.')
        return
    end
    tp.coro_thread(function()
        -- a scan state of its own, so no search starts meanwhile and Close stops it like a search
        state = {id = tp.coro_id(), params = {}, listener_ids = {}}
        local requests_before = requests_sent
        local t0 = GetTime()
        -- no pcall here: WoW's Lua 5.1 cannot pause (yield) inside one, and the request must wait
        local item_keys = browse({})
        local requests = requests_sent - requests_before
        state = nil
        if not item_keys then
            tp.print('Item list: the auction house did not answer.')
            return
        end
        tp.print(format('Item list of the whole auction house: %d items in %s (%d %s)', #item_keys, format_seconds(GetTime() - t0), requests, requests == 1 and 'request' or 'requests'))
    end)
end

function scan()
    local scan_state = state
    state.query_index = 1
	while get_query() do
		do (state.params.on_start_query or pass)(state.query_index) end
        check_aborted(scan_state)
        if state.params.get_all then
            replicate()
        elseif get_query().item_keys then
            scan_item_keys(get_query().item_keys)
        elseif state.params.fast or state.params.on_item_list then
            local t_browse = GetTime()
            local results, whole = browse_results(get_query().blizzard_query or empty)
            timing_add('browse', GetTime() - t_browse)
            if timing then
                timing.answer = max(0, timing.answer - (GetTime() - t_browse))
            end
            note_list(results, whole)
            if not results then
                -- said by note_list
            elseif state.params.on_item_list then
                state.params.on_item_list(results, get_query())
            else
                scan_item_list(results)
            end
        else
            local t_browse = GetTime()
            local results, whole = browse_results(get_query().blizzard_query or empty)
            timing_add('browse', GetTime() - t_browse)
            -- the item list's own request time is counted as item list, not as server answers
            if timing and results then
                timing.answer = max(0, timing.answer - (GetTime() - t_browse))
            end
            note_list(results, whole)
            if results then
                -- params.skip_key leaves out items the caller needs only the lowest price of,
                -- which the item list already gives (the Post tab's other gear endings: one search
                -- each made a Merc Sword take about 25 requests, build 7)
                local item_keys = {}
                for _, result in ipairs(results) do
                    if not (state.params.skip_key and state.params.skip_key(result)) then
                        tinsert(item_keys, result.itemKey)
                    end
                end
                scan_item_keys(item_keys)
            end
        end
        check_aborted(scan_state)
        if state.result and state.result.throttled then
            break
        end
        state.query_index = state.query_index + 1
    end
	complete()
end

watch_replicate()
