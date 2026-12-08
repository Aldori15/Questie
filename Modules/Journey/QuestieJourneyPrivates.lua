---@type QuestieJourney
local QuestieJourney = QuestieLoader:CreateModule("QuestieJourney")
local _QuestieJourney = QuestieJourney.private
-------------------------
--Import modules.
-------------------------
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
local ServerProgress = QuestieLoader:ImportModule("QuestieServerProgress")

function _QuestieJourney:ShowJourneyTooltip()
    if GameTooltip:IsShown() then
        return
    end
    local button = self -- ACE is doing something stupid here. Don't add "self" as parameter, when you use it as "_QuestieJourney.ShowJourneyTooltip" as callback

    local qid = button:GetUserData('id')
    local quest = QuestieDB.GetQuest(tonumber(qid))
    if quest then
        GameTooltip:SetOwner(_G["QuestieJourneyFrame"] or UIParent, "ANCHOR_CURSOR")
        GameTooltip:AddLine("[".. quest.level .."] ".. quest.name)
        GameTooltip:AddLine("|cFFFFFFFF" .. _QuestieJourney:CreateObjectiveText(quest.Description))
        ServerProgress:AddQuestTooltip(GameTooltip, quest.Id)
        GameTooltip:SetFrameStrata("TOOLTIP")
        GameTooltip:Show()
    end
end

function _QuestieJourney:HideJourneyTooltip()
    if GameTooltip:IsShown() then
        GameTooltip:Hide()
    end
end

function _QuestieJourney:CreateObjectiveText(desc)
    local objText = ""

    if desc then
        if type(desc) == "table" then
            for _, v in ipairs(desc) do
                objText = objText .. QuestieLib:FormatQuestText(v) .. "\n"
            end
        else
            objText = objText .. QuestieLib:FormatQuestText(tostring(desc)) .. "\n"
        end
    else
        objText = Questie:Colorize(l10n("This quest is an automatic completion quest and does not contain an objective."), "yellow")
    end

    return objText
end
