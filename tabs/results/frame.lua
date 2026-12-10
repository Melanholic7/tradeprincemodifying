select(2, ...) 'tp.tabs.results'

local tp = require 'tp'
local gui = require 'tp.gui'
local money = require 'tp.util.money'
local sort_util = require 'tp.util.sort'
local simple_listing = require 'tp.gui.listing'
local auction_listing = require 'tp.gui.auction_listing'
local results = require 'tp.core.results'
local ledger = require 'tp.core.ledger'
local outcomes = require 'tp.core.outcomes'
local deal_rule = require 'tp.core.deal_rule' -- (Trust's bands)
local own_auctions = require 'tp.core.owned'
local tries = require 'tp.core.tries'
local empty = {}
local search_tab = require 'tp.tabs.search'
local sheet = require 'tp.gui.sheet' -- Trade Prince 0.10: the sheet beside the table
local chart = require 'tp.gui.chart'

-- Trade Prince: the Results tab. What the Deals tab's purchases turned into, as a dashboard (0.6.2; the
-- owner, 2026-11-25: "reformat this page to be more like a dashboard with the graph visible, etc. It's
-- too monolithic currently. Try to build an intuitive dashboard instead that shows the user all the
-- important facts and results"; and of every page: "the table doesn't always have to take up the full
-- space of each page"). Laid out as every tab is (gui/core.lua, CONTROL_HEIGHT; the owner, 2026-11-26),
-- from the top:
--   row 1: the period (7, 30 or 90 days, or all), then the page in one sentence: what the Deals tab
--   made in it, and what Good and Maybe made ("Deals made +60g 12s in 30 days: Good +55g, Maybe
--   +5g"; the critique of 2026-11-26: "What one sentence must Results say at a glance?")
--   row 2: Figures and the side panel at its right end, as on every tab
--   five figures (gui.figures), at the top of the content: Needs you, Holding, Best flips, Losses, Made; a click on
--   one of the first four lists its items in the table (0.10, item 12: three short lists, Best flips, Losses and
--   Needs you, stood over the table until then, and Gold change and Good sold in a day were figures)
--   the gold as a line (gui/chart.lua, line), its change over the period in its head, beside the table of how each
--   tag did, its choices in that panel's title row: the profit by tag, or the resale side by tag or by Trust (whether
--   the price the Deals tab named was had)
--   the purchases by item, with the rest of the height; its own bar on top says which (By item)
-- Everything counts only the period (the owner, 2026-11-26: "Make sure we can filter everyone on the
-- results page by period and that the metrics and highlight reflect that filter"): the figures, the
-- chart's range, the tags, Holding, Best flips, Losses and the table; a purchase is in it by when it was bought
-- (core/results.lua, in_period). Needs you is about now, whatever the period (its tip says so): gold in
-- the mail, and what is held and not listed, from whenever it was bought.
-- The numbers come from core/results.lua, which reads Trade Prince's purchase log and its ledger of
-- what was bought and sold (read from the mailbox, core/ledger.lua);
-- nothing is asked of the game but the player's own auctions. All of it is worked out when the tab
-- opens and when the game answers (update), never while it is closed nor every frame.
--
-- The by-item table is the table of the other tabs (gui/auction_listing.lua): a click on a column's
-- header sorts by it, an item is its icon and its name in the color of its quality, with its
-- tooltip on the icon.
--
-- The last tab, so the numbers of the tabs before it (Search 1 ... Bids 5) stay what they were.
-- It works away from the auction house (2026-11-30, main.lua, open_anywhere): it reads only what Trade Prince
-- keeps, and asks the game for the player's own auctions only while the house is open (query_owned_auctions).

-- (one row: the period is row 1's, By item the table's own bar, since 0.10)
local tab = tp.tab('Results', {anywhere = true, rows = 1})

-- the mark of a value that is not known, one for every table and figure (gui.MISSING, the shared one, once it is
-- there; until then a dash in the note gray, as it will be): it was a plain '-' here
MISSING = gui.MISSING or tp.color.gray('-')

frame = CreateFrame('Frame', nil, tp.frame)
frame:SetAllPoints(tp.frame.body)
frame:Hide()

-- The heights of the main event, under the figures (gui.FIGURE_ROOM under the content's top while they
-- show: Figures, gui.figures_toggle). At the smallest window (1000 by 549) the content is 410 high (the
-- window less its title bar, the two rows and the bar at its foot; 378 under the window's row, which went
-- on 2026-11-26), which leaves 346 under the figures: the chart and the tags (MIDDLE_HEIGHT 143), a gap,
-- and the table in its panel: its bar (ITEMS_BAR 32), its header (29) and 6 rows of 22 (gui.TABLE_ROW, the
-- one row of every main table since the final critique; 7 of 19 before), 143 + 6 + 32 + 29 + 132 = 342. Every other
-- pixel the window grows goes to the table. (Three short lists went over the table where they left it TABLE_ROWS rows
-- until 0.10: the figures list their items in it now.)
MIDDLE_HEIGHT = 143
TABLE_ROWS = 5
-- the by-item table: its header (gui/auction_listing.lua, 27 and 2 under it) and its row (gui.TABLE_ROW)
TABLE_HEAD, TABLE_ROW = 29, gui.TABLE_ROW
-- the by-item panel's bar over its table (By item, its radio buttons and its count): a gap over and under
-- a row of radio buttons
ITEMS_BAR = 2 * gui.GAP + gui.RADIO_HEIGHT
-- the chart's share of the width beside the tags: 56 to 44, so that at the smallest window the tags'
-- columns hold their widest values beside a scroll bar (the page test)
CHART_SHARE = .56
-- in the chart's panel: its head ("Gold, high, low") over it and the line of words under it, each a line
-- of the small words and a gap; the chart between them (gui/chart.lua: its dates under the plot, the
-- value at the mouse over it), 143 - 2 x 6 - 16 - 15 = 100 high, the plot in it 100 - 14 - 14 = 72
HEAD_HEIGHT = 16
FOOT_HEIGHT = 15
-- the tags' table under its title row (its title and choices, as high as a row of radio buttons, from the
-- chart's head down) and 2: (143 - 28 - 6 - 29) / 15, 5 rows at the smallest window; a view with more (Trust's
-- seven bands) scrolls, and its columns leave the scroll bar's room (the page test)
TAG_TOP = gui.GAP + gui.RADIO_HEIGHT + 2
-- a gold of 1g or more is drawn in steps of whole gold, so the amounts at the chart's left fit its column
GOLD = 10000

-- what the numbers rest on, in words (update): the Made figure's and the sentence's mouse-over; and how
-- many purchases the period holds and how fresh the sales are, the sentence's too (state_words)
local source, state = '', ''
-- what is held cost in all, the whole of the shortened amount in Holding's note; the gold now, whole in the chart
-- head's mouse-over; the gold in the mail, the whole of the shortened amount in Needs you's note
local held_for, gold_now, mail_for
-- the Made figure's deposits, for its mouse over (draw_figures): {before, lost, ended, unknown}, nil when none ran out
local made_lost
-- when the mailbox was last read this session (core/ledger.lua, on_mailbox): how fresh the sales are
mailbox_read = nil

-- 1. The period (row 1): 7, 30 or 90 days, or all; kept in account_data.results_period, 30 until another
-- is chosen (or the 7 days of the chart's own choice before 2026-11-26, results_worth_days). Beside it
-- the page in one sentence (headline).
-- (the figures always show since 2026-12-02, expanded or compact; named only while they showed until then)
local function period_tip(days)
    return function()
        -- (and "your gold over them" until the regression review of 2026-12-03: the chart has been the profit since 0.10)
        return format('The last %d days: what you bought in them (the figures, the verdicts and the table) and the profit it made over them.', days)
    end
end
local PERIOD_NOTE = 'Needs you is about now, whatever the period.'
PERIODS = {
    {key = 7, text = '7 days', width = 62, tip = period_tip(7), lines = {gui.note(PERIOD_NOTE)}},
    {key = 30, text = '30 days', width = 68, tip = period_tip(30), lines = {gui.note(PERIOD_NOTE)}},
    {key = 90, text = '90 days', width = 68, tip = period_tip(90), lines = {gui.note(PERIOD_NOTE)}},
    {key = 'all', text = 'All', width = 44, tip = 'Everything on record: what you bought (the ledger keeps 90 days of your mail) and the profit it made.',
        lines = {gui.note(PERIOD_NOTE)}},
}
function M.get_period()
    local data = tp.account_data
    local kept = data and data.results_period
    if kept == 7 or kept == 30 or kept == 90 or kept == 'all' then
        return kept
    end
    return data and data.results_worth_days == 7 and 7 or 30
end
function M.set_period(key)
    tp.account_data.results_period = key
    tp.account_data.results_worth_days = nil
    update(true)
end
-- the period's first moment (nil: all of it), and the period in words for the tips: "in the last 7 days",
-- "so far"
function M.period_since(now)
    local period = get_period()
    return period ~= 'all' and (now or time()) - period * 86400 or nil
end
function M.period_words()
    local period = get_period()
    return period == 'all' and 'so far' or format('in the last %d days', period)
end
-- the same, short, for the sentence in row 1 beside the period chosen: "in 30 days", "so far"
function M.period_short()
    local period = get_period()
    return period == 'all' and 'so far' or format('in %d days', period)
end

do
    local row = gui.page_row(frame, 1)
    local label = gui.row_label(row, 'Period')
    label:SetPoint('LEFT', row, 'LEFT', 0, 0)
    M.period_row = gui.radio_row(row, PERIODS, get_period, set_period, 'ANCHOR_BOTTOM')
    period_row:SetHeight(gui.CONTROL_HEIGHT)
    period_row:SetPoint('LEFT', label, 'RIGHT', gui.LABEL_GAP, 0)
    M.period_buttons = period_row.buttons
    local line = gui.label(row, gui.ROW_FONT)
    gui.text_color(line, tp.color.text.enabled)
    line:SetPoint('LEFT', period_row, 'RIGHT', gui.TEXT_GAP, 0)
    line:SetPoint('RIGHT', row, 'RIGHT', 0, 0)
    line:SetJustifyH('LEFT')
    -- what the sentence counts, and under it what it rests on: the purchases in the period and how fresh
    -- the sales are (where the numbers come from is Made's mouse-over: 2026-11-26, the polish pass, when the
    -- two said it twice in tooltips of five lines and more)
    M.state_hover = gui.hint_text(line, 'What your deals made', function()
        return 'What the Deals tab\'s purchases ' .. period_words() .. ' made once sold, after the cut, less what they cost.'
    end, function() return state end)
    M.action_row, M.period_label, M.state_label = row, label, line
end

-- 2. How each tag did: the profit by tag, or the resale side by tag or by the Trust number, for the table beside
-- the chart: its choices are in that panel's title row (they were in row 2, two panels from the panel they
-- choose for, until the final critique, 2026-11-26); row 2 holds Figures and the side panel at its right end.
-- The choice is kept (account_data.results_view; nothing saved yet means the promise since 0.10, the profit until then,
-- and so does 'worth', the Net worth chosen here until the chart came to stay).
VIEWS = {
    -- (0.10, item 19: "the promise against the outcome over two days as the table it opens on"; Good at 37% "in a day"
    -- under Maybe at 71% read as the worse verdict, while Trust speaks of two days)
    {key = 'promise', text = 'Promise', width = 70, tip = 'What Trust promised when you bought, against what happened: the chance in 100 that it sells within two days, and the share that did.'},
    {key = 'profit', text = 'Profit', width = 60, tip = 'What the purchases made, by their verdict when you bought them.'},
    -- ("Resale by verdict" and "Resale by Trust" until the promise joined them, 0.10: the four did not fit beside the
    -- chart at the smallest window)
    -- ("Resale" until the words audit of 2026-12-03: on the Deals tab a resale is what one brings after the cut; here it
    -- was the price the Deals tab named, to post at)
    {key = 'tag', text = 'Price named', width = 90, tip = 'Whether the price the Deals tab named to post at was had, by verdict: how soon it sold, at what share of it, what you listed it at, and whether the price came back.'},
    {key = 'trust', text = 'By Trust', width = 70, tip = 'The price named, by the Trust number a purchase had when you bought it.'},
}
-- what the table says when it has no rows, by view
TAG_EMPTY = {
    promise = 'Each verdict\'s promise and what came of it show here two days after you buy from the Deals tab.',
    profit = 'Each verdict\'s results show here once you buy from the Deals tab.',
    tag = 'Each verdict\'s price named, and what came of it, show here once you buy from the Deals tab.',
    trust = 'Purchases with a Trust number show here once you buy from the Deals tab.',
}
function M.get_view()
    local which = tp.account_data and tp.account_data.results_view
    return (which == 'tag' or which == 'trust' or which == 'profit') and which or 'promise'
end
function M.set_view(which)
    tp.account_data.results_view = which
    update(true)
end

-- (row 2, empty since the side panel's box went, closed in 0.10: item 13)

-- Which purchases the by-item table lists (By item, in the bar over it). 'sniper' is everything bought
-- from the Deals tab, with a tag or without one; 'other' is whatever else was bought at the auction house
-- (results.filter). The figures and the tags are about the Deals tab's, whatever is chosen. A figure picked lists
-- its own in place of the choice (figure_shown, below), and a choice lets go of the figure.
-- The choice is kept (account_data.results_filter; nothing saved yet means all).
FILTERS = {
    {key = 'all', text = 'All', width = 48, tip = 'Everything you bought at the auction house in the period.'},
    {key = 'sniper', text = 'From the Deals tab', width = 136, tip = 'Only what you bought from the Deals tab in the period, with a verdict or without one.'},
    {key = 'other', text = 'Other', width = 62, tip = 'Only what you bought elsewhere at the auction house in the period: for comparison with the deals.'},
}
function M.get_filter()
    local which = tp.account_data and tp.account_data.results_filter
    return (which == 'sniper' or which == 'other') and which or 'all'
end
function M.set_filter(which)
    tp.account_data.results_filter = which
    -- the same purchases, others of them listed; a figure picked is let go of, as a click on another (set_figure_shown)
    if figure_shown ~= 'all' then
        set_figure_shown('all')
    else
        update(true)
    end
end
-- what the By item choice shows lit: the choice, or none while a figure is picked
function M.lit_filter()
    return figure_shown == 'all' and get_filter() or nil
end

-- Which items the table lists by a click on a figure (0.10, item 12, decision 29): 'all' (By item's choice), 'needs'
-- (what waits on you now: gold in the mail, held and not listed, listed far over the price named; from whenever it
-- was bought), 'holding' (what you still hold of the period's), 'best' (what sold at a profit, the most first) or
-- 'losses' (what sold at a loss, the worst first) or 'keeps' (what you hold that came back twice or more, whenever it was
-- bought: core/tries.lua; the owner, 2026-12-09; the By item bar's Back twice or more, as a sixth figure did not fit at
-- the smallest window). Best flips and Losses sort the table by Profit as they are picked;
-- another figure picked after puts the table's own order back, unless a header was clicked since (the regression
-- review of 2026-12-03: All kept the order of Losses). Kept while the game runs, not saved.
figure_shown = 'all'
-- (the Profit column's number: SetSort goes by it)
PROFIT_COLUMN = 10
-- the sort a figure set (-PROFIT_COLUMN or PROFIT_COLUMN), while it may still be the table's
local figure_sort
function M.set_figure_shown(key)
    if key == figure_shown or not (key == 'all' or key == 'needs' or key == 'holding' or key == 'best' or key == 'losses' or key == 'keeps') then
        return
    end
    figure_shown = key
    local first = item_listing.sorts[1]
    if figure_sort and first and first.index == PROFIT_COLUMN and first.descending == (figure_sort < 0) then
        item_listing:SetSort(1, -3)
    end
    figure_sort = key == 'best' and -PROFIT_COLUMN or key == 'losses' and PROFIT_COLUMN or nil
    if figure_sort then
        item_listing:SetSort(figure_sort)
    end
    update(true)
end

-- 3. The figures, at the top of the content: about what was bought from the Deals tab in the period,
-- whatever the table lists. No icons since 2026-11-26 (the owner's minimal look: "no icons on the
-- figure tiles").
do
    -- (2026-11-27: after the deposits their postings lost when they ran out or were cancelled, which a resale pays
    -- too; the owner: "we might get the impression that our resell deals are making us a lot of gold when in
    -- reality a lot is lost in deposits")
    local function made_tip()
        local deposits = ''
        if made_lost then
            deposits = '\n\n' .. tp.color.gray('Before the deposits lost: ') .. money.to_string(made_lost.before, true) .. tp.color.gray('; lost in deposits on ')
                .. tp.color.gray(tp.count_text(made_lost.ended, 'posting') .. ' that ran out or were cancelled: ') .. money.to_string(made_lost.lost, true)
                .. tp.color.gray(made_lost.unknown > 0 and format('; %d of them with a deposit not known.', made_lost.unknown) or '.')
            -- (which try each was, where the post log knows it: most of what comes back is a 1st try; the owner, 2026-12-09)
            if made_lost.first + made_lost.again > 0 then
                deposits = deposits .. '\n' .. tp.color.gray('Of it, on 1st tries: ') .. money.to_string(made_lost.first, true)
                    .. tp.color.gray('; on tries again: ') .. money.to_string(made_lost.again, true) .. tp.color.gray('.')
            end
        end
        return 'The profit of the Deals tab\'s purchases ' .. period_words() .. ', after the cut and the deposits lost. Under it: how many sold.'
            .. deposits .. '\n\n' .. tp.color.gray(source)
    end
    local function holding_tip()
        return 'What you bought from Deals ' .. period_words() .. ' and still hold, in your bags or listed. Under it: how many are listed and what it cost.'
            .. (held_for and '\n\n' .. tp.color.gray('Bought for ') .. money.to_string(held_for, true) .. tp.color.gray(' in all.') or '')
    end
    local function needs_tip()
        return 'What waits on you now, whatever the period: sales\' gold in the mail; what you hold from Deals, not listed; what is listed at over twice its named price.'
            -- (every character's: core/owned.lua, in_the_mail; the Auctions tab's Sold, in the mail is this character's list)
            .. (mail_for and mail_for > 0 and '\n\n' .. tp.color.gray('In your characters\' mail: ') .. money.to_string(mail_for, true) .. tp.color.gray('.') or '')
    end
    local function best_tip()
        return 'What you bought from the Deals tab ' .. period_words() .. ' and sold at a profit, by item, after the cut. Under it: the most one made.'
    end
    local function losses_tip()
        return 'What you bought from the Deals tab ' .. period_words() .. ' and sold for less than you paid, after the cut, by item. Under it: what they lost together.'
    end

    -- (Needs you first: what waits on you, the roadmap's item 19. Gold change is the chart's head since 0.10, and Good
    -- sold in a day is the tags' In a day.)
    M.figure_row = gui.figures(frame, {
        {title = 'Needs you', key = 'needs', filter = 'needs', tip = needs_tip},
        -- (the widest note: "123 listed, 420 not · 123g 46s")
        {title = 'Holding', key = 'holding', filter = 'holding', weight = 1.25, tip = holding_tip},
        {title = 'Best flips', key = 'best', filter = 'best', weight = .9, tip = best_tip},
        {title = 'Losses', key = 'losses', filter = 'losses', weight = .9, tip = losses_tip},
        -- (the widest note: "on 456 sold, after cut and deposits")
        {title = 'Made', key = 'made', weight = 1.2, tip = made_tip},
    }, {filter = function() return figure_shown ~= 'all' and figure_shown or nil end, set_filter = function(key) set_figure_shown(key or 'all') end})
    figure_row:SetPoint('TOPLEFT', tp.frame.content, 'TOPLEFT', 0, 0)
    figure_row:SetPoint('TOPRIGHT', tp.frame.content, 'TOPRIGHT', 0, 0)
    M.needs_tile = figure_row.tiles.needs
    M.holding_tile = figure_row.tiles.holding
    M.best_tile = figure_row.tiles.best
    M.losses_tile = figure_row.tiles.losses
    M.made_tile = figure_row.tiles.made
end

-- 4. The main event. Under the figures, side by side: the gold and how each tag did. Plain frames hold
-- the panels, so no panel is inside another.
frame.middle = CreateFrame('Frame', nil, frame)
frame.middle:SetHeight(MIDDLE_HEIGHT)
-- the figures expanded or compact by their toggle at their right end (gui.figures_toggle, 2026-12-02); compact,
-- the chart and the tags go up into the room given back, and the table with them
M.figures_toggle = gui.figures_toggle(figure_row, {{frame.middle, 'TOPLEFT'}, {frame.middle, 'TOPRIGHT'}}, 'Results')

-- 0.6.2 (the owner, 2026-11-25: "a net worth / gold graph in the results tab to see how our net worth
-- grows over time"; then "they just count what you hold", of TradeSkillMaster's gold graph): the gold
-- over the period, always shown, as a line since 2026-11-26 (the owner: "The graph on the results tab
-- should also be a line chart not a histogram, again look at how TSM does it"; gui/chart.lua, line, says
-- how it is drawn). Over it its change from end to end and its highest and lowest in the period (the change was the
-- Gold change figure until 0.10), under it what it shows.
do
    local panel = gui.panel(frame.middle)
    M.worth_panel = panel
    local head = gui.section_head(panel, '', true)
    head:ClearAllPoints()
    head:SetPoint('TOPLEFT', panel, 'TOPLEFT', gui.GAP, -gui.GAP)
    head:SetPoint('RIGHT', panel, 'RIGHT', -gui.GAP, 0)
    head:SetJustifyH('LEFT')
    -- (the profit over the period since 0.10, item 19: "profit over time where gold on hand stood". The gold on hand is
    -- the title bar's, from every tab; the line here is what the page is about, what the flips made. Since 0.11.3 the
    -- deposits lost are steps down in it, so it ends at Made: core/results.lua, profit_steps)
    M.worth_head_hover = gui.hint_text(head, 'Profit', function()
        return 'What the Deals tab\'s purchases made ' .. period_words() .. ', after the cut, what each cost and the deposits lost, as Made counts it. Point at the line for each sale or deposit lost.'
            .. (gold_now and '\n\n' .. tp.color.gray('In all ') .. money.signed(gold_now) .. tp.color.gray('.') or '')
    end)
    local plot = chart.line(panel)
    plot:SetPoint('TOPLEFT', panel, 'TOPLEFT', gui.GAP, -(gui.GAP + HEAD_HEIGHT))
    plot:SetPoint('BOTTOMRIGHT', panel, 'BOTTOMRIGHT', -gui.GAP, gui.GAP + FOOT_HEIGHT)
    local foot = gui.label(panel, gui.font_size.small)
    gui.text_color(foot, tp.color.text.disabled)
    foot:SetPoint('BOTTOMLEFT', panel, 'BOTTOMLEFT', gui.GAP, gui.GAP)
    foot:SetPoint('RIGHT', panel, 'RIGHT', -gui.GAP, 0)
    foot:SetJustifyH('LEFT')
    M.worth_head = head
    M.worth_chart = plot
    M.worth_foot = foot
end

-- The profit over the period (0.10, item 19; the gold on hand, from core/worth.lua, until then): from the Deals tab's
-- purchases, each sale a step (results.profit_steps), the chart, its head (the profit in all, the high and the low) and
-- its foot. sniper: the period's purchases from the Deals tab.
function M.draw_profit(now, sniper)
    now = now or time()
    local label, gray = tp.color.label.enabled, tp.color.gray
    local white = tp.color.text.enabled
    local since = period_since(now)
    local steps, low, high = results.profit_steps(sniper, since)
    local from = since or (steps[1] and min(steps[1][1], now - 86400) or now - 86400)
    local long = now - from > 2 * 86400
    -- (no sale in the period: no line, the plot's words say what will be there, not a flat line at nothing)
    worth_chart:draw{
        from = from, to = now, value = function(t) return #steps > 0 and results.profit_at(steps, t) or nil end,
        low = #steps > 0 and low or nil, high = #steps > 0 and high or nil,
        step = max(math.abs(low or 0), math.abs(high or 0)) >= GOLD and GOLD or 1,
        x_text = function(t) return date(long and '%m-%d' or '%H:%M', t) end,
        y_text = function(amount) return amount < 0 and money.signed(amount, true) or money.to_short(amount, white) end,
        point_text = function(t, amount) return results.date_text(t, now) .. '   ' .. money.signed(amount, true) end,
        empty = 'What your Deals purchases make shows here, sale by sale, as they sell.',
    }
    gold_now = nil
    if #steps == 0 then
        worth_head:SetText(label('Profit'))
        worth_foot:SetText('')
        return
    end
    gold_now = steps[#steps][2]
    worth_head:SetText(label('Profit   ') .. money.signed(gold_now, true) .. gray('   high ') .. money.to_short(high, white)
        .. (low < 0 and gray('   low ') .. money.signed(low, true) or ''))
    worth_foot:SetText('What your Deals purchases made so far at each moment. Point at the line to read it.')
end

-- How each tag did: the profit by tag, or the resale side by tag or by the Trust number, chosen with the
-- radio buttons in its panel's title row (VIEWS). A row's mouse-over has what its columns leave out.
local TAG_TIP = 'The verdict a purchase had when you bought it: Good, Maybe, Skip or none. Point at a row for more.'
-- (words left, counts and shares right, since the final critique: they were centred)
PROFIT_COLUMNS = {
    {name='Verdict', width=.33, align='LEFT', tip=TAG_TIP},
    {name='Sold', width=.2, align='RIGHT', tip='How many have sold, of how many you bought with that verdict.'},
    {name='Waited', width=.15, align='RIGHT', tip='How long the ones that sold waited for a buyer, on average.'},
    {name='Made in all', width=.32, align='RIGHT', tip='The profit of all that sold with that verdict: what it brought after the auction house cut, less what you paid.'},
}
-- The resale side (core/results.lua, resale_report): whether the price the Deals tab named was had.
-- The first column is the tag's, or the Trust number's band; how many were bought is in a row's
-- mouse-over. (2026-11-26, the second critique's issue 1: each title one line that fits its column at the
-- smallest window, about 416 for the six; what qualifies it, "of the price named", in its tip. "Days to
-- sell" became Waited: a wait is said in minutes, hours or days.)
local function resale_columns(first, tip)
    return {
        {name=first, width=.18, align='LEFT', tip=tip},
        {name='In 2 days', width=.22, align='RIGHT', tip='Of those bought at least two days ago, the share that sold within two days of buying, and how many of how many: whether the price named sells soon.'},
        {name='Waited', width=.135, align='RIGHT', tip='How long the ones that sold waited for a buyer, on average.'},
        {name='Sold at', width=.105, align='RIGHT', tip='What they sold for, before the auction house cut, as a share of the price the Deals tab named when you bought: 100% is at that price, under it you sold cheaper.'},
        {name='Posted at', width=.13, align='RIGHT', tip='What you first listed them at after buying, as a share of the price named. Both are Trade Prince\'s one price to post at, so far from 100% means the listings moved or you typed a price.'},
        {name='Named price back', width=.23, align='RIGHT', tip='How many saw nothing listed under the price named within three days of buying: posted at it, one would have been the cheapest. Counted after the three days, or once it happens.'},
    }
end
RESALE_TAG_COLUMNS = resale_columns('Verdict', TAG_TIP)
-- The promise against the outcome (0.10, item 19), the view the panel opens on: by verdict, of what was bought at least
-- two days ago, the Trust number given on average (the chance in 100 that it sells within two days) and the share that
-- did, then how long a sale waited and what it sold for against the price named.
PROMISE_COLUMNS = {
    {name = 'Verdict', width = .22, align = 'LEFT', tip = TAG_TIP},
    {name = 'Promised', width = .2, align = 'RIGHT', tip = 'The Trust number given when you bought, on average: about the chance in 100 that one sells at the price named within two days.'},
    {name = 'Sold in 2 days', width = .28, align = 'RIGHT', tip = 'Of those bought at least two days ago, the share that sold within two days of buying, and how many of how many.'},
    {name = 'Waited', width = .14, align = 'RIGHT', tip = 'How long the ones that sold waited for a buyer, on average.'},
    {name = 'Sold at', width = .16, align = 'RIGHT', tip = 'What they sold for, before the cut, as a share of the price named: 100% is at it.'},
}
RESALE_TRUST_COLUMNS = resale_columns('Trust', format('The Trust number the Deals tab gave a purchase when you bought it, in bands: %d and over is Good, %d to %d Maybe. Purchases without one are not counted here.',
    deal_rule.TRUST_BUY, deal_rule.TRUST_MAYBE, deal_rule.TRUST_BUY - 1))

do
    local panel = gui.panel(frame.middle)
    panel:EnableMouse(true)
    gui.hint(panel, 'How each verdict did', function()
        return 'What the Deals tab\'s purchases ' .. period_words() .. ' did, by their verdict when bought; its title row chooses what. Point at a header or a row for more.'
    end)
    frame.tags = panel
    -- its title row, from the chart's head down: "How each tag did" and its three choices, the one chosen lit (a
    -- panel's bar, as By item's over the table: its title in the small label gray, then the choices)
    local bar = CreateFrame('Frame', nil, panel)
    bar:SetPoint('TOPLEFT', panel, 'TOPLEFT', gui.GAP, -gui.GAP)
    bar:SetPoint('TOPRIGHT', panel, 'TOPRIGHT', -gui.GAP, -gui.GAP)
    bar:SetHeight(gui.RADIO_HEIGHT)
    frame.tag_bar = bar
    local title = gui.section_head(bar, 'How each verdict did', true)
    title:ClearAllPoints()
    title:SetPoint('LEFT', bar, 'LEFT', 0, 0)
    title:SetJustifyH('LEFT')
    M.tags_title, M.view_label = title, title
    M.view_row = gui.radio_row(bar, VIEWS, get_view, set_view, 'ANCHOR_BOTTOM')
    view_row:SetPoint('LEFT', title, 'RIGHT', gui.LABEL_GAP, 0)
    M.view_buttons = view_row.buttons
    local holder = CreateFrame('Frame', nil, panel)
    holder:SetPoint('TOPLEFT', panel, 'TOPLEFT', gui.GAP, -TAG_TOP)
    holder:SetPoint('BOTTOMRIGHT', panel, 'BOTTOMRIGHT', -gui.GAP, gui.GAP)
    frame.tag_table = holder
end
M.tag_listing = simple_listing.new(frame.tag_table)
tag_listing:SetColInfo(PROFIT_COLUMNS)
tag_listing:SetHandler('OnEnter', function(_, data, row)
    if data.tip then
        GameTooltip:SetOwner(row, 'ANCHOR_RIGHT')
        GameTooltip:AddLine(data.cols[1].value)
        for _, line in ipairs(data.tip) do
            GameTooltip:AddLine(line, 1, 1, 1, true)
        end
        GameTooltip:Show()
    end
end)
tag_listing:SetHandler('OnLeave', function() GameTooltip:Hide() end)
M.tag_empty = gui.empty_label(frame.tag_table)

-- the chart takes its share of the width, the tags the rest
gui.share_row(frame.middle, {worth_panel, frame.tags}, {CHART_SHARE, 1 - CHART_SHARE})

-- a listing over twice the price its deal named is one the player may want to look at again (Needs you)
OVER_NAMED = 2

-- Where the table's top is: a gap under the chart and the tags (under the three lists where the window was tall
-- enough for them, until 0.10). The table's panel and the side panel beside it hang from it.
frame.table_top = CreateFrame('Frame', nil, frame)
frame.table_top:SetHeight(1)
frame.table_top:SetPoint('TOPLEFT', frame.middle, 'BOTTOMLEFT', 0, -gui.GAP)
frame.table_top:SetPoint('TOPRIGHT', frame.middle, 'BOTTOMRIGHT', 0, -gui.GAP)

-- The purchases by item, the rest of the height down to the content's bottom: a panel, its bar on top
-- (By item: which purchases it lists, and how many items that leaves), the table under the bar.
frame.items = gui.panel(frame)
frame.items:SetPoint('TOPLEFT', frame.table_top, 'TOPLEFT', 0, 0)
frame.items:SetPoint('BOTTOMRIGHT', tp.frame.content, 'BOTTOMRIGHT', 0, 0)
local count_label
do
    local bar = CreateFrame('Frame', nil, frame.items)
    bar:SetPoint('TOPLEFT', frame.items, 'TOPLEFT', gui.GAP, -gui.GAP)
    bar:SetPoint('TOPRIGHT', frame.items, 'TOPRIGHT', -gui.GAP, -gui.GAP)
    bar:SetHeight(gui.RADIO_HEIGHT)
    frame.item_bar = bar
    -- (a panel's words: its title as the other panels' are, the small size in the label gray)
    local label = gui.label(bar, gui.font_size.small)
    label:SetText('By item')
    label:SetPoint('LEFT', bar, 'LEFT', 0, 0)
    M.filter_label = label
    M.filter_row = gui.radio_row(bar, FILTERS, lit_filter, set_filter, 'ANCHOR_TOP')
    filter_row:SetPoint('LEFT', label, 'RIGHT', gui.LABEL_GAP, 0)
    M.filter_buttons = filter_row.buttons
    -- how many items that leaves
    count_label = gui.label(bar, gui.font_size.small)
    gui.text_color(count_label, tp.color.text.enabled)
    count_label:SetPoint('LEFT', filter_row, 'RIGHT', gui.TEXT_GAP, 0)
    M.count_label = count_label
    -- at the bar's right, what you hold that keeps coming back (2026-12-09, the owner: "we need to communicate better to
    -- the user how many "failed auctions" / "resales" each item has gone through"): ticked, the table lists those alone,
    -- as a figure picked lists its own; its words say how many
    local keeps_label = gui.row_label(bar, 'Back twice or more')
    keeps_label:SetPoint('RIGHT', bar, 'RIGHT', 0, 0)
    M.keeps_label = keeps_label
    local keeps_check = gui.checkbox(bar)
    keeps_check:SetPoint('RIGHT', keeps_label, 'LEFT', -gui.LABEL_GAP, 0)
    keeps_check:SetScript('OnClick', function(self)
        set_figure_shown(figure_shown == 'keeps' and 'all' or 'keeps')
        self:SetChecked(figure_shown == 'keeps')
    end)
    gui.hint(keeps_check, 'Back twice or more', 'Lists only what you hold from the Deals tab, whatever the period, that came back unsold twice or more: in your bags or up again, on its 3rd try or later.')
    M.keeps_check = keeps_check
    local holder = CreateFrame('Frame', nil, frame.items)
    holder:SetPoint('TOPLEFT', frame.items, 'TOPLEFT', 0, -ITEMS_BAR)
    holder:SetPoint('BOTTOMRIGHT', frame.items, 'BOTTOMRIGHT', 0, 0)
    frame.item_table = holder
end

-- A column of the by-item table. A row is a record made by item_records: record.text[key] is what
-- the cell shows, record.sort[key] the value the column sorts by (a time, copper, a count, a rank;
-- never the text). A row without a value (nothing sold yet, no post on record) stays at the bottom
-- whichever way the column is sorted, as a row without a buyout does in the Search tab.
-- (The amounts are in two coins at every width, as the tables write them in their narrow layout: item_records.)
local function column(key, title, width, align, tip)
    return auction_listing.value_column(title, width, align, tip,
        function(record) return record.text[key] end, function(record) return record.sort[key] end)
end

-- Twelve columns: the item, its tag, then the purchase (when, how many, for how much each), when it
-- was listed, the sale (when, how many, for how much each), the profit, where it stands now and
-- what the tag expected. Words left, the times, counts and money right (the final critique, 2026-11-26: the
-- tag, the times, the counts and Now were centred); a value not known is the missing mark (MISSING). The window gives the table 1092 at its default width and 980 at its
-- smallest (965 beside the scroll bar); the widths below are shares of that. A date ("11-18 09:05") is
-- about 59 wide by the game's widths (tools/render/layout.lua, game_width), so a date column (.072) holds it
-- at the smallest window too.
-- (2026-11-26, the owner's /prince test: at the smallest window the game cut every amount of three coins,
-- "3g 03s 97c" 76 wide in its 69 and "+1g 65s 01c" 81: the amounts are in two coins at every width, rounded up
-- (money.to_short, money.signed), as the narrow layout beside the side panel wrote them already. Paid each and
-- Got each hold "999g 99s", Profit and Tag said "+999g 99s", by the game's widths, and past their share each
-- holds at 85, which leaves the room to Item: tests/tradeprince_results_page_test.lua.)
-- The numbers of the columns matter: SetSort below and the tests go by them.
M.columns = {
    {
        title = 'Item',
        tip = 'What you bought, in its quality color. The icon has its tooltip; right-click a row to search for the item.',
        width = .174,
        init = auction_listing.item_column_init,
        fill = function(cell, record)
            auction_listing.item_icon(cell, record)
            cell.text:SetText(record.text.item)
        end,
        cmp = function(a, b, desc)
            return sort_util.compare(a.sort.item, b.sort.item, desc)
        end,
    },
    -- (.055 until AddonSim's picture, 2026-11-26: "Watch list", the tag of purchases from the watch list before
    -- it went, and "near miss" were cut; Now gave the room)
    column('tag', 'Verdict', .062, 'LEFT',
        'What the Deals tab said of it when you bought it: Good, Maybe or Skip. A dash: bought elsewhere, or without a verdict.'),
    column('bought_on', 'Bought on', .072, 'RIGHT',
        'When you bought it (the first of them, when there are several).'),
    column('bought', 'Bought', .045, 'RIGHT',
        'How many you bought.'),
    column('paid', 'Paid each', .077, 'RIGHT',
        'What you paid for one, on average.'),
    column('listed_on', 'Listed on', .072, 'RIGHT',
        'When you put it up for sale, by Trade Prince\'s own record of your posts (a dash: none recorded).'),
    column('sold_on', 'Sold on', .072, 'RIGHT',
        'When it sold (the last of them, when there are several).'),
    column('sold', 'Sold', .04, 'RIGHT',
        'How many of them have sold.'),
    column('got', 'Got each', .077, 'RIGHT',
        'What one sold for, after the auction house cut.'),
    column('profit', 'Profit', .084, 'RIGHT',
        'What the ones that sold made: what you got less what you paid. Green is a profit, red a loss.'),
    column('now', 'Now', .141, 'LEFT',
        'Where it stands: sold and after how long, listed and at what price, or still in your bags.'),
    column('said', 'Expected', .084, 'RIGHT',
        'The profit for one the verdict expected when you bought it, to hold against what each made.'),
}

-- (2026-11-26, the polish pass: at about 2000 wide a row spread its facts over the screen, as the Deals
-- tab's did before its columns got a max: each column holds at its max past its share, Item too since the
-- second critique (the rest of the row empty at the right). No share reaches its max at the smallest window,
-- 977 beside the scroll bar.)
COLUMN_MAX = {item = auction_listing.ITEM_MAX, tag = 70, bought_on = 90, bought = 60, paid = 85, listed_on = 90, sold_on = 90, sold = 60, got = 85, profit = 85, now = 200, said = 85}
for i, key in ipairs{'item', 'tag', 'bought_on', 'bought', 'paid', 'listed_on', 'sold_on', 'sold', 'got', 'profit', 'now', 'said'} do
    columns[i].max = COLUMN_MAX[key]
end
-- (2026-11-26, the renderer: beside the side panel, about 670 wide at the smallest window, the dates and the
-- amounts were cut: the narrow layout leaves out the dates and Now, which the side panel's For sale now
-- stands for there, the rows still newest first, and Bought says Qty; gui/auction_listing.lua, NARROW_WIDTH.
-- Its amounts are in two coins, as at every width since the owner's /prince test of the same day)
for _, i in ipairs{3, 6, 7, 11} do
    columns[i].hide_narrow = true
end
columns[4].narrow = 'Qty'

M.item_listing = auction_listing.new(frame.item_table, TABLE_ROW, columns)
-- one row an item, and no row is selected for the player (nothing here acts on a selection: a
-- click only marks the row, to read along it)
item_listing.one_row_each = true
item_listing.keep_selection_only = true
-- the newest purchase first; purchases of one minute by name
item_listing:SetSort(1, -3)
item_listing:Reset()
item_listing:SetHandler('OnClick', function(row, button)
    -- as in the other tables: a right-click searches for the item
    if button == 'RightButton' then
        search_tab.find_item(row.record.item_id)
    end
end)

M.empty_label = gui.empty_label(frame.item_table)

-- a tag in its words and color, as every tab writes it (core/results.lua); one without a color of
-- its own in the label gray
function M.tag_text(key)
    return results.tag_text(key, tp.color.label.enabled(results.TAG_WORDS[key] or key))
end

-- money made or lost, as every tab writes it: "+1g 06s" in green, "-39s" in red (util/money.lua)
M.profit_text = money.signed

-- a share as a whole percent ("60%"), the missing mark where nothing can be said
local function percent(share)
    return share and (tp.round(100 * share) .. '%') or MISSING
end

-- The rows of the profit by tag, as its listing wants them: the tag, "34 of 47" sold, the share sold
-- within a day, the profit in all; and for the row's mouse-over, what the columns leave out: what the
-- tag expected of each that sold beside what each made, the wait, and the share sold by now.
-- groups: results.by_tag of the purchases, when already worked out.
function M.tag_rows(purchases, groups)
    local rows = {}
    for _, group in ipairs(groups or results.by_tag(purchases, time())) do
        local t = group.totals
        local tip = {format('Bought %d, sold %d%s.', t.bought, t.sold, t.pending > 0 and format(', %d with the gold still in the mail', t.pending) or '')}
        if t.sold > 0 then
            tinsert(tip, 'Each that sold: the verdict expected ' .. (t.expected_each and profit_text(tp.round(t.expected_each)) or MISSING)
                .. ', it made ' .. (t.made_each and profit_text(tp.round(t.made_each)) or MISSING) .. '.')
        end
        if t.wait_each then
            tinsert(tip, 'One waited ' .. results.wait_text(t.wait_each) .. ' for its buyer, on average.')
        end
        if t.sold_share then
            tinsert(tip, 'Of those a day old, ' .. percent(t.sold_share) .. ' have sold by now.')
        end
        tinsert(rows, {
            cols = {
                {value = tag_text(group.key)},
                {value = format('%d of %d', t.sold, t.bought)},
                {value = t.wait_each and results.wait_text(t.wait_each) or MISSING},
                {value = t.sold > 0 and profit_text(t.profit) or MISSING},
            },
            group = group,
            tip = tip,
        })
    end
    return rows
end

-- The rows of the resale views: groups of results.resale_report, by tag or by the Trust number. A
-- share with what it rests on ("60% (3 of 5)"), the missing mark where nothing can be said.
local function share_of(part, whole, share)
    return share and format('%d%% (%d of %d)', tp.round(100 * share), part, whole) or MISSING
end
function M.resale_rows(groups, by_trust)
    local rows = {}
    for _, g in ipairs(groups) do
        tinsert(rows, {
            cols = {
                {value = by_trust and tp.color.label.enabled(g.key) or tag_text(g.key)},
                {value = share_of(g.quick, g.settled, g.quick_share)},
                {value = g.wait_each and results.wait_text(g.wait_each) or MISSING},
                {value = percent(g.sold_vs_named)},
                {value = percent(g.posted_vs_named)},
                {value = share_of(g.back, g.judged, g.back_share)},
            },
            group = g,
            tip = {format('Bought %d, sold %d.', g.bought, g.sold)},
        })
    end
    return rows
end

-- the rows of the promise view: groups of results.resale_report by verdict
function M.promise_rows(groups)
    local rows = {}
    for _, g in ipairs(groups) do
        tinsert(rows, {
            cols = {
                {value = tag_text(g.key)},
                {value = g.promise and format('%d in 100', tp.round(g.promise)) or MISSING},
                {value = share_of(g.quick, g.settled, g.quick_share)},
                {value = g.wait_each and results.wait_text(g.wait_each) or MISSING},
                {value = percent(g.sold_vs_named)},
            },
            group = g,
            tip = {format('Bought %d, sold %d. Counted two days after buying.', g.bought, g.sold)},
        })
    end
    return rows
end

-- How an item is drawn in the table, as in the other tabs: its name in the color of its quality,
-- its icon, and a link for the tooltip and for Shift-click. From the game when it has the item
-- loaded, else from Trade Prince's own saved item list (info.item looks in both, once). The name is the
-- log's for what was bought from the Sniper, else the item's. Failing both: "item
-- 14046", a question mark for the icon and the bare item for the tooltip, while the game is asked
-- for the item and the tab fills in again shortly (names_missing).
-- Returns the name, the name as shown, the link and the icon.
local names_missing
function M.item_look(id, logged)
    local name, shown, link, texture, quality, missing = auction_listing.item_look(id, logged)
    if missing then
        names_missing = true
    end
    return name, shown, link, texture, quality
end

function M.item_name(id, logged)
    return (item_look(id, logged))
end

-- The sales whose gold is still in the mail, every character's (core/owned.lua, in_the_mail: the ledger has those only
-- once the mailbox is read; core/results.lua counts them as pending, each at its share of what it brings after the cut
-- of the house it was read at, at the time it is now) and, by item, what is listed and at what lowest price: the
-- player's own auctions as the auction house listed them last (core/owned.lua; own_auctions.known once it has this
-- visit), and what the other characters listed.
function M.owned()
    local pending, listed = {}, {}
    for _, sold in ipairs(own_auctions.in_the_mail()) do
        tinsert(pending, {id = sold.id, quantity = sold.quantity, price = sold.after / sold.quantity, time = time(), house = sold.house})
    end
    for _, record in ipairs(own_auctions.records) do
        local units = max(1, record.count or 1)
        local price = ceil(record.unit_buyout_price or 0)
        if record.sale_status ~= 1 and price > 0 then
            local entry = listed[record.item_id] or {units = 0}
            entry.units = entry.units + units
            entry.price = entry.price and min(entry.price, price) or price
            listed[record.item_id] = entry
        end
    end
    -- (0.11.1) and what your other characters listed (core/owned.lua, listed_by_others)
    for id, other in pairs(own_auctions.listed_by_others()) do
        local entry = listed[id] or {units = 0}
        entry.units = entry.units + other.units
        entry.price = entry.price and min(entry.price, other.price) or other.price
        entry.who = entry.who or other.who
        listed[id] = entry
    end
    return pending, listed
end

-- what is going on with an item right now: money on its way, what is listed and for how much (in
-- orange when that is above the price its tag named), or that what is left is not listed at all
function M.now_text(t, entry)
    local parts = {}
    if t.pending > 0 then
        tinsert(parts, tp.color.label.enabled(t.pending .. ' in the mail'))
    end
    -- (0.10, item 19: what sold, and after how long: "sold after 3 h")
    if (t.sold or 0) > 0 and t.wait_each then
        tinsert(parts, (t.unsold > 0 and t.sold .. ' ' or '') .. 'sold after ' .. results.wait_text(t.wait_each))
    end
    if entry then
        local named = t.named_each
        local price = money.to_short(entry.price)
        tinsert(parts, (named and entry.price > named and tp.color.orange('listed ') or tp.color.label.enabled('listed ')) .. price)
    elseif (t.unsold or 0) > 0 and own_auctions.known then
        tinsert(parts, tp.color.gray('not listed')) -- (the note gray: it says something; the dimmest is for what is gone)
    end
    return table.concat(parts, ', ')
end

-- What the Now column sorts by: money on its way first (the more, the higher), then what is listed
-- by its price, then what is not listed. nil when there is nothing to say (all sold, or the
-- player's auctions not read yet).
function M.now_rank(t, entry)
    if t.pending > 0 then
        return 1e12 - t.pending
    elseif entry then
        return 2e12 + entry.price
    elseif (t.unsold or 0) > 0 and own_auctions.known then
        return 3e12
    end
end

-- The rows of the by-item table, one an item: records as gui/auction_listing.lua wants them (a
-- signature to tell rows apart, the item for the icon's tooltip and the clicks), each with the text
-- of its cells and the values its columns sort by (see column above).
-- groups: results.by_item of the purchases the table lists, with the post log (results.post_entries).
-- listed: by item, what the player has listed now (owned).
function M.item_records(groups, listed)
    local records = {}
    for _, group in ipairs(groups) do
        local t = group.totals
        local expected, paid, got = t.said_each, t.paid_each, t.got_each
        local entry = listed and listed[group.id]
        local name, shown, link, texture, quality = item_look(group.id, group.name)
        tinsert(records, {
            search_signature = 'results:' .. group.id,
            item_key = tostring(group.id),
            item_id = group.id,
            name = name,
            link = link,
            texture = texture,
            quality = quality,
            group = group,
            text = {
                item = shown,
                tag = group.key == 'other' and MISSING or tag_text(group.key),
                bought_on = results.date_text(group.time),
                bought = t.bought,
                -- (the amounts in two coins at every width, rounded up: the columns' comment, M.columns)
                paid = money.to_short(tp.round(paid)),
                listed_on = group.listed and results.date_text(group.listed) or MISSING,
                sold_on = group.sold_time and results.date_text(group.sold_time) or MISSING,
                sold = t.sold,
                got = got and money.to_short(tp.round(got)) or MISSING,
                profit = t.sold > 0 and profit_text(t.profit, true) or MISSING,
                now = now_text(t, entry),
                said = expected and profit_text(tp.round(expected), true) or MISSING,
            },
            sort = {
                item = strlower(name),
                tag = results.TAG_RANK[group.key],
                bought_on = group.time,
                bought = t.bought,
                paid = paid,
                listed_on = group.listed,
                sold_on = group.sold_time,
                sold = t.sold,
                got = got,
                profit = t.sold > 0 and t.profit or nil,
                now = now_rank(t, entry),
                said = expected,
            },
        })
    end
    return records
end

-- Where the numbers come from and how fresh they are, in words: the Made figure's and the state's
-- mouse-over.
function M.source_words(meta)
    -- (2026-11-26, the polish pass: in a line or two, as a note under Made's mouse-over; it was four lines and
    -- more, and said "Listed on" fills in from now on, which its column's own tip says)
    if not meta.ledger then
        return 'No sales read yet: they come from your mailbox when you open it.'
    end
    -- the cut: what your own sales took, once enough show it (core/ledger.lua, cut)
    local cut, sales = ledger.cut('faction')
    return 'Sales come from your mailbox, once read; Profit is after the ' .. outcomes.cut_text('faction')
        .. (cut and format(' cut your last %d sales show', sales) or ' cut') .. ' (/prince ledger).'
end
function M.source_text()
    return source
end

-- The page in one sentence, row 1 (the critique of 2026-11-26: "What one sentence must Results say at a
-- glance?"): what the Deals tab's purchases of the period made once sold, after the cut, and of it what
-- the Good and the Maybe ones made, each in two coins at most: "Deals made +60g 12s in 30 days: Good
-- +55g, Maybe +5g". The rest of the tags are in How each tag did. sniper: the totals of what was bought
-- from the Deals tab in the period (results.totals); groups: the period's purchases by tag (by_tag).
function M.headline(sniper, groups)
    local when = period_short()
    if sniper.bought == 0 then
        return 'Nothing bought from the Deals tab ' .. when
    elseif sniper.sold == 0 then
        return 'Nothing bought from the Deals tab ' .. when .. ' has sold yet'
    end
    local parts = {}
    for _, group in ipairs(groups) do
        if (group.key == 'buy' or group.key == 'slow') and group.totals.sold > 0 then
            tinsert(parts, results.TAG_WORDS[group.key] .. ' ' .. money.signed(group.totals.profit, true))
        end
    end
    return 'Deals made ' .. money.signed(sniper.profit, true) .. ' ' .. when .. (parts[1] and ': ' .. table.concat(parts, ', ') or '')
end

-- Row 1's line: the sentence, and after it in orange while the mailbox has not been read this session
-- (the sales come from it, core/ledger.lua) what to do. How many purchases and how fresh the sales are
-- went into its mouse-over (state_words).
MAILBOX_WARNING = 'open your mailbox for sales'
function M.state_text(sniper, groups)
    local line = headline(sniper, groups)
    if not mailbox_read then
        line = line .. tp.color.gray(' · ') .. tp.color.orange(MAILBOX_WARNING)
    end
    return line
end

-- What the sentence rests on, for its mouse-over: how many purchases the period holds, how many of them
-- from the Deals tab, and how fresh the sales are (the mailbox read this session, or not).
function M.state_words(meta, purchases, from_deals, now)
    local count
    if #purchases == 0 then
        count = 'Nothing bought.'
    else
        count = tp.count_text(#purchases, 'purchase') .. ', ' .. from_deals .. ' from Deals.'
    end
    local mail
    if not meta.ledger then
        mail = 'No sales read yet: open your mailbox.'
    elseif mailbox_read then
        mail = 'Your mailbox was read ' .. results.wait_text(max(0, (now or time()) - mailbox_read)) .. ' ago.'
    else
        mail = 'Mailbox not read this session: open it for new sales.'
    end
    return count .. ' ' .. mail
end
-- (the mailbox is read at each change of it, core/ledger.lua; the Results tab is not open then)
ledger.on_mailbox(function()
    mailbox_read = time()
end)


-- what a figure says when nothing was bought in the period
local function none_bought()
    local period = get_period()
    return period == 'all' and 'none bought yet' or format('none bought in %d days', period)
end

local function by_profit(a, b)
    if a.totals.profit ~= b.totals.profit then
        return a.totals.profit > b.totals.profit
    end
    return a.id < b.id
end

-- The items each figure lists, and what it counts (0.10, item 12: the three short lists said these until then).
-- flips: what was bought from the Deals tab in the period, by item; listed: what the player has listed now, by item;
-- pending: sales whose gold is still in the mail (owned); held: what was bought from the Deals tab whenever, by item,
-- for Needs you and Keeps coming back (flips when not given). Returns {needs, holding, best (the most first), losses (the
-- worst first), keeps: the groups; sold: how many items sold; lost: what the losses lost together; mail: the gold in the
-- mail; idle: how many are held and not listed}.
function M.figure_groups(flips, listed, pending, held)
    local f = {needs = {}, holding = {}, best = {}, losses = {}, keeps = {}, sold = 0, lost = 0, mail = 0, idle = 0}
    for _, group in ipairs(flips) do
        local t = group.totals
        if t.unsold > 0 then
            tinsert(f.holding, group)
        end
        if t.sold > 0 then
            f.sold = f.sold + 1
            if t.profit > 0 then
                tinsert(f.best, group)
            elseif t.profit < 0 then
                tinsert(f.losses, group)
                f.lost = f.lost + t.profit
            end
        end
    end
    table.sort(f.best, by_profit)
    table.sort(f.losses, function(a, b) return by_profit(b, a) end)
    for _, sale in ipairs(pending or empty) do
        f.mail = f.mail + sale.quantity * sale.price
    end
    -- Needs you is about now, whatever the period: gold in the mail of a sale of it, what is held and not listed, what
    -- is listed far over the price named. (What was bought from the watch list, at the player's own max, is not a
    -- flip: not asked to be listed; the list went on 2026-11-26, and purchases from before keep their tag.)
    for _, group in ipairs(held or flips) do
        local t, entry = group.totals, listed and listed[group.id]
        local idle = own_auctions.known and t.unsold > 0 and group.key ~= 'watch' and not entry
        local dear = own_auctions.known and entry and t.named_each and t.named_each > 0 and t.unsold > 0 and entry.price > OVER_NAMED * t.named_each
        if (t.pending or 0) > 0 or idle or dear then
            tinsert(f.needs, group)
        end
        if idle then
            f.idle = f.idle + 1
        end
        -- Keeps coming back: held, and one of it back twice or more (on its 3rd try or later, the caution color's)
        local t_back = t.unsold > 0 and tries.item(group.id)
        if t_back and t_back.back >= tries.CAUTION_TRY - 1 then
            tinsert(f.keeps, group)
        end
    end
    return f
end

-- The deposits the Deals purchases lost on what came back, split by its try (core/tries.lua): {first, again}, copper;
-- what came back with its posting not in the post log in neither. purchases: as results.from_sniper gives them, matched.
function M.deposit_split(purchases)
    local first, again = 0, 0
    for _, buy in ipairs(purchases or {}) do
        for _, step in ipairs(buy.steps or {}) do
            local e = step[3]
            if step[2] < 0 and type(e) == 'table' and (e.kind == 'expired' or e.kind == 'cancelled') then
                local n = tries.of_end(e.kind, e.id, e.time)
                if n == 1 then
                    first = first - step[2]
                elseif n then
                    again = again - step[2]
                end
            end
        end
    end
    return {first = first, again = again}
end

-- The five figures (the profit over time is the chart's: draw_profit). sniper: the totals of what was bought from the Deals tab;
-- figs: what each lists (figure_groups); listed: what the player has listed now, by item.
function M.draw_figures(meta, sniper, figs, listed)
    local note
    if not meta.ledger then
        note = tp.color.orange('open your mailbox for sales')
    elseif sniper.bought == 0 then
        note = none_bought()
    elseif sniper.sold == 0 then
        note = 'nothing sold yet'
    else
        note = format('on %d sold, after cut and deposits', sniper.sold)
    end
    local split = figs.split or empty
    made_lost = (sniper.ended or 0) > 0 and {before = sniper.before_deposits, lost = sniper.lost, ended = sniper.ended, unknown = sniper.lost_unknown,
        first = split.first or 0, again = split.again or 0} or nil
    -- (in two coins, as every figure's amount: the whole in the tags' Made in all)
    made_tile:set(sniper.sold > 0 and profit_text(sniper.profit, true) or MISSING, note)
    -- Holding: what is held, what it cost (shortened; the whole on mouse over) and, once the player's
    -- auctions are read, how many of it are listed
    held_for = sniper.bought > 0 and sniper.tied_up or nil
    if sniper.bought == 0 then
        holding_tile:set(MISSING, none_bought())
    elseif sniper.unsold == 0 then
        holding_tile:set('0 items', 'all of it has sold')
    else
        local up = 0
        for _, group in ipairs(figs.holding) do
            local entry = listed and listed[group.id]
            if entry then
                up = up + min(group.totals.unsold, entry.units)
            end
        end
        -- (the cost alone once the auctions are read: "bought for" is in the tip, and the note must fit
        -- its tile at the smallest window)
        local cost = money.to_short(sniper.tied_up, tp.color.text.enabled)
        holding_tile:set(tp.count_text(sniper.unsold, 'item'),
            own_auctions.known and format('%d listed, %d not · ', up, sniper.unsold - up) .. cost or 'bought for ' .. cost)
    end
    -- Needs you: how many items wait on you, in the caution color (a call to act); under it the gold in the mail
    -- (shortened; whole on mouse over), else how many are not listed; before the player's auctions are read, where
    -- they are (one of them: both did not fit the tile at the smallest window)
    local needs, white = #figs.needs, tp.color.text.enabled
    mail_for = figs.mail
    needs_tile:set(needs > 0 and tp.color.orange(tp.count_text(needs, 'item')) or own_auctions.known and '0 items' or MISSING,
        figs.mail > 0 and money.to_short(figs.mail, white) .. ' in the mail' or figs.idle > 0 and figs.idle .. ' not listed'
        or own_auctions.known and 'nothing waits on you' or 'read at the auction house')
    -- Best flips and Losses: how many items, the most one made, what they lost together
    if sniper.bought == 0 then
        best_tile:set(MISSING, none_bought())
        losses_tile:set(MISSING, none_bought())
    elseif figs.sold == 0 then
        best_tile:set('0 items', 'nothing sold yet')
        losses_tile:set('0 items', 'nothing sold yet')
    else
        local best = figs.best[1]
        best_tile:set(tp.count_text(#figs.best, 'item'), best and 'best ' .. profit_text(best.totals.profit, true) or 'none sold at a profit')
        losses_tile:set(tp.count_text(#figs.losses, 'item'), #figs.losses > 0 and profit_text(figs.lost, true) .. ' in all' or 'none of what sold')
    end
end

-- what the table says when the figure picked lists nothing
function M.figure_empty(key)
    if key == 'needs' then
        return own_auctions.known and 'Nothing waits on you: no gold in the mail, and all you hold is listed. Click Needs you again to list all.'
            or 'What waits on you shows here once your auctions are read at the auction house: gold in the mail, what you hold and have not listed.'
    elseif key == 'holding' then
        return 'You hold nothing you bought from the Deals tab ' .. period_words() .. '. Click Holding again to list all.'
    elseif key == 'best' then
        return 'Nothing you bought ' .. period_words() .. ' sold at a profit yet. Click Best flips again to list all.'
    elseif key == 'keeps' then
        return 'Nothing you hold from the Deals tab came back unsold twice or more. Click Keeps coming back again to list all.'
    end
    return 'Nothing you bought ' .. period_words() .. ' sold at a loss. Click Losses again to list all.'
end

-- kept: draw again from the purchases worked out last time. The period, the filter and an item's name
-- coming in change what is drawn, not what was bought: working it out anew reads the whole ledger again,
-- which grows with every week of it.
local last = {}
function M.update(kept)
    names_missing = nil
    local now = time()
    if not (kept and last.all) then
        local pending, listed = owned()
        last.all, last.meta = results.current(pending)
        last.listed, last.pending = listed, pending
        last.held, last.resale_period = nil, nil
        source = source_words(last.meta)
    end
    local all, meta, listed = last.all, last.meta, last.listed
    -- the period's purchases: everything below counts only these, but Needs you
    local period = get_period()
    local purchases = results.in_period(all, period_since(now))
    period_row:light()
    if last.resale_period ~= period then
        last.resale = results.resale_report(purchases, meta.posts, meta.market, now)
        last.resale_period = period
    end
    local groups = results.by_tag(purchases, now)
    -- how each tag did: the profit by tag, or the resale side by tag or by Trust
    local view = get_view()
    if view == 'promise' then
        tag_listing:SetColInfo(PROMISE_COLUMNS)
        tag_listing:SetData(promise_rows(last.resale.tags))
    elseif view == 'profit' then
        tag_listing:SetColInfo(PROFIT_COLUMNS)
        tag_listing:SetData(tag_rows(purchases, groups))
    else
        tag_listing:SetColInfo(view == 'trust' and RESALE_TRUST_COLUMNS or RESALE_TAG_COLUMNS)
        tag_listing:SetData(resale_rows(view == 'trust' and last.resale.bands or last.resale.tags, view == 'trust'))
    end
    tag_empty:SetText(#tag_listing.rowData > 0 and '' or #all > 0 and #purchases == 0 and 'Nothing bought ' .. period_words() .. '.' or TAG_EMPTY[view])
    view_row:light()
    -- the figures are about what was bought from the Deals tab: materials and whatever else was bought at the
    -- auction house are in the table, not in these
    local sniper = results.from_sniper(purchases)
    local flips = results.by_item(sniper, meta.posts)
    -- Needs you: what is held from the Deals tab, whenever it was bought (worked out once a working out)
    if period == 'all' then
        last.held = flips
    elseif not last.held then
        last.held = results.by_item(results.from_sniper(all), meta.posts)
    end
    -- the by-item table lists what the figure picked lists, else what the filter leaves (the Deals tab's: those
    -- flips); the table keeps its sort, and the row that was marked stays marked while it is still listed
    local figs = figure_groups(flips, listed, last.pending, last.held)
    figs.split = deposit_split(sniper)
    local which = get_filter()
    local groups_listed = figure_shown ~= 'all' and figs[figure_shown]
        or which == 'sniper' and flips or results.by_item(results.filter(purchases, which), meta.posts)
    local records = item_records(groups_listed, listed)
    item_listing:SetDatabase(records)
    filter_row:light()
    figure_row:light_filter()
    count_label:SetText((#purchases > 0 or figure_shown == 'needs' or figure_shown == 'keeps') and tp.count_text(#records, 'item') or '')
    local keeps = #figs.keeps
    keeps_label:SetText('Back twice or more' .. (keeps > 0 and tp.color.orange('  ' .. keeps) or tp.color.gray('  0')))
    keeps_check:SetChecked(figure_shown == 'keeps')
    if figure_shown ~= 'all' and #records == 0 then
        empty_label:SetText(figure_empty(figure_shown))
    elseif #all == 0 then
        empty_label:SetText('Nothing bought yet. Every purchase you make from the Deals tab is listed here with what its verdict expected, and beside it what it sold for.')
    elseif #purchases == 0 then
        empty_label:SetText('Nothing bought ' .. period_words() .. '. A longer period shows more.')
    elseif #records == 0 then
        empty_label:SetText(which == 'sniper' and 'Nothing bought from the Deals tab ' .. period_words() .. '. "All" lists what else you bought at the auction house.'
            or 'Everything bought ' .. period_words() .. ' was bought from the Deals tab.')
    else
        empty_label:SetText('')
    end
    -- row 1's sentence, and what it rests on for its mouse-over
    local made = results.totals(sniper)
    state_label:SetText(state_text(made, groups))
    state = state_words(meta, purchases, #sniper, now)
    draw_figures(meta, made, figs, listed)
    draw_profit(now, sniper)
    update_turned_into()
end

-- The tab is worked out when it opens and again when the game answers: the list of the player's own
-- auctions (asked for on opening), or an item's name. At most once a second, only while it is open,
-- and for names only a few times.
local refresh, next_update, name_tries = nil, 0, 0
frame:SetScript('OnUpdate', function()
    if not refresh and not (names_missing and name_tries < 8) then
        return
    end
    if GetTime() < next_update then
        return
    end
    next_update = GetTime() + 1
    if not refresh then
        name_tries = name_tries + 1
    end
    -- the player's auctions answered: worked out anew; a name came in: drawn again
    local kept = not refresh
    refresh = nil
    update(kept)
end)

function tp.event.LOADED()
    -- (core/owned.lua has read the list by now)
    tp.event_listener('OWNED_AUCTIONS_UPDATED', function()
        if frame:IsShown() then
            refresh = true
        end
    end)
end

function tab.OPEN()
    frame:Show()
    name_tries = 0
    update()
    tp.query_owned_auctions()
end

function tab.CLOSE()
    frame:Hide()
end

-- The sheet (gui/sheet.lua; the owner, 2026-11-19: "universally available on all panels") for the item picked: what is
-- listed for it now, its past days and our data's figures. A row here has no auction house item key, so the item is
-- read by name (as the Post tab reads gear) and the sheet keeps the auctions of its own ending only. It stands beside
-- the table, from the table's top (under the chart and the tags) down.
-- What the row picked turned into (0.10, items 4 and 19: "a row's sheet says what it turned into"), the sheet's action
-- on this tab, under its head: what was bought, when and at what, with its verdict and what that expected; what sold,
-- after how long and for what, and what it made; what is left, listed or in the bags. Words only: nothing here acts.
-- Written when the table is drawn and when the sheet asks for the row (turned_into_text, from the row's own totals).
do
    local turned = CreateFrame('Frame', nil, frame)
    turned:SetHeight(3 * 17)
    local text = gui.label(turned, gui.TEXT_SIZES.body)
    gui.text_color(text, tp.color.text.enabled)
    text:SetPoint('TOPLEFT', turned, 'TOPLEFT', 0, 0)
    text:SetPoint('TOPRIGHT', turned, 'TOPRIGHT', 0, 0)
    text:SetJustifyH('LEFT')
    text:SetWordWrap(true)
    turned:Hide()
    M.turned_into, M.turned_into_label = turned, text
end
function M.turned_into_text(record)
    local group = record and record.group
    local t = group and group.totals
    if not t then
        return ''
    end
    local gray = tp.color.gray
    local lines = {}
    local bought = format('Bought %d for %s each, %s', t.bought, money.to_short(tp.round(t.paid_each or 0)), results.date_text(group.time))
    if group.key ~= 'other' then
        bought = bought .. gray(' · ') .. tag_text(group.key) .. (t.said_each and gray(', expected ') .. profit_text(tp.round(t.said_each), true) .. gray(' each') or '')
    end
    tinsert(lines, bought)
    -- (the deposits its auctions lost when they ran out or were cancelled, which made takes off: a loss on a sale above
    -- what it cost said nothing of them, 2026-12-03)
    local lost = (t.lost or 0) > 0 and money.to_short(t.lost) or nil
    if t.sold > 0 then
        tinsert(lines, format('Sold %d after %s for %s each', t.sold, results.wait_text(t.wait_each or 0), money.to_short(tp.round(t.got_each or 0)))
            .. gray(' · made ') .. profit_text(t.profit, true) .. (lost and gray(', after ') .. lost .. gray(' of lost deposits') or ''))
    else
        tinsert(lines, gray('None sold yet.') .. (lost and gray(' Lost deposits: ') .. lost or ''))
    end
    if t.unsold > 0 then
        local entry = last.listed and last.listed[group.id]
        tinsert(lines, entry and format('%d left, listed at %s', t.unsold, money.to_short(entry.price)) or format('%d left, not listed', t.unsold))
    end
    return table.concat(lines, '\n')
end
local turned_for
function M.update_turned_into()
    local selection = item_listing:GetSelection()
    local record = selection and selection.record
    local words = turned_into_text(record)
    if words ~= turned_for then
        turned_for = words
        turned_into_label:SetText(words)
    end
end

do
    sheet.pane_host('results', {
        watch = frame,
        top = {frame.table_top, 'TOPRIGHT', 0, 0},
        table = frame.items,
        -- (its rows are items, read by name; a row of a group goes by the group's name)
        item = function()
            local selection = item_listing:GetSelection()
            local record = selection and selection.record
            update_turned_into()
            return record, record and record.group and record.group.name
        end,
        -- (three lines, more where the words wrap on a narrow sheet)
        action = turned_into, action_height = function() return math.max(3 * 17, math.ceil(turned_into_label:GetStringHeight() or 0)) + 6 end,
        -- at full size the table keeps the item and its profit (0.10, item 5)
        list = item_listing, full_columns = {'Item', 'Profit'},
    })
end
