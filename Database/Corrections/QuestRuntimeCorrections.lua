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
