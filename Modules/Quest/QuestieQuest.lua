---@class QuestieQuest
local QuestieQuest = QuestieLoader:CreateModule("QuestieQuest")
---@type QuestieQuestPrivate
QuestieQuest.private = QuestieQuest.private or {}
local _QuestieQuest = QuestieQuest.private
-------------------------
--Import modules.
-------------------------
---@type QuestieProfessions
local QuestieProfessions = QuestieLoader:ImportModule("QuestieProfessions")
---@type QuestieReputation
local QuestieReputation = QuestieLoader:ImportModule("QuestieReputation")
---@type QuestieTooltips
local QuestieTooltips = QuestieLoader:ImportModule("QuestieTooltips")
---@type QuestieTracker
local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
---@type QuestieDBMIntegration
local QuestieDBMIntegration = QuestieLoader:ImportModule("QuestieDBMIntegration")
---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
local QuestiePartyObjectives = QuestieLoader:ImportModule("QuestiePartyObjectives")
---@type QuestieFramePool
local QuestieFramePool = QuestieLoader:ImportModule("QuestieFramePool")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieEvent
local QuestieEvent = QuestieLoader:ImportModule("QuestieEvent")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
---@type QuestieCombatQueue
local QuestieCombatQueue = QuestieLoader:ImportModule("QuestieCombatQueue")
---@type QuestieAnnounce
local QuestieAnnounce = QuestieLoader:ImportModule("QuestieAnnounce")
---@type QuestieMenu
local QuestieMenu = QuestieLoader:ImportModule("QuestieMenu")
---@type QuestieIconVisibility
local QuestieIconVisibility = QuestieLoader:ImportModule("QuestieIconVisibility")
---@type QuestieNameplate
local QuestieNameplate = QuestieLoader:ImportModule("QuestieNameplate")
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
---@type AutoRoute
local AutoRoute = QuestieLoader:ImportModule("AutoRoute")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestLogCache
local QuestLogCache = QuestieLoader:ImportModule("QuestLogCache")
---@type QuestLifecycle
local QuestLifecycle = QuestieLoader:ImportModule("QuestLifecycle")
---@type ThreadLib
local ThreadLib = QuestieLoader:ImportModule("ThreadLib")
---@type AvailableQuests
local AvailableQuests = QuestieLoader:ImportModule("AvailableQuests")
---@type Phasing
local Phasing = QuestieLoader:ImportModule("Phasing")
---@type CommsVisibility
local CommsVisibility = QuestieLoader:ImportModule("CommsVisibility")

--- COMPATIBILITY ---
local C_Timer = QuestieCompat.C_Timer
local GetQuestsCompleted = QuestieCompat.GetQuestsCompleted

--We should really try and squeeze out all the performance we can, especially in this.
local tostring = tostring;
local tinsert = table.insert;
local pairs = pairs;
local ipairs = ipairs;
local coYield = coroutine.yield
local coRunning = coroutine.running
local NewThread = ThreadLib.ThreadSimple
local OBJECT_SPAWN_HIDE_SECONDS = 120

local function _IsQuestInLog(questId)
    local index = QuestieCompat.GetQuestLogIndexByID(questId)
    return index ~= nil and index > 0
end

local function _UnloadQuestFrames(questId, callback)
    TrackerUtils:ClearTomTomTargetForQuest(questId)
    AutoRoute.ScheduleUpdate()

    if coRunning() then
        QuestieMap:UnloadQuestFrames(questId)
        if callback then
            callback()
        end
    else
        ThreadLib.ThreadCallbackInstant(function()
            QuestieMap:UnloadQuestFrames(questId)
        end, function(success)
            if success and callback then
                callback()
            end
        end)
    end
end

local function _RunPopulateObjective(quest, objectiveIndex, objective, blockItemTooltips, onComplete)
    -- Capture before scheduling: the same database object can be accepted again before the thread starts.
    local acceptance = not objective.IsPartyObjective and QuestLifecycle.GetAcceptance(quest.Id)
    if not objective.IsPartyObjective and not acceptance then return end
    if coRunning() then
        QuestieQuest:PopulateObjective(quest, objectiveIndex, objective, blockItemTooltips, acceptance)
        if onComplete then
            onComplete()
        end
        return
    end

    return ThreadLib.ThreadCallbackInstant(function()
        QuestieQuest:PopulateObjective(quest, objectiveIndex, objective, blockItemTooltips, acceptance)
    end, function(success)
        if success and onComplete then
            onComplete()
        end
    end)
end

local function _UpdateOptionalTravelHints(quest)
    for _, objective in pairs(quest.SpecialObjectives or {}) do
        if objective.Optional and QuestiePlayer.currentQuestlog[quest.Id] == quest and _IsQuestInLog(quest.Id)
            and not quest.HideIcons and not (Questie.db.char.hidden and Questie.db.char.hidden[quest.Id])
            and QuestieQuest:ShouldShowQuestNotes(quest.Id) then
            local status = quest:IsComplete()
            if status == 0 or (status == 1 and not next(quest.ObjectiveData or {})) then
                _RunPopulateObjective(quest, 0, objective, true)
            end
        end
    end
end

local function _HasVisibleSpawnInZone(spawns)
    if not spawns then
        return true
    end

    for _, spawn in pairs(spawns) do
        if Phasing.IsSpawnDataVisible(spawn) then
            return true
        end
    end

    return false
end

local NOP_FUNCTION = function()
end

-- forward declaration
local _UnloadAlreadySpawnedIcons
local _RegisterObjectiveTooltips, _DetermineIconsToDraw, _GetIconsSortedByDistance
local _DrawObjectiveIcons, _DrawObjectiveWaypoints

local HBD = QuestieCompat.HBD or LibStub("HereBeDragonsQuestie-2.0")

-- Number of quest/icon operations to process before yielding when running in a coroutine.
local TICKS_PER_YIELD = 60

function QuestieQuest:Initialize()
    Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest]: Getting all completed quests")
    Questie.db.char.complete = GetQuestsCompleted()

    QuestieProfessions:Update()
    QuestieReputation:Update(true)
end

---@param category AutoBlacklistString
function QuestieQuest.ResetAutoblacklistCategory(category)
    Questie.Debug(Questie.DEBUG_SPAM, "[QuestieQuest]: Resetting autoblacklist category", category)
    for questId, questCategory in pairs(QuestieDB.autoBlacklist) do
        if questCategory == category then
            QuestieDB.autoBlacklist[questId] = nil
        end
    end
end

function QuestieQuest:ToggleNotes(showIcons)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:ToggleNotes] showIcons:", showIcons)
    ThreadLib.ThreadInstant(function()
        QuestieQuest:GetAllQuestIds() -- add notes that weren't added from previous hidden state

        if showIcons then
            _QuestieQuest:_ShowQuestIcons()
            _QuestieQuest:ShowManualIcons()
            AvailableQuests.CalculateAndDrawAll()
        else
            _QuestieQuest:_HideQuestIcons()
            _QuestieQuest:HideManualIcons()
        end
    end)
end

---Toggles icons on one map. When globally hidden, restore only the requested map.
function QuestieQuest:ToggleMapIcons(minimap)
    local profile = Questie.db.profile
    local key = minimap and "enableMiniMapIcons" or "enableMapIcons"
    if not profile.enabled then
        local otherKey = minimap and "enableMapIcons" or "enableMiniMapIcons"
        profile[otherKey] = false
        profile[key] = true
        profile.enabled = true
    else
        profile[key] = not profile[key]
    end

    self:RefreshQuestIconVisibility()
    self:RefreshManualIconVisibility()
end

---Updates all quest icons to ensure they are correctly shown/hidden
---@param showIcons boolean @ Whether to show or hide the icons
function QuestieQuest.ToggleQuestNotes(showIcons)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest.ToggleQuestNotes] showIcons:", showIcons)
    ThreadLib.ThreadInstant(function()
        QuestieQuest:GetAllQuestIds() -- add notes that weren't added from previous hidden state

        if showIcons then
            _QuestieQuest:_ShowQuestIcons()
        else
            _QuestieQuest:_HideQuestIcons()
        end
    end)
end

local function _GetFocusQuestId(focus)
    if type(focus) == "number" then return focus end
    if type(focus) == "string" then return tonumber(focus:match("^(%d+)%s+%d+$")) end
end

---Refreshes visibility for existing quest icons without rebuilding quest notes.
---@param previousFocus number|string|nil @The tracker focus before a focus change, if supplied
function QuestieQuest:RefreshQuestIconVisibility(previousFocus)
    ThreadLib.Thread(function()
        local frames
        if Questie.db.profile.hideUnfocusedQuestObjectiveIcons and previousFocus then
            local previousId = _GetFocusQuestId(previousFocus)
            local focusedId = _GetFocusQuestId(Questie.db.char.TrackerFocus)
            local questLog = QuestiePlayer.currentQuestlog
            if previousId and focusedId and questLog[previousId] and questLog[focusedId] then
                -- Other quests stay filtered. Swap the two affected groups before either pass can yield.
                frames = {
                    [previousId] = QuestieMap.questIdFrames[previousId],
                    [focusedId] = QuestieMap.questIdFrames[focusedId],
                }
            end
        end
        local restored = frames and {}
        _QuestieQuest:_HideQuestIcons(frames)
        _QuestieQuest:_ShowQuestIcons(frames, restored)
        if restored and #restored > 0 then
            QuestieCompat.HBDPins:RefreshRestoredPins(restored)
        end
        if QuestiePartyObjectives.ScheduleUpdate then QuestiePartyObjectives:ScheduleUpdate() end
    end, 0, "Error in QuestieQuest.RefreshQuestIconVisibility")
end

local function _GetValidQuestFrame(questId, frameList, frameName)
    local icon = _G[frameName]
    if icon and icon.data then
        return icon
    end

    if frameList then
        frameList[frameName] = nil
    end

    if QuestieMap.questIdFrames[questId] and not next(QuestieMap.questIdFrames[questId]) then
        QuestieMap.questIdFrames[questId] = nil
    end

    return nil
end

