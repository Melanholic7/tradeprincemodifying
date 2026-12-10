select(2, ...) 'tp.core.worth'

local tp = require 'tp'

-- Trade Prince 0.6.1 (2026-11-25): the character's gold over time, so the Results tab can draw it as a
-- line (roadmap 0.6.2; the owner: "see how our net worth grows over time"; a line and not bars since
-- 2026-11-26: at, span). A chart shows only what was recorded, so the record starts before the chart.
--
-- Recorded the way TradeSkillMaster's gold log is (the owner, 2026-11-25: "look at TSM code as to how
-- they do it so we can replicate their approach ... they just count what you hold"; its approach only,
-- written anew here): the gold on hand and nothing else; at every change of it (PLAYER_MONEY), at login
-- and at logout; one point a minute at most (a later change in the same minute takes its place), and
-- none while the gold is what the last point says. The gold at any moment is the last point before it,
-- so a day without play keeps the day before's. Until 0.6.2's night this took a point an hour at most,
-- with the bags, the bank, the auctions and the mail at their usual price beside the gold.
--
-- Two readings of 0 are not the gold:
--   at login the game may answer 0 for a while (Outside: TradeSkillMaster asks again each second for
--     30 seconds before it records a 0); so does this (RETRIES);
--   at logout, quitting the game, it answered 0 (Seen 2026-11-25, the owner's saved data: 0 at 21:31
--     and 21:40 between points of 5g and 12g, where a /reload read the gold): a 0 then is no point. A
--     real 0 was recorded when the gold went to 0 (PLAYER_MONEY).
--
-- One line a point in character_data.worth_log, oldest first: "time;gold", in seconds and copper (lines
-- of 0.6.1 hold what was held after the gold: ";bags;bank;auctions;mail", read for the gold alone).
-- Past MAX_LINES, the points older than KEEP_DAYS keep only each day's last, then the oldest go.
-- Nothing runs every frame: only these events.

MAX_LINES = 20000
KEEP_DAYS = 31
RETRIES = 30

local function data()
    return tp.character_data
end

function M.lines()
    local d = data()
    if not d then
        return {}
    end
    d.worth_log = type(d.worth_log) == 'table' and d.worth_log or {}
    return d.worth_log
end

-- a point read back: {time, gold}, or nil
function M.parse(line)
    local t, gold = strmatch(line or '', '^(%d+);(%d+)')
    if t then
        return {time = tonumber(t), gold = tonumber(gold)}
    end
end

-- past MAX_LINES: the points older than KEEP_DAYS keep each day's last, then the oldest go
local function thin(log, now)
    local cut, kept = now - KEEP_DAYS * 86400, {}
    for i, line in ipairs(log) do
        local point, after = parse(line), parse(log[i + 1])
        local older = point and point.time < cut
        if point and not (older and after and after.time < cut and date('%Y-%m-%d', after.time) == date('%Y-%m-%d', point.time)) then
            tinsert(kept, line)
        end
    end
    while #kept > MAX_LINES do
        tremove(kept, 1)
    end
    data().worth_log = kept
end

