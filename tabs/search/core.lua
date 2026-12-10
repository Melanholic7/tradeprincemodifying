select(2, ...) 'tp.tabs.search'

local tp = require 'tp'
local info = require 'tp.util.info'

local tab = tp.tab 'Search'

RESULTS, SAVED, FILTER = tp.enum(3)

function tp.event.LOADED()
	set_subtab(SAVED)
end

function tab.OPEN()
    frame:Show()
    update_search_listings()
    update_done()
    update_fast_switch()
    resume_held_live()
end

function tab.CLOSE()
    hold_live()
    current_search().table:SetSelectedRecord()
    hide_quick_menu()
    frame:Hide()
    update_done()
end

-- An exact search for an item by its ID: what a right-click on a row does in every tab. Returns
-- false when the game does not know the item (it has dropped the item's data): nothing happens
-- then, where the right-click raised an error.
function M.search_item(item_id)
	local item_info = item_id and info.item(item_id)
	if not item_info then
		return false
	end
	set_filter(strlower(item_info.name) .. '/exact')
	execute(nil, false)
	return true
end

function tab.USE_ITEM(item_id)
	search_item(item_id)
end

-- A right-click on a row in any other tab: to the Search tab, searching for the row's item. When the
-- game does not know the item it cannot be searched for by name, and the tab stays where it is
-- (2026-11-24: each tab had its own copy of this; four of the six went to the Search tab first and
-- then did nothing).
-- (2026-11-30) Nor away from the auction house, where the Search tab cannot be opened (tp.set_tab).
function M.find_item(item_id)
	if not (item_id and info.item(item_id)) then
		return false
	end
	if not tp.set_tab(1) then
		return false
	end
	return search_item(item_id)
end

-- the page shown (RESULTS, SAVED or FILTER): its choice in row 2 is marked (frame.lua, pages)
shown_page = nil

function set_subtab(tab)
    shown_page = tab
    pages:light()
    frame.results:Hide()
    frame.saved:Hide()
    frame.filter:Hide()

    if tab == RESULTS then
        frame.results:Show()
    elseif tab == SAVED then
        frame.saved:Show()
    elseif tab == FILTER then
        frame.filter:Show()
        load_builder()
    end
    update_done()
    update_results_summary(true)
end

function M.set_filter(filter_string)
	search_box:SetFocus()
    search_box:SetText(filter_string)
end

function add_filter(filter_string)
    local old_filter_string = search_box:GetText()
    old_filter_string = tp.trim(old_filter_string)

    if old_filter_string ~= '' then
        old_filter_string = old_filter_string .. ';'
    end

    set_filter(old_filter_string .. filter_string)
end

