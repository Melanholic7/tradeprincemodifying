select(2, ...) 'tp.core.disenchant'

local tp = require 'tp'
local outcomes = require 'tp.core.outcomes' -- Trade Prince: the one disenchant value (value, below)

local UNCOMMON, RARE, EPIC = 2, 3, 4

local ARMOR = tp.set(
    'INVTYPE_HEAD',
    'INVTYPE_NECK',
    'INVTYPE_SHOULDER',
    'INVTYPE_BODY',
    'INVTYPE_CHEST',
    'INVTYPE_ROBE',
    'INVTYPE_WAIST',
    'INVTYPE_LEGS',
    'INVTYPE_FEET',
    'INVTYPE_WRIST',
    'INVTYPE_HAND',
    'INVTYPE_FINGER',
    'INVTYPE_TRINKET',
    'INVTYPE_CLOAK',
    'INVTYPE_HOLDABLE',
    'INVTYPE_SHIELD',
    'INVTYPE_RELIC'
)

local WEAPON = tp.set(
    'INVTYPE_2HWEAPON',
    'INVTYPE_WEAPONMAINHAND',
    'INVTYPE_WEAPON',
    'INVTYPE_WEAPONOFFHAND',
    'INVTYPE_RANGED',
    'INVTYPE_RANGEDRIGHT',
    'INVTYPE_THROWN'
)

-- Trade Prince (2026-11-23): one disenchant value in the whole addon, worked out in core/outcomes.lua:
-- each material at what buyers pay for it, after the auction house's cut, and nothing when a material
-- that counts has no price. Until then this was each material at the usual price, before the cut,
-- an unpriced one counted as nothing, so the Search tab's disenchant filters and this tooltip line
-- could disagree with the Deals tab about the same item.
function M.value(slot, quality, level)
    local rows = distribution(slot, quality, level)
    if #rows > 0 then
        return outcomes.rows_value(rows)
    end
end

function M.distribution(slot, quality, level)
    if not ARMOR[slot] and not WEAPON[slot] or level == 0 then
        return {}
    end

    local function probability(probability_armor, probability_weapon)
        if ARMOR[slot] then
            return probability_armor
        elseif WEAPON[slot] then
            return probability_weapon
        end
    end

    if quality == UNCOMMON then
        if level <= 15 then
            return {
	            { item_id = 10940, min_quantity = 1, max_quantity = 2, probability = probability(.8, .2) },
	            { item_id = 10938, min_quantity = 1, max_quantity = 2, probability = probability(.2, .8) },
            }
        elseif level <= 20 then
            return {
	            { item_id = 10940, min_quantity = 2, max_quantity = 3, probability = probability(.75, .2) },
	            { item_id = 10939, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 10978, min_quantity = 1, max_quantity = 1, probability = .05 },
            }
        elseif level <= 25 then
            return {
	            { item_id = 10940, min_quantity = 4, max_quantity = 6, probability = probability(.75, .15) },
	            { item_id = 10998, min_quantity = 1, max_quantity = 2, probability = probability(.15, .75) },
	            { item_id = 10978, min_quantity = 1, max_quantity = 1, probability = .10 },
            }
        elseif level <= 30 then
            return {
	            { item_id = 11083, min_quantity = 1, max_quantity = 2, probability = probability(.75, .2) },
	            { item_id = 11082, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 11084, min_quantity = 1, max_quantity = 1, probability = .05 },
			}
        elseif level <= 35 then
            return {
	            { item_id = 11083, min_quantity = 2, max_quantity = 5, probability = probability(.75, .2) },
	            { item_id = 11134, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 11138, min_quantity = 1, max_quantity = 1, probability = .05 },
            }
        elseif level <= 40 then
            return {
	            { item_id = 11137, min_quantity = 1, max_quantity = 2, probability = probability(.75, .2) },
	            { item_id = 11135, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 11139, min_quantity = 1, max_quantity = 1, probability = .05 },
            }
        elseif level <= 45 then
            return {
	            { item_id = 11137, min_quantity = 2, max_quantity = 5, probability = probability(.75, .2) },
	            { item_id = 11174, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 11177, min_quantity = 1, max_quantity = 1, probability = .05 },
            }
        elseif level <= 50 then
            return {
	            { item_id = 11176, min_quantity = 1, max_quantity = 2, probability = probability(.75, .2) },
	            { item_id = 11175, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 11178, min_quantity = 1, max_quantity = 1, probability = .05 },
            }
        elseif level <= 55 then
            return {
	            { item_id = 11176, min_quantity = 2, max_quantity = 5, probability = probability(.75, .22) },
	            { item_id = 16202, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 14343, min_quantity = 1, max_quantity = 1, probability = probability(.05, .03) },
            }
        elseif level <= 60 then
            return {
	            { item_id = 16204, min_quantity = 1, max_quantity = 2, probability = probability(.75, .22) },
	            { item_id = 16203, min_quantity = 1, max_quantity = 2, probability = probability(.2, .75) },
	            { item_id = 14344, min_quantity = 1, max_quantity = 1, probability = probability(.05, .03) },
			}
        else
            return {
	            { item_id = 16204, min_quantity = 2, max_quantity = 5, probability = probability(.75, .22) },
	            { item_id = 16203, min_quantity = 2, max_quantity = 3, probability = probability(.2, .75) },
	            { item_id = 14344, min_quantity = 1, max_quantity = 1, probability = probability(.05, .03) },
			}
        end
    elseif quality == RARE then
        if level <= 25 then
            return {{ item_id = 10978, min_quantity = 1, max_quantity = 1, probability = 1 }}
        elseif level <= 30 then
            return {{ item_id = 11084, min_quantity = 1, max_quantity = 1, probability = 1 }}
        elseif level <= 35 then
            return {{ item_id = 11138, min_quantity = 1, max_quantity = 1, probability = 1 }}
        elseif level <= 40 then
            return {{ item_id = 11139, min_quantity = 1, max_quantity = 1, probability = 1 }}
        elseif level <= 45 then
            return {{ item_id = 11177, min_quantity = 1, max_quantity = 1, probability = 1 }}
        elseif level <= 50 then
            return {{ item_id = 11178, min_quantity = 1, max_quantity = 1, probability = 1 }}
        elseif level <= 55 then
            return {{ item_id = 14343, min_quantity = 1, max_quantity = 1, probability = 1 }}
        elseif level <= 60 then
            return {{ item_id = 14344, min_quantity = 1, max_quantity = 1, probability = .995}, { item_id = 20725, min_quantity = 1, max_quantity = 1, probability = .005 }}
        else
            return {{ item_id = 14344, min_quantity = 1, max_quantity = 1, probability = .995}, { item_id = 20725, min_quantity = 1, max_quantity = 1, probability = .005 }}
        end
    elseif quality == EPIC then
        if level <= 45 then
            return {{ item_id = 11177, min_quantity = 2, max_quantity = 4, probability = 1 }}
        elseif level <= 50 then
            return {{ item_id = 11178, min_quantity = 2, max_quantity = 4, probability = 1 }}
        elseif level <= 55 then
            return {{ item_id = 14343, min_quantity = 2, max_quantity = 4, probability = 1 }}
        elseif level <= 60 then
            return {{ item_id = 20725, min_quantity = 1, max_quantity = 1, probability = 1 }}
        else
            return {{ item_id = 20725, min_quantity = 1, max_quantity = 2, probability = 1 }}
        end
    end
    return {}
end