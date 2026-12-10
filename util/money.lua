select(2, ...) 'tp.util.money'

local tp = require 'tp'
local gui = require 'tp.gui'

-- an amount's coins as letters, where it has no coin icons: in the palette's coin colors (color.lua, coin)
M.GOLD_TEXT = tp.color.coin.gold'g'
M.SILVER_TEXT = tp.color.coin.silver's'
M.COPPER_TEXT = tp.color.coin.copper'c'

-- Trade Prince (2026-11-23): every amount has the game's coin icons, so every column, panel, note and
-- tooltip writes money one way (the owner: "Consistency is key to making it a good user experience").
-- The icons are the game's coin atlases, written inline as the game writes them (Code: Forever's
-- Blizzard_MoneyFrame uses coin-gold, coin-silver and coin-copper, and its auction house writes
-- CreateAtlasMarkup("coin-gold", nil, nil, xOffset), which is this text). The files
-- Interface\MoneyFrame\UI-GoldIcon and its like, used here until the same day, are named by no file
-- Forever loads. Text that is typed or read back (no_color) keeps g, s and c.
M.GOLD_ICON = '|A:coin-gold:0:0:2:0|a'
M.SILVER_ICON = '|A:coin-silver:0:0:2:0|a'
M.COPPER_ICON = '|A:coin-copper:0:0:2:0|a'
local coin_icons = false
function M.set_coin_icons(on)
	coin_icons = on and true or false
end
function M.coin_icons()
	return coin_icons
