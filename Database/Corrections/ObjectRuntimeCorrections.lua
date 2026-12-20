---@class ObjectRuntimeCorrections
local ObjectRuntimeCorrections = QuestieLoader:CreateModule("ObjectRuntimeCorrections")

local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")

function ObjectRuntimeCorrections:ApplyFactionFixes(overrides, addOverride)
    local horde = UnitFactionGroup("player") == "Horde"
    local objectKeys = QuestieDB.objectKeys
    local zoneIDs = ZoneDB.zoneIDs
    local factionGeometry = QuestieDB.objectFactionGeometry
    if type(factionGeometry) ~= "table" then
        error("Missing runtime geometry sources; regenerate acoreObjectDB.lua", 0)
    end

    local sources = QuestieDB.scriptedSpawnSources
    if type(sources) ~= "table" or type(sources[6492]) ~= "table" then
        error("Missing scripted spawn sources; regenerate acoreNpcDB.lua", 0)
    end

    local fixes = {
        [103574] = { -- Filled Containment Coffer
            [objectKeys.zoneID] = horde and zoneIDs.UNDERCITY or zoneIDs.STORMWIND_CITY,
            -- Spell 9010 creates the coffer at Rift Spawn locations.
            [objectKeys.spawns] = sources[6492],
        },
    }
    if not horde then
        fixes[177525] = {[objectKeys.zoneID] = zoneIDs.DARKSHORE} -- Moonkin Stone
    end

    addOverride(overrides, fixes)
    addOverride(overrides, factionGeometry)
end
