---@class TrackerQuestOrder
local TrackerQuestOrder = QuestieLoader:CreateModule("TrackerQuestOrder")

---@type Sorter
local Sorter = QuestieLoader:ImportModule("Sorter")
local QuestSort = QuestieLoader:ImportModule("QuestSort")
local ZoneSort = QuestieLoader:ImportModule("ZoneSort")
---@type TrackerUtils
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
---@type QuestieTracker
local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
---@type QuestieCombatQueue
local QuestieCombatQueue = QuestieLoader:ImportModule("QuestieCombatQueue")
local TrackerData = QuestieLoader:ImportModule("TrackerData")
local TrackerQuestTimers = QuestieLoader:ImportModule("TrackerQuestTimers")
---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type QuestieCoords
local QuestieCoords = QuestieLoader:ImportModule("QuestieCoords")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")

local C_Timer = QuestieCompat.C_Timer
local C_Map = QuestieCompat.C_Map
local tinsert = table.insert

local proximityTimer

---@return table|nil position Returns Players current X/Y coordinates or nil if a Players postion can't be determined
local function _GetWorldPlayerPosition()
    -- Turns coords into 'world' coords so it can be compared with any coords in another zone
    local mapPosition, mapID = QuestieCoords.GetPlayerMapPosition()
    if not mapID or not mapPosition or type(mapPosition.x) ~= "number" or type(mapPosition.y) ~= "number" then
        return nil
    end

    local worldInstance, worldPosition = C_Map.GetWorldPosFromMapPos(mapID, mapPosition)
    if not worldPosition or type(worldPosition.x) ~= "number" or type(worldPosition.y) ~= "number" then
        return nil
    end
    local position = {
        x = worldPosition.x,
        y = worldPosition.y,
        worldInstance = worldInstance,
        mapID = mapID
    }

    return position
end

---@param x1 number Current Position X
---@param y1 number Current Position Y
---@param x2 number Previous Position X
---@param y2 number Previous Position Y
---@return number Distance @Distance between Current and Previous X/Y coordinates
local function _GetDistance(x1, y1, x2, y2)
    return math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
end

---@param uiMapId number Continent ID number
---@return string Continent Returns Continent Name or "UNKNOWN"
local function _GetContinent(uiMapId)
    if (not uiMapId) then
        return "UNKNOWN"
    end

    local useUiMapId = uiMapId
    local mapInfo = C_Map.GetMapInfo(useUiMapId)
    while mapInfo and mapInfo.mapType ~= 2 and mapInfo.parentMapID ~= useUiMapId do
        useUiMapId = mapInfo.parentMapID
        mapInfo = C_Map.GetMapInfo(useUiMapId)
    end

    if mapInfo ~= nil then
        return mapInfo.name
    else
        return "UNKNOWN"
    end
end

---@param quest Quest
---@return number|nil distance
---@return AreaId|nil zone
---@return string|nil continent
local function _GetNearestQuestSortData(quest)
    if not quest or quest.NativeOnly then
        return nil, nil, nil
    end

    local _, zone, _, _, _, distance = QuestieMap:GetNearestQuestSpawn(quest)
    if not zone then
        if Questie.ShouldPrintDebug and Questie.ShouldPrintDebug(Questie.DEBUG_CRITICAL) then
            Questie.Debug(Questie.DEBUG_CRITICAL, "[TrackerQuestOrder] No spawn zone for quest", quest.Id, quest.zoneName, quest.zoneOrSort)
            for index, objective in pairs(quest.Objectives) do
                Questie.Debug(Questie.DEBUG_CRITICAL, "Objective", index, "complete:", objective.Completed,
                    objective.Type, objective.Id, objective.Description)
            end
        end
        return nil, nil, nil
    end

    local uiMapId = ZoneDB:GetUiMapIdByAreaId(zone)
    return distance, zone, uiMapId and _GetContinent(uiMapId) or nil
end

---@param sortedQuestIds QuestId[]
---@param orderCopy QuestId[]
---@return boolean
local function _DidQuestOrderChange(sortedQuestIds, orderCopy)
    if #sortedQuestIds ~= #orderCopy then
        return true
    end
    for index = 1, #sortedQuestIds do
        if orderCopy[index] ~= sortedQuestIds[index] then
            return true
        end
    end

    return false
