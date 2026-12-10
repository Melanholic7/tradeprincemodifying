select(2, ...) 'tp.core.disenchant_log'

local tp = require 'tp'
local disenchant = require 'tp.core.disenchant'
local results = require 'tp.core.results'

-- Trade Prince (2026-11-23, step 0 of the 0.3 plan): what each of the player's disenchants gave.
-- The chances Trade Prince works disenchant values out with (core/disenchant.lua) are upstream's, from
-- Classic; whether Forever's are the same is Unknown. Before a disenchant value decides a deal,
-- this log checks them against what disenchanting really gave (report, below; core/outcomes.lua goes by it).
--
-- How a disenchant is told (Code: Forever's interface source, build 71037; the order of the events
-- in game is Unknown until checked):
--   UNIT_SPELLCAST_SENT for the player's Disenchant: the item is the one the game locks in the bags
--     for the cast (C_Container.GetContainerItemInfo, isLocked), else the cast's target, a name
--   UNIT_SPELLCAST_SUCCEEDED for it: the cast went through
--   LOOT_READY soon after: the loot window's items are the materials (GetNumLootItems,
--     GetLootSlotLink, GetLootSlotInfo, as Forever's own LootFrame.lua reads them)
-- Nothing is done to the item, the cast or the loot: they are only read.
--
-- One line per disenchant, account-wide (disenchanting is the same on every realm):
--   "time;item_id;item_level;quality;equip_loc;id:count,id:count"
-- The cast is Disenchant by Classic's spell ID, else by its name (another rank): Outside, Classic's spell
-- data; Unknown on Forever until seen in game. (Until 0.6.2 the Farm window's loot log told the cast.)
DISENCHANT_SPELL = 13262
LOG_MAX = 1000
-- how long after the cast the loot still counts as its result
WINDOW = 10

local pending -- {link, name, sent, done}: the disenchant under way

local function secret(value)
    return issecretvalue and issecretvalue(value)
end

-- the item the game locked in the bags for the cast, as a link
local function locked_item()
    if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then
        return
    end
    for bag = 0, 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if type(info) == 'table' and info.isLocked and type(info.hyperlink) == 'string' then
                return info.hyperlink
            end
        end
    end
end

local function readable(value)
    if not secret(value) then
        return value
    end
end

-- whether a spell is Disenchant: its ID, else its name in the player's language
local disenchant_name
function M.is_disenchant(spell_id)
    if spell_id == DISENCHANT_SPELL then
        return true
    end
    if not (C_Spell and C_Spell.GetSpellName) then
        return false
    end
    disenchant_name = disenchant_name or readable(C_Spell.GetSpellName(DISENCHANT_SPELL))
    local name = readable(C_Spell.GetSpellName(spell_id))
    return type(name) == 'string' and name == disenchant_name
end

local function disenchanting(unit, spell_id)
    return not secret(unit) and unit == 'player' and not secret(spell_id) and type(spell_id) == 'number' and is_disenchant(spell_id)
end

function M.on_sent(unit, target, _, spell_id)
    if not disenchanting(unit, spell_id) then
        return
    end
    local name = not secret(target) and type(target) == 'string' and target ~= '' and target or nil
    pending = {link = locked_item(), name = name, sent = GetTime()}
end

function M.on_succeeded(unit, _, spell_id)
    if pending and GetTime() - pending.sent <= WINDOW and disenchanting(unit, spell_id) then
        pending.done = GetTime()
    end
end

-- the materials in the loot window: "id:count" each, or nil when one cannot be read
local function materials()
    local parts = {}
    for i = 1, (GetNumLootItems and GetNumLootItems() or 0) do
        local link = GetLootSlotLink(i)
        local _, _, quantity = GetLootSlotInfo(i)
        local id = type(link) == 'string' and tonumber(strmatch(link, 'item:(%d+)'))
        if not id or secret(quantity) then
            return
        end
        tinsert(parts, id .. ':' .. (tonumber(quantity) or 1))
    end
    return #parts > 0 and table.concat(parts, ',') or nil
end

function M.on_loot_ready()
    local cast = pending
    if not (cast and cast.done and GetTime() - cast.done <= WINDOW) then
        return
    end
    pending = nil
    local mats = materials()
    local item = cast.link or cast.name
    local _, link, quality, level, _, _, _, _, equip_loc = GetItemInfo(item or '')
    link = cast.link or link
    local id = type(link) == 'string' and tonumber(strmatch(link, 'item:(%d+)'))
    if not (mats and id and quality and level) then
        return -- the item or its loot could not be told: nothing is written rather than a guess
    end
    local data = tp.account_data
    data.disenchant_log = data.disenchant_log or {}
    results.append(data.disenchant_log, format('%d;%d;%d;%d;%s;%s', time(), id, level, quality, equip_loc or '', mats), LOG_MAX)
end

function tp.event.LOADED()
    tp.event_listener('UNIT_SPELLCAST_SENT', function(...) on_sent(...) end)
    tp.event_listener('UNIT_SPELLCAST_SUCCEEDED', function(...) on_succeeded(...) end)
    tp.event_listener('LOOT_READY', function() on_loot_ready() end)
end

-- the log read back: {time, item_id, level, quality, slot, materials = {[id] = count}}
function M.entries(log)
    local out = {}
    for _, line in ipairs(log or empty) do
        local t, id, level, quality, slot, mats = strmatch(line, '^(%d+);(%d+);(%d+);(%d+);([^;]*);(.*)$')
        if t then
            local entry = {time = tonumber(t), item_id = tonumber(id), level = tonumber(level), quality = tonumber(quality), slot = slot, materials = {}}
            for mat, count in string.gmatch(mats, '(%d+):(%d+)') do
                entry.materials[tonumber(mat)] = (entry.materials[tonumber(mat)] or 0) + tonumber(count)
            end
            tinsert(out, entry)
        end
    end
    return out
end

-- the key of a group of the table: its materials and their chances (outcomes.lua looks groups up by it)
function M.group_key(rows)
    local key = {}
    for _, row in ipairs(rows) do
        tinsert(key, row.item_id .. '@' .. row.probability)
    end
    return table.concat(key, ',')
end

-- The log against the table: per group of the table (the same materials and chances), how many
-- disenchants, how often each material came against the table's chance, and its average count
-- against the table's range. A group is the table's own list of outcomes for an item, so items that
-- share it are counted together.
function M.report(log)
    local groups, order = {}, {}
    for _, entry in ipairs(entries(log)) do
        local table_rows = disenchant.distribution(entry.slot, entry.quality, entry.level)
        if #table_rows > 0 then
            local key = group_key(table_rows)
            local group = groups[key]
            if not group then
                group = {key = key, rows = table_rows, count = 0, got = {}, units = {}, level = entry.level, quality = entry.quality}
                groups[key] = group
                tinsert(order, group)
            end
            group.count = group.count + 1
            for id, count in pairs(entry.materials) do
                group.got[id] = (group.got[id] or 0) + 1
                group.units[id] = (group.units[id] or 0) + count
            end
        end
    end
    local out = {}
    for _, group in ipairs(order) do
        local lines = {}
        for _, row in ipairs(group.rows) do
            local got = group.got[row.item_id] or 0
            tinsert(lines, {item_id = row.item_id, chance = row.probability, seen = got / group.count,
                min = row.min_quantity, max = row.max_quantity, average = got > 0 and group.units[row.item_id] / got or nil})
        end
        tinsert(out, {key = group.key, count = group.count, level = group.level, quality = group.quality, materials = lines})
    end
    return out
end
