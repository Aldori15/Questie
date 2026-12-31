-- Run with Lua 5.2+. Use real compiled databases and production eligibility checks.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function noop() end
local modules = {}
local env = setmetatable({bit = bit32, unpack = table.unpack, tremove = table.remove}, {__index = _G})
local state = {items = {}, spells = {}, professionSpells = {}, rewarded = {}, bridge = {}, events = {},
    reputation = 1000, profession = true, skill = 300, rank = 5, specialization = true,
    dailyLimit = false, dailyHidden = {}, achievement = true, zone = 210}
env.QuestieLoader = {
    CreateModule = function(_, name) modules[name] = modules[name] or {private = {}}; return modules[name] end,
    ImportModule = function(_, name) modules[name] = modules[name] or {private = {}}; return modules[name] end,
}
env.GetCVar = function() return "" end
env.UnitFactionGroup = function() return "Alliance" end
env.UnitLevel = function() return 80 end
env.StaticPopupDialogs = {}
env.Questie = {db = {global = {}, profile = {}, char = {complete = {}, hidden = {}}}, Debug = noop, Error = error}
env.QuestieCompat = {C_QuestLog = {IsOnQuest = function(id) return state.onQuest == id end},
    AzerothCoreQuestAvailabilityConditions = {
    [23] = {{{4, 210, 0, 0, 0}}},
    [25] = {{{25, 403, 0, 0, 0}}},
    },
}
env.IsQuestCompletedOnServer = function(id) return state.rewarded[id] == true end
env.QuestieCompat.IsQuestCompletedOnServer = env.IsQuestCompletedOnServer
env.IsSpellKnown = function(id) return state.spells[id] == true or state.professionSpells[id] == true end
env.GetItemCount = function(id) return state.items[id] or 0 end
env.GetAchievementInfo = function() return nil, nil, nil, state.achievement end
env.GetRealZoneText = function() return "Test zone" end
env.GetZoneText = env.GetRealZoneText
env.GetSubZoneText = function() return "" end
env.GetZoneID = function() return state.zone end
modules.ZoneDB = {zoneIDs = {ICECROWN = 210}}
modules.l10n = setmetatable({}, {__call = function(_, text) return text end})
modules.QuestieCorrections = {hiddenQuests = {}}
modules.QuestiePlayer = {currentQuestlog = {}, GetPlayerLevel = function() return 80 end,
    GetCurrentZoneId = function() return state.zone end,
    HasRequiredRace = function(mask) return mask == 0 or bit32.band(mask, 1) ~= 0 end,
    HasRequiredClass = function(mask) return mask == 0 or bit32.band(mask, 1) ~= 0 end}
modules.QuestieLib = {TableMemoizeFunction = function(_, fn)
    return setmetatable({}, {__index = function(tbl, key) local value = fn(key); tbl[key] = value; return value end})
end}
modules.QuestieServer = {GetQuestAvailabilityState = function(_, id) return state.bridge[id] end,
    IsQuestDisabled = function(_, id) return state.serverDisabled == id end,
    IsQuestConditionRestricted = function() return nil end,
    IsICCQuestActive = function(_, id) return state.bridge[id] end,
    IsWintergraspQuestActive = function() end, IsPooledQuestActive = function() end}
modules.QuestieEvent = {IsEventQuest = function(_, id) return id == 24 end,
    IsEventActiveForQuest = function(_, id) return state.events[id] end, IsServerQuestActive = function() end}
modules.QuestieQuestBlacklist = {AQWarEffortQuests = {}, ScourgeInvasionQuests = {}}
modules.DailyQuests = {ShouldBeHidden = function(id) return state.dailyHidden[id] end,
    IsAtDailyQuestLimit = function() return state.dailyLimit end}
modules.QuestieProfessions = {
    HasProfessionAndSkillLevel = function(_, requirement) return state.profession, state.skill >= requirement[2] end,
    HasProfessionAndRankLevel = function(_, requirements) return state.profession, state.rank >= requirements[1][2] end,
    HasSpecialization = function() return state.specialization end,
}
modules.QuestieReputation = {HasFactionAndReputationLevel = function(_, minimum, maximum)
    return not minimum or state.reputation >= minimum[2], true, not maximum or state.reputation < maximum[2], true
end}
assert(loadfile("Database/AzerothCore/AzerothCoreStarterAccess.lua", "t", env))()
assert(loadfile("Database/QuestieDB.lua", "t", env))()
for _, name in ipairs({"questDB", "npcDB", "objectDB", "itemDB"}) do
    assert(loadfile("Database/" .. name .. ".lua", "t", env))()
end
assert(loadfile("Modules/QuestieStream.lua", "t", env))()
assert(loadfile("Database/compiler.lua", "t", env))()
local db, compiler = modules.QuestieDB, modules.DBCompiler
local keys, data = db.questKeys, {}
local function add(id, fields)
    local entry = {[keys.name] = "Test quest " .. id, [keys.requiredLevel] = 1, [keys.questLevel] = 80}
    for field, value in pairs(fields or {}) do entry[keys[field]] = value end
    data[id] = entry
