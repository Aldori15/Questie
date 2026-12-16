---@class QuestEventHandler
local QuestEventHandler = QuestieLoader:CreateModule("QuestEventHandler")
---@class QuestEventHandlerPrivate
local _QuestEventHandler = QuestEventHandler.private

local _QuestLogUpdateQueue = {} -- Helper module
local questLogUpdateQueue = {}  -- The actual queue

---@type QuestEventHandlerPrivate
QuestEventHandler.private = QuestEventHandler.private or {}
---@type QuestLogCache
local QuestLogCache = QuestieLoader:ImportModule("QuestLogCache")
---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest")
---@type QuestLifecycle
local QuestLifecycle = QuestieLoader:ImportModule("QuestLifecycle")
---@type QuestieJourney
local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
---@type QuestieNameplate
local QuestieNameplate = QuestieLoader:ImportModule("QuestieNameplate")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieAnnounce
local QuestieAnnounce = QuestieLoader:ImportModule("QuestieAnnounce")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type IsleOfQuelDanas
local IsleOfQuelDanas = QuestieLoader:ImportModule("IsleOfQuelDanas")
---@type AvailableQuests
local AvailableQuests = QuestieLoader:ImportModule("AvailableQuests")
---@type QuestieCombatQueue
local QuestieCombatQueue = QuestieLoader:ImportModule("QuestieCombatQueue")
---@type QuestieTracker
local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
---@type QuestgiverFrame
local QuestgiverFrame = QuestieLoader:ImportModule("QuestgiverFrame")
---@type TrackerUtils
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
---@type AutoRoute
local AutoRoute = QuestieLoader:ImportModule("AutoRoute")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestiePartyObjectives
local QuestiePartyObjectives = QuestieLoader:ImportModule("QuestiePartyObjectives")
---@type BreadcrumbQuests
local BreadcrumbQuests = QuestieLoader:ImportModule("BreadcrumbQuests")
local CommsVisibility = QuestieLoader:ImportModule("CommsVisibility")

--- COMPATIBILITY ---
local C_Timer = QuestieCompat.C_Timer
local GetQuestLogTitle = QuestieCompat.GetQuestLogTitle
local GetQuestLogIndexByID = QuestieCompat.GetQuestLogIndexByID
local GetItemInfo = QuestieCompat.GetItemInfo

local tableRemove = table.remove
local strfind = string.find

local QUEST_LOG_STATES = {
    QUEST_ACCEPTED = "QUEST_ACCEPTED",
    QUEST_TURNED_IN = "QUEST_TURNED_IN",
    QUEST_REMOVED = "QUEST_REMOVED",
}

local eventFrame = CreateFrame("Frame", "QuestieQuestEventFrame")
local questLog = {}
local questLogUpdateQueueSize = 1
local deletedQuestItem = false
local requiredItemConditionStates = {}
local requiredItemConditionUpdatePending = false
local acoreAuraConditionStates = {}
local acoreAuraConditionUpdatePending = false
local acoreLocationConditionStates = {}
local acoreLocationConditionUpdatePending = false
local itemRegressionConfirmationPending = false
local GetCursorInfo = GetCursorInfo

local QUEST_LOG_RETRY_INITIAL_DELAY = 20
local QUEST_LOG_RETRY_MAX_DELAY = 320
local questLogRetryDelay = QUEST_LOG_RETRY_INITIAL_DELAY
local questLogRetryTimer

-- Events normally finish loading. One shared fallback also recovers when they stop.
-- Repeated cache misses keep the existing deadline instead of postponing recovery.
local function ScheduleQuestLogRetry()
    if questLogRetryTimer then return end
    local timer
    timer = C_Timer.NewTimer(questLogRetryDelay, function()
        if questLogRetryTimer ~= timer then return end
        questLogRetryTimer = nil
        questLogRetryDelay = math.min(questLogRetryDelay * 2, QUEST_LOG_RETRY_MAX_DELAY)
        _QuestEventHandler:QuestLogUpdate()
    end)
    questLogRetryTimer = timer
end

local function ResetQuestLogRetryBackoff()
    if questLogRetryDelay == QUEST_LOG_RETRY_INITIAL_DELAY then return end
    questLogRetryDelay = QUEST_LOG_RETRY_INITIAL_DELAY
    if questLogRetryTimer then
        questLogRetryTimer:Cancel()
        questLogRetryTimer = nil
        ScheduleQuestLogRetry()
    end
end

