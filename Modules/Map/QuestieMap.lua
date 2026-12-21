---@class QuestieMap
local QuestieMap = QuestieLoader:CreateModule("QuestieMap");
---@type QuestieMapUtils
QuestieMap.utils = QuestieMap.utils or {}

-------------------------
--Import modules.
-------------------------
---@type QuestieFramePool
local QuestieFramePool = QuestieLoader:ImportModule("QuestieFramePool");
---@type QuestieDBMIntegration
local QuestieDBMIntegration = QuestieLoader:ImportModule("QuestieDBMIntegration");
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib");
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer");
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB");
local QuestieEvent = QuestieLoader:ImportModule("QuestieEvent")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type WeaponMasterSkills
local WeaponMasterSkills = QuestieLoader:ImportModule("WeaponMasterSkills")
---@type Phasing
local Phasing = QuestieLoader:ImportModule("Phasing")
local QuestieWaypoints = QuestieLoader:ImportModule("QuestieWaypoints")
local QuestiePartyObjectives = QuestieLoader:ImportModule("QuestiePartyObjectives")

--- COMPATIBILITY ---
local C_Timer = QuestieCompat.C_Timer
local C_Map = QuestieCompat.C_Map

QuestieMap.ICON_MAP_TYPE = "MAP";
QuestieMap.ICON_MINIMAP_TYPE = "MINIMAP";

--Useful links.
-- https://github.com/tomrus88/BlizzardInterfaceCode/blob/master/Interface/SharedXML/Pools.lua
-- https://www.townlong-yak.com/framexml/27101/Blizzard_MapCanvas/Blizzard_MapCanvas.lua
-- https://www.townlong-yak.com/framexml/27101/Blizzard_MapCanvas/MapCanvas_DataProviderBase.lua
-- https://www.townlong-yak.com/framexml/27101/Blizzard_MapCanvas/MapCanvas_PinFrameLevelsManager.lua

-- List of frames sorted by quest ID (automatic notes)
-- E.g. {[questId] = {[frameName] = frame, ...}, ...}
-- For details about frame.data see calls to QuestieMap.DrawWorldIcon
QuestieMap.questIdFrames = {}
-- List of frames sorted by NPC/object ID (manual notes)
-- id > 0: NPC
-- id < 0: object
-- E.g. {[-objectId] = {[frameName] = frame, ...}, ...}
-- For details about frame.data see QuestieMap.ShowNPC and QuestieMap.ShowObject
QuestieMap.manualFrames = {}
-- Retain explicitly requested notes while their dynamic locations are hidden.
local dynamicManualNotes = {}

local singlePinNpcIds = {
    [4772] = true, -- Ultham Ironhorn: nearby event-exclusive positions share one pin per zone.
}

--Used in my fadelogic.
local fadeOverDistance = 10;
local normalizedValue = 1 / fadeOverDistance; --Opacity / Distance to fade over

local HBD = QuestieCompat.HBD or LibStub("HereBeDragonsQuestie-2.0")
local HBDPins = QuestieCompat.HBDPins or LibStub("HereBeDragonsQuestie-Pins-2.0")
local _MinimapIconSetFade
local _MinimapIconFadeLogic

--We should really try and squeeze out all the performance we can, especially in this.
local tostring = tostring;
local tinsert = table.insert;
local pairs = pairs;
local ipairs = ipairs;
local tunpack = unpack;

local coYield = coroutine.yield
local coRunning = coroutine.running
local TICKS_PER_YIELD = 30

local math_max = math.max;
local math_min = math.min;
local math_sqrt = math.sqrt;
local string = string;

local function _IsSpawnVisible(spawn)
    return Phasing.IsSpawnDataVisible(spawn)
end

function QuestieMap:SetWaypointLinesVisible()
    QuestieWaypoints.Refresh()
end

local function _CopyManualTooltipDataWithCoordinates(data, x, y)
    local tooltipData = data.ManualTooltipData
    if not tooltipData then
        return nil
    end

    local copy = {}
    for key, value in pairs(tooltipData) do
        if key ~= "Body" then
            copy[key] = value
        end
    end

    copy.Body = {}
    for _, line in ipairs(tooltipData.Body or {}) do
        tinsert(copy.Body, line)
    end

    tinsert(copy.Body, { "Coordinates:", string.format("%.2f, %.2f", x, y) })

    return copy
end

local alreadyErroredDungeonZones = {}

local function _GetDistanceToNearestResolvedSpawn(zone, spawn, playerX, playerY, playerI)
    local bestDistance, bestSpawn, bestSpawnZone
    local resolvedSpawns

    if spawn[1] == -1 or spawn[2] == -1 then
        local dungeonLocation = ZoneDB:GetDungeonLocation(zone)
        if not dungeonLocation then
            local parentZoneId = ZoneDB:GetParentZoneId(zone)
            if parentZoneId then
                dungeonLocation = ZoneDB:GetDungeonLocation(parentZoneId)
            end
        end
        if (not dungeonLocation) and (not alreadyErroredDungeonZones[zone]) then
            alreadyErroredDungeonZones[zone] = true
            Questie.Error("No dungeon location found for zoneId:", zone, "Please report this on Github or Discord!")
        end

        resolvedSpawns = {}
        for _, location in pairs(dungeonLocation or {}) do
            tinsert(resolvedSpawns, {zone = location[1], x = location[2], y = location[3]})
        end
    else
        resolvedSpawns = {{zone = zone, x = spawn[1], y = spawn[2]}}
    end

    for _, resolvedSpawn in pairs(resolvedSpawns) do
        local uiMapId = ZoneDB:GetUiMapIdByAreaId(resolvedSpawn.zone)
        if uiMapId then
            local dX, dY, dInstance = HBD:GetWorldCoordinatesFromZone(resolvedSpawn.x / 100.0, resolvedSpawn.y / 100.0, uiMapId)
            if dX and dY and dInstance then
                local dist = HBD:GetWorldDistance(dInstance, playerX, playerY, dX, dY)
                if dist then
                    if dInstance ~= playerI then
                        dist = 500000 + dist * 100 -- hack
                    end
                    if (not bestDistance) or dist < bestDistance then
                        bestDistance = dist
                        bestSpawn = {resolvedSpawn.x, resolvedSpawn.y}
                        bestSpawnZone = resolvedSpawn.zone
                    end
                end
            end
        end
    end

    return bestDistance, bestSpawn, bestSpawnZone
end


local drawTimer
local drawQueueTickRate
local fadeLogicTimerShown
local fadeLogicCoroutine


local hoveredQuestId, questHoverOwner

function QuestieMap:IsQuestHovered(questId)
    return questId ~= nil and questId == hoveredQuestId
end

local function SetQuestFrameHighlight(questId, highlighted)
    if not questId then return end
    QuestieMap:ForQuestFrames(questId, function(frame)
        if frame.SetHoverHighlight and not frame.isManualIcon and frame.data and frame.data.Id == questId then
            frame:SetHoverHighlight(highlighted and not frame._needsUnload)
        end
    end)
end

