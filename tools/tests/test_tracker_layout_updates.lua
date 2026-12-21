-- Run from the addon root with Lua 5.1 or 5.2+.
-- Real display-data/item readers and tracker update body; UI rows are counted at layout entry.
local function noop() end
local function equal(a, b, label) assert(a == b, label .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function read(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    return source
end
local env = setmetatable({}, {__index = _G})
env._G, env.tinsert = env, table.insert
local function run(source)
    if setfenv then return setfenv(assert(loadstring(source)), env)() end
    return assert(load(source, "tracker layout regression", "t", env))()
end
local modules = {}
local function module(name)
    modules[name] = modules[name] or {private = {}}
    return modules[name]
end
env.QuestieLoader = {CreateModule = function(_, name) return module(name) end,
    ImportModule = function(_, name) return module(name) end}
local clock, combat, layouts, failLayout = 100, false, 0, false
local timers, bags, completionTexts = {}, {}, {}
local specialItem, itemReady, playerLevel = nil, true, 80
local unpackValues = unpack or table.unpack
env.GetTime = function() return clock end
env.InCombatLockdown = function() return combat end
env.IsAddOnLoaded = function() return false end
env.GetQuestTimers = function() return unpackValues(timers) end
env.GetItemCount = function(id) return bags[id] or 0 end
env.GetItemSpell = function() return itemReady and "Use item" or nil end
env.IsEquippableItem = function() return false end
env.QuestLogListScrollFrame = {ScrollBar = {}}
local rows = {{title = "Zone", header = true}, {title = "Mapped", id = 1, level = 10},
    {title = "Custom", id = 2, level = 10}}
env.GetNumQuestLogEntries = function() return #rows end
env.GetQuestSortIndex = function() return 1 end
env.GetQuestLogSpecialItemInfo = function(index) return index == 3 and specialItem or nil end
env.GetQuestLogCompletionText = function(index) return completionTexts[index] end
local indexReads = 0
local function logIndex(id)
    indexReads = indexReads + 1
    for index, row in ipairs(rows) do if row.id == id then return index end end
end
env.QuestieCompat = {C_Timer = {}, C_Map = {}, GetQuestLogIndexByID = logIndex,
    GetQuestLogTitle = function(index)
        local row = rows[index]
        if row then return row.title, row.level, nil, row.header, nil, row.complete, 1, row.id end
    end}
env.C_Timer = env.QuestieCompat.C_Timer
env.Questie = {Debug = noop, db = {profile = {trackerEnabled = true,
    trackerFontSizeQuest = 12, trackerFontSizeZone = 12, trackerFontSizeObjective = 12}, char = {}}}
local profile = env.Questie.db.profile
local known = {Id = 1, name = "Mapped", level = 10, zoneOrSort = 12, requiredSourceItems = {},
    Objectives = {{Index = 1, Type = "item", Description = "Token", Collected = 0, Needed = 8, Completed = false}},
    IsComplete = function(self) return self.complete or 0 end}
module("QuestiePlayer").currentQuestlog = {[1] = known}
module("QuestiePlayer").GetPlayerLevel = function() return playerLevel end
module("QuestieDB").HasQuestData = function(id) return id == 1 end
module("QuestieDB").QueryQuestSingle = function() end
local flags = {[11617] = 4, [8049] = 2052, [11172] = 0}
env.bit = bit or bit32 or {band = function(value, mask)
    assert(mask == 4)
    return math.floor(value / 4) % 2 * 4
end}
module("QuestieDB").QueryItemSingle = function(id, field)
    if id == 999 then return end -- Native-only item absent from QuestieDB.
    if field == "class" then return id == 25 and 2 or 12 end
    if field == "flags" then return flags[id] end
end
local cache = {[2] = {objectives = {{type = "item", text = "Crystal", raw_text = "Crystal: 0/8",
    numFulfilled = 0, numRequired = 8, raw_finished = false}}}}
module("QuestLogCache").questLog_DO_NOT_MODIFY = cache
module("QuestieLib").GetQuestTypeSuffix = function() return known.suffix or "" end
module("QuestieLib").GetFullObjectiveText = function(text) return text end
setmetatable(module("l10n"), {__call = function(_, text) return text end})
run(read("Modules/Tracker/TrackerData.lua"))
run(read("Modules/Tracker/TrackerUtils.lua"))
module("QuestieLib").AddonPath = "Interface/AddOns/Questie-335/"
run(read("Modules/Tracker/QuestFocusButton.lua"))
env.QuestFocusButton = module("QuestFocusButton")
env.TrackerData, env.TrackerUtils = module("TrackerData"), module("TrackerUtils")
local tracker = module("QuestieTracker")
env.QuestieTracker = tracker
tracker.started = true
env.TrackerHeaderFrame, env.TrackerQuestFrame = {Update = noop}, {Update = noop}
env.TrackerBaseFrame = {Update = function()
    layouts = layouts + 1
    if failLayout then failLayout = false; error("interrupted layout") end
end}
env.TrackerVisibility = {IsHidden = function() return false end}
env.TrackerLinePool = {ResetLinesForChange = noop, ResetButtonsForChange = noop,
    HideAllStatusIcons = noop, RefreshHighlight = noop, GetLastLine = function() end}
env.TrackerQuestOrder = {GetSortedQuestIds = function(_, quests)
    assert(quests[1] == known and quests[2], "layout must use refreshed mapped and native records")
    return {}, {}
end}
env.TrackerAchievements = {GetTrackedIds = function() return {} end}
env.trackerMarginLeft, env.trackerMarginRight = 2, 2
env.lastTrackerUpdate, env.isFirstRun = 0, false
env.trackerBaseFrame = {IsShown = function() return false end}
env.QuestieCombatQueue = {Queue = function(_, fn) fn() end}
local retry
env.C_Timer.NewTimer = function(delay, callback)
    assert(not retry, "only one redraw timer may be pending")
    retry = {delay = delay, callback = callback, Cancel = function() retry = nil end}
    return retry
end
local function fireRetry()
    local timer = assert(retry)
    retry = nil
    clock = clock + timer.delay
    timer.callback()
end
local source = read("Modules/Tracker/QuestieTracker.lua")
run(assert(source:match("(local layoutRevision.-)\nfunction QuestieTracker:UpdateFormatting")))
local function check() clock = clock + 1; tracker:UpdateFromQuestLog() end
local function changes(fn, label)
    local before = layouts
    fn(); check()
    equal(layouts, before + 1, label)
    check()
    equal(layouts, before + 1, label .. " settles without a second layout")
end
indexReads = 0
check()
equal(indexReads, 0, "signature reuses mapped and native log indices")
equal(layouts, 1, "first check lays out")
for _ = 1, 8 do check() end
equal(layouts, 1, "unchanged log events skip row layout")
changes(function() known.Objectives[1].Collected = 1 end, "mapped progress")
changes(function() cache[2].objectives[1].numFulfilled = 1 end, "native progress")
changes(function() cache[1] = {objectives = {{text = "Token", numFulfilled = 2, numRequired = 8}}} end,
    "live cache progresses before database objective object")
changes(function() rows[3].title = "Loaded native title" end, "loading native title")
changes(function() rows[3].complete = 1 end, "native completion")
changes(function() known.suffix = "+" end, "quest tag")
changes(function() completionTexts[2] = "Return to the quest giver" end, "completion text")
changes(function() known.sourceItemId = 300; bags[300] = 1 end, "new usable item without a loot-message event")
local before = layouts
bags[300] = 2; check()
equal(layouts, before, "item count alone does not recreate buttons")
changes(function() itemReady = false end, "item availability")
changes(function() itemReady = true end, "item cache becomes usable")
changes(function() specialItem = "item:999:0"; bags[999] = 1 end, "native item absent from database")
changes(function() timers = {60} end, "quest timer starts after acceptance")
before = layouts
timers = {59}; check()
equal(layouts, before, "timer countdown does not recreate timer rows")
changes(function() timers = {} end, "timer stops")
changes(function() playerLevel = 81 end, "difficulty colors follow player level")
known.complete, known.isComplete = 1, true
local items, usableWhenComplete = env.TrackerUtils:GetQuestItemButtonState(known, 1)
equal(items[1], 300, "completed quest retains usable source item")
equal(usableWhenComplete, true, "completion item-button policy preserved")
check()

-- Explicit UI/achievement updates always lay out, even with unchanged quest data.
clock = clock + 1; before = layouts; tracker:Update()
equal(layouts, before + 1, "explicit UI request")
check(); equal(layouts, before + 1, "completed explicit layout is current")
tracker:Update() -- Throttled, but must invalidate the previous layout.
check(); equal(layouts, before + 2, "quest-log check recovers throttled UI request")
before = layouts
check(); tracker:Update()
equal(layouts, before + 1, "skipped check never throttles an explicit update")
tracker:Update(true)
equal(layouts, before + 2, "true still bypasses the legacy throttle")
combat = true; tracker:Update(true); check()
equal(layouts, before + 2, "forced request still respects combat lockdown")
combat = false; check()
equal(layouts, before + 3, "combat-deferred invalidation is retained")
profile.trackerEnabled = false; tracker:Update(true)
profile.trackerEnabled = true; check()
equal(layouts, before + 4, "hidden tracker cannot mark a layout current")
failLayout = true; known.name = "Changed"
clock = clock + 1
local ok = pcall(tracker.UpdateFromQuestLog, tracker)
equal(ok, false, "interrupted layout exposed by fixture")
before = layouts; check()
equal(layouts, before + 1, "failed layout retries with unchanged data")

local data = env.TrackerData
local revision = data.GetLayoutRevision(data.Refresh())
rows[4] = {title = "New custom quest", id = 3, level = 1}
assert(data.GetLayoutRevision(data.Refresh()) ~= revision, "acceptance changes membership revision")
revision = data.GetLayoutRevision(data.Refresh())
rows[4] = nil
assert(data.GetLayoutRevision(data.Refresh()) ~= revision, "abandonment changes membership revision")

local oldRefresh, oldLayouts = data.Refresh, layouts
env.TrackerVisibility.IsHidden = function() return true end
data.Refresh = function() error("hidden tracker scanned the quest log") end
check()
data.Refresh = oldRefresh
env.TrackerVisibility.IsHidden = function() return false end
check()
equal(layouts, oldLayouts + 1, "showing the tracker restores the layout")
check()
equal(layouts, oldLayouts + 1, "restored tracker skips unchanged events")

-- Reuse the rendered row while the structural redraw is held in combat.
do
    run(read("Modules/Tracker/TrackerObjectiveText.lua"))
    env.TrackerObjectiveText = module("TrackerObjectiveText")
    env.QuestLogCache, env.QuestieLib = module("QuestLogCache"), module("QuestieLib")
    env.QuestieLib.GetObjectiveDescription = function(_, obj) return obj.Description end
    env.QuestieLib.GetRGBForObjective = function() return "" end
    local objective = {Index = 1, Description = "Kobold Worker", Collected = 1, Needed = 8,
        NativeText = "Kobold Worker: 1/8", HasCounter = true}
    local live = {numFulfilled = 2, numRequired = 8}
    cache[15] = {objectives = {live, [3] = {numFulfilled = 4, numRequired = 5}}}
    local writes, text = 0
    local line = {Quest = {Id = 15}, Objective = objective, IsVisible = function() return true end,
        label = {GetText = function() return text end, SetText = function(_, value) writes, text = writes + 1, value end}}
    env.TrackerLinePool.UpdateObjectiveLines = function(callback)
        callback(line)
        callback({Objective = "objective"}) -- Achievement
        callback({}) -- Timer or completion text
        callback({Objective = {IsRequiredSourceItem = true}})
    end
    local before = layouts
    combat = true
    tracker.UpdateCombatProgress({[15] = {1}})
    assert(text:find("Kobold Worker: 2/8", 1, true))
    tracker.UpdateCombatProgress({[15] = {1}})
    equal(writes, 1, "unchanged text is left alone")
    live.numFulfilled = 3
    tracker.UpdateCombatProgress({[16] = {1}})
    equal(writes, 1, "another quest cannot update this row")
    tracker.UpdateCombatProgress({[15] = {1}})
    assert(text:find("3/8", 1, true))
    equal(objective.Collected, 1, "display does not mutate quest state")
    line.Objective = {NativeOnly = true, NativeIndex = 3, Index = 1, NativeText = "Token: 0/5", HasCounter = true}
    tracker.UpdateCombatProgress({[15] = {3}})
    assert(text:find("Token: 4/5", 1, true))
    line.IsVisible = function() return false end
    live.numFulfilled = 6
    line.Objective = objective
    tracker.UpdateCombatProgress({[15] = {1}})
    equal(writes, 3, "hidden labels are untouched")
    equal(layouts, before, "combat progress never lays out the tracker")
    combat = false
    cache[15] = nil
end

-- Real event coalescing must retain force priority and allow the next update to queue.
local queue, requests = {}, {}
env.QuestieCombatQueue.Queue = function(_, fn) queue[#queue + 1] = fn; return true end
-- No later event should be needed to recover a throttled request.
tracker:Update(true)
before = layouts
clock = clock + 0.05
tracker.QueueUpdate()
table.remove(queue, 1)()
assert(math.abs(retry.delay - 0.05) < 0.0001, "retry waits only for the remaining window")
tracker:UpdateFromQuestLog()
fireRetry()
equal(layouts, before + 1, "full redraw survives a later log check")
tracker:UpdateFromQuestLog()
fireRetry()
equal(layouts, before + 1, "log-only retry skips an unchanged layout")

tracker:Update(true)
tracker:UpdateFromQuestLog()
tracker:Update()
before = layouts
combat = true
fireRetry()
equal(layouts, before, "timer cannot draw in combat")
tracker.QueueUpdate("log")
equal(#queue, 1, "combat retry and log check merge")
combat = false
table.remove(queue, 1)()
equal(layouts, before + 1, "combat retry retains upgraded full redraw")

tracker:Update()
assert(retry)
tracker:Update(true)
equal(retry, nil, "forced layout cancels the retry")
tracker:Update()
tracker.QueueUpdate("force")
fireRetry()
equal(#queue, 1, "retry merges with a pending forced update")
equal(layouts, before + 2, "timer leaves the forced update to the queue")
table.remove(queue, 1)()
equal(layouts, before + 3, "queued force runs once")

local oldUpdate, oldCheck = tracker.Update, tracker.UpdateFromQuestLog
tracker.Update = function(_, force) requests[#requests + 1] = force and "forced" or "explicit" end
tracker.UpdateFromQuestLog = function() requests[#requests + 1] = "check" end
local queueUpdate = tracker.QueueUpdate
local enqueue = env.QuestieCombatQueue.Queue
env.QuestieCombatQueue.Queue = function() return false end
queueUpdate("force")
env.QuestieCombatQueue.Queue = enqueue
for _ = 1, 8 do queueUpdate("log") end
equal(#queue, 1, "rejected startup request leaves the slot free")
table.remove(queue, 1)()
equal(requests[1], "check", "rejected force does not leak")
queueUpdate("log")
for _ = 1, 8 do queueUpdate() end
queueUpdate("log")
equal(#queue, 1, "event and log requests share one slot")
table.remove(queue, 1)()
equal(requests[2], "explicit", "full refresh supersedes log checks")
queueUpdate()
queueUpdate("force")
queueUpdate("log")
queueUpdate()
equal(#queue, 1, "acceptance upgrades the pending slot")
table.remove(queue, 1)()
equal(requests[3], "forced", "forced update wins")
local record = tracker.Update
tracker.Update = function() queueUpdate("log") end
queueUpdate()
table.remove(queue, 1)()
tracker.Update = record
equal(#queue, 1, "refresh can queue a follow-up")
table.remove(queue, 1)()
equal(requests[4], "check", "queue resets for later log checks")

-- Execute the production display/CVar registrations with original 3.3.5 event names.
local events, delayed = {}, {}
env.Questie.RegisterEvent = function(_, name, fn) events[name] = fn end
env.C_Timer.After = function(_, fn) delayed[#delayed + 1] = fn end
local handlerSource = read("Modules/QuestieEventHandler.lua")
local geometry = "local trackerGeometryUpdateQueued = false\n"
    .. assert(handlerSource:match("(local function RefreshTrackerGeometry%(%).-\nend)"))
    .. "\n" .. assert(handlerSource:match('(Questie:RegisterEvent%("DISPLAY_SIZE_CHANGED".-)\n    Questie:RegisterEvent%("PLAYER_LEVEL_UP"'))
run(geometry)
events.CVAR_UPDATE("CVAR_UPDATE", "unrelatedSetting")
equal(#delayed, 0, "unrelated CVars do not lay out")
events.CVAR_UPDATE("CVAR_UPDATE", "UISCALE")
events.CVAR_UPDATE("CVAR_UPDATE", "useUiScale")
events.DISPLAY_SIZE_CHANGED()
equal(#delayed, 1, "scale/resolution event burst coalesces")
table.remove(delayed, 1)()
equal(#queue, 1, "geometry refresh waits in combat queue")
table.remove(queue, 1)()
equal(requests[#requests], "forced", "geometry refresh bypasses unchanged-data check")
equal(events.UI_SCALE_CHANGED, nil, "no unsupported native event")

do
    itemReady = false
    env.QuestieDB = module("QuestieDB")
    env.QuestieDB.requiredItemConditionQuestIds = {}
    env.GetItemInfo = noop
    env.GetCursorInfo = noop
    local regression, scans = false, 0
    env.QuestLogCache = {HasPendingItemRegression = function() return regression end}
    env._QuestEventHandler = {UpdateAllQuests = function(_, confirm)
        equal(confirm, regression, "preserve item regression checks")
        scans = scans + 1
    end}
    run(assert(source:match("(local pendingQuestLoot.-)\nfunction QuestieTracker:HasQuest")))
    run("local requiredItemConditionUpdatePending = false\n" .. assert(read("Modules/Quest/QuestEventHandler.lua")
        :match("(function _QuestEventHandler:BagUpdate%(%).-\nend)")))
    local function settle()
        env._QuestEventHandler:BagUpdate()
        equal(#delayed, 1, "loot and bag events share one timer")
        table.remove(delayed, 1)()
    end

    local q = {Id = 4005, sourceItemId = 11617, requiredSourceItems = {11172, 11617}, Objectives = {}}
    tracker:QuestItemLooted("item:11617", false)
    tracker:QuestItemLooted("item:25", true)
    equal(#delayed, 0, "ignore party loot and non-quest items")
    tracker:QuestItemLooted("item:11617", true)
    tracker:QuestItemLooted("item:8049", true)
    settle()
    equal(#queue, 0, "loot messages before bag contents")
    equal(#env.TrackerUtils:GetUsableQuestItemIds(q), 0, "missing container")
    bags[11617], bags[11172] = 1, 11
    settle()
    equal(#queue, 1, "late container queues a tracker update")
    local ids, complete = env.TrackerUtils:GetQuestItemButtonState(q, 1)
    assert(#ids == 1 and ids[1] == 11617 and complete, "deduplicate source container and exclude collection items")
    bags[8049] = 1
    regression = true
    settle()
    equal(scans, 2, "combined flags and pending regression share a scan")
    equal(#queue, 1, "both arrivals share one combat-safe redraw")
    table.remove(queue, 1)()
    regression = false
    settle()
    equal(scans, 2, "settled loot is consumed once")
    tracker:QuestItemLooted("item:11172", true)
    settle()
    equal(#queue, 0, "no button for ordinary quest loot")
    bags[11617] = nil
    equal(#env.TrackerUtils:GetUsableQuestItemIds(q), 0, "opened container no longer displayed")
    tracker:QuestItemLooted("item:11617", true)
    clock = clock + 6
    bags[11617] = 1
    settle()
    equal(#queue, 0, "stale loot request expires")
    tracker:QuestItemLooted("item:11617", true)
    table.remove(delayed, 1)()
    equal(#queue, 1, "loot chat after the bag event needs no further trigger")
    table.remove(queue, 1)()
end

tracker.Update, tracker.UpdateFromQuestLog = oldUpdate, oldCheck

-- The event fixture skips row creation. Reuse the full renderer fixture to observe
-- native frame resizes, header hit areas, and formatting without another redraw.
local renderer = read("tools/tests/test_tracker_objective_text.lua")
local marker = "    for _, enabled in ipairs({false, true, false, true}) do"
renderer = renderer:sub(1, assert(renderer:find(marker, 1, true)) - 1) .. [=[
    local writes, pass = {}, 1
    base.SetWidth = function(self, width)
        writes[#writes + 1] = {pass, width}
        methods.SetWidth(self, width)
    end
    local format = tracker.UpdateFormatting
    tracker.UpdateFormatting = function(self)
        pass = pass + 1
        return format(self)
    end
    tracker:Update(true)
    local previousByPass = {}
    for _, write in ipairs(writes) do
        local previous = previousByPass[write[1]]
        assert(not previous or write[2] > previous, "each pass resizes only for a wider row")
        previousByPass[write[1]] = write[2]
    end
    assert(#writes > 0 and #writes <= 4, "ordinary layout avoids repeated narrower frame resizes")

    -- A new draw may shrink, even after a wider layout filled the request cache.
    local oldWidth = base:GetWidth()
    title = "Q"
    quest.Objectives[1].Description, quest.Objectives[2].Description = "A", "B"
    tracker:Update(true)
    assert(base:GetWidth() < oldWidth, "new layout can shrink after shorter content")

    -- Both kinds of section headers must limit their hit areas to actual text.
    profile.TrackerWidth = 600
    setmetatable(loader:ImportModule("l10n"), {__call = function(_, text) return text end})
    env.GetTrackedAchievements = function() return 978 end
    env.GetNumTrackedAchievements = function() return 1 end
    env.GetAchievementInfo = function() return 978, "3000 Quests Completed", nil, nil, nil, nil, nil, "Complete 3000 quests" end
    env.GetAchievementNumCriteria = function() return 1 end
    env.GetAchievementCriteriaInfo = function() return "Quests completed", nil, false, 4, 3000, nil, nil, nil, "4/3000" end
    tracker:Update(true)
    equal(base:GetWidth(), 600, "manual width remains independent of row widths")
    local headers = 0
    for _, row in ipairs(rows) do
        if row.mode == "zone" then
            headers = headers + 1
            equal(row.expandZone:GetWidth(), row.label:GetUnboundedStringWidth(), "section click area follows its text")
            assert(row.expandZone:GetWidth() < row.label:GetWidth(), "empty header space is not clickable")
        end
    end
    equal(headers, 2, "quest zone and achievement headers are both exercised")

    profile.TrackerWidth = 0
    methods.GetWrappedWidth = methods.GetWidth
    loader:ImportModule("TrackerBaseFrame").isSizing = true
    profile.trackerWidthRatio = 0.2
    tracker:UpdateFormatting()
    equal(base:GetWidth(), 400, "auto sizing uses the current ratio without redrawing")
    profile.trackerWidthRatio = 0.15
    tracker:UpdateFormatting()
    equal(base:GetWidth(), 300, "formatting-only ratio reduction resets the width request")

    -- A new fixed size must also apply when content and its requested width stay the same.
    profile.TrackerWidth = 420
    tracker:UpdateFormatting()
    equal(base:GetWidth(), 420, "formatting applies a changed fixed width")
    profile.TrackerWidth = 350
    tracker:UpdateFormatting()
    equal(base:GetWidth(), 350, "formatting can shrink a fixed width")
    env.Questie.db.char.isTrackerExpanded = false
    tracker:UpdateFormatting()
    equal(base:GetWidth(), header:GetWidth() + profile.trackerFontSizeHeader + 10, "collapsed tracker keeps its header width")
    env.Questie.db.char.isTrackerExpanded = true
    profile.trackerHeaderEnabled = false
    loader:ImportModule("TrackerBaseFrame").isSizing = false
    profile.TrackerWidth = 200
    tracker:UpdateFormatting()
    equal(base:GetWidth(), 200, "headerless tracker preserves its fixed width")
    profile.TrackerWidth = 0
    loader:ImportModule("TrackerBaseFrame").isSizing = true
    tracker:UpdateFormatting()
    equal(base:GetWidth(), 300, "headerless tracker follows auto ratio sizing")

    local order = loader:ImportModule("TrackerQuestOrder")
    local sort = order.GetSortedQuestIds
    order.GetSortedQuestIds = function() error("collapsed tracker sorted quests") end
    profile.trackerHeaderEnabled = true
    env.Questie.db.char.isTrackerExpanded = false
    tracker:Update(true)
    equal(#rows, 0, "collapsed header skips quest and achievement rows")
    equal(base:GetWidth(), header:GetWidth() + profile.trackerFontSizeHeader + 10, "collapsed redraw fits header")
    order.GetSortedQuestIds = sort
    env.Questie.db.char.isTrackerExpanded = true
    tracker:Update(true)
    assert(#rows > 0, "expanding restores rows")
    env.Questie.db.char.isTrackerExpanded = false
    profile.trackerHeaderEnabled = false
    tracker:Update(true)
    assert(#rows > 0, "headerless layout still measures its rows")
end
]=]
if setfenv then setfenv(assert(loadstring(renderer, "tracker resize regression")), _G)()
else assert(load(renderer, "tracker resize regression", "t", _G))() end
print("PASS: tracker revisions/layout skipping, native/mapped progress, items, timers, explicit/forced updates, combat, queue priority, and 3.3.5 geometry events")