local trackerUpdateQueued = false
local trackerUpdateForced = false
-- Coalesce log checks and forced acceptance/native redraws. A forced request wins
-- even when a no-change check already occupies the combat queue slot.
local function QueueTrackerUpdate(force)
    trackerUpdateForced = trackerUpdateForced or force == true
    if trackerUpdateQueued then return end
    trackerUpdateQueued = true
    QuestieCombatQueue:Queue(function()
        local forced = trackerUpdateForced
        trackerUpdateQueued, trackerUpdateForced = false, false
        if forced then
            QuestieTracker:Update(true)
        else
            QuestieTracker:UpdateFromQuestLog()
        end
    end)
end

local function CacheRequiredItemConditionStates()
    QuestieDB:InitializeAzerothCoreAvailabilityConditionIndexes()
    for questId in pairs(QuestieDB.requiredItemConditionQuestIds) do
        requiredItemConditionStates[questId] = QuestieDB:GetAvailabilityItemConditionState(questId)
    end

    for questId in pairs(QuestieDB.acoreAuraConditionQuestIds) do
        acoreAuraConditionStates[questId] = QuestieDB.IsDoable(questId)
    end

    for questId in pairs(QuestieDB.acoreLocationConditionQuestIds) do
        acoreLocationConditionStates[questId] = QuestieDB.IsDoable(questId)
    end
end

local function ScheduleItemRegressionConfirmation()
    if itemRegressionConfirmationPending then
        return
    end

    itemRegressionConfirmationPending = true
    C_Timer.After(0.25, function()
        itemRegressionConfirmationPending = false
        local cursorType = GetCursorInfo()
        if cursorType ~= "item" and QuestLogCache.HasPendingItemRegression() then
            _QuestEventHandler:UpdateAllQuests(true)
        end
    end)
end

