select(2, ...) 'tp.tabs.sell'

local tp = require 'tp'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local price_layer = require 'tp.core.price' -- (whether our data is in use: the figures' tips)
local gui = require 'tp.gui'
local listing = require 'tp.gui.listing'
local sheet = require 'tp.gui.sheet' -- Trade Prince 0.10: the sheet at full size, beside the bag list
local item_listing = require 'tp.gui.item_listing'
local search_tab = require 'tp.tabs.search'
local sell = require 'tp.tabs.sell'

frame = CreateFrame('Frame', nil, tp.frame)
frame:SetAllPoints(tp.frame.body)
frame:SetScript('OnUpdate', on_update)
frame:Hide()

-- The Sell tab, from the top of the window's body down (0.10, item 6; the owner, 2026-12-03: "the sell tab is really
-- just a "full-screen" view of the same information"):
--   the action row (page_row 1)    Refresh, what the tab does (it reads the item again), and its state after it
--   the filter row (page_row 2)    the bag list's order (Sort), Show hidden, and how many items the list holds and hides
--   the figures                    Your bags, Worth posting, Deals purchases, Your auctions up (rules.lua, sell_figures)
--   the main event (frame.content) the bag list at the left; right of it the sheet at full size (gui/sheet.lua) on the
--                                  item chosen: its action the posting form (frame.parameters: how many, how long, the
--                                  price, the receipt and Post under it), For sale now and Prices beside it, then the
--                                  price chart and the best time to post. Its own price list, chart, outlets line and
--                                  facts line went (0.10): the sheet has them, once for every tab.
-- Until 0.10 the item's panel stood over the price list and the chart, Post at the action row's left with its receipt
-- in one line beside it.
--
-- The main event at the smallest window, 1000 by 549: the window's content is 410 high, less FIGURE_ROOM (64) while the
-- figures show: 346, and the body's 980 wide. The bag list, BAG_WIDTH (212) wide, keeps 8 of its rows of 42 there; right
-- of it, a GAP on, 762 for the sheet: three columns of about 227, the form in the first (the sheet scrolls where it is
-- taller than its room).
BAG_WIDTH, BAG_WIDTH_MOST = 212, 270
SMALLEST_PANEL = 1000 - 2 * gui.EDGE - BAG_WIDTH - gui.GAP
-- the main event: its top is Figures' (gui.figures_toggle, at the end of the filter row below), under the
-- figures or in their room
frame.content = CreateFrame('Frame', nil, frame)
frame.content:SetPoint('BOTTOMRIGHT', tp.frame.content, 'BOTTOMRIGHT', 0, 0)

frame.inventory = gui.panel(frame.content)
frame.inventory:SetWidth(BAG_WIDTH)
frame.inventory:SetPoint('TOPLEFT', 0, 0)
frame.inventory:SetPoint('BOTTOMLEFT', 0, 0)

-- (wider in a wider window, for names beside their values: BAG_WIDTH at the smallest window, up to BAG_WIDTH_MOST)
frame.content:HookScript('OnSizeChanged', function(self)
    local width = self:GetWidth() or 0
    frame.inventory:SetWidth(tp.bounded(BAG_WIDTH, BAG_WIDTH_MOST, BAG_WIDTH + (width - 980) * .6))
end)

-- where the sheet stands: right of the bag list, a GAP on, to the content's foot
frame.sheet_area = CreateFrame('Frame', nil, frame.content)
frame.sheet_area:SetPoint('TOPLEFT', frame.inventory, 'TOPRIGHT', gui.GAP, 0)
frame.sheet_area:SetPoint('BOTTOMRIGHT', 0, 0)

-- The posting form, the sheet's action on this tab: one column, top to bottom (0.10: three columns of a panel over the
-- price list until then), each row CONTROL_HEIGHT and a GAP apart, its label at the left and its control LABEL_W in:
--   Quantity (a trade good) or Count (gear), with -, + and Max; Duration; Price each (a trade good's one field,
--   ONE_FIELD_HEIGHT) or Starting bid and Buyout, with the % of usual beside it; the note on how the price was picked
--   (core/post_price.lua's one rule; Match lowest or Undercut and Use the named price until 0.11.3); the receipt (Total, Its cut, You get, what one brings
--   and what a vendor pays, the vendor warning, the deposit); Post across, and under it what the last post did or why
--   Post is faded; the bid list under it while /prince post bid is on. The widgets keep the names the posting logic in
--   core.lua uses.
LABEL_W, STEP_W, DURATION_W = 72, 26, 44
local FIELD_HEIGHT, ONE_FIELD_HEIGHT, FIELD_W = gui.CONTROL_HEIGHT, 32, 110
local BADGE_WIDTH, BADGE_HEIGHT = 60, FIELD_HEIGHT + 2
local NOTE_LINE, LINE = 13, 17
POST_HEIGHT, BID_LIST_HEIGHT = 30, 150
frame.parameters = CreateFrame('Frame', nil, frame)
frame.parameters:SetHeight(1)
frame.parameters:Hide()
-- (Forever: the bid list under Post while /prince post bid is on: apply_bid_layout)
frame.bid_listing = gui.panel(frame.parameters)
frame.bid_listing:SetHeight(BID_LIST_HEIGHT)
frame.bid_listing:Hide()

