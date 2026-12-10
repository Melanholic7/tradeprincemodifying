select(2, ...) 'tp.gui.settings'

local tp = require 'tp'
local gui = require 'tp.gui'
local market = require 'tp.core.market' -- Trade Prince: our own market data
local scan_sales = require 'tp.core.scan_sales' -- Trade Prince: what the player's own Full scans have seen sell
local price = require 'tp.core.price' -- Trade Prince: whether our data is in use
local results = require 'tp.core.results' -- (Blackwater's cut)
local post_price = require 'tp.core.post_price' -- (0.11.3: the floor and the ceiling of the one price to post at)
local upgrade = require 'tp.gui.upgrade'
local deals_tab = require 'tp.tabs.deals'
local tooltip_block = require 'tp.core.tooltip_block'
local money = require 'tp.util.money'
local guard = require 'tp.core.guard' -- (0.10.0: Buying's rows)
local owned = require 'tp.core.owned' -- (0.10.0: the sale alert)
local mailbox = require 'tp.gui.mailbox' -- (0.12.1: the Mailbox panel's switch)

-- Trade Prince (2026-11-23, step 0 of the 0.3 plan): Trade Prince's own settings, a page under
-- Trade Prince in Options > AddOns, in sections by question: where the
-- prices come from, what counts as a deal, and who scores your gear. Until now these were chat
-- commands only; the commands stay. Upstream's page (window, posting, buying, tooltip lines) is the
-- page above this one (frame.lua), which calls register once it has made its own.
--
-- Each row: its name, a short gray line under it, its control at the right, and its chat command
-- in its hover text. What a source loaded, and how old it is, is written beside its switch.
-- (2026-11-26, the owner's /prince test: on the Tooltip lines page the game cut every line under a switch,
-- each the whole explanation, 390 to 1045 wide in its 370. On every page the line is one short line that
-- fits (LINE_ROOM, by the game's widths: tests/tradeprince_game_widths_test.lua) and the whole explanation is
-- the row's mouse-over.)

local WIDTH, PAD, ROW = 632, 16, 38
-- the line under a row's name ends this far from the row's right edge, before its control
local CONTROL_ROOM = 230
M.ROW_WIDTH = WIDTH - 2 * PAD
M.LINE_ROOM = ROW_WIDTH - CONTROL_ROOM
local NAME = 'Prices, deals and gear'
M.NAME = NAME

local panel = CreateFrame('Frame')
panel:Hide()
M.panel = panel
local refreshers = {}

-- a section's heading: gray words at the label size (the game's gold capitals until 2026-11-26)
local function heading(text, y, parent)
    local label = gui.label(parent or panel, gui.font_size.small)
    label:SetPoint('TOPLEFT', PAD, y)
    label:SetText(text)
    return label
end

-- a row: name and gray line on the left, its control placed by the caller at its right; on parent,
-- else on this page. tip: {what it does, a gray note, detail = a function for a line between them that
-- changes (what the line says at length)}; what it does may be a function, and so may the name (its words
-- then set again by a refresher: r.name)
local function row(y, name, tip, parent)
    local r = CreateFrame('Frame', nil, parent or panel)
    r:SetPoint('TOPLEFT', PAD, y)
    gui.set_size(r, ROW_WIDTH, ROW)
    r:EnableMouse(true)
    local label = gui.label(r, gui.font_size.medium)
    label:SetPoint('TOPLEFT', 0, -2)
    label:SetText(type(name) == 'function' and '' or name) -- (a name that changes: its refresher's, from the first show)
    gui.text_color(label, tp.color.text.enabled)
    r.name = label
    local line = gui.label(r, gui.font_size.small)
    line:SetPoint('TOPLEFT', label, 'BOTTOMLEFT', 0, -2)
    line:SetPoint('RIGHT', r, 'RIGHT', -CONTROL_ROOM, 0)
    line:SetJustifyH('LEFT')
    gui.text_color(line, tp.color.text.disabled) -- the line under a setting in the note gray
    r.line = line
    if tip then
        r.tip_anchor = 'ANCHOR_RIGHT'
        -- (a line of '' is left out: gui.hint)
        gui.hint(r, name, tip[1], tip.detail or '', gui.note(tip[2]))
    end
    return r
end

local function switch_row(y, name, tip, get, set, parent)
    local r = row(y, name, tip, parent)
    local switch = gui.switch(r)
    switch:SetPoint('TOPRIGHT', 0, -4)
    switch.on_click = function(self)
        set(not self:GetChecked())
        refresh()
    end
    r.switch = switch
    tinsert(refreshers, function() switch:SetChecked(get()) end)
    return r
end

-- Whether our data is not there at all: the public build, which can never have it (2026-11-29). The Prices row
-- is then the player's own scans, named so, and says what they have learned; our data's words (too old, another
-- format or ruleset) are the private build's alone.
local function data_missing()
    return select(2, market.data()) == 'missing'
end
-- (2026-12-02, decision 23: without our data, TradeSkillMaster's prices beside the scans when TSM is loaded)
local function tsm_beside()
    return data_missing() and price.tsm_active()
end
-- the Prices row's name
function M.data_name()
    return tsm_beside() and 'TSM and your scans' or data_missing() and 'Your scans' or 'Trade Prince data'
end
-- and what it does, on mouse over
function M.data_tip()
    if tsm_beside() then
        return 'TradeSkillMaster\'s prices, from its desktop app, with your own scans, which go first where they have seen enough. Two Full scans 15 minutes to 2 hours apart show what sells.'
    elseif data_missing() then
        return 'Prices come from your own scans: every search and Full scan records them; two Full scans 15 minutes to 2 hours apart show what sells. With TradeSkillMaster, its prices count too.'
    end
    return 'Optional: every listing of every EU auction house, hour by hour, from Blizzard\'s web API: usual prices and what sold. Read at login and /reload. Without it, your own scans give both.'
end

-- What the data loaded, in a few words (the long form: /prince data); without it, what the player's own Full
-- scans have learned (scan_sales.status_line's short form: "3 pairs compared, sales seen of 1240 items.")
function M.data_status()
    local data, why = market.data()
    if data then
        return format('%s %s, prices %s old.', data.region or '?', data.ruleset or '?', market.age_text(market.age()))
    end
    if tsm_beside() then
        local age = require('tp.core.tsm').age()
        return (age and format('TSM\'s prices %s old. ', market.age_text(age)) or 'TSM\'s prices in use. ') .. scan_sales.status_line(true)
    end
    -- (2026-11-26: while it is not used, what the player's own Full scans have learned, on mouse over
    -- (data_detail); never where it is made)
    return ({
        missing = scan_sales.status_line(true),
        stale = 'Over 3 days old, so not used: your Full scans stand in.',
        schema = 'In a format this version of Trade Prince cannot read.',
        other = 'For another region or ruleset: only your own scans are used.',
    })[why] or ''
end
-- the data row's mouse-over, while the data is there but not used: what the player's own Full scans have
-- learned (without it the row's line says that)
function M.data_detail()
    return (market.data() or data_missing()) and '' or scan_sales.status_line()
end

-- A page whose rows can go (a row only our data fills, the tooltip's Cheapest hours; Blackwater's, Blackwater deals and
-- the tooltip's Blackwater, while nothing says what sells there): each part at its own y less the room of the rows
-- above it that are gone, so none leaves a gap.
-- parts, top to bottom: {region, y, room (what it takes when it goes), shown (a function; nil: always)}.
-- Placed again only when what shows changes (refresh runs at every click on the page).
local function flow(parts)
    local laid
    return function()
        local key = ''
        for _, part in ipairs(parts) do
            key = key .. ((not part.shown or part.shown()) and '1' or '0')
        end
        if key == laid then
            return
        end
        laid = key
        local up = 0
        for _, part in ipairs(parts) do
            if not part.shown or part.shown() then
                part.region:ClearAllPoints()
                part.region:SetPoint('TOPLEFT', PAD, part.y + up)
                part.region:Show()
            else
                part.region:Hide()
                up = up + part.room
            end
        end
    end
end

local y = -16
local title = gui.label(panel, gui.font_size.large)
title:SetPoint('TOPLEFT', PAD, y)
title:SetText(NAME)
gui.text_color(title, tp.color.text.enabled)
y = y - 36

heading('Prices', y)
y = y - 18
local data_row = row(y, function() return data_name() end, {function() return data_tip() end, '/prince data says more.',
    detail = function() return data_detail() end})
M.data_row = data_row
tinsert(refreshers, function()
    data_row.name:SetText(data_name())
    data_row.line:SetText(data_status())
end)
y = y - ROW - 16

heading('Deals', y)
y = y - 18
local sells_row = switch_row(y, 'Only what sells', {'Leaves out items seen not selling: enough of their listings ended in 14 days, and none sold. Items too new to tell stay. Deals below vendor price always show.', 'The same box is on the Deals tab.'},
    function() return tp.account_data.sniper_sells_only ~= false end,
    function(on) deals_tab.set_sells_only(on) end)
-- (what sells: our data's while it is in use, else two Full scans': the Deals tab's box says the same)
tinsert(refreshers, function() sells_row.line:SetText(price.sells_needs()) end)
M.sells_row = sells_row
y = y - ROW - 4
local endings_row = switch_row(y, 'Hide "of …" gear', {'Leaves gear with a random ending out of the Deals tab: its sales are thin, each ending on its own.', 'The same box is on the Deals tab.'},
    function() return tp.account_data.sniper_hide_endings == true end,
    function(on) deals_tab.set_hide_endings(on) end)
endings_row.line:SetText('% of usual and the minimum profit are set on the Deals tab.')
M.endings_row = endings_row
y = y - ROW - 4
local disenchant_row = switch_row(y, 'Disenchant deals', {'Gear whose materials bring more than its price, when disenchanted. Your Enchanting must be high enough; until your own disenchants confirm the chances, such a deal has less Trust.', 'As Disenchant under Show on the Deals tab.'},
    function() return deals_tab.showing('ways', 'disenchant') end,
    function(on) deals_tab.set_showing('ways', 'disenchant', on) end)
disenchant_row.line:SetText('Materials at what buyers pay, after the cut.')
M.disenchant_row = disenchant_row
y = y - ROW - 4
-- (Arbitrage since 0.10.1, "Blackwater deals" until then: core/deal_rule.lua, show_key)
local blackwater_row = switch_row(y, 'Arbitrage deals', {format('Listings worth more carried to the other kind of auction house: normal to Blackwater, or back. Blackwater\'s cut counts as %d%% until a sale there shows it.', tp.round(results.NEUTRAL_CUT * 100)), 'As Arbitrage under Show on the Deals tab.'},
    function() return deals_tab.showing('ways', 'arbitrage') end,
    function(on) deals_tab.set_showing('ways', 'arbitrage', on) end)
-- (where its figures there come from: our data, else since 0.10 the player's own Full scans made there)
tinsert(refreshers, function()
    blackwater_row.line:SetText(price.data_active() and 'Blackwater\'s prices from the Trade Prince data; plain items only.' or 'Blackwater\'s prices from your Full scans there; plain items only.')
end)
M.blackwater_row = blackwater_row
-- (2026-11-29, the public build: Blackwater's prices came from our data alone, so without it the row is not
-- there, and what is under it moves up into its room: flow. Since 0.10 it is there too once a pair of the player's
-- Full scans made at Blackwater is compared: price.blackwater_known)
local page_parts = {{region = blackwater_row, y = y, room = ROW + 4, shown = function() return price.blackwater_known() end}}
y = y - ROW - 16

-- Buying (0.7, items 14 and 15, built in 0.10.0: core/guard.lua): held to your gold, and a dry run. Each is empty or
-- off by default, so none stands in a new player's way. They move up with the rest when Blackwater deals goes (flow).
tinsert(page_parts, {region = heading('Buying', y), y = y})
y = y - 18
-- a row with an amount typed at its right (key: the saved setting, copper, nil while the box is empty; empty: what the
-- empty box says), as the Deals tab's Min profit is typed: 50s, 1g 20s, 12 for 12g; the wheel steps it, a right-click
-- empties it
local MONEY_BOX = 100
local function money_row(y, name, tip, key, empty)
    local r = row(y, name, tip)
    local box = gui.editbox(r)
    gui.set_size(box, MONEY_BOX, gui.CONTROL_HEIGHT)
    box:SetPoint('TOPRIGHT', 0, -4)
    box:SetAlignment('CENTER')
    box:set_placeholder(empty)
    box.reset_text = ''
    box.enter = function(self) self:ClearFocus() end
    box.formatter = function(text) -- (in the caution color, a thing to fix, as Min profit's)
        return (strfind(text, '^%s*$') or money.from_string(text)) and text or tp.color.orange(text)
    end
    box.change = function(self, user)
        if not user then
            return
        end
        local text = self:GetText()
        local amount = money.from_string(text)
        if strfind(text, '^%s*$') or amount then
            tp.account_data[key] = amount and amount > 0 and amount or nil
            -- (the Deals tab's orange and Show follow at once; the buy bar reads it ten times a second)
            deals_tab.gold_changed()
        end
    end
    local function said()
        local amount = tp.account_data[key]
        return amount and money.to_string(amount, nil, true, nil, true) or ''
    end
    box.focus_loss = function(self) self:SetText(said()) end
    box:wheel_steps(nil, nil, gui.wheel_money)
    tinsert(refreshers, function()
        if not box.focused then box:SetText(said()) end
    end)
    r.box = box
    tinsert(page_parts, {region = r, y = y})
    return r
end
M.confirm_above_row = money_row(y, 'Confirm above', {'A buy whose total is over this asks first, in a popup, and buys only on its Buy. Empty: no popup. With Confirm before buying on, every buy asks already.', 'As 50g or 12g 50s.'},
    'buy_confirm_above', 'Off')
confirm_above_row.line:SetText('A buy over it asks first, in a popup.')
y = y - ROW - 4
M.keep_gold_row = money_row(y, 'Gold kept back', {'Buys and bids never spend this much of your gold: one that would leave less is refused. On the Deals tab, a deal over what you may spend has its price in orange.', 'Empty: nothing kept back.'},
    'buy_keep_gold', 'None')
keep_gold_row.line:SetText('Buying never leaves you less than this.')
y = y - ROW - 4
M.dry_run_row = switch_row(y, 'Dry run', {'For trying Trade Prince out: every buy, bid, post and cancel stops before the auction house, and chat says what it would have done. The title bar says Dry run while it is on.', 'Off by default.'},
    function() return guard.dry_run_on() end,
    function(on) guard.set_dry_run(on) end)
dry_run_row.line:SetText('Buys, bids, posts and cancels send nothing.')
tinsert(page_parts, {region = dry_run_row, y = y})
y = y - ROW - 16

-- Who scores your gear: the Upgrades part's (TradePrince_Upgrades, gui/upgrade.lua; 2026-12-02). Its heading and rows are
-- made here and shown only while it is loaded, the rest up into their room (flow); their controls are made the first
-- time the page is drawn with it (the parts load after this file: main.lua, load_parts).
local function upgrades_in()
    return upgrade.SOURCE_ORDER ~= nil
end
tinsert(page_parts, {region = heading('Who scores your gear?', y), y = y, room = 18, shown = upgrades_in})
y = y - 18
do
    local tip = 'The addon that says how much of an upgrade an item is: the Upgrade columns, Find upgrades and upgrade/N in searches.'
    local r = row(y, 'Scored by', {tip})
    M.scorer_row = r
    tinsert(page_parts, {region = r, y = y, room = ROW + 4, shown = upgrades_in})
    local radios
    tinsert(refreshers, function()
        if not upgrades_in() then
            return
        end
        if not radios then
            -- one of them scores: the game's radio buttons, each saying on mouse over what the row says; one
            -- not installed cannot be chosen
            local choices = {}
            for _, name in ipairs(upgrade.SOURCE_ORDER) do
                tinsert(choices, {key = name, text = upgrade.SOURCES[name].label, width = 94, title = 'Scored by', tip = tip})
            end
            radios = gui.radio_row(r, choices, function() return upgrade.source() end, function(name)
                upgrade.set_source(name)
                upgrade.apply()
                refresh()
            end, r.tip_anchor)
            radios:SetPoint('TOPRIGHT', 0, -4) -- (as the switches above it)
            -- (the line under the name ends before the buttons: with two or more not installed, their names ran
            -- under them; the buttons gray those not installed, so the line counts them)
            r.line:SetPoint('RIGHT', radios, 'LEFT', -gui.GAP, 0)
            M.scorer_buttons = radios.buttons
        end
        local there, missing = {}, {}
        for _, name in ipairs(upgrade.sources()) do there[name] = true end
        for name, b in pairs(radios.buttons) do
            if there[name] then b:Enable() else b:Disable() tinsert(missing, upgrade.SOURCES[name].label) end
        end
        radios:light()
        r.line:SetText(#missing > 0 and (tp.count_text(#missing, 'scorer') .. ' not installed: grayed') or 'Every one is installed.')
    end)
end
y = y - ROW - 4
do
    local r = row(y, 'Scale', {'Which of the scorer\'s scales (or specializations) the figures are for; "best" takes the highest of them.', 'The same button is on the Search tab.'})
    M.scale_row = r
    tinsert(page_parts, {region = r, y = y, room = ROW + 4, shown = upgrades_in})
    local b
    tinsert(refreshers, function()
        if not upgrades_in() then
            return
        end
        if not b then
            -- (a dropdown, as on the Search tab; it was a button that went from one choice to the next)
            b = gui.choice_dropdown(r, 200, 220, upgrade.choice_list, upgrade.choice, function(choice)
                upgrade.set_choice(choice)
                upgrade.apply()
                refresh()
            end)
            b:SetPoint('TOPRIGHT', 0, -4)
            b.refresh = function() end -- its words are the refresher's
            M.scale_button = b
        end
        b:SetText(upgrade.choice_text())
        b:set_usable(upgrade.available())
        -- (the scorers by name are Scored by's buttons, above; with their names here the line was 423 wide by
        -- the game's widths, in its 370)
        r.line:SetText(upgrade.available() and 'Off hides the Upgrade columns.' or 'Install one of the scorers above to score gear.')
    end)
end

-- (the first refresher: the rows in their places before their words)
tinsert(refreshers, 1, flow(page_parts))

-- Trade Prince (2026-11-23): a third page, selling (the floor and ceiling of the Sell tab's own price,
-- tabs/sell/rules.lua). (Until 0.6.2 also farming, which went with the Farm window.)
local SELLING_NAME = 'Selling'
local selling_panel = CreateFrame('Frame')
selling_panel:Hide()
M.selling_panel = selling_panel
do
    local y = -16
    local title = gui.label(selling_panel, gui.font_size.large)
    title:SetPoint('TOPLEFT', PAD, y)
    title:SetText(SELLING_NAME)
    gui.text_color(title, tp.color.text.enabled)
    y = y - 36
    heading('Selling', y, selling_panel)
    y = y - 18
    -- a row with a rule's choices in a dropdown: "Off", "50% of usual", ...
    local function rule_row(y, name, tip, key, choices, get, line)
        local r = row(y, name, tip, selling_panel)
        -- (a dropdown of the rule's choices; it was a button that went from one to the next)
        local b = gui.choice_dropdown(r, 140, 140, function()
            local list = {}
            for _, choice in ipairs(choices) do
                tinsert(list, {choice, choice and format('%d%% of usual', choice) or 'Off'})
            end
            return list
        end, function() return get() or false end, function(choice)
            tp.account_data[key] = choice
            refresh()
        end)
        b:SetPoint('TOPRIGHT', 0, -4)
        r.line:SetText(line)
        tinsert(refreshers, function() b:refresh() end)
        return b
    end
    -- (the rule's words: core/post_price.lua, "2% under the cheapest")
    local under = post_price.under_words() .. ' the cheapest'
    M.floor_button = rule_row(y, 'Price floor', {'Trade Prince\'s prices never go under this share of the usual price: when ' .. under .. ' is lower, it uses the floor. A price you type is yours.', 'Off: always ' .. under .. '.'},
        'post_floor', post_price.FLOOR_CHOICES, post_price.floor_share, 'When ' .. under .. ' is under it, post at the floor.')
    y = y - ROW - 4
    M.ceiling_button = rule_row(y, 'Price ceiling', {'Trade Prince\'s prices never go over this share of the usual price: when ' .. under .. ' is higher, it uses the ceiling. A price you type is yours.', 'Off: always ' .. under .. '.'},
        'post_ceiling', post_price.CEILING_CHOICES, post_price.ceiling_share, 'When ' .. under .. ' is over it, post at the ceiling.')
    y = y - ROW - 4
    -- 2026-11-25: the Sell tab opens on a Deals purchase once it is in the bags (tabs/sell/core.lua)
    local after_buy = switch_row(y, 'Sell after a Deals purchase', {'A Deals purchase opens the Sell tab once it reaches your bags, priced ' .. post_price.whole_words() .. '. Posting is your click.', 'Off: you open it yourself.'},
        function() return tp.account_data.post_after_buy ~= false end,
        function(on) tp.account_data.post_after_buy = on end, selling_panel)
    after_buy.line:SetText('Purchases come by mail: once in your bags.')
    y = y - ROW - 4
    -- (0.7, item 15, built in 0.10.0: core/owned.lua, sale_said)
    M.sale_alert_row = switch_row(y, 'Say when an auction sells', {'When an auction of yours sells, wherever you are: the sound of coins and a line in chat naming the item. One sound for several at once.', 'On by default.'},
        function() return owned.sale_alert_on() end,
        function(on) tp.account_data.sale_alert = on and true or false end, selling_panel)
    sale_alert_row.line:SetText('A coin sound and a line in chat.')
    y = y - ROW - 4
    -- (0.12.1; a player on CurseForge, 2026-12-06, who reads the mail with another addon: gui/mailbox.lua, panel_on)
    M.mailbox_row = switch_row(y, 'Mailbox panel', {'Beside the game\'s mailbox: the gold waiting, each auction mail and what it made, and sending your purchases to your other characters. Off: the mail is still read for Results.', 'On by default.'},
        function() return mailbox.panel_on() end,
        function(on) mailbox.set_panel(on) end, selling_panel)
    mailbox_row.line:SetText('Beside the game\'s mailbox.')
end
selling_panel:SetScript('OnShow', function() refresh() end)

-- Trade Prince (2026-11-23, step 4 of the 0.3 plan): a second page, the tooltip's lines
-- (core/tooltip_block.lua): a switch each, and a preview of the last item hovered as they make it.
local TOOLTIP_NAME = 'Tooltip lines'
-- from the page's title's top to its Lines heading: the title (16) and its note's two lines under it
INTRO_HEIGHT = 56
local SAMPLE_ID = 14047 -- Runecloth, until an item is hovered
local PREVIEW_LINES = 8
-- the right edge of the preview's amounts, from its heading's left (the labels and their notes before it)
local PREVIEW_RIGHT = 300
local tooltip_panel = CreateFrame('Frame')
tooltip_panel:Hide()
M.tooltip_panel = tooltip_panel
do
    local y = -16
    local title = gui.label(tooltip_panel, gui.font_size.large)
    title:SetPoint('TOPLEFT', PAD, y)
    title:SetText(TOOLTIP_NAME)
    gui.text_color(title, tp.color.text.enabled)
    -- the page's note, on two lines (2026-11-26, the owner's /prince test: on one the game cut it, 769 wide in
    -- its 633); the Lines heading INTRO_HEIGHT under the title's top leaves them the room
    local note = gui.label(tooltip_panel, gui.font_size.small)
    note:SetPoint('TOPLEFT', title, 'BOTTOMLEFT', 0, -4)
    note:SetText('For this character. They replace Value, Vendor and Disenchant on the page above, which can be switched back on there. Hold Shift on an item for the rest.')
    note:SetPoint('RIGHT', tooltip_panel, 'RIGHT', -PAD, 0)
    note:SetJustifyH('LEFT')
    note:SetWordWrap(true)
    M.tooltip_note = note
    y = y - INTRO_HEIGHT
    heading('Lines', y, tooltip_panel)
    y = y - 18
    local switches, line_rows = {}, {}
    -- (2026-11-29, the public build: a line only our data fills, Blackwater and Cheapest hours, never says
    -- anything without it, so its row is not there; the rows under it move up into its room: flow)
    local parts = {}
    for _, line in ipairs(tooltip_block.LINES) do
        local key = line[1]
        -- (its short line under it, all it says on mouse over; the scans' own words without our data)
        local r = switch_row(y, line[2], {function() return (tooltip_block.line_words(line)) end},
            function() return tooltip_block.on(tp.account_data.tooltip, key) end,
            function(on) tp.account_data.tooltip[key] = on end, tooltip_panel)
        tinsert(refreshers, function() r.line:SetText(select(2, tooltip_block.line_words(line))) end)
        switches[key] = r.switch
        line_rows[key] = r
        tinsert(parts, {region = r, y = y, room = ROW + 4, shown = function() return tooltip_block.line_offered(line) end})
        y = y - ROW - 4
    end
    M.tooltip_switches = switches
    M.tooltip_rows = line_rows
    y = y - 12
    local preview_heading = heading('Preview', y, tooltip_panel)
    M.preview_heading = preview_heading
    tinsert(parts, {region = preview_heading, y = y})
    tinsert(refreshers, 1, flow(parts))
    local preview_name = gui.label(tooltip_panel, gui.font_size.small)
    preview_name:SetPoint('LEFT', preview_heading, 'RIGHT', 8, 0)
    local rows = {}
    -- (from the heading, which moves up with the rows: 20 under its top, 16 apart)
    for i = 1, PREVIEW_LINES do
        local left = gui.label(tooltip_panel, gui.font_size.small)
        left:SetPoint('TOPLEFT', preview_heading, 'TOPLEFT', 8, -20 - (i - 1) * 16)
        local right = gui.label(tooltip_panel, gui.font_size.small)
        -- (at the right of its column, as the tooltip has them, so the coins line up: left-aligned at 140 until 2026-12-02)
        right:SetPoint('TOPRIGHT', preview_heading, 'TOPLEFT', PREVIEW_RIGHT, -20 - (i - 1) * 16)
        right:SetJustifyH('RIGHT')
        -- as the tooltip has them: the labels in the label gray, a note after the label in its own, the amounts white
        gui.text_color(right, tp.color.value)
        rows[i] = {left = left, right = right}
    end
    M.preview_rows = rows
    local function preview_link()
        return tooltip_block.last_link() or select(2, GetItemInfo(SAMPLE_ID)) or ('|cffffffff|Hitem:' .. SAMPLE_ID .. '::::::0:0|h[Runecloth]|h|r')
    end
    tinsert(refreshers, function()
        local settings = tp.account_data.tooltip
        local link = preview_link()
        local lines = tooltip_block.lines(link, 1, settings, tooltip_block.coins(settings), true, false)
        preview_name:SetText(link .. tp.color.text.disabled(tooltip_block.last_link() and '  the last item you hovered' or ''))
        for i, r in ipairs(rows) do
            local line = lines[i]
            r.left:SetText(line and (tp.color.label.enabled(line[1]) .. (line[3] and line[3] ~= '' and tooltip_block.NOTE_GAP .. line[3] or ''))
                or (i == 1 and tp.color.text.disabled('Nothing to say about this item.') or ''))
            r.right:SetText(line and line[2] or '')
        end
    end)
end

function M.refresh()
    for _, f in ipairs(refreshers) do
        f()
    end
end
panel:SetScript('OnShow', function() refresh() end)
tooltip_panel:SetScript('OnShow', function() refresh() end)

-- the pages under Trade Prince's own (frame.lua, register_options_panel); once
local registered
function M.register(category)
    if registered or not (category and Settings and Settings.RegisterCanvasLayoutSubcategory) then
        return
    end
    registered = Settings.RegisterCanvasLayoutSubcategory(category, panel, NAME) or true
    Settings.RegisterCanvasLayoutSubcategory(category, tooltip_panel, TOOLTIP_NAME)
    Settings.RegisterCanvasLayoutSubcategory(category, selling_panel, SELLING_NAME)
end
