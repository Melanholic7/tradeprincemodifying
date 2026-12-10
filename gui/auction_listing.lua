select(2, ...) 'tp.gui.auction_listing'

local tp = require 'tp'
local info = require 'tp.util.info'
local sort_util = require 'tp.util.sort'
local money = require 'tp.util.money'
local history = require 'tp.core.history'
local gui = require 'tp.gui'

-- Forever: prices default to per item. Item rows are single items anyway, and a commodity row's
-- "stack" is everything listed at that price, so its total is rarely what you want to compare.
price_per_unit, percentage_for_bid = true, false

-- a table's header: its words in the label gray over a hairline, 24 high (27 with the game's column
-- tab art, until 2026-11-26)
local HEAD_HEIGHT = 24
local HEAD_SPACE = 2
-- a title's words in from its cell's edges as a row's words are (create_row): gui.CELL_INSET (1 until the final
-- critique of 2026-11-26, its issue 10)
local HEAD_INSET = gui.CELL_INSET

-- Forever: labels come from the auction house's time left bands.
-- Trade Prince (2026-11-26, the critique's issue 5: four colors for one column): white, the cell's own
-- color, and only Short in the caution orange: under 30 minutes is the one that asks for a look.
local TIME_LEFT_STRINGS = {
    tp.color.orange(info.time_left_label(1)), -- Short
    info.time_left_label(2), -- Medium
    info.time_left_label(3), -- Long
    info.time_left_label(4), -- Very Long
}

-- which row a record goes
-- in. Gear auctions at one buyout price share a row, whoever sells them and whatever time they have
-- left; the auction house hands them over per seller and time left (four sellers at 11s were four
-- rows). Trade goods come grouped by price already; an auction with no buyout keeps its own row,
-- so different bids never hide behind one. Tables that list each auction
-- apart (one_row_each: Auctions, Bids, Sniper) do not use it.
function M.price_group(record)
    if record.commodity or record.fast or (record.buyout_price or 0) == 0 then
        return record.search_signature
    end
    return tp.join({record.price_key or record.item_key, record.buyout_price, record.count or 1, record.sale_status or 0,
        info.is_player(record.owner) and 1 or 0, record.high_bidder and 1 or 0}, ':')
end

-- An amount in a table's cell, in only the parts it has (util/money.lua), white unless color is given. In the
-- narrow layout (NARROW_WIDTH: the side panel open beside the table) in at most two coins, rounded up so it
-- never says less than is paid (money.to_short; 2026-11-26, the renderer: "11g 87s 50c" did not fit the
-- Deals table's 74 there). The selected row's whole amounts are in the side panel and the buy bar. Every
-- table's money columns write by it; a table that keeps its cells' words (the Deals tab) keeps them by
-- rt.narrow too. (The Results table, whose figures are in no side panel, writes its amounts in two coins at
-- every width: tabs/results/frame.lua.)
function M.money_text(cell, amount, color)
    if cell.rt and cell.rt.narrow then
        return money.to_short(amount, color)
    end
    return money.to_string(amount, true, nil, color)
end
-- money made or lost in a table's cell ("+1g 06s" in green, "-39s" in red), as money_text: in two coins at most
-- in the narrow layout
function M.signed_text(cell, amount)
    return money.signed(amount, cell.rt and cell.rt.narrow)
end

-- Forever names the seller only when one player sells at a row's price. Your own name in the
-- cell's white, as any seller's (Trade Prince, 2026-11-26, the second critique's issue 4: it was the yellow of
-- what is yours, a hue beside the accent; your name says it). Nothing where the game names no seller (it
-- said "?" until 2026-11-26: Forever's bids name none, Code: AuctionHouseDocumentation.lua's BidInfo), and the
-- cell gui.MISSING (seller_cell, the final critique's issue 10); a column of no seller at all takes no room
-- (no_data).
function M.seller_text(record)
    -- a row of several sellers' auctions at one price (UpdateRowInfo)
    if (record.group_sellers or 0) > 1 then
        return tp.color.label.enabled(record.group_sellers .. ' sellers')
    elseif record.owner then
        return record.owner
    elseif (record.seller_count or 0) > 1 then
        return tp.color.label.enabled(record.seller_count .. ' sellers')
    end
    return ''
end
-- a Seller cell's words: who sells, nil where the game names nobody (the cell then says gui.MISSING)
local function seller_cell(record)
    local text = seller_text(record)
    return text ~= '' and text or nil
end
-- whether a row says who sells (seller_text), asked without making its words
local function no_seller(record)
    return record.fast or not (record.owner or (record.group_sellers or 0) > 1 or (record.seller_count or 0) > 1)
end
-- a fast mode row knows no auction of its own yet: no time left, seller or bid (Every auction reads them)
local function fast_row(record)
    return record.fast
end

-- An item as a table shows it, by its ID (and the name a log kept, while the game has not loaded it): the name, the
-- name as shown (in its quality color), the link, the icon, its quality (for item_icon's ring) and whether it is
-- missing: true while the game has not loaded it, when the
-- name is the log's or "item 14046", the icon a question mark and the link the bare item (the game is asked for it,
-- and the table fills in again when it answers: GET_ITEM_INFO_RECEIVED). The Results and Professions tabs.
UNKNOWN_ICON = [[Interface\Icons\INV_Misc_QuestionMark]]
function M.item_look(id, logged)
    local known = info.item(id)
    local name = logged or known and known.name
    if type(name) ~= 'string' or name == '' then
        name = 'item ' .. id
    end
    if not known then
        info.request_item(id)
        return name, name, 'item:' .. id, UNKNOWN_ICON, nil, true
    end
    local link = type(known.link) == 'string' and known.link ~= '' and known.link or ('item:' .. id)
    return name, tp.quality_text(name, known.quality), link, known.texture or UNKNOWN_ICON, known.quality
end

-- the room left of an item's icon: the icon's picture (2 in from its button) starts at the cell's inset, under
-- the column's title (gui.CELL_INSET); a row of a price under its item (indented) 10 further
local ICON_ROOM = gui.CELL_INSET - 2
function M.item_column_init(rt, cell)
    local spacer = CreateFrame('Frame', nil, cell)
    spacer:SetPoint('TOPLEFT', 0, 0)
    spacer:SetHeight(rt.ROW_HEIGHT)
    spacer:SetWidth(ICON_ROOM)
    cell.spacer = spacer

    local iconBtn = CreateFrame('Button', nil, cell)
    iconBtn:SetPoint('TOPLEFT', spacer, 'TOPRIGHT')
    iconBtn:SetHeight(rt.ROW_HEIGHT)
    iconBtn:SetWidth(rt.ROW_HEIGHT)
    iconBtn:SetScript('OnEnter', rt.OnIconEnter)
    iconBtn:SetScript('OnLeave', rt.OnIconLeave)
    iconBtn:SetScript('OnClick', rt.OnIconClick)
    iconBtn:SetScript('OnDoubleClick', rt.OnIconDoubleClick)
    local icon = iconBtn:CreateTexture(nil, 'ARTWORK')
    icon:SetPoint('TOPLEFT', 2, -2)
    icon:SetPoint('BOTTOMRIGHT', -2, 2)
    icon:SetTexCoord(.08, .92, .08, .92)
    -- a one-pixel ring in the item's quality color round its icon (DaylightUI's item rows, 2026-11-30; item_icon)
    cell.ring = gui.outline(iconBtn, 1)
    cell.ring:SetShown(false)

    cell.iconBtn = iconBtn
    cell.icon = icon

    cell.text:ClearAllPoints()
    cell.text:SetPoint('TOPLEFT', iconBtn, 'TOPRIGHT', 2, 0)
    cell.text:SetPoint('BOTTOMRIGHT', -gui.CELL_INSET, 0)
end

-- An item cell's icon (item_column_init's): record.texture, ringed in record.quality's color where the quality is known.
-- Every table that shows items, whichever way it fills the cell's words (Results, Professions fill their own). (Asked of
-- every row at each redraw: the ring is painted again only when the quality changes.)
function M.item_icon(cell, record)
    cell.icon:SetTexture(record.texture)
    local quality = record.quality
    if cell.ring_quality ~= quality then
        cell.ring_quality = quality
        local color = tp.quality_color(quality)
        if quality and color and color.r then
            cell.ring:SetColor(color.r, color.g, color.b, 1)
            cell.ring:SetShown(true)
        else
            cell.ring:SetShown(false)
        end
    end
end

function M.item_column_fill(cell, record, _, _, _, indented)
	item_icon(cell, record)
	if indented then
		cell.spacer:SetWidth(ICON_ROOM + 10)
		cell.icon:SetAlpha(.5)
		cell.text:SetAlpha(.7)
	else
		cell.spacer:SetWidth(ICON_ROOM)
		cell.icon:SetAlpha(1)
		cell.text:SetAlpha(1)
	end
	if record.fast then
		-- a fast mode row: the item's own name and quality from the item list
		local color = ITEM_QUALITY_COLORS[record.quality or 1]
		cell.text:SetText(color and color.hex and (color.hex .. record.name .. FONT_COLOR_CODE_CLOSE) or record.name)
	else
		cell.text:SetText(gsub(record.link, '[%[%]]', ''))
	end