-- the gold now, in the log: nothing while it is what the last point says; in the minute of the last
-- point, in its place; a point later than now (the clock went back) goes first, as it cannot have been
function M.record(gold, now)
    if not data() then
        return
    end
    local log = lines()
    now = now or time()
    local minute, last = floor(now / 60), parse(log[#log])
    while last and floor(last.time / 60) > minute do
        tremove(log)
        last = parse(log[#log])
    end
    if last and last.gold == gold then
        return
    end
    local line = now .. ';' .. gold
    if last and floor(last.time / 60) == minute then
        log[#log] = line
        -- (back to what the point before said: the minute changed nothing)
        local before = parse(log[#log - 1])
        if before and before.gold == gold then
            tremove(log)
        end
    else
        tinsert(log, line)
    end
    if #log > MAX_LINES then
        thin(log, now)
    end
end

-- a point of the gold now; at logout (logout true) not of a 0
function M.take(logout)
    if type(GetMoney) ~= 'function' then
        return
    end
    local gold = GetMoney() or 0
    if logout and gold == 0 then
        return
    end
    record(gold)
end

-- at login: the gold once the game gives it, asking again each second while it answers 0 (RETRIES)
local tries = 0
local function login_point()
    local gold = type(GetMoney) == 'function' and GetMoney() or 0
    if (gold == 0 or not data()) and tries < RETRIES and C_Timer and C_Timer.After then
        tries = tries + 1
        C_Timer.After(1, login_point)
        return
    end
    tries = 0
    record(gold)
end

-- The log read back as two lists, oldest first: the points' times and their gold. Read again only when
-- the log changed (another log, its length, its first or its last line), so the Results tab's chart,
-- which asks for the gold at every point it draws (at), reads the log once a change of gold; a line
-- out of order (none is written so) is left out.
local read = {}
local function points()
    local log = lines()
    if read.log == log and read.length == #log and read.first == log[1] and read.last == log[#log] then
        return read.times, read.golds
    end
    local times, golds = {}, {}
    for _, line in ipairs(log) do
        local point = parse(line)
        if point and (not times[1] or point.time >= times[#times]) then
            tinsert(times, point.time)
            tinsert(golds, point.gold)
        end
    end
    read = {log = log, length = #log, first = log[1], last = log[#log], times = times, golds = golds}
    return times, golds
end

-- The gold at a time (seconds, as time gives): the last point at or before it, so a time between two
-- points has the gold of the one before (as TradeSkillMaster reads its gold log); and that point's time.
-- nil before the first point.
function M.at(t)
    local times, golds = points()
    if not times[1] or times[1] > t then
        return
    end
    -- the last point at or before t: times[low] <= t < times[high + 1]
    local low, high = 1, #times
    while low < high do
        local middle = ceil((low + high) / 2)
        if times[middle] <= t then
            low = middle
        else
            high = middle - 1
        end
    end
    return golds[low], times[low]
end

-- when the first point was; nil while there is none
function M.first()
    return points()[1]
end

-- The gold over a time from from to to: its lowest and highest, and what it was at the start and at the
-- end (the gold at from, or at the first point after it when the record starts later; at to). nil when
-- there is no point by to.
function M.span(from, to)
    local times, golds = points()
    local start = at(from)
    local finish = at(to)
    if not finish then
        return
    end
    local low, high = start or finish, start or finish
    for i, t in ipairs(times) do
        if t > to then
            break
        elseif t > from then
            start = start or golds[i]
            low, high = min(low, golds[i]), max(high, golds[i])
        end
    end
    return low, high, start, finish
end

-- (0.11.1) the gold of each of your characters on this realm and faction, the one playing as it is now, each other as
-- its record last said: {{name, gold, time}, ...}, the one playing first, then by gold; and in all. The owner, 2026-12-05:
-- "Gold reports and results should be shared across characters as a lot of arbitrage deals and just general auctioning
-- will be done by sending things from my main (Bæver Curve) to the alt (Bæver Guld)". Your characters as kept as each
-- logs in (main.lua, remember_character); read when asked (the title bar's mouse over), never per frame.
function M.characters_gold()
    local me = tp.player_name()
    local out = {{name = me, gold = type(GetMoney) == 'function' and GetMoney() or 0, time = time()}}
    local total = out[1].gold
    local characters, stores = tp.account_data and tp.account_data.characters, tp.saved_stores('character') or empty
    local realm, faction = tp.realm_key or '', UnitFactionGroup and UnitFactionGroup('player')
    for key, side in pairs(type(characters) == 'table' and characters or {}) do
        local key_realm, name = strmatch(key, '^(.*)|([^|]*)$')
        local store = name and name ~= me and key_realm == realm and side == faction and stores[key]
        local log = type(store) == 'table' and store.worth_log
        local last = type(log) == 'table' and parse(log[#log])
        if last then
            tinsert(out, {name = name, gold = last.gold, time = last.time})
            total = total + last.gold
        end
    end
    sort(out, function(a, b)
        if (a.name == me) ~= (b.name == me) then return a.name == me end
        return a.gold > b.gold
    end)
    return out, total
end

function tp.event.PLAYER_LOGIN()
    -- (what 0.6.1 read beside the gold, kept between points, goes from the saved file)
    if data() then
        data().worth_parts = nil
    end
    login_point()
end

function tp.event.LOADED()
    tp.event_listener('PLAYER_MONEY', function() take() end)
    tp.event_listener('PLAYER_LOGOUT', function() take(true) end)
end
