select(2, ...) 'tp.tabs.sell'

local tp = require 'tp'
local gui = require 'tp.gui'
local money = require 'tp.util.money'
local held = require 'tp.core.held'
local outcomes = require 'tp.core.outcomes'
local price_layer = require 'tp.core.price'
local post_price = require 'tp.core.post_price' -- (0.11.3: the one price to post at)
local item_facts = require 'tp.core.item_facts'
local tries = require 'tp.core.tries'
local al = require 'tp.gui.auction_listing'

-- Trade Prince 0.11 (decision 38): Post all. After a Deals session, coming back to the house should end in a few clicks,
-- not forty trips through the sheet. The owner, 2026-12-05: "Let's not do any macros, then I will just click for each
-- post, that's also fine as long as I can review the queue clearly so I know what each click will actually post, this
-- queue window should be quite minimal, no need for wide margins, big fonts, etc."
--
-- A compact window beside the main one lists every post it would make at the house open: the Deals purchases planned
-- for this house (core/held.lua: Resell and Arbitrage, by Which) and, when ticked in Which, your other items whose best
-- way is posting here. Each row says what you paid, the price it posts at, the lowest listed now and whether yours
-- would be the lowest, tied with it or above it, the % of usual, the deposit and what you make; one Duration for all.
--
-- One click, one post, as every post (CLAUDE.md): C_AuctionHouse.PostItem and PostCommodity carry HasRestrictions
-- (Code), and TradeSkillMaster's bulk posting on Forever is the same, a reviewed queue and a click per auction (its
-- approach only, decision 38). The queue walks the Sell tab itself: the row whose turn it is is the Sell tab's item
-- (select_item), its listings read again then, its price picked by the Sell tab's own rules (auto_pick_price), shown in
-- the sheet where the player may change it; the button says exactly what its click posts ("Post 3 of 18: Silk Cloth x20
-- at 31s 20c each") and posts that through the Sell tab's Post (post_auction), or nothing if it moved since it was drawn
-- (the label and its click from the same moment). Then it waits for the house's answer and moves to the next row.
-- Rows not yet at their turn show their own listings as the Sell tab's reading ahead read them, the rows first, from the
-- turn on (0.11.1: one browse of the whole house for every row until then, which took the owner's game minutes, "Post all
-- window took a very long time to finish "reading the item list...""), and the price the Sell tab's own rules start from
-- with them (auto_price_of); in gray while not read, or read more than LISTINGS_FRESH seconds ago.

POST_ALL_WIDTH, POST_ALL_HEIGHT = 760, 420 -- (its first size and its least: gui.movable)
POST_ALL_TITLE = 'Post all'

local queue = {rows = {}, left = {houses = {}, vendor = 0}, duration = nil, current = nil, posting = nil, unticked = {}, said = nil}
M.post_queue = queue
post_frame, queue_button = nil, nil

-- Which rows: Resell and Arbitrage purchases (both ticked to start), and your other items (unticked), kept for the account
local function which()
    local w = tp.account_data.post_all_which
    if type(w) ~= 'table' then
        w = {resell = true, arbitrage = true, other = false}
        tp.account_data.post_all_which = w
    end
    return w
end
M.post_all_which = which

WHICH_WORDS = {resell = 'Resell', arbitrage = 'Arbitrage', other = 'Your other items'}
local WHICH_ORDER = {'resell', 'arbitrage', 'other'}

-- Units of the held lots planned for this house, split by their original Deals choice.
-- A price key can contain purchases from more than one Deals session/route; using only
-- summary.plan.as can hide the whole stack when its largest lot has another route.
local function planned_here(lots, house, choices)
    local units, lost, by_choice = 0, 0, {resell = 0, arbitrage = 0}
    for _, lot in ipairs(lots.lots) do
        -- Only count units actually in the bags. lot.units also includes bank holdings;
        -- those must not create or distort a queue row for an item in the bags.
        local in_bags = lot.bags or 0
        if in_bags > 0 and lot.plan.sell == house then
            local as = lot.plan.as == 'arbitrage' and 'arbitrage' or 'resell'
            if choices[as] then
                units = units + in_bags
                lost = lost + (lot.units > 0 and (lot.lost or 0) * in_bags / lot.units or 0)
                by_choice[as] = by_choice[as] + in_bags
            end
        end
    end
    return units, lost, by_choice
end

-- The rows at the house open, in the bag list's order, and what was left out: {rows, left = {houses = {[house] = n},
-- vendor = n}}. A purchase's row by its plan (bought as: 'resell', 'arbitrage', or nil on a line from before 0.11, read
-- as Resell); another item's when posting here is its best way (bag_line's kind) and it is not hidden.
function M.queue_rows()
    local house, here = outcomes.open_house(), outcomes.here_kind()
    local w = which()
    local rows, left = {}, {houses = {}, vendor = 0}
    local diagnostic = {bags = 0, tracked = 0, planned = 0, selected = 0}
    for _, record in ipairs(in_order(sell_inventory())) do
        if record.count > 0 then
            diagnostic.bags = diagnostic.bags + 1
            local lots = held.summary(record.key)
            local units, lost, by_choice = 0, 0, {resell = 0, arbitrage = 0}
            if lots then
                diagnostic.tracked = diagnostic.tracked + 1
                units, lost, by_choice = planned_here(lots, house, w)
                if units > 0 then diagnostic.planned = diagnostic.planned + 1 end
            end
            if lots and units > 0 then
                local as = by_choice.arbitrage > by_choice.resell and 'arbitrage' or 'resell'
                -- (0.11.1) lost: the deposits its postings that came back lost, the share of what this row posts
                local count = min(units, record.count)
                if count > 0 then diagnostic.selected = diagnostic.selected + 1 end
                tinsert(rows, {key = record.key, record = record, count = count, as = as, known_as = true,
                    paid = lots.paid, lots = lots, lost = lost > 0 and floor(lost * count / units + .5) or nil})
            elseif lots then
                local plan = lots.plan
                if plan.sell then
                    left.houses[plan.sell] = (left.houses[plan.sell] or 0) + 1
                else
                    left.vendor = left.vendor + 1
                end
            elseif w.other and not read_settings(record.key).hidden and bag_line(record).kind == here then
                tinsert(rows, {key = record.key, record = record, count = record.count, as = 'other'})
            end
        end
    end
    return rows, left, diagnostic