end

-- the level an item needs is colored by how far it is from the player's,
-- like quests: red 5 or more levels above, orange 3 to 4, yellow 1 to 2; green
-- once the player can use it, and gray when far below (outgrown). "Far below" is the level under
-- which Classic's monsters and quests turn gray, as players documented it (Wowpedia, "Mob
-- experience"); nothing is gray up to level 5.
-- Trade Prince (2026-11-26, the critique's issue 5: green and red are for money made and lost): above
-- the player's level in the caution orange, however far (the number says it); usable in white;
-- outgrown in gray, as before.
function M.gray_level(player_level)
    if player_level <= 5 then
        return 0
    elseif player_level <= 39 then
        return player_level - floor(player_level / 10) - 5
    end
    return player_level - floor(player_level / 5) - 1
end

function M.requirement_color(requirement, player_level)
    if requirement > player_level then
        return tp.color.orange
    elseif requirement > gray_level(player_level) then
        return tp.color.text.enabled
    end
    return tp.color.trivial
end

-- columns shared by the tables. The required level, then the item level (gear only),
-- then the item. build 2: the levels go before the name,
-- so the units for sale after it never sit next to another column of plain numbers; build 4: "Req
-- first always".
function M.requirement_column()
    return {
        -- ("Lvl" since 0.10, item 16: "Req" was a workshop word; the game's own auction house says "Lvl". The column
        -- stays first, the owner's: "let keep it")
        title = 'Lvl',
        tip = 'The level a character needs to use it. Orange: above your level. Gray: far below it.',
        -- (.03 and at most 40 until the cells' words stood gui.CELL_INSET in, 2026-11-26: "Req" was cut beside the
        -- side panel; the Item column gave the .005)
        width = .035,
        max = 45,
        align = 'RIGHT',
        fill = function(cell, record)
            local requirement = max(record.requirement or 0, 1)
            -- a Sniper deal that is gone is dimmed
            local color = record.deal_gone and tp.color.label.disabled or requirement_color(requirement, UnitLevel'player')
            cell.text:SetText(color(requirement))
        end,
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.requirement or 0, record_b.requirement or 0, desc)
        end,
    }
end

function M.item_level_column()
    return {
        title = 'iLvl',
        tip = 'Item level: how strong the item is. It also decides what disenchanting gives. Left out beside the sheet (the item\'s tooltip says it).',
        hide_narrow = true,
        -- (2026-11-26: a column of trade goods only, which have no item level here, takes no room: no_data)
        no_data = function(record) return (record.item_level or 0) == 0 end,
        width = .03,
        max = 40,
        align = 'RIGHT',
        fill = function(cell, record)
            local item_level = record.item_level
            if not item_level or item_level == 0 then
                cell.text:SetText(gui.MISSING)
                return
            end
            cell.text:SetText(record.deal_gone and tp.color.label.disabled(item_level) or item_level)
        end,
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.item_level or 0, record_b.item_level or 0, desc)
        end,
    }
end

-- Trade Prince: a column whose cell says text(record) and that sorts by value(record), never by the
-- text; a record without a value stays at the bottom whichever way it is sorted (the Results and
-- Craft tabs, the upgrade columns). (A short(record) for the narrow layout went on 2026-11-26: the Results
-- table, its one user, writes its amounts in two coins at every width.)
function M.value_column(title, width, align, tip, text, value)
    return {
        title = title,
        tip = tip,
        width = width,
        align = align,
        fill = function(cell, record)
            cell.text:SetText(text(record))
        end,
        cmp = function(a, b, desc)
            local missing = desc and -math.huge or math.huge
            return sort_util.compare(value(a) or missing, value(b) or missing, desc)
        end,
    }
end

-- units: the units on this row (or of all rows of a collapsed item), own_units: the player's.
-- Trade Prince (2026-11-26, the second critique's issue 4: hues outside the palette by the accent): every
-- count white; yours in brackets, the brackets the mark (they were yellow), and a row that holds several
-- prices says so in its tip and its click line (its count was the blue of a link).
local function quantity_column(title)
    return {
        title = title,
        narrow = 'Qty',
        tip = 'How many are for sale at this price; in brackets, how many of them are yours. A row that holds several prices of one item: double-click it to see each.',
        width = .065,
        max = 90,
        align = 'RIGHT',
        fill = function(cell, record, units, own_units)
            local text = units and units > 0 and units or gui.MISSING
            if own_units and own_units > 0 then
                text = text .. ' (' .. own_units .. ')'
            end
            cell.text:SetText(text)
        end,
        -- an item's row sorts by all of it, as it shows: its first price alone put "18 (1)" below a
        -- 17
        row_cmp = function(row_a, row_b, desc)
            return sort_util.compare(row_a.totalUnits or 0, row_b.totalUnits or 0, desc)
        end,
        -- a row of several auctions at one price sorts by all it holds, as it shows
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.count * (record_a.group_count or record_a.auction_count or 1), record_b.count * (record_b.group_count or record_b.auction_count or 1), desc)
        end,
    }
end

-- an auction without a starting bid carries its buyout as the bid price, so it looked
-- biddable at the buyout; most Forever gear is
-- buyout only. Same rule as the buy bar's Bid button.
function M.biddable(record)
    return record.high_bidder or (record.high_bid or 0) > 0 or (record.buyout_price or 0) == 0 or (record.bid_price or 0) < record.buyout_price
end

-- Trade Prince (2026-11-26, the second critique's issue 7: at about 2000 wide a name sat about 1,000 from its
-- figures): the Item column of every table of auctions (Deals, Search, Bids, Auctions, Results) takes at most
-- this. Past it every column is at its max, and the rest of the row is left empty at the right
-- (ResizeColumns); no table's Item comes near it at the smallest window (about 350 at most, the Search
-- table's with its Bid column hidden).
M.ITEM_MAX = 420

