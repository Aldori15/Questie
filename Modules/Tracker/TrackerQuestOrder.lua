---@class TrackerQuestOrder
local TrackerQuestOrder = QuestieLoader:CreateModule("TrackerQuestOrder")

---@type Sorter
local Sorter = QuestieLoader:ImportModule("Sorter")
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

-- Quest ordering and its refresh timers share one lifecycle. Sorter contains
-- the static comparison strategies; TrackerUtils supplies localized zone names.
local proximityTimer
local cachedJourney, cachedJourneyLength, cachedLastEntry
local cachedAcceptOrder = {}

local function _GetAcceptOrder()
    local journey = Questie.db.char.journey
    local length = journey and #journey or 0
    local lastEntry = journey and journey[length]
    if journey == cachedJourney and length == cachedJourneyLength and lastEntry == cachedLastEntry then
        return cachedAcceptOrder
    end

    -- The Journey position orders accepts even when their timestamps are equal.
    local acceptOrder = {}
    for index = 1, length do
        local entry = journey[index]
        if entry.Event == "Quest" and entry.SubType == "Accept" and entry.Quest then
            acceptOrder[entry.Quest] = index
        end
    end
    cachedJourney, cachedJourneyLength, cachedLastEntry = journey, length, lastEntry
    cachedAcceptOrder = acceptOrder
    return acceptOrder
end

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
        return distance, nil, nil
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

local function _GroupsByZone(profile)
    return profile.trackerZoneSort == "alphabetical" or profile.trackerZoneSort == "proximity"
end

-- Keep the original keys for characters with saved collapsed groups.
local flatGroupKeys = {level = "By Level", complete = "By %% Complete", latest = "By Latest", proximity = "By Proximity"}

function TrackerQuestOrder.GetQuestGroupName(quest)
    local profile = Questie.db.profile
    if not _GroupsByZone(profile) then
        local key = flatGroupKeys[profile.trackerQuestSort]
        if not key then return "Quests" end
        return "Quests (" .. key .. (profile.trackerQuestSortReversed and " Reversed" or "") .. ")"
    end
    if quest.NativeOnly then return quest.zoneName end

    local zoneOrSort = quest.zoneOrSort or 0
    if zoneOrSort > 0 then return TrackerUtils:GetZoneNameByID(zoneOrSort, "Unknown Zone") end
    if zoneOrSort < 0 then return TrackerUtils:GetCategoryNameByID(zoneOrSort) end
    Questie.Debug(Questie.DEBUG_CRITICAL, "[TrackerQuestOrder:GetQuestGroupName] Missing zone for quest", quest.Id)
    return "Unknown Zone"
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

local function _CollectQuestDetails(quests, zoneMatches)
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
                quest = quest,
                zoneName = TrackerQuestOrder.GetQuestGroupName(quest),
                questCompletePercent = percent,
                timedQuest = timedQuest,
            }
        end
    end

    return sortedQuestIds, questDetails
end

local function _IsProximitySort(profile)
    return profile.trackerZoneSort == "proximity" or profile.trackerQuestSort == "proximity"
end

local function _GetProximity(sortedQuestIds, questDetails)
    local proximity, zoneDistances = {}, {}
    for _, questId in ipairs(sortedQuestIds) do
        local details = questDetails[questId]
        local distance, zone, questContinent = _GetNearestQuestSortData(details.quest)
        proximity[questId] = {distance = distance, continent = questContinent}
        if zone and distance then
            local name = details.zoneName
            zoneDistances[name] = math.min(zoneDistances[name] or math.huge, distance)
        end
    end
    return proximity, zoneDistances
end

local function _SortQuestsByProximity(sortedQuestIds, questDetails, proximity, reversed)
    local continent = _GetContinent(C_Map.GetBestMapForUnit("player"))
    table.sort(sortedQuestIds, function(a, b)
        local aHere, bHere = proximity[a].continent == continent, proximity[b].continent == continent
        if aHere ~= bHere then
            if reversed then return bHere end
            return aHere
        end
        local aDistance, bDistance = proximity[a].distance, proximity[b].distance
        if aDistance ~= bDistance then
            if aDistance == nil then return reversed end
            if bDistance == nil then return not reversed end
            if reversed then return aDistance > bDistance end
            return aDistance < bDistance
        end
        local aLevel, bLevel = questDetails[a].quest.level, questDetails[b].quest.level
        if aLevel ~= bLevel then
            if reversed then return aLevel > bLevel end
            return aLevel < bLevel
        end
        -- Stable ties avoid needless renders when distances and levels are equal.
        return Sorter.CompareBySuffix(a, b)
    end)
end

local function _Sort(quests, zoneMatches, profile)
    local sortedQuestIds, questDetails = _CollectQuestDetails(quests, zoneMatches)
    local proximity, zoneDistances
    if _IsProximitySort(profile) then
        proximity, zoneDistances = _GetProximity(sortedQuestIds, questDetails)
    end

    local questSort, reverseQuests = profile.trackerQuestSort, profile.trackerQuestSortReversed
    if questSort == "level" then
        local sort = reverseQuests and Sorter.byLevelReverse or Sorter.byLevel
        sort(sortedQuestIds, questDetails)
    elseif questSort == "complete" then
        local sort = reverseQuests and Sorter.byCompleteReverse or Sorter.byComplete
        sort(sortedQuestIds, questDetails)
    elseif questSort == "latest" then
        Sorter.byAcceptOrder(sortedQuestIds, questDetails, _GetAcceptOrder(), reverseQuests)
    elseif questSort == "proximity" then
        _SortQuestsByProximity(sortedQuestIds, questDetails, proximity, reverseQuests)
    else
        table.sort(sortedQuestIds)
    end

    local zoneSort, reverseZones = profile.trackerZoneSort, profile.trackerZoneSortReversed
    if zoneSort == "alphabetical" then
        Sorter.byZone(sortedQuestIds, questDetails, function(a, b)
            if reverseZones then return a > b end
            return a < b
        end)
    elseif zoneSort == "proximity" then
        Sorter.byZone(sortedQuestIds, questDetails, function(a, b)
            local aDistance, bDistance = zoneDistances[a], zoneDistances[b]
            if aDistance == bDistance then return a < b end
            if not aDistance then return false end
            if not bDistance then return true end
            if reverseZones then return aDistance > bDistance end
            return aDistance < bDistance
        end)
    end
    return sortedQuestIds, questDetails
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

local function _RefreshProximityOrder(state)
    -- A cancelled callback must never affect a replacement timer.
    if proximityTimer ~= state then return end
    local profile = Questie.db.profile
    if _GetSortKey(profile) ~= state.sortKey or not profile.trackerEnabled or IsInInstance() then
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
            or not Questie.db.profile.trackerEnabled or IsInInstance() then
            return
        end
        TrackerQuestOrder.FilterProximityTimer = true
        QuestieTracker:Update()
    end)
end

local function _UpdateProximityTimer(profile, sortedQuestIds)
    if not _IsProximitySort(profile) or not profile.trackerEnabled or IsInInstance() then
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
    local sortedQuestIds, questDetails = _Sort(quests, zoneMatches, profile)
    _UpdateProximityTimer(profile, sortedQuestIds)
    return sortedQuestIds, questDetails, not _GroupsByZone(profile)
end
