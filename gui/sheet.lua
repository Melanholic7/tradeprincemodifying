select(2, ...) 'tp.gui.sheet'

local tp = require 'tp'
local gui = require 'tp.gui'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local scan_util = require 'tp.util.scan'
local history = require 'tp.core.history'
local market = require 'tp.core.market'
local price = require 'tp.core.price'
local scan = require 'tp.core.scan'
local deal_rule = require 'tp.core.deal_rule'
local item_facts = require 'tp.core.item_facts'
local outcomes = require 'tp.core.outcomes'
local simple_listing = require 'tp.gui.listing'
local chart = require 'tp.gui.chart'
local buy_bar = require 'tp.gui.buy_bar'
local al = require 'tp.gui.auction_listing'

-- Trade Prince 0.10: the sheet, the item of the row picked on any tab (the side panel until 0.10; the owner, 2026-12-03:
-- "modularize the sections of the sidebar and then present the same sections in the sell tab ... the sell tab is
-- really just a "full-screen" view of the same information"). One sheet, in the tab that showed it last; it reaches
-- into no tab. What is known of the item is core/item_facts.lua's; what makes a deal is the Deals tab's, handed in once
-- as the judge (set_judge):
--   subject(row, own)   a tab's row seen as a deal (tabs/deals/core.lua, panel_subject)
--   parts(record)       the verdict, its sum and Trust's lines (verdict_parts)
--   ways(record)        every way it pays (outcome_rows)
--   listings(record)    what is listed of it now (deal_listings); compared(record), basis(record): what For sale
--                       now's percent is of, and its word
--   days(record), days_verdict(days)   your own scans' days and how far they go
--   reading(record)     whether the Deals tab is reading the item again itself
--   verdict(record)     the verdict and its profit, each, nothing built (deal_verdict): what verdict_of asks
--   listed(subject)     what is listed of a subject came or changed: judged again by it (judge_subject; set_listed)
--   bought(subject, quantity, paid, unconfirmed)   a purchase made with another tab's Buy: kept as the Deals tab keeps
--                       its own where the subject is a deal (bought_elsewhere; bought, below)
-- the tab showing the sheet now (show_details: its host)
local shown_host
local judge = {}
function M.set_judge(j)
    judge = j
end

-- A tab's row judged as its sheet would judge it: the verdict ('good', 'maybe', 'skip', 'buy'; nil while no verdict can
-- be given, as before two Full scans) and its profit, each; then why it is a deal by the Deals rule and its profit by it
-- (nil: none), as the Deals table judges it (by its lot and today's market from what the row says is listed: deal_records,
-- deal_listings). For a figure that counts deals as the sheet calls them (0.10: Search's Deals in it counted a Skip the
-- sheet beside it called a loss; 0.11.3: and judged them by a third way, tabs/search/results.lua, count_under).
function M.verdict_of(record)
    if judge.verdict and judge.subject then
        local subject = judge.subject(record)
        local verdict, profit = judge.verdict(subject)
        return verdict, profit, subject.deal_reason, subject.deal_profit
    end
end

-- the mark of a value that is not known; an amount with its coin icons
MISSING = gui.MISSING
local function coins(amount)
    return money.to_string(amount, true)