end

-- What a row posts and what that comes to: {price (each), lowest (the cheapest listed now), fresh (both from its own
-- listings read just now: its turn), deposit, after (after the cut), paid (in all), lost (the deposits lost on its
-- postings that came back, 0.11.1), make (after the cut, less what you paid and those deposits), pct (% of usual),
-- yours ('lowest', 'tied', 'above', or nil with nothing listed), by (how far, a share), under (a purchase priced under
-- break-even)}. Each figure nil where not known. Asked when the window is drawn.
function M.row_figures(row)
    local key, record = row.key, row.record
    local f = {}
    local current = selected_item and selected_item.key == key
    if current and listings_ready[key] then
        f.lowest, f.fresh = (cheapest_listing(sell_listings(key), price_layer.bait_known(key, record.item_id))), true
        local _, unit_price, _, _, no_price = post_figures()
        f.price = not no_price and unit_price or nil
    elseif listings_ready[key] then
        -- its own listings, read ahead: the price the Sell tab's own rules start from (auto_price_of)
        local selection, _, cheapest = M.auto_price_of(record, 1)
        f.lowest, f.fresh = cheapest, listings_fresh(key)
        f.price = selection and M.selection_price(selection) or nil
    else
        -- not read yet: the same rule on what is known without a read (core/post_price.lua, figures: the cheapest in our
        -- data's latest file, what buyers paid, the usual price), in gray
        f.lowest = (post_price.figures(key, record.item_id, outcomes.open_house()))
        local selection = M.picked_price(f.lowest, 1, record)
        f.price = selection and selection.unit_price or nil
    end
    local n = row.count
    if f.price then
        f.after = outcomes.after_cut(f.price * n)
        local usual = price_layer.usual(key, record.item_id)
        f.pct = usual and usual > 0 and tp.round(100 * f.price / usual) or nil
        if f.lowest and f.lowest > 0 then
            f.yours = f.price < f.lowest and 'lowest' or f.price == f.lowest and 'tied' or 'above'
            f.by = f.price / f.lowest - 1
        end
    end
    if row.paid then
        f.paid, f.lost = row.paid * n, row.lost
        f.make = f.after and f.after - f.paid - (row.lost or 0)
        f.under = f.price and row.lots and f.price < break_even(row.lots, key) or nil
    else
        f.make = f.after
    end
    local duration = queue.duration or tp.account_data.post_duration or DURATION_24
    if record.commodity then
        f.deposit = C_AuctionHouse.CalculateCommodityDeposit(record.item_id, duration, n)
    elseif record.item_location and record.item_location:IsValid() and C_Item.DoesItemExist(record.item_location) then
        f.deposit = C_AuctionHouse.CalculateItemDeposit(record.item_location, duration, n)
    end
    return f
end

-- a row in the queue: ticked (to be posted), and not posted or skipped yet
local function waiting(row)
    return not queue.unticked[row.key] and not row.state
end

-- the row whose turn it is: the one the Sell tab has picked, while it waits; else nil
local function turn()
    local row = queue.current
    return row and waiting(row) and selected_item and selected_item.key == row.key and row or nil
end

-- The next row to post, from after a row (or the first), and the Sell tab on it: its listings read again, its price
-- picked by its own rules, the queue's count and duration put in. Nil when none is left.
function M.queue_next(after)
    local rows, from = queue.rows, 1
    for i, row in ipairs(rows) do
        if row == after then from = i + 1 end
    end
    for i = from, #rows do
        if waiting(rows[i]) then
            return take_turn(rows[i])
        end
    end
    for i = 1, from - 1 do
        if waiting(rows[i]) then
            return take_turn(rows[i])
        end
    end
    queue.current = nil
    draw_queue()
end
function M.take_turn(row)
    queue.current = row
    queue.said = nil
    if not (selected_item and selected_item.key == row.key) then
        select_item(row.key)
    end
    fit_turn()
    draw_queue()
    return row
end
-- the Sell tab's count and duration for the row whose turn it is (its count: the lot's units for a purchase, capped
-- by what the game lets be posted: quantity_update)
function M.fit_turn()
    local row = queue.current
    if row and selected_item and selected_item.key == row.key then
        if stack_count_input:GetNumber() ~= min(row.count, stack_count_input.max_value or row.count) then
            stack_count_input:SetNumber(min(row.count, stack_count_input.max_value or row.count))
        end
        if queue.duration and duration_dropdown:GetIndex() ~= queue.duration then
            duration_dropdown:SetIndex(queue.duration)
            duration_selection_change()
        end
    end
