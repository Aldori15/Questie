---@class QuestieCorrections
local QuestieCorrections = QuestieLoader:CreateModule("QuestieCorrections")

---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieQuestBlacklist
local QuestieQuestBlacklist = QuestieLoader:ImportModule("QuestieQuestBlacklist")
---@type QuestieNPCBlacklist
local QuestieNPCBlacklist = QuestieLoader:ImportModule("QuestieNPCBlacklist")
---@type QuestieItemBlacklist
local QuestieItemBlacklist = QuestieLoader:ImportModule("QuestieItemBlacklist")

---@type ItemRuntimeCorrections
local ItemRuntimeCorrections = QuestieLoader:ImportModule("ItemRuntimeCorrections")
---@type NPCRuntimeCorrections
local NPCRuntimeCorrections = QuestieLoader:ImportModule("NPCRuntimeCorrections")
---@type ObjectRuntimeCorrections
local ObjectRuntimeCorrections = QuestieLoader:ImportModule("ObjectRuntimeCorrections")
---@type QuestRuntimeCorrections
local QuestRuntimeCorrections = QuestieLoader:ImportModule("QuestRuntimeCorrections")

local function addOverride(overrides, entries)
    for id, fields in pairs(entries) do
        assert(type(id) == "number" and type(fields) == "table", "Invalid runtime override")
        -- Keep merged rows independent of the generated faction tables.
        local row = overrides[id] or {}
        for key, value in pairs(fields) do
            row[key] = value
        end
        overrides[id] = row
    end
end

-- Both fresh and cached databases need the current faction and event data.
function QuestieCorrections:MinimalInit()
    self.questTooltipHints = QuestRuntimeCorrections.questTooltipHints
    self.objectiveTooltipHints = QuestRuntimeCorrections.objectiveTooltipHints
    self.triggerEndTooltipTargets = QuestieDB.questEventTooltipTargets or {}

    ItemRuntimeCorrections:ApplyFactionFixes(QuestieDB.itemDataOverrides, addOverride)
    NPCRuntimeCorrections:ApplyFactionFixes(QuestieDB.npcDataOverrides, addOverride)
    ObjectRuntimeCorrections:ApplyFactionFixes(QuestieDB.objectDataOverrides, addOverride)
    QuestRuntimeCorrections:ApplyFactionFixes(QuestieDB.questDataOverrides, addOverride)

    self.questItemBlacklist = QuestieItemBlacklist:Load()
    self.questNPCBlacklist = QuestieNPCBlacklist:Load()
    self.hiddenQuests = QuestieQuestBlacklist:Load()
end

function QuestieCorrections:Initialize()
    QuestRuntimeCorrections:PrepareQuests()
    self:MinimalInit()
end

function QuestieCorrections:PreCompile()
    NPCRuntimeCorrections:PrepareWaypoints()
end