--- Registers all events that are required for questing (accepting, removing, objective updates, ...)
function QuestEventHandler:RegisterEvents()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] RegisterEvents")
    eventFrame:RegisterEvent("QUEST_ACCEPTED")
    eventFrame:RegisterEvent("QUEST_TURNED_IN")
    eventFrame:RegisterEvent("QUEST_REMOVED")
    eventFrame:RegisterEvent("QUEST_LOG_UPDATE")
    eventFrame:RegisterEvent("QUEST_WATCH_UPDATE")
    eventFrame:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
    eventFrame:RegisterEvent("PLAYER_LEAVING_WORLD")
    eventFrame:RegisterEvent("ZONE_CHANGED")
    eventFrame:RegisterEvent("ZONE_CHANGED_INDOORS")
    eventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    eventFrame:RegisterEvent("SPELLS_CHANGED") -- Spell objectives and availability conditions
    eventFrame:RegisterEvent("CURRENCY_DISPLAY_UPDATE")
    eventFrame:RegisterEvent("BAG_UPDATE")
    eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
    eventFrame:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
    eventFrame:RegisterEvent("UNIT_AURA")
    eventFrame:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")

    eventFrame:RegisterEvent("CHAT_MSG_COMBAT_FACTION_CHANGE")
    eventFrame:SetScript("OnEvent", _QuestEventHandler.OnEvent)

    CacheRequiredItemConditionStates()

    -- StaticPopup dialog hooks. Deleteing Quest items do not always trigger a Quest Log Update.
    hooksecurefunc("StaticPopup_Show", function(...)
        -- Hook StaticPopup_Show. If we find the "DELETE_ITEM" dialog, check for Quest Items and notify the player.
        local which, text_arg1 = ...
        if which == "DELETE_ITEM" then
            local quest
            local questName
            local foundQuestItem = false

            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] StaticPopup_Show: Item Name: ", text_arg1)

            if deletedQuestItem == true then
                deletedQuestItem = false
            end

            for questLogIndex = 1, 75 do
                local title, _, _, isHeader, _, _, _, questId = GetQuestLogTitle(questLogIndex)

                if (not title) then
                    break
                end

                if (not isHeader) then
                    quest = QuestieDB.GetQuest(questId)

                    if quest then
                        local info = StaticPopupDialogs[which]
                        local sourceItemId, soureItemName, sourceItemType, soureClassID
                        local reqSourceItemId, reqSoureItemName, reqSourceItemType, reqSoureClassID

                        if quest.sourceItemId then
                            sourceItemId = quest.sourceItemId

                            if sourceItemId then
                                soureItemName, _, _, _, _, sourceItemType, _, _, _, _, _, soureClassID = GetItemInfo(sourceItemId)
                            end
                        end

                        if quest.requiredSourceItems then
                            reqSourceItemId = quest.requiredSourceItems[1]

                            if reqSourceItemId then
                                reqSoureItemName, _, _, _, _, reqSourceItemType, _, _, _, _, _, reqSoureClassID = GetItemInfo(reqSourceItemId)
                            end
                        end

                        if sourceItemId and soureItemName and sourceItemType and soureClassID and (sourceItemType == "Quest" or soureClassID == 12) and QuestieDB.QueryItemSingle(sourceItemId, "class") == 12 and text_arg1 == soureItemName then
                            questName = quest.name
                            foundQuestItem = true
                            break
                        elseif reqSourceItemId and reqSoureItemName and reqSourceItemType and reqSoureClassID and (reqSourceItemType == "Quest" or reqSoureClassID == 12) and QuestieDB.QueryItemSingle(reqSourceItemId, "class") == 12 and text_arg1 == reqSoureItemName then
                            questName = quest.name
                            foundQuestItem = true
                            break
                        else
                            for _, objective in pairs(quest.Objectives or {}) do
                                if objective.Type == "item" and objective.Id then
                                    local itemName = GetItemInfo(objective.Id)
                                    if itemName and text_arg1 == itemName then
                                        questName = quest.name
                                        foundQuestItem = true
                                        break
                                    end
                                end
                            end
                            if foundQuestItem then break end
                        end
                    end
                end
            end

            if foundQuestItem and quest and questName then
                local frame, text

                for i = 1, STATICPOPUP_NUMDIALOGS do
                    frame = _G["StaticPopup" .. i]
                    if (frame:IsShown()) and ((frame.text.text_arg1 == text_arg1) or (strfind(frame.text:GetText(), text_arg1))) then
                        text = _G[frame:GetName() .. "Text"]
                        break
                    end
                end

                if frame ~= nil and text ~= nil then
                    local updateText = l10n("Quest Item %%s might be needed for the quest %%s. \n\nAre you sure you want to delete this?")
                    text:SetFormattedText(updateText, text_arg1, questName)
                    text.text_arg1 = updateText

                    StaticPopup_Resize(frame, which)
                    deletedQuestItem = true

                    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] StaticPopup_Show: Quest Item Detected. Updating Static Popup.")
                end
            end
        end
    end)

    hooksecurefunc("DeleteCursorItem", function()
        -- Hook DeleteCursorItem so we know when the player clicks the Accept button
        if deletedQuestItem then
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] DeleteCursorItem: Quest Item deleted. Update all quests.")

            C_Timer.After(0.25, function()
				_QuestEventHandler:UpdateAllQuests()
				deletedQuestItem = false
			end)
        end
    end)

end

--- On Login mark all quests in the quest log with QUEST_ACCEPTED state
---@param changes table<number, boolean>|nil
function QuestEventHandler.InitQuestLogStates(changes)
    changes = changes or {}
    for questId, _ in pairs(changes) do
        questLog[questId] = {
            state = QUEST_LOG_STATES.QUEST_ACCEPTED
        }
        QuestieLib:CacheItemNames(questId)
    end
end

--- Fires when a quest is accepted in anyway.
---@param questLogIndex number
---@param questId number
function _QuestEventHandler:QuestAccepted(questLogIndex, questId)
    questId = questId or select(8, GetQuestLogTitle(questLogIndex))
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] QUEST_ACCEPTED", questLogIndex, questId)

    TrackerUtils:ClearTomTomTargetForQuest(questId)

    if questLog[questId] and questLog[questId].timer then
        -- We had a QUEST_REMOVED event which started this timer and now it was accepted again.
        -- So the quest was abandoned before, because QUEST_TURNED_IN would have run before QUEST_ACCEPTED.
        questLog[questId].timer:Cancel()
        questLog[questId].timer = nil
        QuestieCombatQueue:Queue(function()
            _QuestEventHandler:MarkQuestAsAbandoned(questId)
        end)
    end

    local data = {}
    questLog[questId] = data
    ResetQuestLogRetryBackoff()

    QuestieCombatQueue:Queue(function()
        if questLog[questId] ~= data then return end
        QuestieLib:CacheItemNames(questId)
        _QuestEventHandler:HandleQuestAccepted(questId, data)
    end)

    BreadcrumbQuests.CheckQuestBreadcrumbs(questId)