function _QuestieQuest:_ShowQuestIcons(frames, restored)
    local trackerHiddenQuests = Questie.db.char.TrackerHiddenQuests
    local yieldCount = 0
    for questId, frameList in pairs(frames or QuestieMap.questIdFrames) do
        if (not trackerHiddenQuests) or (not trackerHiddenQuests[questId]) then -- Skip quests which are completely hidden from the Tracker menu
            for _, frameName in pairs(frameList) do -- this may seem a bit expensive, but its actually really fast due to the order things are checked
                ---@type IconFrame
                local icon = _GetValidQuestFrame(questId, frameList, frameName)
                if icon then
                    local objectiveString = tostring(questId) .. " " .. tostring(icon.data.ObjectiveIndex)
                    if (not Questie.db.char.TrackerHiddenObjectives) or (not Questie.db.char.TrackerHiddenObjectives[objectiveString]) then
                        if icon.hidden and (not icon:ShouldBeHidden()) then
                            icon:FakeShow()
                            if restored then restored[#restored + 1] = icon end
                        end
                        if (icon.data.QuestData.FadeIcons or (icon.data.ObjectiveData and icon.data.ObjectiveData.FadeIcons)) and icon.data.Type ~= "complete" then
                            icon:FadeOut()
                        else
                            icon:FadeIn()
                        end
                    end
                end
            end
        end

        yieldCount = yieldCount + 1
        if yieldCount >= TICKS_PER_YIELD and coRunning() then
            yieldCount = 0
            coYield()
        end
    end
end

-- Manual markers follow map visibility and exploration without quest-specific filters.
local function _ShouldShowManualIcon(icon, category)
    local profile = Questie.db.profile
    if not profile.enabled then return false end
    if icon.miniMapIcon then
        if not profile.enableMiniMapIcons then return false end
    elseif not profile.enableMapIcons then
        return false
    end
    return not QuestieMap.utils.IsManualIconUnexplored(category, icon.UiMapID, icon.x, icon.y)
end

function _QuestieQuest:ShowManualIcons()
    for category, townsfolk in pairs(QuestieMap.manualFrames) do
        for _, frameList in pairs(townsfolk) do
            for _, frameName in pairs(frameList) do
                local icon = _G[frameName];
                if icon ~= nil and icon.hidden and _ShouldShowManualIcon(icon, category) then
                    icon:FakeShow()
                end
            end
        end
    end
end

function _QuestieQuest:_HideQuestIcons(frames)
    local yieldCount = 0
    for questId, frameList in pairs(frames or QuestieMap.questIdFrames) do
        for _, frameName in pairs(frameList) do -- this may seem a bit expensive, but its actually really fast due to the order things are checked
            local icon = _GetValidQuestFrame(questId, frameList, frameName)
            if icon and (not icon.hidden) and icon:ShouldBeHidden() then -- check for function to make sure its a frame
                -- Hides Objective Icons
                icon:FakeHide()
            end
            if icon then
                if (icon.data.QuestData.FadeIcons or (icon.data.ObjectiveData and icon.data.ObjectiveData.FadeIcons)) and icon.data.Type ~= "complete" then
                    icon:FadeOut()
                else
                    icon:FadeIn()
                end
            end
        end

        yieldCount = yieldCount + 1
        if yieldCount >= TICKS_PER_YIELD and coRunning() then
            yieldCount = 0
            coYield()
        end
    end
end

--- Shows all quest icons asynchronously.
function QuestieQuest:ShowQuestIcons()
    assert(coRunning(), "ShowQuestIcons must be called from a coroutine")
    _QuestieQuest:_ShowQuestIcons()
end

--- Hides all quest icons asynchronously.
function QuestieQuest:HideQuestIcons()
    assert(coRunning(), "HideQuestIcons must be called from a coroutine")
    _QuestieQuest:_HideQuestIcons()
end

function _QuestieQuest:HideManualIcons()
    for category, townsfolk in pairs(QuestieMap.manualFrames) do
        for _, frameList in pairs(townsfolk) do
            for _, frameName in pairs(frameList) do
                local icon = _G[frameName];
                if icon ~= nil and (not icon.hidden) and not _ShouldShowManualIcon(icon, category) then
                    icon:FakeHide()
                end
            end
        end
    end
end

local manualVisibilityRefresh
local MANUAL_VISIBILITY_SLICE_MS = 4

function QuestieQuest:RefreshManualIconVisibility()
    if manualVisibilityRefresh then
        manualVisibilityRefresh:Cancel()
        manualVisibilityRefresh = nil
    end

    if not Questie.db.profile.hideUnexploredMapIcons then
        _QuestieQuest:HideManualIcons()
        _QuestieQuest:ShowManualIcons()
        return
    end

    -- An uncached legacy overlay lookup can redraw the open world map. Spread
    -- the scan across frames and recheck each list in case its pins were removed.
    local lists = {}
    for category, groups in pairs(QuestieMap.manualFrames) do
        for id, frames in pairs(groups) do
            lists[#lists + 1] = {category = category, id = id, frames = frames}
        end
    end
    if #lists == 0 then return end

    manualVisibilityRefresh = ThreadLib.ThreadCallbackInstant(function()
        local sliceStart = debugprofilestop()
        for _, list in ipairs(lists) do
            for _, frameName in ipairs(list.frames) do
                local groups = QuestieMap.manualFrames[list.category]
                if not groups or groups[list.id] ~= list.frames then break end

                local icon = _G[frameName]
                if icon then
                    if _ShouldShowManualIcon(icon, list.category) then
                        if icon.hidden then icon:FakeShow() end
                    elseif not icon.hidden then
                        icon:FakeHide()
                    end
                end

                if debugprofilestop() - sliceStart >= MANUAL_VISIBILITY_SLICE_MS then
                    coYield()
                    sliceStart = debugprofilestop()
                end
            end
        end
    end, function()
        manualVisibilityRefresh = nil
    end, "QuestieQuest.RefreshManualIconVisibility")
end

function QuestieQuest:ClearAllNotes()
    for questId in pairs(QuestiePlayer.currentQuestlog) do
        local quest = QuestieDB.GetQuest(questId)

        if quest then
            for _, s in pairs(quest.Objectives) do
                s.AlreadySpawned = {}
            end

            if next(quest.SpecialObjectives) then
                for _, s in pairs(quest.SpecialObjectives) do
                    s.AlreadySpawned = {}
                end
            end
        end
    end

    local frameInfos = {}
    for questId, frameList in pairs(QuestieMap.questIdFrames) do
        for _, frameName in pairs(frameList) do
            local icon = _G[frameName]
            if icon and icon.Unload and icon.data then
                frameInfos[#frameInfos + 1] = {
                    questId = questId,
                    name = frameName,
                    frame = icon,
                    data = icon.data,
                }
            end
        end
    end

    local yieldCount = 0
    for _, frameInfo in ipairs(frameInfos) do
        local frameList = QuestieMap.questIdFrames[frameInfo.questId]
        if frameList and frameList[frameInfo.name] and frameInfo.frame.data == frameInfo.data then
            QuestieFramePool:UnloadFrame(frameInfo.frame)
            yieldCount = yieldCount + 1
            if yieldCount >= (TICKS_PER_YIELD / 6) and coRunning() then
                yieldCount = 0
                coYield()
            end
        end
    end

    for questId, frameList in pairs(QuestieMap.questIdFrames) do
        if not next(frameList) then
            QuestieMap.questIdFrames[questId] = nil
        end
    end
end

function QuestieQuest:ClearAllToolTips()
    for questId in pairs(QuestiePlayer.currentQuestlog) do
        local quest = QuestieDB.GetQuest(questId)

        if quest then
            if quest.Objectives then
                for _, objective in pairs(quest.Objectives) do
                    if objective.hasRegisteredTooltips then
                        objective.hasRegisteredTooltips = false
                    end

                    if objective.registeredItemTooltips then
                        objective.registeredItemTooltips = false
                    end
                end
            end

            if quest.ObjectiveData then
                for _, objective in pairs(quest.ObjectiveData) do
                    if objective.hasRegisteredTooltips then
                        objective.hasRegisteredTooltips = false
                    end

                    if objective.registeredItemTooltips then
                        objective.registeredItemTooltips = false
                    end
                end
            end

            if next(quest.SpecialObjectives) then
                for _, objective in pairs(quest.SpecialObjectives) do
                    if objective.hasRegisteredTooltips then
                        objective.hasRegisteredTooltips = false
                    end

                    if objective.registeredItemTooltips then
                        objective.registeredItemTooltips = false
                    end
                end
            end
        end
    end

    QuestieTooltips.lookupByKey = {}
    QuestieTooltips.lookupKeysByQuestId = {}
    AvailableQuests.MarkQuestStartTooltipsDirty()
end

-- This is only needed for SmoothReset(), normally special objectives don't need to update
---@param questId number
local function _UpdateSpecials(questId)
    local quest = QuestieDB.GetQuest(questId)
    if quest and next(quest.SpecialObjectives) then
        for _, objective in pairs(quest.SpecialObjectives) do
            _RunPopulateObjective(quest, 0, objective, true)
        end
    end
end

function QuestieQuest:SmoothReset()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:SmoothReset]")
    if QuestieQuest._isResetting then
        QuestieQuest._resetAgain = true
        return
    end
    QuestieQuest._isResetting = true
    QuestieQuest._resetNeedsAvailables = false
    QuestieQuest._clearAllNotesFailed = false
    local resetQuestIds, resetQuestIndex = {}, 1

    -- bit of a hack (there has to be a better way to do logic like this
    QuestieDBMIntegration:ClearAll()
    local stepTable = {
        function()
            -- Wait until game cache has quest log okay.
            return QuestLogCache.TestGameCache()
        end,
        function()
            return #QuestieMap._mapDrawQueue == 0 and #QuestieMap._minimapDrawQueue == 0 -- wait until draw queue is finished
        end,
        function()
            QuestieQuest._clearAllNotesDone = false
            ThreadLib.ThreadCallbackInstant(function()
                QuestieQuest:ClearAllNotes()
            end, function(success)
                QuestieQuest._clearAllNotesDone = success == true
                QuestieQuest._clearAllNotesFailed = not success
            end)
            QuestieQuest:ClearAllToolTips()
            return true
        end,
        function()
            return QuestieQuest._clearAllNotesDone == true or QuestieQuest._clearAllNotesFailed == true
        end,
        function()
            QuestieMenu:OnLogin(true) -- remove icons
            return true
        end,
        function()
            return #QuestieMap._mapDrawQueue == 0 and #QuestieMap._minimapDrawQueue == 0 -- wait until draw queue is finished
        end,
        function()
            -- Rebuild derived completion from the current native log, not the retained database objects.
            for _, quest in pairs(QuestiePlayer.currentQuestlog) do
                if type(quest) == "table" then
                    quest.WasComplete = nil
                    quest.isComplete = nil
                end
            end
            QuestiePlayer.currentQuestlog = {}

            --- reset the blacklist
            QuestieDB.autoBlacklist = {}

            -- make sure complete db is correct
            Questie.db.char.complete = GetQuestsCompleted()
            QuestieProfessions:Update()
            QuestieReputation:Update(true)

            -- populate QuestiePlayer.currentQuestlog
            QuestieQuest:GetAllQuestIdsNoObjectives()
            for questId in pairs(QuestiePlayer.currentQuestlog) do
                resetQuestIds[#resetQuestIds + 1] = questId
            end
            return true
        end,
        function()
            QuestieMenu:OnLogin()
            return true
        end,
        function()
            QuestieQuest._resetNeedsAvailables = true
            AvailableQuests.CalculateAndDrawAll(function(success)
                QuestieQuest._resetNeedsAvailables = false
                if not success then
                    Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieQuest:SmoothReset] Available quest refresh failed")
                end
            end)
            return true
        end,
        function()
            for _ = 1, 64 do
                local questId = resetQuestIds[resetQuestIndex]
                if questId then
                    resetQuestIndex = resetQuestIndex + 1
                    -- A turn-in between ticker steps can remove both membership and cached objectives.
                    if QuestiePlayer.currentQuestlog[questId] and QuestLogCache.TryGetQuest(questId) then
                        QuestieQuest:CheckQuestSourceItem(questId, true)
                        QuestieQuest:UpdateQuest(questId)
                        _UpdateSpecials(questId)
                    end
                else
                    QuestieCombatQueue:Queue(function()
                        C_Timer.After(2.0, function()
                            QuestieTracker:Update()
                        end)
                    end)
                    break
                end
            end
            return resetQuestIds[resetQuestIndex] == nil
        end,
        function()
            return (not QuestieQuest._resetNeedsAvailables) and #QuestieMap._mapDrawQueue == 0 and #QuestieMap._minimapDrawQueue == 0
        end,
        function()
            QuestieQuest._isResetting = nil
            if QuestieQuest._resetAgain then
                QuestieQuest._resetAgain = nil
                QuestieQuest:SmoothReset()
            elseif QuestiePartyObjectives.ScheduleUpdate then
                QuestiePartyObjectives:ScheduleUpdate()
            end
            return true
        end
    }
    local step = 1
    local ticker
    ticker = C_Timer.NewTicker(0.01, function()
        if stepTable[step]() then
            step = step + 1
            if not stepTable[step] then
                ticker:Cancel()
            end
        end
        if QuestieQuest._resetAgain and not QuestieQuest._resetNeedsAvailables then -- we can stop the current reset
            ticker:Cancel()
            QuestieQuest._resetAgain = nil
            QuestieQuest._isResetting = nil
            QuestieQuest:SmoothReset()
        end
    end)
end

---@param questId number
---@return boolean
function QuestieQuest:IsQuestTracked(questId)
    if not Questie.db.profile.trackerEnabled then
        local index = QuestieCompat.GetQuestLogIndexByID(questId)
        return index and index > 0 and (IsQuestWatched(index) and true or false) or false
    end

    local autoWatch = Questie.db.profile.autoTrackQuests
    local trackedAuto = autoWatch and (not Questie.db.char.AutoUntrackedQuests or not Questie.db.char.AutoUntrackedQuests[questId])
    local trackedManual = not autoWatch and (Questie.db.char.TrackedQuests and Questie.db.char.TrackedQuests[questId])
    return (trackedAuto or trackedManual) and true or false
end

---@param questId number
---@return boolean
function QuestieQuest:ShouldShowQuestNotes(questId)
    if not Questie.db.profile.hideUntrackedQuestsMapIcons then
        return true
    end

    return QuestieQuest:IsQuestTracked(questId)
end

function QuestieQuest:HideQuest(id)
    Questie.db.char.hidden[id] = true
    AvailableQuests.RemoveQuest(id)
    CommsVisibility:ScheduleSnapshot("HIDE_QUEST")
end

function QuestieQuest:UnhideQuest(id)
    Questie.db.char.hidden[id] = nil
    CommsVisibility:ScheduleSnapshot("UNHIDE_QUEST")
    AvailableQuests.CalculateAndDrawAll()
end

---@param questId number
function QuestieQuest:UpdateQuest(questId)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:UpdateQuest]", questId)

    ---@type Quest
    local quest = QuestieDB.GetQuest(questId)

    -- Completion history can outlive a daily reset or server-side reacceptance.
    -- A quest still in the live log must continue to update its objective icons.
    if quest and (not Questie.db.char.complete[questId] or _IsQuestInLog(questId)) then
        if not QuestLogCache.TryGetQuest(questId) then return end
        local acceptance = QuestLifecycle.GetAcceptance(questId)
        QuestieQuest:PopulateQuestLogInfo(quest)

        local isComplete = quest:IsComplete()
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:UpdateQuest] QuestDB:IsComplete() flag is: " .. isComplete)

        if isComplete == 1 then
            -- Quest is complete
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:UpdateQuest] Quest is: Complete!")

            -- Update state before starting asynchronous frame cleanup so later events
            -- cannot observe the old incomplete state while the cleanup is running.
            quest.WasComplete = true

            -- Register tooltips synchronously so quest removal cannot invalidate QuestLogCache first.
            QuestieQuest.RegisterObjectiveTooltips(quest)
            -- The broadcast reads QuestLogCache, which a quick turn-in can remove before cleanup finishes.
            Questie:SendMessage("QC_ID_BROADCAST_QUEST_UPDATE", questId)

            -- Only remove the map icons, but keep the tooltips
            _UnloadQuestFrames(questId, function()
                if QuestLifecycle.IsCurrentAcceptance(questId, acceptance) and quest.WasComplete
                    and QuestLogCache.TryGetQuest(questId) then
                    QuestieQuest:AddFinisher(quest)
                    _UpdateOptionalTravelHints(quest)
                end
            end)
        elseif isComplete == -1 then
            -- Failed quests should be shown as available again
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:UpdateQuest] Quest has: Failed!")

            AvailableQuests.RecreateFailedQuest(quest)

            -- Reset any collapsed quest flags
            if Questie.db.char.collapsedQuests then
                Questie.db.char.collapsedQuests[questId] = nil
            end

            Questie:SendMessage("QC_ID_BROADCAST_QUEST_UPDATE", questId)
        elseif isComplete == 0 then
            -- Quest was somehow reset back to incomplete after being completed (quest.WasComplete == true).
            -- Only treat a missing source item as a reset for quests without regular quest log objectives.
            -- Some quests legitimately replace their source item while progressing an objective.
            local questLogObjectives = QuestLogCache.GetQuestObjectives(questId)
            local hasQuestLogObjectives = questLogObjectives and next(questLogObjectives) ~= nil
            local sourceItemMissing = quest and not hasQuestLogObjectives and quest.sourceItemId > 0 and QuestieQuest:CheckQuestSourceItem(questId) == false

            if quest and (quest.WasComplete or sourceItemMissing) then
                Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:UpdateQuest] Quest was once complete or Quest Item(s) were removed. Resetting quest.")

                -- Reset quest objectives and quest flags before asynchronous cleanup.
                QuestLifecycle.InvalidateQuestWork(questId)
                quest.Objectives = {}
                quest.WasComplete = nil
                quest.isComplete = nil

                QuestieQuest:CheckQuestSourceItem(questId, true)

                -- Reset any collapsed quest flags
                if Questie.db.char.collapsedQuests then
                    Questie.db.char.collapsedQuests[questId] = nil
                end

                QuestLifecycle.RemoveFramesOfLoggedQuest(questId, function(current)
                    QuestieQuest:PopulateQuestLogInfo(quest)
                    if not current() then return end
                    QuestieQuest:PopulateObjectiveNotes(quest)
                    if not current() then return end
                    AutoRoute.ScheduleUpdate()
                    Questie:SendMessage("QC_ID_BROADCAST_QUEST_UPDATE", questId)
                    AvailableQuests.CalculateAndDrawAll(nil, true)
                end)
            else
                -- Sometimes objective(s) are all complete but the quest doesn't get flagged as "1". So far the only
                -- quests I've found that does this are quests involving an item(s). Checks all objective(s) and if they
                -- are all complete, simulate a "Complete Quest" so the quest finisher appears on the map.
                local allObjectivesComplete = false
                if quest.Objectives and #quest.Objectives > 0 then
                    local numCompleteObjectives = 0

                    for i = 1, #quest.Objectives do
                        if quest.Objectives[i] and quest.Objectives[i].Completed and quest.Objectives[i].Completed == true then
                            numCompleteObjectives = numCompleteObjectives + 1
                        end
                    end

                    if numCompleteObjectives == #quest.Objectives then
                        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:UpdateQuest] All Quest Objective(s) are Complete! Manually setting quest to Complete!")

                        -- Update state before starting asynchronous frame cleanup.
                        quest.WasComplete = true
                        quest.isComplete = true
                        allObjectivesComplete = true

                        -- Register tooltips synchronously so quest removal cannot invalidate QuestLogCache first.
                        QuestieQuest.RegisterObjectiveTooltips(quest)
                        Questie:SendMessage("QC_ID_BROADCAST_QUEST_UPDATE", questId)

                        -- Only remove the map icons, but keep the tooltips
                        _UnloadQuestFrames(questId, function()
                            if QuestLifecycle.IsCurrentAcceptance(questId, acceptance) and quest.WasComplete
                                and QuestLogCache.TryGetQuest(questId) then
                                QuestieQuest:AddFinisher(quest)
                                _UpdateOptionalTravelHints(quest)
                            end
                        end)
                    else
                        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:UpdateQuest] Quest Objective Status is: " .. numCompleteObjectives .. ", out of: " .. #quest.Objectives .. ". No updates required.")
                    end
                end

                if not allObjectivesComplete then
                    if QuestieQuest:ShouldShowQuestNotes(questId) then
                        QuestieQuest:UpdateObjectiveNotes(quest)
                    else
                        QuestieTooltips:RemoveQuest(questId)
                    end
                    Questie:SendMessage("QC_ID_BROADCAST_QUEST_UPDATE", questId)
                end
            end
        end
    end