end
add(1)
add(2, {preQuestSingle = {200}})
add(3, {preQuestGroup = {201, -202}})
add(201, {exclusiveTo = {203}})
add(4, {parentQuest = 300})
add(5, {nextQuestInChain = 301})
add(6, {exclusiveTo = {302}})
add(7, {requiredMinRep = {72, 500}, requiredMaxRep = {72, 2000}})
add(8, {requiredSkill = {164, 200}})
add(9, {requiredRanks = {{164, 4}}})
add(10, {requiredSpecialization = 9787})
add(11, {requiredSpell = 401})
add(12, {requiredSpell = -402})
add(13, {requiredItemConditions = {{501, 2}, {-502, 1}}})
add(14, {breadcrumbForQuestId = 303})
add(15, {breadcrumbs = {304}})
add(16, {disabledByQuest = 305})
add(17, {availableUntilCompleted = 306})
add(18, {availableStartingWith = 307})
add(19, {questFlags = 4096})
add(20, {requiredRaces = 2})
add(21, {requiredClasses = 2})
add(23)
add(24)
add(25)
add(200, {exclusiveTo = {310}, specialFlags = 1})
add(310, {exclusiveTo = {200}, specialFlags = 1})
add(211)
add(26, {preQuestSingle = {200}})
add(27, {preQuestSingle = {200, 211}})
add(28, {preQuestGroup = {-200}})
add(29, {requiredSkill = {164, 200}, disabledByQuest = 305})
add(30, {requiredSpecialization = 9787, availableUntilCompleted = 306})
add(31, {preQuestSingle = {200}, disabledByQuest = 305})
add(32, {requiredLevel = 81, availableUntilCompleted = 306})
add(33, {requiredClasses = 2, disabledByQuest = 305})
add(34, {requiredRaces = 2, availableUntilCompleted = 306})
add(2851, {preQuestGroup = {2848, 2849, 2850}, preQuestSingle = {}})
add(2852, {preQuestGroup = {2848, 2849, 2850}})
db.questGroupPrerequisiteAlternatives = {[2851] = {2847}, [2852] = {2847}}
for id = 2847, 2850 do add(id) end
add(14107)
-- Compile the reported quests from the shipped catalog alongside the fixtures.
local acore = {}
do
    local catalog = {}
    local scope = {QuestieLoader = {ImportModule = function() return catalog end}, UnitFactionGroup = env.UnitFactionGroup}
    assert(loadfile("Database/AzerothCore/acoreQuestDB.lua", "t", scope))()
    for _, chunk in ipairs(catalog.questData) do
        for id, row in pairs(assert(load(chunk))()) do
            if env.QuestieCompat.AzerothCoreStarterAccess[id] or id == 270 or id == 310 or id == 321
                or id == 403 or id == 9704 or id == 3741 or id == 8551 then
                acore[id] = row
                if id ~= 310 then data[id] = row end
            end
        end
    end
end
add(404, {preQuestSingle = {270, 211}})
add(405, {preQuestGroup = {270, 211}})
add(406, {preQuestSingle = {21}})
local function compile()
    local global = env.Questie.db.global
    global.questBin, global.questPtrs = compiler:CompileTable(data, db.questCompilerTypes, db.questCompilerOrder, keys)
    for _, name in ipairs({"npc", "object", "item"}) do
        local prefix = name == "object" and "obj" or name
        global[prefix .. "Bin"], global[prefix .. "Ptrs"] = compiler:CompileTable({}, db[name .. "CompilerTypes"], db[name .. "CompilerOrder"], db[name .. "Keys"])
    end
end
local function initialize()
    local thread = coroutine.create(function() db:Initialize() end)
    while coroutine.status(thread) ~= "dead" do
        local ok, message = coroutine.resume(thread)
        assert(ok, message)
    end
end
compile()
initialize()
assert(db.GetQuestUnlocks(2847)[2851] == false and db.GetQuestUnlocks(2847)[2852] == false)
assert(db.GetQuestUnlocks(2850)[2851] == true and db.GetQuestUnlocks(2850)[2852] == true)
assert(db.GetQuestUnlocks(2852) == nil)
local source = db.QueryQuestSingle
local function uncached(id, field) return source(id, field) end
local comparisons = 0
local function verify(id, expected, label, ignoreLocation, snapshot)
    db.QueryQuestSingle = source
    db.autoBlacklist[id] = nil
    local actual = db.IsDoable(id, false, ignoreLocation, snapshot)
    equal(actual, expected, label)
    local blacklist = db.autoBlacklist[id]
    local text, hidden, reason = db.IsDoableVerbose(id, false, true, true)
    db.autoBlacklist[id] = nil
    db.QueryQuestSingle = uncached -- Changing the source bypasses the compiled-field cache.
    equal(db.IsDoable(id, false, ignoreLocation, snapshot), actual, label .. " uncached eligibility")
    equal(db.autoBlacklist[id], blacklist, label .. " uncached blacklist")
    local rawText, rawHidden, rawReason = db.IsDoableVerbose(id, false, true, true)
    equal(text, rawText, label .. " verbose text")
    equal(hidden, rawHidden, label .. " verbose visibility")
    equal(reason, rawReason, label .. " verbose reason")
    db.QueryQuestSingle = source
    comparisons = comparisons + 1
