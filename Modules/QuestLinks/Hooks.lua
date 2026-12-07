local WatchFrame_Update = QuestWatch_Update or WatchFrame_Update

---@class Hooks
local Hooks = QuestieLoader:CreateModule("Hooks")

---@type QuestieTracker
local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
---@type QuestieLink
local QuestieLink = QuestieLoader:ImportModule("QuestieLink")
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")

--- COMPATIBILITY ---
local GetQuestLogTitle = QuestieCompat.GetQuestLogTitle
local GetQuestIDFromLogIndex = QuestieCompat.GetQuestIDFromLogIndex

local function HookQuestLogHover()
    local hoveredTitle
    local function ClearHover()
        hoveredTitle = nil
        QuestieMap:SetHoveredQuest(QuestLogFrame)
    end
    local function UpdateHover()
        if not hoveredTitle then return end
        if not hoveredTitle:IsVisible() or not MouseIsOver(hoveredTitle) then
            ClearHover()
            return
        end
        local _, _, _, isHeader, _, _, _, questId = GetQuestLogTitle(hoveredTitle:GetID())
        QuestieMap:SetHoveredQuest(QuestLogFrame, not isHeader and questId or nil)
    end
    hooksecurefunc("QuestLogTitleButton_OnEnter", function(title)
        hoveredTitle = title
        UpdateHover()
    end)
    hooksecurefunc("QuestLogTitleButton_OnLeave", function(title)
        if title == hoveredTitle then ClearHover() end
    end)
    hooksecurefunc("QuestLog_Update", UpdateHover)
    QuestLogFrame:HookScript("OnHide", ClearHover)
end

function Hooks:HookQuestLogTitle()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Hooks] Hooking Quest Log Title")
    if QuestLogFrame and QuestLogTitleButton_OnEnter and QuestLogTitleButton_OnLeave and QuestLog_Update then
        HookQuestLogHover()
    end
    local baseQLTB_OnClick = QuestLogTitleButton_OnClick

    -- We can not use hooksecurefunc because this needs to be a pre-hook to work properly unfortunately
    QuestLogTitleButton_OnClick = function(self, button)
        if (not self) or self.isHeader or (not IsShiftKeyDown()) then
            baseQLTB_OnClick(self, button)
            return
        end

        -- With Wotlk the offset is no longer required cause the API already hands the correct index
        local questLogLineIndex = self:GetID()

        if (IsModifiedClick("CHATLINK") and ChatEdit_GetActiveWindow()) then
            local _, _, _, _, _, _, _, questId = GetQuestLogTitle(questLogLineIndex)
            ChatEdit_InsertLink(QuestieLink:GetQuestInsertStringById(questId))
        else
            -- only call if we actually want to fix this quest (normal quests already call AQW_insert)
            if Questie.db.profile.trackerEnabled and GetNumQuestLeaderBoards(questLogLineIndex) == 0 and (not IsQuestWatched(questLogLineIndex)) then
                QuestieTracker:AQW_Insert(questLogLineIndex, QUEST_WATCH_NO_EXPIRE)
                WatchFrame_Update()
                QuestLog_SetSelection(questLogLineIndex)
                QuestLog_Update()
            else
                baseQLTB_OnClick(self, button)
            end
        end
    end
end
