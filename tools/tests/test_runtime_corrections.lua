-- Exercise consolidated faction overrides and helper registrations without UI state.
local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text:gsub("\r\n", "\n")
end
local env = setmetatable({}, {__index = _G})
local modules = {}
local faction = "Alliance"
env.QuestieLoader = {
    ImportModule = function(_, name)
        modules[name] = modules[name] or {}
        return modules[name]
    end,
}
env.QuestieLoader.CreateModule = env.QuestieLoader.ImportModule
env.UnitFactionGroup = function() return faction end
local function keys()
    return setmetatable({}, {__index = function(_, key) return key end})
end
modules.QuestieDB = {itemKeys = keys(), npcKeys = keys(), objectKeys = keys(), questKeys = keys(), raceKeys = {NONE = 0}}
modules.QuestieDB.scriptedSpawnSources = {
    [6492] = {STORMWIND_CITY = {{51.32,92.34,0,1,0,2,1519}}, UNDERCITY = {{53.29,74.56,0,1,0,2,1497}}},
    [32823] = {[12] = {{9,8,0,1,0,7,12}}},
}
modules.QuestieDB.questEventTooltipTargets = {[155] = {{"monster", 467}}, [8149] = {{"object", 180500}}}
modules.QuestieDB.darkmoonGeometry = {}
for location, zone in ipairs({215, 12, 3519}) do
    modules.QuestieDB.darkmoonGeometry[location] = {[10445] = {
        spawns = {[zone] = {{({36.9, 41.72, 34.57})[location], 40}}},
        waypoints = {}, zoneID = zone,
    }}
end
modules.ZoneDB = {zoneIDs = setmetatable({ELWYNN_FOREST = 12, MULGORE = 215, TEROKKAR_FOREST = 3519},
    {__index = function(_, key) return key end})}
local function loadFile(path)
    local source = read(path)
    local func
    if setfenv then
        func = setfenv(assert(loadstring(source, "@" .. path)), env)
    else
        func = assert(load(source, "@" .. path, "t", env))
    end
    func()
end
loadFile("Database/Corrections/QuestieCorrections.lua")
for _, kind in ipairs({"Item", "NPC", "Object", "Quest"}) do
    loadFile("Database/Corrections/" .. kind .. "RuntimeCorrections.lua")
end
for _, kind in ipairs({"Item", "NPC", "Quest"}) do
    modules["Questie" .. kind .. "Blacklist"].Load = function() return {} end
end
local function apply()
    local db = modules.QuestieDB
    db.itemDataOverrides, db.npcDataOverrides = {}, {}
    db.objectDataOverrides, db.questDataOverrides = {}, {}
    modules.QuestieCorrections:MinimalInit()
    return db.itemDataOverrides, db.npcDataOverrides, db.objectDataOverrides, db.questDataOverrides
