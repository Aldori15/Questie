---@class ItemRuntimeCorrections
local ItemRuntimeCorrections = QuestieLoader:CreateModule("ItemRuntimeCorrections")

local QuestieDB = QuestieLoader:ImportModule("QuestieDB")

function ItemRuntimeCorrections:ApplyFactionFixes(overrides, addOverride)
    local horde = UnitFactionGroup("player") == "Horde"
    local npcDrops = QuestieDB.itemKeys.npcDrops
    local factionSelections = QuestieDB.itemFactionSelections
    if type(factionSelections) ~= "table" then
        error("Missing generated item faction selections; regenerate acoreItemDB.lua", 0)
    end

    addOverride(overrides, {
        [20810] = {[npcDrops] = {horde and 15612 or 15440}}, -- Signed Field Duty Papers
        [49698] = {[npcDrops] = {horde and 36669 or 36670}}, -- Ancient Dragonforged Blades
    })
    addOverride(overrides, factionSelections)
end
