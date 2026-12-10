select(2, ...) 'tp.tabs.deals'

local tp = require 'tp'
local money = require 'tp.util.money'
local sort_util = require 'tp.util.sort'
local gui = require 'tp.gui'
local auction_listing = require 'tp.gui.auction_listing'
local buy_bar = require 'tp.gui.buy_bar'
local search_tab = require 'tp.tabs.search'
local history = require 'tp.core.history'
local market = require 'tp.core.market' -- Trade Prince: our own market data
local price = require 'tp.core.price'
local results = require 'tp.core.results' -- Trade Prince: the tags' words and colors
local outcomes = require 'tp.core.outcomes' -- Trade Prince: disenchanting, in the Outcomes line
local own_sales = require 'tp.core.own_sales' -- Trade Prince: the player's own sell-through, in words
local deposits = require 'tp.core.deposits' -- Trade Prince: the deposits a profit counts, in words
local scan = require 'tp.core.scan'
local item_facts = require 'tp.core.item_facts' -- Trade Prince 0.10: what is known of an item, once for every place
local ledger = require 'tp.core.ledger' -- Trade Prince: the cut your own sales at Blackwater showed
local deal_rule = require 'tp.core.deal_rule' -- Trade Prince: the Deals rule (its lots, its days of history)
local sheet = require 'tp.gui.sheet' -- Trade Prince 0.10: the sheet beside the table (gui/sheet.lua)
local post_price = require 'tp.core.post_price' -- Trade Prince 0.12.0: the rule's words, 2% under the cheapest or what buyers pay
local said = item_facts.said
local per_day, where_words = item_facts.per_day, item_facts.where_words

-- the Sniper tab, from the approved mockup: Start / Stop and the round status on the
-- left, the deal rule on the right, the deals in a table with the buy bar under it.
-- Trade Prince (0.6.2): figures between the two rows of controls and the table (figures_row); four
-- since 2026-11-26.

frame = CreateFrame('Frame', nil, tp.frame)
frame:SetAllPoints(tp.frame.body)
frame:SetScript('OnUpdate', function() update() end)
frame:Hide()

frame.listing = gui.panel(frame)
-- (the design: two rows of controls, no third.) Trade Prince (0.6.2; the owner, 2026-11-25: "the table
-- doesn't always have to take up the full space of each page"): the table gives its top to the
-- figures (figures_row, below) while they show, and the side panel and the buy bar inside it go with it.
-- Its top is the figures' toggle's (figures_toggle, below: expanded or compact since 2026-12-02).
frame.listing:SetPoint('BOTTOMRIGHT', tp.frame.content, 'BOTTOMRIGHT', 0, 0)

frame.listing.list = CreateFrame('Frame', nil, frame.listing)
-- exported for the gamepad: A on a deal moves the focus to the buy bar (gamepad.lua)
M.deals_list = frame.listing.list
frame.listing.list:SetPoint('TOPLEFT', 0, 0)
frame.listing.list:SetPoint('BOTTOMRIGHT', 0, 0)

local ago = item_facts.ago

-- the mark of a value that is not known, one for every table (gui.MISSING, the shared one, once it is there;
-- until then a dash in the note gray, as it will be): it was '---' in For sale now and '?' in Your scans
MISSING = gui.MISSING or tp.color.gray('-')

-- an amount with its coin icons
function coins(amount)
    return money.to_string(amount, true)
end


-- (in at most two coins while the table is narrow, the side panel open beside it: auction_listing.money_text)
local function price_text(record, amount, over)
    if record.deal_gone then
        -- a deal that is gone: gray numbers, coin letters still in their colors
        return listing.narrow and money.to_short(amount, tp.color.label.disabled) or money.to_string(amount, true, nil, tp.color.label.disabled)
    elseif over then
        -- more than the player's gold, in the caution color (2026-11-30: Forever Profiteer's buy bar cuts a quantity
        -- to the gold; ours greyed Buy out, but Deals listed and named such deals as any other)
        return listing.narrow and money.to_short(amount, tp.color.orange) or money.to_string(amount, true, nil, tp.color.orange)
    end
    return listing.narrow and money.to_short(amount) or coins(amount)
end

-- the price a deal was judged against: what a vendor pays, today's market, or the usual price (shown
-- only when it rests on enough history, as before)
function M.compared_price(record)
    if record.deal_reason == 'vendor' then
        return record.deal_vendor
    elseif record.deal_reason == 'market' then
        return record.deal_market
    elseif record.deal_reason == 'disenchant' then -- Trade Prince: what its materials bring (step 2)
        local de = outcomes.disenchant(record.item_id)
        return de and de.value
    elseif record.deal_reason == 'blackwater' then -- Trade Prince: what it sells for at Blackwater
        local _, _, counted = blackwater_counted(record)
        return counted -- the price counted, not the one asked there
    end
    return record.deal_usual
end

-- Trade Prince: the verdict as a word in its color: Good in green, Maybe in orange, Skip in red
VERDICT_WORDS = results.TAG_WORDS
M.verdict_tag = results.tag_text

-- the one line of Trust of a deal as sure as can be: under vendor price (core.lua, assess: 100)
local SURE_LINES = {vendor = 'A vendor always pays this.'}

