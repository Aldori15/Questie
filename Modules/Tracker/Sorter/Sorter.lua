---@class Sorter
local Sorter = QuestieLoader:CreateModule("Sorter")

---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")

---@class QuestSortDetails
---@field questCompletePercent number
---@field quest Quest
---@field zoneName string

---@param questIdA QuestId
---@param questIdB QuestId
---@return boolean
function Sorter.CompareBySuffix(questIdA, questIdB)
    local suffixPrioA = QuestieLib.GetQuestTypeSuffixPriority(questIdA)
    local suffixPrioB = QuestieLib.GetQuestTypeSuffixPriority(questIdB)
    if suffixPrioA == suffixPrioB then
        return questIdA < questIdB
    end
    return suffixPrioA < suffixPrioB
end

---@param questIdA QuestId
---@param questLevelA number
---@param questIdB QuestId
---@param questLevelB number
---@return boolean
function Sorter.CompareByQuestLevelAndType(questIdA, questLevelA, questIdB, questLevelB)
    if questLevelA == questLevelB then
        return Sorter.CompareBySuffix(questIdA, questIdB)
    end
    return questLevelA < questLevelB
end

--- Quests without a recorded acceptance count as oldest in either direction.
---@param questIds QuestId[]
---@param questDetails table<QuestId, QuestSortDetails>
---@param acceptOrder table<QuestId, number>
---@param reversed boolean
function Sorter.byAcceptOrder(questIds, questDetails, acceptOrder, reversed)
    table.sort(questIds, function(questIdA, questIdB)
        local orderA = acceptOrder[questIdA] or 0
        local orderB = acceptOrder[questIdB] or 0
        if orderA == orderB then
            return Sorter.CompareByQuestLevelAndType(questIdA, questDetails[questIdA].quest.level,
                questIdB, questDetails[questIdB].quest.level)
        end
        if reversed then
            return orderA < orderB
        end
        return orderA > orderB
    end)
end