function QuestieMap:SetHoveredQuest(owner, questId)
    if not questId and questHoverOwner ~= owner then return end
    if hoveredQuestId ~= questId then
        SetQuestFrameHighlight(hoveredQuestId, false)
        hoveredQuestId = questId
        SetQuestFrameHighlight(questId, true)
    end
    questHoverOwner = questId and owner or nil
end

--* TODO: How the frames are handled needs to be reworked, why are we getting them from _G
--Get the frames for a quest, this returns all of the frames
function QuestieMap:GetFramesForQuest(questId)
    local frames = {}
    --If no frames exists or if the quest does not exist we just return an empty list
    if QuestieMap.questIdFrames[questId] then
        for _, name in pairs(QuestieMap.questIdFrames[questId]) do
            if _G[name] then
                frames[name] = _G[name]
            end
        end
    end
    return frames
end

function QuestieMap:ForQuestFrames(questId, callback)
    local frameNames = QuestieMap.questIdFrames[questId]
    if not frameNames then
        return false
    end

    for _, name in pairs(frameNames) do
        local frame = _G[name]
        if frame and callback(frame, name) then
            return true
        end
    end

    return false
end

local function _SnapshotQuestFrames(questId, iconType, noteType, localOnly)
    local frameNames = QuestieMap.questIdFrames[questId]
    local frames = {}
    if not frameNames then
        return frames
    end

    for name in pairs(frameNames) do
        local frame = _G[name]
        local data = frame and frame.data
        if not frame then frameNames[name] = nil end
        if frame and data
            and not (localOnly and data.ObjectiveData and data.ObjectiveData.IsPartyObjective)
            and ((not iconType) or data.Icon == iconType)
            and ((not noteType) or data.Type == noteType) then
            frames[#frames + 1] = {
                name = name,
                frame = frame,
                generation = frame._generation,
                data = data,
            }
        end
    end
    return frames
end

local function _IsCurrentQuestFrame(questId, frameInfo)
    local frameNames = QuestieMap.questIdFrames[questId]
    return frameNames
        and frameNames[frameInfo.name]
        and frameInfo.frame._generation == frameInfo.generation
        and frameInfo.frame.data == frameInfo.data
end

---@param yieldRefresh (fun(forceYield: boolean): boolean)? Optional shared refresh budget.
---@param localOnly boolean? Preserve party objectives when the local player finishes.
function QuestieMap:UnloadQuestFrames(questId, iconType, noteType, yieldRefresh, localOnly)
    assert(coRunning(), "UnloadQuestFrames must be called from a coroutine")

    if QuestieMap.questIdFrames[questId] then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieMap] Unloading quest frames for questid:", questId)
        local yieldCount = 0
        for _, frameInfo in ipairs(_SnapshotQuestFrames(questId, iconType, noteType, localOnly)) do
            -- A yield may allow the same frame name to be reused for new data.
            if _IsCurrentQuestFrame(questId, frameInfo) then
                local objective = frameInfo.data.ObjectiveData
                QuestieFramePool:UnloadFrame(frameInfo.frame)

                if objective and not objective.IsPartyObjective and not iconType and not noteType then
                    objective.AlreadySpawned = {}
                end

                yieldCount = yieldCount + 1
                if yieldRefresh then
                    if yieldRefresh(yieldCount >= TICKS_PER_YIELD) then
                        yieldCount = 0
                    end
                elseif yieldCount >= TICKS_PER_YIELD then
                    yieldCount = 0
                    coYield()
                end
            end
        end
    end
    if not iconType and not noteType and QuestiePartyObjectives.ScheduleUpdate then
        QuestiePartyObjectives:ScheduleUpdate(questId)
    end
end

--Get the frames for manual note, this returns all of the frames/spawns
---@param id number @The ID of the NPC (>0) or object (<0)
function QuestieMap:GetManualFrames(id, typ)
    typ = typ or "any"
    local frames = {}
    --If no frames exists or if the quest does not exist we just return an empty list
    if QuestieMap.manualFrames[typ] and (QuestieMap.manualFrames[typ][id]) then
        for _, name in pairs(QuestieMap.manualFrames[typ][id]) do
            tinsert(frames, _G[name])
        end
    end
    return frames
end

---@param id number @The ID of the NPC (>0) or object (<0)
function QuestieMap:UnloadManualFrames(id, typ)
    typ = typ or "any"
    if dynamicManualNotes[typ] then dynamicManualNotes[typ][id] = nil end
    if QuestieMap.manualFrames[typ] and (QuestieMap.manualFrames[typ][id]) then
        for _, frame in ipairs(QuestieMap:GetManualFrames(id, typ)) do
            QuestieFramePool:UnloadFrame(frame);
        end
        QuestieMap.manualFrames[typ][id] = nil;
    end
end

function QuestieMap:ResetManualFrames(typ)
    typ = typ or "any"
    dynamicManualNotes[typ] = nil
    if not QuestieMap.manualFrames[typ] then return end
    for id, _ in pairs(QuestieMap.manualFrames[typ]) do
        QuestieMap:UnloadManualFrames(id, typ)
    end
end

-- Rescale all the icons
function QuestieMap:RescaleIcons()
    local mapScale = QuestieMap.GetScaleValue()
    for _, framelist in pairs(QuestieMap.questIdFrames) do
        for _, frameName in pairs(framelist) do
            QuestieMap.utils.RescaleIcon(frameName, mapScale)
        end
    end
    for _, frameTypeList in pairs(QuestieMap.manualFrames) do
        for _, framelist in pairs(frameTypeList) do
            for _, frameName in ipairs(framelist) do
                QuestieMap.utils.RescaleIcon(frameName, mapScale)
            end
        end
    end
end

function QuestieMap:RescaleManualIcons()
    local mapScale = QuestieMap.GetScaleValue()
    for _, frameTypeList in pairs(QuestieMap.manualFrames) do
        for _, framelist in pairs(frameTypeList) do
            for _, frameName in ipairs(framelist) do
                QuestieMap.utils.RescaleIcon(frameName, mapScale)
            end
        end
    end
end

-- Rescale all Townsfolk icons
function QuestieMap:RescaleTownsfolkIcons()
    QuestieMap:RescaleManualIcons()
end

local mapDrawQueue = {}
local minimapDrawQueue = {}
local mapDrawQueueHead, mapDrawQueueTail = 1, 0
local minimapDrawQueueHead, minimapDrawQueueTail = 1, 0
local getDrawTime = QuestieLoader.GetProfilerTime
local MIN_DRAWS_PER_CYCLE = 24
local MAX_DRAWS_PER_CYCLE = 250
local DRAW_BUDGET_SECONDS = 0.008

---Each draw iteration can process one entry from each queue.
function QuestieMap.GetDrawQueueSize()
    return math_max(mapDrawQueueTail - mapDrawQueueHead + 1, minimapDrawQueueTail - minimapDrawQueueHead + 1)
end

local function _PopDrawQueue(queue, head, tail)
    if head > tail then
        return nil, head, tail
    end

    local value = queue[head]
    queue[head] = nil
    head = head + 1

    if head > tail then
        head = 1
        tail = 0
    end

    return value, head, tail
end

