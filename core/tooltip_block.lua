select(2, ...) 'tp.core.tooltip_block'

local tp = require 'tp'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local gui = require 'tp.gui'
local history = require 'tp.core.history'
local price = require 'tp.core.price'
local market = require 'tp.core.market' -- Trade Prince: our own market data
local outcomes = require 'tp.core.outcomes'
local post_price = require 'tp.core.post_price' -- (0.11.3: the one price to post at)
local upgrade = require 'tp.gui.upgrade'
local item_facts = require 'tp.core.item_facts' -- the facts the sheet shows: its hours, its words
local own_sales = require 'tp.core.own_sales'
local tries = require 'tp.core.tries'
local held = require 'tp.core.held' -- Trade Prince 0.11: a Deals purchase's plan (decision 40)

-- Trade Prince (2026-11-23, step 4 of the 0.3 plan): Trade Prince's own lines in item tooltips, in
-- the order of the questions a player hovering an item asks: what is it worth, does it sell, what
-- is the best thing to do with it, how many do I have, what did I pay and sell it for (0.10), when does it sell best, is
-- it an upgrade. Two columns, the label at the left and the amount at the right, at most MAX_LINES; Shift adds where
-- each number comes from and what a disenchant gives.
-- A line is {label, figure, note}: the figure alone at the right, what qualifies it (a percent, a share that sells, how
-- many a day, which way) after the label at the left, in the game's gray (2026-12-02; the owner: "the values are hard to
-- read because gold, silver, and copper, are not aligned across rows so it's very hard to glance anything"). Amounts are
-- written to copper (money.to_column), so the right column lines up coin by coin. The notes followed the amounts until
-- then, and each amount ended where its note did.
--
-- Since 0.10 (item 9) its lines are the sheet's facts in the sheet's words (gui/sheet.lua): Usual and Sold for as its
-- Prices say them, the best way as its Ways it pays answers, Best time to post as that section does, from the same
-- functions (item_facts, outcomes.ways); each switch on the settings page is named for what the sheet calls it.
--
-- Upstream's tooltip code (core/tooltip.lua) calls add from the end of its own post-call, after its
-- checks against secret values and forbidden tooltips, so those hold here too. Upstream's lines that
-- these replace (Value, Today, Vendor, Disenchant) are switched off once per character (adopt), and
-- can be switched back on in upstream's settings (the owner's decision 3 on the 0.3 plan).