end

-- Keep the original keys for characters with saved collapsed groups.
local function _GetFlatGroupName(questSort, reversed)
    if not questSort.groupKey then return "Quests" end
    return "Quests (" .. questSort.groupKey .. (reversed and " Reversed" or "") .. ")"
end

local function _GetZoneGroupName(quest)
    if quest.NativeOnly then return quest.zoneName end

    local zoneOrSort = quest.zoneOrSort or 0
    if zoneOrSort > 0 then return TrackerUtils:GetZoneNameByID(zoneOrSort, "Unknown Zone") end
    if zoneOrSort < 0 then return ZoneDB.GetCategoryName(zoneOrSort) or "Unknown Category" end
    Questie.Debug(Questie.DEBUG_CRITICAL, "[TrackerQuestOrder:GetQuestGroupName] Missing zone for quest", quest.Id)
    return "Unknown Zone"
end

function TrackerQuestOrder.GetQuestGroupName(quest)
    local profile = Questie.db.profile
    if ZoneSort.Get(profile.trackerZoneSort) then return _GetZoneGroupName(quest) end
    return _GetFlatGroupName(QuestSort.Get(profile.trackerQuestSort), profile.trackerQuestSortReversed)
end

local function _GetVisibleQuestState(questId, quest)
    local complete = quest:IsComplete()
    local timedQuest = quest.trackTimedQuest
    if complete == 1 and not Questie.db.profile.trackerShowCompleteQuests
        and TrackerData.IsQuestShown(questId, complete, true) and not InCombatLockdown() then
        -- Read the Wrath timer before the first layout and after expiration.
        local _, remaining = TrackerQuestTimers:GetRemainingTimeByQuestId(questId)
        timedQuest = remaining ~= nil
    end
    return TrackerData.IsQuestShown(questId, complete, timedQuest), complete, timedQuest
end

local function _CollectQuestDetails(quests, zoneMatches, flatGroupName)
    ---@type QuestId[]
    local sortedQuestIds = {}
    ---@type table<QuestId, QuestSortDetails>
    local questDetails = {}

    for questId, quest in pairs(quests) do
        local shown, complete, timedQuest
        if not zoneMatches or zoneMatches[questId] then
            shown, complete, timedQuest = _GetVisibleQuestState(questId, quest)
        end
        if shown then
            tinsert(sortedQuestIds, questId)

            local percent = 0
            if complete == 1 or ((not quest.NativeOnly) and (not next(quest.Objectives))) then
                percent = 1
            else
                local count = 0
                for _, Objective in pairs(quest.Objectives) do
                    local needed = Objective.Needed or 0
                    if quest.NativeOnly then
                        percent = percent + (Objective.Completed and 1 or (needed > 0 and math.min((Objective.Collected or 0) / needed, 1) or 0))
                    else
                        percent = percent + (needed > 0 and (Objective.Collected or 0) / needed or (Objective.Completed and 1 or 0))
                    end
                    count = count + 1
                end
                percent = count > 0 and percent / count or 0
            end

            questDetails[questId] = {
                questId = questId,
                quest = quest,
                zoneName = flatGroupName or _GetZoneGroupName(quest),
                questCompletePercent = percent,
                timedQuest = timedQuest,
            }
        end
    end

    return sortedQuestIds, questDetails
end

local function _AddProximityDetails(questDetails)
    local continent = _GetContinent(C_Map.GetBestMapForUnit("player"))
    for _, details in pairs(questDetails) do
        local distance, zone, questContinent = _GetNearestQuestSortData(details.quest)
        details.distance, details.spawnZone = distance, zone
        details.onPlayerContinent = questContinent == continent
    end
end

local function _Sort(quests, zoneMatches, profile)
    local questSort = QuestSort.Get(profile.trackerQuestSort)
    local zoneSort = ZoneSort.Get(profile.trackerZoneSort)
    local flatGroupName = not zoneSort and _GetFlatGroupName(questSort, profile.trackerQuestSortReversed)
    local sortedQuestIds, questDetails = _CollectQuestDetails(quests, zoneMatches, flatGroupName)
    local usesProximity = questSort.usesProximity or (zoneSort and zoneSort.usesProximity)
    if usesProximity and #sortedQuestIds > 1 then _AddProximityDetails(questDetails) end
    Sorter.Sort(sortedQuestIds, questDetails, questSort, zoneSort, profile)
    return sortedQuestIds, questDetails, not zoneSort, usesProximity
