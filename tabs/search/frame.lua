select(2, ...) 'tp.tabs.search'

local tp = require 'tp'
local completion = require 'tp.util.completion'
local filter_util = require 'tp.util.filter'
local gui = require 'tp.gui'
local listing = require 'tp.gui.listing'
local auction_listing = require 'tp.gui.auction_listing'
local buy_bar = require 'tp.gui.buy_bar'
local sheet = require 'tp.gui.sheet' -- Trade Prince 0.10: the sheet beside the results

FILTER_SPACING = 27
-- the results' page choice: as wide as its mark and its words with the most results ("Search Results  12,345")
SUBTAB_WIDTH = 156
-- the Filter Builder's lists (Category, Type, Slot, Rarity) and their menus
LIST_WIDTH = 296
-- the widths of row 1's controls: Back and Forward, Search (and Pause), Resume (and "Resume live"), and
-- the tuners (by the longest words each shows: "Updating" on Live)
NAV_WIDTH, SEARCH_WIDTH, RESUME_WIDTH, RESUME_LIVE_WIDTH = 30, 80, 80, 100
FULL_WIDTH, LIVE_WIDTH, SAVED_WIDTH = 118, 94, 138

frame = CreateFrame('Frame', nil, tp.frame)
frame:SetAllPoints(tp.frame.body)
frame:SetScript('OnUpdate', on_update)
frame:Hide()

frame.filter = gui.panel(frame)
frame.filter:SetAllPoints(tp.frame.content)

-- Trade Prince 0.6.2 (the owner, 2026-11-25: "you can use some of the screen space to show this in a better
-- way by making the table take up a bit less space"): the results under four figures about them
-- (results.lua, update_results_summary). The figures belong to the results page: the saved searches
-- and the Filter Builder are not about a search's results, and the builder's boxes need the height at
-- the smallest window. They are the panel's children so they show and hide with it, drawn above it
-- (not a panel inside a panel). Expanded or compact by their toggle at their right end (gui.figures_toggle,
-- below, 2026-12-02), the results under them: the top of the results is the toggle's.
frame.results = gui.panel(frame)
frame.results:SetPoint('BOTTOMRIGHT', tp.frame.content, 'BOTTOMRIGHT', 0, 0)

-- (by the words each must hold at the smallest window: Found the widest, a search of one item says at how
-- many prices it is listed and how many are for sale at the large size, and its line what went wrong or
-- when it was read; the other three alike.) No icons since 2026-11-26 (the owner: the minimal look). Since 0.10
-- (item 12; "Deals in it: 3" marked no row) Under usual and Deals in it filter the table: a click lists only theirs,
-- again all of them (results.lua, figure_shown; gui.figures, spec.filter).
figures = gui.figures(frame.results, {
    {title = 'Found', key = 'found', weight = 1.5,
        tip = 'Items found and how many are for sale (one item: at how many prices; with the Upgrades bar, how many it lists). Under it: when the search read them, or what is going on.'},
    {title = 'Under usual', key = 'under', filter = 'under',
        tip = 'How many for sale cost less than their usual price, and the cheapest as a % of usual. A fast search counts one of each item; Every auction counts all. Yours and bid-only ones are left out.'},
    {title = 'Deals in it', key = 'deals', filter = 'deals',
        tip = 'How many of these items the Deals tab would list, Skips left out, by each one\'s cheapest listing. A fast search sees only that listing; a pick reads the rest. Under it: the most one makes.'},
    {title = 'All under usual', key = 'cost', tip = function()
        return 'What buying everything here under its usual price would cost, and its worth at usual. Yours and bid-only ones are left out.' .. worth_line()
    end},
}, {filter = function() return figure_shown ~= 'all' and figure_shown or nil end, set_filter = function(key) set_figure_shown(key or 'all') end})
figures:SetPoint('TOPLEFT', tp.frame.content, 'TOPLEFT', 0, 0)
figures:SetPoint('TOPRIGHT', tp.frame.content, 'TOPRIGHT', 0, 0)

-- the results list, to the page's foot (0.10: the buy bar stood under it; the buy controls are the sheet's now)
frame.results.list = CreateFrame('Frame', nil, frame.results)
frame.results.list:SetPoint('TOPLEFT', 0, 0)
frame.results.list:SetPoint('BOTTOMRIGHT', 0, 0)
-- while it is empty, what will appear in it (results.lua, results_empty_text)
M.results_empty = gui.empty_label(frame.results.list)