end

---@param questId number
---@param expectedData table? @The acceptance lifecycle that queued this attempt.
---@return boolean true @if the function was successful, false otherwise
function _QuestEventHandler:HandleQuestAccepted(questId, expectedData)
    local data = questLog[questId]
    if not data or (expectedData and data ~= expectedData) or data.state then return true end
    local questLogIndex = GetQuestLogIndexByID(questId)
    if not questLogIndex or questLogIndex <= 0 then
        Questie.Debug(Questie.DEBUG_INFO, "Quest was removed before accept handling completed. Skipping accept logic. quest:", questId)
        return true
    end

    -- Retry on events or the shared fallback. Each lifecycle owns at most one queued attempt.
    local cacheMiss, _ = QuestLogCache.CheckForChanges({[questId] = true}, false)
    if cacheMiss then
        -- if cacheMiss, no need to check changes as only 1 questId
        Questie.Debug(Questie.DEBUG_INFO, "Objectives are not cached yet")
        if not data.retryQueued then
            data.retryQueued = true
            _QuestLogUpdateQueue:Insert(function()
                data.retryQueued = nil
                return _QuestEventHandler:HandleQuestAccepted(questId, data)
            end)
        end
        ScheduleQuestLogRetry()

        return false
    end

    Questie.Debug(Questie.DEBUG_INFO, "Objectives are correct. Calling accept logic. quest:", questId)
    data.state = QUEST_LOG_STATES.QUEST_ACCEPTED
    local hasDatabaseQuest = QuestieDB.HasQuestData(questId)
    if hasDatabaseQuest then QuestieQuest:SetObjectivesDirty(questId) end

    QuestieJourney:AcceptQuest(questId)
    QuestieAnnounce:AcceptedQuest(questId)

    local isLastIslePhase = Questie.db.profile.isleOfQuelDanasPhase == IsleOfQuelDanas.MAX_ISLE_OF_QUEL_DANAS_PHASES
    if (not isLastIslePhase) and IsleOfQuelDanas.CheckForActivePhase(questId) then
        QuestieQuest:SmoothReset()
    else
        QuestLifecycle:AcceptQuest(questId)
    end

    -- The local player now has this quest, so stop drawing it as a party member's objective.
    QuestiePartyObjectives:ScheduleUpdate(questId)

    QueueTrackerUpdate(true)

    return true
end

--- Fires when a quest is turned in
---@param questId number
---@param xpReward number
---@param moneyReward number
function _QuestEventHandler:QuestTurnedIn(questId, xpReward, moneyReward)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] QUEST_TURNED_IN", xpReward, moneyReward, questId)

    if questLog[questId] and questLog[questId].timer then
        -- Cancel the timer so the quest is not marked as abandoned
        questLog[questId].timer:Cancel()
        questLog[questId].timer = nil
    end

    Questie.Debug(Questie.DEBUG_INFO, "Quest:", questId, "was turned in and is completed")

    TrackerUtils:ClearTomTomTargetForQuest(questId)

    if questLog[questId] then
        -- There are quests which you just turn in so there is no preceding QUEST_ACCEPTED event and questLog[questId]
        -- is empty
        questLog[questId].removalSeen = questLog[questId].state == QUEST_LOG_STATES.QUEST_REMOVED
        questLog[questId].state = QUEST_LOG_STATES.QUEST_TURNED_IN
    else
        questLog[questId] = {state = QUEST_LOG_STATES.QUEST_TURNED_IN}
    end

    QuestLogCache.RemoveQuest(questId)
    QuestieQuest:SetObjectivesDirty(questId) -- is this necessary? should whole quest.Objectives be cleared at some point of quest removal?

    QuestLifecycle:CompleteQuest(questId)
    AutoRoute.RemoveFromRoute(questId)
    QuestieJourney:CompleteQuest(questId)
    QuestieAnnounce:CompletedQuest(questId)

    -- The local player no longer has this quest; a party member helping out may still need it.
    QuestiePartyObjectives:ScheduleUpdate(questId)
end

