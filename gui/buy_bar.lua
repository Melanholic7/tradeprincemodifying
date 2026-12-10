select(2, ...) 'tp.gui.buy_bar'

local tp = require 'tp'
local gui = require 'tp.gui'
local money = require 'tp.util.money'
local guard = require 'tp.core.guard' -- (0.10.0: the gold kept back, Confirm above and the dry run)

-- The buy controls: what the sheet acts with on the Deals and Search tabs (gui/sheet.lua; 0.10, item 4: a bar under
-- each table until then, which said the price in three places and the gain in none, about 600 from the verdict).
-- They buy whatever is picked, under its verdict and its sum.
--
-- Commodities (stackable trade goods) cannot be bought by row on Forever: whichever row is
-- selected, the game sells the cheapest units first. So for them the bar offers quantities sized
-- to the item's stack (e.g. 1, 5, 10, 20), each showing what it costs, plus a Quantity box that
-- always holds the number being bought:
--   1. Buy asks the server for the real price (the click the game needs to start a purchase)
--   2. a server price at or below the cost on the button is bought at once (0.8.2.1 build 7,
--      players did not like the Confirm click; it added no safety, see below), or, with
--      "Confirm before buying" on (0.8.2.2), shown on a Confirm button that a second click presses
--   3. a server price above the shown cost is cancelled and the item's listings are re-read
-- The bar starts at 1: it started at a full stack, and with one click
-- buying, players bought far more than they meant to.
-- Why no Confirm: the safety is step 3, a check Trade Prince makes on the server's price before paying,
-- not the second click. The game needs a click to ask for the price (StartCommoditiesPurchase is
-- restricted) but not to confirm it (ConfirmCommoditiesPurchase is not: Blizzard's generated
-- documentation, branch forever), so the confirm is sent when the price arrives.
--
-- Items (gear, bags, ...) are bought one at a time at the price shown on the button, as in
-- Classic aux; a Bid button appears when the auction takes bids. With "Confirm before buying" on,
-- Buy turns into Confirm (and Cancel) and a second click buys.
--
-- After any purchase Buy stays faded for HOLD_SECONDS (0.8.2.2, : "sometimes
-- getting double buys"). The likely cause (from the code, not seen in game): players used to Buy,
-- then Confirm click twice; once the first click's purchase is done, the second finds Buy lit
-- again and buys a second time.
--
-- Held to your gold (0.7, item 14, built in 0.10.0; core/guard.lua): a buy never spends the gold kept back (Buy faded,
-- the lines saying why), and one whose total is over Confirm above asks first in a popup, whose Buy is the one more
-- click (ask_first). With the dry run on, a click goes as far as the request and says what it would have bought.

-- Under the sum, top to bottom: the quantities and the Quantity box on one row (a trade good: CONTROL_HEIGHT), Buy
-- across (BUY_HEIGHT; Bid or Cancel at its right when there is one), and two lines of LINE under it: what a click buys,
-- or what happened. A note or a message alone: the two lines. height() says how high; the sheet asks it as it lays out
-- (height_changed, set by the sheet, when that changes).
M.BUY_HEIGHT = 30
M.LINE = 16
M.LINES_GAP = 4
-- Buy has the primary look, Confirm its own (both the accent's fill since
-- 2026-11-26: the words say which); the quantity box's edge lighter under the mouse or while typed in
local ACCENT = 'primary'
local CONFIRM = 'confirm'
-- Trade Prince (2026-11-26, the critique's issue 5: green and red are for money made and lost): what the
-- second line says in color. Nothing bought, a price gone up, no answer yet: the caution orange, a call to
-- look (no money was lost: nothing was bought). A purchase made, a price waiting on Confirm: white, a
-- state in words (they were green, and money spent is not money made).
local CAUTION, SAID = tp.color.orange, tp.color.text.enabled

local NONE, COMMODITY, ITEM = tp.enum(3)
local IDLE, QUOTING, QUOTED, BUYING = tp.enum(4)

-- a quarter second since 0.8.2.2 build 3 (1 in build 1, half a second in build 2, which a tester
-- found "still feels too long"). A habitual second click mostly lands while the purchase is still on
-- its way, when Buy is faded anyway; the rest only covers the moment just after it is done.
M.HOLD_SECONDS = .25
local hold_until = 0
-- Trade Prince (2026-11-26, the final critique's issue 12 and DaylightUI's 10): the quote's time left on Confirm
-- (" · 8s") from QUOTE_WARN seconds left (C_AuctionHouse.GetQuoteDurationRemaining), so a price about to run out
-- is seen before the click; Confirm is only there with "Confirm before buying" on
M.QUOTE_WARN = 10
-- an orange caution on the second line when the dearest unit of a purchase costs this many times the cheapest
M.CAUTION_RATIO = 1.5
-- gear waiting for its Confirm click (0.8.2.2): the record and the price the Confirm button shows
local item_confirm
-- the item a "Bought" message is about: it stays when the next auction of that item is selected
local message_item

local mode = NONE
local state = IDLE
local current
-- what the buttons show right now. The
-- bar's texts are drawn ten times a second, and a click acted on the selection as it was at the
-- click: for up to a tenth of a second after the selection (or a price) changed, Buy could show
-- one price and buy at another. A click now only does what its button shows; when the two differ,
-- the bar is drawn again and nothing is sent.
local shown = {}
local update -- draws the bar (defined below, with the shared part)
local listener_ids = {}
local t0
local message, message_color, message_until

local bar, quantity_label, chips, other_input, line1, line2, cancel_button, bid_button, primary_button

-- helpers

local function wipe_shown()
    for k in pairs(shown) do shown[k] = nil end
end

local function kill_listeners()
    for _, id in ipairs(listener_ids) do
        tp.kill_listener(id)
    end
    listener_ids = {}
end

local function listen(event, f)
    tinsert(listener_ids, tp.event_listener(event, f))
end

local function show_message(text, color, seconds)
    message, message_color = text, color or tp.color.text.enabled
    message_until = GetTime() + (seconds or 6)
    message_item = nil
end

-- "Confirm before buying" (Settings, /prince buy confirm), off unless the player turns it on
local function confirm_wanted()
    return tp.account_data and tp.account_data.buy_confirm and true or false
end

local function held()
    return GetTime() < hold_until
end

-- A Confirm click counts only HOLD_SECONDS after the total on the Confirm button last changed (the final
-- critique's issue 2: a click meant for Buy, or a habit's second click, landed on a Confirm that had just
-- appeared or just changed its price). Changed: when Confirm appears (from nothing) and when the game sends
-- another price while it waits. Until then Confirm is faded and a click on it sends nothing (primary_click).
-- show_confirm(total) as Confirm is drawn, show_confirm(nil) when it is not.
local confirm_total, confirm_since = nil, 0
local function show_confirm(total)
    if total ~= confirm_total then
        confirm_total, confirm_since = total, GetTime()
    end
end
local function confirm_held()
    return confirm_total == nil or GetTime() - confirm_since < HOLD_SECONDS
end
M.confirm_held = confirm_held

-- Confirm above (Settings; core/guard.lua, asks_first): a buy whose total is over it asks first, in the addon's own
-- popup (tp.show_popup), and its Buy is the one more click. What it asks about is kept (asking: the item, how many and
-- the total for a trade good; the auction and its price for gear), and its Buy buys only that: the bar must still show
-- it, idle, within your gold (accept_ask), else nothing is sent and the bar says so. Its Buy is the click the game
-- needs (StartCommoditiesPurchase, PlaceBid: a hardware event, the popup's button's own click). No hold as Confirm's
-- (confirm_held): the popup's Buy stands apart from the bar's, in the window's middle, so a second click meant for
-- the bar's cannot land on it, and the pad's focus starts on its Cancel (gamepad.lua, show_popup). While it asks, Buy
-- is faded and its keys do nothing.
local asking
local accept_ask -- (defined with the clicks, below)
local function drop_ask()
    if asking then
        asking = nil
        tp.hide_popup('BUY_ABOVE')
    end
end
tp.popups.BUY_ABOVE = {
    text = 'Buy %s?\nIt is over your Confirm above, %s.',
    button1 = 'Buy',
    button2 = CANCEL,
    primary = true,
    OnAccept = function() accept_ask() end,
    -- (Cancel, Escape, or another popup over it: nothing bought, and the bar as it was)
    OnHide = function()
        if asking then
            asking = nil
            update()
        end
    end,
}

-- Trade Prince (2026-11-26, the delight pass): the second line once a purchase went through. What the tab
-- that offered it expects of it, from its outlook(units, paid): the Deals tab's "Good 86 · expected +1g 10s",
-- its tag and Trust and what the units bought should make after the cut, as Results later holds against
-- what they made. Else, and on the Search tab, where it went.
-- Trade Prince (2026-11-26, the final critique's delight: "Sell it" after a buy): the Deals tab's line is "Good 88 ·
-- post at 115g for +49g 25s", and where the Sell tab can open on what was bought (it is in the bags: tp.sell_waiting,
-- frame.lua), a "Sell it" link after it (sell_link): one click opens the Sell tab on it at the price its deal named.
-- Nothing is posted: Post stays the player's click there.
MAILBOX = 'On the way to your mailbox'
local function bought_line(params, units, paid)
    return params and params.outlook and params.outlook(units, paid) or MAILBOX
end

-- a purchase went through: say so, and keep Buy faded for a moment against a second click. item_id: what was
-- bought, when the tab that offered it said what it expects of it (a Deals purchase): "Sell it" may follow
local function bought_message(text1, text2, item_name, item_id, short)
    show_message({text1, text2, offer = item_id, short = short}, SAID)
    message_item = item_name or current and current.name
    hold_until = GetTime() + HOLD_SECONDS
end

-- runs up to ten times a second; the look is only redrawn when it or the button's state changed
local function style_button(button, look, enabled)
    enabled = enabled and true or false
    if button.tp_look == look and button.tp_shown_enabled == enabled then return end
    button.tp_shown_enabled = enabled
    if enabled then button:Enable() else button:Disable() end
    -- painted whenever the look changes: Enable and Disable repaint only when the button's state
    -- changes, so Confirm, then Cancel kept the Confirm green on a Buy button
    gui.apply_look(button, look)
end

-- Money for button labels: the game's coin icons, as every amount (money.to_string); the label's own
-- color is kept for the numbers. (0.5 wrote them plain, as its coloured letters vanished on
-- its solid amber buttons.)
local function plain_money(amount)
    return money.to_string(amount, true)
end

-- (the words' whole width: gui.text_width; a button sized by GetStringWidth never grew past its first width;
-- kept in tp_width)
local function fit_width(button, min_width)
    button.tp_width = max(min_width or 80, gui.text_width(button:GetFontString()) + 28)
    button:SetWidth(button.tp_width)
end

-- "Sell it" after a purchase whose message offers it (bought_message): asked once, at the first drawing after the
-- purchase, when its purchase log line is written (the tab logs it as it goes through)
local show_sell
local function sell_offer(msg)
    if not (msg and msg.offer) then
        return
    end
    if not msg.asked then
        msg.asked = true
        msg.sell = tp.sell_waiting and tp.sell_waiting(msg.offer) and msg.offer or nil
    end
    return msg.sell
end

-- (0.10, found by tools/sim's uat-matrix: "Bought 58 × Bolt of Runecloth for 61g 40s" was cut off once the sheet went
-- to full size at 1000 by 549, its column narrower; the item is the sheet's own subject, so short words say it where
-- the long ones do not fit, measured again as the bar's width changes)
local fitted
local function fit_line1()
    if not fitted then
        return
    end
    line1:SetText(fitted[1])
    local room = bar:GetWidth()
    if room > 0 and gui.text_width(line1) > room then
        line1:SetText(fitted.short)
    end
end

local function set_lines(text1, text2, color2, msg, color1)
    line1:SetText(text1 or '')
    fitted = msg and msg.short and text1 == msg[1] and msg or nil
    fit_line1()
    line1:SetTextColor((color1 or tp.color.text.enabled)())
    line2:SetText(text2 or '')
    line2:SetTextColor((color2 or tp.color.label.enabled)())
    local offer = sell_offer(msg)
    show_sell(offer)
end
-- a message as the lines show it
local function message_lines()
    set_lines(message[1], message[2], message_color, message)
end
-- the bar's lines while it asks
local function asking_lines()
    set_lines('Over your Confirm above, ' .. money.to_string(guard.confirm_above() or 0, true), 'Nothing is bought until you answer', SAID)
end
-- the lines when a buy would spend the gold kept back (Settings): Buy is faded
local function kept_back_lines()
    set_lines('Would leave less than ' .. money.to_string(guard.kept_back(), true), 'The gold you keep back, in Settings', nil, nil, CAUTION)
end
-- whether a buy of total is held back by that alone (within your gold, over what you may spend)
local function kept_back_holds(total)
    return total <= GetMoney() and total > guard.spendable()
end
-- what the dry run says on the bar (it said what in chat: core/guard.lua)
local function dry_run_message(text2)
    show_message({'Dry run: nothing was sent', text2}, CAUTION)
end

-- Quantities offered for a stack size: 1, up to two round numbers below the stack, and the stack
function M.quantities(stack)
    if not stack or stack <= 1 then
        return {}
    end
    local below = {}
    for _, n in ipairs{5, 10, 20, 50, 100, 200, 500} do
        if n < stack then
            tinsert(below, n)
        end
    end
    local quantities = {1}
    for i = max(1, #below - 1), #below do
        tinsert(quantities, below[i])
    end
    tinsert(quantities, stack)
    return quantities
end

-- commodities

-- Cost of the cheapest n units listed: total, highest unit price paid, units actually available
local function estimate(n)
    local total, max_unit, remaining = 0, 0, n
    for _, tier in ipairs(current.tier_list) do
        if remaining <= 0 then break end
        local taken = min(remaining, tier.count)
        total = total + taken * tier.commodity_unit_price
        max_unit = tier.commodity_unit_price
        remaining = remaining - taken
    end
    return total, max_unit, n - remaining
end

local function available()
    local count = 0
    for _, tier in ipairs(current.tier_list) do
        count = count + tier.count
    end
    return count
end

local function quantity()
    return current.quantity or 0
end

-- what one of the cheapest costs
local function cheapest_unit()
    local tier = current.tier_list[1]
    return tier and tier.commodity_unit_price or 0
end

-- The second line under what a click buys (2026-11-26, the final critique's issue 2: "Cheapest first · avg 8s 50c ·
-- highest 8s 52c each" was cut at 1000 by 549 with the side panel open; "Cheapest first" is in Buy's tip now):
-- "60g each" when all are at one price, else "avg 8s 50c · up to 8s 52c each", in two coins at most. When the
-- dearest unit costs CAUTION_RATIO times the cheapest or more, in the caution orange and saying so: "up to 13s
-- each, 1.6× the cheapest". Returns the words and their color.
function M.price_line(n, total, max_unit, cheapest)
    if cheapest > 0 and max_unit >= CAUTION_RATIO * cheapest then
        return 'up to ' .. money.to_short(max_unit) .. ' each, ' .. format('%.1f', floor(max_unit / cheapest * 10) / 10) .. '× the cheapest', CAUTION
    elseif n <= 1 or max_unit == cheapest then
        return money.to_string(max_unit, true) .. ' each'
    end
    return 'average ' .. money.to_short(ceil(total / n)) .. ' · up to ' .. money.to_short(max_unit) .. ' each'
end

local function set_quantity(n)
    if state ~= IDLE then return end
    current.quantity = n
    message = nil
end

-- The quantity row (the owner, 2026-11-23: "the different stack sizes blend together and it's just a mess of numbers"):
-- "Quantity", then each choice a box of its own with a gap to the next, how many it buys (what they cost on mouse over,
-- and on Buy), then the box that holds the number. The one chosen is filled lighter with the accent's edge (it is the
-- selection); the others are the raised tone with a control's edge. Only the quantities that can be had are shown
-- (2026-11-26, the final critique's issue 8). Each as wide as its number, CHIP_LEAST at the least, so four and the box fit
-- the sheet at the smallest window (0.10: they were 68 wide and 42 high, the cost under the count, in the bar).
M.CHIP_LEAST = 30
M.CHIP_PAD = 14
M.CHIP_GAP = 3
M.QUANTITY = 52
local function paint_chip(chip, selected)
    if selected then
        chip:SetBackdropColor(tp.color.button.chosen())
        chip:SetBackdropBorderColor(tp.color.accent.background())
    else
        chip:SetBackdropColor(tp.color.input.background())
        chip:SetBackdropBorderColor(tp.color.input.border())
    end
    chip.amount:SetTextColor(tp.color.text.enabled())
end

-- the Quantity box after the last quantity shown (place_quantity), placed again only when that changed
local quantity_after = false
local function place_quantity(last)
    if last == quantity_after then
        return
    end
    quantity_after = last
    other_input:ClearAllPoints()
    other_input:SetPoint('LEFT', last or quantity_label, 'RIGHT', last and gui.GAP or gui.LABEL_GAP, 0)
end

local function update_commodity()
    local n = quantity()
    local total, max_unit, count = estimate(n)
    local stock = available()

    local last = nil
    for i, chip in ipairs(chips) do
        local amount = current.quantities[i]
        local chip_total, _, chip_count
        if amount then
            chip_total, _, chip_count = estimate(amount)
        end
        if amount and chip_count >= amount then
            -- (shown or hidden only when that changes: a button hidden every frame drops clicks)
            if not chip:IsShown() then chip:Show() end
            chip:Enable()
            if chip.units ~= amount then
                chip.amount:SetText(amount)
                chip:SetWidth(max(CHIP_LEAST, gui.text_width(chip.amount) + CHIP_PAD))
            end
            local selected = amount == n
            -- for its tooltip: how many, what they cost, and a stack named so ("stacks of 20" read as one stack for sale)
            chip.units, chip.total, chip.listed, chip.stack = amount, chip_total, chip_count, amount == current.max_stack
            if selected ~= chip.tp_selected then
                chip.tp_selected = selected
                paint_chip(chip, selected)
            end
            last = chip
        else
            -- fewer are listed than it buys: it cannot be had
            chip:Disable()
            if chip:IsShown() then chip:Hide() end
        end
    end
    place_quantity(last)
    -- the box is amber when it holds a number of your own, lighter while
    -- hovered or typed in, so it reads as a place to type
    local custom = not tp.key(current.quantities, n)
    if custom then
        other_input:SetBackdropBorderColor(tp.color.accent.background())
    elseif other_input.focused or other_input.hovered then
        other_input:SetBackdropBorderColor(tp.color.label.disabled())
    else
        other_input:SetBackdropBorderColor(tp.color.input.border())
    end

    -- the bar redraws every frame: a button hidden and shown again each frame drops any click
    -- that started before the hide, so Cancel is only shown or hidden when that changes
    -- no Cancel since build 7: a price that may be paid is bought the moment it arrives (Escape
    -- in the quantity box still cancels while the price is asked for); with Confirm before buying
    -- on, Cancel stands next to Confirm (0.8.2.2)
    if state == QUOTED then
        if not cancel_button:IsShown() then cancel_button:Show() end
    elseif cancel_button:IsShown() then
        cancel_button:Hide()
    end
    bid_button:Hide()
    show_confirm(state == QUOTED and current.quote_total or nil)
    shown.caution = nil
    if state == IDLE then
        if message and GetTime() < message_until then
            message_lines()
        elseif stock == 0 then
            set_lines('None for sale', 'Only your own auctions are listed')
        elseif n < 1 then
            set_lines('Choose how many to buy')
        elseif count < n then
            set_lines('Only ' .. count .. ' for sale', 'Choose a smaller quantity', CAUTION)
        else
            -- (0.10: what a click buys and for how much is Buy's own words, the verdict and the profit over it; under it
            -- what one costs, a caution when the dearest is much dearer. "20 × Rough Stone for 1s 34c" said Buy again.)
            local line, color = price_line(n, total, max_unit, cheapest_unit())
            shown.caution = color == CAUTION and floor(max_unit / cheapest_unit() * 10) / 10 or nil
            set_lines(line, nil, nil, nil, color)
        end
        local can_buy = n >= 1 and count == n
        if can_buy and total > GetMoney() then
            can_buy = false
            set_lines('Not enough money', 'for ' .. n .. ' at ' .. money.to_string(total, true), nil, nil, CAUTION)
        elseif can_buy and kept_back_holds(total) then
            can_buy = false
            kept_back_lines()
        elseif can_buy and asking then
            asking_lines()
        end
        primary_button:SetText(can_buy and ('Buy ' .. n .. ' for ' .. plain_money(total)) or 'Buy')
        style_button(primary_button, ACCENT, can_buy and not held() and not asking)
        shown.item_id, shown.quantity, shown.total, shown.quote, shown.record = current.item_id, n, total, nil, nil
    elseif state == QUOTING then
        set_lines('Asking the auction house for the price...', 'Nothing is bought yet')
        primary_button:SetText('Getting price...')
        style_button(primary_button, ACCENT, false)
    elseif state == QUOTED then
        set_lines('The auction house asks ' .. money.to_string(current.quote_total, true) .. ' for ' .. current.quote_quantity, 'Nothing is bought until you confirm', SAID)
        -- the quote's time left from QUOTE_WARN seconds (only with Confirm before buying on: Confirm is its)
        local label = 'Confirm ' .. plain_money(current.quote_total)
        local left = confirm_wanted() and C_AuctionHouse.GetQuoteDurationRemaining() or 0
        if left > 0 and left <= QUOTE_WARN then
            label = label .. ' · ' .. ceil(left) .. 's'
        end
        primary_button:SetText(label)
        style_button(primary_button, CONFIRM, current.quote_total <= guard.spendable() and not confirm_held())
        shown.item_id, shown.quantity, shown.quote, shown.record = current.item_id, current.quote_quantity, current.quote_total, nil
    elseif state == BUYING then
        set_lines('Buying...', 'Waiting for the auction house')
        primary_button:SetText('Buying...')
        style_button(primary_button, CONFIRM, false)
    end
end

local function reset(text, color)
    drop_ask()
    kill_listeners()
    if mode == COMMODITY and (state == QUOTING or state == QUOTED) then
        C_AuctionHouse.CancelCommoditiesPurchase()
    end
    state = IDLE
    item_confirm = nil
    show_confirm(nil)
    if text then
        show_message(text, color)
    end
end

local function request_quote()
    local n = quantity()
    local total, _, count = estimate(n)
    if n < 1 or count < n or total > guard.spendable() or held() then return end
    -- the dry run (core/guard.lua): it stops here, before the first request of a purchase (the price asked for)
    if guard.dry_run('buy ' .. n .. ' × ' .. current.name .. ' for ' .. money.to_string(total, true)) then
        dry_run_message('Would buy ' .. n .. ' for ' .. money.to_string(total, true))
        return
    end
    current.quote_quantity, current.estimate = n, total
    state = QUOTING
    t0 = GetTime()
    message = nil

    listen('COMMODITY_PRICE_UPDATED', function(_, quote_total)
        -- QUOTED too: the game can send the price again while Confirm is shown (the old two-click
        -- flow, 0.8.2 and earlier)
        if state ~= QUOTING and state ~= QUOTED then return end
        -- never more than the player saw: the button showed current.estimate when it was pressed
        if quote_total > current.estimate then
            reset({'The price went up to ' .. money.to_string(quote_total, true), 'Nothing was bought. Listings refreshed.'}, CAUTION)
            update()
            do (current.on_refresh or pass)() end
            return
        elseif quote_total > GetMoney() then
            reset({'Not enough money for ' .. money.to_string(quote_total, true), 'Nothing was bought'}, CAUTION)
            update()
            return
        elseif quote_total > guard.spendable() then
            reset({'Would leave less than ' .. money.to_string(guard.kept_back(), true), 'Nothing was bought'}, CAUTION)
            update()
            return
        end
        current.quote_total = quote_total
        if confirm_wanted() then
            -- Confirm before buying (0.8.2.2): the price waits on the Confirm button
            state = QUOTED
            update()
            return
        end
        -- at or below the price on the button: bought now, with no second click (build 7)
        state = BUYING
        t0 = GetTime()
        update()
        C_AuctionHouse.ConfirmCommoditiesPurchase(current.item_id, current.quote_quantity)
    end)
    listen('COMMODITY_PRICE_UNAVAILABLE', function()
        reset({'That price is no longer available', 'Nothing was bought. Listings refreshed.'}, CAUTION)
        update()
        do (current.on_refresh or pass)() end
    end)
    listen('COMMODITY_PURCHASE_FAILED', function()
        reset({'The purchase failed', 'Nothing was bought'}, CAUTION)
        update()
    end)
    listen('AUCTION_HOUSE_SHOW_ERROR', function()
        if state ~= IDLE then
            reset({'The auction house refused the purchase', 'Nothing was bought'}, CAUTION)
            update()
        end
    end)
    -- the game drops a request sent too soon after another one. The
    -- price request then never got an answer, and the bar said so only after 10 seconds.
    listen('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', function()
        if state == QUOTING then
            reset({'The auction house was busy', 'Nothing was bought. Press Buy again.'}, CAUTION)
            update()
        end
    end)
    listen('COMMODITY_PURCHASE_SUCCEEDED', function()
        if state ~= BUYING then return end
        local bought, paid, on_success = current.quote_quantity, current.quote_total, current.on_success
        kill_listeners()
        state = IDLE
        bought_message('Bought ' .. bought .. ' × ' .. current.name .. ' for ' .. money.to_string(paid, true), bought_line(current, bought, paid), nil,
            current.outlook and current.item_id, 'Bought ' .. bought .. ' for ' .. money.to_string(paid, true))
        do (on_success or pass)(bought, paid) end -- (paid: what it cost in all, for the purchase log)
        -- the purchase can change the selection, which may already have moved the bar on
        if mode == COMMODITY and current then
            current.tier_list = current.tiers()
            update()
        end
    end)

    C_AuctionHouse.StartCommoditiesPurchase(current.item_id, n)
end

-- items

local function can_buy_item()
    local record = current.record
    return not current.busy() and not current.own and not record.own and record.buyout_price > 0 and record.buyout_price <= guard.spendable()
end

local function can_bid_item()
    local record = current.record
    return not current.own and not record.own and not record.high_bidder and (record.buyout_price == 0 or record.bid_price < record.buyout_price)
end

local function update_item()
    local record = current.record
    local busy = current.busy()
    -- a row of several sellers at one price holds group_count auctions
    -- Trade Prince: at_price, when the tab counts them itself (the Sniper: the auctions waiting behind a deal)
    local at_price = current.at_price and current.at_price() or record.group_count or record.auction_count or 1
    for _, chip in ipairs(chips) do
        if chip:IsShown() then chip:Hide() end
    end
    -- a Confirm is only for the auction and price it showed
    if item_confirm and (item_confirm.record ~= record or item_confirm.price ~= record.buyout_price) then
        item_confirm = nil
    end
    -- shown or hidden only when that changes (a button hidden every frame drops clicks)
    if item_confirm then
        if not cancel_button:IsShown() then cancel_button:Show() end
    elseif cancel_button:IsShown() then
        cancel_button:Hide()
    end

    show_confirm(item_confirm and record.buyout_price or nil)
    if item_confirm then
        set_lines('1 × ' .. current.name .. ' for ' .. money.to_string(record.buyout_price, true), 'Nothing is bought until you confirm', SAID)
    elseif asking then
        asking_lines()
    elseif message and GetTime() < message_until then
        message_lines()
    elseif record.own or current.own then
        set_lines('This is your own auction', 'It cannot be bought or bid on')
    elseif record.buyout_price > 0 and kept_back_holds(record.buyout_price) then
        kept_back_lines()
    elseif record.buyout_price > 0 then
        -- (short enough for the lines' room at the smallest window: "The next one at this price is selected after
        -- buying" was cut there)
        set_lines(at_price > 1 and (at_price .. ' at this price: the next one is selected after buying') or 'The last one at this price')
    else
        set_lines('No buyout price', 'This auction can only be bid on')
    end

    local can_buy = can_buy_item()
    shown.record, shown.buyout, shown.bid, shown.item_id, shown.quote = record, record.buyout_price, record.bid_price, nil, nil
    shown.confirm = item_confirm and true or false
    if item_confirm then
        primary_button:SetText('Confirm ' .. plain_money(record.buyout_price))
        style_button(primary_button, CONFIRM, can_buy and not confirm_held())
    else
        primary_button:SetText(record.buyout_price > 0 and ('Buy for ' .. plain_money(record.buyout_price)) or 'Buy')
        style_button(primary_button, ACCENT, can_buy and not held() and not asking)
    end

    if item_confirm then
        -- Cancel takes the Bid button's place while Confirm is shown
        bid_button:Hide()
    elseif can_bid_item() then
        bid_button:Show()
        bid_button:SetText('Bid ' .. plain_money(record.bid_price))
        fit_width(bid_button, 90)
        if busy or record.bid_price > guard.spendable() then
            bid_button:Disable()
        else
            bid_button:Enable()
        end
    elseif record.high_bidder then
        bid_button:Show()
        bid_button:SetText('You are the high bidder')
        fit_width(bid_button, 90)
        bid_button:Disable()
    else
        bid_button:Hide()
    end
end

-- shared

local sell_link

-- Where each part stands, top to bottom, for what is shown (laid): 'commodity' (the quantity row, Buy, the lines), 'item'
-- (Buy, the lines), or 'lines' (a note or a message alone). Placed again only when that, or which button stands at Buy's
-- right, changed; the sheet is told when the height did (height_changed).
local laid, laid_right
-- what the sheet runs when the height changed (on_height_change)
local height_changed
function M.on_height_change(f)
    height_changed = f
end
local function lines_top()
    return laid == 'commodity' and (gui.CONTROL_HEIGHT + gui.GAP + BUY_HEIGHT + LINES_GAP) or laid == 'item' and (BUY_HEIGHT + LINES_GAP) or 0
end
function M.height()
    if laid == 'lines' and (line1:GetText() or '') == '' and (line2:GetText() or '') == '' then
        return 0
    end
    return lines_top() + 2 * LINE
end
local function place_lines()
    local top = lines_top()
    line1:ClearAllPoints()
    line1:SetPoint('TOPLEFT', bar, 'TOPLEFT', 0, -top)
    line1:SetPoint('TOPRIGHT', bar, 'TOPRIGHT', 0, -top)
    line2:ClearAllPoints()
    line2:SetPoint('TOPLEFT', bar, 'TOPLEFT', 0, -(top + LINE))
    line2:SetPoint('RIGHT', sell_link:IsShown() and sell_link or bar, sell_link:IsShown() and 'LEFT' or 'RIGHT', sell_link:IsShown() and -gui.GAP or 0, 0)
    sell_link:ClearAllPoints()
    sell_link:SetPoint('TOPRIGHT', bar, 'TOPRIGHT', 0, -(top + LINE))
end
local function lay_out(what)
    local right = bid_button:IsShown() and bid_button or cancel_button:IsShown() and cancel_button or nil
    if what == laid and right == laid_right then
        return
    end
    local height_was = laid and height()
    laid, laid_right = what, right
    local top = what == 'commodity' and (gui.CONTROL_HEIGHT + gui.GAP) or 0
    quantity_label:ClearAllPoints()
    quantity_label:SetPoint('LEFT', bar, 'TOPLEFT', 0, -gui.CONTROL_HEIGHT / 2)
    if what == 'commodity' then quantity_label:Show() else quantity_label:Hide() end
    primary_button:ClearAllPoints()
    primary_button:SetPoint('TOPLEFT', bar, 'TOPLEFT', 0, -top)
    primary_button:SetPoint('RIGHT', right or bar, right and 'LEFT' or 'RIGHT', right and -gui.GAP or 0, 0)
    for _, other in ipairs{bid_button, cancel_button} do
        other:ClearAllPoints()
        other:SetPoint('TOPRIGHT', bar, 'TOPRIGHT', 0, -top)
    end
    place_lines()
    if height() ~= height_was and height_changed then
        height_changed()
    end
end
M.lay_out = lay_out

-- "Sell it" at the second line's right, for what item_id names (nil: none); placed again only when that changes
local sold_offer
function show_sell(item_id)
    if item_id == sold_offer then
        return
    end
    sold_offer = item_id
    if item_id then sell_link:Show() else sell_link:Hide() end
    place_lines()
end

function update()
    if mode == NONE then return end
    if mode == COMMODITY then
        update_commodity()
    else
        update_item()
    end
    lay_out(mode == COMMODITY and 'commodity' or 'item')
end

-- (the item itself, its icon and name, are the sheet's head over the verdict: not said again here)
local function show_common(params)
    for _, widget in ipairs{line1, line2, primary_button} do
        widget:Show()
    end
end

-- params: item_id, name, texture, quality, max_stack, tiers (the tiers the player can buy,
-- cheapest first), on_success(n, paid) (paid: what the n cost in all), on_refresh, whole_deal (start at
-- all units offered, up to a stack; or a number: the deal's lot, deal_rule.set_lot, since 2026-11-26), outlook(n,
-- paid) (what the n bought are expected to make: bought_line)
function M.show_commodity(params)
    if mode == COMMODITY and current and current.item_id == params.item_id then
        -- same item (e.g. the table refreshed after a purchase): keep the quantity and any message
        current.tiers, current.on_success, current.on_refresh, current.outlook = params.tiers, params.on_success, params.on_refresh, params.outlook
        current.tier_list = params.tiers()
        update()
        return
    end
    reset()
    message = nil
    mode = COMMODITY
    current = params
    current.tier_list = params.tiers()
    current.quantities = quantities(params.max_stack)
    -- (the Quantity box after the last quantity shown: update_commodity, place_quantity)
    -- 1 by default, or full stack when Settings > Buying > Default quantity is
    -- set to 'stack'. The Sniper always starts at the
    -- deal's own units (params.whole_deal), up to a stack.
    local want_stack = params.whole_deal or (tp.account_data and tp.account_data.buy_default == 'stack')
    local start = want_stack and max(1, min(type(params.whole_deal) == 'number' and params.whole_deal or params.max_stack or 1, available())) or 1
    current.quantity = start
    other_input:Show()
    other_input:SetText(tostring(start))
    other_input.overlay:SetText(other_input:GetText())
    show_common(params)
    update()
end

-- params: record, name, texture, quality, own, busy, on_buy, on_bid, outlook(1, paid) (bought_line)
function M.show_item(params)
    if mode == COMMODITY then
        reset()
    end
    if not (mode == ITEM and current and current.record == params.record) then
        item_confirm = nil
        drop_ask()
        -- "Bought ..." stays when the next auction of the same item is selected after a purchase
        if not (message_item and message_item == params.name) then
            message = nil
        end
    end
    mode = ITEM
    current = params
    other_input:Hide()
    show_common(params)
    update()
end

function M.show_message(text1, text2, color)
    show_message({text1, text2}, color)
end

-- Nothing to buy: every control hidden, the lines empty (0.10: the bar said "Select a row to buy it" under the table;
-- with nothing picked there is no sheet)
function M.clear()
    reset()
    mode = NONE
    current = nil
    wipe_shown()
    show_sell(nil)
    for _, chip in ipairs(chips) do chip:Hide() end
    for _, widget in ipairs{other_input, cancel_button, bid_button, primary_button} do
        widget:Hide()
    end
    line1:Show()
    line2:Show()
    line1:SetText('')
    line2:SetText('')
    line2:SetTextColor(tp.color.label.enabled())
    lay_out('lines')
end

-- (a note or a kept message: the two lines alone; msg: a kept message, with its "Sell it")
local function show_lines(text1, text2, color, msg)
    set_lines(text1, text2, color, msg)
    local height_was = height()
    lay_out('lines')
    place_lines()
    if height() ~= height_was and height_changed then
        height_changed()
    end
end

-- clear selection and buttons while keeping a fresh bought/status message visible (used when
-- Sniper auto-deselects a bought deal so rounds can resume without wiping "Bought ...").
function M.clear_keeping_message()
    local saved, saved_color = message, message_color
    local keep = saved and GetTime() < message_until
    clear()
    if keep then
        -- (clear forgets the message: it is the bar's again, so "Sell it" can still open the Sell tab on it)
        message, message_color = saved, saved_color
        show_lines(saved[1], saved[2], saved_color, saved)
    end
end

-- a note while there is nothing to buy yet, e.g. while an item's auctions are read
function M.show_note(text1, text2, color)
    clear()
    show_lines(text1, text2, color)
end

function M.busy()
    return state ~= IDLE
end

-- buys the selected auction at the price on the button; the tab says when it went through
-- (what it is expected to make is read at the click, of what the click bought)
local function buy_item()
    local name, price = current.name, current.record.buyout_price
    -- the dry run (core/guard.lua): it stops here, before the purchase's request (PlaceBid)
    if guard.dry_run('buy 1 × ' .. name .. ' for ' .. money.to_string(price, true)) then
        dry_run_message('Would buy 1 for ' .. money.to_string(price, true))
        return
    end
    local line = bought_line(current, 1, price)
    local offer = current.outlook and current.record.item_id
    current.on_buy(function()
        bought_message('Bought 1 × ' .. name .. ' for ' .. money.to_string(price, true), line, name, offer, 'Bought 1 for ' .. money.to_string(price, true))
    end)
end

-- whether the button shows what a click would do now (see `shown`, at the top)
local function shows_quantity()
    local n = quantity()
    return shown.item_id == current.item_id and shown.quantity == n and shown.total == (estimate(n))
end

-- Confirm above's popup (asking, above): what the click would buy, kept, and the question
local function ask_first()
    local words
    if mode == COMMODITY then
        local n = quantity()
        asking = {item_id = current.item_id, quantity = n, total = shown.total}
        words = n .. ' × ' .. current.name .. ' for ' .. money.to_string(shown.total, true)
    else
        asking = {record = current.record, price = current.record.buyout_price}
        words = '1 × ' .. current.name .. ' for ' .. money.to_string(asking.price, true)
    end
    -- (kept for the tests: its Buy is clicked there)
    M.ask_popup = tp.show_popup('BUY_ABOVE', words, money.to_string(guard.confirm_above() or 0, true))
end
-- its Buy: the buy it asked about, only while the bar still shows it, idle and within your gold; else nothing is sent
function accept_ask()
    local ask = asking
    asking = nil
    if not (ask and current) then
        return
    end
    if mode == COMMODITY and state == IDLE and ask.item_id == current.item_id and ask.quantity == quantity() and ask.total == (estimate(ask.quantity))
            and shows_quantity() then
        request_quote()
    elseif mode == ITEM and ask.record == current.record and ask.price == current.record.buyout_price and can_buy_item() and not held() then
        buy_item()
    else
        show_message({'It changed before you answered', 'Nothing was bought. Look again, then Buy.'}, CAUTION)
    end
    update()
end

function M.primary_click()
    if mode == COMMODITY then
        if state == IDLE and shows_quantity() and not asking then
            if guard.asks_first(shown.total) then
                ask_first()
            else
                request_quote()
            end
        elseif state == QUOTED and current.quote_total <= guard.spendable() and shown.quote == current.quote_total
                and shown.quantity == current.quote_quantity and not confirm_held() then
            -- the Confirm click (Confirm before buying on): only the price the button showed, and not in the
            -- moment after it appeared or changed (confirm_held)
            state = BUYING
            t0 = GetTime()
            C_AuctionHouse.ConfirmCommoditiesPurchase(current.item_id, current.quote_quantity)
        end
    elseif mode == ITEM and can_buy_item() and shown.record == current.record and shown.buyout == current.record.buyout_price then
        if item_confirm then
            if shown.confirm and not confirm_held() then
                item_confirm = nil
                buy_item()
            end
        elseif not held() and not shown.confirm and not asking then
            if confirm_wanted() then
                item_confirm = {record = current.record, price = current.record.buyout_price}
            elseif guard.asks_first(current.record.buyout_price) then
                ask_first()
            else
                buy_item()
            end
        end
    end
    update()
end

function M.bid_click()
    if mode == ITEM and can_bid_item() and not current.busy() and current.record.bid_price <= guard.spendable()
            and shown.record == current.record and shown.bid == current.record.bid_price then
        -- the dry run (core/guard.lua): it stops here, before the bid's request (PlaceBid)
        local bid = money.to_string(current.record.bid_price, true)
        if guard.dry_run('bid ' .. bid .. ' on ' .. current.name) then
            dry_run_message('Would bid ' .. bid)
        else
            current.on_bid()
        end
    end
    update()
end

function M.cancel_click()
    if cancel_button and cancel_button:IsShown() and cancel_button:IsEnabled() then
        reset({'Cancelled', 'Nothing was bought'}, tp.color.label.enabled)
        update()
        return true
    end
    return false
end

-- the buy bar's keys, Buy, Confirm, Cancel and Buy or confirm (Bindings.xml, run
-- through main.lua's run_key with every key of Trade Prince; their names are there). Acts on whichever
-- buy bar (Search or Sniper) is visible while the window is open, ignores presses while typing in an edit
-- box, and keeps Buy and Confirm separate so mashing Buy never accidentally confirms when "Confirm before
-- buying" is on.

local function binding_bar_active()
    if not (tp.frame and tp.frame:IsShown() and bar and bar:IsVisible()) then
        return false
    end
    local p = bar:GetParent()
    while p and p ~= tp.frame do
        if p.IsShown and not p:IsShown() then
            return false
        end
        p = p.GetParent and p:GetParent()
    end
    if GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus() then
        return false
    end
    return true
end

function M.run_binding(action)
    if not binding_bar_active() then
        return false
    end
    if action == 'cancel' then
        return cancel_click()
    end
    if not (primary_button and primary_button:IsShown() and primary_button:IsEnabled()) then
        return false
    end
    local in_confirm = (mode == COMMODITY and state == QUOTED) or (mode == ITEM and item_confirm ~= nil)
    if action == 'buy' then
        if in_confirm then
            return false
        end
        if (mode == COMMODITY and state == IDLE) or (mode == ITEM and not item_confirm) then
            primary_click()
            return true
        end
    elseif action == 'confirm' then
        if in_confirm then
            primary_click()
            return true
        end
    elseif action == 'buy_or_confirm' then
        primary_click()
        return true
    end
    return false
end

function M.primary_label()
    return primary_button:GetText()
end

-- the two lines of text next to the buttons (for tests, like primary_label)
function M.lines()
    return line1:GetText(), line2:GetText()
end

function tp.event.CLOSE()
    clear()
end

-- The keys bound to buying, as the player bound them (tp.bound_key), for Buy's mouse over: "Keys: ] next deal · [
-- previous deal · B buy" (Buy or confirm said as buy, else Buy), or where to bind them. (0.10: the bar's idle line said
-- them under the Deals table, the second critique's issue 6.)
function keys_note()
    local keys = {}
    local function name(action, words)
        local key = tp.bound_key(action)
        if key then tinsert(keys, key .. ' ' .. words) end
        return key
    end
    name('next_deal', 'next deal')
    name('previous_deal', 'previous deal')
    if not name('buy_or_confirm', 'buy') then
        name('buy', 'buy')
    end
    return gui.note(#keys > 0 and 'Keys: ' .. table.concat(keys, ' · ') or 'Keys: Options > Keybindings > Trade Prince')
end

-- Built by the sheet as its action on the Deals and Search tabs (gui/sheet.lua): its width the sheet's
function M.create(parent)
    bar = CreateFrame('Frame', nil, parent)
    M.frame = bar
    bar:SetHeight(1)
    bar:SetScript('OnSizeChanged', function() fit_line1() end)
    bar:SetScript('OnHide', function()
        reset()
    end)
    local next_update = 0
    bar:SetScript('OnUpdate', function()
        -- ten times a second is plenty for the texts and the quote timer (was every frame); nothing while nothing is
        -- picked
        if mode == NONE or GetTime() < next_update then return end
        next_update = GetTime() + .1
        -- a quote only lasts a short time; a lost server answer must not leave the bar stuck
        if mode == COMMODITY and state == QUOTED and C_AuctionHouse.GetQuoteDurationRemaining() == 0 then
            -- the server's price only holds for a short time (Confirm before buying on)
            reset({'The price quote expired', 'Nothing was bought'}, CAUTION)
        elseif mode == COMMODITY and state == QUOTING and GetTime() - t0 > 10 then
            reset({'No answer from the auction house', 'Nothing was bought'}, CAUTION)
        elseif mode == COMMODITY and state == BUYING and GetTime() - t0 > 10 then
            -- the purchase was confirmed and may still go through on a slow server: saying nothing
            -- was bought could make the player buy again (found with the slow test auction house)
            reset({'No answer from the auction house yet', 'It may still go through: check your mail before buying again'}, CAUTION)
        end
        update()
    end)

    -- "Quantity", the row's label (as every row's: gui.row_label)
    quantity_label = gui.row_label(bar, 'Quantity')
    M.quantity_label = quantity_label
    chips = {}
    for i = 1, 4 do
        local chip = CreateFrame('Button', nil, bar, 'BackdropTemplate')
        gui.set_well_style(chip) -- a box with a fill and an edge; paint_chip colors it
        gui.set_size(chip, CHIP_LEAST, gui.CONTROL_HEIGHT)
        if i == 1 then
            chip:SetPoint('LEFT', quantity_label, 'RIGHT', gui.LABEL_GAP, 0)
        else
            chip:SetPoint('LEFT', chips[i - 1], 'RIGHT', CHIP_GAP, 0)
        end
        chip.amount = gui.label(chip, gui.font_size.medium)
        chip.amount:SetPoint('CENTER', 0, 0)
        local highlight = chip:CreateTexture(nil, 'HIGHLIGHT')
        highlight:SetPoint('TOPLEFT', 1, -1)
        highlight:SetPoint('BOTTOMRIGHT', -1, 1)
        gui.texture_color(highlight, tp.color.button.lift)
        -- one that cannot be chosen still says why on mouse over
        chip:SetMotionScriptsWhileDisabled(true)
        chip:SetScript('OnEnter', function(self)
            if not self.units then return end
            GameTooltip:SetOwner(self, 'ANCHOR_TOP')
            GameTooltip:AddLine('Buy ' .. self.units .. (self.stack and ', a stack' or ''))
            local r, g, b = tp.color.tip.text()
            GameTooltip:AddLine(money.to_string(self.total, true) .. ' in all, the cheapest first', r, g, b)
            if self.units > 1 then
                GameTooltip:AddLine(money.to_string(ceil(self.total / self.units), true) .. ' each on average', r, g, b)
            end
            local note = gui.note('Sets how many to buy. Nothing is bought until you click Buy.')
            GameTooltip:AddLine(note[1], note[2], note[3], note[4], true)
            GameTooltip:Show()
        end)
        chip:SetScript('OnLeave', function() GameTooltip:Hide() end)
        chip:SetScript('OnClick', function()
            if state == IDLE and current and current.quantities and current.quantities[i] then
                set_quantity(current.quantities[i])
                other_input:SetText(tostring(current.quantities[i]))
                other_input.overlay:SetText(other_input:GetText())
                other_input:ClearFocus()
                update()
            end
        end)
        chip:Hide()
        chips[i] = chip
    end

    -- the box that always holds how many you are buying (the quantities fill it in; a tester did not see that the gray
    -- "Other" box took typing), after the last quantity shown, the row's label saying what it takes
    other_input = gui.editbox(bar)
    other_input:SetPoint('LEFT', quantity_label, 'RIGHT', gui.LABEL_GAP, 0)
    other_input:SetWidth(QUANTITY)
    other_input:SetHeight(gui.CONTROL_HEIGHT)
    other_input:SetNumeric(true)
    other_input:SetMaxLetters(5)
    other_input:SetAlignment('CENTER')
    other_input:SetFontSize(gui.font_size.medium)
    other_input:SetScript('OnEnter', function(self) self.hovered = true end)
    other_input:SetScript('OnLeave', function(self) self.hovered = false end)
    other_input.focus_loss = function(self)
        -- left empty: show the quantity being bought again
        if self:GetText() == '' and current and current.quantity then
            self:SetText(tostring(current.quantity))
        end
    end
    -- (the mouse wheel steps it by 1 while it is typed in, gui.editbox's wheel_steps: DaylightUI's review, its 7)
    other_input:wheel_steps(1, 99999)
    M.other_input, M.chips = other_input, chips
    other_input.change = function(self)
        if state == IDLE and self:GetText() ~= '' then
            set_quantity(self:GetNumber())
            update()
        end
    end
    -- Enter buys, as the button does (unless the player cleared the box while idle)
    other_input.enter = function()
        if state ~= IDLE or other_input:GetText() ~= '' then
            primary_click()
        end
    end
    other_input.escape = function()
        if state ~= IDLE then
            reset({'Cancelled', 'Nothing was bought'}, tp.color.label.enabled)
        end
    end
    other_input:Hide()

    -- Buy, across the sheet, its words what a click buys and for how much
    primary_button = gui.button(bar, gui.font_size.medium)
    primary_button:SetHeight(BUY_HEIGHT)
    primary_button:SetScript('OnClick', function() primary_click() end)
    -- what it does on mouse over (also faded): trade goods are bought the cheapest first, never at more than it says;
    -- Confirm's price holds a while; and the keys bound to buying (0.10: the bar's idle line named them, under the table)
    primary_button:SetMotionScriptsWhileDisabled(true)
    primary_button.tip_anchor = 'ANCHOR_TOP'
    gui.hint(primary_button, function() return primary_button:GetText() end, function()
        if mode == COMMODITY and state == QUOTED then
            return 'A second click buys at this price. The auction house holds it a short while: its time left shows on the button from ' .. QUOTE_WARN .. ' seconds.'
        elseif mode == COMMODITY then
            return 'Buys the cheapest first. If the auction house asks more than the button says, nothing is bought.'
        elseif item_confirm then
            return 'A second click buys this auction at this price.'
        end
        return 'Buys the selected auction at the price on the button.'
    end, function()
        if mode == COMMODITY and state == IDLE and shown.caution then
            return {'The dearest of these costs ' .. shown.caution .. '× the cheapest: a smaller quantity may cost less each.', tp.color.orange()}
        end
    end, function() return keys_note() end)
    -- the gamepad's Y presses it on the Search tab (gamepad.lua)
    M.primary_button = primary_button

    cancel_button = gui.button(bar, gui.font_size.medium)
    cancel_button:SetHeight(BUY_HEIGHT)
    cancel_button:SetText('Cancel')
    cancel_button:SetScript('OnClick', function()
        reset({'Cancelled', 'Nothing was bought'}, tp.color.label.enabled)
        update()
    end)
    cancel_button:Hide()

    bid_button = gui.button(bar, gui.font_size.medium)
    bid_button:SetHeight(BUY_HEIGHT)
    bid_button:SetScript('OnClick', function() bid_click() end)
    bid_button:Hide()
    -- for tests: what the Bid button shows when a bid is sent
    M.bid_button = bid_button

    line1 = gui.label(bar, gui.font_size.medium)
    line1:SetJustifyH('LEFT')
    line1:SetWordWrap(false)
    gui.text_color(line1, tp.color.text.enabled)

    line2 = gui.label(bar, gui.font_size.small)
    line2:SetJustifyH('LEFT')
    line2:SetWordWrap(false)
    M.line_regions = {line1, line2} -- (for tests: where the lines stand, lines their words)

    -- "Sell it" at the second line's right (show_sell): words that are clicked, as the window's footer's
    sell_link = gui.link(bar, gui.font_size.small)
    sell_link:SetText('Sell it')
    sell_link:fit()
    sell_link:SetHeight(16)
    sell_link:Hide()
    sell_link.tip_anchor = 'ANCHOR_TOP'
    gui.hint(sell_link, 'Sell it', 'Opens the Sell tab on what you bought, at the price its deal named. Posting is still your click there.')
    sell_link:SetScript('OnClick', function()
        local offer = message and message.sell
        if not (offer and tp.open_sell and tp.open_sell(offer)) then
            -- (no longer there to sell: the link goes)
            if message then message.sell = nil end
            show_sell(nil)
        end
    end)
    M.sell_link = sell_link

    clear()
end