-- The two rows of controls (gui.page_row), every word in them gui.ROW_FONT, every control CONTROL_HEIGHT
-- tall and placed by its LEFT or RIGHT point
action_row = gui.page_row(frame, 1)
filter_row = gui.page_row(frame, 2)

-- The action row: Refresh at its left, what the tab does: it reads again what is listed of the item chosen, which the
-- price and the sheet's For sale now come from (it stood at the row's right until 0.10, Post at its left). The read
-- tone (gui.set_tone), as Full scan's. After it the state in words: what was read, or what to do.
REFRESH_WIDTH = 80
do
    local btn = gui.button(action_row)
    gui.set_size(btn, REFRESH_WIDTH, gui.CONTROL_HEIGHT)
    btn:SetPoint('LEFT', action_row, 'LEFT', 0, 0)
    btn:SetText('Refresh')
    gui.set_tone(btn, 'read')
    btn:SetScript('OnClick', refresh_button_click)
    gui.hint(btn, 'Refresh', 'Reads again what is listed of the item chosen, so For sale now and your price are of this moment.')
    refresh_button = btn
end
-- (0.11, decision 38) Post all beside it: the window that posts a haul, one click a post (post_all.lua)
do
    local btn = gui.button(action_row)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetText('Post all')
    btn:SetPoint('LEFT', refresh_button, 'RIGHT', gui.GAP, 0)
    btn:SetScript('OnClick', function()
        if post_all_active() then close_post_all('button') else open_post_all() end
    end)
    gui.hint(btn, 'Post all', 'Opens a list of every post to make at this house: your Deals purchases bought to sell here, and your other items if you like. Review it, then one click a post.')
    post_all_button = btn
end
do
    local label = gui.label(action_row, gui.ROW_FONT)
    gui.text_color(label, tp.color.text.enabled)
    label:SetJustifyH('LEFT')
    label:SetPoint('LEFT', post_all_button, 'RIGHT', gui.TEXT_GAP, 0)
    label:SetPoint('RIGHT', action_row, 'RIGHT', 0, 0)
    label:SetWordWrap(false)
    state_label = label
end

-- The filter row: the bag list's order (by value or by name) and Show hidden (the owner's design, and
-- Goldwright's bag list, which the owner set beside ours on 2026-11-24), then how many items it holds.
-- Over the bag list until 2026-11-26.
SORT_WIDTH = 96
do
    local label = gui.row_label(filter_row, 'Sort')
    label:SetPoint('LEFT', filter_row, 'LEFT', 0, 0)
    local sort_button = gui.choice_dropdown(filter_row, SORT_WIDTH, 150, function()
        return {{'value', 'By value', 'What each item brings by its best way, the most first.'}, {'name', 'By name', 'In the order of the alphabet.'}}
    end, function() return sell_sort() end, function(choice)
        tp.account_data.sell_sort = choice
        refresh = true
        update_inventory_listing()
    end)
    sort_button:SetHeight(gui.CONTROL_HEIGHT)
    sort_button:SetPoint('LEFT', label, 'RIGHT', gui.LABEL_GAP, 0)
    gui.hint(sort_button, 'Sort', 'The order of the bag list.')
    M.sort_button = sort_button
    -- the check square, then its words a LABEL_GAP right of it, as every check button and the Deals tab's
    -- Only what sells have them (2026-11-26, the polish pass: its words stood before it)
    local checkbox = gui.checkbox(filter_row)
    checkbox:SetPoint('LEFT', sort_button, 'RIGHT', gui.GROUP_GAP, 0)
    checkbox:SetScript('OnClick', function()
        refresh = true
    end)
    gui.hint(checkbox, 'Show hidden items', 'Lists the items you hid from this list too, so you can post one or bring it back (untick Hide from this list).')
    show_hidden_checkbox = checkbox
    local hidden_label = gui.row_label(filter_row, 'Show hidden')
    hidden_label:SetPoint('LEFT', checkbox, 'RIGHT', gui.LABEL_GAP, 0)
    M.show_hidden_label = hidden_label
    -- how many items the list holds, and how many are hidden (core.lua, visible_inventory)
    local count = gui.label(filter_row, gui.ROW_FONT)
    gui.text_color(count, tp.color.text.disabled)
    count:SetPoint('LEFT', hidden_label, 'RIGHT', gui.GROUP_GAP, 0)
    list_count_label = count
end