end
local said = item_facts.said
-- (bound by name, not as locals: a test stands in for one by this module's variable)
price_rows, price_age_text, chart_spec, item_line_text = item_facts.price_rows, item_facts.price_age_text, item_facts.chart_spec, item_facts.item_line_text
local empty = {}

-- Trade Prince: the listings panel. While a deal is selected the table gives up its right side to a panel
-- with two short tables: everything listed for that item now (deal_listings) and the days its usual
-- price rests on (deal_days), with one line on how far those days can be trusted (days_verdict)
-- and what our data says: what the item sold for, how it sells, its usual price and what is listed.
-- On the right, not under the table: the rows keep their height, so the deal just clicked stays
-- under the mouse (the table's rows must not move under it, see follow_mouse).
-- Its width (2026-11-26, the final critique: at 1990 wide the panel stood about 470 from the row it describes,
-- 290 wide beside a table of 1,680): DETAILS_WIDTH at the smallest window, growing with the window's content to
-- DETAILS_MOST at 1990 wide (panel_width), so its lines wrap less and For sale now shows more. details_width is
-- the width now; it is worked out again only when the content changes size (fit_details_width), and every tab
-- that shows the panel gives up that much (gui/sidebar.lua: show_details sizes a pane of its own to it).
M.DETAILS_WIDTH = 290
DETAILS_MOST = 440
-- the content's width at the smallest window (1000) and at 1990, between which the panel grows
SMALL_ROOM, WIDE_ROOM = 1000 - 2 * gui.EDGE, 1990 - 2 * gui.EDGE
M.details_width = DETAILS_WIDTH
function M.panel_width(room)
    local grown = DETAILS_WIDTH + ((room or 0) - SMALL_ROOM) * (DETAILS_MOST - DETAILS_WIDTH) / (WIDE_ROOM - SMALL_ROOM)
    return floor(max(DETAILS_WIDTH, min(DETAILS_MOST, grown)) + .5)
end

-- (made in the content; the tab showing it takes it into its own frame: show_details)
local details = CreateFrame('Frame', nil, tp.frame.content)
details:SetWidth(DETAILS_WIDTH)
details:Hide()
M.details = details
do
    -- its left edge: a hairline down it, one pixel at any scale (gui.hairline; one unit wide until 2026-11-26)
    local edge = details:CreateTexture(nil, 'BORDER')
    gui.texture_color(edge, tp.color.rule)
    edge:SetPoint('TOPLEFT')
    edge:SetPoint('BOTTOMLEFT')
    gui.hairline(edge, 'width')
    M.details_edge = edge
end

-- The side panel, top to bottom in the order it is read (2026-12-02; the owner: "There is simply too much going on in
-- the sidebar currently and it's underexplained, use progressive disclosure, i.e. explain to the user where a price is
-- from when they hover, make it clear they can do this by adding a small "?" icon or similar to places with hover
-- explanations", then "Now that we have these hovers we can make the content of the sidebar more simple as well and
-- explain further in the hovers"; the mockup they approved, .impeccable/mocks/side-panel/side-panel.png):
--   the item       its icon and its name in its quality color (the owner, 2026-11-24: "show the selected item in the
--                  top of the sidebar"), what the row is under it
--   the verdict    the word and the Trust number large in their color, the profit beside them; why it is not Good in
--                  orange under them when Trust does not say it
--   the sum        what the profit is made of, a line each: where it is posted and at what, the cut, the deposits, the
--                  price; the profit; the lot the buy bar starts at (sum_rows). It was one paragraph until 2026-12-02.
--   Trust          a scale of Skip, Maybe and Good with where the deal stands on it, then a short line for how surely it
--                  sells, one for each doubt and the expected profit (verdict_parts, trust_rows)
--   For sale now   every price listed, a light table
--   Prices         a row per figure under its house's name: the normal house's, Blackwater's beside it where anything knows
--                  the item there
--   Price chart    the price a day at the normal house and at Blackwater and what sold a day under them (gui/chart.lua,
--                  compare)
--   Ways it pays   a row per way with what it brings or loses, when there is more than one way
--   Your scans     the past days of your own scans, a light table, only when there are any
-- A line says little; a ? after it (gui.help_mark) says its mouse over tells the rest: where the figure comes from and
-- how it is worked out (gui.help_hover), in a tooltip over the table at the panel's left. A section's head folds it
-- (gui.fold_head): every section open at first (the owner's choice), what is folded kept for the account
-- (account_data.panel_folded). What tells the parts apart: a section's title in the accent over a hairline; a line's
-- name tan, its value white; only the verdict, a profit and a doubt have a color.
-- Each section takes the height it needs and sits under the one before (place_text). The two tables show TABLE_ROWS
-- rows each when they have them (the owner, 2026-11-24: "both tables ... should by default always show 5 rows at
-- minimum (if available)"); For sale now takes more in a window with room to spare. When the sections are higher than
-- the window, the panel scrolls as a whole (the wheel, and a thin bar at its right edge).
local ROW_HEIGHT, TITLE_HEIGHT, GAP, LINE_HEIGHT = 15, 20, 10, 13
-- a line that explains itself: as high as a light table's row, with room for its light and its mark
HELP_ROW = 17
local LEFT = 8
-- the room for words across the docked sheet (details_width less a margin either side). A part is as wide as where it
-- stands (the sheet docked, or its column at full size: place_text), and the words that wrap in it with it (wide: a part,
-- or a label and the part it is in).
M.TEXT_WIDTH = DETAILS_WIDTH - 2 * LEFT
local wide_regions = {}
local function wide(region, part)
    region:SetWidth(TEXT_WIDTH)
    region.tp_width = TEXT_WIDTH
    tinsert(wide_regions, {region = region, part = part or region})
    return region
end
-- a part and its words as wide as width; only when that changed
local function fit_width(part, width)
    if part.tp_width == width then
        return
    end
    for _, kept in ipairs(wide_regions) do
        if kept.part == part then
            kept.region:SetWidth(width)
            kept.region.tp_width = width
        end
    end
end
SUM_ROWS, TRUST_ROWS, WAY_ROWS = 6, 6, 4
PRICE_ROWS = item_facts.PRICE_ROWS
TABLE_ROWS, NOW_ROWS_MOST = 5, 12
-- Trust's scale: its bar, the deal's mark on it and the words under it
SCALE_HEIGHT = 30
-- the Trust scale's bars: how solid, how high (the scale, below)
SCALE_ALPHA, SCALE_BAR = .85, 5
-- the price chart: the row of its legend and range, and the chart under it
CHART_LEGEND, CHART_HEIGHT = 24, 190
-- Prices: the room of the rows' names while this house's and Blackwater's figures stand side by side
PRICE_NAME_ROOM = 100
-- the most a column of Prices takes (this house's beside Blackwater's): as wide as docked. TEXT_WIDTH is the whole
-- sheet's at full size, and the column by it put this house's figures under Post in the Sell tab's form column (found
-- in the 0.10 screenshots at 1440 by 860, 2026-12-03)
PRICE_COLUMN_MOST = 110
local ITEM_HEIGHT = 34
local now_age, days_usual, verdict_label, prices_label, tag_label
-- the record the panel was filled from last (update_details), what the sections' tooltips speak of
local details_record, last_age, last_now

-- what scrolls: the sections stand on a canvas inside a scroll frame that fills the panel to its foot
-- (since the final critique: "Ignore item" stood at the foot, and the Prices ran under it at 1000 by 549; it is
-- in the item's row now, item_box)
local scroll = CreateFrame('ScrollFrame', nil, details)
scroll:SetPoint('TOPLEFT', 0, 0)
scroll:SetPoint('BOTTOMRIGHT', 0, 0)
local canvas = CreateFrame('Frame', nil, scroll)
gui.set_size(canvas, DETAILS_WIDTH, 10)
scroll:SetScrollChild(canvas)
local scroll_thumb = details:CreateTexture(nil, 'OVERLAY')
gui.texture_color(scroll_thumb, tp.color.scrollbar)
scroll_thumb:SetWidth(3)
scroll_thumb:Hide()
local scrolled, scroll_room, scroll_total = 0, 0, 0
local function scroll_to(offset)
    scrolled = max(0, min(offset, scroll_total - scroll_room))
    scroll:SetVerticalScroll(scrolled)
    if scroll_total > scroll_room and scroll_room > 0 then
        scroll_thumb:SetHeight(max(12, scroll_room * scroll_room / scroll_total))
        scroll_thumb:SetPoint('TOPRIGHT', details, 'TOPRIGHT', -1, -scrolled * scroll_room / scroll_total)
        scroll_thumb:Show()
    else
        scroll_thumb:Hide()
    end
end
local function scroll_by(delta)
    scroll_to(scrolled - delta * 3 * ROW_HEIGHT)
end
scroll:EnableMouseWheel(true)
scroll:SetScript('OnMouseWheel', function(_, delta) scroll_by(delta) end)
-- for tests: how far the panel is scrolled, and the wheel
function M.panel_scroll() return scrolled, scroll_total, scroll_room end
M.panel_wheel = scroll_by

-- a wrapped label's height: the game's, or a line for a text where it gives none (the tests)
local function label_height(label)
    if not label then return 0 end
    local text = label:GetText()
    if not text or text == '' then
        return 0
    end
    local height = label:GetStringHeight()
    return type(height) == 'number' and height > 0 and height or LINE_HEIGHT
end
-- the room the line under For sale now takes: its words and the gap over them, none without words (update_details)
local function wall_room()
    local height = label_height(now_wall)
    return height > 0 and 3 + height or 0
end

-- Which sections are folded, for each size (the account's, kept: account_data.sheet_folded.docked[key] and .full[key], true
-- folded and false open). Docked, the price chart, the best hours, the ways and your scans start folded, each head saying
-- its answer; at full size every section starts open (0.10: the mockups the owner agreed, 2026-12-03; every section
-- started open until then, account_data.panel_folded). A click on a head folds or opens it.
DEFAULT_FOLDED = {docked = {chart = true, hours = true, ways = true, scans = true}, full = {}}
M.size = 'docked'
local layout_details
function M.folded(key)
    local kept = tp.account_data and tp.account_data.sheet_folded
    local value = kept and kept[size] and kept[size][key]
    if value == nil then
        return DEFAULT_FOLDED[size][key] or false
    end
    return value
end
function M.fold(key)
    local kept = tp.account_data.sheet_folded or {}
    tp.account_data.sheet_folded = kept
    kept[size] = kept[size] or {}
    kept[size][key] = not folded(key)
    if layout_details then layout_details() end
    update_chart()
    update_hours()
end
M.sections = {}

-- a section: its head (gui.fold_head: a hairline, a chevron, its title in the accent, a ? when it explains itself),
-- a small gray note at its right (section.beside) while it is open, its answer there while it is folded (section.answer:
-- "7am to 11am", set as the section is filled), and its body under the head, hidden while it is folded. tip(): what
-- the head's mouse over says, a title and lines.
local function section(title_text, key, tip)
    local box = wide(CreateFrame('Frame', nil, canvas))
    box.key, box.tip = key, tip
    box.head = gui.fold_head(box, title_text, function() fold(key) end, tip, scroll_by)
    box.title, box.rule = box.head.title, box.head.rule
    box.beside = gui.label(box, gui.font_size.small)
    box.beside:SetPoint('TOPRIGHT', 0, -6)
    gui.text_color(box.beside, tp.color.gray)
    box.answer = gui.label(box, gui.font_size.small)
    box.answer:SetPoint('TOPRIGHT', 0, -6)
    box.answer:SetPoint('LEFT', box.head.mark or box.title, 'RIGHT', gui.GAP, 0)
    box.answer:SetJustifyH('RIGHT')
    box.answer:SetWordWrap(false)
    box.answer:Hide()
    -- what stands at the head's right while it is open (the beside note, a link): hidden while it is folded
    box.open_only = {box.beside}
    box.body = CreateFrame('Frame', nil, box)
    box.body:SetPoint('TOPLEFT', 0, -TITLE_HEIGHT)
    box.body:SetPoint('TOPRIGHT', 0, -TITLE_HEIGHT)
    box.body:SetHeight(1)
    sections[key] = box
    return box
end

-- A line that explains itself: its name tan on the left, its value white on the right (a second value left of it where
-- Prices sets this house and Blackwater side by side). It lights under the mouse and its tooltip says the rest
-- (gui.help_hover). row:set(name, value, tip, there, marked): tip {title, lines}, or nil for a line that has nothing more
-- to say (no light); marked, a ? after its words, only where where its figure comes from is not plain (0.10: every line
-- with a tip had one, 16 in view on 0.9.5's sheet; the owner agreed 7, a head's and Post at's, 2026-12-03).
local function help_row(parent, y)
    local row = CreateFrame('Frame', nil, parent)
    -- (the light a little wider than the words, as a table's row is)
    row:SetPoint('TOPLEFT', parent, 'TOPLEFT', -4, y)
    row:SetPoint('TOPRIGHT', parent, 'TOPRIGHT', 4, y)
    row:SetHeight(HELP_ROW)
    local value = row:CreateFontString()
    gui.set_words_font(value, gui.font_size.medium)
    value:SetPoint('RIGHT', row, 'RIGHT', -4, 0)
    value:SetJustifyH('RIGHT')
    value:SetTextColor(tp.color.text.enabled())
    local there = row:CreateFontString()
    gui.set_words_font(there, gui.font_size.medium)
    there:SetPoint('RIGHT', row, 'RIGHT', -4, 0)
    there:SetJustifyH('RIGHT')
    there:SetTextColor(tp.color.text.enabled())
    there:Hide()
    local name = gui.label(row, gui.font_size.small)
    name:SetPoint('LEFT', row, 'LEFT', 4, 0)
    name:SetJustifyH('LEFT')
    local mark = gui.help_mark(row)
    row.name, row.value, row.there, row.mark = name, value, there, mark
    gui.help_hover(row, mark, function()
        if row.tip then
            return row.tip[1], row.tip[2]
        end
    end, scroll_by)
    -- the name ends a GAP and its mark before the value it stands beside, however long either is
    function row:bound(right_of)
        name:SetPoint('RIGHT', right_of or value, 'LEFT', -(gui.GAP + gui.HELP_SIZE + 4), 0)
    end
    row:bound()
    -- a row a tab lets you click (row.click: the Sell tab's Usual, post at it)
    row:SetScript('OnMouseUp', function(_, button)
        if row.click then row.click(button) end
    end)
    function row:set(name_text, value_text, tip, there_text, marked)
        name:SetText(name_text or '')
        value:SetText(value_text or '')
        there:SetText(there_text or '')
        self.tip = tip
        mark:ClearAllPoints()
        if tip and marked and name_text and name_text ~= '' then
            local room = name:GetWidth() or 0
            local words = gui.text_width(name)
            mark:SetPoint('LEFT', name, 'LEFT', (room > 0 and min(words, room) or words) + 4, 0)
            mark:Show()
        else
            mark:Hide()
        end
    end
    return row
end

-- a body of help rows, count of them: box.rows, box.used; box.fill(rows) takes {name, value, tip, total = true} each
-- (a total gets a hairline over it) and shows as many as it is given, up to count
local function help_rows(box, count, top)
    box.rows, box.used = {}, 0
    for i = 1, count do
        local row = help_row(box.body or box, -(top or 0) - (i - 1) * HELP_ROW)
        local rule = row:CreateTexture(nil, 'ARTWORK')
        gui.texture_color(rule, tp.color.rule)
        rule:SetPoint('TOPLEFT', row, 'TOPLEFT', 4, 0)
        rule:SetPoint('TOPRIGHT', row, 'TOPRIGHT', -4, 0)
        gui.hairline(rule, 'height')
        rule:Hide()
        row.rule = rule
        box.rows[i] = row
    end
    function box.fill(rows, most)
        box.used = min(rows and #rows or 0, most or count)
        for i, row in ipairs(box.rows) do
            local data = i <= box.used and rows[i]
            if data then
                row:set(data[1], data[2], data.tip, data.there, data.mark)
                if data.total then row.rule:Show() else row.rule:Hide() end
                row:Show()
            else
                row:set('', '', nil)
                row.rule:Hide()
                row:Hide()
            end
        end
    end
    return box
end

-- the item: its icon, with its tooltip, and its name in its quality color; under the name what the
-- row is (how many at what price each)
local item_box = wide(CreateFrame('Frame', nil, canvas))
local item_icon = CreateFrame('Button', nil, item_box)
gui.set_size(item_icon, 30, 30)
item_icon:SetPoint('TOPLEFT', 0, -1)
item_icon.texture = item_icon:CreateTexture(nil, 'ARTWORK')
item_icon.texture:SetAllPoints()
item_icon.texture:SetTexCoord(.06, .94, .06, .94)
local item_name = gui.label(item_box, gui.font_size.medium)
item_name:SetPoint('TOPLEFT', item_icon, 'TOPRIGHT', 8, 0)
item_name:SetPoint('RIGHT', item_box, 'RIGHT', 0, 0)
item_name:SetJustifyH('LEFT')
item_name:SetWordWrap(false)
local item_line = gui.label(item_box, gui.font_size.small)
item_line:SetPoint('BOTTOMLEFT', item_icon, 'BOTTOMRIGHT', 8, 0)
item_line:SetPoint('RIGHT', item_box, 'RIGHT', 0, 0)
item_line:SetJustifyH('LEFT')
item_line:SetWordWrap(false)
gui.text_color(item_line, tp.color.gray)
-- the cross at the row's right: closes the sheet until another row is picked (close_sheet)
local close_mark = gui.close_button(item_box)
gui.set_size(close_mark, 20, 20)
close_mark:SetPoint('TOPRIGHT', item_box, 'TOPRIGHT', 2, 2)
close_mark:SetScript('OnClick', function() close_sheet() end)
gui.hint(close_mark, 'Close', 'Closes this until you pick another row.')
M.close_mark = close_mark
-- Before it, the mark that switches the sheet's size (0.10, item 5; the owner, 2026-12-03: "the option to expand the
-- sidebar into a "full-screen" view"): docked beside the list, or full size, the list down to the item and the column that
-- decides (set_size). Its corners point out while docked, in at full size.
local size_mark
do
    local corners = {}
    size_mark = gui.mark_button(item_box, function(...) for _, corner in ipairs(corners) do corner:SetColor(...) end end)
    gui.set_size(size_mark, 20, 20)
    size_mark:SetPoint('RIGHT', close_mark, 'LEFT', -2, 0)
    for i = 1, 2 do
        corners[i] = gui.two_lines(size_mark, 10, 10)
        corners[i]:SetPoint('CENTER', 0, 0)
    end
    -- out: corners at the top right and the bottom left, pointing away; in: the same corners turned toward the middle
    function size_mark:point(out)
        if out then
            corners[1]:draw{{5, 10, 10, 10}, {10, 10, 10, 5}}
            corners[2]:draw{{0, 5, 0, 0}, {0, 0, 5, 0}}
        else
            corners[1]:draw{{6, 10, 6, 6}, {6, 6, 10, 6}}
            corners[2]:draw{{4, 0, 4, 4}, {4, 4, 0, 4}}
        end
    end
    size_mark:point(true)
    size_mark:set_lit(false)
    size_mark:SetScript('OnClick', function() set_size(size == 'full' and 'docked' or 'full') end)
    gui.hint(size_mark, function() return size == 'full' and 'Docked' or 'Full size' end, function()
        return size == 'full' and 'Beside the whole list again.' or 'Every section side by side, the list down to the item and the column that decides.'
    end)
    M.size_mark = size_mark
end
item_name:SetPoint('RIGHT', size_mark, 'LEFT', -gui.GAP, 0)
M.item_box, M.item_icon, M.item_name, M.item_line = item_box, item_icon, item_name, item_line
item_icon:SetScript('OnEnter', function(self)
    if self.link then
        info.set_tooltip(self.link, self, 'ANCHOR_LEFT')
        GameTooltip:Show()
    end
end)
item_icon:SetScript('OnLeave', function() GameTooltip:Hide() end)
-- an item dragged onto the icon: the tab's to take (Sell picks it, as its item slot did)
for _, script in ipairs{'OnReceiveDrag', 'OnMouseDown'} do
    item_icon:SetScript(script, function() if shown_host and shown_host.drop then shown_host.drop() end end)
end

-- A tab's links in the item's row, at the right of the line under the name, under the cross (the Deals tab's "Ignore
-- item", and "Unignore all (N)" before it while something is ignored; since the final critique: they stood at the panel's
-- foot, where the Prices ran under them at 1000 by 549). The tab makes them on item_box and hands them here
-- (set_links); they show only while that tab shows the sheet, and the line under the name ends a GAP before them
-- (place_links).
local links_of = {}
function M.set_links(of, top, under)
    links_of[of] = {top = top, under = under}
    top:ClearAllPoints()
    top:SetPoint('BOTTOMRIGHT', item_box, 'BOTTOMRIGHT', 0, 0)
    if under then
        under:ClearAllPoints()
        under:SetPoint('RIGHT', top, 'LEFT', -gui.GAP, 0)
    end
end

-- the verdict: the word and the Trust number, the profit beside them
local tag_box = wide(CreateFrame('Frame', nil, canvas))
local tag_word = gui.label(tag_box, 16)
tag_word:SetPoint('TOPLEFT', 0, 0)
local tag_profit = tag_box:CreateFontString()
gui.set_words_font(tag_profit, 16)
tag_profit:SetPoint('TOPRIGHT', 0, -1)
-- with no sum, what there is to say instead (no tag yet, an auction of your own, an item that is not selling)
tag_label = wide(gui.label(tag_box, gui.font_size.small), tag_box)
tag_label:SetJustifyH('LEFT')
tag_label:SetWordWrap(true)
local tag_reason = gui.label(tag_box, gui.font_size.small)
tag_reason:SetPoint('TOPLEFT', tag_label, 'BOTTOMLEFT', 0, -3)
wide(tag_reason, tag_box)
tag_reason:SetJustifyH('LEFT')
tag_reason:SetWordWrap(true)
M.tag_label, M.tag_word, M.tag_profit, M.tag_reason = tag_label, tag_word, tag_profit, tag_reason
local TAG_LINE = 22

-- the sum under it (sum_rows)
local sum_box = help_rows(wide(CreateFrame('Frame', nil, canvas)), SUM_ROWS)
M.sum_box = sum_box

-- The action (0.10, item 4): what the tab showing the sheet acts on its row with, under the verdict and its sum. A host
-- gives it as action: 'buy' for the buy controls (gui/buy_bar.lua: Deals and Search), or a frame of its own (a bid's
-- buttons on Bids, a cancel on Auctions) with action_height(). It stands there while that host shows the sheet.
local action_box = wide(CreateFrame('Frame', nil, canvas))
M.action_box = action_box
buy_bar.create(action_box)
local shown_action
local function action_of(host)
    local action = host and host.action
    if action == 'buy' then
        return buy_bar.frame, buy_bar.height
    end
    return action, host and host.action_height
end
-- the host's action in the part, the last one's hidden; only when the host changed
local function place_action(host)
    local frame = action_of(host)
    if frame == shown_action then
        return
    end
    if shown_action then shown_action:Hide() end
    shown_action = frame
    if frame then
        frame:SetParent(action_box)
        frame:ClearAllPoints()
        frame:SetPoint('TOPLEFT', action_box, 'TOPLEFT', 0, 0)
        frame:SetPoint('TOPRIGHT', action_box, 'TOPRIGHT', 0, 0)
        frame:Show()
    end
end
M.place_action = place_action

-- Trust: its scale, then a line for how surely it sells, each doubt and the expected profit
local trust_box
trust_box = section('Trust', 'trust', function()
    -- (a price you set: the share alone, under a head of its own, below)
    if trust_box.share_only then
        return 'Sells', {
            'How often a listing of it sells: of those that ended, the share that sold. Its line says from what.',
            gui.note('Trust, the chance a deal sells within two days, is given for the prices the Deals tab finds.'),
        }
    end
    return 'Trust', {
        format('The chance in 100 that it sells at the price above within two days, less what the doubts take. Good from %d, Maybe from %d.',
            deal_rule.TRUST_BUY, deal_rule.TRUST_MAYBE),
        gui.note('Each line says on mouse over what it rests on.'),
    }
end)
help_rows(trust_box, TRUST_ROWS, SCALE_HEIGHT)
M.trust_box = trust_box
do
    -- Skip, Maybe and Good as three bars on one line, the deal's number a white mark on them, their words under them.
    -- (Drawn at 45% until 2026-12-03: on the dark glass the three read as one dim brown line, and the owner, in game and
    -- on the promo pictures: "I don't see the trust bars (from red, to yellow, to green) anywhere". Now nearly solid, as
    -- the mockup the owner agreed, the mark a white bar in a dark edge so it reads on any of the three.)
    local scale = CreateFrame('Frame', nil, trust_box.body)
    scale:SetPoint('TOPLEFT', 0, 0)
    scale:SetPoint('TOPRIGHT', 0, 0)
    scale:SetHeight(SCALE_HEIGHT)
    local parts = {}
    for i, part in ipairs{{0, deal_rule.TRUST_MAYBE, tp.color.red, 'Skip'}, {deal_rule.TRUST_MAYBE, deal_rule.TRUST_BUY, tp.color.orange, 'Maybe ' .. deal_rule.TRUST_MAYBE},
        {deal_rule.TRUST_BUY, 100, tp.color.green, 'Good ' .. deal_rule.TRUST_BUY}} do
        local bar = scale:CreateTexture(nil, 'ARTWORK')
        gui.texture_color(bar, part[3])
        bar:SetAlpha(SCALE_ALPHA)
        bar:SetHeight(SCALE_BAR)
        local words = gui.label(scale, gui.font_size.small)
        gui.text_color(words, part[3])
        words:SetText(part[4])
        parts[i] = {from = part[1], to = part[2], bar = bar, words = words}
    end
    local edge = scale:CreateTexture(nil, 'OVERLAY', nil, 1)
    gui.texture_color(edge, tp.color.shell.outline)
    edge:SetSize(4, 14)
    local mark = scale:CreateTexture(nil, 'OVERLAY', nil, 2)
    gui.texture_color(mark, tp.color.text.enabled)
    mark:SetSize(2, 12)
    mark:SetPoint('CENTER', edge, 'CENTER', 0, 0)
    scale.parts, scale.mark, scale.edge = parts, mark, edge
    -- placed by the section's width, and the mark by the number (place_scale)
    function scale:place(score)
        local width = trust_box.tp_width or TEXT_WIDTH
        for i, part in ipairs(parts) do
            local from, to = part.from / 100 * width, part.to / 100 * width
            part.bar:ClearAllPoints()
            part.bar:SetPoint('TOPLEFT', scale, 'TOPLEFT', from + (i > 1 and 1 or 0), -4)
            part.bar:SetWidth(max(1, to - from - (i > 1 and 1 or 0)))
            part.words:ClearAllPoints()
            part.words:SetPoint('TOPLEFT', scale, 'TOPLEFT', from + (i > 1 and 3 or 0), -13)
        end
        edge:ClearAllPoints()
        if score then
            edge:SetPoint('TOPLEFT', scale, 'TOPLEFT', max(0, min(width - 4, score / 100 * width - 2)), 0)
            edge:Show()
            mark:Show()
        else
            edge:Hide()
            mark:Hide()
        end
        self.score = score
    end
    M.trust_scale = scale
end

-- For sale now: its title, how old the read is and Refresh beside it, then the table
local now_box = section('For sale now', 'now', function()
    return 'For sale now', {
        'Every listing of this item now, the cheapest first. The marked row is this deal\'s price; yours are in brackets.',
        'The last column: each price against the one the deal is judged by.',
    }
end)
do
    -- Trade Prince: Refresh reads the item again, now (refresh_details); how old the read is sits left of it
    local refresh = gui.link(now_box, gui.font_size.small)
    refresh:SetPoint('TOPRIGHT', 0, -4)
    gui.set_size(refresh, 46, 16)
    refresh:SetText('Refresh')
    refresh:SetScript('OnClick', function() refresh_details() end)
    -- (2026-11-30: it said nothing on mouse over; faded with the auction house closed, update_details_age)
    gui.hint(refresh, 'Refresh', 'Reads what is listed for this item now.', function() return not tp.house_open() and gui.note(tp.NEEDS_HOUSE) end)
    refresh:SetMotionScriptsWhileDisabled(true)
    M.refresh_button = refresh
    tinsert(now_box.open_only, refresh)
    now_age = now_box.beside
    now_age:ClearAllPoints()
    now_age:SetPoint('RIGHT', refresh, 'LEFT', -8, 0)
    M.now_age = now_age
    -- (its height is set by place_text, as the days' table's is: taken from the section's own
    -- height by its anchors it came back a hair short, and the table showed one row fewer)
    local box = CreateFrame('Frame', nil, now_box.body)
    box:SetPoint('TOPLEFT', 0, 0)
    box:SetPoint('TOPRIGHT', 0, 0)
    now_box.table = box
    M.now_listing = simple_listing.new(box, true)
    now_listing.spare_wheel = scroll_by
    -- the third column is headed with what the percent is of: "% of sold for", "% of usual", ... as in the
    -- deal's vs usual (set_now_columns, from update_details). "% of sold" until the final critique: sold for,
    -- as the Prices row names it.
    -- (every column right since the final critique: counts, money and shares line up at their right edge; the
    -- counts and shares were centred)
    -- timed: a fourth column, Time left, while the rows' times left differ (0.10, item 7: the Sell tab's list said "48h" on
    -- each of its 30 rows); said only on the rows that differ from the most of them
    function M.set_now_columns(basis, timed)
        timed = timed and true or false
        if basis ~= now_listing.basis or timed ~= now_listing.timed then
            now_listing.basis, now_listing.timed = basis, timed
            local named = basis == 'sold' and 'sold for' or basis
            -- (each says what it shows on mouse over; your own units marked as every table marks them; a bar behind
            -- each count, as long as its share of the most at one price)
            local columns = {
                {name='For sale', width=timed and .24 or .26, align='RIGHT', tip='How many are listed at this price, a bar as long as its share of the most at one price. Yours in brackets: "5 (2)", or "(3)" when all are yours.'},
                {name='Price each', width=timed and .36 or .44, align='RIGHT', tip='What one costs at this price.'},
                -- (its short name where the column is narrow, the Sell tab's: "% sold", "% usual")
                {name='% of ' .. named, narrow='% ' .. basis, width=timed and .24 or .3, align='RIGHT', tip=basis == 'sold' and 'The price as a share of what the item sold for, the price the deal is judged by.'
                    or 'The price as a share of the ' .. basis .. ' price the deal is judged by.'},
            }
            if timed then
                tinsert(columns, {name='Time left', narrow='Left', width=.16, align='RIGHT',
                    tip='How long the longest listing at this price still runs: said only where it differs from most of the rows.'})
            end
            now_listing:SetColInfo(columns)
        end
    end
    set_now_columns('usual')
    -- the price the deal is offered at
    now_listing:SetSelection(function(data)
        return data.row.deal or (shown_host and shown_host.now_selected and shown_host.now_selected(data.row)) and true or false
    end)
    -- a click on a row: the tab's to say (Sell: posts at that price, a click again lets go of it); a right-click
    -- searches for the item where the tab says how (Sell)
    now_listing:SetHandler('OnClick', function(_, data, _, button)
        if button == 'RightButton' then
            if shown_host and shown_host.search then shown_host.search() end
        elseif shown_host and shown_host.now_click then
            shown_host.now_click(data.row)
        end
    end)
    -- with no rows, what is going on in words (gui.empty_label), in the first row's place under the header:
    -- reading, read and none found, or not read (now_state); it was blank on Search, Bids and Results (the
    -- final critique)
    local room = CreateFrame('Frame', nil, box)
    room:SetPoint('TOPLEFT', box, 'TOPLEFT', 0, -(simple_listing.light_height(0)))
    room:SetPoint('TOPRIGHT', box, 'TOPRIGHT', 0, -(simple_listing.light_height(0)))
    room:SetHeight(simple_listing.light_height(1) - simple_listing.light_height(0))
    M.now_empty = gui.empty_label(room)
    -- under the table, the most listed at one price (0.10, item 7: the wall a seller posts against, or a buyer's
    -- stock, named where it may be scrolled out of sight): "Most at one price: 5,095 at 6s"
    local wall = gui.label(now_box.body, gui.font_size.small)
    wall:SetPoint('TOPLEFT', box, 'BOTTOMLEFT', 0, -3)
    wide(wall, now_box)
    wall:SetJustifyH('LEFT')
    gui.text_color(wall, tp.color.gray)
    M.now_wall = wall
end

-- Prices: a line per figure, under the name of its house (0.10.1, the owner: "rename it to "Normal AH" and "Blackwater AH"
-- to clear confusion, instead of anything "here""; the head showed only beside Blackwater's until then, "Here" over the
-- normal house's figures, so at Blackwater's house they read as its own); with Blackwater known, its column beside the
-- normal house's, each head with the mark of its line in the price chart
local prices_box = section('Prices', 'prices', function()
    return 'Prices', {
        'What is known of its prices and sales: the normal AH\'s (your faction\'s) from ' .. (price.data_active() and 'the Trade Prince data, every listing read hourly'
            or price.tsm_active() and 'your scans and TradeSkillMaster' or 'your own scans') .. (price.data_active() and '; the Blackwater AH\'s from the same, where it is listed there.'
            or price.blackwater_known() and '; the Blackwater AH\'s from your Full scans there.' or '.'),
        gui.note('Each line says on mouse over how it is worked out.'),
    }
end)
-- (and under them your own trades of it, 0.10: item_facts.price_rows; each says on mouse over what it is, the head's hint
-- left as it was, at 40 words with our data's)
help_rows(prices_box, PRICE_ROWS + item_facts.TRADE_ROWS, 0)
M.prices_box = prices_box
M.price_row_labels = prices_box.rows
do
    local head = CreateFrame('Frame', nil, prices_box.body)
    head:SetPoint('TOPLEFT', 0, 0)
    head:SetPoint('TOPRIGHT', 0, 0)
    head:SetHeight(HELP_ROW)
    local function column(text, color)
        local words = gui.label(head, gui.font_size.small)
        words:SetText(text)
        local swatch = head:CreateTexture(nil, 'ARTWORK')
        gui.texture_color(swatch, color)
        swatch:SetSize(10, 2)
        swatch:SetPoint('RIGHT', words, 'LEFT', -4, 0)
        words.swatch = swatch
        return words
    end
    head.here = column(outcomes.house_words('faction'), tp.color.chart.normal)
    head.there = column(outcomes.house_words('neutral'), tp.color.chart.neutral)
    head:Hide()
    prices_box.head_row = head
end
-- without any price data: one line in place of the rows, saying what would be here
prices_label = gui.label(prices_box.body, gui.font_size.small)
prices_label:SetPoint('TOPLEFT', 0, 0)
wide(prices_label, prices_box)
prices_label:SetJustifyH('LEFT')
prices_label:SetWordWrap(true)
M.prices_label = prices_label

-- Price chart: the legend and the range, then the chart
local chart_box = section('Price chart', 'chart', function()
    local data = price.data_active()
    return 'Price chart', said(
        'Each day\'s price at the normal AH and the Blackwater AH: the cheap end of what was listed, not what sold. '
            .. (data and 'From the Trade Prince data, a day it lacks from your scans.' or 'From your scans at each.'),
        -- (only when bars are drawn: said whenever our data was in use until 2026-12-03, while its file had no days' sales)
        chart_box.paid and 'Squares: what buyers paid a unit that day.' or nil,
        chart_box.bars and 'Bars: how many sold each day, listings gone early (some taken down count too); today so far.' or nil,
        gui.note('Mouse over a day for its figures.'))
end)
M.chart_box = chart_box
CHART_RANGES = {
    {key = 7, text = '7 days', tip = 'The last week.'},
    {key = 30, text = '30 days', tip = 'The last 30 days.'},
}
function M.chart_range()
    return tp.account_data and tp.account_data.panel_chart_days == 30 and 30 or 7
end
do
    local legend = CreateFrame('Frame', nil, chart_box.body)
    legend:SetPoint('TOPLEFT', 0, 0)
    legend:SetPoint('TOPRIGHT', 0, 0)
    legend:SetHeight(CHART_LEGEND)
    local function key_of(color, after)
        local swatch = legend:CreateTexture(nil, 'ARTWORK')
        gui.texture_color(swatch, color)
        swatch:SetSize(10, 2)
        if after then
            swatch:SetPoint('LEFT', after, 'RIGHT', 12, 0)
        else
            swatch:SetPoint('LEFT', legend, 'LEFT', 0, 0)
        end
        local words = gui.label(legend, gui.font_size.small)
        gui.text_color(words, tp.color.text.enabled)
        words:SetPoint('LEFT', swatch, 'RIGHT', 4, 0)
        return swatch, words
    end
    local _, here_words = key_of(tp.color.chart.normal)
    here_words:SetText(outcomes.house_words('faction'))
    local there_swatch, there_words = key_of(tp.color.chart.neutral, here_words)
    there_words:SetText(outcomes.house_words('neutral'))
    chart_box.legend = {here = here_words, there = there_words, there_swatch = there_swatch}
    local range = gui.radio_row(legend, CHART_RANGES, chart_range, function(days)
        tp.account_data.panel_chart_days = days
        update_chart(true)
    end, 'ANCHOR_LEFT')
    range:SetPoint('RIGHT', legend, 'RIGHT', 0, 0)
    chart_box.range = range
    local plot = chart.compare(chart_box.body)
    plot:SetPoint('TOPLEFT', chart_box.body, 'TOPLEFT', 0, -CHART_LEGEND - 4)
    plot:SetPoint('TOPRIGHT', chart_box.body, 'TOPRIGHT', 0, -CHART_LEGEND - 4)
    plot:SetHeight(CHART_HEIGHT)
    plot.spare_wheel = scroll_by
    chart_box.plot = plot
    M.chart_plot = plot
end

-- Best time to post (0.10, item 8: the Sell tab's view of it until 0.10, now every tab's, a deal's too: when to post what
-- is bought). By the hour of the day in the player's own time: how many are listed (bars) and the price (the line, on a
-- scale of its own); the WINDOW hours best to post lit, the hour it is now a white line. Its answer, the best hours, in
-- its head while it is folded and in words under the chart. Our data's hours, else your own scans' (core/item_facts.lua,
-- post_hours; the scans' since 0.10, the public version's item 6, when the public build had none): with neither the
-- section is left out, never shown empty; with the scans' too few to tell, it draws the hours they know and says to scan
-- at other hours.
HOURS_TOP, HOURS_HEIGHT, HOURS_AXIS = 16, 110, 16
local hours_box
hours_box = section('Best time to post', 'hours', function()
    local scans = hours_box.hours and hours_box.hours.source == 'scans'
    return 'Best time to post', {
        'By the hour of the day, in your own time: how many are listed (the bars) and what they cost (the line). The light bars are the best hours to post: dearer, and fewer listed.',
        -- (from your scans: where the hours come from and what lights them, in the note's place)
        gui.note(scans and format('From your scans of the last %d days: none lit until they have seen %d hours on %d days. The white line is now.',
            history.HOUR_DAYS, item_facts.MIN_HOURS, item_facts.MIN_DAYS)
            or format('None are lit under %d days of hours, or when none stands out. The white line is now.', item_facts.MIN_DAYS)),
    }
end)
M.hours_box = hours_box
do
    local body = hours_box.body
    local most = gui.label(body, gui.font_size.small)
    most:SetPoint('TOPLEFT', 0, -2)
    gui.text_color(most, tp.color.gray)
    local range = gui.label(body, gui.font_size.small)
    range:SetPoint('TOPRIGHT', 0, -2)
    gui.text_color(range, tp.color.gray)
    local plot = chart.new(body)
    plot:SetPoint('TOPLEFT', body, 'TOPLEFT', 0, -HOURS_TOP)
    plot:SetPoint('TOPRIGHT', body, 'TOPRIGHT', 0, -HOURS_TOP)
    plot:SetHeight(HOURS_HEIGHT)
    local axis = {}
    for i, hour in ipairs{0, 6, 12, 18, 23} do
        local label = gui.label(body, gui.font_size.small)
        gui.text_color(label, tp.color.gray)
        label:SetText(item_facts.hour_text(hour))
        axis[i] = {label = label, hour = hour}
    end
    local say = wide(gui.label(body, gui.font_size.small), hours_box)
    say:SetPoint('TOPLEFT', body, 'TOPLEFT', 0, -(HOURS_TOP + HOURS_HEIGHT + HOURS_AXIS))
    say:SetJustifyH('LEFT')
    say:SetWordWrap(true)
    -- the hours along the foot, each under its bar (the last at the right edge), by the section's width
    function hours_box.place_axis()
        local width = hours_box.tp_width or TEXT_WIDTH
        for _, mark in ipairs(axis) do
            mark.label:ClearAllPoints()
            if mark.hour == 23 then
                mark.label:SetPoint('TOPRIGHT', body, 'TOPRIGHT', 0, -(HOURS_TOP + HOURS_HEIGHT + 2))
            else
                mark.label:SetPoint('TOPLEFT', body, 'TOPLEFT', mark.hour / 24 * width, -(HOURS_TOP + HOURS_HEIGHT + 2))
            end
        end
    end
    hours_box.place_axis()
    hours_box.most, hours_box.range, hours_box.plot, hours_box.say = most, range, plot, say
    M.hours_plot, M.hours_say = plot, say
end

-- Ways it pays: a line per way
local ways_box = section('Ways it pays', 'ways', function()
    return 'Ways it pays', {'Every way this item pays at its price, the best first: what each brings after its cut, less the price. The deal is judged by the best way ticked in Show.'}
end)
help_rows(ways_box, WAY_ROWS, 0)
M.ways_box = ways_box

-- Your scans: the past days of the player's own scans, with what they add up to beside the title; under the table a line
-- on how far they can be trusted (days_verdict) when the deal rests on them and they are thin, else in the head's tip
local days_box = section('Your scans', 'scans', function()
    return 'Your scans', {
        'The lowest price your own scans saw on each past day, and how many were listed. Their usual price is beside the title.',
        details_record and (judge.days_verdict(judge.days(details_record))) or nil,
    }
end)
do
    days_usual = days_box.beside
    local box = CreateFrame('Frame', nil, days_box.body)
    box:SetPoint('TOPLEFT', 0, 0)
    box:SetPoint('TOPRIGHT', 0, 0)
    days_box.table = box
    M.days_listing = simple_listing.new(box, true)
    days_listing.spare_wheel = scroll_by
    -- (right, as every time, money and count: the final critique; Day and Listed were centred)
    days_listing:SetColInfo{
        {name='Day', width=.38, align='RIGHT'},
        {name='Lowest price', width=.4, align='RIGHT'},
        {name='Listed', width=.22, align='RIGHT'},
    }
    verdict_label = gui.label(days_box.body, gui.font_size.small)
    verdict_label:SetPoint('TOPLEFT', box, 'BOTTOMLEFT', 0, -3)
    wide(verdict_label, days_box)
    verdict_label:SetJustifyH('LEFT')
    verdict_label:SetWordWrap(true)
    M.verdict_label = verdict_label
end
M.now_box, M.days_box = now_box, days_box

-- How the parts stand (0.10): rows, each of columns, each column the parts under one another. Docked, one column; at
-- full size (item 5) the item across the top, then the parts flowing in three columns, then the price chart two columns
-- wide beside the best hours. A part not shown (a section with nothing to say, the hours of an item none are known of)
-- takes no room. A column's span is of three.
-- A row that flows (flow, its parts in reading order; spans, its three columns'): the parts cut into the three columns,
-- in order, where the tallest column is least, the first column holding at least up to first (what you do with it stays
-- at the left, under the verdict). Until 2026-12-03 each column held the same parts whatever their heights: For sale
-- now, Prices and Your scans one under another in the middle, two short columns beside them (the owner, in game: "it
-- uses a lot of space in the middle column but almost nothing in the first and third column, try to balance it better").
M.FLOW = {'tag', 'sum', 'action', 'trust', 'now', 'prices', 'ways', 'scans'}
LAYOUTS = {
    docked = {{{span = 3, 'item', 'tag', 'sum', 'action', 'trust', 'now', 'prices', 'chart', 'hours', 'ways', 'scans'}}},
    full = {
        {{span = 3, 'item'}},
        {flow = FLOW, first = 'action', spans = {1, 1, 1}},
        {{span = 2, 'chart'}, {span = 1, 'hours'}},
    },
}
-- Where a flowing row's parts are cut into its three columns: the last of the first column and of the second (each
-- part's height in heights, 0 for one not shown; a column's parts a GAP apart), the tallest column the least it can be,
-- the first holding at least up to first_at; the earlier cuts on a tie.
function M.flow_cuts(heights, first_at)
    local n = #heights
    local function tall(a, b)
        local h = 0
        for i = a, b do
            if heights[i] > 0 then h = h + heights[i] + GAP end
        end
        return h
    end
    local best, cut1, cut2 = nil, n, n
    for i = max(first_at, 1), n do
        for j = i, n do
            local most = max(tall(1, i), tall(i + 1, j), tall(j + 1, n))
            if not best or most < best then best, cut1, cut2 = most, i, j end
        end
    end
    return cut1, cut2
end
-- the gap between two columns at full size, with a hairline down its middle (place_text)
COLUMN_GAP = 2 * gui.GROUP_GAP
-- a column's width at full size: its span of three in the sheet's room inside its padding, with the gaps it spans
function M.column_width(span, details_width)
    local inner = details_width - 2 * LEFT
    if span >= 3 then return inner end
    return floor((inner - 2 * COLUMN_GAP) / 3 * span + COLUMN_GAP * (span - 1))
end
local parts, column_rules = {}, {}
parts.item, parts.tag, parts.sum, parts.action, parts.trust, parts.now = item_box, tag_box, sum_box, action_box, trust_box, now_box
parts.prices, parts.chart, parts.hours, parts.ways, parts.scans = prices_box, chart_box, hours_box, ways_box, days_box
M.parts = parts

-- The parts in their places, as high as what they hold; a folded section its head alone. listed, days: how many rows the
-- two tables have (kept, for when the window's height changes).
local placed = {}
local text_height = 0
local function place_text(listed, days)
    placed.listed, placed.days = listed or placed.listed or 0, days or placed.days or 0
    listed, days = placed.listed, placed.days
    local has_word = (tag_word:GetText() or '') ~= ''
    local room = details:GetHeight() or 0
    local day_rows = min(days, TABLE_ROWS)
    -- a section's height: its head, and its body unless folded (0: not shown). While folded its answer stands at its
    -- head's right, in place of what stands there while it is open.
    local function folded_or(box, body)
        local shut = folded(box.key)
        box.head:set_folded(shut)
        if shut then box.body:Hide() else box.body:Show(); box.body:SetHeight(max(1, body)) end
        local answer = shut and box.answer_text or ''
        box.answer:SetText(answer)
        if answer ~= '' then box.answer:Show() else box.answer:Hide() end
        for _, region in ipairs(box.open_only) do
            if shut then region:Hide() else region:Show() end
        end
        return TITLE_HEIGHT + (shut and 0 or body)
    end
    local now_rows = max(1, min(listed, TABLE_ROWS))
    -- each part's height for the room it has (now_rows: For sale now's rows, more where there is room to spare)
    local height_of = {
        item = function() return (item_name:GetText() or '') ~= '' and ITEM_HEIGHT or 0 end,
        tag = function()
            local tag = (has_word and TAG_LINE or 0) + label_height(tag_label)
            if label_height(tag_reason) > 0 then
                tag = tag + 3 + label_height(tag_reason)
            end
            return tag
        end,
        sum = function() return sum_box.used > 0 and sum_box.used * HELP_ROW or 0 end,
        action = function()
            local frame, height = action_of(shown_host)
            return frame and height and height() or 0
        end,
        trust = function() return trust_box.used > 0 and folded_or(trust_box, (trust_box.share_only and 0 or SCALE_HEIGHT) + trust_box.used * HELP_ROW) or 0 end,
        now = function() return folded_or(now_box, simple_listing.light_height(now_rows) + wall_room()) end,
        prices = function()
            local head = prices_box.head_row:IsShown()
            return folded_or(prices_box, prices_box.used > 0 and ((head and HELP_ROW or 0) + prices_box.used * HELP_ROW)
                or max(ROW_HEIGHT, label_height(prices_label)))
        end,
        chart = function() return chart_box.wanted and folded_or(chart_box, CHART_LEGEND + 4 + CHART_HEIGHT) or 0 end,
        hours = function()
            return hours_box.wanted and folded_or(hours_box, HOURS_TOP + HOURS_HEIGHT + HOURS_AXIS + label_height(hours_box.say)) or 0
        end,
        ways = function() return ways_box.used > 0 and folded_or(ways_box, ways_box.used * HELP_ROW) or 0 end,
        scans = function()
            return day_rows > 0 and folded_or(days_box, simple_listing.light_height(day_rows)
                + (label_height(verdict_label) > 0 and 3 + label_height(verdict_label) or 0)) or 0
        end,
    }
    -- the gap under a part: the verdict sits close over its sum
    local function gap_after(key, heights)
        return (key == 'tag' and (heights.sum or 0) > 0 or key == 'sum' and (heights.action or 0) > 0) and 6 or GAP
    end
    -- (a tab may lay its full size out its own way: Sell, its form's column wider)
    local layout = size == 'full' and shown_host and shown_host.layout or LAYOUTS[size] or LAYOUTS.docked
    local inner = details_width - 2 * LEFT
    -- (beside other columns, For sale now lists up to NOW_ROWS_MOST: its height is known before the parts are cut)
    if size ~= 'docked' and listed > now_rows then
        now_rows = min(listed, NOW_ROWS_MOST)
    end
    -- A flowing row's columns (FLOW): each part measured at the width it would stand at (the first column's for those
    -- up to first, the others' for the rest), then the two cuts that make the tallest column least, the earlier on a tie.
    local function flow(row)
        local keys, spans = row.flow, row.spans
        local first_at = 0
        for i, key in ipairs(keys) do
            if key == row.first then first_at = i end
        end
        local heights = {}
        for i, key in ipairs(keys) do
            local width = column_width(spans[i <= first_at and 1 or 2], details_width)
            parts[key]:SetWidth(width)
            fit_width(parts[key], width)
            heights[i] = height_of[key]()
        end
        local cut1, cut2 = flow_cuts(heights, first_at)
        local columns = {{span = spans[1]}, {span = spans[2]}, {span = spans[3]}}
        for i, key in ipairs(keys) do
            tinsert(columns[i <= cut1 and 1 or i <= cut2 and 2 or 3], key)
        end
        return columns
    end
    local y, total = -8, 8
    local rules_used = 0
    for _, laid in ipairs(layout) do
        local row = laid.flow and flow(laid) or laid
        local x, row_height = 0, 0
        for c, column in ipairs(row) do
            local width = #row == 1 and inner or column_width(column.span, details_width)
            -- the parts' widths first: what wraps is measured at its width
            for _, key in ipairs(column) do
                local part = parts[key]
                part:SetWidth(width)
                fit_width(part, width)
            end
            hours_box.place_axis()
            local heights, column_height = {}, 0
            for _, key in ipairs(column) do
                heights[key] = height_of[key]()
            end
            -- For sale now: five rows when it has them (one line of room when it has none), and more of what is listed
            -- while the room has some to spare (docked: the panel's height, less the other parts)
            if heights.now and size == 'docked' then
                local others = 8
                for _, key in ipairs(column) do
                    if key ~= 'now' and heights[key] > 0 then others = others + heights[key] + gap_after(key, heights) end
                end
                local spare = room - (others + TITLE_HEIGHT + simple_listing.light_height(now_rows) + wall_room() + GAP)
                if spare > 0 and listed > now_rows then
                    now_rows = min(listed, NOW_ROWS_MOST, now_rows + floor(spare / ROW_HEIGHT))
                    heights.now = height_of.now()
                end
            elseif heights.now and listed > now_rows then
                now_rows = min(listed, NOW_ROWS_MOST)
                heights.now = height_of.now()
            end
            now_box.table:SetHeight(simple_listing.light_height(now_rows))
            if heights.scans and heights.scans > 0 then
                days_box.table:SetHeight(simple_listing.light_height(day_rows))
            end
            for _, key in ipairs(column) do
                local part, height = parts[key], heights[key]
                if height > 0 then
                    part:ClearAllPoints()
                    part:SetPoint('TOPLEFT', canvas, 'TOPLEFT', LEFT + x, y - column_height)
                    part:SetHeight(height)
                    part:Show()
                    column_height = column_height + height + gap_after(key, heights)
                else
                    part:Hide()
                end
            end
            row_height = max(row_height, column_height)
            -- a hairline between two columns, down the row
            if c > 1 and column_height > 0 then
                rules_used = rules_used + 1
                local rule = column_rules[rules_used]
                if not rule then
                    rule = canvas:CreateTexture(nil, 'BORDER')
                    gui.texture_color(rule, tp.color.rule)
                    gui.hairline(rule, 'width')
                    column_rules[rules_used] = rule
                end
                rule:ClearAllPoints()
                rule:SetPoint('TOPLEFT', canvas, 'TOPLEFT', LEFT + x - COLUMN_GAP / 2, y)
                rule:SetHeight(max(1, column_height - GAP))
                rule:Show()
            end
            x = x + width + COLUMN_GAP
        end
        if row_height > 0 then
            y = y - row_height
            total = total + row_height
        end
    end
    for i = rules_used + 1, #column_rules do
        column_rules[i]:Hide()
    end
    tag_label:ClearAllPoints()
    tag_label:SetPoint('TOPLEFT', 0, has_word and -TAG_LINE or 0)
    text_height = total
    placed.now_rows, placed.day_rows = now_rows, day_rows
    -- the canvas as high as its parts; the sheet scrolls when that is more than its room
    canvas:SetHeight(max(total, 1))
    scroll_total, scroll_room = total, max(room, 0)
    scroll_to(scrolled)
    trust_scale:place(trust_scale.score)
end
-- for tests: how many rows the two tables were given room for
function M.table_rows() return placed.now_rows, placed.day_rows end
function M.text_height()
    return text_height
end
function layout_details()
    place_text()
end
M.layout_details = layout_details
details:SetScript('OnSizeChanged', layout_details)
details:SetScript('OnShow', layout_details)





-- how many rows For sale now shows (update_details), for its words when it has none (now_state)
local now_count = 0

-- the chart drawn again only when what it shows changed: the item, the range, the data read (force: now)
local chart_for
-- the price chart's answer: the latest price a day at each house, "11s 98c Normal AH · 39s 71c Blackwater AH"
function chart_answer(record)
    local spec = chart_spec(record, chart_range())
    local said_ = {}
    for _, one in ipairs(spec and spec.series or empty) do
        local last
        for i = spec.n, 1, -1 do
            if one.prices[i] then last = one.prices[i] break end
        end
        if last then
            tinsert(said_, money.to_short(ceil(last), tp.color.text.enabled) .. tp.color.gray(' ' .. one.name))
        end
    end
    return table.concat(said_, tp.color.gray(' · '))
end

-- the best hours in words, under their chart: when posts sell best and how long until then, the dearest hour, and the
-- cheapest hours to buy where they tell. Your scans' hours too few to tell (0.10): what will tell them, and how far they are.
SCAN_HOURS_WORDS = 'Scan at different hours to learn the best time.'
function M.few_scan_hours(hours)
    return hours.source == 'scans' and (hours.known or 0) < item_facts.MIN_HOURS
end
function hours_words(record, hours)
    if few_scan_hours(hours) then
        return tp.color.gray(SCAN_HOURS_WORDS .. format(' Your scans have seen %d of the 24 hours.', hours.known or 0))
    end
    local of = {key = record.price_key or record.item_key, item_id = record.item_id}
    local text = item_facts.post_time_text(of) or tp.color.gray(hours.thin and 'Best hours: too few days yet.' or 'Best hours: none stands out.')
    if hours.peak then
        text = text .. tp.color.gray(' Dearest around ' .. item_facts.hour_text(hours.peak) .. '.')
    end
    local cheap, under = item_facts.buy_hours(of)
    if cheap then
        text = text .. tp.color.gray(format(' Cheapest to buy %s, %d%% under.', cheap, under))
    end
    return text
end

-- the best hours drawn again only when what they show changed: the item, the hours read (our data's file, your scans'
-- line), the hour (force: now)
local hours_for
function M.update_hours(force)
    local record, hours = details_record, hours_box.hours
    if not record or not hours or folded('hours') then
        return
    end
    local now = tonumber(date('%H'))
    local stamp = tostring(record) .. ':' .. hours.source .. ':' .. tostring(hours.version) .. ':' .. now
    if not force and stamp == hours_for then
        return
    end
    hours_for = stamp
    local bars, line, lit, most = {}, {}, {}, 0
    if hours.from then
        for i = 0, item_facts.WINDOW - 1 do lit[(hours.from + i) % 24 + 1] = true end
    end
    for i = 1, 24 do
        bars[i], line[i] = hours.units[i] or nil, hours.prices[i] or nil
        most = max(most, hours.units[i] or 0)
    end
    local plot = hours_box.plot
    plot:draw{n = 24, bars = bars, lit = lit, line = line, mark = now + 1}
    local drawn = plot.drawn or empty
    local function short(amount) return money.to_short(ceil(amount), tp.color.text.enabled) end
    hours_box.most:SetText(tp.color.gray('bars: up to ' .. tp.round(most) .. ' listed'))
    hours_box.range:SetText(drawn.low and (tp.color.gray('price ') .. short(drawn.low) .. (drawn.high ~= drawn.low and tp.color.gray(' to ') .. short(drawn.high) or '')) or '')
end

function M.update_chart(force)
    local record = details_record
    if not record or not chart_box.wanted or folded('chart') then
        return
    end
    local range = chart_range()
    local stamp = tostring(record) .. ':' .. range .. ':' .. market.generation() .. ':' .. history.today()
    if not force and stamp == chart_for then
        return
    end
    chart_for = stamp
    chart_box.range:light()
    local spec = chart_spec(record, range)
    chart_box.bars, chart_box.paid = false, false
    for _, one in ipairs(spec and spec.series or empty) do
        if one.sold then chart_box.bars = true end
        if one.paid then chart_box.paid = true end
    end
    -- (both houses always, 0.10.1: Blackwater's "none known" where nothing knows its days)
    local there = spec and spec.series[2]
    chart_box.legend.there:SetText(there and (outcomes.house_words('neutral') .. (there.none_known and tp.color.gray(' none known') or '')) or '')
    if there then chart_box.legend.there_swatch:Show() else chart_box.legend.there_swatch:Hide() end
    chart_box.plot:draw(spec or {n = 0})
end


-- fill the panel from a deal (the selected one when none is given)
function M.update_details(record)
    record = record or details_record
    if not record then
        return
    end
    if record ~= details_record then
        scroll_to(0) -- another item: from its top
    end
    details_record = record
    -- the item itself, on top
    local quality_color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[record.quality or 1]
    item_icon.texture:SetTexture(record.texture)
    item_icon.link = record.link
    item_name:SetText(record.name or '')
    if quality_color then
        item_name:SetTextColor(quality_color.r, quality_color.g, quality_color.b)
    end
    item_line:SetText(shown_host and shown_host.item_line and shown_host.item_line(record) or item_line_text(record))
    -- each price as a percent of what the deal was compared with (the table's Compared to column),
    -- so the marked row reads the same as the deal's Why
    local usual = judge.compared(record) or record.deal_history
    local basis = judge.basis(record)
    local listed = judge.listings(record)
    -- the tab's own post to be (Sell: how many at your price), among the listings where its price puts it
    local pending = shown_host and shown_host.pending and shown_host.pending(record)
    if pending and pending.price and pending.price > 0 then
        local rows = {}
        local put = false
        for _, row in ipairs(listed) do
            if not put and pending.price <= row.price then
                tinsert(rows, {price = pending.price, units = pending.units, own = pending.units, pending = true, deal = true})
                put = true
            end
            tinsert(rows, row)
        end
        if not put then
            tinsert(rows, {price = pending.price, units = pending.units, own = pending.units, pending = true, deal = true})
        end
        listed = rows
    end
    -- the most at one price (its bar the longest, its row named under the table), and the time left most rows have
    local most, wall, kinds, times, common = 0, nil, 0, {}, nil
    for _, row in ipairs(listed) do
        if not row.pending then
            if row.units > most then most, wall = row.units, row end
            if row.duration then
                if not times[row.duration] then kinds = kinds + 1 end
                times[row.duration] = (times[row.duration] or 0) + 1
                if not common or times[row.duration] > times[common] then common = row.duration end
            end
        end
    end
    local timed = kinds > 1
    set_now_columns(basis, timed)
    now_wall:SetText(wall and #listed > 1 and (tp.color.gray('Most at one price: ') .. tp.color.text.enabled(item_facts.units_text(wall.units)
        .. tp.color.gray(' at ') .. coins(wall.price))) or '')
    local data = {}
    for _, row in ipairs(listed) do
        -- units for sale at this price, the player's own in the mark every table has for them: brackets
        -- (gui/auction_listing.lua's For sale, the Sell tab's list; green here until 2026-11-26, then yellow
        -- until the second critique)
        local units = tostring(row.units)
        if row.own >= row.units then
            units = '(' .. units .. ')'
        elseif row.own > 0 then
            units = units .. ' (' .. row.own .. ')'
        end
        local cols = {
            {value = units, bar = most > 0 and min(1, row.units / most) or nil},
            {value = coins(row.price)},
            -- (on the seller's scale where the tab sells, Sell: caution far from usual either way)
            {value = row.pending and tp.color.accent.text('yours') or usual and usual > 0
                and gui.percentage_historical(tp.round(100 * row.price / usual), nil, shown_host and shown_host.seller) or MISSING},
        }
        if timed then
            cols[4] = {value = row.duration and row.duration ~= common and al.time_left(row.duration) or ''}
        end
        tinsert(data, {cols = cols, row = row})
    end
    now_listing:SetData(data)
    local listed_rows = #data
    now_count = listed_rows
    -- your own scans: the past days only (today's price is the listing itself)
    local days = judge.days(record)
    data = {}
    for _, day in ipairs(days) do
        if day.age > 0 then
            tinsert(data, {
                cols = {
                    {value = history.age_text(day.age)},
                    {value = coins(day.price)},
                    {value = day.units and tostring(day.units) or MISSING},
                },
                day = day,
            })
        end
    end
    days_listing:SetData(data)
    local day_rows = #data
    -- your scans' usual price: what these days add up to. "your", since with our data the Sniper
    -- may not go by it (and "usual 6g 80s" beside a deal measured against 76s read as a mistake). "their usual" since
    -- 2026-12-01, when it was moved toward the days' trend (core/history.lua, compute_value): "their middle" until then
    local own = history.own_value(record.price_key or record.item_key)
    days_usual:SetText(own and own > 0 and (tp.color.gray('their usual ') .. money.to_short(ceil(own), tp.color.text.enabled)) or '')
    local text, kind = judge.days_verdict(days)
    -- under the table only as a warning, when the deal was measured against these days and they are thin; else it is
    -- said in the head's tip (2026-12-02: the panel says less, its tooltips the rest)
    local own_basis = basis == 'usual' and (record.deal_source == nil or record.deal_source == 'scan') -- Trade Prince: your own scans
    verdict_label:SetText((kind ~= 'ok' and own_basis) and tp.color.orange(text) or '')
    -- the prices under their house's name, with Blackwater's beside them where anything knows it there
    local rows, two = price_rows(record)
    prices_box.fill(rows)
    local headed = rows and #rows > 0
    if headed then prices_box.head_row:Show() else prices_box.head_row:Hide() end
    local there_head = prices_box.head_row.there
    if two then there_head:Show() there_head.swatch:Show() else there_head:Hide() there_head.swatch:Hide() end
    local column = min(PRICE_COLUMN_MOST, floor((TEXT_WIDTH - PRICE_NAME_ROOM) / 2))
    for i, row in ipairs(prices_box.rows) do
        row:ClearAllPoints()
        row:SetPoint('TOPLEFT', prices_box.body, 'TOPLEFT', -4, -((headed and 1 or 0) + i - 1) * HELP_ROW)
        row:SetPoint('TOPRIGHT', prices_box.body, 'TOPRIGHT', 4, -((headed and 1 or 0) + i - 1) * HELP_ROW)
        row.value:ClearAllPoints()
        row.value:SetPoint('RIGHT', row, 'RIGHT', two and -(4 + column + gui.GAP) or -4, 0)
        if two then row.there:Show() else row.there:Hide() end
        row:bound()
        local data_row = rows and rows[i]
        -- a price the tab takes on a click (the Sell host's price_click: post at the usual price, as its price list's
        -- usual row did until 0.10), said in its tip
        local take = shown_host and shown_host.price_click and data_row and data_row.amount
        row.click = take and function() shown_host.price_click(data_row) end or nil
        if data_row then
            local tip = data_row.tip
            if take and tip then
                local lines = {}
                for _, line in ipairs(tip[2]) do tinsert(lines, line) end
                tinsert(lines, tp.color.accent.text(shown_host.price_click_words))
                tip = {tip[1], lines}
            end
            row:set(data_row[1], data_row[2], tip, data_row.there, data_row.mark)
        end
    end
    if headed then
        -- (over each column: the normal house's alone at the right, as its figures are)
        local head = prices_box.head_row
        head.here:ClearAllPoints()
        head.here:SetPoint('RIGHT', head, 'RIGHT', two and -(column + gui.GAP) or 0, 0)
        head.there:ClearAllPoints()
        head.there:SetPoint('RIGHT', head, 'RIGHT', 0, 0)
    end
    prices_label:SetText(rows and '' or tp.color.gray('Nothing is known of its prices yet.'))
    if rows then prices_label:Hide() else prices_label:Show() end
    prices_box.beside:SetText(rows and price_age_text(record) or '')
    -- the verdict. One of the player's own auctions gets none; it gets what stands in its way. A row
    -- without a buyout (another tab's, bid only) gets neither: there is no price to judge.
    local price_each = ceil(record.unit_buyout_price or 0)
    local parts = price_each > 0 and not record.panel_own and judge.parts(record) or nil
    tag_word:SetText(parts and (parts.trust_head or parts.word) or '')
    -- the sum where there is one; else the sentence (an own auction's, a note, why there is no tag)
    local sum = parts and parts.sum
    -- the profit beside the verdict: a lot bought at once by its total, "+93s 96c for 18" (0.10, the mockup the owner
    -- agreed), else of one
    tag_profit:SetText(parts and parts.word and parts.profit and (sum and sum.lot_total and (money.signed(sum.lot_total) .. tp.color.gray(' for ' .. sum.lot))
        or money.signed(parts.profit) .. ((record.deal_lot or 1) > 1 and tp.color.gray(' each') or '')) or '')
    -- (the sum's first line, where it is posted and at what, the one whose source is not plain: its ?)
    if sum and sum[1] then sum[1].mark = true end
    sum_box.fill(sum)
    tag_label:SetText(price_each <= 0 and '' or record.panel_own and own_text(listed, price_each) or parts and not sum and (parts.note or parts.basis or '') or '')
    -- Trust, in a section of its own: a short line for how it sells, each doubt and the expected profit; with no Trust
    -- to explain (no sale figures, a deal that does not pay) a reason stays under the verdict
    local explained = parts and parts.trust_rows and #parts.trust_rows > 0
    tag_reason:SetText(parts and not explained and parts.reason or '')
    -- (0.10, item 10) a price you set, on the Sell tab or for your own auction: Trust answers it only once the
    -- calibration shows the rule holds for a posting; until then the section says the share that sells, without the
    -- scale (it would read as Trust), its rows from the section's top
    local share = not explained and (shown_host and shown_host.seller or record.panel_own) and item_facts.share_row(record) or nil
    trust_box.share_only = share ~= nil
    -- (headed Trust over the share alone until 2026-12-03, a Trust without its scale: the owner, of an auction's sheet in
    -- game, "I don't see the trust bars". The share's own name, Sells, heads it now.)
    trust_box.title:SetText(share and 'Sells' or 'Trust')
    trust_box.fill(explained and parts.trust_rows or share and {share} or nil)
    for i, row in ipairs(trust_box.rows) do
        local y = -(share and 0 or SCALE_HEIGHT) - (i - 1) * HELP_ROW
        row:SetPoint('TOPLEFT', trust_box.body, 'TOPLEFT', -4, y)
        row:SetPoint('TOPRIGHT', trust_box.body, 'TOPRIGHT', 4, y)
    end
    if share then trust_scale:Hide() else trust_scale:Show() end
    trust_scale:place(explained and parts.trust_score or nil)
    -- every way it pays, when there is more than one
    local ways = shown_host and shown_host.ways and shown_host.ways(record) or price_each > 0 and not record.panel_own and judge.ways(record) or nil
    local way_data
    if ways then
        way_data = {}
        for i, way in ipairs(ways) do
            way_data[i] = {way.name .. (way.note and tp.color.trivial('  ' .. way.note) or ''), way.plain and coins(way.amount) or money.signed(way.amount), tip = way.tip}
        end
    end
    ways_box.fill(way_data)
    -- the chart and the best hours: for an item, whatever the row (the hours where our data or your scans have some)
    local item = type(record.item_id) == 'number'
    chart_box.wanted = item
    local hours = item and item_facts.post_hours{key = record.price_key or record.item_key, item_id = record.item_id} or nil
    hours_box.hours, hours_box.wanted = hours, hours ~= nil
    hours_box.say:SetText(hours and hours_words(record, hours) or '')
    -- what each section's head says while it is folded
    local top = listed[1]
    trust_box.answer_text = explained and (parts.trust_head or parts.word) or share and ('sells ' .. share[2]) or ''
    now_box.answer_text = top and (top.units .. tp.color.gray(' at ') .. coins(top.price)) or now_state(record, 0)
    prices_box.answer_text = rows and rows[1] and (tp.color.gray(rows[1][1] .. ' ') .. rows[1][2]) or ''
    chart_box.answer_text = item and chart_answer(record) or ''
    hours_box.answer_text = hours and (hours.from and item_facts.run_text(hours.from, hours.to) or few_scan_hours(hours) and 'too few hours yet'
        or hours.thin and 'too few days yet' or 'none stands out') or ''
    ways_box.answer_text = ways and ways[1] and (ways[1].name .. ' ' .. (ways[1].plain and coins(ways[1].amount) or money.signed(ways[1].amount)) .. (#ways > 1 and tp.color.gray(', the best of ' .. #ways) or '')) or ''
    days_box.answer_text = days_usual:GetText() or ''
    place_text(listed_rows, day_rows)
    update_chart()
    update_hours()
    last_age, last_now = nil, nil
    update_details_age()
end

-- For sale now's words while it has no rows: "Reading what is listed..." while a read is on its way (another
-- tab's, gui/sidebar.lua's panel_reading, or the Deals tab's own Refresh), "None listed now" after a read that
-- found none, "Not read: Refresh" before any read; '' with rows. Fixed words: asked a few times a second
-- (update_details_age). (2026-11-30) With the auction house closed (Results opens anywhere) nothing is read:
-- "Needs the auction house", unless a read before found none.
NOW_WORDS = {reading = 'Reading what is listed...', none = 'None listed now', unread = 'Not read: Refresh', closed = 'Needs the auction house'}
function M.now_state(record, rows)
    if rows > 0 then
        return ''
    elseif not tp.house_open() then
        return record.deal_listings_at and NOW_WORDS.none or NOW_WORDS.closed
    elseif record.panel_reading or judge.reading and judge.reading(record) then -- (the Deals tab's own read: its reread_deal)
        return NOW_WORDS.reading
    elseif record.deal_listings_at then
        return NOW_WORDS.none
    end
    return NOW_WORDS.unread
end

-- "read 12s ago" keeps counting (once a second, from update); only written when it changes
function M.update_details_age()
    if not details_record or not details:IsShown() then
        return
    end
    local at = details_record.deal_listings_at
    -- Trade Prince: panel_reading while a read asked for from another tab is on its way (gui/sidebar.lua)
    local open = tp.house_open()
    local text = details_record.panel_reading and open and 'reading...' or at and ('read ' .. item_facts.ago(at)) or ''
    if text ~= last_age then
        last_age = text
        now_age:SetText(tp.color.label.enabled(text))
    end
    -- (Refresh reads the auction house: faded while it is closed; Enable and Disable redraw only on a change, gui.link)
    if open then refresh_button:Enable() else refresh_button:Disable() end
    -- For sale now's words while it is empty: they follow the read as "read 12s ago" does
    local words = now_state(details_record, now_count)
    if words ~= last_now then
        last_now = words
        now_empty:SetText(words)
    end
end

-- There is one sheet, and it sits in the tab that showed it last. A host (a tab showing it) says where that is:
--   parent   the frame it is put in, at its right edge
--   bottom   the gap left under it
--   shrink   called with the width the tab's table gives up, 0 to take it back
--   refresh  called with the record shown when Refresh is pressed
-- (shown_host: declared at the top, as the layout reads it)

function M.details_host()
    return shown_host
end

-- the record the panel is filled from, while it is shown
function M.details_record()
    return details:IsShown() and details_record or nil
end
local function shown_record()
    return details:IsShown() and details_record or nil
end

-- For one of the player's own auctions (the Auctions tab): what stands between it and a buyer.
-- rows: what is listed (deal_listings); price: the auction's own, per item.
function M.own_text(rows, price)
    if #rows == 0 then
        return ''
    end
    local cheaper, lowest = 0, nil
    for _, row in ipairs(rows) do
        if row.price < price and row.units > row.own then
            cheaper = cheaper + row.units - row.own
            lowest = lowest and min(lowest, row.price) or row.price
        end
    end
    -- (a state in words, white: it was green until 2026-11-26's polish, and green is money made)
    if cheaper == 0 then
        return tp.color.text.enabled('Yours is the cheapest listed.')
    end
    return tp.color.orange(cheaper .. ' listed under your price') .. tp.color.label.enabled(', from ') .. coins(lowest) .. tp.color.label.enabled('.')
end

-- shown and hidden only when the selection changes (never per frame). new_host: the tab showing it.
function M.show_details(record, new_host)
    -- (opening: not shown, or shown for another tab; a host that opens it docked does so then, whatever size is kept)
    local opening = new_host ~= shown_host or not details:IsShown()
    if new_host ~= shown_host or details:GetParent() ~= new_host.parent then
        -- the tab it was in gets its table's width back, and its columns
        if details:IsShown() and shown_host then
            details:Hide()
            shown_host.shrink(0)
        end
        if shown_host and shown_host ~= new_host then
            local list = shown_host.list
            if type(list) == 'function' then list = list() end
            if list and list.SetOnly then list:SetOnly(nil) end
        end
        shown_host = new_host
        details:SetParent(new_host.parent)
        details:ClearAllPoints()
        details:SetPoint('TOPRIGHT', new_host.parent, 'TOPRIGHT', 0, 0)
        details:SetPoint('BOTTOMRIGHT', new_host.parent, 'BOTTOMRIGHT', 0, new_host.bottom or 0)
    end
    details_record = record
    -- the size kept for the account; a tab's own (Sell: full); docked as it opens on a tab whose page gives it little
    -- room (Professions: the owner, 2026-12-03, "should always open it in the slim / compacted state, the expanded state
    -- takes up too much space"), then the size it was given there until it closes
    local wanted = new_host.fixed_size or new_host.opens_docked and (opening and 'docked' or size) or saved_size()
    if size ~= wanted then
        set_size(wanted, new_host.fixed_size ~= nil or new_host.opens_docked)
    end
    fit_list(new_host)
    fit_details_width()
    place_action(new_host)
    if not details:IsShown() then
        size_pane()
        shown_host.shrink(details_width)
        details:Show()
    end
    place_links()
    update_details(record)
end
-- the buy controls' height changed (a trade good's quantities, a note alone): the parts laid out again
buy_bar.on_height_change(function()
    if details:IsShown() then layout_details() end
end)

-- A tab whose table is a panel of its own shows the panel in a pane of its own (gui/sidebar.lua, pane_host: a
-- host with a top), made DETAILS_WIDTH wide: it is as wide as the panel now. (The Deals tab's own and the
-- Search tab's put it in the table's frame, whose width is the table's.)
function M.size_pane()
    if shown_host and shown_host.top and shown_host.parent then
        shown_host.parent:SetWidth(details_width)
    end
end

-- The panel's width for the window's content now (panel_width), and all that is as wide with it: the panel,
-- its canvas, its sections and words (wide), the pane it is in and the table beside it, which gives up that
-- much. Only when it changed: the content's size changes (below) and the panel shows (show_details).
-- The list beside the sheet at full size: the item and the column that decides, a quarter of the content or so
FULL_LIST_LEAST, FULL_LIST_MOST, FULL_LIST_SHARE = 260, 380, .26
function M.full_list_width(room)
    return floor(max(FULL_LIST_LEAST, min(FULL_LIST_MOST, (room or 0) * FULL_LIST_SHARE)) + .5)
end
function M.fit_details_width()
    local room = tp.frame.content:GetWidth() or 0
    -- (a tab with a width of its own for the sheet gives it: Sell, beside its bag list)
    local own = shown_host and shown_host.width
    local width = own and own(room) or size == 'full' and max(DETAILS_WIDTH, room - full_list_width(room) - gui.GAP) or panel_width(room)
    if width == details_width then
        return
    end
    M.details_width = width
    M.TEXT_WIDTH = width - 2 * LEFT
    details:SetWidth(width)
    canvas:SetWidth(width)
    -- (docked, every part as wide as the sheet's words; at full size place_text fits each to its column)
    for _, kept in ipairs(wide_regions) do
        kept.region:SetWidth(TEXT_WIDTH)
        kept.region.tp_width = TEXT_WIDTH
    end
    if details:IsShown() and shown_host then
        size_pane()
        shown_host.shrink(width)
        layout_details()
    end
end
do
    -- (a plain frame over the content, measured: the shared content frame is not hooked, as on Results)
    local room = CreateFrame('Frame', nil, tp.frame)
    room:SetAllPoints(tp.frame.content)
    room:SetScript('OnSizeChanged', function() fit_details_width() end)
    M.details_room = room
end

-- A tab's links in the item's row (set_links): shown while that tab shows the sheet. The item's name and the line
-- under it end a GAP before them while they show, else at the row's right. Touched only when the sheet shows, the tab
-- showing it changes or what a link says does (the Deals tab's ignored count).
function M.place_links()
    local mine = links_of[shown_host]
    for host, kept in pairs(links_of) do
        if host ~= shown_host then
            kept.top:Hide()
            if kept.under then kept.under:Hide() end
        end
    end
    local all = mine and mine.under and mine.under.wanted
    if mine then
        mine.top:Show()
        if mine.under then
            if all then mine.under:Show() else mine.under:Hide() end
        end
    end
    local last = all and mine.under or mine and mine.top
    item_line:SetPoint('RIGHT', last or item_box, last and 'LEFT' or 'RIGHT', last and -gui.GAP or 0, 0)
    -- a tab that holds the sheet at one size (Sell: full, an item always chosen) has neither its size mark nor its cross
    local fixed = shown_host and shown_host.fixed_size
    if fixed then size_mark:Hide(); close_mark:Hide() else size_mark:Show(); close_mark:Show() end
    item_name:SetPoint('RIGHT', fixed and item_box or size_mark, fixed and 'RIGHT' or 'LEFT', fixed and 0 or -gui.GAP, 0)
end

-- The sheet's size: 'docked' or 'full' (size_mark), kept for the account (account_data.sheet_size). At full size the
-- tab's list keeps only its full_columns (a host's: the titles of the item and the column that decides; SetOnly), and
-- gives up the rest of the content's width.
function M.fit_list(host)
    local list = host and host.list
    if type(list) == 'function' then list = list() end
    if list and list.SetOnly then
        list:SetOnly(size == 'full' and host.full_columns or nil)
    end
end
function M.set_size(new, not_kept)
    new = new == 'full' and 'full' or 'docked'
    if tp.account_data and not not_kept then tp.account_data.sheet_size = new == 'full' and 'full' or nil end
    if new == size then
        return
    end
    M.size = new
    size_mark:point(new ~= 'full')
    fit_list(shown_host)
    fit_details_width()
    if details:IsShown() then
        layout_details()
        update_chart(true)
        update_hours(true)
    end
end
-- the size kept for the account, taken up once the saved data is read
function M.saved_size()
    return tp.account_data and tp.account_data.sheet_size == 'full' and 'full' or 'docked'
end

-- of: the host asking. A tab only closes the panel while it is the one showing it.
function M.hide_details(of)
    if of ~= shown_host then
        return
    end
    details_record = nil
    if details:IsShown() then
        details:Hide()
        shown_host.shrink(0)
        -- (the list whole again while no sheet stands beside it)
        local list = shown_host.list
        if type(list) == 'function' then list = list() end
        if list and list.SetOnly then list:SetOnly(nil) end
    end
end

-- the Refresh button: read the item again, the way the tab showing the panel does it
function M.refresh_details()
    if details_record and details:IsShown() and shown_host then
        shown_host.refresh(details_record)
    end
end

-- The hosts: a tab that shows the sheet for its picked row (gui/sidebar.lua until 0.10; the owner, 2026-11-18: "I
-- want to be able to open the sidebar showing For sale now etc. from the auctions and search tab as well";
-- 2026-11-19: "I actually think it should just be universally available on all panels"). A tab registers (M.host,
-- M.pane_host); while it is open, the row picked in it is shown in the sheet: everything listed for the item now,
-- its prices, and what it brings. The Deals tab shows its picked deal itself (tabs/deals/core.lua, update_selection).
--
-- What is listed has to be read from the auction house: one request for the item. It is read when
-- a row is selected and when Refresh is pressed, and never while something else is using the
-- auction house: a search under way, a purchase, the buy bar asking for a price. A new search
-- would stop the one running (core/scan.lua runs one at a time), so the read waits its turn. A
-- read under CACHE_SECONDS old is used again, so going down the rows of one item costs nothing.

CACHE_SECONDS = 30
READ_TRIES = 3

M.hosts = {}
-- what the panel shows for a host of ours: {host, row, subject}. The subject (the Sniper's
-- panel_subject) carries the state of its own read in panel_reading: WAITING for the auction house
-- to be free, READING, or nil.
local picked
local WAITING, READING = 'waiting', 'reading'
local cache = {} -- item key as text -> {rows, at, used}: the reads of the last half minute

-- the row each tab's sheet was closed on by its cross (close_sheet): not shown again until another is picked
local closed = {}

local function key_of(subject)
    if subject.item_search_key then
        return scan.item_key_string(subject.item_search_key)
    elseif subject.panel_query then
        return 'name:' .. tostring(subject.price_key)
    end
end

local function redraw(subject)
    if picked and picked.subject == subject and shown_record() == subject then
        update_details(subject)
    end
end

-- what is listed of a subject now: its rows (item_facts.listing_rows), when they were read and, where the read kept them,
-- the auctions themselves; the subject judged again by them (the judge's listed), as the Deals table judges a deal by
-- what is listed of it (0.11.3: the sheet judged a row once, before any read, by none of it)
function M.set_listed(subject, rows, at, records)
    subject.deal_listings, subject.deal_listings_at, subject.deal_records = rows, at, records
    if judge.listed then
        judge.listed(subject)
    end
end

-- ask for a subject's listings: from the last read when that is recent, else from the auction
-- house when it is free (tick). Not while the auction house is closed (2026-11-30: Results opens anywhere): the
-- panel says so (now_state), and the item is read when it is selected again at the house.
local function want_listings(subject, fresh)
    local key = key_of(subject)
    if not key or not tp.house_open() then
        return
    end
    local last = cache[key]
    if last and not fresh and GetTime() - last.used <= CACHE_SECONDS then
        set_listed(subject, last.rows, last.at, last.records)
        return
    end
    subject.panel_reading, subject.panel_tries = WAITING, 0
end

local function start_read(subject)
    subject.panel_reading = READING
    local read = {}
    scan.start{
        type = 'list',
        quiet = true,
        no_view = true,
        -- a host's own query (Results: the item by name) reads every ending of a gear item: only the
        -- row's own is kept
        queries = {subject.panel_query or {item_keys = {subject.item_search_key}}},
        on_auction = function(auction)
            if not subject.panel_query or auction.price_key == subject.price_key then
                tinsert(read, auction)
            end
        end,
        on_complete = function()
            subject.panel_reading = nil
            set_listed(subject, item_facts.listing_rows(read), time(), read)
            -- reads too old to be used again go, so the cache holds a few items, not a session's
            local now = GetTime()
            for key, last in pairs(cache) do
                if now - last.used > CACHE_SECONDS then
                    cache[key] = nil
                end
            end
            cache[key_of(subject)] = {rows = subject.deal_listings, at = subject.deal_listings_at, records = read, used = now}
            redraw(subject)
        end,
        on_abort = function()
            -- something else needed the auction house: once it is free again, a few times at most
            subject.panel_tries = subject.panel_tries + 1
            if picked and picked.subject == subject and subject.panel_tries < READ_TRIES then
                subject.panel_reading = WAITING
            else
                subject.panel_reading = nil
                redraw(subject)
            end
        end,
    }
end

local function close(host)
    if picked and picked.host == host then
        picked = nil
        hide_details(host)
    end
end

local function show(host, row)
    local subject = judge.subject(row, host.own)
    subject.panel_query = not subject.item_search_key and host.query and host.query(row) or nil
    -- (listings false: the host's own listings are taken at the first tick, even none yet)
    picked = {host = host, row = row, subject = subject, listings = false}
    if not host.listings then
        want_listings(subject)
    end
    show_details(subject, host)
end

-- A row bought with the Buy of a tab that is not the Deals tab (the Search tab's: tabs/search/results.lua), handed to the
-- judge (bought) as the sheet judged it: the subject it shows for that row, judged by what is listed of the item, else the
-- row judged now. quantity: the units bought; paid: what they cost in all; unconfirmed: the house had not answered in time.
function M.bought(record, quantity, paid, unconfirmed)
    if not judge.bought or not record then
        return
    end
    local subject = picked and picked.row == record and picked.subject or judge.subject(record)
    judge.bought(subject, quantity, paid, unconfirmed)
end

-- A host that reads the item's listings itself (Post: it reads them to price the post) gives them to
-- the panel instead of a read of its own: host.listings(row) returns them as the panel keeps them
-- ({price, units, own}, item_facts.listing_rows), or nil while they are being read: the same table while
-- they are the same. Taken over whenever it changes; "read 12s ago" counts from when they came.
-- (a second value, when given, is when they were read: "read 12s ago" counts from then)
local function take_listings(host, subject)
    local rows, at, records = host.listings(picked.row)
    if rows ~= picked.listings then
        picked.listings = rows
        subject.panel_reading = rows == nil and READING or nil
        set_listed(subject, rows, rows and (at or time()) or nil, rows and records or nil)
        redraw(subject)
    end
end

-- A few times a second while the host's tab is open: follow its selection, and start a read that
-- is waiting once the auction house is free.
function M.tick(host)
    -- the Sniper took the panel back, or another tab did
    if picked and picked.host == host and shown_record() ~= picked.subject then
        picked = nil
    end
    local row = host.selection()
    if closed[host.name] and closed[host.name] ~= row then
        closed[host.name] = nil
    end
    if row and closed[host.name] == row then
        row = nil
    end
    if row then
        if not (picked and picked.host == host and picked.row == row) then
            show(host, row)
        end
    else
        close(host)
    end
    if not (picked and picked.host == host) then
        return
    end
    if host.listings then
        take_listings(host, picked.subject)
    end
    -- "read 12s ago" keeps counting here; in the Sniper its own update does that
    update_details_age()
    if picked.subject.panel_reading == WAITING and tp.house_open() and not scan.is_scanning() and not tp.bid_in_progress() and not buy_bar.busy() then
        start_read(picked.subject)
    end
end

-- An item as a row for the panel, for a tab whose rows are not auctions (the item being posted, a
-- row of Results): what the item is, from the tab's row (record), and the keys its prices
-- go by. known_as: the name to go by, when it is not the row's own (a row of a group). price_key:
-- when the tab has it (the Sell tab's bag key carries the ending); else it is made from the name.
-- Only the item is taken from the row, by name: such a row's other fields mean other things than an
-- auction's do (a count is how many were bought, or are in the bags, not how many are for sale).
-- Without an auction house item key such a row is read by its name (item_query).
function M.item_row(record, known_as, price_key)
    local name = known_as or record.name
    return {
        item_id = record.item_id,
        item_key = record.item_id .. ':' .. (record.suffix_id or 0),
        price_key = price_key or info.price_key(record.item_id, name),
        link = record.link,
        name = name,
        texture = record.texture,
        quality = record.quality,
    }
end

local function item_query(row)
    return scan_util.item_query(row.item_id)
end

-- Register a tab. host:
--   parent     the frame the panel is put in, at its right edge
--   watch      a frame that is picked while the tab can show the panel (its own frame)
--   bottom     the gap left under the panel
--   shrink     called with the width the tab's table gives up, 0 to take it back
--   selection  returns the record of the selected row, or nil
--   item       in place of selection, for a table whose rows are items, not auctions (Results):
--              item returns the selected row (its item_id, link, name) or nil, and
--              optionally the name to go by. The row is made once (item_row) and kept on it: the
--              panel shows a row again only when it changes.
--   own        true when the rows are the player's own auctions
--   query      optional: query(row) gives the scan query for a row with no item key (the panel
--              keeps only the auctions of the row's own price key, ending included)
--   listings   optional: listings(row) gives the host's own read (take_listings): its rows, when, and the auctions
--              they were made from where it keeps them (the judge reads a deal from them: set_listed)
--   records    optional, in place of listings: records(row) gives the auction records the host has read (the
--              row's item's among others), when they were read and how many there are; nil while they are
--              being read. The panel keeps the row's item's (by its item key) as For sale now. (2026-11-26,
--              the owner's /prince test: "For sale now" was empty beside a Search listing every Runecloth)
--   reread     optional: reads the host's own listings again, for Refresh
function M.host(name, host)
    host.name = name
    local records = host.records
    if records then
        -- grouped again only when the row or the records change (asked five times a second: nothing is built
        -- while they stay the same)
        local kept = {}
        host.listings = function(row)
            local list, at, count = records(row)
            if list == nil then
                return nil
            end
            if kept.row ~= row or kept.list ~= list or kept.count ~= count or kept.at ~= at then
                local mine = {}
                for _, record in ipairs(list) do
                    if record.item_key == row.item_key then
                        mine[#mine + 1] = record
                    end
                end
                kept.row, kept.list, kept.count, kept.at, kept.rows, kept.mine = row, list, count, at, item_facts.listing_rows(mine), mine
            end
            -- (and the row's item's records themselves, which the judge reads a deal from: set_listed)
            return kept.rows, kept.at, kept.mine
        end
    end
    local item = host.item
    if item then
        host.selection = function()
            local record, known_as = item()
            if not (record and record.item_id) then
                return
            end
            record.sidebar_row = record.sidebar_row or item_row(record, known_as)
            return record.sidebar_row
        end
        host.query = host.query or item_query
    end
    -- Refresh: read again now, whatever the age of the last read
    local reread = host.reread
    host.refresh = function(subject)
        if reread then
            reread()
        elseif not subject.panel_reading then
            want_listings(subject, true)
            update_details_age()
        end
    end
    hosts[name] = host
    local next_tick = 0
    CreateFrame('Frame', nil, host.watch):SetScript('OnUpdate', function()
        -- (only while the tab is open: the game runs no OnUpdate under a hidden frame; said here as well, for the tests'
        -- frames, which run every one that is shown itself)
        if not host.watch:IsShown() then
            return
        end
        local now = GetTime()
        if now >= next_tick then
            next_tick = now + .2
            tick(host)
        end
    end)
    return host
end

-- A tab whose table is a panel of its own (Auctions, Bids, Post, Results) gives the sidebar a pane of
-- its own beside it, at the content's right edge, picked while the sidebar is open. host as for
-- M.host (no parent or bottom), and:
--   top        where the pane's top right sits: {frame, point, x, y}
--   pane_in    the pane's parent (watch when not given); pane_bottom: its bottom (the content's)
--   table      the frame that gives up the width (its bottom right moves in, the pane's width and a GAP
--              between them, as panels side by side have: 3 until 2026-11-26), unless shrink is given;
--              a shrink given is called first, before the pane shows or hides
--   listing    the table whose selected row is shown, unless selection is given
function M.pane_host(name, spec)
    local pane = gui.panel(spec.pane_in or spec.watch)
    pane:SetPoint('TOPRIGHT', spec.top[1], spec.top[2], spec.top[3], spec.top[4])
    pane:SetPoint('BOTTOMRIGHT', spec.pane_bottom or tp.frame.content, 'BOTTOMRIGHT', 0, 0)
    pane:SetWidth(DETAILS_WIDTH)
    pane.tp_width = DETAILS_WIDTH
    pane:Hide()
    spec.parent, spec.bottom = pane, 0
    local resize, shrunk, listing = spec.shrink, spec.table, spec.listing
    -- (the pane as wide as the width the table gives up, which the Deals tab's panel says each time it opens:
    -- it grows with the window, 2026-11-26; set only when that changes)
    spec.shrink = function(taken)
        if resize then
            resize(taken)
        else
            shrunk:SetPoint('BOTTOMRIGHT', tp.frame.content, 'BOTTOMRIGHT', taken > 0 and -(taken + gui.GAP) or 0, 0)
        end
        if taken > 0 and taken ~= pane.tp_width then
            pane.tp_width = taken
            pane:SetWidth(taken)
        end
        if taken > 0 then pane:Show() else pane:Hide() end
    end
    spec.pane = pane
    spec.selection = spec.selection or not spec.item and function()
        local selection = listing:GetSelection()
        return selection and selection.record
    end or nil
    return host(name, spec)
end

-- The sheet's cross: the tab showing it closes it, and lets go of the row it was open on (the owner, 2026-12-03, of the
-- Professions tab, where a material's sheet came back as a route was planned again: "exiting out of the side panel should
-- also deselect any item so it doesn't open it again automatically without any user input"). Until then only the Deals
-- tab let go of its deal; another tab's sheet stayed shut on that row while the row stayed picked. A host's own
-- deselect (Deals, Professions), else its table's pick (list); a row a host cannot let go of stays shut until another
-- is picked.
function M.close_sheet()
    local of = shown_host
    if not of then
        return
    end
    if of.deselect then
        of.deselect()
    else
        local list = of.list
        if type(list) == 'function' then list = list() end
        if list and list.SetSelectedRecord then list:SetSelectedRecord() end
    end
    if picked and picked.host == of then
        closed[of.name] = picked.row
        close(of)
    end
end
