select(2, ...) 'tp.tabs.sell'

local tp = require 'tp'
local money = require 'tp.util.money'
local outcomes = require 'tp.core.outcomes'
local upgrade = require 'tp.gui.upgrade'
local price = require 'tp.core.price'
local deposits = require 'tp.core.deposits'
local held = require 'tp.core.held' -- Trade Prince 0.11: a Deals purchase's plan (decision 40)

-- Trade Prince (2026-11-23, step 6 of the 0.3 plan): what to do with each item in the bags, on the
-- Sell tab. Posting it, selling it to a vendor or disenchanting it (the same three as the Deals tab
-- and the tooltip: core/outcomes.lua, ways), or keeping it: an upgrade by the scorer chosen.
--
-- A row of the bag list says what its stack brings, and in a pill under the name what to do with it
-- when that is not posting (bag_line); the selected item's note says why and by how much.
-- Posting stays one click of the player's, as always; nothing here sells, posts or disenchants.

local function label(text) return tp.color.label.enabled(text) end

-- {kind = 'post' | 'vendor' | 'disenchant' | 'blackwater' | 'keep', amount (each), short, ways}; a
-- kept one, an upgrade, has its share (gui/upgrade.lua, percent) in place of an amount
function M.bag_outlet(record)
    if not (record and record.item_id) then
        return
    end
    local ways = outcomes.ways(record.item_id, record.key, 1, true)
    -- (the scorers are the Upgrades part's, TradePrince_Upgrades: without it, nothing is kept as an upgrade)
    if record.link and upgrade.available and upgrade.available() then
        local share = upgrade.percent(record)
        if share and share > 0 then
            return {kind = 'keep', share = share, ways = ways}
        end
    end
    local best = ways[1]
    return best and {kind = best.kind, amount = best.amount, short = best.short, ways = ways} or nil
end

-- the best outlet when posting is not it (and the character can do it), else nil
local function other_than_posting(record)
    local outlet = bag_outlet(record)
    if outlet and outlet.kind ~= 'post' and not outlet.short then
        return outlet
    end
end

-- What a row of the bag list says (gui/item_listing.lua draws it; the owner, 2026-11-24: "Ours is
-- currently lacking prices for a lot of items and our tags are boring"):
--   value   what the stack brings by the best way the character can take, after that way's costs
--           (the cut and expected deposits for a post, Blackwater's cut); nil when no price is
--           known. Every row has one: it was shown only where posting was not the best.
--   kind    that way: 'post', 'vendor', 'disenchant' or 'blackwater'
--   keep    true when it is kept: an upgrade for you
--   sells_at  what buyers pay for one, as posting counts it (break-even: rules.lua, sell_figures)
--   pill    {text, kind}, where there is something to say:
--             Normal AH · bought   (0.11, decision 40) a Deals purchase you hold: the house it was bought to sell at
--                             (Vendor, Disenchant), and after it another way that pays clearly more today ("Vendor
--                             +25%", over TIE_SHARE); the row's value stays its best way's (core/held.lua)
--             Keep            it is an upgrade for you
--             Blackwater +66% (Vendor, Disenchant): that way brings that much more than posting
--             32% above usual / 25% below usual: posting is best, and the realm's price today
--             stands that far from its usual one (price.trend; from PILL_TREND on)
PILL_TREND = .15
local lines = {} -- by the record's key, until the list is read again (forget_lines)
function M.forget_lines()
    lines = {}
end
-- one item's line, worked out again at the next fill: a whole read of its listings changed what posting it pays
-- (core/post_price.lua, note_read; the row said 9g 12s for 40 Runecloth beside "You get 4g 37s" until then)
function M.forget_line(key)
    lines[key] = nil
end
function M.bag_line(record)
    if not (record and record.item_id) then
        return empty
    end
    local cached = lines[record.key]
    if cached and cached.count == record.count then
        return cached
    end
    local outlet = bag_outlet(record)
    local ways = outlet and outlet.ways or outcomes.ways(record.item_id, record.key, 1, true)
    local best, posting
    for _, way in ipairs(ways) do
        if not way.short then best = best or way end
        if way.kind == 'post' then posting = way end
    end
    local line = {count = record.count, kind = best and best.kind, value = best and best.amount * (record.count or 1) or nil,
        sells_at = posting and posting.parts and posting.parts.price or nil}
    local lots = record.key and held.summary(record.key)
    if lots then
        line.plan = lots.plan
        line.pill = {plan_pill(lots, ways), 'plan'}
    elseif outlet and outlet.kind == 'keep' then
        line.keep = true
        line.pill = {'Keep: an upgrade', 'keep'}
    elseif best and best.kind ~= 'post' then
        -- how much more than posting it brings; within TIE_SHARE of posting, that either does ("Vendor or post"), as
        -- the note under the price says it (better_outlet). Under a tenth is inside what posting's figure can be off
        -- by (TIE_SHARE says why), and the pill said "Vendor +5%" beside the note's "About the same at a vendor"
        -- until 0.10.0 (the roadmap's 0.7, item 8). Which way is best is not changed: the row's value is still its.
        local more = ''
        if posting and posting.amount > 0 and best.amount > posting.amount then
            more = about_the_same(best.amount, posting.amount) and ' or post'
                or format(' +%d%%', tp.round(100 * (best.amount / posting.amount - 1)))
        end
        line.pill = {outcomes.WAY_WORDS[best.kind] .. more, best.kind}
    elseif best then
        local trend = price.trend(record.key, record.item_id)
        if trend and trend >= PILL_TREND then
            line.pill = {format('%d%% above usual', tp.round(100 * trend)), 'high'}
        elseif trend and trend <= -PILL_TREND then
            line.pill = {format('%d%% below usual', tp.round(-100 * trend)), 'low'}
        end
    end
    lines[record.key] = line
    return line
end

-- A Deals purchase's pill (bag_line): where it was bought to sell, "· bought", and another way when it pays clearly more
-- today than the plan's way (TIE_SHARE over it; the way of the plan's house: 'post' the normal house's, 'blackwater'
-- Blackwater's; a vendor or disenchant plan its own). The plan stays the purchase's: the player decides.
local PLAN_WAY = {faction = 'post', neutral = 'blackwater'}
function M.plan_pill(lots, ways)
    local plan = lots.plan
    local text = held.sell_words(plan) .. ' · bought'
    local mine = plan.sell and PLAN_WAY[plan.sell] or plan.kind
    local planned, best
    for _, way in ipairs(ways or empty) do
        if way.kind == mine then planned = way end
        if not way.short then best = best or way end
    end
    if planned and best and best ~= planned and planned.amount > 0 and not about_the_same(best.amount, planned.amount) then
        text = text .. ' · ' .. tp.color.orange(format('%s +%d%%', outcomes.WAY_WORDS[best.kind] or best.kind, tp.round(100 * (best.amount / planned.amount - 1))))
    end
    return text
end

-- The selected item's best way on the Sell tab, when posting is not it: a fact for the note under the
-- price (core.lua, note_facts), {rank, text, lines}. text: the full sentence, for the note's mouse
-- over; lines: shorter ways to say it on the note's one line, the longest first. rank: 'outlet' when
-- another way brings clearly more or the item is kept, 'tie' when another way brings about what
-- posting does. nil when posting is best.
-- A way without a sentence of its own here is named by its word, as its pill is (2026-11-24: a
-- stack best sold at Blackwater had the pill "Blackwater +66%" and the note "Disenchanting brings
-- more": the note knew two ways, and took any other for the second).
BETTER_WORDS = {vendor = 'A vendor pays more', disenchant = 'Disenchanting brings more', blackwater = 'Selling it at the Blackwater AH brings more'}
local LINE_WORDS = {blackwater = 'The Blackwater AH brings more'}
-- Within TIE_SHARE of posting, another way is about the same as posting, and is said so. Posting's
-- figure is an estimate made of estimates: what buyers paid on average, less the deposits of the
-- postings expected not to sell, counted from the region's share of listings that sell (core/
-- deposits.lua: a hard guess at your own posting's chance). A price moves more than a tenth from one
-- day to the next (the bag list names a move from 15%, PILL_TREND), so a gap under 10% of posting's
-- figure is inside what that figure can be off by: "brings more" claimed more than is known. The
-- owner, 2026-11-25, of Runecloth Bandage, posting counted at 4s 76c against a vendor's 5s and said
-- as "A vendor pays more: 5s each": "Shouldn't this be a clear sell at auction and not vendor?".
-- Which way is best is not changed (bag_outlet: the most money); only what is said of it.
TIE_SHARE = .1
TIE_WORDS = {vendor = 'A vendor pays about the same', disenchant = 'Disenchanting brings about the same', blackwater = 'Selling it at the Blackwater AH brings about the same'}
local TIE_LINE_WORDS = {vendor = 'About the same at a vendor', disenchant = 'About the same as disenchanting', blackwater = 'About the same at the Blackwater AH'}

-- whether a way's amount is about what posting brings (TIE_SHARE)
function M.about_the_same(amount, posting)
    return posting ~= nil and posting > 0 and amount < posting * (1 + TIE_SHARE)
end

function M.better_outlet(record)
    local outlet = other_than_posting(record)
    if not outlet then
        return
    end
    local function coins(amount) return money.to_string(amount, true) end
    -- What posting brings is the price to post at (core/post_price.lua), after the cut, less the deposits of the postings
    -- expected not to sell (core/deposits.lua). When deposits are counted it says so, with what they
    -- come to and that the deposit comes back on a sale: the owner, 2026-11-24, of "Posting brings 1g
    -- 48s 71c after the cut" beside "You get 7g 08s": "isn't something wrong here?" It was 9g 99s 99c
    -- less the cut, less four deposits of 2g each counted as lost, and said none of it.
    local posting, post_amount = '', nil
    for _, way in ipairs(outlet.ways) do
        if way.kind == 'post' then
            local parts = way.parts
            post_amount = way.amount
            -- (the ways are worked out for one item, as "each" says)
            if parts and (parts.lost or 0) >= 1 then
                posting = label(' Posting is counted at ') .. coins(way.amount) .. label(': posted at ') .. coins(parts.price)
                    .. label(', less the cut, less ') .. coins(parts.lost)
                    .. label(' of deposits, ' .. deposits.run_out_text(parts.failed) .. ' (')
                    .. coins(parts.deposit) .. label(' each; the deposit comes back when it sells).')
            else
                posting = label(' Posting brings ') .. coins(way.amount) .. label(' after the cut.')
            end
        end
    end
    if outlet.kind == 'keep' then
        local share = upgrade.percent_text(outlet.share)
        return {rank = 'outlet', text = label('Keep: ') .. share .. label(' upgrade for you by ' .. upgrade.source_text() .. '.'),
            lines = {label('Keep: ') .. share .. label(' upgrade for you'), label('Keep: an upgrade')}}
    end
    local word = outcomes.WAY_WORDS[outlet.kind] or outlet.kind
    local amount = coins(outlet.amount)
    -- (on the line with the amount short, as the bag list's, where it fits; else the words alone)
    local brief = money.to_short(outlet.amount)
    if about_the_same(outlet.amount, post_amount) then
        local short = TIE_LINE_WORDS[outlet.kind] or ('About the same: ' .. word)
        return {rank = 'tie', text = label((TIE_WORDS[outlet.kind] or word .. ' brings about the same') .. ': ') .. amount
            .. label(format(' each, within %d%% of posting.', tp.round(100 * TIE_SHARE))) .. posting,
            lines = {label(short .. ': ') .. brief, label(short)}}
    end
    local words = BETTER_WORDS[outlet.kind] or word .. ' brings more'
    local short = LINE_WORDS[outlet.kind] or words
    return {rank = 'outlet', text = label(words .. ': ') .. amount .. label(' each.') .. posting,
        lines = {label(short .. ': ') .. brief, label(short)}}
end

inventory_listing.line = function(record) return bag_line(record) end
