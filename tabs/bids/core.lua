select(2, ...) 'tp.tabs.bids'

local tp = require 'tp'
local scan = require 'tp.core.scan'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local item_facts = require 'tp.core.item_facts' -- how old a read is (ago)
local gui = require 'tp.gui' -- Trade Prince: the gold button follows the next step (light_next_step)

-- (one row: nothing narrows the bids but the figures, since 0.10)
local tab = tp.tab('Bids', {rows = 1})

-- Forever: the list comes from C_AuctionHouse.QueryBids and bids are placed by auction ID.

function tp.event.LOADED()
    for _, event in ipairs{'BIDS_UPDATED', 'BID_ADDED'} do
        tp.event_listener(event, function()
            refresh = true
        end)
    end
    tp.event_listener('AUCTION_HOUSE_NEW_BID_RECEIVED', function()
        if tp.frame:IsShown() then
            tp.query_bids()
        end
    end)
end

function tab.OPEN()
    frame:Show()
    tp.query_bids()
end

function tab.CLOSE()
    listing:SetSelectedRecord()
    frame:Hide()
end

-- the game's list of your bids once it has all of it (C_AuctionHouse.HasFullBidResults, as core/owned.lua takes your
-- auctions since 2026-12-02: a list read while it came in showed some of them); while it comes in, the table keeps the
-- last whole one (shown_whole)
function M.scan_auctions()
    local whole = not (C_AuctionHouse.HasFullBidResults and C_AuctionHouse.HasFullBidResults() == false)
    reading = not whole
    if not whole and shown_whole then
        return
    end
    shown_whole = whole
    if whole then read_at = time() end
    local auctions = {}
    for _, auction in scan.bidder_auctions() do
        tinsert(auctions, auction)
    end
    listing:SetDatabase(auctions)
    show_figures(auctions)
end

-- Show (0.10, item 12, decision 29): which of your bids the table lists, by a click on a figure (frame.lua): all of them,
-- the ones you lead (Winning) or the ones another bid beat (Outbid). The figures count all of them. Kept while the game
-- runs, not saved: a new session lists all. ('all', never nil: a module's nil name reads the game's global of that name)
show = 'all'
local SHOWN = {
    winning = function(record) return record.high_bidder end,
    outbid = function(record) return not record.high_bidder end,
}
-- the bids of records the table lists (its view_filter, frame.lua): records while none is picked, else a new list, made
-- only when the table is (the list read, a figure clicked), never for a frame; an empty table says what would be there
local EMPTY = {
    winning = 'None winning. Bids where you are the highest bidder show here.',
    outbid = 'None outbid. Bids someone else has beaten show here, to bid again.',
}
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
    empty_label:SetText(#kept > 0 and '' or #records > 0 and EMPTY[show]
        or 'No bids. Bids you place on gear show here, with whether you are still the highest bidder.')
    figures:light_filter()
    return kept
end
-- Show set to key ('winning', 'outbid' or 'all'): the table listed again, the bid picked kept while it is listed
function M.set_show(key)
    if key ~= show and (key == 'all' or SHOWN[key]) then
        show = key
        local selected = (listing:GetSelection() or empty).record
        listing:SetSelectedRecord(nil, true)
        listing:SetDatabase()
        listing:SetSelectedRecord(selected)
    end
end

