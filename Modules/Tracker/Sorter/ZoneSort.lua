---@class ZoneSort
local ZoneSort = QuestieLoader:CreateModule("ZoneSort")

local function GetZoneLevels(questDetails, reversed)
    local levels = {}
    local pick = reversed and math.max or math.min
    for _, details in pairs(questDetails) do
        local name, level = details.zoneName, details.quest.level
        levels[name] = levels[name] and pick(levels[name], level) or level
    end
    return levels
end

local function GetZoneDistances(questDetails)
    local distances = {}
    for _, details in pairs(questDetails) do
        if details.spawnZone and details.distance then
            local name = details.zoneName
            distances[name] = math.min(distances[name] or math.huge, details.distance)
        end
    end
    return distances
end

local function CompareZoneValues(a, b, reversed, values)
    local first, second = values[a], values[b]
    if first == second then return a < b end
    if not first then return false end
    if not second then return true end
    if reversed then return first > second end
    return first < second
end

local sorts = {
    alphabetical = {
        compare = function(a, b, reversed)
            if reversed then return a > b end
            return a < b
        end,
    },
    level = {
        prepare = GetZoneLevels,
        compare = CompareZoneValues,
    },
    proximity = {
        usesProximity = true,
        prepare = GetZoneDistances,
        compare = CompareZoneValues,
    },
}

function ZoneSort.Get(name)
    return sorts[name]
end
