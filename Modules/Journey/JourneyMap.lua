---@class JourneyMap
local JourneyMap = QuestieLoader:CreateModule("JourneyMap")
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
local MapIconFlash = QuestieLoader:ImportModule("MapIconFlash")
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
local l10n = QuestieLoader:ImportModule("l10n")

-- The map stores ordinary Journey pins under "any", with negative object IDs.
function JourneyMap.IsPinned(id)
    local manual = QuestieMap.manualFrames and QuestieMap.manualFrames.any
    return manual and manual[id] ~= nil
end

function JourneyMap.SetPinned(id, shown)
    if not shown then
        QuestieMap:UnloadManualFrames(id)
    elseif not JourneyMap.IsPinned(id) then
        if id > 0 then
            QuestieMap:ShowNPC(id, nil, nil, nil, nil, nil, nil, nil, true)
        else
            QuestieMap:ShowObject(-id, nil, nil, nil, nil, nil, nil, true)
        end
    end
end

function JourneyMap.GetMapForZone(zoneId)
    local entrances = ZoneDB:GetDungeonLocation(zoneId)
    return ZoneDB:GetUiMapIdByAreaId(entrances and entrances[1][1] or zoneId)
end

local function OpenMap(frames, mapId)
    if not mapId then return end
    if InCombatLockdown() then
        Questie:Print(l10n("Can't open the map while in combat. Open it manually."))
        return
    end
    MapIconFlash.OpenMapAndFlash(frames, mapId)
end

---Open a specific location link or the closest map for the pins that were added.
function JourneyMap.ShowManualPins(ids, mapId)
    local frames = {}
    local manual = QuestieMap.manualFrames and QuestieMap.manualFrames.any
    for _, id in ipairs(ids) do
        for _, name in pairs(manual and manual[id] or {}) do
            local frame = _G[name]
            if frame then frames[name] = frame end
        end
    end
    OpenMap(frames, mapId or MapIconFlash.GetTargetMap(frames))
end

local function GetQuestFrames(questId, active, complete)
    local targets, finishers = {}, {}
    for name, frame in pairs(QuestieMap:GetFramesForQuest(questId)) do
        if MapIconFlash.IsFlashable(frame) then
            local data = frame.data
            local objective = data.ObjectiveData
            if (not active and data.Type == "available")
                or (active and not complete and objective and not objective.Completed) then
                targets[name] = frame
            elseif active and data.Type == "complete" then
                finishers[name] = frame
            end
        end
    end
    return next(targets) and targets or finishers
end

local function GetEndpointPins(endpoints)
    local ids, seen = {}, {}
    local function Add(sourceIds, sign, query)
        for _, id in pairs(sourceIds or {}) do
            local mapId = sign * id
            if not seen[mapId] and next(query(id, "spawns") or {}) then
                seen[mapId] = true
                ids[#ids + 1] = mapId
            end
        end
    end
    Add(endpoints.NPC, 1, QuestieDB.QueryNPCSingle)
    Add(endpoints.GameObject, -1, QuestieDB.QueryObjectSingle)
    for _, itemId in pairs(endpoints.Item or {}) do
        if not QuestieCorrections.questItemBlacklist[itemId] then
            Add(QuestieDB.QueryItemSingle(itemId, "npcDrops"), 1, QuestieDB.QueryNPCSingle)
            Add(QuestieDB.QueryItemSingle(itemId, "objectDrops"), -1, QuestieDB.QueryObjectSingle)
        end
    end
    return ids
end

function JourneyMap.GetQuestMapAction(quest, finisher)
    local id = quest.Id
    local function GetTargets()
        local active = QuestiePlayer.currentQuestlog[id]
        local complete = active and QuestieDB.IsComplete(id) == 1
        local frames = GetQuestFrames(id, active, complete)
        return frames, MapIconFlash.GetTargetMap(frames), active and finisher or (quest.Starts or {})
    end
    local _, mapId, endpoints = GetTargets()
    if not mapId and #GetEndpointPins(endpoints) == 0 then return end

    return function()
        local frames, currentMap, currentEndpoints = GetTargets()
        if currentMap then
            OpenMap(frames, currentMap)
        else
            local pins = GetEndpointPins(currentEndpoints)
            for _, mapPin in ipairs(pins) do JourneyMap.SetPinned(mapPin, true) end
            JourneyMap.ShowManualPins(pins)
        end
    end
end