end

local function _GetSortKey(profile)
    return table.concat({profile.trackerZoneSort or "", profile.trackerQuestSort or "",
        tostring(profile.trackerZoneSortReversed), tostring(profile.trackerQuestSortReversed)}, ":")
end

local function _StopProximityTimer()
    if proximityTimer then
        proximityTimer.ticker:Cancel()
        proximityTimer = nil
    end
    TrackerQuestOrder.FilterProximityTimer = nil
end

local function _CanFollowPlayer(profile)
    return profile.trackerEnabled and (Questie.db.char.isTrackerExpanded or not profile.trackerHeaderEnabled)
        and not IsInInstance()
end

local function _RefreshProximityOrder(state)
    -- A cancelled callback must never affect a replacement timer.
    if proximityTimer ~= state then return end
    local profile = Questie.db.profile
    if _GetSortKey(profile) ~= state.sortKey or not _CanFollowPlayer(profile) then
        _StopProximityTimer()
        return
    end
    if state.updatePending then return end

    local position = _GetWorldPlayerPosition()
    if not position then return end
    local previous = state.playerPosition
    if previous and previous.worldInstance == position.worldInstance and previous.mapID == position.mapID
        and _GetDistance(position.x, position.y, previous.x, previous.y) <= 0.01 then
        return
    end
    state.playerPosition = position

    -- Read the live log and distances, rather than the first render's captured data.
    -- Sort a separate list so movement cannot mutate an in-progress render.
    local quests = TrackerData.Refresh()
    local zoneMatches = profile.trackerShowOnlyCurrentZoneQuests and TrackerData.GetCurrentZoneMatches(quests)
    local sortedQuestIds = _Sort(quests, zoneMatches, profile)
    if not _DidQuestOrderChange(sortedQuestIds, state.sortedQuestIds) then return end

    state.updatePending = true
    local version = state.version
    QuestieCombatQueue:Queue(function()
        state.updatePending = false
        if proximityTimer ~= state or state.version ~= version
            or _GetSortKey(Questie.db.profile) ~= state.sortKey
            or not _CanFollowPlayer(Questie.db.profile) then
            return
        end
        TrackerQuestOrder.FilterProximityTimer = true
        QuestieTracker:Update()
    end)
end

local function _UpdateProximityTimer(profile, sortedQuestIds, usesProximity)
    if not usesProximity or not _CanFollowPlayer(profile) then
        _StopProximityTimer()
        return
    end
    local sortKey = _GetSortKey(profile)
    if proximityTimer and proximityTimer.sortKey ~= sortKey then
        _StopProximityTimer()
    end
    if not proximityTimer then
        local state = {sortKey = sortKey, version = 0}
        proximityTimer = state
        state.ticker = C_Timer.NewTicker(5.0, function() _RefreshProximityOrder(state) end)
    end
    -- Keep the running timer tied to the latest renderer snapshot. A normal event
    -- render also makes any previously queued proximity render redundant.
    proximityTimer.version = proximityTimer.version + 1
    proximityTimer.sortedQuestIds = sortedQuestIds
    proximityTimer.playerPosition = _GetWorldPlayerPosition()
end

---@return QuestId[] sortedQuestIds
---@return table<QuestId, QuestSortDetails> questDetails
function TrackerQuestOrder:GetSortedQuestIds(quests, zoneMatches)
    local profile = Questie.db.profile
    if not quests then
        quests = TrackerData.Refresh()
        zoneMatches = profile.trackerShowOnlyCurrentZoneQuests and TrackerData.GetCurrentZoneMatches(quests)
    end
    local sortedQuestIds, questDetails, flatGroup, usesProximity = _Sort(quests, zoneMatches, profile)
    _UpdateProximityTimer(profile, sortedQuestIds, usesProximity)
    return sortedQuestIds, questDetails, flatGroup
end