end

do
    local player, lib = modules.QuestiePlayer, modules.QuestieLib
    local originalRace = player.HasRequiredRace
    lib.GetRaceString = function(_, mask) return tostring(mask) end
    lib.GetClassString = lib.GetRaceString
    local function drops(id) if id == 49643 or id == 49644 then return {10184} end end
    db.QueryItemSingle = drops
    local function reason(id)
        local _, _, status = db.IsDoableVerbose(id, false, true, false)
        return status
    end
    local blocked = db.DoableStates.INACCESSIBLE_SOURCE
    verify(24428, true, "Alliance Onyxia")
    verify(24429, false, "Horde head unavailable to Alliance")
    equal(reason(24429), blocked, "Horde head hidden in Alliance Journey")
    player.HasRequiredRace = function(mask) return not mask or mask == 0 or bit32.band(mask, 2) ~= 0 end
    initialize()
    source, db.QueryItemSingle = db.QueryQuestSingle, drops
    db.questDataOverrides[310] = acore[310]
    db:InitializeAzerothCoreAvailabilityConditionIndexes()
    assert(db.requiredItemConditionQuestIds[14081])
    verify(24428, false, "Alliance head unavailable to Orc")
    equal(reason(24428), blocked, "Alliance head hidden in Horde Journey")
    assert(db.IsDoableVerbose(24428, false, true, true):find("Starter item drops for: 1101", 1, true))
    state.items[49644] = 1
    verify(24428, true, "Alliance head already in Orc bags")
    state.items[49644] = nil
    db.questDataOverrides[24428] = {[keys.startedBy] = {{123}, nil, {49644}}}
    verify(24428, true, "additional NPC starter bypasses loot restriction")
    db.questDataOverrides[24428] = nil
    verify(24429, true, "Horde Onyxia")
    equal(reason(24429), db.DoableStates.AVAILABLE, "Horde head in Journey")
    equal(reason(14086), db.DoableStates.MISSING_START_ITEM, "own pamphlet missing")
    verify(14086, false, "no map offer until own mail received")
    equal(reason(14081), blocked, "Blood Elf pamphlet hidden")
    assert(db.IsDoableVerbose(14081, false, true, true):find("Starter item mailed to: 512", 1, true))
    local before = db:GetAvailabilityItemConditionState(14081)
    state.items[46882] = 1
    assert(db:GetAvailabilityItemConditionState(14081) ~= before)
    verify(14081, true, "custom pamphlet delivery")
    equal(reason(14081), db.DoableStates.AVAILABLE, "held pamphlet in Journey")
    state.items[46882] = nil
    state.onQuest = 14081
    verify(14081, true, "active despite consumed pamphlet")
    state.onQuest = nil
    env.Questie.db.char.complete[14081] = true
    equal(reason(14081), db.DoableStates.COMPLETED, "completed pamphlet")
    env.Questie.db.char.complete[14081] = nil
    equal(reason(321), blocked, "wrong faction prerequisite")
    equal(reason(403), blocked, "wrong faction parent")
    equal(reason(404), db.DoableStates.NO_PREQUESTSINGLE, "valid alternate path")
    equal(reason(405), blocked, "mandatory group member")
    equal(reason(406), blocked, "class restriction")
    equal(reason(9704), db.DoableStates.AVAILABLE, "optional breadcrumb")
    equal(reason(3741), db.DoableStates.AVAILABLE, "Shawn remains accessible")
    env.Questie.db.char.complete[8551] = true
    equal(reason(8551), db.DoableStates.COMPLETED, "Captain's Chest completion")
    env.Questie.db.char.complete[8551] = nil
    db.questDataOverrides[310] = nil
    state.rewarded[270] = true
    verify(321, true, "prior reward preserved")
    state.rewarded[270] = nil
    player.HasRequiredRace = originalRace
    initialize()
    source = db.QueryQuestSingle
end

