select(2, ...) 'tp'

local sell_tab = require 'tp.tabs.sell'
local outcomes = require 'tp.core.outcomes'
local guard = require 'tp.core.guard' -- (place_bid: the gold kept back and the dry run)
local money = require 'tp.util.money'

function M.print(...)
	DEFAULT_CHAT_FRAME:AddMessage(LIGHTYELLOW_FONT_COLOR_CODE .. '<Trade Prince> ' .. join(map({...}, tostring), ' '))
end

-- The share of a sale the auction house keeps, in one place for every tab (0.8.2.1, outside review
--; it was written in three files). 5% on a faction's house is Seen (the owner, 2026-11-25:
-- "normal auctions take only 5%"; a sale announced at 91s was recorded at 86s 45c on 2026-11-15).
M.AUCTION_CUT = .05

local event_frame = CreateFrame'Frame'
for _, event in pairs{'ADDON_LOADED', 'PLAYER_LOGIN', 'AUCTION_HOUSE_SHOW', 'AUCTION_HOUSE_CLOSED'} do
	event_frame:RegisterEvent(event)
end

-- Trade Prince (2026-11-30): whether the auction house is open, from AUCTION_HOUSE_SHOW to AUCTION_HOUSE_CLOSED. Set
-- here before anything else hears of either event, so every handler of both reads it right (util/info.lua's
-- auction_house_open reads it too). Nothing sends the auction house a request while it is false.
local house_is_open = false
function M.house_open()
	return house_is_open
end

local tp_events = {}
M.event = setmetatable({}, {__metatable=false, __newindex=function(_, k, v) tp_events[k](v) end})

do
	local handlers, handlers2, handlers3 = {}, {}, {}
	function tp_events.LOADED(f)
		tinsert(handlers, f)
	end
	function tp_events.PLAYER_LOGIN(f)
		tinsert(handlers2, f)
    end
    function tp_events.AUCTION_HOUSE_LOADED(f)
        tinsert(handlers3, f)
    end
	event_frame:SetScript('OnEvent', function(_, event, arg1, ...)
		if event == 'ADDON_LOADED' then
            if arg1 == 'TradePrince' then
                for _, f in ipairs(handlers) do f(arg1, ...) end
            elseif arg1 == 'Blizzard_AuctionHouseUI' then
                for _, f in ipairs(handlers3) do f(arg1, ...) end
            end
		elseif event == 'PLAYER_LOGIN' then
			remember_realm() -- Trade Prince: the realm's name, for a login where the game gives none (resolve_realm)
			for _, f in ipairs(handlers2) do f(arg1, ...) end
            sort_item_names(account_data.auctionable_items)
            print('loaded. /prince for help')
            print(full_scan_reminder(account_data.replicate_time, time(), scan_on_open()))
            local conflict = clashing_addon()
            if conflict then print(conflict) end
		else
			house_is_open = event == 'AUCTION_HOUSE_SHOW'
			if event == 'AUCTION_HOUSE_SHOW' then
				remember_realm()
				-- Trade Prince: which house this is, before anything shows a cut (core/outcomes.lua, open_house)
				outcomes.house_opened()
			end
			_M[event](arg1, ...)
			if event == 'AUCTION_HOUSE_CLOSED' then
				-- (after the end of the visit, which counts its posts at this house's cut: frame.lua, visit_end)
				outcomes.house_closed()
			end
		end
	end)
end

-- Trade Prince: the addon's own events, for a change that other parts follow without the part that makes
-- it knowing them. A module listens with tp.event.NAME = handler; fire_event(NAME, ...) hands it to each
-- handler, in the order they were set. Each is declared here, by name (WATCH_LIST_CHANGED went with the watch
-- list, 2026-11-26):
--   RECIPES_LEARNED (line): a character's recipes of a profession newly known (core/profession_log.lua); the
--     Professions tab plans again (2026-11-30).
--   TRAINER_READ: a trainer's window said more of what it teaches than was known (core/profession_log.lua); the
--     Professions tab plans again, its trainers named by what they teach (2026-11-30).
--   CANCEL_CONFIRMED (auction_id): the auction house confirmed a cancel the Auctions tab sent (tabs/auctions/core.lua);
--     the visit's line counts it (frame.lua). The game's AUCTION_CANCELED is no count of cancels: it came for each
--     auction that ran out while the house stood open, 76 of them, and the line said "This visit you cancelled 76"
--     (Seen 2026-12-07, the owner: "I didn't cancel them so this is incorrect").
do
	local handlers = {RECIPES_LEARNED = {}, TRAINER_READ = {}, CANCEL_CONFIRMED = {}}
	for name, list in pairs(handlers) do
		tp_events[name] = function(f) tinsert(list, f) end
	end
	function M.fire_event(name, ...)
		for _, f in ipairs(handlers[name]) do
			f(...)
		end
	end
end

-- Trade Prince (2026-11-26): the addon's popups, by name, each a definition as the game's popups take one
-- (text, button1, button2, OnAccept, OnCancel, OnShow, OnHide, hasEditBox, maxLetters; and primary: button1
-- in the gold though it is not Accept or Yes), shown by
-- show_popup (gamepad.lua) in a dialog of the addon's own. Kept here, not in the game's StaticPopupDialogs:
-- Trade Prince writes nothing into the game's tables, and nothing reads them there any more. A file
-- that defines one: tp.popups.NAME = {...}.
M.popups = {}

-- The item names for autocompletion, shortest first. 0.8.2.1: the whole list
-- (tens of thousands of names) was sorted at every login and /reload; it is sorted only when a name
-- was added since (they are added at the end), which one pass over the list tells.
local function name_before(a, b)
    return strlen(a) < strlen(b) or (strlen(a) == strlen(b) and a < b)
end

function M.sort_item_names(names)
    for i = 2, #names do
        if name_before(names[i], names[i - 1]) then
            sort(names, name_before)
            return true
        end
    end
    return false
end

-- auxForever, the addon Trade Prince grew from, takes over the auction house window and writes its prices into
-- tooltips as Trade Prince does: with both enabled there are two windows and every tooltip line twice. Returns the
-- warning for the login lines, or nil. (`== true`: a stubbed or missing API must not read as loaded.)
-- Trade Prince (2026-12-02): DaylightUI's Auction House module too, which shows its own window in place of the game's
-- and holds the game's aside (Code: DaylightUI 2.5.6's DaylightUI_AuctionHouse/Window.lua, in .reference), as Trade
-- Prince does: the two would take the window from each other. One line for each that is loaded.
function M.clashing_addon()
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded
    if not loaded then
        return
    end
    local lines = {}
    if loaded('auxForever') == true then
        -- (a caution, orange: red is for money lost)
        tinsert(lines, color.orange('auxForever is enabled too: both take over the auction house window, and every tooltip line comes twice. Turn auxForever off in the AddOns list, then /reload.'))
    end
    if loaded('DaylightUI_AuctionHouse') == true then
        tinsert(lines, color.orange("DaylightUI's Auction House is enabled too: both take over the auction house window. Turn DaylightUI_AuctionHouse off in the AddOns list, then /reload."))
    end
    if #lines > 0 then
        return table.concat(lines, '\n')
    end
end

-- the second line at login and after /reload. Tooltip prices come
-- from scans, and a Full scan records every price at once, so it says when the last one was and
-- asks for one; with Full scan on open (on_open, the default since 2026-12-01), that one runs by itself.
function M.full_scan_reminder(last, now, on_open)
    local scan = color.accent.background('Full scan')
    if not last or last <= 0 then
        if on_open then
            return 'Tip: open the auction house and Trade Prince runs a ' .. scan .. ' (or click Scan, top right of the Trade Prince window). It records every price, so your tooltips are right anywhere in the world.'
        end
        return 'Tip: at the auction house, run a ' .. scan .. ' (Scan, top right of the Trade Prince window). It records every price, so your tooltips are right anywhere in the world.'
    end
    local hours = floor(max(0, now - last) / 3600)
    local age
    if hours < 1 then
        age = 'less than an hour ago'
    elseif hours < 24 then
        age = hours .. (hours == 1 and ' hour ago' or ' hours ago')
    else
        local days = floor(hours / 24)
        age = days .. (days == 1 and ' day ago' or ' days ago')
    end
    if on_open then
        return 'Last ' .. scan .. ': ' .. age .. '. One runs as you open the auction house, at most one every 15 minutes.'
    end
    return 'Last ' .. scan .. ': ' .. age .. '. Run one on each visit to the auction house to keep your tooltip prices current.'
