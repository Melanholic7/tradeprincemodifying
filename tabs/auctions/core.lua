select(2, ...) 'tp.tabs.auctions'

local tp = require 'tp'
local scan = require 'tp.core.scan'
local scan_util = require 'tp.util.scan'
local history = require 'tp.core.history'
local price = require 'tp.core.price'
local deposits = require 'tp.core.deposits'
local outcomes = require 'tp.core.outcomes'
local owned = require 'tp.core.owned'
local info = require 'tp.util.info'
local post_price = require 'tp.core.post_price' -- Trade Prince 0.11.3: the one price to post at
local guard = require 'tp.core.guard' -- Trade Prince 0.10: the dry run (cancel_auction)

-- (one row: the figures choose what the table lists since 0.10, item 12)
-- (and away from the auction house since 0.12.0: every character's auctions as each one's last visit left them, read only;
-- kept_view)
local tab = tp.tab('Auctions', {rows = 1, anywhere = true})

-- Forever: the list comes from C_AuctionHouse.QueryOwnedAuctions (core/owned.lua reads it; on_update
-- shows it when it was read again) and auctions are cancelled by ID.

function tp.event.LOADED()
    -- a cancel counts once the auction house confirms it. The event comes for an auction that ran out too (Seen
    -- 2026-12-07, main.lua: CANCEL_CONFIRMED), so only one this tab sent counts, and only that one is told on.
    tp.event_listener('AUCTION_CANCELED', function(auction_id)
        if auction_id and cancelling[auction_id] then
            cancelling[auction_id] = nil
            cancelled[auction_id] = true
            changed()
            tp.fire_event('CANCEL_CONFIRMED', auction_id)
        end
        if tp.frame:IsShown() then
            tp.query_owned_auctions()
        end
    end)
    for _, event in ipairs{'AUCTION_HOUSE_AUCTION_CREATED', 'AUCTION_HOUSE_AUCTIONS_EXPIRED'} do
        tp.event_listener(event, function()
            if tp.frame:IsShown() then
                tp.query_owned_auctions()
            end
        end)
    end
end

-- (0.12.0) the undercut count on the tab is the visit's: the house closed, the tab opens anywhere (kept_view), where no
-- auction is checked, and its name stands alone, as a faded tab's does
function tp.event.CLOSE()
    tp.set_tab_count('Auctions', 0)
end

function tab.OPEN()
    frame:Show()
    tp.query_owned_auctions()
    refresh = true
    -- prices are checked once the list is in, unless a check is recent
    auto_check = true
end

function tab.CLOSE()
    listing:SetSelectedRecord()
    frame:Hide()
    -- (0.11.1) the check stops with the tab: what it read so far is shown, and the tab checks again when it opens
    -- (auto_check). It went on behind another tab, and the Deals tab's rounds waited for it (scan.holder).
    if checking then
        scan.abort()
    end
end