-- Warm each branch, then change live state without clearing the requirement cache.
verify(1, true, "ordinary quest")
db.questDisplayChainLinks = {[1] = 2, [5] = 2}
equal(db.GetQuestChainSuccessor(1), 2, "display fallback supplies the follow-up")
equal(db.GetQuestChainSuccessor(5), 301, "explicit link takes precedence")
verify(2, false, "display fallback does not bypass the successor's prerequisite")
modules.QuestiePlayer.currentQuestlog[2] = true
verify(1, true, "display fallback does not suppress a parent's available pin")
modules.QuestiePlayer.currentQuestlog[2] = nil
db.questDisplayChainLinks = nil
verify(2, false, "missing prerequisite")
state.rewarded[200] = true
verify(2, true, "rewarded repeatable prerequisite")
state.rewarded[200] = nil
env.Questie.db.char.complete[200] = true
verify(2, true, "completed prerequisite")
env.Questie.db.char.complete[200] = nil
verify(2, false, "removed prerequisite completion")

-- Journey distinguishes a missing prerequisite from a blocked prerequisite.
-- Boolean eligibility stays unchanged, and explanations agree across query paths.
local function verifyReason(id, eligible, reason, label)
    verify(id, eligible, label)
    for _, brief in ipairs({true, false}) do
        for _, query in ipairs({source, uncached}) do
            db.QueryQuestSingle = query
            local text, _, actual = db.IsDoableVerbose(id, false, true, brief)
            equal(actual, reason, label .. " reason")
            assert(type(text) == "string" and text ~= "", label .. " explanation")
        end
    end
    db.QueryQuestSingle = source
end
local reasons = db.DoableStates
env.Questie.db.char.complete[310] = true
verifyReason(26, false, reasons.EXCLUSIVE_COMPLETED, "completed alternative blocks sole prerequisite")
verifyReason(27, false, reasons.NO_PREQUESTSINGLE, "blocked OR prerequisite does not exclude other alternatives")
verifyReason(28, false, reasons.NO_PREQUESTGROUP, "group prerequisite retains its existing rules")
env.Questie.db.char.complete[310] = nil
modules.QuestiePlayer.currentQuestlog[310] = {}
verifyReason(26, false, reasons.EXCLUSIVE_IN_QUEST_LOG, "accepted alternative blocks sole prerequisite")
state.rewarded[200] = true
verifyReason(26, true, reasons.AVAILABLE, "server-rewarded repeatable prerequisite takes precedence")
state.rewarded[200] = nil
env.Questie.db.char.complete[200] = true
verifyReason(26, true, reasons.AVAILABLE, "saved prerequisite completion takes precedence")
env.Questie.db.char.complete[200] = nil
modules.QuestiePlayer.currentQuestlog[310] = nil
verifyReason(26, false, reasons.NO_PREQUESTSINGLE, "abandoning alternative restores missing prerequisite")
env.Questie.db.char.complete[211] = true
verifyReason(27, true, reasons.AVAILABLE, "another OR prerequisite can fulfill the requirement")
env.Questie.db.char.complete[211] = nil

-- Obsolete branches report their disabling relation before profession, level or prerequisite failures.
modules.QuestiePlayer.currentQuestlog[305] = {}
env.Questie.db.char.complete[306] = true
state.profession, state.specialization = false, false
verifyReason(29, false, reasons.DISABLED_BY, "active disabling quest precedes missing profession")
verifyReason(30, false, reasons.DISABLING_QUEST_COMPLETED, "completed disabling quest precedes specialization")
verifyReason(31, false, reasons.DISABLED_BY, "active disabling quest precedes missing prerequisite")
verifyReason(32, false, reasons.DISABLING_QUEST_COMPLETED, "completed disabling quest precedes low level")
verifyReason(33, false, reasons.WRONG_CLASS, "class restriction retains priority over disabling quest")
verifyReason(34, false, reasons.WRONG_RACE, "race restriction retains priority over disabling quest")
db.activeChildQuests[29] = true
verifyReason(29, true, reasons.PARENT_ACTIVE, "active parent retains priority over disabling quest")
state.serverDisabled, state.bridge[29] = 29, false
verifyReason(29, false, reasons.SERVER_DISABLED, "server rejection retains priority over active parent and disabling quest")
state.serverDisabled, state.bridge[29], db.activeChildQuests[29] = nil, nil, nil
modules.QuestiePlayer.currentQuestlog[305], env.Questie.db.char.complete[306] = nil, nil
verifyReason(29, false, reasons.PROFESSION_MISSING, "removing disabling quest restores profession explanation")
verifyReason(30, false, reasons.PROFESSION_SPECIALIZATION, "clearing disabling completion restores specialization explanation")
state.profession, state.specialization = true, true

