-- Load generated bases through the production loader; run from the addon root.
local function read(path)
    local f = assert(io.open(path, "rb"))
    local source = f:read("*a"):gsub("\r\n", "\n"):gsub("^\239\187\191", "")
    f:close()
    return source
end
local function equal(actual, expected, name)
    assert(actual == expected, name .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local env = setmetatable({}, {__index = _G})
env._G = env
local modules = {}
env.QuestieLoader = {
    ImportModule = function(_, name)
        modules[name] = modules[name] or {private = {}}
        return modules[name]
    end,
    StampLoadBoundary = function() end,
}
env.QuestieLoader.CreateModule = env.QuestieLoader.ImportModule
local function compile(source, label)
    if setfenv then return setfenv(assert(loadstring(source, label)), env) end
    return assert(load(source, label, "t", env))
end
local function load(path) compile(read(path), "@" .. path)() end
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
env.QuestieCompat = {}
env.Questie = {
    db = {profile = {isleOfQuelDanasPhase = 1}, global = {}},
    Debug = function() end,
    Error = function(message) error(message, 2) end,
}
env.QuestieDB = env.QuestieLoader:ImportModule("QuestieDB")
env.UnitFactionGroup = function() return "Alliance" end
env.QuestieProfessions = env.QuestieLoader:ImportModule("QuestieProfessions")
env.QuestieCorrections = env.QuestieLoader:ImportModule("QuestieCorrections")
local manifest = read("Database/AzerothCore/AzerothCore.xml")
local count = 0
for name in manifest:gmatch('<Script file="([^"]+)"') do
    load("Database/AzerothCore/" .. name)
    count = count + 1
end
equal(count, 4, "only server runtime metadata in early XML")
equal(env.QuestieCompat.AzerothCoreStarterAccess[24428][2], 1101, "Alliance Onyxia head")
equal(env.QuestieCompat.AzerothCoreStartingReputation[576][1][3], -3500, "Timbermaw starting reputation")
equal(env.QuestieCompat.AzerothCoreReputationThresholds[87][1], 1, "Bloodsail quest threshold")
equal(env.QuestieCompat.AzerothCoreReputationRates[1090][1], 1.3, "reputation rates")
equal(env.QuestieCompat.AzerothCoreQuestAvailabilityConditions[308][1][1][2], 310, "availability")
for _, kind in ipairs({"item", "npc", "object", "quest"}) do
    load("Database/AzerothCore/acore" .. kind:sub(1,1):upper() .. kind:sub(2) .. "DB.lua")
end
for _, kind in ipairs({"quest", "npc", "item", "object"}) do
    load("Database/" .. kind .. "DB.lua")
end
local function enum(declaration)
    local pattern = declaration:gsub("(%W)", "%%%1") .. " = %b{}"
    compile(assert(read("Database/QuestieDB.lua"):match(pattern), declaration), "@QuestieDB enum")()
end
for _, name in ipairs({"raceKeys", "classKeys", "specialFlags"}) do
    enum("QuestieDB." .. name)
end
local prof = read("Modules/QuestieProfessions.lua")
compile(assert(prof:match("QuestieProfessions%.professionKeys = %b{}")), "@prof enum")()
load("Database/Zones/zoneTables.lua")
modules.ZoneDB.zoneIDs = modules.ZoneDB.private.zoneIDs
local db = env.QuestieDB
for _, kind in ipairs({"quest", "npc", "object", "item"}) do
    local raw = assert(db[kind .. "Data"], kind .. " raw source missing")
    assert(type(raw) == "table" and raw.__questieSourceChunks, kind .. " base should contain independent source chunks")
    db[kind .. "DataOverrides"] = {}
end
-- Use the production loader so source-chunk handling matches the client.
env.QuestieInit = env.QuestieLoader:ImportModule("QuestieInit")
env.coYield = coroutine.yield
env.loadstring = function(source, label) return compile(source, label) end
local baseLoader = assert(read("Modules/QuestieInit.lua"):match(
    "(function QuestieInit:LoadDatabase%(key%).-)\nfunction _QuestieInit.StartStageCoroutine"))
compile(baseLoader, "@QuestieInit base loader")()
local function run(fn)
    local thread = coroutine.create(fn)
    repeat
        local ok, err = coroutine.resume(thread)
        assert(ok, err)
    until coroutine.status(thread) == "dead"
end
load("Database/Corrections/QuestieCorrections.lua")
for _, kind in ipairs({"Item", "NPC", "Object", "Quest"}) do
    load("Database/Corrections/" .. kind .. "RuntimeCorrections.lua")
end
load("Database/Blacklists/QuestieItemBlacklist.lua")
load("Database/Blacklists/QuestieNPCBlacklist.lua")
load("Database/Blacklists/QuestieQuestBlacklist.lua")
-- Exercise the real pre-compilation startup path. Locale/UI work and waypoint
-- optimization have separate tests; source loading and corrections remain real.
modules.Townsfolk = {Initialize = function() end}
modules.l10n = setmetatable({Initialize = function() end}, {
    __call = function(_, text) return text end,
})
env.QuestieCorrections.PreCompile = function() end
local fullLoader = assert(read("Modules/QuestieInit.lua"):match(
    "(local function loadFullDatabase%(%)%s.-)\nlocal function runValidator"))
local initialize = compile('local QuestieInit, QuestieCorrections = QuestieLoader:ImportModule("QuestieInit"), QuestieLoader:ImportModule("QuestieCorrections")\n'
    .. 'local Townsfolk, l10n = QuestieLoader:ImportModule("Townsfolk"), QuestieLoader:ImportModule("l10n")\n'
    .. 'local coYield = coroutine.yield\n' .. fullLoader .. '\nreturn loadFullDatabase',
    "@QuestieInit full database loader")()
run(initialize)
equal(db.npcData[27575][db.npcKeys.name], "Lord Afrasastrasz", "Wyrmrest commander")
equal(db.questData[12435][db.questKeys.name], "Report to Lord Afrasastrasz", "Wyrmrest report title")
equal(db.questData[12435][db.questKeys.objectivesText][1],
    "Speak with Lord Afrasastrasz at Wyrmrest Temple.", "Wyrmrest report objective")
equal(db.questData[12372][db.questKeys.objectivesText][1],
    "Afrasastrasz at Wyrmrest Temple has asked you to slay 3 Azure Dragons, slay 5 Azure Drakes, "
    .. "and to destabilize the Azure Dragonshrine while riding a Wyrmrest Defender into battle.",
    "Defending Wyrmrest Temple objective")
equal(db.questData[24656][db.questKeys.objectives][6][1][1], 71522, "Alliance Pilfering Perfume spell")
equal(db.questData[24541][db.questKeys.objectives][6][1][1], 71539, "Horde Pilfering Perfume spell")
equal(db.questData[12541][db.questKeys.parentQuest], 0, "quest zero correction baked into base")
equal(db.npcData[1][db.npcKeys.maxLevel], 80, "NPC max-level correction baked into base")
equal(db.itemData[25][db.itemKeys.npcDrops][1], 19994, "item drop baked into base")
equal(db.objectData[31][db.objectKeys.factionID], 84, "object faction baked into base")
for quest, reward in pairs({[2]=250,[6]=150,[7]=250}) do
    equal(db.questData[quest][db.questKeys.reputationReward][1][2], reward, "quest reputation " .. quest)
end
equal(env.QuestieCorrections.hiddenQuests[13240], false, "fresh startup preserves dungeon dailies")

-- Validate runtime lookups against the emitted catalogs, including both faction views.
local inactive = env.QuestieCorrections.hiddenQuests
for id, value in pairs(inactive) do
    assert(type(value) == "boolean" or value == "HIDE_ON_MAP", "Unexpected quest visibility for " .. id)
end
for _, id in ipairs({
    6131, 7737, 10520, 10560, 10985, 11027, 11195, 11497, 11498, 13372, 13374, 13384, 13662,
    14079, 14081, 14082, 14083, 14084, 14085, 14086, 14087, 14088, 14089, 14203, 14351,
}) do
    assert(db.questData[id] and not inactive[id], "AzerothCore quest incorrectly hidden: " .. id)
end
equal(inactive[25444], true, "Zalazane event hidden by default")
equal(inactive[25199], true, "Gnomeregan event hidden by default")
equal(inactive[3861], "HIDE_ON_MAP", "CLUCK! remains searchable")
equal(inactive[13440], true, "Midsummer quest hidden outside event")
equal(inactive[11517], true, "Sun's Reach phase controls Nasuun")
equal(inactive[9319], true, "disabled Midsummer quest remains hidden")
load("Database/Events/QuestieEventQuests.lua")
load("Database/Events/QuestieEvent.lua")
local event = modules.QuestieEvent
local registrations = event.GetServerQuestRegistrations()
local registered = {}
for _, row in ipairs(event.eventQuests) do
    local id = row[2]
    assert(not registered[id], "duplicate event quest " .. id)
    registered[id] = true
    equal(inactive[id], true, "event quest hidden by default " .. id)
    equal(registrations[id].name, row[1], "calendar and server event match " .. id)
    local starters = db.questData[id][db.questKeys.startedBy]
    assert(starters and next(starters), "event quest has no starter " .. id)
end
for _, id in ipairs({9319, 9322, 9323, 9367, 9368, 9386, 9388, 9389, 8767, 8862, 8863, 8864, 8865,
        8876, 8877, 8878, 8879, 8880, 8881, 8882, 11321, 11392, 11401, 11413, 11419, 11528,
        11558, 11883, 11976, 12306, 13203}) do
    equal(inactive[id], true, "unavailable seasonal quest stays hidden " .. id)
    equal(registrations[id], nil, "event cannot reactivate unavailable quest " .. id)
end
equal(registrations[8788].eventId, 52, "Winter Veil gifts")
equal(registrations[13966].eventId, 52, "Wrath gift")
equal(registrations[8860].eventId, 6, "New Year celebrations")
equal(registrations[12286].name, "Hallow's End", "Candy Bucket follows its object spawn")
equal(registrations[13952].name, "Day of the Dead", "The Grateful Dead follows its starter spawn")

local midsummer = {}
for id, registration in pairs(registrations) do
    if registration.name == "Midsummer" then midsummer[id] = true end
end
event.SetServerQuestStates(midsummer)
equal(event:IsEventActiveForQuest(13440), true, "Midsummer opens Desecrate this Fire!")
equal(event:IsEventQuest(9319), false, "disabled quest stays out of Journey event lists")
equal(inactive[9319], true, "Midsummer cannot override the server disable")
event.SetServerQuestStates({})
equal(inactive[13440], true, "clearing the server restores default visibility")

local itemRules = env.QuestieCorrections.questItemBlacklist
for _, id in ipairs({1179, 3927, 8932}) do
    equal(itemRules[id], "vendors", "vendor-only item " .. id)
    assert(db.itemData[id][db.itemKeys.vendors][1], "missing vendor for " .. id)
end
equal(itemRules[2589], true, "linen cloth drops remain hidden")
equal(itemRules[20879], true, "Idol of Life drops remain hidden")
equal(itemRules[20889], nil, "Qiraji Regal Drape boss drops")
equal(itemRules[16705], nil, "Dreadmist Wraps boss drops")
local npcRules = env.QuestieCorrections.questNPCBlacklist
for _, id in ipairs({8001, 17544, 21155}) do
    equal(npcRules[id], true, "unavailable NPC " .. id)
end
equal(npcRules[15799], nil, "Classic-only restriction does not apply to Eazel")

local catalogs = {monster = db.npcData, object = db.objectData, item = db.itemData}
local function reference(kind, id, label)
    if not id or id == 0 then return end
    local row = catalogs[kind] and catalogs[kind][math.abs(id)]
    assert(row and type(row[1]) == "string" and row[1] ~= "",
        label .. ": missing " .. tostring(kind) .. " " .. tostring(id))
end
local function references(kind, ids, label)
    for _, id in pairs(ids or {}) do reference(kind, id, label) end
end
local function selections(kind, faction)
    local source = read("Database/AzerothCore/acore" .. kind:sub(1, 1):upper() .. kind:sub(2) .. "DB.lua")
    local horde, alliance = source:match("QuestieDB%." .. kind .. "FactionSelections.-and%s*(%b{})%s*or%s*(%b{})")
    assert(horde and alliance, "Missing generated " .. kind .. " faction selections")
    return compile("return " .. (faction == "Horde" and horde or alliance), "@faction reference view")()
end
for _, faction in ipairs({"Alliance", "Horde"}) do
    local itemView, questView = selections("item", faction), selections("quest", faction)
    local function field(row, view, id, key)
        if view[id] and view[id][key] ~= nil then return view[id][key] end
        return row[key]
    end
    for id, row in pairs(db.itemData) do
        local label = faction .. " item " .. id
        for key, kind in pairs({npcDrops = "monster", objectDrops = "object", itemDrops = "item", vendors = "monster"}) do
            references(kind, field(row, itemView, id, db.itemKeys[key]), label .. " " .. key)
        end
    end
    for id, row in pairs(db.questData) do
        if inactive[id] ~= true then
            local label = faction .. " quest " .. id
            local function questField(key) return field(row, questView, id, db.questKeys[key]) end
            for _, key in ipairs({"startedBy", "finishedBy"}) do
                local endpoints = questField(key) or {}
                for index, kind in ipairs({"monster", "object", "item"}) do
                    references(kind, endpoints[index], label .. " " .. key)
                end
            end
            local objectives = questField("objectives") or {}
            for index, kind in ipairs({"monster", "object", "item"}) do
                for _, objective in pairs(objectives[index] or {}) do
                    reference(kind, objective[1], label .. " objectives")
                end
            end
            for _, group in pairs(objectives[5] or {}) do
                references("monster", group[1], label .. " kill-credit sources")
                reference("monster", group[2], label .. " kill-credit objective")
            end
            for _, objective in pairs(objectives[6] or {}) do
                reference("item", objective[3], label .. " spell objective item")
            end
            reference("item", questField("sourceItemId"), label .. " source item")
            references("item", questField("requiredSourceItems"), label .. " required source items")
            for _, hint in pairs(questField("extraObjectives") or {}) do
                for _, target in pairs(hint[5] or {}) do reference(target[1], target[2], label .. " extra objective") end
            end
        end
    end
end
local bloodSources = db.itemData[30430][db.itemKeys.objectDrops]
equal(#bloodSources, 1, "Boiled Blood interaction site count")
equal(bloodSources[1], 184715, "Boiled Blood uses the player-facing cauldron")
local bloodHints = db.questData[10538][db.questKeys.extraObjectives]
for _, hint in pairs(bloodHints) do
    for _, target in pairs(hint[5] or {}) do
        if target[1] == "object" then equal(target[2], 184715, "Boiling Blood helper uses the cauldron") end
    end
end
local forges = {}
for _, id in pairs(db.itemData[4703][db.itemKeys.objectDrops]) do forges[id] = true end
assert(forges[17190] and forges[30] and forges[184633], "Dwarven Digging lost valid forge locations")
print("Runtime quest/item references resolve in both faction views; intentional quest exclusions preserved")

-- Resource coordinates must survive startup, binary compilation and a cached
-- handle reload. Source-only snapshots stop too early to catch destructive pruning.
local resourceIds = {
    1617, 1618, 1619, 1620, 1621, 1622, 1623, 1624, 1628,
    1731, 1732, 1733, 1734, 1735, 123848, 150082, 175404,
    176643, 177388, 324, 150079, 176645, 2040, 123310,
}
local objects, expected = {}, {}
for _, id in ipairs(resourceIds) do
    local row = assert(db.objectData[id], "resource object missing: " .. id)
    local spawns = assert(row[db.objectKeys.spawns], "startup removed resource coordinates: " .. id)
    assert(next(spawns), "resource coordinates empty: " .. id)
    objects[id], expected[id] = row, spawns
end
local rootSources = {[3724] = true, [3725] = true, [3726] = true,
    [3727] = true, [3729] = true, [3730] = true}
for _, id in pairs(db.itemData[5056][db.itemKeys.objectDrops]) do
    assert(rootSources[id], "Root Samples gained an unrelated herb source: " .. id)
    rootSources[id] = nil
end
assert(next(rootSources) == nil, "Root Samples lost a Barrens herb source")
equal(db.questData[866][db.questKeys.objectives][3][1][1], 5056, "Root Samples item objective")

env.unpack = unpack or table.unpack
env.tremove = table.remove
env.GetCVar = function() return "" end
env.InCombatLockdown = function() return false end
load("Modules/QuestieStream.lua")
load("Database/compiler.lua")
local compiler = modules.DBCompiler
run(function()
    compiler:CompileTableCoroutine(objects, db.objectCompilerTypes, db.objectCompilerOrder,
        db.objectKeys, "obj", "Object")
end)
local binary, pointers = assert(env.Questie.db.global.objBin), assert(env.Questie.db.global.objPtrs)
local function pointKey(point, source)
    -- Source coordinates are quantized down; decoded coordinates must recover
    -- that integer pair. Normalize omitted metadata to the compiler's zeros.
    local rounding = source and 0 or 0.5
    local fields = {math.floor(point[1] * 40.90 + rounding), math.floor(point[2] * 40.90 + rounding)}
    for index = 3, 8 do fields[index] = point[index] or 0 end
    return table.concat(fields, ":")
end
local function verifyHandle()
    local handle
    run(function()
        handle = compiler:GetDBHandle(binary, pointers,
            compiler:BuildSkipMap(db.objectCompilerTypes, db.objectCompilerOrder),
            db.objectKeys, db.objectDataOverrides)
    end)
    for id, zones in pairs(expected) do
        local spawns = assert(handle.QuerySingle(id, "spawns"), "compiled resource coordinates missing: " .. id)
        for zone in pairs(spawns) do
            assert(zones[zone], "compiled resource gained an unexpected zone: " .. id .. "/" .. zone)
        end
        for zone, points in pairs(zones) do
            equal(#assert(spawns[zone]), #points, "compiled resource coordinate count: " .. id)
            -- The production writer traverses points with pairs(), so their
            -- serialized order is unspecified. Compare a duplicate-aware set.
            local remaining = {}
            for _, point in ipairs(points) do
                local key = pointKey(point, true)
                remaining[key] = (remaining[key] or 0) + 1
            end
            for _, point in ipairs(spawns[zone]) do
                local key = pointKey(point, false)
                local count = remaining[key]
                assert(count and count > 0,
                    "compiled resource coordinate/metadata changed: " .. id .. "/" .. zone .. " " .. key)
                remaining[key] = count > 1 and count - 1 or nil
            end
            assert(next(remaining) == nil, "compiled resource lost a coordinate: " .. id .. "/" .. zone)
        end
    end
    handle.stream:finished()
end
verifyHandle()
db.objectData = nil -- Cached startup must work without the raw object table.
local liveQuestState
modules.QuestieServerIntegrations = {
    quelDanasQuestEvents = {[11496] = 101},
    GetQuelDanasQuestState = function() return liveQuestState end,
}
load("Modules/Quest/IsleOfQuelDanas.lua")
local isle = modules.IsleOfQuelDanas
local profile = env.Questie.db.profile
profile.isleOfQuelDanasPhase = isle.MAX_ISLE_OF_QUEL_DANAS_PHASES
inactive[7737] = true
env.QuestieCorrections:MinimalInit()
equal(env.QuestieCorrections.hiddenQuests[7737], nil, "reinitialization resets runtime quest visibility")
equal(env.QuestieCorrections.hiddenQuests[13240], false, "reinitialization preserves dungeon dailies")
verifyHandle()
equal(env.QuestieCorrections.hiddenQuests[11496], nil, "final phase does not add a permanent blacklist entry")
equal(isle.GetHiddenQuests()[11496], true, "final phase hides Sanctum Wards")
profile.isleOfQuelDanasPhase = 1
equal(isle.GetHiddenQuests()[11496], nil, "switching to Phase 1 restores Sanctum Wards immediately")
liveQuestState = false
equal(isle.GetHiddenQuests()[11496], true, "live inactive event overrides manual Phase 1")
liveQuestState = true
profile.isleOfQuelDanasPhase = isle.MAX_ISLE_OF_QUEL_DANAS_PHASES
equal(isle.GetHiddenQuests()[11496], nil, "live active event overrides manual final phase")
print("Gathering coordinates survive startup, compilation and cached reload; Root Samples sources preserved")
print("AzerothCore complete-base smoke test passed")
