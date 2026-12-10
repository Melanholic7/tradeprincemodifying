select(2, ...) 'tp.tabs.search'

local auction_listing = require 'tp.gui.auction_listing'
local tp = require 'tp'
local info = require 'tp.util.info'
local filter_util = require 'tp.util.filter'
local scan = require 'tp.core.scan'
local buy_bar = require 'tp.gui.buy_bar'
local money = require 'tp.util.money'
local gui = require 'tp.gui'
local history = require 'tp.core.history' -- Trade Prince: the figures over the results (count_under)
local deal_rule = require 'tp.core.deal_rule' -- Trade Prince: the Deals rule, for the deals figure (count_under)
local sheet = require 'tp.gui.sheet' -- the verdict the sheet gives, for the deals figure (count_under)
local item_facts = require 'tp.core.item_facts' -- what is listed of an item, as the sheet reads it (count_under)

-- What the Upgrades part answers when it is loaded (TradePrince_Upgrades, tabs/search/upgrades.lua, which defines these
-- again in this module as it loads, after this file): without it no row waits on a scorer and there is no upgrades bar.
-- (2026-12-02, when the gear scorers became a part of their own.)
function M.undecided_count(search)
    return search and search.undecided and #search.undecided or 0
end
function M.upgrade_bar_on()
    return false
end
function M.upgrade_counts()
    return 0, 0, 0
end
function M.upgrade_repick()
end
function M.hold_undecided()
end

