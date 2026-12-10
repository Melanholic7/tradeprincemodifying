select(2, ...) 'tp.gui.mailbox'

local tp = require 'tp'
local gui = require 'tp.gui'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local simple_listing = require 'tp.gui.listing'
local ledger = require 'tp.core.ledger'
local results = require 'tp.core.results'
local held = require 'tp.core.held'
local tries = require 'tp.core.tries'
local mail_send = require 'tp.core.mail_send'

-- Trade Prince 0.6.2 (the owner, 2026-11-25: "an updated mailbox like TSM, more clearly showing the
-- incoming gold, etc. when opening the mailbox"). Beside the game's mailbox while it is open: the gold
-- waiting in it, and each auction mail in words (core/ledger.lua, mailbox: the ledger's own reading)
-- with what it made. It only reads: collecting stays the game's Open All, one click by the player
-- (roadmap decision 7). The game's mail window is not touched; this one is placed beside it.
--
-- 0.11 (decision 39): beside the game's Send tab, the Send view: your Deals purchases in the bags mailed to another of
-- your characters (core/mail_send.lua, the chain). The view follows the game's own tab (its Send form shown or not), so
-- the form the chain fills is the one the player sees.

WIDTH, HEIGHT = 440, 424
TITLE = 'Trade Prince — Mailbox'
WORDS = {sold = 'Sold', bought = 'Bought', pending = 'Pending', expired = 'Expired', cancelled = 'Cancelled'}
local ORDER = {'sold', 'pending', 'bought', 'expired', 'cancelled'}

-- the main window's look (gui.window, gui.title_bar): flat, its name in the title bar, the close cross
local frame = gui.window('TradePrinceMailFrame')
M.frame = frame
gui.set_size(frame, WIDTH, HEIGHT)
frame:SetToplevel(true)
frame:SetClampedToScreen(true)
frame:EnableMouse(true)
frame:Hide()

local title = gui.title_bar(frame, TITLE)
M.title = title
-- the two views, each over the whole window under the title bar: the inbox read, and the Send view
local inbox = CreateFrame('Frame', nil, frame)
inbox:SetAllPoints(frame)
M.inbox = inbox
local send = CreateFrame('Frame', nil, frame)
send:SetAllPoints(frame)
send:Hide()
M.send = send
-- under the title bar: the gold waiting, then the auction mail by kind, then the table
local HEAD_Y = -(gui.TITLE_BAR + gui.GROUP_GAP)
local COUNT_Y, TABLE_Y = HEAD_Y - 19, HEAD_Y - 37

local head = gui.label(inbox, gui.font_size.medium)
head:SetPoint('LEFT', frame, 'TOPLEFT', gui.EDGE, HEAD_Y)
head:SetPoint('RIGHT', frame, 'RIGHT', -gui.EDGE, 0)
head:SetJustifyH('LEFT')
M.head = head
local counts = gui.label(inbox, gui.font_size.small)
counts:SetPoint('LEFT', frame, 'TOPLEFT', gui.EDGE, COUNT_Y)
counts:SetPoint('RIGHT', frame, 'RIGHT', -gui.EDGE, 0)
counts:SetJustifyH('LEFT')
M.counts = counts

local panel = gui.panel(inbox)
panel:SetPoint('TOPLEFT', gui.EDGE, TABLE_Y)
panel:SetPoint('BOTTOMRIGHT', -gui.EDGE, 34)
COLUMNS = {
    {name = 'What', width = .14, align = 'LEFT', tip = 'Sold: a buyer paid, the gold is in this mail. Pending: sold, its gold comes at the time under Made. Bought: you won it, the item is here. Expired or Cancelled: your auction came back.'},
    {name = 'Item', width = .31, align = 'LEFT', tip = 'The item, in its quality\'s color.'},
    -- (2026-12-09, the owner: "we need to communicate better to the user how many "failed auctions" / "resales" each item
    -- has gone through": core/tries.lua)
    {name = 'Try', width = .07, align = 'RIGHT', tip = 'Which time this auction\'s units were up: 1st is their first posting. From the 3rd in orange: they came back twice before. A sale says the try it sold on. From your post log and your mail.'},
    -- (2026-11-26, the owner's /prince test: the game drew "Count" 29 wide in its 26, cut; it says Qty where the
    -- whole word does not fit, as the tables' quantity columns do, its whole name on mouse over: gui/listing.lua)
    {name = 'Count', narrow = 'Qty', width = .08, align = 'RIGHT', tip = 'How many.'},
    {name = 'Gold', width = .2, align = 'RIGHT', tip = 'What the mail brings: a sale\'s gold after the auction house cut, with its deposit back. A mail that brings the item says so.'},
    {name = 'Made', width = .2, align = 'RIGHT', tip = 'A sale: what it brought after the cut against what you paid on the Deals tab, as Results counts it. A purchase: what you paid. Expired or cancelled: the deposit it lost. Pending: when its gold comes.'},
}
local listing = simple_listing.new(panel)
listing:SetColInfo(COLUMNS)
M.listing = listing
local empty = gui.empty_label(panel)
empty:SetText('No auction mail. Your sales, purchases and auctions that come back arrive here.')
M.empty = empty

local foot = gui.label(inbox, gui.font_size.small)
foot:SetPoint('BOTTOMLEFT', gui.EDGE, 14)
foot:SetPoint('RIGHT', frame, 'RIGHT', -gui.EDGE, 0)
foot:SetJustifyH('LEFT')
foot:SetText(tp.color.gray('Collect with Open All. To mail your deals to another of your characters, open Send.'))
M.foot = foot

local function item_text(mail)
    local item = mail.id and info.item(mail.id)
    return item and tp.quality_text(item.name or mail.name or '?', item.quality) or mail.name or '?'
end

-- What each mail made is Results' count of it (core/results.lua, mail_made; 0.11.3, the owner, 2026-12-07: "They should
-- not implement these definitions in parallel"): a sale against the oldest Deals purchase of the item still unsold, at
-- what it cost, and an auction that came back its deposit lost, its posting's own. Until then a sale was set against the
-- newest Deals purchase at its cheapest price each, and an expiry's deposit was the one the Sell tab last showed.
-- made_of: mail_made's for the rows drawn (worked out for the one mail when not given).
local function line_of(mail, made_of)
    return (made_of or results.mail_made({mail}))[mail]
end

-- Which try a mail's auction was (core/tries.lua): one that ended by its Results line's time (line_of), a pending sale by
-- the oldest of its postings still out at its price; nil for a purchase, or where its posting is not in the post log
function M.try_of(mail, line)
    local kind = mail.kind
    if (kind == 'sold' or kind == 'expired' or kind == 'cancelled') and line then
        return tries.of_end(kind, mail.id, line.time)
    elseif kind == 'pending' and (mail.quantity or 0) > 0 then
        return tries.of_auction(mail.id, (mail.amount or 0) / mail.quantity)
    end
end
function M.try_text(mail, line)
    local n = try_of(mail, line)
    return n and tries.text(n, mail.kind == 'sold' or mail.kind == 'pending') or gui.MISSING
end

-- The count line's part for the auctions that came back of a kind: "8 expired: 4 first tries, 4 again" (the owner,
-- 2026-12-09: "most are just 1st time offenders"; 47% of what came back from 11-18 to 12-09 was a 1st try,
-- dist/repeat-offenders-2026-12-09); as before where no try is known
local function back_part(rows, kind, made_of, n)
    local first, again = 0, 0
    for _, mail in ipairs(rows) do
        if mail.kind == kind then
            local try = try_of(mail, made_of[mail])
            if try == 1 then
                first = first + 1
            elseif try then
                again = again + 1
            end
        end
    end
    local said = n .. ' ' .. strlower(WORDS[kind])
    if first + again == 0 then
        return said
    end
    local split = {}
    if first > 0 then tinsert(split, tp.color.gray(first .. (first == 1 and ' first try' or ' first tries'))) end
    if again > 0 then tinsert(split, again .. ' again') end
    return said .. ': ' .. table.concat(split, ', ')
end
M.back_part = back_part

local gray = function(text) return tp.color.gray(text) end
function M.row(mail, made_of)
    local gold, made
    local line = line_of(mail, made_of)
    if mail.kind == 'sold' then
        gold = money.to_string(mail.money, true)
        made = line and line.deals and money.signed(line.made) or gray('not from Deals')
    elseif mail.kind == 'pending' then
        gold = gray(money.to_string(mail.amount - (mail.cut or 0) + (mail.deposit or 0), true))
        made = type(mail.eta_hour) == 'number' and gray(format('at %d:%02d', mail.eta_hour, mail.eta_min or 0)) or gray('soon')
    elseif mail.kind == 'bought' then
        -- what was paid, in words and white (2026-11-26, the critique's issue 5: a red "-45s" read as a
        -- loss; a purchase is money spent on an item, not money lost)
        gold, made = gray('the item'), gray('paid ') .. money.to_string(mail.amount, true)
    else
        gold = gray('the item')
        -- (Results counts a cancelled auction's deposit lost too, core/results.lua: lost_deposits; since 0.11.3 said here)
        made = line and line.deposit and money.signed(-line.deposit) or gui.MISSING
    end
    return {cols = {{value = WORDS[mail.kind]}, {value = item_text(mail)}, {value = try_text(mail, line)}, {value = mail.quantity}, {value = gold},
        {value = made}}, mail = mail}
end

-- Trade Prince (2026-11-26, the delight pass): what the mails in the box made for the Deals tab's purchases together, as
-- Results counts them (mail_made): their sales' profit, less the deposits lost on those that came back (since 0.11.3, as
-- Made on the Results tab is after them); nil when none of the box's mails was of a Deals purchase. made_of: as row's.
function M.flips_made(rows, made_of)
    made_of = made_of or results.mail_made(rows)
    local sum
    for _, mail in ipairs(rows) do
        local line = made_of[mail]
        if line and line.deals then
            sum = (sum or 0) + line.made
        end
    end
    return sum
end

-- the box the rows show: the ledger keeps one table while its readings find the box the same
-- (core/ledger.lua, mailbox), so they are drawn again only when it changed, or the panel opens
local drawn
function M.update()
    local box = ledger.mailbox()
    if not frame:IsShown() or box == drawn then
        return
    end
    drawn = box
    local label = tp.color.label.enabled
    -- the gold, then the payoff when flips sold: "Flips made +8g 20s", in green as money made (red if they
    -- lost), in place of how many mails hold it, so the line fits the panel (the kinds are under it)
    local made_of = results.mail_made(box.rows)
    local made = flips_made(box.rows, made_of)
    head:SetText(label('Gold to collect  ') .. money.to_string(box.gold, true)
        .. (made and label(' · Flips made  ') .. money.signed(made) or tp.color.gray('  in ' .. tp.count_text(box.mails, 'mail'))))
    local parts = {}
    for _, kind in ipairs(ORDER) do
        if box.count[kind] > 0 then
            tinsert(parts, (kind == 'expired' or kind == 'cancelled') and back_part(box.rows, kind, made_of, box.count[kind])
                or box.count[kind] .. ' ' .. strlower(WORDS[kind]))
        end
    end
    counts:SetText(label('Auction mail  ') .. (#parts > 0 and table.concat(parts, ' · ') or tp.color.gray('none')))
    local rows = {}
    for _, mail in ipairs(box.rows) do
        tinsert(rows, row(mail, made_of))
    end
    listing:SetData(rows)
    if #rows > 0 then empty:Hide() else empty:Show() end
end

-- The Send view (0.11, decision 39): To and What; what goes, mail by mail; the one button, its words what its click
-- does; the chain's state in words.
TO_WIDTH, WHAT_WIDTH = 130, 170
local SEND_ROW_Y = -(gui.TITLE_BAR + gui.GAP)
local send_row = CreateFrame('Frame', nil, send)
send_row:SetPoint('TOPLEFT', send, 'TOPLEFT', gui.EDGE, SEND_ROW_Y)
send_row:SetPoint('TOPRIGHT', send, 'TOPRIGHT', -gui.EDGE, SEND_ROW_Y)
send_row:SetHeight(gui.CONTROL_HEIGHT)

-- who it goes to: the one chosen while it is still one of yours here, else the first
local function chosen_to(list)
    list = list or mail_send.characters()
    local kept = type(tp.character_data) == 'table' and tp.character_data.mail_to
    for _, name in ipairs(list) do
        if name == kept then
            return name
        end
    end
    return list[1]
end
M.chosen_to = chosen_to

local to_label = gui.row_label(send_row, 'To')
to_label:SetPoint('LEFT', send_row, 'LEFT', 0, 0)
local to_button = gui.choice_dropdown(send_row, TO_WIDTH, TO_WIDTH, function()
    local list = {}
    for _, name in ipairs(mail_send.characters()) do
        tinsert(list, {name, name})
    end
    return list
end, function() return chosen_to() end, function(name)
    tp.character_data.mail_to = name
    draw_send()
end)
to_button:SetPoint('LEFT', to_label, 'RIGHT', gui.LABEL_GAP, 0)
gui.hint(to_button, 'To', 'Your other characters on this realm and faction, each listed once it has logged in with Trade Prince. The mails go to the one chosen.')
M.to_button = to_button

WHAT_TIPS = {
    arbitrage = 'Bought at one auction house to sell at the other: what a bank alt there posts.',
    resell = 'Bought to sell again at the house it was bought at.',
    vendor = 'Bought to sell to a vendor.',
    disenchant = 'Bought to disenchant.',
}
local what_label = gui.row_label(send_row, 'What')
what_label:SetPoint('LEFT', to_button, 'RIGHT', gui.GROUP_GAP, 0)
local what_button = gui.dropdown_button(send_row, WHAT_WIDTH)
what_button:SetPoint('LEFT', what_label, 'RIGHT', gui.LABEL_GAP, 0)
local what_menu = gui.drop_menu(what_button, WHAT_WIDTH, function()
    local ticked, items = mail_send.which(), {}
    for _, way in ipairs(mail_send.WAYS) do
        tinsert(items, {text = held.AS_WORDS[way], checked = ticked[way] and true or false, tip = WHAT_TIPS[way], on_click = function()
            ticked[way] = not ticked[way]
            draw_send()
        end})
    end
    return items
end)
what_button:SetScript('OnClick', function() what_menu.toggle() end)
gui.hint(what_button, 'What', 'Which of your Deals tab purchases in the bags go, by how they were bought. What is in the bank stays.')
M.what_button = what_button

local send_head = gui.label(send, gui.font_size.medium)
send_head:SetPoint('LEFT', send, 'TOPLEFT', gui.EDGE, SEND_ROW_Y - gui.CONTROL_HEIGHT - gui.GROUP_GAP)
send_head:SetPoint('RIGHT', send, 'TOPRIGHT', -gui.EDGE, SEND_ROW_Y - gui.CONTROL_HEIGHT - gui.GROUP_GAP)
send_head:SetJustifyH('LEFT')
M.send_head = send_head

local send_panel = gui.panel(send)
send_panel:SetPoint('TOPLEFT', gui.EDGE, SEND_ROW_Y - gui.CONTROL_HEIGHT - 2 * gui.GROUP_GAP - 10)
send_panel:SetPoint('BOTTOMRIGHT', -gui.EDGE, 2 * gui.CONTROL_HEIGHT + 3 * gui.GAP)
SEND_COLUMNS = {
    {name = 'Mail', width = .12, align = 'LEFT', tip = 'The mail it goes in, 12 items to a mail; Sent once the game said it went.'},
    {name = 'Item', width = .36, align = 'LEFT', tip = 'The item, in its quality\'s color.'},
    {name = 'Count', narrow = 'Qty', width = .1, align = 'RIGHT', tip = 'How many go: your Deals purchases of it in the bags, split from a bigger stack where needed.'},
    {name = 'Bought as', width = .2, align = 'LEFT', tip = 'How the Deals tab bought it: Resell, Arbitrage, Vendor or Disenchant.'},
    {name = 'Sell at', width = .22, align = 'LEFT', tip = 'Where it is to be sold, as it was bought: the plan goes with the item to the one it is mailed to.'},
}
local send_listing = simple_listing.new(send_panel)
send_listing:SetColInfo(SEND_COLUMNS)
M.send_listing = send_listing
local send_empty = gui.empty_label(send_panel)
M.send_empty = send_empty

local send_state = gui.label(send, gui.ROW_FONT)
send_state:SetPoint('BOTTOMLEFT', send, 'BOTTOMLEFT', gui.EDGE, gui.CONTROL_HEIGHT + 2 * gui.GAP)
send_state:SetPoint('BOTTOMRIGHT', send, 'BOTTOMRIGHT', -gui.EDGE, gui.CONTROL_HEIGHT + 2 * gui.GAP)
send_state:SetJustifyH('LEFT')
M.send_state = send_state

local send_button = gui.button(send)
send_button:SetHeight(gui.CONTROL_HEIGHT)
gui.set_primary(send_button)
send_button:SetPoint('BOTTOMLEFT', send, 'BOTTOMLEFT', gui.EDGE, gui.GAP + 2)
gui.hint(send_button, 'Send', 'Fills the game\'s Send form with each mail in the list, 12 items at most, and sends it, one after another. Where the game wants a click for each mail, it says so and waits for it.')
M.send_button = send_button
local stop_link = gui.link(send)
stop_link:SetText('Stop')
stop_link:fit()
stop_link:SetHeight(gui.CONTROL_HEIGHT)
stop_link:SetPoint('LEFT', send_button, 'RIGHT', gui.GROUP_GAP, 0)
stop_link:SetScript('OnClick', function() mail_send.stop() end)
stop_link:Hide()
gui.hint(stop_link, 'Stop', 'Stops after the mail on its way: no more are filled or sent.')
M.stop_link = stop_link

-- What the view lists: the run's mails while one runs, else what goes now, packed into mails
local function shown_mails()
    local job = mail_send.state()
    if job and mail_send.running() then
        return job.mails, job
    end
    return mail_send.pack(mail_send.goes()), job
end

-- The button's words, what they were drawn for (its click compares: a button's label and its click from the same moment),
-- and whether it can be clicked
function M.send_button_state(mails, job, to)
    if job and job.state == 'click' then
        return format('Send mail %d of %d', job.i, job.n), 'click:' .. job.i, true
    elseif job and mail_send.running() then
        return format('Sending %d of %d...', job.i, job.n), 'busy', false
    end
    return 'Send ' .. tp.count_text(#mails, 'mail'), format('start:%d:%s', #mails, to or ''), #mails > 0 and to ~= nil
end

local function state_text(job, note)
    if note then
        return tp.color.orange(note)
    elseif not job then
        return ''
    end
    local s = job.state
    if s == 'fill' or s == 'next' then
        return format('Filling mail %d of %d...', job.i, job.n)
    elseif s == 'splitting' then
        return format('Splitting a stack for mail %d of %d...', job.i, job.n)
    elseif s == 'sending' then
        return format('Sending mail %d of %d to %s...', job.i, job.n, job.to)
    elseif s == 'confirm' then
        return tp.color.orange(format('Confirm mail %d in the game\'s window.', job.i))
    elseif s == 'click' then
        return tp.color.orange(format('Mail %d of %d is filled. The game wants a click for each mail.', job.i, job.n))
    elseif s == 'asking' then
        return tp.color.orange('The To box names someone who is not one of your characters: answer the question.')
    elseif s == 'done' then
        return tp.color.green(format('Sent %s to %s', tp.count_text(job.sent, 'mail'), job.to))
            .. (job.postage > 0 and tp.color.gray(' · postage ') .. money.to_string(job.postage, true) or '')
    end
    -- stopped or failed: why, and what was sent before
    local before = job.sent > 0 and tp.color.gray(format(' (%s sent)', tp.count_text(job.sent, 'mail'))) or ''
    return (s == 'failed' and tp.color.red(job.why or '') or tp.color.orange(job.why or '')) .. before
end

local send_note -- (a word on the last click that did nothing: the list changed under it)
function M.draw_send()
    if not (frame:IsShown() and send:IsShown()) then
        return
    end
    local chars = mail_send.characters()
    local to = chosen_to(chars)
    to_button:SetText(to or 'None yet')
    local ticked, chosen = mail_send.which(), {}
    for _, way in ipairs(mail_send.WAYS) do
        if ticked[way] then tinsert(chosen, held.AS_WORDS[way]) end
    end
    what_button:SetText(#chosen > 0 and table.concat(chosen, ', ') or 'None')
    local mails, job = shown_mails()
    local running = job and mail_send.running()
    local rows, items = {}, 0
    for i, mail in ipairs(mails) do
        local by_key, order = {}, {}
        for _, att in ipairs(mail) do
            local r = by_key[att.key]
            if not r then
                r = {count = 0, row = att.row}
                by_key[att.key] = r
                tinsert(order, r)
            end
            r.count = r.count + att.count
            items = items + att.count
        end
        local mark = tostring(i)
        if running and i < job.i then
            mark = tp.color.green('Sent')
        elseif running and i == job.i then
            mark = tp.color.accent.text('Now')
        end
        for _, r in ipairs(order) do
            local item = info.item(r.row.item_id)
            local name = item and tp.quality_text(item.name or r.row.name or '?', item.quality) or r.row.name or '?'
            tinsert(rows, {cols = {{value = mark}, {value = name}, {value = r.count}, {value = held.AS_WORDS[r.row.way] or gui.MISSING},
                {value = held.sell_words(r.row.plan)}}})
        end
    end
    send_listing:SetData(rows)
    local label = tp.color.label.enabled
    if not to then
        send_head:SetText(tp.color.gray('Your other characters on this realm and faction show under To once each has logged in with Trade Prince.'))
    elseif #mails > 0 then
        send_head:SetText(label('From Deals in your bags  ') .. tp.count_text(items, 'item') .. label('  in ') .. tp.count_text(#mails, 'mail'))
    else
        send_head:SetText(label('From Deals in your bags  ') .. tp.color.gray('nothing for what is ticked under What'))
    end
    send_empty:SetText(#chosen == 0 and 'Tick under What which of your Deals purchases go.'
        or 'No Deals purchases of that kind in your bags. Those you buy on the Deals tab show here, to mail to another character.')
    if #rows > 0 then send_empty:Hide() else send_empty:Show() end
    local words, said, usable = send_button_state(mails, job, to)
    send_button:SetText(words)
    send_button.said = said
    if usable then send_button:Enable() else send_button:Disable() end
    stop_link:SetShown(running and true or false)
    send_state:SetText(state_text(job, send_note))
    send_note = nil
end

send_button:SetScript('OnClick', function(self)
    local mails, job = shown_mails()
    local to = chosen_to()
    local _, said = send_button_state(mails, job, to)
    if said ~= self.said then
        send_note = 'It changed since it was drawn: check the list, then click again.'
        draw_send()
        return
    end
    mail_send.click(to)
    draw_send()
end)

-- the view that follows the game's own tab: the Send view while its Send form shows
function M.show_view()
    local form = _G.SendMailFrame
    if form and form:IsShown() then
        inbox:Hide()
        send:Show()
        draw_send()
    else
        send:Hide()
        inbox:Show()
    end
end

-- beside the game's mailbox, which is the game's own (Code: Blizzard_MailFrame's MailFrame), and closed
-- with it. Seen 2026-11-25: the panel stayed open after the mailbox closed; MAIL_CLOSED did not come, as
-- Forever opens and closes the mailbox through its interaction manager (Code: MailFrame.lua,
-- RegisterPlayerInteraction; the window always goes by HideUIPanel(MailFrame)). So its OnHide, hooked
-- once (HookScript adds to it; nothing of the game's is replaced).
local hooked, form_hooked
function M.open()
    frame:ClearAllPoints()
    local mail = _G.MailFrame
    if mail then
        frame:SetPoint('TOPLEFT', mail, 'TOPRIGHT', gui.GAP, 0)
        if not hooked and mail.HookScript then
            hooked = true
            mail:HookScript('OnHide', function() frame:Hide() end)
        end
    else
        frame:SetPoint('LEFT', UIParent, 'LEFT', 400, 0)
    end
    local form = _G.SendMailFrame
    if form and not form_hooked and form.HookScript then
        form_hooked = true
        form:HookScript('OnShow', function() show_view() end)
        form:HookScript('OnHide', function() show_view() end)
    end
    frame:Show()
    show_view()
    -- the box read now, and drawn whether or not it changed since the panel was last open
    drawn = nil
    ledger.read_mailbox()
    update()
end

-- Whether the panel shows beside the game's mailbox (Settings > Selling, Mailbox panel; on by default). Off, the mailbox is
-- still read as it opens, for Results, the lots and the ledger (core/ledger.lua), and the game's own form still moves the
-- lots of a mail sent (core/mail_send.lua); only the panel and its Send view are gone (0.12.1; a player on CurseForge,
-- 2026-12-06: "the ability to turn off the mailbox box/features if using other addon for that would be nice").
function M.panel_on()
    return tp.account_data.mailbox_panel ~= false
end
function M.set_panel(on)
    tp.account_data.mailbox_panel = on and true or false
    if not on then
        frame:Hide()
    end
end
local function mail_shown()
    if panel_on() then
        open()
    else
        ledger.read_mailbox()
    end
end

function tp.event.LOADED()
    tp.event_listener('MAIL_SHOW', mail_shown)
    tp.event_listener('MAIL_CLOSED', function() frame:Hide() end)
    ledger.on_mailbox(update)
    mail_send.on_change(function() draw_send() end)
    tp.event_listener('BAG_UPDATE_DELAYED', function() draw_send() end)
end
