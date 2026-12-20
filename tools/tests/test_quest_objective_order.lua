-- Run from the addon root with Lua 5.1 or 5.2+.
-- Issue #181: preserve quest-log objective indices through compilation and adaptation.
local env = setmetatable({}, {__index = _G})
env._G, env.unpack, env.tremove = env, unpack or table.unpack, table.remove
env.bit = bit or bit32 or {
    band = function(a, b)
        local result, place = 0, 1
        for _ = 1, 32 do
            if a % 2 == 1 and b % 2 == 1 then result = result + place end
            a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
        end
        return result
    end,
    lshift = function(a, n) return (a * 2 ^ n) % 4294967296 end,
    rshift = function(a, n) return math.floor(a / 2 ^ n) end,
}
local function noop() end
env.UnitFactionGroup = function() return "Horde" end
env.GetCVar = function() return "" end
env.InCombatLockdown = function() return false end
env.QuestieCompat = {C_Timer = {}, C_QuestLog = {}, HBD = {}, GetQuestLogIndexByID = function() return 1 end}
env.Questie = {db = {profile = {objectiveFilterDistance = 0}, char = {}, global = {}}, Debug = noop}
env.Questie.Error = function(...) error(table.concat({...}, " "), 2) end
local modules = {}
local function module(name)
    modules[name] = modules[name] or {private = {}}
    return modules[name]
end
env.QuestieLoader = {CreateModule = function(_, name) return module(name) end,
    ImportModule = function(_, name) return module(name) end}
local function compile(source, label)
    if setfenv then return setfenv(assert(loadstring(source, label)), env) end
    return assert(load(source, label, "t", env))
end
local function loadModule(path)
    local file = assert(io.open(path, "rb"))
    local source = file:read("*a"):gsub("^\239\187\191", "")
    file:close()
    return compile(source, "@" .. path)()
end
local function run(fn)
    local thread = coroutine.create(fn)
    repeat
        local ok, message = coroutine.resume(thread)
        assert(ok, message)
    until coroutine.status(thread) == "dead"
end
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
setmetatable(module("l10n"), {__call = function(_, key) return key end})
loadModule("Database/Zones/zoneTables.lua")
module("ZoneDB").zoneIDs = module("ZoneDB").private.zoneIDs
loadModule("Database/QuestieDB.lua")
loadModule("Database/questDB.lua")
loadModule("Database/AzerothCore/acoreQuestDB.lua")
local db, rows = modules.QuestieDB, {}
for _, chunk in ipairs(db.questData) do
    for id, row in pairs(compile(chunk, "@quest source chunk")()) do rows[id] = row end
end
db.questData = rows
loadModule("Modules/QuestieStream.lua")
loadModule("Database/compiler.lua")
loadModule("Modules/Quest/QuestieQuest.lua")
loadModule("Modules/Quest/Lifecycle/QuestLifecycle.lua")
loadModule("Modules/Quest/QuestieQuestPrivates.lua")
local compiler, questModule = modules.DBCompiler, modules.QuestieQuest

-- Valid Lua traversal can visit array indices in any order. Force reverse order
-- for objective lists so the regression does not depend on the host Lua version.
local orderedLists = setmetatable({}, {__mode = "k"})
env.pairs = function(value)
    if orderedLists[value] then
        local index = #value + 1
        return function()
            index = index - 1
            if index > 0 then return index, value[index] end
        end
    end
    return pairs(value)
