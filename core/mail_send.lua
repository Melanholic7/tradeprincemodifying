select(2, ...) 'tp.core.mail_send'

local tp = require 'tp'
local info = require 'tp.util.info'
local held = require 'tp.core.held'
local outcomes = require 'tp.core.outcomes'

-- Trade Prince 0.11 (decision 39): the Deals tab's purchases in your bags, mailed to another of your characters. The owner,
-- 2026-12-05: "if I'm at blackwater and have bought 40 items to sell at normal AH, I need to walk to a mailbox, type in
-- the name of my bank alt, right click each item (up to 12 items a mail), click send and repeat ... a dropdown of known
-- characters (realm and faction specific) and a multi-select of which items to send (e.g. only arbitrage items, all deals
-- etc.) ... automatically and send (if possible, else just a single click to send each mail)".
--
-- The mail is the game's own: the chain fills its Send form (the name, a subject, up to ATTACHMENTS items) and calls the
-- game's SendMail, as the form's Send button does (Code: Blizzard_MailFrame, SendMailFrame_SendMail), then waits for the
-- game's answer (MAIL_SEND_SUCCESS or MAIL_FAILED) before the next mail. Whether Forever sends a mail from an addon without
-- a click: Unknown, E14 (SendMail is not in Blizzard's documentation; another addon does so on Forever, Outside). So the first
-- mail goes inside the player's click where nothing has to wait; a later one the game refuses (ADDON_ACTION_BLOCKED or
-- ADDON_ACTION_FORBIDDEN, then remembered for the account: mail_click) or leaves unanswered (ANSWER_SECONDS, this run only)
-- waits filled for a click on "Send mail 2 of 4". The game's own confirm for a mail to a stranger (Code: Blizzard's
-- SecureTransfer, SECURE_TRANSFER_CONFIRM_SEND_MAIL; whether it comes for your own characters: Unknown, E14) is the
-- game's click: the chain waits for it. It stops at the first
-- failure and says why; Stop stops it. Nothing runs between its events (no thread, no OnUpdate: timers only while a mail
-- waits for the game).
--
-- Exact counts: a stack holding more than the lot is split into a free bag slot first (Code: C_Container's
-- SplitContainerItem then PickupContainerItem on the empty slot), and attached once the bags show it (BAG_UPDATE_DELAYED).
--
-- The plan travels with the item (core/held.lua): any mail that goes, the chain's or one sent by hand from the game's form
-- (hooksecurefunc on SendMail), moves the lots attached to the one it was sent to, worked out as it is sent and moved only
-- when the game says it went. A mail to a name that is not one of your characters takes the units out of your lots and
-- keeps no name.

ATTACHMENTS = 12 -- (Code: Blizzard_MailFrame's ATTACHMENTS_MAX_SEND, Forever)
M.ATTACHMENTS = ATTACHMENTS
SUBJECT_NAME = 40 -- letters of an item's name in a subject (the game's box takes 64: Code, MailFrame.xml)
ANSWER_SECONDS = 5 -- how long a mail waits for the game's answer before it waits for a click instead
NEXT_SECONDS = .5 -- after a mail went, before the next is filled (the game clears its form on MAIL_SEND_SUCCESS: Code, SendMailFrame_Reset)
SPLIT_SECONDS = 5 -- how long a split waits for the bags to show it

