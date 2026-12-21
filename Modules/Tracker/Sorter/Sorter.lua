---@class Sorter
local Sorter = QuestieLoader:CreateModule("Sorter")

---@class QuestSortDetails
---@field questId QuestId
---@field questCompletePercent number
---@field quest Quest
---@field zoneName string
---@field timedQuest boolean?
---@field distance number?
---@field spawnZone AreaId?
---@field onPlayerContinent boolean?

function Sorter.Sort(questIds, questDetails, questSort, zoneSort, profile)
    local questContext = questSort.prepare and questSort.prepare(questDetails)
    local reverseQuests, reverseZones = profile.trackerQuestSortReversed, profile.trackerZoneSortReversed
    local zoneContext = zoneSort and zoneSort.prepare and zoneSort.prepare(questDetails, reverseZones)
    table.sort(questIds, function(questIdA, questIdB)
        local a, b = questDetails[questIdA], questDetails[questIdB]
        if zoneSort and a.zoneName ~= b.zoneName then
            return zoneSort.compare(a.zoneName, b.zoneName, reverseZones, zoneContext)
        end
        return questSort.compare(a, b, reverseQuests, questContext)
    end)
end
