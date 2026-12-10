select(2, ...) 'tp.core.posts'

local tp = require 'tp'
local results = require 'tp.core.results'
local outcomes = require 'tp.core.outcomes'
local market = require 'tp.core.market'
local owned = require 'tp.core.owned' -- (2026-12-07: an auction's end, noted as the house makes it)
local info = require 'tp.util.info'

-- Trade Prince: the post log. Every auction the player posts is kept as one short line of text: when,
-- the item, how many, the buyout for one, the duration, (since 2026-11-27) the deposit it cost, and (since 0.10)
-- the house it went up at, so a deposit lost at Blackwater is matched to a posting there. The
-- Results tab reads it for its "Listed on" date (core/results.lua: post_line writes a line, post_entries
-- reads them, by_item finds an item's newest post) and for the deposit a posting lost when it ran out or
-- was cancelled (lost_deposits).
--
-- Whichever window posts (tp's Post tab, Blizzard's Sell tab, another addon), it asks the game
-- through C_AuctionHouse.PostItem(item, duration, quantity, bid, buyout) or
-- C_AuctionHouse.PostCommodity(item, duration, quantity, unitPrice) (Code:
-- AuctionHouseDocumentation.lua; both work in game, Seen). Both are watched with hooksecurefunc, which runs
-- after the game's own function, cannot change what it does and gets no say in the post. A line is
-- written when the post is asked for, and taken out again (0.11.1, withdraw) when the house refuses it: an error
-- (AUCTION_HOUSE_SHOW_ERROR) before the auction is made (AUCTION_HOUSE_AUCTION_CREATED), within ANSWER_SECONDS of the
-- post or its confirm (Code: AuctionHouseDocumentation, both events; Unknown whether Forever sends them for every
-- window's post), or when the player turns down Trade Prince's confirm (the Sell tab's POST_CONFIRM). Kept, the line
-- took a lot's units off as posted (core/held.lua) and gave Results a listing and a lost deposit that never were.
-- A confirm turned down in Blizzard's own window is not seen: its line stays.
--
-- Unknown, not yet seen in game: that the hooks run for a post from each of those windows, and
-- that the game still tells which item is in the slot at that moment (the item leaves the bag only
-- when the auction house answers). Where it does not, no line is written and the Results tab shows
-- "-" for the date.
--
-- Kept per realm and faction in the saved data (faction_data.post_log), newest last, at most
-- LOG_MAX lines, like the Sniper's purchase log. A few dozen bytes each, written only on a post.
LOG_MAX = 1000

-- the item an ItemLocation points at; nil when it points at nothing
local function location_item(location)
    if type(location) ~= 'table' or not C_Item.DoesItemExist(location) then
        return
    end
    local id = C_Item.GetItemID(location)
    return type(id) == 'number' and id > 0 and id or nil
end

-- What the posting cost in deposit, as the game works it out (Code: C_AuctionHouse.CalculateItemDeposit and
-- CalculateCommodityDeposit, which the Sell tab shows; the item is still in the bag when the hook runs, as
-- for location_item). nil when the game does not say.
local function posting_deposit(location, id, duration, quantity, commodity)
    local amount
    if commodity then
        amount = C_AuctionHouse.CalculateCommodityDeposit(id, duration, quantity)
    else
        amount = C_AuctionHouse.CalculateItemDeposit(location, duration, quantity)
    end
    return type(amount) == 'number' and amount >= 0 and amount or nil
end

-- The house open as the post is asked for (core/outcomes.lua, open_house: Blackwater's by the map, E13), in the
-- ledger's letters (core/ledger.lua, house_word): N for Blackwater's, else the player's faction's, A or H
-- (market.side); nil when the game does not say the faction, which reads as the faction's all the same.
-- (and the purchase log's house, since 0.11: tabs/deals/core.lua, log_fields)
function M.house_word()
    if outcomes.open_house() == 'neutral' then
        return 'N'
    end
    return market.side()
end

-- One post: location is the ItemLocation that was posted from, unit_buyout the buyout for one item
-- (nil for an auction with a bid only), commodity true for PostCommodity's. Nothing is written when the
-- item cannot be told, or before the saved data is there.
function M.record(location, duration, quantity, unit_buyout, now, commodity)
    local data = tp.faction_data
    local id = location_item(location)
    if type(data) ~= 'table' or not id then
        return
    end
    if type(data.post_log) ~= 'table' then
        data.post_log = {}
    end
    -- (asked apart: a deposit the game cannot work out leaves the line without one, not unwritten)
    local ok, deposit = pcall(posting_deposit, location, id, duration, quantity, commodity)
    -- (and who posted it, since 0.11: a lot's units come off its holder's, core/held.lua)
    local who = tp.player_name() -- (the whole name since 0.11.1: main.lua, player_name)
    local line = results.post_line(now or time(), id, quantity, unit_buyout, duration, ok and deposit or nil, house_word(), who)
    results.append(data.post_log, line, LOG_MAX)
    local hours = info.duration_hours(duration)
    unanswered = {line = line, log = data.post_log, at = GetTime and GetTime() or 0, ends = hours and (now or time()) + hours * 3600,
        house = outcomes.open_house()}
end

-- (0.11.1) the newest post's line while the house has not answered it (record, above)
ANSWER_SECONDS = 30
unanswered = nil
-- The newest post's line taken out of the log: refused by the house, or its confirm turned down. True when it was.
function M.withdraw()
    local u = unanswered
    unanswered = nil
    if not u then
        return false
    end
    local log = u.log
    for i = #log, max(1, #log - 20), -1 do
        if log[i] == u.line then
            tremove(log, i)
            return true
        end
    end
    return false
end
-- The house made an auction: the post it answers is answered, and the auction's end is its post's time and duration
-- (core/owned.lua, note_end). An item posted as several auctions is answered once for each (Unknown on Forever: the
-- answers of one post seconds apart), so the post answered last stays the one an answer within ANSWER_SECONDS is of.
local last_answered
local function answered(auction_id)
    if unanswered then
        last_answered, unanswered = unanswered, nil
    end
    local u = last_answered
    if type(auction_id) == 'number' and u and u.ends and GetTime() - u.at <= ANSWER_SECONDS then
        owned.note_end(auction_id, u.ends, u.house)
    end
end
local function refused()
    if unanswered and GetTime() - unanswered.at <= ANSWER_SECONDS then
        withdraw()
    end
end
-- (a confirm the house asked for: the answer is counted from the player's click on it)
local function confirmed()
    if unanswered then
        unanswered.at = GetTime()
    end
end

-- A hook must never raise an error into the post it watches: whatever goes wrong in here (an item
-- location the game no longer knows, saved data in an odd state), the post has been made and the
-- line is simply not written.
local function quietly(f)
    return function(...)
        pcall(f, ...)
    end
end

function M.install()
    if type(hooksecurefunc) ~= 'function' or type(C_AuctionHouse) ~= 'table' then
        return
    end
    -- (pcall: hooksecurefunc itself raises an error for a function the game does not have)
    pcall(hooksecurefunc, C_AuctionHouse, 'PostItem', quietly(function(item, duration, quantity, _, buyout)
        record(item, duration, quantity, buyout)
    end))
    pcall(hooksecurefunc, C_AuctionHouse, 'PostCommodity', quietly(function(item, duration, quantity, unit_price)
        record(item, duration, quantity, unit_price, nil, true)
    end))
    pcall(hooksecurefunc, C_AuctionHouse, 'ConfirmPostItem', quietly(confirmed))
    pcall(hooksecurefunc, C_AuctionHouse, 'ConfirmPostCommodity', quietly(confirmed))
end
install()
tp.event_listener('AUCTION_HOUSE_AUCTION_CREATED', answered)
tp.event_listener('AUCTION_HOUSE_SHOW_ERROR', refused)
