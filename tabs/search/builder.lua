select(2, ...) 'tp.tabs.search'

local tp = require 'tp'
local gui = require 'tp.gui'
local completion = require 'tp.util.completion'

-- the right side of the Filter Builder, "Only show auctions where". Conditions in plain
-- words, Match All / Any, a "not" switch on every row and group, and groups inside groups (tp's
-- and/or/not). The tree lives in filter.lua; this file draws it as rows and edits it.

local TEXTURES = [[Interface\AddOns\TradePrince\textures\]]
local RIGHT_X = 348
local ROW_HEIGHT = 30
local ROW_GAP = 4
local INDENT = 24
local TYPE_WIDTH = 176
local VALUE_WIDTH = 112
-- the "not" check button: its square, a LABEL_GAP, the word and 4 (gui.set_kind's fit, at the small size)
local NOT_WIDTH = 50
local CROSS = '\195\151'

local rows_frame, rows_child, empty_hint, words_text, words_box
local row_pool, box_pool = {}, {}
M.builder_rows = row_pool

local function choice_button(parent, text, width)
    local btn = gui.button(parent, gui.font_size.small)
    gui.set_size(btn, width or 40, 22)
    btn:SetText(text)
    return btn
end

local function caption(parent, text, size, color)
    local label = gui.label(parent, size or gui.font_size.small)
    label:SetText(text)
    gui.text_color(label, color or tp.color.label.enabled)
    return label
end

-- (the builder's hints open above their control: its rows stand close under each other)
local function tooltip(widget, title, text)
    widget.tip_anchor = 'ANCHOR_TOP'
    gui.hint(widget, title, text)
end

-- the "not" switch: on or off, so the shared check button (gui.set_kind), ticked when on (2026-11-26: it
-- was a button of its own, red when on; red is for money lost)
local function style_not(btn, on)
    gui.set_selected(btn, on)
end

-- All / Any: a choice of two in a row, the shared radio buttons (gui.radio_row; 2026-11-26: two
-- buttons of their own). get is the group's mode now, set(mode) takes one. Their tips open above them.
local function match_row(parent, get, set, all_tip, any_tip)
    local row = gui.radio_row(parent, {
        {key = 'and', text = 'All', title = 'Match all', tip = all_tip},
        {key = 'or', text = 'Any', title = 'Match any', tip = any_tip},
    }, get, set, 'ANCHOR_TOP')
    return row, row.buttons['and'], row.buttons['or']
end

-- One menu for picking a condition (in columns with headers) or one of a condition's choices.
local menu, menu_buttons, menu_labels = nil, {}, {}
local function create_menu()
    menu = CreateFrame('Frame', nil, frame, 'BackdropTemplate')
    gui.set_menu_style(menu) -- solid, as every menu
    menu:SetFrameStrata('DIALOG')
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:Hide()
    pcall(menu.RegisterEvent, menu, 'GLOBAL_MOUSE_DOWN')
    menu:SetScript('OnEvent', function(self)
        if self:IsShown() and not self:IsMouseOver() and not (self.anchor and self.anchor:IsMouseOver()) then
            self:Hide()
        end
    end)
    frame:HookScript('OnHide', function() menu:Hide() end)
    gui.owns_popup(nil, menu) -- of whichever control it dropped from (menu.anchor)
    M.builder_menu = menu
    M.builder_menu_buttons = menu_buttons
    M.builder_menu_labels = menu_labels
end

-- columns: { {header = 'Price', entries = { {text, detail, value}, ... }}, ... }; several sections
-- can share a column by giving the same column number
local function open_menu(anchor, sections, on_pick, column_width)
    if not menu then
        create_menu()
    end
    column_width = column_width or 240
    for _, b in ipairs(menu_buttons) do b:Hide() end
    for _, l in ipairs(menu_labels) do l:Hide() end
    local used_buttons, used_labels = 0, 0
    local column_y, columns = {}, 0
    for _, section in ipairs(sections) do
        local column = section.column or 1
        columns = max(columns, column)
        local x, y = 8 + (column - 1) * (column_width + 8), column_y[column] or 10
        if section.header then
            used_labels = used_labels + 1
            -- (a heading in the label gray and its own case, as every menu's: gui.drop_menu. In the accent and
            -- capitals until 2026-11-26's polish: the accent is for what is chosen)
            local label = menu_labels[used_labels] or caption(menu, '', gui.font_size.small, tp.color.label.enabled)
            menu_labels[used_labels] = label
            label:SetText(section.header)
            label:ClearAllPoints()
            label:SetPoint('TOPLEFT', menu, 'TOPLEFT', x + 6, -y)
            label:Show()
            y = y + 18
        end
        for _, entry in ipairs(section.entries) do
            used_buttons = used_buttons + 1
            local btn = menu_buttons[used_buttons]
            if not btn then
                btn = CreateFrame('Button', nil, menu)
                btn.highlight = gui.add_highlight(btn)
                btn.text = gui.label(btn, gui.font_size.medium)
                btn.text:SetPoint('TOPLEFT', 6, -4)
                btn.text:SetPoint('RIGHT', -6, 0)
                btn.text:SetJustifyH('LEFT')
                btn.detail = gui.label(btn, gui.font_size.small)
                btn.detail:SetPoint('BOTTOMLEFT', 6, 4)
                btn.detail:SetPoint('RIGHT', -6, 0)
                btn.detail:SetJustifyH('LEFT')
                btn:SetScript('OnClick', function(self)
                    menu:Hide()
                    menu.on_pick(self.value)
                end)
                menu_buttons[used_buttons] = btn
            end
            btn.value = entry.value
            btn.text:SetText(entry.text)
            btn.text:SetTextColor(tp.color.text.enabled())
            btn.detail:SetText(entry.detail or '')
            local height = entry.detail and 36 or 24
            btn:SetSize(column_width, height)
            btn:ClearAllPoints()
            btn:SetPoint('TOPLEFT', menu, 'TOPLEFT', x, -y)
            btn:Show()
            y = y + height + 2
        end
        column_y[column] = y + 6
    end
    local height = 0
    for _, y in pairs(column_y) do height = max(height, y) end
    menu:SetSize(8 + columns * (column_width + 8), height + 4)
    menu.on_pick, menu.anchor = on_pick, anchor
    menu:ClearAllPoints()
    menu:SetPoint('TOPLEFT', anchor, 'BOTTOMLEFT', 0, -3)
    menu:Show()
end

local function condition_sections()
    local sections = {}
    local column_of = {Price = 1, Profit = 1, Item = 2, Auction = 2}
    for _, group in ipairs(CONDITION_GROUPS) do
        local section = {header = group, column = column_of[group], entries = {}}
        for _, c in ipairs(CONDITIONS) do
            if c.group == group then
                local text = c.label .. (c.op ~= '' and ', ' .. c.op or '')
                -- (the word to type for it, in the gray of a note)
                tinsert(section.entries, {text = text .. '  ' .. tp.color.text.disabled(c.key), detail = c.hint, value = c.key})
            end
        end
        tinsert(sections, section)
    end
    return sections
end

function M.open_condition_menu(anchor, on_pick)
    open_menu(anchor, condition_sections(), on_pick, 250)
end

-- Rows ---------------------------------------------------------------------------------------------

local rebuild

local function changed()
    sync_builder()
    rebuild()
end

local function focus_value(node)
    for _, row in ipairs(row_pool) do
        if row:IsShown() and row.item and row.item.node == node and row.value_box:IsShown() then
            row.value_box:SetFocus()
            return
        end
    end
end

local function create_row()
    local row = CreateFrame('Frame', nil, rows_child)
    row:SetHeight(ROW_HEIGHT)

    row.not_btn = gui.button(row, gui.font_size.small)
    row.not_btn:SetText('not')
    gui.set_kind(row.not_btn, 'check')
    gui.set_size(row.not_btn, NOT_WIDTH, 22)
    row.not_btn:SetPoint('LEFT', 4, 0)
    row.not_btn:SetScript('OnClick', function()
        row.item.node.negated = not row.item.node.negated
        changed()
    end)
    tooltip(row.not_btn, 'Not', 'Turns this condition (or the whole group) around: the auction must NOT match it.')

    -- condition rows
    row.type_btn = gui.button(row, gui.font_size.medium)
    gui.set_size(row.type_btn, TYPE_WIDTH, 24)
    row.type_btn:SetPoint('LEFT', row.not_btn, 'RIGHT', 6, 0)
    row.type_btn.label:ClearAllPoints()
    row.type_btn.label:SetPoint('LEFT', 8, 0)
    row.type_btn.label:SetPoint('RIGHT', -22, 0)
    row.type_btn.label:SetJustifyH('LEFT')
    row.type_btn.chevron = row.type_btn:CreateTexture(nil, 'ARTWORK')
    row.type_btn.chevron:SetTexture(TEXTURES .. 'chevron.tga')
    row.type_btn.chevron:SetSize(9, 9)
    row.type_btn.chevron:SetPoint('RIGHT', -8, 0)
    gui.vertex_color(row.type_btn.chevron, tp.color.label.enabled)
    row.type_btn:SetScript('OnClick', function(self)
        open_condition_menu(self, function(key)
            local node = row.item.node
            if key ~= node.filter then
                node.filter, node.value = key, nil
            end
            changed()
            focus_value(node)
        end)
    end)

    row.op = caption(row, '', gui.font_size.medium)
    row.op:SetWidth(58)
    row.op:SetJustifyH('CENTER')
    row.op:SetPoint('LEFT', row.type_btn, 'RIGHT', 4, 0)

    row.value_box = gui.editbox(row)
    gui.set_size(row.value_box, VALUE_WIDTH, 24)
    row.value_box:SetPoint('LEFT', row.op, 'RIGHT', 4, 0)
    row.value_box.change = function(self, is_user_input)
        if is_user_input and row.item then
            row.item.node.value = self:GetText()
            row:update_validity()
            sync_builder()
        end
    end
    row.value_box.enter = function(self) self:ClearFocus() end
    row.value_box.char = function(self)
        if self.complete then self:complete() end
    end

    row.value_btn = gui.button(row, gui.font_size.medium)
    gui.set_size(row.value_btn, VALUE_WIDTH, 24)
    row.value_btn:SetPoint('LEFT', row.op, 'RIGHT', 4, 0)
    row.value_btn:SetScript('OnClick', function(self)
        local node = row.item.node
        local entries = {}
        for _, choice in ipairs(condition_choices(node.filter) or empty) do
            tinsert(entries, {text = choice, value = choice})
        end
        open_menu(self, {{entries = entries}}, function(choice)
            node.value = choice
            changed()
        end, VALUE_WIDTH)
    end)

    row.unit = caption(row, '%', gui.font_size.medium)
    row.unit:SetPoint('LEFT', row.value_box, 'RIGHT', 4, 0)

    row.hint = caption(row, '', gui.font_size.small, tp.color.gray) -- (a note that says something: the note gray)
    row.hint:SetJustifyH('LEFT')

    row.remove = choice_button(row, CROSS, 24)
    row.remove:SetPoint('RIGHT', -4, 0)
    row.remove:SetBackdropColor(0, 0, 0, 0)
    row.remove:SetBackdropBorderColor(0, 0, 0, 0)
    row.remove:GetFontString():SetTextColor(tp.color.label.enabled())
    row.remove:SetScript('OnClick', function()
        local item = row.item
        for i, node in ipairs(item.parent.items) do
            if node == item.node then
                tremove(item.parent.items, i)
                break
            end
        end
        changed()
    end)

    -- group header rows
    row.group_label = caption(row, 'Group: match', gui.font_size.medium)
    row.group_label:SetPoint('LEFT', row.not_btn, 'RIGHT', 8, 0)
    row.match, row.all_btn, row.any_btn = match_row(row, function() return row.item and row.item.node and row.item.node.mode end, function(mode)
        row.item.node.mode = mode
        changed()
    end, 'Every condition in this group must be true. Faded while the group has fewer than two conditions: then it makes no difference.',
        'At least one condition in this group must be true. Faded while the group has fewer than two conditions: then it makes no difference.')
    row.match:SetPoint('LEFT', row.group_label, 'RIGHT', 8, 0)
    row.of_these = caption(row, 'of these', gui.font_size.medium)
    row.of_these:SetPoint('LEFT', row.match, 'RIGHT', 8, 0)

    -- "+ Condition" / "+ Group" rows
    row.add_cond = gui.button(row, gui.font_size.medium)
    gui.set_size(row.add_cond, 104, 24)
    row.add_cond:SetPoint('LEFT', 4, 0)
    row.add_cond:SetText('+ Condition')
    row.add_cond:SetScript('OnClick', function(self)
        local group = row.item.group
        open_condition_menu(self, function(key)
            local node = new_condition(key)
            tinsert(group.items, node)
            changed()
            focus_value(node)
        end)
    end)
    row.add_group = gui.button(row, gui.font_size.medium)
    gui.set_size(row.add_group, 84, 24)
    row.add_group:SetPoint('LEFT', row.add_cond, 'RIGHT', 6, 0)
    row.add_group:SetText('+ Group')
    row.add_group:SetScript('OnClick', function()
        tinsert(row.item.group.items, new_group(row.item.group.mode == 'and' and 'or' or 'and'))
        changed()
    end)
    tooltip(row.add_group, 'Group', 'Conditions with their own All / Any choice, for searches like "cheap, AND (from this seller OR ending soon)". Groups can hold groups.')

    function row:update_validity()
        local node = self.item.node
        local bad = node.value and tp.trim(node.value) ~= '' and not condition_complete(node)
        if bad then
            self.value_box:SetBackdropBorderColor(tp.color.orange()) -- (a thing to fix: the caution color)
        else
            self.value_box:SetBackdropBorderColor(tp.color.input.border())
        end
    end

    return row
end

-- an All / Any choice with fewer than two conditions under it changes nothing: shown faded
local function style_match(row, group)
    row:light()
    local idle = active_count(group) < 2
    for _, btn in pairs(row.buttons) do
        btn.idle = idle
        btn:SetAlpha(idle and .45 or 1)
    end
end

local function show_only(row, kind)
    local sets = {
        cond = {'not_btn', 'type_btn', 'op', 'hint', 'remove'},
        group = {'not_btn', 'group_label', 'match', 'of_these', 'remove'},
        add = {'add_cond', 'add_group'},
    }
    for _, name in ipairs{'not_btn', 'type_btn', 'op', 'value_box', 'value_btn', 'unit', 'hint', 'remove', 'group_label', 'match', 'of_these', 'add_cond', 'add_group'} do
        row[name]:Hide()
    end
    for _, name in ipairs(sets[kind]) do
        row[name]:Show()
    end
end

local function fill_condition(row, node)
    local c = condition_info(node.filter)
    row.type_btn:SetText(c.label)
    row.op:SetText(c.op)
    local input_type = input_type(node.filter)
    local value_anchor
    if condition_choices(node.filter) then
        row.value_btn:Show()
        row.value_btn:SetText(node.value or 'Choose')
        if node.value then
            row.value_btn:GetFontString():SetTextColor(tp.color.text.enabled())
        else
            row.value_btn:GetFontString():SetTextColor(tp.color.gray()) -- ("Choose": what to do, in the note gray)
        end
        value_anchor = row.value_btn
    elseif input_type ~= '' then
        row.value_box:Show()
        if not row.value_box:HasFocus() then
            row.value_box:SetText(node.value or '')
        end
        row.value_box:SetNumeric(input_type == 'number')
        row.value_box.complete = node.filter == 'item' and completion.complete(function() return tp.account_data.auctionable_items end) or nil
        row:update_validity()
        value_anchor = row.value_box
        if c.unit then
            row.unit:SetText(c.unit)
            row.unit:Show()
            value_anchor = row.unit
        end
    end
    row.hint:ClearAllPoints()
    row.hint:SetPoint('LEFT', value_anchor or row.op, 'RIGHT', 10, 0)
    row.hint:SetPoint('RIGHT', row.remove, 'LEFT', -6, 0)
    row.hint:SetText(c.hint)
    style_not(row.not_btn, node.negated)
end

local function flatten(group, depth, list)
    for _, node in ipairs(group.items) do
        if node.kind == 'cond' then
            tinsert(list, {kind = 'cond', node = node, parent = group, depth = depth})
        else
            local header = {kind = 'group', node = node, parent = group, depth = depth}
            tinsert(list, header)
            flatten(node, depth + 1, list)
            local add = {kind = 'add', group = node, depth = depth + 1}
            tinsert(list, add)
            header.add_row = add
        end
    end
end

function rebuild()
    if not rows_child then return end
    local root = get_builder_root()
    local list = {}
    flatten(root, 0, list)
    tinsert(list, {kind = 'add', group = root, depth = 0})

    local width = rows_frame:GetWidth()
    rows_child:SetWidth(width)
    local y = 4
    for i, item in ipairs(list) do
        local row = row_pool[i] or create_row()
        row_pool[i] = row
        row.item = item
        item.row = row
        show_only(row, item.kind)
        if item.kind == 'group' then
            y = y + 4
        end
        row:ClearAllPoints()
        row:SetPoint('TOPLEFT', rows_child, 'TOPLEFT', item.depth * INDENT, -y)
        row:SetPoint('RIGHT', rows_child, 'RIGHT', -item.depth * 6, 0)
        row:SetFrameLevel(rows_child:GetFrameLevel() + 20)
        if item.kind == 'cond' then
            fill_condition(row, item.node)
        elseif item.kind == 'group' then
            style_not(row.not_btn, item.node.negated)
            style_match(row.match, item.node)
        end
        row:Show()
        y = y + ROW_HEIGHT + ROW_GAP
        if item.kind == 'add' and item.group ~= root then
            y = y + 6
        end
    end
    for i = #list + 1, #row_pool do
        row_pool[i]:Hide()
        row_pool[i].item = nil
    end

    -- a box around each group, from its header row to its "+ Condition" row
    local boxes = 0
    for _, item in ipairs(list) do
        if item.kind == 'group' then
            boxes = boxes + 1
            local box = box_pool[boxes]
            if not box then
                box = CreateFrame('Frame', nil, rows_child, 'BackdropTemplate')
                gui.set_frame_style(box, tp.color.panel.background, tp.color.input.border)
                box_pool[boxes] = box
            end
            box:ClearAllPoints()
            box:SetPoint('TOPRIGHT', item.row, 'TOPRIGHT', 2, 3)
            box:SetPoint('BOTTOMLEFT', item.add_row.row, 'BOTTOMLEFT', -INDENT - 2, -4)
            box:SetFrameLevel(rows_child:GetFrameLevel() + 1 + item.depth)
            box:Show()
        end
    end
    for i = boxes + 1, #box_pool do
        box_pool[i]:Hide()
    end

    style_match(root_match_row, root)
    rows_child:SetHeight(y + 8)
    empty_hint:SetShown(#root.items == 0)
    update_builder_words()
end

function M.update_builder()
    rebuild()
end

function M.update_builder_words()
    if words_text then
        words_text:SetTextColor(tp.color.text.enabled())
        words_text:SetText(builder_words())
    end
end

function M.show_builder_error(error)
    if words_text then
        words_text:SetTextColor(tp.color.orange()) -- (a thing to fix: the caution color)
        words_text:SetText('The search bar text cannot be shown here yet: ' .. (error or 'unknown error') .. '. Fix it there, or press Clear all.')
    end
end

-- Layout ---------------------------------------------------------------------------------------------

do
    -- (the column's heading in the label gray, as a side panel section's: the accent and capitals until
    -- 2026-11-26's polish)
    local title = caption(frame.filter, 'Which items', gui.font_size.small, tp.color.label.enabled)
    M.builder_items_title = title
    title:SetPoint('TOPLEFT', 14, -12)
    local note = caption(frame.filter, 'Asked from the auction house. The narrower, the faster.', gui.font_size.small)
    note:SetPoint('TOPLEFT', 14, -28)
end

do
    local title = caption(frame.filter, 'Only show auctions where', gui.font_size.small, tp.color.label.enabled)
    M.builder_where_title = title
    title:SetPoint('TOPLEFT', RIGHT_X, -12)
    local note = caption(frame.filter, 'Checked on every result as it comes in.', gui.font_size.small)
    note:SetPoint('TOPLEFT', RIGHT_X, -28)

    local of_these = caption(frame.filter, 'of these', gui.font_size.medium)
    of_these:SetPoint('TOPRIGHT', -16, -16)
    local row, all, any = match_row(frame.filter, function() return get_builder_root().mode end, function(mode)
        get_builder_root().mode = mode
        sync_builder()
        update_builder()
    end, 'An auction is shown only when every condition below is true. Faded while there are fewer than two conditions here: then it makes no difference.',
        'An auction is shown when at least one condition below is true. Faded while there are fewer than two conditions here: then it makes no difference.')
    row:SetPoint('RIGHT', of_these, 'LEFT', -8, 0)
    local match = caption(frame.filter, 'Match', gui.font_size.medium)
    match:SetPoint('RIGHT', row, 'LEFT', -8, 0)
    root_match_row, root_all_button, root_any_button = row, all, any
end

do
    local box = CreateFrame('Frame', nil, frame.filter, 'BackdropTemplate')
    gui.set_frame_style(box, tp.color.input.background, tp.color.panel.border)
    box:SetPoint('BOTTOMLEFT', frame.filter, 'BOTTOMLEFT', RIGHT_X, 10)
    box:SetPoint('BOTTOMRIGHT', frame.filter, 'BOTTOMRIGHT', -16, 10)
    box:SetHeight(52)
    local label = caption(box, 'In words:', gui.font_size.small)
    label:SetPoint('TOPLEFT', 10, -8)
    local text = caption(box, '', gui.font_size.small, tp.color.text.enabled)
    text:SetPoint('TOPLEFT', label, 'TOPRIGHT', 8, 0)
    text:SetPoint('RIGHT', -10, 0)
    text:SetJustifyH('LEFT')
    text:SetJustifyV('TOP')
    text:SetWordWrap(true)
    text:SetHeight(40)
    words_box, words_text = box, text
    M.builder_words_text = text
end

do
    local scroll = CreateFrame('ScrollFrame', nil, frame.filter)
    scroll:SetPoint('TOPLEFT', frame.filter, 'TOPLEFT', RIGHT_X, -50)
    scroll:SetPoint('BOTTOMRIGHT', words_box, 'TOPRIGHT', 0, 8)
    scroll:EnableMouseWheel(true)
    local child = CreateFrame('Frame', nil, scroll)
    child:SetSize(1, 1)
    scroll:SetScrollChild(child)
    scroll:SetScript('OnMouseWheel', function(self, delta)
        local max_scroll = max(0, child:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(tp.bounded(0, max_scroll, self:GetVerticalScroll() - delta * (ROW_HEIGHT + ROW_GAP)))
    end)
    scroll:SetScript('OnSizeChanged', function() rebuild() end)
    rows_frame, rows_child = scroll, child

    empty_hint = caption(frame.filter, 'No conditions yet, so every auction the search finds is shown. Add one to narrow it down.', gui.font_size.small)
    empty_hint:SetPoint('TOPLEFT', scroll, 'TOPLEFT', 4, -(ROW_HEIGHT + ROW_GAP + 10))
    empty_hint:SetPoint('RIGHT', scroll, 'RIGHT', -4, 0)
    empty_hint:SetJustifyH('LEFT')
    empty_hint:SetWordWrap(true)
end

-- Clear all and Save search, links at the right end of row 2 on this page, as the Saved searches page has Save
-- search (since the final critique, 2026-11-26: they were buttons in the window's foot)
do
    local save = gui.link(frame.filter, gui.ROW_FONT)
    save:SetHeight(gui.CONTROL_HEIGHT)
    save:SetPoint('RIGHT', pages_row, 'RIGHT', 0, 0)
    save:SetText('Save search')
    save:fit()
    save:SetScript('OnClick', function()
        save_favorite(search_box:GetText())
    end)
    tooltip(save, 'Save search', 'Saves the search in the box as a favorite.')

    local clear = gui.link(frame.filter, gui.ROW_FONT)
    clear:SetHeight(gui.CONTROL_HEIGHT)
    clear:SetPoint('RIGHT', save, 'LEFT', -gui.GROUP_GAP, 0)
    clear:SetText('Clear all')
    clear:fit()
    clear:SetScript('OnClick', clear_builder)
    tooltip(clear, 'Clear all', 'Empties the builder and the search bar.')
    M.builder_clear_button, M.builder_save_button = clear, save
end

-- typing in the search bar while the builder is open shows the change here too
do
    local change = search_box.change
    search_box.change = function(self, is_user_input)
        do (change or pass)(self, is_user_input) end
        if is_user_input and frame.filter:IsShown() and not is_syncing() then
            load_builder()
        end
    end
end