local function _GetManualScaleProfile(frame)
    if not frame.isManualIcon then
        return Questie.db.profile.globalScale
    end

    if frame.data and frame.data.ManualScaleType == "instance" then
        return Questie.db.profile.globalInstanceScale
    end

    return Questie.db.profile.globalTownsfolkScale
end

function QuestieMap:InitializeQueue() -- now called on every loading screen
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieMap] Starting draw queue timer!")
    local isInInstance, instanceType = IsInInstance()

    local desiredTickRate
    if isInInstance and instanceType == "raid" then
        desiredTickRate = 0.4 -- slower update rate in raids instead of disabling updates entirely
    else
        desiredTickRate = 0.2
    end

    if drawTimer and drawQueueTickRate ~= desiredTickRate then
        drawTimer:Cancel()
        drawTimer = nil
    end

    drawQueueTickRate = desiredTickRate

    if not drawTimer then
        drawTimer = C_Timer.NewTicker(drawQueueTickRate, QuestieMap.ProcessQueue)
    end

    if not fadeLogicTimerShown then
        -- ! Remember to update the distance variable in ProcessShownMinimapIcons if you change the timer
        fadeLogicTimerShown = C_Timer.NewTicker(0.1, function()
            if fadeLogicCoroutine and coroutine.status(fadeLogicCoroutine) == "suspended" then
                local success, errorMsg = coroutine.resume(fadeLogicCoroutine)
                if (not success) then
                    Questie.Error("Please report on Github or Discord. Minimap pins fade logic coroutine stopped:", errorMsg)
                    fadeLogicCoroutine = nil
                end
            end
        end)
    end

    if not fadeLogicCoroutine then
        fadeLogicCoroutine = coroutine.create(QuestieMap.ProcessShownMinimapIcons)
    end
end

---@return number @A scale value that is based of the map currently open, smaller icons for World and Continent
function QuestieMap.GetScaleValue()
    local map = HBDPins.worldmapProvider and HBDPins.worldmapProvider:GetMap()
    local mapId = map and map:GetMapID()
    local scaling = 1;
    if C_Map and C_Map.GetMapInfo and mapId then
        local mapInfo = C_Map.GetMapInfo(mapId)
        if not mapInfo then
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieMap:GetScaleValue] No map info for uiMapID:", tostring(mapId))
        elseif (mapInfo.mapType == 0) then     --? Cosmic, This is probably not needed but for the sake of completion...
            scaling = 0.85
        elseif (mapInfo.mapType == 1) then -- World
            scaling = 0.85
        elseif (mapInfo.mapType == 2) then -- Continent
            scaling = 0.9
        end
    end
    return scaling
end

function QuestieMap:ProcessShownMinimapIcons()
    --Upvalue the most used functions in here
    local getTime, cYield, getWorldPos = GetTime, coroutine.yield, HBD.GetPlayerWorldPosition

    --Max icons per tick
    local maxCount = 50

    --Local variables defined here instead of in loop
    --saves time because it doesn't need to remake the variables
    local doEdgeUpdate = true
    local playerX, playerY
    local count
    local lastUpdate = getTime()
    local lastMinimapPinRevision = HBDPins.minimapPinRevision or 0

    local xd, yd
    local totalDistance = 0

    --This coroutine never dies, we want it to keep looping forever
    --yield stops it from being "infinite" and crashing the game
    while true do
        count = 0

        playerX, playerY = getWorldPos()

        --Calculate squared distance
        -- No need for absolute values as these are used only as squared
        xd = (playerX or 0) - (QuestieMap.playerX or 0)
        yd = (playerY or 0) - (QuestieMap.playerY or 0)
        --Instead of math.sqrt we just used the square distance for speed
        local movedDistance = xd * xd + yd * yd
        totalDistance = totalDistance + movedDistance


        --These variables are used inside the fadelogic
        QuestieMap.playerX = playerX
        QuestieMap.playerY = playerY

        local pinRevision = HBDPins.minimapPinRevision or 0
        local pinsChanged = pinRevision ~= lastMinimapPinRevision
        if pinsChanged then
            lastMinimapPinRevision = pinRevision
        end

        -- Only update icons on the edge every 1 seconds
        -- totalDistance is used because sometimes we move so fast that we need to update it more often.
        -- ! Remember to update the distance variable if you change the timer
        if totalDistance > 3 or getTime() - lastUpdate >= 1 then
            doEdgeUpdate = true
            lastUpdate = getTime()
            --print("Dist:", totalDistance)
            totalDistance = 0
        end

        if movedDistance <= 0 and (not pinsChanged) and (not doEdgeUpdate) then
            cYield()
        else

            ---@param minimapFrame IconFrame
            for minimapFrame, data in pairs(HBDPins.activeMinimapPins) do
                if minimapFrame.miniMapIcon and ((data.distanceFromMinimapCenter < 1.1) or pinsChanged or (doEdgeUpdate and data.onEdge)) then
                    if minimapFrame.FadeLogic then
                        minimapFrame:FadeLogic()
                    end
                    if minimapFrame.GlowUpdate then
                        minimapFrame:GlowUpdate()
                    end
                end

                --Never run more than maxCount in a single run
                if count > maxCount then
                    cYield()
                    if (not HBDPins.activeMinimapPins[minimapFrame]) then
                        -- table has been edited during traversal at critical key. we can't continue iterating over it. stop iteration and start again.
                        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieMap:ProcessShownMinimapIcons] FadeLogic loop coroutine: HBDPins.activeMinimapPins doesn't have the key anymore.")
                        -- force reupdate imeadiately
                        totalDistance = 9000
                        break
                    end
                    count = 0
                else
                    count = count + 1
                end
            end
            cYield()
        end
        doEdgeUpdate = false
    end
end

function QuestieMap:QueueDraw(drawType, ...)
    if drawType == QuestieMap.ICON_MAP_TYPE then
        mapDrawQueueTail = mapDrawQueueTail + 1
        mapDrawQueue[mapDrawQueueTail] = { ... }
    elseif drawType == QuestieMap.ICON_MINIMAP_TYPE then
        minimapDrawQueueTail = minimapDrawQueueTail + 1
        minimapDrawQueue[minimapDrawQueueTail] = { ... }
    end
end

