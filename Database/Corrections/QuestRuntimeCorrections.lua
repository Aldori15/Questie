---@class QuestRuntimeCorrections
local QuestRuntimeCorrections = QuestieLoader:CreateModule("QuestRuntimeCorrections")

local QuestieDB = QuestieLoader:ImportModule("QuestieDB")

QuestRuntimeCorrections.questTooltipHints = {
    [6681] = "Speak to the npc and select \"<Take the letter>\", then read the letter to start the quest.",
    [9212] = "Inside the Amani Catacombs.  Entrances to the NW and NE.",
    [12020] = "The wreckage appears for 15 minutes after a successful Dark Iron attack. Attacks begin at :00 and :30 during Brewfest.",
    [12192] = "The wreckage appears for 15 minutes after a successful Dark Iron attack. Attacks begin at :00 and :30 during Brewfest.",
}

QuestRuntimeCorrections.objectiveTooltipHints = {
    [8306] = {
        [15215] = "Inside Hive'Regal. Enter the hive cave to the NE to reach Mistress Natalia.",
    },
    [8309] = {
        [180453] = "Inside Hive'Regal. Enter the hive cave to the NE to reach the crystal.",
        [180454] = "Inside Hive'Ashi. Enter the hive cave to the west to reach the crystal.",
        [180455] = "Inside Hive'Zora. Enter the hive cave to the west to reach the crystal.",
    },
}

function QuestRuntimeCorrections:ApplyFactionFixes(overrides, addOverride)
    local factionSelections = QuestieDB.questFactionSelections

    if type(factionSelections) ~= "table" then
        error("Missing generated quest faction selections; regenerate acoreQuestDB.lua", 0)
    end

    addOverride(overrides, factionSelections)
end

-- Only infer a display faction when every known endpoint agrees.
local function endpointFaction(relation, faction)
    if not relation then
        return faction
    end
    if (relation[2] and next(relation[2])) or (relation[3] and next(relation[3])) then
        return nil
    end
    if relation[1] then
        for _, id in pairs(relation[1]) do
            local npc = QuestieDB.npcData[id]
            local friendly = npc and npc[QuestieDB.npcKeys.friendlyToFaction]
            if (friendly ~= "A" and friendly ~= "H") or (faction and faction ~= friendly) then
                return nil
            end
            faction = friendly
        end
    end
    return faction
end

function QuestRuntimeCorrections:PrepareQuests()
    local keys = QuestieDB.questKeys
    local races = QuestieDB.raceKeys
    local itemConditionQuests = {}
    for questId, quest in pairs(QuestieDB.questData) do
        local conditions = quest[keys.requiredItemConditions]
        if conditions and next(conditions) then
            itemConditionQuests[questId] = true
        end

        if not quest[keys.requiredRaces] or quest[keys.requiredRaces] == 0 then
            local faction = endpointFaction(quest[keys.startedBy])
            if faction and endpointFaction(quest[keys.finishedBy], faction) then
                quest[keys.requiredRaces] = faction == "A" and races.ALL_ALLIANCE or races.ALL_HORDE
            end
        end
    end
    QuestieDB.requiredItemConditionQuestIds = itemConditionQuests
end
