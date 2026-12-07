---@class QuestSort
local QuestSort = QuestieLoader:CreateModule("QuestSort")
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")

local function CompareId(a, b)
    return a.questId < b.questId
end

local function CompareQuestType(a, b)
    local aPriority = QuestieLib.GetQuestTypeSuffixPriority(a.questId)
    local bPriority = QuestieLib.GetQuestTypeSuffixPriority(b.questId)
    if aPriority == bPriority then return CompareId(a, b) end
    return aPriority < bPriority
end

local function CompareAscending(a, b, reversed)
    if reversed then return a > b end
    return a < b
end

local function CompareLevel(a, b, reversed)
    if a.quest.level == b.quest.level then return CompareQuestType(a, b) end
    return CompareAscending(a.quest.level, b.quest.level, reversed)
end

local cachedJourney, cachedJourneyLength, cachedLastEntry
local cachedAcceptOrder = {}

local function GetAcceptOrder()
    local journey = Questie.db.char.journey
    local length = journey and #journey or 0
    local lastEntry = journey and journey[length]
    if journey == cachedJourney and length == cachedJourneyLength and lastEntry == cachedLastEntry then
        return cachedAcceptOrder
    end

    -- Journey positions break ties between quests accepted in the same second.
    local acceptOrder = {}
    for index = 1, length do
        local entry = journey[index]
        if entry.Event == "Quest" and entry.SubType == "Accept" and entry.Quest then
            acceptOrder[entry.Quest] = index
        end
    end
    cachedJourney, cachedJourneyLength, cachedLastEntry = journey, length, lastEntry
    cachedAcceptOrder = acceptOrder
    return acceptOrder
end

local sorts = {
    level = {groupKey = "By Level", compare = CompareLevel},
    complete = {
        groupKey = "By %% Complete",
        compare = function(a, b, reversed)
            local aPercent, bPercent = a.questCompletePercent, b.questCompletePercent
            if aPercent == bPercent then return CompareLevel(a, b, false) end
            return CompareAscending(aPercent, bPercent, not reversed)
        end,
    },
    latest = {
        groupKey = "By Latest",
        prepare = GetAcceptOrder,
        compare = function(a, b, reversed, acceptOrder)
            local aOrder, bOrder = acceptOrder[a.questId] or 0, acceptOrder[b.questId] or 0
            if aOrder == bOrder then return CompareLevel(a, b, false) end
            return CompareAscending(aOrder, bOrder, not reversed)
        end,
    },
    proximity = {
        groupKey = "By Proximity",
        usesProximity = true,
        compare = function(a, b, reversed)
            if a.onPlayerContinent ~= b.onPlayerContinent then
                if reversed then return b.onPlayerContinent end
                return a.onPlayerContinent
            end
            if a.distance ~= b.distance then
                if a.distance == nil then return reversed end
                if b.distance == nil then return not reversed end
                return CompareAscending(a.distance, b.distance, reversed)
            end
            return CompareLevel(a, b, reversed)
        end,
    },
}

local fallback = {compare = CompareId}

function QuestSort.Get(name)
    return sorts[name] or fallback
end