--- Fires when a quest is removed from the quest log. This includes turning it in and abandoning it.
---@param questId number
---@param isImmediateAbandon boolean|nil
function _QuestEventHandler:QuestRemoved(questId, isImmediateAbandon)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] QUEST_REMOVED", questId)

    if (not questLog[questId]) then
        questLog[questId] = {}
    end

    -- The party members don't care whether a quest was turned in or abandoned, so we can just broadcast here
    Questie:SendMessage("QC_ID_BROADCAST_QUEST_REMOVE", questId)

    -- QUEST_TURNED_IN was called before QUEST_REMOVED --> quest was turned in
    if questLog[questId].state == QUEST_LOG_STATES.QUEST_TURNED_IN then
        Questie.Debug(Questie.DEBUG_INFO, "Quest:", questId, "was turned in before. Nothing do to.")
        -- The native row can outlive reward confirmation; do not recover it as a missed accept.
        questLog[questId].removalSeen = true
        return
    end

    -- Explicit abandon calls can skip the turn-in wait and process instantly.
    if isImmediateAbandon then
        questLog[questId] = {
            state = QUEST_LOG_STATES.QUEST_REMOVED
        }
    else
        -- QUEST_REMOVED can fire before QUEST_TURNED_IN. If QUEST_TURNED_IN is not called after X seconds the quest
        -- was abandoned
        questLog[questId] = {
            state = QUEST_LOG_STATES.QUEST_REMOVED,
            timer = C_Timer.NewTicker(1, function()
                _QuestEventHandler:MarkQuestAsAbandoned(questId)
            end, 1)
        }
    end
    if isImmediateAbandon then
        _QuestEventHandler:MarkQuestAsAbandoned(questId)
    end
end

local function ClearRemovedQuest(questId)
    TrackerUtils:ClearTomTomTargetForQuest(questId)
    QuestLogCache.RemoveQuest(questId)
    QuestieQuest:SetObjectivesDirty(questId)
    QuestLifecycle:AbandonQuest(questId)
    AutoRoute.RemoveFromRoute(questId)
    AvailableQuests.ResetLastNpcGuid()
    -- A party member may still need the quest.
    QuestiePartyObjectives:ScheduleUpdate(questId)
end

---@param questId number
function _QuestEventHandler:MarkQuestAsAbandoned(questId)
    Questie.Debug(Questie.DEBUG_DEVELOP, "QuestEventHandler:MarkQuestAsAbandoned")
    local data = questLog[questId]
    if data and data.state == QUEST_LOG_STATES.QUEST_REMOVED and not data.removalSeen then
        -- Item removal can update bags before the native quest row disappears.
        data.removalSeen, data.timer = true, nil
        Questie.Debug(Questie.DEBUG_INFO, "Quest:", questId, "was abandoned")

        ClearRemovedQuest(questId)
        QuestieJourney:AbandonQuest(questId)
        QuestieAnnounce:AbandonedQuest(questId)
        local index = GetQuestLogIndexByID(questId)
        if questLog[questId] == data and (not index or index <= 0) then
            questLog[questId] = nil
        end
    end
end

local function HasCompleteQuestLog()
    local _, total = GetNumQuestLogEntries()
    local count = 0
    -- Quests under collapsed headers can appear past the visible entry count.
    for index = 1, 75 do
        local title, _, _, header, _, _, _, id = GetQuestLogTitle(index)
        if not title then break end
        if not header then
            if not id or id <= 0 then return false end
            count = count + 1
        end
    end
    return count == total
end

---Fires when the quest log changed in any way. This event fires very often!
function _QuestEventHandler:QuestLogUpdate()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] QUEST_LOG_UPDATE")

    -- Some of the other quest event didn't have the required information and ordered to wait for the next QLU.
    -- Attempt each existing callback once. A loading quest must not block ready quests behind it.
    -- Failed attempts requeue themselves for a later event or fallback scan.
    for _ = 1, #questLogUpdateQueue do
        _QuestLogUpdateQueue:GetFirst()()
    end

    _QuestEventHandler:UpdateAllQuests()

    QueueTrackerUpdate(false)
end

--- Fires whenever a quest objective progressed
---@param questId number
function _QuestEventHandler:QuestWatchUpdate(questId)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] QUEST_WATCH_UPDATE", questId)
    -- QUEST_WATCH_UPDATE fires before QUEST_LOG_UPDATE which will always call UpdateAllQuests; nothing to do here.
end

--- Fires when an objective changed in the quest log of the unitTarget. The required data is not available yet though
---@param unitTarget string
function _QuestEventHandler:UnitQuestLogChanged(unitTarget)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] UNIT_QUEST_LOG_CHANGED", unitTarget)
    -- QUEST_LOG_UPDATE always follows and will unconditionally call UpdateAllQuests; nothing to do here.
end