function QuestieMap.ProcessQueue()
    local queueSize = QuestieMap.GetDrawQueueSize()
    if queueSize == 0 then return end

    local deadline = getDrawTime and (getDrawTime() + DRAW_BUDGET_SECONDS)
    local scaleValue = QuestieMap.GetScaleValue()
    local maxDraws = deadline and MAX_DRAWS_PER_CYCLE or MIN_DRAWS_PER_CYCLE

    for iteration = 1, math_min(maxDraws, queueSize) do
        if deadline and iteration > MIN_DRAWS_PER_CYCLE and getDrawTime() >= deadline then
            break
        end

        local mapDrawCall
        mapDrawCall, mapDrawQueueHead, mapDrawQueueTail = _PopDrawQueue(mapDrawQueue, mapDrawQueueHead, mapDrawQueueTail)
        if mapDrawCall then
            local frame = mapDrawCall[2];
            HBDPins:AddWorldMapIconMap(tunpack(mapDrawCall));

            --? If you ever chanage this logic, make sure you change the logic in QuestieMap.utils.RescaleIcon function too!
            local scaleProfile = _GetManualScaleProfile(frame)
            local size = (16 * (frame.data.IconScale or 1) * (scaleProfile or 0.7)) * scaleValue;
            frame:SetSize(size, size)

            QuestieMap.utils.SetDrawOrder(frame)

            mapDrawCall[2]._loaded = true
            if mapDrawCall[2]._needsUnload then
                QuestieFramePool:UnloadFrame(mapDrawCall[2])
            end
        end

        local minimapDrawCall
        minimapDrawCall, minimapDrawQueueHead, minimapDrawQueueTail = _PopDrawQueue(minimapDrawQueue, minimapDrawQueueHead, minimapDrawQueueTail)
        if minimapDrawCall then
            local frame = minimapDrawCall[2];
            HBDPins:AddMinimapIconMap(tunpack(minimapDrawCall));

            QuestieMap.utils.SetDrawOrder(frame)

            minimapDrawCall[2]._loaded = true
            if minimapDrawCall[2]._needsUnload then
                QuestieFramePool:UnloadFrame(minimapDrawCall[2])
            end
        end
    end
end

local function _DrawManualSpawn(data, zone, coords, typ, drawnEntrances)
    local entrances = ZoneDB:GetDungeonLocation(zone)
    if entrances then
        if not drawnEntrances[entrances] then
            for _, entrance in ipairs(entrances) do
                QuestieMap:DrawManualIcon(data, entrance[1], entrance[2], entrance[3], typ)
            end
            drawnEntrances[entrances] = true
        end
        if coords[1] == -1 or coords[2] == -1 then return end
    end
    return QuestieMap:DrawManualIcon(data, zone, coords[1], coords[2], typ, coords)
end