-- (the addon's own popups, tp.popups: main.lua; shown by tp.show_popup)
-- (aux's "One of your alert queries matched!" and "Okay" until 2026-12-03, the words audit: a favorite with its alert on)
tp.popups.SCAN_ALERT = {
    text = 'A favorite search with its alert on found an auction.',
    button1 = 'OK',
}

-- 1234567 as "1,234,567"
local function thousands(n)
    local text = tostring(n)
    while true do
        local done
        text, done = gsub(text, '^(%d+)(%d%d%d)', '%1,%2')
        if done == 0 then return text end
    end
end

-- how many auctions a search keeps for its table. More than this and every redraw (sorting and
-- grouping them) costs the player frame rate; the rest is still read for prices.
M.TABLE_LIMIT = 2000

-- 0.8.2.1 build 6. On Forever one popular piece of
-- gear can be hundreds of auctions at one price (Linen Belt: 585 sellers at 1s), each a record, all
-- shown as one row. A Full search for linen filled the table's 2,000 with a few such items and the
-- items read later did not show. A search now keeps at most FOLD_KEEP real auctions per price row
-- and only counts the rest ("folded"): the row still says how many are for sale and from how many
-- sellers, and buying it buys one of the kept auctions, at the price shown. When a row is down to
-- fewer than REFILL_AT kept auctions while more are counted, its item is read again.
-- Trade goods come one record per price already and are never folded; nor are auctions without a
-- buyout (each keeps its row), the player's own, or ones the player bid on.
M.FOLD_KEEP = 20
M.REFILL_AT = 5

local function foldable(record)
    return not (record.commodity or record.fast or record.own or record.high_bidder or record.contains_own)
        and (record.buyout_price or 0) > 0
end

local function fold_key(record)
    return record.item_search_key and scan.item_key_string(record.item_search_key) or record.item_key or ''
end

-- what a search holds: records (the table's), kept[row] (the real auctions kept for each price
-- row), folded[row][item key] (the auctions only counted: how many, units, sellers, price),
-- folded_seen (their signatures, so Live does not take them for new auctions), not_shown (units
-- past the table's limit) and version (collection_changed). A Live round fills one of its own and
-- takes it over when it ends.
function M.new_collection()
    return {records = {}, kept = {}, folded = {}, folded_seen = {}, version = 0}
end

-- What a search holds changed: an auction read, bought, gone or read again, or all of it at once. Its
-- version moves, and what is counted from it (Found and the other figures over the results) is counted
-- again at the next look. Whatever changes the records, their counts or what is kept calls this.
function M.collection_changed(c)
    c.version = c.version + 1
end

function M.reset_collection(c)
    c.records, c.kept, c.folded, c.folded_seen, c.not_shown = {}, {}, {}, {}, nil
    collection_changed(c)
    c.figures = nil -- (the figures about the results that were: update_results_summary)
    -- Trade Prince: and what an upgrade search holds beside its list (upgrades.lua): the rows not told
    -- yet, and whether its picks were made
    c.undecided, c.settling, c.picked = nil, nil, nil
end

local function fold(c, record)
    local row, key = record.fold_group, fold_key(record)
    c.folded[row] = c.folded[row] or {}
    local entry = c.folded[row][key]
    if not entry then
        -- named: auctions per named seller; ids: the auctions counted, to take one off when bought
        entry = {auctions = 0, units = 0, unnamed = 0, named = {}, ids = {}, name = record.name, unit_price = record.unit_buyout_price}
        c.folded[row][key] = entry
    end
    local auctions = record.auction_count or 1
    entry.auctions = entry.auctions + auctions
    entry.units = entry.units + auctions * (record.count or 1)
    if record.owner then
        entry.named[record.owner] = (entry.named[record.owner] or 0) + 1
    else
        entry.unnamed = entry.unnamed + max(1, record.seller_count or 1)
    end
    if record.auction_id then
        entry.ids[record.auction_id] = {auctions, record.owner or max(1, record.seller_count or 1)}
    end
    if record.sniping_signature then
        c.folded_seen[record.sniping_signature] = true
    end
end

local function not_shown(c, record)
    c.not_shown = (c.not_shown or 0) + (record.count or 1) * (record.auction_count or 1)
end

-- one auction read by a search: into the table, counted on its row, or past the table's limit.
-- validator: the search's own check, used again when the row's item is read again (refill)
function M.collect(c, record, validator)
    collection_changed(c)
    if not foldable(record) then
        if #c.records < TABLE_LIMIT then
            tinsert(c.records, record)
        else
            not_shown(c, record)
        end
        return
    end
    local row = auction_listing.price_group(record)
    record.fold_group, record.refill_validator = row, validator
    local kept = c.kept[row]
    if kept and (#kept >= FOLD_KEEP or #c.records >= TABLE_LIMIT) then
        -- the row is shown already: count this auction. The row offers the lowest starting bid
        -- of its auctions, so an auction with a lower bid than the highest kept one takes its place.
        local high, high_i
        for i, r in ipairs(kept) do
            if not high or (r.bid_price or 0) > (high.bid_price or 0) then
                high, high_i = r, i
            end
        end
        local index = high and (record.bid_price or 0) < (high.bid_price or 0) and tp.key(c.records, high)
        if index then
            c.records[index], kept[high_i] = record, record
            fold(c, high)
        else
            fold(c, record)
        end
    elseif #c.records < TABLE_LIMIT then
        c.kept[row] = kept or {}
        tinsert(c.kept[row], record)
        tinsert(c.records, record)
    else
        not_shown(c, record)
    end
end

-- the units a search counted without keeping, on rows the table still shows
function M.folded_units(c)
    local units = 0
    for row, entries in pairs(c.folded or empty) do
        if c.kept[row] and #c.kept[row] > 0 then
            for _, entry in pairs(entries) do
                units = units + entry.units
            end
        end
    end
    return units
end

-- the Clear button
function M.clear_results(search)
    while tremove(search.records) do end
    tp.wipe(search.kept)
    tp.wipe(search.folded)
    tp.wipe(search.folded_seen)
    search.not_shown = nil
    search.figures = nil
    collection_changed(search)
    search.table:SetDatabase()
end

NORMAL_MODE, LIVE_MODE = {}, {}

mode = nil


function tp.event.LOADED()
    new_search(nil, NORMAL_MODE)
end

function update_mode(mode)
    _M.mode = mode
    update_live_button(true)
end

do
    local searches = {}
    local search_index = 1

    function M.clear_selection()
        if searches[search_index] then
            searches[search_index].table:SetSelectedRecord()
        end
    end

    function current_search()
        return searches[search_index]
    end

    -- /prince memory detail
    function M.memory_counts()
        local records = 0
        for _, search in ipairs(searches) do
            records = records + #(search.records or empty)
        end
        return #searches, records
    end

    function M.set_nav_enabled(button, enabled)
        if enabled then
            button:Enable()
            button:SetAlpha(1)
        else
            button:Disable()
            button:SetAlpha(.35)
        end
    end

    function update_search(index)
        searches[search_index].table:Hide()
        searches[search_index].table:SetSelectedRecord()

        search_index = index

        searches[search_index].table:Show()

        search_box:SetText(searches[search_index].filter_string or '')
        -- the arrows stay in place and fade when there is nowhere to go, so the row
        -- of buttons never shifts
        set_nav_enabled(previous_button, search_index > 1)
        set_nav_enabled(next_button, search_index < #searches)
        update_mode(searches[search_index].mode)
        update_start_stop()
        update_continuation()
        update_done()
    end

    function new_search(filter_string, mode)
        while #searches > search_index do
            tremove(searches)
        end
        local search = new_collection()
        search.filter_string, search.mode = filter_string, mode
        tinsert(searches, search)
        if #searches > 5 then
            tremove(searches, 1)
            tinsert(tables, tremove(tables, 1))
            search_index = 4
        end

        tp.status_bar:update_status(1, 1)

        search.table = tables[#searches]
        -- (a new search lists all: the figure picked was about the last one's results)
        figure_shown = 'all'
        figures:light_filter()
        search.table:SetSort(1, 2, 3, 4, 5, 6, 7, 8, 9)
        search.table:Reset()
        search.table:SetDatabase(search.records, search.folded)

        update_search(#searches)
    end

    function previous_search()
        search_box:ClearFocus()
        update_search(search_index - 1)
        set_subtab(RESULTS)
    end

    function next_search()
        search_box:ClearFocus()
        update_search(search_index + 1)
        set_subtab(RESULTS)
    end
end

-- Row 1 (frame.lua): Search after the box, and Resume after Search while there is more to read; the
-- tuners at the right edge a group's gap after them. The box ends at Search and takes what is left.
-- (Pause stands on Search, wherever it is.)
-- the first of the tools at row 1's right, which Search and Resume stand a group's gap left of: Find upgrades where the
-- Upgrades part shows it (since 0.10, item 14: TradePrince_Upgrades, upgrades.lua), else Pinned & recent
local function tools_left()
    local find = find_upgrades_button
    return find and find:IsShown() and find or history_button
end
function update_continuation()
    local search = current_search()
    start_button:ClearAllPoints()
    resume_button:ClearAllPoints()
    resume_button:SetPoint('RIGHT', tools_left(), 'LEFT', -gui.GROUP_GAP, 0)
    if search.continuation then
        resume_button:SetText(search.mode == LIVE_MODE and 'Resume live' or 'Resume')
        resume_button:SetWidth(search.mode == LIVE_MODE and RESUME_LIVE_WIDTH or RESUME_WIDTH)
        resume_button:Show()
        start_button:SetPoint('RIGHT', resume_button, 'LEFT', -gui.GAP, 0)
    else
        resume_button:Hide()
        start_button:SetPoint('RIGHT', tools_left(), 'LEFT', -gui.GROUP_GAP, 0)
    end
end

-- the Fast / Full switch next to Search; the choice is kept
function M.set_full_search(full)
    tp.account_data.full_search = full and true or false
    update_fast_switch()
end

function M.update_fast_switch()
    gui.set_selected(full_button, tp.account_data.full_search) -- the Every auction check button
end

function discard_continuation()
    scan.abort()
    current_search().continuation = nil
    update_continuation()
end

function update_start_stop()
    if current_search().active then
        stop_button:Show()
        start_button:Hide()
    else
        start_button:Show()
        stop_button:Hide()
    end
end

-- Live mode (tp's real time mode). Forever has no result pages to watch, so a round
-- reads the whole search again and replaces the table with what is listed now. After a round the
-- Live button counts down LIVE_INTERVAL seconds to the next one ("Live 4s"), and says "Updating"
-- during a round. Pause stops it until Resume; leaving the Search tab holds it and coming back
-- carries on. A new auction that matches one of your alert favorites brings up the alert.
-- 5 until 0.8.2.2; 2 since.
-- A round of one exact item is about two requests, so the pause was most of the time between looks.
LIVE_INTERVAL = 2

live_search = nil

local function reselect(search, signature)
    if not signature then return end
    for _, record in ipairs(search.records) do
        if record.search_signature == signature then
            search.table:SetSelectedRecord(record)
            return
        end
    end
    search.table:SetSelectedRecord()
end

function start_live_scan(query, search)
    search = search or current_search()
    search.live_query = query
    search.live_next = nil
    live_search = search
    update_live_button(true)

    local seen = {}
    for _, record in pairs(search.records) do
        seen[record.sniping_signature] = true
    end
    for signature in pairs(search.folded_seen or empty) do
        seen[signature] = true
    end

    -- the round's own records and counts, taken over when it ends
    local round = new_collection()
    local alerted
    scan.start {
        type = 'list',
        priority = scan.PRIORITY_WATCH,
        sort_type = search.sort_type,
        queries = { query },
        fast = search.fast,
        open = search.open,
        on_scan_start = function()
            tp.status_bar:update_status(.9999, .9999)
        end,
        on_auction = function(auction_record)
            if not seen[auction_record.sniping_signature] and (search.alert_validator or pass)(auction_record) and not alerted then
                alerted = true
                tp.show_popup('SCAN_ALERT')
                if type(FlashClientIcon) == 'function' then
                    FlashClientIcon()
                end
            end
            collect(round, auction_record, query.validator)
        end,
        on_complete = function(result)
            tp.status_bar:update_status(1, 1)
            if result and (result.no_list or result.partial_list) then
                -- a round that got no item list, or part of one,
                -- keeps the table as it is (it emptied it, or dropped the items past the cut); the
                -- next round reads again
            elseif round.not_shown then
                -- the table keeps what it has; said next to the results and once in chat, without
                -- the popup that came up again at every round (build 5)
                if not search.live_too_many then
                    tp.print(format('Live: this search finds more than %s auctions, too many to keep updated. Narrow the search.', thousands(TABLE_LIMIT)))
                end
                search.live_too_many = true
            else
                search.live_too_many = nil
                local selected = search.table.selected and search.table.selected.search_signature
                search.records, search.kept, search.folded, search.folded_seen = round.records, round.kept, round.folded, round.folded_seen
                search.not_shown = nil
                collection_changed(search)
                search.table:SetDatabase(search.records, search.folded)
                if current_search() == search then
                    reselect(search, selected)
                end
            end
            search.live_round = (search.live_round or 0) + 1
            -- "updated just now" only for a round that brought the list
            if not (result and (result.no_list or result.partial_list)) then
                search.completed_at = time()
            end
            search.live_next = GetTime() + LIVE_INTERVAL
            update_live_button(true)
        end,
        on_abort = function()
            tp.status_bar:update_status(1, 1)
            search.live_next = nil
            -- stopped on purpose by the code below: a restart, leaving the tab, or Live turned off
            if search.live_restarting or search.live_held or search.live_stopping then
                return
            end
            pause_live(search)
        end,
    }
end

function pause_live(search)
    search.live_next = nil
    search.active = false
    search.continuation = true
    if current_search() == search then
        update_continuation()
    end
    update_start_stop()
    update_live_button(true)
end

-- a round right now (an item was opened, so its auctions show without waiting for the countdown)
function restart_live(search)
    search.live_restarting = true
    if scan.is_scanning() then
        scan.abort()
    end
    search.live_restarting = nil
    start_live_scan(search.live_query, search)
end

-- Live turned off: the search keeps its last results
function stop_live(search)
    search.live_stopping = true
    if scan.is_scanning() and live_search == search then
        scan.abort()
    end
    search.live_stopping = nil
    search.live_next = nil
    search.active = false
    search.continuation = nil
    search.mode = NORMAL_MODE
    search.complete = true
    if live_search == search then
        live_search = nil
    end
    update_continuation()
    update_start_stop()
    update_done()
    update_live_button(true)
end

-- the Pause button
function M.pause()
    local search = current_search()
    if search.mode == LIVE_MODE and search.active then
        if scan.is_scanning() then
            scan.abort()
        end
        if search.active then
            pause_live(search)
        end
    else
        scan.abort()
    end
end

-- the Live button: turning it on runs the search in the box live right away
function M.toggle_live()
    local search = current_search()
    if _M.mode == LIVE_MODE then
        update_mode(NORMAL_MODE)
        if search.mode == LIVE_MODE and (search.active or search.continuation) then
            stop_live(search)
        end
    else
        update_mode(LIVE_MODE)
        if tp.trim(search_box:GetText()) ~= '' and not search.active then
            execute(nil, false, LIVE_MODE)
        end
    end
end

-- leaving the Search tab holds a live search; coming back carries on with a round
function M.hold_live()
    local search = live_search
    if search and search.active and search.mode == LIVE_MODE then
        search.live_held = true
        if scan.is_scanning() then
            scan.abort()
        end
        search.live_next = nil
    end
end

function M.resume_held_live()
    local search = live_search
    if search and search.live_held then
        search.live_held = nil
        if search.active then
            search.live_next = GetTime()
        end
    end
end

-- 'updating', 'waiting' (and the seconds left) or 'paused' for a live search, nil otherwise
function M.live_status(search)
    if not search or search.mode ~= LIVE_MODE then
        return
    elseif search.active then
        if search.live_next then
            return 'waiting', max(0, ceil(search.live_next - GetTime()))
        end
        return 'updating'
    elseif search.continuation then
        return 'paused'
    end
end

do
    local last_text, last_look, next_update
    function M.update_live_button(force)
        if not force and GetTime() < (next_update or 0) then return end
        next_update = GetTime() + .2
        local status, seconds = live_status(current_search())
        local text, look = 'Live', _M.mode == LIVE_MODE and 'on' or 'off'
        if status == 'updating' then
            text, look = 'Updating', 'on'
        elseif status == 'waiting' then
            text, look = 'Live ' .. seconds .. 's', 'on'
        elseif status == 'paused' then
            text, look = 'Paused', 'paused'
        end
        if force or text ~= last_text then
            last_text = text
            mode_button:SetText(text)
        end
        if force or look ~= last_look then
            last_look = look
            -- on is lit like a selected tab, paused like a chosen option
            if look == 'on' then
                gui.set_selected(mode_button, true)
            elseif look == 'paused' then
                gui.style_choice(mode_button, true)
            else
                gui.set_default(mode_button)
            end
        end
    end
end

-- every frame while the Search tab is shown: start the next live round when its countdown ends
local held_for_buying = false

function M.update_live()
    local search = live_search
    -- a purchase talks to the auction house too. A live round during a trade good's
    -- price quote ended it with "Internal auction error", so rounds wait while the
    -- buy bar is buying, and a round under way is held and carries on afterwards.
    local buying = buy_bar.busy() or tp.bid_in_progress()
    if buying and not held_for_buying and search and search.active and search.mode == LIVE_MODE and not search.live_held and scan.is_scanning() then
        held_for_buying = true
        hold_live()
    elseif not buying and held_for_buying then
        held_for_buying = false
        resume_held_live()
    end
    if search and search.active and search.mode == LIVE_MODE and not search.live_held then
        if not search.live_next and not scan.is_scanning() then
            -- "Updating" with no round running (it ended without telling): carry on with a round
            search.live_next = GetTime() + 1
        elseif search.live_next and GetTime() >= search.live_next and not scan.is_scanning() and not buying then
            start_live_scan(search.live_query, search)
        end
    end
    update_live_button()
end

-- Clear's × at the search box's right end (frame.lua): the box and the results emptied, to search again. The
-- search before it stays a click on Back away.
function M.clear_search()
    search_box:SetText('')
    search_box.typed, search_box.completed = '', ''
    hide_suggestions()
    local search = current_search()
    clear_results(search)
    search.complete = false
    update_done()
    update_results_summary(true)
end

-- the × shows while there is something to clear: words in the box, or results. Asked with the summary, twice a
-- second; shown or hidden only when that changes.
function M.update_clear(search)
    local clearable = (search_box:GetText() or '') ~= '' or (search and search.records and #search.records > 0) or false
    if clearable ~= clear_button.clearable then
        clear_button.clearable = clearable
        if clearable then clear_button:Show() else clear_button:Hide() end
    end
end

-- the status bar turns gold while the results of a finished search are shown, and goes
-- back to normal on a new search, another search in the history, Clear, another sub tab or tab.
function M.update_done()
    local search = current_search()
    tp.status_bar:set_done(frame:IsShown() and frame.results:IsShown() and search and search.complete)
end

-- "Search Results 37" on the sub tab: how many items, or for one item how many price levels.
-- Trade Prince 0.6.2: what stood next to the sub tabs ("37 items, 403 for sale, searched 2m ago") is the
-- Found figure over the results now, below.
-- the rows the table shows for these records: one per price
function count_price_levels(records)
    local seen, n = {}, 0
    for _, record in ipairs(records) do
        local group = auction_listing.price_group(record) or record
        if not seen[group] then
            seen[group] = true
            n = n + 1
        end
    end
    return n
end

-- What a search found: how many items (by price key); when they are all one item, how many price levels
-- (counted only when they are the answer, nil otherwise); and how many are for sale, the auctions a row
-- counted without keeping them included
function M.found_counts(search)
    local records = search and search.records
    if not records then
        return 0, 0, 0
    end
    local units, items, item_count = 0, {}, 0
    for _, record in ipairs(records) do
        units = units + (record.count or 1) * (record.auction_count or 1)
        local key = record.price_key or record.item_key or record.item_id or record
        if not items[key] then
            items[key] = true
            item_count = item_count + 1
        end
    end
    return item_count, item_count <= 1 and count_price_levels(records) or nil, units + folded_units(search)
end

-- the number on the Search Results sub tab: items, or price levels when all results are one item
-- (items, levels: found_counts's)
function M.results_count(items, levels)
    return items > 1 and items or levels
end

-- Trade Prince 0.6.2 (the owner, 2026-11-25: "you can use some of the screen space to show this in a better
-- way by making the table take up a bit less space"; the plan he saw): four figures over the results of
-- the search shown (frame.lua, figures).
--   Found            how many items (one item: its price levels) and how many are for sale; under it the
--                    state the line beside the sub tabs said until then: when they were read, that the
--                    search still reads, or what is wrong (orange)
--   Under usual      how many for sale cost less than their usual price; under it the cheapest as a % of
--                    its usual price
--   Deals in it      how many of the items the Deals tab would list as a deal: each item's cheapest
--                    listing judged as the Deals tab and the sheet judge it, by its rule and its lot, and not a
--                    Skip by its verdict (sheet.verdict_of); under it the most one makes, each, by the verdict
--   All under usual  what buying everything under its usual price costs; under it its worth at usual
-- Nothing is counted at a redraw. Found is counted when what the search holds changed (its version,
-- collection_changed), at most twice a second (found_of); the other three once a search is read and
-- after each change, in a thread that pauses between records: a search holds up to 2,000 auctions,
-- and judging an item as the Deals tab does is the costly part.

-- a count in words, its thousands marked: "1,234 items"
local function count_text(n, word)
    return (gsub(tp.count_text(n, word), '^%d+', thousands))
end

-- the line under Found
local function found_state(search)
    if search.not_shown then
        return tp.color.orange('Table full: ' .. thousands(search.not_shown) .. ' more not shown')
    elseif search.live_too_many then
        return tp.color.orange('Too many for Live: narrow the search')
    end
    local live, seconds = live_status(search)
    if live == 'waiting' then
        return 'Live: updated ' .. (search.completed_at and time_ago(search.completed_at) or 'just now') .. ', next in ' .. seconds .. 's'
    elseif live == 'updating' then
        return 'Live: updating'
    elseif live == 'paused' then
        return 'Live: paused'
    elseif search.active then
        return 'Still searching'
    elseif search.complete and search.incomplete then
        return tp.color.orange('Some items missing: search again')
    elseif undecided_count(search) > 0 then
        -- (rows of an upgrade search the game could not tell yet: they join the list as they are told,
        -- upgrades.lua; the Upgrades bar said it until 2026-11-26)
        return thousands(undecided_count(search)) .. ' more being checked'
    elseif search.complete and search.completed_at then
        return 'Searched ' .. time_ago(search.completed_at) .. (search.fast and ', fast' or search.full_reason and ', full (uses ' .. search.full_reason .. ')' or '')
    elseif search.continuation then
        return 'Paused: Resume reads the rest'
    end
    return ''
end

-- Found's value: how many items, or at how many prices one item is listed, and how many are for sale.
-- ("3 prices" since 2026-11-26: "3 price levels" did not fit beside the figure's icon at the smallest
-- window, at the most there can be)
local function found_text(items, levels, units)
    return (items == 1 and count_text(levels, 'price') or count_text(items, 'item')) .. ', ' .. thousands(units) .. ' for sale'
end

-- whether a search has something to show: not before a search, nor after Clear (items: found_counts's)
local function searched(search, items)
    return items > 0 or search.active or search.complete or search.continuation
end

-- Found's value while the Upgrades bar narrows the list shown (upgrades.lua): how many items the search
-- found that are an upgrade, and how many of them the bar lists ("340 items, 12 shown"). The bar said
-- it itself until 2026-11-26, past the window's right edge at the smallest window. nil otherwise. Its
-- words are made again only when the counts change.
local upgrade_words = {}
local function upgrade_found_text(search)
    if search ~= current_search() or not upgrade_bar_on() then
        return
    end
    local shown, all = upgrade_counts()
    if all <= 0 then
        return
    end
    if upgrade_words.shown ~= shown or upgrade_words.all ~= all then
        upgrade_words.shown, upgrade_words.all = shown, all
        upgrade_words.text = count_text(all, 'item') .. ', ' .. thousands(shown) .. ' shown'
    end
    return upgrade_words.text
end

-- Found's value and the line under it; nil when nothing is searched
function M.found_figure(search)
    if not search then
        return
    end
    local items, levels, units = found_counts(search)
    if searched(search, items) then
        return upgrade_found_text(search) or found_text(items, levels, units), found_state(search)
    end
end

-- The other three, for what the search holds: {under (units for sale under their usual price), cost
-- (buying them all), worth (theirs at usual), cheapest (the lowest % of usual among them), known (a usual
-- price was known for any), deals (items the Deals tab would list), best (the most one of them makes,
-- each; nil with none)}. A fast search knows only each item's cheapest: its row counts as one. Your own
-- and bid-only auctions are left out, as a buy leaves them.
-- pause(i): called between records by the thread that counts; true stops the count (what it counts
-- changed meanwhile, and a new count starts).
function M.count_under(search, pause)
    -- (and which records are under usual, under_of, and each deal's item by its price key with the price judged,
    -- deal_at: what the figures list when clicked, figure_view)
    local f = {under = 0, cost = 0, worth = 0, deals = 0, known = false, under_of = {}, deal_at = {}}
    local cheapest = {} -- price key -> its cheapest record that can be bought
    -- price key -> its records: for today's market (not a fast search's, which holds each item's cheapest alone), and
    -- for the verdict, what is listed above the price (the next listing up)
    local listed = {}
    local i = 0
    for _, record in ipairs(search.records) do
        i = i + 1
        if pause and pause(i) then
            return
        end
        local key = record.price_key or record.item_key
        if key and not record.own and (record.buyout_price or 0) > 0 then
            local unit, usual = record.unit_buyout_price, history.value(key)
            if usual and usual > 0 then
                f.known = true
                if unit < usual then
                    f.under_of[record] = true
                    local auctions = record.fast and 1 or record.auction_count or 1
                    local units = (record.count or 1) * auctions
                    f.under, f.cost, f.worth = f.under + units, f.cost + record.buyout_price * auctions, f.worth + usual * units
                    local pct = 100 * unit / usual
                    if not f.cheapest or pct < f.cheapest then
                        f.cheapest = pct
                    end
                end
            end
            if not cheapest[key] or unit < cheapest[key].unit_buyout_price then
                cheapest[key] = record
            end
            listed[key] = listed[key] or {}
            tinsert(listed[key], record)
        end
    end
    -- the auctions a price row counted without keeping: at the price of the auctions it kept
    for row, entries in pairs(search.folded or empty) do
        local kept = search.kept and search.kept[row]
        local first = kept and kept[1]
        local usual = first and history.value(first.price_key or first.item_key)
        if usual and usual > 0 and first.unit_buyout_price < usual then
            for _, entry in pairs(entries) do
                f.under, f.cost, f.worth = f.under + entry.units, f.cost + first.buyout_price * entry.auctions, f.worth + usual * entry.units
            end
        end
    end
    -- each item's cheapest listing judged as its sheet judges it, which is as the Deals tab judges a deal (sheet.verdict_of;
    -- core/deal_rule.lua, judge_listed): against today's market from the item's listings the search read and our data's
    -- latest hour, a trade good by its lot (until 0.11.3 by a stack's share of Min profit here, by one unit in the sheet
    -- and by its lot in the Deals tab: three ways, 2026-12-07)
    for key, record in pairs(cheapest) do
        i = i + 1
        if pause and pause(i) then
            return
        end
        -- (and read by its verdict, as the Deals tab and the sheet beside the table read it since 0.10: a Skip is not
        -- counted, and the most one makes is the verdict's, the resale held under the next listing up. Until then a
        -- pattern at 21s 48c with the next at 21s 49c was a deal of +1g 65s here and a loss in its sheet, 2026-12-03.
        -- No verdict yet, as before two Full scans: the rule alone, as the Deals tab lists it then. What the search read
        -- of the item is what is listed of it, as the sheet beside the table is handed it: a fast search knows each item's
        -- cheapest only, which reads no market (judge_listed), until a pick reads the item into it, and the figure is
        -- counted again)
        local verdict, verdict_profit, reason, profit = sheet.verdict_of(setmetatable({deal_listings = item_facts.listing_rows(listed[key]),
            deal_records = listed[key]}, {__index = record}))
        if reason and verdict ~= 'skip' then
            profit = verdict_profit or profit
            f.deals = f.deals + 1
            f.deal_at[key] = record.unit_buyout_price
            if not f.best or profit > f.best then
                f.best = profit
            end
        end
    end
    f.worth = floor(f.worth + .5)
    return f
end

-- Which records the table lists, by a click on Under usual or Deals in it (0.10, item 12, decision 29): 'all', 'under'
-- (the records under their usual price) or 'deals' (each deal's item at the price judged, its cheapest, and any as
-- cheap). From the figures as last counted (count_under): before they are, the table lists all. A new search lists
-- all. Kept while the game runs, not saved.
figure_shown = 'all'
function M.figure_view(t, records)
    local search = current_search()
    local f = figure_shown ~= 'all' and search and search.table == t and search.figures
    if type(f) ~= 'table' then
        return records
    end
    local kept, under, deal_at = {}, f.under_of, f.deal_at
    for _, record in ipairs(records) do
        local at = figure_shown == 'deals' and deal_at[record.price_key or record.item_key]
        if figure_shown == 'under' and under[record] or at and record.unit_buyout_price <= at then
            tinsert(kept, record)
        end
    end
    return kept
end
-- the figure picked (key: 'under', 'deals' or 'all'), the table listed again and the figures drawn picked
function M.set_figure_shown(key)
    if key ~= figure_shown and (key == 'all' or key == 'under' or key == 'deals') then
        figure_shown = key
        local search = current_search()
        if search then
            search.table:SetDatabase()
        end
        figures:light_filter()
        update_results_summary(true)
    end
end

-- whether the search is reading into its own records now (a Live round reads into a list of its own,
-- taken over when it ends; its first is all there is to wait for)
local function reading(search)
    return search.active and (search.mode ~= LIVE_MODE or #search.records == 0)
end

-- whether the other three were counted, or are being counted, for what the search holds now and by the
-- Deals rule as it is now: its version moves with your Deals settings and a Full scan's usual prices
-- (core/deal_rule.lua), and the next look counts again
local function counted(search)
    return search.figures_version == search.version and search.figures_rule == deal_rule.version()
end

-- Found's counts and its value, again only when what the search holds changed
local function found_of(search)
    if not search then
        return 0, 0, 0
    end
    if search.found_version ~= search.version then
        search.found_version = search.version
        local items, levels, units = found_counts(search)
        search.found_items, search.found_levels, search.found_units, search.found_text = items, levels, units, found_text(items, levels, units)
    end
    return search.found_items, search.found_levels, search.found_units, search.found_text
end

-- Trade Prince (2026-11-26, the polish pass): the results' table says what will appear in it while it is
-- empty (CLAUDE.md: an empty list what will appear), as every tab's table does; it said nothing, under
-- figures that did: before a search (and after Clear), while one reads and has found nothing yet, while
-- Live has found nothing, when a search found nothing (or some items did not come in), and when the
-- Upgrades bar lists none of what was found. Nothing while it lists rows.
EMPTY_RESULTS = {
    before = 'Type an item or a search above and press Search. What is for sale shows here.',
    searching = 'Searching. What is found shows here as it comes in.',
    live = 'Nothing for sale matches yet. Live looks again every ' .. LIVE_INTERVAL .. ' seconds.',
    paused = 'Paused before anything was found. Resume reads the rest.',
    none = 'Nothing for sale matches this search. Check its words, or search for less.',
    missing = 'Some items did not come in: search again.', -- (as Found's line says it)
    upgrades = 'The Upgrades bar lists none of the %s found. Choose All slots, or lower At least.',
    under = 'None of these is under its usual price. Click Under usual again to list all of them.',
    deals = 'None of these is a deal by your Deals settings. Click Deals in it again to list all of them.',
}
function M.results_empty_text(search)
    local items = search and found_of(search) or 0
    if not search or not searched(search, items) then
        return EMPTY_RESULTS.before
    elseif items > 0 then
        local shown, all = upgrade_counts()
        if upgrade_bar_on() and (all or 0) > 0 and shown == 0 then
            return format(EMPTY_RESULTS.upgrades, count_text(all, 'item'))
        end
        -- (a figure picked that lists none)
        local f = search.figures
        if type(f) == 'table' and (figure_shown == 'under' and f.under == 0 or figure_shown == 'deals' and f.deals == 0) then
            return EMPTY_RESULTS[figure_shown]
        end
        return ''
    end
    local live = live_status(search)
    if live == 'paused' or not live and search.continuation and not search.active then
        return EMPTY_RESULTS.paused
    elseif live then
        return EMPTY_RESULTS.live
    elseif search.active then
        return EMPTY_RESULTS.searching
    elseif search.incomplete then
        return EMPTY_RESULTS.missing
    end
    return EMPTY_RESULTS.none
end

-- what each figure will show, before a search and after Clear
-- (2026-11-26: shorter, to fit beside the figures' icons at the smallest window)
EMPTY_FIGURES = {'Items a search finds, and how many', 'Listings under usual price', 'Deals by your settings', 'What buying them all costs'}

do
    -- what the other three show: the figures counted, or the words in their place
    local drawn
    function M.draw_figures(search)
        local tiles = figures.tiles
        local items, _, _, text = found_of(search)
        local shown = 'empty'
        if search and searched(search, items) then
            tiles.found:set(upgrade_found_text(search) or text, found_state(search))
            shown = reading(search) and (search.mode == LIVE_MODE and 'Counted after the round' or 'Counted after the search')
                or search.figures or 'Counting...'
        end
        -- (the other three only when what they show changed: Found's line moves with the clock)
        if shown == drawn then
            return
        end
        drawn = shown
        if shown == 'empty' then
            for i, tile in ipairs(tiles) do
                tile:set('', EMPTY_FIGURES[i])
            end
        elseif type(shown) == 'string' then
            tiles.under:set('', shown)
            tiles.deals:set('', shown)
            tiles.cost:set('', shown)
        else
            local f = shown
            if f.under > 0 then
                tiles.under:set(thousands(f.under) .. ' for sale', 'Cheapest: ' .. gui.percentage_historical(tp.round(f.cheapest)) .. ' of usual')
                -- (white digits on the gray line, as every amount; the whole on mouse over: worth_line)
                tiles.cost:set(money.to_string(f.cost, true), 'Worth ' .. money.to_short(f.worth, tp.color.text.enabled) .. ' at usual')
            else
                local why = f.known and 'None cheaper than usual' or 'No usual price known'
                tiles.under:set('0 for sale', why)
                tiles.cost:set(money.to_string(0, true), why)
            end
            -- (the most one makes, each: a trade good's by the unit, as the tip says; " each" on the line
            -- did not fit beside the icon)
            tiles.deals:set(count_text(f.deals, 'deal'),
                f.best and 'Best ' .. money.signed(f.best) or 'None by your settings')
        end
    end
end

-- All under usual's mouse-over: the whole of the worth its line shortens, once counted
function M.worth_line()
    local search = current_search()
    local f = search and search.figures
    return f and f.under > 0 and '\n\n' .. tp.color.gray('Worth ') .. money.to_string(f.worth, true) .. tp.color.gray(' at usual in all.') or ''
end

-- the other three counted for what the search holds now, in a thread; drawn when done
local function start_count(search)
    local version, rule = search.version, deal_rule.version()
    search.figures_version, search.figures_rule = version, rule
    tp.coro_thread(function()
        local f = count_under(search, function(i)
            tp.coro_slice(i, 200)
            return search.version ~= version or deal_rule.version() ~= rule
        end)
        if f and search.version == version then
            search.figures = f
            if current_search() == search and frame.results:IsShown() then
                draw_figures(search)
            end
            -- (a figure picked lists by the count: the table again by the one just made)
            if figure_shown ~= 'all' and current_search() == search then
                search.table:SetDatabase()
            end
        end
    end)
end

do
    local last_count, last_recipe, next_update = nil, nil, 0
    -- twice a second: Found's line moves with the clock ("searched 2m ago", "next in 2s"); what is
    -- counted is counted again only when the search changed, and each text is touched only when it
    -- changed (a figure's tile keeps what it shows)
    function M.update_results_summary(force)
        if not force and GetTime() < next_update then return end
        next_update = GetTime() + .5
        local search = current_search()
        local count = results_count(found_of(search))
        if count ~= last_count then
            last_count = count
            -- (on the results' page choice, muted, as a tab's count: the accent is for what is chosen)
            -- (the count in the label gray: the note gray read 3.2:1 on the chosen segment's fill, this 4.6:1)
            search_results_button:SetText(count > 0 and 'Search results  ' .. tp.color.label.enabled(thousands(count)) or 'Search results')
        end
        if search and frame.results:IsShown() then
            if search.table and not reading(search) and not counted(search) then
                start_count(search)
            end
            draw_figures(search)
        end
        -- the table's words while it is empty (results_empty_text), touched only when they change
        if frame.results:IsShown() then
            local empty = results_empty_text(search)
            if empty ~= results_empty.shown then
                results_empty.shown = empty
                results_empty:SetText(empty)
            end
        end
        update_clear(search)
        -- a recipe search's cost, in the bottom bar
        local recipe = search and search.recipe and search.records and #search.records > 0 and recipe_summary(search) or ''
        if recipe ~= last_recipe then
            last_recipe = recipe
            recipe_label:SetText(recipe)
        end
    end
end

function start_search(queries, continuation)
    local current_query, current_page, start_query, start_page
    local alerted, validator

    local search = current_search()
    search.next_redraw, search.redraw_due = nil, nil
    search.complete = false
    search.incomplete = nil
    search.not_shown = nil
    update_done()

    if continuation then
        start_query, start_page = unpack(continuation)
        for i = 1, start_query - 1 do
            tremove(queries, 1)
        end
        queries[1].blizzard_query.first_page = (queries[1].blizzard_query.first_page or 0) + start_page - 1
        search.table:SetSelectedRecord()
    else
        start_query, start_page = 1, 1
    end


    scan.start {
        label = 'your search on the Search tab',
        type = 'list',
        sort_type = search.sort_type,
        queries = queries,
        fast = search.fast,
        open = search.open,
        alert_validator = search.alert_validator,
        on_scan_start = function()
            tp.status_bar:update_status(0, 0)
        end,
        on_page_loaded = function(_, total_scan_pages)
            current_page = current_page + 1
            total_scan_pages = total_scan_pages + (start_page - 1)
            total_scan_pages = max(total_scan_pages, 1)
            current_page = min(current_page, total_scan_pages)
            tp.status_bar:update_status(current_page / total_scan_pages, current_query / #queries)
        end,
        -- the table is drawn again at most four times a second while
        -- the search runs, and once when it ends. It was after every item read, and each time sorts
        -- every row: a search of a few hundred items sorted up to 2,000 rows a few hundred times.
        on_page_scanned = function()
            if GetTime() >= (search.next_redraw or 0) then
                search.next_redraw = GetTime() + .25
                search.redraw_due = nil
                search.table:SetDatabase()
            else
                search.redraw_due = true
            end
        end,
        on_start_query = function(index)
            current_query = current_query and current_query + 1 or start_query
            current_page = current_page and 0 or start_page - 1
            -- the search's own check, kept with each row to read its item again
            validator = queries[index] and queries[index].validator
        end,
        on_auction = function(auction_record)
            -- once per search, as in Live mode (it was shown again for every matching auction)
            if not alerted and (search.alert_validator or pass)(auction_record) then
                alerted = true
                tp.show_popup('SCAN_ALERT')
            end
            -- 0.8.2.1 build 5 (build 4 test, on the "Table full!" popup of a Full search for
            -- linen: "I had to close this error"): past the table's limit nothing pops up; the line
            -- next to the results says how much is not shown, and chat says it once at the end
            -- gear at one price keeps about 20 auctions and counts the rest
            collect(search, auction_record, validator)
        end,
        -- Trade Prince: rows a condition could not tell yet (whether they are an upgrade) are kept
        -- aside and asked about again, in place of reading the list again (upgrades.lua)
        on_undecided = function(auction_record, check)
            hold_undecided(search, auction_record, check)
        end,
        on_complete = function(result)
            tp.status_bar:update_status(1, 1)
            search.complete = true
            search.completed_at = time()
            -- said next to the results too, not only in chat
            search.incomplete = result and (result.no_list or result.partial_list) and true or nil
            if search.not_shown then
                tp.print(format('The results table is full (%s auctions). %s more for sale were read for prices but are not shown: narrow the search to see them.',
                    thousands(TABLE_LIMIT), thousands(search.not_shown)))
            end
            if search.redraw_due then
                search.redraw_due = nil
                search.table:SetDatabase()
            end
            update_done()
            remember_search_result(search.filter_string, search.records)

            if current_search() == search and frame.results:IsVisible() and #search.records == 0 then
                set_subtab(SAVED)
            end

            search.active = false
            update_start_stop()

            -- fast mode: an item clicked while the list was loading, or the only item found
            if search.fast then
                local pending = search.pending_open
                search.pending_open = nil
                if not pending and #search.records == 1 and search.records[1].fast then
                    pending = search.records[1]
                end
                if pending and current_search() == search and search.table:ContainsRecord(pending) then
                    open_item(search, pending)
                end
            end
        end,
        on_abort = function()
            tp.status_bar:update_status(1, 1)
            if search.redraw_due then
                search.redraw_due = nil
                search.table:SetDatabase()
            end

            if current_query then
                search.continuation = { current_query, current_page + 1 }
            else
                search.continuation = { start_query, start_page }
            end
            if current_search() == search then
                update_continuation()
            end

            search.active = false
            update_start_stop()
        end,
    }
end

-- fast mode reads only the item list (each item once, with its lowest price). A search
-- for one exact item, or one using a condition the list does not have (seller, time left, bid),
-- reads every auction as before; so does every search when Full is chosen. Tooltip text is checked
-- on the list since 0.8.2.
-- Returns whether the search is fast, and why not when a condition is the reason.
function M.fast_choice(queries)
    if tp.account_data.full_search then
        return false
    end
    for _, query in ipairs(queries) do
        if query.full_reason then
            return false, query.full_reason
        elseif query.exact then
            return false
        end
    end
    return true
end

function M.execute(_, resume, mode)
    local mode_given = mode ~= nil

    if resume then
        mode = current_search().mode
    elseif mode == nil then
        mode = _M.mode
    end

    if resume then
        search_box:SetText(current_search().filter_string)
    end
    local filter_string = search_box:GetText()
    -- an empty search bar listed the whole auction house up to the table's limit of
    -- 2,000 rows, with a "Table full" popup
    if tp.trim(filter_string) == '' then
        tp.print('Type something to search for.')
        return
    end

    -- a new search of any kind ends Live. A saved or recipe search
    -- started while Live was on was refused as a multi-query: the search bar showed the new search
    -- while Live kept updating the old one. Only the Live button itself starts a live search.
    if not resume and not mode_given and mode == LIVE_MODE and current_search() and filter_string ~= current_search().filter_string then
        mode = NORMAL_MODE
        update_mode(NORMAL_MODE)
    end

    local queries, error = filter_util.queries(filter_string)
    if not queries then
        tp.print('Search not run: ' .. error .. '.')
        return
    elseif mode == LIVE_MODE then
        if #queries > 1 then
            tp.print('Live runs one search at a time: remove the ; and what follows it.')
            return
        end
    end

    local fast, full_reason = fast_choice(queries)

    if resume and current_search().fast then
        -- a fast list is quick to read again from the start
        resume = false
        local search = current_search()
        reset_collection(search)
        search.table:Reset()
        search.table:SetDatabase(search.records, search.folded)
    elseif resume then
        current_search().table:SetSelectedRecord()
    end
    if not resume then
        -- a recipe search: started from the profession window, or run again from a saved one
        local recipe = take_pending_recipe() or saved_recipe(filter_string)
        local prettified = tp.join(tp.map(tp.copy(queries), function(filter) return filter.prettified end), ';')
        if filter_string ~= current_search().filter_string then
            if current_search().filter_string then
                new_search(filter_string, mode)
            else
                current_search().filter_string = filter_string
            end
            new_recent_search(filter_string, prettified, recipe)
        else
            if recipe then
                new_recent_search(filter_string, prettified, recipe)
            end
            local search = current_search()
            reset_collection(search)
            search.table:Reset()
            search.table:SetDatabase(search.records, search.folded)
        end
        local search = current_search()
        search.mode = mode
        search.fast, search.full_reason = fast, full_reason
        search.open, search.pending_open = {}, nil
        search.recipe = recipe
        if mode ~= LIVE_MODE then
            search.sort_type = 'unitprice'
        end
        search.alert_validator = get_alert_validator()
    end

    local continuation = resume and current_search().continuation
    local search = current_search()
    if live_search and live_search ~= search and live_search.active then
        -- one live search at a time: the old one stops where it is
        stop_live(live_search)
    end
    search.live_stopping = true
    discard_continuation()
    search.live_stopping = nil
    current_search().active = true
    update_start_stop()
    search_box:ClearFocus()
    set_subtab(RESULTS)
    if mode == LIVE_MODE then
        start_live_scan(queries[1])
    else
        start_search(queries, continuation)
    end
end

-- Forever: every record carries its auction ID, so the selected auction can be bought or bid on
-- right away instead of first being found again by a scan as in Classic aux.
-- Item rows are buckets of identical auctions priced per item: Buyout buys one, like buying one
-- single-item auction in Classic. Both are bought from the buy bar under the results (gui/buy_bar.lua).
do
    local checked
    local remove_record

    -- buyout: the failure of a buyout, which may still go through when the house did not answer in time; a deal's is
    -- kept then, as the Deals tab keeps its own (sheet.bought)
    local function failure(search, record, buyout)
        return function(error)
            if error == 'timeout' then
                if buyout then
                    sheet.bought(record, 1, record.buyout_price, true)
                end
                buy_bar.show_message('No answer from the auction house yet', 'It may still go through: check your mail before buying again', tp.color.orange) -- (a doubt: the caution color)
            elseif error == Enum.AuctionHouseError.ItemNotFound or error == Enum.AuctionHouseError.ItemNotAvailable then
                remove_record(search, record)
            end
        end
    end

    -- what was just read of one item takes the place of its auctions in the
    -- table and of its counts
    local function replace_key(search, key, fresh)
        local key_string = scan.item_key_string(key)
        for i = #search.records, 1, -1 do
            local record = search.records[i]
            if not record.commodity and record.item_search_key and scan.item_key_string(record.item_search_key) == key_string then
                tremove(search.records, i)
                local kept = record.fold_group and search.kept[record.fold_group]
                local j = kept and tp.key(kept, record)
                if j then tremove(kept, j) end
            end
        end
        for row, entries in pairs(search.folded) do
            entries[key_string] = nil
            if not next(entries) then
                search.folded[row] = nil
            end
        end
        for _, record in ipairs(fresh) do
            collect(search, record, record.refill_validator)
        end
        collection_changed(search)
        upgrade_repick(search) -- Trade Prince: the Pick column's marks go with the rows (upgrades.lua)
        search.table:SetDatabase()
        -- the row ran out of kept auctions before this read came back (remove_record): select it again
        local row = search.reselect_row
        search.reselect_row = nil
        if row and not search.table.selected and current_search() == search then
            for _, info_row in ipairs(search.table.rowInfo) do
                for _, child in ipairs(info_row.children) do
                    if child.record.price_group == row then
                        search.table:SetSelectedRecord(child.record)
                        return
                    end
                end
            end
        end
    end

    -- A row of folded auctions is down to its last few kept ones: read its item again so the row
    -- keeps real auctions to buy while the count says more are listed. It waits for a search under
    -- way (a new scan would stop it) and for a trade good's quote (a request in between ends it with
    -- "Internal auction error", 0.4.1), not for gear purchases: a player buying one after
    -- another always has one on its way, and the row would run out first. Trade Prince already reads an item
    -- again after buying from it (sync_bucket). Live rounds read everything again anyway.
    local function refill(search, record)
        local row, key = record.fold_group, record.item_search_key
        search.refilling = search.refilling or {}
        if not key or search.refilling[row] or (search.mode == LIVE_MODE and search.active) then
            return
        end
        search.refilling[row] = true
        local records, validator = search.records, record.refill_validator
        -- only for the search on screen: a read started after the player left the Search tab would
        -- come between another tab's own reads (found by a test that went on to the Sniper)
        local function wanted()
            return search.records == records and current_search() == search and frame:IsShown()
        end
        tp.coro_thread(function()
            local t0 = GetTime()
            while wanted() and (scan.is_scanning() or buy_bar.busy()) and GetTime() - t0 < 30 do
                tp.coro_wait()
            end
            if not wanted() or scan.is_scanning() or buy_bar.busy() then
                search.refilling[row] = nil
                return
            end
            local fresh = {}
            scan.start{
                type = 'list',
                priority = scan.PRIORITY_BACKGROUND,
                quiet = true,
                no_view = true, -- one version of an item is not a look at the whole item
                queries = {{item_keys = {key}, validator = validator}},
                on_auction = function(auction_record)
                    auction_record.refill_validator = validator
                    tinsert(fresh, auction_record)
                end,
                on_complete = function(result)
                    search.refilling[row] = nil
                    if wanted() and not (result and result.unread) then
                        replace_key(search, key, fresh)
                    end
                end,
                on_abort = function()
                    search.refilling[row] = nil
                end,
            }
        end)
    end

    -- an auction left the table (bought, or gone from the auction house)
    function remove_record(search, record)
        local row = record.fold_group
        if row and not tp.key(search.records, record) then
            -- bought while its item was read again (refill): what was read may hold the same
            -- auction, kept or counted
            for _, other in ipairs(search.records) do
                if other ~= record and other.auction_id == record.auction_id and other.fold_group == row then
                    return remove_record(search, other)
                end
            end
            local entry = search.folded[row] and search.folded[row][fold_key(record)]
            local counted = entry and record.auction_id and entry.ids[record.auction_id]
            if counted then
                entry.ids[record.auction_id] = nil
                entry.auctions = max(0, entry.auctions - counted[1])
                entry.units = max(0, entry.units - counted[1] * (record.count or 1))
                local seller = counted[2]
                if type(seller) == 'string' then
                    entry.named[seller] = (entry.named[seller] or 1) - 1
                    if entry.named[seller] <= 0 then entry.named[seller] = nil end
                else
                    entry.unnamed = max(0, entry.unnamed - seller)
                end
                collection_changed(search)
                search.table:SetDatabase()
            end
            return
        end
        local kept = row and search.kept[row]
        local i = kept and tp.key(kept, record)
        if i then
            tremove(kept, i)
        end
        if i and #kept == 0 and search.folded[row] and search.table.selected == record then
            -- the row's last kept auction, with more counted: the row is gone until its item is
            -- read again. Nothing else is selected meanwhile (the next row is another price), and
            -- the row is selected again when the read comes back (replace_key).
            search.reselect_row = row
            search.table:SetSelectedRecord()
            checked = nil
            buy_bar.show_note(record.name, 'Reading more of its auctions...')
        end
        collection_changed(search)
        search.table:RemoveAuctionRecord(record)
        if i and #kept < REFILL_AT and search.folded[row] then
            refill(search, record)
        end
    end

    local function same_bucket(result, record)
        return result.itemLink == record.link
            and (result.buyoutAmount or 0) == record.raw_buyout
            and (result.bidAmount or 0) == record.raw_bid
            and not (#result.owners == 1 and result.containsOwnerItem)
    end

    local function find_bucket(record)
        local key = record.item_search_key
        for i = 1, C_AuctionHouse.GetNumItemSearchResults(key) do
            local result = C_AuctionHouse.GetItemSearchResultInfo(key, i)
            if result and same_bucket(result, record) then
                return result
            end
        end
    end

    -- One auction of a bucket was bought (or bid on). The bucket carries on under a new auction
    -- ID, so re-read the item's results to pick it up before the next purchase.
    local function sync_bucket(search, record)
        record.auction_count = record.auction_count - 1
        if record.auction_count <= 0 then
            remove_record(search, record)
            return
        end
        record.syncing = true
        collection_changed(search)
        search.table:SetDatabase()
        local key, old_id = record.item_search_key, record.auction_id
        tp.coro_thread(function()
            local updated, closed
            local listener_id = tp.event_listener('ITEM_SEARCH_RESULTS_UPDATED', function(item_key)
                if item_key and item_key.itemID == key.itemID then
                    updated = true
                end
            end)
            local close_id = tp.event_listener('AUCTION_HOUSE_CLOSED', function()
                closed = true
            end)
            local t0 = GetTime()
            while not updated and not closed and GetTime() - t0 < 1.5 do
                -- the update may already have arrived before this started listening
                local bucket = find_bucket(record)
                if bucket and bucket.auctionID ~= old_id then
                    updated = true
                    break
                end
                tp.coro_wait()
            end
            local timed_out
            if not updated and not closed then
                -- the client no longer holds this item's results; ask for them again, once any
                -- search running now has ended (it used to be stopped, so a search started right
                -- after buying was cut off; found with the slow test auction house). The row stays
                -- busy meanwhile, so it cannot be bought at the old auction ID.
                t0 = GetTime()
                while not closed and scan.is_scanning() and GetTime() - t0 < 30 do
                    tp.coro_wait()
                end
                t0 = GetTime()
                while not closed and not C_AuctionHouse.IsThrottledMessageSystemReady() do
                    if GetTime() - t0 >= scan.THROTTLE_TIMEOUT then
                        timed_out = true
                        tp.print(scan.THROTTLE_TEXT)
                        break
                    end
                    tp.coro_wait()
                end
                if not closed and not timed_out then
                    C_AuctionHouse.SendSearchQuery(key, {{sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false}}, true)
                    t0 = GetTime()
                    while not updated and not closed and GetTime() - t0 < 5 do
                        tp.coro_wait()
                    end
                end
            end
            tp.kill_listener(listener_id)
            tp.kill_listener(close_id)
            record.syncing = nil
            if closed or timed_out then
                search.table:SetDatabase()
                return
            end
            local bucket = find_bucket(record)
            if bucket and (bucket.auctionID ~= old_id or updated) then
                record.auction_id = bucket.auctionID
                record.auction_count = max(1, bucket.quantity or 1)
                collection_changed(search)
                search.table:SetDatabase()
            else
                remove_record(search, record)
            end
        end)
    end

    -- The tiers of a commodity the player can buy, cheapest first
    local function commodity_tiers(search, item_id)
        local tiers = {}
        for _, record in ipairs(search.records) do
            if record.commodity and record.item_id == item_id and not record.own then
                tinsert(tiers, record)
            end
        end
        sort(tiers, function(a, b) return a.commodity_unit_price < b.commodity_unit_price end)
        return tiers
    end

    -- A purchase took the cheapest units first, so update the displayed tiers the same way
    local function consume_commodity(search, item_id, quantity)
        local remaining = quantity
        for _, tier in ipairs(commodity_tiers(search, item_id)) do
            if remaining <= 0 then break end
            local taken = min(remaining, tier.count)
            remaining = remaining - taken
            if taken == tier.count then
                local index = tp.key(search.records, tier)
                if index then tremove(search.records, index) end
            else
                info.set_commodity_count(tier, tier.count - taken)
            end
        end
        collection_changed(search)
        search.table:SetDatabase()
    end

    -- Re-read the listings of one commodity (after its price went up), replacing its rows
    local function refresh_commodity(search, item_id)
        local fresh = {}
        scan.start{
            type = 'list',
            queries = {{item_keys = {C_AuctionHouse.MakeItemKey(item_id)}}},
            on_auction = function(record)
                tinsert(fresh, record)
            end,
            on_complete = function(result)
                -- do not wipe existing commodity rows if the refresh timed out or was throttled
                if not scan.saw_everything(result) then
                    return
                end
                for i = #search.records, 1, -1 do
                    if search.records[i].commodity and search.records[i].item_id == item_id then
                        tremove(search.records, i)
                    end
                end
                for _, record in ipairs(fresh) do
                    tinsert(search.records, record)
                end
                collection_changed(search)
                search.table:SetDatabase()
            end,
        }
    end

    local function show_commodity(search, record)
        local item_info = info.item(record.item_id)
        buy_bar.show_commodity{
            item_id = record.item_id,
            name = record.name,
            texture = record.texture,
            quality = record.quality,
            max_stack = item_info and item_info.max_stack or 1,
            tiers = function() return commodity_tiers(search, record.item_id) end,
            on_success = function(n, paid)
                sheet.bought(record, n, paid) -- (a deal keeps its plan, as on the Deals tab: gui/sheet.lua, bought)
                consume_commodity(search, record.item_id, n)
            end,
            on_refresh = function() refresh_commodity(search, record.item_id) end,
        }
    end

    local function show_item(search, record)
        buy_bar.show_item{
            record = record,
            name = record.name,
            texture = record.texture,
            quality = record.quality,
            own = info.is_player(record.owner) or record.own,
            busy = function()
                return record.syncing or tp.bid_in_progress() or not search.table:ContainsRecord(record)
            end,
            -- on_bought: the buy bar says what was bought and holds Buy for a moment (0.8.2.2)
            on_buy = function(on_bought)
                tp.place_bid(record.auction_id, record.buyout_price, function()
                    sheet.bought(record, 1, record.buyout_price) -- (a deal keeps its plan, as on the Deals tab: gui/sheet.lua, bought)
                    do (on_bought or pass)() end
                    sync_bucket(search, record)
                end, failure(search, record, true))
            end,
            on_bid = function()
                tp.place_bid(record.auction_id, record.bid_price, function()
                    if record.auction_count and record.auction_count > 1 then
                        sync_bucket(search, record)
                    elseif record.bid_price < record.buyout_price then
                        info.bid_update(record)
                        collection_changed(search)
                        search.table:SetDatabase()
                    else
                        remove_record(search, record)
                    end
                end, failure(search, record))
            end,
        }
    end

    function find_auction(record)
        local search = current_search()
        checked = record
        if not search.table:ContainsRecord(record) then
            buy_bar.clear()
        elseif record.fast then
            open_item(search, record)
        elseif record.commodity then
            -- Forever: commodities are bought by quantity, whichever row is selected
            show_commodity(search, record)
        else
            show_item(search, record)
        end
    end

    -- fast mode. The rows of an opened item replace its list row and stay expanded;
    -- the cheapest one is selected for the buy bar.
    function replace_item(search, fast_record, loaded)
        for i = #search.records, 1, -1 do
            local record = search.records[i]
            if record.fast and record.item_key == fast_record.item_key then
                tremove(search.records, i)
            end
        end
        local cheapest
        for _, record in ipairs(loaded) do
            -- an opened item's rows keep about 20 auctions each too
            collect(search, record, fast_record.validator)
            if not record.own and record.buyout_price > 0 and (not cheapest or record.unit_buyout_price < cheapest.unit_buyout_price) then
                cheapest = record
            end
        end
        -- the cheapest may have been counted, not kept: select a kept auction of its row
        if cheapest and not tp.key(search.records, cheapest) then
            local kept = cheapest.fold_group and search.kept[cheapest.fold_group]
            cheapest = kept and kept[1]
        end
        if loaded[1] then
            search.table.expanded[loaded[1].price_key or loaded[1].item_key] = true
        end
        -- Trade Prince (the owner, 2026-11-24: "the Pick column value disappears when an item is selected
        -- and the listing expand under it"): the row the marks were on is gone, and its auctions came
        -- without them. The marks are made again for the list as it is now (upgrades.lua).
        collection_changed(search)
        upgrade_repick(search)
        search.table:SetDatabase()
        if tp.account_data.debug_timing and cheapest and ceil(cheapest.unit_buyout_price) ~= ceil(fast_record.unit_buyout_price) then
            tp.print(format('Fast list: %s lowest %s, its auctions: %s', fast_record.name, money.to_string(fast_record.unit_buyout_price, true), money.to_string(cheapest.unit_buyout_price, true)))
        end
        if current_search() ~= search then
            return
        end
        if cheapest then
            search.table:SetSelectedRecord(cheapest)
        else
            search.table:SetSelectedRecord()
            checked = nil
            buy_bar.show_note(fast_record.name, 'Nothing left to buy: it sold or was taken down')
        end
    end

    -- fast mode. Clicking an item reads its auctions (about half a second).
    function M.open_item(search, record)
        search.open = search.open or {}
        search.open[record.item_key] = true
        buy_bar.show_note(record.name, 'Reading its auctions...')
        if search.mode == LIVE_MODE and search.active then
            restart_live(search)
            return
        elseif search.active then
            -- the item list is still loading; open it when it is done
            search.pending_open = record
            return
        end
        local loaded, undecided = {}, {}
        scan.start{
            type = 'list',
            queries = {{item_keys = {record.browse_key}, validator = record.validator}},
            on_auction = function(auction_record)
                tinsert(loaded, auction_record)
            end,
            -- Trade Prince: auctions the search's own condition cannot tell yet (upgrades.lua)
            on_undecided = function(auction_record, check)
                tinsert(undecided, {auction_record, check})
            end,
            on_complete = function(result)
                -- a timed-out or throttled read must not delete the fast row and say it sold
                if not scan.saw_everything(result) and #loaded == 0 then
                    search.open[record.item_key] = nil
                    if current_search() == search then
                        buy_bar.show_note(record.name, 'The auction house did not answer in time. Click the row to try again.', tp.color.orange)
                    end
                    return
                end
                -- Trade Prince: nor may auctions that are there, and only not told yet, read as "it sold"
                if #loaded == 0 and #undecided > 0 then
                    search.open[record.item_key] = nil
                    if current_search() == search then
                        buy_bar.show_note(record.name, 'Its auctions are still being checked. Click the row again in a moment.')
                    end
                    return
                end
                for _, held in ipairs(undecided) do
                    hold_undecided(search, held[1], held[2])
                end
                replace_item(search, record, loaded)
            end,
        }
    end

    function on_update()
        update_live()
        update_results_summary()
        local selection = current_search().table:GetSelection()
        if selection and selection.record ~= checked then
            find_auction(selection.record)
        elseif not selection and checked then
            checked = nil
            buy_bar.clear()
        end
    end
end