-- A column's title is one line in sentence case, and fits the column at the smallest window; what qualifies
-- it ("for one", "of the bid") is in its tip (2026-11-26, the second critique's issue 1: two-line titles in a
-- header 24 high).
-- The Search tab's table and the Bids tab's: every column names the most it takes (max), so at about 2000
-- wide the figures stay by the item (ResizeColumns). Each max is over its column's share at the smallest
-- window (1000 wide), also with the Bid columns hidden, so nothing changes there.
M.search_columns = {
    requirement_column(),
    item_level_column(),
    {
        title = 'Item',
        tip = 'The item, in its quality color. Hover a row for its tooltip; click it to see its auctions or to choose it; right-click to search for it.',
        width = .29,
        max = ITEM_MAX,
        init = item_column_init,
        fill = item_column_fill,
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.name, record_b.name, desc)
        end,
    },
    quantity_column('For sale'),
    {
        title = 'Time left',
        narrow = 'Time',
        tip = 'How long the auction still runs: Short is under 30 minutes, Medium under 2 hours, Long under 12 hours, Very Long more. Not shown for a fast search (Every auction reads it).',
        width = .065,
        max = 80,
        align = 'RIGHT',
        no_data = fast_row,
        fill = function(cell, record)
            -- a fast mode row does not know its auctions yet
            cell.text:SetText(not record.fast and TIME_LEFT_STRINGS[record.duration or 0] or gui.MISSING)
        end,
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.duration or 0, record_b.duration or 0, desc)
        end,
    },
    {
        title = 'Seller',
        tip = 'Who is selling it. Empty where the search read prices without the sellers (Every auction reads them); not shown when no row names one, or beside the sheet.',
        hide_narrow = true,
        width = .13,
        max = 160,
        align = 'LEFT',
        no_data = no_seller,
        fill = function(cell, record)
            cell.text:SetText(not record.fast and seller_cell(record) or gui.MISSING)
        end,
        cmp = function(record_a, record_b, desc)
            -- a row of several sellers ("4 sellers") sorts with the other unnamed ones, not by the
            -- name of the one auction it keeps
            local owner_a = (record_a.group_sellers or 1) <= 1 and record_a.owner
            local owner_b = (record_b.group_sellers or 1) <= 1 and record_b.owner
            if not owner_a and not owner_b then
                return sort_util.EQ
            elseif not owner_a then
                return sort_util.GT
            elseif not owner_b then
                return sort_util.LT
            else
                return sort_util.compare(owner_a, owner_b, desc)
            end
        end,
    },
    {
        title = {'Bid each', 'Bid stack'},
        tip = 'What you must bid at least: for one, or for the whole stack (right-click the header to switch). Gear can be bid on; trade goods are bought outright. Yours in brackets; another\'s bid in orange.',
        bid = true,
        -- (a fast mode row does not know its bids; a trade good takes none)
        no_data = function(record) return record.fast or record.commodity end,
        width = .125,
        max = 160,
        align = 'RIGHT',
        toggle = 'price_per_unit',
        fill = function(cell, record)
            -- Forever: commodities cannot be bid on; a fast mode row does not know its bids
            if record.fast or record.commodity or not biddable(record) then
                cell.text:SetText(gui.MISSING)
                return
            end
            local price
            if record.high_bidder then
                price = price_per_unit and ceil(record.high_bid / record.count) or record.high_bid
            else
                price = price_per_unit and ceil(record.unit_bid_price) or record.bid_price
            end
            -- your own bid in brackets, the mark of what is yours (as your own units; it was yellow), white;
            -- another player's in orange, a caution: someone is ahead of you
            if record.high_bidder then
                cell.text:SetText('(' .. money_text(cell, price) .. ')')
            else
                cell.text:SetText(money_text(cell, price, record.high_bid ~= 0 and tp.color.orange or nil))
            end
        end,
        cmp = function(record_a, record_b, desc)
            local price_a
            if record_a.high_bidder then
                price_a = price_per_unit and record_a.high_bid / record_a.count or record_a.high_bid
            else
                price_a = price_per_unit and record_a.unit_bid_price or record_a.bid_price
            end
            local price_b
            if record_b.high_bidder then
                price_b = price_per_unit and record_b.high_bid / record_b.count or record_b.high_bid
            else
                price_b = price_per_unit and record_b.unit_bid_price or record_b.bid_price
            end
            if record_a.high_bidder and not record_b.high_bidder then
	            return sort_util.GT
            elseif record_b.high_bidder and not record_a.high_bidder then
	            return sort_util.LT
            end
            if price_a == price_b then
				if record_a.high_bid == 0 and record_b.high_bid ~= 0 then
		            return sort_util.GT
	            elseif record_b.high_bid == 0 and record_a.high_bid ~= 0 then
		            return sort_util.LT
	            end
            end
            return sort_util.compare(price_a, price_b, desc)
        end,
    },
    {
        title = {'Buyout each', 'Buyout stack'},
        tip = 'What one costs to buy now, or the whole stack (right-click the header to switch).',
        width = .125,
        max = 160,
        align = 'RIGHT',
        toggle = 'price_per_unit',
        fill = function(cell, record)
            local price = price_per_unit and ceil(record.unit_buyout_price) or record.buyout_price
            cell.text:SetText(price > 0 and money_text(cell, price) or gui.MISSING)
        end,
        cmp = function(record_a, record_b, desc)
            local price_a = price_per_unit and record_a.unit_buyout_price or record_a.buyout_price
            local price_b = price_per_unit and record_b.unit_buyout_price or record_b.buyout_price
            price_a = price_a > 0 and price_a or (desc and -math.huge or math.huge)
            price_b = price_b > 0 and price_b or (desc and -math.huge or math.huge)

            return sort_util.compare(price_a, price_b, desc)
        end,
    },
    {
        -- "% of usual" everywhere (was "% Hist. Value"). Of the buyout or of the bid
        -- (a right-click on the header): its title the same, its tip says which (it was "(bid)" on a second
        -- line until 2026-11-26: the second critique's issue 1)
        title = {'% of usual', '% of usual'},
        narrow = {'% usual', '% usual'},
        tip = function()
            return (percentage_for_bid and 'The bid' or 'The buyout') .. ' as a share of what the item usually costs (right-click the header for the '
                .. (percentage_for_bid and 'buyout\'s' or 'bid\'s') .. '). Green is cheap, white about usual, orange dear, red far above it. A dash: no usual price known.'
        end,
        width = .08,
        max = 100,
        align = 'RIGHT',
        toggle = 'percentage_for_bid',
        fill = function(cell, record)
            local primary, secondary = record_percentage(record)
            cell.text:SetText((primary or secondary) and gui.percentage_historical(primary or secondary, not primary) or gui.MISSING)
        end,
        cmp = function(record_a, record_b, desc)
            local pct_a = record_percentage(record_a) or (desc and -math.huge or math.huge)
            local pct_b = record_percentage(record_b) or (desc and -math.huge or math.huge)
            return sort_util.compare(pct_a, pct_b, desc)
        end,
    },
}

-- The Search tables' three upgrade columns (Upgrade, Per gold, Pick), last in their list: made here so every table has
-- them from the start (a table makes its columns with it, M.new), and filled by the Upgrades part as it loads
-- (TradePrince_Upgrades, gui/upgrade.lua: these same tables, so what compares or sizes them finds them). Without the part
-- they stay as they are: no width, no words, nothing to sort by. (2026-12-02; gui/upgrade.lua appended its own until
-- then. Centred, as all three are drawn: a row's cells take their column's alignment when made.)
M.upgrade_columns = {}
for i = 1, 3 do
    local column = {title = '', width = 0, align = 'CENTER', fill = function(cell) cell.text:SetText('') end,
        cmp = function() return sort_util.EQ end}
    upgrade_columns[i] = column
    tinsert(search_columns, column)
end

-- (the Auctions tab has its own columns since 0.4, tabs/auctions/frame.lua; the old list that stood
-- here was unused and is gone, 0.8.2.1)

M.bids_columns = {
    requirement_column(),
    item_level_column(),
    {
        title = 'Item',
        tip = 'The item you bid on, in its quality color.',
        width = .29,
        max = ITEM_MAX,
        init = item_column_init,
        fill = item_column_fill,
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.name, record_b.name, desc)
        end,
    },
    quantity_column('Quantity'),
    {
        title = 'Time left',
        narrow = 'Time',
        tip = 'How long the auction still runs. When it ends, the highest bidder gets the item.',
        -- (.055 and at most 70 until the cells' words stood gui.CELL_INSET in: "Time left" no longer fit it
        -- across the body; as the Search table's since)
        width = .065,
        max = 80,
        align = 'RIGHT',
        fill = function(cell, record)
            cell.text:SetText(TIME_LEFT_STRINGS[record.duration or 0] or gui.MISSING)
        end,
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.duration, record_b.duration, desc)
        end,
    },
    {
        title = 'Seller',
        tip = 'Who is selling it, where the game says.',
        width = .13,
        max = 160,
        align = 'LEFT',
        -- (Forever names no seller of a bid, Code: BidInfo has none: the column takes no room then)
        no_data = no_seller,
        fill = function(cell, record)
            cell.text:SetText(seller_cell(record) or gui.MISSING)
        end,
        cmp = function(record_a, record_b, desc)
            -- a row of several sellers ("4 sellers") sorts with the other unnamed ones, not by the
            -- name of the one auction it keeps
            local owner_a = (record_a.group_sellers or 1) <= 1 and record_a.owner
            local owner_b = (record_b.group_sellers or 1) <= 1 and record_b.owner
            if not owner_a and not owner_b then
                return sort_util.EQ
            elseif not owner_a then
                return sort_util.GT
            elseif not owner_b then
                return sort_util.LT
            else
                return sort_util.compare(owner_a, owner_b, desc)
            end
        end,
    },
    {
        title = {'Bid each', 'Bid stack'},
        tip = 'The highest bid now: for one, or for the whole stack (right-click the header to switch).',
        bid = true,
        width = .125,
        max = 160,
        align = 'RIGHT',
        toggle = 'price_per_unit',
        fill = function(cell, record)
            local price
            if record.high_bidder then
                price = price_per_unit and ceil(record.high_bid / record.count) or record.high_bid
            else
                price = price_per_unit and ceil(record.unit_bid_price) or record.bid_price
            end
            cell.text:SetText(money_text(cell, price))
        end,
        cmp = function(record_a, record_b, desc)
            local price_a
            if record_a.high_bidder then
                price_a = price_per_unit and record_a.high_bid / record_a.count or record_a.high_bid
            else
                price_a = price_per_unit and record_a.unit_bid_price or record_a.bid_price
            end
            local price_b
            if record_b.high_bidder then
                price_b = price_per_unit and record_b.high_bid / record_b.count or record_b.high_bid
            else
                price_b = price_per_unit and record_b.unit_bid_price or record_b.bid_price
            end
            return sort_util.compare(price_a, price_b, desc)
        end,
    },
    {
        title = {'Buyout each', 'Buyout stack'},
        tip = 'What it costs to buy now and end the auction: for one, or the whole stack (right-click the header). A dash: it can only be bid on.',
        width = .125,
        max = 160,
        align = 'RIGHT',
        toggle = 'price_per_unit',
        fill = function(cell, record)
            local price = price_per_unit and ceil(record.unit_buyout_price) or record.buyout_price
            cell.text:SetText(price > 0 and money_text(cell, price) or gui.MISSING)
        end,
        cmp = function(record_a, record_b, desc)
            local price_a = price_per_unit and record_a.unit_buyout_price or record_a.buyout_price
            local price_b = price_per_unit and record_b.unit_buyout_price or record_b.buyout_price
            price_a = price_a > 0 and price_a or (desc and -math.huge or math.huge)
            price_b = price_b > 0 and price_b or (desc and -math.huge or math.huge)

            return sort_util.compare(price_a, price_b, desc)
        end,
    },
    {
        title = 'Status',
        tip = 'Whether your bid is still the highest. Outbid, in orange: someone bid more, and your money came back by mail.',
        width = .115,
        max = 140,
        align = 'LEFT',
        fill = function(cell, record)
            local status
            if record.high_bidder then
                status = 'High bidder' -- (a state in words, white; it was the yellow of what is yours)
            else
                status = tp.color.orange'Outbid' -- (a call to act, not money lost: it came back)
            end
            cell.text:SetText(status)
        end,
        cmp = function(record_a, record_b, desc)
            return sort_util.compare(record_a.high_bidder and 1 or 0, record_b.high_bidder and 1 or 0, desc)
        end,
    },
}

