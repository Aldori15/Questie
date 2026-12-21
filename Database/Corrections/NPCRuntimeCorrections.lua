---@class NPCRuntimeCorrections
local NPCRuntimeCorrections = QuestieLoader:CreateModule("NPCRuntimeCorrections")

local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
local RamerDouglasPeucker = QuestieLoader:ImportModule("RamerDouglasPeucker")

local zoneIDs = ZoneDB.zoneIDs

function NPCRuntimeCorrections:LoadDarkmoonFixes(eventLocation)
    local sources = QuestieDB.darkmoonGeometry
    local location = eventLocation == 1 and 1 or eventLocation == 3 and 3 or 2

    if type(sources) ~= "table" or type(sources[location]) ~= "table" then
        error("Missing Darkmoon event sources; regenerate acoreNpcDB.lua", 0)
    end

    return sources[location]
end

function NPCRuntimeCorrections:ApplyFactionFixes(overrides, addOverride)
    local npcKeys = QuestieDB.npcKeys
    local geometry = QuestieDB.npcFactionGeometry
    if type(geometry) ~= "table" then
        error("Missing runtime geometry sources; regenerate acoreNpcDB.lua", 0)
    end

    local sources = QuestieDB.scriptedSpawnSources
    if type(sources) ~= "table" or type(sources[32823]) ~= "table" then
        error("Missing scripted spawn sources; regenerate acoreNpcDB.lua", 0)
    end

    addOverride(overrides, geometry)
    addOverride(overrides, {
        [6492] = { -- Rift Spawn
            [npcKeys.zoneID] = UnitFactionGroup("player") == "Horde" and zoneIDs.UNDERCITY or zoneIDs.STORMWIND_CITY,
        },
        -- Spell 61849 grants credit at Bountiful Table locations.
        [34806] = { -- Spirit of Sharing
            [npcKeys.name] = "Spirit of Sharing",
            [npcKeys.spawns] = sources[32823],
        },
    })
end

-- Waypoint lines have square hit areas. Limit the length of each clickable segment.
local MAX_SEGMENT_LENGTH = 1.5
local segmentLengths = {
    [zoneIDs.STORMWIND_CITY] = 0.75,
    [zoneIDs.IRONFORGE] = 0.75,
    [zoneIDs.TELDRASSIL] = 0.75,
    [zoneIDs.ORGRIMMAR] = 0.75,
    [zoneIDs.THUNDER_BLUFF] = 0.75,
    [zoneIDs.UNDERCITY] = 0.75,
}

local function optimizePath(path, maxLength)
    local points = RamerDouglasPeucker(path, 0.1, true)
    local result = {points[1]}
    for i = 2, #points do
        local start, finish = points[i - 1], points[i]
        local dx, dy = finish[1] - start[1], finish[2] - start[2]
        local segments = math.ceil(math.sqrt(dx * dx + dy * dy) / maxLength)
        for step = 1, segments - 1 do
            local t = step / segments
            result[#result + 1] = {
                finish[1] * t + start[1] * (1 - t),
                finish[2] * t + start[2] * (1 - t),
            }
        end
        result[#result + 1] = finish
    end
    return result
end

function NPCRuntimeCorrections:OptimizeWaypoints(waypoints)
    local result = {}
    for zone, paths in pairs(waypoints) do
        local maxLength = segmentLengths[zone] or MAX_SEGMENT_LENGTH
        if paths[1] and type(paths[1][1]) == "number" then
            paths = {paths}
        end
        local optimized = {}
        for i, path in ipairs(paths) do
            optimized[i] = optimizePath(path, maxLength)
        end
        result[zone] = optimized
    end
    return result
end

function NPCRuntimeCorrections:PrepareWaypoints()
    local key = QuestieDB.npcKeys.waypoints
    local count = 0
    for _, npc in pairs(QuestieDB.npcData) do
        if npc[key] then
            npc[key] = self:OptimizeWaypoints(npc[key])
        end
        count = count + 1
        if count == 500 then
            count = 0
            coroutine.yield()
        end
    end
end
