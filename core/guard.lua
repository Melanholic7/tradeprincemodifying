select(2, ...) 'tp.core.guard'

local tp = require 'tp'

-- Trade Prince (0.7, items 14 and 15, built in 0.10.0): what stands between a click and the auction house, in one
-- place for every tab. Forever Profiteer holds buying to the player's gold and has a test mode (docs/rivals); new
-- public players have little gold, so nothing here gets in their way until they set it (Settings, Prices, deals and
-- gear: Buying).
--   kept_back     gold a buy never spends (Gold kept back; nothing by default): a buy that would leave less refuses
--   spendable     the gold a buy may spend now: your gold less what is kept back
--   confirm_above a buy whose total is above it asks first, in a popup (Confirm above; off by default)
--   dry_run       every buy, bid, post and cancel stops right before its request and says what it would have sent
--                 (Dry run; off by default)
-- Each is still one real click by the player: these only ever hold a click back, never act on their own.

-- the amount saved under key, when it is one (a positive number of copper), else nil
local function amount(key)
    local value = tp.account_data and tp.account_data[key]
    return type(value) == 'number' and value > 0 and value or nil
end

function M.kept_back()
    return amount('buy_keep_gold') or 0
end

-- (GetMoney: Code, the game's gold on hand, as every buy reads it)
function M.spendable()
    return max(0, (GetMoney() or 0) - kept_back())
end

function M.confirm_above()
    return amount('buy_confirm_above')
end

-- whether a buy of total asks first: over Confirm above, while Confirm before buying is off (with it on every buy asks
-- already, on Confirm: a popup as well would be a third click)
function M.asks_first(total)
    local above = confirm_above()
    return above ~= nil and total > above and not (tp.account_data and tp.account_data.buy_confirm)
end

function M.dry_run_on()
    return tp.account_data ~= nil and tp.account_data.dry_run == true
end

-- the Dry run setting, from its switch: the window's title bar says it while it is on (frame.lua, update_dry_run)
function M.set_dry_run(on)
    tp.account_data.dry_run = on and true or nil
    do (tp.update_dry_run or pass)() end
end

-- The one check, right before a request that buys, bids, posts or cancels (gui/buy_bar.lua's purchases, main.lua's
-- place_bid, the Sell tab's post, the Auctions tab's cancel). With the dry run on it says in chat what would have been
-- sent ("Dry run: would buy 20 × Linen Cloth for 1s 34c. Nothing was sent.") and answers true: the caller then sends
-- nothing, and says so where it was clicked. Off: false, and the request goes as it always did. what: the words after
-- "would", what the click asked for.
function M.dry_run(what)
    if not dry_run_on() then
        return false
    end
    tp.print('Dry run: would ' .. what .. '. Nothing was sent.')
    return true
end
