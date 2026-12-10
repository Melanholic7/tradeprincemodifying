select(2, ...) 'tp.tabs.sell'

local tp = require 'tp'
local money = require 'tp.util.money'
local results = require 'tp.core.results'
local outcomes = require 'tp.core.outcomes'
local owned = require 'tp.core.owned' -- Trade Prince: your auctions up, for the figures
local held = require 'tp.core.held' -- Trade Prince 0.11: what you hold from the Deals tab, each lot with its plan
local post_price = require 'tp.core.post_price' -- Trade Prince 0.11.3: the one price to post at

-- (the floor and the ceiling that bound the price picked by itself are core/post_price.lua's, bounded, beside the one
-- price to post at, 0.11.3, and so is what buyers paid holding it down since 0.12.0, pick; break-even went in 0.11.4,
-- post_price.bounded says why)

-- The usual price and what buyers paid of late at the house open (0.11: Blackwater's at Blackwater, plain items, and none
-- where nothing says Blackwater's: no bound rather than another house's), as the price picked by itself goes by them
-- (core/post_price.lua, figures).
function M.house_prices(key, id)
    local _, paid, usual = post_price.figures(key, id, outcomes.open_house())
    return usual, paid
end

-- The price the Sell tab picks by itself for an item (core.lua, auto_price_of; any item: the one picked, or a Post all
-- row before its turn), as a selection: the one price to post at (core/post_price.lua, pick: 2% under the lower of the
-- cheapest other listing just read and what buyers paid of late, else 2% under what buyers paid, else the usual price,
-- at the house open), then the floor and the ceiling (post_price.bounded; they only move a price from a listing). A Deals purchase
-- the same, whatever it cost (0.11.4: what it lost is said beside, rules.lua's note facts). nil when nothing gives one.
--   unit_price   the price; basis: 'cheapest', 'paid' or 'usual'; candidate: the price before rule moved it
--   rule         what moved it ('cap': what buyers paid, 'floor' or 'ceiling'), else nil; capped: what buyers paid held it down
--   cheapest, usual, paid   what it came from; auto: true (a price worked out, posted as it is: core.lua, selection_price)
-- Until 0.11.3 the cheapest listing was matched (one step under in Undercut mode), a Deals purchase started from the price
-- its deal named while that was under the cheapest, and nothing was over 1.3 times what buyers paid: the owner,
-- 2026-12-07, "we shouldn't have the deals tab name one price and the sell tab name another price".
function M.picked_price(cheapest, stack_size, item)
    local key, id = item.key, item.item_id
    local usual, paid = house_prices(key, id)
    local unit_price, basis, rule, candidate, capped = post_price.pick(cheapest, paid, usual)
    if not unit_price then
        return
    end
    return {auto = true, unit_price = unit_price, candidate = candidate, basis = basis, rule = rule, capped = capped,
        cheapest = cheapest, usual = usual, paid = paid, stack_size = stack_size}
end

-- What the note under the price says when a rule set it: in full on the note's mouse over (rule_note), and
-- shorter for its one line, the longest first (rule_lines; core.lua, note_line takes the longest that fits).
-- Trade Prince (2026-11-26, the final critique's issue 12): under "Match lowest" the line said "Your floor,
-- 50% of the usual price" where the price shown was not the lowest listed; it says the price was moved, and
-- from what: "Raised to your floor, 50% of usual; the lowest is 8s 50c (37%)." The share is of the usual
-- price, as the price's own % of usual beside it.
local function moved_from(selection)
    if selection.capped and selection.rule ~= 'cap' then
        return post_price.paid_words() -- (what buyers paid held it down, then a bound moved it)
    elseif selection.basis == 'paid' then
        return post_price.paid_words()
    elseif selection.basis == 'usual' then
        return 'the usual price'
    end
    return post_price.rule_words()
end
local function share_of_usual(selection)
    local usual = selection.usual
    return usual and usual > 0 and selection.candidate and format(' (%d%%)', tp.round(100 * selection.candidate / usual)) or ''
end
-- the rule's words: the full one, the short one, and the short one with its bound
local function moved_words(selection)
    if selection.rule == 'cap' then
        local bound = 'Lowered to ' .. post_price.paid_words()
        return bound, 'Lowered under what buyers pay', bound
    elseif selection.rule == 'floor' then
        local bound = format('Raised to your floor, %d%% of usual', post_price.floor_share() or 0)
        return bound, 'Raised to your floor', bound
    end
    local bound = format('Lowered to your ceiling, %d%% of usual', post_price.ceiling_share() or 0)
    return bound, 'Lowered to your ceiling', bound
end
function M.rule_note(selection)
    local label = tp.color.label.enabled
    local full = moved_words(selection)
    return label(full .. '; ' .. moved_from(selection) .. ' is ') .. money.to_string(selection.candidate or 0, true) .. label(share_of_usual(selection) .. '.')
end
function M.rule_lines(selection)
    local label = tp.color.label.enabled
    local _, short, bound = moved_words(selection)
    local lowest = label('; was ') .. money.to_short(selection.candidate or 0)
    return {label(short) .. lowest .. label(share_of_usual(selection)), label(short) .. lowest, label(bound)}
end

-- The cheapest other listing of an item's rows as the Sell tab read them (record_auction: unit_price, count, stack_size,
-- own): core/post_price.lua's, your own left out and bait passed over (history.bait_line over the other sellers'
-- listings; known: a market of the item from elsewhere, for when fewer units than its depth are listed). Second value:
-- what was passed over, {price, units} (the lowest price and all their units), or nil.
local function units_of(record)
    return (record.count or 1) * (record.stack_size or 1)