end
coin_icons = true -- one look (the owner's design): every amount in the game's coin icons

local COPPER_PER_GOLD = 10000
local COPPER_PER_SILVER = 100

local MAX_INT = 2147483647

function M.to_gsc(money)
	local gold = floor(money / COPPER_PER_GOLD)
	local silver = floor(mod(money, COPPER_PER_GOLD) / COPPER_PER_SILVER)
	local copper = mod(money, COPPER_PER_SILVER)
	return gold, silver, copper
end

function M.from_gsc(gold, silver, copper)
	return gold * COPPER_PER_GOLD + silver * COPPER_PER_SILVER + copper
end

-- An amount as digits, each coin's in its color and a dot between them ("12.34.56"), for the tooltip
-- lines (core/tooltip.lua): the coins' colors are the palette's (color.lua, coin), the dot in color (a
-- color code; the text's own when not given), nothing in the tooltip's gray "0".
function M.to_string2(money, exact, color)
	color = color or FONT_COLOR_CODE_CLOSE
	local coin = tp.color.coin

	if not exact and money >= COPPER_PER_GOLD then
		money = tp.round(money / COPPER_PER_SILVER) * COPPER_PER_SILVER
	end
	local g, s, c = to_gsc(money)

	-- (the first coin as it is, the next two digits each, after a dot; copper always follows silver)
	local str = ''
	if g > 0 then
		str = coin.gold(format('%d', min(g, MAX_INT)))
	end
	if s > 0 or c > 0 then
		local silver = format(str == '' and '%d' or '%02d', min(s, MAX_INT))
		str = str .. (str == '' and '' or color .. '.') .. coin.silver(silver)
	end
	if c > 0 then
		str = str .. color .. '.' .. coin.copper(format('%02d', min(c, MAX_INT)))
	end
	if str == '' then
		str = tp.color.tip.note'0'
	end
	return str
end

function M.to_string(money, pad, trim, color, no_color)
	local is_negative = money < 0
	money = abs(money)
	local gold, silver, copper = to_gsc(money)

	local gold_text, silver_text, copper_text
	if no_color then
		gold_text, silver_text, copper_text = 'g', 's', 'c'
	elseif coin_icons then
		gold_text, silver_text, copper_text = GOLD_ICON, SILVER_ICON, COPPER_ICON
	else
		gold_text, silver_text, copper_text = GOLD_TEXT, SILVER_TEXT, COPPER_TEXT
	end

	-- parts that are zero are left out ("7s", not "7s 00c"), everywhere.
	-- Trade Prince (2026-11-26, the renderer at 1000 by 549): a table whose prices included copper wrote
	-- every price in all three parts ("60g 00s 00c") so its column lined up by coin; with the side panel open
	-- the Deals table's money was cut ("60g 00s..."). Each amount has only the parts it has now, and the
	-- columns are right-aligned, so the coins of the last part line up at the right edge. The trim
	-- argument no longer changes anything.
	local parts = {}
	if gold > 0 then
		tinsert(parts, format_number(gold, false, color) .. gold_text)
	end
	if silver > 0 then
		tinsert(parts, format_number(silver, gold > 0 and pad, color) .. silver_text)
	end
	if copper > 0 or gold == 0 and silver == 0 then
		tinsert(parts, format_number(copper, (gold > 0 or silver > 0) and pad, color) .. copper_text)
	end
	local text = tp.join(parts, ' ')

	if is_negative then
		text = (color and color'-' or '-') .. text
	end

	return text
end

-- An amount in a column of amounts (2026-12-02; the owner, of the item tooltip: "the values are hard to read because gold,
-- silver, and copper, are not aligned across rows so it's very hard to glance anything"): every part from its first down
-- to copper, the lower ones in two digits ("7g 69s 13c", "38s 00c", "5c"). Right-aligned, every amount's copper then ends
-- at the column's edge, and its silver and its gold each stand at one place before it, the game's digits being all as wide
-- (Outside: Arial Narrow's figures are tabular, as Arial's; Unknown in game until a screenshot of the tooltip shows it).
-- to_string leaves zero parts out ("7s"), for the tables, whose columns line up by their last coin.
function M.to_column(money, color)
	local is_negative = money < 0
	money = abs(money)
	local gold, silver, copper = to_gsc(money)
	local gold_text, silver_text, copper_text = GOLD_TEXT, SILVER_TEXT, COPPER_TEXT
	if coin_icons then
		gold_text, silver_text, copper_text = GOLD_ICON, SILVER_ICON, COPPER_ICON
	end
	local parts = {}
	if gold > 0 then
		tinsert(parts, format_number(gold, false, color) .. gold_text)
	end
	if gold > 0 or silver > 0 then
		tinsert(parts, format_number(silver, gold > 0, color) .. silver_text)
	end
	tinsert(parts, format_number(copper, gold > 0 or silver > 0, color) .. copper_text)
	local text = tp.join(parts, ' ')
	if is_negative then
		text = (color and color'-' or '-') .. text
	end
	return text
end

-- A price in at most two coins, for a place too narrow for three: "1g 89s", "34s 56c", "1,234g" from
-- 1,000g. Rounded up to the smallest coin shown, so the short price never says less than is paid;
-- the place that shows it gives the whole price beside it or on mouse over.
-- An amount gained or lost: "+1g 06s" in green, "-39s 11c" in red. One for every tab (2026-11-24):
-- the Deals tab wrote it this way, Results and Craft without the plus and in other shades.
-- short (2026-11-26): in at most two coins (to_short), for a place as narrow as a page's figure
function M.signed(amount, short)
    local color = amount >= 0 and tp.color.green or tp.color.red
    local digits = short and to_short(abs(amount), color) or to_string(abs(amount), true, nil, color)
    return color(amount >= 0 and '+' or '-') .. digits
end

function M.to_short(money, color)
	if money >= 1000 * COPPER_PER_GOLD then
		money = ceil(money / COPPER_PER_GOLD) * COPPER_PER_GOLD
	elseif money >= COPPER_PER_GOLD then
		money = ceil(money / COPPER_PER_SILVER) * COPPER_PER_SILVER
	end
	return to_string(money, true, nil, color)
end

-- 0.10.1 (2026-12-04, the owner, of the Professions tab's To buy table beside the sheet: "the currency icons for gold
-- silver, etc. jump around strangely when squeezed for space ... please make sure the text and icons are always aligned
-- even when there is limited space"): words the game cuts to fit ("15g 2…") lose their coin icons' line, an icon drawn
-- raised and another gone (Seen 2026-12-04, the owner's screenshot). So an amount in coins too wide for its room is
-- written in one coin fewer, rounded up to the smallest coin left (never saying less, as to_short), until it fits or
-- one coin is left (fit; every table's cells, gui/auction_listing.lua and gui/listing.lua).
-- fewer_coins: the words with the amount at their end in one coin fewer ("+1g 06s 50c" "+1g 07s", "15g 3c" "15g 1s"), or
-- nil where there is none to drop (one coin, no coins, or words with a number after the amount). Words before the amount
-- and a bracket or a color's end after it stay as they are; its digits keep their color, the parts after the first their
-- two digits where they had them, and zero parts where it wrote them (to_column).
local COIN_LEVEL = {gold = 1, silver = 2, copper = 3}
local LEVEL_COPPER = {COPPER_PER_GOLD, COPPER_PER_SILVER, 1}
local LEVEL_ICON = {GOLD_ICON, SILVER_ICON, COPPER_ICON}
local COLOR_CODE = '|c%x%x%x%x%x%x%x%x'
-- a coin's digits from the words before its icon: what is left before them, the digits, their color code (or nil)
local function digits_before(chunk)
	local close = FONT_COLOR_CODE_CLOSE or '|r'
	if #close > 0 and strsub(chunk, -#close) == close then
		chunk = strsub(chunk, 1, -#close - 1)
	end
	-- (the color code and the digits together: a code's own last hex digits run into the number's)
	local code, digits = strmatch(chunk, '(' .. COLOR_CODE .. ')([%d,]+)$')
	if not code then
		digits = strmatch(chunk, '([%d,]+)$')
	end
	local plain = digits and gsub(digits, ',', '')
	if not plain or plain == '' then
		return
	end
	return strsub(chunk, 1, -#digits - #(code or '') - 1), plain, code
end
function M.fewer_coins(text)
	local icons, from = {}, 1
	while true do
		local s, e, coin = strfind(text, '|A:coin%-(%a+):[^|]*|a', from)
		if not s then
			break
		end
		tinsert(icons, {s = s, e = e, level = COIN_LEVEL[coin]})
		from = e + 1
	end
	local n = #icons
	if n < 2 or not icons[n].level or strfind(gsub(strsub(text, icons[n].e + 1), COLOR_CODE, ''), '%d') then
		return
	end
	-- the amount: its coins back from the last, each a higher coin than the one after it, only a space between them
	local parsed, first = {}, n
	for k = n, 1, -1 do
		local before, digits, code = digits_before(strsub(text, k > 1 and icons[k - 1].e + 1 or 1, icons[k].s - 1))
		if not before or not icons[k].level or k < n and icons[k].level >= icons[k + 1].level then
			break
		end
		parsed[k], first = {before = before, value = tonumber(digits), digits = digits, code = code}, k
		if not strfind(before, '^%s*$') then
			break
		end
	end
	if first == n then
		return
	end
	local prefix = strsub(text, 1, first > 1 and icons[first - 1].e or 0) .. parsed[first].before
	local code, amount, keep_zeros, pad = parsed[first].code, 0, false, true
	for k = first, n do
		local part = parsed[k]
		amount = amount + part.value * LEVEL_COPPER[icons[k].level]
		keep_zeros = keep_zeros or part.value == 0
		if k > first and #part.digits == 1 then
			pad = false
		end
	end
	local top, low = icons[first].level, icons[n].level
	if low <= top then
		return
	end
	low = low - 1
	amount = ceil(amount / LEVEL_COPPER[low]) * LEVEL_COPPER[low]
	local each = {floor(amount / COPPER_PER_GOLD), floor(mod(amount, COPPER_PER_GOLD) / COPPER_PER_SILVER), mod(amount, COPPER_PER_SILVER)}
	local parts = {}
	for level = 1, low do
		local value = each[level]
		if #parts > 0 and (value > 0 or keep_zeros) or #parts == 0 and (value > 0 or level == low) then
			local number = format(#parts > 0 and pad and '%02d' or '%d', min(value, MAX_INT))
			tinsert(parts, (code and code .. number .. (FONT_COLOR_CODE_CLOSE or '|r') or number) .. LEVEL_ICON[level])
		end
	end
	return prefix .. table.concat(parts, ' ') .. strsub(text, icons[n].e + 1)
end
-- the words of a font string with an amount in coins fitted to room (its width less its insets), as fewer_coins says
function M.fit(region, room)
	if not room or room <= 0 then
		return
	end
	while gui.text_width(region) > room do
		local words = fewer_coins(region:GetText() or '')
		if not words then
			return
		end
		region:SetText(words)
	end
end

-- the most a price can be: 9,999,999g 99s 99c, the game's own limit for a bid
-- (MAXIMUM_BID_PRICE in Blizzard's code) when it gives one
local function highest()
	return type(MAXIMUM_BID_PRICE) == 'number' and MAXIMUM_BID_PRICE or 99999999999
end

function M.from_string(value)
	-- a plain number is gold. 0.8.2.1: only digits with an optional decimal
	-- point. Anything the language reads as a number was taken: "inf" gave an endless price, "0x10"
	-- 16g and "1e3" 1,000g.
	if strfind(value, '^%s*%d+%.?%d*%s*$') or strfind(value, '^%s*%.%d+%s*$') then
		return min(highest(), tonumber(value) * COPPER_PER_GOLD)
	end

	value = gsub(gsub(strlower(value), '|c%x%x%x%x%x%x%x%x', ''), FONT_COLOR_CODE_CLOSE, '')

	local gold = tonumber(select(3, strfind(value, '(%d*%.?%d+)g')) or nil)
	local silver = tonumber(select(3, strfind(value, '(%d*%.?%d+)s')) or nil)
	local copper = tonumber(select(3, strfind(value, '(%d*%.?%d+)c')) or nil)
	if not gold and not silver and not copper then return end

	value = gsub(value, '%d*%.?%d+g', '', 1)
	value = gsub(value, '%d*%.?%d+s', '', 1)
	value = gsub(value, '%d*%.?%d+c', '', 1)
	if strfind(value, '%S') then return end

	return min(highest(), from_gsc(gold or 0, silver or 0, copper or 0))
end

function M.format_number(num, pad, color)
	num = format('%0' .. (pad and 2 or 0) .. 'd', min(num, MAX_INT))
	if color then
		return color .. num .. FONT_COLOR_CODE_CLOSE
	else
		return num
	end
end