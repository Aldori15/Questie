---@class NPCRuntimeCorrections
local NPCRuntimeCorrections = QuestieLoader:CreateModule("NPCRuntimeCorrections")

local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")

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
    local zoneIDs = ZoneDB.zoneIDs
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
