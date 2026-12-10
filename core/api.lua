select(2, ...) 'tp.core.api'

local info = require 'tp.util.info'
local history = require 'tp.core.history'

-- prices for other addons, in the
-- global TradePrinceAPI. Everything else in Trade Prince stays private to its modules. These names and what
-- they return are a promise to other addons: add new functions, never change or remove these. (Its older names went
-- in 0.9.0, before Trade Prince was published, with nothing of anyone's built on them.)
-- Described for addon authors in README.md. It only works when called: nothing runs per frame.

local api = {}

-- raises when a new function is added, so a caller can check for it
api.version = 1

-- an item link, an item string ("item:2589::::::"), or an item ID (number or digits) as Trade Prince's
-- price key ("2589:0"); nil if it is none of these
local function item_key(item)
    if type(item) == 'number' then
        return item > 0 and floor(item) .. ':0' or nil
    elseif type(item) ~= 'string' then
        return
    elseif strmatch(item, '^%d+$') then
        return item .. ':0'
    elseif strfind(item, 'item:%d') then
        return info.link_price_key(item)
    end
end

local function ready(item)
    local key = item_key(item)
    return key and history.loaded() and key or nil
end

-- The market price of the latest complete look at the item, in copper per item, and how many days
-- ago that look was (0: today). The same price Trade Prince shows as "Value" in tooltips. nil if Trade Prince has no
-- price for it.
function api.GetLatestPrice(item)
    local key = ready(item)
    if not key then return end
    local price, age = history.latest(key)
    if price then
        return price, age
    end
end

-- The usual price over the last days (newer days count more), in copper per item, and how many
-- days ago Trade Prince last saw the item. Trade Prince uses it to find deals. nil if Trade Prince has no price for it.
-- Trade Prince: this stays Trade Prince's own price from the player's scans, as the API has always given it;
-- the Sniper goes by our data's prices first (core/price.lua).
function api.GetUsualPrice(item)
    local key = ready(item)
    if not key then return end
    local price, age = history.value_and_age(key)
    if price then
        return price, age
    end
end

-- Whether the price history has loaded (it loads with the saved variables, at login)
function api.IsReady()
    return history.loaded()
end

_G.TradePrinceAPI = api