--- Does a full scan of the quest log and updates every quest that is in the QUEST_ACCEPTED state and which hash changed
--- since the last check
---@param confirmItemRegressions boolean? @Whether a settled bag scan may accept item-count decreases.
function _QuestEventHandler:UpdateAllQuests(confirmItemRegressions)
    Questie.Debug(Questie.DEBUG_INFO, "Running full questlog check")
    local questIdsToCheck = {}
    local pendingAccept = false

    -- TODO replace with a ready table so no need to generate at each call
    for questId, data in pairs(questLog) do
        if data.state == QUEST_LOG_STATES.QUEST_ACCEPTED then
            questIdsToCheck[questId] = true
        elseif not data.state then
            local index = GetQuestLogIndexByID(questId)
            if index and index > 0 then pendingAccept = true end
        end
    end

    local cacheMiss, changes, checked, unlisted, ready = QuestLogCache.CheckForChanges(questIdsToCheck, true, confirmItemRegressions)
    ready = ready or {}
    if checked and QuestieCompat.CheckMissingQuestReward then
        for questId in pairs(questIdsToCheck) do
            local data = questLog[questId]
            if checked[questId] then
                data.missingRewardCheck = nil
            elseif not data.missingRewardCheck then
                local check = {}
                data.missingRewardCheck = check
                local function stillMissing()
                    if questLog[questId] ~= data or data.missingRewardCheck ~= check
                        or data.state ~= QUEST_LOG_STATES.QUEST_ACCEPTED then
                        return false
                    end
                    local index = GetQuestLogIndexByID(questId)
                    return not index or index <= 0
                end
                local function resetCheck()
                    if data.missingRewardCheck == check then data.missingRewardCheck = nil end
                end
                QuestieCompat.CheckMissingQuestReward(questId, stillMissing, resetCheck, function()
                    -- Server removals bypass AbandonQuest. Let the native log settle before clearing pins.
                    C_Timer.After(1, function()
                        if stillMissing() and not QuestieCompat.HasRawServerQuestCompletion(questId)
                            and HasCompleteQuestLog() then
                            questLog[questId] = nil
                            Questie:SendMessage("QC_ID_BROADCAST_QUEST_REMOVE", questId)
                            ClearRemovedQuest(questId)
                        end
                        resetCheck()
                    end)
                end)
            end
        end
    end
    if unlisted then
        for questId, data in pairs(questLog) do
            -- Removed IDs are outside questIdsToCheck, so unlisted contains any lingering native rows.
            if data.removalSeen and (data.state == QUEST_LOG_STATES.QUEST_TURNED_IN
                or data.state == QUEST_LOG_STATES.QUEST_REMOVED) and not unlisted[questId] then
                questLog[questId] = nil
            end
        end
    end
    local adopted = {}
    for questId in pairs(unlisted or {}) do
        -- Pending accepts and removals retain their own lifecycle handling.
        if not questLog[questId] then adopted[questId] = true end
    end
    if next(adopted) then
        QuestEventHandler.InitQuestLogStates(adopted)
        for questId in pairs(adopted) do questLog[questId].adopting = true end
        local adoptMiss, adoptChanges, _, _, adoptReady = QuestLogCache.CheckForChanges(adopted, false, confirmItemRegressions)
        cacheMiss = cacheMiss or adoptMiss
        for questId, objectiveIds in pairs(adoptChanges) do changes[questId] = objectiveIds end
        for questId in pairs(adoptReady or {}) do ready[questId] = true end
    end
    -- A valid snapshot may predate lifecycle discovery and have no changed rows.
    for questId, data in pairs(questLog) do
        if data.adopting and ready[questId] then
            changes[questId] = changes[questId] or {}
        end
    end

    -- Accepted quests and pending accepts are checked separately; either may still be loading.
    if cacheMiss or pendingAccept then
        ScheduleQuestLogRetry()
    else
        if questLogRetryTimer then
            questLogRetryTimer:Cancel()
            questLogRetryTimer = nil
        end
        questLogRetryDelay = QUEST_LOG_RETRY_INITIAL_DELAY
    end

    if next(changes) then
        local nativeChanged, mappedChanged = false, false
        for questId in pairs(changes) do
            if QuestieDB.HasQuestData(questId) then
                mappedChanged = true
                Questie.Debug(Questie.DEBUG_INFO, "Quest:", questId, "will be updated")
                QuestieQuest:SetObjectivesDirty(questId)

                QuestieNameplate:UpdateNameplate()
                if QuestiePlayer.currentQuestlog[questId] then
                    QuestieQuest:UpdateQuest(questId)
                    QuestiePartyObjectives:ScheduleUpdate(questId)
                else
                    local data = questLog[questId]
                    QuestLifecycle:AdoptQuest(questId, function() return questLog[questId] == data end)
                    QuestiePartyObjectives:ScheduleUpdate(questId)
                end
            else
                -- Native membership and progress are valid without a database map object.
                nativeChanged = true
                local data = questLog[questId]
                if data and data.adopting then
                    CommsVisibility:ScheduleSnapshot("ACCEPT_QUEST")
                    Questie:SendMessage("QC_ID_BROADCAST_QUEST_UPDATE", questId)
                    QuestiePartyObjectives:ScheduleUpdate(questId)
                end
            end
            if questLog[questId] then questLog[questId].adopting = nil end
        end
        if nativeChanged then QueueTrackerUpdate(true) end
        if mappedChanged then
            QuestieCombatQueue:Queue(function()
                if confirmItemRegressions then
                    QuestieTracker:Update()
                else
                    C_Timer.After(1.0, function()
                        QuestieTracker:Update()
                    end)
                end
            end)
        end
    else
        Questie.Debug(Questie.DEBUG_INFO, "Nothing to update")
    end

    if (not confirmItemRegressions) and QuestLogCache.HasPendingItemRegression() then
        ScheduleItemRegressionConfirmation()
    end
