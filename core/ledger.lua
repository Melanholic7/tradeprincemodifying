select(2, ...) 'tp.core.ledger'

local tp = require 'tp'
local info = require 'tp.util.info'
local results = require 'tp.core.results'

-- Trade Prince (2026-11-25): your own auction ledger, read from the mailbox: what you sold and bought at
-- the auction house, and what came back expired or cancelled. It replaces TSM's accounting, which the
-- Results tab and your sell-through (core/own_sales.lua) read until then (the owner: "remove
-- dependencies now"). Kept in the saved data per realm and faction
-- (faction_data.ledger) as lines (core/results.lua, ledger_line); a line goes after KEEP_DAYS.
-- TSM's own history of the realm was taken into it once, at a login with TSM's saved data there, from
-- 2026-11-25 until 0.10.0 (the roadmap's 0.7, item 7: it had run); the lines it wrote read as any other.
--
-- Read whenever the mailbox changes (MAIL_INBOX_UPDATE): an auction house mail says what happened in its
-- invoice (sold, bought) or its subject (expired, cancelled). A mail is seen again each time the box
-- changes while it is there, so a line the same in all but its time, within SAME_SECONDS, is that mail
-- again; but where the box holds several such mails at once (three Talismans bought in a row, two
-- auctions of one item run out together: Seen 2026-11-25), each is one line. The game gives a mail no
-- ID: one taken and another the same come within three minutes still count once.
--
-- A mail's time is worked out from the days it has left: auction house mail lasts MAIL_DAYS (Seen
-- 2026-11-25: a new one had 29.99 days left). While a mail's days left read the same, it keeps the time first worked
-- out for it, kept with the character (mail_sign): Unknown whether Forever counts days left down while the box stays open (E17;
-- settled by `/run print(select(7, GetInboxHeaderInfo(1)))` twice a minute apart at an open mailbox), but the owner's
-- saved ledger reads as if it does not (2026-12-09: 61 sale lines, and expiries and purchases with them, each the same
-- in all but its time as another 340, 438 or 472 seconds before it: a box read again that long after, every mail's
-- time worked out later by as much, past SAME_SECONDS, so each made a second line). mend_twins takes those out once.
-- The mail API (Code: Forever's Blizzard_MailFrame,
-- MailFrame.lua; Seen 2026-11-25 in /prince test's mailbox step):
--   GetInboxInvoiceInfo(i)  invoiceType ('seller', 'buyer', 'seller_temp_invoice'), itemName,
--                           playerName (never kept), bid (the sale's or purchase's amount, for all
--                           count units), buyout, deposit, consignment (the cut), moneyDelay,
--                           etaHour, etaMin, count, commerceAuction. No item ID: the item by its name.
--                           (Until 0.6.1 it was read in the mainline order, …, etherealString, count,
--                           commodityItemID: the count was taken for the item, the 10th, etaMin,
--                           for the count, and buyout for the amount; a commodity's buyout is not
--                           its amount, a Gold Bar sale of 3 for 37s 98c gave buyout 3.)
--   GetInboxHeaderInfo(i)   packageIcon, stationeryIcon, sender (the 3rd), subject, money (the 5th),
--                           CODAmount, daysLeft (the 7th), itemCount (the 8th; not read)
--   GetInboxItem(i, slot)   name, itemID, texture, count
-- Seen 2026-11-25: a sale's mail brings its deposit back with the money (5 of 5); an expired
-- auction's mail brings no money, so the deposit is lost (0 of 7, E4).
-- Since the evening of 2026-11-25 a line also keeps, where the mail gives them, a sale's deposit and
-- cut, the house it came from, and the money an expired or cancelled auction's mail brings
-- (core/results.lua, ledger_line). From the sales the cut each house takes is learned (cut), which
-- core/outcomes.lua counts with once CUT_SALES of them show it.

KEEP_DAYS = 90
MAIL_DAYS = 30
SAME_SECONDS = 180

-- "kind;id;quantity;price" -> the times of the lines kept, built from the saved lines once a session; and beside each time
-- whose mailbox it came from (false on a line from before 0.11.1, which any of your characters may have read)
local index, index_who
local empty = {}

local function lines()
    local data = tp.faction_data
    data.ledger = data.ledger or {}
    return data.ledger
end

local function key_of(kind, id, quantity, price)
    return kind .. ';' .. id .. ';' .. quantity .. ';' .. (price or '')
end

-- the index, and the lines over KEEP_DAYS old let go
local function build()
    index, index_who = {}, {}
    local keep, kept = time() - KEEP_DAYS * 86400, {}
    for _, line in ipairs(lines()) do
        local e = results.parse_ledger_line(line)
        if e and e.time >= keep then
            tinsert(kept, line)
            local k = key_of(e.kind, e.id, e.quantity, e.price)
            index[k], index_who[k] = index[k] or {}, index_who[k] or {}
            tinsert(index[k], e.time)
            tinsert(index_who[k], e.who or false)
        end
    end
    tp.faction_data.ledger = kept
end

-- how many of the times are within SAME_SECONDS of t (of them, given whos and who: those read from who's mailbox, or from
-- a mailbox not known)
local function near(times, t, whos, who)
    local n = 0
    for i, other in ipairs(times or empty) do
        if math.abs(other - t) <= SAME_SECONDS and not (whos and who and whos[i] and whos[i] ~= who) then
            n = n + 1
        end
    end
    return n
end

-- One ended auction: kind 'sold', 'bought', 'expired' or 'cancelled', its time, the item, how many,
-- and the price per unit (sold: after the cut). extra: what else the mail gave ({deposit, cut, house,
-- money}; core/results.lua, ledger_line). Not kept when it is a mail seen before: when `alike` (1 if
-- not given) lines the same within SAME_SECONDS are there already among those kept. true when kept.
function M.record(kind, t, id, quantity, price, extra, alike)
    if not index then
        build()
    end
    -- (0.11.1: whose mailbox, so the same sale's mail in two of your characters' boxes is two lines, not one seen before)
    local who = tp.player_name()
    if who then
        extra = extra or {}
        extra.who = extra.who or who
        who = extra.who
    end
    local k = key_of(kind, id, quantity, price)
    if near(index[k], t, index_who[k], who) >= (alike or 1) then
        return false
    end
    index[k], index_who[k] = index[k] or {}, index_who[k] or {}
    tinsert(index[k], t)
    tinsert(index_who[k], who or false)
    tinsert(lines(), results.ledger_line(kind, t, id, quantity, price, extra))
    return true
end

-- Which house a mail came from, in a word: 'A' or 'H' for a faction's, 'N' for Blackwater (the
-- neutral one), nil when the mail does not say which. By its sender: on Classic "Alliance Auction
-- House", "Horde Auction House" and "Blackwater Auction House" (Outside); on Forever the faction's
-- names "Alliance" (Seen 2026-11-25, every auction mail of the run), Blackwater's is Unknown until seen (E2). The game's own word for the player's faction
-- (UnitFactionGroup's second return, in the client's language) counts as well as the English one.
-- Blackwater only when the sender names it: a sender naming no house (were Forever's faction houses to
-- sign "Auction House" alone) is no house at all, so it never teaches Blackwater the faction's cut.
-- Trade Prince (2026-11-30): both factions' names in the client's language count too, the game's
-- FACTION_ALLIANCE and FACTION_HORDE (Code: Forever's SharedConstants.lua names the factions by them). Some
-- languages change a name's ending in a sender (Russian "Орда", the Horde, is "Орды" in "of the Horde"),
-- and the house was never learned there, nor its cut; so a name in another language than English, of
-- STEM_LETTERS letters or more, is found by all but its last letter (Outside: Goldwright 0.7.12 matches
-- the sender so, AuctionMail.lua; the senders' words in other languages are Unknown on Forever). English is
-- as it was, the whole words; Blackwater still by its English word alone (its sender's words are Unknown,
-- E2).
NEUTRAL_WORD = 'Blackwater'
STEM_LETTERS = 4
-- a name less its last letter (in UTF-8 a lead byte and the bytes that continue it) when it has
-- STEM_LETTERS or more, else the whole name; worked out once a name
local stems = {}
local function stem(name)
    local known = stems[name]
    if not known then
        local _, letters = gsub(name, '[^\128-\191]', '')
        known = letters >= STEM_LETTERS and strmatch(name, '^(.-)[^\128-\191][\128-\191]*$') or name
        stems[name] = known
    end
    return known
end
-- whether the sender holds a faction's name in the client's language (the English one is matched whole)
local function names_in_language(sender, english, name)
    return type(name) == 'string' and name ~= '' and name ~= english and strfind(sender, stem(name), 1, true) ~= nil
end
local function names_faction(sender, english, name, own)
    return strfind(sender, english, 1, true) ~= nil or names_in_language(sender, english, name)
        or names_in_language(sender, english, own)
end
function M.house_word(sender)
    if type(sender) ~= 'string' or sender == '' then
        return
    end
    -- the game's own word for the player's faction (UnitFactionGroup's second return) as well
    local faction, own = UnitFactionGroup('player')
    if names_faction(sender, 'Alliance', FACTION_ALLIANCE, faction == 'Alliance' and own) then
        return 'A'
    end
    if names_faction(sender, 'Horde', FACTION_HORDE, faction == 'Horde' and own) then
        return 'H'
    end
    if strfind(sender, NEUTRAL_WORD, 1, true) then
        return 'N'
    end
end

-- The cut a house takes as this realm and faction's ledger shows it: house 'faction' or 'neutral';
-- the share once results.CUT_SALES sales there keep it, else nil; and how many do. Worked out again
-- only when the ledger has changed: what posting brings asks for it for every item judged.
local cuts, cuts_lines, cuts_count
function M.cut(house)
    local lines = tp.faction_data and tp.faction_data.ledger
    local count = type(lines) == 'table' and #lines or 0
    if not cuts or lines ~= cuts_lines or count ~= cuts_count then
        cuts, cuts_lines, cuts_count = results.ledger_cuts(lines), lines, count
    end
    return cuts[house].share, cuts[house].sales
end

-- /prince ledger: what the mailbox has given the ledger, the cut each house took, and whether
-- deposits come back (E1 on a sale, where the invoice adds the deposit, Code: bid + deposit -
-- consignment in MailFrame.lua; E4 on an expiry, where it is lost, Seen 2026-11-25)
function M.report()
    local outcomes = require 'tp.core.outcomes'
    local summary = results.ledger_summary(tp.faction_data and tp.faction_data.ledger)
    local count, deposit, expired = summary.count, summary.deposit, summary.money
    -- (outcomes.cut_text: what your sales there show once enough do, else the constant counted until then)
    local function cut_text(house)
        local share, sales = cut(house)
        if share then
            return format('%s (%s)', outcomes.cut_text(house), tp.count_text(sales, 'sale'))
        end
        return format('%s counted until %s there show it (%d so far)', outcomes.cut_text(house), tp.count_text(results.CUT_SALES, 'sale'), sales)
    end
    return {
        format('Ledger: %d sold, %d bought, %d expired, %d cancelled in the last %d days, read from your mailbox.', count.sold, count.bought, count.expired, count.cancelled, KEEP_DAYS),
        'Cut taken: your faction\'s house ' .. cut_text('faction') .. '; Blackwater ' .. cut_text('neutral') .. '.',
        format('Deposit back: with %d of %s; money with %d of %s.', deposit[1], tp.count_text(deposit[2], 'sale'), expired[1], tp.count_text(expired[2], 'expired auction')),
    }
end

-- A pattern for one of the game's auction mail subjects ("Auction expired: %s"), its item's name caught
local function subject_pattern(text)
    if type(text) ~= 'string' or text == '' then
        return
    end
    local escaped = gsub(text, '[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0')
    return '^' .. (gsub(escaped, '%%%%s', '(.+)')) .. '$'
end

-- the patterns of the game's expired and cancelled subjects, made once (again only were the subjects
-- to change, as the tests' own do)
local subjects = {}
local function mail_patterns()
    if subjects.expired ~= AUCTION_EXPIRED_MAIL_SUBJECT or subjects.cancelled ~= AUCTION_REMOVED_MAIL_SUBJECT then
        subjects.expired, subjects.cancelled = AUCTION_EXPIRED_MAIL_SUBJECT, AUCTION_REMOVED_MAIL_SUBJECT
        subjects.expired_pattern, subjects.cancelled_pattern = subject_pattern(subjects.expired), subject_pattern(subjects.cancelled)
    end
    return subjects.expired_pattern, subjects.cancelled_pattern
end

local INVOICE_KINDS = {seller = 'sold', buyer = 'bought', seller_temp_invoice = 'pending'}

-- Gear's ending, as its price key has it ("of the wolf"), from the name a mail gives (0.10: the line keeps it, so your
-- trades of one ending are told from another's, core/own_sales.lua); nil for an item without one. base: the item's own
-- name where split_ending found it. Forever's mail names carry the ending (Seen 2026-12-05: the owner's lines of gear
-- with an ending sold, bought and run out, 2026-12-04/05, each ending in it).
local function ending_of(id, name, base)
    local ending = strmatch(info.price_key(id, name, base), '^%d+:(.+)$')
    return ending ~= '0' and ending or nil
end

-- One mail of the box, read as an auction mail from its header's sender, subject, money and days left:
-- {kind ('sold', 'bought', 'pending': a sale whose gold comes later, 'expired' or 'cancelled'), time,
-- id, name, quantity, amount (the invoice's bid, for all of them), cut, deposit, money (what the mail
-- brings), house, eta_hour and eta_min (a pending sale's gold, by the game's clock)}; nil for any other
-- mail
local function auction_mail(i, now, sender, subject, money, days_left, expired, cancelled)
    local mail
    local kind, name, _, bid, _, deposit, consignment, _, eta_hour, eta_min, count = GetInboxInvoiceInfo(i)
    if INVOICE_KINDS[kind] then
        -- a purchase brings the item, which names it exactly; a sale's mail only its name
        local attached = kind == 'buyer' and select(2, GetInboxItem(i, 1))
        mail = {kind = INVOICE_KINDS[kind], name = name}
        local base
        if type(attached) == 'number' and attached > 0 then
            mail.id = attached
        else
            mail.id, base = info.split_ending(name)
        end
        mail.ending = mail.id and ending_of(mail.id, name, base)
        mail.quantity = type(count) == 'number' and count > 0 and count or 1
        mail.amount = type(bid) == 'number' and bid or 0
        mail.cut, mail.deposit = type(consignment) == 'number' and consignment or nil, type(deposit) == 'number' and deposit or nil
        mail.eta_hour, mail.eta_min = eta_hour, eta_min
    else
        local gone = type(subject) == 'string' and (expired and strmatch(subject, expired) and 'expired' or cancelled and strmatch(subject, cancelled) and 'cancelled')
        if not gone then
            return
        end
        local item_name, id, _, quantity = GetInboxItem(i, 1)
        if type(id) ~= 'number' then
            return
        end
        mail = {kind = gone, id = id, name = item_name, quantity = type(quantity) == 'number' and quantity > 0 and quantity or 1}
        mail.ending = ending_of(id, item_name)
    end
    mail.time = type(days_left) == 'number' and now - floor((MAIL_DAYS - days_left) * 86400) or now
    mail.money, mail.house = money, house_word(sender)
    return mail
end

-- Two readings of the box the same for all that shows or counts it (a mail's time, worked out from the
-- days it has left, can differ by a second from one reading to the next)
local MAIL_FIELDS = {'kind', 'id', 'name', 'quantity', 'amount', 'cut', 'deposit', 'money', 'house', 'eta_hour', 'eta_min'}
local function same_list(a, b, fields)
    if #a ~= #b then
        return false
    end
    for i = 1, #a do
        for _, field in ipairs(fields) do
            if a[i][field] ~= b[i][field] then
                return false
            end
        end
    end
    return true
end
local function same_box(a, b)
    return a ~= nil and a.gold == b.gold and a.mails == b.mails and same_list(a.rows, b.rows, MAIL_FIELDS)
end

local function new_box()
    return {gold = 0, mails = 0, rows = {}, count = {sold = 0, bought = 0, pending = 0, expired = 0, cancelled = 0}}
end

-- A mail as one string: what the game gives of it (its subject, its invoice's numbers, its money, who sent it) and its
-- days left, exactly; never what is looked up from it (an item's ID by its name, a name from the item cache), which can
-- come later than the mail. The time worked out for each such mail at the last reading of the box is kept with the
-- character (character_data.mail_times; the mails gone from the box let go with it), and a mail whose days left read the
-- same keeps it at the next reading: after a /reload or a login too, as the game may keep the box it last sent while the
-- addon starts again, and the mailbox panel reads the box the moment it opens (MAIL_SHOW), before the game's new list
-- comes (Code: Forever's MailFrame.lua asks for one as the mailbox opens, RefreshInbox, CheckInbox; and when more mail
-- waits than the box holds). The header's comment, E17.
local SIGN_FIELDS = {'kind', 'quantity', 'amount', 'cut', 'deposit', 'money', 'house', 'eta_hour', 'eta_min'}
local sign_parts = {}
local function mail_sign(mail, subject, days_left)
    for i, field in ipairs(SIGN_FIELDS) do
        sign_parts[i] = tostring(mail[field])
    end
    sign_parts[#SIGN_FIELDS + 1] = tostring(subject)
    sign_parts[#SIGN_FIELDS + 2] = format('%.17g', days_left)
    return table.concat(sign_parts, ';', 1, #SIGN_FIELDS + 2)
end

-- The box as last read: {gold (every mail's money), mails (how many), rows (the auction mails, as
-- auction_mail reads them, in the box's order), count (by kind)}. The same table while a reading finds
-- nothing changed, so what draws it can tell. Read once a MAIL_INBOX_UPDATE, here, for all that reads
-- the box: the ledger and the mailbox panel (gui/mailbox.lua). Open All takes a mail's money or an item
-- every OPEN_ALL_MAIL_MIN_DELAY, 0.15 s (Code: MailFrame.lua), so the box is read several times a
-- second while it runs.
local box
local readers = {}
local EMPTY_BOX = new_box()

-- the box as last read; an empty one before the first reading
function M.mailbox()
    return box or EMPTY_BOX
end

-- f(box) after each reading of the box
function M.on_mailbox(f)
    tinsert(readers, f)
end

-- Every mail in the box read once: the auction house mails into the ledger, and the box kept and handed
-- to its readers
function M.read_mailbox()
    if type(GetInboxNumItems) ~= 'function' or not tp.faction_data then
        return
    end
    local expired, cancelled = mail_patterns()
    local now = time()
    local reading = new_box()
    local character = tp.character_data
    local first_times = type(character) == 'table' and type(character.mail_times) == 'table' and character.mail_times or {}
    local times_now = {}
    -- the times of the mails read so far this time, by line: how many alike the box holds at once
    local in_box = {}
    local function keep(kind, t, id, quantity, price, extra)
        local k = key_of(kind, id, quantity, price)
        in_box[k] = in_box[k] or {}
        tinsert(in_box[k], t)
        record(kind, t, id, quantity, price, extra, near(in_box[k], t))
    end
    reading.mails = GetInboxNumItems() or 0
    for i = 1, reading.mails do
        local _, _, sender, subject, money, _, days_left = GetInboxHeaderInfo(i)
        money = type(money) == 'number' and money or 0
        reading.gold = reading.gold + money
        local mail = auction_mail(i, now, sender, subject, money, days_left, expired, cancelled)
        local kind = mail and mail.kind
        if kind and type(days_left) == 'number' then
            local sign = mail_sign(mail, subject, days_left)
            mail.time = first_times[sign] or times_now[sign] or mail.time
            times_now[sign] = mail.time
        end
        if kind then
            reading.count[kind] = reading.count[kind] + 1
            tinsert(reading.rows, mail)
        end
        if (kind == 'sold' or kind == 'bought') and mail.id and mail.amount > 0 then
            if kind == 'sold' then
                keep('sold', mail.time, mail.id, mail.quantity, results.sale_each(mail.amount, mail.cut, mail.quantity),
                    {deposit = mail.deposit, cut = mail.cut, house = mail.house, ending = mail.ending})
            else
                keep('bought', mail.time, mail.id, mail.quantity, floor(mail.amount / mail.quantity + .5), {house = mail.house, ending = mail.ending})
            end
        elseif kind == 'expired' or kind == 'cancelled' then
            keep(kind, mail.time, mail.id, mail.quantity, nil, {house = mail.house, money = mail.money, ending = mail.ending})
        end
    end
    if type(character) == 'table' then
        character.mail_times = times_now
    end
    if not same_box(box, reading) then
        box = reading
    end
    for _, f in ipairs(readers) do
        f(box)
    end
end

-- The copies a box read again long after made (the header's comment, E17) taken out of lines, in place; how many. A
-- copy is a line the same in all but its time as another TWIN_SECONDS or less before it, past SAME_SECONDS. A box read
-- again copies every mail it held at one span, to the second, and saves the copies one after another, so a copy shows in
-- either of two ways (the owner's ledger of 2026-12-09, 2,791 lines, its post log to tell):
-- - a span shared by TWIN_LINES or more unalike lines (another item, kind, price or count) anywhere in the ledger, and
--   the spans a second either side of it (a box's mails worked out a second apart at two readings: 438 and 439 seconds).
--   By chance alone (305 pairs outside those spans, their spans drawn at random 200 times) at most 4 unalike lines
--   shared a span, and 4 once; the box's spans had 13, 34 and 38.
-- - a run: lines saved one after another, each a copy at one span, of two unalike lines or more, a sale or a purchase
--   among them. Two such runs were left by the rule above, each more sales and expiries than their posts could make
--   (12-01, 449 seconds: two items, each one auction, two sales each; 12-08, 492 seconds). Runs of expiries alone are
--   kept: one item posted in two batches and run out comes back as a run at the batches' span (12-07, 884 seconds: 6
--   and 4 auctions posted, 10 run out), and a run of unalike ones as often (Post all posts its items a few seconds
--   apart), but sales and purchases come at their buyers' and sellers' moments, two at one span only by chance.
TWIN_SECONDS = 3600
TWIN_LINES = 5
local function shared_spans(a, b)
    local both
    for span in pairs(a) do
        if b[span] then
            both = both or {}
            both[span] = true
        end
    end
    return both
end
function M.mend_twins(lines)
    -- each line's alike (all but its time) and time; how many alike lines at each time; each line's spans back to the
    -- alike lines saved before it
    local alike_of, time_of, spans_back = {}, {}, {}
    local times, order, saved = {}, {}, {}
    for i, line in ipairs(lines) do
        local kind, t, rest = strmatch(line, '^(%a+);(%d+)(;.*)$')
        if kind then
            local alike = kind .. rest
            t = tonumber(t)
            alike_of[i], time_of[i] = alike, t
            if not times[alike] then
                times[alike], saved[alike] = {}, {}
                tinsert(order, alike)
            end
            local at = times[alike]
            at[t] = (at[t] or 0) + 1
            for _, before in ipairs(saved[alike]) do
                local span = t - before
                if span > SAME_SECONDS and span <= TWIN_SECONDS then
                    spans_back[i] = spans_back[i] or {}
                    spans_back[i][span] = true
                end
            end
            tinsert(saved[alike], t)
        end
    end
    -- the spans between alike lines, and the unalike lines that share each
    local spans = {}
    for _, alike in ipairs(order) do
        local list = {}
        for t in pairs(times[alike]) do
            tinsert(list, t)
        end
        sort(list)
        for a = 1, #list do
            for b = a + 1, #list do
                local span = list[b] - list[a]
                if span > TWIN_SECONDS then
                    break
                end
                if span > SAME_SECONDS then
                    spans[span] = spans[span] or {}
                    spans[span][alike] = true
                end
            end
        end
    end
    local boxes = {}
    for span, alikes in pairs(spans) do
        local n = 0
        for _ in pairs(alikes) do
            n = n + 1
        end
        if n >= TWIN_LINES then
            for near_span = max(span - 1, SAME_SECONDS + 1), span + 1 do
                boxes[near_span] = true
            end
        end
    end
    -- how many lines of each to take out at each time: as many as the same lines a box's span before (counted before
    -- any is taken: a copy of a copy goes too)
    local drop = {}
    for _, alike in ipairs(order) do
        local at = times[alike]
        for t, n in pairs(at) do
            local take = 0
            for span in pairs(boxes) do
                take = take + (at[t - span] or 0)
            end
            take = min(n, take)
            if take > 0 then
                drop[alike .. '@' .. t] = take
            end
        end
    end
    -- the runs, each of its lines taken out (and counted off what the spans above take at its time, the same copy)
    local in_run = {}
    local i, n = 1, #lines
    while i <= n do
        local common, last = spans_back[i], i
        while common and last < n and spans_back[last + 1] and shared_spans(common, spans_back[last + 1]) do
            common = shared_spans(common, spans_back[last + 1])
            last = last + 1
        end
        if last > i then
            local unalike, sale, first = false, false, alike_of[i]
            for x = i, last do
                unalike = unalike or alike_of[x] ~= first
                sale = sale or strmatch(alike_of[x], '^sold;') or strmatch(alike_of[x], '^bought;')
            end
            if unalike and sale then
                for x = i, last do
                    in_run[x] = true
                    local k = alike_of[x] .. '@' .. time_of[x]
                    drop[k] = drop[k] and drop[k] > 1 and drop[k] - 1 or nil
                end
            end
        end
        i = last + 1
    end
    if not (next(drop) or next(in_run)) then
        return 0
    end
    local kept, dropped = {}, 0
    for x, line in ipairs(lines) do
        local k = alike_of[x] and alike_of[x] .. '@' .. time_of[x]
        if in_run[x] then
            dropped = dropped + 1
        elseif k and drop[k] then
            drop[k] = drop[k] > 1 and drop[k] - 1 or nil
            dropped = dropped + 1
        else
            tinsert(kept, line)
        end
    end
    for x = #lines, 1, -1 do
        lines[x] = nil
    end
    for x, line in ipairs(kept) do
        lines[x] = line
    end
    return dropped
end

-- (the index is built again from the saved lines at each login; the copies made before 0.12.3 taken out once)
function tp.event.PLAYER_LOGIN()
    index = nil
    local data = tp.faction_data
    if type(data) == 'table' and not data.ledger_twins_mended then
        if type(data.ledger) == 'table' then
            mend_twins(data.ledger)
        end
        data.ledger_twins_mended = true
    end
end

-- (the one listener to MAIL_INBOX_UPDATE: the rest read the box through on_mailbox)
do
    local frame = CreateFrame('Frame')
    frame:RegisterEvent('MAIL_INBOX_UPDATE')
    frame:SetScript('OnEvent', function() read_mailbox() end)
end
