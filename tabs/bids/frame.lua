select(2, ...) 'tp.tabs.bids'

local tp = require 'tp'
local info = require 'tp.util.info'
local gui = require 'tp.gui'
local auction_listing = require 'tp.gui.auction_listing'
local search_tab = require 'tp.tabs.search'
local sheet = require 'tp.gui.sheet' -- Trade Prince 0.10: the sheet beside the table

-- Trade Prince (the owner, 2026-11-26: "make sure all tabs follow roughly the same format, i.e. header
-- (static), main action bar, scan / search, etc. filters, key metrics ..., and then the main event"): the
-- page as every tab has it (gui.page_row). The action row: Buyout, the gold one, and what the selected bid
-- stands at; Bid at the right (they stood in the bar under the table, where the Auctions tab's cancel was
-- not found: 0.6.1). The filter row: nothing narrows the bids, a few at a time on Forever, so it holds
-- only Figures and Side panel at its right end, where every tab has them (2026-11-26: Side panel stood in
-- four places). The figures at the top of the content while Figures is ticked; the table under them, or in
-- their room.
frame = CreateFrame('Frame', nil, tp.frame)
frame:SetAllPoints(tp.frame.body)
frame:SetScript('OnUpdate', on_update)
frame:Hide()

-- the main event: the table, under the figures (FIGURE_ROOM) while they show, else in their room: its top
-- is Figures' (gui.figures_toggle, below); its bottom right is the content's, which the side panel moves
frame.listing = gui.panel(frame)
frame.listing:SetPoint('BOTTOMRIGHT', tp.frame.content, 'BOTTOMRIGHT', 0, 0)

listing = auction_listing.new(frame.listing, gui.TABLE_ROW, auction_listing.bids_columns)
-- each bid on its own row: two bids at one buyout are two auctions
listing.one_row_each = true
listing:SetSort(1, 2, 3, 4, 5, 6, 7, 8, 9)
listing:Reset()
listing.alt_hint = 'Alt-click: buyout  ·  Alt-right-click: bid'
listing:SetHandler('OnClick', function(row, button)
	if IsAltKeyDown() and tp.account_data.action_shortcuts then
		if listing:GetSelection() and listing:GetSelection().record == row.record then
			if button == 'LeftButton' then
				buyout_button:Click()
			elseif button == 'RightButton' then
				bid_button:Click()
			end
		end
	elseif button == 'RightButton' then
		search_tab.find_item(row.record.item_id)
	end
end)

-- an empty list says what will appear in it (core.lua sets it when the list is read)
M.empty_label = gui.empty_label(frame.listing)

-- The action row (gui.page_row 1): Refresh, which reads your bids again now, and the tab's state after it (0.10, item 11:
-- row 1 is what the tab does; the picked bid's state stood here until then, and is in the sheet under its buttons). The
-- bid picked is acted on in the sheet (gui/sheet.lua; 0.10, item 4: Buyout and Bid stood in this row until then): Buy
-- out across, Bid at its right, under its verdict and sum.
-- Since the final critique (2026-11-26) the two buttons name the money they spend, "Buy out for 15g" and "Bid 9g 56s"
-- (the least that beats), and stand together (core.lua, button_texts).
M.action_row = gui.page_row(frame, 1)
-- (the sheet takes it while it shows a bid: sheet.pane_host's action, below)
local action = CreateFrame('Frame', nil, frame)
-- the buttons, and under them what the picked bid stands at (core.lua, state_text)
-- (and since 0.10, item 20, what the bid is worth: "a bid gave no way to judge bidding again")
ACTION_HEIGHT = gui.CONTROL_HEIGHT + 6 + 4 + 16 + 16
action:SetHeight(ACTION_HEIGHT)
action:Hide()
M.action = action
do
    local btn = gui.button(action)
    btn:SetPoint('TOPLEFT', action, 'TOPLEFT', 0, 0)
    btn:SetHeight(gui.CONTROL_HEIGHT + 6)
    btn:SetText('Buyout')
    btn:Disable()
    btn:SetScript('OnClick', function() place_bid(true) end)
    gui.set_primary(btn) -- the one gold button here: it ends the auction in your favor (Bid takes it when it alone can be pressed: core.lua, light_next_step)
    btn:SetMotionScriptsWhileDisabled(true)
    gui.hint(btn, 'Buyout', 'Buys the auction selected at its buyout price, now: the price on the button.', gui.note('Faded when it has no buyout or nothing is selected.'))
    -- exported for the gamepad's Y (gamepad.lua)
    M.buyout_button = btn
end
do
    local btn = gui.button(action)
    btn:SetPoint('TOPRIGHT', action, 'TOPRIGHT', 0, 0)
    btn:SetHeight(gui.CONTROL_HEIGHT + 6)
    btn:SetText('Bid')
    btn:Disable()
    btn:SetScript('OnClick', function() place_bid() end)
    btn:SetMotionScriptsWhileDisabled(true)
    gui.hint(btn, 'Bid', 'Bids again on the auction selected: the least that beats the highest bid, the amount on the button.', gui.note('Faded while you are the highest bidder or nothing is selected.'))
    bid_button = btn
    buyout_button:SetPoint('RIGHT', btn, 'LEFT', -gui.GAP, 0)
end
do
    -- what the picked bid stands at, under the buttons (core.lua, state_text)
    local label = gui.label(action, gui.font_size.small)
    gui.text_color(label, tp.color.text.enabled)
    label:SetPoint('TOPLEFT', action, 'TOPLEFT', 0, -(gui.CONTROL_HEIGHT + 6 + 4))
    label:SetPoint('TOPRIGHT', action, 'TOPRIGHT', 0, -(gui.CONTROL_HEIGHT + 6 + 4))
    label:SetJustifyH('LEFT')
    pick_label = label
    -- the bid against the item's usual price, and what one brings posted again after the cut (core.lua, worth_text)
    local worth = gui.label(action, gui.font_size.small)
    gui.text_color(worth, tp.color.label.enabled)
    worth:SetPoint('TOPLEFT', label, 'BOTTOMLEFT', 0, -2)
    worth:SetPoint('TOPRIGHT', label, 'BOTTOMRIGHT', 0, -2)
    worth:SetJustifyH('LEFT')
    worth_label = worth
end
do
    -- Refresh: your bids read again now (tp.query_bids; they also follow the game's bid events, and every
    -- REFRESH_SECONDS). The read tone, as every read but the Full scan: the tab's money is spent in the sheet.
    local btn = gui.button(action_row)
    btn:SetPoint('LEFT', action_row, 'LEFT', 0, 0)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetWidth(80)
    btn:SetText('Refresh')
    gui.set_tone(btn, 'read')
    btn:SetScript('OnClick', function() refresh_bids() end)
    gui.hint(btn, 'Refresh', 'Reads your bids again now. They also follow the auction house as bids change.')
    refresh_button = btn
    -- the tab's state, in white words after it (core.lua, row_state_text): how old the read is
    local label = gui.label(action_row, gui.ROW_FONT)
    gui.text_color(label, tp.color.text.enabled)
    label:SetPoint('LEFT', btn, 'RIGHT', gui.TEXT_GAP, 0)
    label:SetPoint('RIGHT', action_row, 'RIGHT', 0, 0)
    label:SetJustifyH('LEFT')
    state_label = label
end

-- No filter row since 0.10 (item 13; tp.tab's rows): a Side panel box was all it held, and a pick opens the sheet now.
-- The sheet (gui/sheet.lua) beside the table, for the bid picked: what is listed for that item now. As on the Auctions
-- tab, the table is a panel of its own, so the sheet gets one too, shown while a bid is picked, from where the table starts.

-- (no line between the two rows since 2026-11-26, the second critique's issue 3: the title bar ends in a
-- hairline, and a tab's two rows go together under it)

-- Trade Prince 0.6.2 (the owner, 2026-11-25: "you can use some of the screen space to show this in a better
-- way by making the table take up a bit less space"): three figures over the table, from the list as it
-- was read (core.lua, show_figures). A fourth, the auctions won with the item still in the mail, is not
-- here: the tab cannot know it. The mailbox is read only while it is open (core/ledger.lua), its
-- "Bought" mails are buyouts too, and an auction you led that leaves the bid list was won or bought
-- out by another, which the list does not say. Since 2026-11-26 at the top of the content, and without
-- icons (the owner, 2026-11-26: the minimal look, no icons on the figure tiles). Since 0.10 (item 12) Winning and
-- Outbid filter the table: a click lists only theirs (core.lua, show), again all of them (gui.figures, spec.filter).
figures = gui.figures(frame, {
    {key = 'bids', title = 'Your bids', tip = 'How many auctions you have bid on, and the gold your bids hold: what you bid where you are still the highest bidder. Where you were outbid, your gold came back by mail.'},
    {key = 'winning', title = 'Winning', filter = 'winning', tip = 'How many of your bids are the highest. When the auction ends, the item comes to you by mail. Under it: how many of them end within ' .. info.time_left_label(info.SOON_STEP) .. '.'},
    {key = 'outbid', title = 'Outbid', filter = 'outbid', tip = 'How many of your bids someone else has beaten. Your gold for them came back by mail; bid again to win the item.'},
}, {filter = function() return show ~= 'all' and show or nil end, set_filter = function(key) set_show(key or 'all') end})
listing.view_filter = function(_, records) return view(records) end
figures:SetPoint('TOPLEFT', tp.frame.content, 'TOPLEFT', 0, 0)
figures:SetPoint('TOPRIGHT', tp.frame.content, 'TOPRIGHT', 0, 0)
-- the figures expanded or compact by their toggle at their right end (gui.figures_toggle, 2026-12-02); the side
-- panel from the table's top
M.figures_toggle = gui.figures_toggle(figures, {{frame.listing, 'TOPLEFT'}}, 'Bids')
sheet.pane_host('bids', {watch = frame, top = {figures_toggle.top, 'TOPRIGHT', 0, 0}, table = frame.listing, listing = listing,
    action = action, action_height = function() return ACTION_HEIGHT end, list = listing, full_columns = {'Item', 'Status'}})