-- The figures (rules.lua, sell_figures), one row across the top of the window's content, words only (an
-- icon each, the game's, until 2026-11-26: the owner's minimal look draws none). Their shares of the row,
-- by weight, give each tile's words room at the smallest window: Deals purchases says two amounts. Set
-- whenever the bag list is filled (update_bag_summary), never every frame.
do
    local row = gui.figures(frame, {
        -- (Blackwater named only while anything says what sells there: our data, or the player's Full scans there since
        -- 0.10, price.blackwater_known; the public build without them never named it, 2026-11-29)
        {key = 'bags', title = 'Your bags',
            tip = price_layer.blackwater_words('What everything in the bag list brings by its best way (posting, a vendor, disenchanting, Blackwater), after the cut: an estimate. Under it: how many items, and how many have no price.',
                'What everything in the bag list brings by its best way (posting, a vendor, disenchanting), after the cut: an estimate. Under it: how many items, and how many have no price.')},
        {key = 'posting', title = 'Worth posting', weight = .95,
            tip = price_layer.blackwater_words('How many items sell best posted here, not to a vendor, disenchanted or at Blackwater (upgrades kept). Under it: what posting them all brings after the cut, less the deposits likely lost.',
                'How many items sell best posted here, not to a vendor or disenchanted (upgrades kept). Under it: what posting them all brings after the cut, less the deposits likely lost.')},
        {key = 'purchases', title = 'Deals purchases', weight = 1.2, tip = function() return purchases_tip() end},
        {key = 'auctions', title = 'Your auctions up', weight = .85,
            tip = 'How many of your auctions are up, and what they ask in all: each one\'s buyout, or its bid. One sold and waiting for its mail is not counted; the Auctions tab has each.',
            click = 'open the Auctions tab', action = 'Auctions', on_click = function() tp.set_tab(tp.tab_index_by_name('Auctions')) end},
    })
    row:SetPoint('TOPLEFT', tp.frame.content, 'TOPLEFT', 0, 0)
    row:SetPoint('TOPRIGHT', tp.frame.content, 'TOPRIGHT', 0, 0)
    M.figures_row = row
    -- every tile by its key
    M.figure_tiles = {}
    for key, tile in pairs(row.tiles) do
        if type(key) == 'string' then
            figure_tiles[key] = tile
        end
    end
end

