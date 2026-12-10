select(2, ...) 'tp'

local tp = require 'tp'
local gui = require 'tp.gui'
local brand = require 'tp.brand'
local info = require 'tp.util.info'
local money = require 'tp.util.money'
local deal_rule = require 'tp.core.deal_rule'

-- The welcome (0.10, item 18, decision 35; the owner, 2026-12-03: "a more sophisticated "Welcome screen" on the first
-- boot after installing the addon, i.e. before even going to an auction house, this should quickly, tastefully and
-- intuitively introduce the player to the concept of the addon, how it works, etc. giving them a strong and good
-- impression of the addon before even using it"). The question it answers: what is Trade Prince, how does it know a
-- price, and what do I do first? It opens on its own once, at the first login after install (fresh_install: no saved
-- file yet), wherever the player stands; Close, Done or Escape ends it, and only Settings opens it again. Not shown to a
-- player who updates (Claude's pick: the owner asked for a welcome after installing; Settings has it for everyone).
-- A window of its own in the one look (the shell, the gold frame, the crest on its first page), inside the main
-- window's least size so it fits every screen. Six pages, each a headline, two lines and a picture: Next the page's one
-- main action, Back and a dot for each page beside it. A page comes in as a window does (gui.rise_in: run by the game,
-- no idle OnUpdate). Its pictures are the addon's own parts (the Trust scale's colors, the title bar's sources, a
-- figure, the buttons' tones); an example is marked as one, and no figure is the player's that is not (the bags' worth
-- on the last page is theirs, by today's prices). It replaces the popup of 110 words the Search tab showed at the
-- first visit (main.lua, welcome, until 0.10).
WELCOME_WIDTH, WELCOME_HEIGHT = 640, 380
local PICTURE_HEIGHT, TEXT_WIDTH, DOT = 170, 500, 6
-- Trust's bands, the Deals tab's own (core/deal_rule.lua)
local MAYBE_FROM, GOOD_FROM, EXAMPLE_TRUST = deal_rule.TRUST_MAYBE, deal_rule.TRUST_BUY, 82

-- What the player's bags are worth today, each item by its best way after the cut (core/outcomes.lua, ways: posting,
-- a vendor, disenchanting), a bound item without posting. nil while nothing in them has a price; then how many items
-- had one.
function M.bags_worth()
    local outcomes = require 'tp.core.outcomes'
    local total, priced = 0, 0
    for at in info.inventory() do
        local key, count = info.container_price_key(at[1], at[2])
        local item_id = key and tonumber(strmatch(key, '^(%d+)'))
        if item_id then
            local slot = C_Container.GetContainerItemInfo(at[1], at[2])
            local bound = type(slot) == 'table' and slot.isBound
            local best = outcomes.ways(item_id, key, count or 1, not bound)[1]
            if best and best.amount > 0 then
                total, priced = total + best.amount, priced + 1
            end
        end
    end
    return priced > 0 and total or nil, priced
end

-- The sources of prices this character has, for the third page: the player's own Full scans always; TradeSkillMaster's
-- where its prices are read (decision 23); our data where it is installed (the public build never names it).
function M.source_rows()
    local price = require 'tp.core.price'
    local rows = {}
    if price.data_active() then
        tinsert(rows, {'Trade Prince data', 'Every listing of your house, hour by hour: usual prices and what sells.', 'At once'})
    end
    -- (TradeSkillMaster's row always: bring your own data, where none is read, the wink of the promotional pictures;
    -- with one row alone the page stood empty, found in tools/sim's pictures 2026-12-03)
    if price.tsm_active() then
        tinsert(rows, {'TradeSkillMaster', 'Its prices and what its players sell, read through its addon.', 'At once'})
    else
        tinsert(rows, {'TradeSkillMaster', 'Optional: with it installed, its prices are read at once.', 'Not installed'})
    end
    tinsert(rows, {'Your Full scans', 'Every price on the house; what sells from two of them 15 minutes to 2 hours apart.', 'Your first visit'})
    return rows
end

-- The tour, the second page (2026-12-03, the owner: the welcome "explaining all of the key features of the add-on and
-- giving them a good impression"): each tab by its mark in its own hue and what it is for in a line, a part's only
-- while it is loaded (Professions, and Find upgrades on Search's first row)
TOUR = {
    {'search', 'Search', 'Any item: every listing and its prices.'},
    {'deals', 'Deals', 'Auctions that resell for more, with Trust.'},
    {'sell', 'Sell', 'What your bags bring, and the price to post.'},
    {'auctions', 'Auctions', 'Yours on the house, and which are undercut.'},
    {'bids', 'Bids', 'Your bids, and what each one is worth.'},
    {'results', 'Results', 'What your purchases turned into.'},
    {'professions', 'Professions', 'To 300 the cheapest or the fastest way.', part = 'TradePrince_Professions'},
    {'upgrade', 'Find upgrades', 'Gear on the house better than yours.', part = 'TradePrince_Upgrades'},
}
function M.tour_rows()
    local out = {}
    for _, row in ipairs(TOUR) do
        if not row.part or part_loaded(row.part) then
            tinsert(out, row)
        end
    end
    return out
end
local TOUR_PITCH, TOUR_MARK = 42, 18

local function centered_label(parent, size, color)
    local label = gui.label(parent, size)
    gui.text_color(label, color)
    label:SetJustifyH('CENTER')
    label:SetWordWrap(true)
    return label
end

-- each page: its headline, its two lines (a function: words that depend on this character), and its picture, drawn
-- into the holder the page gives it
local PAGES = {
    {
        headline = 'Welcome to Trade Prince',
        lines = 'It finds auctions that resell for more, says how sure it is of each, and helps you sell what you have.',
        picture = function(holder)
            local crest = holder:CreateTexture(nil, 'ARTWORK')
            crest:SetTexture(brand.CREST)
            crest:SetSize(132, 132)
            crest:SetPoint('CENTER', holder, 'CENTER', 0, 0)
        end,
    },
    {
        headline = 'A tab for each job',
        lines = 'Pick a row on any tab and its sheet opens beside the list: the prices, the chart, and the one button for it.',
        picture = function(holder)
            local column = TEXT_WIDTH / 2
            for i, row in ipairs(tour_rows()) do
                local cell = CreateFrame('Frame', nil, holder)
                cell:SetSize(column, TOUR_PITCH)
                cell:SetPoint('TOPLEFT', holder, 'TOP', -TEXT_WIDTH / 2 + ((i - 1) % 2) * column, -floor((i - 1) / 2) * TOUR_PITCH)
                local mark = cell:CreateTexture(nil, 'ARTWORK')
                mark:SetSize(TOUR_MARK, TOUR_MARK)
                mark:SetPoint('TOPLEFT', cell, 'TOPLEFT', 0, -1)
                if row[1] == 'upgrade' then
                    mark:SetTexture([[Interface\AddOns\TradePrince\textures\upgrade-shield.tga]])
                    gui.vertex_color(mark, tp.color.upgrade.shield)
                    local arrow = cell:CreateTexture(nil, 'OVERLAY')
                    arrow:SetTexture([[Interface\AddOns\TradePrince\textures\upgrade-arrow.tga]])
                    arrow:SetAllPoints(mark)
                    gui.vertex_color(arrow, tp.color.upgrade.arrow)
                else
                    mark:SetTexture([[Interface\AddOns\TradePrince\textures\tab-]] .. row[1] .. '.tga')
                    gui.vertex_color(mark, tp.color.tab[row[1]])
                end
                local name = gui.label(cell, gui.TEXT_SIZES.body)
                gui.text_color(name, tp.color.value)
                name:SetPoint('TOPLEFT', mark, 'TOPRIGHT', gui.TAB_MARK_GAP, 1)
                name:SetText(row[2])
                local line = gui.label(cell, gui.TEXT_SIZES.label)
                gui.text_color(line, tp.color.label.enabled)
                line:SetPoint('TOPLEFT', name, 'BOTTOMLEFT', 0, -gui.TEXT_GAP)
                line:SetPoint('RIGHT', cell, 'RIGHT', -gui.GAP, 0)
                line:SetJustifyH('LEFT')
                line:SetWordWrap(false)
                line:SetText(row[3])
                cell.name, cell.line = name, line
                holder['tour' .. i] = cell
            end
        end,
    },
    {
        headline = 'Will it sell?',
        lines = format('Trust is about the chance in 100 that one sells at the price named within two days. Good from %d, Maybe from %d, Skip under.', GOOD_FROM, MAYBE_FROM),
        picture = function(holder)
            local width, height, steps = 420, 10, 60
            local bar = CreateFrame('Frame', nil, holder)
            bar:SetSize(width, height)
            bar:SetPoint('CENTER', holder, 'CENTER', 0, -10)
            for i = 1, steps do
                local piece = bar:CreateTexture(nil, 'ARTWORK')
                piece:SetTexture([[Interface\Buttons\WHITE8X8]])
                piece:SetSize(width / steps, height)
                piece:SetPoint('LEFT', bar, 'LEFT', (i - 1) * width / steps, 0)
                piece:SetVertexColor(tp.scale_color((i - .5) / steps))
            end
            for _, at in ipairs{MAYBE_FROM, GOOD_FROM} do
                local tick = bar:CreateTexture(nil, 'OVERLAY')
                tick:SetTexture([[Interface\Buttons\WHITE8X8]])
                tick:SetPoint('TOP', bar, 'TOPLEFT', width * at / 100, 4)
                tick:SetHeight(height + 8)
                gui.hairline(tick, 'width', 2)
                gui.vertex_color(tick, tp.color.window.background)
            end
            for _, band in ipairs{{'Skip', 0, MAYBE_FROM}, {'Maybe', MAYBE_FROM, GOOD_FROM}, {'Good', GOOD_FROM, 100}} do
                local word = gui.label(bar, gui.TEXT_SIZES.body)
                word:SetPoint('TOP', bar, 'BOTTOMLEFT', width * (band[2] + band[3]) / 200, -gui.GAP)
                word:SetTextColor(tp.scale_color((band[2] + band[3]) / 200))
                word:SetText(band[1])
            end
            -- the mark comes to rest on the example's number, as the page comes in (the window's slow speed)
            local mark = CreateFrame('Frame', nil, bar)
            mark:SetSize(2, height + 16)
            mark:SetPoint('CENTER', bar, 'LEFT', width * EXAMPLE_TRUST / 100, 0)
            local line = mark:CreateTexture(nil, 'OVERLAY')
            line:SetTexture([[Interface\Buttons\WHITE8X8]])
            line:SetAllPoints()
            gui.vertex_color(line, tp.color.value)
            local number = gui.label(mark, gui.TEXT_SIZES.title)
            gui.text_color(number, tp.color.value)
            number:SetPoint('BOTTOM', mark, 'TOP', 0, gui.GAP)
            number:SetText(tostring(EXAMPLE_TRUST))
            if mark.CreateAnimationGroup then
                local group = mark:CreateAnimationGroup()
                local back = group:CreateAnimation('Translation')
                back:SetOffset(-width * EXAMPLE_TRUST / 100, 0)
                back:SetDuration(0)
                back:SetOrder(1)
                local come = group:CreateAnimation('Translation')
                come:SetOffset(width * EXAMPLE_TRUST / 100, 0)
                come:SetDuration(gui.SPEED.slow * 2)
                come:SetSmoothing('OUT')
                come:SetOrder(2)
                holder:HookScript('OnShow', function() group:Stop(); group:Play() end)
            end
            local note = gui.label(holder, gui.TEXT_SIZES.label)
            gui.text_color(note, tp.color.text.disabled)
            note:SetPoint('BOTTOM', holder, 'BOTTOM', 0, 0)
            note:SetText(format('An example: Trust %d, so Good.', EXAMPLE_TRUST))
        end,
    },
    {
        headline = 'Where its prices come from',
        lines = function()
            local price = require 'tp.core.price'
            if price.data_active() or price.tsm_active() then
                return 'Prices are in hand from your first visit. Your own Full scans add this house\'s newest, and what you buy and sell.'
            end
            return 'From your own Full scans: every price at the first, and what sells once a second follows 15 minutes to 2 hours later.'
        end,
        picture = function(holder)
            -- (a row each, a hairline between them midway (a row's words are about 28 high), the rows in the middle of
            -- the picture's room)
            local PITCH = 52
            local rows = {}
            for i = 1, 3 do
                local name = gui.label(holder, gui.TEXT_SIZES.body)
                gui.text_color(name, tp.color.value)
                local when = gui.label(holder, gui.TEXT_SIZES.body)
                gui.text_color(when, tp.color.accent.text)
                when:SetPoint('TOPRIGHT', name, 'TOPLEFT', TEXT_WIDTH, 0)
                local what = gui.label(holder, gui.TEXT_SIZES.label)
                gui.text_color(what, tp.color.label.enabled)
                what:SetPoint('TOPLEFT', name, 'BOTTOMLEFT', 0, -gui.TEXT_GAP)
                local rule = holder:CreateTexture(nil, 'ARTWORK')
                rule:SetTexture([[Interface\Buttons\WHITE8X8]])
                rule:SetPoint('BOTTOMLEFT', name, 'TOPLEFT', 0, (PITCH - 28) / 2)
                rule:SetWidth(TEXT_WIDTH)
                gui.hairline(rule, 'height')
                gui.vertex_color(rule, tp.color.rule)
                rows[i] = {name, what, when, rule = rule}
            end
            holder:HookScript('OnShow', function()
                local list = source_rows()
                local top = (PICTURE_HEIGHT - #list * PITCH) / 2 + gui.GROUP_GAP
                for i, row in ipairs(rows) do
                    local source = list[i]
                    for j = 1, 3 do
                        row[j]:SetText(source and source[j] or '')
                    end
                    row[1]:ClearAllPoints()
                    row[1]:SetPoint('TOPLEFT', holder, 'TOP', -TEXT_WIDTH / 2, -top - (i - 1) * PITCH)
                    row.rule:SetShown(source ~= nil and i > 1)
                end
            end)
        end,
    },
    {
        headline = 'Your click, every time',
        lines = 'One click is one action. Nothing buys, posts or cancels on its own, and every price is said before you click.',
        picture = function(holder)
            local previous
            for _, spec in ipairs{{'Buy', 'primary'}, {'Post', 'primary'}, {'Cancel', 'undo'}} do
                local btn = gui.button(holder)
                btn:SetText(spec[1])
                gui.set_size(btn, 110, gui.CONTROL_HEIGHT + 8)
                if spec[2] == 'primary' then gui.set_primary(btn) else gui.set_tone(btn, spec[2]) end
                -- (a picture of the buttons: it takes no click)
                btn:EnableMouse(false)
                if previous then
                    btn:SetPoint('LEFT', previous, 'RIGHT', gui.GROUP_GAP, 0)
                else
                    btn:SetPoint('CENTER', holder, 'CENTER', -110 - gui.GROUP_GAP, 10)
                end
                previous = btn
            end
            local note = gui.label(holder, gui.TEXT_SIZES.label)
            gui.text_color(note, tp.color.text.disabled)
            note:SetPoint('BOTTOM', holder, 'BOTTOM', 0, 0)
            note:SetText('Examples: on the tabs, each is one click of yours.')
        end,
    },
    {
        headline = 'Where to start',
        lines = 'Open any auction house: Trade Prince opens with it, and Blizzard UI in its title bar brings back the game\'s own. Away from one: /prince, or the crowned coin on the minimap.',
        picture = function(holder)
            local row = gui.figures(holder, {
                {key = 'bags', title = 'Your bags today', tip = 'What everything in your bags brings by its best way (posting, a vendor, disenchanting), after the cut, at today\'s prices: an estimate.'},
            })
            row:SetPoint('CENTER', holder, 'CENTER', 0, 0)
            row:SetWidth(280)
            holder:HookScript('OnShow', function()
                local worth, priced = bags_worth()
                if worth then
                    row.tiles.bags:set(money.to_short(worth), format('%s with a price, by its best way', tp.count_text(priced, 'item')))
                else
                    row.tiles.bags:set(tp.color.label.enabled('After a Full scan'), 'Your first Full scan prices everything on the house')
                end
            end)
        end,
    },
}
M.WELCOME_PAGES = #PAGES

local function build()
    local frame = gui.window('TradePrinceWelcome', true)
    frame:SetFrameStrata('DIALOG')
    frame:SetSize(WELCOME_WIDTH, WELCOME_HEIGHT)
    frame:SetPoint('CENTER', UIParent, 'CENTER', 0, 40)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:Hide()
    gui.title_bar(frame, 'Welcome')
    gui.gold_frame(frame)
    gui.close_on_escape(frame)
    local pages = {}
    for i, spec in ipairs(PAGES) do
        local page = CreateFrame('Frame', nil, frame)
        page:SetPoint('TOPLEFT', frame, 'TOPLEFT', gui.EDGE, -(gui.TITLE_BAR + gui.GROUP_GAP))
        page:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', -gui.EDGE, gui.EDGE + gui.CONTROL_HEIGHT + gui.GROUP_GAP)
        local holder = CreateFrame('Frame', nil, page)
        holder:SetPoint('TOPLEFT', page, 'TOPLEFT', 0, 0)
        holder:SetPoint('TOPRIGHT', page, 'TOPRIGHT', 0, 0)
        holder:SetHeight(PICTURE_HEIGHT)
        spec.picture(holder)
        local headline = centered_label(page, gui.TEXT_SIZES.title, tp.color.value)
        headline:SetPoint('TOP', holder, 'BOTTOM', 0, -gui.GROUP_GAP)
        headline:SetWidth(TEXT_WIDTH)
        headline:SetText(spec.headline)
        local lines = centered_label(page, gui.TEXT_SIZES.body, tp.color.text.enabled)
        lines:SetPoint('TOP', headline, 'BOTTOM', 0, -gui.GAP)
        lines:SetWidth(TEXT_WIDTH)
        page:HookScript('OnShow', function()
            lines:SetText(type(spec.lines) == 'function' and spec.lines() or spec.lines)
        end)
        page.headline, page.lines, page.holder = headline, lines, holder
        gui.rise_in(page)
        page:Hide()
        pages[i] = page
    end
    -- the foot: Back at the left, the dots in the middle, Next (the main action) at the right
    local back = gui.button(frame)
    back:SetText('Back')
    gui.set_size(back, 90, gui.CONTROL_HEIGHT)
    back:SetPoint('BOTTOMLEFT', frame, 'BOTTOMLEFT', gui.EDGE, gui.EDGE)
    back:SetScript('OnClick', function() show_welcome_page(welcome_page - 1) end)
    local forward = gui.button(frame)
    gui.set_size(forward, 90, gui.CONTROL_HEIGHT)
    forward:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', -gui.EDGE, gui.EDGE)
    gui.set_primary(forward)
    forward:SetScript('OnClick', function()
        if welcome_page < #pages then
            show_welcome_page(welcome_page + 1)
        else
            frame:Hide()
        end
    end)
    local dots = {}
    for i = 1, #pages do
        local dot = frame:CreateTexture(nil, 'ARTWORK')
        dot:SetTexture([[Interface\Buttons\WHITE8X8]])
        dot:SetSize(DOT, DOT)
        dot:SetPoint('CENTER', frame, 'BOTTOM', (i - (#pages + 1) / 2) * (DOT + gui.GAP), gui.EDGE + gui.CONTROL_HEIGHT / 2)
        dots[i] = dot
    end
    M.welcome_frame, M.welcome_pages, M.welcome_back, M.welcome_next, M.welcome_dots = frame, pages, back, forward, dots
end

-- page i of the welcome (1 to 6), the others hidden; the foot follows it
welcome_page = 1
function M.show_welcome_page(i)
    if not welcome_frame then
        build()
    end
    i = max(1, min(#welcome_pages, i or 1))
    welcome_page = i
    for j, page in ipairs(welcome_pages) do
        if j == i then page:Show() else page:Hide() end
        gui.vertex_color(welcome_dots[j], j == i and tp.color.crown.text or tp.color.label.disabled)
    end
    if i > 1 then welcome_back:Enable() else welcome_back:Disable() end
    welcome_next:SetText(i < #welcome_pages and 'Next' or 'Done')
end

-- the welcome from its first page (Settings: Show the welcome again; and at the first login after install)
function M.open_welcome()
    show_welcome_page(1)
    welcome_frame:Show()
    welcome_frame:Raise()
end

-- at the first login after install (main.lua, LOADED: fresh_install), a few seconds in, once an account
function M.welcome_once()
    if account_data.welcomed then
        return
    end
    account_data.welcomed = true
    open_welcome()
end

-- What is new in this release, for Settings' What's new (0.10, item 23: "the release's notes had no place"): the
-- release's notes (its tag's message) as a player notices it (CLAUDE.md, Words), a line each. Written again with every
-- release. (0.12.4's first, then 0.12.3's and 0.12.2's: CurseForge has 0.12.1, and the owner, 2026-12-08: "0.12.1 is on
-- curseforge so the changelog should just be from this latest release". Nothing only our data gives: the public build
-- shows this too.)
M.WHATS_NEW = {
    'Every auction shows its try: 1st the first time it goes up, 2nd once it came back, and so on, from the 3rd in orange. In the mailbox, on the Auctions tab, in Post all and beside Came back unsold in the tooltip.',
    'Results: tick Back twice or more to list what you hold from the Deals tab that came back twice or more. Made\'s tooltip splits the deposits lost into 1st tries and tries again.',
    'Your sales, purchases and expired auctions read from the mail count once each, however long the mailbox stays open and after a /reload at it. Those counted twice before are taken out at your first login.',
    'The Professions tab counts what a vendor pays for each craft as the game says it, where it said 0c for many crafts.',
    'The price chart now shows a day your scans priced even when the days beside it have no price.',
    'Post all can be resized from its bottom right corner, like the main window, and opens at the size you left it.',
}
function M.whats_new_text()
    local version = gsub(C_AddOns.GetAddOnMetadata('TradePrince', 'Version') or '', '^forever%-', '')
    local lines = {'New in Trade Prince ' .. version}
    for _, line in ipairs(WHATS_NEW) do
        tinsert(lines, '- ' .. line)
    end
    return table.concat(lines, '\n')
end

-- The bug report as one line, for Settings' Report a bug: /prince bug's lines (core/bug.lua), joined, to copy from a box
-- (the chat cannot be copied from)
function M.bug_report_text()
    return table.concat(require('tp.core.bug').lines(), ' | ')
end