-- Show NPC on map
-- This function does the same for manualFrames as similar functions in
-- QuestieQuest do for questIdFrames
---@param npcID number @The ID of the NPC
---@param fromJourney boolean? @Use the Journey ID preference for the default tooltip body
function QuestieMap:ShowNPC(npcID, icon, scale, title, body, disableShiftToRemove, typ, excludeDungeon, fromJourney)
    if type(npcID) ~= "number" then
        Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieMap:ShowNPC] Got <" .. type(npcID) .. "> instead of <number>")
        return
    end
    -- get the NPC data
    local npc = QuestieDB:GetNPC(npcID)
    if (not npc) or (not npc.spawns) then return end

    local seasonalVendors = QuestieDB.seasonalVendorEvents
    local seasonalVendor = typ ~= nil and typ ~= "any" and seasonalVendors ~= nil and seasonalVendors[npcID] ~= nil
    if seasonalVendor or Phasing.HasDynamicSpawns(npc.spawns) then
        typ = typ or "any"
        dynamicManualNotes[typ] = dynamicManualNotes[typ] or {}
        dynamicManualNotes[typ][npcID] = {
            npcID, icon, scale, title, body, disableShiftToRemove, typ, excludeDungeon, fromJourney,
            seasonalVendor = seasonalVendor,
        }
    end

    local npcSpawns, npcWaypoints = npc.spawns, npc.waypoints
    if seasonalVendor then
        npcSpawns, npcWaypoints = QuestieEvent.GetVendorGeometry(npcID, npcSpawns, npcWaypoints)
        if not npcSpawns then return end
    end

    -- create the icon data
    local data = {}
    data.id = npc.id
    data.Icon = icon or "Interface\\WorldMap\\WorldMapPartyIcon"

    data.GetIconScale = function() return scale or Questie.db.profile.manualScale or 0.7 end
    data.IconScale = data:GetIconScale()
    data.Type = "manual"
    data.spawnType = "monster"
    data.npcData = npc
    data.Name = npc.name
    data.IsObjectiveNote = false
    data.ManualTooltipData = {}
    local baseTitle = title or (npc.name .. " (" .. l10n("NPC") .. ")")
    data.ManualTooltipData.Title = WeaponMasterSkills.AppendSkillsToTitle(baseTitle, data.id)
    local level = tostring(npc.minLevel)
    if npc.minLevel ~= npc.maxLevel then
        level = level .. '-' .. tostring(npc.maxLevel)
    end
    if not body then
        local idOption = fromJourney and "showJourneyNPCID" or "enableTooltipsNPCID"
        body = {{'ID:', tostring(npc.id), option = idOption}, {'Level:', level}}
        if npc.minLevelHealth and npc.minLevelHealth > 0 then
            local health = tostring(npc.minLevelHealth)
            if npc.maxLevelHealth and npc.maxLevelHealth > npc.minLevelHealth then
                health = health .. '-' .. tostring(npc.maxLevelHealth)
            end
            body[#body + 1] = {'Health:', health}
        end
    end
    data.ManualTooltipData.Body = body
    data.ManualTooltipData.disableShiftToRemove = disableShiftToRemove

    local manualIcons = {}
    local visibleSpawnZones = {}
    local drawnEntrances = {}
    -- draw the notes
    for zone, spawns in pairs(npcSpawns) do
        if (zone ~= nil and spawns ~= nil) and ((not excludeDungeon) or (not ZoneDB.IsDungeonZone(zone))) then
            for _, coords in ipairs(spawns) do
                if _IsSpawnVisible(coords) and (not singlePinNpcIds[npcID] or not manualIcons[zone]) then
                    visibleSpawnZones[zone] = true

                    local spawnIcon = _DrawManualSpawn(data, zone, coords, typ, drawnEntrances)
                    manualIcons[zone] = spawnIcon or manualIcons[zone]
                end
            end
        end
    end
    -- draw waypoints
    if npcWaypoints then
        for zone, waypoints in pairs(npcWaypoints) do
            local first = waypoints[1] and waypoints[1][1]
            if (visibleSpawnZones[zone] or not npcSpawns[zone]) and
                ((not excludeDungeon) or (not ZoneDB.IsDungeonZone(zone))) and first and first[1] then
                if not manualIcons[zone] and first[1] ~= -1 and first[2] ~= -1 then
                    manualIcons[zone] = QuestieMap:DrawManualIcon(data, zone, first[1], first[2], typ)
                end
                if manualIcons[zone] then
                    QuestieMap:DrawWaypoints(manualIcons[zone], waypoints, zone, nil, "m_" .. npc.id)
                end
            end
        end
    end
end

function QuestieMap:RefreshDynamicManualNotes(affected, seasonalVendorsOnly)
    local requests = {}
    for _, notes in pairs(dynamicManualNotes) do
        for _, request in pairs(notes) do
            if not seasonalVendorsOnly or request.seasonalVendor then
                requests[#requests + 1] = request
            end
        end
    end
    for _, request in ipairs(requests) do
        local data
        if affected then
            if request.object then
                data = QuestieDB:GetObject(request[1])
            else
                data = QuestieDB:GetNPC(request[1])
            end
        end
        if not affected or not data or affected(data.spawns) then
            self:UnloadManualFrames(request.frameId or request[1], request[7])
            if request.object then
                self:ShowObject(tunpack(request, 1, 8))
            else
                self:ShowNPC(tunpack(request, 1, 9))
            end
        end
    end
end

QuestieMap.RefreshWintergraspManualNotes = QuestieMap.RefreshDynamicManualNotes

-- Show object on map
-- This function does the same for manualFrames as similar functions in
-- QuestieQuest do for questIdFrames
---@param objectID number
---@param fromJourney boolean? @Use the Journey ID preference for the default tooltip body
function QuestieMap:ShowObject(objectID, icon, scale, title, body, disableShiftToRemove, typ, fromJourney)
    if type(objectID) ~= "number" then return end
    -- get the gameobject data
    local object = QuestieDB:GetObject(objectID)
    if not object or not object.spawns then return end

    if Phasing.HasDynamicSpawns(object.spawns) then
        local noteType = typ or "any"
        local frameId = typ and objectID or -objectID
        dynamicManualNotes[noteType] = dynamicManualNotes[noteType] or {}
        local request = {objectID, icon, scale, title, body, disableShiftToRemove, typ, fromJourney}
        request.object, request.frameId = true, frameId
        dynamicManualNotes[noteType][frameId] = request
    end

    -- create the icon data
    local data = {}
    -- hack: clean up this code, we shouldnt be using negative indexes
    if typ then
        data.id = object.id
    else
        data.id = -object.id
    end
    data.Icon = icon or "Interface\\WorldMap\\WorldMapPartyIcon"
    data.GetIconScale = function() return scale or Questie.db.profile.manualScale or 0.7 end
    data.IconScale = data:GetIconScale()
    data.Type = "manual"
    data.spawnType = "object"
    data.objectData = object
    data.Name = object.name
    data.IsObjectiveNote = false
    data.ManualTooltipData = {}
    data.ManualTooltipData.Title = title or (object.name .. " (object)")
    data.ManualTooltipData.Body = body or {
        { 'ID:', tostring(object.id), option = fromJourney and "showJourneyObjectID" or "enableTooltipsObjectID" },
    }
    data.ManualTooltipData.disableShiftToRemove = disableShiftToRemove

    local drawnEntrances = {}
    -- draw the notes
    for zone, spawns in pairs(object.spawns) do
        if (zone ~= nil and spawns ~= nil) then
            for _, coords in ipairs(spawns) do
                if _IsSpawnVisible(coords) then
                    _DrawManualSpawn(data, zone, coords, typ, drawnEntrances)
                end
            end
        end
    end
end

-- Draw manually added NPC/object notes
-- TODO: item and custom notes
---@param data table @A table created by the calling function, must contain `id`, `Name`, `GetIconScale()`, and `Type`
---@param areaID number @The zone ID from the raw data
---@param x number @The X coordinate in 0-100 format
---@param y number @The Y coordinate in 0-100 format
---@param typ string? @The manual icon category
function QuestieMap:DrawManualIcon(data, areaID, x, y, typ, spawn)
    if type(data) ~= "table" then
        error("Questie" .. ": AddWorldMapIconMap: must have some data")
    end
    if type(areaID) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then
        error("Questie" .. ": AddWorldMapIconMap: 'AreaID', 'x' and 'y' must be numbers " .. areaID .. " " .. x .. " " .. y)
    end
    if type(data.id) ~= "number" then
        error("Questie" .. "Data.id must be set to the NPC or object ID!")
    end

    -- this needs to be refactored. Fix the capitalization. Who made this id instead of Id?
    data.Id = data.id

    local uiMapId = ZoneDB:GetUiMapIdByAreaId(areaID)
    if (not uiMapId) then
        if not ZoneDB:GetDungeonLocation(areaID) then
            Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieMap:DrawManualIcon] No UiMapID for areaId:", areaID, tostring(data.Name))
        end
        return nil, nil
    end
    local originalX, originalY = x, y
    local patrol = QuestieLoader:ImportModule("QuestieServerPatrol")
    if patrol.GetDrawCoordinates then x, y = patrol:GetDrawCoordinates(data, areaID, uiMapId, x, y, spawn) end
    -- set the icon
    local texture = data.Icon or "Interface\\WorldMap\\WorldMapPartyIcon"
    -- Save new zone ID format, used in QuestieFramePool
    -- create a list for all frames belonging to a NPC (id > 0) or an object (id < 0)
    typ = typ or "any"
    if not QuestieMap.manualFrames[typ] then
        QuestieMap.manualFrames[typ] = {}
    end
    if not QuestieMap.manualFrames[typ][data.id] then
        QuestieMap.manualFrames[typ][data.id] = {}
    end

    -- create the map icon
    local icon = QuestieFramePool:GetFrame()
    icon.isManualIcon = true
    icon.data = data
    icon.ManualTooltipData = _CopyManualTooltipDataWithCoordinates(data, x, y)
    icon.x = x
    icon.y = y
    icon.AreaID = areaID -- used by QuestieFramePool
    icon.UiMapID = uiMapId
    icon.miniMapIcon = false;
    icon.texture:SetTexture(texture)
    if data.TexCoords then
        icon.texture:SetTexCoord(unpack(data.TexCoords))
    else
        icon.texture:SetTexCoord(0, 1, 0, 1)
    end
    icon:SetWidth(16 * (data:GetIconScale() or 0.7))
    icon:SetHeight(16 * (data:GetIconScale() or 0.7))

    -- add the map icon
    QuestieMap:QueueDraw(QuestieMap.ICON_MAP_TYPE, Questie, icon, icon.UiMapID, x / 100, y / 100, 3) -- showFlag)
    tinsert(QuestieMap.manualFrames[typ][data.id], icon:GetName())

    -- create the minimap icon
    local iconMinimap = QuestieFramePool:GetFrame()
    iconMinimap.isManualIcon = true
    local colorsMinimap = { 1, 1, 1 }
    if data.IconColor ~= nil and Questie.db.profile.questMinimapObjectiveColors then
        colorsMinimap = data.IconColor
    end
    iconMinimap:SetWidth(16 * ((data:GetIconScale() or 0.7) * (Questie.db.profile.globalMiniMapTownsfolkScale or 0.7)))
    iconMinimap:SetHeight(16 * ((data:GetIconScale() or 0.7) * (Questie.db.profile.globalMiniMapTownsfolkScale or 0.7)))
    iconMinimap.data = data
    iconMinimap.ManualTooltipData = _CopyManualTooltipDataWithCoordinates(data, x, y)
    iconMinimap.x = x
    iconMinimap.y = y
    iconMinimap.AreaID = areaID -- used by QuestieFramePool
    iconMinimap.UiMapID = uiMapId
    iconMinimap.texture:SetTexture(texture)
    if data.TexCoords then
        iconMinimap.texture:SetTexCoord(unpack(data.TexCoords))
    else
        iconMinimap.texture:SetTexCoord(0, 1, 0, 1)
    end
    iconMinimap.texture:SetVertexColor(colorsMinimap[1], colorsMinimap[2], colorsMinimap[3], 1);
    iconMinimap.texture.r = colorsMinimap[1]
    iconMinimap.texture.g = colorsMinimap[2]
    iconMinimap.texture.b = colorsMinimap[3]
    iconMinimap.texture.a = 1
    iconMinimap.miniMapIcon = true;
    icon.minimapTwin = iconMinimap
    iconMinimap.waypointOwner = icon

    if (not iconMinimap.FadeLogic) then
        iconMinimap.SetFade = _MinimapIconSetFade
        iconMinimap.FadeLogic = _MinimapIconFadeLogic
    end

    local profile = Questie.db.profile
    -- add the minimap icon
    QuestieMap:QueueDraw(QuestieMap.ICON_MINIMAP_TYPE, Questie, iconMinimap, iconMinimap.UiMapID, x / 100, y / 100, true, profile.floatIconsOnMinimapEdge);
    tinsert(QuestieMap.manualFrames[typ][data.id], iconMinimap:GetName())

    local hideBoth = not profile.enabled or QuestieMap.utils.IsManualIconUnexplored(typ, uiMapId, x, y)
    if hideBoth or not profile.enableMapIcons then
        icon:FakeHide()
    end
    if hideBoth or not profile.enableMiniMapIcons then
        iconMinimap:FakeHide()
    end

    QuestieMap.utils.RescaleIcon(icon)

    -- return the frames in case they need to be stored seperately from QuestieMap.manualFrames
    if patrol.Register then
        patrol:Register(icon, spawn, originalX, originalY)
        patrol:Register(iconMinimap, spawn, originalX, originalY)
    end
    return icon, iconMinimap;