end

-- one character's saved settings with the defaults filled in. 0.8.2: the tooltip lines are
-- filled in one by one, so a line added later (Usually) starts on for a character that already had
-- tooltip settings (assign only fills what is missing at its own level)
TOOLTIP_DEFAULTS = {
    value = true,
    usually = true,
    crate = true, -- the Waylaid Crate lines, now with a switch
    -- full stack by default, hold Shift for 1 item
    stack = true,
    merchant_sell = true,
    merchant_buy = false,
    daily = false,
    disenchant_value = false,
    disenchant_distribution = false,
    money_icons = false,
}
function M.character_settings(saved)
    assign(saved, {bid_auction_ids = {}})
    return saved
end
-- (0.11.1) the tooltip's lines are the account's, every character's alike (the owner, 2026-12-05: "they are all mine,
-- under the same account, do we even need any separation?"). Until then each character kept its own: the account's start
-- from the first character to log in with 0.11.1, and each character's own copy goes.
function M.account_tooltip(account, character)
    if type(account.tooltip) ~= 'table' then
        account.tooltip = type(character.tooltip) == 'table' and character.tooltip or {}
    end
    character.tooltip = nil
    assign(account.tooltip, TOOLTIP_DEFAULTS)
    return account.tooltip
end

-- Trade Prince (2026-11-23): the realm name the saved data is kept under.
-- Seen in the owner's saved data, 2026-11-23: at the moment the addon loads, GetRealmName answered
-- "" (from the first login after 2026-11-19 on; an addon that asks later in the login got the name,
-- another that asks early got "" too). The character's settings, the faction's price history, logs
-- and posting settings and the realm's searches were all started anew under keys with an empty
-- realm ("|Alliance"), and everything from before sat unread under the real name: no past days, no
-- favorite searches, no earlier purchases to post. Why the name is empty then: Unknown (the game was
-- updated to build 71037 between the two dates).
-- So: the name the game gives when it gives one, and remembered per character (account.realms, also
-- at PLAYER_LOGIN and when the auction house opens); when it gives none, the remembered one, else the
-- one realm this character has saved data under; else "" as before, until a later login knows.
function M.realm_name()
    local name = GetRealmName and GetRealmName()
    return type(name) == 'string' and name ~= '' and name or nil
end

-- (0.11.1) and by the first name too, as a character was kept before (player_name); and a character new to Trade
-- Prince takes the one realm the account's others are kept under: the name is hidden from addons on Forever (Seen
-- 2026-11-23), so a new character (a bank alt) started apart, under the empty name, from the faction's purchases, lots
-- and prices, and stayed apart. With characters on two realms a new one cannot be told: the empty name, as before.
local function realm_of_keys(stores, character)
    local found
    for key in pairs(stores) do
        local key_realm, key_character = strmatch(key, '^(.*)|([^|]*)$')
        if key_character == character and key_realm ~= '' then
            if found and found ~= key_realm then
                return '' -- two realms: it cannot be told which
            end
            found = key_realm
        end
    end
    return found
end
local function only_realm(saved)
    local found
    for _, stores in ipairs{saved.character, saved.faction} do
        for key in pairs(stores) do
            local key_realm = strmatch(key, '^(.*)|[^|]*$')
            if key_realm and key_realm ~= '' then
                if found and found ~= key_realm then
                    return nil
                end
                found = key_realm
            end
        end
    end
    return found
end
function M.resolve_realm(saved, character, first)
    saved.account.realms = type(saved.account.realms) == 'table' and saved.account.realms or {}
    local realms = saved.account.realms
    local realm = realm_name()
    if realm then
        realms[character] = realm
        return realm
    elseif realms[character] then
        return realms[character]
    elseif first and first ~= character and realms[first] then
        return realms[first]
    end
    local found = realm_of_keys(saved.character, character)
    if found == nil and first and first ~= character then
        found = realm_of_keys(saved.character, first)
    end
    if found == nil then
        found = only_realm(saved)
    end
    return found or ''
end

function M.remember_realm()
    local realm, me = realm_name(), player_name()
    if realm and me and TradePrinceDB and type(TradePrinceDB.account) == 'table' and type(TradePrinceDB.account.realms) == 'table' then
        TradePrinceDB.account.realms[me] = realm
    end
end

-- Trade Prince 0.11.1: the character's whole name, by which it is kept everywhere (its settings, your characters, who
-- bought, posted and holds a lot). Forever's names are a first name and a surname (Code: Forever loads
-- Blizzard_FrameXMLUtil/Camelot/NameUtil.lua, LOADED_FOR_FOREVER.txt, where UnitName gives the two apart and the whole
-- name is both with a space between, CHARACTERNAME_SURNAME_SEPARATOR; Seen 2026-12-05: the post log's who, written from
-- UnitName('player') alone, was "Bæver"). The owner, 2026-12-05: "In Wow Forever character names are first and last
-- name, i.e. my two primary characters right now are called "Bæver Curve" and "Bæver Guld", "Bæver" on it's own it not
-- enough to identify the characters". Until 0.11.1 a character was kept by its first name: two of one first name shared
-- their settings (carry_first_name). Nil while the game gives no name.
SURNAME_SEPARATOR = ' '
function M.player_name()
    local name, surname = UnitName('player')
    if type(name) ~= 'string' or name == '' then
        return nil
    end
    if type(surname) == 'string' and surname ~= '' then
        return name .. SURNAME_SEPARATOR .. surname
    end
    return name
