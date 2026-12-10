select(2, ...) 'tp.core.bug'

-- Trade Prince: /prince bug, what a bug report needs, as short lines in the chat: the newest Lua
-- errors (Trade Prince's with a short stack, other addons' counted by name; each_error) and which addon sent each
-- auction house request of the
-- last REQUEST_MINUTES minutes.
--
-- The requests are watched with hooksecurefunc, as core/posts.lua watches posting and for the same
-- reason: writing into C_AuctionHouse would taint the game's interface (CLAUDE.md),
-- where a secure hook runs after the game's own function, cannot change what it does, and leaves the
-- table to the game. Whatever goes wrong in the watcher stays in it (pcall), so no request fails by
-- it. Who asked is read from the call stack (debugstack): the first addon folder in it outside this
-- file. Kept: when, which function, which addon; not the arguments, so nothing of other players. A
-- ring of REQUESTS_KEPT, written over in turn: nothing grows and nothing is saved. An addon that kept
-- its own copy of a function before this file loaded calls past the hook and is not seen.
--
-- debugstack is read through _G: it is not in Blizzard's generated documentation, so not yet checked
-- to exist on Forever (tests/known_globals.lua takes only checked names). Without it every request
-- shows its addon as unknown.
REQUESTS_KEPT, REQUEST_MINUTES, ERRORS_SHOWN, STACK_LINES = 100, 5, 5, 3
-- the auction house's requests to the server (Code: tests/forever_api.lua, from Blizzard's generated
-- documentation for Forever)
REQUESTS = {'SendBrowseQuery', 'SendSearchQuery', 'SendSellSearchQuery', 'SearchForFavorites', 'SearchForItemKeys',
    'RequestMoreBrowseResults', 'RequestMoreItemSearchResults', 'RequestMoreCommoditySearchResults',
    'RefreshItemSearchResults', 'RefreshCommoditySearchResults', 'ReplicateItems', 'QueryOwnedAuctions', 'QueryBids',
    'PlaceBid', 'StartCommoditiesPurchase', 'ConfirmCommoditiesPurchase', 'PostItem', 'PostCommodity',
    'ConfirmPostItem', 'ConfirmPostCommodity', 'CancelAuction'}

local ring, at = {}, 0

-- the first addon folder a text names, 'unknown' when it names none
local function addon_in(text)
    return strmatch(text, '[Aa]dd[Oo]ns[/\\]([^/\\]+)[/\\]') or 'unknown'
end

-- the addon folder of the first place in a call stack outside this file, 'unknown' when that place is
-- not an addon's (a macro, /run) or there is no stack. A place is what a line names before its line
-- number: Interface/AddOns/X/y.lua, [Interface/AddOns/X/y.lua] or [string "@Interface/AddOns/X/y.lua"].
function M.caller(stack)
    for line in string.gmatch(stack or '', '[^\n]+') do
        local where = strmatch(line, '^(.-):%d+:')
        if where and not strfind(where, 'TradePrince[/\\]core[/\\]bug%.lua') then
            return addon_in(where)
        end
    end
    return 'unknown'
end

function M.note_request(name, stack, now)
    at = at % REQUESTS_KEPT + 1
    local entry = ring[at] or {}
    ring[at] = entry
    entry.t, entry.name, entry.addon = now or time(), name, caller(stack)
end

local function note(name)
    local stack = _G.debugstack
    note_request(name, type(stack) == 'function' and stack(1, 15, 0) or nil)
end

function M.install()
    if type(hooksecurefunc) ~= 'function' or type(C_AuctionHouse) ~= 'table' then
        return
    end
    for _, name in ipairs(REQUESTS) do
        -- (pcall: hooksecurefunc raises an error for a function the game does not have)
        pcall(hooksecurefunc, C_AuctionHouse, name, function() pcall(note, name) end)
    end
end
install()