-- Trade Prince 0.12.0 (the owner, 2026-12-08, of TSM: it "always and instantly gives the user an overview of open auctions
-- and their exact duration and expiration"): away from the auction house the table lists the auctions of every character
-- of yours on this faction as each one's last whole list left them (core/owned.lua, kept_records), read only: nothing to
-- check or cancel, the controls that need the house faded and saying why (frame.lua). At the house too until the game has
-- listed this character's for the first time this session (owned.whole), where any are kept: then its own, as before.
function M.kept_view()
    return (tp.away() or not owned.whole and owned.kept_any()) and true or false
end
kept_shown = false -- whether the table was last made from the kept auctions (scan_auctions)
kept_characters = {} -- each character's {who, time, house, up, next_end} as the kept auctions were made (owned.kept_records)
several = false -- whether the kept auctions listed are of more than one character: the rows then say whose (frame.lua)

-- the table from the list core/owned.lua read last, or the kept auctions (kept_view) (a copy: the table's own)
function M.scan_auctions()
    local auctions, present = {}, {}
    local source = owned.records
    M.kept_shown = kept_view()
    M.several = false
    if kept_shown then
        source, M.kept_characters = owned.kept_records()
        local first
        for _, record in ipairs(source) do
            first = first or record.owner
            if record.owner ~= first then
                M.several = true
                break
            end
        end
        -- (the state of each, as the minute turns: kept_changed)
        kept_state = nil
    end
    for _, auction in ipairs(source) do
        tinsert(auctions, auction)
        present[auction.auction_id or 0] = true
    end
    for id in pairs(cancelled) do
        if not present[id] then
            cancelled[id] = nil
        end
    end
    -- an auction that left your list while its cancel was waiting is gone: nothing more to say
    for id in pairs(cancelling) do
        if not present[id] then
            cancelling[id] = nil
        end
    end
    -- (the table lists them by Show, view: it says when it is empty, frame.lua, show_words)
    listing:SetDatabase(auctions)
end

-- undercut check. Each item you sell is read once (about half a second per
-- item, only when the tab opens or Refresh is pressed, never in the background). For each
-- item it keeps the cheapest price of other sellers and how many other sellers list it at each
-- price. Another seller at your price ("tied") is shown, but only a lower price counts as undercut
-- (who sells first at one price, E6: the newest, in 91% of 96,874 sales in the collector's files, 2026-12-08, not seen in
-- game; which of the tied is newer is not read here).
-- Trade Prince: bait is left out (history.bait_line): a listing far under the rest with few units
-- does not make yours undercut; the row names it instead.
CHECK_AGAIN = 120 -- seconds before opening the tab checks again by itself

-- item key text -> {lowest = cheapest other seller per item, bait skipped; bait, bait_units = the
-- cheapest bait and the units of all of it; at_price = {[price] = other sellers}; flat = other
-- sellers' prices and units, as history.market_price takes them}
checks = {}
checking = nil -- {done, total} while a check runs
checked_at = nil
cancelled = {} -- auction IDs the auction house confirmed cancelled, until the list no longer has them
-- a cancel sent but not yet confirmed. aux used to say "Cancelled"
-- as soon as it was sent; a cancel the server refused or never answered still read cancelled.
cancelling = {} -- auction ID -> GetTime when the cancel was sent
CANCEL_TIMEOUT = 10 -- seconds without an answer before the row goes back to its status

local function key_text(item_key)
    return scan.item_key_string(item_key)
end

-- the price key an auction is checked under (info.price_key): gear with an ending by its name
local function check_key(record)
    return record.price_key or (record.item_search_key and key_text(record.item_search_key)) or record.item_id .. ':0'
end

-- an item's check once all of it is read: the cheapest other listing (core/post_price.lua, cheapest_other: the other
-- sellers', bait passed over; with too few units read for a market, our data's of now draws the bait line, else the
-- usual price: price.bait_known), and the bait passed over
local function finish(entry, key, item_id)
    entry.lowest, entry.bait, entry.bait_units = post_price.cheapest_other(entry.flat, price.bait_known(key, item_id))
    -- (what posting pays, the Ways and the tooltip, by the cheapest this check found: core/post_price.lua)
    post_price.note_read(key, entry.lowest, outcomes.open_house())
    return entry
end

-- gear with a random ending is checked against every listing of
-- its name, as Blizzard's Sell window does: the auction house keeps one name under several versions
-- with the same stats (Ritual Belt of Arcane Protection under four, seen 2026-10-17), and a check of
-- the exact version alone said "Only one listed" with others of the name for sale. Such gear is read
-- with a name search of the item (every version), anything else by its item key as before.
--
-- 0.11.1, the owner in game, 2026-12-05: "auctions I made from "Bæver Guld" never resolves to any status? Just stays at
-- "Not checked" even though the refresh has been running for 100+ reads": 33 auctions, most gear with an ending, and
-- each name search read every version of the name, every other ending's too, and no status showed until the last.
-- A version of another ending is passed over now, as the Sell tab does (skip_key: its name tells its ending; one whose
-- name has not loaded is read), and each item's status shows once its own query is read (on_start_query).
function M.check_prices()
    local keys, item_ids, queries, wanted, seen = {}, {}, {}, {}, {}
    local query_keys, by_item = {}, {} -- (the keys each query reads: shown once it is done)
    for _, record in ipairs(listing.records or empty) do
        if record.sale_status ~= 1 and record.item_search_key and not record.kept then
            local key = check_key(record)
            if not wanted[key] then
                wanted[key] = record.item_id
                if key ~= record.item_id .. ':0' then
                    by_item[record.item_id] = by_item[record.item_id] or {}
                    tinsert(by_item[record.item_id], key)
                    if not item_ids[record.item_id] then
                        item_ids[record.item_id] = true
                        local query = scan_util.item_query(record.item_id)
                        if query then
                            tinsert(queries, query)
                            query.check_item = record.item_id
                        end
                    end
                else
                    local k = key_text(record.item_search_key)
                    if not seen[k] then
                        seen[k] = true
                        tinsert(keys, record.item_search_key)
                    end
                end
            end
        end
    end
    if #keys > 0 then
        tinsert(queries, 1, {item_keys = keys})
    end
    if #queries == 0 then
        return
    end
    for i, query in ipairs(queries) do
        if query.check_item then
            query_keys[i] = by_item[query.check_item]
        else
            local list = {}
            for _, item_key in ipairs(query.item_keys or empty) do
                tinsert(list, key_text(item_key))
            end
            query_keys[i] = list
        end
    end
    local found = {}
    -- a name search reads every version of the item, so how many items
    -- are left is not known in advance; then only the count read so far is shown
    local by_name = #queries - (#keys > 0 and 1 or 0)
    -- Trade Prince (2026-11-26, the owner: "if I click 'check prices' in the auctions tab while a check is already
    -- running it stops and I can't restart it"): this check's own state. A press while one runs starts a new
    -- check, which stops the running one; the stopped one's on_abort came after the new one had begun and set
    -- checking to nil under it, so the tab said no check ran while one did, and each press after stopped the
    -- hidden one the same way. Each check now touches only its own.
    local run = {done = 0, total = by_name == 0 and #keys or nil}
    checking = run
    -- a query read: the status of each of its items with other sellers' listings found (one with none found waits for the
    -- end, which tells "Only one listed" from a read that missed part)
    local shown = {}
    local function query_done(i)
        local any
        for _, key in ipairs(query_keys[i] or empty) do
            if found[key] and not shown[key] then
                checks[key] = finish(found[key], key, wanted[key])
                shown[key], any = true, true
            end
        end
        if any then
            changed()
        end
    end
    scan.start{
        type = 'list',
        quiet = true,
        label = "the Auctions tab's check",
        queries = queries,
        on_start_query = function(i)
            if i > 1 and checking == run then
                query_done(i - 1)
            end
        end,
        -- a version of another ending than yours is not read (its name tells; one not loaded yet is read)
        skip_key = function(result)
            local key = info.item_key_price_key(result.itemKey)
            return key ~= nil and not wanted[key]
        end,
        on_page_loaded = function()
            run.done = run.done + 1
        end,
        on_auction = function(record)
            if record.own then return end
            local k = check_key(record)
            if not wanted[k] then return end
            local price = ceil(record.unit_buyout_price)
            if price <= 0 then return end
            local entry = found[k] or {at_price = {}, flat = {}}
            found[k] = entry
            local mine = record.contains_own or (record.own_count or 0) > 0
            entry.at_price[price] = (entry.at_price[price] or 0) + max(1, (record.seller_count or 1) - (mine and 1 or 0))
            -- other sellers' units: a commodity's count leaves yours out already; an item row with
            -- yours in it holds one of yours
            tinsert(entry.flat, price)
            tinsert(entry.flat, max(1, history.record_units(record) - (record.contains_own and 1 or 0)))
        end,
        on_complete = function(result)
            if checking ~= run then
                return -- (a check replaced by a newer one: that one says what it finds)
            end
            -- when part of the answer is missing (the item list did
            -- not fully arrive, or an item could not be read), an item nothing was found for is not
            -- "Lowest" or "Only one listed": it keeps what the last check said, or "Not checked",
            -- and the next time the tab opens it is checked again
            local whole = scan.saw_everything(result)
            for key, item_id in pairs(wanted) do
                if shown[key] then
                    -- (shown already, when its query was done)
                elseif found[key] then
                    checks[key] = finish(found[key], key, item_id)
                elseif whole then
                    checks[key] = {at_price = {}, flat = {}}
                end
            end
            checking = nil
            if whole then
                checked_at = time()
            end
            changed()
            -- sorted again: the Status order is only known now (SetSort with no column keeps the
            -- order chosen and sorts by it); with Show on one status, listed again by it
            if show == 'all' then
                listing:SetSort()
            else
                show_again()
            end
        end,
        on_abort = function()
            if checking == run then
                checking = nil
            end
        end,
    }
end

-- 'sold', 'cancelled', 'cancelling', 'bid', 'no buyout', 'unchecked', 'undercut' (and by how much),
-- 'tied' (and how many other sellers) or 'lowest'; the cheapest other price as the third value. One kept from a past visit
-- (kept_view) by what its list said alone, 'listed' while it is up by its end and 'ended' past it: no price check is its,
-- one made this visit may be of an item another character lists, and a check stands for one moment only.
function M.auction_status(record)
    if record.sale_status == 1 then
        return 'sold'
    elseif record.kept then
        return owned.ended(record) and 'ended' or record.high_bidder and 'bid' or (record.buyout_price or 0) <= 0 and 'no buyout' or 'listed'
    elseif cancelled[record.auction_id or 0] then
        return 'cancelled'
    elseif cancelling[record.auction_id or 0] then
        return 'cancelling'
    elseif record.high_bidder then
        return 'bid'
    elseif (record.buyout_price or 0) <= 0 then
        return 'no buyout'
    end
    local check = record.item_search_key and checks[check_key(record)]
    if not check then
        return 'unchecked'
    end
    local price = ceil(record.unit_buyout_price)
    if check.lowest and check.lowest < price then
        return 'undercut', price - check.lowest, check.lowest
    elseif check.at_price[price] then
        return 'tied', check.at_price[price], check.lowest
    end
    return 'lowest', nil, check.lowest
end

-- the bait under an auction's price that its status left out: its cheapest price and its units, or nil
function M.bait_under(record)
    local check = record.item_search_key and checks[check_key(record)]
    if check and check.bait and check.bait < ceil(record.unit_buyout_price or 0) then
        return check.bait, check.bait_units
    end
end

-- Trade Prince: what cancelling an auction loses: its
-- deposit, which the auction house keeps (Code: Blizzard's cancel dialog, "Canceling this auction
-- will cost you your deposit and:"; on retail it is not given back), and what the game charges on top
-- (GetCancelCost, the amount in that dialog; what it is on Forever is Unknown, E3). The deposit is the one
-- Results counts it lost by (core/deposits.lua, held_by: its posting's own, since 0.11.3; else the one the Sell
-- tab last showed for the item, per unit at the duration chosen then): nil where neither is known (posted
-- before the post log, and never shown on the Sell tab). Returns the loss counted (an unknown deposit left
-- out), the deposit, the charge.
function M.cancel_loss(record)
    local charge = record.auction_id and C_AuctionHouse.GetCancelCost(record.auction_id) or 0
    local deposit = deposits.held_by(record.item_id, max(1, record.count or 1), record.unit_buyout_price, record.price_key)
    return charge + (deposit or 0), deposit, charge
end

-- Trade Prince: "you could repost higher", a hint; nothing is cancelled or posted. For the lowest auction of an item, the
-- price the Sell tab would ask in its place: the one price to post at (core/post_price.lua) with the next listing above
-- it as the cheapest other, bait passed over, inside the floor and ceiling; with nothing listed above it, 2% under what
-- buyers paid, else the usual price, as the Sell tab takes with nothing listed. At the house it is up. Said when that is
-- REPOST_SHARE or more over the auction's price ("far under the next listing") and reposting brings more, after the cut
-- (the open house's), than cancelling loses. nil otherwise. Second to fourth: the next listing above it, which price
-- the ask is (post_price.of: 'cheapest', 'paid' or 'usual') and what moved it (post_price.pick: 'cap', 'floor',
-- 'ceiling' or nil).
REPOST_SHARE = .25
function M.repost_price(record)
    if auction_status(record) ~= 'lowest' then
        return
    end
    local key = check_key(record)
    local each = ceil(record.unit_buyout_price)
    -- (kept on the check by the auction's price: the figures and the Status order ask for every auction)
    local check = checks[key]
    check.above = check.above or {}
    local above = check.above[each]
    if above == nil then
        above = post_price.cheapest_other(check.flat or empty, price.bait_known(key, record.item_id), each) or false
        check.above[each] = above
    end
    above = above or nil
    local ask, basis, rule = post_price.pick(above, select(2, post_price.figures(key, record.item_id, outcomes.open_house())))
    if ask and ask >= each * (1 + REPOST_SHARE)
        and (ask - each) * max(1, record.count or 1) * (1 - outcomes.cut()) > cancel_loss(record) then
        return ask, above, basis, rule
    end
end

-- the first undercut auction in the order the table shows them (asked a few times a second: nothing
-- built, and nothing walked while none is undercut)
function M.next_undercut()
    if not status_counts().undercut then
        return
    end
    for _, row in ipairs(listing.rowInfo or empty) do
        for _, child in ipairs(row.children or empty) do
            if auction_status(child.record) == 'undercut' then
                return child.record
            end
        end
    end
end

-- What the counts and the Status order are worked out from changed: a check done, a cancel sent,
-- confirmed or given up (the list read again is a new table: status_counts sees that itself)
local changes = 0
function M.changed()
    changes = changes + 1
end

-- the Status column's order: what needs you first. A lowest auction that could ask more ('could ask',
-- repost_price) comes before the other lowest ones.
-- (a kept one, kept_view: listed with the lowest, ended with the cancelled, gone from the house as they are)
local STATUS_RANK = {undercut = 1, tied = 2, unchecked = 3, ['could ask'] = 4, lowest = 5, listed = 5, bid = 6, ['no buyout'] = 7, cancelling = 8, cancelled = 8,
    ended = 8, sold = 9}

-- an auction the auction house is cancelling or has cancelled, no longer counted as up (one kept from a past visit never:
-- its ID is that visit's)
local function cancel_sent(record)
    local id = record.auction_id or 0
    return not record.kept and (cancelled[id] or cancelling[id])
end
-- not counted as up: one being cancelled, or one kept from a past visit that is past its end
local function not_up(record)
    return cancel_sent(record) or owned.ended(record)
end

-- Cancel shown (frame.lua): the first auction the table lists that can be cancelled, whatever its status, and how many of
-- those the table lists. The owner, 2026-12-07: "sometimes we also want to cancel auctions that are not undercut, so add
-- the ability to do this as well": every auction Show lists (All: every one; Runs out soon: those), one a click, as
-- Cancel undercut, since the game takes one cancel a click (Code: CancelAuction HasRestrictions). Asked a few times a
-- second: nothing built; whether the game lets an auction be cancelled (CanCancelAuction) asked once an auction a list
-- read (owned.version).
local can_cancel, can_cancel_of = {}, nil
local function cancellable(record)
    if record.sale_status == 1 or record.kept or not record.auction_id or cancel_sent(record) then
        return false
    end
    if can_cancel_of ~= owned.version then
        can_cancel, can_cancel_of = {}, owned.version
    end
    local can = can_cancel[record.auction_id]
    if can == nil then
        can = C_AuctionHouse.CanCancelAuction(record.auction_id) and true or false
        can_cancel[record.auction_id] = can
    end
    return can
end
function M.next_shown()
    local first, n = nil, 0
    for _, row in ipairs(listing.rowInfo or empty) do
        for _, child in ipairs(row.children or empty) do
            if cancellable(child.record) then
                first, n = first or child.record, n + 1
            end
        end
    end
    return first, n
end

-- How many auctions there are of each status (counts[status]; total, all of them), what needs no price
-- check (core/owned.lua, count: up, worth, soon, within, sold and sold_money), the ones being cancelled
-- left out of what is up; could_ask, how many of the lowest could ask more (repost_price), and ask, the
-- price of the last of them. For the figures above the table (frame.lua, update_figures), asked a few
-- times a second while the tab is shown: worked out only when what they come from changed (changed,
-- or the table given a new list), then the same table. With them each auction's place in the Status
-- order (status_rank), so a sort asks no auction's status or price in its comparisons.
local counts, ranks, counted, counted_records = nil, {}, nil, nil
function M.status_counts()
    local records = listing.records or empty
    if counted == changes and counted_records == records then
        return counts
    end
    counted, counted_records = changes, records
    counts = owned.count(records, not_up)
    counts.total, counts.could_ask = #records, 0
    ranks = {}
    for _, record in ipairs(records) do
        local status = auction_status(record)
        if status ~= 'sold' then -- (counted with their money)
            counts[status] = (counts[status] or 0) + 1
        end
        local ask = status == 'lowest' and repost_price(record)
        if ask then
            counts.could_ask = counts.could_ask + 1
            counts.ask = ask
        end
        ranks[record] = STATUS_RANK[ask and 'could ask' or status] or 10
    end
    return counts
end

-- an auction's place in the Status order (STATUS_RANK), as status_counts last worked it out
function M.status_rank(record)
    status_counts()
    return ranks[record] or 10
end

-- Trade Prince (the owner, 2026-11-26: every tab's page in one order, its second row what narrows what
-- the page shows): Show, which of your auctions the table lists. All of them, as before, or the ones of
-- a figure: Undercut, Runs out soon (as its figure counts them: still up, not being cancelled, under
-- info.SOON_STEP left) or Sold. Chosen by a click on the figure since 0.10 (item 12; a row of choices on the
-- filter row until then: frame.lua). The figures count all of them and Refresh checks all of them
-- whatever is shown. Cancel undercut takes the first undercut auction the table lists (next_undercut,
-- as before), so with Show on Runs out soon it takes one listed there, and with Show on Sold none. Kept
-- while the game runs, not saved: a new session opens on All.
show = 'all'
local SHOWN = {
    undercut = function(record)
        return auction_status(record) == 'undercut'
    end,
    soon = function(record)
        local step = owned.step(record)
        return record.sale_status ~= 1 and not not_up(record) and step ~= nil and step <= info.SOON_STEP
    end,
    sold = function(record)
        return record.sale_status == 1
    end,
}

-- the auctions of records the table lists (its view_filter, frame.lua): records for All, else a new
-- list, made only when the table is (the list read, a check done, Show chosen), never for a frame
function M.view(records)
    local keep, kept = SHOWN[show], records
    if keep then
        kept = {}
        for _, record in ipairs(records) do
            if keep(record) then
                tinsert(kept, record)
            end
        end
    end
    show_words(#kept, #records)
    return kept
end

-- the table listed again by Show (a choice made, a check done): the auction selected stays selected
-- while it is still listed, and no other takes its place (the table keeps a selection by its row, which
-- would select another auction where the one selected left)
function M.show_again()
    local selected = (listing:GetSelection() or empty).record
    listing:SetSelectedRecord(nil, true)
    listing:SetDatabase()
    listing:SetSelectedRecord(selected)
end

-- Show set to key ('all', 'undercut', 'soon' or 'sold'; a click on a figure, frame.lua)
function M.set_show(key)
    if key ~= show and (key == 'all' or SHOWN[key]) then
        show = key
        show_again()
    end
end

do
    local locked = {}

    -- returns true when the cancel was sent
    function M.cancel_auction(record)
        record = record or (listing:GetSelection() or empty).record
        if not record or not record.auction_id or cancelling[record.auction_id] or GetTime() - (locked[record.auction_id] or 0) <= .5 or not C_AuctionHouse.CanCancelAuction(record.auction_id) then
            return
        end
        local cost = C_AuctionHouse.GetCancelCost(record.auction_id) or 0
        if cost > GetMoney() then
            UIErrorsFrame:AddExternalErrorMessage(ERR_NOT_ENOUGH_MONEY)
            return
        end
        -- the dry run (Settings; core/guard.lua): it stops here, before the request, and says in chat what it would
        -- have cancelled; the auction stays as it is
        if guard.dry_run('cancel your auction of ' .. (record.name or 'an item') .. (record.count and record.count > 1 and ' × ' .. record.count or '')) then
            return
        end
        local now = GetTime()
        locked[record.auction_id] = now
        cancelling[record.auction_id] = now
        changed()
        C_AuctionHouse.CancelAuction(record.auction_id)
        listing:UpdateRows()
        return true
    end
end

-- a cancel with no answer in time: the row shows its real status again, and the player is told
function M.check_cancels()
    for id, sent in pairs(cancelling) do
        if GetTime() - sent >= CANCEL_TIMEOUT then
            cancelling[id] = nil
            changed()
            local name = 'an auction'
            for _, record in ipairs(listing.records or empty) do
                if record.auction_id == id then
                    name = record.link or record.name
                    break
                end
            end
            tp.print('The auction house did not confirm cancelling ' .. name .. '. If it is still in your list, it is still for sale; pick it and press Cancel again.')
            listing:UpdateRows()
            tp.query_owned_auctions()
        end
    end
end

-- Cancel undercut: one auction per click (the game needs a click for each cancel). The button hands
-- over the auction its words were drawn for (frame.lua, click_cancel_undercut). Until 2026-11-26 the
-- auction cancelled was selected too; then the line beside Refresh said what a selected row means
-- ("Waiting for the auction house to confirm the cancel.") and no longer named the next one, which is what
-- the next click cancels (the final critique's issue 1). Its row says "Cancelling..." in its Status.
function M.cancel_next_undercut(record)
    record = record or next_undercut()
    if record then
        return cancel_auction(record)
    end
end

-- the list follows the game's events; a slow refresh keeps time left current. aux used
-- to run a thread every frame all game long to rebuild it every second. Trade Prince: the table is
-- made again when core/owned.lua read the list again (shown_version: the one it was made from); the tab
-- opening (refresh) and the slow refresh read it again.
REFRESH_SECONDS = 10

-- whether a kept auction listed (kept_view) has ended, or gone into a shorter step, since this was last asked: asked as a
-- minute turns, never for a frame. (Each one's state in a digit, in the table's order: 0 ended, else its step.)
local function kept_changed()
    local now, parts = time(), {}
    for i, record in ipairs(listing.records or empty) do
        parts[i] = owned.ended(record, now) and 0 or owned.step(record, now) or 0
    end
    local state, was = table.concat(parts), kept_state
    kept_state = state
    return was ~= nil and state ~= was
end
kept_state = nil

function on_update()
    local again
    if refresh or GetTime() >= (next_refresh or 0) then
        local opened = refresh
        refresh = false
        next_refresh = GetTime() + REFRESH_SECONDS
        -- (0.12.0: away from the auction house nothing is read. The game's list there is a past visit's at best, or none
        -- after a login, and is not what is up.)
        if not tp.away() then
            owned.read()
        end
        -- made again when what it should list changed (kept_view), and the kept auctions as the tab opens: a mailbox read
        -- since may have brought a sale's money (core/owned.lua, kept_records)
        local kept = kept_view()
        again = kept ~= kept_shown or opened and kept
    end
    if again or shown_version ~= owned.version then
        shown_version = owned.version
        scan_auctions()
    end
    -- The first check as the tab opens, once the game has listed the auctions this visit, the whole list
    -- (owned.known). Until 0.10.0 it ran at the tab's first read of the list, which, the tab opened before the game
    -- had answered, was empty: nothing was checked, and not again until the tab was opened again (the roadmap's 0.7,
    -- item 9). It waits while a Full scan runs (it would stop it).
    if auto_check and owned.known and not scan.is_full_scan() then
        auto_check = false
        -- like the Sniper, the tab in front gets the requests: a search left running elsewhere
        -- stops. A recent check is reused unless an auction (newly posted) was never checked.
        if not checked_at or time() - checked_at >= CHECK_AGAIN or (status_counts().unchecked or 0) > 0 then
            check_prices()
        end
    end

    -- the buttons and status lines, a few times a second
    if GetTime() >= (next_controls or 0) then
        next_controls = GetTime() + .2
        if next(cancelling) then
            check_cancels()
        end
        update_controls()
        -- (2026-12-07) the time left said to the minute (core/owned.lua, seconds_left): the rows shown drawn again as a
        -- minute turns, and nothing more (their order is by their ends, which a minute does not change)
        local minute = floor(time() / 60)
        if minute ~= shown_minute then
            shown_minute = minute
            -- (0.12.0) a kept auction that ended or went into a shorter step since: counted and listed again, its Status
            -- and the figures following it (as a list read again does at the house)
            if kept_shown and kept_changed() then
                changed()
                show_again()
            else
                listing:UpdateRows()
            end
        end
    end
end