-- Trade Prince (the final critique, from DaylightUI's approach: color the sign, the word or the amount, not the
-- sentence; the Trust block was one green or orange paragraph): a sentence's words in the label gray and its
-- numbers ("88", "51%", "8.5", "1,234") white. A stop or a comma after a number stays the sentence's. Made when
-- the side panel is filled, never per frame.
function M.figures_text(text)
    local label, white = tp.color.label.enabled, tp.color.text.enabled
    local out, at = {}, 1
    for first, number, after in string.gmatch(text, '()(%d[%d%.,]*%%?)()') do
        local tail = strmatch(number, '[%.,]+$')
        if tail then
            number, after = strsub(number, 1, #number - #tail), after - #tail
        end
        if first > at then
            tinsert(out, label(strsub(text, at, first - 1)))
        end
        tinsert(out, white(number))
        at = after
    end
    if at <= #text then
        tinsert(out, label(strsub(text, at)))
    end
    return table.concat(out)
end

-- a text's first sentence and the rest ("Chance in two days: 88 in 100." and "60% of its 300 ended listings sell, 8 a
-- day."): one fact a line in the Trust block; the rest nil for one sentence
function M.sentences(text)
    local first, rest = strmatch(text, '^(.-%.) (.+)$')
    return first or text, rest
end

-- Why a Skip that does not pay is a Skip (2026-11-26, the final critique: "Skip" in red beside "+3s 15c" in
-- green said no more): its profit, at the lot the buy bar starts at, is under Min profit, or it loses money.
-- In orange, the amount in its coins. nil when there is no profit to judge.
function M.min_profit_reason(record, profit)
    if not profit then
        return
    end
    local orange = tp.color.orange
    local _, least = deal_rule.settings()
    local made = deal_rule.lot_profit(record, profit)
    if made < 0 then
        return orange('A loss at this price, after the cut.')
    end
    return orange('Under your Min profit (') .. coins(least or 0) .. orange(').')
end


-- The sum under the verdict (2026-12-02; the owner, of a Blackwater deal's paragraph "Listed at Blackwater for 22s 13c,
-- less its cut ...": "give more insight to the user as to where certain data points come from, i.e. show that where this
-- 22s 13c price is from like note that it's the 7 day average ... otherwise it's too black box"): what the profit is made
-- of, a line each, and in each line's tooltip where its figure comes from. {name, value, tip = {title, lines}, total = true
-- for the profit} each; nil where there is nothing to add up (no price, no profit, an item that is not selling).
-- The lines add up to the profit: a resale's cut is what is left of the price posted after the profit, the price paid
-- and the deposits (core.lua, resale_of: the cut and the deposits are taken off together and rounded down once).

-- the cut of a house, in a tooltip: what it keeps, and what that rests on (the player's own sales there, once enough)
local function cut_tip(house)
    local learned, sales = ledger.cut(house)
    return {'Its cut', said(
        format('The %s keeps %s of a sale.', outcomes.house_words(house), outcomes.cut_text(house)),
        learned and format('As your own %d sales there showed.', sales)
            or house == 'neutral' and format('Taken as %s until your own sales there show it.', outcomes.cut_text(house)) or nil)}
end

-- the sum's line of a price posted at each house (0.10.1: "Post at" and "Post at Blackwater" until then)
NORMAL_POST, BLACKWATER_POST = 'Post at ' .. outcomes.house_words('faction'), 'Post at ' .. outcomes.house_words('neutral')
-- where a Blackwater deal's price comes from (core.lua, blackwater_counted), in a tooltip, in the normal house's words
-- (sum_rows): the one price to post at (core/post_price.lua) there: 2% under its cheapest in our data (how 'cheapest'),
-- standing there 2% under the next listing up just read ('next', live), 2% under what buyers pay there where that is
-- lower (rule 'cap'), else 2% under what buyers pay there ('paid'). Until 0.11.2 it was the lowest of what is usually
-- asked there, its cheapest and the other faction's house (market.blackwater); in 0.11.2 what buyers paid capped by the
-- cheapest.
-- (the words where what buyers pay held a price down, where: what 2% under would have been under)
local function capped_words(where, paid_words)
    return gsub(post_price.paid_words(), '^%l', strupper) .. ', the most Trade Prince asks: ' .. post_price.under_words() .. ' '
        .. where .. ' is higher.' .. paid_words
end
local function blackwater_tip(there, counted, how, rule)
    local title = BLACKWATER_POST .. ': ' .. coins(counted)
    if not there then
        return {title, said('What it is counted to sell for at Blackwater.')}
    end
    local scans = there.where == 'scans'
    local from = gui.note(scans and 'From your Full scans at Blackwater: listings gone between two of them.'
        or 'From the Trade Prince data, ' .. market.age_text(market.age(), true) .. ' old.')
    local paid_words = ' Buyers pay ' .. coins(there.paid or counted) .. ' there.'
    if rule == 'cap' and (how == 'next' or how == 'cheapest') then
        return {title, said(capped_words(how == 'next' and 'the next listing up there' or 'the cheapest listed there', paid_words), from)}
    elseif how == 'next' then
        return {title, said(post_price.under_words() .. ' the next listing up there, read just now (yours left out): it sells first.' .. paid_words, from)}
    elseif how == 'cheapest' then
        return {title, said(post_price.under_words() .. ' the cheapest listed there in the Trade Prince data\'s latest hour (a few far under the rest, bait, skipped): it sells first.'
            .. paid_words, from)}
    end
    return {title, said('Nobody else lists it there: ' .. post_price.paid_words() .. ' for it at the Blackwater AH, what one of its sales there was listed at on a usual day of the last 14.', from)}
end

-- the sum's line of the deposits expected to be lost at a house (core/deposits.lua, expected_loss's three values), or
-- nothing under a copper
local function deposit_row(rows, lost, deposit, failed)
    if lost >= 1 then
        tinsert(rows, {'Deposits lost', signed_money(-lost), tip = {'Deposits lost', said(
            'The deposits of the postings expected not to sell, ' .. deposits.run_out_text(failed) .. ' (' .. coins(deposit) .. ' each).')}})
    end
end

-- The verdict's line after its price: the deposits counted as lost, where they come to a silver or more (expected_loss's
-- three values), else nothing. A profit is after the deposits of the postings expected not to sell, for an item whose
-- deposit the Sell tab has shown (core/deposits.lua), at the house it is sold at.
local function lost_words(lost, deposit, failed)
    if lost < 100 then
        return ''
    end
    local words = tp.color.text.enabled -- (the verdict line's sentences: verdict_parts)
    return words(' The profit counts ') .. coins(lost) .. words(' of deposits as lost, ' .. deposits.run_out_text(failed) .. ' (') .. coins(deposit)
        .. words(' each).')
end

function M.sum_rows(record, profit, basis, resale)
    local each = ceil(record.unit_buyout_price or 0)
    if each <= 0 or not profit then
        return
    end
    local key, id = record.price_key or record.item_key, record.item_id
    local rows = {}
    local net = profit + each
    local buy = {'Buy', signed_money(-each), tip = {'Buy', said('What one costs now, at this row\'s price, at the ' .. outcomes.house_words(outcomes.open_house()) .. ' you are at.')}}
    local function profit_line(after)
        return {'Profit each', signed_money(profit), total = true, tip = {'Profit each', said(
            format('What one brings %s, %s, less what it costs, %s.', after, coins(net), coins(each)),
            'The verdict and Min profit go by it; Trust says how surely it comes.')}}
    end
    if record.deal_reason == 'vendor' then
        tinsert(rows, {'A vendor pays', coins(net), tip = {'A vendor pays', said('What any vendor pays for one: the game\'s own price. No cut, no deposit, sold at once.')}})
        tinsert(rows, buy)
        tinsert(rows, profit_line('from a vendor'))
    elseif basis == 'blackwater' then
        -- (after its cut and its deposits there, as a resale here: core.lua, blackwater_counted; 0.11.2)
        local _, there, _, how, rule = blackwater_counted(record)
        local lost, deposit, failed = deposits.expected_loss(id .. ':0', id, 'neutral', there and there.rate or false)
        tinsert(rows, {BLACKWATER_POST, coins(resale), tip = blackwater_tip(there, resale, how, rule)})
        tinsert(rows, {'Its cut, ' .. outcomes.cut_text('neutral'), signed_money(-(resale - lost - net)), tip = cut_tip('neutral')})
        deposit_row(rows, lost, deposit, failed)
        tinsert(rows, buy)
        tinsert(rows, profit_line(lost >= 1 and 'at the Blackwater AH after its cut and the deposits' or 'at the Blackwater AH after its cut'))
    elseif basis == 'disenchant' then
        local de = outcomes.disenchant(id)
        tinsert(rows, {'Materials bring', coins(resale), tip = {'Materials bring', said(
            'What disenchanting one brings: each material\'s chance, times how many, times what it sells for at the normal AH, after its cut.',
            de and not de.confirmed and gui.note('Its chances are Classic\'s, not yet confirmed by your own disenchants.') or nil)}})
        tinsert(rows, buy)
        tinsert(rows, profit_line('disenchanted'))
    elseif basis == 'paid' or basis == 'next' or basis == 'cheapest' then
        local lost, deposit, failed = deposits.expected_loss(key, id, 'faction')
        local sales = price.sales_of(key, id)
        -- (carried there from Blackwater, the cheapest there in our data: core.lua, resale_of)
        local carried = basis == 'cheapest'
        local paid_words = ' Buyers pay ' .. coins(price.paid(key, id) or resale) .. '.'
        local under = post_price.under_words()
        tinsert(rows, {NORMAL_POST, coins(resale), tip = {NORMAL_POST .. ': ' .. coins(resale), said(
            basis ~= 'paid' and select(4, resale_of(record)) == 'cap' and capped_words(carried and 'the cheapest listed there' or 'the next listing up', paid_words)
                or carried and (under .. ' the cheapest listed there in the Trade Prince data\'s latest hour (a few far under the rest, bait, skipped): it sells first.' .. paid_words)
                or basis == 'next' and (under .. ' the next listing up (yours left out; for a lot, past what it buys): it sells first.' .. paid_words)
                or ('Nobody else lists it: ' .. post_price.paid_words() .. ' for it at the normal AH, what one of its sales was listed at on a usual day of the last 14, or of the last 3 when lower. From ' .. where_words(sales) .. '.'),
            carried and gui.note('From the Trade Prince data, ' .. market.age_text(market.age(), true) .. ' old.') or nil)}})
        tinsert(rows, {'Its cut, ' .. outcomes.cut_text('faction'), signed_money(-(resale - lost - net)), tip = cut_tip('faction')})
        deposit_row(rows, lost, deposit, failed)
        tinsert(rows, buy)
        tinsert(rows, profit_line(lost >= 1 and 'after the cut and the deposits' or 'after the cut'))
    else
        return
    end
    -- the lot Buy starts at (core/deal_rule.lua, set_lot), or a piece of gear's auctions at this price: said on Profit
    -- each's mouse over; a lot bought at once leads the verdict's line with its total, "+93s 96c for 18" (rows.lot,
    -- rows.lot_total; 0.10: a line of the sum, "18 at once", said it until then)
    local lot = deal_units(record)
    if lot > 1 then
        local at_once = (record.deal_lot or record.commodity) and true or false
        local lines = rows[#rows].tip[2]
        if at_once then
            rows.lot, rows.lot_total = lot, deal_total(record, profit)
            tinsert(lines, format('Buy takes %d, %s in all: every one listed at a deal price, up to what sells here in %d days (%s a day).', lot,
                coins(rows.lot_total), deal_rule.LOT_DAYS, per_day(price.sold_per_day(key, id) or 0)))
            tinsert(lines, gui.note('Min profit counts this total; the dearer ones of the lot bring less than the first.'))
        else
            tinsert(lines, format('%d auctions at this price, one click each; each makes Min profit on its own.', lot))
        end
    end
    return rows
end

-- A doubt of Trust in a few words, for its line in the panel (2026-12-02): the sentence (doubt_text) is its tooltip
DOUBT_SHORT = {few = 'Few sales', recent = 'Not cheap on this house',
    yours = 'Yours sell slowly', stale = 'Old prices', unconfirmed = 'Chances not confirmed', swing = 'Price swings',
    seldom = 'Seldom listed', neutral_unseen = 'None at Blackwater today', thin = 'Thin profit'}

-- The verdict for the panel, in parts (2026-11-23, the owner on the old run-on text: "it's a mess"):
--   word     the verdict in its color; nil when there is none
--   profit   the profit in copper, shown beside the word; nil when no profit is known
--   basis    one sentence on what the profit rests on, or what to do to get it
--   reason   why it is not Good, in orange: the one thing that takes the most; nil for a Good one
--   trust_head, trust_lines   the Trust number with its word, and what it is made of, a line each
--   sum      what the profit is made of, a line each (sum_rows; 2026-12-02): the panel shows it in place of basis
--   trust_rows, trust_score   Trust's lines short, each with its sentence in a tooltip, and the number (2026-12-02)
--   note     in place of all of these when there is no verdict but something to say (too few of its
--            listings ended yet, or no sale figures at all)
-- nil when there is nothing to say.
-- (a Skip for not selling, in words, by its key's own ended listings: gear with an ending its ending's; 2026-11-30)
local function unsold_text(record)
    local sales = price.sales_of(record.price_key or record.item_key, record.item_id)
    if sales then
        return format('Not selling now: 0 of its %d ended listings sold.', tp.round(sales.events or 0))
    end
    return 'Not selling now: 0 sold a day.'
end
function M.verdict_parts(record)
    local verdict, profit, basis, resale, why = deal_verdict(record)
    -- (the sentences in white, as the design's; the reason in orange then stands apart from the gray labels)
    local label, orange = tp.color.text.enabled, tp.color.orange
    if not verdict then
        -- say why there is no tag: too few of its listings have ended yet to say what sells (our data
        -- began on 2026-11-25), by its own key (gear with an ending its ending's, since 2026-11-30)
        if price.sales_known() and price.sold_per_day(record.price_key or record.item_key, record.item_id) == nil then
            -- (the notes in the note gray, as every note that says something: the dimmest is for what cannot
            -- be used or is gone, 2026-11-26)
            return {note = tp.color.gray('No verdict yet: too few of its listings have ended to say what sells'
                .. (price.data_active() and '. The data grows by the hour.'
                    or price.tsm_active() and ', and TradeSkillMaster has none of its sales. Each pair of Full scans adds to it.'
                    or '. Each pair of Full scans adds to it.'))}
        elseif not price.sales_known() then
            -- (2026-11-26: without our data, until two Full scans have been compared: core/scan_sales.lua)
            return {note = tp.color.gray('No verdict yet: two Full scans 15 minutes to 2 hours apart show what sells, which Good, Maybe and Skip go by.')}
        end
        return
    end
    local parts = {verdict = verdict, word = verdict_tag(verdict), profit = profit}
    -- it pays, whatever the verdict: a Skip without a reason is one that does not (core.lua, deal_verdict)
    local pays = verdict ~= 'skip' or (why ~= nil and why ~= 'unsold')
    if record.deal_reason == 'vendor' then
        parts.profit = record.deal_profit
        parts.basis = label('A vendor pays more than it costs.')
    elseif not profit and why ~= 'unsold' then
        parts.basis = label('No sale price recorded for it yet.')
    elseif basis == 'disenchant' then -- Trade Prince (step 2): what disenchanting it brings
        parts.basis = label('Its materials bring ') .. coins(resale) .. label(' after the cut.')
    elseif basis == 'blackwater' then -- Trade Prince: carried to Blackwater and sold there
        -- the price the profit is counted at, and which it is (core.lua, blackwater_counted), in the normal house's words
        -- below: what buyers pay there, carried there under its cheapest in our data, or standing there under the next
        -- listing up just read; then how many sell there a day, which is as many as are worth carrying
        local _, there, _, how, rule = blackwater_counted(record)
        -- (the cut your own sales there showed, once enough did: core/ledger.lua, cut)
        local learned, sales = ledger.cut('neutral')
        local cut = label(learned and format(', less its cut (%s, as your %d sales there show).', outcomes.cut_text('neutral'), sales)
            or format(', less its cut (taken as %s until your sales there show it).', outcomes.cut_text('neutral')))
        if rule == 'cap' and (how == 'next' or how == 'cheapest') then
            parts.basis = label('Post at ') .. coins(resale) .. label(', ' .. post_price.paid_words() .. ' at Blackwater') .. cut
        elseif how == 'next' then
            -- (standing there, the next listing up just read: core.lua, blackwater_counted)
            parts.basis = label('Post at ') .. coins(resale) .. label(', ' .. post_price.under_words() .. ' the next listing at Blackwater') .. cut
        elseif how == 'cheapest' then
            parts.basis = label('Post at ') .. coins(resale) .. label(', ' .. post_price.under_words() .. ' the cheapest at Blackwater') .. cut
        elseif there and there.where == 'scans' then
            -- (by the player's own Full scans there: price.blackwater)
            parts.basis = label('Post at ') .. coins(resale) .. label(', ' .. post_price.under_words() .. ' what buyers paid at Blackwater in your Full scans there') .. cut
        else
            parts.basis = label('Post at ') .. coins(resale) .. label(', ' .. post_price.paid_words() .. ' at Blackwater') .. cut
        end
        parts.basis = parts.basis .. lost_words(deposits.expected_loss(record.item_id .. ':0', record.item_id, 'neutral', there and there.rate or false))
        if there and why ~= 'neutral' and why ~= 'few' then
            parts.basis = parts.basis .. label(format(' About %s sell there a day: more than that will sit.', per_day(there.sold)))
        end
    elseif why == 'unsold' then
        parts.profit = nil
        parts.basis = label(unsold_text(record))
    elseif not pays then
        -- what holds the resale price down: what buyers pay, or a cheaper listing in the way
        local under = post_price.under_words()
        local capped = basis ~= 'paid' and select(4, resale_of(record)) == 'cap'
        parts.basis = label((basis == 'paid' or capped) and (gsub(post_price.paid_words(), '^%l', strupper) .. ' is ')
            or basis == 'cheapest' and (under .. ' the cheapest at the ' .. outcomes.house_words('faction') .. ' is ')
            or under .. ' the next listing is ') .. coins(resale) .. label(', before the cut.')
    else
        -- the price to post at to get the profit (how well it sells is in the Trust rows).
        -- Nothing about how many to buy: the sales a day are early figures, not a promise (deal_verdict).
        -- (carried there from Blackwater, under the cheapest at the normal house in our data: resale_of)
        local under = post_price.under_words()
        local capped = basis ~= 'paid' and select(4, resale_of(record)) == 'cap'
        parts.basis = label('Post at ') .. coins(resale)
            .. label((basis == 'paid' or capped) and (', ' .. post_price.paid_words() .. '.')
                or basis == 'cheapest' and (', ' .. under .. ' the cheapest at the ' .. outcomes.house_words('faction') .. '.')
                or ', ' .. under .. ' the next listing.')
        parts.basis = parts.basis .. lost_words(deposits.expected_loss(record.price_key or record.item_key, record.item_id, 'faction'))
    end
    -- Trade Prince: a trade good's lot, which the minimum profit is checked on (core/deal_rule.lua, set_lot): the
    -- profit beside the word is one unit's, this is the lot's. Gear's auctions at its price (2026-11-27,
    -- deal_units): one a click, each making Min profit on its own.
    local lot = deal_units(record)
    if lot > 1 and parts.profit and parts.basis then
        if record.deal_lot or record.commodity then
            parts.basis = parts.basis .. label(format(' Buy starts at %d of them: ', lot)) .. signed_money(deal_total(record, parts.profit))
                .. label(' in all, which is what Min profit counts.')
        else
            parts.basis = parts.basis .. label(format(' %d at this price: ', lot)) .. signed_money(deal_total(record, parts.profit))
                .. label(' in all, one click each.')
        end
    end
    -- what the profit is made of, a line each (the panel's, in place of basis)
    if parts.profit and why ~= 'unsold' then
        parts.sum = sum_rows(record, parts.profit, basis, resale)
    end
    -- a Skip that does not pay says why, whatever way it was judged (resale, disenchant, Blackwater): under
    -- the tag, in orange (the Trust block has nothing to explain then)
    if not pays and why ~= 'unsold' then
        parts.reason = min_profit_reason(record, profit)
    end
    -- The Trust number and what it is made of, for the panel's Trust section (the owner, 2026-11-24:
    -- "an explanation of the trust in the sidebar"; the idea of a list of plus and minus lines is
    -- Forever Profiteer's, every line here is what this number counts): first how surely it sells,
    -- green with a plus from where that alone would make it Good, else orange with a minus; then a
    -- line for each doubt, orange with a minus and what it takes off the number; then (2026-11-26) the
    -- expected profit, Trust in 100 of the profit, which the table orders each verdict by, and when the
    -- profit is thin, so: thin counts there, not in Trust (core.lua, DOUBTS).
    -- (2026-11-26, the final critique: one fact a line, and only the sign in its color, + green or - orange, with
    -- what a doubt takes, "(-12%)"; the words in the label gray, the numbers white: figures_text)
    local sure = SURE_LINES[record.deal_reason]
    local trust = pays and not sure and profit and deal_trust(record)
    if trust then
        local lines, rows = {}, {}
        local enough = trust.sells * 100 >= TRUST_BUY
        local first, rest = sentences(sells_text(record, trust))
        local sign = enough and tp.color.green('+ ') or orange('- ')
        tinsert(lines, sign .. figures_text(first))
        if rest then
            tinsert(lines, figures_text(rest))
        end
        if trust.place then
            tinsert(lines, figures_text(place_text(trust)))
        end
        -- (the short lines: how surely it sells, its sentences in its tooltip. "Chance in two days" since 0.11.3, its number the
        -- value, as Expected profit's: "Sells 58 in 100 within two days" until then, under the item's Prices where Sells is
        -- the share of its listings that sell, "Sells 30%", as the tooltip and a price you set say it: two numbers, one word.
        -- The owner, 2026-12-07: "make sure we have core definitions of what constitutes each value ... labels, etc.")
        local share = tp.round(100 * trust.sells)
        tinsert(rows, {sign .. CHANCE_WORDS, format('%d in 100', share), tip = {format('%s: %d in 100', CHANCE_WORDS, share),
            said(figures_text(first), rest and figures_text(rest) or nil, trust.place and figures_text(place_text(trust)) or nil)}})
        for _, line in ipairs(trust.doubts) do
            local takes = format('-%d%%', tp.round(100 * (1 - line.share)))
            tinsert(lines, orange('- ') .. doubt_text(record, line.kind, line, basis) .. orange(' (' .. takes .. ')'))
            local short = DOUBT_SHORT[line.kind] or line.kind
            tinsert(rows, {orange('- ') .. short, orange(takes), tip = {short, said(doubt_text(record, line.kind, line, basis),
                gui.note(format('It takes %s off the number.', takes)))}})
            if line.kind == why then
                parts.reason = doubt_text(record, line.kind, line, basis, orange)
            end
        end
        -- (when how it sells takes more than any doubt, that is the reason: 'rate', 'neutral', 'materials')
        if why and not parts.reason then
            parts.reason = doubt_text(record, why, nil, basis, orange)
        end
        tinsert(lines, expected_text(trust.score, profit))
        tinsert(rows, {'Expected profit', coins(expected_profit(trust.score, profit)), tip = {'Expected profit', said(
            figures_text(format('Trust in 100 of the profit: %d in 100 of ', trust.score)) .. coins(profit) .. figures_text('.'),
            'The Deals table orders each verdict\'s deals by it.')}})
        local each = ceil(record.unit_buyout_price or 0)
        if each > 0 and profit < THIN_SHARE * each then
            tinsert(lines, doubt_text(record, 'thin', {a = profit / each}, basis))
            tinsert(rows, {tp.color.orange(DOUBT_SHORT.thin), figures_text(format('%d%% of the price', tp.round(100 * profit / each))),
                tip = {DOUBT_SHORT.thin, said(doubt_text(record, 'thin', {a = profit / each}, basis))}})
        end
        parts.trust_head, parts.trust_lines = verdict_tag(verdict, nil, trust.word .. ' ' .. trust.score), lines
        parts.trust_rows, parts.trust_score = rows, trust.score
    elseif sure then
        parts.trust_head, parts.trust_lines = verdict_tag('buy', nil, VERDICT_WORDS.buy .. ' 100'), {tp.color.green('+ ') .. figures_text(sure)}
        parts.trust_rows, parts.trust_score = {{tp.color.green('+ ') .. sure, '', tip = {'Trust 100', said('A vendor buys it for more than it costs: it cannot fail to pay.')}}}, 100
    end
    return parts
end

-- how many of a Blackwater item's listings have ended there, in words, with the verb that goes with them:
-- "None", "have"; "Only 3", "have"
local function ended_count(there)
    local events = there and there.events or 0
    if events <= 0 then
        return 'None', 'have'
    end
    return 'Only ' .. tp.round(events), tp.round(events) == 1 and 'has' or 'have'
end

-- how surely a deal sells, as the first line of its Trust: what the number starts from, and from what
-- (core/outcomes.lua, sells_share): the chance in 100 within two days (the whole lot's, when it is one), then the
-- share of its listings that sell (the item's Sells), the ended listings it rests on and the sales a day. A share
-- resting on few is counted as drawn toward 40% (or TradeSkillMaster's), and says so.
CHANCE_WORDS = 'Chance in two days'
function M.sells_text(record, trust)
    local share = tp.round(100 * trust.sells)
    if trust.basis == 'disenchant' then
        return format('%s: %d in 100, by how its materials sell.', CHANCE_WORDS, share)
    end
    local rate, events, sold, where, prior
    if trust.basis == 'blackwater' then
        local _, there = outcomes.blackwater_each(record.item_id)
        if not (there and there.rate) then
            return format('%s: %d in 100. %s of its listings at Blackwater %s ended: too few to say whether it sells there.',
                CHANCE_WORDS, share, ended_count(there))
        end
        rate, events, sold, where = there.rate, there.events, there.sold, ' at Blackwater'
    else
        local key = record.price_key or record.item_key
        rate, events, sold = price.sale_rate(key, record.item_id), price.sale_events(key, record.item_id), price.sold_per_day(key, record.item_id)
        -- (drawn toward TSM's share where TSM has the item: core/outcomes.lua, TSM_PRIOR_N; 2026-12-02)
        prior = price.sale_prior(key, record.item_id)
        where = ''
    end
    local counted = tp.round(100 * outcomes.shrunk_share(rate, events, prior))
    -- (the ended count whole: the player's Full scans' counts fade, and read "9.0572366426391 ended" until 2026-11-29;
    -- "(3 postings, 52% each)" after the chance until 2026-12-03, when the chance became one posting of a day's, at
    -- two thirds of its power over the second day: core/outcomes.lua)
    local lot = (record.deal_lot or 1) > 1 and format(', all %d', record.deal_lot) or ''
    local text = format('%s: %d in 100%s. %d%% of its %slistings%s sell',
        CHANCE_WORDS, share, lot, tp.round(100 * (rate or 0)), events and (tp.round(events) .. ' ended ') or '', where)
    -- (said where the drawing matters: 3 points or more)
    if abs(counted - tp.round(100 * (rate or 0))) >= 3 then
        text = text .. (prior and format(' (counted as %d%%: few ended, so TradeSkillMaster\'s share counts too)', counted)
            or format(' (counted as %d%%: few ended)', counted))
    end
    return text .. (sold and format(', %s a day.', per_day(sold)) or '.')
end

-- A price over what buyers pay, for the Trust section (core/outcomes.lua, price_term): "1.6 times what buyers
-- pay there: it sells 45% as often as at their price."
function M.place_text(trust)
    return format('%.1f times what buyers pay%s: it sells %d%% as often as at their price.', trust.over,
        trust.basis == 'blackwater' and ' there' or '', tp.round(100 * trust.place))
end

-- The expected profit of one, for the Trust section (core.lua, expected_profit): "Expected profit 89s:
-- 74 in 100 of 1g 20s." The words in the label gray, the numbers and the amounts white (figures_text).
function M.expected_text(score, profit)
    return figures_text('Expected profit ') .. coins(expected_profit(score, profit)) .. figures_text(format(': %d in 100 of ', score))
        .. coins(profit) .. figures_text('.')
end

-- A doubt of the Trust number in words, with its amounts as coins (core.lua, DOUBTS and assess). line: the
-- doubt as deal_trust wrote it down ({kind, share, a, b}); nil for the three reasons that are how it sells and
-- not a doubt ('rate', 'neutral', 'materials'). paint: what colors the words: the Trust block's (figures_text:
-- the words gray, the numbers white; the sign before it carries the caution) when not given; orange for the
-- reason under the tag (verdict_parts). It was orange whole until the final critique (2026-11-26).
function M.doubt_text(record, kind, line, basis, paint)
    local orange = paint or figures_text
    local id = record.item_id
    local a, b = line and line.a, line and line.b
    local words
    -- (a Blackwater deal is judged by its figures there: core.lua, blackwater_verdict)
    local there = basis == 'blackwater' and (select(2, outcomes.blackwater_each(id)))
    if kind == 'rate' and there then
        words = format('Only %d%% of its listings at Blackwater sell.', tp.round(100 * (there.rate or 0)))
    elseif kind == 'rate' then
        words = format('Only %d%% of listings sell.', tp.round(100 * (price.sale_rate(record.price_key or record.item_key, id) or 0)))
    elseif kind == 'neutral' and there and not there.rate then
        -- (the reason when too few of its listings there have ended to give a share: core.lua, BLACKWATER_NO_SHARE)
        words = format('%s of its listings at Blackwater %s ended: whether it sells there is not known.', ended_count(there))
    elseif (kind == 'few' or kind == 'neutral') and basis == 'blackwater' then
        -- (as a doubt, or as the reason when its few sales there take more than any doubt)
        words = format('Few sales at Blackwater: %s a day.', per_day(a or there and there.sold or 0))
    elseif kind == 'few' then
        words = 'Few sales on record: that price may rest on one sale.'
    elseif kind == 'recent' then
        -- Trade Prince: the realm's own price a day or two ago, which this deal is no cheaper than
        return orange('Listed here for ') .. coins(a) .. orange(' ' .. history.age_text(b) .. ': not cheap on this house.')
    elseif kind == 'swing' then
        -- (core.lua, DOUBTS and SWING_FROM: the cheapest and the dearest of the past days in the player's own scans; what
        -- it takes grows with the swing between them)
        return orange('Its price swings: your scans saw ') .. coins(a) .. orange(' to ') .. coins(b) .. orange(' on past days.')
    elseif kind == 'seldom' then
        -- (core.lua, DOUBTS and SEEN_FULL: the days the player scanned in the two weeks before, and on how many it was listed)
        words = (a or 0) == 0 and format('Seldom listed: on none of the %d days you scanned.', b or 0)
            or format('Seldom listed: on %d of the %d days you scanned.', a, b or 0)
    elseif kind == 'thin' then
        -- (not a doubt since 2026-11-26: a note under the expected profit, which counts it; "Thin" in orange, the
        -- caution, the rest as the block's words since the final critique)
        return tp.color.orange('Thin:') .. orange(format(' the profit is %d%% of the price, and one undercut takes it.', tp.round(100 * a)))
    elseif kind == 'yours' then
        local low = own_sales.low_text(id) or ''
        words = strupper(strsub(low, 1, 1)) .. strsub(low, 2) .. '.'
        -- Trade Prince (2026-11-25): and the price your last postings of it did not sell at
        local unsold = own_sales.unsold_text(id, orange)
        if unsold then
            return orange(words .. ' ') .. unsold .. orange('.')
        end
    elseif kind == 'stale' then
        words = format('Prices %s old.', market.age_text(a, true))
    elseif kind == 'unconfirmed' then
        words = 'Disenchant chances from Classic, not yet confirmed by your own disenchants.'
    elseif kind == 'materials' then
        words = 'Its main materials sell slowly.'
    elseif kind == 'neutral_unseen' then
        words = 'None is listed at Blackwater in today\'s data: its price there is from past days.'
    end
    return orange(words or '')
end

-- an amount gained or lost, for the right side of a row: "+1g 06s" in green, "-39s 11c" in red
-- (every tab's: util/money.lua)
M.signed_money = money.signed

-- a tag as the Show dropdown names it
local function tag_name(tag)
    return tag == 'none' and 'No verdict' or VERDICT_WORDS[tag]
end

-- The Show dropdown's value: "All", or what it shows ("Resell", "2 ways, Good", "All, no endings", "No Skips");
-- full: every word, for its tooltip; short: the same counted, for when the names do not fit the dropdown
-- (fitted): "1 way, 1 tag", "1 way, no endings"; when even that is too long, the parts that fit and the rest left
-- to its tooltip: "2 ways, 2 tags, ...". Every short form fits SHOW_WIDTH (the page test ticks every way there is).
-- It said how many boxes were unticked ("4 unticked") until 2026-11-26 (the second critique: not what was hidden).
function M.show_text(full, short)
    local endings = tp.account_data.sniper_hide_endings == true
    -- a group's part, nil when the whole group is shown
    local function part(keys, group, word, noun)
        local shown = {}
        for _, key in ipairs(keys) do
            if showing(group, key) then tinsert(shown, word(key)) end
        end
        if #shown == #keys then
            return nil
        elseif full and #shown == 0 then
            return 'no ' .. noun .. 's'
        elseif #shown == 1 and short then
            return '1 ' .. noun
        elseif #shown == 1 or full then
            return table.concat(shown, ', ')
        end
        return #shown .. ' ' .. noun .. 's'
    end
    local ways = part(show_ways_offered(), 'ways', function(way) return SHOW_WORDS[way] end, 'way')
    -- (Skip alone unticked, the default since 0.10.0: said as "no Skips", as the endings are)
    local no_skips = not showing('tags', 'skip')
    if no_skips then
        for _, tag in ipairs(SHOW_TAGS) do
            if tag ~= 'skip' and not showing('tags', tag) then no_skips = false end
        end
    end
    local tags = not no_skips and part(SHOW_TAGS, 'tags', tag_name, 'verdict') or nil
    local parts = {}
    if ways then tinsert(parts, ways) end
    if tags then tinsert(parts, tags) end
    if #parts == 0 then
        tinsert(parts, no_skips and 'No Skips' or 'All')
    elseif no_skips then
        tinsert(parts, 'no Skips')
    end
    if endings then tinsert(parts, 'no endings') end
    local text = table.concat(parts, ', ')
    -- (short: the last parts give way to "..." until it fits, as fitted measures it)
    while short and #parts > 1 and #text > floor((SHOW_WIDTH - 32) / 5.7) do
        parts[#parts] = nil
        text = table.concat(parts, ', ') .. ', ...'
    end
    return text
end
-- the ways Show offers: Arbitrage at the normal house only while anything says what sells at Blackwater (our data, or
-- since 0.10 a pair of the player's Full scans made there: price.blackwater_known; the public build without them never
-- had it, 2026-11-29): without it neither in the menu nor in the dropdown's words. At Blackwater's every way (its
-- Arbitrage is the normal house's).
local ways_without_data
local function arbitrage_offered()
    return price.blackwater_known() or outcomes.open_house() == 'neutral'
end
function M.show_ways_offered()
    if arbitrage_offered() then
        return SHOW_WAYS
    end
    if not ways_without_data then
        ways_without_data = {}
        for _, way in ipairs(SHOW_WAYS) do
            if way ~= 'arbitrage' then tinsert(ways_without_data, way) end
        end
    end
    return ways_without_data
end

-- what each check box of the Show dropdown does, on mouse over (show_tip). A way unticked does not count: a
-- deal is then judged by the ways left (core/deal_rule.lua, way_off). Resell and Arbitrage name the house open.
SHOW_TIPS = {
    resell = function()
        return format('Selling the item again at the %s you are at. Unticked: only what a vendor, disenchanting or the other kind of house brings counts.',
            outcomes.house_words(outcomes.open_house()))
    end,
    vendor = 'Listings under what a vendor pays: a sure profit, however small. Unticked: such a listing is a deal only if it also pays another way.',
    disenchant = 'Gear whose disenchant materials sell for more than it costs. Needs Enchanting. Unticked: disenchanting is not counted, and gear that also pays when resold stays, as Resell.',
    -- (Blackwater until 0.10.1, the owner: "something else that communicates that it's a flip between the two types of AH
    -- and not just from normal to blackwater, like "Arbitrage"")
    arbitrage = function()
        local there = outcomes.open_house() == 'neutral' and 'faction' or 'neutral'
        return format('Arbitrage: buying here and selling at the other kind of house, now the %s. Unticked: it is not counted, and an item that also pays resold here stays, as Resell.',
            outcomes.house_words(there))
    end,
    buy = format('Good: it pays, it sells, and little puts its price in doubt (Trust %d and over). The ones to buy.', deal_rule.TRUST_BUY),
    slow = format('Maybe: it pays, but it sells seldom or something puts its price in doubt (Trust %d to %d). The sheet says what.', deal_rule.TRUST_MAYBE, deal_rule.TRUST_BUY - 1),
    skip = format('Skip: buyers do not pay enough for a profit, or too much is in doubt (Trust under %d). Unticked by default; ticked, listed dimmed under the rest.', deal_rule.TRUST_MAYBE),
    none = 'No verdict: there are no sale figures to judge it by.',
    -- (2026-11-29: it said "Nobody records sales per ending"; 2026-11-30: each ending is judged by its own sales, as
    -- any item, where it was the item's with any ending until enough had ended)
    endings = 'Gear such as "of the Eagle" or "of Strength": each ending judged by its own sales, as any item.',
}
function M.show_tip(key)
    local tip = SHOW_TIPS[key]
    if type(tip) == 'function' then
        return tip()
    end
    return tip
end

-- the words of the ways a deal pays, by Show's key (core/deal_rule.lua, show_key): Show, the sheet's Ways it pays, the Type
-- column's mark
SHOW_WORDS = {resell = 'Resell', vendor = 'Vendor', disenchant = 'Disenchant', arbitrage = 'Arbitrage'}

-- Trade Prince (step 2; rows since 2026-11-23, in place of one run-on line): every way a deal pays, the
-- best first, when there is more than one: {name, note, amount} each. A disenchant's note says when
-- its chances are not confirmed yet, and when the character's Enchanting is too low for it (the skill
-- it needs, as the item's tooltip says it). A note is short: the way, two spaces and the note must
-- fit beside a gold amount in the panel's width (rows_block); "not counted: unticked in Show" and
-- "needs Enchanting 225" did not (the first run in game, 2026-11-25). NOTE_MOST characters: with
-- "Disenchant" before it about 160 of the panel's 274 wide, and "+123g 45s 67c" about 100 more (Seen
-- 2026-11-25, on that run's screenshot: the panel's words about 5.7 wide a character).
NOTE_MOST = 16
-- what each way is, for its line's tooltip (2026-12-02)
-- (by the deal's way, the house it sells at: its word is Show's, show_key)
WAY_TIPS = {
    resell = function()
        return 'Posted at the normal AH ' .. post_price.under_words() .. ' the next listing or what buyers pay, whichever is lower,'
            .. ' after its cut and the deposits expected to be lost, less its price.'
    end,
    blackwater = function(way)
        return 'Posted at the Blackwater AH' .. (way.price and (' at ' .. coins(way.price)) or '') .. ', after its '
            .. outcomes.cut_text('neutral') .. ' cut, less its price. ' .. BLACKWATER_POST .. ' says where that price comes from.'
    end,
    vendor = function() return 'Sold to a vendor at the game\'s own price, less its price.' end,
    disenchant = function(way)
        return 'Disenchanted, its materials sold at the normal AH after its cut, less its price.' .. (way.short and format(' It needs Enchanting %d.', way.short) or '')
    end,
}
function M.outcome_rows(record)
    local list = deal_outcomes(record)
    if #list < 2 then
        return
    end
    local rows = {}
    for _, way in ipairs(list) do
        local note
        if way.short then
            note = format('Enchanting %d', way.short)
        elseif way.de and not way.de.confirmed then
            note = 'unconfirmed'
        end
        -- (a way unticked in Show is still said, with that: the panel says all an item could bring,
        -- and the deal is judged without it)
        local shown = deal_rule.show_key(way.kind)
        if not showing('ways', shown) then
            note = 'unticked in Show'
        end
        tinsert(rows, {name = SHOW_WORDS[shown], note = note, amount = way.amount, tip = {SHOW_WORDS[shown], said(WAY_TIPS[way.kind] and WAY_TIPS[way.kind](way) or nil,
            note == 'unticked in Show' and gui.note('Unticked in Show: the deal is judged without it.') or nil)}})
    end
    return rows
end

-- Trade Prince: the profit a row shows: the tag's (2% under the next listing or what buyers pay, after
-- the cut and the deposits; or the disenchant's, Blackwater's), else the profit the deal was found by
-- (a vendor deal, an ending without sales figures), so a row and its tag never disagree. As the table
-- keeps it (core.lua, kept_verdict: the Resale, Profit and Margin columns sort by it)
function M.shown_profit(record)
    local _, profit = kept_verdict(record)
    return profit or record.deal_profit or 0
end

-- What a deal's price was measured against, in the words of the Why column: 'vendor', 'market',
-- 'sold' or 'usual' (our data's usual price or your scans'). The panel's percent column is headed with it.
BASIS_WORDS = {vendor = 'vendor', market = 'market', sale = 'sold', disenchant = 'DE', blackwater = 'BW'}
function M.basis_word(record)
    return BASIS_WORDS[measured_by(record)] or 'usual'
end

-- The columns (the owner, 2026-11-24, with a picture of Forever Profiteer's Flips page: "Item, Type
-- (Resell, Blackwater, etc.), Listed (including sales per day), Buy, Sell, Profit, Margin, Trust"),
-- each with what it means on its header (tip). They were the design's eight: Found, Item, Req, Qty,
-- Price each, vs usual, Profit, Sells. Found and Qty are in Listed now; what the price is measured
-- against (vs usual) and the level needed are in the side panel and the item's tooltip; the tag is
-- in Trust. Only the choice of columns is Forever Profiteer's; every figure is Trade Prince's own.
-- (the ways a deal pays were in the hues of the Sell tab's pills until 2026-11-26, the second critique's
-- issue 4: the Type column is white, a value; its word says the way)
-- The table draws its rows again about once a second (the listing's UpdateRows) and sorts them on every
-- change, asking each column of every row it shows; what it asks builds no table, closure or string
-- (CLAUDE.md, Performance). So a cell's text is kept on the deal with what it was made from, and made
-- again only when that changed: the Margin by its whole percent, Trust by its score and verdict,
-- Listed by the units up, the step of "found ago" and the sales a day, a price by its amount and how
-- it is drawn, a color by the text it colors.

-- text in a color (tp.color.*), kept on the deal in field with the text it was made from in field_of
local function colored(record, color, text, field_of, field)
    if record[field_of] ~= text then
        record[field_of], record[field] = text, color(text)
    end
    return record[field]
end
-- how price_text draws an amount, as one number: in gray for a deal that is gone (1), with the coin icons
-- (4), in at most two coins while the table is narrow (8). (2 was every coin part while any price of the
-- table had copper, until 2026-11-26: each amount has only its own parts now, util/money.lua)
local function price_style(record, over)
    return (record.deal_gone and 1 or 0) + (money.coin_icons() and 4 or 0) + (listing.narrow and 8 or 0) + (over and 16 or 0)
end
-- price_text, kept on the deal in field with the amount and the style it was made from (over: more than the
-- player's gold, 16)
local function kept_price(record, amount, field_of, field_style, field, over)
    local style = price_style(record, over)
    if record[field_of] ~= amount or record[field_style] ~= style then
        record[field_of], record[field_style], record[field] = amount, style, price_text(record, amount, over)
    end
    return record[field]
end

local function units_of(record)
    return record.commodity and record.count or (record.auction_count or 1)
end
-- how many sell a day where the deal pays: at Blackwater for a Blackwater deal, else on this house
local function sold_a_day(record)
    if record.deal_reason == 'blackwater' then
        local _, there = outcomes.blackwater_each(record.item_id)
        return there and there.sold, true
    end
    return price.sold_per_day(record.price_key or record.item_key, record.item_id)
end
-- the step ago words a time in, as a number that changes when its words do: 0 under a minute (the
-- Listed column says no age then), else the seconds ago the words count from (whole minutes, then whole
-- hours)
local function ago_step(t)
    local seconds = time() - t
    if seconds < 60 then
        return 0
    elseif seconds < 3600 then
        return seconds - seconds % 60
    end
    return seconds - seconds % 3600
end
-- Up (0.10, item 17: Listed split in two, "Up" and "Sold a day", each sorting): "194", or "194 · 3m" from a minute on,
-- how many are for sale at this price and how long ago it was found (in the note gray: "just now" on every row of a
-- round said nothing, the final critique). Made again only when one of those changed (kept: the table asks it of every
-- row).
function M.up_text(record)
    local units, found = units_of(record), record.deal_found
    local step = found and ago_step(found) or false
    if record.deal_up_units ~= units or record.deal_up_step ~= step then
        record.deal_up_units, record.deal_up_step = units, step
        local text = tostring(units)
        if found and step ~= 0 then
            text = text .. tp.color.gray(' · ' .. gsub(ago(found), ' ago$', ''))
        end
        record.deal_up_text = text
    end
    return record.deal_up_text
end
-- Sold a day: "73", "73 there" at Blackwater, a dash where none is known to sell
function M.sold_text(record)
    local sold, there = sold_a_day(record)
    if record.deal_sold_of ~= sold or record.deal_sold_there ~= there then
        record.deal_sold_of, record.deal_sold_there = sold, there
        record.deal_sold_text = sold and sold > 0 and per_day(sold) .. (there and tp.color.gray(' there') or '') or gui.MISSING
    end
    return record.deal_sold_text
end
-- what one is counted to bring after the cut: the price and the tag's profit
local function net_of(record)
    return ceil(record.unit_buyout_price or 0) + shown_profit(record)
end
-- deals that sold sit below the ones still to buy, whichever way a column is sorted (nil: both alike)
local function gone_last(a, b)
    if not a.deal_gone ~= not b.deal_gone then -- luacheck: ignore 582 (one gone, the other not)
        return a.deal_gone and sort_util.GT or sort_util.LT
    end
end
-- the profit as a share of what one costs: the Margin column, and the margin filter (shown_deals)
function M.margin_of(record)
    local each = ceil(record.unit_buyout_price or 0)
    return each > 0 and shown_profit(record) / each or 0
end
-- What the Trust column says: "Good 86", "Maybe 55", "Skip 31"; "Skip" alone for a deal that does not
-- pay; "No tag" in gray without a verdict (NO_TAG); in gray for a deal that is gone (else its color is
-- the score's, set apart: scale_color). Then the score and the verdict it was made from. Made again
-- only when they changed (kept: the table asks it of every row).
-- Trade Prince (2026-11-26, the critique's issue 12: a blank Trust cell read as broken): the words of
-- a deal without a verdict, made once, in the gray of a note (a figure's), as the Show dropdown names
-- it (tag_name)
NO_TAG = tp.color.text.disabled('No verdict')
function M.trust_text(record)
    local verdict, _, score = kept_verdict(record)
    if not verdict then
        return NO_TAG, score, verdict
    end
    if record.deal_trust_score ~= score or record.deal_trust_verdict ~= verdict then
        record.deal_trust_score, record.deal_trust_verdict = score, verdict
        record.deal_trust_words = score > 0 and format('%s %s', VERDICT_WORDS[verdict], score) or VERDICT_WORDS[verdict]
    end
    if record.deal_gone then
        return colored(record, tp.color.label.disabled, record.deal_trust_words, 'deal_trust_gray_of', 'deal_trust_gray'), score, verdict
    end
    return record.deal_trust_words, score, verdict
end
-- Trade Prince (2026-11-26, the delight pass): what a purchase from this tab is expected to make, for the
-- buy bar's second line once it went through (gui/buy_bar.lua, bought_line): "Good 86 · expected +1g 10s",
-- the tag and Trust as the row's Trust column says them, then what the units bought bring after the cut
-- (Resale each) less what they cost: the Profit the row named, for what was bought. Results holds it
-- against what they made ("Tag said"). nil for one without a tag: the bar then says where it went. paid:
-- what the click cost (units: trade goods bought, or auctions of gear, each of record.count).
-- Trade Prince (2026-11-26, the final critique's delight): for a deal to resell here, the price to post at and
-- what that makes: "Good 88 · post at 115g for +49g 25s" (the side panel's "Post at", in two coins, white; the
-- buy bar puts "Sell it" after it where the Sell tab can open on it); else "Good 88 · expected +49g 25s".
function M.purchase_outlook(record, units, paid)
    local words, _, verdict = trust_text(record)
    if not verdict then
        return
    end
    local each = record.commodity and units or units * (record.count or 1)
    local made = money.signed(net_of(record) * each - (paid or 0), true)
    local _, _, basis, resale = deal_verdict(record)
    if resale and (basis == 'paid' or basis == 'next' or basis == 'cheapest') then
        return verdict_tag(verdict, nil, words) .. ' · post at ' .. money.to_short(resale, tp.color.text.enabled) .. ' for ' .. made
    end
    return verdict_tag(verdict, nil, words) .. ' · expected ' .. made
end

-- the verdicts in the Trust column's order: Good first (a deal without one last)
VERDICT_RANK = {buy = 3, slow = 2, skip = 1}
-- each way's mark in the Type column, by Show's key (tools/marks.py; Arbitrage an arc over two houses since 0.10.1, Blackwater
-- an anchor until then)
WAY_MARKS = {
    resell = [[Interface\AddOns\TradePrince\textures\way-resell.tga]],
    vendor = [[Interface\AddOns\TradePrince\textures\way-vendor.tga]],
    disenchant = [[Interface\AddOns\TradePrince\textures\way-disenchant.tga]],
    arbitrage = [[Interface\AddOns\TradePrince\textures\way-arbitrage.tga]],
}
-- the Profit column's total for a deal, as its cell last drew it (its sort: every row is drawn before it is sorted)
function M.profit_total(record)
    local total = record.deal_profit_total
    if total == nil or record.deal_profit_of ~= shown_profit(record) then
        local profit = shown_profit(record)
        local lot = deal_units(record)
        total = lot > 1 and deal_total(record, profit) or profit
    end
    return total
end
-- (2026-11-26, the critique's issue 11: at about 2000 wide a row spread its facts over the screen): each
-- column holds at its max past its share (gui/auction_listing.lua, column_widths), so the figures stay by
-- the item; Item too since the second critique (issue 7), the rest of the row then empty at the right. No
-- share reaches its max at the smallest window (980 wide: Type 88 of 90).
M.columns = {
    {
        title = 'Item',
        tip = 'The item, in its quality color. Hover a row for its tooltip; right-click to search for it.',
        width = .255, -- (.25 until the cells' words stood gui.CELL_INSET in, 2026-11-26)
        max = auction_listing.ITEM_MAX,
        init = auction_listing.item_column_init,
        fill = function(cell, record, ...)
            auction_listing.item_column_fill(cell, record, ...)
            if record.deal_gone then
                cell.text:SetText(colored(record, tp.color.label.disabled, record.name, 'deal_name_gray_of', 'deal_name_gray'))
            end
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.name, b.name, desc)
        end,
    },
    {
        -- (a mark since 0.10, item 17: "Type a mark"; its word, 90 wide, until then. tools/marks.py draws them: Resell two
        -- arrows round, Vendor a shop, Disenchant a spark, Arbitrage an arc over two houses (Blackwater an anchor until
        -- 0.10.1); in the label's tan, dimmed with a deal gone)
        title = 'Type',
        -- (Arbitrage named only while it is offered: show_ways_offered)
        tip = function()
            local tip = 'How the deal pays, by its mark: two arrows, Resell at this house; a shop, a vendor; a spark, Disenchant'
            if arbitrage_offered() then
                return tip .. '; an arc over two houses, Arbitrage, sold at the other kind of house (normal or Blackwater).'
            end
            return tip .. '.'
        end,
        width = .04,
        max = 40,
        -- (the mark where a word's first letter would stand: nothing in a table is centred)
        align = 'LEFT',
        init = function(_, cell)
            local mark = cell:CreateTexture(nil, 'ARTWORK')
            mark:SetSize(gui.TAB_MARK_SIZE, gui.TAB_MARK_SIZE)
            mark:SetPoint('LEFT', cell, 'LEFT', gui.CELL_INSET, 0)
            cell.mark = mark
        end,
        fill = function(cell, record)
            local way = shown_way(record)
            if cell.way ~= way then
                cell.way = way
                cell.mark:SetTexture(WAY_MARKS[way])
            end
            local gone = record.deal_gone and true or false
            if cell.gone ~= gone then
                cell.gone = gone
                gui.vertex_color(cell.mark, gone and tp.color.label.disabled or tp.color.label.enabled)
            end
            cell.text:SetText('')
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(shown_way(a), shown_way(b), desc)
        end,
    },
    {
        title = 'Up',
        tip = 'How many are up at this price; from a minute on, how long ago the deal was found. A deal that went stays a while in gray, "bought" or "gone".',
        width = .1,
        max = 100,
        align = 'LEFT',
        -- (a deal found under ten seconds ago was green here until 2026-11-26; green is for money made, and
        -- a new Good deal's row lights as it comes in: core.lua, arrived)
        fill = function(cell, record)
            if record.deal_gone then
                cell.text:SetText(colored(record, tp.color.label.disabled, record.deal_bought and 'bought' or 'gone', 'deal_listed_gray_of', 'deal_listed_gray'))
            else
                cell.text:SetText(up_text(record))
            end
            cell.text:SetTextColor(tp.color.text.enabled())
        end,
        -- (by how many are up, then by when it was found: sorted down, the newest first among as many)
        cmp = function(a, b, desc)
            local order = gone_last(a, b) or sort_util.compare(units_of(a), units_of(b), desc)
            if order ~= sort_util.EQ then
                return order
            end
            return sort_util.compare(a.deal_found or 0, b.deal_found or 0, desc)
        end,
    },
    {
        title = 'Sold a day',
        tip = price.blackwater_words('How many sell a day where the deal pays: here, or at Blackwater ("there"). A dash: none known to sell.',
            'How many sell a day here. A dash: none known to sell.'),
        width = .1,
        max = 100,
        align = 'RIGHT',
        fill = function(cell, record)
            local text = sold_text(record)
            cell.text:SetText(record.deal_gone and colored(record, tp.color.label.disabled, text, 'deal_sold_gray_of', 'deal_sold_gray') or text)
            cell.text:SetTextColor(tp.color.text.enabled())
        end,
        cmp = function(a, b, desc)
            return gone_last(a, b) or sort_util.compare(sold_a_day(a) or 0, sold_a_day(b) or 0, desc)
        end,
    },
    {
        title = 'Buy',
        tip = 'What one costs to buy now. In orange: more than you can spend, your gold less what Settings keeps back.',
        -- (.11 until the cells' words stood gui.CELL_INSET in, 2026-11-26: Buy and Sell gave room to Item and Margin
        -- beside the side panel at the smallest window, where an amount is two coins at most)
        width = .105,
        max = 120,
        align = 'RIGHT',
        fill = function(cell, record)
            local each = ceil(record.unit_buyout_price)
            -- (orange since 2026-11-30 above your gold; since 0.10.0 above what you may spend, core/guard.lua)
            cell.text:SetText(kept_price(record, each, 'deal_buy_of', 'deal_buy_style', 'deal_buy_text', dearer_than_gold(record)))
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.unit_buyout_price, b.unit_buyout_price, desc)
        end,
    },
    {
        -- (Resale since the final critique: the word for it everywhere, CLAUDE.md; "Sell (net)" until then)
        title = 'Resale',
        tip = price.blackwater_words('What one brings when sold again, after the cut and the deposits likely lost: what buyers pay (or a vendor, its materials, Blackwater). The sheet says why.',
            'What one brings when sold again, after the cut and the deposits likely lost: what buyers pay (or a vendor, its materials). The sheet says why.'),
        width = .105,
        max = 120,
        align = 'RIGHT',
        fill = function(cell, record)
            cell.text:SetText(kept_price(record, net_of(record), 'deal_sell_of', 'deal_sell_style', 'deal_sell_text'))
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(net_of(a), net_of(b), desc)
        end,
    },
    {
        title = 'Profit',
        tip = 'Resale less Buy, for what Buy takes: "+16g 33s for 120" is what the 120 make together. Green on Good and Maybe only.',
        width = .13, -- (.14 until 0.10: a point to Trust, cut beside the sheet once the table scrolled)
        max = 150,
        align = 'RIGHT',
        -- the tag's profit (shown_profit), so the row and the side panel agree; a trade good's lot
        -- after it (core/deal_rule.lua, set_lot), and gear's auctions at its price (deal_units, 2026-11-27). Kept on the
        -- deal with the profit, the lot and how it is drawn.
        -- (2026-11-26, the renderer: "+1g 23s 45c ×20" did not fit the column's 106 at the smallest window) In
        -- at most two coins, as Best now's figure writes it: an estimate of what buyers pay, less the cut and
        -- the deposits likely lost, and the side panel says it whole. Without the lot in the narrow layout,
        -- where the side panel and the buy bar say it.
        -- Since 0.10 (item 17: '"+13s 61c ×120" was 16g 33s, the largest sum in the table'): the lot's total first, "for
        -- 120" after it in gray; in green only on Good and Maybe (a Skip's in the words' white: "+2315%" beside "Skip 26"
        -- read as a find). Sorted by that total.
        fill = function(cell, record)
            local profit, lot, style = shown_profit(record), deal_units(record), price_style(record)
            local verdict = kept_verdict(record)
            local plain = verdict ~= 'buy' and verdict ~= 'slow'
            if record.deal_profit_of ~= profit or record.deal_profit_lot ~= lot or record.deal_profit_style ~= style or record.deal_profit_plain ~= plain then
                record.deal_profit_of, record.deal_profit_lot, record.deal_profit_style, record.deal_profit_plain = profit, lot, style, plain
                local total = lot > 1 and deal_total(record, profit) or profit
                record.deal_profit_total = total
                local text = (record.deal_gone or plain and total >= 0) and money.to_short(total, record.deal_gone and tp.color.label.disabled or tp.color.text.enabled)
                    or signed_money(total, true)
                if plain and not record.deal_gone and total >= 0 then
                    text = '+' .. text
                end
                -- (" for 120" only while wide: beside the sheet at the smallest window the total alone fits, and the
                -- sheet says the lot)
                record.deal_profit_text = lot > 1 and not listing.narrow and text .. tp.color.gray(' for ' .. lot) or text
            end
            cell.text:SetText(record.deal_profit_text)
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(profit_total(a), profit_total(b), desc)
        end,
    },
    {
        title = 'Margin',
        tip = 'The profit as a share of what you pay: +100% doubles your money; a very high one is worth a second look. Red at 0% and under, orange at +50%, green at +100% and over.',
        -- (.06 until the cells' words stood gui.CELL_INSET in: "+128%" was cut beside the side panel at the
        -- smallest window, 2026-11-26)
        width = .065,
        max = 70,
        align = 'RIGHT',
        -- (its text is kept on the deal by the whole percent; in gray by that text)
        fill = function(cell, record)
            local margin = margin_of(record)
            local share = tp.round(100 * margin)
            if record.deal_margin_share ~= share then
                record.deal_margin_share, record.deal_margin_text = share, format('%s%d%%', share >= 0 and '+' or '', share)
            end
            local text = record.deal_margin_text
            if record.deal_gone then
                cell.text:SetText(colored(record, tp.color.label.disabled, text, 'deal_margin_gray_of', 'deal_margin_gray'))
            else
                cell.text:SetText(text)
                -- (the scale's colors on Good and Maybe only, 0.10: a Skip's margin in white, its row dimmed)
                local verdict = kept_verdict(record)
                if verdict == 'buy' or verdict == 'slow' or margin <= 0 then
                    cell.text:SetTextColor(tp.scale_color(margin))
                else
                    cell.text:SetTextColor(tp.color.text.enabled())
                end
            end
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(margin_of(a), margin_of(b), desc)
        end,
    },
    {
        title = 'Trust',
        tip = format('The chance in 100 that one sells at the price named within two days, less each doubt. Good %d and over, Maybe %d to %d, Skip under. Sorted by it; ties by expected profit.',
            deal_rule.TRUST_BUY, deal_rule.TRUST_MAYBE, deal_rule.TRUST_BUY - 1),
        width = .09,
        max = 90,
        -- (right, as every number: the scores line up at the row's end, the final critique's tables; centred
        -- until then)
        align = 'RIGHT',
        -- (the number in a color from red at 0 through orange at 50 to green at 100: color.lua, scale_color)
        fill = function(cell, record)
            local text, score, verdict = trust_text(record)
            cell.text:SetText(text)
            if verdict and not record.deal_gone then
                cell.text:SetTextColor(tp.scale_color(score / 100))
            end
        end,
        -- Good first, then Maybe, Skip and no verdict (VERDICT_RANK); within each by the number the column
        -- shows, the surest first; among equals the most expected profit, Trust in 100 of the profit (core.lua,
        -- expected_profit; compared as score x profit, which orders as it does); a deal that is gone under those
        -- still to buy (by what the table keeps of each deal: core.lua, kept_verdict). (2026-11-26: by expected
        -- profit before the number until the owner's /prince test: "a good 71 is sorted above a good 89")
        cmp = function(a, b, desc)
            local verdict_a, profit_a, score_a = kept_verdict(a)
            local verdict_b, profit_b, score_b = kept_verdict(b)
            local order = gone_last(a, b) or sort_util.compare(VERDICT_RANK[verdict_a] or 0, VERDICT_RANK[verdict_b] or 0, desc)
            if order ~= sort_util.EQ then
                return order
            end
            order = sort_util.compare(score_a or -1, score_b or -1, desc)
            if order ~= sort_util.EQ then
                return order
            end
            return sort_util.compare((score_a or 0) * (profit_a or a.deal_profit or 0), (score_b or 0) * (profit_b or b.deal_profit or 0), desc)
        end,
    },
}

listing = auction_listing.new(frame.listing.list, gui.TABLE_ROW, columns)
-- each deal on its own row: a gone deal never hides a live one
listing.one_row_each = true
listing.keep_selection_only = true
-- By Trust (the owner, 2026-11-24: "some sort of value and indication I can use and sort by in order to
-- guide what deals I buy"): Good first, then Maybe and Skip, and within each the surest first, the most expected
-- profit among equals (2026-11-26). It was by when a deal was found, the newest first, which a click on Listed
-- still gives.
listing:SetSort(-9)
listing:Reset()
-- a Skip's row dimmed (0.10, item 17: "26 of 34 rows were Skips"): asked of each row as it is drawn, from the verdict
-- kept on the deal (kept_verdict), so it builds nothing
listing.row_dim = function(record)
    return not record.deal_gone and (kept_verdict(record)) == 'skip'
end
listing:SetHandler('OnClick', function(row, button)
    if button == 'LeftButton' then
        click_deal(row.record)
    elseif button == 'RightButton' then
        search_tab.find_item(row.record.item_id)
    end
end)

empty_label = gui.empty_label(frame.listing.list)

-- The first steps (0.10, item 18: "three steps where the list will be, each with its progress and its button"; the
-- first review of 0.9.5: the public build's whole first session was empty lists, "come back later" and a minute of
-- black). Where the deals will be, while the list is empty and until the three are done once (first_steps_done, saved:
-- then never again): a Full scan; a second 15 minutes to 2 hours later, from which what sells is known (the need for two
-- said this one way); Start. With prices and what sells in hand (TradeSkillMaster's, our data) the first two say so,
-- done. Each step its line, its state and its button; the next to do its button the go tone. Drawn by update_controls'
-- clock at most once a second, a widget touched only when its words change.
-- (each step's words wrap short of its button and the steps stand under one another by their height: until 2026-12-03 they
-- were 72 apart and ran on under the button, the owner's first look in game: "Text overflows behind the button of step 2")
STEP_GAP = gui.GROUP_GAP
FIRST_STEPS = {
    {key = 'scan', title = 'A Full scan', what = 'Reads every auction on the house, so every item has a price.', button = 'Full scan'},
    {key = 'pair', title = 'A second Full scan, 15 minutes to 2 hours later', what = 'From the two, Trade Prince learns what sells, which Good, Maybe and Skip go by.', button = 'Full scan'},
    {key = 'start', title = 'Start', what = 'Deals looks over the whole house, round after round, for listings that pay.', button = 'Start'},
}
do
    -- (its head, a section's, the rule and its name at the panel's top, the steps under them: the head's name was anchored
    -- to two edges at once until the renders of 0.10 drew it inside the first step; a step's three lines a group's gap
    -- clear of the next, 64 apart they touched)
    local panel = CreateFrame('Frame', nil, frame.listing.list)
    panel:SetWidth(520)
    panel:SetPoint('CENTER', frame.listing.list, 'CENTER', 0, 0)
    panel:SetFrameLevel(frame.listing.list:GetFrameLevel() + 5)
    gui.section_head(panel, 'First steps')
    panel.steps = {}
    -- a line of a step's words: from the number's right to a gap short of the button, wrapped
    local function words(step, size, color, under, room)
        local line = gui.label(step, size)
        gui.text_color(line, color)
        if under then
            line:SetPoint('TOPLEFT', under, 'BOTTOMLEFT', 0, -gui.TEXT_GAP)
            line:SetPoint('TOPRIGHT', under, 'BOTTOMRIGHT', 0, -gui.TEXT_GAP)
        else
            line:SetPoint('TOPLEFT', step, 'TOPLEFT', 24, 0)
            line:SetPoint('TOPRIGHT', step, 'TOPRIGHT', -room, 0)
        end
        line:SetJustifyH('LEFT')
        line:SetWordWrap(true)
        return line
    end
    for i, spec in ipairs(FIRST_STEPS) do
        local step = CreateFrame('Frame', nil, panel)
        local number = gui.label(step, gui.TEXT_SIZES.title)
        gui.text_color(number, tp.color.crown.text)
        number:SetPoint('TOPLEFT', step, 'TOPLEFT', 0, -2)
        number:SetText(tostring(i))
        local btn = gui.button(step)
        btn:SetText(spec.button)
        gui.set_size(btn, 100, gui.CONTROL_HEIGHT)
        btn:SetPoint('RIGHT', step, 'RIGHT', 0, 0)
        local room = (btn:GetWidth() or 100) + gui.GAP
        local title = words(step, gui.TEXT_SIZES.body, tp.color.value, nil, room)
        title:SetText(spec.title)
        local what = words(step, gui.TEXT_SIZES.label, tp.color.label.enabled, title)
        what:SetText(spec.what)
        local state = words(step, gui.TEXT_SIZES.label, tp.color.label.enabled, what)
        step.title, step.what = title, what
        btn:SetMotionScriptsWhileDisabled(true)
        if spec.key == 'start' then
            btn:SetScript('OnClick', function() start() end)
            gui.hint(btn, 'Start', 'Looks for deals, round after round, until you press Pause.')
        else
            btn:SetScript('OnClick', function() tp.start_full_scan() end)
            gui.hint(btn, 'Full scan', function() return (tp.scan_tip_lines()) end, function() return select(2, tp.scan_tip_lines()) end)
        end
        step.state, step.button = state, btn
        panel.steps[spec.key] = step
    end
    -- the steps under the head, each as high as its words (at least its button), a group's gap between them; the
    -- panel as high as they are. Again whenever a step's words change (update_first_steps).
    function panel.place()
        local y = gui.CONTROL_HEIGHT
        for i, spec in ipairs(FIRST_STEPS) do
            local step = panel.steps[spec.key]
            local height = 0
            for _, line in ipairs{step.title, step.what, step.state} do
                local h = (line:GetText() or '') ~= '' and (line:GetStringHeight() or 0) or 0
                if h > 0 then height = height + (height > 0 and gui.TEXT_GAP or 0) + h end
            end
            height = math.max(height, gui.CONTROL_HEIGHT)
            step:ClearAllPoints()
            step:SetPoint('TOPLEFT', panel, 'TOPLEFT', 0, -y)
            step:SetPoint('TOPRIGHT', panel, 'TOPRIGHT', 0, -y)
            step:SetHeight(height)
            y = y + height + (i < #FIRST_STEPS and STEP_GAP or 0)
        end
        panel:SetHeight(y)
    end
    panel.place()
    panel:Hide()
    first_steps = panel
end

-- Each step's state: done (true), its words, and whether its button can be clicked now. now: the wall clock.
function M.first_step_states(now)
    local price_layer, scan_sales = price, require 'tp.core.scan_sales'
    local last = tp.account_data.replicate_time or 0
    local reading = scan.is_full_scan()
    local wait = max(0, last + scan.REPLICATE_COOLDOWN - now)
    local given = price_layer.data_active() and 'Trade Prince data' or price_layer.tsm_active() and 'TradeSkillMaster' or nil
    local states = {}
    if given then
        states.scan = {true, 'Done: prices come from ' .. given .. '.', not reading and wait == 0}
    elseif reading then
        states.scan = {false, 'Reading the auction house now...', false}
    elseif last > 0 then
        states.scan = {true, 'Done ' .. item_facts.ago(last) .. '.', wait == 0}
    else
        states.scan = {false, tp.scan_on_open() and 'Runs as you open the auction house; click Full scan if it did not.' or 'Not run yet.', wait == 0}
    end
    local paired = scan_sales.status() > 0
    if given and price_layer.sales_known() then
        states.pair = {true, 'Done: what sells comes from ' .. given .. '.', false}
    elseif paired then
        states.pair = {true, 'Done: two Full scans compared.', false}
    elseif reading or last == 0 then
        states.pair = {false, 'After the first.', false}
    elseif now - last > 2 * 3600 then
        states.pair = {false, 'The first is over 2 hours old: run one now, and another 15 minutes after it.', wait == 0}
    elseif wait > 0 then
        states.pair = {false, format('Can run in %d:%02d.', floor(wait / 60), wait % 60), false}
    else
        states.pair = {false, 'Now: it can run.', true}
    end
    states.start = {running or round_count() > 0, running and 'Running.' or round_count() > 0 and 'Done.' or 'Any time: deals that pay by a vendor or disenchanting need no Full scan.', not running}
    return states
end

-- shown while the list is empty and the steps are not all done once; the next to do in the go tone
local shown_steps, next_steps = {}, 0
function M.update_first_steps(listed)
    if tp.account_data.first_steps_done then
        if first_steps:IsShown() then first_steps:Hide() end
        return
    end
    if listed ~= nil then
        first_steps.listed = listed
    end
    if GetTime() < next_steps and listed == nil then
        return
    end
    next_steps = GetTime() + 1
    local states = first_step_states(time())
    if states.scan[1] and states.pair[1] and states.start[1] then
        tp.account_data.first_steps_done = true
        first_steps:Hide()
        return
    end
    if (first_steps.listed or 0) > 0 then
        if first_steps:IsShown() then first_steps:Hide() end
        return
    end
    if not first_steps:IsShown() then first_steps:Show() end
    local lit, moved = false, false
    for _, spec in ipairs(FIRST_STEPS) do
        local step, state = first_steps.steps[spec.key], states[spec.key]
        local words = (state[1] and tp.color.green or tp.color.label.enabled)(state[2])
        if shown_steps[spec.key] ~= words then
            shown_steps[spec.key] = words
            step.state:SetText(words)
            moved = true
        end
        local usable = state[3] and true or false
        local go = usable and not state[1] and not lit
        if go then lit = true end
        if step.usable ~= usable or step.go ~= go then
            step.usable, step.go = usable, go
            if usable then step.button:Enable() else step.button:Disable() end
            if go then gui.set_primary(step.button) else gui.set_default(step.button) end
        end
    end
    if moved then first_steps.place() end
end

-- Trade Prince 0.10: the sheet beside the table for the picked deal (gui/sheet.lua; until 0.10 the side panel was this
-- tab's own, which other tabs borrowed). This tab shows its picked deal itself (core.lua, update_selection), hands the
-- sheet what makes a deal (set_judge: every tab's sheet judges a row as a deal is judged here), and puts its own links in
-- the item's row: "Ignore item" for the deal shown, and "Unignore all (N)" while something is ignored. On the right, not
-- under the table: the rows keep their height, so the deal just clicked stays under the mouse (follow_mouse).
M.sheet_host = {
    name = 'deals',
    parent = frame.listing,
    bottom = 0,
    shrink = function(width) frame.listing.list:SetPoint('BOTTOMRIGHT', -width, 0) end,
    refresh = function(record) reread_deal(record) end,
    -- the cross: the deal let go, and the sheet closed even where it stayed on a purchase (update_selection)
    deselect = function()
        listing:SetSelectedRecord(nil)
        buy_bar.clear()
        sheet.hide_details(sheet_host)
    end,
    -- its action: the buy controls (gui/buy_bar.lua), under the verdict and its sum (0.10, item 4: a bar under the table)
    action = 'buy',
    -- at full size the table keeps the item and Trust (0.10, item 5)
    list = listing, full_columns = {'Item', 'Trust'},
}
sheet.set_judge{
    subject = function(row, own) return panel_subject(row, own) end,
    parts = function(record) return verdict_parts(record) end,
    ways = function(record) return outcome_rows(record) end,
    listings = function(record) return deal_listings(record) end,
    compared = function(record) return compared_price(record) end,
    basis = function(record) return basis_word(record) end,
    days = function(record) return deal_days(record) end,
    days_verdict = function(days) return days_verdict(days) end,
    reading = function(record) return refreshing == record end,
    verdict = function(record)
        local verdict, profit = deal_verdict(record)
        return verdict, profit
    end,
    listed = function(subject) judge_subject(subject) end,
    bought = function(subject, quantity, paid, unconfirmed) bought_elsewhere(subject, quantity, paid, unconfirmed) end,
}
do
    local btn = gui.link(sheet.item_box, gui.font_size.small)
    btn:SetText('Ignore item')
    btn:SetHeight(16)
    btn:fit()
    btn:SetScript('OnClick', function()
        local selection = listing:GetSelection()
        if selection then
            ignore(selection.record)
        end
    end)
    gui.hint(btn, 'Ignore item', 'This item is never shown as a deal again, until you unignore it.')
    ignore_button = btn
    local all = gui.link(sheet.item_box, gui.font_size.small)
    all:SetScript('OnClick', function() unignore_all() end)
    gui.hint(all, 'Unignore all', 'Every item you ignored may be shown as a deal again.')
    unignore_button = all
    sheet.set_links(sheet_host, btn, all)
end

-- Trade Prince (2026-11-26, the page every tab follows: gui/core.lua, CONTROL_HEIGHT): the action row,
-- Start / Pause and the round's status at the left, the deal rule at the right; the filter row, Look in,
-- Quality, Show and Only what sells, then the price notice. Every word in them is ROW_FONT (the rule's
-- were medium, the filter row's small), every control CONTROL_HEIGHT tall, all on the row's middle. They
-- were placed by hand, 8 and 45 under the body's top.
action_row = gui.page_row(frame, 1)
filter_row = gui.page_row(frame, 2)

-- the action row: Start / Pause and the status
do
    local btn = gui.button(action_row)
    btn:SetPoint('LEFT', action_row, 'LEFT', 0, 0)
    gui.set_size(btn, 90, gui.CONTROL_HEIGHT)
    btn:SetScript('OnClick', function()
        if running then stop() else start() end
    end)
    -- exported for the gamepad's Y (gamepad.lua)
    M.run_button = btn
end

-- The round the status line's tip is about, in words (2026-11-26, the critique's issue 7: the This round
-- figure said it beside this line, which said the round too): the one under way once its item list has
-- come (or the first while it reads it), else the last that got its list (core.lua, this_round and
-- last_round). heading: "Round 3", or "No round yet"; read: the items its lists had ("29023 items read"),
-- nil before it has any; doing: while it runs, what it does ("45 of 312 opened"); once it ended, how long
-- it took and how many new deals it found; how long the rounds have waited for a selected gear deal
-- (held, as status gives it). While the next round reads its item list (about as long as it opens deals)
-- the last round's figures stay, which the status line tells apart ("round 4: reading the item list...").
-- Asked on mouse over only. /prince log says the last round's facts too (deal_log.lua, round_facts_text).
function M.round_text(title, held)
    local now, last = this_round, last_round
    local run = active and now.phase and (now.items > 0 or last.number == 0) and now or last.number > 0 and last or nil
    local heading, read, doing = 'No round yet'
    if run then
        heading, read = format('Round %d', run.number), run.items > 0 and format('%d items read', run.items) or nil
    end
    if held then
        doing = format('held %s for a deal', short_seconds(held)) -- (as the status says it: Held)
    elseif run == now then
        doing = now.phase == 'open' and format('%d of %d opened', now.opened, now.possible)
            or now.phase == 'judge' and 'judging the items'
            or now.queries > 1 and format('reading list %d of %d', now.query, now.queries) or 'reading the list'
    elseif run then
        doing = run.ending == 'stopped' and format('stopped after %s', took_text(run.seconds))
            or format('in %s · %d found', took_text(run.seconds), run.found)
    else
        doing = title == 'Waiting' and 'waiting to start' or title == 'Scanning' and 'starting...' or 'press Start to begin'
    end
    return heading, read, doing
end

-- how long a round took: "45s", "1m 20s"
function M.took_text(seconds)
    seconds = floor(seconds + .5)
    return seconds < 60 and (seconds .. 's') or format('%dm %ds', floor(seconds / 60), seconds % 60)
end

-- The status: one line, the state and what it does (core.lua, status). Beside the rule as a sentence and
-- Sound it took a second line at the smallest window (the critique's issue 6). On mouse over, the round
-- (round_text) and what a round does.
ROUND_TIP = 'Each round reads the item list of Look in, judges each item, then opens the best deals first, for up to '
    .. OPEN_SECONDS .. ' seconds.'
do
    local label = gui.label(action_row, gui.ROW_FONT)
    label:SetPoint('LEFT', run_button, 'RIGHT', gui.TEXT_GAP, 0)
    label:SetJustifyH('LEFT')
    status_label = label
    local function round_now()
        local title, _, held = status()
        return round_text(title, held)
    end
    M.status_hover = gui.hint_text(label, function() return (round_now()) end, function()
        local _, read, doing = round_now()
        return read and (read .. ' · ' .. doing) or doing
    end, ROUND_TIP, gui.note('/prince log says more.'))
end

-- The deal rule, on the right, in a few words: "Min profit [10s]   Min margin [50] %". It was a sentence,
-- "Deal if at most [80] % of usual, profit at least [50s] and margin at least [0] %", with Sound after it:
-- about 650 of the row's 980 at the smallest window, and the status beside it took two lines (2026-11-26,
-- the critique's issue 6). Each box says all it does on mouse over (gui.hint, as in every tab). Sound is in
-- the settings now, "Sound when a deal is found" (tp.account_data.sniper_sound; core.lua, alert). "Max [90]
-- % of usual" went into Min margin on 2026-11-27 (core/deal_rule.lua, judge; main.lua, carry_percent).
local hint = gui.hint
-- a box of the rule, its right edge gap left of what follows it
local function rule_box(right_of, gap, width)
    local editbox = gui.editbox(action_row)
    editbox:SetPoint('RIGHT', right_of, 'LEFT', -gap, 0)
    gui.set_size(editbox, width, gui.CONTROL_HEIGHT)
    editbox:SetAlignment('CENTER')
    editbox.enter = function(self) self:ClearFocus() end
    return editbox
end
-- Min margin (the owner, 2026-11-25: "We should also be able to filter on margin just like we do
-- for % of usual and least profit"): a filter of the list only until 2026-11-27, and the rule since, in Max %
-- of usual's place (the owner: "aren't these two sides of the same coin? can we consolidate and combine?"):
-- what is a deal (core/deal_rule.lua, judge, against the usual price) and what the list shows, at the price
-- each deal names (shown_deals). A change judges every deal again, as Min profit's does; none is lost.
-- The two boxes' words name what the player sees them hold to: the Margin and Profit columns, after the cut and the
-- deposits at the price named (core.lua, margin_of and assess), the same as the finder's bar against the usual price
-- leaves out. Until 0.11.3 they said "after the cut" alone (the owner, 2026-12-07: "make sure we have core definitions
-- of what constitutes each value"). Measured that day on the deal log's Resell deals of gear and other items at the
-- owner's settings, each bought and posted 2% under the cheapest for two days (tools/calibrate/post_price.py's replay):
-- the 553 both bars keep made 1,933g on 5,042g; the 534 the finder's bar alone would keep besides lost 812g (95% -1,160
-- to -486g), so the bar at the price named stays; the finder's bar dropped 2 of the 1,108 the price named would keep, too
-- few to weigh against opening more items a round, so it stays too.
do
    local unit = gui.row_label(action_row, '%')
    unit:SetPoint('RIGHT', action_row, 'RIGHT', 0, 0)
    M.margin_unit = unit -- (the end of row 1, at the body's edge)
    local editbox = rule_box(unit, gui.LABEL_GAP, 40)
    editbox:SetNumeric(true)
    editbox.change = function(self, user)
        local pct = tonumber(self:GetText())
        if user and pct and pct >= 0 and pct <= 1000 then
            tp.account_data.sniper_margin = pct
            settings_changed()
        end
    end
    editbox.focus_loss = function(self)
        self:SetText(tostring((deal_rule.settings())))
    end
    margin_input = editbox
    editbox:wheel_steps(0, 1000) -- (the wheel steps it by 1 while it is typed in: gui.editbox)
    local label = gui.row_label(action_row, 'Min margin')
    label:SetPoint('RIGHT', editbox, 'LEFT', -gui.LABEL_GAP, 0)
    margin_label = label
    hint(editbox, 'Min margin', 'The least Margin a deal shows with: its Profit, after the cut and deposits at the price named, as a share of what you pay. 20 is a fifth on top, 100 doubles your money.')
end
do
    local editbox = rule_box(margin_label, gui.GROUP_GAP, 60)
    editbox.formatter = function(text) -- (in the caution color, a thing to fix: red until 2026-11-26)
        return money.from_string(text) and text or tp.color.orange(text)
    end
    editbox.change = function(self, user)
        local amount = money.from_string(self:GetText())
        if user and amount then
            tp.account_data.sniper_profit = amount
            settings_changed()
        end
    end
    editbox.focus_loss = function(self)
        self:SetText(money.to_string(tp.account_data.sniper_profit, nil, true, nil, true))
    end
    profit_input = editbox
    editbox:wheel_steps(nil, nil, gui.wheel_money) -- (by 1 of its smallest coin while it is typed in: gui.editbox)
    local label = gui.row_label(action_row, 'Min profit')
    label:SetPoint('RIGHT', editbox, 'LEFT', -gui.LABEL_GAP, 0)
    profit_label = label
    hint(editbox, 'Min profit', 'The least Profit a Good or Maybe makes, after the cut and deposits at the price named, as 50s or 1g 20s: under it, a Skip. A trade good counts the lot Buy starts at.')
end
-- Clear, left of the rule (0.12.1; a player on CurseForge, 2026-12-07, between data loads: core.lua, clear_list). Red, as
-- what takes something away (gui.set_tone); faded while there is nothing to clear (update_deals).
CLEAR_WIDTH = 60
do
    local btn = gui.button(action_row)
    btn:SetPoint('RIGHT', profit_label, 'LEFT', -gui.GROUP_GAP, 0)
    gui.set_size(btn, CLEAR_WIDTH, gui.CONTROL_HEIGHT)
    btn:SetText('Clear')
    gui.set_tone(btn, 'undo')
    btn:SetMotionScriptsWhileDisabled(true)
    btn:Disable()
    btn:SetScript('OnClick', function() clear_list() end)
    hint(btn, 'Clear', 'Empties the table but for the deal picked. The next rounds list again whatever is still a deal.',
        gui.note('Faded while there is nothing to clear.'))
    M.clear_button = btn
end
-- Adjustable Deals row height, kept per account.
local function set_deals_row_height(delta)
    local height = tp.account_data.sniper_row_height or gui.TABLE_ROW
    height = tp.bounded(18, 36, height + delta)
    tp.account_data.sniper_row_height = height
    listing:SetRowHeight(height)
end
local function row_height_button(text, delta, anchor, relative)
    local btn = gui.button(action_row)
    gui.set_size(btn, 24, gui.CONTROL_HEIGHT)
    btn:SetText(text)
    btn:SetPoint('RIGHT', anchor, 'LEFT', -gui.GROUP_GAP, 0)
    btn:SetScript('OnClick', function() set_deals_row_height(delta) end)
    gui.hint(btn, delta > 0 and 'Taller rows' or 'Shorter rows',
        'Changes the height of rows in Deals. The setting is saved.')
    return btn
end
local row_height_minus = row_height_button('−', -2, clear_button)
local row_height_plus = row_height_button('+', 2, row_height_minus)
-- Bound the status text to the controls' left edge so it cannot draw underneath them.
status_label:SetWordWrap(false)
status_label:SetPoint('RIGHT', row_height_plus, 'LEFT', -gui.GROUP_GAP, 0)

-- (a line in the gap between the two rows until 2026-11-26, the second critique's issue 3: the window's own
-- row ends in a hairline now, frame.lua, and a tab's two rows go together; the one under them is below)


-- the Watch bar; since the owner's design one dropdown for what is watched
-- (Forever Categories + Search Favorites), and minimum Quality picker. Since 2026-11-26 the filter row,
-- and Look in (the critique's issue 8: "Watch", what the rounds look in, stood beside "Watch list", the
-- items with a max each, which went on 2026-11-26; the code keeps its first names, watch_*).
-- The dropdowns' widths, and what fits in them: a dropdown's words are small, between 8 from its left and
-- its arrow, 24 from its right; 5.7 a letter at that size (Seen 2026-11-25, the page tests' measure). Show
-- was 132 and its "3 ways, no endings" was cut to "3 ways, no endi..." (the owner's screenshot, 2026-11-26). 166 since
-- 0.10, its short form's "3 ways, 3 verdicts, ..." (23 letters; "tags" until then).
WATCH_WIDTH, QUALITY_WIDTH, SHOW_WIDTH = 132, 112, 166
-- what a dropdown says: all of it when it fits its width, else the short form
function M.fitted(text, width, short)
    return #text > floor((width - 32) / 5.7) and short or text
end
do
    local MAX_FAVORITE_ROWS = 12

    local watch_bar = filter_row

    local watch_label = gui.row_label(watch_bar, 'Look in')
    watch_label:SetPoint('LEFT', watch_bar, 'LEFT', 0, 0)
    M.look_in_label = watch_label

    -- one dropdown for what is looked in (the design: "Watch is a dropdown, not five buttons"): the whole
    -- house, or any of the categories and favorite searches, a check box each (the owner, 2026-11-24:
    -- "multi select like the show menu so we can pick and chose what we want on demand")
    local more_btn = gui.dropdown_button(watch_bar, WATCH_WIDTH)
    gui.set_size(more_btn, WATCH_WIDTH, gui.CONTROL_HEIGHT)
    more_btn:SetPoint('LEFT', watch_label, 'RIGHT', gui.LABEL_GAP, 0)
    M.more_button = more_btn
    local watch_menu, quality_menu, show_menu -- one open at a time

    local quality_title = gui.row_label(watch_bar, 'Quality')
    quality_title:SetPoint('LEFT', more_btn, 'RIGHT', gui.GROUP_GAP, 0)

    -- the qualities watched, a check box each, as the Show dropdown's (gui.drop_menu)
    local quality_btn = gui.dropdown_button(watch_bar, QUALITY_WIDTH)
    gui.set_size(quality_btn, QUALITY_WIDTH, gui.CONTROL_HEIGHT)
    quality_btn:SetPoint('LEFT', quality_title, 'RIGHT', gui.LABEL_GAP, 0)
    quality_btn:SetText('All')
    M.quality_button = quality_btn
    quality_menu = gui.drop_menu(quality_btn, 150, function()
        local items = {{header = 'Items of the quality'}}
        for _, quality in ipairs(QUALITIES) do
            local q, name = quality[1], quality[2]
            tinsert(items, {text = q == 4 and 'Epic and better' or name, checked = watching_quality(q), on_click = function()
                watch_quality(q, not watching_quality(q))
            end})
        end
        return items
    end)
    quality_btn:SetScript('OnClick', function() quality_menu.toggle() end)
    quality_btn.tip_anchor = 'ANCHOR_TOP'

    -- Show (the owner, 2026-11-23, when the design's Deals tab came without it: "we lost the dropdown
    -- where we could select what tag to filter on ... as well as the reason like disenchant, vendor,
    -- and resell, etc. please add this back"): which deals the list shows, a check box each: by how
    -- they pay, by their tag, and gear with an ending (the design's Hide "of the ..." gear box, here
    -- so the row fits the smallest window).
    local show_title = gui.row_label(watch_bar, 'Show')
    show_title:SetPoint('LEFT', quality_btn, 'RIGHT', gui.GROUP_GAP, 0)
    local show_btn = gui.dropdown_button(watch_bar, SHOW_WIDTH)
    gui.set_size(show_btn, SHOW_WIDTH, gui.CONTROL_HEIGHT)
    show_btn:SetPoint('LEFT', show_title, 'RIGHT', gui.LABEL_GAP, 0)
    show_menu = gui.drop_menu(show_btn, 230, function()
        local items = {{header = 'Ways of making money that count'}}
        for _, way in ipairs(show_ways_offered()) do
            tinsert(items, {text = SHOW_WORDS[way], checked = showing('ways', way), tip = show_tip(way), on_click = function()
                set_showing('ways', way, not showing('ways', way))
                update_show_button()
            end})
        end
        tinsert(items, {header = 'With the verdict'})
        for _, tag in ipairs(SHOW_TAGS) do
            tinsert(items, {text = tag_name(tag), checked = showing('tags', tag), tip = show_tip(tag), on_click = function()
                set_showing('tags', tag, not showing('tags', tag))
                update_show_button()
            end})
        end
        tinsert(items, {header = 'Gear with a random ending'})
        tinsert(items, {text = '"of the ..." gear', checked = tp.account_data.sniper_hide_endings ~= true, tip = show_tip('endings'), on_click = function()
            set_hide_endings(tp.account_data.sniper_hide_endings ~= true)
            update_show_button()
        end})
        -- (neither a check box nor a choice: it does something and the menu closes)
        tinsert(items, {text = 'Show every deal', on_click = function()
            show_everything()
            set_hide_endings(false)
            update_show_button()
        end})
        return items
    end)
    M.show_button, M.show_menu = show_btn, show_menu
    -- (one menu is open at a time, and they close with the tab: gui.drop_menu sees to both)
    show_btn:SetScript('OnClick', function() show_menu.toggle() end)
    show_btn.tip_anchor = 'ANCHOR_TOP'
    hint(show_btn, function() return 'Show: ' .. show_text(true) end,
        'Which of the deals found the list shows: by how they pay, by their verdict, and gear with a random ending. Nothing is searched again.')
    function M.update_show_button()
        show_btn:SetText(fitted(show_text(), SHOW_WIDTH, show_text(nil, true)))
    end

    -- What the rounds look in: the whole house, or any of its categories and of the favorite searches
    -- (gui.drop_menu). A check box keeps the menu open, so several are ticked in one visit; the two
    -- on top tick everything and nothing. Headed as the Quality and Show menus are, with what it holds.
    watch_menu = gui.drop_menu(more_btn, 246, function()
        local items = {
            {header = 'Look in for deals'},
            {text = 'Everything', checked = get_scope().kind == 'all', tip = 'The whole auction house: one question to it a round, which is the fastest way to look in all of it.',
                on_click = function() watch_everything() end},
            {text = 'Nothing', checked = watch_text() == 'Nothing', tip = 'Unticks every category and search, to tick the few you want.',
                on_click = function() watch_nothing() end},
            {header = 'Categories'},
        }
        for _, cat_name in ipairs(available_categories()) do
            tinsert(items, {text = cat_name, checked = watching_category(cat_name), on_click = function()
                watch_category(cat_name, not watching_category(cat_name))
            end})
        end
        tinsert(items, {header = 'Favorite searches'})
        local favs = favorite_scopes()
        if #favs == 0 then
            tinsert(items, {note = 'Pin a search on the Search tab to look in it'})
        end
        for i = 1, min(#favs, MAX_FAVORITE_ROWS) do
            local fav = favs[i]
            local label = tp.short_text(fav.name, 28) -- (a long name whole in its tip, before the search)
            tinsert(items, {text = label, checked = watching_favorite(fav.filter_string), tip = (label ~= fav.name and fav.name .. ': ' or '') .. fav.filter_string, on_click = function()
                watch_favorite(fav, not watching_favorite(fav.filter_string))
            end})
        end
        return items
    end)
    M.watch_menu, M.watch_menu_buttons = watch_menu, watch_menu.buttons

    M.quality_menu, M.quality_menu_buttons = quality_menu, quality_menu.buttons

    more_btn:SetScript('OnClick', function() watch_menu.toggle() end)
    more_btn.tip_anchor = 'ANCHOR_TOP'
    hint(more_btn, function() return 'Look in: ' .. watch_summary() end, function()
        local parts = {}
        for _, fav in ipairs(watched_favorites()) do
            tinsert(parts, fav.filter_string)
        end
        return #parts > 0 and table.concat(parts, '   ') or nil
    end, 'Where the rounds look: everything, or any categories and the Search tab\'s favorite searches. Tick as many as you like; less makes a round faster.')

    hint(quality_btn, function() return 'Quality: ' .. quality_text() end,
        'The qualities an item may have to be looked at. Tick as many as you like. Gray items are always left out.')

    function M.update_scope_controls()
        more_btn:SetText(fitted(watch_text(), WATCH_WIDTH, watch_text(true)))
        quality_btn:SetText(fitted(quality_text(), QUALITY_WIDTH, quality_text(true)))
    end
    -- for the rest of row 2, built below
    M.watch_row = watch_bar
    M.quality_anchor = show_btn
end


gui.horizontal_line(frame, -(gui.CONTENT_TOP - gui.ROW_TOP / 2))

-- Row 2 goes on after Show with Only what sells and the price history notice. It ended with the summary
-- ("94 deals · 10 good for +10g 4s 63c") until 0.6.2: the figures say it now (figures_row).

-- A check button with its words right of it and a tooltip of a title and lines of text
local function option_box(anchor, gap, text, lines, on_click)
    local checkbox = gui.checkbox(filter_row)
    checkbox:SetPoint('LEFT', anchor, 'RIGHT', gap, 0)
    checkbox:SetScript('OnClick', function(self)
        on_click(self:GetChecked() and true or false)
    end)
    -- (the square, then its words a LABEL_GAP right of it, as every check button has them: gui.set_kind)
    local label = gui.row_label(filter_row, text)
    label:SetPoint('LEFT', checkbox, 'RIGHT', gui.LABEL_GAP, 0)
    label:SetJustifyH('LEFT')
    checkbox.label = label
    -- the first line in white, what it needs after it in gray (a function: words that change)
    local need = lines[2]
    hint(checkbox, text, lines[1], type(need) == 'function' and function() return gui.note(need()) end or gui.note(need))
    return checkbox
end
-- the sale guard (set_sells_only in core.lua); enabled once what sells is known (update_controls: our data in
-- use, or two Full scans compared), and says which (the settings' row says the same: price.sells_needs)
M.sells_only_checkbox = option_box(quality_anchor, gui.GROUP_GAP, 'Only what sells',
    {'Hides items seen not selling: enough of their listings ended in 14 days and none sold. Deals under vendor price, and items too new to tell, stay.',
        function() return price.sells_needs() end},
    function(on) set_sells_only(on) end)
-- after the boxes: the price history notice (history_notice), or that our data is old (price.stale_notice).
-- Since 2026-11-26 in ROW_FONT, and in a few words that fit what the row leaves at the smallest window
-- (notice_short): the whole notice ran past the window's edge ("The prices are 3h old, so more items need
-- checking. /reload reads the newest the fetch has brought."); it is said on mouse over. A notice about Full
-- scans says where the button is (NOTICE_POINTER): the title bar's Scan since 0.10 (item 14; the window's own Full
-- scan at the bottom left until then, and " · press Full scan, top right", in the window's row, until that row went on
-- 2026-11-26). (It had a Full scan button of its own until 2026-11-26, the renderer: two on the page.)
NOTICE_POINTER = ' · Scan, top right'
do
    local label = gui.label(filter_row, gui.ROW_FONT)
    label:SetPoint('LEFT', sells_only_checkbox.label, 'RIGHT', gui.GROUP_GAP, 0)
    label:SetJustifyH('LEFT')
    notice_label = label
    notice_hover = gui.hint_text(label, function() return notice_title end, function() return notice_full end,
        function() return notice_scans and gui.note('Scan, top right, runs one: it records every price, one every 15 minutes.') end)
    notice_hover:Hide()
end
-- (the notice ends at row 2's right end. A link there, "26 Skips hidden · show", hid the Skips until clicked from 0.10's
-- item 17 until 2026-12-03, beside Show's Skip box that does the same: the owner, in game, "The hide skips button in the
-- top right is not needed, we already have this filter in the "Show" dropdown and they current collide". Show's Skip,
-- unticked by default, is the one way now: core/deal_rule.lua, hidden.)
notice_label:SetPoint('RIGHT', filter_row, 'RIGHT', 0, 0)
-- a notice in the few words the row shows: its own short form (history_notice's third value), else its
-- first words, up to a comma, a stop or a semicolon
function M.notice_short(text, short)
    return short or strmatch(text, '^[^,.;]+') or text
end

-- Trade Prince (0.6.2; the owner, 2026-11-25: "you can use some of the screen space to show this in a
-- better way by making the table take up a bit less space", and of the Results and Auctions figures:
-- "make a similar pass for the other pages so this principle carries across the entire addon"): figures
-- between the controls and the table (gui.figures), in place of the summary that ended row 2 ("7 deals ·
-- 2 good for +55s 68c"). Worked out when the deals change (update_deals), never each frame; a tile's
-- texts are touched only when they change (tile:set). Four since 2026-11-26 (the critique's issues 1 and
-- 7: the first counted the deals it says to skip; This round said what the status line beside Pause says,
-- and is its tip now; Watch list what the window's top row said, until the watch list went on 2026-11-26):
--   Good now              how many deals the table shows that can still be bought are Good, as the tab's
--                         count; the note how many are other (Skip, no tag), and how many deals
--                         found Show hides (by way, tag or "of the ..." gear: shown_deals), or while the
--                         mouse holds the rows how many new ones went in at the bottom (follow_mouse in
--                         core.lua: with a long list they may be out of sight)
--   Maybe now             how many are Maybe (0.10, item 12: Good now's note said it until then); the note what
--                         their lots make if sold, after the cut. Good now and Maybe now filter the table: a
--                         click lists only their deals (verdict_shown), again all of them (gui.figures, spec.filter)
--   Profit of Good deals  what the Good deals shown make together at their lots (gear: its auctions at its price),
--                         after the cut (deal_total)
--   Bought today          what today's Deals purchases cost (bought_today); the note their units and the
--                         Good ones among them
--   Best now              the Good deal that makes the most at its lot, by its name in its quality color;
--                         the note its Profit each, its lot and its Trust, as its row says them. A click
--                         selects it, as a click on its row does (select_best)
-- No icons (2026-11-26, the minimal look: the figures draw none). Each tile is as wide as its words need at
-- the smallest window, by weight (the page test's "fits"); Best now's name takes what is left, and a
-- name longer than its tile ends in "..." (a label is one line: gui.label), all of it on mouse over.
local drawn = {}
figures_row = gui.figures(frame, {
    {title = 'Good now', weight = .8, filter = 'buy',
        tip = 'The Good deals you can still buy, the tab\'s count. Under it: how many others (Skip, no verdict) Show hides, or new ones at the bottom while the mouse holds the rows.'},
    {title = 'Maybe now', weight = .75, filter = 'slow',
        tip = 'The Maybe deals you can still buy: less sure than Good to sell at the named price in two days. Under it: what their lots make, after the cut and the deposits likely lost.'},
    -- (.85, Good now 1 and Best now 1.3 until 0.10: compact at the smallest window its value was cut, "+78...")
    {title = 'Profit of Good deals', weight = 1.15,
        tip = 'What the Good deals in the table make together if bought and sold: each at its lot, after the cut and the deposits likely lost.'},
    {title = 'Bought today', weight = .85,
        tip = 'What you paid today on the Deals tab, on this realm and faction. Under it: how many units, and how many were Good when bought. What they made: the Results tab.'},
    -- (its value is a name: at the title size, not a figure's, so more of it fits)
    {title = 'Best now', weight = .72, value_size = gui.TEXT_SIZES.title,
        tip = function()
            local best = drawn.best
            return 'The Good deal whose lot makes the most, after the cut and the deposits likely lost. Under it: its Profit each, lot ("×20") and Trust.'
                .. (best and best.name and ('\n\nNow: ' .. best.name .. '.') or '')
        end,
        click = 'select it, as a click on its row does', action = 'Select', on_click = function() select_best() end},
}, {filter = function() return verdict_shown ~= 'all' and verdict_shown or nil end, set_filter = function(key) set_verdict_shown(key or 'all') end})
figures_row:SetPoint('TOPLEFT', tp.frame.content, 'TOPLEFT', 0, 0)
figures_row:SetPoint('TOPRIGHT', tp.frame.content, 'TOPRIGHT', 0, 0)
-- Expanded or compact by their toggle at their right end (gui.figures_toggle, 2026-12-02), the table under them.
-- (The notice at row 2's end fits the room there at the smallest window: the page test's "fits: row 2".)
figures_toggle = gui.figures_toggle(figures_row, {{frame.listing, 'TOPLEFT'}}, 'Sniper')
-- (by their first names: deals_figure is Good now, good_figure Profit of Good deals)
M.deals_figure = figures_row.tiles[1]
M.maybe_figure = figures_row.tiles[2]
M.good_figure = figures_row.tiles[3]
M.bought_figure = figures_row.tiles[4]
M.best_figure = figures_row.tiles[5]

-- The deals counted for the figures, in one pass over the deals shown, into one table: update_deals runs
-- up to twice a second during a round, so nothing is built per deal. open, gone: the deals still to buy
-- and those gone; good, maybe: the open ones by their tag; profit: what the Good ones' lots make; best,
-- best_made: the Good one whose lot makes the most, and that (the first of equals);
-- below: the open ones found since the mouse came onto the rows. hidden: the deals still to buy Show
-- keeps out, as shown_deals counted them (its second value: by way, tag and "of the ..." gear).
local counts = {}
function M.deal_counts(shown, hidden)
    local c = counts
    c.open, c.gone, c.good, c.maybe, c.profit, c.maybe_profit, c.below, c.best, c.best_made = 0, 0, 0, 0, 0, 0, 0, nil, 0
    c.hidden = hidden and hidden.ways + hidden.tags + hidden.endings or 0
    local since = held_since()
    for _, deal in ipairs(shown) do
        if deal.deal_gone then
            c.gone = c.gone + 1
        else
            c.open = c.open + 1
            local verdict, each = deal_verdict(deal)
            if verdict == 'buy' then
                local made = max(0, deal_total(deal, each or deal.deal_profit or 0)) -- Trade Prince: their lots, gear's auctions at its price
                c.good, c.profit = c.good + 1, c.profit + made
                if not c.best or made > c.best_made then
                    c.best, c.best_made = deal, made
                end
            elseif verdict == 'slow' then
                c.maybe, c.maybe_profit = c.maybe + 1, c.maybe_profit + max(0, deal_total(deal, each or deal.deal_profit or 0))
            end
            if since and (deal.deal_found or 0) >= since then
                c.below = c.below + 1
            end
        end
    end
    return c
end

-- The figures that follow the deals and the purchases (update_deals; a purchase marks the deals changed:
-- core.lua, log_purchase). Their texts are built only when one of DRAWN_FROM changed, as the counts
-- (deal_counts) hold them with whether a round has run, what was bought today (bought_today: units, cost
-- and the Good units) and what Best now says of its deal (its Profit each, its lot and its Trust, as its
-- row keeps them: shown_profit, trust_text). hidden: as shown_deals gives it.
local DRAWN_FROM = {'open', 'gone', 'good', 'maybe', 'profit', 'maybe_profit', 'below', 'hidden', 'rounds', 'bought', 'bought_cost', 'bought_good',
    'best', 'best_each', 'best_lot', 'best_trust'}
function M.update_deal_figures(shown, hidden)
    local c = deal_counts(shown, hidden)
    c.rounds = round_count() > 0
    c.bought, c.bought_cost, c.bought_good = bought_today()
    local best = c.best
    c.best_each, c.best_lot, c.best_trust = best and shown_profit(best), best and deal_units(best), best and (trust_text(best))
    local same = true
    for _, name in ipairs(DRAWN_FROM) do
        if drawn[name] ~= c[name] then
            same, drawn[name] = false, c[name]
        end
    end
    if same then
        return c
    end
    -- "2"; "40 other · 93 hidden", or "2 new at the bottom" while the mouse holds the rows (in white, a state in
    -- words, since 2026-11-26: it was green, the color of money made). The Maybe ones have their own figure since 0.10
    -- (item 12: "3 Maybe · " led this note until then, in its verdict's color, the note's gray for none).
    deals_figure:set(tostring(c.good), c.below > 0 and tp.color.text.enabled(format('%d new at the bottom', c.below))
        or format('%d other', c.open - c.good - c.maybe) .. (c.hidden > 0 and format(' · %d hidden', c.hidden) or ''))
    -- "3"; "+1g 20s if sold" (in its verdict's color while there are any; the note's gray for none)
    maybe_figure:set(c.maybe > 0 and verdict_tag('slow', nil, tostring(c.maybe)) or '0',
        c.maybe > 0 and money.signed(c.maybe_profit, true) .. ' if sold' or '')
    -- (amounts in two coins: a figure is about 200 wide at the smallest window)
    good_figure:set(c.good > 0 and money.signed(c.profit, true) or 'None', c.good > 0 and 'after the cut' or 'no Good deal')
    -- (nothing bought: "None", said once; "None yet" over "none bought today" until the final critique)
    bought_figure:set(c.bought > 0 and money.to_short(c.bought_cost) or 'None',
        c.bought > 0 and format('%d bought · ', c.bought) .. (c.bought_good > 0 and verdict_tag('buy', nil, c.bought_good .. ' Good') or '0 Good')
        or '')
    -- "Thick Leather"; "+55c ×20 · Good 100"
    if best then
        best_figure:set(tp.quality_text(best.name or '?', best.quality), money.signed(c.best_each, true)
            .. (c.best_lot > 1 and format(' ×%d', c.best_lot) or '') .. ' · ' .. verdict_tag('buy', nil, c.best_trust))
    else
        best_figure:set('None yet', c.rounds and 'no Good deal now' or 'Start looks for them')
    end
    -- (the buy bar's idle line named Best now's deal too until 2026-11-26, the second critique's issue 6:
    -- said twice; it names the keys now, gui/buy_bar.lua, idle_text)
    return c
end

-- Best now's click: its deal selected and opened, as a click on its row does (auction_listing's OnClick,
-- then click_deal): selected when it was not, let go when it was
function M.select_best()
    local best = drawn.best
    if not best then
        return
    end
    -- (a Good deal: with Maybe now picked it is not listed, so the table lists all again)
    if verdict_shown == 'slow' then
        set_verdict_shown('all')
    end
    local selection = listing:GetSelection()
    if not selection or selection.record ~= best then
        listing:SetSelectedRecord(best)
    else
        listing:SetSelectedRecord()
    end
    click_deal(best)
end

-- The keys Next deal and Previous deal (step 1 or -1; main.lua, KEY_ACTIONS): the row under or
-- over the selected one, as the table is sorted (the first row when none is), selected and opened as a
-- click on its row does: auction_listing's OnClick selects it, and update_selection (core.lua) opens it,
-- here at once rather than at the next frame. (click_deal is not called: it lets go of a deal already
-- open, what a second click on a row means, and a key always moves on.) Scrolled into sight; at either
-- end the selection stays. True when it moved.
function M.step_deal(step)
    local rows, selection, at = listing.rowInfo, listing:GetSelection(), nil
    if selection then
        for i, row in ipairs(rows) do
            if row.children[1] == selection then
                at = i
                break
            end
        end
    end
    local i = at and at + step or 1
    local row = i >= 1 and rows[i]
    if not row then
        return false
    end
    listing:SetSelectedRecord(row.children[1].record)
    update_selection()
    -- in sight: the table shows its rows from the scroll offset on (one row each deal, one_row_each)
    local offset, shown = FauxScrollFrame_GetOffset(listing.scrollFrame), #listing.rows
    if shown > 0 and (i <= offset or i > offset + shown) then
        listing.scrollBar:SetValue((i <= offset and i - 1 or i - shown) * listing.ROW_HEIGHT)
    end
    return true
end

-- What Show hides when it hides every deal found, for the empty table (hidden: shown_deals' counts):
-- "Show hides 93 deals found: 93 pay only by Blackwater, unticked. ..."
function M.hidden_text(hidden)
    local parts = {}
    if hidden.ways > 0 then
        local ways = {}
        for _, way in ipairs(show_ways_offered()) do
            if not showing('ways', way) then tinsert(ways, SHOW_WORDS[way]) end
        end
        tinsert(parts, format('%d %s only by %s, unticked', hidden.ways, hidden.ways == 1 and 'pays' or 'pay', table.concat(ways, ' or ')))
    end
    if hidden.tags > 0 then
        local names = {}
        for _, tag in ipairs(SHOW_TAGS) do
            if not showing('tags', tag) then tinsert(names, tag_name(tag)) end
        end
        tinsert(parts, format('%d with the verdict %s, unticked', hidden.tags, table.concat(names, ' or ')))
    end
    if hidden.endings > 0 then
        tinsert(parts, format('%d %s "of the ..." gear', hidden.endings, hidden.endings == 1 and 'is' or 'are'))
    end
    return format('Show hides %s found: %s.\nTick them under Show to see them, or click Show every deal there.',
        tp.count_text(hidden.ways + hidden.tags + hidden.endings, 'deal'), table.concat(parts, '; '))
end

-- Which verdict the table lists, by a click on Good now or Maybe now (0.10, item 12, decision 29): 'all', 'buy' (Good)
-- or 'slow' (Maybe), on top of Show. The figures count every deal Show lets through. Kept while the game runs, not saved.
verdict_shown = 'all'
function M.set_verdict_shown(key)
    if key ~= verdict_shown and (key == 'all' or key == 'buy' or key == 'slow') then
        verdict_shown = key
        update_deals()
    end
end
-- the deals of shown the table lists: all of them, or those of the verdict its figure picked (a new list then). Skips
-- are Show's to hide (0.10, item 17, decision 32: "26 of 34 rows were Skips"; its Skip box unticked by default since
-- 2026-12-03, in place of a link of its own); ticked, they are listed dimmed (row_dim).
function M.by_verdict(shown)
    if verdict_shown == 'all' then
        return shown
    end
    local kept = {}
    for _, deal in ipairs(shown) do
        if kept_verdict(deal) == verdict_shown then
            tinsert(kept, deal)
        end
    end
    return kept
end
-- whether Show hides the Skips and nothing else of what it hides (the empty table then says so in its own words)
function M.only_skips_hidden(hidden)
    return hidden.tags > 0 and hidden.ways == 0 and hidden.endings == 0 and not showing('tags', 'skip')
        and showing('tags', 'buy') and showing('tags', 'slow') and showing('tags', 'none')
end

-- the table follows the deals; called when they change
function M.update_deals()
    local shown, hidden = shown_deals()
    local listed = by_verdict(shown)
    listing:SetDatabase(listed)
    -- (Enable and Disable redraw the button, and only when its state changes: gui.button. SetEnabled would not redraw it)
    if clearable() then clear_button:Enable() else clear_button:Disable() end
    update_first_steps(#listed)
    local c = update_deal_figures(shown, hidden)
    figures_row:light_filter()
    -- the design: how many deals there are to buy, in green on the tab, seen from any tab. The Good ones
    -- since 2026-11-26 (the critique's issue 1: it counted the deals the tab says to skip), as Good now
    tp.set_tab_count('Sniper', c.good, tp.color.green)
    if #listed > 0 or first_steps:IsShown() then
        empty_label:SetText('')
    elseif #shown > 0 then
        empty_label:SetText(verdict_shown == 'buy' and 'No Good deal now. Good deals show here as the rounds find them; click Good now again to list every deal.'
            or 'No Maybe deal now. Click Maybe now again to list every deal.')
    elseif c.hidden > 0 and only_skips_hidden(hidden) then
        empty_label:SetText(format('No Good or Maybe deal now. %s found, which the rounds judge unlikely to sell at their price: tick Skip under Show to list them.',
            tp.count_text(hidden.tags, 'Skip')))
    elseif c.hidden > 0 then
        -- Trade Prince (2026-11-26): the owner's table was empty while Show hid 93 deals found
        empty_label:SetText(hidden_text(hidden))
    elseif running and price.data_active() then
        -- Trade Prince: with our data no Full scans are needed first
        empty_label:SetText('No deals yet. ' .. (get_scope().kind == 'all' and #watched_qualities() == #QUALITIES and 'The whole auction house' or tp.trim(watch_summary()))
            .. ' is checked every round against the usual prices from every listing on this house; gray items are left out.')
    elseif running then
        local looking = (get_scope().kind == 'all' and #watched_qualities() == #QUALITIES) and 'the auction house (gray items skipped)' or watch_summary()
        empty_label:SetText('No deals yet. Looking in ' .. looking .. '.\nUsual-price deals need ' .. deal_rule.MIN_DAYS .. ' days of Full scans.')
    else
        empty_label:SetText('No deals listed. Press ' .. (round_count() > 0 and 'Resume' or 'Start') .. ' to look in ' .. watch_summary() .. ' for deals.')
    end
end

do
    local last_run, last_status, last_ignored, last_notice, last_sales
    -- the controls follow the state; only touched when something changed
    function M.update_controls()
        update_first_steps()
        -- the design: Pause while it runs; Resume once it has run; Start before that
        local run_text = running and 'Pause' or round_count() > 0 and 'Resume' or 'Start'
        if run_text ~= run_button:GetText() then
            run_button:SetText(run_text)
        end
        if running ~= last_run then
            last_run = running
            -- (2026-11-26, the critique's issue 14: Pause set its own font here, and kept it for the rest
            -- of the session; the button's look is gui's alone)
            if running then
                gui.set_default(run_button)
            else
                gui.set_primary(run_button)
            end
            update_deals()
        end
        -- one line: the state, then what it does; the round's figures and how long it has waited for a gear
        -- deal on its mouse over (round_text). The state white, orange while paused or held for a gear deal
        -- (2026-11-26, the critique's issue 5: Scanning was green, the color of money made): nothing new is
        -- found then
        local title, detail = status()
        local paint = (title == 'Paused' or title == 'Held') and tp.color.orange or tp.color.text.enabled
        -- (what it does in the note gray: it says something, and the dimmest is for what cannot be used)
        local text = paint(title) .. tp.color.gray(' · ' .. detail)
        -- (what the figures say went after it while they could be hidden, until 2026-12-02: they always show now)
        if text ~= last_status then
            last_status = text
            status_label:SetText(text)
        end
        -- the price history notice; redrawn, and its button shown or hidden, only when it changes
        local notice, kind, short = history_notice(time(), tp.account_data.replicate_time, deal_rule.history_days_seen(), history_days_known)
        -- Trade Prince: with our data or TSM's in use the usual prices do not wait for Full scans
        -- (but they do go stale: the game reads the data at login and /reload only)
        if price.data_active() or price.tsm_active() then
            notice, kind = price.stale_notice()
            short = nil
        end
        -- (with nothing to warn of it says nothing: the window's toolbar has the prices' age)
        -- Trade Prince: the sale guard needs our data; without it the box is off and says why
        local sales = price.sales_known()
        if sales ~= last_sales then
            last_sales = sales
            if sales then sells_only_checkbox:Enable() else sells_only_checkbox:Disable() end
            sells_only_checkbox:SetChecked(sales and tp.account_data.sniper_sells_only ~= false)
        end
        if notice ~= last_notice then
            last_notice = notice
            -- (in a few words; all of it on mouse over. One about Full scans points at the window's button.)
            local words = notice and notice_short(notice, short)
            notice_scans = notice and kind ~= 'data'
            notice_label:SetText(notice and ((kind == 'stale' or kind == 'data') and tp.color.orange(words) or tp.color.label.enabled(words))
                .. (notice_scans and tp.color.gray(NOTICE_POINTER) or '') or '')
            notice_title, notice_full = kind == 'data' and 'Prices' or 'Full scans', notice
            if notice then notice_hover:Show() else notice_hover:Hide() end
        end
        local ignored = ignored_count()
        if ignored ~= last_ignored then
            last_ignored = ignored
            unignore_button:SetText('Unignore all (' .. ignored .. ')')
            gui.set_size(unignore_button, 104, 16)
            unignore_button.wanted = ignored > 0
            sheet.place_links()
        end
    end
end

function tp.event.LOADED()
    margin_input:SetText(tostring((deal_rule.settings())))
    profit_input:SetText(money.to_string(tp.account_data.sniper_profit, nil, true, nil, true))
    listing:SetRowHeight(tp.account_data.sniper_row_height or gui.TABLE_ROW)
    update_show_button()
    update_scope_controls()
    -- (0.10.0) the gold changed (PLAYER_MONEY: Code, an event of Forever's, tests/forever_api.lua): the Buy column's
    -- orange follows it, while the tab is shown (it is drawn again as it opens)
    tp.event_listener('PLAYER_MONEY', function() gold_changed() end)
end
function M.gold_changed()
    if frame:IsVisible() then update_deals() end
end
