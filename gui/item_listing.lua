select(2, ...) 'tp.gui.item_listing'

local tp = require 'tp'
local info = require 'tp.util.info'
local gui = require 'tp.gui'
local money = require 'tp.util.money'

-- A row: the item (gui.item, at ITEM_SCALE), its name on up to NAME_LINES lines, a pill under the name
-- (PILL_HEIGHT, PILL_GAP under it) and what the stack brings at the right end.
-- (2026-11-26, the owner's /prince test: the game cut "Waylaid Crate: Flowering Expert Herbs", 192 wide in its
-- 184 at a window 1483 wide. A name takes two lines where it needs them, a pill still under it: rows of 42
-- hold both, the name and its pill as one block at the row's middle, and the bag list keeps 8 of them at the
-- smallest window (tabs/sell/frame.lua). A name longer than two lines' room, at the smallest window the
-- longest, ends in "..." on its second line, all of it on the icon's tooltip, as the tables' names do.)
M.ROW_HEIGHT = 42
M.ITEM_SCALE = .9
M.NAME_LINES = 2
M.PILL_HEIGHT = 15
M.PILL_GAP = 2
-- where the name's middle stands above the row's, in the name's own units (it is in the scaled item): over a
-- pill, half the pill and its gap, so the two are one block at the middle; alone, at the middle (.5: on a
-- pixel, as the icon)
M.NAME_RAISED = (PILL_HEIGHT + PILL_GAP) / 2 / ITEM_SCALE
M.NAME_ALONE = .5

