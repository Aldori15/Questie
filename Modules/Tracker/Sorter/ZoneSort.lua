---@class ZoneSort
local ZoneSort = QuestieLoader:CreateModule("ZoneSort")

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

local sorts = {
    alphabetical = {
        compare = function(a, b, reversed)
            if reversed then return a > b end
            return a < b
        end,
    },
    proximity = {
        usesProximity = true,
        prepare = GetZoneDistances,
        compare = function(a, b, reversed, distances)
            local aDistance, bDistance = distances[a], distances[b]
            if aDistance == bDistance then return a < b end
            if not aDistance then return false end
            if not bDistance then return true end
            if reversed then return aDistance > bDistance end
            return aDistance < bDistance
        end,
    },
}

function ZoneSort.Get(name)
    return sorts[name]
end
