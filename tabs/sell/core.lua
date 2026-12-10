select(2, ...) 'tp.tabs.sell'

-- Keep this file's module table: the loader reuses the global M name for other tabs.
local sell = M
local tp = require 'tp'
local info = require 'tp.util.info'
local sort_util = require 'tp.util.sort'
local persistence = require 'tp.util.persistence'
local money = require 'tp.util.money'
local scan_util = require 'tp.util.scan'
local scan = require 'tp.core.scan'
local history = require 'tp.core.history'
local item_listing = require 'tp.gui.item_listing'
local al = require 'tp.gui.auction_listing'
local gui = require 'tp.gui'
local deals_tab = require 'tp.tabs.deals' -- Trade Prince: whether the Deals tab is idle (open_waiting_purchase)
local own_sales = require 'tp.core.own_sales' -- Trade Prince: the player's own sell-through
local deposits = require 'tp.core.deposits' -- Trade Prince: deposits learned for profits elsewhere
local prices = require 'tp.core.price' -- Trade Prince: the one price layer (a thin item's bait line, what sells)
local outcomes = require 'tp.core.outcomes' -- Trade Prince: the cut your house takes
local item_facts = require 'tp.core.item_facts' -- Trade Prince 0.10: listing rows, how long ago
local guard = require 'tp.core.guard' -- Trade Prince 0.10: the dry run (post_auction)
local held = require 'tp.core.held' -- Trade Prince 0.11: the lots you hold from the Deals tab, each with its plan
local posts = require 'tp.core.posts' -- Trade Prince 0.11.1: a post's line taken out when its confirm is turned down
local post_price = require 'tp.core.post_price' -- Trade Prince 0.11.3: the one price to post at
local round_price = post_price.round
-- (bound by name, not as locals: a test stands in for one by this module's variable; charts.lua bound them until 0.10)
post_time_text = item_facts.post_time_text

local tab = tp.tab 'Post'

-- the item whose price is picked once its listings are in (auto_pick_price), and
-- which items' listings are complete enough to pick from
local auto_price_key
listings_ready = {} -- (a module's variable, not a local, so a test can mark a read done)
-- items whose reading was stopped before all their listings were in
local listings_stopped = {}
-- when each item's listings were last read whole (the action row's state, state_text)
listings_read_at = {}
-- Trade Prince: the price picked by itself and the bait it passed over ({price, units}), for the note
local auto_selection, auto_bait

local settings_schema = {'tuple', '#', {duration='number'}, {start_price='number'}, {buyout_price='number'}, {hidden='boolean'}}

local inventory_records, bid_records, buyout_records = {}, {}, {}

-- a value the tab does not have: the one mark every table uses (gui.MISSING, a dash in the note gray; the
-- final critique of 2026-11-26, issue 10: "---" and "none" here until then)
M.MISSING = gui.MISSING or tp.color.gray('-')

-- Forever: duration options 1-3 of the auction house (see info.duration_hours for their lengths)
M.DURATION_2, M.DURATION_8, M.DURATION_24 = 1, 2, 3

refresh = true
queue_stale = nil -- (0.11.1) Post all's window to draw again at the next check: a row's listings read ahead (read_listings)

-- single state table for an in-flight post (replaces 6 loose flags). `posting` is kept in sync
-- for existing tests and disabled_reason.
local post_state
posting = nil

selected_item = nil

local function set_post_state(state)
    post_state = state
    posting = state and state.mode or nil
end

local function finish_post_state(outcome)
    if post_state then
        if outcome and not post_state.outcome then
            post_state.outcome = outcome
        end
        post_state.pending = nil
        post_state.mode = nil
        post_state.done = true
    end
    posting = nil
end

function get_default_settings()
	return { duration = tp.account_data.post_duration, start_price = 0, buyout_price = 0, hidden = false }
end

function tp.event.AUCTION_HOUSE_LOADED()
    for slot in info.inventory() do
        TradePrinceTooltip:SetBagItem(unpack(slot))
    end
end

-- (the addon's own popups, tp.popups: main.lua; shown by tp.show_popup)
tp.popups.POST_CONFIRM = {
    text = '%s',
    button1 = ACCEPT,
    button2 = CANCEL,
    OnAccept = function()
        confirm_post()
    end,
    OnCancel = function()
        -- (0.11.1) a confirm turned down: no auction, so its line goes from the post log (core/posts.lua)
        if post_state and post_state.pending then
            posts.withdraw()
        end
        finish_post_state(post_state and post_state.pending and 'cancelled' or nil)
    end,
}

function tp.event.LOADED()
    -- Forever: the server can ask to confirm a post (e.g. a price far from the market); Trade Prince shows its own dialog
    tp.event_listener('AUCTION_HOUSE_POST_WARNING', function()
        if post_state and post_state.pending then
            tp.show_popup('POST_CONFIRM', CONFIRM_AUCTION_POSTING_TEXT)
        end
    end)
    tp.event_listener('AUCTION_HOUSE_POST_ERROR', function()
        if post_state and post_state.pending then
            tp.show_popup('POST_CONFIRM', AUCTION_POSTING_ERROR_TEXT)
        end
    end)
    -- the game's own error text while a post is under way (it shows it in
    -- red at the top of the screen, easy to miss) is repeated in the Post tab if the post fails
    -- (a message the game keeps secret from addons is not kept: it is not read, and the result says what
    -- it can without it; main.lua, place_bid, says more)
    tp.event_listener('UI_ERROR_MESSAGE', function(_, text)
        if post_state and not post_state.done and type(text) == 'string' and not (issecretvalue and issecretvalue(text)) then
            post_state.error_text = text
        end
    end)
    -- (0.11.1) the listings kept (LISTINGS_FRESH) are one house's: the next house opened may be the other one
    tp.event_listener('AUCTION_HOUSE_CLOSED', function()
        clear_auctions()
    end)
    tp.event_listener('AUCTION_HOUSE_SHOW_ERROR', function()
        if post_state and not post_state.done then
            tp.hide_popup('POST_CONFIRM')
            finish_post_state('refused')
        end
    end)
    local function check_post_bags()
        if post_state and not post_state.done then
            local remaining = bag_count(post_state.item_key)
            if post_state.mode == 'single' and remaining <= post_state.expected_bags then
                finish_post_state()
            elseif remaining < post_state.last_bags then
                post_state.last_bags = remaining
                post_state.updated_at = GetTime()
            end
        end
    end
    local function sync_inventory()
        update_inventory_records(false, true)
        -- (0.11.1) Post all's rows follow the bags (an item come back from the mail, one gone), and what came is read ahead
        if post_all_active() then
            queue_rebuild()
        end
        read_ahead_soon()
        if selected_item then
            local found
            for _, record in pairs(inventory_records) do
                if record.key == selected_item.key then
                    found = record
                    break
                end
            end
            if found then
                if selected_item ~= found then
                    selected_item.count = found.count
                    selected_item.item_location = found.item_location
                end
                quantity_update(false)
            else
                local next_item = next_item_after(selected_item.name, selected_item.key)
                selected_item = nil
                if next_item then
                    update_item(next_item)
                end
            end
        end
        refresh = true
    end
    -- only a bag change that removed all posted units ends the wait: an unrelated bag change
    -- (loot, a quest item) or an earlier slot of a multi-item post must not end it early
    tp.event_listener('BAG_UPDATE', check_post_bags)
    tp.event_listener('BAG_UPDATE_DELAYED', function()
        if post_state then
            if not post_state.done then
                check_post_bags()
            end
        elseif frame and frame:IsShown() then
            sync_inventory()
        elseif deals_tab.idle() then
            open_waiting_purchase() -- Trade Prince: a Deals purchase reached the bags
        end
    end)
    tp.event_listener('AUCTION_MULTISELL_START', function()
        if post_state and post_state.mode == 'multi' then
            post_state.updated_at = GetTime()
        end
    end)
    tp.event_listener('AUCTION_HOUSE_AUCTION_CREATED', function()
        if post_state and not post_state.done then
            post_state.updated_at = GetTime()
        end
    end)
    tp.event_listener('AUCTION_MULTISELL_FAILURE', function()
        if post_state and not post_state.done then
            finish_post_state()
        end
    end)
    tp.event_listener('AUCTION_MULTISELL_UPDATE', function(count, total)
        if post_state and post_state.mode == 'multi' then
            -- reset the silence timer on every step so posting 8+ gear items
            -- does not hit the 5-second timeout mid-batch.
            post_state.updated_at = GetTime()
            if total and total > 0 and count == total then
                post_state.expected_bags = max(0, post_state.bags_before - total)
                -- Only finish immediately if ALL posted items have already left the bags; checking
                -- < bags_before fired early on every 2+ item post as soon as item 1 left.
                if bag_count(post_state.item_key) <= post_state.expected_bags then
                    finish_post_state()
                else
                    post_state.mode = 'single'
                    posting = 'single'
                end
            end
        end
    end)
end

function tp.event.PLAYER_LOGIN()
	data = tp.faction_data.post
end

function read_settings(item_key)
	item_key = item_key or selected_item.key
	return data[item_key] and persistence.read(settings_schema, data[item_key]) or get_default_settings()
end
function write_settings(settings, item_key)
	item_key = item_key or selected_item.key
	data[item_key] = persistence.write(settings_schema, settings)
end

do
	local bid_selections, buyout_selections = {}, {}
	function get_bid_selection()
		return bid_selections[selected_item.key]
	end
	function set_bid_selection(record)
		bid_selections[selected_item.key] = record
	end
	function get_buyout_selection()
		return buyout_selections[selected_item.key]
	end
	function set_buyout_selection(record)
		buyout_selections[selected_item.key] = record
	end
end

function refresh_button_click()
	scan.abort()
	refresh_entries()
	refresh = true
end

function tab.OPEN()
    frame:Show()
    update_inventory_records(true)
    refresh = true
    update_post_done()
    open_purchase() -- Trade Prince: on a Deals purchase waiting in the bags (open_waiting_purchase)
    -- the Post button shows at once whether it can be pressed (nothing is selected yet)
    validate_parameters()
    read_ahead_soon() -- (0.11.1: the bag list's listings read ahead from the first)
end

function tab.CLOSE()
    close_post_all('tab close') -- (0.11: Post all walks this tab)
    selected_item = nil
    ClearCursor()
    frame:Hide()
    tp.status_bar:set_done(false)
end

-- the status bar turns gold once the listings of the item being posted are in, like a
-- finished search on the Search tab, and goes back to normal for another item or another tab.
-- Only while the Post tab is shown, so it never changes the Search tab's bar.
function M.update_post_done()
    if frame:IsShown() then
        tp.status_bar:set_done(selected_item and listings_ready[selected_item.key] and true or false)
    end
end

-- bag items are told apart by their price key, which keeps gear endings apart (info.price_key)
function tab.USE_ITEM(item_id, suffix_id, name)
	select_item(info.price_key(item_id, name))
end

function get_unit_start_price()
	return selected_item and read_settings().start_price or 0
end

function set_unit_start_price(amount)
	local settings = read_settings()
	settings.start_price = amount > 0 and round_price(amount) or 0
	write_settings(settings)
end

function get_unit_buyout_price()
	return selected_item and read_settings().buyout_price or 0
end

function set_unit_buyout_price(amount)
	local settings = read_settings()
	settings.buyout_price = amount > 0 and round_price(amount) or 0
	write_settings(settings)
end

-- The items in the list on the left, in the order shown: by what each brings, the most first (the
-- owner's design: "by value"), or by name (Sort, kept in account_data.sell_sort). What
-- has no price comes last, by name.
function M.sell_sort()
	return tp.account_data and tp.account_data.sell_sort == 'name' and 'name' or 'value'
end
function M.in_order(records)
	if sell_sort() == 'name' or not bag_line then
		sort(records, function(a, b) return a.name < b.name end)
		return records
	end
	local value = {}
	for _, record in ipairs(records) do
		value[record] = bag_line(record).value or -1
	end
	sort(records, function(a, b)
		if value[a] ~= value[b] then return value[a] > value[b] end
		return a.name < b.name
	end)
	return records
end
-- (and how many of the bag's items are hidden from it, for the filter row's count: hidden_items)
hidden_items = 0
function visible_inventory()
	local showing, hidden = show_hidden_checkbox:GetChecked(), 0
	local records = tp.values(tp.filter(tp.copy(inventory_records), function(record)
		local settings = read_settings(record.key)
		if record.count > 0 and settings.hidden then
			hidden = hidden + 1
		end
		return record.count > 0 and (not settings.hidden or showing)
	end))
	M.hidden_items = hidden
	return in_order(records)
end

-- (what each row says is worked out again at most every few seconds: the list is filled again at
-- every change on the tab, a letter typed in a price box too, and working out thirty items' ways
-- at each would be felt)
local lines_at = 0
function update_inventory_listing()
	if forget_lines and GetTime() - lines_at > 5 then
		forget_lines()
		lines_at = GetTime()
	end
	local records = visible_inventory()
	item_listing.populate(inventory_listing, records)
	if update_bag_summary then update_bag_summary(records) end
end

-- after everything of an item was posted, the next item in the list is selected,
-- so posting several items is one click each. The next one is the one after it in the list's own
-- order: by name in a list given or sorted by name; else the next worth posting from the top (the
-- item posted has left the list, and the list is by value).
function M.next_item_after(name, key, records)
	local best
	local by_name = records ~= nil or sell_sort() == 'name'
	-- Trade Prince: the posting queue: only what is worth posting (rules.lua)
	for _, record in ipairs(queue(records or visible_inventory())) do
		if record.key ~= key and record.count > 0 then
			if not by_name then
				return record
			elseif record.name > name and (not best or record.name < best.name) then
				best = record
			end
		end
	end
	return best
end

-- The bid list (under Post while /prince post bid is on; the price list beside it until 0.10, now the sheet's For sale
-- now): a row per price, the item's usual price among them.
-- Trade Prince (2026-11-26, the critique's issue 5: the list had five color meanings): your own units in
-- the mark every table has for them, brackets (gui/auction_listing.lua's For sale; green here until then,
-- yellow until the second critique); prices in white, those under yours too (they were red: a price
-- under yours is competition, not money lost); the usual price's row says "usual" where it said "---",
-- its price white (it was green).
function update_auction_listing(listing, records)
	local rows = {}
	if selected_item then
		local historical_value = history.value(selected_item.key)
		local stack_size = stack_size_input:GetNumber()
		for _, record in pairs(records[selected_item.key] or empty) do
			local price = record.unit_price * (listing == 'bid' and tp.account_data.post_bid == 'stack' and record.stack_size or 1)
			-- units for sale at this price
			local units = record.count * (record.stack_size or 1)
			tinsert(rows, {
				cols = {
                { value = record.own and '(' .. units .. ')' or units },
				{ value = al.time_left(record.duration) },
				{ value = money.to_string(price, true) },
				{ value = historical_value and gui.percentage_historical(tp.round(price / historical_value * 100), nil, true) or MISSING },
            },
				record = record,
            })
		end
		if historical_value then
			tinsert(rows, {
				cols = {
				{ value = USUAL_ROW },
				{ value = MISSING },
				{ value = money.to_string(historical_value * (listing == 'bid' and tp.account_data.post_bid == 'stack' and stack_size_input:GetNumber() or 1), true) },
				{ value = gui.percentage_historical(100, nil, true) },
            },
				record = { historical_value = true, stack_size = stack_size, unit_price = historical_value }
            })
		end
		sort(rows, function(a, b)
			return sort_util.multi_lt(
				a.record.unit_price * (listing == 'bid' and a.record.stack_size or 1),
				b.record.unit_price * (listing == 'bid' and b.record.stack_size or 1),

				a.record.historical_value and 1 or 0,
				b.record.historical_value and 1 or 0,

				b.record.own and 0 or 1,
				a.record.own and 0 or 1,

				a.record.stack_size,
				b.record.stack_size,

				a.record.duration,
				b.record.duration
			)
		end)
	end
	if listing == 'bid' then
		bid_listing:SetData(rows)
	end
end

USUAL_ROW = 'usual'
function update_auction_listings()
	update_auction_listing('bid', bid_records)
end

-- The item's listings as the sheet's For sale now shows them (frame.lua, the Sell host's listings; 0.10: the Sell tab's
-- own price list until then): a row per unit price, the cheapest first, your own counted in them; nil while they are
-- read (the sheet says so), and when the read stopped (Refresh). Built again only when what was read changed: another
-- list, or another count of rows or of units in it (a row's units grow as the search answers with more at its price).
local kept_rows, kept_of, kept_count, kept_units, kept_key
function M.sheet_listings()
    if not selected_item then
        return nil
    end
    local key = selected_item.key
    if not listings_ready[key] then
        return nil
    end
    local list = buyout_records[key] or empty
    local count, units = 0, 0
    for _, record in pairs(list) do count, units = count + 1, units + record.count * (record.stack_size or 1) end
    if kept_of ~= list or kept_count ~= count or kept_units ~= units or kept_key ~= key then
        local rows, by_price = {}, {}
        for _, record in pairs(list) do
            local units = record.count * (record.stack_size or 1)
            item_facts.add_units(rows, by_price, record.unit_price, units, record.own and units or 0, record.duration)
        end
        kept_rows, kept_of, kept_count, kept_units, kept_key = item_facts.sort_rows(rows), list, count, units, key
    end
    return kept_rows
end

-- A click on a row of For sale now: post one copper under that listing (yours matched: selection_price),
-- or, on the price taken already, let go of it (0.10: a click on the price list's row did it)
local function listing_at(price_each)
    local found
    for _, record in pairs(selected_item and buyout_records[selected_item.key] or empty) do
        if record.unit_price == price_each and not (found and not found.own and record.own) then
            found = (not found or found.own) and record or found
        end
    end
    return found
end
function M.listing_price_taken(row)
    local taken = get_buyout_selection()
    return taken and not taken.auto and not taken.historical_value and not taken.other_ending and not row.pending and taken.unit_price == row.price or false
end
function M.take_listing_price(row)
    if row.pending then
        return
    end
    if listing_price_taken(row) then
        set_buyout_selection()
    else
        local record = listing_at(row.price)
        if record then set_buyout_selection(record) end
    end
    refresh = true
end

-- A click on the sheet's Usual: post at the usual price (0.10; the price list's usual row until then)
function M.take_usual_price(row)
    if selected_item and row.amount and row.amount > 0 then
        set_buyout_selection({historical_value = true, stack_size = stack_size_input:GetNumber(), unit_price = row.amount})
        refresh = true
    end
end

-- your post to be among the listings: how many at your price (the sheet's pending row)
function M.pending_post()
    local each = selected_item and get_unit_buyout_price()
    if each and each > 0 then
        return {units = post_quantity(), price = each}
    end
end

-- What each way pays for one of the item chosen, after its cut and the deposits (the sheet's Ways it pays: Sell's own
-- outlets line said it until 0.10): posting at the normal AH, a vendor, disenchanting, the Blackwater AH, the best first
-- (each house by its name since 0.10.1: "Post here" was the normal house's figures at whichever house was open)
SELL_WAY_WORDS = outcomes.WAY_WORDS
function M.sell_ways()
    local outlet = selected_item and bag_outlet(selected_item)
    local rows = {}
    for _, way in ipairs(outlet and outlet.ways or empty) do
        tinsert(rows, {name = SELL_WAY_WORDS[way.kind] or way.kind, amount = way.amount, plain = true,
            note = way.short and format('Enchanting %d', way.short) or nil,
            tip = {SELL_WAY_WORDS[way.kind] or way.kind, {'What one brings this way, after its cut' .. (way.kind == 'post' and ' and the deposits likely lost' or '') .. '.'}}})
    end
    return #rows > 1 and rows or nil
end

function M.select_item(item_key)
    for _, inventory_record in pairs(tp.filter(tp.copy(inventory_records), function(record) return record.count > 0 end)) do
        if inventory_record.key == item_key then
            update_item(inventory_record)
            return
        end
    end
end

-- Trade Prince (2026-11-25, roadmap 0.3 item 2): post straight after buying. What the Deals tab buys
-- goes to the mailbox (Code: AUCTION_HOUSE_ITEM_DELIVERY_DELAY_UPDATE; the buy bar says "On the way to
-- your mailbox"), so it can be posted once it is in the bags. Then the Sell tab opens on it (at the
-- one price to post at, as any item: auto_pick_price), ready for the player's click on Post,
-- at the first moment that takes nothing from the player:
--   - the auction house opens with it in the bags (back from the mailbox): Sell in place of Search;
--   - it reaches the bags while the Deals tab is shown and idle (sniper.idle: no deal selected, nothing
--     being bought or read for buying). Never in the middle of a buy. The rounds pause while Sell is
--     shown and go on when Deals is clicked again, the deals found kept, as after any change of tab;
--   - the Sell tab is opened with nothing selected.
-- Each purchase once a session, and only until its item is posted again (the post log). It never
-- posts: for OPENED_GUARD seconds after the tab opened by itself, Post takes no click, so a click
-- meant for the Deals table or the auctioneer cannot post. Off: the setting "Sell after a Deals
-- purchase" (account_data.post_after_buy = false; gui/settings.lua).
OPENED_GUARD = 1
local opened, opened_at = {}, nil

-- The newest Deals purchase waiting to be posted: a lot you hold (core/held.lua: what was posted since is off it), in
-- the bags, bought to sell at the house open (0.11, decision 40: a Blackwater deal at Blackwater, a Resell at the house
-- it was bought at; until then only a resale at the normal house, opened at Blackwater too), naming a price there, not
-- opened yet. Its log entry and price key; nil when there is none.
function M.waiting_purchase()
    if tp.account_data.post_after_buy == false then
        return
    end
    local house = outcomes.open_house()
    local found, found_key
    for key, lots in pairs(held.all()) do
        for _, lot in ipairs(lots.lots) do
            local entry = lot.entry
            if lot.plan.sell == house and lot.plan.price and (lot.bags or 0) > 0 and not opened[entry.time .. ':' .. entry.item_id]
                and (not found or entry.time > found.time) then
                found, found_key = entry, key
            end
        end
    end
    return found, found_key
end

-- the Sell tab on the waiting purchase; true when it is selected. Its price is picked once its listings
-- are in, as for any item (auto_pick_price).
function M.open_purchase()
    local entry, key = waiting_purchase()
    if not entry then
        return
    end
    opened[entry.time .. ':' .. entry.item_id] = true
    select_item(key)
    return selected_item and selected_item.key == key or nil
end

-- Switches to the Sell tab when a purchase waits (its OPEN selects it); true when it did. For the
-- moments above: the auction house opening (main.lua) and the bags changing on the Deals tab.
function M.open_waiting_purchase()
    local current = tp.get_tab()
    if (current and current.name == 'Post') or not waiting_purchase() then
        return
    end
    opened_at = GetTime()
    -- (false away from the auction house, where the Sell tab cannot be opened: tp.set_tab)
    return tp.set_tab(tp.tab_index_by_name('Post'))
end

function price_update()
    if selected_item then
        local historical_value = history.value(selected_item.key)
        if get_bid_selection() or get_buyout_selection() then
	        set_unit_start_price(selection_price(get_bid_selection() or get_buyout_selection()))
	        unit_start_price_input:SetText(money.to_string(get_unit_start_price(), true, nil, nil, true))
        end
        if get_buyout_selection() then
	        set_unit_buyout_price(selection_price(get_buyout_selection()))
	        unit_buyout_price_input:SetText(money.to_string(get_unit_buyout_price(), true, nil, nil, true))
        end
        -- (the seller's scale: white about usual, orange far from it either way; gui.percentage_historical)
        start_price_percentage:SetText(historical_value and gui.percentage_historical(tp.round(get_unit_start_price() / historical_value * 100), nil, true) or MISSING)
        buyout_price_percentage:SetText(historical_value and gui.percentage_historical(tp.round(get_unit_buyout_price() / historical_value * 100), nil, true) or MISSING)
        -- the line and what its mouse over says, from one moment (frame.lua)
        local line, detail = note_parts()
        price_note:SetText(line)
        price_note.detail = detail
    end
end

-- a post that does not happen always says why, in the Sell tab (after Post,
-- on the action row) and in chat.  clicked Post once and nothing happened, with no message.
-- Trade Prince (2026-11-26, the polish pass): in the colors the buy bar says a purchase in (gui/buy_bar.lua):
-- a post that went through white, a state in words (it was green, and a post is no money made yet); one
-- that did not, or went part of the way, the caution orange, a call to look (it was red, the color of money
-- lost, and a part post the tooltip's pale gold). done: whether it went through, which the line keeps only
-- until Post is ready again (update_post_message); the others are said in the chat too.
local message, message_color, message_until, message_done
M.POSTED_COLOR = tp.color.text.enabled
M.NOT_POSTED_COLOR = tp.color.orange

-- (said: already said in chat, by the dry run: core/guard.lua)
function M.show_post_message(text, color, seconds, said)
    color = color or NOT_POSTED_COLOR
    message, message_color, message_until = text, color, GetTime() + (seconds or 12)
    message_done = color == POSTED_COLOR
    if not message_done and not said then
        tp.print(text)
    end
    refresh = true
end

local NOT_POSTED = {
    gone = 'Not posted: the item is no longer in your bags.',
    -- the game locks an
    -- item for more reasons than these three, so the message names the others it can be
    locked = 'Not posted: the game is holding this item. Try again in a moment.',
    damaged = 'Not posted: this item must be repaired first.',
    invalid = 'Not posted: the auction house does not accept this item.',
    refused = 'Not posted: the auction house refused it.',
    timeout = 'No answer from the auction house. Check the Auctions tab before posting again.',
    cancelled = 'Not posted: you cancelled it.',
    unchanged = 'Not posted, it seems: the item is still in your bags.', -- (it said Trade Prince on screen until 2026-11-26)
}
M.NOT_POSTED = NOT_POSTED
M.LOCKED_DETAIL = 'The item may be on your mouse pointer, in a trade or the mail, or a post from a moment ago may still be on its way.'

-- empties Blizzard's own Sell tab, which locks the item it holds, while Trade Prince covers it
function M.release_blizzard_post_item()
    if AuctionHouseFrame and AuctionHouseFrame.ClearPostItem and not tp.blizzard_frame_shown() then
        AuctionHouseFrame:ClearPostItem()
    end
end

-- why no bag slot with the item can be posted (find_item_location found none)
function M.missing_item_reason(item_key)
    local reason = 'gone'
    for slot in info.inventory() do
        local item_info = info.container_item(unpack(slot))
        if item_info and item_info.price_key == item_key then
            local durability, max_durability = C_Container.GetContainerItemDurability(unpack(slot))
            if item_info.locked then
                return 'locked'
            elseif durability and max_durability and durability < max_durability then
                reason = 'damaged'
            elseif reason == 'gone' then
                reason = 'invalid'
            end
        end
    end
    return reason
end

-- how many of the item are in the bags, postable or not
-- from the slots' links alone (info.container_price_key). This runs
-- on every bag change while a post waits for its answer, and read a hidden tooltip for every slot.
function M.bag_count(item_key)
    local count = 0
    for slot in info.inventory() do
        local key, held = info.container_price_key(unpack(slot))
        if key == item_key then
            count = count + (held or 1)
        end
    end
    return count
end

-- the message after a post ends: how many left the bags against how many were meant to
function M.post_result_text(outcome, wanted, posted, name, error_text)
    if posted > 0 then
        if posted < wanted then
            return 'Posted ' .. posted .. ' of ' .. wanted .. ' × ' .. name .. (error_text and ('. The game said: ' .. error_text) or ''), NOT_POSTED_COLOR
        end
        return 'Posted ' .. posted .. ' × ' .. name, POSTED_COLOR
    end
    local text = NOT_POSTED[outcome] or NOT_POSTED.unchanged
    if error_text then
        text = text .. ' The game said: ' .. error_text
    end
    return text, NOT_POSTED_COLOR
end

-- Finds a bag slot holding the item that can be put up for auction
function find_item_location(item_key)
    for slot in info.inventory() do
        local item_info = info.container_item(unpack(slot))
        if item_info and item_info.auctionable and not item_info.locked and item_info.price_key == item_key then
            return item_info.item_location
        end
    end
end

function confirm_post()
    if post_state and post_state.pending then
        post_state.updated_at = GetTime()
        local post = post_state.pending
        post_state.pending = nil
        if post.commodity then
            C_AuctionHouse.ConfirmPostCommodity(post.location, post.duration, post.quantity, post.unit_price)
        else
            C_AuctionHouse.ConfirmPostItem(post.location, post.duration, post.quantity, post.bid, post.buyout)
        end
    end
end

-- Bid and buyout for an item auction. The server refuses a buyout that is not above the starting bid
-- ("Internal auction error"; Blizzard's own sell frame blocks it too), so a starting bid at or above
-- the buyout is left out and the item is posted for buyout only, at the price the player sees.
-- An empty starting bid is buyout only too, as in Blizzard's sell frame (it was posted with a 1s
-- bid, and Post asked for a price when only the buyout was typed).
function M.item_post_prices(start_price, buyout_price)
    local buyout = buyout_price > 0 and round_price(buyout_price) or nil
    local bid = start_price > 0 and round_price(start_price) or nil
    if buyout and bid and bid >= buyout then
        bid = nil
    end
    return bid, buyout
end

-- Forever: commodities are posted as one listing of (stack size x stack count) units at a unit price;
-- other items are posted as one auction per item.
function post_auction()
    -- a click posts only when Post may
    -- be pressed right now. The button is faded five times a second, so for a moment it could
    -- still be lit after the selection was gone (leaving the tab clears it): an error, or a post
    -- the tab would have refused.
    if not selected_item or disabled_reason() then
        validate_parameters()
        return
    end
    local item_key = selected_item.key

    local stack_size = stack_size_input:GetNumber()
    local stack_count = stack_count_input:GetNumber()
    local duration = duration_dropdown:GetIndex()

    local location = find_item_location(item_key)
    if not location and missing_item_reason(item_key) == 'locked' then
        -- Blizzard's Sell tab, open but invisible under Trade Prince, locks the
        -- item it holds. Trade Prince empties it after a bag right-click, but a bag addon can hand it the
        -- item another way (the player uses Bagnon). Let it go, unless the player has Blizzard's
        -- window up, and look again.
        release_blizzard_post_item()
        location = find_item_location(item_key)
    end
    if not location then
        local reason = missing_item_reason(item_key)
        show_post_message(NOT_POSTED[reason])
        if reason == 'locked' then
            -- the reasons in chat: the Post tab's message has room for two short lines
            tp.print(LOCKED_DETAIL)
        elseif reason == 'gone' then
            update_inventory_records()
        end
        return
    end

    tp.hide_popup('POST_CONFIRM')
    message = nil
    local bags_before = bag_count(item_key)
    local wanted = post_quantity()
    local name = selected_item.name or '?'
    local post, mode
    if selected_item.commodity then
        post = {
            commodity = true,
            location = location,
            duration = duration,
            quantity = stack_size * stack_count,
            unit_price = round_price(get_unit_buyout_price()),
        }
        mode = 'single'
    else
        local bid, buyout = item_post_prices(get_unit_start_price(), get_unit_buyout_price())
        post = {
            location = location,
            duration = duration,
            quantity = stack_count,
            bid = bid,
            buyout = buyout,
        }
        mode = stack_count == 1 and 'single' or 'multi'
    end

    -- the dry run (Settings; core/guard.lua): it stops here, before the request, and says what it would have posted,
    -- in chat and on the action row; the item stays picked and in the bags
    local price_words = post.commodity and money.to_string(post.unit_price, true) .. ' each'
        or post.buyout and money.to_string(post.buyout, true) .. (post.bid and ', bid ' .. money.to_string(post.bid, true) or '')
        or 'a bid of ' .. money.to_string(post.bid or 0, true)
    if guard.dry_run('post ' .. post.quantity .. ' × ' .. name .. ' at ' .. price_words) then
        show_post_message('Dry run, nothing sent: would post ' .. post.quantity .. ' at ' .. price_words .. '.', NOT_POSTED_COLOR, nil, true)
        return
    end

    -- set post_state before calling Blizzard's API so synchronous AUCTION_HOUSE_SHOW_ERROR or
    -- UI_ERROR_MESSAGE events are caught immediately instead of hanging 5 seconds for a timeout.
    local current_post = {
        mode = mode,
        pending = post,
        item_key = item_key,
        bags_before = bags_before,
        expected_bags = max(0, bags_before - wanted),
        last_bags = bags_before,
        updated_at = GetTime(),
    }
    set_post_state(current_post)
    local needs_confirm
    if post.commodity then
        needs_confirm = C_AuctionHouse.PostCommodity(post.location, post.duration, post.quantity, post.unit_price)
    else
        needs_confirm = C_AuctionHouse.PostItem(post.location, post.duration, post.quantity, post.bid, post.buyout)
    end
    if not needs_confirm and not current_post.done then
        current_post.pending = nil
    end

    local function complete_post()
        local outcome, error_text = current_post.outcome, current_post.error_text
        -- (0.11.1) the item's listings hold yours now: read again when it is picked (LISTINGS_FRESH)
        listings_read_at[item_key] = nil
        if post_state == current_post then
            set_post_state(nil)
        end
        local posted = max(0, bags_before - bag_count(item_key))
        local words = post_result_text(outcome, wanted, posted, name, error_text)
        show_post_message(words)
        update_inventory_records()
        -- (0.11) Post all's queue takes the next item itself (post_all.lua)
        if post_all_active() then
            refresh = true
            post_all_done(item_key, outcome, posted, wanted, words)
            return
        end
        local all_posted = true
        for _, record in pairs(inventory_records) do
            if record.key == item_key then
                all_posted = false
                break
            end
        end
        if selected_item and selected_item.key == item_key then
            if all_posted then
                local next_item = next_item_after(selected_item.name, item_key)
                selected_item = nil
                if next_item then
                    update_item(next_item)
                end
            else
                update_item(selected_item)
            end
        end
        refresh = true
    end

    if current_post.done then
        complete_post()
        return
    end

    tp.coro_thread(function()
        while post_state == current_post and not current_post.done do
            -- waits longer while a confirmation dialog is open
            if GetTime() - current_post.updated_at > (current_post.pending and 60 or 5) then
                tp.hide_popup('POST_CONFIRM')
                finish_post_state('timeout')
                break
            end
            -- this goes on after the player leaves the tab or closes the auction
            -- house; it used to stop there, and a post never answered left Post on "Posting..."
            -- (found with the slow test auction house). The result is still said in chat.
            tp.coro_wait()
        end
        complete_post()
    end)
end

-- The note under the price. Trade Prince (2026-11-25): ONE line, the fact that matters most for this
-- post, and every fact in full on mouse over (frame.lua). It had grown to five orange lines, break-even
-- said twice and the last cut off; the owner: "this is waaaaay to much text, noone will read that".
-- A fact is {rank, text, lines}: text the full sentence, for the mouse over; lines shorter ways to say
-- it, the longest first, for when the full one does not fit the line (note_line). The line is the
-- fact of the first rank here, in this order:
--   break_even  a Deals purchase priced under break-even: this post loses money (rules.lua)
--   plan        a Deals purchase bought to sell at the other house (0.11, decision 40; rules.lua, purchase_facts)
--   outlet      a vendor, disenchanting or Blackwater brings clearly more, or an upgrade keeps it:
--               posting is not the thing to do (outlets.lua)
--   unsold      your last postings of it ran out unsold, or it seldom sells for you: a price to step
--               down from (core/own_sales.lua)
--   tie         another way brings about what posting does (outlets.lua, TIE_SHARE)
--   bait        the cheapest listing was passed over as bait, so the price is not the lowest shown
--   rule        how the price was chosen: one copper under the cheapest other listing or what buyers pay, a bound, yours
-- Only on mouse over (no rank): what you paid on the Deals tab and the price it named, the hours it sells best, buyout
-- only. Orange only for caution: break-even and
-- what did not sell.
NOTE_RANKS = {'break_even', 'plan', 'outlet', 'unsold', 'tie', 'bait', 'rule'}
-- each rank's place in that order; a fact without one comes after them all
local NOTE_ORDER = {}
for i, rank in ipairs(NOTE_RANKS) do
    NOTE_ORDER[rank] = i
end

-- The line's room at the smallest window (1000 by 549): the form's column of the sheet (since 0.10; frame.lua, the Sell
-- host's layout), at about six pixels a character of the small words font, a coin icon two. In a wider window the line
-- has the room its width gives (note_chars), never less.
NOTE_CHARS = 39
NOTE_PIXELS = 6
function M.note_chars()
    local width = price_note and price_note:GetWidth() or 0
    return max(NOTE_CHARS, floor(width / NOTE_PIXELS))
end
function M.note_width(text)
    text = gsub(tostring(text or ''), '|c%x%x%x%x%x%x%x%x', '')
    text = gsub(gsub(text, FONT_COLOR_CODE_CLOSE, ''), '|r', '')
    text = gsub(gsub(text, '|A.-|a', '..'), '|T.-|t', '..')
    return strlen(text)
end

-- the longest of a fact's ways to say it that fits the line, else its shortest
function M.note_line(fact)
    if not fact then
        return ''
    end
    local last, room = fact.text, note_chars()
    for _, text in ipairs{fact.text, unpack(fact.lines or empty)} do
        if note_width(text) <= room then
            return text
        end
        last = text
    end
    return last
end

-- How the price was chosen (rank 'rule'): the one price to post at (rules.lua, picked_price), a bound that moved it, a
-- listing the player picked, the usual price, or the player's own.
local function price_fact(selection)
    local label = tp.color.label.enabled
    local function fact(text, ...)
        return {rank = 'rule', text = text, lines = {...}}
    end
    if not selection then
        return fact(label('Your own price'))
    elseif selection.rule then
        return fact(rule_note(selection), unpack(rule_lines(selection))) -- Trade Prince: a bound set it (rules.lua)
    elseif selection.auto and selection.basis == 'cheapest' then
        local rule = '1 copper under'
        return fact(label(rule .. ' (') .. money.to_string(selection.cheapest, true) .. label(')'), label(rule),
            label('1 copper under the lowest'))
    elseif selection.auto and selection.basis == 'paid' then
        local paid = '1 copper under what buyers paid'
        return fact(label(paid .. ': nobody else lists it'), label(paid))
    elseif selection.historical_value or selection.auto then
        return fact(label('The usual price for this item'))
    elseif selection.other_ending then
        return fact(label('None of this name for sale: the cheapest other ending'), label('The cheapest other ending'))
    elseif selection.own then
        return fact(label('Same as your own listing at ') .. money.to_string(selection.unit_price, true), label('Same as your own listing'))
    end
    local picked = '1 copper under the listing you picked'
    return fact(label(picked .. ' (') .. money.to_string(selection.unit_price, true) .. label(')'), label(picked))
end

-- every fact of the note, in no order (note_parts orders them)
function M.note_facts()
    local facts = {}
    local selection = get_buyout_selection() or get_bid_selection()
    tinsert(facts, price_fact(selection))
    -- Trade Prince: the bait the price picked by itself passed over (rules.lua, cheapest_listing); the
    -- line's only when the price is that of a listing (a bound's says why it is not)
    if auto_bait and selection and selection == auto_selection then
        local gray = tp.color.gray -- (the note gray: the dimmest is for what cannot be used or is gone)
        tinsert(facts, {rank = not selection.rule and 'bait' or nil,
            text = gray('Not matched, as bait: ') .. money.to_string(auto_bait.price, true) .. gray(format(' (%d), far under the rest', auto_bait.units)),
            lines = {gray('Not matched, as bait: ') .. money.to_short(auto_bait.price), gray('A bait listing was not matched')}})
    end
    if not selected_item then
        return facts
    end
    local id = selected_item.item_id
    -- Trade Prince: for a Deals purchase, what you paid, what the deal named and break-even (rules.lua)
    local price = get_unit_buyout_price() > 0 and get_unit_buyout_price() or get_unit_start_price()
    for _, fact in ipairs(purchase_facts(selected_item, price) or empty) do
        tinsert(facts, fact)
    end
    -- Trade Prince: your last postings of it that did not sell, and their price, as a hint to step down;
    -- else when your own auctions of it seldom sell (core/own_sales.lua)
    local orange = tp.color.orange
    local count, low = own_sales.unsold_postings(id)
    local seldom = not count and own_sales.low_text(id)
    if count then
        local coins = money.to_short(low)
        tinsert(facts, {rank = 'unsold', text = own_sales.unsold_text(id, orange), lines = count == 1
            and {orange('Did not sell last time, at ') .. coins, orange('Did not sell last time')}
            or {orange(format('Last %d did not sell, from ', count)) .. coins, orange(format('Your last %d postings did not sell', count))}})
    elseif seldom then
        local _, sold, ended = own_sales.sell_through(id)
        tinsert(facts, {rank = 'unsold', text = orange('Seldom sells for you: ' .. seldom),
            lines = {orange(format('Seldom sells: you sold %d of %d', sold, ended)), orange('Seldom sells for you')}})
    end
    -- Trade Prince (step 6): when posting is not the best thing to do with it, or about as good as
    -- another way (outlets.lua)
    local better = better_outlet(selected_item)
    if better then
        tinsert(facts, better)
    end
    -- Trade Prince (roadmap 0.6, item 2): the hours it sells best (charts.lua)
    local when = post_time_text(selected_item)
    if when then
        tinsert(facts, {text = when})
    end
    -- gear: a starting bid equal to the buyout is left out when posting (item_post_prices)
    if not selected_item.commodity and get_unit_buyout_price() > 0 then
        local bid = item_post_prices(get_unit_start_price(), get_unit_buyout_price())
        if get_unit_start_price() == 0 then
            tinsert(facts, {text = tp.color.gray('No starting bid, so it posts as buyout only')})
        elseif not bid and get_unit_start_price() <= get_unit_buyout_price() then
            tinsert(facts, {text = tp.color.gray('Bid equals buyout, so it posts as buyout only')})
        end
    end
    return facts
end

-- The note's line, and its mouse over: every fact by rank, those of one rank in the order found, then
-- those only said there, one a line. The line is the first fact's, when it has a rank.
function M.note_parts()
    local facts = note_facts()
    for i, fact in ipairs(facts) do
        fact.order = (NOTE_ORDER[fact.rank] or #NOTE_RANKS + 1) * 100 + i
    end
    sort(facts, function(a, b) return a.order < b.order end)
    local first = facts[1] and facts[1].rank and facts[1]
    local texts = {}
    for _, fact in ipairs(facts) do
        tinsert(texts, fact.text)
    end
    return note_line(first), table.concat(texts, '\n')
end

-- the Post button fades when it cannot be used, since its amber color would otherwise look ready
local post_enabled
local function set_post_enabled(enabled)
    if enabled == post_enabled then return end
    post_enabled = enabled
    if enabled then
        post_button:Enable()
        post_button:SetAlpha(1)
    else
        post_button:Disable()
        post_button:SetAlpha(.45)
    end
end

-- why the Post button is faded, shown next to it (nil when it is not)
function M.disabled_reason()
    if not selected_item then
        return
    elseif posting then
        return 'Posting...'
    -- Trade Prince: a moment after the tab opened by itself on a purchase (open_waiting_purchase)
    elseif opened_at and GetTime() - opened_at < OPENED_GUARD then
        return 'Opened on your Deals purchase.'
    -- until the listings are in, the price shown is the one from the
    -- last visit, which may be days old; a quick click on Post (after the next item is picked by
    -- itself) posted at it. A price the player typed can be posted at once.
    elseif auto_price_key == selected_item.key and not listings_ready[selected_item.key] then
        if listings_stopped[selected_item.key] then
            return 'Reading stopped. Press Refresh, or type a price.'
        end
        return 'Reading the listings...'
    -- gear only: trade goods have no starting bid (its box is hidden), but one was kept from the
    -- automatic price, so typing a buyout below it faded Post with this message (: Rough
    -- Stone listed at 7c, 5c typed; 6c worked only through Undercut, which set both)
    elseif not selected_item.commodity and get_unit_buyout_price() > 0 and get_unit_start_price() > get_unit_buyout_price() then
        return 'The starting bid is above the buyout.'
    elseif (selected_item.commodity and get_unit_buyout_price() == 0)
            or (not selected_item.commodity and get_unit_start_price() == 0 and get_unit_buyout_price() == 0) then
        -- say when nothing of it is for sale (gear of an ending nobody sells): "Type a price"
        -- alone read as broken
        if listings_ready[selected_item.key] and not next(buyout_records[selected_item.key] or empty) then
            return 'None for sale. Type a price to post.'
        end
        return 'Type a price to post.'
    elseif stack_count_input:GetNumber() == 0 then
        return 'Choose how many to post.'
    elseif deposit_amount() > GetMoney() then
        return 'Not enough money for the deposit.'
    end
end

-- What the post set up in the item's panel comes to, the one source for the panel's receipt and for the
-- line beside Post (receipt_line): how many, the price of one (the buyout; with none, gear's starting
-- bid: bid_only), the total, and what you get after the auction house cut, as the panel's You get counts
-- it (the deposit is not taken from it: it comes back when the item sells, "Deposit, back if it sells").
-- no_price: no price typed or picked yet. Several values, no table: it is asked five times a second.
function M.post_figures()
    local quantity = post_quantity()
    local buyout, start_price = get_unit_buyout_price(), get_unit_start_price()
    -- trade goods have no bids, so when no valid buyout price is entered do not fall back
    -- to the hidden starting-bid box
    local no_price = (selected_item.commodity and buyout <= 0) or (buyout <= 0 and start_price <= 0)
    local unit_price = no_price and 0 or (buyout > 0 and buyout or start_price)
    local total = unit_price * quantity
    return quantity, unit_price, total, outcomes.after_cut(total), no_price, not no_price and buyout <= 0
end

-- The words under Post (frame.lua, post_message): what happened to the last post, for
-- a while; else why Post is faded; else, with no item chosen, what to do first; else, Post ready, what a
-- click on it puts up and what you get (receipt_line; nothing was said there until 2026-11-26). A post
-- that went through is said until Post is ready again (the next item's listings are in): then the next
-- click's receipt matters more, and the bag list and Your auctions up show the post. One that did not
-- go through, or went part of the way, is said for its while whatever Post does. The state is white
-- (gold until 2026-11-26, when every tab's action row said its state in white).
NO_ITEM_TEXT = 'Pick an item on the left to post it.'
-- Trade Prince (2026-11-26, the polish pass): with nothing in the bag list there is nothing to pick, and
-- the line said to pick one; it says why instead, as the list does (frame.lua, update_bag_summary)
NO_ITEM_EMPTY = 'Nothing to post: your bags hold nothing the auction house takes.'
NO_ITEM_HIDDEN = 'All you can post is hidden: tick Show hidden to list it.'
-- how many items the bag list shows (nil before it was first filled: update_bag_summary)
listed_items = nil
function M.no_item_text()
    if listed_items == 0 then
        return (hidden_items or 0) > 0 and NO_ITEM_HIDDEN or NO_ITEM_EMPTY
    end
    return NO_ITEM_TEXT
end
local shown_message
function update_post_message(reason)
    local text
    if message and GetTime() < message_until and (reason or not selected_item or not message_done) then
        text = message_color(message)
    elseif reason then
        text = tp.color.text.enabled(reason)
    elseif not selected_item then
        text = tp.color.text.enabled(no_item_text())
    else
        -- (ready: Post's own words say what it puts up, the receipt over it what you get; 0.10, the line beside Post on
        -- the action row said the receipt again until then)
        text = ''
    end
    if text ~= shown_message then
        shown_message = text
        post_message:SetText(text)
    end
    update_state()
end

-- The action row's state after Refresh (0.10, item 11: row 1 is what the tab does): what was read of the item chosen,
-- or what to do. Written only when it changed.
local shown_state
function M.state_text()
    if not selected_item then
        return no_item_text()
    elseif listings_stopped[selected_item.key] then
        return 'Reading stopped. Press Refresh, or type a price.'
    elseif not listings_ready[selected_item.key] then
        return 'Reading what is listed of ' .. (selected_item.name or 'it') .. '...'
    end
    return (selected_item.name or 'It') .. ': what is listed, read ' .. (listings_read_at and listings_read_at[selected_item.key] and item_facts.ago(listings_read_at[selected_item.key]) or 'just now')
end
function update_state()
    local text = state_text()
    if text ~= shown_state then
        shown_state = text
        state_label:SetText(text)
    end
end

function validate_parameters()
    local reason = disabled_reason()
    update_post_message(reason)
    set_post_enabled(selected_item and not reason and true or false)
end

-- how many units the current settings post (one auction per item for gear)
function M.post_quantity()
    if not selected_item then
        return 0
    elseif selected_item.commodity then
        return stack_size_input:GetNumber() * stack_count_input:GetNumber()
    end
    return stack_count_input:GetNumber()
end

function update_item_configuration()
    local summary = {posting_summary, total_summary, cut_label, cut_summary, receipt_rule, net_label, net_summary, net_detail, deposit_label, deposit, deposit_hover, price_note, price_note_hover}
	if not selected_item then
        refresh_button:Disable()

        item.texture:SetTexture(nil)
        item.count:SetText()
        item.name:SetTextColor(tp.color.label.enabled())
        item.name:SetText('No item selected')
        -- (2026-11-26, the final critique's issue 12: "Pick an item on the left" three times on the page;
        -- the line beside Post says it, the price list and the chart say what will be in them)
        item_detail:SetText('Or drag one here from your bags')

        unit_start_price_input:Hide()
        unit_buyout_price_input:Hide()
        stack_size_input:Hide()
        stack_count_input:Hide()
        duration_dropdown:Hide()
        hide_checkbox:Hide()
        for _, region in ipairs(summary) do region:Hide() end
        set_vendor_warning(false)
        post_button:SetText('Post')
    else
		-- Forever: commodities have no bids, only a buyout price per unit; gear is posted one per auction
		if selected_item.commodity then
			unit_start_price_input:Hide()
		else
			unit_start_price_input:Show()
		end
		stack_size_input:Hide()
        layout_parameters(selected_item.commodity)
        unit_buyout_price_input:Show()
        stack_count_input:Show()
        duration_dropdown:Show()
        hide_checkbox:Show()
        for _, region in ipairs(summary) do region:Show() end

        item.texture:SetTexture(selected_item.texture)
        item.name:SetText(selected_item.name)
		do
	        local color = ITEM_QUALITY_COLORS[selected_item.quality]
	        item.name:SetTextColor(color.r, color.g, color.b)
        end
		if selected_item.count > 1 then
            item.count:SetText(selected_item.count)
		else
            item.count:SetText()
        end
        item_detail:SetText(selected_item.count .. ' in your bags')

        -- the receipt: from post_figures; no price, no
        -- "Starting bids" and no vendor warning
        local quantity, unit_price, total, net, no_price, bid_only = post_figures()
        local items = tp.count_text(quantity, 'item')
        -- (one word for the cut on every tab: "Its cut, 5%", as the sheet's sum says it; "AH cut (5%)" until 0.10)
        cut_label:SetText('Its cut, ' .. outcomes.cut_text())
        if no_price then
            posting_summary:SetText('Total, ' .. items)
            total_summary:SetText(MISSING)
            cut_summary:SetText(MISSING)
        else
            posting_summary:SetText((bid_only and 'Starting bids, ' or 'Total, ') .. items)
            total_summary:SetText(money.to_string(total, true))
            cut_summary:SetText(tp.color.negative('-') .. money.to_string(total - net, true, nil, tp.color.negative))
        end
        do
            -- money going out in red (bright red when it is more than the player has), coming in green
            local amount = deposit_amount()
            local out = amount > GetMoney() and tp.color.red or tp.color.negative
            -- no deposit (cheap trade goods): a plain 0c, not "-0c"
            deposit:SetText(amount > 0 and (out('-') .. money.to_string(amount, true, nil, out)) or money.to_string(0, true))
        end
        do
            local vendor = (selected_item.unit_vendor_price or 0) * quantity
            if no_price then
                net_summary:SetText(MISSING)
                net_detail:SetText(vendor > 0 and ('vendor pays ' .. money.to_string(vendor, true)) or '')
                set_vendor_warning(false)
            else
                -- what the sale brings in; red, with the warning box, when a vendor would pay more. A vendor paying
                -- more by less than a tenth of it (outlets.lua, about_the_same) is about the same, said so in the gray
                -- line: the price box moves in steps of that size (one copper under a listing, a price rounded to silver) and the
                -- price itself more from one day to the next, and the bag's pill and the note under the price call
                -- such a gap a tie. The red box said "Vendor pays more" over a copper until 0.10.0 (the roadmap's 0.7,
                -- item 8).
                local near_vendor = vendor > 0 and net < vendor and about_the_same(vendor, net)
                local below_vendor = vendor > 0 and net < vendor and not near_vendor
                local color = below_vendor and tp.color.red or tp.color.positive
                net_summary:SetText(money.to_string(net, true, nil, color))
                local parts = {}
                if quantity > 1 then
                    tinsert(parts, money.to_string(outcomes.after_cut(unit_price), true) .. ' each')
                end
                if below_vendor then
                    vendor_warning.amount:SetText(money.to_string(vendor, true))
                elseif near_vendor then
                    tinsert(parts, 'a vendor pays about the same, ' .. money.to_string(vendor, true))
                elseif vendor > 0 then
                    tinsert(parts, 'vendor pays ' .. money.to_string(vendor, true))
                end
                net_detail:SetText(table.concat(parts, ', '))
                -- shown or hidden only when it changes, the deposit under it while it shows (frame.lua)
                set_vendor_warning(below_vendor)
            end
        end
        -- what a click puts up, on Post itself: "Post 40 at 4s 98c" (each), or "Post 3 items" while no price is known
        post_button:SetText(no_price and ('Post ' .. items) or ('Post ' .. quantity .. ' at ' .. money.to_string(unit_price, true)))
        layout_parameters(selected_item.commodity)

        refresh_button:Enable()
	end
end

function deposit_amount()
    local duration = duration_dropdown:GetIndex()
    local stack_size, stack_count = stack_size_input:GetNumber(), stack_count_input:GetNumber()
    local amount = 0
    if selected_item.commodity then
        amount = C_AuctionHouse.CalculateCommodityDeposit(selected_item.item_id, duration, stack_size * stack_count) or 0
    else
        local location = selected_item.item_location
        if location and location:IsValid() and C_Item.DoesItemExist(location) then
            amount = C_AuctionHouse.CalculateItemDeposit(location, duration, stack_count) or 0
        end
    end
    -- Trade Prince: the game's deposit is learned, for the profits that count it (core/deposits.lua)
    deposits.remember(selected_item.key, amount, stack_size * stack_count)
    return amount
end

-- The price a selection posts at: a listing the player picked, one copper under it; a price
-- worked out (rules.lua, picked_price), the usual price, the cheapest other ending or one typed, as it is. Until 0.11.3 a
-- listing was matched, or a step under in Undercut mode.
function M.selection_price(selection)
    if selection.auto or selection.historical_value or selection.other_ending or selection.own then
        return selection.unit_price
    end
    return max(1, selection.unit_price - 1)
end

function quantity_update(maximize_count)
    if selected_item then
        -- Forever: a trade good is posted as one listing of any quantity, so there are no stacks:
        -- stack size stays 1 and the count is the quantity, up to everything in the bags
        local location = selected_item.item_location
        local max_stack_count = selected_item.count
        if location and location:IsValid() and C_Item.DoesItemExist(location) then
            max_stack_count = min(max_stack_count, max(1, C_AuctionHouse.GetAvailablePostCount(location)))
        end
        stack_count_input.max_value = max_stack_count
        if maximize_count or stack_count_input:GetNumber() > max_stack_count then
            stack_count_input:SetNumber(max_stack_count)
        end
    end
    refresh = true
end

function update_item(item)
    local settings = read_settings(item.key)

    item.unit_vendor_price = select(11, GetItemInfo(item.item_id)) or 0

    scan.abort()

    selected_item = item -- must be before the dropdown and slider setup

    duration_dropdown:SetIndex(settings.duration)

    hide_checkbox:SetChecked(settings.hidden)

    stack_size_input.max_value = 1
    stack_size_input:SetNumber(1)
    quantity_update(true)

    unit_start_price_input:SetText(money.to_string(settings.start_price, true, nil, nil, true))
    unit_buyout_price_input:SetText(money.to_string(settings.buyout_price, true, nil, nil, true))
    write_settings(settings, item.key)

    -- start from the lowest listing once the listings are in (auto_pick_price)
    auto_price_key = item.key
    -- every pick reads the item's listings fresh, as Refresh does. Listings
    -- kept from a full scan or an earlier pick could be an hour old and grouped by listing, so the
    -- price was matched to auctions that had sold or missed newer ones (Scroll of Stamina:
    -- 27 at 13s from the full scan, 42 after Refresh). Since 0.11.1 but one: listings of its own read whole within
    -- LISTINGS_FRESH seconds (by the reading ahead, or a pick before) are drawn at once, and the next item is read ahead.
    if listings_fresh(item.key) then
        set_bid_selection()
        set_buyout_selection()
        auto_selection, auto_bait = nil, nil
        -- Fresh listings are already available: apply the automatic price now,
        -- instead of leaving the saved/manual price in the fields.
        M.auto_pick_price()
        read_ahead_soon()
    else
        refresh_entries()
    end
    update_post_done()

    refresh = true
end

function update_inventory_records(reset, add_new)
    local auctionable_map = {}
    for slot in info.inventory() do
	    local item_info = info.container_item(unpack(slot))
        if item_info and item_info.auctionable then
            -- one row per price key, so a staff of the Wolf and one of the Bandit are two items
            if not auctionable_map[item_info.price_key] then
                auctionable_map[item_info.price_key] = {
                    item_id = item_info.item_id,
                    suffix_id = item_info.suffix_id,
                    key = item_info.price_key,
                    link = item_info.link,
                    -- the full name, ending included: two Merc Swords with different endings are two
                    -- rows and must not look alike
                    name = strmatch(item_info.link or '', '|h%[(.-)%]|h') or item_info.name,
                    texture = item_info.texture,
                    quality = item_info.quality,
                    count = item_info.count,
                    max_stack = item_info.max_stack,
                    item_location = item_info.item_location,
                    commodity = C_AuctionHouse.GetItemCommodityStatus(item_info.item_location) == Enum.ItemCommodityStatus.Commodity,
                }
            else
                local auctionable = auctionable_map[item_info.price_key]
                auctionable.count = auctionable.count + item_info.count
            end
        end
    end

    if reset then
        inventory_records = tp.values(auctionable_map)
    else
        local seen = {}
        for i = #inventory_records, 1, -1 do
            local key = inventory_records[i].key
            local new_record = auctionable_map[key]
            if new_record then
                seen[key] = true
                for k in pairs(new_record) do
                    inventory_records[i][k] = new_record[k]
                end
            else
                tremove(inventory_records, i)
            end
        end
        if add_new then
            for key, new_record in pairs(auctionable_map) do
                if not seen[key] then
                    tinsert(inventory_records, new_record)
                end
            end
        end
    end
end

-- a price the player typed or picked while the listings
-- were still on their way is theirs; the automatic price only fills in for a player who has not
-- chosen one. Typing 5c a moment after picking Rough Stone got 7c back when the listings arrived.
function M.keep_player_price()
    auto_price_key = nil
end

-- Once an item's listings are in, the price it starts from (rules.lua, picked_price: the one price to post at, one copper
-- under the cheapest other listing or what buyers paid of late, else the usual
-- price, then the floor and the ceiling),
-- so the player can post right away; picking a row or typing a price afterwards still wins. Where none of those gives a
-- price, the cheapest listing of the item's other endings, said as a suggestion (build 5: "we need to give them a price
-- to post at anyway"). Any item: the one picked, or a Post all row before its turn (post_all.lua). Returns the
-- selection (nil when nothing gives a price), the bait passed over, and the cheapest other listing.
function M.auto_price_of(item, stack_size)
    local key = item.key
    -- Trade Prince: bait passed over (rules.lua, cheapest_listing; history.bait_line)
    local cheapest, bait = sell.cheapest_listing(buyout_records[key], prices.bait_known(key, item.item_id))
    local selection = sell.picked_price(cheapest, stack_size, item)
    if not selection and other_lowest[key] then
        selection = {other_ending = true, stack_size = stack_size, unit_price = other_lowest[key]}
    end
    return selection, bait, cheapest
end

function M.auto_pick_price()
    if not selected_item or auto_price_key ~= selected_item.key or not listings_ready[selected_item.key] then
        return
    end
    local selection, bait = sell.auto_price_of(selected_item, stack_size_input:GetNumber())
    -- If the sell table already has visible competing prices but the grouped
    -- listing reader did not produce a candidate, take the cheapest other row
    -- from the very same data the player sees in "For sale now".
    if not selection then
        local low
        for _, row in ipairs(sell.sheet_listings() or empty) do
            if row.price and row.price > 0 and (row.units or 0) > (row.own or 0) then
                low = not low and row.price or min(low, row.price)
            end
        end
        if low then
            selection = sell.picked_price(low, stack_size_input:GetNumber(), selected_item)
        end
    end
    if selection then
        -- Disarm only after a real price was found. A completed listing read can
        -- briefly precede the final records being available; clearing this first
        -- made the item stay at its saved zero price forever.
        auto_price_key = nil
        set_buyout_selection(selection)
        set_bid_selection()
        auto_selection, auto_bait = selection, bait
        refresh = true
    end
end

-- Reapply the current automatic undercut after the player has edited a price.
-- If the listings are still being read, auto_pick_price will apply it as soon
-- as that read completes; otherwise it is applied immediately.
function M.apply_undercut()
    if not selected_item then
        return
    end
    auto_price_key = selected_item.key
    if listings_ready[selected_item.key] then
        M.auto_pick_price()
    else
        -- Keep the request armed; refresh_entries reads the listings and auto_pick_price applies it when they arrive.
        refresh_entries()
    end
    refresh = true
end

-- Trade Prince 0.11.1: an item's listings kept, and the next items' read ahead. The owner, 2026-12-05: "The current selling
-- experience is a bit jarring because each items needs to load data for a second or two instead of all being loaded in
-- in bulk when first accessing the sell panel (or maybe you can think of an even better way?)". Until then every pick
-- read its item again and forgot every other's. Now an item's own listings, read whole, stand for LISTINGS_FRESH
-- seconds: a pick within them is drawn at once (the state line says how old they are; Refresh reads again). And while
-- the tab is open and nothing else reads, the reading ahead reads the next items in turn, Post all's rows first, then
-- the bag list from the item picked on (read_ahead), at the lowest priority, so any read of the player's, a Deals
-- round or a Full scan stops it at once (scan.start). Kept short: a pick still never rests on an hour-old Full scan
-- (update_item: Scroll of Stamina, 27 at 13s from the Full scan, 42 after Refresh).
LISTINGS_FRESH = 120
-- (a moment between two reads ahead, so a click between them is the player's; the house's throttle paces them too)
READ_AHEAD_GAP = .25
other_lowest = {} -- by price key: the cheapest listing of a gear item's other endings, from its last read
local tried_at = {} -- by price key: when the reading ahead last read it and did not get it whole (not tried again soon)

-- whether an item's own listings were read whole within LISTINGS_FRESH seconds
function M.listings_fresh(key)
    local at = listings_ready[key] and listings_read_at[key]
    return at and time() - at < LISTINGS_FRESH or false
end

-- One item's listings read: the Sell tab's pick (refresh_entries) or ahead of it (background: the lowest priority, the
-- status bar and the sheet untouched unless it is the item picked)
function read_listings(item, background)
    local item_key = item.key
    -- kept for the read below: leaving the Post tab clears selected_item while a gear item's
    -- listings are still on their way, and the read then raised an error at each answer (found
    -- by the random player of tests/fuzz_test.lua, 0.8.2.1)
    local item_id = item.item_id
    local function shown()
        return selected_item ~= nil and selected_item.key == item_key
    end
    -- the item is in the bags, so the game gives its item key and
    -- its listings are read with one request, as Blizzard's Sell tab does
    -- (Blizzard_AuctionHouseItemSellFrame.lua, GetItemKeyFromItem). Not for gear: its key holds
    -- the random suffix and finds nothing; Blizzard asks for gear
    -- by item ID in another way (SendSellSearchQuery). Gear keeps the name search, which reads
    -- every version of the item, as before. (The bag list's own location first: finding it again reads every slot.)
    local location = item.item_location
    if not (location and location:IsValid() and C_Item.DoesItemExist(location)) then
        location = find_item_location(item_key)
    end
    local key = location and C_AuctionHouse.GetItemKeyFromItem and C_AuctionHouse.GetItemKeyFromItem(location)
    local key_info = type(key) == 'table' and C_AuctionHouse.GetItemKeyInfo(key)
    local by_key = type(key_info) == 'table' and not key_info.isEquipment
    local query = by_key and { item_keys = {key} } or scan_util.item_query(item_id)
    if not query and item.name and item.name ~= '' then
        -- if info.item(id) is not cached yet, search by the bag item's known name instead
        -- of starting an empty {nil} scan that falsely claims "None for sale".
        query = { blizzard_query = { name = strlower(item.name), exact = (item.suffix_id or 0) == 0 } }
    end
    if not query then
        info.request_item(item_id)
        if not background then
            listings_stopped[item_key] = true
            tp.status_bar:update_status(1, 1)
            refresh = true
            update_post_done()
        end
        return
    end
    -- only this item's listings are read again; every other's stays as read
    bid_records[item_key], buyout_records[item_key] = nil, nil
    listings_ready[item_key], listings_stopped[item_key], listings_read_at[item_key] = nil, nil, nil
    other_lowest[item_key] = nil
    local function other_ending(unit)
        if unit > 0 and (not other_lowest[item_key] or unit < other_lowest[item_key]) then
            other_lowest[item_key] = unit
        end
    end

    scan.start{
        type = 'list',
        sort_type = 'unitprice',
        ignore_owner = true,
        priority = background and scan.PRIORITY_BACKGROUND or nil,
        quiet = background or nil,
        label = not background and "the Sell tab's read" or nil,
        queries = {query},
        on_scan_start = function()
            if not background then
                tp.status_bar:update_status(0, 0)
            end
        end,
        on_page_loaded = function(page, total_pages)
            if shown() then
                tp.status_bar:update_status(page / total_pages, 0)
            end
        end,
        on_page_scanned = function()
            bid_records[item_key] = bid_records[item_key] or {}
            buyout_records[item_key] = buyout_records[item_key] or {}
            -- gear is read by name, version by version, and one name can sit under several
            -- versions, so its listings are complete only when the search ends: taken after the
            -- first version, the price came from the usual one (build 4) or missed the rest of
            -- the name's listings. One item key (a
            -- trade good, gear without an ending in the bags) is one page, as before.
            if by_key and next(buyout_records[item_key]) then
                listings_ready[item_key] = true
                if shown() then
                    refresh = true
                end
            end
        end,
        -- only the versions of this item's own name are read; another ending is skipped and its
        -- lowest price, from the item list, kept for the suggestion (build 7: "loading the
        -- post took quite a long time"). A version whose name has not loaded yet is read.
        skip_key = not by_key and function(result)
            local key_of_result = info.item_key_price_key(result.itemKey)
            if not key_of_result or key_of_result == item_key or result.itemKey.itemID ~= item_id then
                return false
            end
            -- a version with only your own listing is not suggested back to you
            local only_yours = result.containsOwnerItem and (result.totalQuantity or 0) <= 1
            other_ending(not only_yours and result.minPrice or 0)
            return true
        end or nil,
        on_auction = function(auction_record)
            -- gear is compared with listings of its own name only
            if (auction_record.price_key or auction_record.item_key) == item_key then
                record_auction(auction_record)
            -- the cheapest other ending, to suggest a price when nobody sells this one (
            -- build 5: "we need to give them a price to post at anyway")
            elseif auction_record.item_id == item_id and not auction_record.own and (auction_record.unit_buyout_price or 0) > 0 then
                other_ending(ceil(auction_record.unit_buyout_price))
            end
        end,
        -- stopped before the end (a Full scan, another search, a pick): a single-key item was taken in
        -- on_page_scanned before its stop, but gear may be missing versions, so its listings are
        -- not ready and no price is picked from them. Refresh reads
        -- them again; a typed price can still be posted. A read ahead stopped is read again later.
        on_abort = function()
            if background then
                tried_at[item_key] = nil
                queue_stale = post_all_active() or nil
            else
                tp.status_bar:update_status(1, 1)
                if not listings_ready[item_key] then
                    listings_stopped[item_key] = true
                end
            end
            if shown() then
                refresh = true
                update_post_done()
            end
        end,
        on_complete = function(result)
            if not background then
                tp.status_bar:update_status(1, 1)
            end
            bid_records[item_key] = bid_records[item_key] or {}
            buyout_records[item_key] = buyout_records[item_key] or {}
            -- a read that missed part of the listings (the item
            -- list did not fully arrive, or an item could not be read) is like a stopped one: no
            -- price is picked from it and nothing says "None for sale". Refresh reads again.
            if scan.saw_everything(result) or listings_ready[item_key] then
                listings_ready[item_key] = true
                listings_read_at[item_key] = time()
                -- (what posting pays, the Ways and the tooltip, by the cheapest this read found: core/post_price.lua)
                post_price.note_read(item_key, (cheapest_listing(sell_listings(item_key), prices.bait_known(item_key, item_id))), outcomes.open_house())
                forget_line(item_key)
            elseif not background then
                listings_stopped[item_key] = true
            end
            if shown() then
                -- Apply the price as soon as the complete listing read is accepted.
                -- Do not rely only on the periodic frame update: that could leave a
                -- previous saved price (or zero) in the Sell fields.
                M.auto_pick_price()
                refresh = true
                update_post_done()
            end
            -- (0.11.1) a row of Post all read ahead: its window drawn again once, its prices no longer in gray
            if background and post_all_active() then
                queue_stale = true
            end
            read_ahead_soon()
        end,
    }
end

function refresh_entries()
    if selected_item then
        set_bid_selection()
        set_buyout_selection()
        auto_selection, auto_bait = nil, nil
        auto_price_key = selected_item.key
        read_listings(selected_item)
    end
end

-- The order the reading ahead goes in: Post all's waiting rows from the turn on, while its window is open
-- (post_all.lua, ahead_rows); then the bag list as shown, from the item after the one picked
local function ahead_order()
    local out = post_all_active() and ahead_rows() or {}
    local list = visible_inventory()
    local from = 1
    for i, record in ipairs(list) do
        if selected_item and record.key == selected_item.key then
            from = i + 1
        end
    end
    for i = 0, #list - 1 do
        tinsert(out, list[(from - 1 + i) % #list + 1])
    end
    return out
end

-- The next item to read ahead: not the one picked (its own read), nor one read a moment ago, nor one whose last read
-- ahead came back in part (tried again after LISTINGS_FRESH)
function M.next_to_read()
    local picked = selected_item and selected_item.key
    for _, record in ipairs(ahead_order()) do
        local key = record.key
        if key ~= picked and record.count > 0 and not listings_fresh(key) and not (tried_at[key] and time() - tried_at[key] < LISTINGS_FRESH) then
            return record
        end
    end
end

-- One step of the reading ahead: only while the tab is shown, nothing else reads and nothing is being posted; its read's
-- end asks for the next (read_ahead_soon)
function M.read_ahead()
    if not (frame and frame:IsShown()) or not tp.house_open() or scan.is_scanning() or posting then
        return
    end
    local record = next_to_read()
    if record then
        tried_at[record.key] = time()
        read_listings(record, true)
    end
end
-- (a moment later, by the game's timer, once however often it is asked; without the timer, as in the tests, never:
-- a test reads ahead with read_ahead)
local ahead_due
function M.read_ahead_soon()
    if ahead_due or not (C_Timer and C_Timer.After) then
        return
    end
    ahead_due = true
    C_Timer.After(READ_AHEAD_GAP, function()
        ahead_due = nil
        read_ahead()
    end)
end

-- (0.11) the bag list's records and an item's listings as read, for Post all (post_all.lua)
function M.sell_inventory()
    return inventory_records
end
function M.sell_listings(key)
    return buyout_records[key]
end

-- forget every item's listings
function M.clear_auctions()
    bid_records, buyout_records = {}, {}
    tp.wipe(listings_ready)
    tp.wipe(listings_stopped)
    tp.wipe(listings_read_at)
    tp.wipe(other_lowest)
    tp.wipe(tried_at)
    update_post_done()
end

-- /prince memory detail: items whose listings the Post tab keeps
function M.memory_counts()
    local n = 0
    for _ in pairs(bid_records) do n = n + 1 end
    return n
end

function M.record_auction(auction)
    -- listings are kept under the price key, which the Post tab reads them by: gear under the
    -- item key was never found
    local key = auction.price_key or auction.item_key
    bid_records[key] = bid_records[key] or {}
    -- one row per price, yours apart,
    -- with the longest time left, for gear as for trade goods: seller and time left do not change
    -- what to post at. Four sellers at 11s were four rows.
    local function longest(entry)
        if auction.duration and (not entry.duration or auction.duration > entry.duration) then
            entry.duration = auction.duration
        end
    end
    if not auction.commodity then
	    local entry
	    for _, record in pairs(bid_records[key]) do
	        if auction.unit_blizzard_bid == record.unit_price and info.is_player(auction.owner) == record.own then
	            entry = record
	        end
	    end
	    if not entry then
	        entry =  { stack_size = auction.count, unit_price = auction.unit_blizzard_bid, duration = auction.duration, own = info.is_player(auction.owner), count = 0 }
	        tinsert(bid_records[key], entry)
	    end
	    entry.count = entry.count + (auction.auction_count or 1)
	    longest(entry)
    end
    buyout_records[key] = buyout_records[key] or {}
    if auction.unit_buyout_price == 0 then return end
    -- a commodity is bought by quantity, cheapest first, so its
    -- listings at one price are one row (yours apart), counted in units, with the longest time
    -- left. The search can answer with several rows at one price (a tester's Light Feather: 26 and
    -- 480 at 8c); gear keeps one row per kind of auction.
    if auction.commodity then
	    local own, entry = info.is_player(auction.owner)
	    for _, record in pairs(buyout_records[key]) do
		    if auction.unit_buyout_price == record.unit_price and own == record.own then
			    entry = record
		    end
	    end
	    if not entry then
		    entry = { stack_size = 1, unit_price = auction.unit_buyout_price, duration = auction.duration, own = own, count = 0 }
		    tinsert(buyout_records[key], entry)
	    end
	    entry.count = entry.count + auction.count * (auction.auction_count or 1)
	    if auction.duration and (not entry.duration or auction.duration > entry.duration) then
		    entry.duration = auction.duration
	    end
	    return
    end
    do
	    local entry
	    for _, record in pairs(buyout_records[key]) do
		    if auction.unit_buyout_price == record.unit_price and info.is_player(auction.owner) == record.own then
			    entry = record
		    end
	    end
	    if not entry then
		    entry = { stack_size = auction.count, unit_price = auction.unit_buyout_price, duration = auction.duration, own = info.is_player(auction.owner), count = 0 }
		    tinsert(buyout_records[key], entry)
	    end
	    entry.count = entry.count + (auction.auction_count or 1)
	    longest(entry)
    end
end

-- the Post button is checked (price boxes read, deposit asked from the game) five times
-- a second and after every change, not every frame as before
function on_update()
    auto_pick_price()
    local changed = refresh
    if refresh then
        refresh = false
        price_update()
        update_item_configuration()
        update_inventory_listing()
        update_auction_listings()
    end
    if changed or GetTime() >= (next_validate or 0) then
        next_validate = GetTime() + .2
        validate_parameters()
        -- (0.11) Post all's window: whole when something changed (a row read ahead too: queue_stale), else its button alone
        if changed or queue_stale then
            queue_stale = nil
            draw_queue()
        else
            draw_queue_button()
        end
    end
end

function duration_selection_change()
    if selected_item then
        local settings = read_settings()
        settings.duration = duration_dropdown:GetIndex()
        write_settings(settings)
        refresh = true
    end
end
