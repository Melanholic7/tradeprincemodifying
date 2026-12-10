select(2, ...) 'tp.core.history'

local tp = require 'tp'

local persistence = require 'tp.util.persistence'
local prices = require 'tp.core.price' -- Trade Prince: the usual price is the price layer's (value)

-- better price data.
--
-- Per item, one packed line in the saved variables:
--   day         the day number (days since 1 January 1970, local calendar) the "today" fields belong to: the day of
--               the line's newest recording, which may be days before today (read_record rolls it on in memory)
--   low         today's lowest unit buyout seen by any scan ("Today" in tooltips)
--   market      today's market price: the middle unit price of the cheapest 5% of the units listed
--               (build 4; was the average of the cheapest 20%), recorded only from a complete view of
--               the item (every auction of it was seen)
--   units       how many units that complete view listed
--   points      up to 14 past days: day number, that day's price (its market price, or its lowest
--               price when no complete view was seen that day) and its units
-- The usual price ("Value") is the weighted median of the past days' prices; a day's weight halves
-- every 7 days of age, so recent days count more. One cheap auction moves the market price only a
-- little, where it used to set the whole day.

local history_schema = {'tuple', '#', {day='number'}, {low='number'}, {market='number'}, {units='number'}, {points={'list', ';', {'tuple', '@', {day='number'}, {value='number'}, {units='number'}}}}}
-- the 0.4 format (history_version 2): when the day ends (a timestamp), today's lowest, past lows
local old_schema = {'tuple', '#', {next_push='number'}, {daily_min_buyout='number'}, {data_points={'list', ';', {'tuple', '@', {value='number'}, {time='number'}}}}}

M.MARKET_SHARE = .05
M.MAX_POINTS = 14
-- a day counts toward a usual price that can be trusted only with this many units listed on it
M.EVIDENCE_UNITS = 3
M.HALF_LIFE = 7
-- a usual price whose newest data is this many days old is shown dimmed
M.OLD_DAYS = 7

local value_cache = {}

-- Trade Prince 0.10.1 (2026-12-04, the owner at Gadgetzan's house: the price chart's "Here" ended at the price listed
-- there, "but this is clearly the current Blackwater price, not the normal AH price"): what the scans read at Blackwater's
-- house is kept apart, in tp.faction_data.history_neutral, a line a price key as here. Every scan and search at
-- Blackwater wrote into the normal house's lines until then, so its usual price, today's market and the chart took
-- Blackwater's listings for its own. The house written to is the one open (set_house, from core/outcomes.lua as the
-- auction house opens and closes); everything read is the normal house's unless a house is named (data_points,
-- latest: the chart's Blackwater line). Hours of the day (record_hour) are the normal house's alone.
local writing = 'faction'
local neutral_data
function M.set_house(house)
	writing = house == 'neutral' and 'neutral' or 'faction'
end
function M.writing_house()
	return writing
end
-- the lines of a house: 'neutral' Blackwater's, else the normal house's
local function store_of(house)
	if house == 'neutral' then
		if not neutral_data and tp.faction_data then
			tp.faction_data.history_neutral = tp.faction_data.history_neutral or {}
			neutral_data = tp.faction_data.history_neutral
		end
		return neutral_data or empty
	end
	return data
end

-- the first day this faction's prices were kept by price key (0.8): gear prices from before it were
-- one price for every ending of an item, under "id:0" (see retire_plain)
local price_keys_since

function tp.event.PLAYER_LOGIN()
	data = tp.faction_data.history
	tp.faction_data.history_neutral = tp.faction_data.history_neutral or {}
	neutral_data = tp.faction_data.history_neutral
	tp.faction_data.hours = tp.faction_data.hours or {}
	hours_data = tp.faction_data.hours
	tp.faction_data.price_keys_since = tp.faction_data.price_keys_since or today()
	price_keys_since = tp.faction_data.price_keys_since
	tp.coro_thread(forget_old_prices)
	-- Trade Prince (2026-12-01): the days the player scanned (count_priced), the past ones once from the history itself
	tp.faction_data.priced_days = tp.faction_data.priced_days or {}
	for day in pairs(tp.faction_data.priced_days) do
		if today() - day > PRICED_KEEP then
			tp.faction_data.priced_days[day] = nil
		end
	end
	if not tp.faction_data.priced_from_history then
		tp.coro_thread(count_priced_days)
	end
end

-- Trade Prince (2026-12-01): the days the player scanned, for the Deals tab's doubt 'seldom' (tabs/deals/core.lua, where
-- it was measured). A day counts as scanned when Trade Prince priced SCAN_ITEMS items or more on it: a Full scan or a
-- Deals round prices thousands, a search a few. tp.faction_data.priced_days, {[day] = items priced that day}, is counted
-- as each item gets its first price of the day (count_priced), and the past days once from the history itself
-- (count_priced_days, at the first login with it), and kept PRICED_KEEP days.
M.SCAN_ITEMS = 1000 -- items priced on a day the player scanned
M.SEEN_DAYS = 14 -- the days before today counted
M.SEEN_SCANS = 3 -- the scan days among them it takes to say anything
M.PRICED_KEEP = 30 -- the days priced_days keeps

-- the window of scan days (scan_window_now) and the day it was worked out for
local scan_window, scan_window_day = {n = 0}, nil
-- the past days' counts changed: the window is worked out again when next asked
function M.scan_days_changed()
	scan_window_day = nil
end

-- an item's first price of the day: one more item priced today
local function count_priced()
	local days = tp.faction_data and tp.faction_data.priced_days
	if days then
		local day = today()
		days[day] = (days[day] or 0) + 1
	end
end