-- the requests of the last REQUEST_MINUTES, the oldest first, those of one function by one addon in a
-- row as one: {t, last, name, addon, n}
function M.recent_requests(now)
    now = now or time()
    local out = {}
    for i = 1, REQUESTS_KEPT do
        local e = ring[(at + i - 1) % REQUESTS_KEPT + 1]
        if e and now - e.t <= REQUEST_MINUTES * 60 then
            local run = out[#out]
            if run and run.name == e.name and run.addon == e.addon then
                run.n, run.last = run.n + 1, e.t
            else
                tinsert(out, {t = e.t, last = e.t, name = e.name, addon = e.addon, n = 1})
            end
        end
    end
    return out
end

-- a line of an error or its stack, shorter: without the folders before the addon's
local function short(line)
    line = gsub(line, '%[string "@?([^"]*)"%]', '%1')
    line = gsub(line, '%[([^%]]*%.lua)%]', '%1')
    line = gsub(line, '[Ii]nterface[/\\][Aa]dd[Oo]ns[/\\]', '')
    return strsub(line, 1, 200)
end

-- The Lua errors the game has kept, oldest first: f(message, stack, count, ours), ours when Trade Prince is named in it.
-- (From the acceptance test, gui/uat.lua, until it was removed on 2026-11-30.)
local function each_error(f)
    local function note(message, stack, count)
        message, stack = tostring(message or ''), tostring(stack or '')
        f(message, stack, count or 1, string.find(message .. stack, 'TradePrince', 1, true) ~= nil)
    end
    -- Forever's error window keeps every Lua error and warning in errorData, shown or not (scriptErrors
    -- 0): {message, stack, count, messageType (0 an error, 1 a warning), time, locals} (Code:
    -- Blizzard_ScriptErrorsFrame.lua, PackageAndAddError). Until 0.6.1 this read `messages`, which
    -- Forever's has not: the first run in game (2026-11-25) recorded none beside one on screen. A
    -- message the game made secret cannot be read by an addon; it is passed over.
    local frame = _G.ScriptErrorsFrame
    for _, entry in ipairs(frame and type(frame.errorData) == 'table' and frame.errorData or empty) do
        if type(entry) == 'table' and entry.messageType ~= 1 then
            pcall(note, entry.message, entry.stack, entry.count)
        end
    end
    local grabber = _G.BugGrabber
    if type(grabber) == 'table' and type(grabber.GetDB) == 'function' then
        local ok, db = pcall(grabber.GetDB, grabber)
        for _, entry in ipairs(ok and type(db) == 'table' and db or empty) do
            if type(entry) == 'table' then
                note(entry.message, entry.stack, entry.counter)
            end
        end
    end
end

-- what /prince bug prints, a line each
function M.lines(now)
    now = now or time()
    local version = C_AddOns.GetAddOnMetadata('TradePrince', 'Version')
    local game, build
    if GetBuildInfo then
        game, build = GetBuildInfo()
    end
    local lines = {format('Bug report, %s: Trade Prince %s, game %s (%s)', date('%Y-%m-%d %H:%M', now), tostring(version), tostring(game), tostring(build))}

    local ours, others, names = {}, {}, {}
    each_error(function(message, stack, count, mine)
        if mine then
            tinsert(ours, {text = message .. '\n' .. stack, count = count})
        else
            local addon = addon_in(message .. '\n' .. stack)
            if not others[addon] then
                tinsert(names, addon)
            end
            others[addon] = (others[addon] or 0) + count
        end
    end)
    local other_text = {}
    for _, addon in ipairs(names) do
        tinsert(other_text, addon .. ' ' .. others[addon])
    end
    if #ours == 0 and #names == 0 then
        tinsert(lines, 'Lua errors: none (with BugSack, or after /console scriptErrors 1, the game keeps them)')
    else
        tinsert(lines, format('Lua errors: %d of Trade Prince%s; other addons: %s', #ours, #ours > ERRORS_SHOWN and format(', the newest %d', ERRORS_SHOWN) or '',
            #names > 0 and table.concat(other_text, ', ') or 'none'))
    end
    for i = max(1, #ours - ERRORS_SHOWN + 1), #ours do
        local error_lines, seen = {}, {}
        for line in string.gmatch(ours[i].text, '[^\n]+') do
            line = short(line)
            if not seen[line] and (#error_lines == 0 or strfind(line, 'TradePrince', 1, true) and #error_lines <= STACK_LINES) then
                seen[line] = true
                tinsert(error_lines, line)
            end
        end
        tinsert(lines, '  ' .. (ours[i].count > 1 and 'x' .. ours[i].count .. ' ' or '') .. (error_lines[1] or '?'))
        for j = 2, #error_lines do
            tinsert(lines, '    ' .. error_lines[j])
        end
    end

    local requests = recent_requests(now)
    if #requests == 0 then
        tinsert(lines, format('Auction house requests: none in the last %d minutes', REQUEST_MINUTES))
    else
        tinsert(lines, format('Auction house requests, the last %d minutes, oldest first:', REQUEST_MINUTES))
        for _, run in ipairs(requests) do
            tinsert(lines, format('  %s %s%s, %s', date('%H:%M:%S', run.t), run.name,
                run.n > 1 and format(' x%d to %s', run.n, date('%H:%M:%S', run.last)) or '', run.addon))
        end
    end
    return lines
end
