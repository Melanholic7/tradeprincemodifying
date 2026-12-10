select(2, ...) 'tp.core.slash'

local tp = require 'tp'
local sell_tab = require 'tp.tabs.sell'
local info = require 'tp.util.info'
local scan = require 'tp.core.scan'
local money = require 'tp.util.money'

-- a setting's state in the chat: on in white, off in gray (green and red are for money made and lost;
-- they were these until 2026-11-26)
function status(enabled)
	return (enabled and tp.color.text.enabled'on' or tp.color.gray'off')
end

-- /prince memory. How much memory Trade Prince uses, and how many items its price history holds
-- (the part that grows over time). Measured only when asked: updating the game's memory figures
-- takes a moment.
function M.memory_report()
    UpdateAddOnMemoryUsage()
    local kilobytes = GetAddOnMemoryUsage('TradePrince') or 0
    local items = 0
    for _ in pairs(tp.faction_data and tp.faction_data.history or empty) do
        items = items + 1
    end
    local text = format('Trade Prince uses %.1f MB of memory; price history for %d items (prices not seen for %d days are forgotten)', kilobytes / 1024, items, require('tp.core.history').FORGET_DAYS)
    local known, _, left, done = info.item_list_progress()
    text = text .. format('; item list %d items', known) .. (done and '' or format(', still checking (%d numbers left)', left))
    -- The game's number includes garbage (tables no longer used, such as each Sniper round's item
    -- list) that Lua frees a little at a time. One full cleanup, only when asked (a short pause),
    -- shows what Trade Prince really keeps.
    if pcall(collectgarbage, 'collect') then
        UpdateAddOnMemoryUsage()
        text = text .. format('. After a cleanup: %.1f MB; the rest was garbage the game frees over time', (GetAddOnMemoryUsage('TradePrince') or 0) / 1024)
    end
    return text
end

-- /prince memory detail: how many entries Trade Prince's main stores hold, to find one that keeps growing
function M.memory_detail()
    local known, seen, deals, markets = require('tp.tabs.deals').memory_counts()
    local cached, today = require('tp.core.history').memory_counts()
    local searches, records = require('tp.tabs.search').memory_counts()
    return {
        format('Deals: %d items known, %d seen last round, %d deals, %d markets read', known, seen, deals, markets),
        format('History: %d usual prices cached, %d items seen today', cached, today),
        format('Search: %d searches kept, %d result rows', searches, records),
        format('Sell tab: listings kept for %d items', require('tp.tabs.sell').memory_counts()),
        format('Tooltips: %d items checked', require('tp.core.tooltip').memory_counts()),
        format('Events: %d listeners, %d running tasks', tp.listener_count(), tp.thread_count()),
    }
end

-- Trade Prince: /prince data <item>. What our data says of one item, by name, link or ID: its market on
-- this house now and usually, and what sells, here and on every EU house (core/market.lua). Without our data,
-- what the player's own scans say (core/price.lua, report).
function M.data_item_report(text)
    local market = require 'tp.core.market'
    local id = tonumber(text) or tonumber(strmatch(text, 'item:(%d+)')) or info.split_ending(text)
    if not id then
        return {'No item called "' .. text .. '" in the item list.'}
    end
    local function price(amount)
        return amount and amount > 0 and money.to_string(ceil(amount), true) or '?'
    end
    local key = id .. ':0'
    local name = (info.item(id) or empty).name or ('item ' .. id)
    local lines = {name .. ':'}
    if not market.data() then
        -- (without our data, the public build: what the player's own scans say, as /prince price says it: it said
        -- "not listed in the data" of every item until 2026-11-29)
        for _, line in ipairs(require('tp.core.price').report(key, id, price)) do
            tinsert(lines, '  ' .. line)
        end
        return lines
    end
    local now = market.item(key, id)
    local usual, days = market.usual(key, id)
    if now or usual then
        tinsert(lines, format('  this house: usual %s (%d %s), market now %s, lowest %s, %d listed', price(usual), days, days == 1 and 'day' or 'days',
            price(now and now.market), price(now and now.lowest), now and now.units or 0))
    else
        tinsert(lines, '  this house: not listed in the data')
    end
    local sales = market.sales(id)
    if sales then
        tinsert(lines, format('  sales (%s, every ending): paid %s on average, %s a day, %d%% of listings sell, %d ended in 14 days',
            sales.where == 'region' and 'all EU houses' or 'this house', price(sales.paid), market.sold_text(sales.sold), tp.round(100 * sales.rate), sales.events))
    else
        tinsert(lines, format('  sales: too few of its listings have ended yet to say (fewer than %d)', market.ENOUGH_EVENTS))
    end
    return lines