-- the days of one saved line with a price, each counted once in counts, those before now only
local function count_line(str, counts, now)
	local day, low, market, points = strmatch(str, '^(%d+)#(%d*)#(%d*)#%d*#?(.*)$')
	day = tonumber(day)
	if not day or day > 1e7 then
		-- (a 0.4 line, from before day numbers)
		return
	end
	if (low ~= '' or market ~= '') and day < now then
		counts[day] = (counts[day] or 0) + 1
	end
	for point_day in string.gmatch(';' .. points, ';(%d+)@') do
		point_day = tonumber(point_day)
		if point_day < now then
			counts[point_day] = (counts[point_day] or 0) + 1
		end
	end
end

-- The past days' counts from the history: how many items have a price on each day. Must run inside a coroutine (it
-- pauses); now: today's day number (given by tests). Today's count stays as count_priced made it.
function M.count_priced_days(now)
	now = now or today()
	if not data then
		return
	end
	local keys, n = {}, 0
	for key in pairs(data) do
		n = n + 1
		keys[n] = key
	end
	local counts = {}
	for i = 1, n do
		local str = data[keys[i]]
		if type(str) == 'string' then
			count_line(str, counts, now)
		end
		tp.coro_slice(i, 500)
	end
	local days = tp.faction_data.priced_days
	for day, count in pairs(counts) do
		if now - day <= PRICED_KEEP then
			days[day] = count
		end
	end
	tp.faction_data.priced_from_history = true
	scan_days_changed()
end

-- the days the player scanned in the SEEN_DAYS before today, {[day] = true, n = how many}: worked out once a day, and
-- again once the past days are counted (count_priced_days; its window, declared above it)
function scan_window_now()
	local now = today()
	if scan_window_day ~= now then
		scan_window_day = now
		scan_window = {n = 0}
		local days = tp.faction_data and tp.faction_data.priced_days or empty
		for day = now - SEEN_DAYS, now - 1 do
			if (days[day] or 0) >= SCAN_ITEMS then
				scan_window[day] = true
				scan_window.n = scan_window.n + 1
			end
		end
	end
	return scan_window
end

-- prices of items Trade Prince has not
-- seen at the auction house for FORGET_DAYS days are forgotten. Every item ever seen kept its line
-- forever, and since 0.8 each gear ending is an item of its own; all of it loads at every login.
-- Once a day at most, at login, in a thread that pauses by the clock. "Seen" is the day of a line's
-- newest price, not its day: until 0.12.0 a read (a tooltip, a Deals round) wrote a line's day on
-- without having seen the item, and lines saved so keep that day with no price on it.
M.FORGET_DAYS = 90

-- the day number a saved line's newest price is from, without unpacking the line; nil if unreadable
function M.last_seen_day(str)
	local day = tonumber(strmatch(str, '^(%d+)#'))
	if not day then
		return
	end
	if day > 1e7 then
		-- a 0.4 line: when its day ended (a timestamp), today's lowest, then the past lows with
		-- the time each day ended
		local next_push, daily_min, point_time = strmatch(str, '^(%d+)#(%d*)#%d*@?(%d*)')
		local seen = daily_min ~= '' and tonumber(next_push) or tonumber(point_time)
		return seen and day_of_time(seen - 43200) or nil
	end
	local low, market, point_day = strmatch(str, '^%d+#(%d*)#(%d*)#%d*#(%d*)')
	if not low then
		return
	end
	if low ~= '' or market ~= '' then
		return day
	end
	return tonumber(point_day)
end

