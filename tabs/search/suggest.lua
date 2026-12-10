select(2, ...) 'tp.tabs.search'

local tp = require 'tp'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local gui = require 'tp.gui'
local price = require 'tp.core.price'

-- Trade Prince (the owner, 2026-11-24, with a picture of Goldwright's Look up box: "Can we also add
-- autocomplete suggestions when searching like goldwright does?"). While an item's name is typed
-- in the search box, a list drops under it with the items it could be: icon, name in its quality
-- color, and what it usually costs. A click, or the arrow keys and Enter, searches for that item.
-- The box's own completion (the rest of the first match written into the box, util/completion.lua)
-- stays as it is; this is the same names seen as a list.
--
-- The names are the ones Trade Prince has seen on the auction house (tp.account_data.
-- auctionable_items, in lower case, shortest first, with their IDs in item_ids): nothing is asked
-- of the game or of another addon. Only the approach is Goldwright's; the code is written anew.

SUGGESTIONS = 8
local MIN_LETTERS = 2
local ROW = 22

-- a name kept in lower case, as the game would write it: each word with a capital, the small ones
-- inside it without ("bolt of runecloth": "Bolt of Runecloth")
local SMALL = {of = true, the = true, ['and'] = true, ['in'] = true, to = true, ['for'] = true, a = true, an = true}
local function title_case(name)
    local first = true
    return (gsub(name, "([%a'][%w']*)", function(word)
        local small = not first and SMALL[word]
        first = false
        return small and word or (strupper(strsub(word, 1, 1)) .. strsub(word, 2))
    end))
end

-- the items a typed text could be: those whose name starts with it first, then those with a word
-- starting with it, then the rest that hold it; the shortest names first within each
function M.suggestions(text, most)
    most = most or SUGGESTIONS
    local typed = strlower(tp.trim(text or ''))
    if strlen(typed) < MIN_LETTERS or strfind(typed, '[/;]') then
        return {}
    end
    local starts, words, holds = {}, {}, {}
    for _, name in ipairs(tp.account_data.auctionable_items or empty) do
        local at = strfind(name, typed, 1, true)
        if at == 1 then
            tinsert(starts, name)
            if #starts >= most then
                break
            end
        elseif at and #words < most and strsub(name, at - 1, at - 1) == ' ' then
            tinsert(words, name)
        elseif at and #holds < most then
            tinsert(holds, name)
        end
    end
    local list = {}
    for _, names in ipairs{starts, words, holds} do
        for _, name in ipairs(names) do
            if #list < most then
                local item_id = tp.account_data.item_ids and tp.account_data.item_ids[name]
                local item = item_id and info.item(item_id)
                tinsert(list, {
                    key = name,
                    item_id = item_id,
                    -- as the game writes it once it knows the item; until then with capitals
                    name = item and item.name or title_case(name),
                    quality = item and item.quality or item_id and C_Item.GetItemQualityByID(item_id) or 1,
                    texture = item and item.texture or item_id and C_Item.GetItemIconByID(item_id) or nil,
                    usual = item_id and price.usual(item_id .. ':0', item_id) or nil,
                })
            end
        end
    end
    return list
end

local menu, rows, shown, chosen = nil, {}, {}, 0

-- the row chosen with the arrow keys is lit
local function mark()
    for i, row in ipairs(rows) do
        if i == chosen then row.lit:Show() else row.lit:Hide() end
    end
end

-- search for one of the items listed
function M.pick_suggestion(index)
    local item = shown[index]
    if not item then
        return false
    end
    hide_suggestions()
    search_box:ClearFocus()
    if not (item.item_id and search_item(item.item_id)) then
        -- the game does not know the item yet: by its name, exactly
        set_filter(item.key .. '/exact')
        execute(nil, false)
    end
    return true
end

local function create_menu()
    menu = CreateFrame('Frame', nil, frame, 'BackdropTemplate')
    gui.set_menu_style(menu)
    menu:SetFrameStrata('DIALOG')
    menu:EnableMouse(true)
    menu:Hide()
    for i = 1, SUGGESTIONS do
        local row = CreateFrame('Button', nil, menu)
        row:SetHeight(ROW)
        row:SetPoint('TOPLEFT', 4, -4 - (i - 1) * ROW)
        row:SetPoint('TOPRIGHT', -4, -4 - (i - 1) * ROW)
        row.highlight = gui.add_highlight(row) -- (the shared one: the look's, not the game's quest list art)
        row.lit = row:CreateTexture(nil, 'BACKGROUND')
        row.lit:SetAllPoints()
        gui.texture_color(row.lit, tp.color.selected)
        row.lit:Hide()
        row.icon = row:CreateTexture(nil, 'ARTWORK')
        row.icon:SetSize(18, 18)
        row.icon:SetPoint('LEFT', 4, 0)
        row.icon:SetTexCoord(.06, .94, .06, .94)
        row.price = gui.label(row, gui.font_size.small)
        row.price:SetPoint('RIGHT', -6, 0)
        row.price:SetJustifyH('RIGHT')
        gui.text_color(row.price, tp.color.text.enabled)
        row.name = gui.label(row, gui.font_size.small)
        row.name:SetPoint('LEFT', row.icon, 'RIGHT', 8, 0)
        row.name:SetPoint('RIGHT', row.price, 'LEFT', -8, 0)
        row.name:SetJustifyH('LEFT')
        row.name:SetWordWrap(false)
        row:SetScript('OnClick', function() pick_suggestion(i) end)
        rows[i] = row
    end
    -- closed once neither the box nor the list is in use (a press on a row takes the box's focus
    -- before the row gets its click, so the list stays while the mouse is over it)
    menu:SetScript('OnUpdate', function(self)
        if not search_box:HasFocus() and not self:IsMouseOver() then
            self:Hide()
        end
    end)
    frame:HookScript('OnHide', function() menu:Hide() end)
    M.suggest_menu, M.suggest_rows = menu, rows
end

function M.hide_suggestions()
    chosen = 0
    if menu then
        menu:Hide()
    end
end

-- the list for what is typed in the box now (box.typed: what the player typed, without the rest
-- the box's completion wrote after it)
function M.show_suggestions(text)
    shown = suggestions(text)
    chosen = 0
    if #shown == 0 then
        hide_suggestions()
        return
    end
    if not menu then
        create_menu()
    end
    for i, row in ipairs(rows) do
        local item = shown[i]
        if item then
            row.icon:SetTexture(item.texture)
            row.name:SetText(item.name)
            local color = ITEM_QUALITY_COLORS[item.quality or 1] or ITEM_QUALITY_COLORS[1]
            row.name:SetTextColor(color.r, color.g, color.b)
            row.price:SetText(item.usual and money.to_short(ceil(item.usual)) or tp.color.gray('no price'))
            row:Show()
        else
            row:Hide()
        end
    end
    mark()
    menu:ClearAllPoints()
    menu:SetPoint('TOPLEFT', search_box, 'BOTTOMLEFT', 0, -2)
    gui.set_size(menu, max(320, search_box:GetWidth() or 0), #shown * ROW + 8)
    menu:Show()
end

-- the arrow keys go through the list; true when there was a list to go through
function M.step_suggestion(by)
    if not (menu and menu:IsShown()) or #shown == 0 then
        return false
    end
    chosen = (chosen + by) % (#shown + 1) -- (0: none, back in the box)
    mark()
    return true
end

-- Enter: the item chosen with the arrow keys, if one is
function M.pick_chosen_suggestion()
    return menu ~= nil and menu:IsShown() and chosen > 0 and pick_suggestion(chosen)
end

-- for tests
function M.chosen_suggestion()
    return chosen
end
