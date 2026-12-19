---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")

QuestieCompat.RegisterCorrection("questData", function()
	local questKeys = QuestieDB.questKeys

	return {
        [12372] = {
            [questKeys.objectivesText] = {"Afrasastrasz at Wyrmrest Temple has asked you to slay 3 Azure Dragons, slay 5 Azure Drakes, and to destabilize the Azure Dragonshrine while riding a Wyrmrest Defender into battle."},
        },
        [12435] = {
            [questKeys.name] = "Report to Lord Afrasastrasz",
            [questKeys.objectivesText] = {"Speak with Lord Afrasastrasz at Wyrmrest Temple."},
        },
		[24656] = {
			[questKeys.objectives] = {nil,nil,nil,nil,nil,{{71522}}},
        },
		[24541] = {
			[questKeys.objectives] = {nil,nil,nil,nil,nil,{{71539}}},
        },
	}
end)

QuestieCompat.RegisterCorrection("npcData", function()
	local npcKeys = QuestieDB.npcKeys

	return {
        [27575] = {
            [npcKeys.name] = "Lord Afrasastrasz",
        },
	}
end)
