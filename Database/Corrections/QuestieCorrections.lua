---@class QuestieCorrections
local QuestieCorrections = QuestieLoader:CreateModule("QuestieCorrections")

---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
---@type RamerDouglasPeucker
local RamerDouglasPeucker = QuestieLoader:ImportModule("RamerDouglasPeucker")
---@type QuestieQuestBlacklist
local QuestieQuestBlacklist = QuestieLoader:ImportModule("QuestieQuestBlacklist")
---@type QuestieNPCBlacklist
local QuestieNPCBlacklist = QuestieLoader:ImportModule("QuestieNPCBlacklist")
---@type QuestieItemBlacklist
local QuestieItemBlacklist = QuestieLoader:ImportModule("QuestieItemBlacklist")

---@type ItemRuntimeCorrections
local ItemRuntimeCorrections = QuestieLoader:ImportModule("ItemRuntimeCorrections")
---@type NPCRuntimeCorrections
local NPCRuntimeCorrections = QuestieLoader:ImportModule("NPCRuntimeCorrections")
---@type ObjectRuntimeCorrections
local ObjectRuntimeCorrections = QuestieLoader:ImportModule("ObjectRuntimeCorrections")
---@type QuestRuntimeCorrections
local QuestRuntimeCorrections = QuestieLoader:ImportModule("QuestRuntimeCorrections")

local function addOverride(overrides, entries)
    for id, fields in pairs(entries) do
        assert(type(id) == "number" and type(fields) == "table", "Invalid runtime override")
        -- Keep merged rows independent of the generated faction tables.
        local row = overrides[id] or {}
        for key, value in pairs(fields) do
            row[key] = value
        end
        overrides[id] = row
    end
end

-- Both fresh and cached databases need the current faction and event data.
function QuestieCorrections:MinimalInit()
    self.killCreditObjectiveFirst = QuestRuntimeCorrections.killCreditObjectiveFirst
    self.questTooltipHints = QuestRuntimeCorrections.questTooltipHints
    self.objectiveTooltipHints = QuestRuntimeCorrections.objectiveTooltipHints
    self.triggerEndTooltipTargets = QuestieDB.questEventTooltipTargets or {}

    ItemRuntimeCorrections:ApplyFactionFixes(QuestieDB.itemDataOverrides, addOverride)
    NPCRuntimeCorrections:ApplyFactionFixes(QuestieDB.npcDataOverrides, addOverride)
    ObjectRuntimeCorrections:ApplyFactionFixes(QuestieDB.objectDataOverrides, addOverride)
    QuestRuntimeCorrections:ApplyFactionFixes(QuestieDB.questDataOverrides, addOverride)

    QuestieCorrections.questItemBlacklist = QuestieItemBlacklist:Load()
    QuestieCorrections.questNPCBlacklist = QuestieNPCBlacklist:Load()
    QuestieCorrections.hiddenQuests = QuestieQuestBlacklist:Load()
end

function QuestieCorrections:Initialize()
    QuestieDB.requiredItemConditionQuestIds = {}
    for questId, quest in pairs(QuestieDB.questData) do
        local requiredItemConditions = quest[QuestieDB.questKeys.requiredItemConditions]
        if requiredItemConditions and next(requiredItemConditions) then
            QuestieDB.requiredItemConditionQuestIds[questId] = true
        end

        if not quest[QuestieDB.questKeys.requiredRaces] or quest[QuestieDB.questKeys.requiredRaces] == 0 then
            -- An endpoint-based client availability filter supplements AC's race mask.
            -- Mixed, neutral, missing, object and item endpoints remain unrestricted.
            local team
            local consistent = true
            local foundStarter = false
            for side = 1, 2 do
                local relation = quest[side == 1 and QuestieDB.questKeys.startedBy or QuestieDB.questKeys.finishedBy]
                if relation then
                    if (relation[2] and next(relation[2])) or (relation[3] and next(relation[3])) then
                        consistent = false
                    end
                    for _, id in pairs(relation[1] or {}) do
                        local npc = QuestieDB.npcData[id]
                        local friendly = npc and npc[QuestieDB.npcKeys.friendlyToFaction]
                        if friendly ~= "A" and friendly ~= "H" then
                            consistent = false
                        elseif team and team ~= friendly then
                            consistent = false
                        else
                            team = friendly
                        end
                        if side == 1 then
                            foundStarter = true
                        end
                    end
                end
            end
            if consistent and foundStarter and team then
                quest[QuestieDB.questKeys.requiredRaces] = team == "A" and QuestieDB.raceKeys.ALL_ALLIANCE or QuestieDB.raceKeys.ALL_HORDE
            end
        end
    end

    QuestieCorrections:MinimalInit()