-- the ways a lot was bought, in the order the What menu lists them (held.AS_WORDS' words)
WAYS = {'arbitrage', 'resell', 'vendor', 'disenchant'}
M.WAYS = WAYS

-- What goes: the ways ticked, kept for the account; Arbitrage alone at first (the owner's case: bought at one house to
-- sell at the other)
function M.which()
    local data = tp.account_data
    if type(data.mail_which) ~= 'table' then
        data.mail_which = {arbitrage = true}
    end
    return data.mail_which
end

-- Your account's characters on this realm as the game's own autocomplete names them: the mail's To box offers them as
-- you type (Code: AUTOCOMPLETE_LIST.MAIL, Enum.AutoCompleteEntryFlag.AccountCharacter, C_AutoComplete.GetAutoCompleteResults,
-- Enum.AutoCompletePriority.AccountCharacterSameRealm). 0.11.1, the owner in game, 2026-12-05: "I'm not able to select my
-- other characters as recipients in the mailbox module": only characters that had logged in with 0.11 were listed, and
-- none had. Whether Forever's answer holds them, and of which faction: Unknown (E15). The autocomplete answers what
-- begins with what is typed, so it is asked letter by letter (with an empty name: Unknown), the letters of European
-- names among them; once a mailbox visit (MAIL_SHOW), as the To list is drawn at each bag change.
LETTERS = {'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 'q', 'r', 's', 't', 'u', 'v', 'w', 'x',
    'y', 'z', 'à', 'á', 'â', 'ã', 'ä', 'å', 'æ', 'ç', 'è', 'é', 'ê', 'ë', 'ì', 'í', 'î', 'ï', 'ñ', 'ò', 'ó', 'ô', 'õ', 'ö', 'ø',
    'ù', 'ú', 'û', 'ü', 'ý', 'ÿ'}
ASK_RESULTS = 50
local asked
function M.account_characters()
    if asked then
        return asked
    end
    local out, seen = {}, {}
    local ac, flags, priority = C_AutoComplete, Enum.AutoCompleteEntryFlag, Enum.AutoCompletePriority
    if ac and ac.GetAutoCompleteResults then
        for _, letter in ipairs(LETTERS) do
            local results = ac.GetAutoCompleteResults(letter, ASK_RESULTS, #letter, true, flags.AccountCharacter, flags.Bnet)
            for _, result in ipairs(type(results) == 'table' and results or empty) do
                local whole = type(result) == 'table' and result.name
                -- (a character of another realm comes as "Name-Realm", ranked below one of this realm)
                local name = type(whole) == 'string' and not strfind(whole, '-', 1, true) and tp.trim(whole) or nil
                if name and name ~= '' and not seen[name] and result.priority ~= priority.AccountCharacter then
                    seen[name] = true
                    tinsert(out, name)
                end
            end
        end
    end
    asked = out
    return out
end
function M.forget_account_characters()
    asked = nil
end

-- Your other characters on this realm and faction, by name, the one playing left out: those kept as each logged in
-- (main.lua, remember_character) and those the game's autocomplete names (account_characters), but one kept as of the
-- other faction
function M.characters()
    local out, me, seen = {}, held.me(), {}
    local realm, faction = tp.realm_key or '', UnitFactionGroup and UnitFactionGroup('player')
    local saved = type(tp.account_data) == 'table' and type(tp.account_data.characters) == 'table' and tp.account_data.characters or empty
    for key, side in pairs(saved) do
        local key_realm, name = strmatch(key, '^(.*)|([^|]*)$')
        if name and name ~= '' and key_realm == realm and side == faction and name ~= me then
            seen[name] = true
            tinsert(out, name)
        end
    end
    -- (a first name alone, should the game's autocomplete name them so, Unknown (E15), is left out where a whole name of
    -- yours begins with it: it cannot be told which of the two it is)
    local named = account_characters()
    local function first_of_whole(name)
        if strfind(name, ' ', 1, true) then
            return false
        end
        local start = name .. ' '
        if me and strsub(me, 1, #start) == start then
            return true
        end
        for other in pairs(seen) do
            if strsub(other, 1, #start) == start then
                return true
            end
        end
        for _, other in ipairs(named) do
            if strsub(other, 1, #start) == start then
                return true
            end
        end
    end
    for _, name in ipairs(named) do
        local side = saved[format('%s|%s', realm, name)]
        if not seen[name] and name ~= me and (side == nil or side == faction) and not first_of_whole(name) then
            seen[name] = true
            tinsert(out, name)
        end
    end
    sort(out)
    return out
end

-- a name as typed into the mail's To box: without spaces at its ends or a realm after a dash
local function bare(name)
    if type(name) ~= 'string' then
        return
    end
    name = strmatch(tp.trim(name), '^([^%-]*)')
    return name ~= '' and name or nil
end

-- the name as one of your characters on this realm and faction (any letter case), nil for anyone else
function M.mine(name)
    local typed = bare(name)
    if typed then
        for _, own in ipairs(characters()) do
            if strlower(own) == strlower(typed) then
                return own
            end
        end
    end
end

-- A lot's way as bought; a line from before 0.11 knows no house: Resell where it sells at the house you buy at
function M.way_of(plan)
    if plan.as then
        return plan.as
    elseif plan.sell then
        return plan.sell == outcomes.home_house() and 'resell' or 'arbitrage'
    end
    return plan.kind
end

-- What goes, by price key: the units in the bags of the lots whose way is ticked, each {key, item_id, name, count, way,
-- plan} (the way and plan of the most of them), by name
function M.goes()
    local ticked, rows = which(), {}
    for key, s in pairs(held.all()) do
        local count, by_way, top = 0, {}, nil
        for _, lot in ipairs(s.lots) do
            local way = way_of(lot.plan)
            local n = lot.bags or 0
            if ticked[way] and n > 0 then
                count = count + n
                by_way[way] = (by_way[way] or 0) + n
                if not top or by_way[way] >= by_way[top.way] then
                    top = {way = way, plan = lot.plan}
                end
            end
        end
        if count > 0 then
            tinsert(rows, {key = key, item_id = s.entry.item_id, name = s.entry.name, count = count, way = top.way, plan = top.plan})
        end
    end
    sort(rows, function(a, b)
        if (a.name or '') ~= (b.name or '') then
            return (a.name or '') < (b.name or '')
        end
        return a.key < b.key
    end)
    return rows
end

-- The bag slots of each row, packed into mails of up to ATTACHMENTS: whole stacks, the biggest first, while they fit what
-- is left; then the smallest stack bigger than the rest, split (split: how many that stack holds). Fewer in the bags than
-- counted (moved since): what is there goes. A list of mails, each a list of {bag, slot, key, count, split, row}.
function M.pack(rows)
    local by_key = {}
    for slot in info.inventory() do
        local key, count = info.container_price_key(slot[1], slot[2])
        if key then
            local list = by_key[key]
            if not list then
                list = {}
                by_key[key] = list
            end
            tinsert(list, {bag = slot[1], slot = slot[2], count = count or 1})
        end
    end
    local all = {}
    for _, row in ipairs(rows) do
        local stacks, left, used = by_key[row.key], row.count, {}
        if stacks then
            sort(stacks, function(a, b) return a.count > b.count end)
            for _, s in ipairs(stacks) do
                if left <= 0 then break end
                if s.count <= left then
                    tinsert(all, {bag = s.bag, slot = s.slot, key = row.key, count = s.count, row = row})
                    used[s], left = true, left - s.count
                end
            end
            if left > 0 then
                local best
                for _, s in ipairs(stacks) do
                    if not used[s] and s.count > left and (not best or s.count < best.count) then
                        best = s
                    end
                end
                if best then
                    tinsert(all, {bag = best.bag, slot = best.slot, key = row.key, count = left, split = best.count, row = row})
                end
            end
        end
    end
    local mails = {}
    for i, att in ipairs(all) do
        local n = ceil(i / ATTACHMENTS)
        mails[n] = mails[n] or {}
        tinsert(mails[n], att)
    end
    return mails
end

-- A mail's subject: its first item and how many more ("Linen Cloth ×40 and 2 more"), as the receiver's inbox lists it
function M.subject(mail)
    local counts, order = {}, {}
    for _, att in ipairs(mail) do
        if not counts[att.key] then
            counts[att.key] = 0
            tinsert(order, att)
        end
        counts[att.key] = counts[att.key] + att.count
    end
    local first = order[1]
    if not first then
        return ''
    end
    local name = strsub(first.row.name or ('Item ' .. (first.row.item_id or '?')), 1, SUBJECT_NAME)
    local text = format('%s ×%d', name, counts[first.key])
    if #order > 1 then
        text = text .. format(' and %d more', #order - 1)
    end
    return text
end

-- The mails being sent: {to, mails, n, i (the mail whose turn it is), sent, postage, state, why, clicks (the game wants a
-- click for each), token (the timers' and splits' own), tried (this mail was handed to the game)}. States: 'fill',
-- 'splitting', 'sending', 'confirm' (the game's confirm is open), 'next' (a moment after one went), 'click' (filled, for
-- the player's click), 'asking' (the To box names someone not yours), and the ends 'done', 'stopped', 'failed'.
local job
local readers = {}
function M.on_change(f)
    tinsert(readers, f)
end
local function tell()
    for _, f in ipairs(readers) do
        f()
    end
end

function M.state()
    return job
end

local ENDS = {done = true, stopped = true, failed = true}
function M.running()
    return job ~= nil and not ENDS[job.state]
end

local function set_state(state, why)
    job.state, job.why = state, why
    tell()
end

-- a timer: the game's (C_Timer); without it (the tests' harness) a wait for an answer has no end, and the next mail is
-- filled at once
local function later(seconds, f, at_once)
    if C_Timer and C_Timer.After then
        C_Timer.After(seconds, f)
    elseif at_once then
        f()
    end
end

local function stop_with(why)
    if job and not ENDS[job.state] then
        if job.state == 'asking' then
            job.state = 'stopped'
            tp.hide_popup('MAIL_STRANGER')
        end
        set_state('stopped', why)
    end
end

local function form_shown()
    local form = _G.SendMailFrame
    return form ~= nil and form:IsShown() and true or false
end

local function form_items()
    local n = 0
    for k = 1, ATTACHMENTS do
        if HasSendMailItem(k) then
            n = n + 1
        end
    end
    return n
end

-- an empty slot of a bag that takes anything (a profession's bag takes its own goods only: its family, Code), not taken
local function free_slot(taken)
    local family = {}
    for slot in info.inventory() do
        local bag = slot[1]
        if family[bag] == nil then
            local _, kind = C_Container.GetContainerNumFreeSlots(bag)
            family[bag] = kind or 0
        end
        local id = bag .. ':' .. slot[2]
        if family[bag] == 0 and not taken[id] and info.container_price_key(bag, slot[2]) == nil then
            return bag, slot[2]
        end
    end
end

local function locked(bag, slot)
    local state = C_Container.GetContainerItemInfo(bag, slot)
    return type(state) == 'table' and state.isLocked and true or false
end

local function att_name(att)
    return format('%s ×%d', att.row.name or ('Item ' .. (att.row.item_id or '?')), att.count)
end

-- The lots of the mail on its way, worked out as it goes (the bags still hold them) and moved when the game says it went
-- (MAIL_SEND_SUCCESS); dropped when it did not (MAIL_FAILED) or another mail goes. to: one of your characters, else nil.
local pending, sending_own
local function apply_pending()
    if pending then
        for _, plan in ipairs(pending.plans) do
            held.apply_move(plan, pending.to)
        end
        pending = nil
    end
end

-- A mail handed to the game: what its form holds, by price key (the game's hook; the chain's own mails by their slots)
function M.sent(name)
    if sending_own then
        return
    end
    local counts = {}
    for k = 1, ATTACHMENTS do
        if HasSendMailItem(k) then
            local item_name, item_id, _, count = GetSendMailItem(k)
            if item_id then
                local key = info.price_key(item_id, item_name)
                counts[key] = (counts[key] or 0) + (count or 1)
            end
        end
    end
    local plans = {}
    for key, n in pairs(counts) do
        tinsert(plans, held.move_plan(key, n))
    end
    pending = {to = mine(name), plans = plans}
end

local function needs_click(remember)
    job.clicks = true
    if remember then
        tp.account_data.mail_click = true
    end
    set_state('click')
end

local function send_to(name)
    local mail = job.mails[job.i]
    job.price = GetSendMailPrice and GetSendMailPrice() or nil
    job.token, job.error, job.tried = job.token + 1, nil, true
    set_state('sending')
    local token = job.token
    -- (the chain's own mail by the slots it attached, gear by its ending, which the form's names may not carry; kept before
    -- the game is asked, as its answer may come at once)
    local counts = {}
    for _, att in ipairs(mail) do
        counts[att.key] = (counts[att.key] or 0) + att.count
    end
    -- (0.11.1) the lots of the ways ticked, as goes counted them: an older lot of another way stays (the 0.11.1 review)
    local ticked = which()
    local function ticked_lot(lot) return ticked[way_of(lot.plan)] end
    local plans = {}
    for key, n in pairs(counts) do
        tinsert(plans, held.move_plan(key, n, ticked_lot))
    end
    pending = {to = mine(name), plans = plans}
    sending_own = true
    SendMail(name, SendMailSubjectEditBox:GetText(), '')
    sending_own = false
    local this = job
    later(ANSWER_SECONDS, function()
        if job == this and job.state == 'sending' and job.token == token then
            if form_items() > 0 then
                needs_click(false)
            else
                stop_with(format('No answer from the game for mail %d: look in your inbox there before sending it again.', job.i))
            end
        end
    end)
end

-- the mail filled goes to the name in the To box: yours, or asked first (the owner's safety: only your own characters
-- without a question)
local function send()
    local typed = SendMailNameEditBox:GetText()
    local own = mine(typed)
    if own then
        job.to = own
        send_to(own)
    elseif bare(typed) then
        job.stranger = bare(typed)
        set_state('asking')
        tp.show_popup('MAIL_STRANGER', format('%d of %d', job.i, job.n), job.stranger)
    else
        stop_with('The mail\'s To box is empty: choose who it goes to, then click again.')
    end
end

local function fill()
    if not job or ENDS[job.state] then
        return
    end
    local mail = job.mails[job.i]
    if not mail then
        return set_state('done')
    end
    if not form_shown() then
        return stop_with('Open the mail\'s Send tab, then click again.')
    end
    job.tried = nil
    -- a stack holding more than goes: split into a free slot of its own first, then attached once the bags show it
    local taken, splitting = {}, false
    for _, att in ipairs(mail) do
        if att.split then
            local bag, slot = free_slot(taken)
            if not bag then
                return stop_with(format('Free a bag slot: %s is split from a stack of %d.', att_name(att), att.split))
            end
            taken[bag .. ':' .. slot] = true
            ClearCursor()
            C_Container.SplitContainerItem(att.bag, att.slot, att.count)
            C_Container.PickupContainerItem(bag, slot)
            att.bag, att.slot, att.split = bag, slot, nil
            splitting = true
        end
    end
    if splitting then
        job.token = job.token + 1
        local token, this = job.token, job
        set_state('splitting')
        later(SPLIT_SECONDS, function()
            if job == this and job.state == 'splitting' and job.token == token then
                stop_with('The game did not split the stack: click again.')
            end
        end)
        return
    end
    for _, att in ipairs(mail) do
        local key, count = info.container_price_key(att.bag, att.slot)
        if key ~= att.key or count ~= att.count or locked(att.bag, att.slot) then
            if job.state == 'splitting' then
                return -- (still moving: the next bag update, or the split's timer)
            end
            return stop_with('Your bags changed: click again.')
        end
    end
    if form_items() > 0 then
        return stop_with('The mail holds items already: send them or take them out, then click again.')
    end
    set_state('fill')
    for k, att in ipairs(mail) do
        ClearCursor()
        C_Container.PickupContainerItem(att.bag, att.slot)
        ClickSendMailItemButton(k)
        if CursorHasItem() then
            ClearCursor()
            return stop_with(format('The game did not take %s into the mail: click again.', att_name(att)))
        end
    end
    SendMailNameEditBox:SetText(job.to)
    SendMailSubjectEditBox:SetText(subject(mail))
    if job.clicks and not job.in_click then
        set_state('click')
    else
        send()
    end
end

-- The main button's click: the mails to `to` packed and the first filled and sent within the click; in a run that waits
-- for a click, the mail filled sent
function M.click(to)
    if job and job.state == 'click' then
        job.in_click = true
        send()
        if job then job.in_click = nil end
        return
    end
    if running() or not mine(to) then
        return
    end
    local mails = pack(goes())
    if #mails == 0 then
        return
    end
    job = {to = mine(to), mails = mails, n = #mails, i = 1, sent = 0, postage = 0, token = 0, state = 'fill',
        clicks = tp.account_data.mail_click and true or false, in_click = true}
    fill()
    if job then job.in_click = nil end
end

function M.stop()
    if job and job.state == 'click' and form_items() > 0 then
        stop_with(format('Stopped: mail %d\'s items are in the mail; send it or take them out.', job.i))
    else
        stop_with('Stopped.')
    end
end

-- the popup's answer: sent to the name typed (a click of its own), or not at all
local function stranger_answer(yes)
    if job and job.state == 'asking' then
        if yes then
            send_to(job.stranger)
        else
            job.state = 'stopped' -- (the popup is already closing)
            set_state('stopped', 'Not sent: the To box names someone who is not one of your characters.')
        end
    end
end

tp.popups.MAIL_STRANGER = {
    text = 'Send mail %s to %s?\nThat name is not one of your characters.',
    button1 = 'Send',
    button2 = CANCEL,
    OnAccept = function() stranger_answer(true) end,
    OnCancel = function() stranger_answer(false) end,
}

function tp.event.LOADED()
    -- every mail sent, from the game's form as well (a hook adds to the game's function: nothing of it is replaced)
    if type(_G.SendMail) == 'function' then
        hooksecurefunc('SendMail', function(name) sent(name) end)
    end
    tp.event_listener('MAIL_SEND_SUCCESS', function()
        apply_pending()
        if job and (job.state == 'sending' or job.state == 'confirm' or job.state == 'click' and job.tried) then
            job.sent, job.postage = job.sent + 1, job.postage + (job.price or 0)
            job.i = job.i + 1
            if job.i > job.n then
                set_state('done')
            else
                local this = job
                set_state('next')
                later(NEXT_SECONDS, function()
                    if job == this and job.state == 'next' then fill() end
                end, true)
            end
        end
    end)
    tp.event_listener('MAIL_FAILED', function()
        pending = nil
        if job and (job.state == 'sending' or job.state == 'confirm') then
            set_state('failed', format('The game refused mail %d of %d%s Its items are in the mail.', job.i, job.n,
                job.error and ': ' .. job.error .. '.' or '.'))
        end
    end)
    tp.event_listener('UI_ERROR_MESSAGE', function(_, text)
        if job and job.state == 'sending' and type(text) == 'string' and not (issecretvalue and issecretvalue(text)) then
            job.error = text
        end
    end)
    tp.event_listener('SECURE_TRANSFER_CONFIRM_SEND_MAIL', function()
        if job and job.state == 'sending' then
            set_state('confirm')
        end
    end)
    tp.event_listener('SECURE_TRANSFER_CANCEL', function()
        if job and job.state == 'confirm' then
            stop_with('The mail was not confirmed in the game\'s window.')
        end
    end)
    local function blocked(addon, action)
        if job and job.state == 'sending' and addon == 'TradePrince' and (type(action) ~= 'string' or strfind(action, 'SendMail', 1, true)) then
            needs_click(true)
        end
    end
    tp.event_listener('ADDON_ACTION_BLOCKED', blocked)
    tp.event_listener('ADDON_ACTION_FORBIDDEN', blocked)
    local function bags_moved()
        if job and job.state == 'splitting' then
            fill()
        end
    end
    tp.event_listener('BAG_UPDATE_DELAYED', bags_moved)
    tp.event_listener('ITEM_UNLOCKED', bags_moved)
    tp.event_listener('MAIL_SHOW', forget_account_characters) -- (asked again at each mailbox: account_characters)
    tp.event_listener('MAIL_CLOSED', function() stop_with('The mailbox closed.') end)
end
