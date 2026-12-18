-- Run from the addon root with Lua 5.1 or 5.2+.
-- Exercise production quest metadata, sorting strategies, and timer lifecycle.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function order(actual, expected, label)
    equal(table.concat(actual, ","), table.concat(expected, ","), label)
end
local function loadModule(path, env)
    if setfenv then
        setfenv(assert(loadfile(path)), env)()
    else
        assert(loadfile(path, "t", env))()
    end
end
local files = {}
for line in io.lines("Questie-335.toc") do
    local path = line:gsub("\\", "/"):match("^%s*(.-)%s*$")
    if path:match("^Modules/Tracker/Sorter/.*%.lua$")
        or path == "Modules/Tracker/TrackerData.lua"
        or path == "Modules/Tracker/TrackerUtils.lua"
        or path == "Modules/Tracker/TrackerWaypoints.lua"
        or path == "Modules/Tracker/TrackerQuestOrder.lua" then
        files[#files + 1] = path
    end
end
local moduleEntries = 0
for _, path in ipairs(files) do
    if path == "Modules/Tracker/TrackerQuestOrder.lua" then moduleEntries = moduleEntries + 1 end
end
equal(moduleEntries, 1, "quest-order controller registered exactly once")

local function setup(mode, useCombatQueue)
    local env = setmetatable({}, {__index = _G})
    env._G, env.strmatch = env, string.match
    local s = {quests = {}, spawns = {}, priorities = {}, tickers = {}, queued = {}, updates = 0, questTimers = {},
        x = 0, y = 0, worldInstance = 1, positionAvailable = true, inInstance = false, nearestReads = 0}
    env.Questie = {db = {profile = {trackerSortObjectives = mode, trackerEnabled = true,
        autoTrackQuests = true, trackerShowCompleteQuests = true},
        char = {AutoUntrackedQuests = {}, TrackedQuests = {}}}, Debug = function() end}
    env.GetTime = function() return 0 end
    env.GetNumQuestLogEntries = function() return 0 end
    env.debugstack = function() end
    env.QuestLogListScrollFrame = {ScrollBar = {}}
    env.IsInInstance = function() return s.inInstance end
    env.InCombatLockdown = function() return s.inCombat end
    local maps = {
        [1000] = {mapType = 3, parentMapID = 1}, [1] = {mapType = 2, name = "Continent A"},
        [2000] = {mapType = 3, parentMapID = 2}, [2] = {mapType = 2, name = "Continent B"},
        [3000] = {mapType = 3, parentMapID = 3000, name = "Detached map"},
    }
    env.QuestieCompat = {GetQuestLogTitle = function(index)
        for id, quest in pairs(s.quests) do
            if index == 1 then return "Quest " .. id, quest.level, nil, false, false, nil, nil, id end
            index = index - 1
        end
    end, C_Map = {
        GetBestMapForUnit = function() return s.playerMap or 1000 end,
        GetMapInfo = function(id) return maps[id] end,
        GetAreaInfo = function(id) return ({[200] = "Beta"})[id] end,
        GetWorldPosFromMapPos = function(_, position)
            if not s.worldPositionMissing then return s.worldInstance, position end
        end,
    }, C_Timer = {NewTicker = function(interval, callback)
        local ticker = {interval = interval, callback = callback}
        function ticker:Cancel() self.cancelled = true end
        s.tickers[#s.tickers + 1] = ticker
        return ticker
    end}}
    loadModule("Modules/Libs/QuestieLoader.lua", env)
    local loader = env.QuestieLoader
    local function module(name) return loader:CreateModule(name) end
    loadModule("Modules/Migration.lua", env)
    local migrateSort = loader:ImportModule("Migration").MigrateTrackerSorting
    migrateSort()
    local localization = module("l10n")
    localization.zoneLookup = {{[100] = "Alpha"}}
    localization.translations = {Alpha = true, Dungeon = true}
    localization.questCategoryLookup = {[-373] = "Jewelcrafting"}
    setmetatable(localization, {__call = function(_, text) return "Localized " .. text end})
    module("ZoneDB").private = {dungeons = {[400] = {"Dungeon"}}}
    loadModule("Database/Zones/zoneDB.lua", env)
    module("ZoneDB").GetUiMapIdByAreaId = function(_, id)
        return ({[100] = 1000, [200] = 2000, [300] = 3000})[id]
    end
    module("QuestiePlayer").currentQuestlog = s.quests
    module("QuestieDB").HasQuestData = function(id) return s.quests[id] ~= nil end
    module("TrackerQuestTimers").GetRemainingTimeByQuestId = function(_, id)
        assert(not s.inCombat, "sorting cannot change quest log selection during combat")
        return nil, s.questTimers[id]
    end
    module("QuestieLib").GetQuestTypeSuffixPriority = function(id) return s.priorities[id] or 0 end
    module("QuestieMap").GetNearestQuestSpawn = function(_, quest)
        s.nearestReads = s.nearestReads + 1
        local spawn = s.spawns[quest.Id] or {}
        return nil, spawn.zone, nil, nil, nil, spawn.distance
    end
    module("QuestieCoords").GetPlayerMapPosition = function()
        if s.positionAvailable then return {x = s.x, y = s.y}, s.playerMap or 1000 end
    end
    if useCombatQueue then
        module("QuestieLib").tpack = function(...) return {n = select("#", ...), ...} end
        module("QuestieLib").tunpack = function(args) return (unpack or table.unpack)(args, 1, args.n) end
        loadModule("Modules/Libs/QuestieCombatQueue.lua", env)
        loader:ImportModule("QuestieCombatQueue").Initialize()
    else
        module("QuestieCombatQueue").Queue = function(_, callback) s.queued[#s.queued + 1] = callback end
    end
    module("QuestieTracker").Update = function()
        s.updates = s.updates + 1
        s.renderedIds = s.sort()
    end
    for _, path in ipairs(files) do loadModule(path, env) end
    s.owner = loader:ImportModule("TrackerQuestOrder")
    equal(type(s.owner.GetSortedQuestIds), "function", "ordering available after manifest load")
    function s.sort(newMode)
        if newMode then
            env.Questie.db.profile.trackerSortObjectives = newMode
            migrateSort()
        end
        return s.owner:GetSortedQuestIds()
    end
    function s.quest(id, level, zone, objectives, complete, distance, spawnZone, priority)
        local quest = {Id = id, level = level, zoneOrSort = zone, Objectives = objectives or {}}
        function quest:IsComplete() return complete and 1 or 0 end
        s.quests[id], s.spawns[id], s.priorities[id] = quest,
            {distance = distance, zone = spawnZone}, priority
        return quest
    end
    s.env = env
    return s
end

local tests = 0
local function populated(mode)
    local s = setup(mode)
    s.quest(10, 20, 100, {{Collected = 1, Needed = 4}}, false, 30, 100, 2)
    s.quest(20, 10, 100, {{Collected = 1, Needed = 2}, {Collected = 2, Needed = 2}}, false, 10, 100, 1)
    s.quest(30, 30, 200, {{Collected = 0, Needed = 2}}, true, 1, 200, 1)
    s.quest(40, 10, 100, {{Collected = 3, Needed = 4}}, false, nil, 100, 0)
    s.quest(50, 40, 0, {}, false, 20, 100, 0)
    return s
end

-- All nine settings retain their ordering, completion/type tie-breaks, and headings.
local expected = {
    byZone = {30, 40, 20, 10, 50}, -- Native "Beta" sorts before translated "Localized Alpha".
    byComplete = {30, 50, 40, 20, 10}, byCompleteReversed = {10, 40, 20, 30, 50},
    byLevel = {40, 20, 10, 30, 50}, byLevelReversed = {50, 30, 10, 40, 20},
    byProximity = {20, 50, 10, 40, 30}, byProximityReversed = {30, 40, 10, 50, 20},
    byZonePlayerProximity = {30, 20, 10, 40, 50}, byZonePlayerProximityReversed = {50, 40, 10, 20, 30},
}
local headings = {byComplete = "Quests (By %% Complete)", byCompleteReversed = "Quests (By %% Complete Reversed)",
    byLevel = "Quests (By Level)", byLevelReversed = "Quests (By Level Reversed)",
    byProximity = "Quests (By Proximity)", byProximityReversed = "Quests (By Proximity Reversed)"}
for mode, wanted in pairs(expected) do
    local s = populated(mode)
    local ids, details = s.sort()
    order(ids, wanted, mode)
    equal(details[10].quest, s.quests[10], "original quest reference retained")
    equal(details[10].questCompletePercent, 0.25, "partial completion")
    equal(details[20].questCompletePercent, 0.75, "objective percentages averaged")
    equal(details[30].questCompletePercent, 1, "completed quest")
    equal(details[50].questCompletePercent, 1, "no-objective quest")
    equal(details[10].zoneName, headings[mode] or "Localized Alpha", "sort heading retained")
    tests = tests + 1
end

do
    local s = populated("byLatest")
    local char = s.env.Questie.db.char
    order(s.sort(), {40, 20, 10, 30, 50}, "missing Journey uses the level and type tie-break")

    local journey = {
        {Event = "Quest", SubType = "Accept", Quest = 10, Timestamp = 1},
        {Event = "Note", Timestamp = 1},
        {Event = "Quest", SubType = "Accept", Quest = 50, Timestamp = 1},
        {Event = "Quest", SubType = "Complete", Quest = 30, Timestamp = 2},
    }
    char.journey = journey
    local ids, details = s.sort()
    order(ids, {50, 10, 40, 20, 30}, "latest follows acceptance order when timestamps tie")
    equal(details[50].zoneName, "Quests (By Latest)", "latest quest group key")
    ids, details = s.sort("byLatestReversed")
    order(ids, {40, 20, 30, 10, 50}, "oldest includes unrecorded quests first")
    equal(details[50].zoneName, "Quests (By Latest Reversed)", "reversed quest group key")

    journey[#journey + 1] = {Event = "Quest", SubType = "Abandon", Quest = 10}
    journey[#journey + 1] = {Event = "Quest", SubType = "Accept", Quest = 10}
    order(s.sort("byLatest"), {10, 50, 40, 20, 30}, "latest uses the most recent reaccept")
    journey[#journey] = {Event = "Quest", SubType = "Accept", Quest = 20}
    order(s.sort(), {20, 50, 10, 40, 30}, "cache notices last entry changes without a size change")
    char.journey = {{Event = "Quest", SubType = "Accept", Quest = 30}}
    order(s.sort(), {30, 40, 20, 10, 50}, "replacement Journey supplies the new order")
    equal(#s.tickers, 0, "acceptance order needs no movement ticker")
    tests = tests + 1
end

-- Zone/category names keep their native, localization, dungeon, and unknown fallbacks.
do
    local s = setup("byZone")
    s.quest(1, 1, -373); s.quest(2, 2, 400); s.quest(3, 3, nil); s.quest(4, 4, 0); s.quest(5, 5, 999)
    local _, details = s.sort()
    equal(details[1].zoneName, "Localized Jewelcrafting", "quest category localized")
    equal(details[2].zoneName, "Localized Dungeon", "dungeon name fallback")
    for _, id in ipairs({3, 4, 5}) do equal(details[id].zoneName, "Unknown Zone", "missing zone fallback") end
    tests = tests + 1
end

-- Missing distance/continent data and level ties do not break proximity sorting.
for _, mode in ipairs({"byProximity", "byProximityReversed", "byZonePlayerProximity", "byZonePlayerProximityReversed"}) do
    local s = setup(mode)
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 1, 100)
    s.quest(3, 20, 100, {}, false, nil, nil)
    local ids = s.sort()
    local reversed = mode:match("Reversed$")
    order(ids, reversed and {3, 2, 1} or {1, 2, 3}, "proximity ties and unknown continent")
    equal(#s.tickers, 1, "one proximity timer")
    equal(s.tickers[1].interval, 5, "five-second proximity interval")
    s.sort(); equal(#s.tickers, 1, "repeated sorting does not duplicate timer")
    tests = tests + 1
end

do
    local s = setup("byZone")
    local profile = s.env.Questie.db.profile
    profile.trackerZoneSort, profile.trackerQuestSort = "level", "level"
    s.quest(1, 12, 100)
    local native = s.quest(2, 20, 100)
    native.NativeOnly, native.zoneName = true, "Localized Alpha"
    s.quest(3, 15, 200)
    order(s.sort(), {1, 2, 3}, "lowest visible level ranks the zone")
    profile.trackerZoneSortReversed = true
    order(s.sort(), {1, 2, 3}, "highest level ranks the zone without reversing its quests")
    profile.trackerQuestSortReversed = true
    order(s.sort(), {2, 1, 3}, "quest direction is independent of zone direction")
    s.env.Questie.db.char.AutoUntrackedQuests[2] = true
    order(s.sort(), {3, 1}, "hidden highest level cannot rank its zone")
    s.quests[1].level = 15
    order(s.sort(), {3, 1}, "reverse level ties use alphabetical zone names")
    profile.trackerZoneSortReversed = false
    order(s.sort(), {3, 1}, "forward level ties use alphabetical zone names")
    equal(s.nearestReads, 0, "level sorting does not query proximity")
    tests = tests + 1
end

-- Zone proximity ranks whole groups by the nearest eligible destination.
do
    local s = setup("byZonePlayerProximity")
    local profile, char = s.env.Questie.db.profile, s.env.Questie.db.char
    s.quest(1, 10, 100, {}, false, 4, 100)
    s.quest(2, 10, 100, {}, false, 30, 100)
    local ready = s.quest(3, 10, 200, {}, true, 2, 100)
    s.quest(4, 10, 200, {}, false, 20, 100)
    s.quest(5, 10, 300, {}, false, 999999999, nil)
    s.quests[5].NativeOnly, s.quests[5].zoneName = true, "Aardvark"
    order(s.sort(), {3, 4, 1, 2, 5}, "minimum distance ranks groups and unknown group is last")
    order(s.sort("byZonePlayerProximityReversed"), {2, 1, 4, 3, 5}, "reverse ranks groups and keeps unknown last")
    char.AutoUntrackedQuests[3] = true
    order(s.sort("byZonePlayerProximity"), {1, 2, 4, 5}, "untracked quest cannot rank its group")
    profile.autoTrackQuests, char.TrackedQuests[1], char.TrackedQuests[4] = false, true, true
    order(s.sort(), {1, 4}, "manual tracking uses the same visibility rules")
    profile.autoTrackQuests, char.AutoUntrackedQuests[3] = true, nil
    profile.trackerShowCompleteQuests = false
    order(s.sort(), {1, 2, 4, 5}, "hidden completed quest cannot rank its group")
    s.questTimers[3] = 30
    order(s.sort(), {3, 4, 1, 2, 5}, "newly complete timed quest ranks without a prior renderer pass")
    ready.trackTimedQuest, s.questTimers[3] = true, nil
    order(s.sort(), {1, 2, 4, 5}, "expired timer cannot rank a hidden completed quest")
    s.inCombat = true
    order(s.sort(), {3, 4, 1, 2, 5}, "combat sort uses last rendered timer state")
    s.inCombat, s.spawns[4].distance = false, 4
    order(s.sort(), {4, 1, 2, 5}, "equal group distances use alphabetical headings")
    s.spawns[4].distance = 5
    s.sort()
    s.spawns[4].distance, s.x = 3, 0.02
    s.tickers[#s.tickers].callback()
    equal(#s.queued, 1, "movement that changes only the zone order queues a redraw")
    s.queued[1]()
    order(s.renderedIds, {4, 1, 2, 5}, "movement redraw uses fresh zone distances")
    tests = tests + 1
end

do
    local s = setup("byZone")
    local profile = s.env.Questie.db.profile
    profile.trackerZoneSort, profile.trackerQuestSort = "proximity", "level"
    profile.trackerQuestSortReversed = true
    s.quest(1, 10, 100, {}, false, 1, 100)
    s.quest(2, 20, 100, {}, false, 10, 100)
    s.quest(3, 15, 200, {}, false, 5, 100)
    order(s.sort(), {2, 1, 3}, "zone proximity and reverse quest level are independent")

    profile.trackerShowOnlyCurrentZoneQuests = true
    local data = s.env.QuestieLoader:ImportModule("TrackerData")
    data.GetCurrentZoneMatches = function() return {[1] = false, [2] = true, [3] = true} end
    order(s.sort(), {3, 2}, "the closest hidden quest cannot rank its group")
    profile.trackerZoneSortReversed = true
    order(s.sort(), {2, 3}, "the zone direction can be changed independently")
    tests = tests + 1
end

do
    local s = setup("byProximityReversed")
    s.quest(1, 5, 100, {}, false, 4, 100)
    s.quest(2, 20, 100, {{Type = "monster", Id = 100, Needed = 1}}, false, 999999999)
    s.quest(3, 10, 100).NativeOnly = true
    local messages = {}
    local questie = s.env.Questie
    questie.Debug = function(_, ...) messages[#messages + 1] = {...} end
    questie.ShouldPrintDebug = function() return false end
    local ids, details = s.sort()
    order(ids, {2, 3, 1}, "missing spawn uses the same distance tie-break as a native-only quest")
    equal(details[2].distance, nil, "missing zone discards the placeholder distance")
    equal(#messages, 0, "disabled debug output skips spawn diagnostics")

    questie.ShouldPrintDebug = function() return true end
    s.sort()
    equal(#messages, 2, "logs the mapped quest and its objective only")
    equal(messages[1][2], 2, "diagnostic identifies the missing-spawn quest")
    equal(messages[2][6], 100, "diagnostic identifies the objective")
    tests = tests + 1
end

-- Switching modes cancels the previous timer and clears its diagnostic flag.
do
    local s = populated("byProximity")
    s.sort()
    s.owner.FilterProximityTimer = true
    s.sort("byZonePlayerProximity")
    equal(s.tickers[1].cancelled, true, "plain proximity timer cancelled")
    equal(s.owner.FilterProximityTimer, nil, "plain proximity flag cleared")
    equal(#s.tickers, 2, "zone proximity timer started")
    s.owner.FilterProximityTimer = true
    s.sort("byLevel")
    equal(s.tickers[2].cancelled, true, "zone proximity timer cancelled")
    equal(s.owner.FilterProximityTimer, nil, "zone proximity flag cleared")
    s.sort("byProximity")
    equal(#s.tickers, 3, "returning to proximity starts a fresh timer")
    tests = tests + 1
end

do
    local s = setup("byProximity")
    s.inInstance = true
    s.quest(1, 5, 100, {}, false, 10, 100)
    s.sort()
    equal(s.nearestReads, 0, "one quest needs no distance scan")
    s.quest(2, 5, 100, {}, false, 1, 100)
    order(s.sort(), {2, 1}, "multiple dungeon quests retain proximity ordering")
    tests = tests + 1
end

-- Instances prevent timer creation and stop an existing timer on its next tick.
for _, mode in ipairs({"byProximity", "byZonePlayerProximity"}) do
    local s = populated(mode)
    s.inInstance = true; s.sort()
    equal(#s.tickers, 0, "no proximity timer in instance")
    s.inInstance = false; s.sort()
    equal(#s.tickers, 1, "timer starts after leaving instance")
    s.inInstance = true; s.tickers[1].callback()
    equal(s.tickers[1].cancelled, true, "entering instance cancels timer")
    equal(#s.queued, 0, "instance cancellation does not render")
    tests = tests + 1
end

-- Timer updates remain movement-gated and use the combat queue before rendering.
for _, mode in ipairs({"byProximity", "byZonePlayerProximity"}) do
    local s = setup(mode)
    local first = s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 1, 100)
    s.sort()
    local tick = s.tickers[1].callback
    s.positionAvailable = false; tick()
    equal(#s.queued, 0, "unknown position does not update")
    s.positionAvailable = true; tick()
    equal(#s.queued, 0, "unchanged order does not update")
    first.level = 20; s.x = 0.005; tick()
    equal(#s.queued, 0, "movement below threshold does not update")
    s.x = 0.02; tick()
    equal(#s.queued, 1, "changed order queues one update")
    equal(s.updates, 0, "rendering deferred to combat queue")
    s.queued[1]()
    equal(s.updates, 1, "queued callback renders tracker")
    equal(s.owner.FilterProximityTimer, true, "proximity diagnostic flag set")
    tick(); equal(#s.queued, 1, "stationary tick does not queue again")
    tests = tests + 1
end

do
    local s = setup("byZone")
    local ids, details = s.sort()
    equal(#ids, 0, "empty log has no sorted quests")
    equal(next(details), nil, "empty log has no metadata")
    equal(#s.tickers, 0, "static sort has no timer")
    tests = tests + 1
end

-- Movement refreshes actual distances without mutating the snapshot used by the renderer.
local proximityModes = {"byProximity", "byProximityReversed", "byZonePlayerProximity", "byZonePlayerProximityReversed"}
for _, mode in ipairs(proximityModes) do
    local s = setup(mode)
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 10, 100)
    local ids = s.sort()
    local reversed = mode:match("Reversed$")
    order(ids, reversed and {2, 1} or {1, 2}, "initial proximity order")
    s.tickers[1].callback()
    local reads = s.nearestReads
    s.tickers[1].callback()
    equal(s.nearestReads, reads, "stationary ticks do not scan quest distances")
    s.spawns[1].distance, s.spawns[2].distance, s.x = 20, 1, 1
    s.tickers[1].callback()
    equal(#s.queued, 1, "moving between quest objectives queues updated order")
    assert(s.nearestReads > reads, "movement recalculates nearest spawn distances")
    order(ids, reversed and {2, 1} or {1, 2}, "render snapshot is not mutated by timer")
    equal(s.updates, 0, "combat queue defers rendering")
    s.queued[1]()
    order(s.renderedIds, reversed and {1, 2} or {2, 1}, "renderer receives fresh distances")
    s.tickers[1].callback()
    equal(#s.queued, 1, "stationary player does not queue another update")
    tests = tests + 1
end

-- Regular tracker refreshes replace the timer's snapshot without duplicating its ticker.
do
    local s = setup("byProximity")
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 10, 100)
    s.sort(); s.tickers[1].callback()
    s.quests[1] = nil
    s.quest(3, 20, 100, {}, false, 20, 100)
    s.sort()
    equal(#s.tickers, 1, "regular refresh reuses timer")
    s.spawns[3].distance, s.x = 1, 1
    s.tickers[1].callback()
    equal(#s.queued, 1, "timer uses replacement log snapshot")
    s.queued[1]()
    order(s.renderedIds, {3, 2}, "removed quest is not retained in timer closure")
    tests = tests + 1
end

-- Read the live log if quest membership changes before normal quest events render.
for _, remove in ipairs({false, true}) do
    local s = setup("byProximity")
    s.quest(1, 5, 100, {}, false, 1, 100)
    if remove then s.quest(2, 10, 100, {}, false, 10, 100) end
    s.sort(); s.tickers[1].callback()
    if remove then s.quests[2] = nil else s.quest(2, 10, 100, {}, false, 10, 100) end
    s.x = 1; s.tickers[1].callback()
    equal(#s.queued, 1, "changed quest count triggers refresh")
    s.queued[1]()
    order(s.renderedIds, remove and {1} or {1, 2}, "render uses current log membership")
    tests = tests + 1
end

-- Changing continent at identical X/Y still refreshes continent priority.
do
    local s = setup("byProximity")
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 200, {}, false, 1, 200)
    s.sort(); s.tickers[1].callback()
    s.playerMap, s.worldInstance = 2000, 2
    s.tickers[1].callback()
    equal(#s.queued, 1, "continent transition triggers refresh without X/Y change")
    s.queued[1]()
    order(s.renderedIds, {2, 1}, "current continent recalculated")
    tests = tests + 1
end

-- Queue one render while combat delays it; ignore work superseded by another render.
do
    local s = setup("byProximity")
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 10, 100)
    s.sort(); s.tickers[1].callback()
    s.spawns[1].distance, s.x = 20, 1; s.tickers[1].callback()
    local reads = s.nearestReads
    s.x = 2; s.tickers[1].callback()
    equal(#s.queued, 1, "combat does not accumulate repeated proximity renders")
    equal(s.nearestReads, reads, "pending render does not repeat distance scans")
    s.sort()
    s.queued[1]()
    equal(s.updates, 0, "superseded proximity render ignored")
    s.spawns[1].distance, s.x = 1, 3; s.tickers[1].callback()
    equal(#s.queued, 2, "future movement can queue after superseded render")
    s.queued[2]()
    order(s.renderedIds, {1, 2}, "latest pending render uses current distances")
    tests = tests + 1
end

-- Switching direction within the same family replaces the captured comparison mode.
for _, mode in ipairs({"byProximity", "byZonePlayerProximity"}) do
    local s = setup(mode)
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 10, 100)
    s.sort(); s.tickers[1].callback()
    s.spawns[1].distance, s.x = 20, 1; s.tickers[1].callback()
    local staleTick = s.tickers[1].callback
    s.sort(mode .. "Reversed")
    equal(s.tickers[1].cancelled, true, "direction change cancels old timer")
    staleTick(); s.queued[1]()
    equal(s.updates, 0, "old timer and combat callback cannot render reversed mode")
    s.spawns[1].distance, s.x = 1, 2; s.tickers[#s.tickers].callback()
    equal(#s.queued, 2, "new direction still responds to movement")
    s.queued[2]()
    order(s.renderedIds, {2, 1}, "new timer uses reversed comparison")
    tests = tests + 1
end

-- Disabled trackers/static sorting/instances invalidate pending movement renders.
for _, change in ipairs({"disabled", "static", "instance", "collapsed"}) do
    local s = setup("byProximity")
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 10, 100)
    s.sort(); s.tickers[1].callback()
    s.spawns[1].distance, s.x = 20, 1; s.tickers[1].callback()
    if change == "disabled" then s.env.Questie.db.profile.trackerEnabled = false
    elseif change == "collapsed" then
        s.env.Questie.db.profile.trackerHeaderEnabled = true
        s.env.Questie.db.char.isTrackerExpanded = false
    elseif change == "static" then s.env.Questie.db.profile.trackerQuestSort = "level"
    else s.inInstance = true end
    s.queued[1]()
    equal(s.updates, 0, "invalid pending render skipped: " .. change)
    s.tickers[1].callback()
    equal(s.tickers[1].cancelled, true, "invalid timer cancelled: " .. change)
    tests = tests + 1
end

do
    local s = setup("byProximity")
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.sort()
    s.worldPositionMissing, s.x = true, 1
    s.tickers[1].callback()
    equal(#s.queued, 0, "unavailable world position skips refresh safely")
    tests = tests + 1
end

-- Equal-distance/level quests use a stable type/ID tie-break in every proximity mode.
for _, mode in ipairs(proximityModes) do
    local s = setup(mode)
    s.quest(1, 5, 100, {}, false, 1, 100, 2)
    s.quest(2, 5, 100, {}, false, 1, 100, 1)
    s.quest(3, 5, 100, {}, false, 1, 100, 1)
    order(s.sort(), {2, 3, 1}, "deterministic proximity ties")
    s.x = 1; s.tickers[1].callback()
    equal(#s.queued, 0, "movement with unchanged equal distances does not render")
    tests = tests + 1
end

-- The actual combat queue must defer proximity rendering until combat ends.
do
    local s = setup("byProximity", true)
    s.quest(1, 5, 100, {}, false, 1, 100)
    s.quest(2, 10, 100, {}, false, 10, 100)
    s.sort()
    s.inCombat, s.spawns[1].distance, s.x = true, 20, 1
    s.tickers[1].callback()
    equal(#s.tickers, 2, "combat queue starts its processor")
    equal(s.tickers[2].interval, 0.1, "actual combat queue interval")
    s.tickers[2].callback()
    equal(s.updates, 0, "actual queue blocks render during combat")
    s.x = 2; s.tickers[1].callback()
    equal(#s.tickers, 2, "pending combat render does not create another timer")
    s.inCombat = false; s.tickers[2].callback()
    equal(s.updates, 1, "combat ending allows one render")
    order(s.renderedIds, {2, 1}, "safe render receives updated proximity order")
    equal(s.tickers[2].cancelled, true, "drained combat queue stops its processor")
    tests = tests + 1
end

print("Tracker quest-order regressions passed (" .. tests .. " groups)")
