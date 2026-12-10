select(2, ...) 'tp.tabs.auctions'

local tp = require 'tp'
local money = require 'tp.util.money'
local sort_util = require 'tp.util.sort'
local info = require 'tp.util.info'
local outcomes = require 'tp.core.outcomes'
local owned = require 'tp.core.owned'
local tries = require 'tp.core.tries'
local post_price = require 'tp.core.post_price' -- (the repost hint's words: 2% under the next listing or what buyers pay)
local gui = require 'tp.gui'
local auction_listing = require 'tp.gui.auction_listing'
local search_tab = require 'tp.tabs.search'
local sheet = require 'tp.gui.sheet' -- Trade Prince 0.10: the sheet beside the table
local buy_bar = require 'tp.gui.buy_bar' -- (its HOLD_SECONDS: Cancel undercut's hold)

-- the Auctions tab from the approved mockup: Refresh and a summary on the
-- left, Cancel undercut on the right, each auction's price against the cheapest other seller.
-- Trade Prince (0.6.1, the owner's test run of 0.6.0: the cancel of the selected auction, gray in the
-- bar under the table, was not found, and he cancelled in Blizzard's window): both cancels stand
-- together at the top right, Cancel selected beside Cancel undercut.
-- Trade Prince (0.6.2, the owner, 2026-11-25: "the total listed shouldn't just be a standard line of
-- text, you can use some of the screen space to show this in a better way by making the table take up
-- a bit less space", and the mockup he approved): one row of controls, Refresh and when prices
-- were checked on the left, Side panel and both cancels on the right; under it five figures (what
-- your auctions are listed for, undercut, tied and lowest, running out soon, sold); the table under
-- them. The line of counts, the line about when prices were checked and what they are listed for,
-- and the line about which auction Cancel undercut takes next went into the figures and the top row.
-- Trade Prince (the owner, 2026-11-26: "make sure all tabs follow roughly the same format, i.e. header
-- (static), main action bar, scan / search, etc. filters, key metrics ..., and then the main event"):
-- the page as every tab has it (gui.page_row): the action row (Refresh and when prices were
-- checked; the two cancels at the right), the filter row (Show: which auctions the table lists, until 0.10: the
-- figures do it now), the five figures at the top of the content, and the table under them. (2026-11-26, the critique of the window: Side panel stood in four places on the six
-- tabs; the figures as wide as each other, without icons.)

frame = CreateFrame('Frame', nil, tp.frame)
frame:SetAllPoints(tp.frame.body)
frame:SetScript('OnUpdate', on_update)
frame:Hide()

-- the main event: the table, under the figures (FIGURE_ROOM) while they show, else in their room: its top
-- is Figures' (gui.figures_toggle, below); its bottom right is the content's, which the side panel moves
frame.listing = gui.panel(frame)
frame.listing:SetPoint('BOTTOMRIGHT', tp.frame.content, 'BOTTOMRIGHT', 0, 0)


-- what cancelling loses (cancel_loss), in words for a button or a cell: "1s 20c", "its deposit",
-- "50c and its deposit"; second, whether the deposit is known
local function loss_text(record)
    local total, deposit, charge = cancel_loss(record)
    if deposit then
        return money.to_string(total, true), true
    end
    return charge > 0 and money.to_string(charge, true) .. ' and its deposit' or 'its deposit', false
end

-- A status in words, in the colors of what it asks of you (2026-11-26: red and green are for money lost
-- and made, CLAUDE.md): orange where you may want to act (undercut, tied), white where it stands
-- (lowest, sold, a bid, a cancel under way), gray where there is nothing to compare (cancelled, bid
-- only, not checked yet). Words without a color of their own are the cell's, white.
local function status_text(record)
    local status, amount, lowest = auction_status(record)
    if status == 'undercut' then
        -- (the amount in coins with white digits, as every amount: it was in letters, "12s 50c", the one
        -- amount on the tab without its coins)
        return tp.color.orange('Undercut by ') .. money.to_string(amount, true)
    elseif status == 'tied' then
        return tp.color.orange('Tied with ' .. tp.count_text(amount, 'other'))
    elseif status == 'lowest' then
        -- Trade Prince (0.6.1, the owner: "Nothing listed under 'Could ask'?"): the hint was a column
        -- of its own, empty on almost every row, which read as broken. It is said here, on the rows
        -- it is for, as a gray note with the amount in white: "Lowest · could ask 3g 20s". (Bait
        -- under it, or nothing else listed, is said in the line beside Refresh while the row is
        -- selected: the cell has no room for both at the smallest window.)
        local ask = repost_price(record)
        if ask then
            return 'Lowest' .. tp.color.gray(' · could ask ') .. money.to_string(ask, true)
        end
        return bait_under(record) and 'Lowest, bait ignored' or lowest and 'Lowest' or 'Only one listed'
    elseif status == 'sold' then
        return 'Sold, money in the mail'
    elseif status == 'cancelled' then
        return tp.color.gray('Cancelled, comes by mail')
    elseif status == 'cancelling' then
        return 'Cancelling...'
    elseif status == 'bid' then
        return 'Has a bid'
    elseif status == 'no buyout' then
        return tp.color.gray('Bid only')
    elseif status == 'listed' then
        -- (0.12.0: kept from its character's last visit, core.lua's kept_view; up by its end)
        return 'Listed'
    elseif status == 'ended' then
        return tp.color.gray('Ended: sold, or back by mail')
    end
    return tp.color.gray('Not checked')
end

-- (0.6.2, the approved mockup: no Req or iLvl column, the item's tooltip says them; Item has their
-- room, for long names. Whether Forever's item tooltip shows the item level is Unknown until seen in
-- game. The numbers of the columns matter: SetSort below and the tests go by them.)
-- (2026-11-26, the polish pass: at about 2000 wide a row spread its facts over the screen, as the Deals
-- tab's did before its columns got a max: each column holds at its max past its share, so the figures stay
-- by the item, Item too since the second critique (the rest of the row empty at the right). No share
-- reaches its max at the smallest window: gui/auction_listing.lua, column_widths. A title is one line and
-- fits its column there; "for one" is in the tips.)
-- (2026-11-26, the final critique's issue 10: one alignment and one mark for what is missing in every
-- table: words at the left, money, counts and time at the right, no column centred; a cell with no value
-- holds MISSING, never "---", "?", "-", "none" or nothing. Qty, Time left and Status were centred.)
local MISSING = gui.MISSING or tp.color.gray('-')
M.MISSING = MISSING
-- an auction's try (core/tries.lua): its posting at the house it is up at, by its end where known
function M.try_of(record)
    return tries.of_auction(record.item_id, record.unit_buyout_price, record.ends_at, record.house or owned.house)
end
M.columns = {
    {
        title = 'Item',
        tip = 'What you are selling, in its quality color. Right-click a row to search for it. An orange bar at a row\'s left: the auction Cancel undercut takes next.',
        width = .33, -- (.285 until Cancel cost went, 0.10; .375 until Time left said minutes, 2026-12-07; .35 until Try, 2026-12-09)
        max = auction_listing.ITEM_MAX,
        init = auction_listing.item_column_init,
        -- (and the bar of the auction Cancel undercut takes next, on the row this cell is in: mark_row)
        fill = function(cell, record, ...)
            auction_listing.item_column_fill(cell, record, ...)
            mark_row(cell:GetParent())
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.name, b.name, desc)
        end,
    },
    {
        title = 'Status',
        tip = function()
            -- (0.12.0: the kept auctions, kept_view, by what each list said; no price check is theirs)
            if kept_shown then
                return 'As each character\'s last visit left it: Listed while it runs, Ended past its end (sold, or back by mail), Sold, Has a bid or Bid only. Refresh at the house compares prices.'
            end
            return 'After Refresh: Undercut, Tied, Lowest, Only one listed or Not checked; bait is ignored. "Lowest · could ask": the next asks a quarter more, and reposting there brings more than cancelling loses.'
        end,
        -- (with the room the Could ask column had, for the hint; less since 2026-11-26, which Cancel cost
        -- needed: its longest, "Lowest · could ask" and three coins, fits at the smallest window. Second since
        -- the final critique the same night: at the left, as words are, it stood against Cancel cost's amounts
        -- at the right of the column before it, "40c Undercut by 12s 50c"; beside the item it reads as what
        -- the auction needs, and the amounts end the row.)
        width = .27, -- (.25 until Cancel cost went, 0.10; .3 until Try, 2026-12-09)
        max = 300,
        fill = function(cell, record)
            cell.text:SetText(status_text(record))
        end,
        cmp = function(a, b, desc) -- (the order status_counts worked out: core.lua, status_rank)
            return sort_util.compare(status_rank(a), status_rank(b), desc)
        end,
    },
    {
        title = 'Qty',
        tip = 'How many are in this auction.',
        width = .05,
        max = 60,
        align = 'RIGHT',
        fill = function(cell, record)
            cell.text:SetText(record.count or 1)
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.count or 1, b.count or 1, desc)
        end,
    },
    -- (2026-12-09, the owner: "we need to communicate better to the user how many "failed auctions" / "resales" each item
    -- has gone through": core/tries.lua)
    {
        title = 'Try',
        tip = 'Which time this auction\'s units are up: 1st is their first posting. From the 3rd in orange: they came back twice before. A sold one says the try it sold on. From your post log and your mail.',
        width = .05,
        max = 60,
        align = 'RIGHT',
        fill = function(cell, record)
            local n = try_of(record)
            cell.text:SetText(n and tries.text(n, record.sale_status == 1) or MISSING)
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(try_of(a) or 0, try_of(b) or 0, desc)
        end,
    },
    {
        title = 'Time left',
        narrow = 'Time', -- (where the whole title does not fit: beside the side panel; gui/auction_listing.lua)
        tip = 'How long the auction still runs, to the minute where Trade Prince saw it posted; else the game\'s step, such as 12h: up to 12 hours. A dash: it has sold or ended.',
        width = .08, -- (.055 until it said minutes, 2026-12-07: "20h 12m" was cut beside the side panel)
        max = 90,
        align = 'RIGHT',
        -- (2026-12-07, the owner: "We should have the exact numbers right?": core/owned.lua, place_ends; a minute's tick
        -- redraws the rows, core.lua's on_update)
        -- (0.12.0: one kept from a past visit counts down from its end, else reads the step of the latest it ends; past it, ended)
        fill = function(cell, record)
            local gone = record.sale_status == 1 or owned.ended(record)
            local left = not gone and owned.seconds_left(record)
            cell.text:SetText(gone and MISSING or left and auction_listing.time_left_exact(left) or auction_listing.time_left(owned.step(record) or 0))
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.ends_order or 0, b.ends_order or 0, desc)
        end,
    },
    {
        title = 'Your price',
        tip = 'What you ask for one. A dash: no buyout, bids only.',
        width = .11,
        max = 130,
        align = 'RIGHT',
        fill = function(cell, record)
            local price = ceil(record.unit_buyout_price or 0)
            cell.text:SetText(price > 0 and auction_listing.money_text(cell, price) or MISSING) -- (two coins beside the side panel)
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.unit_buyout_price or 0, b.unit_buyout_price or 0, desc)
        end,
    },
    {
        title = 'Lowest other',
        max = 130,
        tip = 'The cheapest another seller asks for one after Refresh, bait left out (a few units at under half the rest\'s price). A dash: no other seller lists it, or not checked yet (Status says which).',
        width = .11,
        align = 'RIGHT',
        -- (no room taken by the kept auctions, kept_view: none is checked)
        no_data = function(record) return record.kept end,
        fill = function(cell, record)
            local _, _, lowest = auction_status(record)
            cell.text:SetText(lowest and auction_listing.money_text(cell, lowest) or MISSING)
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(select(3, auction_status(a)) or 0, select(3, auction_status(b)) or 0, desc)
        end,
    },
    -- (Cancel cost stood here until 0.10, item 20: "Cancel cost filled or gone". Most rows held the dash of a deposit not
    -- known, an auction not posted on the Sell tab: it went, and the sheet's Cancel says what a cancel loses, where the
    -- click is made)
    -- 0.12.0: whose auction it is, while the kept auctions of more than one character are listed (core.lua, kept_view and
    -- several); no room taken otherwise. Last, so the columns before it keep their numbers (SetSort, below).
    {
        title = 'Character',
        tip = 'Which of your characters has it up. Away from the auction house the table lists every character\'s auctions, as each one\'s last visit left them.',
        width = .13,
        max = 160,
        no_data = function(record) return not (record.kept and several) end,
        fill = function(cell, record)
            cell.text:SetText(record.owner or MISSING)
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.owner or '', b.owner or '', desc)
        end,
    },
}

listing = auction_listing.new(frame.listing, gui.TABLE_ROW, columns)
-- every auction on its own row, as in Blizzard's list. Folding other
-- prices of an item under one row hid them, and on Forever several posted items are several
-- identical auctions, which the Qty column showed as one.
listing.one_row_each = true
listing:SetSort(1, 2) -- (within status, by item; by column number: Item is the first, Status the second)
listing:Reset()
listing.alt_hint = 'Alt-click: cancel'
listing:SetHandler('OnClick', function(row, button)
	if IsAltKeyDown() and tp.account_data.action_shortcuts then
		if listing:GetSelection() and listing:GetSelection().record == row.record then
            cancel_button:Click()
		end
	elseif button == 'RightButton' then
		search_tab.find_item(row.record.item_id)
	end
end)
-- Cancel selected names the row as soon as it is selected, not up to a fifth of a second later
listing:SetHandler('OnSelectionChanged', function()
    if frame:IsShown() then
        update_controls()
    end
end)

-- The action row (gui.page_row 1): Refresh, then when prices were checked; at the right the two
-- cancels, one auction a click each: Cancel selected (the row selected in the list)
-- and Cancel undercut (the next auction another seller asks less than). Cancel undercut is the gold one
-- while it has an auction to cancel, the next step once Refresh found one; Cancel selected stays
-- quiet. Each control CONTROL_HEIGHT tall, on the row by its LEFT or RIGHT point.
M.action_row = gui.page_row(frame, 1)
-- (0.12.0) while the table lists the kept auctions (core.lua, kept_view) nothing here can act: away from the auction house
-- each control says it needs the house, as every faded control there does; at it, that it waits for the game's list
local function kept_note()
    if kept_shown then
        return gui.note(tp.away() and tp.NEEDS_HOUSE or 'Faded until the auction house lists your auctions.')
    end
end
do
    local btn = gui.button(action_row)
    btn:SetPoint('LEFT', action_row, 'LEFT', 0, 0) -- (the body's edge is the window's margin, gui.EDGE)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetWidth(110)
    -- (0.10, item 11: "Check prices" until then; Refresh is every read of the house but the Full scan, on every tab)
    btn:SetText('Refresh')
    btn:SetScript('OnClick', function() if not kept_shown then check_prices() end end)
    btn:SetMotionScriptsWhileDisabled(true)
    gui.set_primary(btn) -- the next step of this tab until one is undercut, when Cancel undercut is (update)
    gui.hint(btn, 'Refresh', 'Compares each of your auctions with what other sellers ask right now, about half a second an item. Nothing is cancelled or posted.', kept_note)
    check_button = btn
end
do
    local btn = gui.button(action_row)
    btn:SetPoint('RIGHT', action_row, 'RIGHT', 0, 0)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetWidth(150)
    btn:SetScript('OnClick', function() click_cancel_undercut() end)
    btn:SetMotionScriptsWhileDisabled(true)
    -- (red since 2026-12-01, what takes back: gui.set_tone, the owner's choice of the mockup's option D; faded to the
    -- quiet box until there is one to cancel)
    gui.set_tone(btn, 'undo')
    -- (2026-11-26, the final critique's issue 1: it said "The Undercut figure names it", a figure hidden
    -- by default)
    -- (what the cancel loses, said on the button until 0.10, item 20, and then nowhere before the click: the regression
    -- review of 2026-12-03. On mouse over, of the one the button was drawn for: drawn.next)
    gui.hint(btn, 'Cancel undercut', 'Cancels the next one another seller undercuts, one a click: named beside Refresh, its row marked orange.',
        function() return drawn.next and 'It loses ' .. loss_text(drawn.next) .. '.' end,
        gui.note('Faded until Refresh finds one, and a moment after it changes.'), kept_note,
        -- (the key the player bound to it, when there is one: 2026-11-26, the second critique's issue 6)
        function() local key = tp.bound_key('cancel_undercut') return key and gui.note('Key: ' .. key) end)
    -- exported for the Cancel undercut key (main.lua, KEY_ACTIONS)
    M.cancel_undercut_button = btn
end
-- Cancel shown, beside it (the owner, 2026-12-07: "sometimes we also want to cancel auctions that are not undercut, so add
-- the ability to do this as well"): every auction the table lists, from the top, whatever its status, one a click
-- (core.lua, next_shown). Show chooses which: a click on a figure (Runs out soon, Undercut), or All for every one.
do
    local btn = gui.button(action_row)
    btn:SetPoint('RIGHT', cancel_undercut_button, 'LEFT', -gui.GAP, 0)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetWidth(130)
    btn:SetScript('OnClick', function() click_cancel_shown() end)
    btn:SetMotionScriptsWhileDisabled(true)
    gui.set_tone(btn, 'undo')
    -- (within gui.HINT_WORDS with the next one named and the key: the long fuzz found it at 45 words, 2026-12-08; while the
    -- kept auctions are listed nothing is next, and kept_note says why it is faded)
    gui.hint(btn, 'Cancel shown', 'Cancels what the table lists, undercut or not, one a click. A figure, such as Runs out soon, narrows the list.',
        function() return drawn.shown and not kept_shown and 'Next: ' .. (drawn.shown.name or 'an auction') .. '; it loses ' .. loss_text(drawn.shown) .. '.' end,
        function() return not kept_shown and gui.note('Faded while none is listed.') end, kept_note,
        function() local key = tp.bound_key('cancel_shown') return key and gui.note('Key: ' .. key) end)
    -- exported for the Cancel shown key (main.lua, KEY_ACTIONS)
    M.cancel_shown_button = btn
end
-- The auction picked is cancelled in the sheet (gui/sheet.lua; 0.10, item 4: "Cancel selected" stood in this row until
-- then): Cancel across, under the sheet's head, the item back by mail (so posting it again is the Sell tab's, once it is
-- in the bags).
local action = CreateFrame('Frame', nil, frame)
action:SetHeight(gui.CONTROL_HEIGHT + 6)
action:Hide()
M.action = action
do
    local btn = gui.button(action)
    btn:SetPoint('TOPLEFT', action, 'TOPLEFT', 0, 0)
    btn:SetPoint('TOPRIGHT', action, 'TOPRIGHT', 0, 0)
    btn:SetHeight(gui.CONTROL_HEIGHT + 6)
    btn:SetWidth(120)
    btn:SetText('Cancel')
    gui.set_tone(btn, 'undo')
    btn:Disable()
    btn:SetScript('OnClick', function() click_cancel_selected() end)
    btn:SetMotionScriptsWhileDisabled(true)
    -- (Alt-click shown, 0.10, item 20: it was said only in a row's tooltip, and only while the setting was on)
    gui.hint(btn, 'Cancel', 'Cancels the auction picked; it comes back by mail. The button says what it loses.',
        gui.note('Faded until you pick one of yours still for sale.'), kept_note,
        function() return gui.note(tp.account_data.action_shortcuts and 'Alt-click on its row cancels it too.'
            or '/prince action shortcuts: then Alt-click on its row cancels it.') end)
    -- exported for the gamepad's Y (gamepad.lua)
    M.cancel_button = btn
end
do
    -- the state of Refresh and what it found, in white words after it (state_text): "Checked just now
    -- · 3 undercut · next: Greater Adept's Robe, 40s under yours", "Checking 3 of 12...", "Not checked yet";
    -- while a row is selected, what its status means. One line, all of it on mouse over (the tests measure
    -- that the longest stops short of the cancels at the smallest window).
    local label = gui.label(action_row, gui.ROW_FONT)
    gui.text_color(label, tp.color.text.enabled)
    label:SetPoint('LEFT', check_button, 'RIGHT', gui.TEXT_GAP, 0)
    label:SetPoint('RIGHT', cancel_shown_button, 'LEFT', -gui.TEXT_GAP, 0)
    label:SetJustifyH('LEFT')
    label:SetWordWrap(false)
    checked_label = label
    -- (0.12.0: while the kept auctions show, each character's: kept_lines)
    M.checked_hover = gui.hint_text(label, function() return kept_shown and 'Your characters' or 'Refresh' end, function()
        if kept_shown then
            return kept_lines()
        end
        local text = label:GetText()
        return text ~= '' and text or nil
    end, function()
        return gui.note(kept_shown and 'As each one\'s last visit to the auction house left them.'
            or 'What Refresh found, and the auction Cancel undercut takes next; while a row is selected, what its status means.')
    end)
end

-- (no line between the two rows since 2026-11-26, the second critique's issue 3: the title bar ends in a
-- hairline, and a tab's two rows go together under it)

-- the steps of time left Runs out soon counts (core/owned.lua, count), in the Time Left column's
-- words as the game gives them: "2h" and "12h" on Forever (Seen 2026-11-24, util/info.lua)
local SOON, LATER = info.time_left_label(info.SOON_STEP), info.time_left_label(owned.WITHIN_STEP)

-- No filter row since 0.10 (items 12 and 13; tp.tab's rows): Show, which of your auctions the table lists (All,
-- Undercut, Runs out soon, Sold), stood there until the figures of the same names did it (a click on one, below).

-- The key figures (gui.figures), at the top of the content, each saying on mouse over what it means; the
-- table under them. Since 2026-11-26 (the critique of the window) as wide as each other and without
-- icons: Undercut was three tiles wide only to hold an item's name in its note, which is now shortened
-- (short_name; the tip has it whole), and "Tied · Lowest" is Cheapest, numbers first. The tests count
-- that each one's longest words fit at the smallest window. Since 0.10 (item 12) Undercut, Runs out soon and Sold
-- filter the table: a click lists only theirs (core.lua, show), again all of them (gui.figures, spec.filter).
do
    local row = gui.figures(frame, {
        {title = 'Listed for', tip = function()
            local worth = status_counts().worth
            if kept_shown then
                return 'What every character\'s auctions still up ask in all, as each one\'s last visit left them: exactly ' .. money.to_string(worth, true)
                    .. ', each one\'s buyout, or its bid. Under it: how many are up.'
            end
            return 'What your auctions still up ask in all, exactly ' .. money.to_string(worth, true) .. ': each one\'s buyout, or its bid. After the '
                .. outcomes.cut_text() .. ' cut: ' .. money.to_string(outcomes.after_cut(worth), true) .. '. Under it: how many are up.'
        end},
        {title = 'Undercut', filter = 'undercut', tip = function()
            if kept_shown then
                return KEPT_UNCHECKED
            end
            local text = 'How many of your auctions another seller asks less for, after Refresh (bait not counted). Under it: the one Cancel undercut takes next.'
            local record = next_undercut()
            if record then
                local _, _, lowest = auction_status(record)
                text = text .. '\n\nNext: ' .. record.name .. ', yours ' .. money.to_string(ceil(record.unit_buyout_price), true) .. ', lowest ' .. money.to_string(lowest, true) .. '.'
            end
            return text
        end},
        {title = 'Cheapest', tip = function()
            if kept_shown then
                return KEPT_UNCHECKED
            end
            local counts = status_counts()
            return 'How many of your auctions ask the lowest price after Refresh: alone (Lowest) or tied with another seller (Tied). Under it: how many are tied, and how many could ask more.'
                .. (counts.could_ask == 1 and '\n\nIt could ask ' .. money.to_string(counts.ask, true) .. '.' or '')
        end},
        {title = 'Runs out soon', filter = 'soon', tip = 'How many of your auctions still up have under ' .. SOON .. ' left: the two shortest steps of the Time Left column. '
            .. 'Under it: how many end within ' .. LATER .. ', these with them.'},
        {title = 'Sold, in the mail', filter = 'sold', tip = function()
            return 'How many of your auctions sold; their money comes by mail. Under it: what they bring after the '
                .. outcomes.cut_text() .. ' cut, exactly ' .. money.to_string(status_counts().sold_money, true) .. '.'
        end},
    }, {filter = function() return show ~= 'all' and show or nil end, set_filter = function(key) set_show(key or 'all') end})
    row:SetPoint('TOPLEFT', tp.frame.content, 'TOPLEFT', 0, 0)
    row:SetPoint('TOPRIGHT', tp.frame.content, 'TOPRIGHT', 0, 0)
    M.figures = row
    M.listed_figure = row.tiles[1]
    M.undercut_figure = row.tiles[2]
    M.cheapest_figure = row.tiles[3]
    M.soon_figure = row.tiles[4]
    M.sold_figure = row.tiles[5]
end
-- the figures expanded or compact by their toggle at their right end (gui.figures_toggle, 2026-12-02)
M.figures_toggle = gui.figures_toggle(figures, {{frame.listing, 'TOPLEFT'}}, 'Auctions')

-- the sheet (gui/sheet.lua) beside the table, as high as it, from the table's top (the table is a panel of its own, so
-- the sheet gets one too, shown while an auction is picked): what is listed of its item now, with your own in it
sheet.pane_host('auctions', {watch = frame, top = {figures_toggle.top, 'TOPRIGHT', 0, 0}, table = frame.listing, listing = listing, own = true,
    action = action, action_height = function() return gui.CONTROL_HEIGHT + 6 end, list = listing, full_columns = {'Item', 'Status'}})

-- an empty list says what will appear in it (show_words, when the table lists them)
M.empty_label = gui.empty_label(frame.listing)
-- (0.12.0: the Undercut and Cheapest figures while the kept auctions show, core.lua's kept_view: no check is theirs)
KEPT_UNCHECKED = 'Checked at the auction house, where Refresh compares your auctions with what other sellers ask. A dash: not known here.'

-- what the table lists by its figure (Show), in words: an empty one what will appear in it, and the figure picked
-- (core.lua, view; when the table is made, never for a frame). How many it lists of how many said it until 0.10: the
-- figure picked says it now.
local EMPTY = {
    all = 'No auctions. What you post on the Sell tab shows here, with whether another seller has undercut it.',
    -- (0.12.0: the kept auctions, core.lua's kept_view)
    kept = 'No auctions known. What each of your characters has up shows here once it has opened the auction house.',
    undercut = 'None undercut. Your auctions another seller asks less for show here once Refresh has read them.',
    soon = 'None runs out soon. Your auctions with under ' .. SOON .. ' left show here.',
    sold = 'None sold. Your auctions that sell show here while their money is on its way by mail.',
}
function M.show_words(kept, total)
    empty_label:SetText(kept > 0 and '' or total == 0 and (kept_shown and EMPTY.kept or EMPTY.all) or EMPTY[show] or EMPTY.all)
    figures:light_filter()
end
listing.view_filter = function(_, records) return view(records) end

-- The longest name the Undercut figure's note holds whole at the smallest window ("next: " and it; the
-- tests count it): a longer one is cut at a letter (not inside one) and ends in "...". Its tip has it whole.
NEXT_LETTERS = 22
function M.short_name(name)
    return tp.short_text(name, NEXT_LETTERS) -- (one way for every tab: util.lua)
end

-- The five figures, from the counts (status_counts) and the auction Cancel undercut takes next. Drawn
-- when either is another than last drawn (update_controls; figured: what was drawn), and a tile touches
-- its texts only when they change. Amounts in a note in white, in at most two coins (money.to_short;
-- the tip has them exactly). Listed for in two coins with how many are up, after the cut in its tip;
-- Undercut's count in orange, a call to act (red is for money lost); Cheapest the auctions at the lowest
-- price, the price of the one that could ask more in its tip, as each row's Status says it; Sold's
-- money in the mail alone, its title saying where it is.
local figured = {}
function M.update_figures(counts, next)
    figured.counts, figured.next = counts, next
    local white = tp.color.text.enabled
    local worth, up = counts.worth, counts.up
    listed_figure:set(money.to_short(worth), tp.count_text(up, 'auction') .. ' up')
    local undercut, unchecked = counts.undercut or 0, counts.unchecked or 0
    undercut_figure:set(undercut > 0 and tp.color.orange(undercut) or '0',
        undercut > 0 and 'another seller asks less'
        or unchecked > 0 and tp.color.orange(unchecked .. ' not checked') or '')
    local tied, could = counts.tied or 0, counts.could_ask
    cheapest_figure:set(tostring(tied + (counts.lowest or 0)),
        tied > 0 and could > 0 and tied .. ' tied · ' .. could .. ' could ask more'
        or tied > 0 and tied .. ' tied' or could > 0 and could .. ' could ask more' or '')
    if kept_shown then
        -- (0.12.0: the kept auctions, core.lua's kept_view: no check is theirs, so neither is known; a 0 would say none)
        undercut_figure:set(MISSING, 'checked at the house')
        cheapest_figure:set(MISSING, 'checked at the house')
    end
    soon_figure:set(counts.soon > 0 and tp.color.orange(counts.soon) or '0', counts.within > 0 and counts.within .. ' within ' .. LATER or '')
    local sold = counts.sold or 0
    sold_figure:set(tostring(sold), sold > 0 and money.to_short(counts.sold_money, white) or '')
end

-- What the selected auction's status means, one line in the action row in place of the state (state_text):
-- short, as the room between Refresh and the cancels is at the smallest window with Cancel selected
-- naming its loss (the tests measure the longest). Until 2026-11-26 (the final critique's issue 2) it stood
-- in the bar under the table, where its second line ran into the window's foot ("...then post it /
-- again."); what cancelling loses is on Cancel selected beside it, so it is not said again here. Amounts
-- a price to type in whole, the rest in two coins (money.to_short). '' where there is nothing to say.
function M.selection_text(record)
    local status, amount, lowest = auction_status(record)
    if status == 'undercut' then
        return 'Another seller asks ' .. money.to_short(lowest) .. ', ' .. money.to_short(amount) .. ' under yours: cancel and repost.'
    elseif status == 'tied' then
        return 'Others list it at your price.'
    elseif status == 'lowest' then
        local ask, above, basis, rule = repost_price(record)
        local bait, units = bait_under(record)
        if ask then
            -- (the Status cell says "could ask" alone: the bait is said here)
            local repost = 'you could repost at ' .. money.to_string(ask, true)
            if above then
                return (bait and 'Bait at ' .. money.to_string(bait, true) .. ' not counted; the next' or 'The next') .. ' asks '
                    .. money.to_string(above, true) .. ': ' .. repost .. (rule == 'cap' and ', ' .. post_price.paid_words() .. '.'
                        or ', ' .. post_price.under_words() .. ' it.')
            end
            return 'None above yours: ' .. repost .. (basis == 'usual' and ', the usual price.' or ', ' .. post_price.paid_words() .. '.')
        elseif bait then
            return 'Yours is the cheapest but for bait: ' .. units .. ' at ' .. money.to_string(bait, true) .. ', not counted.'
        end
        return lowest and 'Yours is the cheapest.' or 'No other seller lists it.'
    elseif status == 'sold' then
        -- the money comes by mail after a sale; how soon is not known on Forever (experiment E1;
        -- about an hour, Outside), so this does not say it is there already
        return 'Sold. The money comes by mail.'
    elseif status == 'cancelled' then
        return 'Cancelled. It comes back by mail.'
    elseif status == 'cancelling' then
        return 'Waiting for the auction house to confirm the cancel.'
    elseif status == 'bid' then
        return 'Someone has bid on it.'
    elseif status == 'no buyout' then
        return 'Bid only: no buyout to compare.'
    elseif status == 'unchecked' then
        return 'Press Refresh to compare it with other sellers.'
    end
    return ''
end

-- Trade Prince (2026-11-26, the final critique's issue 1, P1: with the figures hidden, as by default, nothing
-- named the auction Cancel undercut cancels next; in the run uat-cancel it cancelled Greater Adept's Robe
-- while its button read only "Cancel undercut (3) for its deposit"). The line beside Refresh: its
-- state, then what it found, numbers first, the next one's name shortened as the Undercut figure has it
-- (short_name; whole on mouse over) and in its quality color, the amount in two coins:
--   "Checked just now · 3 undercut · next: Greater Adept's Robe, 40s under yours"
--   "Checked 2m ago · 3 undercut, not in the list" (another figure picked)
--   "Checked just now · none undercut: yours are the cheapest on 6 of 6" (of the auctions up)
--   "Checking 3 of 12...", "Checking, 5 read...", "Not checked yet"
-- While a row is selected, what its status means (selection_text) in its place, unless a check runs.
-- variant: 1 all of it; 2 the next one without its amount; 3 that without when it was checked (the line
-- shortened in game where it does not fit: update_controls).
local SEP = ' · '
function M.state_text(counts, next, record, variant)
    if kept_shown then
        return kept_text(variant)
    end
    -- (2026-12-02) the game's list still coming in, with no whole one before it: what is in so far (core/owned.lua)
    if owned.reading then
        return format('%d of your auctions read, more coming from the auction house...', #owned.records)
    end
    if checking then
        return checking.total and format('Checking %d of %d...', checking.done, checking.total)
            or format('Checking, %d read...', checking.done)
    end
    local said = record and selection_text(record)
    if said and said ~= '' then
        return said
    elseif not checked_at then
        return 'Not checked yet'
    end
    local text = (variant or 1) < 3 and 'Checked ' .. search_tab.time_ago(checked_at) .. SEP or ''
    local undercut = counts.undercut or 0
    if undercut > 0 then
        -- (how many is the Undercut figure's and the button's, since 0.10, item 20: "Undercut was said four times";
        -- here only which one Cancel undercut takes next)
        if not next then
            return text .. 'the undercut ones are not in the list'
        end
        text = text .. tp.color.orange('next to cancel')
        local _, amount = auction_status(next)
        return text .. ': ' .. tp.quality_text(short_name(next.name), next.quality)
            .. ((variant or 1) < 2 and amount and ', ' .. money.to_short(amount) .. ' under yours' or '')
    end
    -- (the delight: what a check that found nothing to do says, in numbers)
    local cheapest = (counts.lowest or 0) + (counts.tied or 0)
    if cheapest > 0 then
        return text .. format('none undercut: yours are the cheapest on %d of %d', cheapest, max(cheapest, counts.up or 0))
    end
    return (gsub(text, SEP .. '$', ''))
end

-- Trade Prince 0.12.0: the line beside Refresh while the table lists the kept auctions (core.lua, kept_view): as of when,
-- and when the next ends (each character's next_end: core/owned.lua, kept_records). The owner, 2026-12-08, of TSM: it
-- "always and instantly gives the user an overview of open auctions and their exact duration and expiration".
--   "As of each character's last visit, the oldest 3h ago · the next ends in 1h 12m"
--   "As of Bæver Guld's last visit, 3h ago · the next ends in 1h 12m"
--   at the house before the game has listed this character's: "Until the house lists yours: as of ..."
-- variant: 1 all of it; 2 without the next end; 3 without how long ago (shortened where it does not fit: update_controls)
local function next_end(characters, now)
    local soonest
    for _, c in ipairs(characters) do
        if c.next_end and c.next_end > now then
            soonest = min(soonest or c.next_end, c.next_end)
        end
    end
    return soonest
end
function M.kept_text(variant)
    local characters, now = kept_characters, time()
    variant = variant or 1
    if #characters == 0 then
        return ''
    end
    local text
    if #characters == 1 then
        text = 'As of ' .. characters[1].who .. '\'s last visit' .. (variant < 3 and ', ' .. search_tab.time_ago(characters[1].time) or '')
    else
        local oldest
        for _, c in ipairs(characters) do
            oldest = min(oldest or c.time, c.time)
        end
        text = 'As of each character\'s last visit' .. (variant < 3 and ', the oldest ' .. search_tab.time_ago(oldest) or '')
    end
    local soonest = variant < 2 and next_end(characters, now)
    if soonest then
        text = text .. SEP .. 'the next ends in ' .. auction_listing.time_left_exact(soonest - now)
    end
    return tp.away() and text or 'Until the house lists yours: ' .. gsub(text, '^A', 'a')
end
-- each character's, for the line's mouse over: "Bæver Guld: 5 up, the next in 1h 12m (3h ago)", "Bæver Bank: none up
-- (5m ago, Blackwater AH)"
function M.kept_lines()
    local lines, now = {}, time()
    for _, c in ipairs(kept_characters) do
        local soonest = next_end({c}, now)
        tinsert(lines, c.who .. ': ' .. (c.up > 0 and c.up .. ' up' or 'none up') .. (soonest and ', the next in ' .. auction_listing.time_left_exact(soonest - now) or '')
            .. ' (' .. search_tab.time_ago(c.time) .. (c.house == 'neutral' and ', ' .. outcomes.house_words('neutral') or '') .. ')')
    end
    return lines[1] and table.concat(lines, '\n') or nil
end

-- The bar of the auction Cancel undercut takes next (2026-11-26, the final critique's issue 1): 2 px at its
-- row's left, the selection bar's shape (gui.row_selection) in the caution color, over the selection's
-- while that row is selected too. Made the first time a row needs it; shown or hidden only when that
-- changes: a row drawn for another record (the Item column's fill), or the next one changed (mark_next).
marked = nil -- the record it is on
function M.mark_row(row)
    if not row then return end
    local on = marked ~= nil and row.record == marked
    if on == (row.next_bar_on or false) then
        return
    end
    if not row.next_bar then
        local bar = row:CreateTexture(nil, 'BORDER', nil, 1)
        bar:SetPoint('TOPLEFT')
        bar:SetPoint('BOTTOMLEFT')
        gui.hairline(bar, 'width', 2)
        gui.texture_color(bar, tp.color.orange)
        row.next_bar = bar
    end
    row.next_bar_on = on
    if on then row.next_bar:Show() else row.next_bar:Hide() end
end
function M.mark_next(record)
    marked = record
    for _, row in ipairs(listing.rows or empty) do
        mark_row(row)
    end
end

-- What each cancel button was drawn for: the auction its words name and the words. A click does only
-- what its button shows: when the auction it would cancel now, or what cancelling it loses, is not
-- what was drawn, the click draws the buttons again and sends nothing (the buttons are drawn five
-- times a second; CLAUDE.md: a button's label and its click come from the same moment). next_at: when
-- the auction Cancel undercut takes was named (drawn.next changed).
M.drawn = {}

-- Trade Prince (2026-11-26, the final critique's issue 1): after the next one changes (a cancel sent, a
-- check done, Show chosen), Cancel undercut is faded and takes no click for HOLD_SECONDS, the buy bar's
-- hold after a purchase (gui/buy_bar.lua): a quick second click, or a double click, would cancel an
-- auction the line and the bar named for no time at all. (gui.HOLD_SECONDS once the shared one is there.)
HOLD_SECONDS = gui.HOLD_SECONDS or buy_bar.HOLD_SECONDS
function M.undercut_held()
    return GetTime() - (drawn.next_at or -HOLD_SECONDS) < HOLD_SECONDS
end
-- the same for Cancel shown, after the first auction it takes changes (drawn.shown_at)
function M.shown_held()
    return GetTime() - (drawn.shown_at or -HOLD_SECONDS) < HOLD_SECONDS
end

-- the auction Cancel selected cancels: the one selected, while it is yours and for sale
local function selected_target()
    local selection = listing:GetSelection()
    local record = selection and selection.record
    if record and record.sale_status == 0 and not record.kept and record.auction_id and not cancelled[record.auction_id]
        and not cancelling[record.auction_id] and C_AuctionHouse.CanCancelAuction(record.auction_id) then
        return record
    end
end

local function selected_words(record)
    return record and 'Cancel for ' .. loss_text(record) or 'Cancel'
end

-- (0.10, item 20: '"Cancel undercut (7) for its deposit" read as one or seven': it says the one it cancels, of how many)
local function undercut_words(next, undercut)
    return undercut > 1 and format('Cancel 1 of %d undercut', undercut) or undercut == 1 and 'Cancel the undercut one' or 'Cancel undercut'
end

local function shown_words(n)
    return n > 1 and format('Cancel 1 of %d shown', n) or n == 1 and 'Cancel the one shown' or 'Cancel shown'
end

-- one click, one auction: the selected one, as its button names it
function M.click_cancel_selected()
    local record = selected_target()
    if record and record == drawn.selected and selected_words(record) == drawn.selected_words then
        cancel_auction(record)
    end
    update_controls()
end

-- one click, one auction: the next undercut one, as the button and the line beside Refresh name it,
-- once it has been named for HOLD_SECONDS
function M.click_cancel_undercut()
    local record = next_undercut()
    if record and record == drawn.next and not undercut_held() and undercut_words(record, status_counts().undercut or 0) == drawn.undercut_words then
        cancel_next_undercut(record)
    end
    update_controls()
end

-- one click, one auction: the first the table lists that can be cancelled, as the button names it, once it has been the
-- first for HOLD_SECONDS
function M.click_cancel_shown()
    local record, n = next_shown()
    if record and record == drawn.shown and not shown_held() and shown_words(n) == drawn.shown_words then
        cancel_auction(record)
    end
    update_controls()
end

do
    local last = {}
    local function set(widget, key, text, min_width)
        if last[key] ~= text then
            last[key] = text
            widget:SetText(text)
            if min_width then -- a button, as wide as its words at least (gui.least_width)
                widget:SetWidth(min_width)
            end
        end
    end
    -- What the state line was made from: it is made again only when one of these changed (it is asked
    -- five times a second), then shortened where it does not fit (in game: nothing measures words in the
    -- tests' fakes)
    local stated = {}
    local function state(counts, next, record)
        local done, total, ago = checking and checking.done, checking and checking.total, checked_at and floor((time() - checked_at) / 60)
        local coins = money.coin_icons()
        local s = stated
        local reading = owned.reading and owned.version
        -- (the kept auctions' line, kept_text: made again as they are made again and as a minute turns)
        local kept, minute = kept_shown and kept_characters, kept_shown and floor(time() / 60)
        if s.made and s.done == done and s.total == total and s.checked_at == checked_at and s.ago == ago and s.counts == counts
            and s.next == next and s.record == record and s.coins == coins and s.reading == reading and s.kept == kept and s.minute == minute then
            return
        end
        s.made, s.done, s.total, s.checked_at, s.ago, s.counts, s.next, s.record, s.coins, s.reading = true, done, total, checked_at, ago, counts, next, record, coins, reading
        s.kept, s.minute = kept, minute
        for variant = 1, 3 do
            set(checked_label, 'checked', state_text(counts, next, record, variant))
            local room = checked_label:GetWidth() or 0
            if room <= 0 or gui.text_width(checked_label) <= room then
                break
            end
        end
    end
    -- called a few times a second; widgets are only touched when their text changes
    function M.update_controls()
        local counts = status_counts()
        local selection = listing:GetSelection()
        local record = selection and selection.record
        -- Refresh faded while the table lists the kept auctions (0.12.0, core.lua's kept_view; kept_note says why)
        local can_check = not kept_shown
        if last.can_check ~= can_check then
            last.can_check = can_check
            if can_check then check_button:Enable() else check_button:Disable() end
        end

        local next = next_undercut()
        if next ~= drawn.next then
            -- another auction named now: Cancel undercut waits HOLD_SECONDS. (The same one read again, a new
            -- record every REFRESH_SECONDS, core.lua, is not another: it faded every ten seconds.)
            if (next and next.auction_id) ~= (drawn.next and drawn.next.auction_id) then
                drawn.next_at = GetTime()
            end
            mark_next(next)
        end
        local undercut = counts.undercut or 0
        -- the one it cancels, of how many (what cancelling it loses is on its mouse over)
        local words = undercut_words(next, undercut)
        drawn.next, drawn.undercut_words = next, words
        set(cancel_undercut_button, 'cancel', words, 150)
        tp.set_tab_count('Auctions', undercut, tp.color.orange) -- undercut auctions on the tab, in the caution color: a call to act
        -- the figures, the Undercut one naming the auction the button was just drawn for
        if counts ~= figured.counts or next ~= figured.next then
            update_figures(counts, next)
        end
        local can_next = next ~= nil
        if last.can_next ~= can_next then
            last.can_next = can_next
            -- one lit button, the next step (CLAUDE.md): Cancel undercut while it has one to cancel (red, a cancel, since
            -- 2026-12-01: gui.set_tone), else Refresh (0.6.1: both were red at once)
            if can_next then
                gui.set_tone(cancel_undercut_button, 'undo')
                gui.set_default(check_button)
            else
                gui.set_tone(cancel_undercut_button, 'undo')
                gui.set_primary(check_button)
            end
        end
        local ready = can_next and not undercut_held()
        if last.ready ~= ready then
            last.ready = ready
            if ready then cancel_undercut_button:Enable() else cancel_undercut_button:Disable() end
        end
        if can_next and not ready then
            -- (drawn again the moment the hold is over, not up to a fifth of a second after: core.lua, on_update)
            next_controls = min(next_controls or 0, drawn.next_at + HOLD_SECONDS)
        end

        -- Cancel shown: the first the table lists, of how many; held a moment after that one changes, as Cancel undercut
        local shown, shown_count = next_shown()
        if (shown and shown.auction_id) ~= (drawn.shown and drawn.shown.auction_id) then
            drawn.shown_at = GetTime()
        end
        words = shown_words(shown_count)
        drawn.shown, drawn.shown_words = shown, words
        set(cancel_shown_button, 'cancel_shown', words, 130)
        local shown_ready = shown ~= nil and not shown_held()
        if last.shown_ready ~= shown_ready then
            last.shown_ready = shown_ready
            if shown_ready then cancel_shown_button:Enable() else cancel_shown_button:Disable() end
        end
        if shown and not shown_ready then
            next_controls = min(next_controls or 0, drawn.shown_at + HOLD_SECONDS)
        end

        local target = selected_target()
        local can_cancel = target ~= nil
        words = selected_words(target)
        drawn.selected, drawn.selected_words = target, words
        set(cancel_button, 'cancel_one', words, 120)
        if last.can_cancel ~= can_cancel then
            last.can_cancel = can_cancel
            if can_cancel then cancel_button:Enable() else cancel_button:Disable() end
        end
        -- the state line last: its room is what the cancels just drawn leave it
        state(counts, next, record)
    end
end