end
-- the first name alone, as Trade Prince kept a character before 0.11.1 (and as an auction's seller may be given: Unknown)
function M.player_first_name()
    local name = UnitName('player')
    return type(name) == 'string' and name ~= '' and name or nil
end

-- a table and every table in it, copied
local function copy_deep(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = type(v) == 'table' and copy_deep(v) or v
    end
    return out
end

-- What was kept under the first name alone (before 0.11.1) is where the whole name starts: the realm remembered, and the
-- character's settings copied (two characters of one first name each start from them, so the store stays for the next).
-- Not what was one character's alone, which the two shared under one name (OWN_ONLY): what its profession windows said,
-- the route it followed and the Professions tab's picks, its specialization, its gold over time, its bids, the house it
-- last stood at, its gear scorer (by class) and the mail's To it picked. Those go to the one whose professions they are
-- (claim_first_name, below; the 0.11.1 review: the alt took the main's Blackwater as its own house away from one). Once:
-- the whole name's store wins after.
OWN_ONLY = {professions = true, professions_kept = true, professions_spec = true, professions_line = true, professions_to = true,
    professions_pick = true, worth_log = true, bid_auction_ids = true, last_house = true, upgrade_scale = true, upgrade_source = true,
    mail_to = true}
function M.carry_first_name(saved, realm, whole, first)
    if not (whole and first) or whole == first then
        return
    end
    local realms = type(saved.account.realms) == 'table' and saved.account.realms
    if realms and realms[whole] == nil and realms[first] ~= nil then
        realms[whole] = realms[first]
    end
    if realm then
        local old, new = format('%s|%s', realm, first), format('%s|%s', realm, whole)
        if type(saved.character[old]) == 'table' and saved.character[new] == nil then
            local copy = copy_deep(saved.character[old])
            for key in pairs(OWN_ONLY) do
                copy[key] = nil
            end
            saved.character[new] = copy
        end
    end
end

-- (0.11.1) what was one character's alone (OWN_ONLY) goes to the one of that first name whose professions are the ones its
-- profession windows saw: each it has, at that skill or more (the owner, 2026-12-05: "The old "Bæver" corresponds 1:1
-- with Bæver Curve"). The other starts without them. Once, as the game gives the skills (PLAYER_LOGIN, else as they come:
-- SKILL_LINES_CHANGED); a store whose windows saw no profession goes to none. skill_of(line) answers the game's skill.
function M.claim_first_name(saved, realm, whole, first, skill_of)
    if not (whole and first and realm) or whole == first then
        return
    end
    local old, new = saved.character[format('%s|%s', realm, first)], saved.character[format('%s|%s', realm, whole)]
    if type(old) ~= 'table' or type(new) ~= 'table' or old.claimed_by or type(old.professions) ~= 'table' or next(old.professions) == nil then
        return
    end
    for line, seen in pairs(old.professions) do
        local level = skill_of(line)
        if not level or type(seen) == 'table' and type(seen.level) == 'number' and level < seen.level then
            return
        end
    end
    for key in pairs(OWN_ONLY) do
        local kept = old[key]
        if type(kept) == 'table' then
            local mine = new[key]
            if key == 'worth_log' and type(mine) == 'table' then
                -- (the older points first, then any this login wrote: core/worth.lua)
                local joined = copy_deep(kept)
                for _, line in ipairs(mine) do
                    tinsert(joined, line)
                end
                new[key] = joined
            elseif type(mine) == 'table' and next(mine) ~= nil then
                for k, v in pairs(kept) do
                    if mine[k] == nil then
                        mine[k] = type(v) == 'table' and copy_deep(v) or v
                    end
                end
            else
                new[key] = copy_deep(kept)
            end
        elseif kept ~= nil and new[key] == nil then
            new[key] = kept
        end
    end
    old.claimed_by = whole
    return true
end
-- (0.11.1) which of your characters claimed what was kept under the playing character's first name alone, nil until one
-- did (core/held.lua: 0.11.0's lines by the first name count as that one's alone)
function M.first_name_owner()
    local first = player_first_name()
    local old = TradePrinceDB and realm_key and first and TradePrinceDB.character[format('%s|%s', realm_key, first)]
    return type(old) == 'table' and old.claimed_by or nil
end
-- a profession's skill as the game gives it now (nil while it does not say), for claim_first_name
local function game_skill(line)
    local get = C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoBySkillLineID
    local p = get and get(line)
    if type(p) == 'table' and type(p.skillLevel) == 'number' and p.skillLevel > 0 then
        return p.skillLevel
    end
    local listed = C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID and C_SkillInfo.GetSkillLineInfoByID(line)
    if type(listed) == 'table' and type(listed.rank) == 'number' and listed.rank > 0 then
        return listed.rank
    end
end
local claim_tried
local function try_claim()
    if claim_tried then
        return
    end
    local whole, first = player_name(), player_first_name()
    local old = TradePrinceDB and realm_key and first and TradePrinceDB.character[format('%s|%s', realm_key, first)]
    if whole == first or type(old) ~= 'table' or old.claimed_by then
        claim_tried = true
        return
    end
    if claim_first_name(TradePrinceDB, realm_key, whole, first, game_skill) then
        claim_tried = true
    end
end

-- Trade Prince 0.11 (decision 41): your characters, for the mail helper's To (core/mail_send.lua, characters): each one's
-- faction, by the realm its saved data is kept under and its name ("realm|name", as character data is keyed). Kept as each
-- logs in; nothing else of a character is kept across the account (the owner, 2026-12-05: "I imagine we need a dropdown
-- that lists all alts, then you select your bank alt").
function M.remember_character(saved, realm, name, faction)
    if type(name) ~= 'string' or name == '' or type(faction) ~= 'string' or faction == '' then
        return
    end
    saved.account.characters = type(saved.account.characters) == 'table' and saved.account.characters or {}
    saved.account.characters[format('%s|%s', realm or '', name)] = faction
end

-- (0.11.1) the entry 0.11.0 kept a character under, its first name alone, goes once its whole name is known (both
-- characters "Bæver Curve" and "Bæver Guld" were "Bæver"; the mail helper offered it as a third)
function M.forget_first_name(saved, realm, whole, first)
    if whole and first and whole ~= first and type(saved.account.characters) == 'table' then
        saved.account.characters[format('%s|%s', realm or '', first)] = nil
    end
end

-- Whether a table is a list of log lines ("time;..." each), as the purchase, post and deal logs are
local function is_log(t)
    return type(t) == 'table' and type(t[1]) == 'string' and strfind(t[1], '^%d+;') ~= nil
end

-- One saved store folded into another: what the first has and the second lacks is taken over; a
-- price history line of both is merged (core/history.lua); logs are joined in the order of their
-- times; of any other table of both, the entries of the first replace those of the second (it is
-- the newer); lists of other things are joined.
local function merge_store(from, into)
    for key, value in pairs(from) do
        local kept = into[key]
        if kept == nil then
            into[key] = value
        elseif key == 'history' and type(value) == 'table' and type(kept) == 'table' then
            local merge_lines = require('tp.core.history').merge_lines
            for item_key, line in pairs(value) do
                kept[item_key] = merge_lines(line, kept[item_key])
            end
        elseif key == 'price_keys_since' or key == 'history_trimmed' then
            into[key] = min(kept, value) -- the earlier day: the older history counts from it, and a trim runs again
        elseif is_log(value) or is_log(kept) then
            for _, line in ipairs(value) do
                tinsert(kept, line)
            end
            sort(kept, function(a, b) return (tonumber(strmatch(a, '^%d+')) or 0) < (tonumber(strmatch(b, '^%d+')) or 0) end)
        elseif type(value) == 'table' and type(kept) == 'table' then
            if key == 'recent_searches' then
                -- the newest first, as the Search tab keeps them
                for i = #value, 1, -1 do
                    tinsert(kept, 1, value[i])
                end
            elseif #value > 0 or #kept > 0 then
                for _, entry in ipairs(value) do
                    tinsert(kept, entry)
                end
            else
                for k, v in pairs(value) do
                    kept[k] = v
                end
            end
        elseif type(value) ~= 'table' and type(kept) ~= 'table' then
            into[key] = value
        end
    end
end

-- The stores started under an empty realm name folded into the realm's own, once the realm is known.
-- Returns how many stores were folded.
function M.merge_stray(saved, realm, character, faction)
    if realm == '' then
        return 0
    end
    local folded = 0
    for _, pair in ipairs{{'character', '|' .. character, realm .. '|' .. character}, {'realm', '', realm}, {'faction', '|' .. faction, realm .. '|' .. faction}} do
        local stores, stray_key, key = saved[pair[1]], pair[2], pair[3]
        local stray = stores[stray_key]
        if type(stray) == 'table' then
            if type(stores[key]) == 'table' then
                -- a history of another format is not merged (the login code below starts it over)
                if pair[1] == 'faction' and stray.history_version ~= stores[key].history_version then
                    stray.history = nil
                end
                merge_store(stray, stores[key])
            else
                stores[key] = stray
            end
            stores[stray_key] = nil
            folded = folded + 1
        end
    end
    return folded
end

-- Trade Prince (2026-11-27): the Deals tab's Max % of usual went into Min margin (core/deal_rule.lua, judge).
-- The margin a price at that share of usual makes after the cut, whole percent down, so the rule finds no
-- fewer than it did; the stricter of it and the Min margin set, so the list shows no more. 90% of usual is a
-- 5% margin, the default 60% 58%. Before the defaults are filled in: a margin never set is no margin of 50.
function M.carry_percent(account)
    local pct = account.sniper_percent
    if type(pct) == 'number' and pct > 0 then
        local same = floor((1 - AUCTION_CUT) * 10000 / pct - 100 + 1e-9)
        account.sniper_margin = max(type(account.sniper_margin) == 'number' and account.sniper_margin or 0, same)
    end
    account.sniper_percent = nil
end

-- Trade Prince (2026-12-01): Auto Full scan became Full scan on open, on by default. auto_full_scan was off by default
-- and was saved so, so it says nothing of a choice: dropped, and every player starts with it on (the changelog says how
-- to turn it off). Since 2026-12-02 the default is scan_on_open below, and scan_on_open nil means it: the true saved by
-- the default of 2026-12-01 says nothing of a choice either, so it is dropped once (scan_on_open_auto marks that it
-- was); an off stays off.
function M.carry_scan_on_open(account)
    account.auto_full_scan = nil
    if not account.scan_on_open_auto then
        account.scan_on_open_auto = true
        if account.scan_on_open == true then
            account.scan_on_open = nil
        end
    end
end

-- Whether a Full scan runs as the auction house opens: the player's choice (Settings, Full scan on open; /prince auto
-- scan), else on only while the player's own scans are the only prices (2026-12-02, the owner: "we should only default
-- to auto scans if TSM data and pluto data is NOT present / connected and otherwise it's off by default, this should
-- improve the user experience of not having to wait for anything"). With our data in use a Full scan adds nearly nothing
-- (its prices, today's market and what sells come first); with TSM's, every item is priced from the first visit and
-- what sells from TSM's region share (which ranked taken deals better than our data's own, 0.78 against 0.70, measured
-- 2026-12-02), where two Full scans would only sharpen it for this house. Meanwhile the Deals rounds wait for the scan.
function M.scan_on_open()
    local choice = account_data and account_data.scan_on_open
    if choice ~= nil then
        return choice
    end
    local price = require 'tp.core.price'
    return not (price.data_active() or price.tsm_active())
end

-- Every store of a kind in the saved data ('faction', 'character'), by its key; nil before it is loaded. What is pooled
-- across the account's characters reads them through here (core/results.lua, current; core/worth.lua,
-- characters_gold), so the saved variable is read in this file only.
function M.saved_stores(kind)
    local saved = _G.TradePrinceDB
    local stores = type(saved) == 'table' and saved[kind]
    return type(stores) == 'table' and stores or nil
end

function event.LOADED()
    -- (no saved file yet: the first login after install, when the welcome opens: welcome.lua)
    M.fresh_install = type(TradePrinceDB) ~= 'table' or next(TradePrinceDB) == nil
    _G.TradePrinceDB = TradePrinceDB or {}
    assign(TradePrinceDB, {
        account = {},
        realm = {},
        faction = {},
        character = {},
    })
    carry_percent(TradePrinceDB.account)
    carry_scan_on_open(TradePrinceDB.account)
    M.account_data = assign(TradePrinceDB.account, {
        scale = 1,
        ignore_owner = true,
        action_shortcuts = false,
        post_bid = nil,
        post_duration = sell_tab.DURATION_8,
        -- a second click on Confirm before anything is bought
        buy_confirm = false,
        -- (0.10.0, core/guard.lua) a buy above it asks first, in a popup; gold a buy never spends; the dry run: nothing
        -- by default, so they never stand in a new player's way (buy_confirm_above, buy_keep_gold: copper, nil for none)
        buy_confirm_above = nil,
        buy_keep_gold = nil,
        dry_run = nil,
        -- (0.10.0, core/owned.lua) a sound and a line in chat when an auction of yours sells
        sale_alert = true,
        -- Search buy bar starting quantity ('1' or 'stack')
        buy_default = '1',
        -- Phase 1 switches
        right_click_post = true,
        -- (scan_on_open: a Full scan as the auction house opens, the player's choice; nil, the default: scan_on_open())
        full_search = false,
        -- the minimap button (2026-11-30): shown, and where round the minimap's edge, in degrees (0 the right, 90 the top)
        minimap_button = true,
        minimap_angle = 225,
        -- the Deals tab's rule (core/deal_rule.lua, settings): a profit after the cut of half the price, about
        -- 63% of usual (60% of usual until 2026-11-27), and at least 5s
        sniper_margin = 50,
        sniper_profit = 500,
        sniper_sound = true,
        -- (what the Sniper watches, and of which qualities: sniper_watch and sniper_qualities, made by
        -- tabs/deals/core.lua, watch_state; sniper_scope and sniper_quality before 2026-11-24)
        sniper_ignored = {},
        -- Trade Prince: leave gear with a random ending ("of the Eagle") out of the Sniper
        sniper_hide_endings = false,
        -- Trade Prince: a deal against the usual price needs the item not seen unsold (core/price.lua)
        sniper_sells_only = true,
        replicate_time = 0,
        window = {},
        background_opacity = .85, -- (DaylightUI's glass, 2026-11-30; solid until then)
        items = {},
        item_ids = {},
        unused_item_ids = {},
        auctionable_items = {},
        merchant_buy = {},
    })
    -- Trade Prince: the realm's name, also when the game does not give it yet (resolve_realm), and what
    -- was saved under an empty name folded back in
    -- (0.11.1: by the whole name, "Bæver Guld"; what was kept by the first name alone carried over: carry_first_name)
    local me, first = player_name() or '', player_first_name() or ''
    carry_first_name(TradePrinceDB, nil, me, first)
    local realm = resolve_realm(TradePrinceDB, me, first)
    M.realm_key = realm -- (the key the realm's and the faction's data are kept under: core/mail_send.lua, characters)
    M.stores_folded = merge_stray(TradePrinceDB, realm, me, UnitFactionGroup'player')
    if first ~= me then
        M.stores_folded = stores_folded + merge_stray(TradePrinceDB, realm, first, UnitFactionGroup'player')
    end
    carry_first_name(TradePrinceDB, realm, me, first)
    remember_character(TradePrinceDB, realm, me, UnitFactionGroup'player')
    forget_first_name(TradePrinceDB, realm, me, first)
    -- (the name the saved data was opened under; should the game give the surname only later, Unknown, it is set right at
    -- PLAYER_LOGIN below for your characters and who does what, and the character's own store from the next login)
    M.loaded_as = me
    do
        local key = format('%s|%s', realm, me)
        TradePrinceDB.character[key] = TradePrinceDB.character[key] or {}
        M.character_data = character_settings(TradePrinceDB.character[key])
    end
    do
        local key = realm
        TradePrinceDB.realm[key] = TradePrinceDB.realm[key] or {}
        M.realm_data = assign(TradePrinceDB.realm[key], {
            characters = {},
            recent_searches = {},
            favorite_searches = {},
        })
    end
    do
        local key = format('%s|%s', realm, UnitFactionGroup 'player')
        TradePrinceDB.faction[key] = TradePrinceDB.faction[key] or {}
        M.faction_data = assign(TradePrinceDB.faction[key], {
            history = {},
            post = {},
        })
        -- Forever: the first test version recorded item prices divided by the number of auctions
        -- in a search row, which made recorded values far too low. Start the price history over.
        -- version 3 adds market prices and day numbers. A version 2 line (0.4) is
        -- converted when it is first read (core/history.lua), keeping every daily low.
        if faction_data.history_version == 2 then
            faction_data.history_version = 3
        elseif faction_data.history_version ~= 3 then
            faction_data.history = {}
            faction_data.history_version = 3
        end
    end
    -- one look (the owner's design, CLAUDE.md): the Theme choice that earlier versions saved
    -- ('new' or 'classic', and the move to Classic once) is dropped from an old saved file
    account_data.theme, account_data.look_classic = nil, nil
    -- crafting and farming went in 0.6.2 (the owner, 2026-11-25): what only they kept goes from the saved file
    for _, key in ipairs{'crafting_cost', 'sidebar_craft', 'loot_log', 'loot_names', 'farm_window', 'farm_view', 'farm_tooltip'} do
        account_data[key] = nil
    end
    for _, key in ipairs{'recipes', 'craft_learnable', 'craft_skills', 'craft_listed', 'craft_targets', 'craft_profession', 'craft_show', 'craft_view'} do
        character_data[key] = nil
    end
    account_tooltip(account_data, character_data).pm_makes = nil
    -- /prince test went on 2026-11-30 (the owner: "we use AddonSim to test the outside the game now"): its runs and
    -- its window's place go from the saved file
    account_data.uat_runs, account_data.uat_window = nil, nil
    -- Undercut mode went in 0.11.3 (the one price to post at, core/post_price.lua): its switch goes from the saved file
    account_data.post_undercut = nil
end

tab_info = {}
-- A tab, by its name in code. options.anywhere: it works away from the auction house too (Results, Auctions from what
-- each character's last visit saw, and the profession guide), so the window opened anywhere offers it (open_anywhere);
-- every other tab is faded there. options.rows: 1 for a tab with nothing for the filter row (0.10, item 13), whose
-- content rises a row (frame.lua, place_content).
function M.tab(name, options)
	options = type(options) == 'table' and options or {}
	local tab = { name = name, anywhere = options.anywhere == true, rows = options.rows == 1 and 1 or 2 }
	local tab_event = {
		OPEN = function(f) tab.OPEN = f end,
		CLOSE = function(f) tab.CLOSE = f end,
		USE_ITEM = function(f) tab.USE_ITEM = f end,
		CLICK_LINK = function(f) tab.CLICK_LINK = f end,
	}
	tinsert(tab_info, tab)
	return setmetatable({}, {__metatable=false, __newindex=function(_, k, v) tab_event[k](v) end})
end

function M.tab_index_by_name(name)
	for i, tab in ipairs(tab_info) do
		if tab.name == name then
			return i
		end
	end
end

-- shared by both /prince clear ... and the Options > AddOns > Trade Prince panel
function M.clear_item_cache()
	account_data.items = {}
	account_data.item_ids = {}
	account_data.unused_item_ids = {}
	account_data.auctionable_items = {}
	print('Item cache cleared.')
end

function M.clear_post_data()
	-- emptied in place: tabs/sell keeps this same table reference
	wipe(faction_data.post)
	print('Sell tab prices cleared.')
end

do
	local index
	function M.get_tab() return tab_info[index] end
	function on_tab_click(i)
		do (index and get_tab().CLOSE or pass)() end
		index = i
		place_content(index and get_tab().rows)
		-- (the last tab used that works anywhere, for the window opened anywhere: anywhere_tab)
		if index and get_tab().anywhere and account_data then
			account_data.anywhere_tab = get_tab().name
		end
		do (index and get_tab().OPEN or pass)() end
	end
end

-- Trade Prince: the
-- window away from the auction house. /prince and the launcher in the game's addon compartment open it (open_window)
-- wherever the player is. It offers the tabs that work anywhere (M.tab's anywhere), on the last of them used, else
-- Results; the others are faded with a word, and so is everything else that needs the auction house (frame.lua,
-- update_house_controls), so nothing in it sends a request. The auction house opening while it is open turns it into
-- a visit, as any (AUCTION_HOUSE_SHOW); closing it only hides it (window_closed).
local opened_away = false
-- whether the window is open away from the auction house
function M.away()
	return opened_away
end

-- whether tab i can be chosen now: any at the auction house, away from it one that works anywhere
function M.tab_usable(i)
	local tab = tab_info[i]
	return tab ~= nil and (not opened_away or tab.anywhere)
end

-- the tab the window opens on away from the auction house: the last such tab used, else Results, else the first
function M.anywhere_tab()
	local kept = account_data and account_data.anywhere_tab
	local results, first
	for i, tab in ipairs(tab_info) do
		if tab.anywhere then
			if tab.name == kept then
				return i
			end
			results = results or tab.name == 'Results' and i or nil
			first = first or i
		end
	end
	return results or first
end

function M.open_anywhere()
	opened_away = true
	update_house_controls()
	frame:Show()
	set_tab(anywhere_tab())
end

-- the words of everything faded away from the auction house, on mouse over
M.NEEDS_HOUSE = 'Needs the auction house: open it at an auctioneer.'

-- Trade Prince (2026-11-26, the critique's issue 13: a power user steps through the deals and posts
-- without the mouse): four keys for the core loop, set in the game's Key Bindings under Trade Prince
-- (Bindings.xml; their names below, with the buy bar's keys). Each
-- belongs to one tab and does nothing unless the window is open on that tab and no text box has the
-- keyboard, as the buy bar's keys. Next deal and Previous deal select the row under or over the
-- selected one, as the table is sorted, and open it as a click on its row does (tabs/deals/frame.lua,
-- step_deal). Post and Cancel undercut press their tab's button once, and only while it can be
-- clicked: one press, one post or one cancel, as one click (CLAUDE.md: every post and cancel is one
-- real action of the player's).
-- Whether Forever takes a key press as the hardware event that posting and cancelling need is Unknown
-- (nobody has checked; a post by its key at the auction house settles it). If it does not, a
-- press does what the click does and the game refuses the post or the cancel.
-- Every key of Trade Prince is here, with its name (2026-11-26): the buy bar's four too (0.9, :
-- Buy, Confirm, Cancel, Buy or confirm), which act on whichever buy bar shows, Search's or the Deals tab's
-- (gui/buy_bar.lua, run_binding: Buy never confirms, so mashing it never buys with Confirm before buying on).
-- Bindings.xml runs each through the one entry point, TradePrince_RunKey("name"); the bindings keep their
-- names (TRADEPRINCE_*), so keys the player set carry over. (The buy bar's keys ran through a second one,
-- TradePrince_RunBinding, until then.)
local function buy_bar_key(action)
    return {run = function() return require('tp.gui.buy_bar').run_binding(action) end}
end
KEY_ACTIONS = {
    buy = buy_bar_key('buy'),
    confirm = buy_bar_key('confirm'),
    cancel = buy_bar_key('cancel'),
    buy_or_confirm = buy_bar_key('buy_or_confirm'),
    next_deal = {tab = 'Sniper', run = function() return require('tp.tabs.deals').step_deal(1) end},
    previous_deal = {tab = 'Sniper', run = function() return require('tp.tabs.deals').step_deal(-1) end},
    post = {tab = 'Post', button = function() return require('tp.tabs.sell').post_button end},
    cancel_undercut = {tab = 'Auctions', button = function() return require('tp.tabs.auctions').cancel_undercut_button end},
    cancel_shown = {tab = 'Auctions', button = function() return require('tp.tabs.auctions').cancel_shown_button end},
}
-- the heading under Options > Keybindings and each key's name there
_G.BINDING_HEADER_TRADEPRINCE = 'Trade Prince'
_G.BINDING_NAME_TRADEPRINCE_BUY = 'Buy'
_G.BINDING_NAME_TRADEPRINCE_CONFIRM = 'Confirm purchase'
_G.BINDING_NAME_TRADEPRINCE_CANCEL = 'Cancel / decline purchase'
_G.BINDING_NAME_TRADEPRINCE_BUY_OR_CONFIRM = 'Buy or confirm'
_G.BINDING_NAME_TRADEPRINCE_NEXT_DEAL = 'Next deal (Deals tab)'
_G.BINDING_NAME_TRADEPRINCE_PREVIOUS_DEAL = 'Previous deal (Deals tab)'
_G.BINDING_NAME_TRADEPRINCE_POST = 'Post (Sell tab)'
_G.BINDING_NAME_TRADEPRINCE_CANCEL_UNDERCUT = 'Cancel undercut (Auctions tab)'
_G.BINDING_NAME_TRADEPRINCE_CANCEL_SHOWN = 'Cancel shown (Auctions tab)'

-- The key the player bound to one of these (a name of KEY_ACTIONS: 'next_deal'), as the game's Key Bindings
-- window writes it ("]", "Shift-B", "Mouse Button 4"), or nil when none is (the first of its two). Read
-- where the keys are named (2026-11-26, the second critique's issue 6: they were named nowhere in the
-- window): the Deals tab's idle buy bar, and the Post and Cancel undercut buttons' tips. (GetBindingKey:
-- Code, Forever's Blizzard_QuickKeybind.lua calls it; GetBindingText, the key in words: Code, Forever's
-- MainMenuBarBagButtons.lua calls it on a key GetBindingKey gave.)
function M.bound_key(name)
    local key = GetBindingKey and GetBindingKey('TRADEPRINCE_' .. strupper(name))
    if not key or key == '' then
        return nil
    end
    return GetBindingText and GetBindingText(key) or key
end

-- a key of KEY_ACTIONS pressed: true when it did something. Nothing with the window closed, off the key's
-- tab (a key with one), or while a text box has the keyboard (the key is the box's then).
function M.run_key(name)
    local key = KEY_ACTIONS[name]
    if not key or not (frame and frame:IsShown()) then
        return false
    end
    if key.tab then
        local tab = get_tab()
        if not tab or tab.name ~= key.tab then
            return false
        end
    end
    if GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus() then
        return false
    end
    if key.run then
        return key.run() and true or false
    end
    local button = key.button()
    if button and button:IsVisible() and button:IsEnabled() then
        button:Click('LeftButton')
        return true
    end
    return false
end
_G.TradePrince_RunKey = function(name)
    return run_key(name)
end

M.orig = setmetatable({[_G]={}}, {__index=function(self, key) return self[_G][key] end})
function M.hook(...)
	local name, object, handler
	if select('#', ...) == 3 then
		name, object, handler = ...
	else
		object, name, handler = _G, ...
	end
	handler = handler or getfenv(3)[name]
	orig[object] = orig[object] or {}
	orig[object][name], object[name] = object[name], handler
	return hook
end

do
	local locked

	function M.bid_in_progress()
        return locked
    end

	-- Forever: bids and buyouts go through C_AuctionHouse.PlaceBid with the auction's ID.
	-- Must be called from a click handler (hardware event).
	-- Trade Prince (0.10.0, 0.7 items 14 and 15): never past the gold kept back, and with the dry run on it stops here,
	-- before the request, and says what it would have sent (core/guard.lua); neither callback runs then, so a tab keeps
	-- the auction as it was. what: the words for that ("buy out Sword for 2g"); the auction and amount without them.
	-- Returns 'dry run' when it stopped for it.
	function M.place_bid(auction_id, amount, on_success, on_failure, what)
		if locked or not auction_id then
            return
        end
		if GetMoney() < amount then
			UIErrorsFrame:AddExternalErrorMessage(ERR_NOT_ENOUGH_MONEY)
			return
		end
		if amount > guard.spendable() then
			UIErrorsFrame:AddExternalErrorMessage('Trade Prince keeps ' .. money.to_string(guard.kept_back(), true) .. ' back: Settings, Gold kept back.')
			return
		end
		if guard.dry_run(what or ('bid ' .. money.to_string(amount, true) .. ' on auction ' .. auction_id)) then
			return 'dry run'
		end
		locked = true
		local result
		local purchased = false
		local listeners = {
			event_listener('AUCTION_HOUSE_PURCHASE_COMPLETED', function(id)
				if id == auction_id then
					result = true
					purchased = true
				end
			end),
			event_listener('BID_ADDED', function()
				result = true
			end),
			-- Trade Prince (2026-11-30): a chat message may be a secret value, which addon code may not compare
			-- (Code: Forever has issecretvalue; Outside: Goldwright's notes, docs/rivals/goldwright.md; whether
			-- this event's ever is, Unknown). One is passed over: the bid's own events still answer.
			event_listener('CHAT_MSG_SYSTEM', function(message)
				if not (issecretvalue and issecretvalue(message)) and message == ERR_AUCTION_BID_PLACED then result = true end
			end),
			event_listener('AUCTION_HOUSE_SHOW_ERROR', function(error)
				result = result or error
			end),
			event_listener('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', function()
				result = result or 'throttled'
			end),
			event_listener('AUCTION_HOUSE_CLOSED', function()
				result = result or 'closed'
			end),
		}
		-- register listeners and lock before calling PlaceBid so synchronous errors or
		-- completions are captured instead of hanging 5s for a timeout.
		C_AuctionHouse.PlaceBid(auction_id, amount)
		local function finish()
			for _, listener_id in ipairs(listeners) do
				kill_listener(listener_id)
			end
			locked = false
			-- no answer in 5 seconds: on a slow server the purchase may still go through later, so
			-- the player is told so instead of nothing (found with the slow test auction house)
			if result == nil then
				result = 'timeout'
				print('No answer from the auction house yet. The purchase may still go through: check your mail before buying again.')
			end
			if result == true then
				-- only real bids belong in bid_auction_ids; gear buyouts end immediately and
				-- used to push active bids out of the 200-entry list.
				if not purchased then
					tinsert(character_data.bid_auction_ids, auction_id)
					while #character_data.bid_auction_ids > 200 do
						tremove(character_data.bid_auction_ids, 1)
					end
				end
				do (on_success or pass)() end
			else
				do (on_failure or pass)(result) end
			end
		end
		if result ~= nil then
			finish()
			return
		end
		coro_thread(function()
			local t0 = GetTime()
			while result == nil and GetTime() - t0 < 5 do
				coro_wait()
			end
			finish()
		end)
	end
end

-- Forever: Blizzard's AuctionHouseFrame must stay "shown" while the auction house is open,
-- because hiding it closes the auction house. Instead it is kept invisible, out of the way of Trade Prince's window.
-- Trade Prince (2026-12-02): at its full size, off the screen's left edge (park), where nothing can click it and no
-- word or button of it shows. It was shrunk to 1% until then, which every skin that measures Blizzard's windows read
-- wrong: a tester with EllesmereUI saw it at full size with its search box, Name column and Filter under grey blocks
-- far bigger than they are (the owner's screenshot; Unknown which addon drew them and which showed the window, which
-- the tester's addons one at a time would settle). Shrunk, the game also laid it out 100 times too far and measured its
-- tabs too wide, which needed mending; at its own size none of that happens. Its place as the game set it is kept
-- (home) and given back when the player shows it (Blizzard UI). It is not a protected frame (Code: Forever's
-- Blizzard_AuctionHouseFrame.xml).
do
    local blizzard_visible = false
    -- how far past the screen's left edge it is parked, and where the game had put it (its points, as GetPoint gives them)
    local PARK = 4000
    local home
    local function parked()
        local point, relative_to, relative_point, x = AuctionHouseFrame:GetPoint(1)
        return point == 'TOPRIGHT' and relative_to == UIParent and relative_point == 'TOPLEFT' and x == -PARK
    end
    -- off screen, its own place kept to give back
    function M.park_blizzard_frame()
        if not AuctionHouseFrame or blizzard_visible or parked() then
            return
        end
        local points = {}
        for i = 1, max(1, AuctionHouseFrame:GetNumPoints() or 1) do
            local point = {AuctionHouseFrame:GetPoint(i)}
            if point[1] then tinsert(points, point) end
        end
        home = #points > 0 and points or home
        AuctionHouseFrame:SetClampedToScreen(false)
        AuctionHouseFrame:ClearAllPoints()
        AuctionHouseFrame:SetPoint('TOPRIGHT', UIParent, 'TOPLEFT', -PARK, 0)
    end
    -- back where the game had put it
    local function unpark()
        if not parked() then
            return
        end
        AuctionHouseFrame:ClearAllPoints()
        for _, point in ipairs(home or empty) do
            AuctionHouseFrame:SetPoint(unpack(point))
        end
        if not home then
            AuctionHouseFrame:SetPoint('CENTER', UIParent, 'CENTER', 0, 0)
        end
    end

    function M.blizzard_frame_shown()
        return blizzard_visible
    end

    -- Blizzard's auction house window takes the left and
    -- center places of the game's window layout ("doublewide"), so a side window such as
    -- Professions goes to the right of it. Parked off screen (and shrunk to 1% until 2026-12-02), that window still
    -- holds those places, so the side window stood to the right of nothing whenever Trade Prince was open
    -- (Blizzard_UIParentPanelManager, UpdateUIPanelPositions: the right place starts after the
    -- doublewide window's width and offset, plus the gap). While Blizzard's window is hidden, the side
    -- window goes back to where it stands without the auction house: the left place, at the game's
    -- own offsets. Trade Prince only moves that window after the game placed it (a hook that runs after the
    -- game's code), never changes the game's layout tables, and skips protected windows in combat.
    -- only a window standing exactly where the game's right place puts
    -- it is moved. A window the player placed themselves (with an addon that keeps windows where they
    -- were dragged) was pulled to the left, behind Trade Prince; it is now left where it is.
    local function number(v) return type(v) == 'number' and v or 0 end

    function M.settle_side_panel()
        if blizzard_visible or not AuctionHouseFrame or not GetUIPanel or GetUIPanel('doublewide') ~= AuctionHouseFrame then
            return
        end
        local side = GetUIPanel('right')
        if not side or (side.IsProtected and side:IsProtected() and InCombatLockdown()) then
            return
        end
        local point, relative_to, relative_point, x, y = side:GetPoint(1)
        if point ~= 'TOPLEFT' or type(x) ~= 'number' or not GetUIPanelLayoutAttribute or not GetUIPanelWidth then
            return
        end
        local scale = side:GetScale()
        local left = number(GetUIPanelLayoutAttribute('LEFT_OFFSET')) + number(side:GetAttribute('UIPanelLayout-xoffset'))
        -- where the game puts the right place: after the auction house window's width as the game measures it, scaled
        -- or not
        local gap = number(AuctionHouseFrame:GetAttribute('UIPanelLayout-xoffset')) + number(GetUIPanelLayoutAttribute('PANEl_SPACING_X'))
        local widths = {number(GetUIPanelWidth(AuctionHouseFrame)), GetUIPanelWidthUnscaled and number(GetUIPanelWidthUnscaled(AuctionHouseFrame)) or nil}
        for _, width in ipairs(widths) do
            if abs(x * scale - (left + width + gap)) < 1.5 then
                side:SetPoint('TOPLEFT', relative_to, relative_point, left / scale, y)
                return
            end
        end
    end

    -- (the game lays its windows out again as others open and close, Blizzard's among them: parked again after it, its
    -- new home kept)
    local layout_hooked
    function M.hook_panel_layout()
        if layout_hooked or not UpdateUIPanelPositions then return end
        layout_hooked = true
        hooksecurefunc('UpdateUIPanelPositions', function()
            if AuctionHouseFrame and AuctionHouseFrame:IsShown() then park_blizzard_frame() end
            settle_side_panel()
        end)
    end

    function M.set_blizzard_frame_shown(shown)
        if not AuctionHouseFrame then return end
        blizzard_visible = shown
        if shown then
            unpark()
            -- never off screen, whatever moved it
            AuctionHouseFrame:SetClampedToScreen(true)
            AuctionHouseFrame:SetAlpha(1)
            AuctionHouseFrame:EnableMouse(true)
            -- both windows sit in the same layer, and whichever was shown or clicked last is on top
            AuctionHouseFrame:Raise()
        else
            park_blizzard_frame()
            AuctionHouseFrame:SetAlpha(0)
            AuctionHouseFrame:EnableMouse(false)
            -- the game may have placed a side window beside this window at its full size
            settle_side_panel()
        end
        do (update_blizzard_button or pass)() end
    end

    -- hooked once, whoever loaded Blizzard's auction house first (another addon may load it
    -- before Trade Prince, and then its load event has already passed)
    local hooked
    function M.hook_blizzard_frame()
        if hooked or not AuctionHouseFrame then return end
        hooked = true
        AuctionHouseFrame:HookScript('OnShow', function(self)
            set_blizzard_frame_shown(false)
            -- Trade Prince handles posting confirmations itself; stop the hidden frame from popping its own dialog
            self:UnregisterEvent('AUCTION_HOUSE_POST_WARNING')
            self:UnregisterEvent('AUCTION_HOUSE_POST_ERROR')
        end)
        AuctionHouseFrame:HookScript('OnHide', function()
            blizzard_visible = false
            do (update_blizzard_button or pass)() end
        end)
    end

    function event.AUCTION_HOUSE_LOADED()
        hook_blizzard_frame()
        hook_panel_layout()
    end
end

-- how many visits open on the Deals tab while its first steps are not done (AUCTION_HOUSE_SHOW)
FIRST_STEPS_VISITS = 3
function AUCTION_HOUSE_SHOW()
    compat_load_auction_house_ui()
    hook_blizzard_frame()
    hook_panel_layout()
    if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
        set_blizzard_frame_shown(false)
    end
    -- Trade Prince (2026-11-30): open away from the auction house, the window becomes a visit's (open_anywhere)
    opened_away = false
    update_house_controls()
    frame:Show()
    -- Trade Prince: on the Sell tab when a Deals purchase waits in the bags to be posted
    -- (tabs/sell/core.lua, open_waiting_purchase)
    -- (the Deals tab first while its first steps are not done, 0.10, item 18: "Deals first"; its steps stand where the
    -- list will be: tabs/deals/frame.lua, first_steps. For FIRST_STEPS_VISITS visits at most: a player who never runs
    -- the Deals tab landed on it at every visit, the regression review of 2026-12-03)
    if not sell_tab.open_waiting_purchase() then
        local visits = account_data.first_steps_visits or 0
        local deals_first = not account_data.first_steps_done and visits < FIRST_STEPS_VISITS
        if deals_first then
            account_data.first_steps_visits = visits + 1
        end
        set_tab(deals_first and tab_index_by_name('Sniper') or 1)
    end
    query_owned_auctions()
    query_bids()
    -- a Full scan as the auction house opens (Settings, Full scan on open; scan_on_open, above).
    -- Quietly skipped if the 15-minute cooldown or another scan is already active.
    if scan_on_open() and start_full_scan then
        start_full_scan(true)
    end
end

-- The first visit's welcome was a popup of 110 words here from 2026-11-30, shown at the first visit to the house; since
-- 0.10 (item 18, decision 35) a window at the first login after install (welcome.lua), and at the house the Deals tab's
-- first steps (tabs/deals/frame.lua, first_steps).

-- (asked only while the auction house is open: Results asks as it opens, and it opens anywhere since 2026-11-30)
function M.query_owned_auctions()
    if not house_is_open then
        return
    end
    C_AuctionHouse.QueryOwnedAuctions({{sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false}})
end

function M.query_bids()
    if not house_is_open then
        return
    end
    local ids = {}
    for _, id in ipairs(character_data.bid_auction_ids) do
        tinsert(ids, id)
    end
    for _, id in ipairs(_G.g_activeBidAuctionIDs or empty) do
        tinsert(ids, id)
    end
    C_AuctionHouse.QueryBids({{sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false}}, ids)
end

do
	local handlers = {}
	function tp_events.CLOSE(f)
		tinsert(handlers, f)
	end
	function AUCTION_HOUSE_CLOSED()
		for _, handler in pairs(handlers) do
			handler()
		end
		set_tab()
		frame:Hide()
	end
	-- Trade Prince: what the end of a visit stops, without ending it (window_closed)
	function M.stop_visit()
		for _, handler in pairs(handlers) do
			handler()
		end
		set_tab()
	end
end

-- Trade Prince: the window closed. It ended the visit (upstream); now only when no other window,
-- Blizzard's, is using the auction house. Otherwise what the end of a visit stops is
-- stopped, and the visit goes on in the other window (core/session.lua). (The window is also hidden
-- once while the files load, before core/session.lua is there: then as upstream.)
-- Trade Prince (2026-11-30): open away from the auction house (open_anywhere), it only hides: its tab closes, and
-- nothing of a visit's runs, none was going. And the auction house is asked to close only while it is open: hidden
-- as the house closed (AUCTION_HOUSE_CLOSED) or as the files load, it asked a closed house before.
function M.window_closed()
    if opened_away then
        opened_away = false
        set_tab()
        update_house_controls()
        return
    end
    local session = require 'tp.core.session'
    if session.other_window_open and session.other_window_open() then
        stop_visit()
    elseif house_is_open then
        C_AuctionHouse.CloseAuctionHouse()
    end
end

-- Trade Prince: open the window, with it closed: at the auction house as when the visit began (/prince, /penge),
-- away from it on the tabs that work anywhere (2026-11-30, open_anywhere)
function M.open_window()
    if house_is_open then
        AUCTION_HOUSE_SHOW()
    else
        open_anywhere()
    end
end

-- The launcher (2026-11-30): Trade Prince in the game's addon compartment, the minimap's addons button. The game lists
-- an addon whose TOC names a function in AddonCompartmentFunc, its title and the TOC's IconTexture, and calls the
-- function by name with the addon's name and the mouse button; AddonCompartmentFuncOnEnter and OnLeave with the
-- addon's name and the menu's button (Code: Forever loads Blizzard_Minimap's Mainline/AddonCompartment.lua,
-- RegisterAddons, and Camelot/AddonCompartment.xml; LOADED_FOR_FOREVER.txt; in AddonSim, which runs that code, it lists
-- Trade Prince with its icon (the crowned coin since 2026-11-30, brand.lua) and its click opens the window:
-- tools/sim/scenarios/uat-anywhere.lua). Whether the minimap shows the button on Forever: Unknown (seen in game would
-- settle it). A click opens the window, or closes it when it is open (at the auction house that ends the visit, as its
-- close cross does).
function M.toggle_window()
    if frame:IsShown() then
        frame:Hide()
    else
        open_window()
    end
end
LAUNCHER_TIP = {'Click: open or close the window, anywhere.', 'Away from the auction house, the tabs that need it are faded.'}
_G.TradePrince_OnAddonCompartmentClick = function()
    toggle_window()
end
_G.TradePrince_OnAddonCompartmentEnter = function(_, button)
    if button then
        local gui = require 'tp.gui'
        gui.show_hint(button, 'Trade Prince', {LAUNCHER_TIP[1], gui.note(LAUNCHER_TIP[2])}, 'ANCHOR_LEFT')
    end
end
_G.TradePrince_OnAddonCompartmentLeave = function()
    GameTooltip:Hide()
end

-- The minimap button (2026-11-30, the owner: "add a minimap icon so we don't have to type /prince when we are outside of
-- the AH"): the crowned coin on the minimap's edge, in the frame the game gives its own minimap buttons (Code: Forever's
-- WorldMapTrackingPinButtonTemplate, Blizzard_WorldMapTemplates.xml: a 32 button, the background 25 at 3, -4, the icon 20
-- at 7, -6, MiniMap-TrackingBorder 54 at its top left, UI-Minimap-ZoomButton-Highlight added under the mouse), so it sits
-- among the other addons' buttons: game art outside the window, where the minimap's own is. A click opens or closes the
-- window anywhere, as the compartment's entry; dragged, it goes round the edge and stays where it is left
-- (account_data.minimap_angle); the settings hide it (minimap_button). The compartment's entry stays: whether Forever's
-- minimap shows that button is Unknown. The edge is round, or square where a minimap addon says so (GetMinimapShape, a
-- global function minimap addons define: Outside, their convention; the game has none). Nothing runs while it rests:
-- only a drag follows the mouse, each frame, until it ends.
MINIMAP_GAP = 5 -- (outside the minimap's edge, to the button's middle)
MINIMAP_TIP = 'Drag: move it round the minimap.'

local minimap_button
function M.minimap_place()
    local button = minimap_button
    if not (button and _G.Minimap) then
        return
    end
    local angle = math.rad(tonumber(account_data.minimap_angle) or 225)
    local x, y = math.cos(angle), math.sin(angle)
    local shape = type(_G.GetMinimapShape) == 'function' and _G.GetMinimapShape() or 'ROUND'
    if shape == 'SQUARE' then
        local most = math.max(math.abs(x), math.abs(y))
        x, y = x / most, y / most
    end
    local radius = Minimap:GetWidth() / 2 + MINIMAP_GAP
    button:ClearAllPoints()
    button:SetPoint('CENTER', Minimap, 'CENTER', x * radius, y * radius)
end

-- while dragged: the angle from the minimap's middle to the mouse
local function follow_mouse()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    if mx and cx and scale and scale > 0 then
        account_data.minimap_angle = math.floor(math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360 + .5)
        minimap_place()
    end
end

function M.make_minimap_button()
    if minimap_button or not _G.Minimap then
        return minimap_button
    end
    local brand = require 'tp.brand'
    local button = CreateFrame('Button', 'TradePrinceMinimapButton', Minimap)
    button:SetSize(32, 32)
    button:SetFrameStrata('MEDIUM')
    button:SetFrameLevel(Minimap:GetFrameLevel() + 8)
    local back = button:CreateTexture(nil, 'BACKGROUND')
    back:SetTexture([[Interface\Minimap\UI-Minimap-Background]])
    back:SetSize(25, 25)
    back:SetPoint('TOPLEFT', 3, -4)
    local icon = button:CreateTexture(nil, 'ARTWORK')
    icon:SetTexture(brand.ICON)
    icon:SetSize(20, 20)
    icon:SetPoint('TOPLEFT', 7, -6)
    local border = button:CreateTexture(nil, 'OVERLAY')
    border:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])
    border:SetSize(54, 54)
    border:SetPoint('TOPLEFT')
    button:SetHighlightTexture([[Interface\Minimap\UI-Minimap-ZoomButton-Highlight]], 'ADD')
    button.icon, button.border = icon, border
    button:RegisterForClicks('LeftButtonUp')
    button:RegisterForDrag('LeftButton')
    button:SetScript('OnClick', function() toggle_window() end)
    button:SetScript('OnDragStart', function(self)
        GameTooltip:Hide()
        self:SetScript('OnUpdate', follow_mouse)
    end)
    button:SetScript('OnDragStop', function(self)
        self:SetScript('OnUpdate', nil)
        minimap_place()
    end)
    button:SetScript('OnEnter', function(self)
        local gui = require 'tp.gui'
        gui.show_hint(self, 'Trade Prince', {LAUNCHER_TIP[1], MINIMAP_TIP, gui.note(LAUNCHER_TIP[2])}, 'ANCHOR_LEFT')
    end)
    button:SetScript('OnLeave', function() GameTooltip:Hide() end)
    minimap_button = button
    M.minimap_button_frame = button
    -- a minimap addon that changes the minimap's size: the button stays on its edge
    Minimap:HookScript('OnSizeChanged', function() minimap_place() end)
    show_minimap_button()
    return button
end

-- shown or hidden as the setting says, in its place
function M.show_minimap_button()
    if not minimap_button then
        return
    end
    if account_data.minimap_button == false then
        minimap_button:Hide()
    else
        minimap_place()
        minimap_button:Show()
    end
end

function event.PLAYER_LOGIN()
    -- (0.11.1) the whole name, if the game gave only the first at the addon's load (Unknown on Forever: UnitName's surname
    -- at ADDON_LOADED); the purchase and post logs and the lots read the name as it is now (player_name)
    local whole = player_name()
    if whole and loaded_as and whole ~= loaded_as then
        remember_character(TradePrinceDB, realm_key, whole, UnitFactionGroup'player')
        forget_first_name(TradePrinceDB, realm_key, whole, loaded_as)
        carry_first_name(TradePrinceDB, nil, whole, loaded_as)
    end
    try_claim()
    if not claim_tried then
        event_listener('SKILL_LINES_CHANGED', try_claim)
    end
    make_minimap_button()
    -- the welcome at the first login after install, a few seconds in, when the game's own windows have settled
    -- (welcome.lua)
    if fresh_install and not account_data.welcomed then
        once_after(3, function() welcome_once() end)
    end
end

-- Trade Prince's parts in addons of their own (2026-12-02; libs/package.lua, TradePrince_JoinModules): each
-- LoadOnDemand, listed under Trade Prince in the game's AddOns list (## Group), and loaded here, as Trade Prince loads:
-- after the saved data is set (the LOADED above) and before the window's tabs are made (frame.lua's LOADED), so a part's
-- tab is among them and its own LOADED handlers run in this same round (the handlers are read as they are added). A
-- part the player has unticked in the AddOns list is not loaded (LoadAddOn answers false and why, Code:
-- C_AddOns.LoadAddOn), and Trade Prince runs without it: part_loaded says which are in. (LoadAddOn never waits, so the
-- pcall is safe; a Lua error in a part's file the game reports itself.)
PARTS = {'TradePrince_Professions', 'TradePrince_Upgrades'}
local parts_loaded = {}
function M.part_loaded(name)
    return parts_loaded[name] == true
end
function event.LOADED()
    local load = C_AddOns and C_AddOns.LoadAddOn
    for _, name in ipairs(PARTS) do
        local ok, loaded = false, false
        if load then
            ok, loaded = pcall(load, name)
        end
        parts_loaded[name] = ok and loaded == true
    end
end