end

--A layer to keep the area convertion away from the other parts of the code
--coordinates need to be 0-1 instead of 0-100
--showFlag isn't required but may want to be Modified
---@return IconFrame, IconFrame
_MinimapIconSetFade = function(self, value)
    if self.lastGlowFade ~= value then
        self.lastGlowFade = value
        self.glowTexture:SetVertexColor(self.glowTexture.r, self.glowTexture.g, self.glowTexture.b, value)
        self.texture:SetVertexColor(self.texture.r, self.texture.g, self.texture.b, value)
    end
end

_MinimapIconFadeLogic = function(self)
    local profile = Questie.db.profile
    if self.miniMapIcon and self.x and self.y and self.UiMapID and HBD then
        if (QuestieMap.playerX and QuestieMap.playerY) then
            local x, y
            if self.worldX == nil then
                -- nil = never tried; false = tried and failed, don't retry
                x, y = HBD:GetWorldCoordinatesFromZone(self.x / 100, self.y / 100, self.UiMapID)
                self.worldX = x or false
                self.worldY = y or false
            end
            if self.worldX then
                x = self.worldX
                y = self.worldY
            end
            if (x and y) then
                local xd = QuestieMap.playerX - x
                local yd = QuestieMap.playerY - y
                local distanceSquared = (xd * xd + yd * yd) / 100
                local fadeLevel = profile.fadeLevel or 0
                local fadeOverPlayerDistance = profile.fadeOverPlayerDistance or 0

                if (distanceSquared > fadeLevel * fadeLevel) then
                    local distance = math_sqrt(distanceSquared)
                    local fade = 1 - (math_min(10, (distance - fadeLevel)) * normalizedValue);
                    self:SetFade(fade)
                elseif profile.fadeOverPlayer and (distanceSquared < fadeOverPlayerDistance * fadeOverPlayerDistance) then
                    local distance = math_sqrt(distanceSquared)
                    local fadeAmount = profile.fadeOverPlayerLevel + distance * (1 - profile.fadeOverPlayerLevel) / fadeOverPlayerDistance
                    -- local fadeAmount = math.max(fadeAmount, 0.5);
                    if self.faded and fadeAmount > profile.iconFadeLevel then
                        fadeAmount = profile.iconFadeLevel
                    end
                    self:SetFade(fadeAmount)
                else
                    if self.faded then
                        self:SetFade(profile.iconFadeLevel)
                    else
                        self:SetFade(1)
                    end
                end
            end
        else
            if self.faded then
                self:SetFade(profile.iconFadeLevel)
            else
                self:SetFade(1)
            end
        end
    end
end

function QuestieMap:DrawWorldIcon(data, areaID, x, y, spawn, showFlag)
    if type(data) ~= "table" then
        error("Questie" .. ": AddWorldMapIconMap: must have some data")
    end

    if not Phasing.IsSpawnDataVisible(spawn) then
        Questie.Debug(Questie.DEBUG_SPAM, "Skipping invisible spawn", spawn and spawn[3], spawn and spawn[4])
        return nil, nil
    end

    local uiMapId = ZoneDB:GetUiMapIdByAreaId(areaID)
    if (not uiMapId) then
        local parentMapId
        local mapInfo = C_Map.GetMapInfo(areaID)
        if mapInfo then
            parentMapId = mapInfo.parentMapID
        else
            parentMapId = ZoneDB:GetParentZoneId(areaID)
        end

        if (not parentMapId) then
            error("No UiMapID or fitting parentAreaId for areaId : " .. areaID .. " - " .. tostring(data.Name))
        else
            areaID = parentMapId
            uiMapId = ZoneDB:GetUiMapIdByAreaId(areaID)
        end
    end

    if (not showFlag) then
        showFlag = HBD_PINS_WORLDMAP_SHOW_WORLD
    end

    --print("UIMAPID: " .. tostring(uiMapId))
    if not uiMapId then
        --ZoneDB:GetUiMapIdByAreaId
        error("No UiMapID or fitting uiMapId for areaId : " .. areaID .. " - " .. tostring(data.Name))
    end

    local originalX, originalY = x, y
    local patrol = QuestieLoader:ImportModule("QuestieServerPatrol")
    if patrol.GetDrawCoordinates then x, y = patrol:GetDrawCoordinates(data, areaID, uiMapId, x, y, spawn) end
    local floatOnEdge = Questie.db.profile.floatIconsOnMinimapEdge

    ---@type IconFrame
    local iconMap = QuestieFramePool:GetFrame()
    iconMap.data = data
    iconMap.x = x
    iconMap.y = y
    iconMap.AreaID = areaID
    iconMap.UiMapID = uiMapId
    iconMap.miniMapIcon = false;
    iconMap:UpdateTexture(Questie.usedIcons[data.Icon]);

    ---@type IconFrame
    local iconMinimap = QuestieFramePool:GetFrame()
    iconMinimap.data = data
    iconMinimap.x = x
    iconMinimap.y = y
    iconMinimap.AreaID = areaID
    iconMinimap.UiMapID = uiMapId
    --data.refMiniMap = iconMinimap -- used for removing
    --Are we a minimap note?
    iconMinimap.miniMapIcon = true;
    iconMinimap:UpdateTexture(Questie.usedIcons[data.Icon]);
    iconMap.minimapTwin = iconMinimap
    iconMinimap.waypointOwner = iconMap

    if (not iconMinimap.FadeLogic) then
        iconMinimap.SetFade = _MinimapIconSetFade
        iconMinimap.FadeLogic = _MinimapIconFadeLogic

        -- We do not want to hook the OnUpdate again!
        -- iconMinimap:SetScript("OnUpdate", )
    end

    QuestieMap:QueueDraw(QuestieMap.ICON_MINIMAP_TYPE, Questie, iconMinimap, uiMapId, x / 100, y / 100, true, floatOnEdge)
    QuestieMap:QueueDraw(QuestieMap.ICON_MAP_TYPE, Questie, iconMap, uiMapId, x / 100, y / 100, showFlag)
    local r, g, b = iconMinimap.texture:GetVertexColor()
    QuestieDBMIntegration:RegisterHudQuestIcon(tostring(iconMap), data.Icon, uiMapId, x, y, r, g, b)

    if not QuestieMap.questIdFrames[data.Id] then
        QuestieMap.questIdFrames[data.Id] = {}
    end

    -- tinsert(QuestieMap.questIdFrames[data.Id], iconMap:GetName())
    -- tinsert(QuestieMap.questIdFrames[data.Id], iconMinimap:GetName())
    QuestieMap.questIdFrames[data.Id][iconMap:GetName()] = iconMap:GetName()
    QuestieMap.questIdFrames[data.Id][iconMinimap:GetName()] = iconMinimap:GetName()

    if iconMap:ShouldBeHidden() then
        iconMap:FakeHide()
    end

    if iconMinimap:ShouldBeHidden() then
        iconMinimap:FakeHide()
    end

    if patrol.Register then
        patrol:Register(iconMap, spawn, originalX, originalY)
        patrol:Register(iconMinimap, spawn, originalX, originalY)
    end
    return iconMap, iconMinimap;