end

---@param questId number
function QuestieQuest:SetObjectivesDirty(questId)
    local quest = QuestieDB.GetQuest(questId)

    if quest then
        for _, objective in pairs(quest.Objectives) do
            objective.isUpdated = false
        end
    end
end

-- World/story changes can move a questgiver without changing the quest's gate.
-- Refresh accepted quests too, including their turn-in and navigation targets.
function QuestieQuest:RefreshSpawnVisibility(affectedSpawns)
    local function affected(spawns)
        return Phasing.HasDynamicSpawns(spawns) and (not affectedSpawns or affectedSpawns(spawns))
    end
    for questId, quest in pairs(QuestiePlayer.currentQuestlog or {}) do
        local changed = false
        if quest.Finisher and quest.Finisher.Type == "monster" then
            local npc = QuestieDB:GetNPC(quest.Finisher.Id)
            changed = npc and affected(npc.spawns) or false
        elseif quest.Finisher and quest.Finisher.Type == "object" then
            local object = QuestieDB:GetObject(quest.Finisher.Id)
            changed = object and affected(object.spawns) or false
        end
        for _, npcId in ipairs(quest.Starts and quest.Starts.NPC or {}) do
            local npc = QuestieDB:GetNPC(npcId)
            changed = npc and affected(npc.spawns) or changed
        end
        for _, objectId in ipairs(quest.Starts and quest.Starts.GameObject or {}) do
            local object = QuestieDB:GetObject(objectId)
            changed = object and affected(object.spawns) or changed
        end
        for _, objectives in ipairs({quest.Objectives or {}, quest.SpecialObjectives or {}}) do
            for _, objective in pairs(objectives) do
                for _, spawnData in pairs(objective.spawnList or {}) do
                    changed = affected(spawnData.Spawns) or changed
                end
            end
        end
        if changed then
            for _, objectives in ipairs({quest.Objectives or {}, quest.SpecialObjectives or {}}) do
                for _, objective in pairs(objectives) do
                    objective.isUpdated = false
                    -- A hidden objective may have a spawn cache but no map frames
                    -- for UnloadQuestFrames to clear. Invalidate pending draws too.
                    objective.AlreadySpawned = {}
                end
            end
            _UnloadQuestFrames(questId, function()
                if QuestiePlayer.currentQuestlog[questId] == quest and _IsQuestInLog(questId) then
                    self:PopulateObjectiveNotes(quest)
                end
            end)
        end
    end
end

QuestieQuest.RefreshWintergraspSpawnVisibility = QuestieQuest.RefreshSpawnVisibility