function record_percentage(record)
    if not record then return end

    local historical_value = history.value(record.price_key or record.item_key) or 0
    if historical_value > 0 then
        if record.unit_buyout_price > 0 or percentage_for_bid then
            local unit_price = percentage_for_bid and record.unit_bid_price or record.unit_buyout_price
            return tp.round(100 * unit_price / historical_value)
        end
        return nil, tp.round(100 * record.unit_bid_price / historical_value)
    end
end

function M.time_left(code)
    return TIME_LEFT_STRINGS[code]
end

-- An auction's time left to the minute, where its end is known (core/owned.lua, seconds_left): "<1m", "45m", "1h 12m";
-- under 30 minutes in the caution orange, as the step Short is (2026-12-07: the owner, "We should have the exact numbers")
function M.time_left_exact(seconds)
    local text
    if seconds < 60 then
        text = '<1m'
    elseif seconds < 3600 then
        text = floor(seconds / 60) .. 'm'
    else
        text = floor(seconds / 3600) .. 'h ' .. floor(seconds % 3600 / 60) .. 'm'
    end
    return seconds < 30 * 60 and tp.color.orange(text) or text
end

-- Trade Prince (2026-11-26, the renderer: with the side panel open at the smallest window a table is about
-- 670 wide, and some twenty column titles and figures were cut). A column may name a shorter title (narrow:
-- "Time" for "Time left"; a toggle's a pair, as its title is): its header shows it where the whole one does
-- not fit the column (SetTitles, at each layout). Under NARROW_WIDTH a table takes its narrow layout: a column
-- the player can do without while the side panel is open says hide_narrow, and takes no room there. What a
-- column is still says itself on mouse over, by its whole title (M.new). Without the side panel no table at
-- the smallest window is under NARROW_WIDTH (965 there).
M.NARROW_WIDTH = 820

-- the title a column's header shows: a toggle's, the one it is on; short: its short one, when it has one
function M.title_of(column, short)
    local title = short and column.narrow or column.title
    if type(title) == 'table' then
        return title[_M[column.toggle] and 1 or 2]
    end
    return title or ''
end

-- whether a column takes no room: a Bid column while every row is a trade good (hide.bid), one with no data in
-- any row (hide.empty[i]: no_data, UpdateRowInfo), one the narrow layout leaves out (hide_narrow), one not of the
-- few the table keeps beside the sheet at full size (hide.only: titles; SetOnly, 0.10)
local function hidden(column, i, hide, narrow)
    if hide and hide.only and not hide.only[type(column.title) == 'table' and column.title[1] or column.title] then return true end
    if column.bid and hide and hide.bid then return true end
    if hide and hide.empty and hide.empty[i] then return true end
    return narrow and column.hide_narrow and true or false
end

-- Trade Prince (2026-11-26, the critique's issue 11: at about 2000 wide a Deals row spread its facts over the
-- screen): a column may name the most it takes, max (in the table's own pixels), besides its share (width).
-- It takes its share while that is under its max, and its max past it; what that frees goes to the columns
-- still under theirs, by their shares. A column hidden (hidden, above) takes nothing, and its share goes to
-- the others. Since the second critique (issue 7) the Item column has a max too (ITEM_MAX), so past a width
-- every column is held at its max and together they end short of the table's right edge: the rest of the row
-- is left empty. At the smallest window no share reaches its max, so nothing changes there.
-- The width of each column (into out, a table the caller keeps), whether every column shown is held at its
-- max (the columns then end short of the right edge), and whether the table is in its narrow layout.
-- hide: {bid = true while the Bid columns are hidden, empty = {[i] = true for a column with no data}}, or nil.
-- narrow_width: a table's own (listing.narrow_width), for one narrower than NARROW_WIDTH at every size: the Professions
-- tab's What to buy, narrow only while a material's sheet stands beside it (2026-12-03)
function M.column_widths(columns, width, hide, out, narrow_width)
    out = out or {}
    local narrow = width > 0 and width < (narrow_width or NARROW_WIDTH) -- (a table not laid out yet, 0 wide, is not narrow)
    local function share(i, column)
        return hidden(column, i, hide, narrow) and 0 or column.width
    end
    local room, weight = width, 0
    for i, column in ipairs(columns) do
        out[i] = nil
        weight = weight + share(i, column)
    end
    local again = true
    while again do
        again = false
        for i, column in ipairs(columns) do
            local part, most = share(i, column), column.max
            if most and not out[i] and part > 0 and weight > 0 and part / weight * room > most then
                out[i], room, weight, again = most, room - most, weight - part, true
            end
        end
    end
    -- (counted, not read from the weight left: taken away a share at a time it may end a hair over 0)
    local open = 0
    for i, column in ipairs(columns) do
        if not out[i] and share(i, column) > 0 then open = open + 1 end
    end
    local each = open > 0 and weight > 0 and room / weight or 0
    for i, column in ipairs(columns) do
        out[i] = out[i] or share(i, column) * each
    end
    return out, open == 0, narrow
end

-- A table's last cell (its header's or a row's) is held by both edges at every width: its left after the cell
-- before it, its right at its parent's right edge moved in by inset, the room the columns leave empty once each
-- is held at its max (0 while they reach the edge). Its width is what lies between, never one given to it
--.
-- Trade Prince (2026-11-27, the owner's screenshot of the Auctions tab at about 2000 wide: no title over Cancel
-- cost, its rows' amounts under it). Until then the last cell let go of the right edge once every column was held
-- at its max (ClearAllPoints, then its left point and the width given while both points still set it), and the
-- game drew no title in it: Seen 2026-11-27. Held by both edges it draws its title: Seen 2026-11-26 (Results' Tag
-- said, about 1230 wide, the owner's screenshot). Which rule of the client drops the title is Unknown: the
-- renderer and AddonSim keep a width given while two points set it, so neither shows it; Cancel cost's title at
-- a wide window in game settles that this is the fix (docs/changelog.md). Now the cell never lets go: only its
-- right point's offset moves, set again by its name (a point of the same name replaces the one there, as
-- UpdateRows moves the content's bottom right), and only when the inset changes.
-- 0.10.1: a cell's amount in as many coins as its column has room for (util/money.lua, fit: cut by the game, its coin
-- icons stood out of line, the owner's screenshot of 2026-12-04). Its whole words kept (whole) while it shows fewer, so a
-- wider column writes them whole again (ResizeColumns, refit); measured only where they may not fit.
local function fit_cell(cell, width)
    local room = (width or 0) - 2 * gui.CELL_INSET
    if room <= 0 or gui.text_width(cell.text) <= room then
        return
    end
    local words = cell.text:GetText()
    if words and strfind(words, '|A:coin-', 1, true) then
        cell.whole = words
        money.fit(cell.text, room)
    end
end
-- every row's cells again at a new width: a cut amount whole again, then fitted
local function refit(rt)
    for _, row in pairs(rt.rows) do
        if row.record then
            for i, cell in pairs(row.cells) do
                if cell.whole then
                    cell.text:SetText(cell.whole)
                    cell.whole = nil
                end
                fit_cell(cell, rt.widths[i])
            end
        end
    end
end

local function right_edge(cell, inset)
    if cell.right_inset == inset then return end
    cell.right_inset = inset
    cell:SetPoint('TOPRIGHT', -inset, 0)
end

local methods = {

    -- after a fast resize the table kept the width of a step
    -- before, so at the smallest window its right columns ran past the edge. Same fix as the lists
    -- in: the content area's own size event lays the table out with the width it reports
    -- (content_width), and the last column is anchored to the right edge (create_row, M.new). Later
    -- layouts (new rows, a new search) reuse that width instead of measuring, which can lag behind.
    -- Each column's width: column_widths. Once every column is held at its max the last one's right edge moves
    -- in by the room they leave (right_edge), and the header's hairline goes on alone over the empty rest
    -- (head_rest, M.new). Worked out only when the width changes (the layout below), never for a row or a frame.
    ResizeColumns = function(self, content_width)
        if content_width and content_width > 0 then
            self.content_width = content_width
        end
        local width = self.content_width
        if not width then
            local right, left = self.contentFrame:GetRight(), self.contentFrame:GetLeft()
            if not right or not left then return end
            width = right - left
        end
        -- nothing changed since the last layout: no widget work (a drag resizes every frame)
        local layout = width .. ':' .. tostring(self.hide_bid) .. ':' .. self.empty_key .. ':' .. #self.rows .. ':' .. tostring(self.only_key)
        if layout == self.layout then return end
        self.layout = layout
        local hide = self.hide
        hide.bid, hide.empty, hide.only = self.hide_bid, self.empty_columns, self.only
        local widths, held, narrow = column_widths(self.columns, width, hide, self.widths, self.narrow_width)
        local refill = self.narrow ~= nil and narrow ~= self.narrow
        self.widths, self.held, self.narrow = widths, held, narrow
        local last = #self.headCells
        for i, cell in pairs(self.headCells) do
            local width = widths[i]
            local shown = width > 0
            cell:SetWidth(max(width, .001))
            if shown then cell:Show() else cell:Hide() end
            for _, row in pairs(self.rows) do
                row.cells[i]:SetWidth(max(width, .001))
                if shown then row.cells[i]:Show() else row.cells[i]:Hide() end
            end
        end
        -- (the room left at the right: none while the columns share the width, which they then fill to the edge)
        local inset = 0
        if held then
            local used = 0
            for i = 1, last do used = used + widths[i] end
            inset = max(width - used, 0)
        end
        right_edge(self.headCells[last], inset)
        for _, row in pairs(self.rows) do
            right_edge(row.cells[last], inset)
        end
        self:SetTitles()
        -- the narrow layout came or went (the side panel opened or closed): the rows' amounts are written
        -- again, in two coins or in all their parts (money_text). (UpdateRows lays out first: the same layout
        -- then, it returns above.)
        if refill then
            self:UpdateRows()
        else
            refit(self)
        end
    end,

    -- each header's title as the table shows it: a toggle's, the one it is on (the toggle is the module's,
    -- shared); the short one where the whole one does not fit its column (title_of; its words measured by
    -- their whole width, gui.text_width). At each layout, a toggle and a show; never for a row or a frame.
    SetTitles = function(self)
        local widths = self.widths
        for i, cell in pairs(self.headCells) do
            local info = cell.info
            cell:SetText(title_of(info, false))
            local room = widths and widths[i]
            if info.narrow and room and room > 0 and gui.text_width(cell.text) > room - 2 * HEAD_INSET then
                cell:SetText(title_of(info, true))
            end
        end
    end,

    OnHeadColumnClick = function(self, button)
        local rt = self.rt

        local toggle = rt.headCells[self.columnIndex].info.toggle
        if button == 'RightButton' and toggle then
            _M[toggle] = not _M[toggle]
            rt:SetTitles()
            rt:SetSort()
            return
        end

        local descending = false
        if #rt.sorts > 0 and rt.sorts[1].index == self.columnIndex then
            descending = not rt.sorts[1].descending
        end
        rt:SetSort((descending and -1 or 1) * self.columnIndex)
    end,

    OnIconEnter = function(self)
        local rt = self:GetParent().row.rt
        local row = self:GetParent().row
        -- (a row of no item, as a rank to train on the Professions tab: its icon says what the row does)
        if row.record and not (row.record.link or row.record.browse_key) then
            rt.OnEnter(row)
        elseif row.record then
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            rt:ItemTooltip(row)
            GameTooltip:Show()
            GameTooltip_ShowCompareItem()
        end
    end,

    -- the row's item and its click hint in GameTooltip, which the
    -- caller owns, places and shows (the icon hover above, the gamepad focus in gamepad.lua)
    ItemTooltip = function(self, row)
        local key = row.record.browse_key
        -- 0.8.2.1 build 7 (, : "of shadow protection" and
        -- "of healing" without their stat): a fast row has no link of its own. As Blizzard's
        -- item display does (Code, Blizzard_AuctionHouseSharedTemplates.lua, branch forever), a
        -- real link of one of the item key's auctions comes first when the game has one, then
        -- the item key, which shows the suffix of most endings
        local sample = key and C_AuctionHouse.GetItemKeySampleLink and C_AuctionHouse.GetItemKeySampleLink(key)
        if type(sample) == 'string' and sample ~= '' then
            GameTooltip:SetHyperlink(sample)
        elseif key and GameTooltip.SetItemKey then
            -- a fast mode row has no link of its own; this shows its suffix too
            GameTooltip:SetItemKey(key.itemID, key.itemLevel or 0, key.itemSuffix or 0, row.record.requirement or 0)
        else
            GameTooltip:SetHyperlink(row.record.link)
        end
        gui.add_click_hint(GameTooltip, self:ClickHint(row))
    end,

    -- the clicks of a row, for the gray line at the bottom of its
    -- tooltips. A tab adds its Alt shortcuts with rt.alt_hint (shown only when they are turned on).
    ClickHint = function(self, row)
        local parts = {}
        local selection = self:GetSelection()
        local selected = selection and selection.record == row.record
        if row.record and row.record.fast then
            tinsert(parts, 'Click: see its auctions')
        elseif selected then
            tinsert(parts, 'Click again: let go')
        else
            tinsert(parts, 'Click: select')
        end
        -- (not away from the auction house: 2026-11-30, tp.away)
        if not tp.away() then
            tinsert(parts, 'Right-click: search')
        end
        if not self.rowInfo.single_item then
            if self.expanded[row.expandKey] then
                tinsert(parts, 'Double-click: collapse')
            elseif row.expandable then
                tinsert(parts, 'Double-click: expand')
            end
        end
        if selected and self.alt_hint and tp.account_data.action_shortcuts then
            tinsert(parts, self.alt_hint)
        end
        return table.concat(parts, gui.HINT_SEPARATOR)
    end,

    OnIconLeave = function()
        GameTooltip:Hide()
    end,

    OnEnter = function(self)
        local rt = self.rt
        -- every row says what its clicks do, in one gray line (was: only grouped
        -- and fast rows, in white)
        if self.record then
            GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
            -- Trade Prince (2026-11-30): a table may say more of a row on its mouse over, rt.row_tip(record): its
            -- lines, the first the title (the Professions tab's steps and what to buy); the clicks under them
            local lines = rt.row_tip and rt.row_tip(self.record)
            if lines and lines[1] then
                GameTooltip:AddLine(lines[1])
                local r, g, b = tp.color.tip.text()
                for i = 2, #lines do
                    GameTooltip:AddLine(lines[i], r, g, b, true)
                end
            end
            gui.add_click_hint(GameTooltip, rt:ClickHint(self), not (lines and lines[1]))
            GameTooltip:Show()
        end

        self.hover:Show()
    end,

    OnLeave = function(self)
        GameTooltip:Hide()
        self.hover:Hide()
    end,

    OnClick = function(self, button)
        if (IsControlKeyDown() or IsShiftKeyDown()) and self.record.link then
            HandleModifiedItemClick(self.record.link)
        else
            if button == 'LeftButton' then
                local selection = self.rt:GetSelection()
                if not selection or selection.record ~= self.record then
                    self.rt:SetSelectedRecord(self.record)
                elseif not IsAltKeyDown() then
                    -- clicking the selected row again lets go of
                    -- it, in every table (Alt-click on it is the opt-in buy/cancel shortcut)
                    self.rt:SetSelectedRecord()
                end
                -- the hint line follows the new state
                if GameTooltip:IsShown() and GameTooltip:GetOwner() == UIParent then
                    self.rt.OnEnter(self)
                end
            end
	        do (self.rt.handlers.OnClick or pass)(self, button) end
        end
    end,

    OnDoubleClick = function(self, button)
        local rt = self.rt
        -- WoW suppresses OnClick when OnDoubleClick fires. A row that cannot
        -- expand must still perform its normal action on the second click.
        if not self.expandable then
            rt.OnClick(self, button)
            return
        end
        local expand = not rt.expanded[self.expandKey]
        rt.expanded[self.expandKey] = expand
        rt:UpdateRowInfo()
        rt:UpdateRows()
        if not self.indented then
            rt:SetSelectedRecord(self.record)
        end
    end,

    UpdateRowInfo = function(self)
        tp.wipe(self.rowInfo)
        self.rowInfo.numDisplayRows = 0
        self.isSorted = nil
        self:SetSelectedRecord(nil, true)

	    local records = self.records
        -- Trade Prince: a table may narrow what it shows (the Search tab's Upgrades bar, tabs/search/upgrades.lua)
        if self.view_filter then
            records = self:view_filter(records or empty)
        end

        -- grouped by price key, so each gear ending is an item of its own
        local function group(record) return record.price_key or record.item_key end
        self.rowInfo.single_item = tp.all(records, function(record) return group(record) == group(records[1]) end)

        -- gear auctions at one
        -- buyout price are one row, whoever sells them and whatever time they have left. The auction
        -- house hands them over per seller and time left; four sellers at 11s were four rows. The row
        -- keeps one real auction behind it (the lowest starting bid), so buying it buys exactly the
        -- price shown; when it is gone the next one moves up. Trade goods come grouped by price
        -- already; the Auctions tab keeps each of your auctions apart (one_row_each).
        local function row_group(record)
            return self.one_row_each and record.search_signature or price_group(record)
        end
        for _, record in ipairs(records) do
            record.price_group, record.group_sellers, record.group_count = row_group(record), nil, nil
        end
        -- within one price, the auction kept for the row is the one with the lowest starting bid, by
        -- value.
        -- sort by group(record) first so bid-only auctions (whose price_group is search_signature)
        -- stay adjacent to buyout auctions of the same gear ending instead of splitting into two rows.
        sort(records, function(a, b)
            local ga, gb = group(a), group(b)
            if ga ~= gb then return ga < gb end
            if a.price_group ~= b.price_group then return a.price_group < b.price_group end
            if (a.bid_price or 0) ~= (b.bid_price or 0) then return (a.bid_price or 0) < (b.bid_price or 0) end
            return a.search_signature < b.search_signature or a.search_signature == b.search_signature and tostring(a) < tostring(b)
        end)

        -- the sellers of the row being built, to say "4 sellers": each named seller once (review,
        -- finding 6: one seller with two time lefts counted twice), unnamed ones by their count
        local sellers, named
        local function start_row(record)
            named = {}
            if record.owner then named[record.owner] = true end
            sellers = max(1, record.seller_count or 1)
        end
        for i = 1, #records do
            local record = records[i]
            local prevRecord = records[i - 1]
            if prevRecord and record.price_group == prevRecord.price_group then
                local child = self.rowInfo[#self.rowInfo].children[#self.rowInfo[#self.rowInfo].children]
                if not record.owner then
                    sellers = sellers + max(1, record.seller_count or 1)
                elseif not named[record.owner] then
                    named[record.owner] = true
                    sellers = sellers + 1
                end
                child.sellers = sellers
                if sellers > 1 then child.record.group_sellers = sellers end
                -- the same price as the previous row (identical, or another seller or time left), so
                -- it adds to that row's count. Forever: one record can stand for a bucket of identical
                -- auctions (auction_count)
                child.count = child.count + (record.auction_count or 1)
                -- the buy bar says how many the row holds
                child.record.group_count = child.count
            elseif not self.rowInfo.single_item and not self.one_row_each and prevRecord and group(record) == group(prevRecord) then
                -- it's the same base item as the previous row so insert a new auction
                start_row(record)
                tinsert(self.rowInfo[#self.rowInfo].children, { count = record.auction_count or 1, record = record, named = named, sellers = sellers })
                if self.expanded[self.rowInfo[#self.rowInfo].expandKey] then
                    self.rowInfo.numDisplayRows = self.rowInfo.numDisplayRows + 1
                end
            else
                -- it's a different base item from the previous row
                start_row(record)
                tinsert(self.rowInfo, { item_key = record.item_key, expandKey = group(record), children = {{ count = record.auction_count or 1, record = record, named = named, sellers = sellers }} })
                self.rowInfo.numDisplayRows = self.rowInfo.numDisplayRows + 1
            end
        end

        -- a search keeps about 20
        -- real auctions per price row and counts the rest (folded, from tabs/search/results.lua).
        -- They add to the row's "For sale" and "N sellers" here, so the row says what is listed.
        local folded = self.folded
        if folded and next(folded) then
            for _, row in ipairs(self.rowInfo) do
                for _, child in ipairs(row.children) do
                    local entries = folded[child.record.price_group]
                    if entries then
                        local sellers = child.sellers or 1
                        for _, entry in pairs(entries) do
                            child.count = child.count + entry.auctions
                            sellers = sellers + entry.unnamed
                            for owner in pairs(entry.named) do
                                if not child.named[owner] then
                                    child.named[owner] = true
                                    sellers = sellers + 1
                                end
                            end
                        end
                        child.record.group_sellers = sellers > 1 and sellers or nil
                        child.record.group_count = child.count
                    end
                end
            end
        end

	    -- rows show units for sale (see quantity_column), so total units per item
	    for _, v in ipairs(self.rowInfo) do
            local totalUnits, totalPlayerUnits = 0, 0
            for _, childInfo in pairs(v.children) do
                childInfo.units = childInfo.count * (childInfo.record.count or 1)
                totalUnits = totalUnits + childInfo.units
                if info.is_player(childInfo.record.owner) then
                    totalPlayerUnits = totalPlayerUnits + childInfo.units
                end
            end
            v.totalUnits = totalUnits
            v.totalPlayerUnits = totalPlayerUnits
	    end

	    -- trade goods cannot be bid on, so the Bid column hides when every row is one
	    local all_commodities = #records > 0
	    for _, record in ipairs(records) do
	        if not (record.commodity or record.is_commodity) then
	            all_commodities = false
	            break
	        end
	    end
	    self.hide_bid = all_commodities

        -- Trade Prince (2026-11-26, the renderer: a fast search left Time left, Seller and Bid empty on every
        -- row, about 250 of 980; the Bids tab's Seller said "?" on every row, as the game names no seller of
        -- a bid): a column that says no_data(record) of every row takes no room (column_widths). Asked only
        -- of the columns that have it, and of a row only until one has data; a table without such columns
        -- (Deals) does nothing here.
        local empty, key = self.empty_columns, ''
        for i, column in ipairs(self.columns) do
            local none = nil
            if column.no_data and #records > 0 then
                none = true
                for _, record in ipairs(records) do
                    if not column.no_data(record) then
                        none = nil
                        break
                    end
                end
            end
            if none then key = key .. i .. ',' end
            empty[i] = none
        end
        self.empty_key = key
    end,

    UpdateRows = function(self)
	    if self.rowInfo.numDisplayRows > #self.rows then
		    self.contentFrame:SetPoint('BOTTOMRIGHT', -15, 0)
	    else
		    self.contentFrame:SetPoint('BOTTOMRIGHT', 0, 0)
	    end
	    self:ResizeColumns()

	    FauxScrollFrame_Update(self.scrollFrame, self.rowInfo.numDisplayRows, #self.rows, self.ROW_HEIGHT)
	    if self.scrollBar then gui.fit_thumb(self.scrollBar, #self.rows, self.rowInfo.numDisplayRows) end

	    local maxOffset = max(self.rowInfo.numDisplayRows - #self.rows, 0)
	    if FauxScrollFrame_GetOffset(self.scrollFrame) > maxOffset then
		    FauxScrollFrame_SetOffset(self.scrollFrame, maxOffset)
	    end

        -- the sorted column's name in the accent with a small chevron of the
        -- accent before it (2026-11-26; white with a gold arrow until then), the others' in the label gray
        local last_sort = self.sorts[1]
        -- (a title is one line since 2026-11-26: its font string's width is the title's. The longest line of
        -- a two-line title was measured apart before: 0.8.2 build 6, the arrow sat on the "%")
        -- The chevron sits on the side of the title away from the column's edge (2026-11-26, the titles
        -- aligned as their columns): before a right-aligned or centred one, after a left-aligned one.
        for i, cell in pairs(self.headCells) do
            local sorted = last_sort and last_sort.index == i
            cell.text:SetTextColor((sorted and tp.color.accent.text or tp.color.header.text)())
            if sorted then
                local width = cell.text:GetStringWidth() or 0
                local align = cell.info.align or 'LEFT'
                cell.arrow:ClearAllPoints()
                if align == 'RIGHT' then
                    cell.arrow:SetPoint('RIGHT', cell, 'RIGHT', -HEAD_INSET - width - 4, 0)
                elseif align == 'CENTER' then
                    cell.arrow:SetPoint('RIGHT', cell, 'CENTER', -width / 2 - 4, 0)
                else
                    cell.arrow:SetPoint('LEFT', cell, 'LEFT', HEAD_INSET + width + 4, 0)
                end
                cell.arrow:point(last_sort.descending and 'down' or 'up')
                cell.arrow:Show()
            else
                cell.arrow:Hide()
            end
        end

        if not self.isSorted then
            local function sort_helper(a, b)

                local record_a, record_b
                if a.children then
                    record_a = a.children[1].record
                    record_b = b.children[1].record
                else
                    record_a = a.record
                    record_b = b.record
                end

                -- rows a tab keeps in place (record.row_pin 1, 2, ...)
                -- stay first in that order, whatever the sort (the Sniper while a deal is selected)
                local pin_a, pin_b = record_a.row_pin, record_b.row_pin
                if pin_a or pin_b then
                    if not pin_b then
                        return true
                    elseif not pin_a then
                        return false
                    elseif pin_a ~= pin_b then
                        return pin_a < pin_b
                    end
                end

                for _, sort in pairs(self.sorts) do
                    local column = self.columns[sort.index]
                    local ordering
                    if a.children and column.row_cmp then
                        ordering = column.row_cmp(a, b, sort.descending)
                    else
                        ordering = column.cmp and column.cmp(record_a, record_b, sort.descending) or sort_util.EQ
                    end

                    if ordering == sort_util.LT then
                        return true
                    elseif ordering == sort_util.GT then
                        return false
                    end
                end

                -- equal by every sort: by what the rows are (their signature: an auction of your own's has its ID),
                -- the same order each time the table is made (2026-12-02, the owner: rows "jump around" on the
                -- Auctions tab; by the rows' own tables, new at each read, ties came in another order every time)
                local signature_a, signature_b = record_a.search_signature, record_b.search_signature
                if signature_a and signature_b and signature_a ~= signature_b then
                    return signature_a < signature_b
                end
                return tostring(a) < tostring(b)
            end

            for _, v in ipairs(self.rowInfo) do
                sort(v.children, sort_helper)
            end
            sort(self.rowInfo, sort_helper)
            self.isSorted = true
        end

        local rowIndex = 1 - FauxScrollFrame_GetOffset(self.scrollFrame)
        for _, v in ipairs(self.rowInfo) do
            if self.expanded[v.expandKey] then
                for j, childInfo in ipairs(v.children) do
                    self:SetRowInfo(rowIndex, childInfo.record, childInfo.units, 0, j > 1, false, v.expandKey)
                    rowIndex = rowIndex + 1
                end
            else
                self:SetRowInfo(rowIndex, v.children[1].record, v.totalUnits, #v.children > 1 and v.totalPlayerUnits or 0, false, #v.children > 1, v.expandKey)
                rowIndex = rowIndex + 1
            end
        end
        -- Keep rows with data visible. Hiding every row during a periodic refresh can
        -- cancel a mouse click held between MouseDown and MouseUp.
        for i, row in pairs(self.rows) do
            if i >= rowIndex then
                row:Hide()
            end
        end
    end,

    SetRowInfo = function(self, rowIndex, record, units, own_units, indented, expandable, expandKey)
        if rowIndex <= 0 or rowIndex > #self.rows then return end
        local row = self.rows[rowIndex]
        row:Show()
        if self.selected and record.search_signature == self.selected.search_signature then
            row.highlight:Show()
        else
            row.highlight:Hide()
        end

        row.record = record
        -- a row the table's own rule dims (row_dim: the Deals tab's Skips, 0.10), touched only when it changes
        local dim = self.row_dim and self.row_dim(record) or false
        if row.tp_dim ~= dim then
            row.tp_dim = dim
            row:SetAlpha(dim and .5 or 1)
        end
        row.expandable = expandable
        row.indented = indented
        row.expandKey = expandKey
        -- Trade Prince (the delight pass): a record just come in lights its row (gui.light_arrival); asked
        -- only of a row that has an arrival to show or a light to let go of
        if record.row_arrival or row.lit then
            gui.light_arrival(row, record)
        end

        for i, column in pairs(self.columns) do
            local cell = row.cells[i]
	        column.fill(cell, record, units, own_units, expandable, indented)
            cell.whole = nil
            fit_cell(cell, self.widths and self.widths[i])
        end
    end,

    SetSelectedRecord = function(self, record, silent)
        self.selected = record
        local selectedData = self:GetSelection()
        self.selected = selectedData and self.selected or nil

        for _, row in pairs(self.rows) do
            if self.selected and row.record and row.record.search_signature == self.selected.search_signature then
                row.highlight:Show()
            else
                row.highlight:Hide()
            end
        end

        if not silent and self.handlers.OnSelectionChanged then
            self.handlers.OnSelectionChanged(self, selectedData or nil)
        end
    end,

    Reset = function(self)
        tp.wipe(self.expanded)
        self:UpdateRowInfo()
        self:UpdateRows()
        self:SetSelectedRecord()
    end,

    -- folded: what a search counted without keeping; given with the records, cleared by
    -- records given without it, kept by a call with no records
    SetDatabase = function(self, database, folded)
        if database and database ~= self.records then
            self.records = database
        end
        if database then
            self.folded = folded
        end

        local prevSelectedIndex
        local prev_selected = self.selected
        if self.selected then
            for i, row in pairs(self.rows) do
                if row:IsVisible() and row.record == self.selected then
                    prevSelectedIndex = i
                end
            end
        end

        self:UpdateRowInfo()
        self:UpdateRows()

        -- the same record stays selected while it is still listed. Trade Prince reselected by row
        -- position, so new rows above it moved the selection onto another record (0.4.1,
        -- Sniper: "the item I am selecting changes every time a new item is added")
        if not self.selected and prev_selected then
            for _, record in ipairs(self.records or empty) do
                if record == prev_selected then
                    self:SetSelectedRecord(record)
                    break
                end
            end
        end
        -- the auction bought was the one a price row kept; the row stays selected with its next
        -- auction, even when a sort moved the row
        if not self.selected and prev_selected and prev_selected.price_group then
            for _, info_row in ipairs(self.rowInfo) do
                for _, child in ipairs(info_row.children) do
                    if child.record.price_group == prev_selected.price_group then
                        self:SetSelectedRecord(child.record)
                        break
                    end
                end
                if self.selected then break end
            end
        end
        -- keep_selection_only (the Sniper): every row is another item, so a deal that left the table
        -- (ignored, replaced) leaves nothing selected; the next row was selected and offered to buy
        --. The Auctions and Bids tabs read their lists anew, as new records, and
        -- keep the selection by row position.
        if not self.selected and prevSelectedIndex and not self.keep_selection_only then
            -- try to select the same row
            local row = self.rows[prevSelectedIndex]
            if row and row:IsVisible() and row.record then
                self:SetSelectedRecord(row.record)
            end
            if not self.selected then
                -- select the first row
                row = self.rows[1]
                if row and row:IsVisible() and row.record then
                    self:SetSelectedRecord(row.record)
                end
            end
        end
    end,

    RemoveAuctionRecord = function(self, record)
        local index = tp.key(self.records, record)
        if index then
            tremove(self.records, index)
        end
        self:SetDatabase()
    end,

    ContainsRecord = function(self, record)
        if tp.key(self.records, record) then
            return true
        end
    end,

    SetSort = function(self, ...)
        for _, v in ipairs{...} do
            for i, sort in ipairs(self.sorts) do
                if sort.index == abs(v) then
                    tremove(self.sorts, i)
                    break
                end
            end
            tinsert(self.sorts, 1, {index=abs(v), descending=v < 0})
        end

        self.isSorted = nil
        self:UpdateRows()
    end,

    SetHandler = function(self, event, handler)
        self.handlers[event] = handler
    end,

    -- whether the table shows any row (the buy bar's idle line asks it: gui/buy_bar.lua, attach)
    HasRows = function(self)
        return self.rowInfo.numDisplayRows > 0
    end,

    -- Only the columns of these titles (a list), or every one again (nil): the table beside the sheet at full size, the
    -- item and the column that decides (gui/sheet.lua; 0.10, item 5). Laid out again only when that changed.
    SetOnly = function(self, titles)
        local key = titles and table.concat(titles, '|') or nil
        if key == self.only_key then return end
        self.only_key = key
        if titles then
            self.only = {}
            for _, title in ipairs(titles) do self.only[title] = true end
        else
            self.only = nil
        end
        self:ResizeColumns()
    end,

    GetSelection = function(self)
        if not self.selected then return end
        -- (asked every frame by the tab showing the table: it stops at the row found. Rows of one
        -- signature are one row here, UpdateRowInfo, so the first found is the only one.)
        local signature = self.selected.search_signature
        for _, v in ipairs(self.rowInfo) do
            for _, childInfo in pairs(v.children) do
                if childInfo.record.search_signature == signature then
                    return childInfo
                end
            end
        end
    end,
}

-- Forever: the window can be resized, so a listing has a fixed row height and shows as many rows
-- as fit. Rows are created when first needed and kept for when the window grows again.
local function create_row(rt, i)
    local row = CreateFrame('Button', nil, rt.contentFrame)
    row.rt = rt
    row:SetHeight(rt.ROW_HEIGHT)
    row:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    row:SetScript('OnEnter', rt.OnEnter)
    row:SetScript('OnLeave', rt.OnLeave)
    row:SetScript('OnClick', rt.OnClick)
    row:SetScript('OnDoubleClick', rt.OnDoubleClick)
    row:SetPoint('TOPLEFT', 0, -(HEAD_HEIGHT + HEAD_SPACE + (i - 1) * rt.ROW_HEIGHT))
    row:SetPoint('TOPRIGHT', 0, -(HEAD_HEIGHT + HEAD_SPACE + (i - 1) * rt.ROW_HEIGHT))
    row.highlight = gui.row_selection(row)
    row.hover = gui.row_hover(row)

    row.cells = {}
    for j, column in ipairs(rt.columns) do
        local cell = CreateFrame('Frame', nil, row)
        local text = cell:CreateFontString()
        cell.text = text
        -- the body size, white (14 before 2026-11-26)
        gui.set_words_font(text, gui.font_size.medium) -- (13, the body size, with the words' shadow)
        text:SetTextColor(tp.color.text.enabled())
        text:SetJustifyH(column.align or 'LEFT')
        text:SetJustifyV('MIDDLE')
        -- (gui.CELL_INSET in from the column's edges, as its title is)
        text:SetPoint('TOPLEFT', gui.CELL_INSET, -1)
        text:SetPoint('BOTTOMRIGHT', -gui.CELL_INSET, 1)
        cell:SetHeight(rt.ROW_HEIGHT)
        cell.rt = rt
        cell.row = row

        if j == 1 then
            cell:SetPoint('TOPLEFT', 0, 0)
        else
            cell:SetPoint('TOPLEFT', row.cells[j - 1], 'TOPRIGHT')
        end
        if j == #rt.columns then
            cell:SetPoint('TOPRIGHT', 0, 0)
            cell.right_inset = 0 -- (held by the right edge at every width: ResizeColumns, right_edge)
        end

        if column.init then
            column.init(rt, cell)
        end

        tinsert(row.cells, cell)
    end

    row:Hide()
    return row
end

local function fit_rows(rt)
    if not rt.all_rows then return end
    local height = rt:GetHeight() or 0
    if height <= 0 then return end
    local count = max(floor((height - HEAD_HEIGHT - HEAD_SPACE) / rt.ROW_HEIGHT), 0)
    if count == #rt.rows then
        rt:ResizeColumns()
        return
    end
    for i = count + 1, #rt.all_rows do
        rt.all_rows[i]:Hide()
    end
    rt.rows = {}
    for i = 1, count do
        rt.all_rows[i] = rt.all_rows[i] or create_row(rt, i)
        rt.rows[i] = rt.all_rows[i]
    end
    rt:ResizeColumns()
    rt:UpdateRows()
end

-- Refit pooled rows after a movable parent has completed its first layout.
function methods:RefreshLayout()
    fit_rows(self)
    self:ResizeColumns()
    self:UpdateRows()
end

-- Change the height of every pooled row without rebuilding the listing.
function methods:SetRowHeight(height)
    height = max(18, min(36, tonumber(height) or self.ROW_HEIGHT))
    if height == self.ROW_HEIGHT then
        return
    end
    self.ROW_HEIGHT = height
    for i, row in ipairs(self.all_rows or empty) do
        row:SetHeight(height)
        row:ClearAllPoints()
        row:SetPoint('TOPLEFT', 0, -(HEAD_HEIGHT + HEAD_SPACE + (i - 1) * height))
        row:SetPoint('TOPRIGHT', 0, -(HEAD_HEIGHT + HEAD_SPACE + (i - 1) * height))
        for _, cell in ipairs(row.cells or empty) do
            cell:SetHeight(height)
        end
    end
    gui.slow_wheel(self.scrollBar, height)
    fit_rows(self)
    self:UpdateRows()
end

-- row_height: gui.TABLE_ROW, the one height of every main table (when not given too)
function M.new(parent, row_height, columns)
    local rt = CreateFrame('Frame', nil, parent)
    rt.columns = columns
    rt.ROW_HEIGHT = row_height or gui.TABLE_ROW
    rt.expanded = {}
    rt.handlers = {}
    rt.sorts = {}
    rt.records = {}
    rt.rowInfo = {numDisplayRows=0}
    -- what takes no room (column_widths): kept here and filled at each layout; the columns with no data in
    -- any row (UpdateRowInfo), and those as one text for the layout's key
    rt.hide, rt.empty_columns, rt.empty_key = {}, {}, ''

    for name, func in pairs(methods) do
        rt[name] = func
    end

    rt:SetScript('OnShow', function(self)
        -- the window may have changed size while the table was hidden: measure again
        self.content_width = nil
        fit_rows(self)
        -- (a toggle's title, as another table of these columns may have turned it)
        self:SetTitles()
    end)

    local contentFrame = CreateFrame('Frame', nil, rt)
    contentFrame:SetPoint('TOPLEFT', 0, 0)
    contentFrame:SetPoint('BOTTOMRIGHT', 0, 0)
    contentFrame:SetScript('OnSizeChanged', function(_, width)
        rt:ResizeColumns(width)
    end)
    rt.contentFrame = contentFrame

    local scrollFrame = CreateFrame('ScrollFrame', gui.unique_name(), rt, 'FauxScrollFrameTemplate')
    scrollFrame:SetScript('OnVerticalScroll', function(self, offset)
	    FauxScrollFrame_OnVerticalScroll(self, offset, rt.ROW_HEIGHT, function() rt:UpdateRows() end)
    end)
    scrollFrame:SetAllPoints(contentFrame)
    rt.scrollFrame = scrollFrame
    FauxScrollFrame_Update(rt.scrollFrame, 0, 0, rt.ROW_HEIGHT)

    local scrollBar = _G[scrollFrame:GetName() .. 'ScrollBar']
    scrollBar:ClearAllPoints()
    scrollBar:SetPoint('TOPRIGHT', rt, -4, -HEAD_HEIGHT)
    scrollBar:SetPoint('BOTTOMRIGHT', rt, -4, 4)
    gui.flat_scrollbar(scrollBar)
    gui.slow_wheel(scrollBar, rt.ROW_HEIGHT) -- Trade Prince: three rows a notch
    rt.scrollBar = scrollBar

    rt.headCells = {}
    for i, column in ipairs(rt.columns) do
        local cell = CreateFrame('Button', nil, rt.contentFrame)
        cell:SetHeight(HEAD_HEIGHT)
        if i == 1 then
            cell:SetPoint('TOPLEFT', 0, 0)
        else
            cell:SetPoint('TOPLEFT', rt.headCells[i - 1], 'TOPRIGHT')
        end
        if i == #rt.columns then
            cell:SetPoint('TOPRIGHT', 0, 0)
            cell.right_inset = 0 -- (held by the right edge at every width: ResizeColumns, right_edge)
        end
        cell.info = column
        cell.rt = rt
        cell.columnIndex = i
        cell:RegisterForClicks('LeftButtonUp', 'RightButtonUp')

        cell:SetScript('OnClick', rt.OnHeadColumnClick)
        -- Trade Prince (the owner, 2026-11-23: "It should be obvious ... what each column and value in the
        -- table represents"): what the column means, on its header (the column's tip)
        cell:HookScript('OnEnter', function(self)
            local tip = self.info.tip
            if type(tip) == 'function' then tip = tip() end -- (a tip that says the state the column is in)
            if tip then
                GameTooltip:SetOwner(self, 'ANCHOR_TOP')
                -- (the whole title, also where the narrow layout shows a short one: a toggle's, the one it is on)
                GameTooltip:AddLine(title_of(self.info, false))
                local r, g, b = tp.color.tip.text()
                GameTooltip:AddLine(tip, r, g, b, true)
                r, g, b = tp.color.tip.note()
                GameTooltip:AddLine('Click to sort by it; click again for the other way.', r, g, b, true)
                GameTooltip:Show()
            end
        end)
        cell:HookScript('OnLeave', function() GameTooltip:Hide() end)

        local text = cell:CreateFontString()
        -- Trade Prince (2026-11-26, the renderer: titles centred over left-aligned names and right-aligned
        -- amounts): a title takes its column's alignment, gui.CELL_INSET in from the cell's edges as the cells'
        -- words are
        text:SetJustifyH(column.align or 'LEFT')
        text:SetWordWrap(false) -- (one line: a title is one, and fits the column at the smallest window)
        gui.set_words_font(text, gui.TEXT_SIZES.label) -- Trade Prince: the label size, gray
        gui.text_color(text, tp.color.header.text)
        cell:SetFontString(text)
        cell.text = text
        -- a toggle's title, the one it is on (again as the table shows: the toggle is the module's, shared)
        cell:SetText(title_of(column, false))
        text:ClearAllPoints()
        text:SetPoint('TOPLEFT', HEAD_INSET, 0)
        text:SetPoint('BOTTOMRIGHT', -HEAD_INSET, 0)

        gui.header_rule(cell) -- a hairline under the header (the game's column tab until 2026-11-26)
        gui.add_highlight(cell)
        local arrow = gui.chevron(cell)
        arrow:SetColor(tp.color.accent.background())
        arrow:Hide()
        cell.arrow = arrow

        tinsert(rt.headCells, cell)
    end
    -- the header's hairline goes on over what the columns leave empty at the right once each is held at its
    -- max (ResizeColumns); while the last column reaches the edge this has no width
    local rest = CreateFrame('Frame', nil, rt.contentFrame)
    rest:SetHeight(HEAD_HEIGHT)
    rest:SetPoint('TOPLEFT', rt.headCells[#rt.headCells], 'TOPRIGHT')
    rest:SetPoint('TOPRIGHT', 0, 0)
    gui.header_rule(rest)
    rt.head_rest = rest

    rt.rows = {}
    rt.all_rows = {}
    rt:SetScript('OnSizeChanged', fit_rows)

    rt:SetAllPoints()
    fit_rows(rt)
    rt:ResizeColumns()
    return rt
end