select(2, ...) 'tp.brand'

local tp = require 'tp'
local gui = require 'tp.gui'

-- Trade Prince: the name, its mark and the wordmark. The look is one (DaylightUI's since 2026-11-30): its colors
-- are color.lua's, its fonts and widgets gui/core.lua's, and CLAUDE.md (the look) says how every view uses them.

M.NAME = 'Trade Prince'
-- the addon's folder: what the game knows it by (its metadata, memory use, ADDON_LOADED)
M.FOLDER = 'TradePrince'

-- The name at the left of the window's title bar, after its mark, in plain white words (the accent is for the one
-- primary action, the open tab, focus and selection; it was in the game's gold until 2026-11-26)
function M.wordmark()
    return tp.color.value(NAME)
end

-- The mark before the name (2026-11-30, the owner: "make the logo / name in the top left more interesting instead of
-- just plain text"; of three drawn for them in the window, a crown, a crown on a tile in the accent and this one, they
-- chose this one): a coin with a crown cut out of it, the trade and the prince in one, in the coin's own gold, as the
-- coins of every amount, so it stays clear of the accent the open tab beside it wears. Our own art, drawn by
-- tools/marks.py; its colored copy, icon.tga, is the TOC's IconTexture (the AddOns list, the addon compartment).
-- gui.title_bar puts it before every title bar's name, the settings page before its own.
M.MARK = [[Interface\AddOns\TradePrince\textures\crown-coin.tga]]
-- the same coin in its own gold: the TOC's IconTexture and the minimap button (main.lua)
M.ICON = [[Interface\AddOns\TradePrince\textures\icon.tga]]
M.MARK_SIZE = 18
function M.mark(parent)
    local mark = parent:CreateTexture(nil, 'ARTWORK')
    mark:SetTexture(MARK)
    mark:SetSize(MARK_SIZE, MARK_SIZE)
    gui.vertex_color(mark, tp.color.coin.gold)
    return mark
end

-- The crest (2026-12-01, the owner: "replace the entire Trade Prince logo and name with a single rounded icon of the
-- attached logo instead ... make it extend a bit beyond the border of the header, so it doesn't cover the start
-- button but just extends a bit upwards"): the owner's picture, rounded, at the left of the main window's title bar in
-- place of the mark and the name (gui.title_bar), CREST_RISE over the window's top, its middle about on the window's
-- edge; its foot CREST_MARGIN over the line under the title bar (the owner, the same day: "there should be some margin
-- between the bottom of the header and the bottom of the crest ... that makes it look squeezed in"; it was 58 square,
-- 24 over the top, its foot 4 under that line). Made by tools/crest.py from tools/art/crest.webp. The name is its mouse
-- over. Other windows' title bars (the mailbox panel) keep the mark.
M.CREST = [[Interface\AddOns\TradePrince\textures\crest.tga]]
M.CREST_SIZE = 54
M.CREST_RISE = 28
M.CREST_MARGIN = 4

-- the wordmark's font: the one font, at the title size (the game's title font, Friz Quadrata, until
-- 2026-11-26)
function M.wordmark_font(label, size)
    gui.set_words_font(label, size or gui.font_size.large)
end

-- The version at the bottom right, so the build in the game can be told at a glance: "v0.6.0".
function M.footer()
    local get = C_AddOns and C_AddOns.GetAddOnMetadata
    local version = get and get(FOLDER, 'Version')
    return type(version) == 'string' and version ~= '' and 'v' .. version or NAME
end