-- NPC overrides replace spawn tables while accepted quests retain their objects.
-- Refresh entries in place so multi-source extras and item objectives keep all
-- their other sources, icons and progress. Tooltip keys distinguish NPC/object IDs.
---@param changedNpcs table<NpcId, boolean>
function QuestieQuest:RefreshNPCSpawns(changedNpcs)
    for questId, quest in pairs(QuestiePlayer.currentQuestlog or {}) do
        local affected = quest.Finisher and quest.Finisher.Type == "monster" and changedNpcs[quest.Finisher.Id]
        for _, npcId in ipairs(quest.Starts and quest.Starts.NPC or {}) do
            affected = changedNpcs[npcId] or affected
        end
        for _, objectives in ipairs({quest.Objectives or {}, quest.SpecialObjectives or {}}) do
            for _, objective in pairs(objectives) do
                for _, spawnData in pairs(objective.spawnList or {}) do
                    if changedNpcs[spawnData.Id] and spawnData.TooltipKey == "m_" .. spawnData.Id then
                        local source = _QuestieQuest.objectiveSpawnListCallTable.monster(spawnData.Id, objective)
                        local npc = source and source[spawnData.Id]
                        if npc then
                            spawnData.Spawns, spawnData.Waypoints = npc.Spawns, npc.Waypoints
                        end
                        affected = true
                    end
                end
            end
        end
        if affected then
            for _, objectives in ipairs({quest.Objectives or {}, quest.SpecialObjectives or {}}) do
                for _, objective in pairs(objectives) do
                    -- Invalidate queued work even for objectives without visible frames.
                    objective.AlreadySpawned = {}
                end
            end
            _UnloadQuestFrames(questId, function()
                if QuestiePlayer.currentQuestlog[questId] == quest and _IsQuestInLog(questId)
                    and not Questie.db.char.hidden[questId] and self:ShouldShowQuestNotes(questId) then
                    if quest:IsComplete() == 1 then
                        self:AddFinisher(quest)
                    elseif quest:IsComplete() == 0 then
                        self:UpdateObjectiveNotes(quest)
                    end
                end
            end)
        end
    end
end

-- Shared setup for login and quests recovered without an acceptance event.
function QuestieQuest:AddToQuestLog(quest)
    local questId = quest.Id
    QuestiePlayer.currentQuestlog[questId] = quest
    if quest:IsComplete() == -1 then
        self:UpdateQuest(questId)
        return
    end

    self:CheckQuestSourceItem(questId, true)
    self:PopulateQuestLogInfo(quest)

    local hiddenQuests = Questie.db.char.TrackerHiddenQuests or {}
    local hiddenObjectives = Questie.db.char.TrackerHiddenObjectives or {}
    if hiddenQuests[questId] then quest.HideIcons = true end
    for _, objectives in ipairs({quest.Objectives, quest.SpecialObjectives}) do
        for _, objective in pairs(objectives) do
            if hiddenObjectives[tostring(questId) .. " " .. tostring(objective.Index)] then
                objective.HideIcons = true
            end
        end
    end
    if self:ShouldShowQuestNotes(questId) then
        self:PopulateObjectiveNotes(quest)
    else
        QuestieTooltips:RemoveQuest(questId)
    end
end

--Run this if you want to update the entire table
function QuestieQuest:GetAllQuestIds()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Getting all quests")

    assert(coRunning(), "GetAllQuestIds must be called from a coroutine")

    -- Keep still-logged quests visible to tooltip and lifecycle consumers while the rebuild yields.
    for questId in pairs(QuestiePlayer.currentQuestlog) do
        if not QuestLogCache.TryGetQuest(questId) or not _IsQuestInLog(questId) then
            QuestiePlayer.currentQuestlog[questId] = nil
            QuestLifecycle.InvalidateQuestWork(questId)
        end
    end

    local questSnapshots = {}
    for questId, data in pairs(QuestLogCache.questLog_DO_NOT_MODIFY) do
        questSnapshots[questId] = {
            cache = data,
            quest = QuestiePlayer.currentQuestlog[questId],
            acceptance = QuestLifecycle.GetAcceptance(questId),
        }
    end

    local yieldCounter = 0
    for questId, snapshot in pairs(questSnapshots) do
        -- Removal or reacceptance can replace both cache data and ownership while another quest is drawn.
        if QuestLogCache.TryGetQuest(questId) == snapshot.cache and _IsQuestInLog(questId)
            and QuestiePlayer.currentQuestlog[questId] == snapshot.quest
            and (not snapshot.acceptance or QuestLifecycle.IsCurrentAcceptance(questId, snapshot.acceptance))
            and QuestieDB.HasQuestData(questId) then
            --Keep the object in the questlog to save searching
            local quest = QuestieDB.GetQuest(questId)

            if quest then
                self:AddToQuestLog(quest)
            end

            Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest] Adding the quest", questId, QuestiePlayer.currentQuestlog[questId])
        end

        yieldCounter = yieldCounter + 1
        if yieldCounter >= 5 then
            yieldCounter = 0
            coYield()
        end
    end

    QuestieCombatQueue:Queue(function()
        QuestieTracker:Update()
    end)

    -- This function is yieldable and must not be wrapped with hooksecurefunc on Lua 5.1.
    if Questie.db.profile.nameplateEnabled then
        QuestieNameplate:UpdateNameplate()
    end
end

-- This checks and manually adds quest item tooltips for sourceItems
local function _IsItemInQuestLogObjectives(quest, itemId)
    local questObjectives = QuestieQuest:GetAllLeaderBoardDetails(quest.Id) or {}

    for objectiveIndex, objective in pairs(questObjectives) do
        local objectiveData = quest.ObjectiveData and quest.ObjectiveData[objectiveIndex]

        if objectiveData and objectiveData.Type == "item" and objectiveData.Id == itemId and objective.type == "item" then
            return true
        end
    end

    return false
end

local function _AddSourceItemObjective(quest)
    if quest.sourceItemId then
        -- Save the itemObjective table from the quests objectives table
        local objectives = QuestieDB.QueryQuestSingle(quest.Id, "objectives")[3]

        -- Look for an itemObjective Id that matches sourceItemId - if found exit
        if objectives then
            for _, itemObjectiveIndex in pairs(objectives) do
                for _, itemObjectiveId in pairs(itemObjectiveIndex) do
                    if itemObjectiveId == quest.sourceItemId and _IsItemInQuestLogObjectives(quest, quest.sourceItemId) then
                        Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:_AddSourceItemObjective] This item is already part of a quest objective.")
                        return
                    end
                end
            end
        end

        local item = QuestieDB.QueryItemSingle(quest.sourceItemId, "name") --local item = QuestieDB:GetItem(quest.sourceItemId);

        if item then
            Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:_AddSourceItemObjective] Adding Source Item Id for:", quest.sourceItemId)

            -- We fake an objective for the sourceItems because this allows us
            -- to simply reuse "QuestieTooltips:GetTooltip".
            -- This should be all the data required for the tooltip
            local fakeObjective = {
                Id = quest.Id,
                IsSourceItem = true,
                QuestData = quest,
                Index = 1,
                Needed = 1,
                Collected = 1,
                text = item,
                Description = item
            }

            QuestieTooltips:RegisterObjectiveTooltip(quest.Id, "i_" .. quest.sourceItemId, fakeObjective);
        end
    end
end

-- This checks and manually adds quest item tooltips for SpellItems
local function _AddSpellItemObjective(quest)
    if quest.SpellItemId then
        local spellobjectives = QuestieDB.QueryQuestSingle(quest.Id, "objectives")[6]

        if spellobjectives then
            local depthIndex = 1 -- TODO: What is better for this?
            local fakeObjective = {
                Id = quest.Id,
                IsSourceItem = true,
                QuestData = quest,
                Index = 1,
                Needed = quest.Objectives[depthIndex].Needed,
                Collected = quest.Objectives[depthIndex].Collected,
                text = nil,
                Description = quest.Objectives[depthIndex].Description,
            }

            QuestieTooltips:RegisterObjectiveTooltip(quest.Id, "i_" .. quest.SpellItemId, fakeObjective);
            return
        end
    end
end

-- This checks and manually adds quest item tooltips for requiredSourceItems
local function _AddRequiredSourceItemObjective(quest)
    if quest.requiredSourceItems then
        local objectives = (QuestieDB.QueryQuestSingle(quest.Id, "objectives") or {})[3]
        for index, requiredSourceItemId in pairs(quest.requiredSourceItems) do
            local alreadyTracked = quest.sourceItemId == requiredSourceItemId
            if objectives then
                for _, itemObjective in pairs(objectives) do
                    if itemObjective[1] == requiredSourceItemId then
                        alreadyTracked = true
                        break
                    end
                end
            end

            -- Skip only this item; later tools still need their quest tooltips.
            local item = not alreadyTracked and QuestieDB.QueryItemSingle(requiredSourceItemId, "name")

            if item then
                Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:_AddRequiredSourceItemObjective] Adding Source Item Id for:", requiredSourceItemId)

                -- We fake an objective for the requiredSourceItem because this allows us
                -- to simply reuse "QuestieTooltips:GetTooltip".
                -- This should be all the data required for the tooltip
                local fakeObjective = {
                    Id = quest.Id,
                    IsRequiredSourceItem = true,
                    QuestData = quest,
                    Index = index,
                    text = item,
                    Description = item
                }

                QuestieTooltips:RegisterObjectiveTooltip(quest.Id, "i_" .. requiredSourceItemId, fakeObjective);
            end
        end
    end
end

function QuestieQuest:GetAllQuestIdsNoObjectives()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Getting all quests without objectives")
    QuestiePlayer.currentQuestlog = {}

    for questId, data in pairs(QuestLogCache.questLog_DO_NOT_MODIFY) do -- DO NOT MODIFY THE RETURNED TABLE
        if QuestieDB.HasQuestData(questId) then
            --Keep the object in the questlog to save searching
            local quest = QuestieDB.GetQuest(questId)
            if quest then
                QuestiePlayer.currentQuestlog[questId] = quest
                _AddSourceItemObjective(quest)
                _AddRequiredSourceItemObjective(quest)
            end

            Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest] Adding the quest", questId, QuestiePlayer.currentQuestlog[questId])
        end
    end
end

-- iterate all notes, update / remove as needed
---@param quest Quest
function QuestieQuest:UpdateObjectiveNotes(quest)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] UpdateObjectiveNotes:", quest.Id)
    local function updateTracker()
        QuestieCombatQueue:Queue(function()
            QuestieTracker:Update()
        end)
    end

    for objectiveIndex, objective in pairs(quest.Objectives) do
        _RunPopulateObjective(quest, objectiveIndex, objective, false, updateTracker)
    end

    if next(quest.SpecialObjectives) then
        for _, objective in pairs(quest.SpecialObjectives) do
            _RunPopulateObjective(quest, 0, objective, true, updateTracker)
        end
    end
end

-- Register tooltips for completed quest objectives synchronously without reading QuestLogCache.
-- Completed objectives are already populated, so only their spawn data and tooltips are needed.
---@param quest Quest
function QuestieQuest.RegisterObjectiveTooltips(quest)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] RegisterObjectiveTooltips:", quest.Id)

    for objectiveIndex, objective in pairs(quest.Objectives) do
        if not objective.Index then
            objective.Index = objectiveIndex
        end

        local objectiveData = quest.ObjectiveData[objective.Index] or objective
        local spawnListHandler = _QuestieQuest.objectiveSpawnListCallTable[objectiveData.Type]
        if (not objective.spawnList or not next(objective.spawnList)) and spawnListHandler then
            objective.spawnList = spawnListHandler(objective.Id, objective, objectiveData)
        end
        _RegisterObjectiveTooltips(objective, quest.Id, false)
    end

    if next(quest.SpecialObjectives) then
        for objectiveIndex, objective in pairs(quest.SpecialObjectives) do
            if not objective.Index then
                objective.Index = 64 + objectiveIndex
            end

            local objectiveData = quest.ObjectiveData[objective.Index] or objective
            local spawnListHandler = _QuestieQuest.objectiveSpawnListCallTable[objectiveData.Type]
            if (not objective.spawnList or not next(objective.spawnList)) and spawnListHandler then
                objective.spawnList = spawnListHandler(objective.Id, objective, objectiveData)
            end
            _RegisterObjectiveTooltips(objective, quest.Id, true)
        end
    end