-- Trade Prince 0.6.2: what the figures over the table count of the bids (frame.lua, figures): the gold
-- they hold (your bid where you are the highest bidder: an outbid bid's gold came back by mail), how many
-- you lead and how many of those end soon (info.SOON_STEP: Short or Medium time left, under 2 hours), and
-- how many were outbid
function M.bid_counts(auctions)
    local held, winning, ending, outbid = 0, 0, 0, 0
    for _, record in ipairs(auctions) do
        if record.high_bidder then
            winning, held = winning + 1, held + (record.high_bid or 0)
            if (record.duration or 4) <= info.SOON_STEP then
                ending = ending + 1
            end
        else
            outbid = outbid + 1
        end
    end
    return held, winning, ending, outbid
end

-- drawn when the list is read (at most every REFRESH_SECONDS, and at the game's bid events), never
-- every frame; a tile touches its texts only when they change. Outbid's count is in the caution color:
-- a call to bid again, not money lost (red is for that; the gold came back by mail).
function M.show_figures(auctions)
    local held, winning, ending, outbid = bid_counts(auctions)
    local tiles, within = figures.tiles, ' within ' .. info.time_left_label(info.SOON_STEP)
    tiles.bids:set(tostring(#auctions), held > 0 and money.to_string(held, true, nil, tp.color.text.enabled) .. ' bid in all' or 'No gold held in bids')
    tiles.winning:set(tostring(winning), ending > 0 and tp.count_text(ending, 'ends', 'end') .. within or 'None end' .. within)
    tiles.outbid:set(outbid > 0 and tp.color.orange(tostring(outbid)) or '0', 'Your gold comes back by mail')
end

-- The two buttons' words for the bid selected (record; nil: none): "Buy out for 15g" with a buyout, "Bid 9g 56s",
-- the least that beats the highest bid (its bid price, what place_bid bids), the exact amount; "Buyout" and
-- "Bid" with nothing to spend. Made when the selection or its prices change (on_update).
function M.button_texts(record)
    local buyout = record and (record.buyout_price or 0) > 0 and 'Buy out for ' .. money.to_string(record.buyout_price, true) or 'Buyout'
    local bid = record and not record.high_bidder and (record.bid_price or 0) > 0 and 'Bid ' .. money.to_string(record.bid_price, true) or 'Bid'
    return buyout, bid
end
-- a button sized to its words, as every button is (gui.least_width), never under its first width
function M.fit_button(btn, text)
    btn:SetText(text)
    btn:SetWidth(BUTTON_WIDTH)
end
BUTTON_WIDTH = 80

function place_bid(buyout)
    -- nothing selected (the row was let go or left the list): nothing to bid on. The buttons stayed
    -- lit from the last selection and a click raised an error
    local selection = listing:GetSelection()
    local record = selection and selection.record
    if not record then
        return
    end
    local amount = buyout and record.buyout_price or record.bid_price
    if not amount or amount <= 0 then
        return
    end
    -- (what it would have sent, said by the dry run: main.lua, place_bid)
    tp.place_bid(record.auction_id, amount, function()
        tp.query_bids()
    end, nil, (buyout and 'buy out ' or 'bid ' .. money.to_string(amount, true) .. ' on ') .. (record.name or 'the auction picked')
        .. (buyout and ' for ' .. money.to_string(amount, true) or ''))
end

-- Refresh (row 1): your bids asked for again, now
function M.refresh_bids()
    reading = true
    tp.query_bids()
end

-- The tab's state, in row 1 after Refresh (0.10, item 11): while your bids are read, and how long ago they were; with
-- none picked, what a pick does. Made once a second at most (on_update), and written only when its words change.
function M.row_state_text(any, picked, busy)
    if busy then
        return 'Waiting for the auction house...'
    elseif reading or not read_at then
        return 'Reading your bids...'
    end
    local read = 'Read ' .. item_facts.ago(read_at)
    return any and not picked and read .. ' · pick a bid to bid again or buy it out' or read
end

-- What the picked bid stands at, under the sheet's buttons (2026-11-26, in row 1 until 0.10): and so what Buyout and
-- Bid do now; with none selected, what to do. any: whether there are bids at all (with none the table says so). busy: a
-- bid or buyout sent and not yet answered. Asked five times a second: fixed words, nothing built.
function M.state_text(record, any, busy)
    if busy then
        return 'Waiting for the auction house...'
    elseif not record then
        return any and 'Select a bid to buy it out or bid again' or ''
    elseif record.high_bidder then
        return (record.buyout_price or 0) > 0 and 'Winning. Buyout buys it now' or 'Winning. It has no buyout'
    end
    return (record.buyout_price or 0) > 0 and 'Outbid. Bid again, or buy it out' or 'Outbid. Bid again to win it'
end

-- What the picked bid is worth (0.10, item 20: "a bid gave no way to judge bidding again"): the price on the Bid
-- button (or the buyout, where you lead) as a % of the item's usual price, in the colors of every % of usual
-- (gui.percentage_historical), and what one brings posted again after the cut and the deposits likely lost
-- (core/outcomes.lua, post_each). "64% of usual · resells for 14g 20s"; what is not known left out. Made when the
-- picked bid or its prices change (on_update), never every frame.
function M.worth_text(record)
    if not record then
        return ''
    end
    local key = record.price_key or record.item_key
    local count = max(1, record.count or 1)
    local each = (not record.high_bidder and record.bid_price or record.buyout_price or 0) / count
    local usual = key and require('tp.core.history').value(key)
    local parts = {}
    if usual and usual > 0 and each > 0 then
        tinsert(parts, gui.percentage_historical(tp.round(100 * each / usual)) .. ' of usual')
    end
    -- (at the normal house, by its prices at its cut, whichever is open: 0.10.1, at Blackwater's it was its prices at
    -- Blackwater's cut; said so there)
    local outcomes = require 'tp.core.outcomes'
    local resale = key and record.item_id and outcomes.post_each(key, record.item_id, 'faction')
    if resale and resale > 0 then
        tinsert(parts, 'resells for ' .. money.to_short(resale * count, tp.color.text.enabled) .. (count > 1 and ' for ' .. count or '')
            .. (outcomes.open_house() == 'neutral' and ' at the normal AH' or ''))
    end
    return table.concat(parts, tp.color.label.enabled(' · '))
end

-- the list follows the game's events; a slow refresh keeps time left current. aux used
-- to run a thread every frame all game long to rebuild it every second.
REFRESH_SECONDS = 10

function on_update()
    if refresh or GetTime() >= (next_refresh or 0) then
        refresh = false
        next_refresh = GetTime() + REFRESH_SECONDS
        scan_auctions()
    end

    if GetTime() < (next_buttons or 0) then
        return
    end
    next_buttons = GetTime() + .2
    local selection = listing:GetSelection()
    local record = selection and selection.record
    local busy = tp.bid_in_progress()
    local any = (listing.records or empty)[1] ~= nil
    -- (what the figures say went after it while they could be hidden, until 2026-12-02: they always show now)
    local state_key = (busy and 1 or 0) + (any and 2 or 0) + (record and 4 or 0) + (reading and 8 or 0)
    if state_key ~= shown_key or GetTime() >= (next_state or 0) then
        shown_key, next_state = state_key, GetTime() + 1
        local words = row_state_text(any, record ~= nil, busy)
        if words ~= shown_state then
            shown_state = words
            state_label:SetText(words)
        end
    end
    local pick = record and state_text(record, any, busy) or ''
    if pick ~= shown_pick then
        shown_pick = pick
        pick_label:SetText(pick)
    end
    local worth_of = record and (record.high_bidder and record.buyout_price or record.bid_price) or nil
    if record ~= worth_record or worth_of ~= worth_price then
        worth_record, worth_price = record, worth_of
        worth_label:SetText(worth_text(record))
    end
    -- the buttons' words, with the money they spend, when the selection or its prices change
    local buyout_price, bid_price = record and record.buyout_price, record and not record.high_bidder and record.bid_price
    if record ~= shown_record or buyout_price ~= shown_buyout or bid_price ~= shown_bid then
        shown_record, shown_buyout, shown_bid = record, buyout_price, bid_price
        local buyout, bid = button_texts(record)
        fit_button(buyout_button, buyout)
        fit_button(bid_button, bid)
    end
    if not selection or busy then
        -- the buttons follow the selection: with none, neither can be pressed
        bid_button:Disable()
        buyout_button:Disable()
    else
        if not selection.record.high_bidder then
            bid_button:Enable()
        else
            bid_button:Disable()
        end
        if selection.record.buyout_price > 0 then
            buyout_button:Enable()
        else
            buyout_button:Disable()
        end
    end
    light_next_step()
end

-- Trade Prince (2026-11-26, the polish pass): the one gold button is the next step (CLAUDE.md). Buyout while
-- it can be pressed, else Bid while it can (a bid outbid on an auction with no buyout: Bid alone wins it,
-- and it stood quiet beside a faded gold Buyout), else Buyout, faded. Restyled only when that changes.
local lit
function M.light_next_step()
    local next = not buyout_button:IsEnabled() and bid_button:IsEnabled() and bid_button or buyout_button
    if next ~= lit then
        lit = next
        gui.set_primary(next)
        gui.set_default(next == bid_button and buyout_button or bid_button)
    end
end