-- (8 since 0.10, for Your trades' up to three lines: at 6 an item you trade lost Best time to post, or its own trades)
MAX_LINES = 8
-- a change in today's market against the usual price that the Sold for line mentions
TREND_SHARE = .05

-- Each line: its switch (in the character's tooltip settings, beside upstream's), its name, what it
-- says, and that in one short line (the settings page's line under its switch, which has the whole on
-- mouse over: the game cut the whole there, 748 wide in its 370, the owner's /prince test of 2026-11-26),
-- in the order the lines come. 'sales' is the switch the Sold for line had since 2026-11-23 (/prince
-- tooltip sales). Without our data (the public build, 2026-11-29): scans, the same in the words of what the
-- player's own scans give (line_words), and tsm, the same with TradeSkillMaster's prices beside them (decision 23,
-- 2026-12-02); data_only, a line only our data can fill (none since 0.10, when your scans learned the hours), which
-- the settings page then leaves out (line_offered); blackwater, Blackwater's, while anything says what sells there
-- (price.blackwater_known: our data, or the player's Full scans there, since 0.10).
local LINES = {
    {'pm_value', 'Usual', 'The usual price (the market on this house over the last days, from every listing; else your scans), and the latest price against it, with when it was seen.',
        'The usual price, and the latest one against it.',
        scans = {'The usual price, from your scans over the last days, and the latest price against it, with when it was seen.',
            'The usual price, and the latest one against it.'},
        tsm = {'The usual price (TradeSkillMaster\'s market value for this house, else your scans), and the latest price against it, with when it was seen.',
            'The usual price, and the latest one against it.'}},
    {'sales', 'Sold for', 'What buyers paid on this house (else on all EU houses), the share of listings that sell, and the price\'s trend.',
        'What buyers paid, the share that sells, the trend.',
        scans = {'What buyers paid, as your Full scans saw it, and the share of listings that sell.',
            'What buyers paid and the share that sells.'},
        tsm = {'What buyers paid and the share of listings that sell, as your Full scans saw it, else by TradeSkillMaster\'s users over the region; and the price\'s trend.',
            'What buyers paid, the share that sells, the trend.'}},
    {'pm_plan', 'Your plan', 'For an item bought on the Deals tab: the house it was bought to sell at, the price its deal named there, Resell or Arbitrage, and how many it covers; at the other house, the next step.',
        'Where a Deals purchase was bought to sell.'},
    {'pm_best', 'Ways it pays', 'The best way it pays, as the sheet\'s Ways it pays says: posting it at the normal AH or the Blackwater AH (after the cut), a vendor, disenchanting. Shift lists every way.',
        'The best of posting, a vendor and disenchanting.'},
    {'pm_blackwater', 'Blackwater AH', 'What it sells for at the Blackwater AH, the neutral house, against the normal AH, and how many sell there a day.',
        'Its price at the Blackwater AH, the neutral house.', blackwater = true},
    {'pm_have', 'You have', 'How many this character has, in the bags and the bank.',
        'How many you have, in the bags and the bank.'},
    {'pm_trades', 'Your trades', 'What you paid for one last, what one sold for last and how many of your auctions came back unsold since, each with how long ago: from your mailbox and the Deals tab.',
        'What you paid, sold it for, and what came back.'},
    {'pm_hours', 'Best time to post', 'The hours of the day it sells best on this house, in your own time; Shift adds when it is cheapest to buy. Only once the Trade Prince data has a few days.',
        'When it sells best, once the data shows it.',
        scans = {'The hours of the day it sells best, in your own time, as your scans saw them; Shift adds when it is cheapest to buy. Once your scans have seen most hours.',
            'When it sells best, once your scans show it.'}},
    {'pm_upgrade', 'Upgrade', 'How much of an upgrade it is, by the scorer chosen in the settings. Off by default: the scorers write their own lines.',
        'By your scorer (Scored by). Off by default.', part = 'upgrades'},
}
M.LINES = LINES

-- A line's words for the settings page: what it says, and that in one short line; without our data the scans' own,
-- or with TSM's prices beside them those, where the line has them
function M.line_words(line)
    local own = not price.data_active() and (price.tsm_active() and line.tsm or line.scans)
    if own then
        return own[1], own[2]
    end
    return line[3], line[4]
end

-- whether a line can say anything here: one only our data fills, only while it is in use; Blackwater's while anything
-- says what sells there
function M.line_offered(line)
    -- (and one of the Upgrades part's, TradePrince_Upgrades, only while it is loaded: 2026-12-02)
    if line.part == 'upgrades' and not upgrade.available then
        return false
    elseif line.blackwater then
        return price.blackwater_known()
    end
    return not line.data_only or price.data_active()
end
-- upstream's lines the block replaces
local REPLACED = {'value', 'daily', 'merchant_sell', 'disenchant_value', 'disenchant_distribution'}

function M.on(settings, key)
    if key == 'pm_upgrade' then
        return settings[key] == true
    end
    return settings[key] ~= false
end

-- once per character: upstream's lines that the block replaces are switched off; and, with the game's
-- look (2026-11-23), amounts in the game's coin icons, as its own Sell Price line has them
function M.adopt(settings)
    if not settings.adopted then
        for _, key in ipairs(REPLACED) do
            settings[key] = false
        end
        settings.adopted = 1
    end
    -- one look (the owner's design): amounts in the game's coin icons, set once (an earlier
    -- build had set them back to letters); /prince tooltip money icons still switches
    if settings.tradeprince ~= 3 then
        settings.money_icons = true
        settings.tradeprince = 3
    end
end

-- how the character's settings write an amount: coin icons, to copper so a column of them lines up (money.to_column;
-- the game's GetCoinTextureString until 2026-12-02, which leaves zero parts out and pads none), or upstream's letters
local function coin_icons(amount) return money.to_column(amount) end
local function coin_letters(amount) return money.to_string2(amount) end
function M.coins(settings)
    return settings.money_icons and coin_icons or coin_letters
end

-- what is said beside an amount, in the game's gray
local function dim(text) return tp.color.text.disabled(text) end

-- One builder a line: each adds its line to out when it has something to say. c is what they share:
-- {item_id, item, key, quantity, auctionable, coins, link, ways}.
local BUILD = {}

-- when a price was seen, in words: "today", "1 day ago", "9 days ago"; gray, darker once it is old
local function seen(age)
    return (age >= history.OLD_DAYS and tp.color.trivial or dim)(history.age_text(age))
end

-- Value: the usual price, then the latest price against it and when it was seen, each said once:
-- "5s 73c  (117% today)", from our data's latest hour (today's, while it counts as today's) or else your
-- latest scan of it, "(117% 3 days ago)". When the latest is the usual price, a usual price of your
-- scans says when they last saw it: "5s 73c  seen 3 days ago". (It said "(today 117%)  today" on the
-- first run in game, 2026-11-25: the second "today" was how old your scans were.)
function BUILD.pm_value(c, out)
    if not c.auctionable then return end
    local usual, _, source = price.usual(c.key, c.item_id)
    if not (usual and usual > 0) then return end
    local note
    local latest, age = price.recent(c.key, c.item_id), 0
    if not latest then
        latest, age = history.latest(c.key)
    end
    if latest and latest > 0 and latest ~= usual and age then
        note = gui.percentage_historical(tp.round(100 * latest / usual)) .. ' ' .. seen(age)
    elseif source == 'scan' then
        local _, scanned = history.latest(c.key)
        note = scanned and dim('seen ') .. seen(scanned) or nil
    end
    tinsert(out, {'Usual', c.coins(usual * c.quantity), note})
end

function BUILD.sales(c, out)
    if not c.auctionable then return end
    local sale = price.paid(c.key, c.item_id)
    if sale then
        local sold = price.sold_per_day(c.key, c.item_id) or 0
        -- (the sheet's words since 0.10: Sells 42%, "42% sell" until then)
        local note = dim(sold > 0 and format('sells %d%%', tp.round(100 * (price.sale_rate(c.key, c.item_id) or 0))) or 'not selling')
        local trend = price.trend(c.key, c.item_id)
        if trend and math.abs(trend) >= TREND_SHARE then
            local change = tp.round(100 * math.abs(trend))
            note = note .. (trend < 0 and tp.color.orange(format(', %d%% down', change)) or dim(format(', %d%% up', change)))
        end
        tinsert(out, {'Sold for', c.coins(sale * c.quantity), note})
    elseif not price.plain(c.key) then
        local typical, days = market.usual(c.key, c.item_id)
        if typical then
            local entry = market.item(c.key, c.item_id)
            tinsert(out, {'This ending', c.coins(typical * c.quantity), dim(days > 1 and format('%d listed', entry.units or 0) or 'thin')})
        end
    end
end

-- Your plan (0.11, decision 40; the owner, 2026-12-05: "I should always be able to hover an item and it should clearly
-- communicate if I should sell it at blackwater, normal ah, vendor, etc."): a Deals purchase you hold (core/held.lua),
-- where it was bought to sell and what its deal named there, how it was bought and how many of yours that is; at the
-- other house, what to do. Nothing for an item not bought on the Deals tab: Ways it pays says what it brings.
function BUILD.pm_plan(c, out)
    local lots = c.key and held.summary(c.key)
    if not lots then return end
    local sell, _, step = held.words(lots)
    local plan = lots.plan
    local as = plan.as and plan.sell and held.AS_WORDS[plan.as] or 'Deals tab'
    local all = C_Item and C_Item.GetItemCount and c.item_id and C_Item.GetItemCount(c.item_id, true)
    if type(all) == 'number' and all > lots.units then
        as = format('%s, %d of %d', as, lots.units, all)
    end
    tinsert(out, {sell, lots.price and c.coins(lots.price * c.quantity) or '', dim(as)})
    if step then
        tinsert(out, {tp.color.accent.text(step), ''})
    end
end

function BUILD.pm_best(c, out)
    local ways = c.ways
    if #ways == 1 and ways[1].kind ~= 'post' then
        -- only one way, and not posting (Value and Sold for say that): it is named as the label
        local only = ways[1]
        tinsert(out, {outcomes.WAY_WORDS[only.kind], c.coins(only.amount), only.short and tp.color.label.disabled(format('Enchanting %d', only.short)) or nil})
    elseif #ways > 1 then
        -- the best only, as the sheet's Ways it pays says it folded: "Ways it pays  Post, the best of 3"; Shift lists every
        -- way (detail_lines). ("Best  Post" until 0.10.)
        local best = ways[1]
        tinsert(out, {'Ways it pays', c.coins(best.amount), tp.color.text.enabled(outcomes.WAY_WORDS[best.kind]) .. dim(format(', the best of %d', #ways))})
    end
end

-- Blackwater: what it sells for there and how far that is from here (our data, else the player's Full scans there:
-- price.blackwater; plain items)
function BUILD.pm_blackwater(c, out)
    if not c.auctionable or not price.plain(c.key) then return end
    -- (the price counted there, as the Deals tab and the Ways count it: outcomes.blackwater_each, the one price to post
    -- at there, core/post_price.lua, where enough sell there; against the same at the normal house. It showed what is
    -- asked there once, "+172%" for a bar nobody would pay that for; the lowest of what is asked, the cheapest and the
    -- other faction's house until 0.11.2; its own price without blackwater_each's least sales until 0.11.3)
    local _, there, counted = outcomes.blackwater_each(c.item_id)
    if not counted then return end
    local note
    local here = post_price.known(c.key, c.item_id, 'faction')
    if here and here > 0 then
        local gap = tp.round(100 * (counted / here - 1))
        note = dim(format('%s%d%%, %s a day', gap >= 0 and '+' or '', gap, market.sold_text(there.sold)))
    end
    tinsert(out, {outcomes.house_words('neutral'), c.coins(counted * c.quantity), note})
end

function BUILD.pm_have(c, out)
    local count = C_Item and C_Item.GetItemCount
    local all = count and count(c.item_id, true)
    if type(all) == 'number' and all > 0 then
        local bags = count(c.item_id, false)
        local bank = type(bags) == 'number' and all - bags or 0
        tinsert(out, {'You have', tostring(all), bank > 0 and dim(format('%d in the bank', bank)) or nil})
    end
end

-- Your trades (0.10; roadmap 0.7, item 13): what one cost you (of what you hold from the Deals tab, as Post all and
-- break-even count it, else the last you bought; 0.11.3), what one sold for last and how many of your auctions came back
-- unsold since, each with how long ago, as the sheet's Prices says them (item_facts.own_trades). A line only where there
-- is something to say; amounts for as many as are pointed at, as every line's.
local function ago(t)
    return (time() - t >= history.OLD_DAYS * 86400 and tp.color.trivial or dim)(item_facts.ago_text(t))
end
function BUILD.pm_trades(c, out)
    if not c.auctionable then return end
    local paid, paid_at, _, sold, sold_at, _, back = item_facts.own_trades(c.key, c.item_id)
    if paid then
        tinsert(out, {'You paid', c.coins(paid * c.quantity), ago(paid_at)})
    end
    if sold then
        tinsert(out, {'You sold for', c.coins(sold * c.quantity), ago(sold_at)})
    end
    -- (the try its units are on beside it where the post log knows it: core/tries.lua; the owner, 2026-12-09)
    if back then
        tinsert(out, {'Came back unsold', tostring(back), tries.item_words(tries.item(c.item_id))
            or dim(sold and 'since it last sold' or format('in %d days', own_sales.DAYS))})
    end
end

-- when it sells best, as the sheet's Best time to post answers (our data's hours, else your scans': item_facts.post_hours;
-- the cheapest hours to buy until 0.10, now under Shift)
function BUILD.pm_hours(c, out)
    if not c.auctionable then return end
    local hours = item_facts.post_hours{key = c.key, item_id = c.item_id}
    if hours and hours.from then
        tinsert(out, {'Best time to post', item_facts.run_text(hours.from, hours.to)})
    end
end

function BUILD.pm_upgrade(c, out)
    local share = upgrade.available and upgrade.available() and upgrade.percent({link = c.link})
    if share and share > 0 then
        tinsert(out, {'Upgrade', upgrade.percent_text(share), dim(upgrade.choice_text())})
    end
end

-- Shift: every way it pays, what a disenchant gives, and each source's price
-- Each under the switch of the line it details (0.12.1; a player on CurseForge, 2026-12-04: "it still shows alot of
-- stuff in the tooltip, even tho i disabled it everywhere ... thats if im holding shift"): every way and what a disenchant
-- gives under Ways it pays (c.ways is empty with it off), what is listed now and your scans' price under Usual, the
-- cheapest hours under Best time to post. With every line off, Shift adds none.
local function detail_lines(c, out)
    if #c.ways > 1 then
        for _, way in ipairs(c.ways) do
            tinsert(out, {'  ' .. outcomes.WAY_WORDS[way.kind], c.coins(way.amount), way.short and dim(format('Enchanting %d', way.short)) or nil})
        end
    end
    for _, way in ipairs(c.ways) do
        if way.de then
            for _, material in ipairs(way.de.materials) do
                tinsert(out, {format('  %d%% %s', tp.round(100 * material.chance), info.display_name(material.item_id, true) or ('item:' .. material.item_id)),
                    material.each and c.coins(material.each) or dim('no price'), dim(format('×%s', material.count))})
            end
            if way.short then
                tinsert(out, {'  Needs', format('Enchanting %d', way.short)})
            elseif not way.de.confirmed then
                tinsert(out, {'  Chances', dim('Classic\'s, not yet confirmed')})
            end
        end
    end
    local usual = on(c.settings, 'pm_value')
    local now = usual and market.item(c.key, c.item_id)
    if now and now.market then tinsert(out, {'Listed now', c.coins(now.market * c.quantity), dim(format('%d listed', now.units or 0))}) end
    if c.auctionable and on(c.settings, 'pm_hours') then
        local cheap, under = item_facts.buy_hours{key = c.key, item_id = c.item_id}
        if cheap then tinsert(out, {'Cheapest to buy', cheap, dim(format('%d%% cheaper', under))}) end
    end
    if usual then
        local own, days = history.value_and_complete_days(c.key)
        if own then tinsert(out, {'Your scans', c.coins(ceil(own) * c.quantity), dim(format('%d days', days or 0))}) end
    end
end

-- The lines for an item: {{label, figure, note}}, the first MAX_LINES of them and, with detail, more after.
-- coins writes an amount; settings are the character's tooltip settings. item_id, item and key are
-- the link's, when the caller has worked them out already.
function M.lines(link, quantity, settings, coins, auctionable, detail, item_id, item, key)
    local out = {}
    item_id = item_id or info.parse_link(link)
    if not item_id then
        return out
    end
    item = item or info.item(item_id)
    key = key or info.link_price_key(link)
    if auctionable == nil then
        auctionable = true
    end
    local c = {item_id = item_id, item = item, key = key, quantity = quantity or 1, auctionable = auctionable, coins = coins, link = link, settings = settings}
    c.ways = on(settings, 'pm_best') and outcomes.ways(item_id, key, c.quantity, auctionable, item) or empty
    for _, line in ipairs(LINES) do
        if on(settings, line[1]) then
            BUILD[line[1]](c, out)
        end
    end
    while #out > MAX_LINES do
        tremove(out)
    end
    if detail then
        detail_lines(c, out)
    end
    return out
end

-- a line's left: its label, and its note after it (a line's note is in its own color)
M.NOTE_GAP = '  '
function M.left_text(line)
    return line[3] and line[3] ~= '' and (line[1] .. NOTE_GAP .. line[3]) or line[1]
end

-- the last item hovered, for the settings page's preview
local last_link
function M.last_link()
    return last_link
end

-- called by upstream's tooltip code (core/tooltip.lua, extend_tooltip), with what it worked out
function M.add(frame, link, quantity, settings, auctionable, item_id, item, key)
    last_link = link
    local shift = IsShiftKeyDown()
    local shown = lines(link, quantity, settings, coins(settings), auctionable, shift, item_id, item, key)
    -- the labels in the label gray, the amounts white (the game's gold labels until 2026-11-26)
    local r, g, b = tp.color.label.enabled()
    local wr, wg, wb = tp.color.tip.text()
    for _, line in ipairs(shown) do
        frame:AddDoubleLine(left_text(line), line[2], r, g, b, wr, wg, wb)
    end
end

function tp.event.LOADED()
    adopt(tp.account_data.tooltip)
end