end

local WAYPOINT_MIN_DISTANCE = 1.5 -- todo: make this a config value maybe?
local ZONE_SCALES = {
    [ZoneDB.zoneIDs.STORMWIND_CITY] = 0.5,
    [ZoneDB.zoneIDs.IRONFORGE] = 0.5,
    [ZoneDB.zoneIDs.TELDRASSIL] = 0.5,

    [ZoneDB.zoneIDs.ORGRIMMAR] = 0.5,
    [ZoneDB.zoneIDs.THUNDER_BLUFF] = 0.5,
    [ZoneDB.zoneIDs.UNDERCITY] = 0.5,
}


local abs, sqrt = math.abs, math.sqrt
local function euclid(x, y, i, e)
    local xd = abs(x - i)
    local yd = abs(y - e)
    return sqrt(xd * xd + yd * yd)
end

function QuestieCorrections:OptimizeWaypoints(waypointData)
    local newWaypointZones = {}
    for zone, waypointList in pairs(waypointData) do
        local newWaypointList = {}
        if waypointList[1] and type(waypointList[1][1]) == "number" then
            waypointList = {waypointList} -- corrections support both {{x,y}, ...} and {{{x,y}, ...}, {{x,y}, ...}, ...}
        end
        for _, waypoints in pairs(waypointList) do
            -- apply RDP algorithm
            local minDist = WAYPOINT_MIN_DISTANCE * (ZONE_SCALES[zone] or 1)
            local newWaypoints = RamerDouglasPeucker(waypoints, 0.1, true)

            waypoints = newWaypoints
            newWaypoints = {}

            -- subdivide waypoints where needed
            -- We do this because the clickable area of waypoint lines can only be a square, so lines need to be broken up in some places
            local lastWay
            for _, way in pairs(waypoints) do
                if lastWay then
                    local dist = euclid(way[1], way[2], lastWay[1], lastWay[2])
                    if dist > minDist then
                        local divs = math.ceil(dist/minDist)
                        for i=1,divs do
                            local mul0 = i/divs
                            local mul1 = 1-mul0
                            newWaypoints[#newWaypoints+1] = {way[1] * mul0 + lastWay[1] * mul1, way[2] * mul0 + lastWay[2] * mul1}
                        end
                    else
                        newWaypoints[#newWaypoints+1] = way
                    end
                else
                    newWaypoints[#newWaypoints+1] = way
                end
                lastWay = way
            end
            newWaypointList[#newWaypointList+1] = newWaypoints
        end
        newWaypointZones[zone] = newWaypointList
    end
    return newWaypointZones
end

function QuestieCorrections:PreCompile() -- this happens only if we are about to compile the database. Run intensive preprocessing tasks here (like ramer-douglas-peucker)
    local waypointKey = QuestieDB.npcKeys["waypoints"]
    local npcData = QuestieDB.npcData

    local count = 0
    for id, data in pairs(npcData) do
        local way = data[waypointKey]
        if way then
            npcData[id][waypointKey] = QuestieCorrections:OptimizeWaypoints(way)
        end

        if count > 500 then -- 500 seems like a good number
            count = 0
            coroutine.yield()
        end
        count = count + 1
    end
end