end

local lastTimeQuestRelatedFrameClosedEvent = -1
--- Blizzard does not fire any event when quest items are received or retrieved from sources other than looting.
--- So we hook events which fires once or twice after closing certain frames and do a full quest log check.
function _QuestEventHandler:QuestRelatedFrameClosed(event)
    local now = math.floor(GetTime())
    -- Don't do update if event fired twice
    if lastTimeQuestRelatedFrameClosedEvent ~= now then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event]", event)

        lastTimeQuestRelatedFrameClosedEvent = now
        _QuestEventHandler:UpdateAllQuests()
        QuestieTracker:Update()
    end
end

function _QuestEventHandler:ReputationChange()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] CHAT_MSG_COMBAT_FACTION_CHANGE")
    -- Reputational quest progression fires QUEST_LOG_UPDATE which always calls UpdateAllQuests; nothing to do here.
end

function _QuestEventHandler:CurrencyDisplayUpdate()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[Quest Event] CURRENCY_DISPLAY_UPDATE")
    -- Currency changes fire QUEST_LOG_UPDATE which always calls UpdateAllQuests; nothing to do here.
end

--- Helper function to insert a callback to the questLogUpdateQueue and increase the index
function _QuestLogUpdateQueue:Insert(callback)
    questLogUpdateQueue[questLogUpdateQueueSize] = callback
    questLogUpdateQueueSize = questLogUpdateQueueSize + 1
end

--- Helper function to retrieve the first element of questLogUpdateQueue
---@return function @The callback that was inserted first into questLogUpdateQueue
function _QuestLogUpdateQueue:GetFirst()
    questLogUpdateQueueSize = questLogUpdateQueueSize - 1
    return tableRemove(questLogUpdateQueue, 1)
end

function _QuestEventHandler:ZoneChangedNewArea()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] ZONE_CHANGED_NEW_AREA")
    QuestieTracker.HandleZoneChanged()
    -- Location APIs can still report the old zone during the event.
    -- Keep this retry even if another quest event schedules an earlier update.
    C_Timer.After(2, AutoRoute.Update)
end

function _QuestEventHandler:BagUpdate()
    if requiredItemConditionUpdatePending then
        return
    end

    requiredItemConditionUpdatePending = true
    C_Timer.After(0.25, function()
        requiredItemConditionUpdatePending = false
        local availabilityChanged = false

        for questId in pairs(QuestieDB.requiredItemConditionQuestIds) do
            local itemConditionState = QuestieDB:GetAvailabilityItemConditionState(questId)
            if requiredItemConditionStates[questId] ~= itemConditionState then
                requiredItemConditionStates[questId] = itemConditionState
                availabilityChanged = true
            end
        end

        if availabilityChanged then
            AvailableQuests.RebuildAll(nil, true)
        end

        local cursorType = GetCursorInfo()
        if cursorType ~= "item" and QuestLogCache.HasPendingItemRegression() then
            _QuestEventHandler:UpdateAllQuests(true)
        end
    end)