-- must run inside a coroutine (it pauses). now: today's day number (given by tests). Returns how
-- many lines were forgotten, or nil when it already ran today.
function M.forget_old_prices(now)
	now = now or today()
	if not data or tp.faction_data.history_trimmed == now then
		return
	end
	tp.faction_data.history_trimmed = now
	-- the keys first, in one go: the walk below pauses, and a table must not gain keys (a scan
	-- recording a new item) while it is walked
	-- (Blackwater's lines too, since 0.10.1: store_of)
	local forgotten = 0
	for _, store in ipairs{data, store_of('neutral')} do
		local keys, n = {}, 0
		for key in pairs(store) do
			n = n + 1
			keys[n] = key
		end
		for i = 1, n do
			local key = keys[i]
			local str = store[key]
			local seen = type(str) == 'string' and last_seen_day(str)
			if seen and now - seen > FORGET_DAYS then
				store[key] = nil
				if store == data then
					value_cache[key] = nil
				end
				forgotten = forgotten + 1
			end
			tp.coro_slice(i, 500)
		end
	end
	-- and the hours of an item whose prices went, or not looked at in HOUR_DAYS (record_hour)
	forget_old_hours()
	return forgotten
end

-- Trade Prince 0.10 (roadmap, the public version, item 6: Best time to post without our data): the hours of the day from
-- your own scans, for core/item_facts.lua's post_hours where our data has none (its hours win where it has them). By the
-- collector's way with its hours (tools/data/collect.py, profile): per price key and UTC hour, the market and how many
-- were listed, each an average, the plain mean of the first HOUR_LOOKS looks, then each new one a HOUR_LOOKS-th, so a
-- first day does not outweigh the week after it. A look is the first complete look at the item in a clock hour
-- (record_view: a Full scan, a whole search), so a Deals round reading it every minute counts once an hour, as the
-- collector's one file an hour does. Unlike the collector's, the scans see only the hours you are at the house: an hour
-- not looked at in HOUR_DAYS days is let go, or its price of weeks ago would stand beside this week's. Only an item with
-- EVIDENCE_UNITS or more listed: of fewer, an hour's price is a seller or two asking, and every item seen would add its
-- hours to the saved file.
-- Kept compact (a Full scan sees thousands of items), a line a price key in tp.faction_data.hours: the clock hour of its
-- newest look (hours since 1970, UTC), then each hour of the day looked at, ";hour,market,units,looks,day" (day: the UTC
-- day of its newest look), all in base 36: "aph6;i,7ps,2s,3,frd;j,7pt,2r,1,frd" for a 1g item a hundred listed of, about
-- 15 characters an hour.
M.HOUR_LOOKS = 7
M.HOUR_DAYS = 14

local DIGITS = '0123456789abcdefghijklmnopqrstuvwxyz'
-- a whole number in base 36, as the data file writes its own (tools/data/collect.py, b36)
local function b36(n)
	n = floor(n + .5)
	if n <= 0 then
		return '0'
	end
	local text = ''
	while n > 0 do
		local digit = n % 36
		text = strsub(DIGITS, digit + 1, digit + 1) .. text
		n = floor(n / 36)
	end
	return text
end
local HOUR_PATTERN = ';(%w+),(%w+),(%w+),(%w+),(%w+)'
-- (the same with the whole slot first: a slot kept is copied as it is, record_hour's one format the slot it changes)
local SLOT_PATTERN = '(;(%w+),(%w+),(%w+),(%w+),(%w+))'

-- One look at an item: its market and how many were listed (record_view), into its hour. now: the time (given by tests).
-- A Full scan asks it of every item it sees: the line read once, the slots kept copied, the hour's own made (about 17
-- microseconds an item of 24 hours in plain Lua 5.1, 2026-12-03; 31 when every slot was made again).
function M.record_hour(item_key, market, units, now)
	if not hours_data or not market or market <= 0 or (units or 0) < EVIDENCE_UNITS then
		return
	end
	local stamp = floor((now or time()) / 3600)
	local line = hours_data[item_key]
	if line and tonumber(strmatch(line, '^(%w+)') or '', 36) == stamp then
		return -- (this hour's look is in)
	end
	local hour, day = stamp % 24, floor(stamp / 24)
	-- (the collector's: the first look the slot, each after it a share of 1 / (looks + 1), at least 1 / HOUR_LOOKS)
	local own = format(';%s,%s,%s,1,%s', b36(hour), b36(market), b36(units), b36(day))
	local parts, n, placed = {b36(stamp)}, 1, false
	for slot, h, price, count, looks, seen in string.gmatch(line or '', SLOT_PATTERN) do
		h = tonumber(h, 36)
		if h == hour then
			looks = tonumber(looks, 36)
			local share = 1 / min(looks + 1, HOUR_LOOKS)
			price, count = tonumber(price, 36), tonumber(count, 36)
			own = format(';%s,%s,%s,%s,%s', b36(hour), b36(price + (market - price) * share), b36(count + (units - count) * share),
				b36(min(looks + 1, HOUR_LOOKS)), b36(day))
		else
			-- (in hour order: this hour's before the first later one)
			if h > hour and not placed then
				n, placed = n + 1, true
				parts[n] = own
			end
			-- (an hour not looked at in HOUR_DAYS days goes)
			if day - tonumber(seen, 36) <= HOUR_DAYS then
				n = n + 1
				parts[n] = slot
			end
		end
	end
	if not placed then
		parts[n + 1] = own
	end
	hours_data[item_key] = table.concat(parts)
end

-- An item's hours from your scans, as core/market.lua's hourly gives our data's: prices[hour + 1] and units[hour + 1]
-- for the UTC hours 0 to 23 (false where not looked at in HOUR_DAYS days), and how many hours are known; nil without any.
-- Asked on a mouse over (the tooltip's Best time to post): one line read, the two lists made as our data's are.
function M.hourly(item_key, now)
	local line = hours_data and hours_data[item_key]
	if not line then
		return
	end
	local day = floor((now or time()) / 86400)
	local prices, units, known = {}, {}, 0
	for i = 1, 24 do
		prices[i], units[i] = false, false
	end
	for h, price, count, _, seen in string.gmatch(line, HOUR_PATTERN) do
		if day - tonumber(seen, 36) <= HOUR_DAYS then
			h = tonumber(h, 36) + 1
			prices[h], units[h] = tonumber(price, 36), tonumber(count, 36)
			known = known + 1
		end
	end
	if known == 0 then
		return
	end
	return prices, units, known
end

-- an item's hours as kept, so what draws them can tell they changed (gui/sheet.lua, update_hours); nil without any
function M.hours_line(item_key)
	return hours_data and hours_data[item_key]
end

-- the hours of an item whose prices went (forget_old_prices), or whose newest look is over HOUR_DAYS days old; in the
-- same thread, pausing by the clock
function M.forget_old_hours(now)
	if not hours_data then
		return
	end
	local day = floor((now or time()) / 86400)
	local keys, n = {}, 0
	for key in pairs(hours_data) do
		n = n + 1
		keys[n] = key
	end
	for i = 1, n do
		local key = keys[i]
		local stamp = tonumber(strmatch(hours_data[key] or '', '^(%w+)') or '', 36)
		if not data[key] or not stamp or day - floor(stamp / 24) > HOUR_DAYS then
			hours_data[key] = nil
		end
		tp.coro_slice(i, 500)
	end
end

-- the price history is read once the saved variables load (PLAYER_LOGIN); before that every price is unknown
function M.loaded()
	return data ~= nil
end

-- days since 1 January 1970 of a calendar date (Howard Hinnant's days_from_civil). Calendar days,
-- so summer time and time zones never make two days share a number or skip one.
function M.day_number_of(year, month, day)
	if month <= 2 then year = year - 1 end
	local era = floor(year / 400)
	local yoe = year - era * 400
	local doy = floor((153 * (month + (month > 2 and -3 or 9)) + 2) / 5) + day - 1
	local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

function M.day_of_time(timestamp)
	local t = date('*t', timestamp)
	return day_number_of(t.year, t.month, t.day)
end

do
	local current_day, until_time = 0, 0
	-- today's day number; worked out again only after local midnight
	function M.today()
		if time() >= until_time then
			local t = date('*t')
			current_day = day_number_of(t.year, t.month, t.day)
			t.hour, t.min, t.sec = 24, 0, 0
			until_time = time(t)
		end
		return current_day
	end
	-- the time today ends (kept for code that waits for midnight)
	function M.get_next_push()
		today()
		return until_time
	end
end

function new_record()
	return { day = today(), points = {} }
end

-- a 0.4 line becomes a 0.5 record: every past daily low is kept with its day; its old time was the
-- midnight that ended that day, so the day is read 12 hours earlier
function M.convert_old(str)
	local old = persistence.read(old_schema, str)
	local record = { day = day_of_time((old.next_push or time()) - 43200), low = old.daily_min_buyout, points = {} }
	for _, point in ipairs(old.data_points or empty) do
		if point.value and point.time then
			tinsert(record.points, { day = day_of_time(point.time - 43200), value = point.value })
		end
	end
	return record
end

-- the day's price for the record: its market price, else its lowest
local function day_price(record)
	return record.market or record.low
end

-- A line as history_schema writes it, read in one pass: the schema's own reader copies the rest of the line at every
-- separator. Every line of the owner's saved file read once (2026-12-08): 1.5 s and 244 MB of garbage by the schema's
-- reader, 0.31 s and 132 MB in one pass, the same records. nil for a line not in that form, left to the schema's reader.
local function read_line(str)
	local day, low, market, units, rest = strmatch(str, '^([^#]*)#([^#]*)#([^#]*)#([^#]*)#([^#]*)')
	if not day then
		return
	end
	-- (the past days "day@value@units", each starting where the one before it ended and a ";" after it)
	local points, n, at = {}, 0, 1
	if rest ~= '' then
		for start, point_day, value, point_units, stop in string.gmatch(rest, '()([^;@]*)@([^;@]*)@([^;@]*)()') do
			if start ~= at then
				return
			end
			n = n + 1
			points[n] = { day = tonumber(point_day), value = tonumber(value), units = tonumber(point_units) }
			at = stop + 1
		end
		if at ~= #rest + 2 then
			return
		end
	end
	return { day = tonumber(day), low = tonumber(low), market = tonumber(market), units = tonumber(units), points = points }
end

local function unpack_record(str)
	-- a 0.4 line starts with a timestamp (10 digits), a 0.5 line with a day number (5 digits)
	local first = tonumber(strmatch(str, '^[^#]*'))
	if first and first > 1e7 then
		return convert_old(str)
	end
	local record = read_line(str) or persistence.read(history_schema, str)
	record.day = record.day or today()
	return record
end

-- Trade Prince (2026-11-23): two saved lines of one item made one, for the stores that are merged at
-- login (main.lua, merge_stray). The line with the later day stays "today"; the other's day
-- becomes a past day, and the past days of both are kept, a day once, the newest MAX_POINTS. For a
-- day both have, today or a past one: the first line's market price, else the other's, else the
-- lower lowest (a past day with its units is a market price, push_record). Since 0.12.0 a read no
-- longer rolls a line on (read_record), so the same day can be one line's today and the other's
-- past day: one rule for both, and the merge reads the same whether or not either line was rolled on.
function M.merge_lines(a, b)
	if not a or not b then
		return a or b
	end
	local ok_a, first = pcall(unpack_record, a)
	local ok_b, second = pcall(unpack_record, b)
	if not (ok_a and ok_b) then
		return ok_a and a or b
	end
	local ra = second.day > first.day and second or first
	local by_day, points = {}, {}
	local function add(point)
		if not (point.day and point.value and point.day < ra.day) then
			return
		end
		local kept = by_day[point.day]
		if not kept then
			by_day[point.day] = point
			tinsert(points, point)
		elseif not kept.units and (point.units or point.value < kept.value) then
			kept.value, kept.units = point.value, point.units
		end
	end
	-- (a line's past days, and its today as a past day when the other's day is later)
	local function add_line(record)
		for _, point in ipairs(record.points or empty) do add(point) end
		if record.day < ra.day and day_price(record) then
			add({ day = record.day, value = day_price(record), units = record.market and record.units or nil })
		end
	end
	if second.day == first.day then
		first.low = first.low and second.low and min(first.low, second.low) or first.low or second.low
		if not first.market then
			first.market, first.units = second.market, second.units
		end
	end
	add_line(first)
	add_line(second)
	sort(points, function(x, y) return x.day > y.day end)
	while #points > MAX_POINTS do
		tremove(points)
	end
	ra.points = points
	return persistence.write(history_schema, ra)
end

-- An item's record as of today: a line whose day has ended is rolled on in memory (that day's price becomes a past day,
-- push_record) and returned; nothing is written. A saved line changes only when something is recorded (process_price,
-- record_view), merged (merge_lines) or let go (forget_old_prices, retire_plain), never on a read. Until 0.12.0 the first
-- read of an item each day wrote the rolled line back, so a tooltip changed saved data, and the day's first read of
-- every line of the owner's saved file (53,866) took 2.9 s and made 344 MB of garbage; 0.44 s and 136 MB since, with
-- read_line (2026-12-08). The owner, 2026-12-08: "do things similarly to simplify, use a proven approach and maybe also
-- improve performance, speed, overhead". A line's day is so the day of its newest recording and may be days old: what
-- reads a line without read_record (count_line, last_seen_day, merge_lines, retire_plain) takes that day's price as a
-- past day's.
-- (store: a house's lines, store_of; the normal house's when nil)
function read_record(item_key, store)
	store = store or data
	local line = store[item_key]
	local record = line and unpack_record(line) or new_record()
	if record.day < today() then
		push_record(record)
	end
	return record
end

-- before 0.8 every ending of a gear item was priced as one, under
-- "id:0". Trade Prince reads gear by its ending now, but that old mixed price stayed under "id:0", where a
-- price asked by item ID (AuxForeverAPI) or a plain link still found it, never updated again. The
-- first time an item's ending gets a price, an "id:0" price with nothing newer than the update is
-- removed. One kept since the update is a real plain item and stays.
local retire_checked = {}
local function retire_plain(item_key)
	local id, ending = strmatch(item_key, '^(%d+):(.+)$')
	if not id or ending == '0' or retire_checked[id] then
		return
	end
	retire_checked[id] = true
	local plain = id .. ':0'
	local str = data[plain]
	if not str then
		return
	end
	local old = unpack_record(str)
	local last = (old.low or old.market) and old.day or (old.points and old.points[1] and old.points[1].day) or 0
	if last < (price_keys_since or 0) then
		data[plain] = nil
		value_cache[plain] = nil
	end
end

function write_record(item_key, record, store)
	store = store or data
	store[item_key] = persistence.write(history_schema, record)
	if store ~= data then
		return
	end
	if value_cache[item_key] then
		value_cache[item_key] = nil
	end
	retire_plain(item_key)
end

function push_record(record)
	local price = day_price(record)
	if price then
		tinsert(record.points, 1, { day = record.day, value = price, units = record.market and record.units or nil })
		while #record.points > MAX_POINTS do
			tremove(record.points)
		end
	end
	record.day, record.low, record.market, record.units = today(), nil, nil, nil
end

-- a scan sees every auction, and Trade Prince unpacked and repacked the item's saved history for
-- each one. Today's lowest price per item is kept in memory (one number per item seen today), so
-- the saved text is only touched when a price is a new low for the day.
-- (a table a house: a low at one is no low at the other, 0.10.1)
local today_min, today_day = {faction = {}, neutral = {}}, 0

local function today_min_table(house)
	if today() ~= today_day then
		today_min, today_day = {faction = {}, neutral = {}}, today()
	end
	return today_min[house == 'neutral' and 'neutral' or 'faction']
end

function M.process_auction(auction_record)
	process_price(auction_record.price_key or auction_record.item_key, auction_record.buyout_price, auction_record.count)
end

-- the same from plain numbers: a price key, a buyout and how many it is for (0.8.2.1: the Full scan
-- reads these without building an auction record)
function M.process_price(key, buyout_price, count)
	local unit_buyout_price = ceil(buyout_price / count)
	if unit_buyout_price <= 0 then
		return
	end
	-- (into the lines of the house open: store_of)
	local mins = today_min_table(writing)
	local known = mins[key]
	if known and unit_buyout_price >= known then
		return
	end
	local store = store_of(writing)
	local item_record = read_record(key, store)
	if unit_buyout_price < (item_record.low or math.huge) then
		if not item_record.low and not item_record.market then
			count_priced()
		end
		item_record.low = unit_buyout_price
		write_record(key, item_record, store)
	end
	mins[key] = item_record.low or unit_buyout_price
end

-- units of an auction record: commodity tiers and replicated stacks carry them in count, an item
-- search row is auction_count identical auctions of one item each
function M.record_units(record)
	return max(1, record.count or 1) * max(1, record.auction_count or 1)
end

-- Market price of a list of unit prices and counts, flat: {price1, count1, price2, count2, ...}.
-- The middle unit price of the cheapest MARKET_SHARE of the units (at least one unit): close to the
-- cheapest price that has a real amount behind it, and one odd cheap auction does not set it.
-- Build 3 averaged the cheapest 20%, which in a deep market reached far above the lowest listing
--.
-- depth (bait_line): the cheapest share is at least this many units, or all of them when fewer.
function M.market_price(flat, depth)
	local n = #flat / 2
	if n == 0 then
		return
	end
	local order = {}
	local total = 0
	for i = 1, n do
		order[i] = i
		total = total + flat[2 * i]
	end
	if total <= 0 then
		return
	end
	sort(order, function(a, b) return flat[2 * a - 1] < flat[2 * b - 1] end)
	local middle = ceil(max(min(depth or 1, total), ceil(total * MARKET_SHARE)) / 2)
	local seen, price = 0
	for _, i in ipairs(order) do
		seen = seen + flat[2 * i]
		price = flat[2 * i - 1]
		if seen >= middle then
			break
		end
	end
	return price, total, flat[2 * order[1] - 1]
end

-- Bait, the one rule for it: a listing priced under BAIT_SHARE of the market of the listings around
-- it is a bait listing or a mistake, not what the item sells for. That market is market_price's over
-- at least BAIT_DEPTH units (all of them when fewer), so what falls under half of it is few units by
-- its make: under half the cheapest 5% of a deep market, one or two listings of a thin one; and of two
-- listings alone neither can be told odd. With fewer than BAIT_DEPTH units read, a market known
-- otherwise stands in (our data's of now, core/market.lua's recent, DEPTH_UNITS deep as well). Our
-- data's lowest skips the same half (tools/data/collect.py, figures). The Auctions tab leaves bait
-- out of undercut, and the Sell tab does not match it (tabs/sell/rules.lua, cheapest_listing). The
-- Deals tab does not skip it, since a cheap thin listing is exactly a deal (its 'margin' doubt, which
-- weighed it from the other side, went on 2026-11-27: tabs/deals/core.lua, DOUBTS).
BAIT_SHARE = .5
BAIT_DEPTH = 5

-- the price under which a listing of flat (as market_price takes it) is bait, or nil; known: a market
-- of the item from elsewhere, for when flat has fewer than BAIT_DEPTH units
function M.bait_line(flat, known)
	local units = 0
	for i = 2, #flat, 2 do
		units = units + flat[i]
	end
	local market = units < BAIT_DEPTH and known or market_price(flat, BAIT_DEPTH)
	return market and market * BAIT_SHARE
end

-- One complete view of an item (every auction of it): flat unit prices and counts as above. Sets
-- today's market price and units (the latest complete view of the day wins) and today's lowest.
-- house: the house it was seen at (the one open when nil: store_of)
function M.record_view(item_key, flat, house)
	house = house or writing
	local market, units, lowest = market_price(flat)
	if not market then
		return
	end
	local store = store_of(house)
	local record = read_record(item_key, store)
	if not record.low and not record.market then
		count_priced()
	end
	record.market, record.units = market, units
	if lowest < (record.low or math.huge) then
		record.low = lowest
	end
	write_record(item_key, record, store)
	local mins = today_min_table(house)
	mins[item_key] = record.low
	-- (0.10) and into its hour of the day, for Best time to post without our data: the normal house's alone
	if house ~= 'neutral' then
		record_hour(item_key, market, units)
	end
end

-- A complete view from auction records (one item's search results). views (0.8), when given, keeps
-- what was seen of each price key earlier in the same scan, so the versions of one gear name add up.
-- hold: only add to views and write nothing yet; the scan writes the
-- price with write_view once the item's last version is in, so a search stopped halfway through an
-- item's versions does not replace today's price with part of them. Returns the price key.
function M.record_view_of(records, views, hold)
	local flat, key = {}, nil
	for _, record in ipairs(records or empty) do
		local units = record_units(record)
		local record_key = record.price_key or record.item_key
		if (record.buyout_price or 0) > 0 and record_key and units > 0 then
			key = key or record_key
			if record_key == key then
				tinsert(flat, ceil(record.buyout_price / max(1, record.count or 1)))
				tinsert(flat, units)
			end
		end
	end
	if key then
		if views then
			local seen = views[key] or {}
			views[key] = seen
			for _, v in ipairs(flat) do tinsert(seen, v) end
			flat = seen
		end
		if not hold then
			record_view(key, flat)
		end
	end
	return key
end

-- the view kept for a price key in a scan's views (see record_view_of)
function M.write_view(views, key)
	if views and views[key] then
		record_view(key, views[key])
	end
end

-- (house: 'neutral' for Blackwater's lines, the normal house's when nil)
function M.data_points(item_key, house)
	if house == 'neutral' then
		local store = store_of('neutral')
		return store[item_key] and read_record(item_key, store).points or nil
	end
	return read_record(item_key).points
end

-- Trade Prince (2026-12-01): the line through the past days' prices, read at a day: Theil-Sen, the middle of every pair of
-- days' slopes, on the logarithms of the prices (one odd day moves it little, where a least-squares line follows it), and
-- the middle of what each day leaves for the line's height. Returns the logarithm of the price the line reads at day and
-- the slope a day (-.035: falling 3.5% a day), or nil on fewer than TREND_DAYS days. Two arrays are kept for the work:
-- the cache asks once a day for each item it holds, and a round of the Deals tab asks of thousands.
M.TREND_DAYS = 3
local slopes, offsets = {}, {}
local function middle_of(list, n)
	for i = n + 1, #list do list[i] = nil end
	sort(list)
	local half = floor(n / 2)
	return n % 2 == 1 and list[half + 1] or (list[half] + list[half + 1]) / 2
end
local function trend_of(points, day)
	local n = 0
	for _, point in ipairs(points) do
		if point.value and point.value > 0 then n = n + 1 end
	end
	if n < TREND_DAYS then
		return
	end
	local count = 0
	for i = 1, #points - 1 do
		local a = points[i]
		if a.value and a.value > 0 then
			for k = i + 1, #points do
				local b = points[k]
				if b.value and b.value > 0 and b.day ~= a.day then
					count = count + 1
					slopes[count] = (math.log(a.value) - math.log(b.value)) / (a.day - b.day)
				end
			end
		end
	end
	if count == 0 then
		return
	end
	local slope = middle_of(slopes, count)
	count = 0
	for _, point in ipairs(points) do
		if point.value and point.value > 0 then
			count = count + 1
			offsets[count] = math.log(point.value) - slope * point.day
		end
	end
	return middle_of(offsets, count) + slope * day, slope
end

-- The player's own usual price: the weighted median of the past days (a day's weight halves every HALF_LIFE days),
-- and since 2026-12-01 moved TREND_PULL of the way toward the line through them read at today (trend_of), on
-- TREND_DAYS days or more (the owner, of Supreme Smasher on the Sell tab, its price falling for a month: "can give us an
-- even better idea of suggested sell price ... like in the example where it looks like a downwards trend"). Measured on
-- the collector's days of 2026-11-25 to 12-01 (20,811 item-days where buyers paid on two listings or more): against what
-- buyers paid that day, the median wrong by 11.9% where the weighted median alone was 12.9% (both halves of the days:
-- 12.6 to 11.5, 12.7 to 11.9), and on items falling over 5% a day 22% and about right where it was 29% and a fifth too
-- high. The whole way to the line was wrong by 13.5% and overshot a fall; moving averages over 3 or 7 days, an
-- exponential one and a least-squares line all did worse than the weighted median. Whole copper, and never past the
-- cheapest or dearest day. Second value: the line's slope. Our data's usual became the lower of its 7 days' mean and
-- yesterday's market in 0.12.0 (core/market.lua, usual_of); this rule did not take yesterday's too: measured on our data's
-- days the same day (tools/calibrate/sold_usual.py, U, house 110's second half), it stood as near what the cheap end
-- asked next as that new rule (mean |log| 0.335 against 0.332), and the lower with yesterday's put it further (0.343).
M.TREND_PULL = .5
local function compute_value(record)
	local points = record.points
	if #points == 0 then
		return day_price(record)
	end
	local total_weight, weighted_values = 0, {}
	local newest = points[1].day
	for _, point in ipairs(points) do
		local weight = .5 ^ ((newest - point.day) / HALF_LIFE)
		total_weight = total_weight + weight
		tinsert(weighted_values, { value = point.value, weight = weight })
	end
	for _, weighted_value in ipairs(weighted_values) do
		weighted_value.weight = weighted_value.weight / total_weight
	end
	local value = weighted_median(weighted_values)
	local line, slope = trend_of(points, today())
	if line and value and value > 0 then
		-- (never past the cheapest or the dearest of the days: a line through a few wild asking prices, 4s to 10g in four
		-- days, reads at today far beyond anything seen. Not measured: a guard, which a real market's days seldom meet)
		local low, high
		for _, point in ipairs(points) do
			if point.value and point.value > 0 then
				low, high = min(low or point.value, point.value), max(high or point.value, point.value)
			end
		end
		value = max(low, min(high, floor(value * math.exp(TREND_PULL * (line - math.log(value))) + .5)))
	end
	return value, slope
end

-- Trade Prince (2026-12-01): how much the price swings from day to day in the player's own scans: the
-- standard deviation of the logarithms of the past days' prices (0.69 for 1g 75s, 35s, 55s and 54s: the
-- dearest day three times the middle one), and the cheapest and dearest of those days. nil on fewer than
-- SWING_DAYS days. The Deals tab's doubt 'swing' (tabs/deals/core.lua, where it was measured).
M.SWING_DAYS = 3
local function swing_of(points)
	local n, sum, low, high = 0, 0, nil, nil
	for _, point in ipairs(points) do
		local value = point.value
		if value and value > 0 then
			n, sum = n + 1, sum + math.log(value)
			low = (not low or value < low) and value or low
			high = (not high or value > high) and value or high
		end
	end
	if n < SWING_DAYS then
		return
	end
	local mean, squares = sum / n, 0
	for _, point in ipairs(points) do
		local value = point.value
		if value and value > 0 then
			squares = squares + (math.log(value) - mean) ^ 2
		end
	end
	return math.sqrt(squares / (n - 1)), low, high
end

local function cached(item_key)
	local entry = value_cache[item_key]
	if not entry or entry.day ~= today() then
		local record = read_record(item_key)
		local seen = record.low and record.day or (record.points[1] and record.points[1].day)
		-- the latest price: today's (market, else lowest) when seen today, else the newest past day's
		local latest = day_price(record) or (record.points[1] and record.points[1].value)
		-- complete: days with a complete look (a Full scan or full search, which counts what is
		-- listed), not only the lowest price of a single auction or a 0.4 line. Today counts once it
		-- has one
		-- Trade Prince (2026-11-23): and only days with EVIDENCE_UNITS or more listed. A day with one
		-- or two listed is what a seller or two asked, not a price. Seen in game: Carving Knife of
		-- Frost Protection, listed twice at 13s and 4s, then once at 10g on two days: a usual price
		-- of 10g on "4 days", and one at 8s 49c shown as "1% vs usual, +9g 41s profit". Our data's
		-- prices are held to the same (core/market.lua, days); the panel has said "Thin: at most 2
		-- listed on any past day. That is an asking price." all along, and made the deal anyway.
		local complete = (record.units or 0) >= EVIDENCE_UNITS and 1 or 0
		for _, point in ipairs(record.points) do
			if (point.units or 0) >= EVIDENCE_UNITS then complete = complete + 1 end
		end
		local swing, swing_low, swing_high = swing_of(record.points)
		-- (the scan days that saw it listed, against the window it was counted in: own_seen)
		local window, listed = scan_window_now(), 0
		for _, point in ipairs(record.points) do
			if window[point.day] then listed = listed + 1 end
		end
		local value, trend = compute_value(record)
		entry = { value = value, trend = trend, latest = latest, day = today(), days = #record.points, complete = complete, age = seen and today() - seen or nil,
			swing = swing, swing_low = swing_low, swing_high = swing_high, listed = listed, listed_window = window }
		value_cache[item_key] = entry
	end
	return entry
end

-- Trade Prince: the usual price the whole addon goes by is the price layer's (core/price.lua, usual):
-- our data's (each ending its own), else Trade Prince's own where that rests on more days (own_value). Who reads it here:
-- core/price.lua's header.
function M.value(item_key)
	return (prices.usual(item_key))
end

-- Trade Prince: its own usual price alone, from the player's scans (upstream's value)
function M.own_value(item_key)
	-- an item without any history needs no unpacking and no cache entry (the Sniper asks
	-- about every item on the auction house)
	if not data[item_key] then
		return
	end
	return cached(item_key).value
end

-- how fast its price moves in the player's own scans: the slope a day of the line through the past days (trend_of;
-- -.035 is falling 3.5% a day), which the usual price is moved toward; nil on fewer than TREND_DAYS days
function M.own_trend(item_key)
	if not data or not data[item_key] then
		return
	end
	return cached(item_key).trend
end

-- how much its price swings from day to day in the player's own scans (swing_of), and the cheapest and
-- dearest past day; nil on fewer than SWING_DAYS past days. Asked for every row of the Deals table: an
-- item without history builds nothing, and the rest come from the day's cache.
function M.own_swing(item_key)
	if not data[item_key] then
		return
	end
	local entry = cached(item_key)
	return entry.swing, entry.swing_low, entry.swing_high
end

-- on how many of the days the player scanned in the SEEN_DAYS before today the item was listed, and how many days that
-- was; nil on fewer than SEEN_SCANS such days. An item with no history was listed on none. Asked for every row of the
-- Deals table: from the day's cache, worked out again only when the window has changed since.
function M.own_seen(item_key)
	local window = scan_window_now()
	if window.n < SEEN_SCANS then
		return
	end
	if not data or not data[item_key] then
		return 0, window.n
	end
	local entry = cached(item_key)
	if entry.listed_window ~= window then
		value_cache[item_key] = nil
		entry = cached(item_key)
	end
	return entry.listed, window.n
end

-- the usual price and how many days of history it rests on, from the same cache (the
-- Sniper used to unpack the saved history again just to count its days)
function M.value_and_days(item_key)
	if not data[item_key] then
		return nil, 0
	end
	local entry = cached(item_key)
	return entry.value, entry.days
end

-- the usual price and how many past days of complete looks it rests on (since
-- 2026-11-23 only days with EVIDENCE_UNITS or more listed, see cached). The Sniper counts only those: Fading Echo's usual of 79s came from two 0.4 days that only kept the
-- lowest asking price, while a complete look yesterday saw it at 1s.
function M.value_and_complete_days(item_key)
	if not data[item_key] then
		return nil, 0
	end
	local entry = cached(item_key)
	return entry.value, entry.complete
end

-- the usual price and how many days ago Trade Prince last saw the item (0: today), or nil
function M.value_and_age(item_key)
	if not data[item_key] then
		return
	end
	local entry = cached(item_key)
	return entry.value, entry.age
end

-- the price of the latest complete look at the item (its market price, or
-- its lowest when no complete look was had that day) and how many days ago that was. Tooltips and
-- the recipe cost show this: players scan, post and leave, and need the tooltip to match the
-- auction house they just saw. The multi-day usual price (value) stays for
-- finding deals: the Sniper, the search % column and the percentage filters.
-- (house: 'neutral' for Blackwater's, its own line read: the cache is the normal house's)
function M.latest(item_key, house)
	if house == 'neutral' then
		local store = store_of('neutral')
		if not store[item_key] then
			return
		end
		local record = read_record(item_key, store)
		if day_price(record) then
			return day_price(record), 0
		end
		local point = record.points[1]
		return point and point.value, point and today() - point.day
	end
	if not data[item_key] then
		return
	end
	local entry = cached(item_key)
	return entry.latest, entry.age
end

-- (0.8.2 build 4: the "usually" line under Value and its 30% rule are gone; the tooltip shows the
-- usual price as a percent on the Value line)

-- "today", "1 day ago", "9 days ago" (kept for /prince price)
function M.age_text(age)
	if not age then
		return
	elseif age <= 0 then
		return 'today'
	elseif age == 1 then
		return '1 day ago'
	end
	return age .. ' days ago'
end

-- compact tooltip age: "today", "1d", "3d", "9d"
function M.short_age_text(age)
	if not age then
		return
	elseif age <= 0 then
		return 'today'
	end
	return age .. 'd'
end

function M.market_value(item_key)
	if not data[item_key] then
		return
	end
	return read_record(item_key).low
end

-- today's market price and the units it was worked out from, if a complete view was seen today
function M.today_market(item_key)
	if not data[item_key] then
		return
	end
	local record = read_record(item_key)
	return record.market, record.units
end

function weighted_median(list)
	sort(list, function(a,b) return a.value < b.value end)
	local weight = 0
	for _, v in ipairs(list) do
		weight = weight + v.weight
		if weight >= .5 - 1e-9 then
			return v.value
		end
	end
	return list[#list] and list[#list].value
end

-- the Full scan's auctions arrive in no item order. A collector gathers unit
-- prices and counts per item in flat number arrays while the scan runs; finish records each item
-- once (yielding every few hundred items) and drops everything.
-- (the house open as it starts: finish records there, whichever is open by then)
function M.new_collector()
	return { items = {}, count = 0, partial = {}, house = writing }
end

function M.collect(collector, record)
	local key = record.price_key or record.item_key
	if (record.buyout_price or 0) <= 0 or not key then
		return
	end
	collect_price(collector, key, ceil(record.buyout_price / max(1, record.count or 1)), record_units(record))
end

-- the same from plain numbers: a unit price and how many units are listed at it
function M.collect_price(collector, key, unit_price, units)
	local flat = collector.items[key]
	if not flat then
		flat = {}
		collector.items[key] = flat
		collector.count = collector.count + 1
	end
	tinsert(flat, unit_price)
	tinsert(flat, units)
end

-- must run inside a coroutine (it yields). each(key, flat), optional, sees every complete item's
-- prices before they are recorded (0.8.2: the Sniper's markets from a Full scan)
function M.finish_collector(collector, each)
	local done = 0
	for key, flat in pairs(collector.items) do
		if not collector.partial[tonumber(strmatch(key, '^%d+'))] then
			if each then
				each(key, flat)
			end
			record_view(key, flat, collector.house)
		end
		done = done + 1
		-- by the clock: 200 items a frame made single long frames at the end of a
		-- Full scan
		tp.coro_slice(done, 200)
	end
	collector.items, collector.count, collector.partial = {}, 0, {}
end

-- /prince price <item>. What Trade Prince keeps for an item, in plain words, so a price that
-- looks wrong can be checked against what was recorded. money_text formats copper.
function M.report(item_key, money_text)
	if not data[item_key] then
		return {'No price history for this item yet.'}
	end
	local record = read_record(item_key)
	local entry = cached(item_key)
	local lines = {}
	tinsert(lines, format('Value in tooltips (latest look, seen %s): %s', age_text(entry.age) or '?', entry.latest and money_text(entry.latest) or '?'))
	tinsert(lines, format('Usual price, for finding deals: %s, from %d past %s', entry.value and money_text(entry.value) or '?', #record.points, #record.points == 1 and 'day' or 'days'))
	if record.points[1] == nil then
		tinsert(lines, 'With no past days yet, the usual price is today\'s price. Today counts from tomorrow on.')
	else
		tinsert(lines, 'Today is not part of the usual price until the day ends.')
	end
	tinsert(lines, format('Today: lowest %s; market %s', record.low and money_text(record.low) or '?', record.market and (money_text(record.market) .. format(' (of %d listed)', record.units or 0)) or '? (no complete look today)'))
	local parts = {}
	for _, point in ipairs(record.points) do
		tinsert(parts, format('%s %s', age_text(today() - point.day), money_text(point.value)) .. (point.units and format(' (%d listed)', point.units) or ' (lowest, 0.4)'))
	end
	if #parts > 0 then
		tinsert(lines, 'Past days: ' .. table.concat(parts, ', '))
	end
	return lines
end

-- Trade Prince (2026-11-29): /prince data's first line, what the player's own scans have priced: "Your scans:
-- prices of 4812 items." Counted when asked (a chat command, once), never kept.
function M.status_line()
	local n = 0
	for _ in pairs(data or empty) do
		n = n + 1
	end
	return format('Your scans: prices of %s.', tp.count_text(n, 'item'))
end

-- /prince memory detail
function M.memory_counts()
	local cached_n, today_n = 0, 0
	for _ in pairs(value_cache) do cached_n = cached_n + 1 end
	for _, mins in pairs(today_min) do
		for _ in pairs(mins) do today_n = today_n + 1 end
	end
	return cached_n, today_n
end