end

--- The return type also contains, distance, zone and type but we never really use it.
---@type table<QuestId, {x:X, y:Y}>
local closestStarter = {}
function QuestieMap:RefreshDynamicStarterLocations(affected)
    for questId in pairs(QuestiePlayer.currentQuestlog or {}) do
        local quest = QuestieDB.GetQuest(questId)
        for _, npcId in ipairs(quest and quest.Starts and quest.Starts.NPC or {}) do
            local npc = QuestieDB:GetNPC(npcId)
            if npc and Phasing.HasDynamicSpawns(npc.spawns) and (not affected or affected(npc.spawns)) then
                closestStarter[questId] = nil
                break
            end
        end
        for _, objectId in ipairs(quest and quest.Starts and quest.Starts.GameObject or {}) do
            local object = QuestieDB:GetObject(objectId)
            if object and Phasing.HasDynamicSpawns(object.spawns) and (not affected or affected(object.spawns)) then
                closestStarter[questId] = nil
                break
            end
        end
    end
end

QuestieMap.RefreshWintergraspStarterLocations = QuestieMap.RefreshDynamicStarterLocations

function QuestieMap:FindClosestStarter()
    local playerX, playerY = HBD:GetPlayerWorldPosition()
    local playerZone = HBD:GetPlayerZone()
    for questId in pairs(QuestiePlayer.currentQuestlog) do
        if (not closestStarter[questId]) then
            local quest = QuestieDB.GetQuest(questId);
            if quest then
                closestStarter[questId] = {
                    distance = 999999,
                    x = -1,
                    y = -1,
                    zone = -1,
                    type = "",
                }
                for starterType, starters in pairs(quest.Starts) do
                    if (starterType == "GameObject") then
                        for _, ObjectID in ipairs(starters or {}) do
                            local obj = QuestieDB:GetObject(ObjectID)
                            if (obj ~= nil and obj.spawns ~= nil) then
                                for Zone, Spawns in pairs(obj.spawns) do
                                    if (Zone ~= nil and Spawns ~= nil) then
                                        for _, coords in ipairs(Spawns) do
                                            if _IsSpawnVisible(coords) then
                                                if (coords[1] == -1 or coords[2] == -1) then -- instace locations
                                                    local dungeonLocation = ZoneDB:GetDungeonLocation(Zone)
                                                    if dungeonLocation ~= nil then
                                                        for _, value in ipairs(dungeonLocation) do
                                                            if (value[1] and value[2]) then
                                                                local x, y, _ = HBD:GetWorldCoordinatesFromZone(value[1] / 100, value[2] / 100, ZoneDB:GetUiMapIdByAreaId(value[3]))
                                                                if (x and y) then
                                                                    local distance = QuestieLib:Euclid(playerX or 0, playerY or 0, x, y);
                                                                    if (closestStarter[questId].distance > distance) then
                                                                        closestStarter[questId].distance = distance;
                                                                        closestStarter[questId].x = x;
                                                                        closestStarter[questId].y = y;
                                                                        closestStarter[questId].zone = ZoneDB:GetUiMapIdByAreaId(Zone);
                                                                        closestStarter[questId].type = "GameObject - " .. obj.name;
                                                                    end
                                                                end
                                                            end
                                                        end
                                                    end
                                                else
                                                    local uiMapId = ZoneDB:GetUiMapIdByAreaId(Zone)
                                                    local x, y, _ = HBD:GetWorldCoordinatesFromZone(coords[1] / 100, coords[2] / 100, uiMapId)
                                                    if (x and y) then
                                                        local distance = QuestieLib:Euclid(playerX or 0, playerY or 0, x, y);
                                                        if (closestStarter[questId].distance > distance) then
                                                            closestStarter[questId].distance = distance;
                                                            closestStarter[questId].x = x;
                                                            closestStarter[questId].y = y;
                                                            closestStarter[questId].zone = uiMapId
                                                            closestStarter[questId].type = "GameObject - " .. obj.name;
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    elseif (starterType == "NPC") then
                        for _, NPCID in ipairs(starters or {}) do
                            local NPC = QuestieDB:GetNPC(NPCID)
                            if (NPC ~= nil and NPC.spawns ~= nil and NPC.friendly) then
                                for Zone, Spawns in pairs(NPC.spawns) do
                                    if (Zone ~= nil and Spawns ~= nil) then
                                        for _, coords in ipairs(Spawns) do
                                            if _IsSpawnVisible(coords) then
                                                if (coords[1] == -1 or coords[2] == -1) then
                                                    local dungeonLocation = ZoneDB:GetDungeonLocation(Zone)
                                                    if dungeonLocation ~= nil then
                                                        for _, value in ipairs(dungeonLocation) do
                                                            if (value[1] and value[2]) then
                                                                local uiMapId = ZoneDB:GetUiMapIdByAreaId(value[3])
                                                                local x, y, _ = HBD:GetWorldCoordinatesFromZone(value[1] / 100, value[2] / 100, uiMapId)
                                                                if (x and y) then
                                                                    local distance = QuestieLib:Euclid(playerX or 0, playerY or 0, x, y);
                                                                    if (closestStarter[questId].distance > distance) then
                                                                        closestStarter[questId].distance = distance;
                                                                        closestStarter[questId].x = x;
                                                                        closestStarter[questId].y = y;
                                                                        closestStarter[questId].zone = ZoneDB:GetUiMapIdByAreaId(Zone);
                                                                        closestStarter[questId].type = "NPC - " .. NPC.name;
                                                                    end
                                                                end
                                                            end
                                                        end
                                                    end
                                                elseif (coords[1] and coords[2]) then
                                                    local uiMapId = ZoneDB:GetUiMapIdByAreaId(Zone)
                                                    local x, y, _ = HBD:GetWorldCoordinatesFromZone(coords[1] / 100, coords[2] / 100, uiMapId)
                                                    if (x and y) then
                                                        local distance = QuestieLib:Euclid(playerX or 0, playerY or 0, x, y);
                                                        if (closestStarter[questId].distance > distance) then
                                                            closestStarter[questId].distance = distance;
                                                            closestStarter[questId].x = x;
                                                            closestStarter[questId].y = y;
                                                            closestStarter[questId].zone = ZoneDB:GetUiMapIdByAreaId(Zone);
                                                            closestStarter[questId].type = "NPC - " .. NPC.name;
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
                if (closestStarter[questId].x == -1) then
                    closestStarter[questId].distance = 0;
                    closestStarter[questId].x = playerX;
                    closestStarter[questId].y = playerY;
                    closestStarter[questId].zone = playerZone;
                    closestStarter[questId].type = "player";
                end
            end
        end
    end
    return closestStarter;