frame.saved = CreateFrame('Frame', nil, frame)
frame.saved:SetAllPoints(tp.frame.content)
frame.saved:SetScript('OnUpdate', function()
    -- only while a favorite is being dragged with Alt held
    if dragged_search and not IsAltKeyDown() then
        dragged_search = nil
    end
end)

-- Forever: the two lists share the width, so they follow the window size
frame.saved.favorite = gui.panel(frame.saved)
frame.saved.favorite:SetPoint('TOPLEFT', 0, 0)
frame.saved.favorite:SetPoint('BOTTOMRIGHT', frame.saved, 'BOTTOM', -1.25, 0)

frame.saved.recent = gui.panel(frame.saved)
frame.saved.recent:SetPoint('TOPLEFT', frame.saved, 'TOP', 1.25, 0)
frame.saved.recent:SetPoint('BOTTOMRIGHT', 0, 0)

-- Trade Prince (the owner, 2026-11-26: "make sure all tabs follow roughly the same format, i.e. header
-- (static), main action bar, scan / search, etc. filters, key metrics ..., and then the main event"):
-- the page's two rows (gui.page_row), the same on each of the tab's three pages; each control is
-- CONTROL_HEIGHT tall and put on its row by its LEFT or RIGHT point, so all share the row's middle.
-- Row 1, the action row: the search. From the left: Back and Forward (quiet buttons), the search box
-- and its Search, the one red button (Pause in its place while a search runs, Resume after it when
-- there is more to read). At the right edge what tunes the search: Pinned & recent as a dropdown, Live
-- and Every auction as check buttons; a group's gap before them, Find upgrades, where the Upgrades part
-- shows it (0.10, item 14: the title bar's until then; TradePrince_Upgrades, upgrades.lua). The box takes the room between, so the search's state in words
-- is Found's line under the rows (results.lua, found_state). Until 2026-11-26 Search stood at the
-- right edge, after Every auction (the owner's design of 2026-11-23); now it follows its box, as every
-- tab's main action leads its row. (results.lua, update_continuation, places Search and Resume.)
action_row = gui.page_row(frame, 1)
-- Row 2, the filter row: the tab's three pages, from the left: the results, the saved searches and the
-- Filter Builder; on the results, at the right edge, what their page shows: the upgrade scale, Figures and
-- Side panel (at the right end of the filter row, as on every tab). What narrows a search's results (the
-- Upgrades bar, upgrades.lua) is the table's own bar over them: it alone is about as wide as the
-- smallest window (957 of 980).
pages_row = gui.page_row(frame, 2)
-- (no line between the two rows since 2026-11-26, the second critique's issue 3: the title bar ends in a
-- hairline, and a tab's two rows go together under it)
do
    -- (the arrows are drawn at 25, as glyphs: at the rows' font they were specks)
    local btn = gui.button(frame, 25)
    btn:SetPoint('LEFT', action_row, 'LEFT', 0, 0) -- (the body's edge is the window's margin, gui.EDGE)
    gui.set_size(btn, NAV_WIDTH, gui.CONTROL_HEIGHT)
    btn:SetText('<')
    btn:SetScript('OnClick', previous_search)
    gui.hint(btn, 'Back', 'The search before this one, with its results as they were.')
    previous_button = btn
end
do
    local btn = gui.button(frame, 25)
    btn:SetPoint('LEFT', previous_button, 'RIGHT', gui.GAP, 0)
    gui.set_size(btn, NAV_WIDTH, gui.CONTROL_HEIGHT)
    btn:SetText('>')
    btn:SetScript('OnClick', next_search)
    gui.hint(btn, 'Forward', 'The search after this one.')
    next_button = btn
end
do
    -- a search reads each item once with its lowest price (fast), or every auction
    -- (full). One check button since the design: they were two buttons, Fast and Full.
    local full = gui.button(frame, gui.ROW_FONT)
    full:SetHeight(gui.CONTROL_HEIGHT)
    full:SetText('Every auction')
    gui.set_kind(full, 'check')
    full:SetWidth(FULL_WIDTH)
    full:SetPoint('RIGHT', action_row, 'RIGHT', 0, 0)
    full:SetScript('OnClick', function() set_full_search(not tp.account_data.full_search) end)
    gui.hint(full, 'Every auction',
        'Off: each item once, at its lowest price; click it for its auctions. Fast.',
        'On: every auction is read. Slow on big searches.',
        gui.note('One exact item, or a seller, time left or bid, reads every auction anyway.'))
    full_button = full
end
do
    -- Live mode. The check button says what it is doing: "Updating" during a round,
    -- then a countdown to the next one ("Live 4s"), or "Paused".
    local btn = gui.button(frame, gui.ROW_FONT)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetText('Live')
    gui.set_kind(btn, 'check')
    btn:SetWidth(LIVE_WIDTH)
    btn:SetPoint('RIGHT', full_button, 'LEFT', -gui.GAP, 0)
    btn:SetScript('OnClick', function()
        toggle_live()
    end)
    gui.hint(btn, 'Live',
        'Repeats the search every ' .. LIVE_INTERVAL .. ' seconds and shows what is listed now.',
        'A new auction matching one of your alert favorites brings up an alert.',
        'It holds while you are on another tab.')
    mode_button = btn
end
do
    -- the saved searches: the pinned and the recent ones, and the way to the page with all of them
    -- (quick.lua). A dropdown since the design: it was a button with a clock on it. Named for what it
    -- holds, Pinned & recent, since 2026-11-26 (the second critique: it was Saved Searches, as the page of
    -- row 2 is, and one name for a menu and a page read as one thing in two places; "Saved searches" before).
    -- Favorites & recent since 0.10: one word, favorite, for what the pin keeps, the page lists and the Deals
    -- tab's Scope offers.
    local btn = gui.dropdown_button(frame, SAVED_WIDTH)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetText('Favorites & recent')
    btn:SetPoint('RIGHT', mode_button, 'LEFT', -gui.GAP, 0)
    btn:SetScript('OnClick', function() toggle_quick_menu() end)
    btn.tip_anchor = 'ANCHOR_TOP'
    gui.hint(btn, 'Favorites & recent', 'Your favorite searches and the ones you ran last. Click one to run it again; its pin makes it a favorite.',
        gui.note('All of them, to rename, alert or remove: the Saved searches page.'))
    history_button = btn
end
do
    -- Resume, after Search while there is more to read; the tuners a group's gap after them
    local btn = gui.button(frame)
    gui.set_size(btn, RESUME_WIDTH, gui.CONTROL_HEIGHT)
    btn:SetPoint('RIGHT', history_button, 'LEFT', -gui.GROUP_GAP, 0)
    btn:SetText('Resume')
    btn:SetScript('OnClick', function()
        execute(nil, true)
    end)
    gui.hint(btn, 'Resume', 'Goes on reading the search that was paused, from where it stopped.')
    resume_button = btn
end
do
    local btn = gui.button(frame)
    gui.set_size(btn, SEARCH_WIDTH, gui.CONTROL_HEIGHT)
    -- (left of Resume while it shows, else of the tuners: update_continuation)
    btn:SetPoint('RIGHT', history_button, 'LEFT', -gui.GROUP_GAP, 0)
    btn:SetText('Search')
    gui.set_primary(btn)
    btn:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    btn:SetScript('OnClick', function(_, button)
        if button == 'RightButton' then
            set_filter(current_search().filter_string)
        end
        execute()
    end)
    gui.hint(btn, 'Search', 'Searches the auction house for what the box says. Enter in the box does the same.',
        gui.note('Right-click: the search shown now, again.'))
    start_button = btn
end
do
    local btn = gui.button(frame)
    gui.set_size(btn, SEARCH_WIDTH, gui.CONTROL_HEIGHT)
    btn:SetPoint('RIGHT', start_button, 'RIGHT', 0, 0)
    btn:SetText('Pause')
    gui.set_primary(btn) -- it stands where Search does while a search runs
    btn:SetScript('OnClick', function()
        pause()
    end)
    gui.hint(btn, 'Pause', 'Stops reading. What was found stays, and Resume goes on from there.')
    stop_button = btn
end
do
	local editbox = gui.editbox(frame)
    editbox:SetPoint('LEFT', next_button, 'RIGHT', gui.GAP, 0)
    editbox:SetPoint('RIGHT', start_button, 'LEFT', -gui.GAP, 0)
	editbox.formatter = function(str)
		-- an empty bar stays empty: Trade Prince writes an empty search as "<>" (every item), which showed in
		-- the bar after clearing it and clicking elsewhere
		if tp.trim(str or '') == '' then
			return ''
		end
		local queries = filter_util.queries(str)
		-- (a search the language cannot read in the caution color: a thing to fix, not money lost)
		return queries and tp.join(tp.map(tp.copy(queries), function(query) return query.prettified end), ';') or tp.color.orange(str)
	end
	editbox.complete = completion.complete_filter
    editbox.escape = function(self)
        hide_suggestions()
        self:SetText(current_search().filter_string or '')
    end
	editbox:SetHeight(gui.CONTROL_HEIGHT)
	-- Trade Prince: what is typed is kept apart from what the completion writes after it, and the items
	-- it could be are listed under the box (suggest.lua)
	editbox.char = function(self)
        self.typed = self:GetText()
        self:complete()
        self.completed = self:GetText()
        show_suggestions(self.typed)
	end
	editbox.change = function(self, is_user_input)
        -- a letter deleted, or text pasted (a letter typed comes through char, above)
        if is_user_input and self:GetText() ~= self.completed then
            self.typed = self:GetText()
            if self:HasFocus() then
                show_suggestions(self.typed)
            end
        end
	end
	editbox:SetScript('OnTabPressed', function(self)
        self:HighlightText(0, 0) -- TODO more edit features, shift backspace or something
	end)
	-- up and down go through the list under the box
	editbox:SetAltArrowKeyMode(false)
	editbox:SetScript('OnArrowPressed', function(_, key)
        if key == 'DOWN' then
            step_suggestion(1)
        elseif key == 'UP' then
            step_suggestion(-1)
        end
	end)
	editbox.enter = function(self)
        if pick_chosen_suggestion() then
            return
        end
        hide_suggestions()
        execute(self)
	end
    local function search_cursor_item()
        local type, item_id = GetCursorInfo()
        if type == 'item' then
            search_item(item_id)
            ClearCursor()
        end
    end
    editbox:HookScript('OnReceiveDrag', search_cursor_item)
    editbox:HookScript('OnMouseDown', search_cursor_item)
	search_box = editbox
    -- a magnifier at the start of the search bar
    local icon = editbox:CreateTexture(nil, 'OVERLAY')
    icon:SetTexture([[Interface\AddOns\TradePrince\textures\search.tga]])
    icon:SetSize(14, 14)
    icon:SetPoint('LEFT', 7, 0)
    gui.vertex_color(icon, tp.color.label.enabled)
    -- (room at the right end for Clear's ×, below)
    editbox:SetTextInsets(26, gui.CONTROL_HEIGHT, 3, 3)
    editbox.overlay:SetPoint('LEFT', 26, 0)
    editbox.overlay:SetPoint('RIGHT', -gui.CONTROL_HEIGHT, 0)
    search_icon = icon
    --
    editbox:set_placeholder('An item\'s name, or a search such as linen cloth/exact')
end
-- Clear, an × at the search box's right end (since the final critique, 2026-11-26: a Clear button stood in the
-- window's foot, under the results it cleared): it empties the box and the results, to start again (Back still
-- has the search before). Shown while there is something to clear (update_clear), a mark as the window's close
-- cross is (gui.mark_button): gray, white under the mouse.
do
    local cross
    local btn = gui.mark_button(search_box, function(...) if cross then cross:SetColor(...) end end)
    cross = gui.two_lines(btn, 8, 8)
    cross:SetPoint('CENTER', 0, 0)
    cross:draw{{0, 0, 8, 8}, {0, 8, 8, 0}}
    btn:set_lit(false)
    btn:SetPoint('RIGHT', search_box, 'RIGHT', 0, 0)
    btn:SetScript('OnClick', function()
        clear_search()
    end)
    gui.hint(btn, 'Clear', 'Empties the box and the list of results, to search again. Back has the search before.')
    btn:Hide()
    clear_button = btn
end
-- The three pages, a choice of one (2026-11-26, the critique of the window: three quiet buttons read as
-- actions, not as where you are): the shared radio buttons (gui.radio_row), as a few choices in a row
-- are on every tab, the one shown marked (set_subtab lights it, whoever chose the page). As tall as the
-- row; the results' choice keeps room for its count (results.lua, update_results_summary). Their names in
-- sentence case (2026-11-26, the second critique; "Search results", not "Results", which is tab 6).
pages = gui.radio_row(frame, {
    {key = RESULTS, text = 'Search results', width = SUBTAB_WIDTH, tip = 'What the search in the box found.'},
    {key = SAVED, text = 'Saved searches', tip = 'Your favorite searches and the ones you ran last, as lists: run one, rename it, set an alert on it, or remove it.'},
    {key = FILTER, text = 'Filter builder', tip = 'Builds a search from boxes and lists, for when you do not know the words to type.'},
}, function() return shown_page end, function(page) set_subtab(page) end)
pages:SetHeight(gui.CONTROL_HEIGHT)
pages:SetPoint('LEFT', pages_row, 'LEFT', 0, 0)
search_results_button, saved_searches_button, new_filter_button = pages.buttons[RESULTS], pages.buttons[SAVED], pages.buttons[FILTER]
do
    -- a recipe search's cost, in the free space of the bottom bar under its results
    -- (it crowded the line next to the sub tabs and was cut off there)
    local label = gui.label(frame.results, gui.font_size.medium)
    label:SetPoint('LEFT', tp.status_bar, 'RIGHT', gui.GAP, 0)
    label:SetPoint('RIGHT', tp.credit_label, 'LEFT', -16, 0)
    label:SetJustifyH('LEFT')
    recipe_label = label
end

-- Trade Prince: the sheet (gui/sheet.lua) beside the results, for the row picked (a pick opens it since 0.10; a Side
-- panel box ended row 2 until then).
do
    -- the figures' toggle, at their right (gui.figures_toggle)
    M.figures_toggle = gui.figures_toggle(figures, {{frame.results, 'TOPLEFT'}}, 'Search', frame)
    -- (left of that, the Upgrades part's choice of scale for the upgrade columns, made by it as it loads:
    -- TradePrince_Upgrades, tabs/search/upgrades.lua; 2026-12-02)
    figures_toggle.on_change = function() update_results_summary(true) end
    sheet.host('search', {
        parent = frame.results,
        watch = frame.results,
        bottom = 0,
        shrink = function(width) frame.results.list:SetPoint('BOTTOMRIGHT', -width, 0) end,
        -- its action: the buy controls (gui/buy_bar.lua), under the verdict (0.10, item 4: a bar under the results)
        action = 'buy',
        -- at full size the results keep the item and its % of usual (0.10, item 5)
        list = function() local s = current_search() return s and s.table end, full_columns = {'Item', '% of usual'},
        selection = function()
            local selection = current_search().table:GetSelection()
            return selection and selection.record
        end,
        -- For sale now: what this search read of the item, when it read it (gui/sheet.lua, records); nothing
        -- while the first of it is still coming
        records = function()
            local s = current_search()
            local list = s and s.records
            if not list or (s.active and #list == 0) then
                return nil
            end
            return list, s.completed_at, #list
        end,
    })
end
-- Save search: the search in the box as a favorite, a link at the right end of row 2 on the Saved searches page
-- (since the final critique, 2026-11-26: a Favorite button stood in the window's foot)
do
    local btn = gui.link(frame.saved, gui.ROW_FONT)
    btn:SetHeight(gui.CONTROL_HEIGHT)
    btn:SetPoint('RIGHT', pages_row, 'RIGHT', 0, 0)
    btn:SetText('Save search')
    btn:fit()
    btn:SetScript('OnClick', function()
        save_favorite(search_box:GetText())
    end)
    gui.hint(btn, 'Save search', 'Saves the search in the box as a favorite, at the top of the list on the left.')
    M.save_button = btn
end
do
    local editbox = gui.editbox(frame.filter)
    editbox.complete_item = completion.complete(function() return tp.account_data.auctionable_items end)
    editbox:SetPoint('TOPLEFT', 14, -FILTER_SPACING - 34)
    editbox:SetWidth(240)
    editbox.char = function(self)
        if blizzard_query.exact then
            self:complete_item()
        end
    end
    editbox.change = function() sync_builder() end
    editbox:SetScript('OnTabPressed', function()
        if not IsShiftKeyDown() then
            if blizzard_query.exact then
                editbox:ClearFocus()
            else
                min_level_input:SetFocus()
            end
        end
    end)
    editbox.enter = function() editbox:ClearFocus() end
    local label = gui.label(editbox, gui.font_size.small)
    label:SetPoint('BOTTOMLEFT', editbox, 'TOPLEFT', -2, 1)
    label:SetText('Name')
    -- (2026-11-26, the polish pass: the builder's left column said nothing on mouse over, its lists did)
    gui.hint(editbox, 'Name', 'Items whose name holds these words. Empty: any name.')
    name_input = editbox
end
do
    local checkbox = gui.checkbox(frame.filter)
    checkbox:SetPoint('LEFT', name_input, 'RIGHT', 14, 0)
    checkbox:SetScript('OnClick', function()
        exact_update()
        sync_builder()
    end)
    local label = gui.label(checkbox, gui.font_size.small)
    label:SetPoint('BOTTOMLEFT', checkbox, 'TOPLEFT', -2, 1)
    label:SetText('Exact')
    gui.hint(checkbox, 'Exact', 'Only the item of exactly this name, completed as you type. Level, I can use and the lists hide: one item needs none of them.')
    exact_checkbox = checkbox
end
do
    local editbox = gui.editbox(frame.filter)
    editbox:SetPoint('TOPLEFT', name_input, 'BOTTOMLEFT', 0, -FILTER_SPACING)
    editbox:SetWidth(100)
    editbox:SetAlignment('CENTER')
    editbox:SetNumeric(true)
    editbox:SetScript('OnTabPressed', function()
        if IsShiftKeyDown() then
            name_input:SetFocus()
        else
            max_level_input:SetFocus()
        end
    end)
    editbox.enter = function() editbox:ClearFocus() end
    editbox.change = function(self)
	    local valid_level = valid_level(self:GetText())
	    if tostring(valid_level) ~= self:GetText() then
            self:SetText(valid_level or '')
	    end
        sync_builder()
    end
    local label = gui.label(editbox, gui.font_size.small)
    label:SetPoint('BOTTOMLEFT', editbox, 'TOPLEFT', -2, 1)
    label:SetText('Level, from and to')
    gui.hint(editbox, 'Level, from', 'The least level an item may need to use it. Empty: no least.')
    min_level_input = editbox
end
do
    local editbox = gui.editbox(frame.filter)
    editbox:SetPoint('TOPLEFT', min_level_input, 'TOPRIGHT', 22, 0)
    editbox:SetWidth(100)
    editbox:SetAlignment('CENTER')
    editbox:SetNumeric(true)
    -- (the last box to type in: the lists under it are chosen with the mouse)
    editbox:SetScript('OnTabPressed', function()
        if IsShiftKeyDown() then
            min_level_input:SetFocus()
        else
            editbox:ClearFocus()
        end
    end)
    editbox.enter = function() editbox:ClearFocus() end
    editbox.change = function(self)
	    local valid_level = valid_level(self:GetText())
	    if tostring(valid_level) ~= self:GetText() then
            self:SetText(valid_level or '')
	    end
        sync_builder()
    end
    local label = gui.label(editbox, gui.font_size.medium)
    label:SetPoint('RIGHT', editbox, 'LEFT', -5, 0)
    label:SetText('to')
    gui.hint(editbox, 'Level, to', 'The most level an item may need to use it. Empty: no most.')
    max_level_input = editbox
end
do
    local checkbox = gui.checkbox(frame.filter)
    checkbox:SetPoint('LEFT', max_level_input, 'RIGHT', 14, 0)
    checkbox:SetScript('OnClick', function() sync_builder() end)
    local label = gui.label(checkbox, gui.font_size.small)
    label:SetPoint('BOTTOMLEFT', checkbox, 'TOPLEFT', -2, 1)
    label:SetText('I can use')
    gui.hint(checkbox, 'I can use', 'Only what this character can use, as the auction house judges it.')
    usable_checkbox = checkbox
end
-- The Filter Builder's lists, Category, Type, Slot and Rarity (2026-11-26: the shared choice dropdown,
-- gui.choice_dropdown, where they were text boxes with a list of their own, the old gui.dropdown; a
-- choice among several is a dropdown on every tab). Their choices are numbered as the game numbers its
-- categories (filter.lua): SetOptions(words) gives them, the first chosen by SetIndex; GetIndex is
-- the one chosen, nil while there are none; selection_change runs when it changes. Each is as tall as the
-- boxes above it, its label over it (the label shows and hides with it).
local function list_dropdown(label_text, tip)
    local options, index = {}, nil
    local dropdown
    local function choose(new_index)
        if new_index then
            new_index = max(1, min(#options, new_index))
        end
        dropdown:SetText(new_index and options[new_index] or '')
        if new_index ~= index then
            index = new_index
            do (dropdown.selection_change or pass)() end
        end
    end
    dropdown = gui.choice_dropdown(frame.filter, LIST_WIDTH, LIST_WIDTH, function()
        local list = {}
        for i, text in ipairs(options) do
            list[i] = {i, text}
        end
        return list
    end, function() return index end, choose)
    dropdown:SetHeight(gui.CONTROL_HEIGHT)
    function dropdown:SetOptions(new_options)
        options = new_options
        choose(nil)
    end
    function dropdown:SetIndex(new_index)
        choose(new_index)
    end
    function dropdown:GetIndex()
        return index
    end
    gui.hint(dropdown, label_text, tip)
    local label = gui.label(dropdown, gui.font_size.small)
    label:SetPoint('BOTTOMLEFT', dropdown, 'TOPLEFT', -2, 1)
    label:SetText(label_text)
    return dropdown
end
class_dropdown = list_dropdown('Category', 'The auction house\'s category to search in, as its own list has them. All: every category.')
class_dropdown.selection_change = function() class_selection_change() end
class_dropdown:SetPoint('TOPLEFT', min_level_input, 'BOTTOMLEFT', 0, -FILTER_SPACING)
subclass_dropdown = list_dropdown('Type', 'A type within the category (Cloth within Armor). Shown once a category has types.')
subclass_dropdown.selection_change = function() subclass_selection_change() end
subclass_dropdown:SetPoint('TOPLEFT', class_dropdown, 'BOTTOMLEFT', 0, -FILTER_SPACING)
slot_dropdown = list_dropdown('Slot', 'Where it is worn (Chest, Feet). Shown once a type has slots.')
slot_dropdown.selection_change = function() sync_builder() end
slot_dropdown:SetPoint('TOPLEFT', subclass_dropdown, 'BOTTOMLEFT', 0, -FILTER_SPACING)
quality_dropdown = list_dropdown('Rarity, at least', 'The least rarity: Uncommon finds Uncommon and better. All: any rarity.')
quality_dropdown.selection_change = function() sync_builder() end
quality_dropdown:SetPoint('TOPLEFT', slot_dropdown, 'BOTTOMLEFT', 0, -FILTER_SPACING)
gui.vertical_line(frame.filter, 332)
tables = {}
for _ = 1, 5 do
    local table = auction_listing.new(frame.results.list, gui.TABLE_ROW, auction_listing.search_columns)
    table:SetHandler('OnClick', function(row, button)
	    if IsAltKeyDown() and tp.account_data.action_shortcuts then
		    local selection = current_search().table:GetSelection()
		    if selection and selection.record == row.record then
			    if button == 'LeftButton' then
	                buy_bar.primary_click()
	            elseif button == 'RightButton' then
	                buy_bar.bid_click()
			    end
		    end
	    elseif button == 'RightButton' then
		    search_item(row.record.item_id)
	    end
    end)
    table:SetHandler('OnSelectionChanged', function(rt, datum)
        -- nothing selected (the selected row clicked again): on_update empties the buy bar
        if not datum then return end
        find_auction(datum.record)
    end)
    table.alt_hint = 'Alt-click: buy' .. gui.HINT_SEPARATOR .. 'Alt-right-click: bid'
    -- what it lists of the search's records: the Upgrades part's bar first (part_filter, its counts of all of them),
    -- then the figure picked (results.lua, figure_view)
    table.view_filter = function(self, records)
        if self.part_filter then
            records = self:part_filter(records)
        end
        return figure_view(self, records)
    end
    table:Hide()
    tinsert(tables, table)
end

favorite_searches_listing = listing.new(frame.saved.favorite)
favorite_searches_listing:SetColInfo{
    -- (2026-11-26, the polish pass: it said "Ticked" of the X its cells show, and "Click the cell", which runs
    -- the search: Alt-click switches it, as the rows' click lines say)
    {name='Alert', width=.07, align='LEFT', tip='X: a new auction matching this favorite brings up an alert while a Live search runs. Alt-click its row to switch it.'},
    {name='Favorite searches', width=.93, tip='The searches you saved. Click one to run it.'},
}

recent_searches_listing = listing.new(frame.saved.recent)
recent_searches_listing:SetColInfo{{name='Recent searches', width=1, tip='The searches you ran last, the newest first. Click one to run it again.'}}
-- while a list is empty, what will appear in it (saved.lua, update_search_listings)
M.favorites_empty = gui.empty_label(frame.saved.favorite)
M.recent_empty = gui.empty_label(frame.saved.recent)

for listing in tp.iter(favorite_searches_listing, recent_searches_listing) do
	for k, v in pairs(handlers) do
		listing:SetHandler(k, v)
	end
end

