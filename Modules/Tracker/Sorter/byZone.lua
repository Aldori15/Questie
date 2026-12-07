---@type Sorter
local Sorter = QuestieLoader:ImportModule("Sorter")

--- Orders zones while retaining the quest order inside each zone.
function Sorter.byZone(questIds, questDetails, compareZones)
    local questRanks = {}
    for rank, questId in ipairs(questIds) do
        questRanks[questId] = rank
    end
    table.sort(questIds, function(questIdA, questIdB)
        local zoneA = questDetails[questIdA].zoneName
        local zoneB = questDetails[questIdB].zoneName

        if zoneA == zoneB then
            return questRanks[questIdA] < questRanks[questIdB]
        end
        return compareZones(zoneA, zoneB)
    end)
end