end

---Returns true if this exact object spawn was already looted during the current quest cycle.
---@param objective QuestObjective
---@param zone number
---@param x number
---@param y number
---@return boolean
function QuestieMap:IsLootedObjectSpawn(objective, zone, x, y)
    if not objective or objective.Type ~= "object" or not objective.questId or not objective.Index or not Questie.db.char.lootedObjectSpawns then
        return false
    end

    local questSpawns = Questie.db.char.lootedObjectSpawns[objective.questId]
    local objectiveSpawns = questSpawns and questSpawns[objective.Index]

    if not objectiveSpawns then
        return false
    end

    for _, spawn in ipairs(objectiveSpawns) do
        if spawn.expiresAt and spawn.expiresAt > time() and spawn.zone == zone and math.abs(spawn.x - x) <= 0.0001 and math.abs(spawn.y - y) <= 0.0001 then
            return true
        end
    end

    return false
end

function QuestieMap:GetNearestSpawn(objective, requiredZone)
    if not objective then
        return nil
    end
    local playerX, playerY, playerI = HBD:GetPlayerWorldPosition()
    if (not playerX) or (not playerY) then
        playerX, playerY = 0, 0
    end
    local bestDistance = 999999999
    local bestSpawn, bestSpawnZone, bestSpawnId, bestSpawnType, bestSpawnName
    -- TODO: This is just a temporary workaround - We have to find out why "objective.spawnList" can be nil
    if objective and objective.spawnList and next(objective.spawnList) then
        for id, spawnData in pairs(objective.spawnList) do
            for zone, spawns in pairs(spawnData.Spawns) do
                for _, spawn in pairs(spawns) do
                    if _IsSpawnVisible(spawn) and not QuestieMap:IsLootedObjectSpawn(objective, zone, spawn[1], spawn[2]) then
                        local dist, resolvedSpawn, resolvedZone = _GetDistanceToNearestResolvedSpawn(zone, spawn, playerX, playerY, playerI)
                        if dist and dist < bestDistance and (not requiredZone or resolvedZone == requiredZone) then
                            bestDistance = dist
                            bestSpawn = resolvedSpawn
                            bestSpawnZone = resolvedZone
                            bestSpawnId = id
                            bestSpawnType = spawnData.Type
                            bestSpawnName = spawnData.Name
                        end
                    end
                end
            end
        end
    end
    return bestSpawn, bestSpawnZone, bestSpawnName, bestSpawnId, bestSpawnType, bestDistance
end

---@param quest Quest
local function _GetNearestQuestFinisherSpawn(quest)
    local finisherSpawns
    local finisherName
    if quest.Finisher ~= nil then
        if quest.Finisher.Type == "monster" then
            finisherSpawns, finisherName = QuestieDB.QueryNPCSingle(quest.Finisher.Id, "spawns"), QuestieDB.QueryNPCSingle(quest.Finisher.Id, "name")
        elseif quest.Finisher.Type == "object" then
            finisherSpawns, finisherName = QuestieDB.QueryObjectSingle(quest.Finisher.Id, "spawns"), QuestieDB.QueryObjectSingle(quest.Finisher.Id, "name")
        end
    end
    if finisherSpawns then
        local bestDistance = 999999999
        local playerX, playerY, playerI = HBD:GetPlayerWorldPosition()
        if (not playerX) or (not playerY) then
            playerX, playerY = 0, 0
        end
        local bestSpawn, bestSpawnZone, bestSpawnType, bestSpawnName
        for zone, spawns in pairs(finisherSpawns) do
            for _, spawn in pairs(spawns) do
                if _IsSpawnVisible(spawn) then
                    local dist, resolvedSpawn, resolvedZone = _GetDistanceToNearestResolvedSpawn(zone, spawn, playerX, playerY, playerI)
                    if dist and dist < bestDistance then
                        bestDistance = dist
                        bestSpawn = resolvedSpawn
                        bestSpawnZone = resolvedZone
                        bestSpawnType = quest.Finisher.Type
                        bestSpawnName = finisherName
                    end
                end
            end
        end
        return bestSpawn, bestSpawnZone, bestSpawnName, nil, bestSpawnType, bestDistance
    end
    return nil
end

local function _GetNearestObjectiveSpawn(objectives, travelZone)
    local point, zone, name, id, kind
    local distance = 999999999
    for _, objective in pairs(objectives) do
        local eligible = travelZone and objective.Optional
            or (not travelZone and (not objective.Needed or objective.Needed ~= objective.Collected))
        if eligible then
            local spawn, area, label, entry, spawnType, dist = QuestieMap:GetNearestSpawn(objective, travelZone)
            if spawn and dist < distance then
                point, zone, name, id, kind, distance = spawn, area, label, entry, spawnType, dist
            end
        end
    end
    return point, zone, name, id, kind, distance
end

---@param quest Quest
function QuestieMap:GetNearestQuestSpawn(quest)
    if not quest then
        return nil
    end
    if quest:IsComplete() == 1 then
        local point, zone, name, id, kind, distance = _GetNearestQuestFinisherSpawn(quest)
        if quest.SpecialObjectives and next(quest.SpecialObjectives) and not (quest.ObjectiveData and next(quest.ObjectiveData))
            and not quest.HideIcons and not (Questie.db.char.hidden and Questie.db.char.hidden[quest.Id]) then
            local currentZone = QuestiePlayer:GetCurrentZoneId()
            if currentZone and currentZone ~= zone then
                local spawn, area, label, entry, spawnType, dist = _GetNearestObjectiveSpawn(quest.SpecialObjectives, currentZone)
                if spawn then
                    return spawn, area, label, entry, spawnType, dist
                end
            end
        end
        return point, zone, name, id, kind, distance
    end

    if not next(quest.Objectives) and not next(quest.SpecialObjectives) then
        return _GetNearestQuestFinisherSpawn(quest)
    end
    local point, zone, name, id, kind, distance = _GetNearestObjectiveSpawn(quest.Objectives)
    local spawn, area, label, entry, spawnType, dist = _GetNearestObjectiveSpawn(quest.SpecialObjectives)
    if spawn and dist < distance then
        return spawn, area, label, entry, spawnType, dist
    end
    return point, zone, name, id, kind, distance
end

function QuestieMap:DrawWaypoints(icon, waypoints, zone, color, entity)
    if not icon or not icon.data or not waypoints then return end
    QuestieWaypoints.Add(icon, entity, waypoints, zone, color ~= nil)
end