end

_G.SLASH_TRADEPRINCE1 = '/prince'
_G.SLASH_TRADEPRINCE2 = '/tradeprince'
function SlashCmdList.TRADEPRINCE(command)
	if not command then return end
	local arguments = tp.tokenize(command)
    local tooltip_settings = tp.account_data.tooltip
    if arguments[1] == 'settings' or arguments[1] == 'config' or arguments[1] == 'options' then
        -- open Options > AddOns > Trade Prince anywhere
        tp.open_settings()
    elseif arguments[1] == 'scale' and tonumber(arguments[2]) then
	    tp.change_window_scale(tonumber(arguments[2]))
	    tp.print('scale ' .. tp.color.blue(floor(tp.account_data.scale * 100 + .5) .. '%') .. ' (70% to 150%)')
    elseif arguments[1] == 'debug' and arguments[2] == 'list' then
        if not info.auction_house_open() then
            tp.print('Open the auction house first.')
        else
            scan.measure_item_list()
        end
    elseif arguments[1] == 'price' then
        -- /prince price <item link or exact name>
        local target = strmatch(command, '^%s*price%s+(.-)%s*$') or ''
        local item_id
        if strfind(target, 'item:', 1, true) then
            item_id = info.parse_link(target)
        elseif target ~= '' then
            -- a typed full name with its ending works too
            item_id, suffix_id = info.split_ending(target), 0
        end
        if not item_id then
            tp.print('Usage: /prince price followed by an item link (Shift-click the item) or its exact name.')
        else
            local item_info = info.item(item_id)
            tp.print('Price data for ' .. (item_info and item_info.link or ('item ' .. item_id)) .. ':')
            local key = strfind(target, 'item:', 1, true) and info.link_price_key(target) or info.price_key(item_id, target)
            for _, line in ipairs(require('tp.core.history').report(key, function(amount) return money.to_string(amount, true) end)) do
                tp.print('  ' .. line)
            end
            -- Trade Prince: which usual price the Sniper goes by (core/price.lua)
            for _, line in ipairs(require('tp.core.price').report(key, item_id, function(amount) return money.to_string(amount, true) end)) do
                tp.print('  ' .. line)
            end
        end
    elseif arguments[1] == 'data' then
        -- Trade Prince: what the prices and sales come from (data_lines), and for an item what they say
        for _, line in ipairs(data_lines()) do
            tp.print(line)
        end
        local name = table.concat(arguments, ' ', 2)
        if name ~= '' then
            for _, line in ipairs(data_item_report(name)) do
                tp.print(line)
            end
        end
    elseif arguments[1] == 'ledger' then
        -- Trade Prince: what the mailbox gave the ledger, and the cut each house took (core/ledger.lua)
        for _, line in ipairs(require('tp.core.ledger').report()) do
            tp.print(line)
        end
    elseif arguments[1] == 'bug' then
        -- Trade Prince: the newest Lua errors and who sent the recent auction house requests (core/bug.lua)
        for _, line in ipairs(require('tp.core.bug').lines()) do
            tp.print(line)
        end
    elseif arguments[1] == 'log' then
        -- Trade Prince: the deal log (tabs/deals/deal_log.lua): what is being kept; log sample: whether
        -- one near miss is read about every twenty seconds (tabs/deals/core.lua, check_near)
        if arguments[2] == 'sample' then
            -- (from what it is now: on by default with our data, off without; tabs/deals/core.lua, near_sample_on)
            tp.account_data.deals_sample = not require('tp.tabs.deals').near_sample_on()
            tp.print('reading near misses for the deal log ' .. status(tp.account_data.deals_sample))
        else
            for _, line in ipairs(require('tp.tabs.deals').deal_log_report()) do
                tp.print(line)
            end
        end
    elseif arguments[1] == 'memory' then
        tp.print(memory_report())
        if arguments[2] == 'detail' then
            for _, line in ipairs(memory_detail()) do
                tp.print(line)
            end
        end
    elseif arguments[1] == 'debug' then
        tp.account_data.debug_timing = not tp.account_data.debug_timing
        tp.print('search timing log ' .. status(tp.account_data.debug_timing) .. (tp.account_data.debug_timing and ': a summary prints in chat after each search' or ''))
    elseif arguments[1] == 'ignore' and arguments[2] == 'owner' then
	    tp.account_data.ignore_owner = not tp.account_data.ignore_owner
        tp.print('ignore owner ' .. status(tp.account_data.ignore_owner))
    elseif arguments[1] == 'action' and arguments[2] == 'shortcuts' then
        tp.account_data.action_shortcuts = not tp.account_data.action_shortcuts
        tp.print('action shortcuts ' .. status(tp.account_data.action_shortcuts))
    elseif arguments[1] == 'post' and arguments[2] == 'bid' then
        -- "on" turned it off, since only unit and stack were known and
        -- the help list showed it like an on/off switch. "on" means per unit (gear is one item per
        -- auction on Forever, so unit and stack are the same there); a word it does not know changes
        -- nothing and lists the choices.
        local choice = ({ on = 'unit', unit = 'unit', stack = 'stack', off = false })[strlower(arguments[3] or '')]
        if choice == nil then
            tp.print('post bid [' .. tp.color.blue(tp.account_data.post_bid or 'off') .. ']: type /prince post bid on, /prince post bid off, /prince post bid unit or /prince post bid stack')
        else
            tp.account_data.post_bid = choice or nil
            sell_tab.apply_bid_layout()
            tp.refresh_settings()
            tp.print('post bid ' .. tp.color.blue(tp.account_data.post_bid or 'off'))
        end
    elseif arguments[1] == 'buy' and arguments[2] == 'confirm' then
        -- the same as the switch in Settings; on or off, or no word to switch it
        local word = strlower(arguments[3] or '')
        if word == 'on' or word == 'off' then
            tp.set_buy_confirm(word == 'on')
        else
            tp.set_buy_confirm(not tp.account_data.buy_confirm)
        end
        tp.print('buy confirm ' .. status(tp.account_data.buy_confirm) .. (tp.account_data.buy_confirm and ': Buy shows the price, a second click on Confirm buys' or ': one click on Buy buys'))
    elseif arguments[1] == 'buy' and arguments[2] == 'quantity' then
        -- default Search buy bar quantity (1 or stack)
        local word = strlower(arguments[3] or '')
        if word == '1' or word == 'one' or word == 'single' then
            tp.set_buy_default('1')
        elseif word == 'stack' or word == 'max' or word == 'full' then
            tp.set_buy_default('stack')
        else
            tp.print('buy quantity [' .. tp.color.blue(tp.account_data.buy_default == 'stack' and 'stack' or '1') .. ']: type /prince buy quantity 1 or /prince buy quantity stack')
            return
        end
        tp.print('buy quantity ' .. tp.color.blue(tp.account_data.buy_default == 'stack' and 'stack' or '1') .. (tp.account_data.buy_default == 'stack' and ': Buy on the Search tab starts at a full stack' or ': Buy on the Search tab starts at 1'))
    elseif arguments[1] == 'right' and arguments[2] == 'click' and arguments[3] == 'post' then
        -- right-click bag item always opens Post
        local word = strlower(arguments[4] or '')
        if word == 'on' or word == 'off' then
            tp.set_right_click_post(word == 'on')
        else
            tp.set_right_click_post(not tp.account_data.right_click_post)
        end
        tp.print('right click post ' .. status(tp.account_data.right_click_post) .. (tp.account_data.right_click_post and ': right-clicking a bag item always opens the Sell tab' or ': right-clicking a bag item uses the current tab'))
    elseif arguments[1] == 'auto' and arguments[2] == 'scan' then
        -- a Full scan when the auction house opens (Settings, Full scan on open; its default: tp.scan_on_open)
        local word = strlower(arguments[3] or '')
        if word == 'on' or word == 'off' then
            tp.set_scan_on_open(word == 'on')
        else
            tp.set_scan_on_open(not tp.scan_on_open())
        end
        tp.print('auto scan ' .. status(tp.scan_on_open()) .. (tp.scan_on_open() and ': starts a Full scan when the auction house opens (if ready)' or ''))
    elseif arguments[1] == 'minimap' then
        -- the minimap button, shown or hidden
        local word = strlower(arguments[2] or '')
        if word == 'on' or word == 'off' then
            tp.set_minimap_button(word == 'on')
        else
            tp.set_minimap_button(tp.account_data.minimap_button == false)
        end
        tp.print('minimap ' .. status(tp.account_data.minimap_button ~= false) .. (tp.account_data.minimap_button ~= false and ': the button on the minimap opens the window' or ''))
    elseif arguments[1] == 'post' and arguments[2] == 'duration' and post_duration_code(arguments[3]) then
        -- Forever: accepts the hours of the auction house's options (e.g. 12, 24, 48)
        tp.account_data.post_duration = post_duration_code(arguments[3])
        tp.refresh_settings()
        tp.print('post duration ' .. tp.color.blue(info.duration_hours(tp.account_data.post_duration) .. 'h'))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'value' then
	    tooltip_settings.value = not tooltip_settings.value
        tp.refresh_settings()
        tp.print('tooltip value ' .. status(tooltip_settings.value))
    elseif arguments[1] == 'tooltip' and (arguments[2] == 'percent' or arguments[2] == 'usually') then
	    tooltip_settings.usually = not tooltip_settings.usually
        tp.refresh_settings()
        tp.print('tooltip percent of usual ' .. status(tooltip_settings.usually))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'sales' then
        -- Trade Prince: the "Sold for" line and "This ending"; core/price.lua
        tooltip_settings.sales = tooltip_settings.sales == false
        tp.refresh_settings()
        tp.print('tooltip sales ' .. status(tooltip_settings.sales))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'crate' then
	    tooltip_settings.crate = not tooltip_settings.crate
        tp.refresh_settings()
        tp.print('tooltip crate ' .. status(tooltip_settings.crate))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'stack' then
        -- full stack prices by default, hold Shift for 1 item
        local word = strlower(arguments[3] or '')
        if word == 'on' or word == 'off' then
            tooltip_settings.stack = word == 'on'
        else
            tooltip_settings.stack = not tooltip_settings.stack
        end
        tp.refresh_settings()
        tp.print('tooltip stack ' .. status(tooltip_settings.stack) .. (tooltip_settings.stack and ': full stack by default, hold Shift for 1 item' or ': 1 item by default, hold Shift for the stack'))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'daily' then
	    tooltip_settings.daily = not tooltip_settings.daily
        tp.refresh_settings()
        tp.print('tooltip daily ' .. status(tooltip_settings.daily))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'merchant' and arguments[3] == 'buy' then
	    tooltip_settings.merchant_buy = not tooltip_settings.merchant_buy
        tp.refresh_settings()
        tp.print('tooltip merchant buy ' .. status(tooltip_settings.merchant_buy))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'merchant' and arguments[3] == 'sell' then
	    tooltip_settings.merchant_sell = not tooltip_settings.merchant_sell
        tp.refresh_settings()
        tp.print('tooltip merchant sell ' .. status(tooltip_settings.merchant_sell))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'disenchant' and arguments[3] == 'value' then
	    tooltip_settings.disenchant_value = not tooltip_settings.disenchant_value
        tp.refresh_settings()
        tp.print('tooltip disenchant value ' .. status(tooltip_settings.disenchant_value))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'disenchant' and arguments[3] == 'distribution' then
	    tooltip_settings.disenchant_distribution = not tooltip_settings.disenchant_distribution
        tp.refresh_settings()
        tp.print('tooltip disenchant distribution ' .. status(tooltip_settings.disenchant_distribution))
    elseif arguments[1] == 'tooltip' and arguments[2] == 'money'  and arguments[3] == 'icons' then
	    tooltip_settings.money_icons = not tooltip_settings.money_icons
        tp.refresh_settings()
        tp.print('tooltip money icons ' .. status(tooltip_settings.money_icons))
    elseif arguments[1] == 'clear' and arguments[2] == 'item' and arguments[3] == 'cache' then
	    tp.clear_item_cache()
    elseif arguments[1] == 'opacity' and tonumber(arguments[2]) then
        tp.set_background_opacity(tonumber(arguments[2]) / 100)
        tp.print('background opacity ' .. tp.color.blue(floor(tp.account_data.background_opacity * 100 + .5) .. '%') .. ' (50% to 100%)')
    elseif arguments[1] == 'clear' and arguments[2] == 'post' then
        tp.clear_post_data()
    elseif arguments[1] == nil and not tp.frame:IsShown() then
        -- Trade Prince: with the window closed, it opens: at the auction house as when the visit began (core/session.lua),
        -- away from it on the tabs that work anywhere (2026-11-30; main.lua, open_window)
        tp.open_window()
	else
        -- (2026-11-29, the public build: without our data the owner's command, log, is left out of the help; it still
        -- works)
        local data = require('tp.core.price').data_active()
		tp.print('Usage:')
        tp.print('- (nothing): open the window, anywhere; away from the auction house the tabs that need it are faded') -- Trade Prince
        tp.print('- settings (open Options > AddOns > Trade Prince; aliases: config, options)')
        tp.print('- bug: for a bug report, the newest Lua errors and which addon sent each recent auction house request') -- Trade Prince
        tp.print('- scale [' .. tp.color.blue(tp.account_data.scale) .. ']')
        tp.print(data and '- data [item]: where prices and sales come from (Trade Prince data, your Full scans), and what they say of an item'
            or '- data [item]: what your scans have learned, and what they say of an item') -- Trade Prince
        tp.print('- ledger: what your mailbox gave the ledger, and the cut each auction house took') -- Trade Prince
        -- (post full scan, a switch nothing read, went on 2026-12-03, the words audit)
		tp.print('- ignore owner [' .. status(tp.account_data.ignore_owner) .. ']: listings alike are one row in Search, whoever sells them')
        tp.print('- action shortcuts [' .. status(tp.account_data.action_shortcuts) .. ']: Alt-click on a row buys, bids or cancels it')
        tp.print('- post bid [' .. tp.color.blue(tp.account_data.post_bid or 'off') .. '] (on, off, unit or stack)')
        tp.print('- buy confirm [' .. status(tp.account_data.buy_confirm) .. ']')
        tp.print('- buy quantity [' .. tp.color.blue(tp.account_data.buy_default == 'stack' and 'stack' or '1') .. '] (1 or stack)')
        tp.print('- right click post [' .. status(tp.account_data.right_click_post) .. ']')
        tp.print('- auto scan [' .. status(tp.scan_on_open()) .. ']')
        tp.print('- minimap [' .. status(tp.account_data.minimap_button ~= false) .. ']')
        tp.print('- post duration [' .. tp.color.blue(info.duration_hours(tp.account_data.post_duration) .. 'h') .. ']')
        tp.print('- opacity [' .. tp.color.blue(floor(tp.account_data.background_opacity * 100 + .5) .. '%') .. ']')
		tp.print('- tooltip value [' .. status(tooltip_settings.value) .. ']')
		tp.print('- tooltip percent [' .. status(tooltip_settings.usually) .. ']')
		tp.print('- tooltip daily [' .. status(tooltip_settings.daily) .. ']')
		tp.print('- tooltip crate [' .. status(tooltip_settings.crate) .. ']')
        tp.print('- tooltip sales [' .. status(tooltip_settings.sales ~= false) .. ']: what buyers paid and the share that sells') -- Trade Prince
		tp.print('- tooltip stack [' .. status(tooltip_settings.stack) .. ']')
		tp.print('- tooltip merchant buy [' .. status(tooltip_settings.merchant_buy) .. ']')
		tp.print('- tooltip merchant sell [' .. status(tooltip_settings.merchant_sell) .. ']')
		tp.print('- tooltip disenchant value [' .. status(tooltip_settings.disenchant_value) .. ']')
		tp.print('- tooltip disenchant distribution [' .. status(tooltip_settings.disenchant_distribution) .. ']')
        tp.print('- tooltip money icons [' .. status(tooltip_settings.money_icons) .. ']')
		tp.print('- clear item cache')
		tp.print('- debug [' .. status(tp.account_data.debug_timing) .. '] (search timing log)')
		tp.print('- debug list (times the item list of the whole auction house)')
		tp.print('- memory (how much memory Trade Prince uses)')
        if data then
            tp.print('- log (what the deal log is keeping); log sample [' .. status(require('tp.tabs.deals').near_sample_on()) .. '] (reads a near miss now and then)')
        end
		tp.print('- price <item> (what Trade Prince has recorded for an item)')
        tp.print('- clear post')
    end
end

function post_duration_code(hours)
    for code = 1, 3 do
        if tostring(info.duration_hours(code)) == hours then
            return code
        end
    end
end

-- /prince data's lines: what our data is (core/market.lua; nothing without it), what the player's own scans have
-- priced (2026-11-29) and what their Full scans have learned of what sells (2026-11-26): without our data, all it
-- says.
function M.data_lines()
    local lines = {}
    for _, line in ipairs(require('tp.core.market').status_lines()) do
        tinsert(lines, line)
    end
    -- (TradeSkillMaster's, when it is loaded: decision 23, 2026-12-02)
    for _, line in ipairs(require('tp.core.tsm').status_lines()) do
        tinsert(lines, line)
    end
    tinsert(lines, require('tp.core.history').status_line())
    tinsert(lines, require('tp.core.scan_sales').status_line())
    return lines
end