-- the figures' words (rules.lua works out the figures) and the filter row's count; core.lua calls it
-- whenever the list is filled
do
    local gray, white, orange = tp.color.gray, tp.color.text.enabled, tp.color.orange
    function M.list_count_text(items, hidden, showing)
        local text = tp.count_text(items, 'item')
        if hidden > 0 then
            text = text .. ' · ' .. hidden .. ' hidden' .. (showing and ', shown' or '')
        end
        return text
    end
    function M.update_bag_summary(records)
        M.listed_items = #records -- (for the action row's line with no item chosen: core.lua, no_item_text)
        local f = sell_figures(records)
        local tiles = figure_tiles
        if f.items == 0 then
            tiles.bags:set('0 items', 'What you can post shows below')
        else
            tiles.bags:set(f.unpriced < f.items and money.to_short(f.value) or gray('no price'),
                tp.count_text(f.items, 'item') .. (f.unpriced > 0 and format(' · %d without a price', f.unpriced) or ''))
        end
        local posting_note
        if f.posting > 0 then
            posting_note = money.to_short(f.posting_value, white) .. ' after the cut'
        elseif f.items == 0 then
            posting_note = 'Items best posted count here'
        elseif f.unpriced == f.items then
            posting_note = 'Not known: no prices yet'
        else
            posting_note = 'None sells best posted'
        end
        tiles.posting:set(tp.count_text(f.posting, 'item'), posting_note)
        if f.bought == 0 then
            tiles.purchases:set('0 to sell', 'Deals purchases show here')
        elseif f.under > 0 then
            tiles.purchases:set(f.bought .. ' to sell', orange(f.under .. ' under break-even') .. ' · paid ' .. money.to_short(f.paid, white))
        else
            tiles.purchases:set(f.bought .. ' to sell', 'Paid ' .. money.to_short(f.paid, white) .. ' · named ' .. money.to_short(f.named, white))
        end
        draw_auctions_up()
        local empty = #records > 0 and '' or (hidden_items or 0) > 0
            and format('All you can post is hidden: %s. Tick Show hidden to list them.', tp.count_text(hidden_items, 'item'))
            or 'Nothing in your bags can be posted. What you buy on the Deals tab shows here once you take it from your mailbox.'
        if empty ~= bags_empty.shown then
            bags_empty.shown = empty
            bags_empty:SetText(empty)
        end
        local count = list_count_text(#records, hidden_items or 0, show_hidden_checkbox:GetChecked())
        if count ~= list_count_label.shown then
            list_count_label.shown = count
            list_count_label:SetText(count)
        end
        sort_button:refresh()
    end
end

-- the bag list fills its panel (its order and Show hidden are the filter row's)
do
	local f = CreateFrame('Frame', nil, frame.inventory)
	f:SetPoint('TOPLEFT', 0, 0)
	f:SetPoint('BOTTOMRIGHT', 0, 0)
	inventory_listing = item_listing.new(
		f,
	    function(self, button)
	        if button == 'LeftButton' then
	            update_item(self.item_record)
	        elseif button == 'RightButton' then
	            search_tab.find_item(self.item_record.item_id)
	        end
	    end,
	    function(item_record)
	        return item_record == selected_item
	    end
	)
	-- Trade Prince (2026-11-26, the delight pass): with nothing in it, the list says why and what to do
	-- (the figure over it says "What you can post shows below": update_bag_summary)
	M.bags_empty = gui.empty_label(f)
end

bid_listing = listing.new(frame.bid_listing)
bid_listing:SetSelection(function(data)
	return selected_item and (data.record == get_bid_selection() or data.record.historical_value and get_bid_selection() and get_bid_selection().historical_value)
end)
-- the bid list follows the click standard. Click a price to use
-- it, click the chosen one again to let go of it; right-click searches the item like every other
-- row in Trade Prince. (Right-click used to clear the price and double-click set the quantity.)
function M.search_selected_item()
	-- the name is read first: leaving the Post tab clears selected_item (0.5 build 1 error)
	local name = selected_item and selected_item.name
	if name then
		tp.set_tab(1)
		search_tab.set_filter(strlower(name) .. '/exact')
		search_tab.execute(nil, false)
	end
end

local function price_click(is_selected, set_selection, row_data, button)
	if button == 'RightButton' then
		search_selected_item()
	elseif is_selected(row_data) then
		set_selection()
	else
		set_selection(row_data.record)
	end
	refresh = true
end

local function price_hint(is_selected)
	return function(st, row_data)
		GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
		gui.add_click_hint(GameTooltip, (is_selected(row_data) and 'Click again: let go of this price' or 'Click: use this price') .. gui.HINT_SEPARATOR .. 'Right-click: search', true)
		GameTooltip:Show()
	end
end

local function hide_hint()
	GameTooltip:Hide()
end

local function bid_selected(data)
	return selected_item and (data.record == get_bid_selection() or data.record.historical_value and get_bid_selection() and get_bid_selection().historical_value) and true or false
end
bid_listing:SetHandler('OnClick', function(table, row_data, column, button)
	price_click(bid_selected, set_bid_selection, row_data, button)
	if button ~= 'RightButton' then
		price_hint(bid_selected)(table, row_data)
	end
end)
bid_listing:SetHandler('OnEnter', price_hint(bid_selected))
bid_listing:SetHandler('OnLeave', hide_hint)

FOR_SALE_TIP = 'How many are listed at this price; yours in brackets. The row that says usual is the item\'s usual price. Click a row to post at its price; click it again to let go of it.'
local TIME_LEFT_TIP = 'How long those auctions still run. A dash: the usual price\'s row.'
local USUAL_TIP = 'This price as a share of what the item usually costs: 100% is its usual price.'
-- the two lists side by side, each half as wide: the bid list (its price for one or for the stack, as the
-- setting says) and the price list
-- (narrow: the short name where the whole one does not fit, in half the room; gui/listing.lua)
local function half_columns(name, tip)
    return {
        {name='For sale', narrow='Qty', tip=FOR_SALE_TIP, width=.19, align='RIGHT'},
        {name='Time left', narrow='Time', tip=TIME_LEFT_TIP, width=.21, align='RIGHT'},
        {name=name, tip=tip, width=.37, align='RIGHT'},
        {name='% of usual', narrow='% usual', tip=USUAL_TIP, width=.23, align='RIGHT'},
    }
end
local BID_TIP = 'What must be bid at least at this price: for one, or for the stack, as /prince post bid says. Click a row to start your auction\'s bid there.'
M.SELL_COLUMNS = {
    bid_unit = half_columns('Bid each', BID_TIP),
    bid_stack = half_columns('Bid stack', BID_TIP),
}
local function small_button(parent, text, width, size)
    local btn = gui.button(parent, size or gui.font_size.medium)
    gui.set_size(btn, width or gui.CONTROL_HEIGHT, gui.CONTROL_HEIGHT)
    btn:SetText(text)
    return btn
end

-- the item dragged from the bags onto the sheet's icon is picked (the sheet's drop: the Sell host, below)
local function select_cursor_item()
    local type, _, item_link = GetCursorInfo()
    if type == 'item' then
        select_item(info.link_price_key(item_link))
        ClearCursor()
    end
end
M.select_cursor_item = select_cursor_item
do
	item = gui.item(frame.parameters)
    gui.set_size(item, 228, 40) -- stays inside the left column
    item:SetPoint('TOPLEFT', 8, -6)
    item:SetScale(.9)
    item.button:SetScript('OnEnter', function(self)
        if selected_item then
            info.set_tooltip(selected_item.link, self, 'ANCHOR_RIGHT')
        end
    end)
    item.button:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    item.button:HookScript('OnReceiveDrag', select_cursor_item)
    item.button:HookScript('OnMouseDown', select_cursor_item)
    item.button:HookScript('OnClick', select_cursor_item)
    item.name:ClearAllPoints()
    item.name:SetPoint('TOPLEFT', item.button, 'TOPRIGHT', 10, -4)
    item.name:SetPoint('RIGHT', item, 'RIGHT', -10, 0)
    gui.set_words_font(item.name, gui.font_size.large)
    local detail = gui.label(item, gui.font_size.small)
    detail:SetPoint('BOTTOMLEFT', item.button, 'BOTTOMRIGHT', 10, 4)
    item_detail = detail
    -- (the sheet's head shows the item since 0.10: this one stays hidden, the posting logic still fills it)
    item:Hide()
end
do
    -- in the sheet's head, at its right (sheet.set_links): what is done with the item itself, not this post
    local box = CreateFrame('Frame', nil, frame)
    box:SetSize(130, 16)
    local checkbox = gui.checkbox(box)
    checkbox:SetPoint('LEFT', box, 'LEFT', 0, 0)
    checkbox:SetScript('OnClick', function(self)
        local settings = read_settings()
        settings.hidden = self:GetChecked()
        write_settings(settings)
        refresh = true
    end)
    local label = gui.label(checkbox, gui.font_size.small)
    label:SetPoint('LEFT', checkbox, 'RIGHT', gui.LABEL_GAP, 0) -- (as every check button's words: 5 until 2026-11-26)
    label:SetText('Hide from this list')
    M.hide_label = label
    checkbox.tip_anchor = 'ANCHOR_TOP'
    gui.hint(checkbox, 'Hide from this list', 'Takes this item out of the list on the left: for what you never sell. Show hidden, over the list, brings it back into view.')
    hide_checkbox = checkbox
    hide_box = box
end

-- a number with -, + and Max; everything is a child of the edit box so it shows and hides with it
local function stepper(caption_text)
    local editbox = gui.editbox(frame.parameters)
    gui.set_size(editbox, 44, gui.CONTROL_HEIGHT)
    -- (every control's words at the body size, its - and + and Max too: 16 and 12 until 2026-12-02, the owner: "align
    -- font sizes a bit better ... where font sizes differ it should be clearly deliberate")
    editbox:SetFontSize(gui.font_size.medium)
    editbox:SetAlignment('CENTER')
    editbox:SetNumeric(true)
    editbox.reset_text = '1'
    editbox.max_value = 1
    local minus = small_button(editbox, '-', 24)
    minus:SetPoint('RIGHT', editbox, 'LEFT', -3, 0)
    minus:SetScript('OnClick', function() editbox:SetNumber(editbox:GetNumber() - 1) end)
    local plus = small_button(editbox, '+', 24)
    plus:SetPoint('LEFT', editbox, 'RIGHT', 3, 0)
    plus:SetScript('OnClick', function() editbox:SetNumber(editbox:GetNumber() + 1) end)
    local max_button = small_button(editbox, 'Max', 38)
    max_button:SetPoint('LEFT', plus, 'RIGHT', 3, 0)
    max_button:SetScript('OnClick', function() editbox:SetNumber(editbox.max_value) end)
    gui.hint(minus, 'One less')
    gui.hint(plus, 'One more')
    gui.hint(max_button, 'Max', 'As many as you have, or as the auction house takes.')
    -- (the wheel steps it by 1 while it is typed in, as - and + do: gui.editbox's wheel_steps)
    editbox:wheel_steps(nil, nil, function(self, delta) self:SetNumber(self:GetNumber() + (delta > 0 and 1 or -1)) end)
    editbox.caption = gui.label(editbox, gui.font_size.small)
    editbox.caption:SetText(caption_text)
    return editbox
end
do
    local editbox = stepper('Stack size')
    editbox.change = function(self)
        self:SetNumber(tp.bounded(1, self.max_value, self:GetNumber()))
        quantity_update(true)
    end
    editbox:SetScript('OnTabPressed', function()
        if not IsShiftKeyDown() then
            stack_count_input:SetFocus()
        end
    end)
    stack_size_input = editbox
end
do
    local editbox = stepper('Stacks')
    editbox.change = function(self)
        self:SetNumber(tp.bounded(1, self.max_value, self:GetNumber()))
        quantity_update()
    end
    editbox:SetScript('OnTabPressed', function()
        if IsShiftKeyDown() then
            return
        elseif unit_start_price_input:IsShown() then
            unit_start_price_input:SetFocus()
        else
            unit_buyout_price_input:SetFocus()
        end
    end)
    stack_count_input = editbox
end
do
    -- the auction's length: radio buttons since the design ("like the old Auction House"; they were
    -- three boxes, and a dropdown before them, whose calls they answer: GetIndex, SetIndex). Each
    -- DURATION_W wide, so the row ends short of the divider at the smallest window.
    local lengths = {}
    for i = 1, 3 do
        tinsert(lengths, {key = i, text = info.duration_hours(i) .. 'h', width = DURATION_W, title = 'Duration',
            tip = 'How long the auction runs. A longer one costs a bigger deposit, which you get back when it sells.'})
    end
    local chosen, row
    row = gui.radio_row(frame.parameters, lengths, function() return chosen end, function(i) row:SetIndex(i) end)
    row:SetHeight(gui.CONTROL_HEIGHT) -- (as tall as the boxes of its column)
    row.caption = gui.label(row, gui.font_size.small)
    row.caption:SetText('Duration')
    function row:GetIndex()
        return chosen
    end
    function row:SetIndex(index)
        local changed = index ~= chosen
        chosen = index
        self:light()
        if changed and self.selection_change then
            self.selection_change()
        end
    end
    row.selection_change = function()
        duration_selection_change()
    end
    duration_dropdown = row
end

-- "125%" with "of usual" under it: the price compared with the item's usual
-- (historical) price, beside its field
local function badge(parent)
    local f = CreateFrame('Frame', nil, parent)
    gui.set_size(f, BADGE_WIDTH, BADGE_HEIGHT)
    local text = gui.label(f, gui.font_size.medium)
    text:SetPoint('TOPLEFT', 0, -1)
    f.text = text
    local under = gui.label(f, gui.font_size.small)
    under:SetPoint('BOTTOMLEFT', 0, 0)
    under:SetText('of usual')
    -- (in the note gray, as every note that says something: the dimmest is for what cannot be used or is
    -- gone, 2026-11-26)
    gui.text_color(under, tp.color.gray)
    f.under = under
    function f:SetText(value)
        text:SetText(value) -- (MISSING with no usual price: "none" until the final critique of 2026-11-26)
    end
    return f
end

local function price_input(get_price, set_price, on_user_input)
    local editbox = gui.editbox(frame.parameters)
    editbox:SetAlignment('RIGHT')
    editbox:SetFontSize(gui.font_size.large)
    editbox:SetTextInsets(8, 9, 3, 3)
    editbox.formatter = function()
        return money.to_string(get_price(), true)
    end
    editbox.change = function(self, is_user_input)
        refresh = true
        if is_user_input then
            keep_player_price()
            on_user_input()
            set_price(money.from_string(self:GetText()) or 0)
        end
    end
    editbox.enter = function(self)
        self:ClearFocus()
    end
    editbox.focus_loss = function(self)
        self:SetText(money.to_string(get_price(), true, nil, nil, true))
    end
    editbox.caption = gui.label(editbox, gui.font_size.small)
    editbox.badge = badge(editbox)
    editbox.badge:SetPoint('LEFT', editbox, 'RIGHT', gui.GAP + 2, 0)
    editbox.tip_anchor = 'ANCHOR_TOP' -- clear of the note under the fields
    gui.hint(editbox, 'Price for one', 'Type it as 1g 20s 50c, or a plain number for gold. A click on a row of For sale now takes its price.',
        gui.note('Beside it: your price as a share of what the item usually costs.'))
    return editbox
end
do
    local editbox = price_input(get_unit_start_price, set_unit_start_price, function()
        set_bid_selection()
        set_buyout_selection()
    end)
    editbox.caption:SetText('Starting bid')
    editbox:SetScript('OnTabPressed', function()
	    if IsShiftKeyDown() then
		    stack_count_input:SetFocus()
	    else
		    unit_buyout_price_input:SetFocus()
	    end
    end)
    local change = editbox.change
    editbox.change = function(self, is_user_input)
        change(self, is_user_input)
        unit_buyout_price_input.reset_text = self:GetText()
    end
    start_price_percentage = editbox.badge
    unit_start_price_input = editbox
end
do
    local editbox = price_input(get_unit_buyout_price, set_unit_buyout_price, function()
        set_buyout_selection()
    end)
    editbox.caption:SetText('Buyout')
    editbox:SetScript('OnTabPressed', function()
        if IsShiftKeyDown() then
            if unit_start_price_input:IsShown() then
                unit_start_price_input:SetFocus()
            else
                stack_count_input:SetFocus()
            end
        end
    end)
    local change = editbox.change
    editbox.change = function(self, is_user_input)
        change(self, is_user_input)
        unit_start_price_input.reset_text = self:GetText()
    end
    buyout_price_percentage = editbox.badge
    unit_buyout_price_input = editbox
end
do
    -- Trade Prince (2026-11-25): one line under the price, the fact that matters most for this post
    -- (core.lua, note_parts); every fact in full on mouse over.
    local label = gui.label(frame.parameters, gui.font_size.small)
    label:SetJustifyH('LEFT')
    price_note = label
    price_note_hover = gui.hint_text(label, 'About this price', function() return price_note.detail end)

    -- The automatic price is already one copper below the cheapest listing.
    -- Keep a visible manual reapply button for when the player has typed or
    -- selected another price and wants to restore the undercut.
    local btn = small_button(frame.parameters, 'Undercut -1c', 88, gui.font_size.small)
    btn:SetHeight(NOTE_LINE + 3)
    btn:SetScript('OnClick', function() sell.apply_undercut() end)
    gui.hint(btn, 'Undercut by 1 copper', 'Sets the price to one copper below the cheapest other listing. The 50% floor still applies.')
    undercut_button = btn
end

-- the receipt: a label at the form's left and its amount at its right (placed by layout_parameters)
do
    local function row(size)
        local label = gui.label(frame.parameters, size or gui.font_size.small)
        local amount = gui.label(frame.parameters, size or gui.font_size.medium)
        amount:SetJustifyH('RIGHT')
        gui.text_color(amount, tp.color.text.enabled)
        return label, amount
    end
    -- "Total, 6 items" and the total
    posting_summary, total_summary = row()
    -- the auction house cut, money going out
    cut_label, cut_summary = row()
    local line = frame.parameters:CreateTexture(nil, 'ARTWORK')
    gui.texture_color(line, tp.color.rule)
    gui.hairline(line, 'height')
    receipt_rule = line -- (the line under the total and the cut)
    -- what the sale brings in, larger; green, or red when a vendor pays more
    net_label, net_summary = row(gui.font_size.large)
    gui.set_words_font(net_label, gui.font_size.large)
    gui.text_color(net_label, tp.color.text.enabled)
    net_label:SetText('You get')
    -- under it: the amount per item and what a vendor pays, when the auction house pays more
    net_detail = gui.label(frame.parameters, gui.font_size.small)
    net_detail:SetJustifyH('LEFT')
    gui.text_color(net_detail, tp.color.gray)
    -- when a vendor pays more, players must not miss it; a red box with the warning triangle in place of the gray line
    local warning = CreateFrame('Frame', nil, frame.parameters, 'BackdropTemplate')
    gui.set_frame_style(warning, function() local r, g, b = tp.color.red(); return r, g, b, .16 end, tp.color.red)
    warning:SetHeight(gui.CONTROL_HEIGHT)
    local icon = warning:CreateTexture(nil, 'ARTWORK')
    icon:SetTexture([[Interface\AddOns\TradePrince\textures\warning.tga]])
    icon:SetSize(20, 20)
    icon:SetPoint('LEFT', 6, 0)
    gui.vertex_color(icon, tp.color.red)
    local text = gui.label(warning, gui.font_size.medium)
    text:SetPoint('LEFT', icon, 'RIGHT', 6, 0)
    gui.text_color(text, tp.color.red)
    text:SetText('Vendor pays more')
    warning.amount = gui.label(warning, gui.font_size.medium)
    warning.amount:SetJustifyH('RIGHT')
    warning.amount:SetPoint('RIGHT', -8, 0)
    gui.text_color(warning.amount, tp.color.text.enabled)
    warning:Hide()
    vendor_warning = warning
    -- the deposit, at the receipt's foot, a note (its words and its amount at the notes' size, in the note gray)
    deposit_label, deposit = row(gui.font_size.small)
    gui.text_color(deposit_label, tp.color.gray)
    deposit_label:SetText('Deposit, back if it sells') -- Trade Prince: under You get, it read as a cost taken from it
    -- the deposit explained on mouse over, over its label and its amount
    deposit_hover = gui.hint_text(deposit_label, 'Deposit', 'Paid when you post. You get it back when the item sells; it is kept if the auction expires or you cancel it.')
    deposit_hover:SetPoint('BOTTOMRIGHT', deposit, 'BOTTOMRIGHT')
    deposit_hover.tip_anchor = 'ANCHOR_TOP'
end

-- Post, across the form under its receipt: the post's one click, what it posts on it ("Post 40 at 4s 98c"); the form's
-- main action (gui.set_primary). Under it, what the last post did or why Post is faded (core.lua, update_post_message).
do
    local btn = gui.button(frame.parameters)
    btn:SetHeight(POST_HEIGHT)
    btn:SetText('Post')
    gui.set_primary(btn)
    btn:SetScript('OnClick', post_auction)
    -- hovering a faded Post button says why (build 3: "hovering the greyed out button does nothing"); the same reason is
    -- in the words under it
    btn:SetMotionScriptsWhileDisabled(true)
    btn:SetScript('OnEnter', function(self)
        local reason = not self:IsEnabled() and disabled_reason()
        GameTooltip:SetOwner(self, 'ANCHOR_BOTTOM')
        if reason then
            GameTooltip:AddLine(reason, 1, 1, 1, true)
        else
            GameTooltip:AddLine('Post')
            GameTooltip:AddLine('Puts the item up for auction as the form says: how many, at what price, for how long. One click, one post.', 1, 1, 1, true)
        end
        -- the key the player bound to Post (2026-11-26, the second critique's issue 6), when there is one
        local key = tp.bound_key('post')
        if key then
            local note = gui.note('Key: ' .. key)
            GameTooltip:AddLine(note[1], note[2], note[3], note[4])
        end
        GameTooltip:Show()
    end)
    btn:SetScript('OnLeave', function() GameTooltip:Hide() end)
    -- exported for the gamepad's Y (gamepad.lua)
    M.post_button = btn
end
do
    local label = gui.label(frame.parameters, gui.font_size.small)
    gui.text_color(label, tp.color.text.enabled)
    label:SetJustifyH('LEFT')
    label:SetWordWrap(true)
    post_message = label
    post_message_hover = gui.hint_text(label, 'Post', function()
        local text = label:GetText()
        return text ~= '' and text or nil
    end, gui.note('What the last post did, or why Post is faded.'))
end

-- The warning box shown or hidden (core.lua, update_item_configuration): the form laid out again, the deposit under it
function M.set_vendor_warning(on)
    on = on and true or false
    if on == (vendor_warning:IsShown() and true or false) then
        return
    end
    if on then vendor_warning:Show() else vendor_warning:Hide() end
    layout_parameters(laid_commodity)
end

-- The form, top to bottom, at the sheet's column's width (its regions anchored at its left and right). A trade good: a
-- quantity and one price; gear: a count, a starting bid and a buyout. form_height says how high it stands; the sheet is
-- told when that changed (sheet.layout_details).
local form_height = 0
function M.layout_parameters(commodity)
    if commodity == nil then commodity = laid_commodity ~= false end
    laid_commodity = commodity
    local form = frame.parameters
    local y = 0
    local function row(control, caption, height)
        height = height or gui.CONTROL_HEIGHT
        if caption then
            caption:ClearAllPoints()
            caption:SetPoint('LEFT', form, 'TOPLEFT', 0, -(y + height / 2))
        end
        control:ClearAllPoints()
        control:SetPoint('TOPLEFT', form, 'TOPLEFT', LABEL_W + (control.indent or 0), -y)
        y = y + height + gui.GAP
    end
    local function across(region, height, right)
        region:ClearAllPoints()
        region:SetPoint('TOPLEFT', form, 'TOPLEFT', 0, -y)
        region:SetPoint('TOPRIGHT', form, 'TOPRIGHT', 0, -y)
        if height then region:SetHeight(height) end
        y = y + (height or LINE) + (right or 0)
    end
    local function receipt_row(label, amount, height)
        label:ClearAllPoints()
        label:SetPoint('TOPLEFT', form, 'TOPLEFT', 0, -y)
        amount:ClearAllPoints()
        amount:SetPoint('TOPRIGHT', form, 'TOPRIGHT', 0, -y)
        y = y + (height or LINE)
    end
    -- (the minus button left of the count's box: the box stands a button and a gap in)
    stack_count_input.indent = STEP_W + 3
    row(stack_count_input, stack_count_input.caption)
    row(duration_dropdown, duration_dropdown.caption)
    if commodity then
        stack_count_input.caption:SetText('Quantity')
        unit_buyout_price_input:SetWidth(FIELD_W)
        unit_buyout_price_input:SetHeight(ONE_FIELD_HEIGHT)
        unit_buyout_price_input:SetFontSize(gui.font_size.large) -- (a trade good's one price, as gear's two: 22 until 2026-12-02)
        unit_buyout_price_input.caption:SetText('Price each') -- (one item's: PER ITEM over the fields until 2026-11-26)
        row(unit_buyout_price_input, unit_buyout_price_input.caption, ONE_FIELD_HEIGHT)
    else
        stack_count_input.caption:SetText('Count')
        unit_start_price_input:SetWidth(FIELD_W)
        unit_start_price_input:SetHeight(FIELD_HEIGHT)
        row(unit_start_price_input, unit_start_price_input.caption)
        unit_buyout_price_input:SetWidth(FIELD_W)
        unit_buyout_price_input:SetHeight(FIELD_HEIGHT)
        unit_buyout_price_input:SetFontSize(gui.font_size.large)
        unit_buyout_price_input.caption:SetText('Buyout')
        row(unit_buyout_price_input, unit_buyout_price_input.caption)
    end
    -- the note, from the fields' left
    price_note:ClearAllPoints()
    price_note:SetPoint('TOPLEFT', form, 'TOPLEFT', LABEL_W, -y)
    price_note:SetPoint('TOPRIGHT', undercut_button, 'TOPLEFT', -gui.GAP, -y)
    undercut_button:ClearAllPoints()
    undercut_button:SetPoint('TOPRIGHT', form, 'TOPRIGHT', 0, -y - 1)
    y = y + max(NOTE_LINE, undercut_button:GetHeight()) + gui.GAP
    -- the receipt
    receipt_row(posting_summary, total_summary)
    receipt_row(cut_label, cut_summary)
    y = y + 2
    across(receipt_rule, 1, 3)
    receipt_row(net_label, net_summary, 22)
    across(net_detail, LINE)
    if vendor_warning:IsShown() then
        across(vendor_warning, gui.CONTROL_HEIGHT, gui.GAP)
    end
    receipt_row(deposit_label, deposit)
    y = y + gui.GAP
    across(post_button, POST_HEIGHT, 4)
    across(post_message, 2 * NOTE_LINE + 2, gui.GAP)
    if frame.bid_listing:IsShown() then
        across(frame.bid_listing, BID_LIST_HEIGHT, gui.GAP)
    end
    if y ~= form_height then
        form_height = y
        frame.parameters:SetHeight(max(1, y))
        if sheet.details_host() == sell_host then sheet.layout_details() end
    end
end
function M.form_height()
    return form_height
end

-- the bid list under Post while /prince post bid is on (Settings, /prince post bid); applied at login and whenever the
-- setting changes
function M.apply_bid_layout()
    if tp.account_data.post_bid then
        bid_listing:SetColInfo(tp.account_data.post_bid == 'unit' and SELL_COLUMNS.bid_unit or SELL_COLUMNS.bid_stack)
        frame.bid_listing:Show()
    else
        frame.bid_listing:Hide()
    end
    layout_parameters(laid_commodity)
    -- the tables are filled again on the next update
    refresh = true
end

-- The sheet at full size beside the bag list (gui/sheet.lua, a host: 0.10, item 6), on the item chosen: its action the
-- posting form; For sale now the item's listings as read here, your post among them, a click posting at a row's price;
-- the ways it pays for one, after the cut and the deposits; Hide from this list at the head's right.
local function sell_row()
    if not selected_item then
        return
    end
    selected_item.sheet_row = selected_item.sheet_row or sheet.item_row(selected_item, nil, selected_item.key)
    return selected_item.sheet_row
end
M.sell_host = sheet.host('sell', {
    parent = frame.sheet_area,
    watch = frame,
    bottom = 0,
    shrink = function() end,
    fixed_size = 'full',
    -- (For sale now's % of usual on the seller's scale: caution far from usual either way)
    seller = true,
    -- the form's column wider than the others (spans of three): its rows want about 274 at the smallest window; the
    -- parts after it flow as every tab's do (sheet.FLOW)
    layout = {
        {{span = 3, 'item'}},
        {flow = sheet.FLOW, first = 'action', spans = {1.2, .9, .9}},
        {{span = 2, 'chart'}, {span = 1, 'hours'}},
    },
    width = function() return (frame.sheet_area:GetWidth() or 0) > 0 and frame.sheet_area:GetWidth() or SMALLEST_PANEL end,
    selection = function() return sell_row() end,
    listings = function() return sheet_listings() end,
    action = frame.parameters,
    action_height = function() return form_height end,
    item_line = function() return selected_item and (selected_item.count .. ' in your bags') or '' end,
    drop = select_cursor_item,
    search = function() search_selected_item() end,
    now_click = function(row) take_listing_price(row) end,
    now_selected = function(row) return listing_price_taken(row) end,
    price_click = function(row) take_usual_price(row) end,
    price_click_words = 'Click to post at it.',
    pending = function() return pending_post() end,
    ways = function() return sell_ways() end,
    reread = function() refresh_button_click() end,
})
sheet.set_links(sell_host, hide_box)

function tp.event.LOADED()
	apply_bid_layout()
end

-- The figures expanded or compact by their toggle at their right end (gui.figures_toggle, 2026-12-02). The bag list and
-- the sheet hang from the main event's top, so they follow it.
M.figures_toggle = gui.figures_toggle(figures_row, {{frame.content, 'TOPLEFT'}}, 'Post')