end
function M.cheapest_listing(records, known)
    local flat = {}
    for _, record in pairs(records or empty) do
        if not record.own then
            tinsert(flat, record.unit_price)
            tinsert(flat, units_of(record))
        end
    end
    local low, bait, bait_units = post_price.cheapest_other(flat, known)
    return low, bait and {price = bait, units = bait_units} or nil
end


-- What posting one must bring for a purchase to pay for itself (outcomes.break_even): what one cost (lots: a held
-- summary, core/held.lua: over every lot of it you hold), plus the auction house cut on the sale (the open house's, where
-- it is posted: Blackwater's there), plus the deposits of the postings expected not to sell, from the deposit the Sell
-- tab has seen (deposits.expected_loss), as the Deals tab counts the deal's profit. (One deposit until 0.10.0, whatever
-- share of postings sells.)
function M.break_even(lots, key)
    return (outcomes.break_even(ceil(lots.paid or lots.price or 0), key, tonumber(strmatch(key, '^(%d+)'))))
end

-- The facts the note under the price has of a Deals purchase (core.lua, note_facts): what you paid
-- and the price the deal named (unless that is the price), on its mouse over only; and, in orange, when
-- the price is under break-even, the note's line before any other. nil when the item was not bought on
-- the Deals tab.
-- Since 0.11 (decision 40) by the lots you hold (core/held.lua), and first when they were bought to sell at the other
-- house: "Bought to sell at the Blackwater AH" (rank plan; the owner: "I should always be able to hover an item and it
-- should clearly communicate if I should sell it at blackwater, normal ah, vendor, etc.").
function M.purchase_facts(item, price, named_set)
    local lots = held.summary(item.key)
    if not lots then
        return
    end
    local label, orange = tp.color.label.enabled, tp.color.orange
    local plan = lots.plan
    local here = plan.sell == outcomes.open_house()
    local named = not named_set and lots.price
    local facts = {{text = label('You paid ') .. money.to_string(ceil(lots.paid or 0), true) .. label(' on the Deals tab')
        .. (named and label('; it named ') .. money.to_string(named, true) .. (here and '' or label(' at the ' .. held.sell_words(plan))) or '')}}
    if not here then
        local sell, _, step = held.words(lots)
        local where = held.sell_words(plan)
        tinsert(facts, {rank = 'plan', text = orange(sell .. ': ') .. label((step or 'bought for it') .. '.') .. (named and label(' It named ') .. money.to_string(named, true) .. label(' there.') or ''),
            lines = {orange('Bought to sell at the ' .. where), orange('Bought for the ' .. where)}})
    end
    -- (0.11.1) what came back unsold or cancelled (0.11.3: said so, as the tooltip's "came back unsold" counts what ran out
    -- alone) and the deposits those postings lost: spent already, so Results counts them
    -- against the lot; break-even stays what the next posting must bring (the owner, 2026-12-05: "sometimes we will have to
    -- post multiple times before they sell ... this loss of deposit should be taken into account in our results")
    if lots.back then
        tinsert(facts, {rank = 'back', text = label(format('%d came back unsold or cancelled', lots.back)) .. (lots.lost and label(': ') .. money.to_string(lots.lost, true)
            .. label(' in deposits lost so far, counted on Results') or label('.'))})
    end
    local even = break_even(lots, item.key)
    if price > 0 and price < even then
        tinsert(facts, {rank = 'break_even', text = orange('Under break-even, ') .. money.to_string(even, true) .. orange(': what you paid, the cut and the deposits likely lost'),
            lines = {orange('Under break-even: ') .. money.to_short(even), orange('Under break-even')}})
    end
    return facts
end

-- The posting queue: the bag items whose best way to pay is posting them (outlets.lua), in the bag
-- list's order. After an item is posted (all of it), the Sell tab goes on to the next of these,
-- skipping what is better sold to a vendor, disenchanted or kept; one click a post, as always.
-- Since 0.11: posting here is the way of the house open (outcomes.here_kind: Blackwater's at Blackwater), and a Deals
-- purchase goes by its plan (core/held.lua): posted at the house it was bought to sell at, skipped at the other.
function M.worth_posting(record)
    local lots = record.key and held.summary(record.key)
    if lots and lots.plan.sell then
        return lots.plan.sell == outcomes.open_house()
    end
    local here = outcomes.here_kind()
    local outlet = bag_outlet(record)
    if not outlet or outlet.kind == here then
        return true
    end
    -- skipped only when posting has a value and something else beats it (or it is kept): an item
    -- without a price yet stays in the queue
    if outlet.kind == 'keep' then
        return false
    end
    for _, way in ipairs(outlet.ways or empty) do
        if way.kind == here then
            return false
        end
    end
    return true
end

function M.queue(records)
    local list = {}
    for _, record in ipairs(records or visible_inventory()) do
        if record.count > 0 and worth_posting(record) then
            tinsert(list, record)
        end
    end
    return list
end

-- Trade Prince 0.6.2 (the owner, 2026-11-25: a table may take less room so a page shows its facts
-- better): the Sell tab's figures, across the top of its page since 2026-11-26 (frame.lua, update_bag_summary),
-- worked out each time the bag list is filled (core.lua, update_inventory_listing), never every
-- frame. records: the list's items. One table, filled again each time:
--   items, value, unpriced      the list: how many items, what they bring each by its best way (the
--                               rows' values, bag_line; "Worth about" under the list until 0.6.2), how
--                               many have no price
--   posting, posting_value      the items best posted (posting is their best way, and none is kept)
--                               and what posting them brings after the cut and the deposits expected
--                               lost (bag_line's value)
--   bought, paid, named, under  the Deals tab's purchases in the list bought to sell here
--                               (results.newest_purchase, named_price): how many, what was paid for the
--                               units in the bags and what their deals named for them, and how many sell
--                               under break-even now (what buyers pay, bag_line's sells_at, under
--                               break_even)
--   purchases                   each of those, for the figure's mouse over (purchases_tip): {record,
--                               entry (its purchase), named, even (its break-even), under}
local figures = {purchases = {}}
function M.sell_figures(records)
    local f, purchases = figures, figures.purchases
    f.items, f.value, f.unpriced, f.posting, f.posting_value = #records, 0, 0, 0, 0
    f.bought, f.paid, f.named, f.under = 0, 0, 0, 0
    tp.wipe(purchases)
    for _, record in ipairs(records) do
        local line = bag_line(record)
        if line.value then
            f.value = f.value + line.value
            if line.kind == 'post' and not line.keep then
                f.posting, f.posting_value = f.posting + 1, f.posting_value + line.value
            end
        else
            f.unpriced = f.unpriced + 1
        end
        -- (0.11: every lot you hold of it in the bags, bought to sell at the house open, each at what it cost and what its
        -- deal named: core/held.lua; the newest purchase alone until then)
        local lots = record.key and held.summary(record.key)
        local here = outcomes.open_house()
        if lots and lots.plan.sell == here and lots.price then
            local units, paid, named = 0, 0, 0
            for _, lot in ipairs(lots.lots) do
                local n = lot.bags or 0
                if n > 0 and lot.plan.sell == here and lot.plan.price then
                    units = units + n
                    paid = paid + results.cost(lot.entry) / max(1, lot.entry.quantity or 1) * n
                    named = named + lot.plan.price * n
                end
            end
            if units > 0 then
                local even = break_even(lots, record.key)
                local under = line.sells_at ~= nil and line.sells_at < even
                f.bought, f.paid, f.named = f.bought + 1, f.paid + paid, f.named + named
                if under then
                    f.under = f.under + 1
                end
                tinsert(purchases, {record = record, entry = lots.entry, paid = ceil(lots.paid or 0), named = lots.price, even = even, under = under})
            end
        end
    end
    return f
end

-- The Deals purchases figure on mouse over: what it means, then each purchase in the bags, what was
-- paid for one and what its deal named; in orange where it sells under break-even now.
PURCHASES_SHOWN = 6
function M.purchases_tip()
    local orange, gray = tp.color.orange, tp.color.gray
    local function coins(amount) return money.to_string(amount, true) end
    local text = format('Your Deals tab purchases of the last %d days still in your bags. Under it: what you paid and the prices their deals named; in orange, how many sell under break-even now.', results.PURCHASE_DAYS)
    for i, p in ipairs(figures.purchases) do
        if i > PURCHASES_SHOWN then
            text = text .. '\n' .. gray(format('and %d more', #figures.purchases - PURCHASES_SHOWN))
            break
        end
        text = text .. (i == 1 and '\n\n' or '\n') .. (p.record.name or '?') .. ': paid ' .. coins(p.paid) .. ', named ' .. coins(p.named)
            .. (p.under and orange(', under break-even ') .. coins(p.even) or '')
    end
    return text
end

-- Your auctions up and what they ask in all (core/owned.lua, counts), once the auction house has listed
-- them this visit; nil before. The list is asked for when the auction house opens and after each post or
-- cancel (main.lua, the Auctions tab); when it comes, the Your auctions up figure is drawn again
-- while the tab is shown (draw_auctions_up), nothing else.
function M.auctions_up()
    if owned.known then
        return owned.counts.up, owned.counts.worth
    end
end
function tp.event.LOADED()
    tp.event_listener('OWNED_AUCTIONS_UPDATED', function()
        if frame:IsShown() then
            draw_auctions_up()
        end
    end)
end

-- the Your auctions up figure (frame.lua, figure_tiles)
function M.draw_auctions_up()
    local up, worth = auctions_up()
    local tile = figure_tiles.auctions
    if not up then
        tile:set(tp.color.gray('Not read yet'), 'Click to read them') -- (the click opens the Auctions tab, which reads them)
    elseif up == 0 then
        tile:set('0', 'What you post shows here')
    else
        tile:set(tostring(up), 'Listed for ' .. money.to_short(worth, tp.color.text.enabled))
    end
end