-- Trade Prince (the owner, 2026-11-24, beside Goldwright's bag list: "Ours is currently lacking prices for
-- a lot of items and our tags are boring, i.e. blackwater in plain text as opposed to the pill that
-- Goldwright uses which I like better"). A row's line, from the list's line(record) function:
--   value   an amount at the row's right end (what the stack brings), in at most two coins;
--           "no price" in gray when nothing is known of it
--   pill    {text, kind}: a small tag under the name, only where it says something
-- The kinds a pill is for, each in the one quiet look (the palette's, color.lua pill: {fill, text}, each
-- as r, g, b from 0 to 1): its word says the way or the price, no hue (2026-11-26, the second critique's
-- issue 4: a fill and a hue for each kind, six in all; green and red stay with profit and loss).
local LOOK = {{tp.color.pill.fill()}, {tp.color.pill.text()}}
PILLS = {}
for _, kind in ipairs{'blackwater', 'vendor', 'disenchant', 'keep', 'high', 'low', 'plan'} do
    PILLS[kind] = LOOK
end
-- (0.11, decision 40) a Deals purchase's plan (tabs/sell/outlets.lua, plan_pill): the same look, with the crown's gold
-- along its left edge, so what you bought to sell is told from today's advice at a glance
PLAN_EDGE = 2
M.PILLS = PILLS

function M:render()

	if #(self.item_records or empty) > #self.rows then
		self.content_frame:SetPoint('BOTTOMRIGHT', -15, 0)
	else
		self.content_frame:SetPoint('BOTTOMRIGHT', 0, 0)
	end

	FauxScrollFrame_Update(self.scroll_frame, #self.item_records, #self.rows, ROW_HEIGHT)
	if self.scroll_bar then gui.fit_thumb(self.scroll_bar, #self.rows, #self.item_records) end
	local offset = FauxScrollFrame_GetOffset(self.scroll_frame)

	local rows = self.rows

	for i, row in pairs(rows) do
		local item_record = self.item_records[i + offset]

        if item_record then
			row.item_record = item_record
			if self.selected and self.selected(item_record) then
				row.highlight:Show()
			else
				row.highlight:Hide()
			end
			row.item.texture:SetTexture(item_record.texture)
			row.item.name:SetText(item_record.name) -- Trade Prince: without upstream's brackets, as every table writes names
			local color = ITEM_QUALITY_COLORS[item_record.quality]
			row.item.name:SetTextColor(color.r, color.g, color.b)
			if item_record.count > 1 then
				row.item.count:SetText(item_record.count)
			else
				row.item.count:SetText()
			end
			-- Trade Prince: the row's line (tabs/sell/outlets.lua, bag_line): what the stack brings at
			-- its right end, and a pill under the name, which moves up for it
			local line = self.line and self.line(item_record) or empty
			local pill = line.pill
			local look = pill and (PILLS[pill[2]] or PILLS.keep)
			row.note:SetText(pill and pill[1] or '')
			if look then
				row.pill.fill:SetColorTexture(look[1][1], look[1][2], look[1][3], 1)
				row.note:SetTextColor(look[2][1], look[2][2], look[2][3])
				row.pill:SetWidth(gui.text_width(row.note) + 12)
				row.pill.kind = pill[2]
				row.pill.edge:SetShown(pill[2] == 'plan')
				row.pill:Show()
			else
				row.pill.kind = nil
				row.pill:Hide()
			end
			if not self.line then
				row.value:SetText('')
			elseif line.value then
				row.value:SetText(money.to_short(line.value))
			else
				row.value:SetText(tp.color.gray('no price'))
			end
			local y = pill and NAME_RAISED or NAME_ALONE
			if row.name_y ~= y then
				row.name_y = y
				row.item.name:SetPoint('LEFT', row.item.button, 'RIGHT', 10, y)
				row.item.name:SetPoint('RIGHT', row.value, 'LEFT', -6, y)
			end
            row:Show()
        else
            row:Hide()
        end
	end
end

local function create_row(item_listing, row_index)
	local content_frame = item_listing.content_frame
	local row = CreateFrame('Frame', nil, content_frame)
	row:SetHeight(ROW_HEIGHT)
	row:SetPoint('TOPLEFT', content_frame, 0, -((row_index - 1) * ROW_HEIGHT))
	row:SetPoint('TOPRIGHT', content_frame, 0, -((row_index - 1) * ROW_HEIGHT))
	row:EnableMouse(true)
	row:SetScript('OnMouseUp', item_listing.on_click)
	-- the row's clicks in a gray line
	local HINT = 'Click: select to post' .. gui.HINT_SEPARATOR .. 'Right-click: search'
	row:SetScript('OnEnter', function()
		row.mouseover = true
		row.hover:Show()
		if row.item_record then
			GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
			gui.add_click_hint(GameTooltip, HINT, true)
			GameTooltip:Show()
		end
	end)
	row:SetScript('OnLeave', function()
		row.mouseover = false
		GameTooltip:Hide()
		row.hover:Hide()
	end)

	row.item = gui.item(row)
	row.item:SetScale(ITEM_SCALE)
	row.item:SetPoint('LEFT', 2.5, 0)
	row.item:SetPoint('RIGHT', -2.5, 0)
	row.item.button:SetScript('OnEnter', function(self)
		info.set_tooltip(row.item_record.link, self, 'ANCHOR_RIGHT')
		gui.add_click_hint(GameTooltip, HINT)
		GameTooltip:Show()
	end)
	row.item.button:SetScript('OnLeave', function() GameTooltip:Hide() end)
	-- the icon catches the mouse for its tooltip, so a click on it
	-- never reached the row. It now does the same as a click on the name.
	row.item.button:SetScript('OnMouseUp', function(_, button) item_listing.on_click(row, button) end)

	row.highlight = gui.row_selection(row)
	row.hover = gui.row_hover(row)
	-- Trade Prince: what the stack brings, at the row's right end (render); the name stops before it
	row.value = row:CreateFontString()
	gui.set_words_font(row.value, gui.font_size.medium) -- (13, the body size, with the words' shadow)
	row.value:SetPoint('RIGHT', row, 'RIGHT', -6, 0)
	row.value:SetJustifyH('RIGHT')
	row.value:SetTextColor(tp.color.text.enabled())
	-- the name on as many lines as it needs, up to NAME_LINES, the last ending in "..." where more would follow
	-- (Code: Forever's SimpleFontStringAPIDocumentation.lua has SetMaxLines; put by its LEFT and RIGHT only,
	-- it is as high as its lines)
	row.item.name:SetWordWrap(true)
	row.item.name:SetMaxLines(NAME_LINES)
	-- and a pill under the name: a small tag, its words in the label gray (render)
	row.pill = CreateFrame('Frame', nil, row)
	row.pill:SetHeight(PILL_HEIGHT)
	row.pill:SetPoint('TOPLEFT', row.item.name, 'BOTTOMLEFT', 0, -PILL_GAP)
	row.pill.fill = row.pill:CreateTexture(nil, 'BACKGROUND')
	row.pill.fill:SetAllPoints()
	-- (a plan's: the crown's gold along its left edge, PLAN_EDGE wide)
	row.pill.edge = row.pill:CreateTexture(nil, 'ARTWORK')
	row.pill.edge:SetColorTexture(tp.color.crown.line())
	row.pill.edge:SetPoint('TOPLEFT')
	row.pill.edge:SetPoint('BOTTOMLEFT')
	row.pill.edge:SetWidth(PLAN_EDGE)
	row.pill.edge:Hide()
	row.pill:Hide()
	row.note = gui.label(row.pill, 11)
	row.note:SetPoint('LEFT', 6, 0)
	row.note:SetJustifyH('LEFT')

	row:Hide()
	return row
end

-- Forever: the window can be resized, so the list shows as many rows as fit its current height.
-- Rows are created when first needed and kept for when the window grows again.
local function fit_rows(item_listing)
	local height = item_listing.content_frame:GetHeight() or 0
	if height <= 0 then return end
	local count = max(floor((height - 1) / ROW_HEIGHT), 0)
	if count == #item_listing.rows then return end
	for i = count + 1, #item_listing.all_rows do
		item_listing.all_rows[i]:Hide()
	end
	item_listing.rows = {}
	for i = 1, count do
		item_listing.all_rows[i] = item_listing.all_rows[i] or create_row(item_listing, i)
		item_listing.rows[i] = item_listing.all_rows[i]
	end
	if item_listing.item_records then
		render(item_listing)
	end
end

function M.new(parent, on_click, selected)
	local content_frame = CreateFrame('Frame', nil, parent)
	content_frame:SetAllPoints()

	local scroll_frame = CreateFrame('ScrollFrame', gui.unique_name(), parent, 'FauxScrollFrameTemplate')
	scroll_frame:SetScript('OnVerticalScroll', function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, function() render(self.item_listing) end)
	end)
	scroll_frame:SetPoint('TOPLEFT', content_frame, 'TOPLEFT', 0, 29)
	scroll_frame:SetPoint('BOTTOMRIGHT', content_frame, 'BOTTOMRIGHT', 0, 0)

	local scroll_bar = _G[scroll_frame:GetName() .. 'ScrollBar']
	scroll_bar:ClearAllPoints()
	scroll_bar:SetPoint('TOPRIGHT', parent, -4, 2)
	scroll_bar:SetPoint('BOTTOMRIGHT', parent, -4, 4)
	gui.flat_scrollbar(scroll_bar)
	gui.slow_wheel(scroll_bar, ROW_HEIGHT * 2 / 3) -- Trade Prince: two of its tall rows a notch

	local item_listing = {
		selected = selected,
		content_frame = content_frame,
		scroll_frame = scroll_frame,
		rows = {},
		all_rows = {},
		on_click = on_click,
	}
	scroll_frame.item_listing = item_listing
	content_frame:SetScript('OnSizeChanged', function() fit_rows(item_listing) end)
	content_frame:SetScript('OnShow', function() fit_rows(item_listing) end)
	fit_rows(item_listing)

	return item_listing
end

function M.populate(item_listing, item_records)
	item_listing.item_records = item_records
	render(item_listing)
end
