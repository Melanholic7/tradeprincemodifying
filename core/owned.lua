select(2, ...) 'tp.core.owned'

local tp = require 'tp'
local info = require 'tp.util.info'
local outcomes = require 'tp.core.outcomes'
local results = require 'tp.core.results' -- (0.11.1: the ledger's sales, in_the_mail)

-- Trade Prince: the player's own auctions, read once each time the auction house lists them
-- (OWNED_AUCTIONS_UPDATED: the list is asked for when the auction house opens and after each post or
-- cancel), for every page that shows them: the Auctions tab's table and figures, the Sell tab's Your
-- auctions up, Results' sales in the mail and what is listed.
-- Each read them their own way before. The Auctions tab reads the list again when it opens and every
-- few seconds while it is shown (its time left; an auction whose item the game had not loaded yet,
-- info.owned_record, is left out until then).
--   records  the auctions as the game lists them (info.owned_record), the last whole list (whole, read)
--   known    true once the auction house has listed them this visit, the whole list (read); nil before, while
--            only part of it has come, and once it closes. (Until 0.10.0 a part was enough: the Auctions tab's
--            first check, and Results' "not listed", could go by a list still coming in.)
--   reading  true while the records are not a whole list (the game's list was still coming in and none was
--            whole before): a page says so
--   version  one more at every read: a page that keeps what it worked out from them works it out
--            again when this moved
--   counts   what needs no price check (count, below)
--   house    the house they were read at ('faction' or 'neutral': core/outcomes.lua, open_house); what
--            the sold ones bring is after its cut. Each house lists only its own auctions (Outside:
--            Classic's; Unknown on Forever until seen at Blackwater's house, E2)
M.records = {}
M.version = 0

-- The steps of time left (record.duration: 1 the shortest) counted as running out soon (info.SOON_STEP)
-- and as within the Auctions tab's note (Seen 2026-11-24: under 30 minutes, to 2 hours, to 12 hours, to
-- 24 hours)
M.WITHIN_STEP = 3

-- An auction of yours in all, before the house's cut: its buyout, else (bid only) its bid, which an auction of your own
-- keeps as start_price, bid_price being 0 there. Once it has sold, the game gives the whole auction's amount
-- (info.owned_record): what it sold for, by buyout, or by bid (which of the two a sale by bid shows is Unknown, a sale by
-- bid not yet seen). A record made without the game's whole buyout counts its unit price for each unit.
-- Trade Prince 0.11.3: the one amount for a sold auction everywhere it is counted, the Auctions tab's Sold, in the mail
-- and Results' gold in the mail (in_the_mail); Results took the unit price alone until then, so a sale by bid came to
-- nothing there and a stack's to a few copper off (the owner, 2026-12-07: "Make sure we have core definitions of what
-- constitutes each value and that those are shared across the addon").
function M.amount(record)
    local buyout = record.buyout_price or (record.unit_buyout_price or 0) * max(1, record.count or 1)
    if buyout > 0 then
        return buyout
    end
    return record.start_price or 0
end

-- When each auction ends. Trade Prince (the owner, 2026-12-07, beside the Auctions tab's "30m": "why are we giving
-- estimates for expiration? We should have the exact numbers right? I know TSM does this, we should be able to do it as
-- well"). The game's list says a step of time left (under 30 minutes, to 2 hours, to 12 hours, to 24 hours: Seen
-- 2026-11-24), and the seconds where it gives them (info.owned_record: Unknown whether Forever does). An auction ends when
-- its duration is over after it was posted (Seen 2026-12-07: 405 of 414 expiries in the owner's ledger within a minute of
-- their posting's time and duration, core/results.lua, ended_posting), so its end is known from its posting:
--   1. the game's seconds, where it gives them;
--   2. the end noted as the house made the auction (note_end: AUCTION_HOUSE_AUCTION_CREATED names the auction, core/posts.lua
--      pairs it with the post it answered; Code: AuctionHouseDocumentation, "included for AddOn ease-of-use"; Unknown
--      whether Forever sends it), kept for the character (character_data.auction_ends: the game keeps auctions per
--      character, CLAUDE.md), by the house and the auction's ID;
--   3. the post log, where it names one end: postings by this character at this house of the item at the auction's price
--      each, whose end falls in the step the game says (SLACK either side), all within SAME_END of each other. Where
--      postings of it end at times further apart in one step, which auction is which is not known, and none is said.
-- An end, kept or worked out, is taken only while it falls in the step the game says for the auction (fits): one the game
-- contradicts is dropped, so what is said is never off by more than SLACK from the game's own step. Each record gets
-- ends_at (nil where not known) and ends_order (ends_at, else the least of its step: the Time left column's sort, fixed
-- for the read so a sort is the same at every comparison).
SLACK = 2 * 60
SAME_END = 2 * 60 -- (Post all posts an item's auctions seconds apart: one end)
ENDS_KEPT = 60 * 60 -- an end over this long past is forgotten
local function ends_store()
    local data = tp.character_data
    if type(data) ~= 'table' then
        return
    end
    if type(data.auction_ends) ~= 'table' then
        data.auction_ends = {}
    end
    return data.auction_ends
end
local function end_key(house, auction_id)
    return (house == 'neutral' and 'N' or 'F') .. auction_id
end
-- whether an end at that time fits the step the game says for the record now
local function fits(record, ends, now)
    local left = ends - now
    return record.duration ~= nil and left >= info.time_left_least(record.duration) - SLACK and left <= info.time_left_most(record.duration) + SLACK
end
-- the end of an auction the house just made (core/posts.lua): its post's time and duration
function M.note_end(auction_id, ends, house)
    local store = ends_store()
    if store and auction_id and ends then
        store[end_key(house or outcomes.open_house(), auction_id)] = ends
    end
end
-- the post log's ends by item and price each ('id:price'), this character's at this house, not long past; made again only
-- when the log changed (its length and newest line)
local post_ends, post_ends_of
local function ends_from_posts(now, house)
    local log = type(tp.faction_data) == 'table' and tp.faction_data.post_log or empty
    local of = #log .. '|' .. tostring(log[#log]) .. '|' .. house
    if of ~= post_ends_of then
        post_ends_of, post_ends = of, {}
        local me = tp.player_name()
        for _, e in ipairs(results.post_entries({tp.faction_data})) do
            local hours = e.duration and info.duration_hours(e.duration)
            if hours and e.house == house and (e.who == nil or e.who == me) then
                local k = e.id .. ':' .. format('%.0f', e.price or 0)
                local list = post_ends[k]
                if not list then
                    list = {}
                    post_ends[k] = list
                end
                tinsert(list, e.time + hours * 3600)
            end
        end
    end
    return post_ends
end
-- the one end the post log names for a record, or nil
local function posted_end(record, now, house)
    local ends = ends_from_posts(now, house)[record.item_id .. ':' .. format('%.0f', record.unit_buyout_price or 0)]
    local first, last
    for _, e in ipairs(ends or empty) do
        if fits(record, e, now) then
            first, last = first and min(first, e) or e, last and max(last, e) or e
        end
    end
    if first and last - first <= SAME_END then
        return last
    end
end
function M.place_ends(list, now, house)
    local store = ends_store()
    for _, record in ipairs(list) do
        local ends
        if record.sale_status ~= 1 and record.auction_id then
            local key = end_key(house, record.auction_id)
            local kept = store and store[key]
            if record.time_left_seconds then
                -- (as of the game's last answer: read later, they put the end later than it is, so an end kept from an
                -- earlier read stands while it is no later than they say and fits the step)
                local said = now + record.time_left_seconds
                ends = kept and kept <= said + SLACK and fits(record, kept, now) and kept or said
            elseif kept and fits(record, kept, now) then
                ends = kept
            else
                ends = posted_end(record, now, house)
            end
            if store then
                store[key] = ends
            end
        end
        record.ends_at = ends
        record.ends_order = ends or now + info.time_left_least(record.duration or 4)
    end
    for key, ends in pairs(store or empty) do
        if type(ends) ~= 'number' or ends < now - ENDS_KEPT then
            store[key] = nil
        end
    end
end
-- the seconds an auction has left, to the second where its end is known (place_ends), else nil
function M.seconds_left(record, now)
    return record.ends_at and max(0, record.ends_at - (now or time()))
end
-- its step of time left (info.duration_from_seconds; 1 the shortest): by its end where known; else, of an auction kept from
-- a past visit (kept_records), by the latest it ends (ends_by: the step it reads is "up to" that, which stays true as the
-- time goes); else as the game listed it
function M.step(record, now)
    local left = seconds_left(record, now)
    if not left and record.ends_by then
        left = max(0, record.ends_by - (now or time()))
    end
    return left and info.duration_from_seconds(left) or record.duration
end
-- whether an auction kept from a past visit is past its end (its end where known, else the latest it ends): it has sold or
-- run out since, and reads as ended, not as listed (the owner's ask, 2026-12-08). One the game lists now is never ended
-- here: the game takes it off its list.
function M.ended(record, now)
    local ends = record.kept and (record.ends_at or record.ends_by)
    return ends ~= nil and ends <= (now or time())
end

-- What the records come to: up, the ones still for sale; worth, what those ask in all (amount): the owner, 2026-11-25,
-- "a total count in terms of how much everything that is for sale is worth"; soon and within, how many of those end
-- within the two shortest steps of time left and the three shortest; sold, and sold_money, what the sold ones bring
-- after the cut (amount). skip(record): one not to count as up (the Auctions tab's, which it is cancelling). house:
-- whose cut ('faction' or 'neutral'; the open one when not given), where a record does not name its own (kept_records).
function M.count(records, skip, house)
    local counts = {up = 0, worth = 0, soon = 0, within = 0, sold = 0, sold_money = 0}
    for _, record in ipairs(records) do
        local price = amount(record)
        if record.sale_status == 1 then
            counts.sold = counts.sold + 1
            -- (one kept from a past visit at its own house's cut: kept_records lists every character's, at either house)
            counts.sold_money = counts.sold_money + outcomes.after_cut(price, record.house or house)
        elseif not (skip and skip(record)) then
            counts.up = counts.up + 1
            counts.worth = counts.worth + price
            local duration = step(record)
            if duration and duration <= info.SOON_STEP then
                counts.soon = counts.soon + 1
            end
            if duration and duration <= WITHIN_STEP then
                counts.within = counts.within + 1
            end
        end
    end
    return counts
end
M.counts = count(records)

-- The list as the game has it now. Trade Prince (2026-12-02, the owner, with Blizzard's list of 17 auctions beside
-- Trade Prince's 5 and rows going in and out of the table during scans: "make it fixed to the truth at all times. Get
-- the information straight from the official source if possible"): the game's own list (C_AuctionHouse's
-- GetNumOwnedAuctions and GetOwnedAuctionInfo, as Blizzard's Auctions list reads it), taken only once the game says it
-- has all of it (HasFullOwnedAuctionResults; Code: Blizzard's list shows its spinner until then,
-- Blizzard_AuctionHouseAuctionsFrame.lua and Blizzard_AuctionHouseItemList.lua). While it comes in, the last whole
-- list stays, and the next OWNED_AUCTIONS_UPDATED reads it again; with none before (the first visit), what is in so
-- far, reading = true. Until then a read at any moment (the Auctions tab's every 10 seconds, a post's or a cancel's
-- answer) took the list half in. Every auction is in it, its item loaded or not (info.owned_record); one not loaded
-- is read again once the game has its item (GET_ITEM_INFO_RECEIVED). The records and version stay as they are while
-- nothing in the list changed (shape), so a page makes its table again only when it did. It answers whether the game's
-- list was whole (known, below).
-- Trade Prince 0.11.1: what each of your characters has listed, as its last whole list said, kept for the faction
-- (faction_data.listed_by[name] = {time, house, items = {[item ID] = {units, lowest buyout each}}, sold = {[item ID] =
-- {units, lowest each, in all before the cut (amount; since 0.11.3)}}, of its auctions sold with the money still in the
-- mail}), so Results on one character says "listed" for what another listed, not "not listed", and counts what another
-- sold before its mail is read (the owner, 2026-12-05: "keeping track of their purpose, data, tag, verdict, etc. etc.
-- across characters"). Your own names only (CLAUDE.md). A list older than the longest auction (24 hours,
-- sell_tab.DURATION_24) says nothing more and goes.
-- Trade Prince 0.12.0: and each of its auctions, so the Auctions tab shows what every character has up away from the
-- auction house (the owner, 2026-12-08, of TSM: it "always and instantly gives the user an overview of open auctions and
-- their exact duration and expiration"): auctions = one line of text each (kept_line), as the post log keeps a post, and
-- next_end, the soonest end known of those still up, which a post since moves earlier (kept_records). Never who bid: the
-- game names the bidder, another player (CLAUDE.md). One list a character, its last whole one at whichever house: whether
-- Blackwater's house lists apart is E2, open.
LISTED_FOR = 24 * 60 * 60
local function listed_store()
    local data = tp.faction_data
    if type(data) ~= 'table' then
        return
    end
    if type(data.listed_by) ~= 'table' then
        data.listed_by = {}
    end
    return data.listed_by
end
-- One auction as kept: its ID; the item's ID; 1 sold, else 0; units; its buyout and its bid in all (the whole auction's,
-- as the record has them: info.owned_record); 1 when it has a bid; its end (place_ends; 0 where not known); its step of
-- time left as the game listed it; the item's link last (it draws the row before the game has loaded the item). About 100
-- letters, most of it the link.
local function kept_line(record)
    local units = max(1, record.count or 1)
    local buyout = record.buyout_price or (record.unit_buyout_price or 0) * units
    return format('%.0f;%.0f;%.0f;%.0f;%.0f;%.0f;%.0f;%.0f;%.0f;%s', record.auction_id or 0, record.item_id or 0, record.sale_status == 1 and 1 or 0,
        units, buyout, record.high_bid or 0, record.high_bidder and 1 or 0, record.ends_at or 0, record.duration or 0, record.link or '')
end
function M.keep_listed(list, house)
    local store, me = listed_store(), tp.player_name()
    if not (store and me) then
        return
    end
    local items, sold, now = {}, {}, time()
    local auctions, next_end = {}, nil
    for _, record in ipairs(list) do
        if record.item_id then
            tinsert(auctions, kept_line(record))
            if record.sale_status ~= 1 and record.ends_at and record.ends_at > now then
                next_end = min(next_end or record.ends_at, record.ends_at)
            end
        end
        local units = max(1, record.count or 1)
        if record.item_id and record.sale_status == 1 then
            -- (what it sold for in all, as the Auctions tab counts it: a sale by bid too, and a stack's whole)
            local in_all = amount(record)
            if in_all > 0 then
                local kept, each = sold[record.item_id], ceil(in_all / units)
                if kept then
                    kept[1], kept[2], kept[3] = kept[1] + units, min(kept[2], each), kept[3] + in_all
                else
                    sold[record.item_id] = {units, each, in_all}
                end
            end
        elseif record.item_id and (record.unit_buyout_price or 0) > 0 then
            -- (listed: by its buyout each; one with a bid only names no price)
            local price, kept = ceil(record.unit_buyout_price), items[record.item_id]
            if kept then
                kept[1], kept[2] = kept[1] + units, min(kept[2], price)
            else
                items[record.item_id] = {units, price}
            end
        end
    end
    store[me] = {time = now, house = house, items = items, sold = next(sold) and sold or nil, auctions = auctions[1] and auctions or nil, next_end = next_end}
    M.kept_version = kept_version + 1
    for who, kept in pairs(store) do
        if type(kept) ~= 'table' or now - (tonumber(kept.time) or 0) >= LISTED_FOR then
            store[who] = nil
        end
    end
end
M.kept_version = 0 -- one more each time a list is kept (keep_listed)

-- Whether any of your characters on this faction has auctions kept from its last whole list, not a day old
function M.kept_any()
    local now = time()
    for _, kept in pairs(listed_store() or empty) do
        if type(kept) == 'table' and type(kept.auctions) == 'table' and kept.auctions[1] and now - (tonumber(kept.time) or 0) < LISTED_FOR then
            return true
        end
    end
    return false
end

-- The auctions of your characters on this faction as each one's last whole list said them (keep_listed), for the
-- Auctions tab away from the auction house. Records as info.owned_record makes them (the one maker of an auction's row,
-- from what the game would have said), each with owner (the character), kept = true, house, listed_at (when its list was
-- read), ends_at (its end, where it was known), ends_by (else the latest it ends: its step's longest after the list) and
-- ends_order (its end, else the soonest it could end: the Time left column's sort). A sold one whose money that character's
-- mailbox has brought since is left out (in_the_mail: the one count of it), as the game takes it off the list then.
-- Second: each character's {who, time, house, up (still up by its end), next_end}, by name; next_end the soonest end known
-- still ahead: the one kept with the list while it is ahead, else the soonest of its records, and a post of that
-- character's since the list (the post log) moves it earlier.
function M.kept_records(now)
    now = now or time()
    local records, characters = {}, {}
    local store = listed_store() or empty
    -- (what is still in the mail of each character's sales: by character and item, units)
    local mail
    for who, kept in pairs(store) do
        local listed_at = type(kept) == 'table' and tonumber(kept.time)
        if listed_at and type(kept.auctions) == 'table' and now - listed_at < LISTED_FOR then
            local house = kept.house == 'neutral' and 'neutral' or 'faction'
            local character = {who = who, time = listed_at, house = house, up = 0, next_end = tonumber(kept.next_end)}
            if character.next_end and character.next_end <= now then
                character.next_end = nil
            end
            local soonest
            for _, line in ipairs(kept.auctions) do
                local id, item, status, units, buyout, bid, has_bid, ends, step, link = string.match(tostring(line),
                    '^(%d+);(%d+);(%d+);(%d+);(%d+);(%d+);(%d+);(%d+);(%d+);(.*)$')
                item, units, status = tonumber(item), tonumber(units), tonumber(status)
                local wanted = item and item > 0
                if wanted and status == 1 then
                    -- (a sale's money still in the mail, units taken off as each row of it is listed)
                    if not mail then
                        mail = {}
                        for _, o in ipairs(in_the_mail()) do
                            mail[o.who .. '|' .. o.id] = (mail[o.who .. '|' .. o.id] or 0) + o.quantity
                        end
                    end
                    local key = who .. '|' .. item
                    wanted = (mail[key] or 0) > 0
                    mail[key] = (mail[key] or 0) - units
                end
                local record = wanted and info.owned_record({
                    auctionID = tonumber(id), itemKey = {itemID = item}, itemLink = link ~= '' and link or nil, quantity = units,
                    status = status == 1 and Enum.AuctionStatus.Sold or Enum.AuctionStatus.Active,
                    -- (the game's amounts are each while it is up, the whole once it has sold: info.owned_record)
                    buyoutAmount = tonumber(buyout) / (status == 1 and 1 or units), bidAmount = tonumber(bid) / (status == 1 and 1 or units),
                    bidder = has_bid == '1' or nil, timeLeft = tonumber(step) > 0 and tonumber(step) - 1 or nil,
                })
                if record then
                    ends = tonumber(ends)
                    record.owner, record.kept, record.house, record.listed_at = who, true, house, listed_at
                    record.ends_at = ends > 0 and ends or nil
                    if not record.ends_at and record.duration then
                        record.ends_by = listed_at + info.time_left_most(record.duration)
                    end
                    record.ends_order = record.ends_at or listed_at + info.time_left_least(record.duration or 4)
                    tinsert(records, record)
                    if status ~= 1 and not ended(record, now) then
                        character.up = character.up + 1
                        if record.ends_at then
                            soonest = min(soonest or record.ends_at, record.ends_at)
                        end
                    end
                end
            end
            character.next_end = character.next_end or soonest
            tinsert(characters, character)
        end
    end
    if characters[1] then
        -- (a post since a character's list: the house made an auction that list does not have; Post all posts seconds apart)
        local by = {}
        for _, c in ipairs(characters) do by[c.who] = c end
        for _, e in ipairs(results.post_entries({tp.faction_data})) do
            local c = e.who and by[e.who]
            local hours = c and e.time > c.time and e.duration and info.duration_hours(e.duration)
            local ends = hours and e.time + hours * 3600
            if ends and ends > now then
                c.next_end = min(c.next_end or ends, ends)
            end
        end
        table.sort(characters, function(a, b) return a.who < b.who end)
    end
    return records, characters
end

-- What your other characters have listed, by item ID: {units, price (the lowest each), who (one of them)}
function M.listed_by_others()
    local store, me, now = listed_store(), tp.player_name(), time()
    local out = {}
    for who, kept in pairs(store or {}) do
        if who ~= me and type(kept) == 'table' and type(kept.items) == 'table' and now - (tonumber(kept.time) or 0) < LISTED_FOR then
            for id, e in pairs(kept.items) do
                local o = out[id]
                if o then
                    o.units, o.price = o.units + e[1], min(o.price, e[2])
                else
                    out[id] = {units = e[1], price = e[2], who = who}
                end
            end
        end
    end
    return out
end

-- The gold in the mail: what each of your characters sold with the money still in the mail, as its last whole list said
-- (keep_listed), less what its own mailbox has brought since (the ledger's sales by that character after the list was
-- read: that auction's mail came after it, as the list still showed it sold and waiting; when a sale's money comes by
-- mail is E1, open): {id, quantity, price (each, before the cut), after (what those bring after the house's cut, in
-- whole copper), house, who, time (when the list was read)}. The character playing's too, from the list it keeps as
-- every other's.
-- Trade Prince 0.11.3: the one count of it. Until then Results took this character's sales from the list as read at the
-- house, kept until the next visit, beside the ledger's: a sale whose mail was read after the visit counted twice, as
-- sold and as in the mail, and after a /reload none of this character's was in the mail while another character saw
-- them (the owner, 2026-12-05: "Gold reports and results should be shared across characters"; 2026-12-07: "They should
-- not implement these definitions in parallel but should both derive directly from a shared core implementation").
function M.in_the_mail()
    local store, now = listed_store(), time()
    local out, since = {}, nil
    for who, kept in pairs(store or {}) do
        if type(kept) == 'table' and type(kept.sold) == 'table' and now - (tonumber(kept.time) or 0) < LISTED_FOR then
            local t = tonumber(kept.time) or 0
            since = since and min(since, t) or t
            for id, e in pairs(kept.sold) do
                local units = tonumber(e[1]) or 0
                if units > 0 then
                    -- (a list kept before 0.11.3 has its lowest price each alone)
                    local in_all = tonumber(e[3]) or units * (tonumber(e[2]) or 0)
                    tinsert(out, {id = id, quantity = units, price = in_all / units, house = kept.house, who = who, time = t})
                end
            end
        end
    end
    if #out == 0 then
        return out
    end
    -- (a mail's time is worked out from its days left, so to a few minutes: SOLD_SLACK)
    local came = {}
    for _, e in ipairs(results.ledger_records({tp.faction_data}, 'sold')) do
        if e.who and e.time >= since - SOLD_SLACK then
            local list = came[e.who .. '|' .. e.id]
            if not list then
                list = {}
                came[e.who .. '|' .. e.id] = list
            end
            tinsert(list, e)
        end
    end
    local left = {}
    for _, o in ipairs(out) do
        for _, e in ipairs(came[o.who .. '|' .. o.id] or {}) do
            if o.quantity > 0 and e.time >= o.time - SOLD_SLACK and (e.quantity or 0) > 0 then
                local take = min(o.quantity, e.quantity)
                o.quantity, e.quantity = o.quantity - take, e.quantity - take
            end
        end
        if o.quantity > 0 then
            o.after = outcomes.after_cut(o.price * o.quantity, o.house)
            tinsert(left, o)
        end
    end
    return left
end
SOLD_SLACK = 10 * 60

local waiting = {} -- item ID -> true: an auction's item the game had not loaded at the last read
-- true once a whole list was read: the records are it until the next whole one (the Auctions tab shows the kept auctions
-- until then: tabs/auctions/core.lua, kept_view)
M.whole = nil
local shape -- what the records were made from: each auction's ID, status, units, prices, time left, name, end and step by it
function M.read()
    local C = C_AuctionHouse
    -- (the game answers true or false, Code: AuctionHouseDocumentation; only false is a list still coming in)
    local full = not (C.HasFullOwnedAuctionResults and C.HasFullOwnedAuctionResults() == false)
    if not full and whole then
        return false
    end
    local list, parts = {}, {}
    local house, now = outcomes.open_house(), time()
    waiting = {}
    for i = 1, C.GetNumOwnedAuctions() do
        local owned = C.GetOwnedAuctionInfo(i)
        local record = owned and info.owned_record(owned)
        if record then
            tinsert(list, record)
            if record.loading then
                waiting[record.item_id] = true
            end
        end
    end
    place_ends(list, now, house)
    for _, record in ipairs(list) do
        -- (with its step by its end: one that crosses into a shorter step is a new list, so the counts follow it)
        tinsert(parts, format('%s/%s/%s/%s/%.0f/%.0f/%s/%.0f/%s', record.auction_id or 0, record.sale_status or 0, record.count or 0,
            record.duration or 0, record.buyout_price or 0, record.start_price or 0, record.name or '', record.ends_at or 0, step(record, now) or 0))
    end
    M.whole, M.reading = full or nil, not full or nil
    -- (kept only from the house's own answer: away from it the game's list is a past visit's at best, or empty after a
    -- login, and would stand for what this character has up)
    if full and tp.house_open() then
        keep_listed(list, house)
    end
    local made = table.concat(parts, ';') .. (full and '' or ';reading') .. ';' .. tostring(house)
    if made == shape then
        return full
    end
    shape = made
    M.records, M.house = list, house
    M.counts = count(list, nil, house)
    M.version = version + 1
    return full
end

-- Trade Prince (0.7, item 15, built in 0.10.0): a sale said wherever you are, as Forever Profiteer's sale alarm does
-- (docs/rivals): a coin's sound and one line in chat, "Sold: Linen Cloth.", while Sale alert is on (Settings, Selling;
-- on by default). How the game tells it (Code, Blizzard_Game/Mainline/EventRouting.lua and Blizzard_ChatFrameUtil, both
-- loaded on Forever): AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION with Enum.AuctionHouseNotification.AuctionSold and the
-- item's name, wherever the player is, which Blizzard's own code writes into chat as ERR_AUCTION_SOLD_S ("A buyer has
-- been found for your auction of %s."). The older auction house said it as a CHAT_MSG_SYSTEM line instead (Outside:
-- Classic's); whether Forever's server still sends that too is Unknown (a sale in game with both listened to settles
-- it), so both are heard, and a sale told by both is said once (SALE_GAP). The name said is the item's: neither message
-- names the buyer. A message may be a secret value, which addon code may not compare (as main.lua's place_bid): one
-- is passed over.
SALE_GAP = 2 -- seconds: the same item told by the other source within it is the same sale; one sound for a burst
local last_name, last_source, last_at, last_sound
local function secret(value)
    return issecretvalue and issecretvalue(value)
end
function M.sale_alert_on()
    return tp.account_data.sale_alert ~= false
end
-- source: 'notice' or 'chat', which of the two told it
function M.sale_said(name, source)
    if not sale_alert_on() or type(name) ~= 'string' or secret(name) or name == '' then
        return
    end
    local now = GetTime()
    if last_name == name and last_source ~= source and now - last_at < SALE_GAP then
        last_name = nil -- (the one sale, told by both: matched, so a second sale of it is said again)
        return
    end
    last_name, last_source, last_at = name, source, now
    if not (last_sound and now - last_sound < SALE_GAP) then
        last_sound = now
        -- (SOUNDKIT.LOOT_WINDOW_COIN_SOUND: Code, Blizzard_SharedXML's SoundKitConstants, the coins Blizzard's own buy and
        -- sell frames play; on Master, heard with the game's effects off, as the Deals tab's alert)
        PlaySound(SOUNDKIT.LOOT_WINDOW_COIN_SOUND, 'Master')
    end
    tp.print('Sold: ' .. name .. '.')
end
-- ERR_AUCTION_SOLD_S as a pattern, its %s the item ("^A buyer has been found for your auction of (.+)%.$")
local sold_pattern
local function sold_name(message)
    if not sold_pattern then
        if type(ERR_AUCTION_SOLD_S) ~= 'string' then return end
        sold_pattern = '^' .. ERR_AUCTION_SOLD_S:gsub('([%^%$%(%)%%%.%[%]%*%+%-%?])', '%%%1'):gsub('%%%%s', '(.+)') .. '$'
    end
    return message:match(sold_pattern)
end

function tp.event.LOADED()
    tp.event_listener('AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION', function(notification, text)
        if not secret(notification) and notification == Enum.AuctionHouseNotification.AuctionSold then
            sale_said(text, 'notice')
        end
    end)
    tp.event_listener('CHAT_MSG_SYSTEM', function(message)
        if type(message) == 'string' and not secret(message) then
            local name = sold_name(message)
            if name then sale_said(name, 'chat') end
        end
    end)
    -- (the TOC loads this file before the tabs: this listener comes first, so theirs
    -- find the list read)
    tp.event_listener('OWNED_AUCTIONS_UPDATED', function()
        if read() then
            M.known = true
        end
    end)
    -- an auction's item the game had not loaded: the list again once it has it (once, for a burst of them)
    local again = tp.once_after(.2, function() read() end)
    tp.event_listener('GET_ITEM_INFO_RECEIVED', function(item_id)
        if item_id and waiting[item_id] then
            again()
        end
    end)
end

function tp.event.CLOSE()
    M.known = nil
end
