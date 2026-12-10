select(2, ...) 'tp.gui.listing'

local tp = require 'tp'
local gui = require 'tp.gui'
local money = require 'tp.util.money' -- (0.10.1: an amount fitted to its cell, fit)

local ROW_HEIGHT = 15
-- a table's header: its words in the label gray over a hairline, 24 high (27 with the game's column
-- tab art, until 2026-11-26)
local HEAD_HEIGHT = 24
-- a light table (new's second argument): a low header of small gray words without the header's rule,
-- for a table inside a panel that has its own titles (the side panel, tabs/deals/frame.lua)
local LIGHT_HEAD = 16
local HEAD_SPACE = 2
local DEFAULT_COL_INFO = {{width=1}}

local handlers = {
    OnEnter = function(self)
        self.mouseover = true
        if not self.data then return end
        if not self.st.highlightDisabled then
            self.hover:Show()
        end

        local handler = self.st.handlers.OnEnter
        if handler then
            handler(self.st, self.data, self)
        end
    end,

    OnLeave = function(self)
        self.mouseover = false
        self.hover:Hide()
        if not self.data then return end

        local handler = self.st.handlers.OnLeave
        if handler then
            handler(self.st, self.data, self)
        end
    end,

    OnClick = function(self, button)
        if not self.data then return end
        local handler = self.st.handlers.OnClick
        if handler then
            handler(self.st, self.data, self, button)
        end
    end,

	OnDoubleClick = function(self, button)
		if not self.data then return end

		local handler = self.st.handlers.OnDoubleClick
		if handler then
			handler(self.st, self.data, self, button)
		end
	end,

    OnMouseDown = function(self, button)
        if not self.data then return end

        local handler = self.st.handlers.OnMouseDown
        if handler then
            handler(self.st, self.data, self, button)
        end
    end,

    OnMouseUp = function(self, button)
        if not self.data then return end

        local handler = self.st.handlers.OnMouseUp
        if handler then
            handler(self.st, self.data, self, button)
        end
    end,
}

-- a column after the previous one (or at the left edge); the last one stretches to the right edge
local function place_column(col, left, first, right, width)
    col:ClearAllPoints()
    if first then
        col:SetPoint('TOPLEFT', left, 'TOPLEFT', 0, 0)
    else
        col:SetPoint('TOPLEFT', left, 'TOPRIGHT')
    end
    if right then
        col:SetPoint('TOPRIGHT', right, 'TOPRIGHT', 0, 0)
    else
        col:SetWidth(width)
    end
end

local methods = {
    Update = function(self)
	    if #self.colInfo > 1 or self.colInfo[1].name then
		    self.headHeight = self.light and LIGHT_HEAD or HEAD_HEIGHT
	    else
		    self.headHeight = 0
	    end

	    -- Forever: the parent may be sized by anchors, which have no size until the first layout pass.
	    -- Count rows from the current height and skip drawing until the frame has been laid out.
	    local height = self:GetHeight() or 0
	    if height > 0 then
		    -- (+ .01: a height the game gives back as 107.99999 for 108 lost the last row: the side
		    -- panel's For sale now showed one row fewer than it was given room for)
		    self.numRows = max(floor((height - self.headHeight - HEAD_SPACE) / ROW_HEIGHT + .01), 0)
	    end
	    if not self.contentFrame:GetRight() or not self.contentFrame:GetLeft() then
		    return
	    end

	    if #(self.rowData or empty) > self.numRows then
		    self.contentFrame:SetPoint('BOTTOMRIGHT', -15, 0)
	    else
		    self.contentFrame:SetPoint('BOTTOMRIGHT', 0, 0)
	    end

	    local width = self.contentFrame:GetRight() - self.contentFrame:GetLeft()

	    while #self.headCols < #self.colInfo do
		    self:AddColumn()
	    end

	    -- the last column reaches the right edge by its anchor, not by a width
	    -- worked out earlier, so the header can never stick out of the window when that width is stale
	    local last = #self.colInfo
	    for i, col in ipairs(self.headCols) do
		    if self.colInfo[i] then
			    col:Show()
			    place_column(col, i == 1 and self.contentFrame or self.headCols[i - 1], i == 1, i == last and self.contentFrame, self.colInfo[i].width * width)
			    col:SetHeight(self.headHeight)
			    if self.headHeight > 0 and not self.light then col.plate:Show() else col.plate:Hide() end
			    -- Trade Prince (2026-11-26, the renderer: titles centred over left-aligned names and right-aligned
			    -- figures): a name takes its column's alignment; a column with a short name (narrow) shows it
			    -- where the whole one does not fit (the Sell tab's lists beside the side panel), its whole name
			    -- still on mouse over (AddColumn)
			    local info = self.colInfo[i]
			    -- (measured in the words it is drawn in: a light table's are small; 0.10, AddonSim: "% of sold for" was cut
			    -- in the Sell tab's sheet, a light table, which drew the whole name always)
			    local shown, words = info.name or '', self.light and col.light_text or col.text
			    words:SetText(shown)
			    if info.narrow and gui.text_width(words) > info.width * width - 2 * gui.CELL_INSET then
				    shown = info.narrow
			    end
			    col.text:SetText(shown)
			    col.text:SetJustifyH(info.headAlign or info.align or 'LEFT')
			    -- a light table: the column's name small and gray, over its cells
			    col.light_text:SetText(self.light and shown or '')
			    col.light_text:SetJustifyH(self.colInfo[i].align or 'LEFT')
			    col:EnableMouse(self.colInfo[i].tip ~= nil)
		    else
			    col:Hide()
		    end
	    end

	    while #self.rows < self.numRows do
		    self:AddRow()
	    end

	    for i, row in ipairs(self.rows) do
		    if i > self.numRows then
			    row.data = nil
			    row:Hide()
		    else
			    row:Show()
			    while #row.cols < #self.colInfo do
				    self:AddCell(i)
			    end
			    for j, col in ipairs(row.cols) do
				    if self.headCols[j] and self.colInfo[j] then
					    col:Show()
					    place_column(col, j == 1 and row or row.cols[j - 1], j == 1, j == last and row, self.colInfo[j].width * width)
					    col.text:SetJustifyH(self.colInfo[j].align or 'LEFT')
				    else
					    col:Hide()
				    end
			    end
		    end
	    end

        if not self.rowData then return end
        FauxScrollFrame_Update(self.scrollFrame, #self.rowData, self.numRows, ROW_HEIGHT)
        gui.fit_thumb(self.scrollBar, self.numRows, #self.rowData) -- Trade Prince: as long as the share that shows
        local offset = FauxScrollFrame_GetOffset(self.scrollFrame)
        self.offset = offset

        for i = 1, self.numRows do
	        local row = self.rows[i]
            row.data = nil
            if i > #self.rowData then
	            row:Hide()
            else
	            row:Show()
                local data = self.rowData[i + offset]
                if not data then break end
	            row.data = data

                if self.selected and self.selected(data) then
	                row.highlight:Show()
                else
	                row.highlight:Hide()
                end

                for j, col in pairs(row.cols) do
                    if self.colInfo[j] then
                        local colData = data.cols[j]
                        if type(colData.value) == 'function' then
	                        col.text:SetText(colData.value(unpack(colData.args)))
                        else
                            col.text:SetText(colData.value)
                        end
                        -- (0.10.1: an amount in as many coins as fit, never cut: util/money.lua, fit; written again at
                        -- each layout, so a wider column has it whole)
                        if colData.value and type(colData.value) ~= 'number' then
                            money.fit(col.text, self.colInfo[j].width * width - 2 * gui.CELL_INSET)
                        end
                        -- a bar behind the words, from the cell's right edge, as long as its share of the column
                        -- (bar, 0 to 1: For sale now's counts, 0.10; the chart's bar color, quiet under white words)
                        local bar = colData.bar
                        if bar and bar > 0 then
                            if not col.bar then
                                col.bar = col:CreateTexture(nil, 'BACKGROUND')
                                col.bar:SetPoint('TOPRIGHT', 0, -2)
                                col.bar:SetPoint('BOTTOMRIGHT', 0, 2)
                                gui.texture_color(col.bar, tp.color.chart.bar)
                            end
                            col.bar:SetWidth(max(1, bar * self.colInfo[j].width * width))
                            col.bar:Show()
                        elseif col.bar then
                            col.bar:Hide()
                        end
                    end
                end
            end
        end
    end,

    SetData = function(self, rowData)
        self.rowData = rowData
        self:Update()
    end,

    AddColumn = function(self)
        local colNum = #self.headCols + 1
        local col = CreateFrame('Frame', nil, self.contentFrame)
        if colNum == 1 then
            col:SetPoint('TOPLEFT', 0, 0)
        else
            col:SetPoint('TOPLEFT', self.headCols[colNum - 1], 'TOPRIGHT')
        end
        col.st = self
        col.colNum = colNum

        -- the header's plate: its words in the label gray and a hairline under it (gui.header_rule; the
        -- game's column tab until 2026-11-26), hidden for a table without a header
        local plate = CreateFrame('Frame', nil, col)
        plate:SetAllPoints()
        gui.header_rule(plate)
        col.plate = plate

	    local text = plate:CreateFontString()
	    -- (a column's name and its cells' words gui.CELL_INSET in from its edges: 1 until the final critique of
	    -- 2026-11-26, its issue 10)
	    text:SetPoint('TOPLEFT', gui.CELL_INSET, 0)
	    text:SetPoint('BOTTOMRIGHT', -gui.CELL_INSET, 0)
	    -- (one line: a column's name is one, in sentence case, and fits its column at the smallest window;
	    -- what qualifies it is in its tip. 2026-11-26, the second critique's issue 1)
	    text:SetWordWrap(false)
	    gui.set_words_font(text, gui.TEXT_SIZES.label)
	    gui.text_color(text, tp.color.header.text)
        col.text = text
        local light_text = col:CreateFontString()
        light_text:SetPoint('TOPLEFT', gui.CELL_INSET, 0)
        light_text:SetPoint('BOTTOMRIGHT', -gui.CELL_INSET, 0)
        light_text:SetWordWrap(false)
        gui.set_words_font(light_text, gui.TEXT_SIZES.label)
        gui.text_color(light_text, tp.color.gray)
        col.light_text = light_text
        -- Trade Prince: what the column means, on its header (the column's tip in SetColInfo)
        col:SetScript('OnEnter', function(self)
            local info = self.st.colInfo[self.colNum]
            if info and info.tip then
                GameTooltip:SetOwner(self, 'ANCHOR_TOP')
                GameTooltip:AddLine(info.name or '')
                local r, g, b = tp.color.tip.text()
                GameTooltip:AddLine(info.tip, r, g, b, true)
                GameTooltip:Show()
            end
        end)
        col:SetScript('OnLeave', function() GameTooltip:Hide() end)

        tinsert(self.headCols, col)

        for i, row in ipairs(self.rows) do
            while #row.cols < #self.headCols do
                self:AddCell(i)
            end
        end
    end,

    AddCell = function(self, rowNum)
        local row = self.rows[rowNum]
        local colNum = #row.cols + 1
        local cell = CreateFrame('Frame', nil, row)
        local text = cell:CreateFontString()
        cell.text = text
        gui.set_words_font(text, gui.font_size.medium) -- (the body size, ROW_TEXT_SIZE, with the words' shadow)
        text:SetTextColor(tp.color.text.enabled())
        text:SetJustifyV('MIDDLE')
        text:SetPoint('TOPLEFT', gui.CELL_INSET, -1)
        text:SetPoint('BOTTOMRIGHT', -gui.CELL_INSET, 1)
        cell:SetHeight(ROW_HEIGHT)
        cell.st = self

        if colNum == 1 then
	        cell:SetPoint('TOPLEFT', 0, 0)
        else
	        cell:SetPoint('TOPLEFT', row.cols[colNum - 1], 'TOPRIGHT')
        end
        tinsert(row.cols, cell)
    end,

    AddRow = function(self)
        local row = CreateFrame('Button', nil, self.contentFrame)
        row:SetHeight(ROW_HEIGHT)
        row:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
        for name, func in pairs(handlers) do
	        row:SetScript(name, func)
        end
        local rowNum = #self.rows + 1
        if rowNum == 1 then
            row:SetPoint('TOPLEFT', 0, -(self.headHeight + HEAD_SPACE))
            row:SetPoint('TOPRIGHT', 0, -(self.headHeight + HEAD_SPACE))
        else
            row:SetPoint('TOPLEFT', 0, -(self.headHeight + HEAD_SPACE + (rowNum - 1) * ROW_HEIGHT))
            row:SetPoint('TOPRIGHT', 0, -(self.headHeight + HEAD_SPACE + (rowNum - 1) * ROW_HEIGHT))
        end
        row.highlight = gui.row_selection(row)
        row.hover = gui.row_hover(row)
        row.st = self

        row.cols = {}
        self.rows[rowNum] = row
        for _ = 1, #self.colInfo do
            self:AddCell(rowNum)
        end
    end,

	SetSelection = function(self, f)
		self.selected = f
	end,

    SetHandler = function(self, event, handler)
	    self.handlers[event] = handler
    end,

    -- Rows belong to the columns they were made for: other columns let go of them until SetData (0.6.1,
    -- Seen 2026-11-25: Results' Above drew its old rows under the new columns, a Lua error).
    SetColInfo = function(self, colInfo)
        colInfo = colInfo or DEFAULT_COL_INFO
        if colInfo ~= self.colInfo then
            self.rowData = {}
        end
        self.colInfo = colInfo
        self:Update()
    end,
}

function M.new(parent, light)
    local st = CreateFrame('Frame', gui.unique_name(), parent)
    st:SetAllPoints()
    st.light = light

    st.numRows = max(floor((parent:GetHeight() - (light and LIGHT_HEAD or HEAD_HEIGHT) - HEAD_SPACE) / ROW_HEIGHT + .01), 0)
    st:SetScript('OnSizeChanged', function(self)
        if self.colInfo then self:Update() end
    end)
    -- a table resized or rescaled while hidden (another sub tab open) is laid
    -- out again when shown, and when its content area changes size (the scroll bar appearing)
    st:SetScript('OnShow', function(self)
        if self.colInfo then self:Update() end
    end)

    local contentFrame = CreateFrame('Frame', nil, st)
    contentFrame:SetPoint('TOPLEFT', 0, 0)
    contentFrame:SetPoint('BOTTOMRIGHT', 0, 0)
    st.contentFrame = contentFrame
    contentFrame:SetScript('OnSizeChanged', function()
        if st.colInfo and not st.updating then
            st.updating = true
            st:Update()
            st.updating = false
        end
    end)

    local scrollFrame = CreateFrame('ScrollFrame', st:GetName() .. 'ScrollFrame', st, 'FauxScrollFrameTemplate')
    scrollFrame:SetScript('OnVerticalScroll', function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, function() st:Update() end)
    end)
    scrollFrame:SetAllPoints(contentFrame)
    st.scrollFrame = scrollFrame
    -- a table that shows all its rows has nothing to scroll: the wheel over it goes to whoever
    -- holds it (st.spare_wheel: the side panel, which scrolls as a whole)
    scrollFrame:HookScript('OnMouseWheel', function(_, delta)
        if st.spare_wheel and #(st.rowData or empty) <= (st.numRows or 0) then
            st.spare_wheel(delta)
        end
    end)

    local scroll_bar = _G[scrollFrame:GetName() .. 'ScrollBar']
    scroll_bar:ClearAllPoints()
    scroll_bar:SetPoint('TOPRIGHT', st, -4, -(light and LIGHT_HEAD or HEAD_HEIGHT))
    scroll_bar:SetPoint('BOTTOMRIGHT', st, -4, light and 0 or 4)
    gui.flat_scrollbar(scroll_bar)
    gui.slow_wheel(scroll_bar, ROW_HEIGHT) -- Trade Prince: three rows a notch
    st.scrollBar = scroll_bar

    for name, func in pairs(methods) do
        st[name] = func
    end

    st.headCols = {}
    st.rows = {}
    st.handlers = {}
    st.colInfo = DEFAULT_COL_INFO

    return st
end

-- the height of a light table showing a number of rows (its header, the space under it, the rows)
function M.light_height(rows)
    return LIGHT_HEAD + HEAD_SPACE + rows * ROW_HEIGHT
end
