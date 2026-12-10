select(2, ...) 'tp'

-- a color object: called with text it colors the text, called without it gives its numbers
local function C(r, g, b, a)
	local mt = { __metatable = false, __newindex = pass }
	function mt:__call(text)
		if text then
			return format('|c%02X%02X%02X%02X', a, r, g, b) .. text .. FONT_COLOR_CODE_CLOSE
		else
			return r/255, g/255, b/255, a
		end
	end
	function mt:__concat(text)
		return format('|c%02X%02X%02X%02X', a, r, g, b) .. text
	end
	return setmetatable({}, mt)
end

-- Trade Prince: one look, made to sit among DaylightUI's windows (the owner, 2026-11-30: "make it match
-- seamlessly with DaylightUI ... I like their UI and design and want Trade Prince to mesh with it"; the direction:
-- .impeccable/surfaces/tradeprince-frame-lua.md). With DaylightUI loaded its own text colors and accent are read from
-- its public API (DaylightUI.API, its API.md: "for addons that want to look like Daylight UI"), once, as this file
-- loads (DaylightUI loads first: the TOC's OptionalDeps); a change of them shows after a /reload. Without it, these
-- are its defaults, measured in its files on 2026-11-30 (values only: none of its code, art or text): warm dark glass
-- (#141417 at 85%, the Background setting's default), cards #1B1B1F edged #2A2A30, controls #222227; words "warm,
-- never a neutral gray": white for values, #F2EEE6 for sentences and rows, tan #C2B59E for labels, #8C8273 for what
-- cannot be used; #8CD98C done or made, #F2B852 caution, #ED5C4D lost; hairlines white at 6%. The accent is the
-- player's: DaylightUI's, else the player's class color (DaylightUI's default), a quarter of the way to white so a
-- dark one still reads on the glass. A note (what a line adds) is a tan between the label's and the off one's.
-- The role names are the ones every file has always used; only what they point at changed.
function M.DaylightAPI()
    local dui = rawget(_G, 'DaylightUI')
    local api = type(dui) == 'table' and dui.API
    return type(api) == 'table' and api or nil
end
-- {r, g, b} (0 to 1) from DaylightUI's API, or nil: a call that fails or answers anything else is not taken
function M.from_daylight(read)
    local api = DaylightAPI()
    if not api or type(api[read]) ~= 'function' then
        return
    end
    local ok, r, g, b = pcall(api[read])
    if ok and type(r) == 'table' then
        return r
    elseif ok and type(r) == 'number' and type(g) == 'number' and type(b) == 'number' then
        return {r, g, b}
    end
end
-- {r, g, b} from 0 to 1 as the palette's {r, g, b, 1} from 0 to 255; nil unless all three are numbers
local function bytes(c)
    if type(c) == 'table' and type(c[1]) == 'number' and type(c[2]) == 'number' and type(c[3]) == 'number' then
        return {round(bounded(0, 1, c[1]) * 255), round(bounded(0, 1, c[2]) * 255), round(bounded(0, 1, c[3]) * 255), 1}
    end
end
-- DaylightUI's text colors by role, each {r, g, b} 0 to 1, when it answers
local daylight_ink = from_daylight('Colors')
local function ink(role, fallback)
    return bytes(type(daylight_ink) == 'table' and daylight_ink[role]) or fallback
end
-- the player's class color, softened toward white (nil while the game does not say the class)
function M.class_accent()
    local _, class
    if UnitClass then
        _, class = UnitClass('player') -- (not `UnitClass and UnitClass(...)`: `and` keeps the first value alone)
    end
    local colors = rawget(_G, 'RAID_CLASS_COLORS')
    local c = class and type(colors) == 'table' and colors[class]
    if type(c) ~= 'table' or type(c.r) ~= 'number' then
        return
    end
    return bytes{c.r + (1 - c.r) * .25, c.g + (1 - c.g) * .25, c.b + (1 - c.b) * .25}
end
function M.daylight_accent()
    return bytes(from_daylight('Accent'))
end
local GROUND = {20, 20, 23, 1}      -- #141417, the window's glass
local SURFACE = {27, 27, 31, 1}     -- #1B1B1F, a card or panel
local RAISED = {34, 34, 39, 1}      -- #222227, a control
local LIFTED = {44, 44, 50, 1}      -- #2C2C32, a control under the mouse, a switch's track
local HAIRLINE = {42, 42, 48, 1}    -- #2A2A30, a card's or a control's edge
local OUTLINE = {6, 6, 7, 1}        -- #060607, a button's and the shell's outline
local BAND = {26, 23, 17, 1}        -- #1A1711, the shell's warm band
local BAND_LIT = {51, 47, 36, 1}    -- #332F24, its lit top line
local BUTTON = {28, 26, 22, 1}      -- #1C1A16, a button's fill
local MAIN = {43, 38, 27, 1}        -- #2B261B, the main action's brighter band
local VALUE = ink('VALUE', {255, 255, 255, 1})
local TEXT = ink('TEXT', {242, 238, 230, 1})      -- #F2EEE6
local LABEL = ink('LABEL', {194, 181, 158, 1})    -- #C2B59E, tan
local DIM = ink('OFF', {140, 130, 115, 1})        -- #8C8273, what cannot be used, or is gone
-- a note: between the label's tan and the off color, two parts to one (#A79C88 with DaylightUI's defaults)
local NOTE = {round((2 * LABEL[1] + DIM[1]) / 3), round((2 * LABEL[2] + DIM[2]) / 3), round((2 * LABEL[3] + DIM[3]) / 3), 1}
local ACCENT = daylight_accent() or class_accent() or {184, 179, 168, 1} -- (DaylightUI's own warm gray, #B8B3A8)
local MADE = ink('GOOD', {140, 217, 140, 1})      -- #8CD98C
local LOST = ink('BAD', {237, 92, 77, 1})         -- #ED5C4D
local CAUTION = ink('WARN', {242, 184, 82, 1})    -- #F2B852
local function accent(alpha) return {ACCENT[1], ACCENT[2], ACCENT[3], alpha} end
local function white(alpha) return {255, 255, 255, alpha} end
-- the words on an accent fill: the ground's dark on a light accent, white on a dark one
local function on_accent()
    local lum = .2126 * ACCENT[1] + .7152 * ACCENT[2] + .0722 * ACCENT[3]
    return lum > 140 and GROUND or {255, 255, 255, 1}
end

local PALETTE = {
	text = {enabled = TEXT, disabled = NOTE},
	label = {enabled = LABEL, disabled = DIM},
	-- a value (a figure's, an amount that matters): white, a step over the sentences' warm white
	value = VALUE,
	-- the window's glass (translucent by the Background setting, 85% by default) and its rules (white at 6%)
	window = {background = GROUND, border = white(.06)},
	panel = {background = SURFACE, border = HAIRLINE},
	-- a rule across: under a header, a table's titles, above the foot
	rule = white(.06),
	-- the window's shell (gui.window, drawn just outside it when DaylightUI does not dress it): a black outline, a
	-- warm band lit along its top, a soft shadow
	shell = {outline = OUTLINE, band = BAND, lit = BAND_LIT, shadow = {0, 0, 0, .35}},
	-- a box that draws nothing of its own (a button paints its look over it, gui.LOOKS)
	content = {background = {0, 0, 0, 0}, border = {0, 0, 0, 0}},
	-- what is typed in and what is chosen from (inputs, dropdowns, check squares): a control's edge, lighter
	-- under the mouse (hover), the accent's while it has the keyboard or its menu is open (focus)
	-- (its edge DaylightUI's lit card edge, so a box is found on a dark panel: the lesson of the Filter Builder)
	input = {background = RAISED, border = {55, 55, 62, 1}, hover = accent(.5), focus = ACCENT},
	header = {text = LABEL},
	-- on: the words on an accent fill (the primary button's), the ground's dark (8.6:1)
	-- (flood: a picked chip of a row of choices, DaylightUI's filter chips; its words on: the ground's dark or white)
	accent = {background = ACCENT, text = ACCENT, on = on_accent(), flood = accent(.9)},
	-- a button: its fill and edge, the chosen one of a row (a segment that is lit, a toggle that is on),
	-- under the mouse a lift of white over whatever it is, while pressed a shade under its words, and its
	-- words while it cannot be used
	-- (DaylightUI's: a dark, warm fill in a black outline with a warm light along its top; the main action of an
	-- area a brighter band with green words, never the accent's fill; under the mouse the edge in the accent)
	button = {fill = BUTTON, border = OUTLINE, chosen = LIFTED, lift = white(.04), pressed = {0, 0, 0, .35}, off = DIM,
		main = MAIN, light = {255, 240, 214, .08}, edge = ACCENT, main_text = MADE},
	-- Trade Prince (2026-12-01, the owner, of the mockup's option D: "more colors on the buttons you can press"; their
	-- screenshot of a tab bar of teal, gold and painted icons, "a bit overtuned", toned down): the crown's gold, the
	-- title bar's teal band, a hue for each tab's mark, and the buttons by what they do. Not DaylightUI's: its text
	-- colors and accent stay where they were (the sorted column, a picked row, focus, a hover's edge).
	-- crown: the open tab's words (text) and underline (line), its glow (glow), a picked segment (fill, its words on),
	-- the light along a colored button's top (light), the title bar's rules (rule over it, rule_soft under it)
	crown = {text = {235, 212, 155, 1}, line = {217, 184, 101, 1}, glow = {226, 201, 138, .12}, fill = {217, 192, 138, 1},
		on = GROUND, light = {226, 201, 138, .35}, rule = {201, 164, 92, .45}, rule_soft = {201, 164, 92, .22},
		-- the main window's gold frame (gui.gold_frame), as the crest's own: a dark edge, the gold, a dark line inside
		frame = {217, 184, 101, 1}, frame_edge = {92, 68, 26, 1}, frame_inside = {33, 25, 10, .9}},
	-- the title bar's band: a dark teal at the left, fading out (gui.title_bar, fade-across.tga)
	band = {28, 72, 66, .75},
	-- a button by what it does (gui.set_tone): go, the next step of an area (the primary look: Search, Start, Post,
	-- Buy); read, what reads the auction house (Full scan); undo, what takes back (Cancel undercut, Cancel selected);
	-- up, Find upgrades. A fill, its edge, its words; each 7:1 or more against its fill.
	tone = {
		go = {fill = {31, 55, 38, 1}, edge = {58, 102, 71, 1}, text = {180, 234, 180, 1}},
		read = {fill = {28, 49, 53, 1}, edge = {52, 91, 97, 1}, text = {168, 220, 226, 1}},
		undo = {fill = {53, 33, 31, 1}, edge = {97, 58, 52, 1}, text = {242, 176, 164, 1}},
		up = {fill = {51, 36, 74, 1}, edge = {95, 68, 136, 1}, text = {234, 220, 255, 1}},
	},
	-- each tab's mark (gui.tabs, tab-*.tga): its own hue, the words beside it as every tab's
	tab = {search = {140, 196, 230, 1}, deals = {134, 209, 173, 1}, sell = {232, 188, 116, 1}, auctions = {212, 165, 116, 1},
		bids = {179, 166, 234, 1}, results = {224, 151, 138, 1}, professions = {226, 203, 132, 1}},
	-- Find upgrades' mark: the shield violet, the arrow up the crown's gold (upgrade-*.tga)
	upgrade = {shield = {199, 166, 242, 1}, arrow = {235, 212, 155, 1}},
	-- the Professions tab's three routes, each its mark's hue (2026-12-02, the owner: "a coin for the cheapest route, a
	-- scale for the balanced route and a bunny or lighting for the fastest route ... We should bring in some flavor to
	-- the UI"; route-*.tga): the coin a soft gold, the scale the title bar's teal lit, the bolt a pale electric blue
	route = {cheapest = {232, 200, 112, 1}, balanced = {128, 204, 190, 1}, fastest = {150, 186, 245, 1}},
	-- a route's steps, each its mark's hue (0.10, item 22: "Learn and Make looked alike"; step-*.tga): a rank trained
	-- the tan of labels lit, a recipe learned a pale violet (a page), a craft made the anvil's warm gold
	step = {train = {214, 190, 150, 1}, learn = {186, 170, 240, 1}, make = {236, 196, 120, 1}},
	-- a table's rows: the picked one (gui.row_selection, with a 2px accent bar) white at 8% with the accent at 16%
	-- over it, as one fill (picked: the two laid on each other, worked out once); selected, the accent's 16% alone (the
	-- search's suggestions); the one under the mouse a lift of white
	selected = accent(.16),
	picked = (function()
		local alpha = 1 - (1 - .08) * (1 - .16)
		local function mix(c) return round((c * .16 + 255 * .08 * (1 - .16)) / alpha) end
		return {mix(ACCENT[1]), mix(ACCENT[2]), mix(ACCENT[3]), alpha}
	end)(),
	hover = white(.06),
	-- a row as its record comes in (gui.row_arrival: a new Good deal on the Deals tab): the accent, a little
	-- over the selection's, faded out by the game
	arrival = accent(.25),
	-- a scroll bar: a thin track, its thumb, the thumb under the mouse
	scrollbar = white(.22),
	scroll = {track = white(.04), thumb = white(.22), lit = white(.38)},
	-- the charts (gui/chart.lua): the bars a neutral gray, the lit ones lighter, the line the accent, a level
	-- across in white dashes, the mouse's mark a white rule; no fill under them (the panel's own)
	-- Two houses on one chart (the Deals tab's side panel, 2026-12-02): the normal house in blue (here until 0.10.1), Blackwater in an amber gold,
	-- fixed, not the accent, so every player's class color leaves them apart; checked with the dataviz skill's
	-- validator on the card (#1B1B1F): both in its lightness band with chroma, 24.6 apart for the color-blind
	-- (protan), 25.8 for full sight. Marks only: the words beside them stay in the inks.
	chart = {bar = {74, 68, 58, 1}, bar_lit = LABEL, line = ACCENT, level = white(.35), mark = white(.4), back = {0, 0, 0, 0},
		normal = {76, 155, 224, 1}, neutral = {194, 139, 34, 1}},
	-- the scan bar at the foot (gui.status_bar): a thin bar under its words, its track a hairline's tone, the
	-- read so far in the label gray, a search's other queries (the buffer) in a control's edge between.
	-- (2026-11-26: a box until then, a darker gray fill under white words over it, and an idle alpha of 0)
	status = {track = HAIRLINE, buffer = LIFTED, loading = LABEL},
	-- the game's tooltip (GameTooltip, its own dark box): a line's words white, and the warm gray of a note
	-- and of the lines that say what the clicks do (gui.note, gui.add_click_hint; written as numbers in
	-- gui/core.lua, gui/auction_listing.lua and gui/buy_bar.lua until 2026-11-26, two grays)
	-- (DaylightUI's tooltips: white words, tan notes, the clicks in the accent at 80%)
	tip = {text = {255, 255, 255, 1}, note = LABEL, hint = accent(.8)},
	-- the pill under a bag row's name (gui/item_listing.lua, PILLS): one quiet tag for every kind, a hairline's
	-- fill with its words in the label gray; its word says the way (Blackwater, Vendor, Disenchant, Keep) or
	-- the price ("82% above usual"). (2026-11-26, the second critique's issue 4: six fills and six hues, the
	-- Vendor one's #FFDB73 beside the accent, and the Deals tab's Type words in them; the Meaning-Only Rule
	-- keeps a hue for money, a verdict or caution.)
	pill = {fill = HAIRLINE, text = LABEL},
	-- the coins of an amount written without the coin icons (util/money.lua): the letters g, s and c where an
	-- amount is text (GOLD_TEXT and its like), and the digits of each coin in a tooltip line (to_string2),
	-- its "0" in the tooltip's gray. One set for both since 2026-11-26 (written as numbers in util/money.lua
	-- until then, the digits in a second, darker set: copper #C8602C, silver #E6E6E6, gold #FFD100).
	coin = {gold = {255, 215, 10, 1}, silver = {199, 199, 207, 1}, copper = {237, 165, 95, 1}},
	-- money coming to the player (green) and going out (red)
	positive = MADE,
	negative = LOST,
	-- (a value in a chat line: /prince's settings, core/slash.lua; never in the window)
	blue = {113, 213, 255, 1},
	green = MADE,
	orange = CAUTION,
	red = LOST,
	-- far below the player's level (the Req column, 0.7), and what is gone
	trivial = DIM,
	gray = NOTE,
	-- upstream's own tooltip lines (core/tooltip.lua), off by default: in the game's tooltip, as they were
	tooltip = {
		value = {255, 255, 154, 1},
		merchant = {204, 127, 25, 1},
		disenchant = {
			value = {25, 153, 153, 1},
			distribution = {204, 204, 51, 1},
			source = {178, 178, 178, 1},
		}
	},
	gold = {255, 255, 154, 1},
}

-- Trade Prince (the owner, 2026-11-25: the Deals tab's Margin, "everything above 100% is green, 50% is
-- yellow / orange and then we gradient towards red at 0% or below", and the Trust number the same): a
-- share from 0 to 1 as a color, red at 0 and under, the caution orange at .5, green at 1 and over, and
-- in a line between (the palette's three, since 2026-11-26). r, g, b from 0 to 1, for a font string's
-- SetTextColor (no string made: the Deals table draws it for every row it shows).
local SCALE_LOW, SCALE_MID, SCALE_HIGH = PALETTE.red, PALETTE.orange, PALETTE.green
function M.scale_color(share)
    share = type(share) == 'number' and share == share and min(1, max(0, share)) or 0
    local a, b, t = SCALE_LOW, SCALE_MID, share * 2
    if share > .5 then
        a, b, t = SCALE_MID, SCALE_HIGH, share * 2 - 1
    end
    return (a[1] + (b[1] - a[1]) * t) / 255, (a[2] + (b[2] - a[2]) * t) / 255, (a[3] + (b[3] - a[3]) * t) / 255
end

-- an item quality's color, the game's own (ITEM_QUALITY_COLORS: r, g, b and hex), or nil where it has none
function M.quality_color(quality)
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
    return type(color) == 'table' and color or nil
end

-- an item's name in its quality color (quality colors on item names and icon rings only); the name as it is where
-- the game has no color for it
function M.quality_text(name, quality)
    local color = quality_color(quality)
    return color and color.hex and color.hex .. name .. FONT_COLOR_CODE_CLOSE or name
end

-- a color is a list of numbers; anything else is a group of names
local function build(spec)
	local group = {}
	for name, value in pairs(spec) do
		if type(value[1]) == 'number' then
			group[name] = C(value[1], value[2], value[3], value[4])
		else
			group[name] = immutable-build(value)
		end
	end
	return group
end

M.color = immutable-build(PALETTE)