-- Exercise Journey's existing categorizer with the production reason codes.
local savedLibStub, savedTinsert = env.LibStub, env.tinsert
local savedSort, savedName = modules.QuestieLib.SortQuestIDsByLevel, modules.QuestieLib.GetColoredQuestName
modules.QuestieJourney = {private = {questsByZone = {}}}
env.LibStub = function() return {} end
env.tinsert = table.insert
modules.QuestieLib.SortQuestIDsByLevel = function() return {{80, 26}} end
modules.QuestieLib.GetColoredQuestName = function() return "Blocked follow-up" end
assert(loadfile("Modules/Journey/tabs/QuestsByZone/QuestsByZone.lua", "t", env))()
do
    local zones = modules.QuestieJourney.private.questsByZone
    local tree = zones:CategorizeQuests({[24429] = true, [14081] = true}, true)
    equal(#tree[2].children, 0, "wrong-team starters excluded from available count")
    equal(#tree[5].children, 0, "wrong-team starters excluded from missing count")
end
for _, mode in ipairs({"missing", "active", "completed", "abandoned"}) do
    modules.QuestiePlayer.currentQuestlog[310] = mode == "active" and {} or nil
    env.Questie.db.char.complete[310] = mode == "completed" and true or nil
    local tree = modules.QuestieJourney.private.questsByZone:CategorizeQuests({[26] = true})
    local blocked = mode == "active" or mode == "completed"
    equal(#tree[blocked and 6 or 5].children, 1, "Journey places " .. mode .. " prerequisite in correct category")
    equal(#tree[blocked and 5 or 6].children, 0, "Journey has no duplicate prerequisite category")
end
-- An active disabling quest belongs in Unobtainable, rather than Missing Requirement.
assert(loadfile("Modules/Journey/QuestieJourneyFactions.lua", "t", env))()
assert(loadfile("Modules/Journey/tabs/QuestsByFaction/QuestsByFactions.lua", "t", env))()
local reputation = modules.QuestieReputation
local savedRewards = reputation.GetReputationReward
reputation.GetReputationReward = function() end
modules.QuestieJourney.factionMap = {[72] = {[16] = true}}
modules.QuestieLib.SortQuestIDsByLevel = function() return {{80, 16}} end
for _, mode in ipairs({"inactive", "active", "abandoned"}) do
    modules.QuestiePlayer.currentQuestlog[305] = mode == "active" and {} or nil
    local zone = modules.QuestieJourney.private.questsByZone:CategorizeQuests({[16] = true})
    local faction = modules.QuestieJourney.private.questsByFaction:CollectFactionQuests(72)
    for _, tree in ipairs({zone, faction}) do
        local category = mode == "active" and 6 or 2
        equal(#tree[category].children, 1, "Journey places " .. mode .. " disabling condition in correct category")
        equal(#tree[5].children, 0, "disabled-by condition is not a missing prerequisite")
        if mode == "active" then
            assert(tree[6].text:find("[ 1 ]", 1, true), "unobtainable counter includes the disabled quest")
            assert(tree[5].text:find("[ 0/0 ]", 1, true), "missing requirement counter excludes the disabled quest")
        else
            equal(#tree[6].children, 0, "removing disabling quest restores availability")
        end
    end
end
reputation.GetReputationReward = savedRewards
modules.QuestieJourney.factionMap = nil
env.LibStub, env.tinsert = savedLibStub, savedTinsert
modules.QuestieLib.SortQuestIDsByLevel, modules.QuestieLib.GetColoredQuestName = savedSort, savedName

verify(3, false, "missing grouped prerequisites")
state.rewarded[203], state.rewarded[202] = true, true
verify(3, true, "exclusive alternative and negative group entry")
state.rewarded[202] = nil
verify(3, false, "group member completion remains live")
for _, id in ipairs({2851, 2852}) do
    local function verifyGroup(expected, label)
        verify(id, expected, label)
        local _, _, reason = db.IsDoableVerbose(id, false, true, true)
        equal(reason == db.DoableStates.NO_PREQUESTGROUP, not expected, label .. " Journey availability")
    end
    verifyGroup(false, "no rewarded prerequisites")
    state.rewarded[2847] = true
    verifyGroup(true, "standalone prerequisite rewarded")
    state.rewarded[2847] = nil
    state.rewarded[2848], state.rewarded[2849] = true, true
    verifyGroup(false, "some grouped prerequisites rewarded")
    state.rewarded[2850] = true
    verifyGroup(true, "all grouped prerequisites rewarded")
    state.rewarded[2848], state.rewarded[2849], state.rewarded[2850] = nil, nil, nil
end
verify(4, false, "inactive parent")
modules.QuestiePlayer.currentQuestlog[300] = {}
verify(4, true, "accepted parent")
modules.QuestiePlayer.currentQuestlog[300] = nil
verify(4, false, "abandoned parent")
for id, related in pairs({[5] = 301, [6] = 302, [14] = 303, [15] = 304, [16] = 305}) do
    verify(id, true, "inactive related quest " .. id)
    modules.QuestiePlayer.currentQuestlog[related] = {}
    verify(id, false, "accepted related quest " .. id)
    modules.QuestiePlayer.currentQuestlog[related] = nil
    verify(id, true, "abandoned related quest " .. id)
end
for _, reputation in ipairs({1000, 100, 2500, 1000}) do
    state.reputation = reputation
    verify(7, reputation == 1000, "live reputation " .. reputation)
end
for _, skill in ipairs({300, 100, 300}) do
    state.skill = skill
    verify(8, skill >= 200, "live skill " .. skill)
end
for _, rank in ipairs({5, 1, 5}) do
    state.rank = rank
    verify(9, rank >= 4, "live profession rank " .. rank)
end
for _, present in ipairs({true, false, true}) do
    state.specialization = present
    verify(10, present, "live specialization " .. tostring(present))
    state.spells[401] = present
    verify(11, present, "live learned spell " .. tostring(present))
    state.spells[402] = present
    verify(12, not present, "live forbidden spell " .. tostring(present))
end
state.spells[401], state.professionSpells[401] = nil, true
verify(11, true, "profession spell satisfies requirement")
for _, count in ipairs({0, 2, 1, 2}) do
    state.items[501] = count
    verify(13, count >= 2, "live required inventory " .. count)
end
state.items[502] = 1
verify(13, false, "live forbidden inventory")
state.items[502] = nil
verify(13, true, "removed forbidden inventory")
verify(17, true, "completion cutoff not reached")
env.Questie.db.char.complete[306] = true
verify(17, false, "completion cutoff reached")
verify(18, false, "enabling quest missing")
modules.QuestiePlayer.currentQuestlog[307] = {}
verify(18, true, "enabling quest accepted")
modules.QuestiePlayer.currentQuestlog[307] = nil
env.Questie.db.char.complete[307] = true
verify(18, true, "enabling quest turned in")
verify(19, true, "daily limit open")
state.dailyLimit = true
verify(19, false, "daily limit reached")
state.dailyLimit = false
state.dailyHidden[19] = true
verify(19, false, "daily pool hidden")
verify(20, false, "wrong race")
verify(21, false, "wrong class")
verify(23, true, "location allowed")
state.zone = 999
verify(23, false, "location changed")
verify(23, true, "per-spawn location bypass", true)
state.events[24] = true
verify(24, true, "event active")
state.events[24] = false
verify(24, false, "event ended")
verify(25, false, "missing AzerothCore spell condition")
state.spells[403] = true
verify(25, true, "known AzerothCore spell condition")
state.spells[403] = nil
state.professionSpells[403] = true
verify(25, true, "profession spell satisfies AzerothCore condition")
state.professionSpells[403] = nil
verify(25, false, "removed spell invalidates AzerothCore condition")
verify(14107, true, "achievement earned")
state.achievement = false
verify(14107, false, "achievement missing")
state.bridge[1] = false
verify(1, false, "bridge disabled quest")
state.bridge[1] = nil
verify(1, true, "bridge expired or unsupported")
state.onQuest = 1
state.bridge[1] = false
verify(1, true, "in-log shortcut precedes bridge gate")
state.onQuest, state.bridge[1] = nil, nil
verify(1, true, "caller membership snapshot", false, {[1] = true})
env.Questie.db.char.complete[1] = true
verify(1, false, "completed quest precedes membership shortcut", false, {[1] = true})
env.Questie.db.char.complete[1] = nil
env.Questie.db.char.hidden[1] = true
verify(1, false, "manual hiding remains live")
env.Questie.db.char.hidden[1] = nil
modules.QuestieCorrections.hiddenQuests[1] = true
verify(1, false, "automatic hiding remains live")
modules.QuestieCorrections.hiddenQuests[1] = nil
db.activeChildQuests[2] = true
verify(2, true, "active child bypasses prerequisites")
state.bridge[2] = false
verify(2, false, "bridge gate precedes child shortcut")
state.bridge[2], db.activeChildQuests[2] = nil, nil

-- Live corrections take precedence over cached compiled fields. Removing a
-- correction restores compiled data, never an old correction's value.
db.questDataOverrides[2] = {[keys.preQuestSingle] = {999}}
verify(2, false, "new prerequisite correction")
state.rewarded[999] = true
verify(2, true, "corrected prerequisite completed")
db.questDataOverrides[2][keys.preQuestSingle][1] = 998
verify(2, false, "in-place correction list edit")
db.questDataOverrides[2][keys.preQuestSingle] = false
verify(2, true, "false correction overrides populated list")
db.questDataOverrides[2][keys.preQuestSingle] = nil
verify(2, false, "removed correction restores compiled prerequisite")
db.questDataOverrides[4] = {[keys.parentQuest] = 0}
verify(4, true, "zero correction disables parent requirement")
db.questDataOverrides[4] = nil
verify(4, false, "removed correction restores compiled parent")
db.questDataOverrides[1] = {[keys.requiredItemConditions] = {{503, 1}}}
verify(1, false, "correction replaces cached absent field")
state.items[503] = 1
verify(1, true, "corrected inventory condition remains live")
db.questDataOverrides[1] = nil
verify(1, true, "removed correction restores cached absence")
db.questDataOverrides[90000] = {[keys.preQuestSingle] = {999}}
verify(90000, true, "override-only quest without compiled pointer")
state.rewarded[999] = nil
verify(90000, false, "override-only prerequisite remains live")

-- Public database reads still return fresh lists, so consumers cannot edit the
-- privately cached requirements by mutating their own decoded result.
local publicList = db.QueryQuestSingle(2, "preQuestSingle")
publicList[1] = 999
state.rewarded[999] = true
verify(2, false, "ordinary query result does not alias requirement cache")

-- Quantify avoided binary work without relying on machine-specific timings.
local reads, skips = 0, 0
for kind, reader in pairs(compiler.readers) do
    compiler.readers[kind] = function(...) reads = reads + 1; return reader(...) end
end
for kind, skipper in pairs(compiler.skippers) do
    compiler.skippers[kind] = function(...) skips = skips + 1; return skipper(...) end
end
verify(1, true, "warm benchmark fixture")
reads, skips = 0, 0
for _ = 1, 100 do equal(db.IsDoable(1), true, "warm eligibility") end
equal(reads, 100, "warm eligibility only decodes uncached daily flags")
equal(skips, 0, "warm eligibility does not skip variable-length fields")
local warmReads = reads
reads, skips = 0, 0
db.QueryQuestSingle = uncached
for _ = 1, 100 do equal(db.IsDoable(1), true, "uncached eligibility") end
assert(reads > warmReads * 10, "requirement cache removes most repeated binary decoding")
assert(skips > 0, "uncached requirement queries skip variable-length fields repeatedly")
print("Eligibility binary reads over 100 warm checks: " .. warmReads .. " cached vs " .. reads .. " uncached; " .. skips .. " uncached skips")
db.QueryQuestSingle = source

-- Reinitializing a database replaces the cache, including previously cached nil.
data[1][keys.preQuestSingle] = {777}
compile()
initialize()
source = db.QueryQuestSingle
verify(1, false, "database reinitialization replaces absent prerequisite")
state.rewarded[777] = true
verify(1, true, "new database prerequisite remains live")
print("Quest eligibility: " .. comparisons .. " cached/uncached comparisons passed, including live state, correction edits and database replacement")

-- Child discovery must precede availability filtering, regardless of pointer order.
-- Model Troll Patrol's current child relationship and AzerothCore prerequisite.
add(12563, {childQuests = {12541}})
add(12541, {specialFlags = 1, parentQuest = 0, preQuestSingle = {12596}})
add(61002, {childQuests = {61001}})
add(61001, {questLevel = 10, parentQuest = 61002, requiredSkill = {164, 450}})
compile()
initialize()
env.Questie.LOWLEVEL_RANGE, env.Questie.LOWLEVEL_OFFSET, env.Questie.LOWLEVEL_ALL = "range", "offset", "all"
local profile = env.Questie.db.profile
profile.lowLevelStyle = "default"
profile.showAQWarEffortQuests, profile.showScourgeInvasionQuests, profile.showSunsReachQuests = true, true, true
modules.ZoneDB.GetDungeons = function() return {} end
modules.IsleOfQuelDanas = {GetHiddenQuests = function() return {} end}
modules.QuestieServer.GetStateControlledQuests = function() return {} end
modules.QuestLogCache.questLog_DO_NOT_MODIFY = {}
modules.QuestieEvent.activeQuests = {}
modules.QuestieQuestBlacklist.SunsReachQuests = {}
local showRepeatable, jobs, drawn, scanOrder = true, {}, {}, {}
modules.QuestieIconVisibility = {IsEnabledAnywhere = function(_, category)
    return category ~= "repeatable" or showRepeatable
end}
modules.QuestieTooltips = {RemoveAvailableQuest = noop}
modules.QuestieMap = {ForQuestFrames = function(_, id) return drawn[id] end,
    UnloadQuestFrames = function(_, id) drawn[id] = nil end}
modules.ThreadLib = {Thread = function(fn, _, _, callback)
    jobs[#jobs + 1] = {thread = coroutine.create(fn), callback = callback}; return {}
end}
env.GetQuestGreenRange = function() return 5 end
env.GetRealmName = function() return "Test realm" end
env.time, env.date = os.time, os.date
env.QuestieCompat.GetQuestResetTime = function() return 3600 end
env.QuestieCompat.GetServerTime = function()
    return 1791302400, {year = 2026, month = 10, day = 6, hour = 12, weekday = 3}
end
env.QuestieCompat.GetQuestLogQuestIds = function()
    local ids = {}; for id in pairs(modules.QuestiePlayer.currentQuestlog) do ids[id] = true end; return ids
end
modules.QuestieLib.GetEffectiveQuestLevel = function(id)
    return db.QueryQuestSingle(id, "questLevel"), db.QueryQuestSingle(id, "requiredLevel"),
        db.QueryQuestSingle(id, "requiredMaxLevel") or 0
end
-- The draw fixture records membership; eligibility still uses the real compiled DB.
db.GetQuest = function(id) return {Id = id, Starts = {}, tagInfoWasCached = true} end
db.GetQuestStartInfo = function(id) return db.GetQuest(id) end
db.QuestPointers = {[12563] = true, [12541] = true, [61002] = true, [61001] = true}
local normalPairs = pairs
env.pairs = function(tbl)
    if tbl ~= db.QuestPointers then return normalPairs(tbl) end
    local index = 0
    return function()
        index = index + 1
        local id = scanOrder[index]
        if id then return id, tbl[id] end
    end
end
assert(loadfile("Modules/Quest/AvailableQuests.lua", "t", env))()
local available = modules.AvailableQuests
available.DrawAvailableQuest = function(quest) drawn[quest.Id] = true end
local player = modules.QuestiePlayer
player.currentQuestlog = {[12563] = {}, [61002] = {}}
env.Questie.db.char.complete[12596] = true
state.profession = false -- Parent-active eligibility intentionally bypasses this requirement.
local function calculateOrder(parentFirst)
    scanOrder = parentFirst and {12563, 12541, 61002, 61001} or {12541, 12563, 61001, 61002}
    available.CalculateAndDrawAll(nil, true)
    local job = assert(table.remove(jobs, 1), "availability job submitted")
    while coroutine.status(job.thread) ~= "dead" do
        local ok, message = coroutine.resume(job.thread); assert(ok, message)
    end
    job.callback(true)
end
for _, parentFirst in ipairs({false, true}) do
    showRepeatable = false
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "child respects repeatable display filter in either order")
    equal(drawn[61001], true, "active parent retains level and profession eligibility exception")
    showRepeatable = true
    calculateOrder(parentFirst)
    equal(drawn[12541], true, "enabled child appears in either order")
    equal(drawn[12563], nil, "accepted parent remains excluded from available icons")

    state.bridge[12541] = false
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "parent cannot bypass explicit server rejection")
    state.bridge[12541] = nil
    env.Questie.db.char.hidden[12541] = true
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "manually hidden child remains hidden")
    env.Questie.db.char.hidden[12541] = nil
    modules.QuestieCorrections.hiddenQuests[12541] = true
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "blacklisted child remains hidden")
    modules.QuestieCorrections.hiddenQuests[12541] = nil
    db.autoBlacklist[12541] = "skill"
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "automatically excluded child remains hidden")
    db.autoBlacklist[12541] = nil
    env.Questie.db.char.complete[12541] = true
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "completed child remains hidden")
    env.Questie.db.char.complete[12541] = nil
    env.Questie.db.char.complete[12596] = nil
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "missing child prerequisite blocks discovery")
    env.Questie.db.char.complete[12596] = true

    db.questDataOverrides[12541] = {[keys.exclusiveTo] = {12563}}
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "mutually exclusive child remains blocked")
    db.questDataOverrides[12541] = {[keys.requiredRaces] = 2}
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "child race restriction remains enforced")
    db.questDataOverrides[12541] = nil
    db.autoBlacklist[12541] = nil

    -- A child whose parentQuest field is cleared uses ordinary level bounds.
    profile.lowLevelStyle, profile.minLevelFilter, profile.maxLevelFilter = "range", 75, 80
    db.questDataOverrides[12541] = {[keys.questLevel] = 70}
    available.ResetLevelRequirementCache()
    calculateOrder(parentFirst)
    equal(drawn[12541], nil, "child respects absolute level filtering")
    equal(drawn[61001], true, "declared active parent retains its level exception")
    db.questDataOverrides[12541] = nil
    profile.lowLevelStyle = "default"
    available.ResetLevelRequirementCache()
    calculateOrder(parentFirst)
    equal(drawn[12541], true, "child returns after restoring filters")
end
-- Child records supplied only by live corrections are not in compiled pointers.
db.questDataOverrides[12563] = {[keys.childQuests] = {12541, 62001}}
db.questDataOverrides[62001] = {[keys.name] = "Override-only child", [keys.questLevel] = 80,
    [keys.requiredLevel] = 1, [keys.requiredRaces] = 0, [keys.parentQuest] = 12563,
    [keys.specialFlags] = 1}
calculateOrder(false)
equal(drawn[62001], true, "eligible override-only child is still scanned")
showRepeatable = false
calculateOrder(true)
equal(drawn[62001], nil, "override-only child respects display filters")
showRepeatable = true
db.questDataOverrides[12563], db.questDataOverrides[62001] = nil, nil
player.currentQuestlog[61002] = nil
calculateOrder(false)
equal(db.activeChildQuests[61001], nil, "abandoning parent clears child eligibility shortcut")
equal(drawn[61001], nil, "abandoned parent restores ordinary eligibility")
print("Child availability: both scan orders, display/server filters, prerequisites and parent-active exceptions passed")
