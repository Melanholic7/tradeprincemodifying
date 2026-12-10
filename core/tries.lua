select(2, ...) 'tp.core.tries'

local tp = require 'tp'
local info = require 'tp.util.info'
local results = require 'tp.core.results'

-- Trade Prince (the owner, 2026-12-09: "we need to communicate better to the user how many "failed auctions" / "resales"
-- each item has gone through, otherwise the user might get the IMPRESSION that there is a lot of failed auctions when in
-- reality most are just 1st time offenders", then "lets just implement the tries information"): each unit's try, the
-- how-many-th time it has gone up. A unit goes up with a posting (the post log), comes back with that posting's expiry or
-- cancel (the ledger; which posting is results.ended_posting's, the one rule for every place that counts an auction that
-- came back) and is posted again. An item's units back wait in a queue, the first back the first posted again, and a
-- posting takes from it before it takes new units. A posting's try is that of its unit with the most: an auction goes up
-- and comes back whole. The measurement behind it (dist/repeat-offenders-2026-12-09, 4,798 unit postings since 11-18): a
-- 1st try of a unit of 1g or more sold 60% and a 2nd 24%, and of the 199 such items whose units came back, 92 came back
-- once only.
--
-- Every character's of the realm and faction, one queue an item across them: the post log and the ledger are kept for it
-- (tp.faction_data), and a unit sent to another of your characters is posted by that one. A unit back that is not posted
-- again within KEEP_DAYS is let go (sold to a merchant, used, or kept): one posted after that is a 1st try. A posting with
-- neither its end nor its sale in the ledger (its mail not read yet, or from before the ledger, 2026-11-25) gives nothing
-- back. A sale is the oldest posting of the item still out at the house its mail names, as Results takes a sale from the
-- oldest purchase. By the item's ID, gear's endings together: the post log keeps no ending. Worked out again only when the
-- post log or the ledger changed, never per frame.
M.KEEP_DAYS = 14
-- from this try on, one up again or back is said in the caution color: it came back twice (a 2nd try is one failure;
-- 92 of the 199 items in the measurement above came back no more than once)
M.CAUTION_TRY = 3
local empty = {}

-- the hours a posting runs, as results counts them (Forever's 2, 8 and 24 where the game's labels are not loaded)
local DURATION_HOURS = {2, 8, 24}
local function hours_of(duration)
    return info.duration_hours and info.duration_hours(duration) or DURATION_HOURS[duration]
end

local function end_key(kind, id, t)
    return kind .. ':' .. id .. ':' .. format('%.0f', t)
end

local function by_time(a, b)
    if a.time ~= b.time then
        return a.time < b.time
    end
    return a.order < b.order
end
-- (a posting before what came back of it, in one second, as core/held.lua's lots)
local function by_moment(a, b)
    if a.time ~= b.time then
        return a.time < b.time
    end
    if (a.up ~= nil) ~= (b.up ~= nil) then
        return a.up ~= nil
    end
    return a.order < b.order
end

-- One item's postings through their events: each takes its units from the queue, then new ones; what came back joins the
-- queue with the deposit it lost (its posting's own share: unknown where the log did not keep it, as before 2026-11-27).
local function play(item, now)
    local events, order = {}, 0
    for _, p in ipairs(item.postings) do
        order = order + 1
        events[#events + 1] = {time = p.post.time, up = p, order = order}
        if p.back > 0 then
            order = order + 1
            events[#events + 1] = {time = p.ended, back = p, order = order}
        end
    end
    sort(events, by_moment)
    local keep = KEEP_DAYS * 86400
    local queue, head = {}, 1
    for _, event in ipairs(events) do
        local p = event.up or event.back
        local n = p.post.quantity or 1
        if event.up then
            local units = {}
            for _ = 1, n do
                while queue[head] and queue[head].back_at < event.time - keep do
                    head = head + 1
                end
                local unit = queue[head]
                if unit then
                    head = head + 1
                else
                    unit = {tries = 0, first = p.post.time, first_price = p.post.price, lost = 0}
                end
                unit.tries = unit.tries + 1
                units[#units + 1] = unit
                if not p.unit or unit.tries > p.unit.tries then
                    p.unit = unit
                end
            end
            p.units, p.try = units, p.unit.tries
        else
            local each = p.post.deposit and p.post.deposit / max(1, n)
            for j = 1, min(p.back, #p.units) do
                local unit = p.units[j]
                unit.back_at = event.time
                if each and unit.lost then
                    unit.lost = unit.lost + each
                else
                    unit.lost = nil
                end
                queue[#queue + 1] = unit
            end
        end
    end
    item.queue = {}
    for k = head, #queue do
        if queue[k].back_at >= now - keep then
            item.queue[#item.queue + 1] = queue[k]
        end
    end
end

local function work_out(posts, lines)
    local by_item, by_end = {}, {}
    local order = 0
    local list = {}
    for _, post in ipairs(results.read_posts(posts)) do
        local hours = hours_of(post.duration)
        if hours and post.time and post.id then
            order = order + 1
            list[#list + 1] = {time = post.time, order = order, post = post, left = post.quantity or 1, sold = 0, back = 0,
                due = post.time + hours * 3600}
        end
    end
    sort(list, by_time)
    for _, p in ipairs(list) do
        local item = by_item[p.post.id]
        if not item then
            item = {postings = {}}
            by_item[p.post.id] = item
        end
        item.postings[#item.postings + 1] = p
    end
    local ends, sales = {}, {}
    for i, e in ipairs(results.ledger_entries(lines)) do
        if e.kind == 'expired' or e.kind == 'cancelled' then
            ends[#ends + 1] = {time = e.time, order = i, e = e}
        elseif e.kind == 'sold' then
            sales[#sales + 1] = {time = e.time, order = i, e = e}
        end
    end
    sort(ends, by_time)
    sort(sales, by_time)
    for _, x in ipairs(ends) do
        local e = x.e
        local item = by_item[e.id]
        local p = item and results.ended_posting(e, item.postings)
        if p then
            local n = e.quantity or 1
            p.left, p.back, p.ended = p.left - n, p.back + n, max(p.ended or 0, e.time)
            by_end[end_key(e.kind, e.id, e.time)] = p
        end
    end
    for _, x in ipairs(sales) do
        local e = x.e
        local item = by_item[e.id]
        local house, need = results.house_of(e.house), e.quantity or 1
        for _, p in ipairs(item and item.postings or empty) do
            if need <= 0 then
                break
            end
            local open = p.left - p.sold
            if open > 0 and p.post.time <= e.time and p.post.house == house then
                local take = min(open, need)
                p.sold, need = p.sold + take, need - take
                local key = end_key('sold', e.id, e.time)
                by_end[key] = by_end[key] or p
            end
        end
    end
    local now = time()
    for _, item in pairs(by_item) do
        play(item, now)
    end
    return {by_item = by_item, by_end = by_end}
end

local state
local seen = {}
local function fresh()
    local data = tp.faction_data
    local posts = type(data) == 'table' and type(data.post_log) == 'table' and data.post_log or empty
    local lines = type(data) == 'table' and type(data.ledger) == 'table' and data.ledger or empty
    if not state or seen.posts ~= posts or seen.np ~= #posts or seen.lastp ~= posts[#posts] or seen.lines ~= lines
        or seen.nl ~= #lines or seen.lastl ~= lines[#lines] then
        seen.posts, seen.np, seen.lastp, seen.lines, seen.nl, seen.lastl = posts, #posts, posts[#posts], lines, #lines, lines[#lines]
        state = work_out(posts, lines)
    end
    return state
end

function M.forget()
    state = nil
end

-- a posting still up: none of it back or sold, its time not over
local function up_now(p, now)
    return p.try and p.back == 0 and p.sold < (p.post.quantity or 1) and p.post.time <= now and p.due > now
end

-- A try in words: "1st", "2nd", "3rd", "11th", "21st"
function M.word(n)
    local tens, ones = n % 100, n % 10
    local suffix = 'th'
    if tens < 11 or tens > 13 then
        suffix = ones == 1 and 'st' or ones == 2 and 'nd' or ones == 3 and 'rd' or 'th'
    end
    return n .. suffix
end

-- A try as a table's cell says it: a 1st in gray (what comes back is mostly a 1st, and nothing to worry about), a 2nd in
-- white, and from CAUTION_TRY on in the caution color where it is up again or came back (sold: white, a sale is no doubt)
function M.text(n, sold)
    local said = word(n)
    if n <= 1 then
        return tp.color.gray(said)
    elseif n >= CAUTION_TRY and not sold then
        return tp.color.orange(said)
    end
    return said
end

-- The try of an auction that ended, by its ledger line's kind ('sold', 'expired' or 'cancelled'), item and time; nil where
-- its posting is not known
function M.of_end(kind, id, t)
    local p = id and t and fresh().by_end[end_key(kind, id, t)]
    return p and p.try
end

-- The try of an auction up now, or one that sold with its money still in the mail: its posting at that house
-- ('faction' or 'neutral') of the item at that price each, the one ending nearest ends (core/owned.lua's ends_at, as the
-- game's time left or the post log put it) within results.ENDS_WITHIN where it is known, else the oldest still out at that
-- price (any price: each nil); nil where none is known
function M.of_auction(item_id, each, ends, house)
    local item = item_id and fresh().by_item[item_id]
    local now = time()
    local best, gap
    for _, p in ipairs(item and item.postings or empty) do
        if p.try and (not house or p.post.house == house) and (not each or floor(p.post.price or 0) == floor(each + .5)) then
            if ends then
                local off = math.abs(p.due - ends)
                if off <= results.ENDS_WITHIN and (not gap or off < gap) then
                    best, gap = p, off
                end
            elseif not best and p.back == 0 and p.sold < (p.post.quantity or 1) and p.post.time <= now then
                best = p
            end
        end
    end
    return best and best.try
end

-- An item's tries now, or nil when none of its units has come back: {up (the most tries of its units up now), next (the
-- try its next posting makes: the unit back first's, nil with none back), back (the most times one of its units not sold
-- has come back), unit (that unit: first, when it first went up; first_price, each, then; lost, the deposits it lost, nil
-- where one was not kept)}
function M.item(item_id)
    local item = item_id and fresh().by_item[item_id]
    if not item then
        return
    end
    local now = time()
    local up, back, unit
    for _, p in ipairs(item.postings) do
        if up_now(p, now) then
            up = max(up or 0, p.try)
            if p.try - 1 > (back or 0) then
                back, unit = p.try - 1, p.unit
            end
        end
    end
    local first = item.queue[1]
    for _, u in ipairs(item.queue) do
        if u.tries > (back or 0) then
            back, unit = u.tries, u
        end
    end
    if not back or back < 1 then
        return
    end
    return {up = up, next = first and first.tries + 1, back = back, unit = unit}
end

-- An item's try in a few words, as the tooltip and the sheet say it beside "Came back unsold": "7th try up now" where one
-- of it is up, else "2nd try next" where one is back; nil when none of it has come back (item)
function M.item_words(t)
    if t and t.up and t.up > 1 then
        return text(t.up) .. tp.color.gray(' try up now')
    elseif t and t.next then
        return text(t.next) .. tp.color.gray(' try next')
    end
end

-- The try an item's next posting of count units makes (1 when not given): the queue's first count units go up, so the
-- most tries of them and one, else a 1st; and the unit with the most (first_price: its 1st try's price each; lost), as
-- Post all says it before the click
function M.next(item_id, count)
    local item = item_id and fresh().by_item[item_id]
    local most
    for k = 1, min(count or 1, item and #item.queue or 0) do
        local unit = item.queue[k]
        if not most or unit.tries > most.tries then
            most = unit
        end
    end
    if most then
        return most.tries + 1, most
    end
    return 1
end

-- Auctions that came back split by their try: of ends (records with kind, id, time, quantity and deposit, as
-- results.ended_auctions gives them), the units and deposits of 1st tries and of tries again, and how many items those
-- again were of. Ends whose posting is not known are in neither.
function M.split(ends)
    local first, first_lost, again, again_lost, items, n_items = 0, 0, 0, 0, {}, 0
    for _, e in ipairs(ends or empty) do
        local n = of_end(e.kind, e.id, e.time)
        if n == 1 then
            first, first_lost = first + (e.quantity or 1), first_lost + (e.deposit or 0)
        elseif n then
            again, again_lost = again + (e.quantity or 1), again_lost + (e.deposit or 0)
            if not items[e.id] then
                items[e.id], n_items = true, n_items + 1
            end
        end
    end
    return {first = first, first_lost = first_lost, again = again, again_lost = again_lost, items = n_items}
end