end

-- This function is used to check the players bags for an item that matches quest.sourceItemId.
-- A good example for this edge case is [18] The Price of Shoes (118) where upon acceptance, Verner's Note (1283) is given
-- to the player and the Quest is immediately flagged as Complete. If the note is destroyed then a slightly modified version
-- of QuestieDB.IsComplete() that uses this function, returns zero allowing the quest updates to properly set the quests state.
---@param questId number @QuestID
---@param makeObjective boolean @If set to true, then this will create an incomplete objective for the missing quest item
---@return boolean @Returns true if quest.sourceItemId matches an item in a players bag
function QuestieQuest:CheckQuestSourceItem(questId, makeObjective)
    local quest = QuestieDB.GetQuest(questId)
    if quest and quest.sourceItemId > 0 then
        -- Quest starting items can be consumed when the quest is accepted.
        -- Their absence should only matter if the item is also a real quest objective.
        local sourceItemStartsQuest = QuestieDB.QueryItemSingle(quest.sourceItemId, "startQuest") == questId
        local sourceItemIsObjective = false

        if quest.ObjectiveData then
            for _, objective in pairs(quest.ObjectiveData) do
                if objective.Type == "item" and objective.Id == quest.sourceItemId then
                    sourceItemIsObjective = true
                    break
                end
            end
        end

        if sourceItemStartsQuest and not sourceItemIsObjective then
            return true
        end

        if GetItemCount(quest.sourceItemId, false) > 0 then
            return true
        end

        -- If we are missing the sourceItem for zero objective quests then make an objective for it so the
        -- player has a visual indication as to what item is missing and so the quest has a "tag" of some kind.
        -- Also double check the quests leaderboard and make sure an objective doesn't already exist.
        local leaderBoard
        if makeObjective and QuestLogCache.TryGetQuest(questId) and _IsQuestInLog(questId) then
            leaderBoard = QuestieQuest:GetAllLeaderBoardDetails(questId)
        end
        if leaderBoard and not leaderBoard[1] then
            local itemName = QuestieDB.QueryItemSingle(quest.sourceItemId, "name")
            quest.Objectives = {
                [1] = {
                    Description = itemName,
                    Type = "item",
                    Needed = 1,
                    Collected = 0,
                    Completed = false,
                    Id = quest.sourceItemId,
                    questId = quest.Id
                }
            }
        end
    else
        return true
    end

    return false
end

local function _GetIconScaleForAvailable()
    return Questie.db.profile.availableScale or 1.3
end

---@param quest Quest
function QuestieQuest:AddFinisher(quest)
    local questId = quest.Id
    Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest] Adding finisher for quest", questId)

    -- Recheck the live log after asynchronous cleanup. Historical completion
    -- must not suppress an accepted quest's finisher or revive a removed quest.
    if QuestiePlayer.currentQuestlog[questId] and _IsQuestInLog(questId)
        and (quest:IsComplete() == 1 or quest:IsComplete() == 0) then
        -- Another cleanup callback may already have queued this quest's turn-in.
        if QuestieMap:ForQuestFrames(questId, function(frame)
            local data = frame.data
            return not frame._needsUnload and data and data.Id == questId and data.Type == "complete"
        end) then return end

        local finisher, key

        if quest.Finisher ~= nil then
            if quest.Finisher.Type == "monster" then
                finisher = QuestieDB:GetNPC(quest.Finisher.Id)
                key = "m_" .. quest.Finisher.Id
            elseif quest.Finisher.Type == "object" then
                finisher = QuestieDB:GetObject(quest.Finisher.Id)
                key = "o_" .. quest.Finisher.Id
            else
                Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieQuest] Unhandled finisher type:", quest.Finisher.Type, questId, quest.name)
            end
        else
            Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieQuest] Quest has no finisher:", questId, quest.name)
        end

        if finisher ~= nil then
            local finisherName = finisher.name or (l10n("Unknown") .. " (" .. key .. ")")
            local finisherType = quest.Finisher.Type == "object" and "Object" or nil

            -- Certain race conditions can occur when the NPC/Objects are both the Quest Starter and Quest Finisher
            -- which can result in duplicate Quest Title tooltips appearing. DrawAvailableQuest() would have already
            -- registered this NPC/Object so, the appropriate tooltip lines are already present. This checks and clears
            -- any duplicate keys before registering the Quest Finisher.

            -- Clear duplicate keys if they exist
            if QuestieTooltips.lookupByKey[key] then
                if QuestieTooltips:GetTooltip(key) ~= nil and #QuestieTooltips:GetTooltip(key) > 1 then
                    for ttline = 1, #QuestieTooltips:GetTooltip(key) do
                        for index, line in pairs(QuestieTooltips:GetTooltip(key)) do
                            if (ttline == index) then
                                Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] AddFinisher - Removing duplicate Quest Title!")

                                -- Remove duplicate Quest Title
                                QuestieTooltips.lookupByKey[key][tostring(questId) .. " " .. finisherName] = nil

                                -- Now check to see if the dup has a Special Objective
                                local objText = string.match(line, ".*|cFFcbcbcb.*")

                                if objText then
                                    local objIndex

                                    -- Grab the Special Objective index
                                    if quest.SpecialObjectives[1] then
                                        objIndex = quest.SpecialObjectives[1].Index
                                    end

                                    if objIndex then
                                        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] AddFinisher - Removing Special Objective!")

                                        -- Remove Special Objective Text
                                        QuestieTooltips.lookupByKey[key][tostring(questId) .. " " .. objIndex] = nil
                                    end
                                end
                            end
                        end
                    end
                end
            end

            QuestieTooltips:RegisterQuestStartTooltip(quest.Id, finisherName, finisher.id, key, "Finisher")

            local finisherIcons = {}
            local finisherLocs = {}
            local visibleFinisherZones = {}

            for finisherZone, spawns in pairs(finisher.spawns or {}) do
                if (finisherZone ~= nil and spawns ~= nil) then
                    for _, coords in ipairs(spawns) do
                        if Phasing.IsSpawnDataVisible(coords) then
                            visibleFinisherZones[finisherZone] = true

                            local data = {
                                Id = questId,
                                Icon = Questie.ICON_TYPE_COMPLETE,
                                GetIconScale = _GetIconScaleForAvailable,
                                IconScale = _GetIconScaleForAvailable(),
                                Type = "complete",
                                QuestData = quest,
                                Name = finisherName,
                                IsObjectiveNote = false,
                                FinisherType = finisherType,
                                FinisherEntryId = finisher.id,
                            }

                            if QuestieEvent:IsEventQuest(quest.Id) then
                                data.Icon = Questie.ICON_TYPE_EVENTQUEST_COMPLETE
                            elseif QuestieDB.IsPvPQuest(quest.Id) then
                                data.Icon = Questie.ICON_TYPE_PVPQUEST_COMPLETE
                            elseif quest.IsRepeatable then
                                data.Icon = Questie.ICON_TYPE_REPEATABLE_COMPLETE
                            end

                            if (coords[1] == -1 or coords[2] == -1) then
                                local dungeonLocation = ZoneDB:GetDungeonLocation(finisherZone)
                                if dungeonLocation ~= nil then
                                    for _, value in ipairs(dungeonLocation) do
                                        local zone = value[1];
                                        local x = value[2];
                                        local y = value[3];

                                        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Adding world icon as finisher:", zone, x, y)
                                        QuestieMap:DrawWorldIcon(data, zone, x, y)
                                    end
                                end
                            else
                                local x = coords[1];
                                local y = coords[2];

                                Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Adding world icon as finisher:", finisherZone, x, y)
                                finisherIcons[finisherZone] = QuestieMap:DrawWorldIcon(data, finisherZone, x, y, coords)

                                if not finisherLocs[finisherZone] then
                                    finisherLocs[finisherZone] = { x, y }
                                end
                            end
                        end
                    end
                end
            end

            if finisher.waypoints then
                for zone, waypoints in pairs(finisher.waypoints) do
                    if (visibleFinisherZones[zone] or (not finisher.spawns) or (not finisher.spawns[zone])) and
                        (not ZoneDB.IsDungeonZone(zone)) then
                        if not finisherIcons[zone] and waypoints[1] and waypoints[1][1] and waypoints[1][1][1] then
                            local data = {
                                Id = questId,
                                Icon = Questie.ICON_TYPE_COMPLETE,
                                GetIconScale = _GetIconScaleForAvailable,
                                IconScale = _GetIconScaleForAvailable(),
                                Type = "complete",
                                QuestData = quest,
                                Name = finisherName,
                                IsObjectiveNote = false,
                                FinisherType = finisherType,
                                FinisherEntryId = finisher.id,
                            }

                            if QuestieEvent:IsEventQuest(quest.Id) then
                                data.Icon = Questie.ICON_TYPE_EVENTQUEST_COMPLETE
                            elseif QuestieDB.IsPvPQuest(quest.Id) then
                                data.Icon = Questie.ICON_TYPE_PVPQUEST_COMPLETE
                            elseif quest.IsRepeatable then
                                data.Icon = Questie.ICON_TYPE_REPEATABLE_COMPLETE
                            end

                            finisherIcons[zone] = QuestieMap:DrawWorldIcon(data, zone, waypoints[1][1][1], waypoints[1][1][2])
                            finisherLocs[zone] = { waypoints[1][1][1], waypoints[1][1][2] }
                        end

                        QuestieMap:DrawWaypoints(finisherIcons[zone], waypoints, zone, nil, key)
                    end
                end
            end
        else
            Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieQuest] finisher or finisher.spawns == nil for questId", questId)
        end
    end
end

local objectObjectiveProgress = {}

---@param questId number
---@param objectiveIndex ObjectiveIndex
---@param collected number
---@return boolean
local function _DidObjectObjectiveAdvance(questId, objectiveIndex, collected)
    objectObjectiveProgress[questId] = objectObjectiveProgress[questId] or {}

    local previous = objectObjectiveProgress[questId][objectiveIndex]
    objectObjectiveProgress[questId][objectiveIndex] = collected

    return previous ~= nil and collected == previous + 1, previous ~= nil and collected < previous
end

-- Draw preparation and patrol drawing can yield while completion or removal unloads
-- the quest. Only resume work for the same active objective and spawn cache.
local function _IsCurrentObjectiveDraw(quest, objective, spawnCache, acceptance)
    if objective.Completed or objective.AlreadySpawned ~= spawnCache then
        return false
    end

    if objective.IsPartyObjective then
        return not objective.IsCurrentDraw or objective.IsCurrentDraw()
    end

    if not QuestLifecycle.IsCurrentAcceptance(quest.Id, acceptance) then
        return false
    end

    local status = quest:IsComplete()
    if QuestiePlayer.currentQuestlog[quest.Id] ~= quest
        or (objective.Optional and (not _IsQuestInLog(quest.Id) or quest.HideIcons
            or (Questie.db.char.hidden and Questie.db.char.hidden[quest.Id]) or not QuestieQuest:ShouldShowQuestNotes(quest.Id)))
        or (status ~= 0 and not (objective.Optional and status == 1 and not next(quest.ObjectiveData or {}))) then
        return false
    end

    if quest.Objectives and quest.Objectives[objective.Index] == objective then
        return true
    end

    for _, specialObjective in pairs(quest.SpecialObjectives or {}) do
        if specialObjective == objective then
            return true
        end
    end

    return false
