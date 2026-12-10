select(2, ...) 'tp.core.session'

local tp = require 'tp'

-- Trade Prince: one visit to the auctioneer, two windows (the owner, 2026-11-18: "When I open the
-- auction house both TSM and Trade Prince opens and if I exit out of either they both close, can we
-- make it so either can be kept open without the other?").
--
-- The game has one auction house session per visit; C_AuctionHouse.CloseAuctionHouse ends it, and
-- then every window of every addon closes (AUCTION_HOUSE_CLOSED). Upstream's window asked for that
-- when it closed (frame.lua). Now it does only when no other window is using the session: Blizzard's, shown with the Blizzard UI
-- button. Otherwise it only stops what it runs, as at the end of a visit (scans, the Sniper, the buy
-- bar), and leaves the session to the other window (tp.window_closed). /prince or /penge with nothing
-- after it, at the auction house, opens the window again.
--
-- The other way round, TSM's window closing while Trade Prince's stays, cannot be done. TSM ends the
-- session whenever its window closes, other than through its Switch button (Code: TradeSkillMaster
-- 4.15.8, App/AuctionUI/Core.lua and LibTSMWoW's AuctionHouse.Close). Until 2026-11-19 Trade Prince
-- held that request by putting a function of its own in place of C_AuctionHouse.CloseAuctionHouse.
-- Blizzard's own auction window calls that function when it hides, and keeps it in the game's window
-- layout (Code: Blizzard_AuctionHouseFrame.lua, AuctionHouseFrameMixin:OnHide and
-- UIPanelWindows.AuctionHouseFrame.showFailedFunc), so the end of every visit ran Trade Prince's code
-- inside the game's protected window handling. The next protected action was then blocked and laid at
-- Trade Prince's door (seen in game, 2026-11-18: after buying at the auction house, right-clicking a
-- manual in the bags: "Trade Prince has been blocked from an action only available to the Blizzard
-- UI"). Nothing of the game's is replaced any more; tests/tradeprince_window_test.lua checks it.

-- whether another window is using the session: Blizzard's shown on purpose (TSM's was asked too until
-- 2026-11-25, when Trade Prince stopped reading anything of TSM's)
function M.other_window_open()
    return tp.blizzard_frame_shown() == true
end
