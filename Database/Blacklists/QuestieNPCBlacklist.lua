---@class QuestieNPCBlacklist
local QuestieNPCBlacklist = QuestieLoader:CreateModule("QuestieNPCBlacklist")

---@return table<NpcId, boolean>
function QuestieNPCBlacklist:Load()
    return {
        [8001] = true, -- Corpus Ragatus (unused Warsong Outriders quest)
        [17544] = true, -- M'uru (Silvermoon City)
        [21155] = true, -- Senior Sergeant Eveningshade (Ahn'Qiraj War Effort)
    }
end