end
local kinds = {1, 2, 3, 5, 6}
local function mark(objectives)
    for _, kind in ipairs(kinds) do
        local list = objectives[kind]
        if list then
            for index in pairs(list) do
                assert(type(index) == "number" and index >= 1 and index <= #list, "sparse objective list")
            end
            orderedLists[list] = true
        end
    end
end
local function roundTrip(objectives, label)
    mark(objectives)
    local stream = modules.QuestieStreamLib:GetStream("raw")
    compiler.writers.objectives(stream, objectives)
    local binary = stream:Save()
    stream:finished()
    stream = modules.QuestieStreamLib:GetStream("raw")
    stream:Load(binary)
    local restored = compiler.readers.objectives(stream)
    equal(stream._pointer, #binary + 1, label .. " stream boundary")
    stream:finished()
    for _, kind in ipairs(kinds) do
        local source, decoded = objectives[kind] or {}, restored[kind] or {}
        equal(#decoded, #source, label .. " objective count")
        for index, objective in ipairs(source) do
            local field = kind == 5 and 2 or 1
            equal(decoded[index][field], objective[field], label .. " type " .. kind .. " index " .. index)
            if kind ~= 5 then
                equal(decoded[index][2], objective[2], label .. " objective text")
            end
        end
    end
    return restored
end
local checked = 0
for id, row in pairs(rows) do
    local objectives = row[db.questKeys.objectives]
    if objectives then roundTrip(objectives, "quest " .. id); checked = checked + 1 end
end

-- Exercise every ordered category, including spell/kill-credit lists which may
-- currently contain only one entry in the generated database.
local mixed = {}
for _, kind in ipairs(kinds) do
    mixed[kind] = {}
    for index = 1, 3 do
        local id = kind * 100 + index
        mixed[kind][index] = kind == 5 and {{id + 1000}, id} or {id}
    end
end
roundTrip(mixed, "mixed synthetic quest")
local corrections = modules.QuestieCorrections
corrections.hiddenQuests = {}
corrections.triggerEndTooltipTargets, corrections.questNPCBlacklist = {}, {}
modules.QuestieLib.GetEffectiveQuestLevel = function() return 36, 32 end
modules.QuestieLib.GetFullObjectiveText = function(value) return value end
modules.QuestieLib.ColorWheel = function() return {} end
modules.QuestieLib.Euclid = function() return 0 end
modules.QuestieAnnounce.ObjectiveChanged = noop
modules.AutoRoute.ScheduleUpdate = noop
modules.TrackerUtils.ClearTomTomTargetForQuest = noop
db.QueryItemSingle = function(id) return "item " .. id end
db.QueryNPCSingle = function(id, key)
    if key == "name" then return "NPC " .. id end
    if key == "spawns" then return {[405] = {{50, 50}}} end
    if key == "rank" then return 0 end
    return {}
end
db.QueryObjectSingle = function(id, key)
    if key == "name" then return "object " .. id end
    if key == "spawns" then return {[405] = {{50, 50}}} end
end
db.GetItem = function() return nil end
db.QueryQuest = function(id) return rows[id] end
db.QueryQuestSingle = function(id, key) return rows[id] and rows[id][db.questKeys[key]] end
db.QuestPointers = rows
for id, root in pairs({[10503] = 19995, [11153] = 23755, [12100] = 26874, [12546] = 28271, [12561] = 28101,
    [12762] = 28078, [12779] = 29150, [12919] = 29943,
    [13374] = 32399, [13381] = 32399}) do
    equal(db.GetQuest(id).ObjectiveData[1].RootId, root, "first grouped credit " .. id)
end
equal(db.GetQuest(11153).ObjectiveData[2].Id, 23771, "cannons after pirates")
equal(db.GetQuest(12052).ObjectiveData[1].Id, 26578, "Mistress before harpies")
equal(db.GetQuest(12052).ObjectiveData[2].RootId, 26577, "harpies stay second")
equal(db.GetQuest(9935).ObjectiveData[1].Id, 18391, "normal objective before grouped credit")
equal(db.GetQuest(503).ObjectiveData[1].Id, 3704, "item before event")
equal(db.GetQuest(5088).ObjectiveData[1].Id, 12925, "single item")

local fixture = {name = "Ordered objectives", startedBy = {}, finishedBy = {}, sourceItemId = 0,
    specialFlags = 0, objectives = mixed}
rows[999999] = {}
for key, value in pairs(fixture) do rows[999999][db.questKeys[key]] = value end
local adapted = db.GetQuest(999999)
local index = 0
for _, kind in ipairs(kinds) do
    for _, objective in ipairs(mixed[kind]) do
        index = index + 1
        equal(adapted.ObjectiveData[index][kind == 5 and "RootId" or "Id"],
            objective[kind == 5 and 2 or 1], "adapter objective " .. index)
    end
end

-- Follow the reported quest through the real compiled handle, quest adapter,
-- quest-log updates, tooltip registration, and map-icon population.
local source6143 = rows[6143]
run(function()
    compiler:CompileTableCoroutine({[6143] = source6143}, db.questCompilerTypes,
        db.questCompilerOrder, db.questKeys, "quest", "Quest")
end)
local binary, pointers = env.Questie.db.global.questBin, env.Questie.db.global.questPtrs
local native = {
    {type = "monster", text = "Slitherblade Myrmidon", numFulfilled = 0, numRequired = 7},
    {type = "monster", text = "Slitherblade Naga", numFulfilled = 0, numRequired = 7},
    {type = "monster", text = "Slitherblade Sorceress", numFulfilled = 0, numRequired = 5},
}
modules.QuestLogCache.GetQuest = function() return {isComplete = 0} end
modules.QuestLogCache.TryGetQuest = modules.QuestLogCache.GetQuest
modules.QuestLogCache.GetQuestObjectives = function() return native end
local frames, tooltips = {}, {}
modules.QuestiePlayer.currentQuestlog = {}
modules.QuestieTooltips.RegisterObjectiveTooltip = function(_, _, key, objective) tooltips[key] = objective end
modules.ZoneDB.GetUiMapIdByAreaId = function(_, zone) return zone end
modules.ZoneDB.GetDungeonLocation = noop
modules.Phasing.IsSpawnDataVisible = function() return true end
modules.QuestieIconVisibility.IsEnabledAnywhere = function() return true end
env.QuestieCompat.HBD.GetWorldCoordinatesFromZone = function(_, x, y) return x, y end
modules.QuestieMap.FindClosestStarter = function() return {} end
modules.QuestieMap.IsLootedObjectSpawn = function() return false end
modules.QuestieMap.DrawWorldIcon = function(_, data)
    local frame = {data = data}
    frames[frame] = data
    return frame, {data = data}
end
modules.QuestieFramePool.UnloadFrame = function(_, frame) frames[frame] = nil end
do
    env.Questie.ICON_TYPE_EVENT = 3
    local id = 999998
    rows[id] = {}
    for key, value in pairs(fixture) do rows[id][db.questKeys[key]] = value end
    rows[id][db.questKeys.objectives] = {{{4714}, {4711}, {4712}}, {{42}}}
    rows[id][db.questKeys.extraObjectives] = {
        {nil, 3, "Use item", 0, {{"monster", 4714}}},
        {nil, 3, "Different type", 0, {{"object", 4714}}},
        {nil, 3, "Other link", 2, {{"monster", 4714}}},
        {nil, 3, "Multiple", 0, {{"monster", 4714}, {"monster", 4711}}},
        {nil, 3, "Use on object", 4, {{"object", 42}}},
    }
    local quest = db.GetQuest(id)
    quest.IsComplete = function() return 0 end
    modules.QuestiePlayer.currentQuestlog[id] = quest
    questModule:PopulateQuestLogInfo(quest)
    local guides = quest.SpecialObjectives
    equal(guides[1].SharedObjectiveIndex, 1, "same NPC")
    equal(guides[2].IsSupplemental, true, "standalone guide is supplemental")
    for i = 2, 4 do equal(guides[i].SharedObjectiveIndex, nil, "distinct guide") end
    equal(guides[5].SharedObjectiveIndex, 4, "same object")
    run(function()
        questModule:PopulateObjective(quest, 0, guides[1], true)
        questModule:PopulateObjective(quest, 1, quest.Objectives[1])
    end)
    assert(not next(guides[1].AlreadySpawned) and guides[1].hasRegisteredTooltips)
    assert(next(quest.Objectives[1].AlreadySpawned))
    run(function() questModule:PopulateObjective(quest, 0, guides[5], true) end)
    assert(next(guides[5].AlreadySpawned), "absent native slot needs its fallback pin")
    frames, tooltips = {}, {}
    modules.QuestiePlayer.currentQuestlog[id] = nil
end
for _, startup in ipairs({"fresh", "cached"}) do
    local handle
    run(function()
        handle = compiler:GetDBHandle(binary, pointers,
            compiler:BuildSkipMap(db.questCompilerTypes, db.questCompilerOrder), db.questKeys, {})
    end)
    db.QueryQuest, db.QueryQuestSingle, db.QuestPointers = handle.Query, handle.QuerySingle, handle.pointers
    db.private.questCache = {}
    local quest = db.GetQuest(6143)
    quest.IsComplete = function() return 0 end
    modules.QuestiePlayer.currentQuestlog[6143] = quest
    questModule:PopulateQuestLogInfo(quest)
    for objectiveIndex, id in ipairs({4714, 4711, 4712}) do
        local objective = quest.Objectives[objectiveIndex]
        equal(objective.Id, id, startup .. " objective target")
        equal(objective.Description, native[objectiveIndex].text, startup .. " objective label")
        run(function() questModule:PopulateObjective(quest, objectiveIndex, objective) end)
        equal(tooltips["m_" .. id], objective, startup .. " tooltip target")
        local found = false
        for _, data in pairs(frames) do
            if data.ObjectiveIndex == objectiveIndex then
                equal(data.ObjectiveTargetId, id, startup .. " map target")
                found = true
            end
        end
        assert(found, startup .. " missing map icon")
    end
    native[2].numFulfilled = 7
    for _, objective in pairs(quest.Objectives) do objective.isUpdated = false end
    questModule:PopulateQuestLogInfo(quest)
    run(function() questModule:PopulateObjective(quest, 2, quest.Objectives[2]) end)
    assert(quest.Objectives[2].Completed, "Naga completion lost")
    assert(not quest.Objectives[1].Completed, "Myrmidon completed by Naga kills")
    for _, data in pairs(frames) do assert(data.ObjectiveTargetId ~= 4711, "completed Naga icon remains") end
    handle.stream:finished()
    native[2].numFulfilled = 0
    frames, tooltips = {}, {}
    db.questData = nil -- The cached pass must not need the raw database.
end
print("PASS: " .. checked .. " quest objective packets retain order; all objective types adapt in order")
print("PASS: quest 6143 tooltips, map targets and completion agree on fresh and cached startup")

-- Shared finisher IDs must prefer the player's faction without losing hostile-only turn-ins.
do
    local finishers, factions, zones
    local previousPairs = env.pairs
    env.pairs = function(value)
        if value == finishers then return ipairs(value) end
        return previousPairs(value)
    end
    db.QueryNPCSingle = function(id, field)
        if field == "name" then return zones and "Lady Jaina Proudmoore" or "Finisher " .. id end
        if field == "zoneID" then return zones and zones[id] end
        if field == "friendlyToFaction" then return factions[id] end
    end
    db.QueryQuest = function(id) return rows[id] end
    db.QueryQuestSingle = function(id, key) return rows[id] and rows[id][db.questKeys[key]] end
    db.QuestPointers = rows
    local cases = {
        {"Alliance", {10, 20}, {[10] = "A", [20] = "H"}, 10},
        {"Alliance", {20, 10}, {[10] = "A", [20] = "H"}, 10},
        {"Horde", {20, 10}, {[10] = "A", [20] = "H"}, 20},
        {"Horde", {10, 20}, {[10] = "A", [20] = "H"}, 20},
        {"Alliance", {10, 20}, {[10] = "AH", [20] = "H"}, 10},
        {"Alliance", {10, 20}, {[20] = "H"}, 10},
        {"Alliance", {20}, {[20] = "H"}, 20},
        {"Alliance", {10, 20}, {[10] = "H", [20] = "H"}, 20},
        {"Alliance", {10, 20}, {[10] = "A", [20] = "AH"}, 20},
        {false, {10, 20}, {[10] = "A", [20] = "H"}, 20},
        {"Alliance", {36993, 37597}, {}, 36993, {[36993] = 4813, [37597] = 4809}},
        {"Alliance", {37597, 36993}, {}, 36993, {[36993] = 4813, [37597] = 4809}},
        {"Alliance", {36993, 37597}, {[36993] = "H"}, 37597, {[36993] = 4813, [37597] = 4809}},
        {"Alliance", {36993, 37597}, {}, 37597, {[36993] = 4813}},
    }
    for index, case in ipairs(cases) do
        modules.QuestiePlayer.faction = case[1] or nil
        finishers, factions, zones = case[2], case[3], case[5]
        local row = {}
        for field, value in pairs({name = "Faction finisher", startedBy = {}, zoneOrSort = 4813,
            finishedBy = {finishers}, sourceItemId = 0, specialFlags = 0, objectives = {}}) do
            row[db.questKeys[field]] = value
        end
        local id = 900000 + index
        rows[id] = row
        equal(db.GetQuest(id).Finisher.Id, case[4], "faction finisher case " .. index)
    end
end
print("PASS: faction finisher selection preserves neutral and hostile-only alternatives")