end

function _QuestEventHandler:AuraUpdate()
    if acoreAuraConditionUpdatePending then
        return
    end

    acoreAuraConditionUpdatePending = true
    C_Timer.After(0.10, function()
        acoreAuraConditionUpdatePending = false
        local availabilityChanged = false

        for questId in pairs(QuestieDB.acoreAuraConditionQuestIds) do
            local isDoable = QuestieDB.IsDoable(questId)
            if acoreAuraConditionStates[questId] ~= isDoable then
                acoreAuraConditionStates[questId] = isDoable
                availabilityChanged = true
            end
        end

        if availabilityChanged then
            AvailableQuests.RebuildAll(nil, true)
        end
    end)
end

function _QuestEventHandler:LocationUpdate()
    if acoreLocationConditionUpdatePending then
        return
    end

    acoreLocationConditionUpdatePending = true
    C_Timer.After(0.10, function()
        acoreLocationConditionUpdatePending = false
        local availabilityChanged = false

        for questId in pairs(QuestieDB.acoreLocationConditionQuestIds) do
            local isDoable = QuestieDB.IsDoable(questId)
            if acoreLocationConditionStates[questId] ~= isDoable then
                acoreLocationConditionStates[questId] = isDoable
                availabilityChanged = true
            end
        end

        if availabilityChanged then
            AvailableQuests.RebuildAll(nil, true)
        end
    end)
end

--- Is executed whenever an event is fired and triggers relevant event handling.
---@param event string
function _QuestEventHandler:OnEvent(event, ...)
    if event == "QUEST_ACCEPTED" then
        _QuestEventHandler:QuestAccepted(...)
    elseif event == "QUEST_TURNED_IN" then
        _QuestEventHandler:QuestTurnedIn(...)
    elseif event == "QUEST_REMOVED" then
        _QuestEventHandler:QuestRemoved(...)
    elseif event == "QUEST_LOG_UPDATE" then
        _QuestEventHandler:QuestLogUpdate()
        QuestgiverFrame.RecheckGreeting()
    elseif event == "QUEST_WATCH_UPDATE" then
        _QuestEventHandler:QuestWatchUpdate(...)
    elseif event == "UNIT_QUEST_LOG_CHANGED" and select(1, ...) == "player" then
        _QuestEventHandler:UnitQuestLogChanged(...)
    elseif event == "PLAYER_LEAVING_WORLD" then
        QuestLogCache.OnPlayerLeavingWorld()
    elseif event == "ZONE_CHANGED"
        or event == "ZONE_CHANGED_INDOORS"
        or event == "ZONE_CHANGED_NEW_AREA"
    then
        if event == "ZONE_CHANGED_NEW_AREA" then
            _QuestEventHandler:ZoneChangedNewArea()
        end
        _QuestEventHandler:LocationUpdate()
    elseif event == "SPELLS_CHANGED" then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] SPELLS_CHANGED (QuestEventHandler)")
        -- AzerothCore can also use learned spells as quest availability
        -- conditions (for example, Cold Weather Flying).
        AvailableQuests.CalculateAndDrawAll()
    elseif event == "CURRENCY_DISPLAY_UPDATE" then
        _QuestEventHandler:CurrencyDisplayUpdate()
    elseif event == "BAG_UPDATE" or event == "BAG_UPDATE_DELAYED" or event == "PLAYERBANKSLOTS_CHANGED" then
        _QuestEventHandler:BagUpdate()
    elseif event == "UNIT_AURA" and select(1, ...) == "player" then
        _QuestEventHandler:AuraUpdate()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local eventType = select(1, ...)
        if eventType == 1 then
            event = "TRADE_CLOSED"
        elseif eventType == 5 then
            event = "MERCHANT_CLOSED"
        elseif eventType == 8 then
            event = "BANKFRAME_CLOSED"
        elseif eventType == 10 then
            event = "GUILDBANKFRAME_CLOSED"
        elseif eventType == 12 then
            event = "VENDOR_CLOSED"
        elseif eventType == 17 then
            event = "MAIL_CLOSED"
        elseif eventType == 21 then
            event = "AUCTION_HOUSE_CLOSED"
        else
            -- Unknown event which we will simply ignore
            return
        end
        _QuestEventHandler:QuestRelatedFrameClosed(event)
    elseif event == "CHAT_MSG_COMBAT_FACTION_CHANGE" then
        _QuestEventHandler:ReputationChange()
    end
end