end

-- What a click on the button posts now, or nil and why not: {row, count, price, text}. From the Sell tab's own figures
-- for the row whose turn it is (post_figures), only while its Post could be pressed (disabled_reason).
function M.queue_post_now()
    local row = turn()
    if not row then
        return nil, queue.current and queue.current.state == nil and not queue.unticked[queue.current.key]
            and 'Click its row, or pick it on the left, to post it.' or nil
    end
    local reason = disabled_reason()
    if reason then
        return nil, reason
    end
    local count, unit_price, _, _, no_price = post_figures()
    if no_price or count <= 0 then
        return nil, 'Type a price to post.'
    end
    local n, done = 0, 0
    for _, r in ipairs(queue.rows) do
        if not queue.unticked[r.key] then
            n = n + 1
            if r.state == 'posted' then done = done + 1 end
        end
    end
    local text = format('Post %d of %d: %s ×%d at %s each', done + 1, n, selected_item.name or '?', count, money.to_string(unit_price, true))
    return {row = row, count = count, price = unit_price, text = text}
end

-- The click (the button's OnClick): the post its label said, through the Sell tab's Post, or nothing when what it would
-- post now is not what it said (the price moved, another item picked): the label is drawn again to say what a click
-- posts now
function M.queue_click()
    local said, now = queue_button.said, queue_post_now()
    if not (said and now and now.row == said.row and now.count == said.count and now.price == said.price) then
        queue.said = 'It changed since it was drawn: check it, then click again.'
        draw_queue()
        return
    end
    queue.posting = said.row
    post_auction()
    draw_queue()
end

-- Skip (the link): the row whose turn it is is passed over, and the next takes its turn
function M.queue_skip()
    local row = queue.current
    if row and waiting(row) then
        row.state = 'skipped'
        queue_next(row)
    end
end

-- A post the Sell tab finished (post_auction's end): the queue's row marked by what came of it and the next row's turn;
-- a row the house refused keeps its place, said why, and the queue stops on it
function M.post_all_done(item_key, outcome, posted, wanted, words)
    local row = queue.posting
    queue.posting = nil
    if not (row and row.key == item_key and frame_shown()) then
        return
    end
    if posted >= wanted and posted > 0 then
        row.state = 'posted'
        queue_next(row)
    elseif posted > 0 then
        -- part went: the rest is posted on another click
        row.count = row.count - posted
        row.why = words
        take_turn(row)
    else
        row.why = words
        queue.said = words
        draw_queue()
    end
end

-- whether the queue is posting through the Sell tab (the Sell tab then leaves the next item to it: complete_post)
function M.post_all_active()
    return post_frame ~= nil and post_frame:IsShown()
end
function M.frame_shown()
    return post_all_active() and frame:IsShown()
end

-- Refresh: every row's listings read again, the row whose turn it is now, the rest ahead in the queue's order
function M.queue_refresh()
    for _, row in ipairs(queue.rows) do
        listings_read_at[row.key] = nil
    end
    local row = queue.current
    if row and waiting(row) and selected_item and selected_item.key == row.key then
        refresh_entries()
    else
        read_ahead_soon()
    end
    draw_queue()
end

-- The rows the Sell tab reads ahead first, from the turn on (core.lua, ahead_order): their bag records
function M.ahead_rows()
    local out, rows, from = {}, queue.rows, 1
    for i, row in ipairs(rows) do
        if row == queue.current then from = i end
    end
    for i = 0, #rows - 1 do
        local row = rows[(from - 1 + i) % #rows + 1]
        if waiting(row) then
            tinsert(out, row.record)
        end
    end
    return out
end

-- The rows again as the bags and the lots changed (an item back from the mail, one sold or moved): a row posted or
-- skipped stays as it was, a waiting one takes its new count, one gone goes, a new one comes at the end
function M.queue_rebuild()
    local fresh, left, diagnostic = queue_rows()
    queue.diagnostic = diagnostic
    local by_key = {}
    for _, row in ipairs(fresh) do
        by_key[row.key] = row
    end
    local rows, kept = {}, {}
    for _, old in ipairs(queue.rows) do
        local new = by_key[old.key]
        if old.state or old == queue.posting then
            tinsert(rows, old)
        elseif new then
            old.record, old.count, old.paid, old.lots, old.as, old.known_as = new.record, new.count, new.paid, new.lots, new.as, new.known_as
            tinsert(rows, old)
        end
        kept[old.key] = true
    end
    for _, row in ipairs(fresh) do
        if not kept[row.key] then
            tinsert(rows, row)
        end
    end
    queue.rows, queue.left = rows, left
    local current = queue.current
    local still
    for _, row in ipairs(rows) do
        if row == current then still = true end
    end
    if current and not still then
        queue.current = nil
        queue_next()
    elseif not current then
        queue_next()
    else
        draw_queue()
    end
end

-- The window opened (the Sell tab's Post all): its rows built, the first row's turn, the rest read ahead
function M.open_post_all()
    queue.opened_at = GetTime()
    build_post_frame()
    queue.duration = queue.duration or tp.account_data.post_duration or DURATION_24
    queue.rows, queue.left, queue.diagnostic = queue_rows()
    queue.current, queue.posting, queue.said = nil, nil, nil
    -- (a purchase priced under break-even started unticked until 0.11.4; now it posts as every row does, its loss said:
    -- the owner, 2026-12-07, "if the price has dropped its better we get rid of that item now")
    post_frame:place(function(f) f:SetPoint('TOPLEFT', tp.frame, 'TOPRIGHT', gui.GAP, 0) end)
    post_frame:Show()
    queue_next()
    read_ahead_soon()
end
function M.close_post_all(reason)
    if post_frame and post_frame:IsShown() then
        -- If a tab change closes the window immediately, leave the exact caller in chat.
        if reason == 'tab close' and queue.opened_at and GetTime() - queue.opened_at < 2 then
            local trace = type(debugstack) == 'function' and debugstack(2, 8, 8) or 'Stack trace unavailable.'
            tp.print('Post all closed within 2 seconds of opening:\n' .. trace)
        end
        post_frame:Hide()
    end
end

------------------------------------------------------------------------------------------------------------------------
-- The window
------------------------------------------------------------------------------------------------------------------------

local function coins(amount)
    return amount and money.to_short(tp.round(amount)) or gui.MISSING
end
local function signed(amount)
    return amount and money.signed(tp.round(amount)) or gui.MISSING
end
-- a figure not read from the row's own listings yet: gray
local function guess(text, fresh)
    return fresh and text or tp.color.gray(text)
end

-- the Yours words: Lowest -4%, Tied, Above +3% (caution), None listed
function M.yours_text(f)
    if not f.price then
        return gui.MISSING
    elseif not f.yours then
        return tp.color.gray('None listed')
    elseif f.yours == 'tied' then
        return 'Tied'
    elseif f.yours == 'lowest' then
        return 'Lowest ' .. tp.color.gray(format('-%d%%', tp.round(-100 * f.by)))
    end
    return tp.color.orange(format('Above +%d%%', math.max(1, tp.round(100 * f.by))))
end

-- The try this post makes (core/tries.lua; 2026-12-09, the owner: "we need to communicate better to the user how many
-- "failed auctions" / "resales" each item has gone through"): its units' next try, and its price each against their 1st
-- try's, a share (-.13: 13% under it); nil from a 1st try, or before the price is known. A cell's words: "3rd · -13%".
function M.try_figures(row, price)
    local n, unit = tries.next(row.record.item_id, row.count)
    local from = n > 1 and price and unit.first_price and unit.first_price > 0 and price / unit.first_price - 1 or nil
    return n, from, unit
end
function M.try_words(n, from)
    local said = tries.text(n)
    if from then
        local pct = tp.round(100 * from)
        said = said .. tp.color.gray(pct == 0 and ' · same' or format(' · %s%d%%', pct > 0 and '+' or '-', math.abs(pct)))
    end
    return said
end

-- a row as a record of the table: its words by column, and its mouse over
function M.queue_record(row, i)
    local f = row_figures(row)
    local name, _, link, texture, quality = al.item_look(row.record.item_id)
    local record = {search_signature = 'post:' .. row.key, item_key = 'post:' .. row.key, item_id = row.record.item_id, link = row.record.link or link,
        name = row.record.name or name, texture = row.record.texture or texture, quality = row.record.quality or quality, row = row, i = i,
        done = row.state ~= nil or queue.unticked[row.key] or nil}
    local fresh = f.fresh
    local try, from, unit = try_figures(row, f.price)
    local note = ''
    if row.state == 'posted' then
        note = tp.color.green(' posted')
    elseif row.state == 'skipped' then
        note = tp.color.gray(' skipped')
    elseif row.why then
        note = tp.color.red(' refused')
    elseif f.under then
        note = tp.color.orange(' under break-even')
    end
    record.text = {
        item = tp.quality_text(record.name or '?', record.quality) .. note,
        count = tostring(row.count),
        try = try_words(try, from),
        as = tp.color.gray(row.as == 'other' and 'Yours' or row.known_as and WHICH_WORDS[row.as] or 'Deals'),
        paid = row.paid and coins(row.paid) or tp.color.gray('-'),
        price = guess(coins(f.price), fresh),
        lowest = guess(coins(f.lowest), fresh),
        yours = yours_text(f),
        pct = f.pct and gui.percentage_historical(f.pct, nil, true) or gui.MISSING,
        deposit = coins(f.deposit),
        make = row.paid and signed(f.make) or coins(f.make),
    }
    record.sort = {item = i, count = row.count, try = try, as = row.as, paid = row.paid or 0, price = f.price or 0, lowest = f.lowest or 0,
        yours = f.by or 0, pct = f.pct or 0, deposit = f.deposit or 0, make = f.make or 0}
    local tip = {record.name or '?'}
    if row.as ~= 'other' then
        tinsert(tip, (held.words(row.lots)))
    end
    if not fresh then
        tinsert(tip, gui.note('In gray: its listings not read yet, or read over two minutes ago. They are read ahead, and again at its turn.'))
    end
    if try > 1 then
        local pct = from and tp.round(100 * from)
        tinsert(tip, format('Its %s try', tries.word(try)) .. (pct and pct ~= 0 and format(': %d%% %s its 1st at ', math.abs(pct), pct < 0 and 'under' or 'over')
            .. coins(unit.first_price) or '') .. format('. It came back %s', tp.count_text(try - 1, 'time'))
            .. (unit.lost and unit.lost > 0 and ': ' .. coins(unit.lost) .. ' in deposits lost.' or '.'))
    end
    if f.lost then
        -- (the lots' units that came back, cancels with them: core/held.lua; "or cancelled" since 0.11.3, where the tooltip's
        -- "came back unsold" counts what ran out alone, core/item_facts.lua)
        tinsert(tip, format('%d came back unsold or cancelled before: ', row.lots.back or 0) .. coins(f.lost) .. ' in deposits lost, taken off You make.')
    end
    if f.under then
        tinsert(tip, tp.color.orange('Under break-even: at this price it sells for less than it cost you.'))
    end
    if row.why then
        tinsert(tip, tp.color.red(row.why))
    end
    record.tip = tip
    record.figures = f
    return record
end

-- the line under the table: posts done, and the sums of what is ticked (the records' figures: queue_record)
function M.queue_totals(records)
    local n, done, deposit, after, paid, make = 0, 0, 0, 0, 0, 0
    for _, record in ipairs(records) do
        local row, f = record.row, record.figures
        if not queue.unticked[row.key] then
            n = n + 1
            if row.state == 'posted' then done = done + 1 end
            deposit, after, paid, make = deposit + (f.deposit or 0), after + (f.after or 0), paid + (f.paid or 0), make + (f.make or 0)
        end
    end
    return {n = n, done = done, deposit = deposit, after = after, paid = paid, make = make}
end
function M.left_out_text(left)
    local parts = {}
    for house, n in pairs(left.houses) do
        tinsert(parts, format('%d for %s', n, outcomes.house_words(house)))
    end
    table.sort(parts)
    if left.vendor > 0 then
        tinsert(parts, format('%d for a vendor or disenchanting', left.vendor))
    end
    local unticked = 0
    for _, row in ipairs(queue.rows) do
        if queue.unticked[row.key] then unticked = unticked + 1 end
    end
    if unticked > 0 then
        tinsert(parts, unticked .. ' unticked')
    end
    return #parts > 0 and 'Left out: ' .. table.concat(parts, ', ') or ''
end

-- The columns (the numbers matter: SetSort and the tests go by them)
local function column(key, title, width, align, tip)
    return al.value_column(title, width, align, tip, function(record) return record.text[key] end, function(record) return record.sort[key] end)
end
local tick_column = {
    title = '', width = .04, align = 'LEFT',
    tip = 'Ticked, it is posted in its turn. Posted rows tick green; untick one to leave it out.',
    init = function(_, cell)
        local box = gui.checkbox(cell)
        box:SetPoint('LEFT', cell, 'LEFT', gui.CELL_INSET, 0)
        box:SetScript('OnClick', function(self)
            local row = cell.row
            if row and not row.state then
                queue.unticked[row.key] = not queue.unticked[row.key] or nil
                if queue.current == row and queue.unticked[row.key] then
                    queue_next(row)
                else
                    draw_queue()
                end
            end
            self:SetChecked(row and not queue.unticked[row.key] and not row.state)
        end)
        cell.box = box
        cell.done = gui.check_mark(cell, tp.color.green)
        cell.done:SetPoint('LEFT', cell, 'LEFT', gui.CELL_INSET + 2, 0)
    end,
    fill = function(cell, record)
        local row = record.row
        cell.row = row
        cell.text:SetText('')
        local posted = row.state == 'posted'
        cell.done:SetShown(posted)
        cell.box:SetShown(not posted)
        cell.box:SetChecked(not queue.unticked[row.key] and not row.state)
    end,
    cmp = function(a, b, desc) return (a.row.state and 1 or 0) < (b.row.state and 1 or 0) == not desc end,
}
local item_column = {
    title = 'Item', width = .175, tip = 'The item, and how it stands: under break-even (posting it loses money), posted, skipped, or refused by the house (why, on mouse over).',
    init = al.item_column_init,
    fill = function(cell, record)
        al.item_icon(cell, record)
        cell.text:SetText(record.text.item)
        local alpha = record.done and .45 or 1
        cell.icon:SetAlpha(alpha)
        cell.text:SetAlpha(alpha)
    end,
    cmp = function(a, b, desc) return (a.sort.item < b.sort.item) == not desc end,
}
QUEUE_COLUMNS = {
    tick_column,
    item_column,
    column('count', 'Count', .055, 'RIGHT', 'How many it posts: a Deals purchase\'s units bought to sell here, else all in your bags.'),
    column('try', 'Try', .075, 'RIGHT', 'Which try this post is for its units, and its price against their 1st try\'s. 1st is their first posting; from the 3rd in orange: they came back twice before.'),
    column('as', 'Bought as', .08, 'LEFT', 'How the Deals tab bought it: Resell (to sell where it was bought) or Arbitrage (bought at the other house to sell here). Yours: not a Deals purchase.'),
    column('paid', 'Paid', .08, 'RIGHT', 'What you paid for one on the Deals tab.'),
    column('price', 'Post at', .09, 'RIGHT', 'The price each it posts at: the Sell tab\'s, from its listings read just before its turn (in gray until then). Pick its row to change it in the sheet.'),
    column('lowest', 'Lowest now', .09, 'RIGHT', 'The cheapest another seller lists it at, from its own listings read ahead; in gray before they are read.'),
    column('yours', 'Yours', .095, 'RIGHT', 'Whether your price would be the lowest listed, tied with it, or above it (in caution), and by how much.'),
    column('pct', '% usual', .07, 'RIGHT', 'Your price against its usual price: caution under 80% or from 135%.'),
    column('deposit', 'Deposit', .07, 'RIGHT', 'What the house keeps up front at this duration; it comes back when it sells.'),
    column('make', 'You make', .085, 'RIGHT', 'After the cut, less what you paid and the deposits lost when it came back unsold or cancelled; your other items, after the cut. This post\'s deposit is not taken off: it comes back when it sells.'),
}

-- the window, made when first opened
function M.build_post_frame()
    if post_frame then
        return post_frame
    end
    local f = gui.window('TradePrincePostAllFrame')
    gui.set_size(f, POST_ALL_WIDTH, POST_ALL_HEIGHT)
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    -- (0.11.1: moved on its own, kept where it was let go; 0.12.4: sized from its corner as the main window, kept, never
    -- smaller than at first: the owner 2026-12-10, "a bit squeezed for space")
    gui.movable(f, 'post_all', {POST_ALL_WIDTH, POST_ALL_HEIGHT})
    f:Hide()
    M.post_frame = f
    local title = gui.title_bar(f, POST_ALL_TITLE)
    -- the house it posts at, and its cut, after the name
    local house = gui.label(f, gui.font_size.small)
    gui.text_color(house, tp.color.label.enabled)
    house:SetPoint('LEFT', title, 'RIGHT', gui.GROUP_GAP, 0)
    f.house = house
    -- the top row: Which, Duration; at its right how old the prices are and Refresh
    local top = CreateFrame('Frame', nil, f)
    top:SetPoint('TOPLEFT', f, 'TOPLEFT', gui.EDGE, -(gui.TITLE_BAR + gui.GAP))
    top:SetPoint('TOPRIGHT', f, 'TOPRIGHT', -gui.EDGE, -(gui.TITLE_BAR + gui.GAP))
    top:SetHeight(gui.CONTROL_HEIGHT)
    local which_label = gui.row_label(top, 'Which')
    which_label:SetPoint('LEFT', top, 'LEFT', 0, 0)
    local which_button = gui.dropdown_button(top, 150)
    which_button:SetPoint('LEFT', which_label, 'RIGHT', gui.LABEL_GAP, 0)
    local menu = gui.drop_menu(which_button, 200, function()
        local w, items = which(), {}
        for _, key in ipairs(WHICH_ORDER) do
            tinsert(items, {text = WHICH_WORDS[key], checked = w[key] and true or false,
                tip = key == 'other' and 'Items not bought on the Deals tab whose best way is posting here.'
                    or key == 'arbitrage' and 'Deals purchases bought at the other house to sell here.' or 'Deals purchases bought here to sell here.',
                on_click = function()
                    w[key] = not w[key]
                    open_post_all()
                end})
        end
        return items
    end)
    which_button:SetScript('OnClick', function() menu.toggle() end)
    gui.hint(which_button, 'Which', 'What the queue posts: Deals purchases by how they were bought, and your other items whose best way is posting here. What is planned for another house or a vendor is left out and counted.')
    f.which = which_button
    local duration_label = gui.row_label(top, 'Duration')
    duration_label:SetPoint('LEFT', which_button, 'RIGHT', gui.GROUP_GAP, 0)
    local durations = gui.radio_row(top, {
        {key = DURATION_2, text = '2h', tip = 'Every post up for 2 hours: the smallest deposit.'},
        {key = DURATION_8, text = '8h', tip = 'Every post up for 8 hours.'},
        {key = DURATION_24, text = '24h', tip = 'Every post up for 24 hours: the largest deposit, the longest time to sell.'},
    }, function() return queue.duration end, function(key)
        queue.duration = key
        fit_turn()
        draw_queue()
    end)
    durations:SetPoint('LEFT', duration_label, 'RIGHT', gui.LABEL_GAP, 0)
    f.durations = durations
    local refresh = gui.button(top)
    refresh:SetText('Refresh')
    refresh:SetHeight(gui.CONTROL_HEIGHT)
    gui.set_tone(refresh, 'read')
    refresh:SetPoint('RIGHT', top, 'RIGHT', 0, 0)
    refresh:SetScript('OnClick', function() queue_refresh() end)
    gui.hint(refresh, 'Refresh', 'Reads every row\'s listings again: the row whose turn it is first, then the rest in order.')
    f.refresh = refresh
    local age = gui.label(top, gui.ROW_FONT)
    gui.text_color(age, tp.color.label.enabled)
    age:SetPoint('RIGHT', refresh, 'LEFT', -gui.TEXT_GAP, 0)
    f.age = age
    -- the table
    local panel = CreateFrame('Frame', nil, f)
    panel:SetPoint('TOPLEFT', top, 'BOTTOMLEFT', 0, -gui.GAP)
    panel:SetPoint('BOTTOMRIGHT', f, 'BOTTOMRIGHT', -gui.EDGE, 2 * gui.CONTROL_HEIGHT + 4 * gui.GAP)
    local listing = al.new(panel, gui.TABLE_ROW, QUEUE_COLUMNS)
    listing.one_row_each = true
    listing.keep_selection_only = true
    listing.row_tip = function(record) return record.tip end
    listing:SetSort(2)
    listing:Reset()
    listing:SetHandler('OnClick', function(row, button)
        local r = row.record and row.record.row
        if button == 'LeftButton' and r and waiting(r) then
            take_turn(r)
        end
    end)
    function listing.ClickHint(_, row)
        return row and row.record and waiting(row.record.row) and 'Click: post it next, in the Sell tab\'s sheet' or ''
    end
    f.listing = listing
    -- Keep the empty-state message above the listing frame, whose child rows otherwise cover parent text.
    local empty_overlay = CreateFrame('Frame', nil, panel)
    empty_overlay:SetAllPoints(panel)
    empty_overlay:SetFrameLevel(listing:GetFrameLevel() + 5)
    empty_overlay:EnableMouse(false)
    local empty = gui.empty_label(empty_overlay)
    f.empty = empty
    local fallback = gui.label(empty_overlay, gui.font_size.medium)
    gui.text_color(fallback, tp.color.label.enabled)
    fallback:SetPoint('TOPLEFT', empty_overlay, 'TOPLEFT', gui.EDGE, -gui.EDGE)
    fallback:SetPoint('BOTTOMRIGHT', empty_overlay, 'BOTTOMRIGHT', -gui.EDGE, gui.EDGE)
    fallback:SetJustifyH('LEFT')
    fallback:SetJustifyV('TOP')
    fallback:SetWordWrap(true)
    fallback:Hide()
    f.fallback = fallback
    -- the totals and what was left out
    local totals = gui.label(f, gui.ROW_FONT)
    totals:SetJustifyH('LEFT')
    totals:SetPoint('BOTTOMLEFT', f, 'BOTTOMLEFT', gui.EDGE, gui.CONTROL_HEIGHT + 3 * gui.GAP)
    f.totals = totals
    local left = gui.label(f, gui.font_size.small)
    gui.text_color(left, tp.color.label.enabled)
    left:SetJustifyH('RIGHT')
    left:SetPoint('BOTTOMRIGHT', f, 'BOTTOMRIGHT', -gui.EDGE, gui.CONTROL_HEIGHT + 3 * gui.GAP)
    f.left = left
    -- the button: what its click posts, the go tone (the area's one main action); Skip; and why it cannot post
    local btn = gui.button(f)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    gui.set_primary(btn)
    btn:SetPoint('BOTTOMLEFT', f, 'BOTTOMLEFT', gui.EDGE, gui.GAP + 2)
    btn:SetScript('OnClick', function() queue_click() end)
    gui.hint(btn, 'Post', 'Posts the row its words name, at that price, count and duration: one click, one post. Then the next row\'s listings are read for its turn.')
    M.queue_button = btn
    local skip = gui.link(f)
    skip:SetText('Skip')
    skip:fit()
    skip:SetHeight(gui.CONTROL_HEIGHT)
    skip:SetPoint('LEFT', btn, 'RIGHT', gui.GROUP_GAP, 0)
    skip:SetScript('OnClick', function() queue_skip() end)
    gui.hint(skip, 'Skip', 'Passes over the row whose turn it is; the next takes its turn.')
    f.skip = skip
    -- Reapply the same one-copper undercut as the Sell sheet, for the row whose turn it is.
    local undercut = gui.button(f)
    undercut:SetHeight(gui.CONTROL_HEIGHT)
    undercut:SetText('Undercut -1c')
    gui.set_tone(undercut, 'read')
    undercut:SetPoint('LEFT', skip, 'RIGHT', gui.GROUP_GAP, 0)
    undercut:SetScript('OnClick', function()
        if queue.current and waiting(queue.current) and selected_item and selected_item.key == queue.current.key then
            M.apply_undercut()
            M.draw_queue()
        end
    end)
    gui.hint(undercut, 'Undercut by 1 copper', 'Sets this row to one copper below the cheapest other listing, using the same rule as the Sell sheet. The 50% floor still applies.')
    f.undercut = undercut
    local state = gui.label(f, gui.ROW_FONT)
    gui.text_color(state, tp.color.text.enabled)
    state:SetJustifyH('RIGHT')
    state:SetPoint('LEFT', undercut, 'RIGHT', gui.GROUP_GAP, 0)
    -- (both points at the button's middle: a point at the window's own RIGHT is its middle, not the foot; it ends left of
    -- the corner's grip, gui.resize_grip)
    state:SetPoint('RIGHT', f, 'BOTTOMRIGHT', -gui.GRIP_ROOM, gui.GAP + 2 + gui.CONTROL_HEIGHT / 2)
    state:SetWordWrap(false)
    f.state = state
    return f
end

-- How far the rows' listings are read: "12 of 18 rows read", then "Listings read 1 min ago" (the oldest)
function M.listings_age_text()
    local n, read, oldest = 0, 0, nil
    for _, row in ipairs(queue.rows) do
        if waiting(row) then
            n = n + 1
            if listings_fresh(row.key) then
                read = read + 1
                local at = listings_read_at[row.key]
                oldest = (not oldest or at < oldest) and at or oldest
            end
        end
    end
    if n == 0 then
        return ''
    elseif read < n then
        return format('%d of %d rows read', read, n)
    end
    return 'Listings read ' .. item_facts.ago(oldest)
end

-- The window drawn: its rows, the totals, and the button (draw_queue_button). When something changed: the queue's own
-- steps, and the Sell tab's (its refresh: on_update)
function M.draw_queue()
    if not (post_frame and post_frame:IsShown()) then
        return
    end
    local f = post_frame
    local house = outcomes.open_house()
    f.house:SetText(outcomes.house_words(house) .. tp.color.gray(' · its cut ' .. outcomes.cut_text(house)))
    local w, chosen = which(), {}
    for _, key in ipairs(WHICH_ORDER) do
        if w[key] then tinsert(chosen, key == 'other' and 'Other items' or WHICH_WORDS[key]) end
    end
    f.which:SetText(#chosen > 0 and table.concat(chosen, ', ') or 'None')
    f.durations:light()
    local records = {}
    for i, row in ipairs(queue.rows) do
        tinsert(records, queue_record(row, i))
    end
    f.listing:SetDatabase(records)
    -- The movable Post All frame may finish its first layout after the queue is
    -- built; explicitly size the pooled table rows once its parent is visible.
    f.listing:RefreshLayout()
    f.age:SetText(listings_age_text() .. format(' · %d rows', f.listing.rowInfo.numDisplayRows or 0))
    local current = queue.current
    for _, record in ipairs(records) do
        if record.row == current then
            f.listing:SetSelectedRecord(record, true)
        end
    end
    local d = queue.diagnostic or empty
    f.empty:SetText(#records == 0 and format('Nothing to post here. Bags: %d; tracked Deals items: %d; planned for this AH and selected in Which: %d; eligible rows: %d.', d.bags or 0, d.tracked or 0, d.planned or 0, d.selected or 0) or '')
    local rendered_rows = 0
    for _, row in ipairs(f.listing.rows) do
        if row:IsShown() and row.record then
            rendered_rows = rendered_rows + 1
        end
    end
    local needs_fallback = #records > 0 and rendered_rows == 0
    if needs_fallback then
        local lines = {}
        for _, record in ipairs(records) do
            tinsert(lines, format('%s ×%d', record.name or ('Item ' .. tostring(record.item_id)), record.row.count))
        end
        f.fallback:SetText(table.concat(lines, '\n'))
        f.fallback:Show()
    else
        f.fallback:SetText('')
        f.fallback:Hide()
    end
    local t = queue_totals(records)
    queue.totals = t
    local label = tp.color.label.enabled
    f.totals:SetText(label('Posts ') .. format('%d of %d done', t.done, t.n) .. label('   Deposits ') .. coins(t.deposit) .. label('   After the cut ') .. coins(t.after)
        .. (t.paid > 0 and label('   You paid ') .. coins(t.paid) or '') .. label('   You make ') .. (t.paid > 0 and signed(t.make) or coins(t.make)))
    f.left:SetText(left_out_text(queue.left))
    draw_queue_button()
end

-- The button's words, with what its click posts kept on it (said: the click posts that or nothing), else faded with
-- why; Skip; the line beside them. Asked five times a second with the Sell tab's Post (validate_parameters): no table
-- is built, the words set only when they changed.
local shown_label, shown_state
function M.draw_queue_button()
    if not (post_frame and post_frame:IsShown()) then
        return
    end
    local f, t = post_frame, queue.totals or empty
    local now, why = queue_post_now()
    local btn = queue_button
    btn.said = now
    local text = now and now.text or (queue.current and not waiting(queue.current) or not queue.current) and ((t.n or 0) > 0 and t.done == t.n and 'All posted' or 'Nothing to post')
        or (queue.current and 'Post ' .. (queue.current.record.name or '?'))
    if text ~= shown_label then
        shown_label = text
        btn:SetText(text)
    end
    if now then btn:Enable() else btn:Disable() end
    if queue.current and waiting(queue.current) then f.skip:Enable() else f.skip:Disable() end
    if queue.current and waiting(queue.current) and selected_item and selected_item.key == queue.current.key then f.undercut:Enable() else f.undercut:Disable() end
    local state = queue.said and tp.color.orange(queue.said) or not now and why and tp.color.gray(why)
        or tp.color.gray('One click, one post. The next row\'s listings are read again before its turn.')
    if state ~= shown_state then
        shown_state = state
        f.state:SetText(state)
    end
end