end
for _, current in ipairs({"Alliance", "Horde"}) do
    faction = current
    modules.QuestieDB.npcFactionGeometry = {[5676] = {
        zoneID = current == "Horde" and "ORGRIMMAR" or "STORMWIND_CITY",
        spawns = current == "Horde" and {GHOSTLANDS = {{27.0,15.24}}, UNDERCITY = {{86.65,27.08}}}
            or {STORMWIND_CITY = {{39.09,84.36}}},
    }}
    modules.QuestieDB.objectFactionGeometry = {[186887] = {spawns = {[12] = {{9, 8}}}}}
    -- Simulate the selected view emitted by the base generator. Deliberately
    -- use an ID absent from the historical lists to catch stale-list fallback.
    modules.QuestieDB.questFactionSelections = {[1947] = {startedBy = {{900001}}}}
    modules.QuestieDB.itemFactionSelections = {[25911] = {objectDrops = {current == "Horde" and 182936 or 182799}}}
    if current == "Horde" then modules.QuestieDB.questFactionSelections[3741] = {reputationReward = {}} end
    local items, npcs, objects, quests = apply()
    assert(items[20810].npcDrops[1] == (current == "Horde" and 15612 or 15440))
    assert(modules.QuestieCorrections.triggerEndTooltipTargets == modules.QuestieDB.questEventTooltipTargets,
        "verified event actors were discarded because no map coordinates were supplied")
    assert(items[49698].npcDrops[1] == (current == "Horde" and 36669 or 36670))
    local cofferZone = current == "Horde" and "UNDERCITY" or "STORMWIND_CITY"
    assert(objects[103574].zoneID == cofferZone, "consolidation lost a coffer field")
    assert(objects[103574].spawns[cofferZone][1][1] == (current == "Horde" and 53.29 or 51.32),
        "coffer guide did not use the generated Rift Spawn source")
    assert(objects[103574].spawns.STORMWIND_CITY and objects[103574].spawns.UNDERCITY,
        "coffer guide lost a valid source location")
    assert(objects[103574].spawns[cofferZone][1][6] == 2, "coffer phase metadata was lost")
    assert(npcs[34806].spawns[12][1][6] == 7 and npcs[34806].name == "Spirit of Sharing",
        "Spirit of Sharing guide lost source placements or visibility metadata")
    assert(npcs[5676].zoneID == (current == "Horde" and "ORGRIMMAR" or "STORMWIND_CITY"))
    local starters = quests[1947].startedBy[1]
    assert(#starters == 1 and starters[1] == 900001, "generated source selection was replaced by an inherited list")
    assert(quests[687] == nil and quests[737] == nil and quests[1718] == nil
        and quests[1953] == nil and quests[2861] == nil and quests[5050] == nil,
        "retired handwritten starters were reapplied")
    assert(quests[7562] == nil and quests[8254] == nil, "handwritten starter/race overrides returned")
    assert(quests[4738] == nil, "Alliance-only quest received a manual starter")
    assert(quests[9388] == nil and quests[9389] == nil, "disabled quest starters returned")
    assert(items[3713] == nil, "obsolete Soothing Spices relations returned")
    assert(npcs[34907] == nil and npcs[34947] == nil, "source-backed Kvaldir geometry was overwritten")
    assert(npcs[35060] == nil and npcs[35061] == nil and npcs[35071] == nil,
        "player-summoned sharks received unsupported faction placement restrictions")
    assert(npcs[29579] == nil, "Brann's player-relative summon received an unsupported faction location")
    if current == "Horde" then
        assert(npcs[5676].spawns.GHOSTLANDS[1][1] == 27.0, "source Ghostlands Voidwalker summon was omitted")
        assert(npcs[5676].spawns.UNDERCITY[1][1] == 86.65, "Voidwalker guide disagrees with its summon event")
    end
    assert(npcs[6492].spawns == nil, "source Rift Spawn coordinates were replaced")
    assert(npcs[12144] == nil and npcs[13778] == nil, "unverified fixed NPC markers returned")
    assert(objects[186887].spawns[12][1][1] == 9, "Lantern ignored generated source geometry")
    assert(npcs[23537] == nil and npcs[26221] == nil and npcs[38340] == nil,
        "source holiday positions/visibility were replaced")
    assert(npcs[16788] == nil, "obsolete Flamekeeper placements returned")
    assert(objects[105174] == nil and objects[186189] == nil and objects[187236] == nil,
        "source object positions were replaced")
    if current == "Horde" then assert(objects[177525] == nil)
    else assert(objects[177525].spawns == nil and objects[177525].zoneID == "DARKSHORE") end
    assert(items[15882] == nil and items[15883] == nil and items[30712] == nil and items[30713] == nil,
        "neutral loot sources were restricted by inherited lists")
    assert(items[25911].objectDrops[1] == (current == "Horde" and 182936 or 182799),
        "source-backed salvage faction access filter was lost")
    assert(objects[201873] == nil and objects[202178] == nil,
        "unverified fixed Gunship chest coordinates returned")
    if current == "Horde" then assert(next(quests[3741].reputationReward) == nil) end
    assert(quests[6681] == nil, "handwritten letter distributors returned")
    npcs[5676].zoneID = -1
    assert(modules.QuestieDB.npcFactionGeometry[5676].zoneID ~= -1, "runtime tables leaked between initializations")
end
local eventTargets = modules.QuestieDB.questEventTooltipTargets
modules.QuestieDB.questEventTooltipTargets = {[999] = {{"monster", 900001}}}
apply()
assert(modules.QuestieCorrections.triggerEndTooltipTargets[999][1][2] == 900001
    and modules.QuestieCorrections.triggerEndTooltipTargets[155] == nil,
    "event actor registrations leaked between generated views")
modules.QuestieDB.questEventTooltipTargets = nil
apply()
assert(next(modules.QuestieCorrections.triggerEndTooltipTargets) == nil, "absent event metadata retained stale actors")
modules.QuestieDB.questEventTooltipTargets = eventTargets
apply()
modules.QuestieDB.questFactionSelections = nil
local ok, failure = pcall(apply)
assert(not ok and tostring(failure):find("regenerate acoreQuestDB.lua", 1, true), "missing generated selections went unnoticed")
modules.QuestieDB.scriptedSpawnSources = nil
ok, failure = pcall(apply)
assert(not ok and tostring(failure):find("regenerate acoreNpcDB.lua", 1, true), "missing scripted spawn sources went unnoticed")
local helpers = modules.QuestieCorrections
assert(helpers.triggerEndTooltipTargets[155][1][1] == "monster"
    and helpers.triggerEndTooltipTargets[155][1][2] == 467
    and helpers.triggerEndTooltipTargets[8149][1][1] == "object"
    and helpers.triggerEndTooltipTargets[8149][1][2] == 180500,
    "verified NPC/object event tooltips require independent coordinate support")
assert(helpers.questTooltipHints[12020]:find("Dark Iron", 1, true))
assert(helpers.objectiveTooltipHints[8306][15215]:find("Hive", 1, true))
for _, location in ipairs({1, 2, 3}) do
    local overrides = modules.NPCRuntimeCorrections:LoadDarkmoonFixes(location)
    local zone = ({215, 12, 3519})[location]
    local npc = overrides[10445]
    assert(npc.zoneID == zone and next(npc.waypoints) == nil)
    local point = npc.spawns[zone][1]
    local expected = ({36.9, 41.72, 34.57})[location]
    assert(point[1] == expected, "Darkmoon location changed")
end
-- Exercise the actual initializer's availability inference in isolation.
modules.QuestieCorrections.MinimalInit = function() end
modules.QuestieDB.raceKeys.ALL_ALLIANCE = 1101
modules.QuestieDB.raceKeys.ALL_HORDE = 690
modules.QuestieDB.npcData = {[1] = {friendlyToFaction = "A"}, [2] = {friendlyToFaction = "H"}, [3] = {friendlyToFaction = "AH"}}
modules.QuestieDB.questData = {
    [1] = {startedBy = {{1}}, finishedBy = {{1}}, requiredRaces = 0},
    [2] = {startedBy = {{1}}, finishedBy = {{2}}, requiredRaces = 0},
    [3] = {startedBy = {{99}}, requiredRaces = 0},
    [4] = {startedBy = {{1}, nil, {100}}, requiredRaces = 0},
    [5] = {startedBy = {{1}}, finishedBy = {{3}}, requiredRaces = 0},
    [6] = {startedBy = {{1}}, requiredRaces = 77},
    [7] = {startedBy = {{2}}, requiredRaces = 0},
    [8] = {startedBy = {nil, {100}}, requiredRaces = 0},
    [9] = {startedBy = {{1}}, finishedBy = {nil, {100}}, requiredRaces = 0},
    [10] = {startedBy = {{1, 99}}, requiredRaces = 0},
    [11] = {finishedBy = {{1}}, requiredRaces = 0, requiredItemConditions = {42}},
    [12] = {startedBy = {{1, 2}}, requiredRaces = 0, requiredItemConditions = {}},
}
modules.QuestieCorrections:Initialize()
local quests = modules.QuestieDB.questData
assert(quests[1].requiredRaces == 1101 and quests[7].requiredRaces == 690)
assert(quests[6].requiredRaces == 77, "AC's explicit race mask was replaced")
for _, id in ipairs({2, 3, 4, 5, 8, 9, 10, 11, 12}) do
    assert(quests[id].requiredRaces == 0, "Uncertain endpoints became a race restriction: " .. id)
end
local indexed = modules.QuestieDB.requiredItemConditionQuestIds
assert(indexed[11] and not indexed[12], "Required item condition index is incorrect")

loadFile("Modules/Libs/RamerDouglasPeucker.lua")
local paths = {
    [12] = {{1, 1}, {2, 1}, {4, 1}},
    STORMWIND_CITY = {{{1, 1}, {4, 1}}, {{8, 8}}},
}
modules.QuestieDB.npcData = {[1] = {waypoints = paths}}
modules.QuestieCorrections:PreCompile()
local optimized = modules.QuestieDB.npcData[1].waypoints
assert(#optimized[12][1] == 3 and optimized[12][1][2][1] == 2.5, "Flat path subdivision changed")
assert(#optimized.STORMWIND_CITY[1] == 5 and optimized.STORMWIND_CITY[1][2][1] == 1.75)
assert(optimized.STORMWIND_CITY[2][1][1] == 8, "Separate path lost its position")
print("Runtime correction consolidation tests passed")
