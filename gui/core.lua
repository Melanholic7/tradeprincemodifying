select(2, ...) 'tp.gui'

local tp = require 'tp'

-- Forever does not load fonts from addons (it rejected Barlow, a basic rebuild of it and
-- PT Sans Narrow, while its own fonts load), so the game's own fonts are the choice. TrueType too (Seen
-- 2026-11-26, E11 in the owner's /prince test: two TrueType fonts ShamanPower ships, at the paths it ships them,
-- were refused: SetFont answered false, GetFont kept the old file).
-- Trade Prince (the owner, 2026-11-26: "the game's plain narrow font for every word"): one font for
-- every word and every figure, the game's narrow one (NumberFont_Normal_Med is Fonts\ARIALN.TTF; Code:
-- Forever's Blizzard_Fonts_Shared/Mainline/Fonts.xml). Friz Quadrata, the font of the game's own windows,
-- is no longer used anywhere.
M.font = (function()
    local font = CreateFrame'Frame':CreateFontString()
    font:SetFontObject(NumberFont_Normal_Med)
    return font:GetFont()
end)()
-- Four sizes and no others (the direction, .impeccable/surfaces/tradeprince-frame-lua.md): 12 for labels
-- and notes, 13 for the body (rows, controls, a row's words), 16 for titles, 22 for a figure's value.
-- A size given in the older scale (font_size below: 13, 15, 18; a figure's 22; what the tabs ask for)
-- is drawn at the one of the four it stands for.
M.TEXT_SIZES = tp.immutable-{label = 12, body = 13, title = 16, figure = 22}
function M.words_size(size)
    if size >= 22 then
        return 22
    elseif size >= 16 then
        return 16
    elseif size >= 14 then
        return 13
    end
    return 12
end

-- Trade Prince (the owner, 2026-11-24, of a Pause button against the window's edge, a Sound label
-- against the other and the scan bar in the corner: "make sure button spacing is consistent across
-- the addon"). One margin and one set of gaps for the whole window:
--   EDGE       from the window's left and right edges to everything in it: the rows of controls,
--              the tables, the scan bar. The window's body is inset by it (frame.lua), so a tab
--              places the first and last control of a row at 0 and never carries the margin itself
--              (they stood at 4, 5, 6, 8 or 10, each row its own).
--   GAP        between two controls side by side
--   LABEL_GAP  between a label and the control it names
--   GROUP_GAP  between one labelled control and the next label
--   TEXT_GAP   between a button and the line of words that follows it
-- Inside a panel with an edge of its own (a table's bar, the buy bar, a popup) what is in it keeps
-- the panel's own padding.
M.EDGE = 10
M.GAP = 6
M.LABEL_GAP = 6
M.GROUP_GAP = 16
M.TEXT_GAP = 12
-- A window's top (gui.window, title_bar): the title bar, TITLE_BAR high, with the window's name at the
-- left, the main window's tabs beside it and the close cross at the right, a hairline under it. In the
-- main window what belongs to every tab is in it too, right of the tabs: Find upgrades, the prices' age,
-- the gold and the settings gear (frame.lua). A tab's page, the window's body, starts WINDOW_TOP under the
-- window's top, and its content ends BOTTOM_BAR over the window's foot (Full scan or the scan bar's words,
-- and the footer). (2026-11-26: the game's portrait frame, its title strip and toolbar, 56 high, and its tabs
-- hanging under the window went that night; then the window's own row under the title bar, 32 high, with
-- the Watch list, the prices' age, Find upgrades, the gear and Full scan: the owner, "with the watchlist
-- gone ... move the remaining elements of that row into the header and footer ... this way we save a
-- full row of space". Every tab's body is 32 higher for it.)
M.TITLE_BAR = 30
M.WINDOW_TOP = TITLE_BAR
M.BOTTOM_BAR = 29
-- a word tab's room either side of its words, how far its underline reaches past them, and a segment's
-- room either side of its words (radio_row)
-- (10 until 2026-12-01: each tab's mark took room, and the title bar must hold all at the smallest window)
M.TAB_PAD = 7
M.UNDERLINE_OVER = 4
-- the least room either side of a button's words, and of a segment's (2026-12-01, the owner, of Find upgrades in game:
-- "We need some more margins between the text and the border of the buttons ... it almost looks like the text will
-- overflow the button, please fix this across all buttons"; a segment's was 10, and buttons had what their callers gave)
M.BUTTON_PAD = 12
M.SEGMENT_PAD = BUTTON_PAD

-- Trade Prince (the owner, 2026-11-26: "make sure all tabs follow roughly the same format, i.e. header
-- (static), main action bar, scan / search, etc. filters, key metrics ..., and then the main event (table,
-- inventory, results, etc.), make sure they follow the same formats in terms of fonts, sizes,
-- alignments"). Every tab's page, from the top of the window's body down, one of each:
--   the window's title bar (frame.lua): the same on every tab, above the body
--   1. the action row, page_row(frame, 1): the tab's main action first at the left (its one accent button,
--      set_primary), then its state in words, TEXT_GAP after it; what tunes the action, at the right
--   2. the filter row, page_row(frame, 2): what narrows what the page shows, from the left: each a label
--      (row_label) then its control, LABEL_GAP between them and GROUP_GAP to the next label. A tab with nothing
--      for it has none (0.10, item 13, decision 29: the rule until then left it empty, so the figures stood at
--      one height on every tab): tp.tab's rows = 1, and the content rises a row (frame.lua, place_content)
--   3. the figures (figures), at the top of the window's content (tp.frame.content, CONTENT_TOP under
--      the body's top), expanded or compact, their toggle at their right end (figures_toggle, 2026-12-02)
--   4. the main event (the table, the bags, the chart and lists), FIGURE_ROOM under the content's top
--      while the figures are expanded, FIGURE_COMPACT_ROOM while compact, down to the content's bottom
-- A row is CONTROL_HEIGHT tall, as are the buttons, boxes and dropdowns in it; they are placed by their
-- LEFT and RIGHT points on the row or on each other, so all share its middle. Words in a row are
-- ROW_FONT: the labels gray, the state white, a note in the note gray.
M.CONTROL_HEIGHT = 24
-- the first row's top under the body's top, and from one row's top to the next
M.ROW_TOP = 8
M.ROW_STEP = 40
-- the content under the two rows, as far under the second as the first is under the body's top; a row higher on a
-- tab with one row (CONTENT_TOP_ONE)
M.CONTENT_TOP = ROW_TOP + ROW_STEP + CONTROL_HEIGHT + ROW_TOP
M.CONTENT_TOP_ONE = CONTENT_TOP - ROW_STEP

-- Tables, one way for all of them (2026-11-26, the final critique's issue 10: "one alignment, one missing
-- mark, one row height"):
--   TABLE_ROW   the row height of every main table (gui/auction_listing.lua: Search, Deals, Auctions, Bids,
--               Results' by item). Search and Deals were 19 high, Auctions and Bids 22: the window's row
--               under the title bar went that morning, and the page has the room
--   CELL_INSET  how far a cell's words and a header's stand in from their column's edges, left and right
--               (1 until then: a right-aligned amount touched the next column's left-aligned words)
--   MISSING     the one mark for a value nobody knows (no usual price, no buyout, a seller the game does not
--               name): a dash in the note gray. The tables said '---', '?', '-', 'none' or nothing.
-- A column's words are aligned by what they are: words left; money, a %, a count and a time right. None
-- is centred (the tab's own column specs say so; auction_listing's shared ones are its).
M.TABLE_ROW = 22
M.CELL_INSET = 4
M.MISSING = tp.color.text.disabled('—')

M.font_size = tp.immutable-{
    small = 13,
    medium = 15,
    large = 18,
}
-- the words in a page's rows (page_row)
M.ROW_FONT = font_size.medium

-- the gray lines at the bottom of a row's tooltip that say what its
-- clicks do. The text is "Click: select  ·  Right-click: search"; each click gets its own line, the
-- click on the left and what it does on the right (one wrapped paragraph was hard to read, a tester
-- build 1). A tooltip holding only the hint (alone) has no blank line above it.
M.HINT_SEPARATOR = '  ·  '
-- (the tooltip's gray and white: color.lua, tip)
function M.add_click_hint(tooltip, text, alone)
    if not text or text == '' then
        return
    end
    if not alone then
        tooltip:AddLine(' ')
    end
    -- (DaylightUI's tooltips say the clicks in the accent, at 80%)
    local r, g, b = tp.color.tip.hint()
    -- split by hand: tp.split only handles one-character separators
    local parts, start = {}, 1
    while true do
        local i, j = strfind(text, HINT_SEPARATOR, start, true)
        tinsert(parts, strsub(text, start, (i or 0) - 1))
        if not i then break end
        start = j + 1
    end
    for _, part in ipairs(parts) do
        local click, action = strmatch(part, '^(.-):%s*(.*)$')
        if click then
            tooltip:AddDoubleLine(click, action, r, g, b, r, g, b)
        else
            tooltip:AddLine(part, r, g, b)
        end
    end
end

do
    local id = 1
    function M.unique_name()
        id = id + 1
        return 'tp.frame' .. id
    end
end

function M.set_size(frame, width, height)
    frame:SetWidth(width)
    frame:SetHeight(height or width)
end

-- a font string's or a texture's color from a palette color (tp.color)
function M.text_color(region, color)
    region:SetTextColor(color())
end

function M.texture_color(texture, color)
    texture:SetColorTexture(color())
end

function M.vertex_color(texture, color)
    texture:SetVertexColor(color())
end

-- How wide a font string's words are, whatever room they have: a control sized to its words (fit) asks
-- this. Where GetStringWidth is no wider than the room the words already have, a button sized by it never
-- grows past its first width (2026-11-26, the renderer: Auctions' "Cancel undercut (3) for 25c an..."; Unknown
-- in game, the renderer's rule, tools/render/render.sh: the Auctions tab's Cancel undercut button showing its
-- whole words in game settles it either way). The game sizes a dropdown to its words with
-- GetUnboundedStringWidth (Code: Forever's Blizzard_Menu/MenuTemplates.lua, DropdownTextMixin:UpdateText;
-- SimpleFontStringAPIDocumentation.lua); GetStringWidth where a font string has no such method.
function M.text_width(region)
    local unbounded = region.GetUnboundedStringWidth
    return (unbounded and unbounded(region) or region:GetStringWidth()) or 0
end

-- a font string in the font for words at one of the four sizes, with DaylightUI's drop shadow (one pixel down and
-- right, black at 60%: its words have it, 2026-11-30; flat from 2026-11-26 until then)
M.SHADOW = {1, -1, .6}
function M.set_words_font(region, size, flags)
    region:SetFont(font, words_size(size), flags)
    region:SetShadowColor(0, 0, 0, SHADOW[3])
    region:SetShadowOffset(SHADOW[1], SHADOW[2])
end

-- A frame gets a fill and a 1px outline, square (the UI Kit), and its SetBackdropColor and
-- SetBackdropBorderColor are replaced so every existing caller recolors the shape instead of a backdrop.
local WHITE = [[Interface\Buttons\WHITE8X8]]

-- Trade Prince (2026-11-26): a hairline is one physical pixel at any scale. A strip one unit high fell
-- between pixels at most scales, blurred over two or vanished. The game's PixelUtil (Code: Forever's
-- Blizzard_SharedXML/PixelUtil.lua) gives the size of n whole pixels for a region's effective scale; the
-- strip's own snapping is turned off so it is never rounded to nothing (as the game's NineSlice.lua does).
-- Every strip is kept here and sized again when the scale changes: the game's UI scale or display size
-- (events), the window's Scale setting (frame.lua, set_window_scale), a window shown at another scale.
local hairlines = setmetatable({}, {__mode = 'k'}) -- a strip -> {'height' or 'width', pixels}
local function pixel_size(region, n)
    if PixelUtil and PixelUtil.GetNearestPixelSize then
        return PixelUtil.GetNearestPixelSize(n, region:GetEffectiveScale(), n)
    end
    return n
end
local function size_hairline(strip)
    local spec = hairlines[strip]
    if spec[1] == 'height' then
        strip:SetHeight(pixel_size(strip, spec[2]))
    else
        strip:SetWidth(pixel_size(strip, spec[2]))
    end
end
-- strip: a texture placed across (side 'height') or down (side 'width'); n pixels thick, 1 if not given
function M.hairline(strip, side, n)
    strip:SetSnapToPixelGrid(false)
    strip:SetTexelSnappingBias(0)
    hairlines[strip] = {side, n or 1}
    size_hairline(strip)
    return strip
end
function M.snap_hairlines()
    for strip in pairs(hairlines) do
        size_hairline(strip)
    end
end
tp.event_listener('UI_SCALE_CHANGED', function() snap_hairlines() end)
tp.event_listener('DISPLAY_SIZE_CHANGED', function() snap_hairlines() end)

local shape_methods = {}

function shape_methods:build()
    local left, right, top, bottom = self.left, self.right, self.top, self.bottom
    local function rect()
        local t = self.frame:CreateTexture(nil, self.layer, nil, self.sublevel)
        t:SetTexture(WHITE)
        tinsert(self.pieces, t)
        return t
    end
    if self.kind == 'fill' then
        local t = rect()
        t:SetPoint('TOPLEFT', left, -top)
        t:SetPoint('BOTTOMRIGHT', -right, bottom)
    else
        local t = rect()
        t:SetPoint('TOPLEFT', left, -top)
        t:SetPoint('TOPRIGHT', -right, -top)
        hairline(t, 'height')
        t = rect()
        t:SetPoint('BOTTOMLEFT', left, bottom)
        t:SetPoint('BOTTOMRIGHT', -right, bottom)
        hairline(t, 'height')
        t = rect()
        t:SetPoint('TOPLEFT', left, -top)
        t:SetPoint('BOTTOMLEFT', left, bottom)
        hairline(t, 'width')
        t = rect()
        t:SetPoint('TOPRIGHT', -right, -top)
        t:SetPoint('BOTTOMRIGHT', -right, bottom)
        hairline(t, 'width')
    end
end

function shape_methods:SetColor(r, g, b, a)
    self.color = {r, g, b, a or 1}
    for _, t in ipairs(self.pieces) do
        t:SetVertexColor(r, g, b, a or 1)
    end
end

function shape_methods:SetShown(shown)
    for _, t in ipairs(self.pieces) do
        if shown then t:Show() else t:Hide() end
    end
end

local shape_mt = {__index = shape_methods}

-- left, right, top, bottom are insets like a backdrop's (negative values grow the shape)
local function create_shape(frame, layer, sublevel, kind, left, right, top, bottom)
    local shape = setmetatable({
        frame = frame, layer = layer, sublevel = sublevel, kind = kind,
        left = left or 0, right = right or 0, top = top or 0, bottom = bottom or 0,
        pieces = {},
    }, shape_mt)
    shape:build()
    return shape
end

local function shape_SetBackdropColor(self, r, g, b, a)
    self.tp_fill:SetColor(r, g, b, a)
end

local function shape_SetBackdropBorderColor(self, r, g, b, a)
    self.tp_border:SetColor(r, g, b, a)
end

function M.set_frame_style(frame, backdrop_color, border_color, left, right, top, bottom)
    if not frame.tp_fill then
        if frame.SetBackdrop then frame:SetBackdrop(nil) end
        frame.tp_fill = create_shape(frame, 'BACKGROUND', -8, 'fill', left, right, top, bottom)
        frame.tp_border = create_shape(frame, 'BACKGROUND', -6, 'line', left, right, top, bottom)
    end
    frame.SetBackdropColor = shape_SetBackdropColor
    frame.SetBackdropBorderColor = shape_SetBackdropBorderColor
    frame:SetBackdropColor(backdrop_color())
    frame:SetBackdropBorderColor(border_color())
end

function M.set_window_style(frame, left, right, top, bottom)
    set_frame_style(frame, tp.color.window.background, tp.color.window.border, left, right, top, bottom)
end

function M.set_panel_style(frame, left, right, top, bottom)
    set_frame_style(frame, tp.color.panel.background, tp.color.panel.border, left, right, top, bottom)
end

function M.set_content_style(frame, left, right, top, bottom)
    set_frame_style(frame, tp.color.content.background, tp.color.content.border, left, right, top, bottom)
end

-- a menu or popup: the panels' surface, solid whatever the panels' opacity (never registered with the
-- Background setting), so what lies under it does not show through its rows (see owns_popup and
-- drop_menu below); a hairline round it, no shadow
function M.set_menu_style(frame)
    set_frame_style(frame, tp.color.panel.background, tp.color.panel.border)
    -- (its shell: an outline and a soft shadow, or DaylightUI's own when it is loaded; once per frame)
    shell(frame, 'popup')
end

-- what is typed in or chosen from: the raised tone with a hairline (inputs, the buy bar's boxes)
function M.set_well_style(frame, left, right, top, bottom)
    set_frame_style(frame, tp.color.input.background, tp.color.input.border, left, right, top, bottom)
end

-- a one-physical-pixel outline round a frame, inset units in from its edge (gui.hairline's, snapped at any scale):
-- shape:SetColor(r, g, b, a) colors it, shape:SetShown(on) shows it. An item's quality ring (gui/auction_listing.lua)
function M.outline(frame, inset, layer)
    return create_shape(frame, layer or 'BORDER', 0, 'line', inset, inset, inset, inset)
end

-- A highlight shown while the mouse is over the frame: a lift of white over it (the drawing layer the
-- game shows only under the mouse; over the words too, so it is faint)
function M.add_highlight(frame, r, g, b, a)
    local shape = create_shape(frame, 'HIGHLIGHT', 0, 'fill')
    if r then
        shape:SetColor(r, g or 1, b or 1, a or .05)
    else
        shape:SetColor(tp.color.button.lift())
    end
    return shape
end

-- A table row's selection (DaylightUI's picked row): white at 8% with the accent at 16% over it and a 2px accent bar
-- at its left edge. Mouse over a row shows a lift of white (row_hover) instead.
function M.row_selection(row)
    local fill = row:CreateTexture(nil, 'BACKGROUND', nil, 2)
    fill:SetAllPoints()
    texture_color(fill, tp.color.picked)
    local bar = row:CreateTexture(nil, 'BORDER')
    bar:SetPoint('TOPLEFT')
    bar:SetPoint('BOTTOMLEFT')
    hairline(bar, 'width', 2)
    texture_color(bar, tp.color.accent.background)
    local selection = {}
    -- (asked of every row at each redraw: nothing done when nothing changes)
    function selection:Show() if not self.shown then fill:Show(); bar:Show(); self.shown = true end end
    function selection:Hide() if self.shown ~= false then fill:Hide(); bar:Hide(); self.shown = false end end
    function selection:IsShown() return self.shown end
    selection:Hide()
    return selection
end

-- Trade Prince (2026-11-26, the delight pass): a row lit as its record comes in (record.row_arrival, the
-- GetTime a tab gives it; the Deals tab, a new Good deal), so the eye finds the deal the sound announced
-- among the rows: the accent over the row, faded out by the game over ARRIVAL_SECONDS, slowly at first.
-- The game's own animation does it (one AnimationGroup a row, made the first time a row lights and played
-- again after; Code: Forever's SimpleAnimGroupAPIDocumentation.lua, Play(reverse, offset), as Blizzard's
-- ActionButton.lua plays one on from where it was; a texture at alpha 0 with an alpha animation of its own,
-- as Blizzard_CovenantSanctumUpgrades.xml's InnerGlow): nothing of ours runs while it fades, nothing at all
-- once it has. At rest the wash is at alpha 0, and a stopped or finished fade leaves it there (no
-- SetToFinalAlpha). Opacity only, no movement. Under the selection's fill.
M.ARRIVAL_SECONDS = 2.5
function M.row_arrival(row)
    local wash = row:CreateTexture(nil, 'BACKGROUND', nil, 1)
    wash:SetAllPoints()
    texture_color(wash, tp.color.arrival)
    wash:SetAlpha(0)
    local group = wash:CreateAnimationGroup()
    local fade = group:CreateAnimation('Alpha')
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0)
    fade:SetDuration(ARRIVAL_SECONDS)
    fade:SetSmoothing('IN')
    return {wash = wash, group = group}
end

-- What a row shows of its record's arrival, from SetRowInfo (gui/auction_listing.lua) as the row is given
-- its record (nothing built: it runs for each row the table draws). Lit from where the fade should be
-- (elapsed), so a record that moves to another row (a sort, a scroll) goes on fading there, and a row
-- given another record lets go of the light. A fade under way is left alone; one the game stopped (Unknown:
-- whether hiding a row, as each redraw does, stops its animation; seen in game if a Good deal coming in
-- during a round fades smoothly) is played on from where it should be.
function M.light_arrival(row, record)
    local at = record.row_arrival
    local elapsed = at and GetTime() - at
    if elapsed and (elapsed < 0 or elapsed >= ARRIVAL_SECONDS) then
        record.row_arrival, elapsed = nil, nil -- (faded: the record asks no more)
    end
    if elapsed then
        local arrival = row.arrival or row_arrival(row)
        row.arrival = arrival
        if row.lit ~= record or not arrival.group:IsPlaying() then
            row.lit = record
            arrival.group:Stop()
            arrival.group:Play(false, elapsed)
        end
    elseif row.lit then
        row.lit = nil
        row.arrival.group:Stop()
    end
end

-- DaylightUI's three speeds (its motion: FAST, NORMAL, SLOW, in seconds), the only ones Trade Prince's motion uses
M.SPEED = {fast = .12, normal = .2, slow = .4}

-- A row under the mouse: white at 6%, eased in over the fast speed by the game (an alpha animation the texture plays
-- as it shows; nothing of ours runs while it does), gone at once as the mouse leaves.
function M.row_hover(row)
    local hover = row:CreateTexture(nil, 'BACKGROUND', nil, 1)
    hover:SetAllPoints()
    texture_color(hover, tp.color.hover)
    hover:Hide()
    local ease = hover.CreateAnimationGroup and hover:CreateAnimationGroup()
    if ease then
        local fade = ease:CreateAnimation('Alpha')
        fade:SetFromAlpha(0)
        fade:SetToAlpha(1)
        fade:SetDuration(SPEED.fast)
        local show = hover.Show
        function hover:Show()
            if not self:IsShown() then
                show(self)
                ease:Play()
            end
        end
    end
    return hover
end



-- background opacity. The main window and the panels made by gui.panel are registered,
-- and only their fill fades: text, buttons, inputs and the buy bar stay solid. Never below 50%.
local backgrounds = {}
local background_opacity = 1
M.MIN_BACKGROUND_OPACITY = .5

local function paint_background(frame)
    local r, g, b, a = frame.tp_background_color()
    frame:SetBackdropColor(r, g, b, a * (frame.tp_opaque and 1 or background_opacity))
end

function M.register_background(frame, color)
    frame.tp_background_color = color
    tinsert(backgrounds, frame)
    paint_background(frame)
end

function M.set_background_opacity(opacity)
    background_opacity = tp.bounded(MIN_BACKGROUND_OPACITY, 1, opacity or 1)
    for _, frame in ipairs(backgrounds) do
        paint_background(frame)
    end
    return background_opacity
end

function M.panel(parent)
    local panel = CreateFrame('Frame', nil, parent, 'BackdropTemplate')
    set_panel_style(panel)
    register_background(panel, tp.color.panel.background)
    return panel
end

-- Trade Prince (2026-11-23): a window that Escape closes, without adding it to the game's UISpecialFrames.
-- Goldwright 0.6.0 said writing into that Blizzard table tainted Escape on this client; Goldwright 0.7.3 put
-- its windows back in it and says the cause of that taint was never traced (Outside: its code and notes, read
-- 2026-11-19 and 2026-11-30, docs/rivals/goldwright.md). Trade Prince keeps its own way (the owner's choice)
-- and writes nothing into the game's tables. The window takes the keyboard while shown and passes every key
-- on but Escape (Frame:SetPropagateKeyboardInput; Outside: warcraft.wiki.gg). The game does not let that
-- change in combat (Code: Forever's SimpleFrameAPIDocumentation.lua gives it restrictions; Outside:
-- warcraft.wiki.gg and Goldwright 0.7.3's notes, blocked in combat), so there every key passes on, Escape
-- too, and the window stays open (Unknown on Forever until checked).
-- Trade Prince (2026-11-26, the final critique's issue 13: Escape closed the window with a menu or the
-- settings open over it): Escape closes what is open over the window first, the menu or popup shown last
-- of those inside it (owns_popup keeps them: every drop_menu, the settings popup, the Search tab's menus),
-- one a press, and only then the window. The press that closes something goes no further (not to the
-- game's menu).
-- Trade Prince (2026-11-30): and the keys pass on again right after that press, the next frame
-- (C_Timer.After with 0; Outside: warcraft.wiki.gg), never left held until the next key. They were: a
-- fight that began first found the window holding every key (in combat OnKeyDown leaves them alone), and
-- abilities did not fire from the keyboard while it was open (Goldwright 0.7.3's notes tell of the same,
-- Outside). As a fight starts (PLAYER_REGEN_DISABLED) the keys are given back too, while the game still
-- allows it (InCombatLockdown false: Outside, as in gamepad.lua, not seen on Forever).
function M.close_on_escape(frame)
    local passing = true
    local function in_combat()
        return InCombatLockdown and InCombatLockdown()
    end
    local function pass_keys(on)
        if passing ~= on then
            passing = on
            frame:SetPropagateKeyboardInput(on)
        end
    end
    local function pass_again()
        if not in_combat() then
            pass_keys(true)
        end
    end
    frame:SetScript('OnKeyDown', function(self, key)
        if in_combat() then
            return
        end
        if key == 'ESCAPE' then
            pass_keys(false)
            local popup = open_popup(self)
            if popup then
                popup:Hide()
            else
                self:Hide()
            end
            if C_Timer and C_Timer.After then
                C_Timer.After(0, pass_again)
            end
        else
            pass_keys(true)
        end
    end)
    tp.event_listener('PLAYER_REGEN_DISABLED', pass_again)
    frame:HookScript('OnShow', function(self)
        if in_combat() then
            self:EnableKeyboard(false)
        else
            self:EnableKeyboard(true)
            passing = nil
            pass_keys(true)
        end
    end)
end

-- a ring round a frame, from inner to outer units outside its edge, as four strips (never a filled rect: the window's
-- glass is translucent and would show it)
local function ring(frame, sublevel, inner, outer, color)
    local pieces = {}
    local function strip()
        local t = frame:CreateTexture(nil, 'BACKGROUND', nil, sublevel)
        t:SetTexture(WHITE)
        vertex_color(t, color)
        tinsert(pieces, t)
        return t
    end
    local t = strip()
    t:SetPoint('BOTTOMLEFT', frame, 'TOPLEFT', -outer, inner)
    t:SetPoint('TOPRIGHT', frame, 'TOPRIGHT', outer, outer)
    t = strip()
    t:SetPoint('TOPLEFT', frame, 'BOTTOMLEFT', -outer, -inner)
    t:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', outer, -outer)
    t = strip()
    t:SetPoint('TOPRIGHT', frame, 'TOPLEFT', -inner, inner)
    t:SetPoint('BOTTOMLEFT', frame, 'BOTTOMLEFT', -outer, -inner)
    t = strip()
    t:SetPoint('TOPLEFT', frame, 'TOPRIGHT', inner, inner)
    t:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', outer, -inner)
    return pieces
end

-- EllesmereUI (2026-12-02, the owner: skin support "for ElvUI, EllesmereUI and DaylightUI", as Goldwright has; ElvUI left
-- out, it asks AI tools not to use it, roadmap decision 21): its skinning API for other addons (Code: EllesmereUI
-- 10.0.4's SKINNING_API.md, in .reference; read for its API, nothing of it copied). EllesmereUI.RegisterSkin hands a set
-- of primitives over at login, only while the player has EllesmereUI's skinning on for Trade Prince (on by default).
-- With them a window wears EllesmereUI's shell (S.Shell, without its dark title strip: Trade Prince's title bar has the
-- tabs), a popup or menu its panel (S.Panel): their look comes first. Both fade every texture drawn on the frame itself
-- (Code: its WindowEngine, FadeRegions), so the window's own fill and edge, our shell and the title bar's teal band and
-- gold rules give way to EllesmereUI's; the gold frame round the window is taken away too (gold_frame); the crest, the
-- tabs, the buttons and every page, on frames of their own, stay. DaylightUI, when it is loaded, comes before it. A frame
-- shelled before login waits in ellesmere_waiting and is dressed as the primitives come. Not its font (as DaylightUI's,
-- above), nor its accent: the palette is read once as it loads, and EllesmereUI says its accent only at login.
-- (module variables, not locals, so the tests can put them back)
ellesmere = nil
ellesmere_waiting = {}
local function dress_ellesmere(frame, kind)
    if frame.tp_ellesmere then
        return
    end
    frame.tp_ellesmere = true
    frame.tp_background_color = tp.color.content.background
    if frame.SetBackdropColor then frame:SetBackdropColor(0, 0, 0, 0) end
    if kind == 'window' then
        pcall(ellesmere.Shell, frame, {noTopBar = true})
    else
        pcall(ellesmere.Panel, frame)
    end
    if frame.tp_gold_frame then frame.tp_gold_frame:Hide() end
end
-- the primitives, once EllesmereUI has handed them over (nil before, without it, with DaylightUI, or with its skinning
-- off for Trade Prince)
function M.ellesmere_skin()
    return ellesmere
end
-- asked once as this file loads (and by the tests): EllesmereUI loads first (the TOC's OptionalDeps)
function M.register_ellesmere()
    local eui = rawget(_G, 'EllesmereUI')
    if tp.DaylightAPI() or type(eui) ~= 'table' or type(eui.RegisterSkin) ~= 'function' then
        return false
    end
    -- (the name EllesmereUI lists in its third-party skins, where the player can turn it off: the addon's on screen)
    pcall(eui.RegisterSkin, 'Trade Prince', function(S)
        if type(S) ~= 'table' or type(S.Shell) ~= 'function' or type(S.Panel) ~= 'function' then
            return
        end
        ellesmere = S
        for frame, kind in pairs(ellesmere_waiting) do
            dress_ellesmere(frame, kind)
        end
        tp.wipe(ellesmere_waiting)
    end)
    return true
end
register_ellesmere()

-- The shell round a window or a popup (2026-11-30, the owner: Trade Prince should "mesh" with DaylightUI). With
-- DaylightUI loaded, its own (API.Skin: the player's opacity, border, rounding and shadow; its border lies inside the
-- frame's edge, where nothing of Trade Prince's is: everything stands EDGE in), made again as the frame's size changes,
-- and our fill stays clear under its glass. Without it, drawn here just outside the frame, so no room inside is lost:
-- a soft shadow, a black outline and, round a window, a warm band (SHELL_BAND) lit along its top. kind: 'window' (the
-- main window, the mailbox panel) or 'popup' (a dialog, a menu: the outline and the shadow, no band).
M.SHELL_BAND = 6
function M.shell(frame, kind)
    if frame.tp_shell or frame.tp_daylight then
        return
    end
    -- (DaylightUI's API, its API.md: "dress your own window in the same shells, fonts and colors"; color.lua)
    local api = tp.DaylightAPI()
    if api and type(api.Skin) == 'function' then
        local opts = kind == 'window' and {window = true} or nil
        if pcall(api.Skin, frame, opts) then
            frame.tp_daylight = true
            -- its glass is the background: ours clear, whatever the Background setting (paint_background)
            frame.tp_background_color = tp.color.content.background
            frame:SetBackdropColor(0, 0, 0, 0)
            -- (its shell is set to the frame's points and follows it; its API.md asks for a call again after a resize
            -- for the corners' room, which a window of at least 1000 by 549 never lacks: only a popup, sized as it
            -- opens, is dressed again, never a window, which would be every frame of a drag)
            if kind ~= 'window' then
                frame:HookScript('OnSizeChanged', function(self) pcall(api.Skin, self, opts) end)
            end
            return
        end
    end
    local band = kind == 'window' and SHELL_BAND or 0
    local parts = {}
    parts.shadow = ring(frame, -8, band + 1, band + 4, tp.color.shell.shadow)
    parts.outline = ring(frame, -7, band, band + 1, tp.color.shell.outline)
    if band > 0 then
        parts.band = ring(frame, -7, 0, band, tp.color.shell.band)
        local lit = frame:CreateTexture(nil, 'BACKGROUND', nil, -6)
        lit:SetTexture(WHITE)
        lit:SetPoint('TOPLEFT', frame, 'TOPLEFT', -band, band)
        lit:SetPoint('TOPRIGHT', frame, 'TOPRIGHT', band, band)
        hairline(lit, 'height')
        vertex_color(lit, tp.color.shell.lit)
        parts.lit = lit
    end
    frame.tp_shell = parts
    -- (EllesmereUI's dresses it over ours: at once once it has handed its primitives over, else as it does)
    if ellesmere then
        dress_ellesmere(frame, kind)
    elseif rawget(_G, 'EllesmereUI') then
        ellesmere_waiting[frame] = kind
    end
end

-- A window as it opens: it fades in and rises RISE units over a little more than the normal speed (DaylightUI's), run
-- by the game (an AnimationGroup played on show; nothing of ours runs meanwhile, nothing at all after)
M.RISE = 8
function M.rise_in(frame)
    if not frame.CreateAnimationGroup then return end
    local group = frame:CreateAnimationGroup()
    local drop = group:CreateAnimation('Translation')
    drop:SetOffset(0, -RISE)
    drop:SetDuration(0)
    drop:SetOrder(1)
    local duration = SPEED.normal + .02
    local rise = group:CreateAnimation('Translation')
    rise:SetOffset(0, RISE)
    rise:SetDuration(duration)
    rise:SetSmoothing('OUT')
    rise:SetOrder(2)
    local fade = group:CreateAnimation('Alpha')
    fade:SetFromAlpha(0)
    fade:SetToAlpha(1)
    fade:SetDuration(duration)
    fade:SetOrder(2)
    frame:HookScript('OnShow', function() group:Stop(); group:Play() end)
end

-- A window (frame.lua, gui/mailbox.lua): the glass (its fill, by the Background setting), a rule round it inside, its
-- shell, and its rise as it opens.
-- opaque: at the color's own alpha, not the Background setting's (a window that stands over the main one, the welcome:
-- through 85% glass the window's words under it were read through its own, found in tools/sim's pictures 2026-12-03)
function M.window(name, opaque)
    local frame = CreateFrame('Frame', name, UIParent, 'BackdropTemplate')
    set_window_style(frame)
    frame.tp_opaque = opaque and true or nil
    register_background(frame, tp.color.window.background)
    shell(frame, 'window')
    rise_in(frame)
    return frame
end

-- Trade Prince 0.11.1 (the owner, 2026-12-05: "we should be able to drag the "post all" window around independently of
-- the main trade price window"): a window dragged by its empty space and title, kept where it was let go for the
-- account (account_data.window_places[key], its top left on the screen). frame:place(default) puts it there when it
-- opens, else where default puts it (beside the main window, which it then no longer follows).
-- sizes (0.12.4, the owner 2026-12-10: "the "Post all" window is a bit squeezed for space, can we make it resizable like
-- the main trade prince window?"): {width, height}, its default and least size. Then it is sized from its corner
-- (resize_grip), and its size is kept for the account apart from its place (account_data.window_sizes[key]): sized
-- but never moved, it still opens beside the main window. place() sizes it too, never past the screen.
function M.movable(frame, key, sizes)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag('LeftButton')
    frame:SetScript('OnDragStart', function(self) self:StartMoving() end)
    frame:SetScript('OnDragStop', function(self)
        self:StopMovingOrSizing()
        local left, top = self:GetLeft(), self:GetTop()
        if left and top then
            local places = type(tp.account_data.window_places) == 'table' and tp.account_data.window_places or {}
            tp.account_data.window_places = places
            places[key] = {tp.round(left), tp.round(top)}
        end
    end)
    function frame:place(default)
        local places = tp.account_data.window_places
        local at = type(places) == 'table' and places[key]
        self:ClearAllPoints()
        if type(at) == 'table' and type(at[1]) == 'number' and type(at[2]) == 'number' then
            self:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', at[1], at[2])
        else
            default(self)
        end
        if sizes then
            local all = tp.account_data.window_sizes
            local size = type(all) == 'table' and all[key]
            local width, height = sizes[1], sizes[2]
            if type(size) == 'table' and type(size[1]) == 'number' and type(size[2]) == 'number' then
                -- (never smaller than its least, nor wider or taller than the screen in its own scale)
                local screen = UIParent:GetEffectiveScale() / self:GetEffectiveScale()
                width = tp.bounded(sizes[1], max(sizes[1], UIParent:GetWidth() * screen), size[1])
                height = tp.bounded(sizes[2], max(sizes[2], UIParent:GetHeight() * screen), size[2])
            end
            set_size(self, width, height)
        end
    end
    if sizes then
        frame.grip = resize_grip(frame, {min_width = sizes[1], min_height = sizes[2], width = sizes[1], height = sizes[2],
            saved = function(self)
                local all = type(tp.account_data.window_sizes) == 'table' and tp.account_data.window_sizes or {}
                tp.account_data.window_sizes = all
                all[key] = {tp.round(self:GetWidth()), tp.round(self:GetHeight())}
            end})
    end
    return frame
end

-- Two lines (Frame:CreateLine; Code: Forever's loaded FlightMap and EditMode files use CreateLine,
-- SetStartPoint, SetEndPoint and SetThickness, and its SimpleLineAPIDocumentation.lua) drawn in a box of
-- its own, w by h, put where its caller puts the box: the marks every control draws instead of the game's
-- art. points: {x1, y1, x2, y2} for each line, from the box's bottom left. The box takes no mouse.
local mark_methods = {}
function mark_methods:SetColor(r, g, b, a)
    for _, line in ipairs(self.lines) do
        line:SetColorTexture(r, g, b, a or 1)
    end
end
function mark_methods:draw(points)
    for i, line in ipairs(self.lines) do
        local p = points[i]
        line:SetStartPoint('BOTTOMLEFT', self.box, p[1], p[2])
        line:SetEndPoint('BOTTOMLEFT', self.box, p[3], p[4])
    end
end
local mark_mt = {__index = function(self, key)
    -- everything else is the box's (SetPoint, Show, Hide, ...)
    local own = mark_methods[key]
    if own then return own end
    local box = rawget(self, 'box')
    local value = box[key]
    if type(value) == 'function' then
        return function(_, ...) return value(box, ...) end
    end
    return value
end}
local function two_lines(parent, w, h, layer, thickness)
    local box = CreateFrame('Frame', nil, parent)
    box:SetSize(w, h)
    local lines = {}
    for i = 1, 2 do
        local line = box:CreateLine(nil, layer or 'ARTWORK')
        line:SetThickness(thickness or 1.5)
        lines[i] = line
    end
    return setmetatable({box = box, lines = lines, w = w, h = h}, mark_mt)
end
M.two_lines = two_lines

-- A window hung by its top left corner where it stands on the screen, so sizing grows it to the right and down only
-- (sizing from the corner while it hung from another point could make it jump on a single click). One that hangs by
-- its top left already (Post all from the main window's corner, gui.movable) is left as it is.
local function hang_by_top_left(frame)
    if frame:GetPoint(1) == 'TOPLEFT' and frame:GetNumPoints() == 1 then
        return
    end
    local left, top = frame:GetLeft(), frame:GetTop()
    if left and top then
        frame:ClearAllPoints()
        frame:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', left, top)
    end
end

-- The corner's grip that sizes a window: the main one (frame.lua) and Post all (gui.movable with its sizes). GRIP
-- square, GRIP_INSET in from the bottom right corner; what stands at a foot's right ends GRIP_ROOM in from the edge.
-- The window is sized here, not by the game's StartSizing: with StartSizing a single click on the corner could make the
-- whole window jump diagonally, again with each click. The size follows the mouse only while it is dragged, measured
-- from where the drag started, so a click that does not move changes nothing. The top left corner stays put and the
-- window stays on screen. Runs only during a drag.
-- opts: min_width, min_height; width, height (the default size, a double-click's); saved(frame) when a drag or a
-- double-click ends; anchor(frame), what hangs it by its top left (hang_by_top_left unless given).
M.GRIP, M.GRIP_INSET = 16, 2
M.GRIP_ROOM = GRIP_INSET + GRIP + GAP
function M.resize_grip(frame, opts)
    local grip = CreateFrame('Button', nil, frame)
    grip:SetPoint('BOTTOMRIGHT', -GRIP_INSET, GRIP_INSET)
    set_size(grip, GRIP, GRIP)
    -- the corner's mark: two short lines across it, gray, white under the mouse (the game's size grabber art until
    -- 2026-11-26)
    local mark = two_lines(grip, GRIP, GRIP)
    mark:SetPoint('CENTER', 0, 0)
    mark:draw{{4, 2, 14, 12}, {9, 2, 14, 7}}
    mark:SetColor(tp.color.label.disabled())
    grip.mark = mark
    grip:HookScript('OnEnter', function() mark:SetColor(tp.color.text.enabled()) end)
    grip:HookScript('OnLeave', function() mark:SetColor(tp.color.label.disabled()) end)
    local anchor = opts.anchor or hang_by_top_left
    local function cursor()
        local x, y = GetCursorPosition()
        local scale = frame:GetEffectiveScale()
        return x / scale, y / scale
    end
    local function stop_sizing()
        if grip:GetScript('OnUpdate') then
            grip:SetScript('OnUpdate', nil)
            if opts.saved then opts.saved(frame) end
        end
    end
    grip:SetScript('OnMouseDown', function(_, button)
        if button ~= 'LeftButton' then return end
        anchor(frame)
        local x0, y0 = cursor()
        local width0, height0 = frame:GetWidth(), frame:GetHeight()
        -- room up to the right and bottom edges of the screen, in the window's own scale
        local screen = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
        local max_width = max(opts.min_width, UIParent:GetWidth() * screen - (frame:GetLeft() or 0))
        local max_height = max(opts.min_height, frame:GetTop() or UIParent:GetHeight() * screen)
        local last_width, last_height = width0, height0
        grip:SetScript('OnUpdate', function()
            if not IsMouseButtonDown('LeftButton') then
                stop_sizing()
                return
            end
            local x, y = cursor()
            local width = floor(tp.bounded(opts.min_width, max_width, width0 + x - x0) + .5)
            local height = floor(tp.bounded(opts.min_height, max_height, height0 + y0 - y) + .5)
            if width ~= last_width or height ~= last_height then
                last_width, last_height = width, height
                set_size(frame, width, height)
            end
        end)
    end)
    grip:SetScript('OnMouseUp', stop_sizing)
    grip:SetScript('OnDoubleClick', function()
        stop_sizing()
        anchor(frame)
        set_size(frame, opts.width, opts.height)
        if opts.saved then opts.saved(frame) end
    end)
    grip.tip_anchor = 'ANCHOR_TOP'
    hint(grip, 'Drag to resize', 'Double-click for the default size')
    return grip
end

-- A chevron, CHEVRON_WIDTH by 4 unless given: point('down'), point('up') or point('right') (given 4 by 8). The
-- dropdowns' (dropdown_button), a table's sorted column (auction_listing), a figure that does something (figures).
M.CHEVRON_WIDTH = 8
function M.chevron(parent, w, h)
    local mark = two_lines(parent, w or CHEVRON_WIDTH, h or 4)
    function mark:point(way)
        if way == self.way then return end
        self.way = way
        local w, h = self.w, self.h
        if way == 'up' then
            self:draw{{0, 0, w / 2, h}, {w / 2, h, w, 0}}
        elseif way == 'right' then
            self:draw{{0, h, w, h / 2}, {w, h / 2, 0, 0}}
        else
            self:draw{{0, h, w / 2, 0}, {w / 2, 0, w, h}}
        end
    end
    mark:point('down')
    mark:SetColor(tp.color.label.enabled())
    return mark
end

-- A section's head (DaylightUI's list heads: small, in the accent, over a rule; its words as given, sentence case, as
-- every word of Trade Prince's, where DaylightUI writes them in capitals): a rule of white at 6% along
-- the frame's top and the words under it; in a panel, whose edge is rule enough, the words alone (bare). Returns the
-- words and the rule. The Deals tab's side panel (Trust, For sale now, Prices), the short lists (short_list), the
-- Results tab's panels.
function M.section_head(frame, text, bare)
    local rule
    if not bare then
        rule = frame:CreateTexture(nil, 'ARTWORK')
        rule:SetTexture(WHITE)
        rule:SetPoint('TOPLEFT', 0, 0)
        rule:SetPoint('TOPRIGHT', 0, 0)
        hairline(rule, 'height')
        vertex_color(rule, tp.color.rule)
    end
    local title = label(frame, font_size.small)
    title:SetPoint('TOPLEFT', 0, bare and 0 or -5)
    text_color(title, tp.color.accent.text)
    title:SetText(text or '')
    return title, rule
end

-- A table's header (listing, auction_listing): its words in the label gray, and one hairline under it
-- across the table (each column's piece of it, end to end). The game's column tab art is gone.
function M.header_rule(frame)
    local rule = frame:CreateTexture(nil, 'BORDER')
    rule:SetTexture(WHITE)
    rule:SetPoint('BOTTOMLEFT', 0, 0)
    rule:SetPoint('BOTTOMRIGHT', 0, 0)
    hairline(rule, 'height')
    vertex_color(rule, tp.color.rule)
    frame.tp_rule = rule
    return rule
end

-- a button has a look, kept in button.aux_look and drawn by
-- apply_look; Enable and Disable redraw it.
-- Trade Prince (2026-11-23, the design's rule 3: "One red button per area: the next step", the accent's
-- since 2026-11-26, when the buttons went flat). Every button is a flat box: the raised tone, a control's
-- edge, its words white; under the mouse a lift of white over it, while pressed a shade under its words;
-- when it cannot be used its words fade to the dim gray (button.off). The main action of an area
-- (primary; confirm, the buy bar's second click) is the one filled with the accent, its words the
-- ground's dark. (What is drawn as an input, a check square, a text box, a dropdown, has an input's
-- states instead: check_box, editbox, dropdown_button.) The looks:
--   default   a quiet button
--   primary   the main action of an area: the accent's fill
--   selected  a toggle that is on (the settings gear while its popup is open): the chosen fill
--   choice    one segment of a row of choices (radio_row); choice_on the chosen one, filled, with the
--             accent's bar along its foot (set_kind)
--   confirm   the buy bar's Confirm: as primary, money is about to be spent and its words say so
-- A button its caller made plain (a clear fill: an icon, a cross) keeps its own fill and edge.
-- (2026-11-30, DaylightUI's buttons: a dark warm fill in a black outline, a warm light along its top, its edge in the
-- accent under the mouse; the main action of an area a brighter band with its words green, never the accent's fill.)
-- (2026-12-01, the owner's choice of the mockup's option D, "more colors on the buttons you can press": a button by
-- what it does, set_tone: go, the main action of an area, the primary look, a dark green with green words; read, Full
-- scan, teal; undo, a cancel, red; up, Find upgrades, violet. Each with its edge in its own hue and the crown's gold
-- light along its top; the picked segment of a row of choices in the crown's gold, its words dark.)
local C = tp.color
local function tone(t)
    return {fill = C.tone[t].fill, border = C.tone[t].edge, text = C.tone[t].text, light = C.crown.light, filled = true}
end
local LOOKS = {
    default = {fill = C.button.fill, border = C.button.border, text = C.text.enabled},
    primary = tone('go'),
    read = tone('read'),
    undo = tone('undo'),
    up = tone('up'),
    selected = {fill = C.button.chosen, border = C.button.border, text = C.text.enabled},
    choice = {fill = C.button.fill, border = C.button.border, text = C.label.enabled},
    -- (a picked chip: the accent flooded in, as DaylightUI's filter chips, 2026-11-30; the crown's gold since 2026-12-01)
    choice_on = {fill = C.crown.fill, border = C.button.border, text = C.crown.on, light = C.crown.light},
    confirm = tone('go'),
    -- what a filled look turns into while it cannot be used: the quiet box (its words still say what it
    -- does on mouse over: SetMotionScriptsWhileDisabled where a caller wants it)
    disabled = {fill = C.button.fill, border = C.button.border, text = C.button.off},
}
M.LOOKS = LOOKS

local drawing -- draw_look is coloring a button (a clear fill then is not a caller's plain button)
local function draw_look(btn, look, force_enabled)
    local style = LOOKS[look] or LOOKS.default
    local enabled = force_enabled or btn:IsEnabled()
    local label = btn.label or btn:GetFontString()
    if btn.tp_kind == 'check' then
        -- a check button: no box, its square says whether it is on, its words white
        local on = look == 'selected' or look == 'choice_on'
        drawing = true
        btn:SetBackdropColor(0, 0, 0, 0)
        btn:SetBackdropBorderColor(0, 0, 0, 0)
        drawing = false
        btn.tp_on = on
        btn.tp_box:set(on, enabled)
        if label then
            label:SetTextColor((enabled and C.text.enabled or C.button.off)())
        end
        return
    end
    if btn.tp_kind == 'radio' then
        btn.tp_on = look == 'choice_on' or look == 'selected'
    end
    -- (a filled look fades to the quiet box; any other keeps its fill, its words gray)
    local shown = (enabled or not style.filled) and style or LOOKS.disabled
    if not btn.tp_plain then
        drawing = true
        btn:SetBackdropColor(shown.fill())
        btn:SetBackdropBorderColor(shown.border())
        drawing = false
        -- (the light along its top: the crown's gold on a colored look, else the warm one)
        if btn.tp_light then
            vertex_color(btn.tp_light, shown.light or C.button.light)
        end
    end
    if label then
        label:SetTextColor((enabled and style.text or C.button.off)())
    end
end

-- force_enabled draws the enabled look on a disabled button
function M.apply_look(btn, look, force_enabled)
    look = look or btn.tp_look or 'default'
    btn.tp_look = look
    draw_look(btn, look, force_enabled)
end

-- A button is never narrower than its words and BUTTON_PAD either side (SEGMENT_PAD for a segment), and what stands
-- before its words (tp_words_extra: a mark), whatever width its caller gives it: the width given is its least, the
-- words' room taken when they need more. Asked of the game's own measure as its words are set, as it is given a width
-- and as it is shown (the game's words run wider than the renderer's, and widths were chosen by it: Seen 2026-12-01,
-- Find upgrades' words on its right edge). A plain button (an icon, a cross) and a check button (its square, then its
-- words) are as their callers make them. The width it takes: least_width(button).
function M.least_width(btn)
    local label = btn.label or btn:GetFontString()
    local text = btn:GetText()
    if btn.tp_plain or btn.tp_kind == 'check' or not label or not text or text == '' then
        return 0
    end
    return math.ceil(text_width(label)) + 2 * (btn.tp_kind == 'radio' and SEGMENT_PAD or BUTTON_PAD) + (btn.tp_words_extra or 0)
end
local function fit_words(btn)
    local width = max(btn.tp_given_width or 0, least_width(btn))
    if width ~= btn.tp_fit_width then
        btn.tp_fit_width = width
        btn.tp_set_width(btn, width)
    end
end

function M.button(parent, text_height)
    text_height = text_height or font_size.medium
    local button = CreateFrame('Button', nil, parent, 'BackdropTemplate')
    -- (its width: the caller's, or its words' room where they need more: least_width)
    button.tp_set_width = button.SetWidth
    function button:SetWidth(width)
        self.tp_given_width = width
        fit_words(self)
    end
    function button:SetSize(width, height)
        self:SetWidth(width)
        self:SetHeight(height)
    end
    local set_text = button.SetText
    function button:SetText(text)
        set_text(self, text)
        fit_words(self)
    end
    button:HookScript('OnShow', fit_words)
    set_size(button, 80, CONTROL_HEIGHT)
    set_content_style(button)
    button.highlight = add_highlight(button)
    -- pressed: a shade over the fill, under the words, while the mouse is down on it
    local pressed = create_shape(button, 'BACKGROUND', -5, 'fill')
    pressed:SetColor(C.button.pressed())
    pressed:SetShown(false)
    button.tp_pressed = pressed
    -- a caller that clears the fill wants a plain button (an icon, a cross): its look leaves it so
    local shape_color = button.SetBackdropColor
    function button:SetBackdropColor(r, g, b, a)
        shape_color(self, r, g, b, a)
        if not drawing and a == 0 then
            self.tp_plain = true
            if self.tp_light then
                self.tp_light:Hide()
                self.tp_edge:SetShown(false)
            end
        end
    end
    button:HookScript('OnMouseDown', function(self)
        if self:IsEnabled() and not self.tp_plain and self.tp_kind ~= 'check' then pressed:SetShown(true) end
    end)
    button:HookScript('OnMouseUp', function() pressed:SetShown(false) end)
    button:HookScript('OnHide', function() pressed:SetShown(false) end)
    -- a warm light along its top, inside the outline; and under the mouse its edge in the accent, drawn by the game (the
    -- HIGHLIGHT layer, as the lift: nothing of ours runs on hover)
    local light = button:CreateTexture(nil, 'BACKGROUND', nil, -4)
    light:SetTexture(WHITE)
    light:SetPoint('TOPLEFT', 1, -1)
    light:SetPoint('TOPRIGHT', -1, -1)
    hairline(light, 'height')
    vertex_color(light, C.button.light)
    button.tp_light = light
    button.tp_edge = create_shape(button, 'HIGHLIGHT', 1, 'line')
    button.tp_edge:SetColor(C.button.edge())

    local label = button:CreateFontString()
    set_words_font(label, text_height)
    label:SetAllPoints(button)
    label:SetJustifyH('CENTER')
    label:SetJustifyV('MIDDLE')
    button:SetFontString(label)

    -- redrawn only when the state changes: some callers run ten times a second
    button.default_Enable = button.Enable
    function button:Enable()
        if self.tp_enabled == true then return end
        self.tp_enabled = true
        self:default_Enable()
        apply_look(self)
    end
    button.default_Disable = button.Disable
    function button:Disable()
        if self.tp_enabled == false then return end
        self.tp_enabled = false
        self:default_Disable()
        pressed:SetShown(false)
        apply_look(self)
    end
    button.tp_enabled = true

    button.label = label
    apply_look(button, 'default')
    return button
end

-- A mark that is clicked, in a title bar (the close cross, the settings gear): CONTROL_HEIGHT square, no
-- box, no lift; the mark in the label gray, white under the mouse and while lit (set_lit: the gear while
-- its popup is open). paint(r, g, b, a) colors the mark (a texture's SetVertexColor, two_lines' SetColor).
-- One for both since 2026-11-26, when the gear came up into the title bar beside the cross.
function M.mark_button(parent, paint)
    local btn = button(parent)
    set_size(btn, CONTROL_HEIGHT, CONTROL_HEIGHT)
    btn:SetBackdropColor(0, 0, 0, 0)
    btn:SetBackdropBorderColor(0, 0, 0, 0)
    btn.highlight:SetShown(false)
    local function repaint(self)
        paint((self.hovered and C.accent.text or self.lit and C.text.enabled or C.label.enabled)())
    end
    function btn:set_lit(on)
        self.lit = on and true or false
        repaint(self)
    end
    btn:HookScript('OnEnter', function(self) self.hovered = true; repaint(self) end)
    btn:HookScript('OnLeave', function(self) self.hovered = false; repaint(self) end)
    repaint(btn)
    return btn
end

-- A window's close button: a cross of two lines (mark_button; the game's red one, RedButton-Exit, is gone)
function M.close_button(parent)
    local cross
    local btn = mark_button(parent, function(...) if cross then cross:SetColor(...) end end)
    cross = two_lines(btn, 10, 10)
    cross:SetPoint('CENTER', 0, 0)
    cross:draw{{0, 0, 10, 10}, {0, 10, 10, 0}}
    btn.cross = cross
    btn:set_lit(false)
    return btn
end

function M.set_default(btn)
    apply_look(btn, 'default')
end

-- one option of a row of choice buttons (2h / 8h / 24h, Fast / Full): the chosen one is lit
function M.style_choice(btn, selected)
    apply_look(btn, selected and 'choice_on' or 'choice')
end

-- a selected tab, or a toggle that is on (Sound, Live); off is the default look
function M.set_selected(btn, selected)
    apply_look(btn, selected and 'selected' or 'default')
end

-- the main action of a view (Search, Post, Buy): the one accent button of its area
function M.set_primary(button)
    apply_look(button, 'primary')
end

-- a button by what it does (2026-12-01): 'read' (Full scan), 'undo' (a cancel), 'up' (Find upgrades); faded to the
-- quiet box while it cannot be used, as the primary look is
function M.set_tone(button, tone)
    apply_look(button, LOOKS[tone] and tone or 'default')
end

-- A check square, CHECK_SIZE square (set_kind's check buttons, gui.checkbox, gui.switch, a menu's check
-- rows): a 1px hairline round the raised tone; when on, filled with the accent and a check mark of two
-- lines in the ground's dark over it. box:set(on, enabled): faded while it cannot be used. box:hover(on):
-- under the mouse its edge lifts (input.hover), as a text box's and a dropdown's do: the one mouse over of
-- everything drawn as an input (2026-11-26; set_kind's check buttons had none, gui.checkbox and gui.switch
-- a lift of white over the box and, for the switch, over the empty room beside it).
M.CHECK_SIZE = 14
local CHECK_MARK = {{3, 7.5, 6, 4.5}, {6, 4.5, 11, 10}}
local box_methods = {}
function box_methods:paint()
    local frame, on = self.frame, self.on
    frame:SetBackdropColor((on and C.accent.background or C.input.background)())
    frame:SetBackdropBorderColor((on and C.accent.background or self.hovered and self.enabled and C.input.hover or C.input.border)())
    if on then self.mark:Show() else self.mark:Hide() end
    frame:SetAlpha(self.enabled and 1 or .4)
end
function box_methods:set(on, enabled)
    on, enabled = on and true or false, enabled ~= false
    if on == self.on and enabled == self.enabled then return end
    self.on, self.enabled = on, enabled
    self:paint()
end
function box_methods:hover(on)
    on = on and true or false
    if on == self.hovered then return end
    self.hovered = on
    self:paint()
end
-- the square follows the mouse over the control that holds it (the button its words are in, the switch)
function box_methods:follow(control)
    control:HookScript('OnEnter', function() self:hover(true) end)
    control:HookScript('OnLeave', function() self:hover(false) end)
end
local box_mt = {__index = box_methods}
-- the tick of a check square, alone (CHECK_SIZE square): the square's own, in the words' color on the accent (color
-- left out), and what to buy that the bags hold (the Professions tab), done, in green (DaylightUI's done). (2026-11-30:
-- it was the dark words' color everywhere, which on a dark row, with no fill under it, hardly showed.)
function M.check_mark(parent, color)
    local mark = two_lines(parent, CHECK_SIZE, CHECK_SIZE, 'OVERLAY', 2)
    mark:draw(CHECK_MARK)
    mark:SetColor((color or C.accent.on)())
    return mark
end
function M.check_box(parent)
    local frame = CreateFrame('Frame', nil, parent, 'BackdropTemplate')
    set_size(frame, CHECK_SIZE, CHECK_SIZE)
    set_frame_style(frame, C.input.background, C.input.border)
    local mark = check_mark(frame)
    mark:SetPoint('CENTER', 0, 0)
    local box = setmetatable({frame = frame, mark = mark, on = false, enabled = true, hovered = false}, box_mt)
    box:paint()
    return box
end

-- Trade Prince (the design's rule 3: "Everything else is a dropdown, a check button or a radio button. A
-- choice among several is never a button clicked through in turn"): a button drawn as one of a row of
-- choices ('radio': a segment of radio_row's control) or as a check button ('check': something that is on
-- or off: the check square, its words right of it). The button and its code stay as they are: the
-- callers' style_choice and set_selected light the segment or tick the square where they lit the button.
-- fit sizes it to its words.
function M.set_kind(btn, kind)
    btn.tp_kind = kind
    local label = btn:GetFontString()
    if kind == 'check' then
        local box = check_box(btn)
        box.frame:SetPoint('LEFT', 0, 0)
        btn.tp_box, btn.tp_mark = box, box.frame
        if btn.tp_light then
            btn.tp_light:Hide()
            btn.tp_edge:SetShown(false)
        end
        -- under the mouse its square's edge lifts, not a box of white over its words
        if btn.highlight then
            btn.highlight:SetShown(false)
        end
        box:follow(btn)
        label:ClearAllPoints()
        label:SetPoint('LEFT', box.frame, 'RIGHT', LABEL_GAP, 0)
        label:SetJustifyH('LEFT')
        function btn:fit()
            self:SetWidth(CHECK_SIZE + LABEL_GAP + text_width(label) + 4)
            return self
        end
    else
        function btn:fit()
            self:SetWidth(text_width(label) + 2 * SEGMENT_PAD)
            return self
        end
        -- (the chosen segment is flooded with the accent: LOOKS.choice_on; a 2px accent bar along its foot until 2026-11-30)
    end
    apply_look(btn)
    return btn
end

-- What a control does, on mouse over: a title and lines of white text (a line may be a table
-- {text, r, g, b} for another color, or note(text) for a gray one). The title and a line may be
-- functions, asked each time; a line that comes to nothing is left out. Hooked, so a control keeps
-- what it already did on mouse over. region.tip_anchor: where the tooltip goes (default under the
-- control).
-- note: a gray line, for what a thing needs after the line that says what it does. One gray for
-- all of them (they were .6, .62 and .7 in the tabs that wrote their tooltips out).
function M.note(text)
    if not text then return nil end
    local r, g, b = tp.color.tip.note()
    return {text, r, g, b}
end
-- The tooltip itself, shown now over owner (anchor: where, else the owner's tip_anchor, else under it). Also for
-- the game's own button the launcher sits on (main.lua). (2026-11-30) A title that comes to nothing shows no
-- tooltip: a faded tab says why, an open one nothing (tabs, set_usable).
-- A hint in the window's own look (0.10, item 16: "tips ... in the game's heavy tooltip"): while one of ours shows, the
-- game's tooltip wears the window's glass, its own frame faded out (its NineSlice's alpha: a method called, never a
-- function assigned) and a panel of ours behind it, the window's ground and a card's edge in the window's shell
-- (gui.shell: DaylightUI's when it is loaded). Back as it was the moment the tooltip is given to anything else (SetOwner,
-- hooked with hooksecurefunc) or hides: an item's tooltip, which other addons add lines to, stays the game's.
-- (the tooltip's frame: Code, SharedTooltipTemplate's NineSlice in Forever's Blizzard_SharedXML; a frame, or nothing)
local tip_glass
local function tip_frame()
    local nine = GameTooltip.NineSlice
    return type(nine) == 'table' and nine or nil
end
local function undress_tip()
    if tip_glass and tip_glass:IsShown() then
        tip_glass:Hide()
        tip_frame():SetAlpha(1)
    end
end
function M.dress_tip()
    if not tip_frame() then
        return
    end
    if not tip_glass then
        tip_glass = CreateFrame('Frame', nil, UIParent, 'BackdropTemplate')
        tip_glass:SetFrameStrata('TOOLTIP')
        set_frame_style(tip_glass, tp.color.window.background, tp.color.panel.border)
        local r, g, b = tp.color.window.background()
        tip_glass:SetBackdropColor(r, g, b, .96)
        shell(tip_glass)
        tip_glass:Hide()
        hooksecurefunc(GameTooltip, 'SetOwner', undress_tip)
        GameTooltip:HookScript('OnHide', undress_tip)
    end
    tip_glass:ClearAllPoints()
    tip_glass:SetAllPoints(GameTooltip)
    tip_glass:SetFrameLevel(max(0, (GameTooltip:GetFrameLevel() or 1) - 1))
    tip_frame():SetAlpha(0)
    tip_glass:Show()
end
-- Hints are 40 words at most (0.10, item 16: "tips of up to 70 words"): the title and one or two short lines, a note
-- after them. tests/tradeprince_shared_test.lua counts every hint's words.
M.HINT_WORDS = 40
function M.show_hint(owner, title, lines, anchor)
    if type(title) == 'function' then
        title = title()
    end
    if title == nil then
        return
    end
    GameTooltip:SetOwner(owner, anchor or owner.tip_anchor or 'ANCHOR_BOTTOM')
    GameTooltip:AddLine(title)
    for _, line in ipairs(lines) do
        if type(line) == 'function' then line = line() end
        if type(line) == 'table' then
            GameTooltip:AddLine(line[1], line[2], line[3], line[4], true)
        elseif line and line ~= '' then
            local r, g, b = tp.color.tip.text()
            GameTooltip:AddLine(line, r, g, b, true)
        end
    end
    GameTooltip:Show()
    dress_tip()
end
-- every hint made, by its region (weak: a region dropped goes): its title and lines, which the tests count the words of
M.hints = setmetatable({}, {__mode = 'k'})
function M.hint(region, title, ...)
    local lines = {...}
    hints[region] = {title = title, lines = lines}
    region:HookScript('OnEnter', function(self)
        show_hint(self, title, lines)
    end)
    region:HookScript('OnLeave', function() GameTooltip:Hide() end)
    return region
end
-- hint for words (a FontString), which cannot take the mouse: a frame laid over them takes it, and is
-- a stop of the gamepad's walk, which shows a stop's mouse over (gamepad.lua, is_stop). Returns that
-- frame, to show and hide with the words, or to stretch over the words beside them.
function M.hint_text(text, title, ...)
    local hover = CreateFrame('Frame', nil, text:GetParent())
    hover:SetPoint('TOPLEFT', text, 'TOPLEFT')
    hover:SetPoint('BOTTOMRIGHT', text, 'BOTTOMRIGHT')
    hover:EnableMouse(true)
    hover:SetScript('OnMouseUp', function() end)
    return hint(hover, title, ...)
end

-- Trade Prince (2026-11-26; the direction: "the six tabs beside it as words with a gold underline on the
-- open one and a muted count"): the tabs are words in the title bar, right of the window's name, each as
-- tall as the bar: the open one in the accent with a 2px accent underline on the bar's hairline, the others tan,
-- white under the mouse. (They were the game's own tab buttons hanging under the window.) A tab that cannot be chosen
-- now (set_usable: away from the auction house, frame.lua) is faded as a faded button's words are, without its
-- count, takes no click, and says why on mouse over.
-- (2026-12-01, the owner's choice of the mockup's option D: a tab may have a mark before its words, in its own hue,
-- tab-<mark>.tga in tp.color.tab[mark], faded with the words while it cannot be chosen; the open tab's words and
-- underline in the crown's gold, a glow of it rising from the bar's foot behind them. The accent leaves the tabs.)
M.TAB_MARK_SIZE = 14
M.TAB_MARK_GAP = 4
do
    local mt = {__index={}}
    local function paint(tab)
        local open = tab.group._selected == tab.id
        -- (DaylightUI's tabs: the open one in the accent, the others tan, white under the mouse; 2026-11-30; the open
        -- one in the crown's gold since 2026-12-01)
        tab.text:SetTextColor((tab.why and tp.color.button.off or open and tp.color.crown.text or tab.hovered and tp.color.text.enabled or tp.color.label.enabled)())
        if open then tab.underline:Show() else tab.underline:Hide() end
        if open then tab.glow:Show() else tab.glow:Hide() end
        if tab.mark then
            tab.mark:SetAlpha(tab.why and .45 or 1)
        end
    end
    local function marked(tab)
        return tab.mark ~= nil and not tab.group._marks_hidden
    end
    local function fit(tab)
        tab:SetWidth(text_width(tab.text) + 2 * TAB_PAD + (marked(tab) and TAB_MARK_SIZE + TAB_MARK_GAP or 0))
    end
    -- the words after the mark, or at the tab's left without it
    local function place_words(tab)
        tab.text:ClearAllPoints()
        if marked(tab) then
            tab.text:SetPoint('LEFT', tab.mark, 'RIGHT', TAB_MARK_GAP, 0)
        else
            tab.text:SetPoint('LEFT', TAB_PAD, 0)
        end
    end
    function mt.__index:create_tab(text, mark)
        local id = #self._tabs + 1
        local before = self._tabs[#self._tabs]
        local tab = CreateFrame('Button', unique_name(), self._frame)
        tab.text = tab:CreateFontString()
        set_words_font(tab.text, font_size.medium)
        tab:SetFontString(tab.text)
        if mark and tp.color.tab[mark] then
            tab.mark = tab:CreateTexture(nil, 'ARTWORK')
            tab.mark:SetTexture([[Interface\AddOns\TradePrince\textures\tab-]] .. mark .. '.tga')
            tab.mark:SetSize(TAB_MARK_SIZE, TAB_MARK_SIZE)
            tab.mark:SetPoint('LEFT', TAB_PAD, 0)
            vertex_color(tab.mark, tp.color.tab[mark])
            tab.text:SetJustifyH('LEFT')
        else
            tab.text:SetPoint('CENTER', 0, 0)
            tab.text:SetJustifyH('CENTER')
        end
        tab:SetHeight(TITLE_BAR)
        -- the underline: as wide as the words and UNDERLINE_OVER either side, on the bar's foot
        local underline = tab:CreateTexture(nil, 'OVERLAY')
        underline:SetTexture(WHITE)
        underline:SetPoint('BOTTOMLEFT', TAB_PAD - UNDERLINE_OVER, 0)
        underline:SetPoint('BOTTOMRIGHT', -(TAB_PAD - UNDERLINE_OVER), 0)
        hairline(underline, 'height', 2)
        vertex_color(underline, tp.color.crown.line)
        tab.underline = underline
        local glow = tab:CreateTexture(nil, 'BACKGROUND', nil, 3)
        glow:SetTexture(FADE_UP)
        glow:SetAllPoints()
        vertex_color(glow, tp.color.crown.glow)
        tab.glow = glow
        tab.id = id
        tab.group = self
        if tab.mark then
            place_words(tab)
            if self._marks_hidden then tab.mark:Hide() end
        end

        tab:SetText(text)
        tab.words = text

        tab:SetScript('OnClick', function(self)
            -- (a faded tab opens nothing, even if a click reached it)
            if self.id ~= self.group._selected and not self.why then
                PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
                self.group:select(self.id)
            end
        end)
        tab:HookScript('OnEnter', function(self) self.hovered = true; paint(self) end)
        tab:HookScript('OnLeave', function(self) self.hovered = false; paint(self) end)
        -- (its mouse over only while it is faded: its name, and why)
        tab:SetMotionScriptsWhileDisabled(true)
        hint(tab, function() return tab.why and tab.words or nil end, function() return tab.why end)

        if before then
            tab:SetPoint('LEFT', before, 'RIGHT', 0, 0)
        elseif self._after then
            tab:SetPoint('LEFT', self._after, 'RIGHT', GROUP_GAP - TAB_PAD, 0)
        else
            tab:SetPoint('LEFT', self._frame, 'TOPLEFT', EDGE, -TITLE_BAR / 2)
        end
        fit(tab)
        paint(tab)

        tinsert(self._tabs, tab)
    end
    -- Trade Prince (the design: "Counts are colored text on the tab"): a count after a tab's name, muted
    -- (the note gray) unless a color is given ("Deals 94" green, "Auctions 2" red); nil or 0 for none.
    -- The tab is as wide as its words.
    function mt.__index:set_count(id, count, color)
        local tab = self._tabs[id]
        if not tab then
            return
        end
        local text = tab.words .. ((count or 0) > 0 and ' ' .. (color or tp.color.text.disabled)(tostring(count)) or '')
        if text ~= tab.shown_words then
            tab.shown_words = text
            -- (a faded tab shows its name alone: its count is of a visit that ended; set_usable)
            if not tab.why then
                tab:SetText(text)
                fit(tab)
            end
        end
    end
    -- whether tab id can be chosen now; why: what its mouse over says while it cannot. Touched only when it changes.
    function mt.__index:set_usable(id, usable, why)
        local tab = self._tabs[id]
        why = not usable and (why or '') or nil
        if not tab or tab.why == why then
            return
        end
        tab.why = why
        if why then tab:Disable() else tab:Enable() end
        -- (its count, of a visit that ended, only while it can be chosen)
        tab:SetText(not why and tab.shown_words or tab.words)
        fit(tab)
        paint(tab)
    end
    -- (2026-12-01) whether the tabs' marks show: they give way, the words staying, when the title bar is too full for
    -- them (frame.lua, fit_title_bar: the smallest window with long counts, a large purse and an old Full scan)
    function mt.__index:set_marks(shown)
        local hidden = not shown
        if (self._marks_hidden or false) == hidden then
            return
        end
        self._marks_hidden = hidden
        for _, tab in ipairs(self._tabs) do
            if tab.mark then
                if hidden then tab.mark:Hide() else tab.mark:Show() end
                place_words(tab)
                fit(tab)
            end
        end
    end
    function mt.__index:marks_shown()
        return not self._marks_hidden
    end
    -- the room the marks take, all the tabs together
    function mt.__index:marks_width()
        local width = 0
        for _, tab in ipairs(self._tabs) do
            if tab.mark then width = width + TAB_MARK_SIZE + TAB_MARK_GAP end
        end
        return width
    end
    function mt.__index:select(id)
        self._selected = id
        self:update()
        do (self._on_select or pass)(id) end
    end
    function mt.__index:update()
        for _, tab in pairs(self._tabs) do
            paint(tab)
        end
    end
    -- the tabs of a window: in its title bar, the first after the region after (the window's name)
    function M.tabs(parent, after)
        local self = {
            _frame = parent,
            _after = type(after) == 'table' and after or nil,
            _tabs = {},
        }
        return setmetatable(self, mt)
    end
end

-- A window's title bar (frame.lua, gui/mailbox.lua): Trade Prince's mark and its name at the left, white, at the
-- title size; a hairline across under it; the close cross at the right, which hides the window. Returns
-- the name's font string and the close button.
-- (2026-12-01, the owner's choice of the mockup's option D: over the bar a band of dark teal fading out to the right,
-- a hairline of the crown's gold along its top and a fainter one under it. With crest (the main window), the crest in
-- place of the mark and the name: brand.CREST, rising over the window's top; the name font string is then empty, where
-- the tabs start after the crest.)
-- The main window's gold frame (2026-12-01, the owner: "can we try to make a similar gold border around the entire addon
-- similar to that of the crest / logo?"): as metal, a dark edge (1 pixel), the crown's gold (GOLD_FRAME pixels) and a
-- dark line inside it (1), each line against the one outside it, so all three stay whole pixels at any scale: each runs
-- the whole length inside the one outside it, and the outer ones draw over the inner ones where they cross, so the
-- corners nest. Outside the window, on its shell: its outer edge GOLD_OUTSET out, where the shell's outline is (ours,
-- SHELL_BAND and its outline; DaylightUI's about as wide, Seen in the owner's screenshot 2026-12-01), the shell's dark
-- between it and the window. (Inside the window's edge the same day until the owner saw it in game: "too tight ... I
-- would rather have it replace the outer border of the addon instead of the inner border, it's hugging the content".)
-- On a frame of its own over the window and its shell, under the crest, which takes no mouse. Returns that frame; its
-- rings in frame.rings (edge, gold, inside), four strips each. The gold one pixel since 2026-12-02 (two until then; the
-- owner, with a screenshot of it in game: "the gold border is a bit too much can we tone it down a bit?"): a fine gilt
-- line between the dark ones, its color the crest's still.
M.GOLD_FRAME = 1
M.GOLD_OUTSET = SHELL_BAND + 1
function M.gold_frame(window)
    local holder = CreateFrame('Frame', nil, window)
    holder:SetAllPoints(window)
    holder:SetFrameLevel(window:GetFrameLevel() + 15)
    holder:EnableMouse(false)
    holder.rings = {}
    local outer -- the last ring's four strips: top, bottom, left, right
    for i, spec in ipairs{{tp.color.crown.frame_edge, 1}, {tp.color.crown.frame, GOLD_FRAME}, {tp.color.crown.frame_inside, 1}} do
        local strips = {}
        for _, side in ipairs{'top', 'bottom', 'left', 'right'} do
            local t = holder:CreateTexture(nil, 'OVERLAY', nil, 4 - i)
            t:SetTexture(WHITE)
            vertex_color(t, spec[1])
            strips[side] = t
        end
        local top, bottom, left, right = strips.top, strips.bottom, strips.left, strips.right
        if outer then
            top:SetPoint('TOPLEFT', outer.top, 'BOTTOMLEFT', 0, 0)
            top:SetPoint('TOPRIGHT', outer.top, 'BOTTOMRIGHT', 0, 0)
            bottom:SetPoint('BOTTOMLEFT', outer.bottom, 'TOPLEFT', 0, 0)
            bottom:SetPoint('BOTTOMRIGHT', outer.bottom, 'TOPRIGHT', 0, 0)
            left:SetPoint('TOPLEFT', outer.left, 'TOPRIGHT', 0, 0)
            left:SetPoint('BOTTOMLEFT', outer.left, 'BOTTOMRIGHT', 0, 0)
            right:SetPoint('TOPRIGHT', outer.right, 'TOPLEFT', 0, 0)
            right:SetPoint('BOTTOMRIGHT', outer.right, 'BOTTOMLEFT', 0, 0)
        else
            local out = GOLD_OUTSET
            top:SetPoint('TOPLEFT', holder, 'TOPLEFT', -out, out)
            top:SetPoint('TOPRIGHT', holder, 'TOPRIGHT', out, out)
            bottom:SetPoint('BOTTOMLEFT', holder, 'BOTTOMLEFT', -out, -out)
            bottom:SetPoint('BOTTOMRIGHT', holder, 'BOTTOMRIGHT', out, -out)
            left:SetPoint('TOPLEFT', holder, 'TOPLEFT', -out, out)
            left:SetPoint('BOTTOMLEFT', holder, 'BOTTOMLEFT', -out, -out)
            right:SetPoint('TOPRIGHT', holder, 'TOPRIGHT', out, out)
            right:SetPoint('BOTTOMRIGHT', holder, 'BOTTOMRIGHT', out, -out)
        end
        hairline(top, 'height', spec[2])
        hairline(bottom, 'height', spec[2])
        hairline(left, 'width', spec[2])
        hairline(right, 'width', spec[2])
        tinsert(holder.rings, strips)
        outer = strips
    end
    window.tp_gold_frame = holder
    -- (not under EllesmereUI's shell: its look comes first, register_ellesmere)
    if window.tp_ellesmere then holder:Hide() end
    return holder
end

FADE_ACROSS = [[Interface\AddOns\TradePrince\textures\fade-across.tga]]
FADE_UP = [[Interface\AddOns\TradePrince\textures\fade-up.tga]]
function M.title_bar(frame, title, crest)
    local band = frame:CreateTexture(nil, 'BACKGROUND', nil, 2)
    band:SetTexture(FADE_ACROSS)
    band:SetPoint('TOPLEFT', frame, 'TOPLEFT', 1, -1)
    band:SetPoint('BOTTOMRIGHT', frame, 'TOPRIGHT', -1, -TITLE_BAR)
    vertex_color(band, tp.color.band)
    local top = frame:CreateTexture(nil, 'BORDER')
    top:SetTexture(WHITE)
    top:SetPoint('TOPLEFT', frame, 'TOPLEFT', 1, -1)
    top:SetPoint('TOPRIGHT', frame, 'TOPRIGHT', -1, -1)
    hairline(top, 'height')
    vertex_color(top, tp.color.crown.rule)
    local brand = require 'tp.brand'
    local name = frame:CreateFontString()
    set_words_font(name, font_size.large)
    text_color(name, tp.color.value)
    name:SetJustifyH('LEFT')
    name:SetWordWrap(false)
    local mark
    if crest then
        mark = CreateFrame('Frame', nil, frame)
        mark:SetSize(brand.CREST_SIZE, brand.CREST_SIZE)
        mark:SetPoint('TOPLEFT', frame, 'TOPLEFT', EDGE, brand.CREST_RISE)
        -- (over the window's shell and its own title bar)
        mark:SetFrameLevel(frame:GetFrameLevel() + 20)
        local art = mark:CreateTexture(nil, 'ARTWORK')
        art:SetAllPoints()
        art:SetTexture(brand.CREST)
        mark.art = art
        mark:EnableMouse(true)
        -- (the window moves from it as from the rest of its top)
        mark:RegisterForDrag('LeftButton')
        mark:SetScript('OnDragStart', function() frame:StartMoving() end)
        mark:SetScript('OnDragStop', function() do (frame:GetScript('OnDragStop') or pass)(frame) end end)
        hint(mark, brand.NAME, function() return brand.footer() end)
        name:SetPoint('LEFT', frame, 'TOPLEFT', EDGE + brand.CREST_SIZE, -TITLE_BAR / 2)
        name:SetText('')
    else
        -- Trade Prince's mark at the left (brand.lua, 2026-11-30), the name a label's gap after it
        mark = brand.mark(frame)
        mark:SetPoint('LEFT', frame, 'TOPLEFT', EDGE, -TITLE_BAR / 2)
        name:SetPoint('LEFT', mark, 'RIGHT', LABEL_GAP, 0)
        name:SetText(title or '')
    end
    local rule = frame:CreateTexture(nil, 'BORDER')
    rule:SetTexture(WHITE)
    rule:SetPoint('TOPLEFT', frame, 'TOPLEFT', 1, -TITLE_BAR)
    rule:SetPoint('TOPRIGHT', frame, 'TOPRIGHT', -1, -TITLE_BAR)
    hairline(rule, 'height')
    vertex_color(rule, tp.color.crown.rule_soft)
    local close = close_button(frame)
    close:SetPoint('RIGHT', frame, 'TOPRIGHT', -GAP, -TITLE_BAR / 2)
    -- (2026-11-26, the coordinator's review after DaylightUI's: the mouse finds it from the window's top
    -- right corner, not only on the cross: its room the bar's height, out to the window's edge; not to its
    -- left, where the gear may stand)
    local over = (TITLE_BAR - CONTROL_HEIGHT) / 2
    close:SetHitRectInsets(0, -GAP, -over, -over)
    close:SetScript('OnClick', function() frame:Hide() end)
    hint(close, 'Close')
    frame.tp_title, frame.tp_title_rule, frame.tp_close, frame.tp_mark = name, rule, close, mark
    frame.tp_title_band, frame.tp_title_top = band, top
    return name, close
end

-- Trade Prince (2026-11-26, DaylightUI's review, its 7: an empty box said nothing of what it takes, and a
-- number was only ever typed). Two things a box may be given:
--   box:set_placeholder(text)   words in the note gray in the box while it is empty and not typed in, where
--                               nothing else says what it takes ("Search the auction house"); never a label
--   box:wheel_steps(low, high, step)   the mouse wheel steps its number, a notch at a time, ONLY while the box
--                               has the keyboard (it was clicked to type in): over a box at rest the wheel
--                               goes on to what is under it, a table it scrolls. A whole number goes up or
--                               down by 1 from low to high (0 and 10 ^ its letters - 1 when not given), as the
--                               player's own typing (the box's change(box, true) runs); step, when given, is
--                               step(box, delta) for any other box, and does all of it (an amount of money:
--                               wheel_money; a box with its own - and +: its SetNumber)
-- the placeholder shows while the box holds nothing and is not typed in
local function show_placeholder(box)
    local text = box:GetText()
    if box.tp_placeholder and not box.focused and (text == nil or text == '') then
        box.placeholder:Show()
    else
        box.placeholder:Hide()
    end
end
-- the box's words as the player typed them: its overlay, and its change(box, true)
local function typed(box, text)
    box:SetText(text)
    box.overlay:SetText(box.formatter and box.formatter(text) or text)
    do (box.change or pass)(box, true) end
end
local function wheel(box, delta)
    local spec = box.tp_wheel
    if not (spec and box.focused) then
        return
    elseif spec.step then
        return spec.step(box, delta)
    end
    local letters = box:GetMaxLetters()
    local high = spec.high or 10 ^ (type(letters) == 'number' and letters > 0 and min(letters, 9) or 5) - 1
    typed(box, tostring(min(high, max(spec.low or 0, (tonumber(box:GetText()) or spec.low or 0) + (delta > 0 and 1 or -1)))))
end
-- the box takes the wheel while it has the keyboard, and lets go of it when that ends (a frame with an
-- OnMouseWheel script takes the wheel: the script is set only while it does)
local function take_wheel(box, on)
    if not box.tp_wheel then
        return
    end
    box:SetScript('OnMouseWheel', on and wheel or nil)
    box:EnableMouseWheel(on and true or false)
end
-- An amount of money stepped by the wheel: by 1 of the smallest coin it has ("5s" to "6s", "1g 20s" to
-- "1g 21s", "50c" to "51c"; 1s from nothing), never under nothing. For wheel_steps' step.
function M.wheel_money(box, delta)
    local money = require 'tp.util.money'
    local amount = money.from_string(box:GetText() or '') or 0
    local unit = amount == 0 and 100 or amount % 100 > 0 and 1 or amount % 10000 > 0 and 100 or 10000
    typed(box, money.to_string(max(0, amount + (delta > 0 and unit or -unit)), nil, true, nil, true))
end

function M.editbox(parent)
    local editbox = CreateFrame('EditBox', nil, parent, 'BackdropTemplate')
    editbox:SetAutoFocus(false)
    editbox:SetTextInsets(4, 4, 3, 3)
    editbox:SetHeight(CONTROL_HEIGHT)
    editbox:SetTextColor(0, 0, 0, 0)
    set_frame_style(editbox, tp.color.input.background, tp.color.input.border)
    -- a border set while not typing (red for a bad value, the accent for the buy bar's
    -- own quantity) is remembered and comes back when typing ends; while typing it is the accent.
    -- Trade Prince (2026-11-26): under the mouse, a box at rest (the control's edge, no caller's color) has
    -- the lighter edge every check square and dropdown has under it (input.hover).
    local set_border = editbox.SetBackdropBorderColor
    local rest_r, rest_g, rest_b = tp.color.input.border()
    editbox.tp_rest_border = {tp.color.input.border()}
    function editbox:SetBackdropBorderColor(r, g, b, a)
        if not self.focused then
            self.tp_rest_border = {r, g, b, a}
            set_border(self, r, g, b, a)
        end
    end
    editbox:HookScript('OnEnter', function(self)
        local rest = self.tp_rest_border
        if not self.focused and rest[1] == rest_r and rest[2] == rest_g and rest[3] == rest_b then
            set_border(self, tp.color.input.hover())
        end
    end)
    editbox:HookScript('OnLeave', function(self)
        if not self.focused then
            set_border(self, unpack(self.tp_rest_border))
        end
    end)
    editbox:SetScript('OnEscapePressed', function(self)
        self:ClearFocus()
        do (self.escape or pass)(self) end
    end)
    editbox:SetScript('OnEnterPressed', function(self)
        (self.enter or pass)(self)
    end)
    editbox:SetScript('OnEditFocusGained', function(self)
        if self.block_focus then
            self.block_focus = false
            self:ClearFocus()
            return
        end
        self.overlay:Hide()
        self:SetTextColor(tp.color.text.enabled())
        -- an accent hairline while typing (the direction: the accent marks focus)
        self.focused = true
        set_border(self, tp.color.input.focus())
        self:HighlightText()
        show_placeholder(self)
        take_wheel(self, true)
        do (self.focus_gain or pass)(self) end
    end)
    editbox:SetScript('OnEditFocusLost', function(self)
        self.overlay:Show()
        self:SetTextColor(0, 0, 0, 0)
        self.focused = false
        set_border(self, unpack(self.tp_rest_border))
        self:HighlightText(0, 0)
        self:SetScript('OnUpdate', nil)
        take_wheel(self, false)
        do (self.focus_loss or pass)(self) end
        show_placeholder(self)
    end)
    editbox:SetScript('OnTextChanged', function(self, is_user_input)
        do (self.change or pass)(self, is_user_input) end
        self.overlay:SetText(self.formatter and self.formatter(self:GetText()) or self:GetText())
        show_placeholder(self)
    end)
    editbox:SetScript('OnChar', function(self) (self.char or pass)(self) end)
    do
        local last_click = { t = 0 }
        editbox:SetScript('OnMouseDown', function(self, button)
            if button == 'RightButton' then
                self:SetText(self.reset_text or '')
                do (self.change or pass)(self, true) end
                self:ClearFocus()
                self.block_focus = true
            else
                local x, y = GetCursorPosition()
                -- local offset = x - editbox:GetLeft*editbox:GetEffectiveScale TODO use a fontstring to measure getstringwidth for structural highlighting
                -- or use an overlay with itemlinks
                if GetTime() - last_click.t < .5 and x == last_click.x and y == last_click.y then
                    tp.coro_thread(function()
                        tp.coro_wait()
                        editbox:HighlightText()
                    end)
                end
                tp.wipe(last_click)
                last_click.t = GetTime()
                last_click.x = x
                last_click.y = y
            end
        end)
    end
    function editbox:SetAlignment(alignment)
        self:SetJustifyH(alignment)
        self.overlay:SetJustifyH(alignment)
        self.placeholder:SetJustifyH(alignment)
    end
    -- (at the one of the four sizes the size given stands for, words_size)
    function editbox:SetFontSize(size)
        set_words_font(self, size, '')
        set_words_font(self.overlay, size, '')
        set_words_font(self.placeholder, size, '')
    end
    local overlay = label(editbox)
    overlay:SetPoint('LEFT', 4, 0)
    overlay:SetPoint('RIGHT', -4, 0)
    overlay:SetTextColor(tp.color.text.enabled())
    editbox.overlay = overlay
    -- (set_placeholder: where the overlay's words stand, in the note gray; hidden until a caller sets one)
    local placeholder = label(editbox)
    placeholder:SetPoint('LEFT', overlay, 'LEFT', 0, 0)
    placeholder:SetPoint('RIGHT', overlay, 'RIGHT', 0, 0)
    text_color(placeholder, tp.color.text.disabled)
    placeholder:Hide()
    editbox.placeholder = placeholder
    function editbox:set_placeholder(text)
        self.tp_placeholder = text
        placeholder:SetText(text or '')
        show_placeholder(self)
    end
    function editbox:wheel_steps(low, high, step)
        self.tp_wheel = {low = low, high = high, step = step}
        take_wheel(self, self.focused)
    end
    editbox:SetAlignment('LEFT')
    editbox:SetFontSize(font_size.medium)
    return editbox
end

do
    -- The scan bar, at the window's foot (frame.lua). Since 2026-11-26 (the coordinator's review of the
    -- foot, after DaylightUI's: "an empty bar box that only says Ready is chrome") it is no box: while
    -- something reads, a line of words (what it does: a caller's, else READING) over a thin bar,
    -- SCAN_BAR_HEIGHT high, as long as what it has read; when the read ends, the result (a caller's words,
    -- else DONE when the read is complete: set_done) and the bar full for RESULT_SECONDS; then nothing
    -- (idle; the window showed Full scan in its place, on_busy, until 0.10: the title bar's Scan since). The frame keeps its place and size
    -- all along: what a tab puts in the foot after it (Clear) never moves. The words are the frame's own
    -- line, one line in its middle; the bar hangs under it (in the window's foot, 14 high on its middle, the
    -- bar ends 2.5 over the window's bottom edge: frame.lua). No OnUpdate: the result's end is
    -- found by the window's clock, which asks tick twice a second while the window is open; the texts
    -- and the bars are touched only when they change. (A box with a track, a fill and READY in it until
    -- then; it faded in and out every frame until the second critique's issue 8.)
    local BAR = WHITE
    M.SCAN_BAR_HEIGHT = 4
    M.RESULT_SECONDS = 5
    M.READING = 'Reading the auction house...'
    M.DONE = 'Done'
    function M.status_bar(parent)
        local self = CreateFrame('Frame', nil, parent)
        local track = self:CreateTexture(nil, 'BACKGROUND')
        track:SetTexture(BAR)
        track:SetPoint('TOPLEFT', self, 'BOTTOMLEFT', 0, 0)
        track:SetPoint('TOPRIGHT', self, 'BOTTOMRIGHT', 0, 0)
        track:SetHeight(SCAN_BAR_HEIGHT)
        vertex_color(track, tp.color.status.track)
        self.track = track
        do
            local status_bar = CreateFrame('StatusBar', nil, self, 'TextStatusBar')
            status_bar:SetOrientation('HORIZONTAL')
            status_bar:SetMinMaxValues(0, 1)
            status_bar:SetAllPoints(track)
            status_bar:SetStatusBarTexture(BAR)
            status_bar:SetStatusBarColor(tp.color.status.buffer())
            self.secondary_status_bar = status_bar
        end
        do
            local status_bar = CreateFrame('StatusBar', nil, self.secondary_status_bar, 'TextStatusBar')
            status_bar:SetOrientation('HORIZONTAL')
            status_bar:SetMinMaxValues(0, 1)
            status_bar:SetAllPoints()
            status_bar:SetStatusBarTexture(BAR)
            status_bar:SetStatusBarColor(tp.color.status.loading())
            self.primary_status_bar = status_bar
        end
        -- a short text in the bar, e.g. what a Full scan is doing; one line, at the left
        local text = self:CreateFontString(nil, 'OVERLAY')
        set_words_font(text, font_size.small)
        text:SetPoint('LEFT', 0, 0)
        text:SetPoint('RIGHT', 0, 0)
        text:SetJustifyH('LEFT')
        text:SetWordWrap(false)
        text:SetTextColor(tp.color.text.enabled())
        self.text = text
        -- the words: a caller's, else what the bar is doing; nothing while idle. Written only when they
        -- change (Search and Sell set the bar often).
        local function show_text(self)
            local value = ''
            if self.busy then
                value = self.shown_text
                if value == nil or value == '' then
                    value = self.loading and READING or self.done and DONE or ''
                end
            end
            if value ~= self.drawn_text then
                self.drawn_text = value
                text:SetText(value)
            end
        end
        -- busy while it reads and for RESULT_SECONDS after, while the result has words (a caller's, or Done):
        -- a full bar with nothing to say is not a state in words (Sell's close says not done, and its Done
        -- left a bare bar on the next tab: AddonSim's pictures, 2026-11-26). The words come after the read's
        -- end (Search ends it, then says Done), so only the window's clock and a caller's words or Done
        -- (settle) drop a result without them: a read's end never hides and shows the bar in one go. on_busy(busy)
        -- when it changes. At the end of the result the caller's words go too (a Full scan's result is not a
        -- search's).
        local function refresh(self, now, settle)
            local held = self.ended_at ~= nil and (now or GetTime()) - self.ended_at < RESULT_SECONDS
            if not held and self.ended_at then
                self.ended_at, self.shown_text = nil, nil
            end
            local busy = self.loading or held and (not settle or self.done or self.shown_text ~= nil and self.shown_text ~= '')
            busy = busy and true or false
            if busy ~= self.busy then
                self.busy = busy
                for _, region in ipairs{track, self.secondary_status_bar, text} do
                    if busy then region:Show() else region:Hide() end
                end
                do (self.on_busy or pass)(busy) end
            end
            show_text(self)
        end
        function self:set_text(value)
            self.shown_text = value
            refresh(self, nil, true)
        end
        function self:set_done(done)
            self.done = done and true or false
            refresh(self, nil, true)
        end
        function self:update_status(primary_status, secondary_status)
            local loading = min(primary_status or 0, secondary_status or 0) < 1
            if loading and not self.loading then
                -- a new read: the words of the last one go
                self.ended_at, self.shown_text = nil, nil
            elseif self.loading and not loading then
                self.ended_at = GetTime()
            end
            self.loading = loading
            if primary_status then
                self.primary_status_bar:SetValue(primary_status)
            end
            if secondary_status then
                self.secondary_status_bar:SetValue(secondary_status)
            end
            refresh(self)
        end
        -- the window's clock: the result's end
        function self:tick(now)
            if self.ended_at then
                refresh(self, now, true)
            end
        end
        self.loading, self.done, self.busy = false, false, true
        refresh(self)
        return self
    end
end

-- An item: its icon in a 1px hairline (no slot art: the game's ActionButtonTemplate is gone since
-- 2026-11-26), how many on it, its name beside it. item.button takes the mouse (its tooltip, a click).
M.ITEM_ICON = 36
function M.item(parent)
    local item = CreateFrame('Frame', nil, parent)
    set_size(item, 260, 40)
    local btn = CreateFrame('CheckButton', unique_name(), item, 'BackdropTemplate')
    set_size(btn, ITEM_ICON, ITEM_ICON)
    set_frame_style(btn, tp.color.input.background, tp.color.input.border)
    item.button = btn
    btn:SetPoint('LEFT', 2, .5)
    btn:RegisterForClicks()
    item.texture = btn:CreateTexture(nil, 'ARTWORK')
    item.texture:SetPoint('TOPLEFT', 1, -1)
    item.texture:SetPoint('BOTTOMRIGHT', -1, 1)
    item.texture:SetTexCoord(.06, .94, .06, .94)
    item.name = label(btn, font_size.medium)
    item.name:SetJustifyH('LEFT')
    item.name:SetPoint('LEFT', btn, 'RIGHT', 10, 0)
    item.name:SetPoint('RIGHT', item, 'RIGHT', -10, .5)
    -- the count over the icon's corner: the one shadow kept, so it reads over any icon
    item.count = btn:CreateFontString(nil, 'OVERLAY')
    set_words_font(item.count, font_size.medium)
    item.count:SetShadowColor(0, 0, 0, 1)
    item.count:SetShadowOffset(1, -1)
    item.count:SetTextColor(tp.color.text.enabled())
    item.count:SetPoint('BOTTOMRIGHT', -2, 2)
    item.count:SetJustifyH('RIGHT')
    return item
end

-- Words: the label gray at the label size unless given one, one line
function M.label(parent, size)
    local label = parent:CreateFontString()
    set_words_font(label, size or font_size.small)
    text_color(label, tp.color.label.enabled)
    label:SetWordWrap(false)
    return label
end

-- An empty table says what will appear in it: note-gray words in its middle, on two lines when they
-- need them (a label is one line by default, which cut them short). One for every tab: each built
-- its own. (The words a tab gives keep any color they carry.)
-- At most 600 wide, and never wider than the table it is in, less the margin on each side (0.6.2, the
-- owner's screenshot: in the mailbox panel, 440 wide, the words ran over both of its edges).
function M.empty_label(parent)
    local text = label(parent, font_size.medium)
    text_color(text, tp.color.label.enabled)
    text:SetPoint('CENTER', 0, 0)
    text:SetWordWrap(true)
    local function fit()
        local room = (parent:GetWidth() or 0) - 2 * EDGE
        text:SetWidth(room > 0 and min(600, room) or 600)
    end
    fit()
    parent:HookScript('OnSizeChanged', fit)
    return text
end

-- Frames side by side across a row, each its share of the row's width by weight (weights[i], 1 when
-- not given) with a GAP between them, and as tall as the row; the widths follow the row's size. One for
-- every row of panels: the figures, the Results tab's chart beside its tags and its three lists. They
-- are put by their corners only: an anchor at the middle of an edge (BOTTOM) would also put a frame's
-- middle at the row's, and in the game its width would follow from that, not from its share.
function M.share_row(row, frames, weights)
    local total = 0
    for i, frame in ipairs(frames) do
        total = total + (weights and weights[i] or 1)
        local left = frames[i - 1]
        if left then
            frame:SetPoint('TOPLEFT', left, 'TOPRIGHT', GAP, 0)
            frame:SetPoint('BOTTOMLEFT', left, 'BOTTOMRIGHT', GAP, 0)
        else
            frame:SetPoint('TOPLEFT', row, 'TOPLEFT', 0, 0)
            frame:SetPoint('BOTTOMLEFT', row, 'BOTTOMLEFT', 0, 0)
        end
    end
    -- (row.tp_reserve: room kept at the row's right for something of its own, the figures' toggle)
    local function fit()
        local room = (row:GetWidth() or 0) - GAP * (#frames - 1) - (row.tp_reserve or 0)
        for i, frame in ipairs(frames) do
            frame:SetWidth(max(1, room * (weights and weights[i] or 1) / total))
        end
    end
    row:HookScript('OnSizeChanged', fit)
    row.tp_fit = fit
    fit()
    return row
end

-- A row of a tab's page (see CONTROL_HEIGHT, at the top): n 1 is the action row, 2 the filter row. A
-- frame across the page, CONTROL_HEIGHT tall, where every tab's row n is; put its controls on it by
-- their LEFT and RIGHT points. parent: the tab's frame, which fills the window's body.
function M.page_row(parent, n)
    local row = CreateFrame('Frame', nil, parent)
    row:SetHeight(CONTROL_HEIGHT)
    local y = -(ROW_TOP + (n - 1) * ROW_STEP)
    row:SetPoint('TOPLEFT', parent, 'TOPLEFT', 0, y)
    row:SetPoint('TOPRIGHT', parent, 'TOPRIGHT', 0, y)
    return row
end

-- a label in a page's row: the label gray, ROW_FONT, one line
function M.row_label(row, text)
    local text_region = label(row, ROW_FONT)
    text_region:SetText(text or '')
    return text_region
end

-- Trade Prince (the owner, 2026-11-25: "you can use some of the screen space to show this in a better way
-- by making the table take up a bit less space ... the table doesn't always have to take up the full
-- space of each page", and of the Results and Auctions mockups: "make a similar pass for the other
-- pages so this principle carries across the entire addon"). A page's figures, one of each for every
-- tab: figures(parent, specs) is a row of tiles side by side across the width it is given (share_row),
-- each a flat card (a panel: the surface, a hairline) with its title in the label gray, a large white
-- value and a note in the note gray under it, and what it means on mouse over. spec: {title, tip, weight
-- (its share of the width, 1 when not given), key (row.tiles[key] is the tile too), on_click, click and action
-- (what a left click does, the words for it in the tip, and the word at the tile's top right that says it does), value_size (the value's size where it is
-- words, not a figure: TEXT_SIZES.title for a name; VALUE_FONT when not given)}; an icon a spec still
-- names is not drawn (the owner, 2026-11-26: no icons on the figure tiles). A tile's set(value, note)
-- draws it, touching the texts only when they change (a page may set them often). The row is
-- FIGURE_HEIGHT tall: place it with two points across, and what follows FIGURE_ROOM under its top.
-- Since 2026-11-26 (the owner: "maybe spice them up a bit more, they are currently all top left aligned
-- and it doesn't look too good") the three lines are one block in the tile's middle, TEXT_GAP in from its
-- left, the value at the figure size (VALUE_FONT); a tile that does something when clicked lights up
-- under the mouse. Since 2026-12-02 (the owner: "scale down the font in the figures in general to make room for this
-- and add a bit more margin / padding between each line of text / content in each of the figures"; "this": the band
-- of a tile that does something, below) the value at the title size, 16 (22 until then), and FIGURE_LINE_GAP between
-- the lines (2 until then).
-- Since later on 2026-12-02 (the owner, of the band behind the title, the value just under it, and the title moving
-- when the figures were made compact: "make sure ... that all "figure boxes" respect a certain margin and padding of
-- text between the content and the "top gradient", that the text is always positioned the same place whether expanded
-- or compacted, i.e. the text of a figure should not move when it's expanded or compacted") every tile has a head
-- FIGURE_HEAD tall along its top, a clicked tile's band (action_band): the title on its middle, BAND_MARGIN above and
-- below the words; the value BAND_GAP under the head, the note under the value, BAND_GAP again under the note. Compact,
-- the tile is its head alone. FIGURE_HEIGHT and FIGURE_COMPACT add up its edges (1 each), its head and what is under it.
-- (a band's room: action_band, below)
M.BAND_MARGIN = 8
M.BAND_GAP = 8
function M.band_height(words_size)
    return words_size + 2 * BAND_MARGIN
end
M.FIGURE_LINE_GAP = 4
M.VALUE_FONT = TEXT_SIZES.title
M.FIGURE_HEAD = band_height(TEXT_SIZES.label)
M.FIGURE_HEIGHT = 2 + FIGURE_HEAD + BAND_GAP + VALUE_FONT + FIGURE_LINE_GAP + TEXT_SIZES.label + BAND_GAP
-- (2026-12-02) a compact row's height, its title and value on one line; the room it takes, and the slim toggle's width
M.FIGURE_COMPACT = 2 + FIGURE_HEAD
M.FIGURE_TOGGLE = 16
-- the room a row of figures takes above what follows it: the row and a gap
M.FIGURE_ROOM = FIGURE_HEIGHT + GAP
M.FIGURE_COMPACT_ROOM = FIGURE_COMPACT + GAP
-- The band of something you can click (2026-12-02, the owner, of the clickable figures: "a slight gradient like the
-- header of the addon ... Just in the top of the figure is fine"): the title bar's teal band fading across the frame's
-- top, behind its words, under the title bar's gold rule, height high. A clickable figure (figures) and a route's
-- column on the Professions tab (the owner: "I think these should also carry the top gradient we have on other action
-- buttons"). Returns the band and the rule. Its words on its middle with BAND_MARGIN above and below them (band_height),
-- and BAND_GAP under it before what the frame holds (the owner, 2026-12-02: "the icon and text should be middle aligned
-- in the top gradient and there should still be ample margin / padding between the top gradient and the actual content
-- of each box").
function M.action_band(frame, height)
    local band = frame:CreateTexture(nil, 'BACKGROUND', nil, 2)
    band:SetTexture(FADE_ACROSS)
    band:SetPoint('TOPLEFT', frame, 'TOPLEFT', 1, -1)
    band:SetPoint('TOPRIGHT', frame, 'TOPRIGHT', -1, -1)
    band:SetHeight(height)
    vertex_color(band, tp.color.band)
    local rule = frame:CreateTexture(nil, 'BORDER')
    rule:SetTexture(WHITE)
    rule:SetPoint('TOPLEFT', frame, 'TOPLEFT', 1, -1)
    rule:SetPoint('TOPRIGHT', frame, 'TOPRIGHT', -1, -1)
    hairline(rule, 'height')
    vertex_color(rule, tp.color.crown.rule)
    return band, rule
end

-- A figure that filters its tab's list (0.10, item 12, decision 29; the owner's review of 0.9.5: "Two controls said one
-- thing", a Show row beside the figures that counted the same auctions, and "Deals in it: 3" marked no row): spec.filter,
-- the key of what a click on it lists. options.filter() says which is picked (nil: none, the whole list) and
-- options.set_filter(key) picks one (nil: none). A click on a filter figure lists only its own; a click on the picked one
-- lists all again. The picked one is drawn as a picked segment is (radio_row): its edge and title in the crown's gold, its
-- word "Show all" (the others' "Show"). row:light_filter() draws which is picked, touching a tile only when it changes; a
-- click calls it, and a tab calls it when it sets the filter another way. Kept while the game runs, not saved, by the tab.
M.FILTER_CLICK = 'list only these; click it again to list all'
function M.figures(parent, specs, options)
    local row = CreateFrame('Frame', nil, parent)
    row:SetHeight(FIGURE_HEIGHT)
    row.tiles = {}
    options = options or {}
    local weights = {}
    -- Trade Prince (2026-11-26, the renderer: Best now's title sat 3 lower than the others, its value a name
    -- at 16 where theirs are figures at 22, each block centred on its own): every value has the room of the
    -- row's tallest, its words in its middle, so every title and every note of a row is at one height
    local tallest = 0
    for _, spec in ipairs(specs) do
        tallest = max(tallest, words_size(spec.value_size or VALUE_FONT))
    end
    row.value_height = tallest
    for i, spec in ipairs(specs) do
        local tile = panel(row)
        tile:EnableMouse(true)
        tile.weight = spec.weight or 1
        weights[i] = tile.weight
        -- the value on the tile's middle, the title over it and the note under it (laid out by tile:layout, below)
        local value = label(tile, spec.value_size or VALUE_FONT)
        text_color(value, tp.color.value)
        value:SetHeight(tallest)
        value:SetJustifyV('MIDDLE')
        value:SetJustifyH('LEFT')
        local title = label(tile, font_size.small)
        title:SetJustifyH('LEFT')
        title:SetText(spec.title or '')
        local note = label(tile, font_size.small)
        text_color(note, tp.color.text.disabled)
        note:SetJustifyH('LEFT')
        tile.title, tile.value, tile.note = title, value, note
        function tile:set(value_text, note_text)
            value_text, note_text = value_text or '', note_text or ''
            if value_text ~= self.shown_value then
                self.shown_value = value_text
                value:SetText(value_text)
            end
            if note_text ~= self.shown_note then
                self.shown_note = note_text
                note:SetText(note_text)
            end
        end
        if spec.tip then
            hint(tile, spec.title, spec.tip)
        end
        -- a tile that does something when clicked: spec.click says what, in the tip's gray click line,
        -- and the left button does it; it lights up under the mouse, as a button does.
        -- (2026-12-02, the owner, of the Professions tab's Route tile: "it's currently formatted the same as all
        -- the other figures, so make it more obvious that this is a point of interaction") It is drawn as a control
        -- is: its fill and edge a control's, the edge the accent's under the mouse (a dropdown's), and what it does at its top right
        -- in the accent with a chevron after it (spec.action: "Change"; "Open" when not given).
        local on_click = spec.on_click
        if spec.filter then
            tile.filter, tile.picked = spec.filter, false
            on_click = function()
                options.set_filter(options.filter() ~= spec.filter and spec.filter or nil)
                row:light_filter()
            end
        end
        if on_click then
            local click = 'Click: ' .. (spec.click or spec.filter and FILTER_CLICK or '')
            tile.highlight = add_highlight(tile)
            local arrow = chevron(tile, 4, 8)
            arrow:point('right')
            arrow:SetColor(tp.color.accent.text())
            local action = label(tile, font_size.small)
            text_color(action, tp.color.accent.text)
            action:SetText(spec.action or spec.filter and 'Show' or 'Open')
            tile.action, tile.arrow = action, arrow
            local function edge(lit)
                tile:SetBackdropBorderColor((lit and tp.color.input.hover or tile.picked and tp.color.crown.line or tp.color.input.border)())
            end
            tile.edge = edge
            edge(false)
            -- (a control's raised fill, at the Background setting as every panel's)
            tile.tp_background_color = tp.color.input.background
            paint_background(tile)
            -- (2026-12-02, the owner: "give the figures that are clickable a slight gradient like the header of the
            -- addon ... Just in the top of the figure is fine, doesn't have to pass through the entire element")
            tile.band, tile.rule = action_band(tile, FIGURE_HEAD)
            tile:HookScript('OnLeave', function() edge(false) end)
            tile:HookScript('OnEnter', function()
                edge(true)
                add_click_hint(GameTooltip, click)
                GameTooltip:Show()
            end)
            tile:SetScript('OnMouseUp', function(_, button)
                if button == 'LeftButton' then
                    on_click()
                end
            end)
        end
        -- The title on the head's middle, a clicked tile's chevron there at its right, in either state (see
        -- FIGURE_HEAD above). Expanded: the value BAND_GAP under the head, the note under it FIGURE_LINE_GAP apart, a
        -- clicked tile's word before its chevron. Compact (2026-12-02, the owner: "a slim tall button that toggles
        -- expand and compact"; figures_toggle, below): the tile its head alone, the value after the title on it, and
        -- nothing more (the owner, of a first try with the note after the value and a clicked tile's word: "very
        -- squeezed ... Less is more. If the user wants more information they can expand the figures again"): the note
        -- hidden, a clicked tile's word too, its chevron alone at its right. Every point of a line on the head is at
        -- its middle, so none pulls a line off it.
        local middle = -(1 + FIGURE_HEAD / 2)
        function tile:layout(compact)
            local action, arrow, right = self.action, self.arrow, nil
            value:ClearAllPoints()
            title:ClearAllPoints()
            note:ClearAllPoints()
            title:SetPoint('LEFT', self, 'TOPLEFT', TEXT_GAP, middle)
            if action then
                action:ClearAllPoints()
                arrow:ClearAllPoints()
                arrow:SetPoint('RIGHT', self, 'TOPRIGHT', -TEXT_GAP, middle)
                -- (the chevron's frame: gui.chevron is a table around it, and the game's SetPoint takes a region
                -- alone. Anchored to the table, the value's point stopped this halfway in game on 2026-12-02, the
                -- table left where it was and the toggle's chevron unturned: the owner's screenshots)
                right = arrow.box
            end
            if compact then
                if action then
                    action:Hide()
                end
                value:SetPoint('LEFT', title, 'RIGHT', TEXT_GAP, 0)
                if right then
                    value:SetPoint('RIGHT', right, 'LEFT', -GAP, 0)
                else
                    value:SetPoint('RIGHT', self, 'TOPRIGHT', -TEXT_GAP, middle)
                end
                note:Hide()
            else
                if action then
                    action:SetPoint('RIGHT', right, 'LEFT', -LABEL_GAP, 0)
                    action:Show()
                    right = action
                end
                if right then
                    title:SetPoint('RIGHT', right, 'LEFT', -GAP, 0)
                else
                    title:SetPoint('RIGHT', self, 'TOPRIGHT', -GAP, middle)
                end
                local below = -(1 + FIGURE_HEAD + BAND_GAP)
                value:SetPoint('TOPLEFT', self, 'TOPLEFT', TEXT_GAP, below)
                value:SetPoint('TOPRIGHT', self, 'TOPRIGHT', -GAP, below)
                note:SetPoint('TOPLEFT', value, 'BOTTOMLEFT', 0, -FIGURE_LINE_GAP)
                note:SetPoint('TOPRIGHT', value, 'BOTTOMRIGHT', 0, -FIGURE_LINE_GAP)
                note:Show()
            end
            self.compact = compact
        end
        tile:layout(false)
        row.tiles[i] = tile
        if spec.key then
            row.tiles[spec.key] = tile
        end
    end
    share_row(row, row.tiles, weights)
    -- the filter figure picked, drawn (see FILTER_CLICK above)
    function row:light_filter()
        local picked = options.filter and options.filter()
        for _, tile in ipairs(self.tiles) do
            if tile.filter and (tile.filter == picked) ~= tile.picked then
                tile.picked = tile.filter == picked
                text_color(tile.title, tile.picked and tp.color.crown.text or tp.color.label.enabled)
                tile.action:SetText(tile.picked and 'Show all' or 'Show')
                tile.edge(false)
            end
        end
    end
    row:light_filter()
    -- the row compact or expanded, every tile and its height (figures_toggle)
    function row:set_compact(compact)
        self:SetHeight(compact and FIGURE_COMPACT or FIGURE_HEIGHT)
        for _, tile in ipairs(self.tiles) do
            tile:layout(compact)
        end
    end
    return row
end

-- Trade Prince (the owner, 2026-11-26: "add a toggle to the filters or actions row to show or hide the 4
-- boxes of metrics, they are taking up a lot or space and often offers little to no value"): a tab's figures
-- on demand, one for every tab. Since 2026-12-02 (the owner: "Let's also have figures on by default in all
-- panels and instead of a checkbox toggle to toggle on and off we can add a small rectangular button to the very
-- right of all the figures, i.e. a slim tall button that toggles expand and compact instead"; a "Figures" check
-- at the filter row's right end until then, the figures hidden by default but on Results and Professions) the
-- figures always show, expanded or compact, and the toggle is a slim button as tall as the row at its right
-- end, FIGURE_TOGGLE wide, its chevron up to compact and down to expand. figures_toggle(figures, main, key, tab_frame):
--   figures  the tab's row of figures (figures above), expanded (FIGURE_HEIGHT) or compact (FIGURE_COMPACT)
--   main     what follows the figures, each {region, point}: the region's point at the same point of the
--            toggle's top (toggle.top), a frame across the window's content that stands FIGURE_ROOM under
--            the content's top while the figures are expanded and FIGURE_COMPACT_ROOM while compact, so the
--            main event takes the room given back. A tab whose own anchor needs it (a side panel's top) uses
--            toggle.top too.
--   key      the tab, by its name in code: the choice is kept in account_data.figures_shown[key] (false:
--            compact, true: expanded; its name from the show-and-hide days), for every character. While none is
--            kept (since 0.10, item 13, decision 29: expanded until then), by the window's height: compact under
--            FIGURES_TALL, so at the smallest window (549) the main event has the room
--   tab_frame the tab's frame, whose showing applies the choice (the figures' parent when not given; the Search
--            tab's figures are on its results page)
-- Applied as it is made (the saved settings load later), when the tab's frame shows (the tab or the window
-- opens) and on a click; the row, the top and the button are touched only when the choice changes, and nothing
-- runs every frame. toggle:room is the room the figures take now, for a tab that measures what is under them
-- (Results, fit_page); toggle:expanded whether they are; toggle:shown is true (they always show: a tab's words
-- for while they were hidden no longer come up); toggle.on_change(expanded), when a tab sets it, runs after
-- each change. The button is the figures row's own, so it shows and hides with them.
M.FIGURES_TALL = 700
function M.figures_toggle(figures, main, key, tab_frame)
    tab_frame = tab_frame or figures:GetParent()
    local content = tp.frame.content
    local btn = button(figures)
    btn:SetWidth(FIGURE_TOGGLE)
    btn:SetPoint('TOPRIGHT', figures, 'TOPRIGHT', 0, 0)
    btn:SetPoint('BOTTOMRIGHT', figures, 'BOTTOMRIGHT', 0, 0)
    local arrow = chevron(btn)
    arrow:SetPoint('CENTER', btn, 'CENTER', 0, 0)
    btn.arrow = arrow
    -- (the tiles leave it its room)
    figures.tp_reserve = FIGURE_TOGGLE + GAP
    figures.tp_fit()
    hint(btn, function() return btn:expanded() and 'Compact figures' or 'Expand figures' end,
        function() return btn:expanded() and 'The figures on one line each, their title and value alone, so what is under them has more room.'
            or 'The figures at their full height, a note under each value and what a click on one does.' end,
        note('Kept for this tab, for all your characters. Until you choose, compact while the window is under ' .. FIGURES_TALL .. ' tall.'))
    -- the top of what follows the figures: the toggle's own frame, so only it moves
    local top = CreateFrame('Frame', nil, tab_frame)
    top:SetHeight(1)
    btn.top = top
    for _, follower in ipairs(main or {}) do
        follower[1]:SetPoint(follower[2], top, follower[2], 0, 0)
    end
    local function kept()
        local data = tp.account_data
        local kept_shown = type(data) == 'table' and data.figures_shown
        -- (nil with nothing kept, as at a first login: "type(...) == 'table' and ..." read false there, compact at
        -- every height, until the load test caught it in 0.10)
        local choice
        if type(kept_shown) == 'table' then
            choice = kept_shown[key]
        end
        if choice == true or choice == false then
            return choice
        end
        return (tp.frame:GetHeight() or 0) >= FIGURES_TALL
    end
    local applied
    local function apply()
        local expanded = kept()
        if expanded == applied then
            return
        end
        local first = applied == nil
        applied = expanded
        figures:set_compact(not expanded)
        local room = expanded and FIGURE_ROOM or FIGURE_COMPACT_ROOM
        top:ClearAllPoints()
        top:SetPoint('TOPLEFT', content, 'TOPLEFT', 0, -room)
        top:SetPoint('TOPRIGHT', content, 'TOPRIGHT', 0, -room)
        arrow:point(expanded and 'up' or 'down')
        if not first and btn.on_change then
            btn.on_change(expanded)
        end
    end
    function btn:expanded()
        return applied ~= false
    end
    function btn:shown()
        return true
    end
    function btn:room()
        return applied == false and FIGURE_COMPACT_ROOM or FIGURE_ROOM
    end
    btn.apply = apply
    btn:SetScript('OnClick', function()
        local data = tp.account_data
        if type(data) ~= 'table' then
            return
        end
        if type(data.figures_shown) ~= 'table' then
            data.figures_shown = {}
        end
        -- (the player's choice, kept as true or false; nothing kept follows the window's height)
        data.figures_shown[key] = not kept()
        apply()
    end)
    tab_frame:HookScript('OnShow', apply)
    -- (the window resized: by its height while nothing is kept, on the tab shown; the size changes, nothing per frame)
    tp.frame:HookScript('OnSizeChanged', function()
        if tab_frame:IsVisible() then
            apply()
        end
    end)
    apply()
    return btn
end

-- A short list in a panel, one of each for every tab: a gray title, then up to n rows, each a name on
-- the left and a figure on the right, the item's tooltip on mouse over where a row has a link; when it
-- has no rows, gray words (empty) say what will be there. tip: what the list is, on mouse over.
-- list:set(rows), each row {left, right, link}.
function M.short_list(parent, title, n, empty, tip)
    local box = panel(parent)
    if tip then
        box:EnableMouse(true)
        hint(box, title, tip)
    end
    local heading = section_head(box, title, true)
    heading:ClearAllPoints()
    heading:SetPoint('TOPLEFT', GAP, -GAP)
    heading:SetPoint('RIGHT', box, 'RIGHT', -GAP, 0)
    heading:SetJustifyH('LEFT')
    box.heading, box.rows = heading, {}
    local line = font_size.small + 4
    for i = 1, n do
        local row = CreateFrame('Button', nil, box)
        row:SetHeight(line)
        row:SetPoint('TOPLEFT', heading, 'BOTTOMLEFT', 0, -(i - 1) * line)
        row:SetPoint('RIGHT', box, 'RIGHT', -GAP, 0)
        local right = label(row, font_size.small)
        text_color(right, tp.color.text.enabled)
        right:SetPoint('RIGHT', row, 'RIGHT', 0, 0)
        right:SetJustifyH('RIGHT')
        local left = label(row, font_size.small)
        text_color(left, tp.color.text.enabled)
        left:SetPoint('LEFT', row, 'LEFT', 0, 0)
        left:SetPoint('RIGHT', right, 'LEFT', -GAP, 0)
        left:SetJustifyH('LEFT')
        row.left, row.right = left, right
        row:SetScript('OnEnter', function(self)
            if self.link then
                GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
                GameTooltip:SetHyperlink(self.link)
                GameTooltip:Show()
            end
        end)
        row:SetScript('OnLeave', function(self)
            if self.link then
                GameTooltip:Hide()
            end
        end)
        row:Hide()
        box.rows[i] = row
    end
    local note = label(box, font_size.small)
    text_color(note, tp.color.text.disabled)
    note:SetPoint('TOPLEFT', heading, 'BOTTOMLEFT', 0, 0)
    note:SetPoint('RIGHT', box, 'RIGHT', -GAP, 0)
    note:SetJustifyH('LEFT')
    note:SetWordWrap(true)
    note:SetText(empty or '')
    box.empty = note
    function box:set(rows)
        for i, row in ipairs(self.rows) do
            local r = rows[i]
            if r then
                row.left:SetText(r[1] or '')
                row.right:SetText(r[2] or '')
                row.link = r[3]
                row:Show()
            else
                row.link = nil
                row:Hide()
            end
        end
        if rows[1] then note:Hide() else note:Show() end
    end
    return box
end

-- A row of choices, one of each for every tab (the design's rule 3: a few choices in a row), drawn as
-- one segmented control since 2026-11-26: flat segments joined edge to edge (their hairlines shared), the
-- chosen one filled, its words white and a 2px accent bar along its foot (set_kind), the others' gray. Each choice {key, text, tip, width}: a segment
-- with its words, width wide (else as wide as its words and SEGMENT_PAD either side), what it does on
-- mouse over (tip_anchor: where that shows, under it when not given). The tip's title is the choice's
-- words, or its title when it has one (Duration over each of the Sell tab's lengths); its lines, when it
-- has them, follow the tip as hint takes them (a gray note). get is the key chosen, set(key) chooses
-- one. row.buttons[key] is a choice's button, row.width the row's width; row:light lights the chosen
-- one, drawing the row only when the choice changed (a click lights it too). The row is RADIO_HEIGHT
-- tall, its segments as tall as it (a row beside taller boxes may be given their height). A segment its
-- caller disables keeps its fill, its words faded.
M.RADIO_HEIGHT = 20
function M.radio_row(parent, choices, get, set, tip_anchor)
    local row = CreateFrame('Frame', nil, parent)
    row:SetHeight(RADIO_HEIGHT)
    row.buttons = {}
    local width, left = 0, nil
    for _, choice in ipairs(choices) do
        local btn = button(row, font_size.medium)
        btn:SetText(choice.text)
        set_kind(btn, 'radio')
        if choice.width then
            btn:SetWidth(choice.width)
        else
            btn:fit()
        end
        -- (as wide as its words and SEGMENT_PAD either side at least, whatever width it was given: least_width)
        local this_width = max(choice.width or 0, least_width(btn))
        if left then
            -- joined: this segment's left edge on the last one's right edge, one hairline between them
            btn:SetPoint('TOPLEFT', left, 'TOPRIGHT', -1, 0)
            btn:SetPoint('BOTTOMLEFT', left, 'BOTTOMRIGHT', -1, 0)
            width = width - 1
        else
            btn:SetPoint('TOPLEFT', row, 'TOPLEFT', 0, 0)
            btn:SetPoint('BOTTOMLEFT', row, 'BOTTOMLEFT', 0, 0)
        end
        width = width + (choice.width and this_width or btn:GetWidth())
        btn:SetScript('OnClick', function()
            set(choice.key)
            row:light()
        end)
        btn.tip_anchor = tip_anchor
        hint(btn, choice.title or choice.text, choice.tip, unpack(choice.lines or {}))
        row.buttons[choice.key] = btn
        left = btn
    end
    row.width = width
    row:SetWidth(width)
    function row:light()
        local which = get()
        if which == self.lit then
            return
        end
        self.lit = which
        for _, choice in ipairs(choices) do
            style_choice(self.buttons[choice.key], choice.key == which)
        end
    end
    row:light()
    return row
end

-- A rule across a page (y_offset down from its top) or down it (x_offset in from its left): a hairline in
-- the window's edge color. (Their last argument, a color turned the other way for the game's art, is gone.)
function M.horizontal_line(parent, y_offset)
    local texture = parent:CreateTexture()
    texture:SetPoint('TOPLEFT', parent, 'TOPLEFT', 2, y_offset)
    texture:SetPoint('TOPRIGHT', parent, 'TOPRIGHT', -2, y_offset)
    hairline(texture, 'height')
    texture_color(texture, tp.color.rule)
    return texture
end

function M.vertical_line(parent, x_offset, top_offset, bottom_offset)
    local texture = parent:CreateTexture()
    texture:SetPoint('TOPLEFT', parent, 'TOPLEFT', x_offset, top_offset or -2)
    texture:SetPoint('BOTTOMLEFT', parent, 'BOTTOMLEFT', x_offset, bottom_offset or 2)
    hairline(texture, 'width')
    texture_color(texture, tp.color.rule)
    return texture
end

-- An on/off switch (Settings; DaylightUI's, 2026-11-30): a track SWITCH_W by SWITCH_H with a knob in it, at the right
-- of a 38 by 20 button that takes the click; off, the knob at the left of a control's track; on, at the right of a track
-- filled with the accent. Under the mouse the track's edge takes the accent at half, as an input's. It keeps the check
-- square's ways (set, hover, follow, on), so every caller and check of it stands. SetChecked(on) turns it; a click calls
-- switch.on_click(switch). (The check square from 2026-11-26; 0.6 drew a sunken track with a knob, the game's checkbox
-- art before.)
M.SWITCH_W = 30
M.SWITCH_H = 16
M.KNOB = 12
local track_methods = setmetatable({}, {__index = box_methods})
function track_methods:paint()
    local frame, on = self.frame, self.on
    frame:SetBackdropColor((on and C.accent.background or C.button.chosen)())
    frame:SetBackdropBorderColor((self.hovered and self.enabled and C.input.hover or on and C.accent.background or C.input.border)())
    self.knob:ClearAllPoints()
    self.knob:SetPoint(on and 'RIGHT' or 'LEFT', frame, on and 'RIGHT' or 'LEFT', on and -2 or 2, 0)
    self.knob:SetBackdropColor((on and C.accent.on or C.text.enabled)())
    frame:SetAlpha(self.enabled and 1 or .4)
end
local track_mt = {__index = track_methods}
function M.switch(parent)
    local switch = CreateFrame('Button', nil, parent)
    set_size(switch, 38, 20)
    local frame = CreateFrame('Frame', nil, switch, 'BackdropTemplate')
    set_size(frame, SWITCH_W, SWITCH_H)
    set_frame_style(frame, C.button.chosen, C.input.border)
    frame:SetPoint('RIGHT', 0, 0)
    local knob = CreateFrame('Frame', nil, frame, 'BackdropTemplate')
    set_size(knob, KNOB, KNOB)
    set_frame_style(knob, C.text.enabled, C.shell.outline)
    local box = setmetatable({frame = frame, knob = knob, mark = knob, on = false, enabled = true, hovered = false}, track_mt)
    box:paint()
    box:follow(switch)
    switch.tp_box = box
    switch.box, switch.check = box.frame, box.mark
    function switch:SetChecked(on)
        self.checked = on and true or false
        box:set(self.checked, true)
    end
    function switch:GetChecked()
        return self.checked
    end
    switch:SetScript('OnClick', function(self)
        if SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) end
        do (self.on_click or pass)(self) end
    end)
    switch:SetChecked(false)
    return switch
end

-- A check box on a tab (Sound, Only what sells, Exact): a CheckButton the size of the check square,
-- drawn as it (check_box). The game keeps whether it is checked (GetChecked) and turns it on a click,
-- before the caller's OnClick; the square follows it after the click (PostClick) and SetChecked.
-- (The game's own UICheckButtonTemplate art until 2026-11-26.)
function M.checkbox(parent)
    local checkbox = CreateFrame('CheckButton', nil, parent)
    set_size(checkbox, CHECK_SIZE, CHECK_SIZE)
    -- the mouse finds it a little round the square, as wide as the game's box was (22)
    checkbox:SetHitRectInsets(-4, -4, -4, -4)
    local box = check_box(checkbox)
    box.frame:SetAllPoints()
    checkbox.tp_box = box
    local function paint(self)
        box:set(self:GetChecked(), self:IsEnabled())
    end
    local set_checked = checkbox.SetChecked
    function checkbox:SetChecked(on)
        set_checked(self, on)
        paint(self)
    end
    local enable, disable, set_enabled = checkbox.Enable, checkbox.Disable, checkbox.SetEnabled
    function checkbox:Enable() enable(self); paint(self) end
    function checkbox:Disable() disable(self); paint(self) end
    function checkbox:SetEnabled(on) set_enabled(self, on); paint(self) end
    checkbox:HookScript('PostClick', paint)
    -- the mouse over it: the square's edge lifts, as every check square's
    box:follow(checkbox)
    return checkbox
end

-- A price as a share of its usual price, on the design's scale (its
-- rule 4): green cheap, white about usual, orange dear, red far above; gray for a bid. (Blue and
-- yellow were the old look's for far below and about usual.)
-- seller (2026-11-26, the critique's issue 5): the Sell tab's, where a price is the player's own to ask
-- and nothing is money made or lost yet: white about usual, the caution orange far from it either way
-- (under 80%: it may sell for less than it could; from 135% up: it may not sell), never green or red.
function M.percentage_historical(pct, bid, seller)
    local text = (pct > 10000 and '>10000' or pct) .. '%'
    if bid then
        return tp.color.gray(text)
    elseif seller then
        return (pct < 80 or pct >= 135) and tp.color.orange(text) or tp.color.text.enabled(text)
    elseif pct < 80 then
        return tp.color.green(text)
    elseif pct < 110 then
        return tp.color.text.enabled(text)
    elseif pct < 135 then
        return tp.color.orange(text)
    else
        return tp.color.red(text)
    end
end

-- Trade Prince (2026-11-23, the owner: "the scroll seems to snap directly to the bottom of a table ... can
-- we slow that down a bit? Also what's going on with the scroll bar in the sidebar?"). Two things
-- every table's scroll bar gets:
--   the wheel moves WHEEL_ROWS rows a notch. The game's scroll frames move half the bar's height a
--   notch unless the bar has a scrollStep (Code: ScrollFrameTemplate_OnMouseWheel in Forever's
--   SecureScrollTemplates.lua), so a tall table jumped twenty rows and a short list hit its end.
--   the thumb is as long as the share of the rows that shows (fit_thumb), never longer than the bar.
--   It was 150 high whatever the table, so in a list three rows high it hung far out under it.
WHEEL_ROWS = 3
function M.slow_wheel(scroll_bar, row_height)
    scroll_bar.scrollStep = WHEEL_ROWS * row_height
end
-- A table's scroll bar, flat since 2026-11-26: a thin track of white at a low alpha, its thumb lighter,
-- lighter still under the mouse, SCROLL_WIDTH wide, in a bar SCROLL_BAR_WIDTH wide with no arrows; the
-- mouse finds it a few pixels either side of that. The caller places the bar. One for every table: the
-- three tables (listing, auction_listing, item_listing) each sized it, centred its thumb and hid its
-- arrows themselves until 2026-11-26. (The game's template hides the bar while every row shows:
-- FauxScrollFrame_Update.)
M.SCROLL_WIDTH = 4
M.SCROLL_BAR_WIDTH = 10
function M.flat_scrollbar(scroll_bar)
    scroll_bar:SetWidth(SCROLL_BAR_WIDTH)
    local name = scroll_bar:GetName()
    for _, arrow in ipairs{name and _G[name .. 'ScrollUpButton'], name and _G[name .. 'ScrollDownButton']} do
        arrow:Hide()
    end
    scroll_bar:GetThumbTexture():SetPoint('CENTER', 0, 0)
    local track = scroll_bar:CreateTexture(nil, 'BACKGROUND')
    track:SetPoint('TOP', 0, 0)
    track:SetPoint('BOTTOM', 0, 0)
    track:SetWidth(SCROLL_WIDTH)
    texture_color(track, tp.color.scroll.track)
    local thumb = scroll_bar:GetThumbTexture()
    thumb:SetWidth(SCROLL_WIDTH)
    texture_color(thumb, tp.color.scroll.thumb)
    scroll_bar:SetHitRectInsets(-6, -6, 0, 0)
    scroll_bar:HookScript('OnEnter', function() texture_color(thumb, tp.color.scroll.lit) end)
    scroll_bar:HookScript('OnLeave', function() texture_color(thumb, tp.color.scroll.thumb) end)
    scroll_bar.tp_track = track
    return scroll_bar
end
function M.fit_thumb(scroll_bar, shown, total)
    local thumb = scroll_bar:GetThumbTexture()
    local track = scroll_bar:GetHeight() or 0
    if not thumb or track <= 0 then
        return
    end
    local share = total > 0 and min(1, shown / total) or 1
    thumb:SetHeight(max(12, min(track - 2, track * share)))
end

-- Trade Prince (the design's footer): words that are clicked, gray; white while lit (set_lit) and under
-- the mouse; dim while they cannot be clicked (Disable: Full scan cooling down, 2026-11-26). The caller sets
-- its size (fit: as wide as its words), clicks and tooltip. Its look is redrawn only when one of the three
-- changes.
-- Since 0.10 (item 15: "Clickable words looked like labels") a link is underlined: a hairline under its words, in their
-- tan at half strength, the accent's under the mouse and while lit (as the clicks in a tooltip), gone while it cannot be
-- used. One quiet link for all of them: Ignore item, Refresh, Save search, the title bar's sources.
function M.link(parent, size)
    local btn = CreateFrame('Button', nil, parent)
    local text = btn:CreateFontString()
    text:SetPoint('CENTER')
    set_words_font(text, size or font_size.small)
    btn:SetFontString(text)
    btn.label = text
    local under = btn:CreateTexture(nil, 'ARTWORK')
    under:SetTexture(WHITE)
    under:SetPoint('TOPLEFT', text, 'BOTTOMLEFT', 0, -1)
    under:SetPoint('TOPRIGHT', text, 'BOTTOMRIGHT', 0, -1)
    hairline(under, 'height')
    btn.underline = under
    local function paint(self)
        local enabled = self.tp_enabled ~= false
        local lit = self.lit or self.hovered
        text:SetTextColor((not enabled and C.button.off or lit and C.text.enabled or C.label.enabled)())
        under:SetVertexColor((lit and C.accent.background or C.label.enabled)())
        under:SetAlpha(not enabled and 0 or lit and 1 or .5)
    end
    function btn:set_lit(on)
        self.lit = on and true or false
        paint(self)
    end
    function btn:fit()
        self:SetWidth(text_width(text))
        return self
    end
    local enable, disable = btn.Enable, btn.Disable
    function btn:Enable()
        if self.tp_enabled == true then return end
        self.tp_enabled = true
        enable(self)
        paint(self)
    end
    function btn:Disable()
        if self.tp_enabled == false then return end
        self.tp_enabled = false
        disable(self)
        paint(self)
    end
    btn:HookScript('OnEnter', function(self) self.hovered = true; paint(self) end)
    btn:HookScript('OnLeave', function(self) self.hovered = false; paint(self) end)
    btn.tp_enabled = true
    btn:set_lit(false)
    return btn
end

-- Trade Prince (the owner's design; the owner, 2026-11-23, on red buttons that read "All v":
-- "lazy ... We should be able to do better"): a dropdown, flat since 2026-11-26: a box as an input is
-- drawn (the raised tone, a control's edge) with its value in white, and at its right end a small
-- chevron of two lines in the label gray. Its states are an input's (2026-11-26; a lift of white under the
-- mouse before, as a button's): under the mouse its edge lifts (input.hover), while its menu is open the
-- accent's edge (input.focus, as a text box being typed in), faded, words and chevron, while it cannot be
-- used (Enable, Disable, set_usable). The game's own template is not used: its menus share state with the
-- game's own. SetText sets the value shown; the caller's OnClick opens its menu (drop_menu's toggle, which
-- lights the edge while it is open). btn.arrow is the chevron. As tall as every control in a row
-- (CONTROL_HEIGHT; 22 until 2026-11-26, so most tabs set it again, and the Watch list's stood 2 short
-- of the buttons beside it).
-- the words' room from the box's left edge, and the chevron's from its right
local DROPDOWN_PAD = 8
function M.dropdown_button(parent, width)
    local btn = CreateFrame('Button', nil, parent, 'BackdropTemplate')
    set_frame_style(btn, tp.color.input.background, tp.color.input.border)
    set_size(btn, width, CONTROL_HEIGHT)
    local text = btn:CreateFontString()
    set_words_font(text, font_size.medium)
    text:SetPoint('LEFT', DROPDOWN_PAD, 0)
    text:SetPoint('RIGHT', -(DROPDOWN_PAD + CHEVRON_WIDTH + GAP), 0)
    text:SetJustifyH('LEFT')
    text:SetWordWrap(false)
    text_color(text, tp.color.text.enabled)
    btn:SetFontString(text)
    btn.label = text
    local arrow = chevron(btn)
    arrow:SetPoint('RIGHT', -DROPDOWN_PAD, 0)
    btn.arrow = arrow
    -- the edge: the accent's while the menu is open (btn.tp_open, drop_menu), lifted under the mouse
    function btn:paint_edge()
        local edge = self.tp_open and tp.color.input.focus
            or self.tp_hovered and self:IsEnabled() and tp.color.input.hover or tp.color.input.border
        self:SetBackdropBorderColor(edge())
    end
    btn:HookScript('OnEnter', function(self) self.tp_hovered = true; self:paint_edge() end)
    btn:HookScript('OnLeave', function(self) self.tp_hovered = false; self:paint_edge() end)
    local function paint_usable(self)
        local on = self:IsEnabled()
        text:SetTextColor((on and tp.color.text.enabled or tp.color.button.off)())
        arrow:SetColor((on and tp.color.label.enabled or tp.color.button.off)())
        self:paint_edge()
    end
    local enable, disable = btn.Enable, btn.Disable
    function btn:Enable() enable(self); paint_usable(self) end
    function btn:Disable() disable(self); paint_usable(self) end
    function btn:set_usable(on)
        if on then self:Enable() else self:Disable() end
    end
    return btn
end

-- Menus and popups (the owner, 2026-11-23, of the Show dropdown: "the tooltip is on top of the dropdown
-- items and ... the dropdown menu is transparent", then: "this tooltip and transparency issue is
-- common across buttons, please fix across the addon").
--   set_menu_style   a menu or popup is solid: the panels of the window may be see-through (the
--                    Background setting), and a menu drawn the same way let the table under it through
--   owns_popup       the control that opens a menu or popup shows no tooltip while it is open (the
--                    tooltip lay over the first rows); with a menu under it, its tooltip belongs
--                    above it (ANCHOR_TOP)
-- (set_menu_style is with the other frame styles above. owns_popup: control is the one that opens
-- the popup; without it, popup.anchor, for a menu that drops from whichever control asked.)
-- It also keeps every popup it is told of, and in what order they were shown, for Escape (close_on_escape:
-- the popup shown last closes first, then the window; open_popup).
local popups, shown_count = {}, 0
function M.owns_popup(control, popup)
    local function quiet()
        local owner = control or popup.anchor
        if owner and GameTooltip:IsOwned(owner) then
            GameTooltip:Hide()
        end
    end
    -- hooks: call this after the popup's own OnShow and OnUpdate are set (SetScript would drop them)
    popup:HookScript('OnShow', function(self)
        shown_count = shown_count + 1
        self.tp_shown_order = shown_count
        quiet()
    end)
    popup:HookScript('OnUpdate', quiet)
    tinsert(popups, popup)
end

-- whether region is frame or inside it (a frame tree is never 64 deep)
local function inside(region, frame)
    for _ = 1, 64 do
        if not region then
            return false
        elseif region == frame then
            return true
        end
        region = region:GetParent()
    end
    return false
end

-- The menu or popup open inside frame that was shown last (owns_popup), nil when none is: what Escape closes
-- before the window (close_on_escape). A popup still "shown" under a hidden parent is not open.
function M.open_popup(frame)
    local last
    for _, popup in ipairs(popups) do
        if popup:IsVisible() and (not frame or inside(popup, frame))
                and (not last or (popup.tp_shown_order or 0) > (last.tp_shown_order or 0)) then
            last = popup
        end
    end
    return last
end

-- A menu that drops from a control (the owner, 2026-11-23: "having to toggle through these categories
-- in sequence is not a good experience, perhaps a dropdown with toggles would be better"). items,
-- asked each time it opens and after each click, lists its rows:
--   {header = 'Text'}                                    a heading, in the label gray
--   {note = 'Text'}                                      a line of note-gray words
--   {text =, checked = true | false, on_click =, tip =}   a check box row (the check square): the menu
--                                                        stays open
--   {text =, chosen = true | false, on_click =, tip =}    a choice row, a check mark of two lines left of
--                                                        the one chosen: the menu closes
--   {text =, on_click =, tip =}                           something to do, no mark: the menu closes
-- Rows are plain white words with a lift of white under the mouse, not buttons; flat since 2026-11-26
-- (the game's list highlight, check box and radio art before). A row's tip opens to the right of the
-- menu. A click outside it, or on its control again, closes it.
-- One menu is open at a time, and a menu closes with the tab it is in (2026-11-24): the Deals tab
-- did both by hand for its three, and no other menu did either. A menu is a child of its control,
-- so one left open when its tab went came back, still open, when the tab did.
-- Its room: the rows MENU_INSET in from its edges, MENU_PAD inside a row before its mark and over the
-- first row and under the last; a heading or a note starts where the rows' marks do (MENU_INSET +
-- MENU_PAD: it stood 2 left of them) and wraps at the menu's width (2026-11-26: one line, which ran out
-- of a narrow menu, so a tab wrote a long note as several).
DROPDOWN_ROW = 20
local MENU_INSET, MENU_PAD = 4, 6
local open_menu
local function menu_row(menu)
    local row = CreateFrame('Button', nil, menu)
    row.highlight = add_highlight(row)
    local box = check_box(row)
    box.frame:SetPoint('LEFT', MENU_PAD, 0)
    row.box = box.frame
    -- a choice's mark: the check mark alone, white (a check row's is its square's own: row.mark is the
    -- one its row shows)
    local mark = two_lines(row, CHECK_SIZE, CHECK_SIZE, 'OVERLAY', 2)
    mark:SetPoint('LEFT', MENU_PAD, 0)
    mark:draw(CHECK_MARK)
    mark:SetColor(tp.color.text.enabled())
    row.mark = mark
    local text = row:CreateFontString()
    set_words_font(text, font_size.medium)
    text:SetPoint('LEFT', MENU_PAD + CHECK_SIZE + LABEL_GAP, 0)
    text:SetPoint('RIGHT', -MENU_PAD, 0)
    text:SetJustifyH('LEFT')
    text:SetWordWrap(false)
    row:SetFontString(text)
    -- item: the row as items gave it
    function row:set(item)
        self.item = item
        self:SetText(item.text)
        if item.checked ~= nil then
            box:set(item.checked, true)
            box.frame:Show()
            mark:Hide()
            self.mark = box.mark
        else
            self.mark = mark
            -- a choice: the check mark beside the one chosen
            box.frame:Hide()
            if item.chosen then mark:Show() else mark:Hide() end
        end
        text:SetTextColor(tp.color.text.enabled())
    end
    return row
end
function M.drop_menu(anchor, width, items)
    local menu = CreateFrame('Frame', nil, anchor, 'BackdropTemplate')
    set_menu_style(menu)
    menu:SetFrameStrata('DIALOG')
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:SetPoint('TOPLEFT', anchor, 'BOTTOMLEFT', 0, -2)
    menu:Hide()
    menu.buttons, menu.headers = {}, {}
    anchor.menu = menu
    function menu.fill()
        for _, b in ipairs(menu.buttons) do b:Hide() end
        for _, h in ipairs(menu.headers) do h:Hide() end
        local y, nb, nh = -MENU_PAD, 0, 0
        for _, item in ipairs(items()) do
            if item.header or item.note then
                nh = nh + 1
                local heading = menu.headers[nh]
                if not heading then
                    heading = label(menu, font_size.small)
                    heading:SetWordWrap(true)
                    heading:SetJustifyH('LEFT')
                    menu.headers[nh] = heading
                end
                -- (a heading after rows stands further from them)
                local above = item.header and nb > 0 and MENU_PAD or 2
                heading:ClearAllPoints()
                heading:SetPoint('TOPLEFT', MENU_INSET + MENU_PAD, y - above)
                heading:SetWidth(width - 2 * (MENU_INSET + MENU_PAD))
                heading:SetText(item.header or item.note)
                heading:SetTextColor((item.header and tp.color.label.enabled or tp.color.text.disabled)())
                heading:Show()
                y = y - (above + max(TEXT_SIZES.label, heading:GetStringHeight() or 0) + 4)
            else
                nb = nb + 1
                local row = menu.buttons[nb]
                if not row then
                    row = menu_row(menu)
                    menu.buttons[nb] = row
                end
                row:ClearAllPoints()
                row:SetPoint('TOPLEFT', MENU_INSET, y)
                set_size(row, width - 2 * MENU_INSET, DROPDOWN_ROW)
                row:set(item)
                row:SetScript('OnClick', function(self)
                    if self.item.checked == nil then
                        menu:Hide()
                    end
                    self.item.on_click()
                    if menu:IsShown() then
                        menu.fill()
                    end
                end)
                if item.tip then
                    row:SetScript('OnEnter', function(self)
                        GameTooltip:SetOwner(menu, 'ANCHOR_NONE')
                        GameTooltip:SetPoint('TOPLEFT', menu, 'TOPRIGHT', 4, 0)
                        GameTooltip:AddLine(self.item.text)
                        local r, g, b = tp.color.tip.text()
                        GameTooltip:AddLine(self.item.tip, r, g, b, true)
                        GameTooltip:Show()
                    end)
                    row:SetScript('OnLeave', function() GameTooltip:Hide() end)
                else
                    row:SetScript('OnEnter', nil)
                    row:SetScript('OnLeave', nil)
                end
                row:Show()
                y = y - DROPDOWN_ROW
            end
        end
        set_size(menu, width, max(30, -y + MENU_PAD))
    end
    function menu.toggle()
        if menu:IsShown() then
            menu:Hide()
        else
            menu.fill()
            menu:Show()
        end
    end
    menu:SetScript('OnEvent', function(self)
        if self:IsShown() and not self:IsMouseOver() and not anchor:IsMouseOver() then
            self:Hide()
        end
    end)
    -- a dropdown (dropdown_button) shows the accent's edge while its menu is open
    local function light_anchor(open)
        anchor.tp_open = open
        if anchor.paint_edge then anchor:paint_edge() end
    end
    menu:SetScript('OnShow', function(self)
        if open_menu and open_menu ~= self then
            open_menu:Hide()
        end
        open_menu = self
        pcall(self.RegisterEvent, self, 'GLOBAL_MOUSE_DOWN')
        light_anchor(true)
    end)
    menu:SetScript('OnHide', function(self)
        if open_menu == self then
            open_menu = nil
        end
        pcall(self.UnregisterEvent, self, 'GLOBAL_MOUSE_DOWN')
        light_anchor(false)
        -- hidden with its tab (still "shown", under a hidden parent): closed, not waiting to show again
        if self:IsShown() then
            self:Hide()
        end
    end)
    owns_popup(anchor, menu)
    return menu
end

-- A dropdown for a choice among several (the design's rule 3: "A choice among several is never a
-- button clicked through in turn"; the upgrade scale, the profession and the posting rules were).
-- list gives the choices, each {value, text, tip}; get the one in force; set(value) takes one.
-- The button shows the chosen one's text; btn:refresh reads it again after something else
-- changed it.
function M.choice_dropdown(parent, width, menu_width, list, get, set)
    local btn = dropdown_button(parent, width)
    btn.tip_anchor = 'ANCHOR_TOP'
    function btn:refresh()
        local now = get()
        for _, choice in ipairs(list()) do
            if choice[1] == now then
                self:SetText(choice[2])
            end
        end
    end
    local menu = drop_menu(btn, menu_width or width, function()
        local items, now = {}, get()
        for _, choice in ipairs(list()) do
            tinsert(items, {text = choice[2], chosen = choice[1] == now, tip = choice[3], on_click = function()
                set(choice[1])
                btn:refresh()
            end})
        end
        return items
    end)
    btn:SetScript('OnClick', function() menu.toggle() end)
    return btn, menu
end

-- Trade Prince (2026-12-02; the owner: "explain to the user where a price is from when they hover, make it clear they
-- can do this by adding a small "?" icon or similar to places with hover explanations"): the mark of what explains
-- itself on mouse over, a question mark in a ring (help.tga, tools/marks.py), HELP_SIZE square, in the note tan at
-- HELP_ALPHA; whole and in the accent while what it marks is under the mouse (mark:light(on)). The Deals tab's side
-- panel puts one after every line and section head that explains itself (help_hover, fold_head).
M.HELP_SIZE = 11
M.HELP_ALPHA = .7
M.HELP_TEXTURE = [[Interface\AddOns\TradePrince\textures\help.tga]]
function M.help_mark(parent)
    local mark = parent:CreateTexture(nil, 'OVERLAY')
    mark:SetTexture(HELP_TEXTURE)
    set_size(mark, HELP_SIZE, HELP_SIZE)
    function mark:light(on)
        vertex_color(self, on and C.accent.text or C.gray)
        self:SetAlpha(on and 1 or HELP_ALPHA)
        self.lit = on and true or nil
    end
    mark:light(false)
    return mark
end

-- A line that explains itself (2026-12-02, the side panel): region takes the mouse; under it the line lights as a
-- table's row does (row_hover) and its help mark (mark, or nil) takes the accent, and the tooltip opens at its left
-- (ANCHOR_LEFT: over the table beside the panel) with what tip() answers, a title and lines as show_hint's; nil, nothing
-- is said and nothing lights. wheel(delta): what a turn of the wheel does over it (the panel scrolls). Whether a frame
-- that takes the mouse passes the wheel on to the scroll frame under it is Unknown on Forever (the panel scrolling with
-- the mouse over a line settles it in game): given the wheel itself, it scrolls either way.
function M.help_hover(region, mark, tip, wheel)
    region:EnableMouse(true)
    local light = row_hover(region)
    region.help_light = light
    region:SetScript('OnEnter', function(self)
        local title, lines = tip()
        if title == nil then
            return
        end
        light:Show()
        if mark then mark:light(true) end
        show_hint(self, title, lines or {}, 'ANCHOR_LEFT')
    end)
    region:SetScript('OnLeave', function()
        light:Hide()
        if mark then mark:light(false) end
        GameTooltip:Hide()
    end)
    if wheel then
        region:EnableMouseWheel(true)
        region:SetScript('OnMouseWheel', function(_, delta) wheel(delta) end)
    end
    return region
end

-- A section's head that folds it (2026-12-02, the side panel; the owner chose every section open at first): the rule and
-- the words of section_head, a chevron before the words (down while open, right while folded), and a help mark after them
-- when the section explains itself (tip). A click on the chevron, the words or the mark calls on_click; what is to the
-- head's right (a note, a link) keeps its own clicks. Returns the head: title, rule, mark (or nil), button (what takes the
-- clicks) and set_folded(folded), which turns the chevron. tip(): the title and lines its mouse over says, as help_hover's;
-- the click is added under them.
M.FOLD_INDENT = 12
function M.fold_head(frame, text, on_click, tip, wheel)
    local title, rule = section_head(frame, text)
    title:ClearAllPoints()
    title:SetPoint('TOPLEFT', FOLD_INDENT, -5)
    local open = chevron(frame, 7, 4)
    open:SetPoint('TOPLEFT', 1, -10)
    local shut = chevron(frame, 4, 7)
    shut:point('right')
    shut:SetPoint('TOPLEFT', 3, -8)
    local mark = tip and help_mark(frame) or nil
    if mark then
        mark:SetPoint('LEFT', title, 'RIGHT', 4, 0)
    end
    local button = CreateFrame('Button', nil, frame)
    button:SetPoint('TOPLEFT', 0, 0)
    button:SetPoint('BOTTOMRIGHT', mark or title, 'BOTTOMRIGHT', 4, -3)
    button:SetHeight(20)
    button:RegisterForClicks('LeftButtonUp')
    button:SetScript('OnClick', function() on_click() end)
    local head = {title = title, rule = rule, mark = mark, button = button, open = open, shut = shut}
    function head:set_folded(folded)
        folded = folded and true or false
        self.folded = folded
        if folded then open:Hide(); shut:Show() else open:Show(); shut:Hide() end
    end
    button:SetScript('OnEnter', function(self)
        if mark then mark:light(true) end
        open:SetColor(C.accent.text())
        shut:SetColor(C.accent.text())
        local words, lines = nil, nil
        if tip then words, lines = tip() end
        show_hint(self, words or text, lines or {}, 'ANCHOR_LEFT')
        add_click_hint(GameTooltip, head.folded and 'Click: show this section' or 'Click: fold this section', words == nil)
        GameTooltip:Show()
    end)
    button:SetScript('OnLeave', function()
        if mark then mark:light(false) end
        open:SetColor(C.label.enabled())
        shut:SetColor(C.label.enabled())
        GameTooltip:Hide()
    end)
    if wheel then
        button:EnableMouseWheel(true)
        button:SetScript('OnMouseWheel', function(_, delta) wheel(delta) end)
    end
    head:set_folded(false)
    return head
end