end

---@param quest Quest
---@param objectiveIndex ObjectiveIndex
---@param objective QuestObjective
---@param blockItemTooltips any
function QuestieQuest:PopulateObjective(quest, objectiveIndex, objective, blockItemTooltips, acceptance)
    assert(coRunning(), "PopulateObjective must be called from a coroutine")
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:PopulateObjective]", objective.Description)

    if not objective.IsPartyObjective then
        acceptance = acceptance or QuestLifecycle.GetAcceptance(quest.Id)
        if not QuestLifecycle.IsCurrentAcceptance(quest.Id, acceptance)
            or not QuestLogCache.TryGetQuest(quest.Id) or not _IsQuestInLog(quest.Id) then return end
    end

    if objective.Optional and not _IsCurrentObjectiveDraw(quest, objective, objective.AlreadySpawned, acceptance) then
        return
    end

    if (not objective.Update) then
        Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:PopulateObjective] - Quest is already updated. --> Exiting!")
        return
    end

    local wasCompleted = objective._lastPopulatedCompleted
    objective:Update()
    local completed = objective.Completed
    objective._lastPopulatedCompleted = completed
    local objectObjectiveAdvanced, objectObjectiveRegressed = false, false

    if objective.Type == "object" then
        objectObjectiveAdvanced, objectObjectiveRegressed = _DidObjectObjectiveAdvance(
            quest.Id,
            objectiveIndex,
            objective.Collected or 0
        )
    end

    if objectObjectiveRegressed then
        QuestieQuest:ClearLootedSpawnsForObjective(quest.Id, objectiveIndex)
        _UnloadAlreadySpawnedIcons(objective)
        AutoRoute.ScheduleUpdate()
    end

    if wasCompleted and not completed then
        AutoRoute.ScheduleUpdate()
    end
    local objectiveData = quest.ObjectiveData[objective.Index] or objective -- the reason for "or objective" is to handle "SpecialObjectives" aka non-listed objectives (demonic runestones for closing the portal)

    if (not objective.spawnList or (not next(objective.spawnList))) and _QuestieQuest.objectiveSpawnListCallTable[objectiveData.Type] then
        objective.spawnList = _QuestieQuest.objectiveSpawnListCallTable[objectiveData.Type](objective.Id, objective, objectiveData);
    end

    if objectObjectiveAdvanced and not completed then
        QuestieQuest:MarkNearestObjectSpawnLooted(quest, objectiveIndex, objective)
    end

    -- Tooltips should always show.
    -- For completed and uncompleted objectives
    _RegisterObjectiveTooltips(objective, quest.Id, blockItemTooltips)

    if completed then
        _UnloadAlreadySpawnedIcons(objective)
        if wasCompleted == false then
            TrackerUtils:ClearTomTomTargetForQuest(quest.Id, objective.Index)
            AutoRoute.ScheduleUpdate()
        end
        return
    end

    if (not objective.Color) then
        objective.Color = QuestieLib:ColorWheel()
    end

    if objective.spawnList and next(objective.spawnList) then
        local maxPerType = Questie.db.profile.enableIconLimit and Questie.db.profile.iconLimit or 1500

        local closestStarter = QuestieMap:FindClosestStarter()
        local objectiveCenter = closestStarter[quest.Id]

        local zoneCount = 0
        local zones = {}
        local objectiveZone

        for _, spawnData in pairs(objective.spawnList) do
            for zone in pairs(spawnData.Spawns) do
                zones[zone] = true
            end
        end

        for zone in pairs(zones) do
            objectiveZone = zone
            zoneCount = zoneCount + 1
        end

        if zoneCount == 1 then -- this objective happens in 1 zone, clustering should be relative to that zone
            local x, y = HBD:GetWorldCoordinatesFromZone(0.5, 0.5, ZoneDB:GetUiMapIdByAreaId(objectiveZone))
            objectiveCenter = {x = x, y = y}
        end

        if (not objectiveCenter) or (not objectiveCenter.x) or (not objectiveCenter.y) then
            -- When an NPC doesn't have any spawns objectiveCenter will be nil.
            -- Also for some areas HBD will return nil for the world coordinates.
            -- This will create a distance of 0 but it doesn't matter.
            objectiveCenter = {x = 0, y = 0}
        end

        local spawnCache = objective.AlreadySpawned
        local iconsToDraw, _ = _DetermineIconsToDraw(quest, objective, objectiveIndex, objectiveCenter, acceptance)
        if not _IsCurrentObjectiveDraw(quest, objective, spawnCache, acceptance) then
            return
        end

        local icon, iconPerZone = _DrawObjectiveIcons(quest.Id, iconsToDraw, objective, maxPerType)
        _DrawObjectiveWaypoints(quest, objective, icon, iconPerZone, acceptance)
    end
end

_RegisterObjectiveTooltips = function(objective, questId, blockItemTooltips)
    Questie.Debug(Questie.DEBUG_INFO, "Registering objective tooltips for", objective.Description)

    if objective.spawnList then
        if (not objective.hasRegisteredTooltips) then
            for _, spawnData in pairs(objective.spawnList) do
                if spawnData.TooltipKey then
                    QuestieTooltips:RegisterObjectiveTooltip(questId, spawnData.TooltipKey, objective)
                end
                for _, tooltipKey in pairs(spawnData.TooltipKeys or {}) do
                    if tooltipKey ~= spawnData.TooltipKey then
                        QuestieTooltips:RegisterObjectiveTooltip(questId, tooltipKey, objective)
                    end
                end
            end

            objective.hasRegisteredTooltips = true
        end
    else
        Questie.Error("[QuestieQuest]: [Tooltips] " .. l10n("There was an error populating objectives for %s %s %s %s", objective.Description or "No objective text", questId or "No quest id", 0 or "No objective", "No error"));
    end

    if (not objective.registeredItemTooltips) and objective.Type == "item" and (not blockItemTooltips) and objective.Id then
        local itemName = QuestieDB.QueryItemSingle(objective.Id, "name")

        if itemName then
            QuestieTooltips:RegisterObjectiveTooltip(questId, "i_" .. objective.Id, objective)
        end

        objective.registeredItemTooltips = true
    end
end

_UnloadAlreadySpawnedIcons = function(objective)
    for _, spawn in pairs(objective.AlreadySpawned) do
        for _, mapIcon in pairs(spawn.mapRefs) do
            QuestieFramePool:UnloadFrame(mapIcon)
        end
        for _, minimapIcon in pairs(spawn.minimapRefs) do
            QuestieFramePool:UnloadFrame(minimapIcon)
        end
        spawn.mapRefs = {}
        spawn.minimapRefs = {}
    end
    objective.AlreadySpawned = {}
end

local function _GetLootedObjectStore(create)
    if not Questie.db or not Questie.db.char then
        return nil
    end

    local store = Questie.db.char.lootedObjectSpawns

    if not store and create then
        store = {}
        Questie.db.char.lootedObjectSpawns = store
    end

    return store
end

local function _RefreshObjectObjective(questId, objectiveIndex)
    local quest = QuestiePlayer.currentQuestlog and QuestiePlayer.currentQuestlog[questId]
    if not quest then
        return
    end

    local objective = quest.Objectives and quest.Objectives[objectiveIndex]
    if not objective then
        for _, specialObjective in pairs(quest.SpecialObjectives or {}) do
            if specialObjective.Index == objectiveIndex then
                objective = specialObjective
                break
            end
        end
    end
    if objective and objective.Type == "object" and not objective.Completed then
        _UnloadAlreadySpawnedIcons(objective)
        _RunPopulateObjective(quest, objectiveIndex, objective, false)
        AutoRoute.ScheduleUpdate()
    end
end

local function _ScheduleObjectSpawnExpiry(questId, objectiveIndex, spawn)
    C_Timer.After(math.max(0, (spawn.expiresAt or 0) - time()), function()
        local store = _GetLootedObjectStore(false)
        local questSpawns = store and store[questId]
        local objectiveSpawns = questSpawns and questSpawns[objectiveIndex]
        if not objectiveSpawns then
            return
        end
        for index, savedSpawn in ipairs(objectiveSpawns) do
            if savedSpawn == spawn then
                if spawn.expiresAt and spawn.expiresAt > time() then
                    _ScheduleObjectSpawnExpiry(questId, objectiveIndex, spawn)
                    return
                end
                table.remove(objectiveSpawns, index)
                if not next(objectiveSpawns) then
                    questSpawns[objectiveIndex] = nil
                    if not next(questSpawns) then
                        store[questId] = nil
                    end
                end
                _RefreshObjectObjective(questId, objectiveIndex)
                return
            end
        end
    end)
end

function QuestieQuest:ResumeLootedSpawns()
    for questId, questSpawns in pairs(_GetLootedObjectStore(false) or {}) do
        for objectiveIndex, spawns in pairs(questSpawns) do
            for _, spawn in ipairs(spawns) do
                _ScheduleObjectSpawnExpiry(questId, objectiveIndex, spawn)
            end
        end
    end
end

---@param questId number
---@param objectiveIndex ObjectiveIndex
---@param zone number
---@param x number
---@param y number
function QuestieQuest:MarkObjectSpawnLooted(questId, objectiveIndex, zone, x, y)
    local store = _GetLootedObjectStore(true)
    if not store then
        return
    end

    store[questId] = store[questId] or {}
    store[questId][objectiveIndex] = store[questId][objectiveIndex] or {}

    local spawn = {
        zone = zone,
        x = x,
        y = y,
        expiresAt = time() + OBJECT_SPAWN_HIDE_SECONDS,
    }
    table.insert(store[questId][objectiveIndex], spawn)
    _ScheduleObjectSpawnExpiry(questId, objectiveIndex, spawn)
end

function QuestieQuest:ClearLootedSpawnsForObjective(questId, objectiveIndex)
    local store = _GetLootedObjectStore(false)
    if store and store[questId] then
        store[questId][objectiveIndex] = nil
        if not next(store[questId]) then
            store[questId] = nil
        end
    end
end

---@param questId number
function QuestieQuest:ClearLootedSpawns(questId)
    local store = _GetLootedObjectStore(false)

    if store then
        store[questId] = nil
    end

    objectObjectiveProgress[questId] = nil
end

---@param quest Quest
---@param objectiveIndex ObjectiveIndex
---@param objective QuestObjective
---@return boolean
function QuestieQuest:MarkNearestObjectSpawnLooted(quest, objectiveIndex, objective)
    if QuestieCompat.IsInGroup() or QuestieCompat.IsInRaid() or not quest or not objective or objective.Type ~= "object" or not objective.spawnList then
        return false
    end

    local playerX, playerY, playerInstance = HBD:GetPlayerWorldPosition()
    if not playerX or not playerY then
        return false
    end

    local maxDistanceSquared = 5 * 5
    local bestZone
    local bestX
    local bestY

    for _, spawnData in pairs(objective.spawnList) do
        for zone, spawns in pairs(spawnData.Spawns or {}) do
            local uiMapId = ZoneDB:GetUiMapIdByAreaId(zone)

            if uiMapId then
                for _, spawn in pairs(spawns) do
                    if spawn[1] and spawn[2] then
                        local worldX, worldY, worldInstance = HBD:GetWorldCoordinatesFromZone(spawn[1] / 100, spawn[2] / 100, uiMapId)

                        if worldX and worldY and (not worldInstance or not playerInstance or worldInstance == playerInstance) then
                            local dx = playerX - worldX
                            local dy = playerY - worldY
                            local distanceSquared = dx * dx + dy * dy

                            if distanceSquared <= maxDistanceSquared then
                                if bestZone and (bestZone ~= zone or math.abs(bestX - spawn[1]) > 0.0001 or math.abs(bestY - spawn[2]) > 0.0001) then
                                    return false
                                end
                                bestZone, bestX, bestY = zone, spawn[1], spawn[2]
                            end
                        end
                    end
                end
            end
        end
    end

    if not bestZone or QuestieMap:IsLootedObjectSpawn(objective, bestZone, bestX, bestY) then
        return false
    end

    QuestieQuest:MarkObjectSpawnLooted(quest.Id, objectiveIndex, bestZone, bestX, bestY)

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:MarkNearestObjectSpawnLooted] Removed looted object spawn:", quest.Id, objectiveIndex, bestZone, bestX, bestY)

    _UnloadAlreadySpawnedIcons(objective)
    AutoRoute.ScheduleUpdate()

    return true
