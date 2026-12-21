---@class Tutorial
---@field Initialize function
local Tutorial = QuestieLoader:CreateModule("Tutorial")

local CombatQueue = QuestieLoader:ImportModule("QuestieCombatQueue")
local JourneyHints = QuestieLoader:ImportModule("JourneyHints")

function Tutorial.Initialize()
    if GetCVar("questPOI") ~= nil and not Questie.db.global.tutorialObjectiveTypeChosen then
        if InCombatLockdown() then
            CombatQueue:Queue(Tutorial.Initialize)
            return
        end
        if not QuestieTutorialChooseObjectiveType then
            Tutorial.CreateChooseObjectiveTypeFrame()
        end
    end
    JourneyHints.Initialize()
end