end

---@param quest Quest
---@param objective QuestObjective
---@param objectiveIndex ObjectiveIndex
---@param objectiveCenter {x:X, y:Y}
_DetermineIconsToDraw = function(quest, objective, objectiveIndex, objectiveCenter, acceptance)
    Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:_DetermineIconsToDraw]")

    local iconsToDraw = {}
    local spawnItemId
    local yieldCount = 0
    local spawnCache = objective.AlreadySpawned

    for id, spawnData in pairs(objective.spawnList) do
        if spawnData.ItemId then
            spawnItemId = spawnData.ItemId
        end

        if (not objective.Icon) and spawnData.Icon then
            objective.Icon = spawnData.Icon
        end

        if (not objective.AlreadySpawned[id]) and (not objective.Completed) and QuestieIconVisibility:IsEnabledAnywhere("objective") then
            local data = {
                Id = quest.Id,
                ObjectiveIndex = objectiveIndex,
                QuestData = quest,
                ObjectiveData = objective,
                Icon = spawnData.Icon,
                IconColor = quest.Color,
                GetIconScale = spawnData.GetIconScale,
                IconScale = spawnData.GetIconScale(),
                Name = spawnData.Name,
                Type = objective.Type,
                ObjectiveTargetId = spawnData.Id
            }

            objective.AlreadySpawned[id] = {
                data = data,
                minimapRefs = {},
                mapRefs = {},
            }

            for zone, spawns in pairs(spawnData.Spawns) do
                local uiMapId = ZoneDB:GetUiMapIdByAreaId(zone)
                if (not uiMapId) then
                    local dungeonLocation = ZoneDB:GetDungeonLocation(zone)
                    local fallbackZone = dungeonLocation and dungeonLocation[1] and dungeonLocation[1][1]
                    if fallbackZone then
                        uiMapId = ZoneDB:GetUiMapIdByAreaId(fallbackZone)
                    end
                end
                if (not uiMapId) then
                    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Skipping objective icon with missing UiMapID:", quest.Id, objectiveIndex, id, zone)
                else
                    for _, spawn in pairs(spawns) do
                        if spawn[1] and spawn[2] and Phasing.IsSpawnDataVisible(spawn) and not QuestieMap:IsLootedObjectSpawn(objective, zone, spawn[1], spawn[2]) then
                            local drawIcon = {
                                AlreadySpawnedId = id,
                                data = data,
                                zone = zone,
                                AreaID = zone,
                                UiMapID = uiMapId,
                                x = spawn[1],
                                y = spawn[2],
                                spawn = spawn,
                                worldX = 0,
                                worldY = 0,
                                distance = 0,
                                touched = nil, -- TODO change. This is meant to let lua reserve memory for all keys needed for sure.
                            }
                            local x, y, _ = HBD:GetWorldCoordinatesFromZone(drawIcon.x / 100, drawIcon.y / 100, uiMapId)
                            x = x or 0
                            y = y or 0
                            -- Cache world coordinates for clustering calculations
                            drawIcon.worldX = x
                            drawIcon.worldY = y
                            -- There are instances when X and Y are not in the same map such as in dungeons etc, we default to 0 if it is not set
                            -- This will create a distance of 0 but it doesn't matter.
                            local distance = QuestieLib:Euclid(objectiveCenter.x or 0, objectiveCenter.y or 0, x, y);
                            drawIcon.distance = distance or 0 -- cache for clustering
                            -- there can be multiple icons at same distance at different directions
                            --local distance = floor(distance)
                            local iconList = iconsToDraw[distance]
                            if iconList then
                                iconList[#iconList + 1] = drawIcon
                            else
                                iconsToDraw[distance] = {drawIcon}
                            end

                            yieldCount = yieldCount + 1
                            if yieldCount >= TICKS_PER_YIELD and coRunning() then
                                yieldCount = 0
                                coYield()
                                if not _IsCurrentObjectiveDraw(quest, objective, spawnCache, acceptance) then
                                    return {}, spawnItemId
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return iconsToDraw, spawnItemId
end

---Returns true if coords are far enough from every already-placed icon in the same zone.
---@param coords table  {x, y} in zone-local coordinates (numeric indices)
---@param placed table  array of {x, y} coords already placed in this zone
---@return boolean
local function _HasProperDistanceToAlreadyPlacedObjectives(coords, placed)
    local minDist = Questie.db.profile.objectiveFilterDistance
    if minDist == 0 then
        return true
    end
    for _, placedCoords in ipairs(placed) do
        if QuestieLib.GetSpawnDistance(coords, placedCoords) < minDist then
            return false
        end
    end
    return true
end

_DrawObjectiveIcons = function(questId, iconsToDraw, objective, maxPerType)
    Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:_DrawObjectiveIcons] Adding Icons for quest:", questId)

    local spawnedIconCount = 0
    local icon
    local iconPerZone = {}
    local spawnCache = objective.AlreadySpawned

    local iconCount, orderedList = _GetIconsSortedByDistance(iconsToDraw)

    local alreadyPlacedByZone = {}
    ---@param zoneKey number?
    ---@param coords CoordPair
    local function _MarkCoordsAsAlready(zoneKey, coords)
        if (not zoneKey) then
            return
        end
        if (not alreadyPlacedByZone[zoneKey]) then
            alreadyPlacedByZone[zoneKey] = {}
        end
        tinsert(alreadyPlacedByZone[zoneKey], coords)
    end

    for i = 1, iconCount do
        if objective.IsPartyObjective and i > 1 and (i - 1) % TICKS_PER_YIELD == 0 then
            coYield()
            if objective.Completed or objective.AlreadySpawned ~= spawnCache
                or (objective.IsCurrentDraw and not objective.IsCurrentDraw()) then
                return icon, iconPerZone
            end
        end
        icon = orderedList[i]
        if spawnedIconCount > maxPerType then
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Too many icons for quest:", questId)
            break
        end

        local zoneKey = icon.UiMapID
        if (not zoneKey) then
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Skipping malformed objective icon with missing UiMapID:", questId, icon.AlreadySpawnedId, icon.zone)
        else
            if (not alreadyPlacedByZone[zoneKey]) then
                alreadyPlacedByZone[zoneKey] = {}
            end

            local coords = {icon.x, icon.y}
            if _HasProperDistanceToAlreadyPlacedObjectives(coords, alreadyPlacedByZone[zoneKey]) then
                local spawnedObjective = objective.AlreadySpawned[icon.AlreadySpawnedId]
                if (not spawnedObjective) then
                    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest] Skipping malformed objective icon with missing spawn cache:", questId, icon.AlreadySpawnedId, icon.zone)
                else
                    local spawnsMapRefs = spawnedObjective.mapRefs
                    local spawnsMinimapRefs = spawnedObjective.minimapRefs

                    local x, y = icon.x, icon.y
                    local dungeonLocation = ZoneDB:GetDungeonLocation(icon.zone)

                    if dungeonLocation and x == -1 and y == -1 then
                        if dungeonLocation[2] then -- We have more than 1 instance entrance (e.g. Blackrock dungeons)
                            local secondDungeonLocation = dungeonLocation[2]
                            icon.zone = secondDungeonLocation[1]
                            icon.UiMapID = ZoneDB:GetUiMapIdByAreaId(icon.zone)
                            zoneKey = icon.UiMapID
                            local dX, dY = secondDungeonLocation[2], secondDungeonLocation[3]

                            local iconMap, iconMini = QuestieMap:DrawWorldIcon(icon.data, icon.zone, dX, dY)
                            if iconMap and iconMini then
                                iconPerZone[icon.zone] = {iconMap, dX, dY}
                                spawnsMapRefs[#spawnsMapRefs + 1] = iconMap
                                spawnsMinimapRefs[#spawnsMinimapRefs + 1] = iconMini
                            end

                            _MarkCoordsAsAlready(zoneKey, {dX, dY})
                            spawnedIconCount = spawnedIconCount + 1
                        end

                        local firstDungeonLocation = dungeonLocation[1]
                        icon.zone = firstDungeonLocation[1]
                        icon.UiMapID = ZoneDB:GetUiMapIdByAreaId(icon.zone)
                        zoneKey = icon.UiMapID
                        x = firstDungeonLocation[2]
                        y = firstDungeonLocation[3]
                        coords = {x, y}
                    end

                    local iconMap, iconMini = QuestieMap:DrawWorldIcon(icon.data, icon.zone, x, y, icon.spawn)
                    if iconMap and iconMini then
                        iconPerZone[icon.zone] = {iconMap, x, y}
                        spawnsMapRefs[#spawnsMapRefs + 1] = iconMap
                        spawnsMinimapRefs[#spawnsMinimapRefs + 1] = iconMini
                    end

                    _MarkCoordsAsAlready(zoneKey, coords)
                    spawnedIconCount = spawnedIconCount + 1
                end
            end
        end
    end

    return icon, iconPerZone
end

_GetIconsSortedByDistance = function(icons)
    local iconCount = 0;
    local orderedList = {}
    local distances = {}

    local i = 0

    for distance in pairs(icons) do
        i = i + 1
        distances[i] = distance
    end

    table.sort(distances)

    -- use the keys to retrieve the values in the sorted order
    for distIndex = 1, #distances do
        local iconsAtDistance = icons[distances[distIndex]]

        for iconIndex = 1, #iconsAtDistance do
            local icon = iconsAtDistance[iconIndex]

            iconCount = iconCount + 1
            orderedList[iconCount] = icon
        end
    end

    return iconCount, orderedList
end

local function _ObjectiveDataReferencesNPC(objectiveData, npcId)
    if objectiveData.Type == "monster" and objectiveData.Id == npcId then
        return true
    elseif objectiveData.Type == "killcredit" then
        for _, killCreditNpcId in pairs(objectiveData.IdList or {}) do
            if killCreditNpcId == npcId then
                return true
            end
        end
    end

    return false
end

local function _HasEarlierObjectiveForNPC(quest, objective, npcId)
    if not objective.Index then
        return false
    end

    for objectiveIndex, objectiveData in pairs(quest.ObjectiveData or {}) do
        local earlierObjective = quest.Objectives and quest.Objectives[objectiveIndex]
        if objectiveIndex < objective.Index
            and earlierObjective
            and not earlierObjective.Completed
            and _ObjectiveDataReferencesNPC(objectiveData, npcId) then
            return true
        end
    end

    for _, specialObjective in pairs(quest.SpecialObjectives or {}) do
        if specialObjective.Index and specialObjective.Index < objective.Index and not specialObjective.Completed then
            for _, spawnData in pairs(specialObjective.spawnList or {}) do
                if spawnData.Id == npcId and spawnData.Waypoints then
                    return true
                end
            end
        end
    end

    return false
end

_DrawObjectiveWaypoints = function(quest, objective, icon, iconPerZone, acceptance)
    local yieldCount = 0
    local hostileRouteCountPerZone = {}
    local spawnCache = objective.AlreadySpawned

    -- A single moving target has one useful patrol line. Multiple independent
    -- hostile routes describe a population and are better represented by icons.
    for _, spawnData in pairs(objective.spawnList) do
        if spawnData.Hostile and spawnData.Waypoints then
            for zone, waypoints in pairs(spawnData.Waypoints) do
                for _, path in ipairs(waypoints) do
                    -- Single destinations cannot draw a patrol line and must not
                    -- hide another source's actual patrol in this zone.
                    if #path > 1 then
                        hostileRouteCountPerZone[zone] = (hostileRouteCountPerZone[zone] or 0) + 1
                    end
                end
            end
        end
    end

    for _, spawnData in pairs(objective.spawnList) do -- spawnData.Name, spawnData.Spawns
        if spawnData.Waypoints and not _HasEarlierObjectiveForNPC(quest, objective, spawnData.Id) then
            for zone, waypoints in pairs(spawnData.Waypoints) do
                if not _IsCurrentObjectiveDraw(quest, objective, spawnCache, acceptance) then
                    return
                end

                local showWaypoints = (not spawnData.Hostile) or hostileRouteCountPerZone[zone] == 1
                if showWaypoints and _HasVisibleSpawnInZone(spawnData.Spawns[zone]) then
                    local firstWaypoint = waypoints[1][1]

                    if (not iconPerZone[zone]) and icon and firstWaypoint[1] ~= -1 and firstWaypoint[2] ~= -1 then -- spawn an icon in this zone for the mob
                        local iconMap, iconMini = QuestieMap:DrawWorldIcon(icon.data, zone, firstWaypoint[1], firstWaypoint[2]) -- clustering code takes care of duplicates as long as min-dist is more than 0

                        if iconMap and iconMini then
                            iconPerZone[zone] = {iconMap, firstWaypoint[1], firstWaypoint[2]}
                            tinsert(objective.AlreadySpawned[icon.AlreadySpawnedId].mapRefs, iconMap);
                            tinsert(objective.AlreadySpawned[icon.AlreadySpawnedId].minimapRefs, iconMini);
                        end
                    end

                    local ipz = iconPerZone[zone]

                    if ipz then
                        QuestieMap:DrawWaypoints(ipz[1], waypoints, zone, spawnData.Hostile and true or nil, spawnData.TooltipKey or ("m_" .. spawnData.Id))
                    end

                    yieldCount = yieldCount + 1
                    if yieldCount >= TICKS_PER_YIELD and coRunning() then
                        yieldCount = 0
                        coYield()
                    end
                end
            end

            Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:_DrawObjectiveWaypoints]")
        end
    end
end

---@param quest Quest
function QuestieQuest:PopulateObjectiveNotes(quest) -- this should be renamed to PopulateNotes as it also handles finishers now
    if (not quest) then
        return
    end

    if quest:IsComplete() == 1 then
        Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:PopulateObjectiveNotes] Quest Complete! Adding Finisher for:", quest.Id)

        QuestieQuest:UpdateQuest(quest.Id)
        _AddSourceItemObjective(quest)
        _AddRequiredSourceItemObjective(quest)
        _AddSpellItemObjective(quest)

        return
    end

    if (not quest.Color) then
        quest.Color = QuestieLib:ColorWheel()
    end

    Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:PopulateObjectiveNotes] Populating objectives for:", quest.Id)

    QuestieQuest:UpdateObjectiveNotes(quest)
    _AddSourceItemObjective(quest)
    _AddRequiredSourceItemObjective(quest)
    _AddSpellItemObjective(quest)
end

---@param quest Quest
---@return true?
function QuestieQuest:PopulateQuestLogInfo(quest)
    if (not quest) then
        return nil
    end

    Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:PopulateQuestLogInfo] ", quest.Id)

    local questLogEngtry = QuestLogCache.GetQuest(quest.Id) -- DO NOT MODIFY THE RETURNED TABLE

    if (not questLogEngtry) then return end

    if questLogEngtry.isComplete ~= nil and questLogEngtry.isComplete == 1 then
        quest.isComplete = true
    end

    --Uses the category order to draw the quests and trusts the database order.

    local questObjectives = QuestieQuest:GetAllLeaderBoardDetails(quest.Id) or {} -- DO NOT MODIFY THE RETURNED TABLE

    for objectiveIndex, objective in pairs(questObjectives) do
        if objective.type and string.len(objective.type) > 1 then
            quest.ObjectiveData = quest.ObjectiveData or {}
            if not quest.ObjectiveData[objectiveIndex] then
                -- Keep authoritative quest-log progress when no verified map
                -- target exists. The event adapter accepts an empty location map.
                quest.ObjectiveData[objectiveIndex] = {
                    Type = "event",
                    Coordinates = {},
                    TooltipTargets = objective.type == "event" and QuestieDB.questEventTooltipTargets and QuestieDB.questEventTooltipTargets[quest.Id],
                }
            end
            if not quest.Objectives[objectiveIndex] then
                quest.Objectives[objectiveIndex] = {
                    Id = quest.ObjectiveData[objectiveIndex].Id,
                    Index = objectiveIndex,
                    questId = quest.Id,
                    _lastUpdate = 0,
                    Description = objective.text,
                    spawnList = {},
                    AlreadySpawned = {},
                    Update = _QuestieQuest.ObjectiveUpdate,
                    Coordinates = quest.ObjectiveData[objectiveIndex].Coordinates, -- Only for type "event"
                    RequiredRepValue = quest.ObjectiveData[objectiveIndex].RequiredRepValue,
                    Icon = quest.ObjectiveData[objectiveIndex].Icon
                }
            end

            quest.Objectives[objectiveIndex]:Update()
        end

        if (not quest.Objectives[objectiveIndex]) or (not quest.Objectives[objectiveIndex].Id) then
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieQuest:PopulateQuestLogInfo] Error finding entry ID for objective", objectiveIndex, objective.type, objective.text, "of questId:", quest.Id)
        end
    end

    -- find special unlisted objectives
    if next(quest.SpecialObjectives) then
        for index, specialObjective in pairs(quest.SpecialObjectives) do
            if (not specialObjective.Description) then
                specialObjective.Description = "Special objective"
            end

            specialObjective.questId = quest.Id

            if specialObjective.RealObjectiveIndex and quest.Objectives[specialObjective.RealObjectiveIndex] then
                -- This specialObjective is an extraObjective and has a RealObjectiveIndex set
                specialObjective.Completed = quest.Objectives[specialObjective.RealObjectiveIndex].Completed
                specialObjective.Update = function(self)
                    local realObjective = quest.Objectives[self.RealObjectiveIndex]
                    if realObjective then
                        self.Completed = realObjective.Completed
                    end
                end
            else
                specialObjective.Update = NOP_FUNCTION
            end

            specialObjective.Index = 64 + index -- offset to not conflict with real objectives
            specialObjective.AlreadySpawned = specialObjective.AlreadySpawned or {}
        end
    end

    local requiresEvent = bit.band(quest.specialFlags or 0, 2) ~= 0
    local hasRequiredHelper = false
    for _, specialObjective in pairs(quest.SpecialObjectives) do
        if not specialObjective.Optional then
            hasRequiredHelper = true
            break
        end
    end
    if not requiresEvent and not next(questObjectives) and not next(quest.Objectives)
        and not next(quest.ObjectiveData or {}) and not hasRequiredHelper
        and (questLogEngtry.isComplete == nil or questLogEngtry.isComplete == 0)
        and QuestieQuest:CheckQuestSourceItem(quest.Id)
        and ((quest.triggerEnd and #quest.triggerEnd > 0) or (quest.Finisher and quest.Finisher.Id ~= nil)) then
        -- Delivery quests can lack the client's completion flag. Missing map
        -- guidance or an unfinished server event does not establish completion.
        -- Verified optional travel hints do not prevent displaying the finisher.
        quest.isComplete = true
        AvailableQuests.RemoveQuest(quest.Id, function()
            QuestieQuest:AddFinisher(quest)
            _UpdateOptionalTravelHints(quest)
        end)
    end

    return true
end

---@param self QuestObjective @quest.Objectives[] entry
function _QuestieQuest.ObjectiveUpdate(self)
    if self.isUpdated then
        return
    end

    -- Hover callbacks and queued work can outlive the quest's cached objectives.
    if not QuestiePlayer.currentQuestlog[self.questId] or not _IsQuestInLog(self.questId)
        or not QuestLogCache.TryGetQuest(self.questId) then return end

    local questObjectives = QuestieQuest:GetAllLeaderBoardDetails(self.questId) -- DO NOT MODIFY THE RETURNED TABLE

    if questObjectives and questObjectives[self.Index] then
        local obj = questObjectives[self.Index] -- DO NOT EDIT THE TABLE
        if (obj.type) then
            -- fixes for api bug
            local numFulfilled = obj.numFulfilled or 0
            local numRequired = obj.numRequired or 0
            local finished = obj.finished or false -- ensure its boolean false and not nil (hack)

            self.Type = obj.type;
            self.Description = obj.text
            if self.NativeText ~= obj.raw_text then
                self.NativeText = obj.raw_text
                local description = QuestieLib.GetFullObjectiveText(obj.raw_text)
                self.HasCounter = description ~= nil
                self.FullDescription = description or obj.raw_text
            end
            self.Collected = tonumber(numFulfilled);
            self.Needed = tonumber(numRequired);
            self.Completed = (self.Needed == self.Collected and self.Needed > 0) or (finished and (self.Needed == 0 or (not self.Needed))) -- some objectives get removed on PLAYER_LOGIN because isComplete is set to true at random????
            -- Mark objective updated
            self.isUpdated = true
        end
    end
end

---@param questId number
---@return table<ObjectiveIndex, QuestLogCacheObjectiveData>|nil @DO NOT EDIT RETURNED TABLE
function QuestieQuest:GetAllLeaderBoardDetails(questId)
    Questie.Debug(Questie.DEBUG_INFO, "[QuestieQuest:GetAllLeaderBoardDetails] for questId", questId)

    local questObjectives = QuestLogCache.GetQuestObjectives(questId) -- DO NOT MODIFY THE RETURNED TABLE
    if (not questObjectives) then return end

    for objectiveIndex, objective in pairs(questObjectives) do -- DO NOT MODIFY THE RETURNED TABLE
        -- TODO Move this to QuestEventHandler module or QuestLifecycle:AcceptQuest( ) + QuestieQuest:UpdateQuest( ) (accept quest one required to register objectives without progress)
        -- TODO After ^^^ moving remove this function and use "QuestLogCache.GetQuest(questId).objectives -- DO NOT MODIFY THE RETURNED TABLE" in place of it.
        QuestieAnnounce:ObjectiveChanged(questId, objectiveIndex, objective.text, objective.numFulfilled, objective.numRequired)
    end

    return questObjectives
end

function QuestieQuest.DrawDailyQuest(questId)
    if QuestieDB.IsDoable(questId) then
        local quest = QuestieDB.GetQuest(questId)
        AvailableQuests.DrawAvailableQuest(quest)
    end
end
