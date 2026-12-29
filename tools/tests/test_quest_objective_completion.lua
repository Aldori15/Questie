-- Run from the addon directory with Lua 5.2+. Investigates #155 using the
-- production objective population/completion code and simulated map frames.
local tests = 0
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function setup(historical)
    local env = setmetatable({}, {__index = _G})
    env.bit = bit or bit32 or {band = function(value, mask)
        assert(mask == 2)
        return math.floor(value / 2) % 2 * 2
    end}
    local modules, frames, tooltips, jobs = {}, {}, {}, {}
    local active, ready = true, 0
    local function noop() end
    env.coroutine = setmetatable({running = function()
        local thread, main = coroutine.running()
        if not main then return thread end
    end}, {__index = coroutine})
    env.QuestieLoader = {
        CreateModule = function(_, name) modules[name] = modules[name] or {private = {}}; return modules[name] end,
        ImportModule = function(_, name) modules[name] = modules[name] or {private = {}}; return modules[name] end,
    }
    env.Questie = {db = {profile = {objectiveFilterDistance = 0}, char = {
        complete = {[12960] = historical}, AutoUntrackedQuests = {}}},
        Debug = noop, SendMessage = noop}
    env.QuestieCompat = {C_Timer = {After = noop}, GetQuestsCompleted = function() return {} end,
        HBD = {GetWorldCoordinatesFromZone = function(_, x, y) return x, y end},
        GetQuestLogIndexByID = function() if active then return 1 end end}
    local cache = {{type = "item", text = "Wicked Sun Brooch", raw_text = "Wicked Sun Brooch: 0/1",
        numFulfilled = 0, numRequired = 1, finished = false}}
    modules.QuestLogCache = {GetQuest = function() return {isComplete = ready, objectives = cache} end,
        GetQuestObjectives = function() return cache end}
    modules.QuestLogCache.TryGetQuest = function()
        if cache then return modules.QuestLogCache.GetQuest() end
    end
    modules.QuestieAnnounce = {ObjectiveChanged = noop}
    modules.QuestieCombatQueue = {Queue = function(_, fn) fn() end}
    modules.AvailableQuests = {RemoveQuest = function(_, callback) callback() end}
    modules.QuestieTracker = {Update = noop, RemoveQuest = noop}
    modules.TrackerUtils = {ClearTomTomTargetForQuest = noop}
    modules.AutoRoute = {ScheduleUpdate = noop}
    modules.CommsVisibility = {ScheduleSnapshot = noop}
    modules.QuestieIconVisibility = {IsEnabledAnywhere = function() return true end}
    modules.Phasing = {IsSpawnDataVisible = function() return true end}
    modules.ZoneDB = {GetUiMapIdByAreaId = function(_, zone) return zone end, GetDungeonLocation = function() end}
    modules.QuestieLib = {ColorWheel = function() return {} end, Euclid = function() return 0 end,
        GetFullObjectiveText = function(text) return text end}
    modules.ThreadLib = {ThreadCallbackInstant = function(fn, callback)
        jobs[#jobs + 1] = {thread = coroutine.create(fn), callback = callback}
    end}
    modules.QuestieTooltips = {lookupByKey = {},
        RegisterObjectiveTooltip = function(_, _, key) tooltips[key] = true end,
        RegisterQuestStartTooltip = noop}
    modules.QuestieFramePool = {UnloadFrame = function(_, frame) frames[frame] = nil end}
    local quest = {Id = 12960, sourceItemId = 0, Objectives = {},
        SpecialObjectives = {[42105] = {Id = 42105, Type = "item", Description = "Iron Dwarf Brooch"}},
        ObjectiveData = {{Id = 43272, Type = "item"}},
        Finisher = {Id = 28701, Type = "monster"}, IsComplete = function() return ready end}
    modules.QuestiePlayer = {currentQuestlog = {[12960] = quest}}
    modules.QuestieDB = {GetQuest = function() return quest end, IsPvPQuest = function() return false end,
        IsDungeonQuest = function() return false end,
        IsRaidQuest = function() return false end,
        QueryQuestSingle = function(_, field) if field == "objectives" then return {} end end,
        QueryItemSingle = function(id) if id > 0 then return tostring(id) end end,
        GetNPC = function() return {id = 28701, name = "Timothy Jones", spawns = {[4395] = {{40, 35}}}} end}
    modules.QuestieEvent = {IsEventQuest = function() return false end}
    modules.QuestieMap = {
        FindClosestStarter = function() return {} end, IsLootedObjectSpawn = function() return false end,
        DrawWorldIcon = function(_, data)
            local map, mini = {data = data}, {data = data, miniMapIcon = true}
            frames[map], frames[mini] = data, data
            return map, mini
        end,
        ForQuestFrames = function(_, _, callback)
            for frame in pairs(frames) do if callback(frame) then return true end end
            return false
        end,
        UnloadQuestFrames = function()
            for frame in pairs(frames) do frames[frame] = nil end
            for _, objective in pairs(quest.Objectives) do objective.AlreadySpawned = {} end
            for _, objective in pairs(quest.SpecialObjectives) do objective.AlreadySpawned = {} end
        end,
    }
    assert(loadfile("Modules/Quest/QuestieQuest.lua", "t", env))()
    assert(loadfile("Modules/Quest/Lifecycle/QuestLifecycle.lua", "t", env))()
    local questModule = modules.QuestieQuest
    questModule.private.objectiveSpawnListCallTable = {item = function(id)
        return {{Id = 1, ItemId = id, Name = "Item source", TooltipKey = "m_1",
            Spawns = {[394] = {{50, 50}}}, GetIconScale = function() return 1 end}}
    end, monster = function(id)
        return {{Id = id, Name = "Flight NPC", TooltipKey = "m_" .. id,
            Spawns = {[394] = {{60, 60}}}, GetIconScale = function() return 1 end}}
    end}
    local function runJobs()
        while #jobs > 0 do
            local job = table.remove(jobs, 1)
            local ok, message = coroutine.resume(job.thread)
            assert(ok, message)
            if coroutine.status(job.thread) == "dead" then job.callback(true)
            else jobs[#jobs + 1] = job end
        end
    end
    local function count(kind)
        local value = 0
        for _, data in pairs(frames) do if data.Type == kind then value = value + 1 end end
        return value
    end
    questModule:PopulateQuestLogInfo(quest)
    return {quest = quest, module = questModule, modules = modules, env = env, tooltips = tooltips, jobs = jobs,
        runJobs = runJobs, count = count,
        setObjectives = function(values) cache = values end,
        setReady = function(value) ready = value end,
        finish = function(inferred)
            ready = inferred and 0 or 1
            cache[1].finished, cache[1].numFulfilled = true, 1
            questModule:SetObjectivesDirty(12960)
            questModule:UpdateQuest(12960)
        end,
        setTravel = function(status)
            ready, cache = status, {}
            quest.Objectives, quest.ObjectiveData = {}, {}
            quest.SpecialObjectives = {{Optional = true, Type = "monster", Id = 20235,
                Description = "Speak with Gryphoneer Windbellow", AlreadySpawned = {}}}
        end,
        remove = function() active = false; modules.QuestiePlayer.currentQuestlog[12960] = nil end}
end

do
    local s = setup(false)
    s.modules.QuestieLib.GetFullObjectiveText = function(text)
        return text:match("^(.*): %d+/%d+$")
    end
    local objective = s.quest.Objectives[1]
    s.setObjectives({{type = "item", text = "Wicked Sun Brooch", raw_text = "Collect Wicked Sun Brooch: 0/1"}})
    s.module:SetObjectivesDirty(s.quest.Id)
    objective:Update()
    equal(objective.FullDescription, "Collect Wicked Sun Brooch", "mapped objective keeps native wording")
    equal(objective.HasCounter, true, "mapped objective detects its native counter")
    s.setObjectives({{type = "event", text = "Use the brooch", raw_text = "Use the brooch."}})
    s.module:SetObjectivesDirty(s.quest.Id)
    objective:Update()
    equal(objective.FullDescription, "Use the brooch.", "counter-free instruction retains its punctuation")
    equal(objective.HasCounter, false, "counter-free instruction is flagged for display")
    tests = tests + 1
end

do
    local s = setup(false)
    local guide = {RealObjectiveIndex = 1, Completed = true}
    s.quest.SpecialObjectives = {guide}
    s.setObjectives({})
    s.quest.Objectives = {}
    s.module:PopulateQuestLogInfo(s.quest)
    equal(guide.Completed, false, "a linked guide clears completion if the client row is missing")

    s.quest.Objectives[1] = {Completed = true}
    guide:Update()
    equal(guide.Completed, true, "a linked guide follows the objective when it returns")

    s.quest.Objectives = {}
    guide:Update()
    equal(guide.Completed, false, "resetting the objective clears the guide's completion again")
    tests = tests + 1
end

for _, history in ipairs({false, true}) do
    local s = setup(history)
    s.module:UpdateObjectiveNotes(s.quest); s.runJobs()
    equal(s.count("item"), 4, "both objective and ingredient locations drawn")
    s.finish(); s.runJobs()
    equal(s.count("item"), 0, "ready quest removes all ingredient/objective icons")
    equal(s.count("complete"), 2, "ready quest draws turn-in location despite history")
    equal(s.quest.WasComplete, true, "completion handled")
    equal(s.tooltips.m_1, true, "objective tooltips retained until turn-in")
    tests = tests + 1
end

for _, inferred in ipairs({false, true}) do
    local s, cleanups, broadcasts = setup(false), 0, 0
    local map = s.modules.QuestieMap
    local unload = map.UnloadQuestFrames
    map.UnloadQuestFrames = function(self, id, _, _, _, localOnly)
        assert(localOnly, "completion must preserve party objectives")
        cleanups = cleanups + 1
        unload(self, id)
    end
    s.env.Questie.SendMessage = function(_, message)
        if message == "QC_ID_BROADCAST_QUEST_UPDATE" then broadcasts = broadcasts + 1 end
    end
    s.finish(inferred)
    s.finish(inferred)
    s.runJobs()
    s.finish(inferred)
    s.runJobs()
    equal(cleanups, 1, "repeated completion shares one cleanup")
    equal(broadcasts, 3, "every completion still broadcasts")
    equal(s.count("complete"), 2, "one turn-in pair survives repeated completion")
    tests = tests + 1
end

do
    local s = setup(false)
    s.finish(true)
    table.remove(s.jobs, 1).callback(false)
    equal(s.quest.WasComplete, nil, "failed cleanup clears completion")
    equal(s.quest.isComplete, nil, "failed cleanup clears inferred readiness")
    s.finish(true)
    s.runJobs()
    equal(s.count("complete"), 2, "failed cleanup can retry")
    tests = tests + 1
end

do
    local s = setup(false)
    s.module:UpdateObjectiveNotes(s.quest)
    s.runJobs()
    local objective = s.quest.Objectives[1]
    local _, spawn = next(objective.AlreadySpawned)
    local map, mini = spawn.mapRefs[1], spawn.minimapRefs[1]
    map.data, mini.data = {}, {}
    s.modules.QuestieFramePool.UnloadFrame = function(_, frame)
        assert(frame ~= map and frame ~= mini, "stale spawn references must not release replacement pins")
    end
    s.setObjectives({{type = "item", text = "Wicked Sun Brooch", raw_text = "Wicked Sun Brooch: 1/1",
        numFulfilled = 1, numRequired = 1, finished = true}})
    s.module:SetObjectivesDirty(s.quest.Id)
    coroutine.wrap(function() s.module:PopulateObjective(s.quest, 1, objective) end)()
    equal(next(objective.AlreadySpawned), nil, "completed objective discards stale references")
    tests = tests + 1
end

-- Old native and inferred completion callbacks cannot finish a new incomplete acceptance.
for _, inferred in ipairs({false, true}) do
    local s = setup(false)
    s.modules.AvailableQuests.CalculateAndDrawAll = function() end
    s.finish(inferred)
    s.modules.QuestLifecycle:AbandonQuest(s.quest.Id)
    s.setReady(0)
    s.setObjectives({{type = "item", text = "Wicked Sun Brooch", raw_text = "Wicked Sun Brooch: 0/1",
        numFulfilled = 0, numRequired = 1, finished = false}})
    s.modules.QuestLifecycle:AcceptQuest(s.quest.Id)
    s.runJobs()
    equal(s.count("complete"), 0, "old completion cannot finish a new acceptance, inferred " .. tostring(inferred))
    equal(s.count("item"), 4, "new acceptance retains objective icons")
    tests = tests + 1
end

-- A reset pending before abandonment must not redraw the subsequent acceptance as well.
do
    local s = setup(false)
    s.finish(); s.runJobs()
    s.setReady(0)
    s.setObjectives({{type = "item", text = "Wicked Sun Brooch", raw_text = "Wicked Sun Brooch: 0/1",
        numFulfilled = 0, numRequired = 1, finished = false}})
    local callbacks, redraws = {}, 0
    s.modules.AvailableQuests.CalculateAndDrawAll = function() end
    s.modules.AvailableQuests.RemoveQuest = function(_, callback) callbacks[#callbacks + 1] = callback end
    s.module:SetObjectivesDirty(s.quest.Id)
    s.module:UpdateQuest(s.quest.Id)
    s.modules.QuestLifecycle:AbandonQuest(s.quest.Id)
    s.modules.QuestLifecycle:AcceptQuest(s.quest.Id)
    local populate = s.module.PopulateObjectiveNotes
    s.module.PopulateObjectiveNotes = function(self, quest) redraws = redraws + 1; populate(self, quest) end
    for _, callback in ipairs(callbacks) do
        s.modules.QuestieMap:UnloadQuestFrames(s.quest.Id)
        callback()
    end
    s.runJobs()
    equal(redraws, 1, "only the new acceptance redraws after a deferred reset")
    equal(s.count("complete"), 0, "deferred reset cannot finish the new incomplete acceptance")
    tests = tests + 1
end

-- SmoothReset must discard derived completion before rebuilding source-item objectives.
for _, change in ipairs({"present", "removed", "cache-missing"}) do
    local s = setup(false)
    local tick, stopped, updates = nil, false, 0
    local queuedDraws, clears = 1, 0
    s.quest.WasComplete, s.quest.isComplete, s.quest.sourceItemId = true, true, 12345
    s.quest.SpecialObjectives = {}
    s.modules.QuestiePlayer.currentQuestlog[999] = 999 -- Native-only entries need no derived-state reset.
    s.setObjectives({})
    s.env.GetItemCount = function() return 0 end
    s.modules.QuestieDB.QueryItemSingle = function(_, field) if field == "name" then return "Source item" end end
    s.modules.QuestLogCache.TestGameCache = function() return true end
    s.modules.QuestieMap.GetDrawQueueSize = function() return queuedDraws end
    s.modules.QuestieDBMIntegration.ClearAll = function() end
    s.modules.QuestieMenu.OnLogin = function() end
    s.modules.QuestieProfessions.Update = function() end
    s.modules.QuestieReputation.Update = function() end
    s.modules.AvailableQuests.CalculateAndDrawAll = function(callback)
        if change ~= "present" then
            if change == "removed" then s.remove() end
            s.setObjectives(nil)
        end
        if callback then callback(true) end
    end
    s.env.QuestieCompat.C_Timer.NewTicker = function(_, callback)
        tick = callback
        return {Cancel = function() stopped = true end}
    end
    s.module.ClearAllNotes = function() clears = clears + 1 end
    s.module.ClearAllToolTips = function() end
    s.module.GetAllQuestIdsNoObjectives = function()
        equal(s.quest.WasComplete, nil, "redraw clears derived completed state before rebuilding")
        equal(s.quest.isComplete, nil, "redraw clears derived completion override before rebuilding")
        s.modules.QuestiePlayer.currentQuestlog = {[s.quest.Id] = s.quest}
    end
    s.module.UpdateQuest = function()
        updates = updates + 1
        equal(s.quest.Objectives[1].Id, 12345, "redraw reconstructs the missing source-item objective")
    end
    s.module:SmoothReset()
    for _ = 1, 3 do tick(); s.runJobs() end
    equal(clears, 0, "redraw waits for queued pins before clearing notes")
    queuedDraws = 0
    for _ = 1, 30 do
        if stopped then break end
        tick(); s.runJobs()
    end
    equal(stopped, true, "full redraw finishes")
    equal(updates, change == "present" and 1 or 0, "full redraw skips unavailable quests: " .. change)
    tests = tests + 1
end

-- Group progress must be sent while cached, before deferred cleanup can outlive a quick turn-in.
for _, inferred in ipairs({false, true}) do
    local s, broadcasts = setup(false), 0
    s.env.Questie.SendMessage = function(_, message, questId)
        if message == "QC_ID_BROADCAST_QUEST_UPDATE" then
            assert(s.modules.QuestLogCache.GetQuestObjectives(questId), "broadcast read removed quest objectives")
            broadcasts = broadcasts + 1
        end
    end
    s.finish(inferred)
    equal(broadcasts, 1, "completion broadcasts before pending cleanup, inferred " .. tostring(inferred))
    assert(#s.jobs > 0, "completion cleanup is still pending")
    s.remove(); s.setObjectives(nil)
    s.runJobs()
    equal(broadcasts, 1, "late cleanup does not broadcast after turn-in")
    equal(s.count("complete"), 0, "late cleanup does not restore removed turn-in icons")
    tests = tests + 1
end

-- Removing required items reopens the quest and restores its objective icons.
do
    local s = setup(false)
    s.finish(); s.runJobs()
    s.setReady(0)
    s.modules.QuestieDB.QueryQuestSingle = function() return {} end
    s.modules.QuestieDB.QueryItemSingle = function(id) if id > 0 then return tostring(id) end end
    s.modules.AvailableQuests.CalculateAndDrawAll = function() end
    s.setObjectives({{type = "item", text = "Wicked Sun Brooch", raw_text = "Wicked Sun Brooch: 0/1",
        numFulfilled = 0, numRequired = 1, finished = false}})
    local finishReset
    s.modules.AvailableQuests.RemoveQuest = function(_, callback)
        s.modules.QuestieMap:UnloadQuestFrames(s.quest.Id)
        finishReset = callback
    end
    s.module:SetObjectivesDirty(s.quest.Id)
    s.module:UpdateQuest(s.quest.Id)
    assert(finishReset, "required item loss queues a reset")
    finishReset(); s.runJobs()
    equal(s.quest.WasComplete, nil, "required item loss clears completion state")
    equal(s.quest.isComplete, nil, "required item loss clears completion override")
    equal(s.count("complete"), 0, "required item loss removes turn-in icons")
    equal(s.count("item"), 4, "required item loss restores objective and ingredient icons")
    tests = tests + 1
end

-- Item consumption can reset a quest before turn-in removes it during deferred cleanup.
do
    local s = setup(false)
    s.finish(); s.runJobs()
    s.setReady(0)
    s.setObjectives({{type = "item", text = "Wicked Sun Brooch", raw_text = "Wicked Sun Brooch: 0/1",
        numFulfilled = 0, numRequired = 1, finished = false}})
    s.modules.QuestieDB.QueryQuestSingle = function() return {} end
    local finishReset
    s.modules.AvailableQuests.RemoveQuest = function(_, callback) finishReset = callback end
    s.module:SetObjectivesDirty(s.quest.Id)
    s.module:UpdateQuest(s.quest.Id)
    assert(finishReset, "item consumption queues a reset before turn-in")
    s.remove(); s.setObjectives(nil)
    local cacheReads, redraws, broadcasts, refreshes = 0, 0, 0, 0
    s.modules.QuestLogCache.GetQuest = function() cacheReads = cacheReads + 1 end
    s.modules.QuestLogCache.GetQuestObjectives = function() cacheReads = cacheReads + 1 end
    s.module.PopulateObjectiveNotes = function() redraws = redraws + 1 end
    s.env.Questie.SendMessage = function(_, message)
        if message == "QC_ID_BROADCAST_QUEST_UPDATE" then broadcasts = broadcasts + 1 end
    end
    s.modules.AvailableQuests.CalculateAndDrawAll = function() refreshes = refreshes + 1 end
    finishReset(); s.runJobs()
    equal(cacheReads, 0, "late reset cannot read the removed quest cache")
    equal(redraws, 0, "late reset cannot redraw removed quest objectives")
    equal(broadcasts, 0, "late reset cannot broadcast removed quest progress")
    equal(refreshes, 0, "late reset leaves available quest refresh to turn-in")
    tests = tests + 1
end

-- Objective jobs queued before completion cannot restore ingredient icons afterwards.
do
    local s = setup(true)
    s.module:UpdateObjectiveNotes(s.quest)
    s.finish(); s.runJobs()
    equal(s.count("item"), 0, "late population cannot redraw completed ingredient")
    equal(s.count("complete"), 2, "late population preserves turn-in icons")
    tests = tests + 1
end

-- Redrawing a completed quest can repopulate special objectives without their own completion flags.
for _, inferred in ipairs({false, true}) do
    local s = setup(false)
    s.module:UpdateObjectiveNotes(s.quest); s.runJobs()
    s.finish(inferred); s.runJobs()
    equal(s.count("item"), 0, "completion clears the source pins")

    -- SmoothReset also repopulates special objectives through this same draw path.
    s.module:UpdateObjectiveNotes(s.quest); s.runJobs()
    local case = inferred and "inferred completion" or "native completion"
    equal(s.count("item"), 0, "source pins stay hidden after redrawing: " .. case)
    equal(s.count("complete"), 2, "the turn-in pins stay visible: " .. case)
    equal(s.tooltips.m_1, true, "redraw preserves objective tooltips: " .. case)
    tests = tests + 1
end

-- An asynchronous completion callback must not revive a rewarded/abandoned quest.
do
    local s = setup(true)
    s.module:UpdateObjectiveNotes(s.quest); s.runJobs()
    s.finish(); s.remove(); s.runJobs()
    equal(s.count("item"), 0, "removed quest objectives stay removed")
    equal(s.count("complete"), 0, "late cleanup does not revive removed finisher")
    tests = tests + 1
end

for _, kind in ipairs({"Dungeon", "Raid"}) do
    local s = setup(false)
    s.modules.QuestieDB["Is" .. kind .. "Quest"] = function() return true end
    s.env.Questie.ICON_TYPE_DUNGEONQUEST_COMPLETE = 26
    s.env.Questie.ICON_TYPE_RAIDQUEST_COMPLETE = 28
    local expected = kind == "Dungeon" and 26 or 28
    s.setTravel(1)
    s.module:UpdateQuest(s.quest.Id); s.runJobs()
    local found = s.modules.QuestieMap:ForQuestFrames(s.quest.Id, function(frame)
        return frame.data.Type == "complete" and frame.data.Icon == expected
    end)
    equal(found, true, kind .. " quest turn-in uses its dedicated marker")
end

-- Optional travel guidance stays useful while an objective-free quest is ready to turn in.
for _, status in ipairs({0, 1}) do
    local s = setup(false)
    s.setTravel(status)
    s.module:UpdateQuest(s.quest.Id); s.runJobs()
    equal(s.count("complete"), 2, "delivery finisher remains visible with travel guidance, status " .. status)
    equal(s.count("monster"), 2, "flight NPC remains visible with finisher, status " .. status)
    tests = tests + 1
end

do
    local s = setup(false)
    s.setTravel(0)
    s.module:UpdateQuest(s.quest.Id); s.runJobs()
    s.setTravel(1)
    s.module:UpdateQuest(s.quest.Id); s.runJobs()
    equal(s.count("complete"), 2, "completion transition leaves one finisher pair")
    equal(s.count("monster"), 2, "completion cleanup restores one optional flight hint pair")
    tests = tests + 1
end

do
    local s = setup(false)
    s.setTravel(1)
    local env, modules, quest = s.env, s.modules, s.quest
    local currentZone = 210
    modules.QuestiePlayer.GetCurrentZoneId = function() return currentZone end
    modules.Phasing.IsSpawnDataVisible = function(point) return not point.hidden end
    modules.QuestieDB.QueryNPCSingle = function(_, field)
        if field == "spawns" then return {[493] = {{36, 41}}} end
        return "Keeper Remulos"
    end
    env.QuestieCompat.HBDPins, env.QuestieCompat.C_Map = {}, {}
    env.QuestieCompat.HBD.GetPlayerWorldPosition = function() return 0, 0, 571 end
    env.QuestieCompat.HBD.GetWorldCoordinatesFromZone = function(_, x, y) return x, y, 571 end
    env.QuestieCompat.HBD.GetWorldDistance = function(_, _, _, _, x, y) return x + y end
    assert(loadfile("Modules/Map/QuestieMap.lua", "t", env))()
    local map = modules.QuestieMap
    local npc = {87.06, 77.02}
    local hint = quest.SpecialObjectives[1]
    hint.spawnList = {[30630] = {Name = "Lilliandra", Type = "monster",
        Spawns = {[210] = {npc}, [493] = {{1, 1}}, [139] = {{4, 4}}}}}
    local point, zone, name, id, kind, distance = map:GetNearestQuestSpawn(quest)
    equal(point[1], npc[1], "local departure wins over closer remote spawns")
    equal(zone, 210, "Icecrown waypoint")
    equal(name, "Lilliandra", "departure name")
    equal(id, 30630, "departure ID")
    equal(kind, "monster", "departure type")
    equal(distance, npc[1] / 100 + npc[2] / 100, "sort distance matches departure")
    local function target()
        local _, _, label = map:GetNearestQuestSpawn(quest)
        return label
    end
    currentZone = 493
    equal(target(), "Keeper Remulos", "local turn-in wins even with a closer travel hint")
    currentZone = 4395
    equal(target(), "Keeper Remulos", "unrelated zone")
    currentZone = nil
    equal(target(), "Keeper Remulos", "unknown zone")
    currentZone = 210
    npc.hidden = true
    equal(target(), "Keeper Remulos", "phased out departure")
    npc.hidden = false
    hint.Optional = nil
    equal(target(), "Keeper Remulos", "ordinary special objective")
    hint.Optional = true
    quest.ObjectiveData = {{Type = "item"}}
    equal(target(), "Keeper Remulos", "completed collection quest")
    quest.ObjectiveData = {}
    quest.HideIcons = true
    equal(target(), "Keeper Remulos", "hidden departure")
    quest.HideIcons = false
    quest.SpecialObjectives[2] = {Optional = true, Type = "object", spawnList = {
        [193053] = {Name = "Portal", Type = "object", Spawns = {[210] = {{20, 30}}}}}}
    equal(target(), "Portal", "closest local departure can be an object")
    tests = tests + 1
end

-- Finished bombing/collection quests keep normal cleanup; their takeoff helper
-- must not return after completion merely because travel guidance is optional.
do
    local s = setup(false)
    s.setTravel(1)
    s.quest.ObjectiveData = {{Type = "item", Id = 43272}}
    s.module:UpdateQuest(s.quest.Id); s.runJobs()
    equal(s.count("complete"), 2, "completed quest keeps its finisher")
    equal(s.count("monster"), 0, "completed source objectives do not restore a takeoff hint")
    tests = tests + 1
end

-- Queued helper redraws cannot revive abandoned quests or bypass hidden map notes.
for _, status in ipairs({0, 1}) do
    local s = setup(false)
    s.setTravel(status)
    s.module:UpdateQuest(s.quest.Id)
    s.modules.QuestieMap:UnloadQuestFrames(s.quest.Id)
    s.remove(); s.runJobs()
    equal(s.count("complete"), 0, "abandoned delivery finisher stays removed")
    equal(s.count("monster"), 0, "abandoned flight hint stays removed")
    local hidden = setup(false)
    hidden.setTravel(status)
    hidden.quest.HideIcons = true
    hidden.module:UpdateQuest(hidden.quest.Id); hidden.runJobs()
    equal(hidden.count("monster"), 0, "hidden flight hint is not redrawn")
    tests = tests + 1
end

-- Fishing guides belong to the real item objective, including after binary decoding.
for _, entry in ipairs({{1141, 12238, 148, 35.71, 44.68}, {1579, 6717, 148, 35.71, 44.68},
    {1580, 6718, 148, 50.7, 23.8}, {6607, 16967, 357, 62.6, 50.2},
    {9205, 13890, 357, 49, 11},
    {11665, 34864, 1519, 48.5, 67.9}, {11666, 34865, 3519, 51.9, 34.7},
    {11667, 34868, 3518, 62, 35}, {11668, 34866, 3521, 75.6, 82.9}, {11669, 34867, 3483, 39.4, 43},
    {13830, 45902, 3711, 48.2, 63.4, true}, {13832, 45903, 4560, 46, 68},
    {13833, 45905, 3537, 57.5, 33.2},
    {13834, 45904, 4197, 70, 36}, {13836, 45323, 4395, 67.43, 61.38}}) do
    local s = setup(false)
    local env, modules = s.env, s.modules
    local db = modules.QuestieDB
    local getNPC, isPvP = db.GetNPC, db.IsPvPQuest
    env._G, env.unpack, env.GetCVar = env, table.unpack, function() return "" end
    env.tremove = table.remove
    env.Questie.ICON_TYPE_NODE_FISH, env.Questie.Error = 20, error
    env.QuestieCompat.C_QuestLog = {IsOnQuest = function() return true end}
    env.QuestieCompat.HBDPins, env.QuestieCompat.C_Map = {}, {}
    env.QuestieCompat.HBD.GetPlayerWorldPosition = function() return 0, 0, 530 end
    env.QuestieCompat.HBD.GetWorldCoordinatesFromZone = function(_, x, y) return x, y, 530 end
    env.QuestieCompat.HBD.GetWorldDistance = function(_, _, x, y, a, b) return math.abs(a - x) + math.abs(b - y) end
    modules.QuestieLib.GetEffectiveQuestLevel = function() return 70, 70 end
    modules.ZoneDB.zoneIDs = {ICECROWN = 210}
    modules.QuestieCorrections = {hiddenQuests = {},
        triggerEndTooltipTargets = {}, questItemBlacklist = {}, questNPCBlacklist = {}}
    assert(loadfile("Database/QuestieDB.lua", "t", env))()
    assert(loadfile("Database/questDB.lua", "t", env))()
    assert(loadfile("Database/itemDB.lua", "t", env))()
    assert(loadfile("Modules/QuestieStream.lua", "t", env))()
    assert(loadfile("Database/compiler.lua", "t", env))()
    local questId, itemId, zone, x, y, sourceOnly = table.unpack(entry)
    local keys = db.questKeys
    local row = {[keys.name] = "Fishing daily", [keys.startedBy] = {}, [keys.finishedBy] = {},
        [keys.questLevel] = 70, [keys.requiredLevel] = 70, [keys.objectives] = {nil, nil, {{itemId}}}}
    local guide = {{{[zone] = {{x, y}}}, 20, "Fish here", 1}}
    local fishingIndex = 1
    if questId == 9205 then
        s.setObjectives({{type = "item", text = "Plated Armorfish", raw_text = "Plated Armorfish: 0/30",
            numFulfilled = 0, numRequired = 30, finished = false}})
    end
    if sourceOnly then
        row[keys.objectives], row[keys.requiredSourceItems] = nil, {itemId}
        guide[1][4], guide[1][5] = 0, {{"item", itemId}}
        s.setObjectives({{type = "event", text = "Discover the Ghostfish mystery", raw_text = "Discover the Ghostfish mystery",
            numFulfilled = 0, numRequired = 1, finished = false}})
    end
    local compiler = modules.DBCompiler
    local stream = modules.QuestieStreamLib:GetStream("raw")
    compiler.writers.extraobjectives(stream, guide)
    local encoded = stream:Save(); stream:finished()
    stream = modules.QuestieStreamLib:GetStream("raw"); stream:Load(encoded)
    row[keys.extraObjectives] = compiler.readers.extraobjectives(stream); stream:finished()
    db.QuestPointers = {[questId] = true}
    db.QueryQuestSingle = function(_, key) return row[keys[key]] end
    db.QueryQuest = function() return row end
    local itemRow = {[db.itemKeys.name] = "Quest fish"}
    db.QueryItem = function() return itemRow end
    if questId == 13833 then
        itemRow[db.itemKeys.objectDrops] = {194479}
        db.QueryObjectSingle = function(_, key) if key == "name" then return "Pool of Blood" end end
    end
    db.QueryNPCSingle = function(_, key)
        if key == "name" then return "Ordinary source" end
        if key == "spawns" then return {[4395] = {{40, 35}}} end
    end
    local parseQuest = db.GetQuest
    local parsed = assert(parseQuest(questId))
    local fishingData = sourceOnly and parsed.SpecialObjectives[itemId] or parsed.ObjectiveData[fishingIndex]
    if sourceOnly then
        equal(next(parsed.SpecialObjectives, itemId), nil, "required source item gets no duplicate fishing objective")
        equal(next(parsed.ObjectiveData), nil, "fishing helper does not invent an item or fixed completion objective")
    else
        equal(next(parsed.SpecialObjectives), nil, "linked fishing guide creates no duplicate special objective")
    end
    assert(fishingData.FallbackSpawnList, "binary guide is attached to existing item objective")
    local decoded = fishingData.FallbackSpawnList[1].Spawns[zone][1]
    assert(math.abs(decoded[1] - x) < 0.1 and math.abs(decoded[2] - y) < 0.1, "binary fishing coordinates keep normal precision")
    x, y = decoded[1], decoded[2]
    s.quest.ObjectiveData, s.quest.SpecialObjectives, s.quest.Objectives = parsed.ObjectiveData, parsed.SpecialObjectives, {}
    db.GetQuest, db.GetNPC, db.IsPvPQuest = function() return s.quest end, getNPC, isPvP
    assert(loadfile("Modules/Quest/QuestieQuestPrivates.lua", "t", env))()
    local map = modules.QuestieMap
    local draw, unload, closest = map.DrawWorldIcon, map.UnloadQuestFrames, map.FindClosestStarter
    assert(loadfile("Modules/Map/QuestieMap.lua", "t", env))()
    map.DrawWorldIcon, map.UnloadQuestFrames, map.FindClosestStarter = draw, unload, closest
    s.module:PopulateQuestLogInfo(s.quest)
    s.module:UpdateObjectiveNotes(s.quest); s.runJobs()
    equal(s.count("item"), 2, "one fishing location draws one map/minimap pair")
    if questId == 13833 then
        equal(s.tooltips.o_194479, true, "dynamic pool keeps its objective tooltip despite lacking fixed coordinates")
    end
    local objective = sourceOnly and s.quest.SpecialObjectives[itemId] or s.quest.Objectives[fishingIndex]
    local point, area = map:GetNearestSpawn(objective)
    equal(area, zone, "original item objective has fishing destination")
    equal(point[1], x, "original item objective preserves reviewed X coordinate")
    equal(point[2], y, "original item objective preserves reviewed Y coordinate")
    local questPoint, questArea = map:GetNearestQuestSpawn(s.quest)
    equal(questArea, zone, "quest-level navigation uses the same fishing location")
    equal(questPoint[1], x, "quest-level navigation agrees with objective navigation")
    local target
    env.TomTom = {AddWaypoint = function() end}
    env.QuestieCompat.TomTom_AddWaypoint = function(_, uiMap, tx, ty)
        target = {uiMap, tx, ty}; return 1
    end
    assert(loadfile("Modules/Tracker/TrackerWaypoints.lua", "t", env))()
    modules.TrackerWaypoints:SetTomTomTarget("Quest fish", area, point[1], point[2], s.quest.Id, objective.Index)
    equal(target[1], zone, "TomTom receives the fishing map")
    equal(target[2], x, "TomTom receives fishing X")
    equal(target[3], y, "TomTom receives fishing Y")
    local file = assert(io.open("Modules/FramePool/QuestieFrame.lua", "r"))
    local hiddenCheck = assert(file:read("*a"):gsub("\r\n", "\n"):match("function _QuestieFrame:ShouldBeHidden%(%).-\nend"))
    file:close()
    env._QuestieFrame, env.QuestieDB, env.QuestieIconVisibility = {}, db, modules.QuestieIconVisibility
    env.QuestieMap, env.QuestieQuest = map, s.module
    modules.QuestieIconVisibility.IsEnabled = function() return true end
    for _, name in ipairs({"IsRepeatable", "IsActiveEventQuest", "IsDungeonQuest", "IsRaidQuest"}) do
        db[name] = function() return false end
    end
    env.Questie.db.profile.enabled, env.Questie.db.profile.enableMapIcons = true, true
    assert(load(hiddenCheck, "@production-pin-visibility", "t", env))()
    local frame = {data = objective.AlreadySpawned[1].data}
    objective.HideIcons = true
    equal(env._QuestieFrame.ShouldBeHidden(frame), true, "hiding original item objective hides its fishing pins")
    objective.HideIcons = nil
    equal(env._QuestieFrame.ShouldBeHidden(frame), false, "showing original item objective restores fishing pins")
    itemRow[db.itemKeys.npcDrops] = {1}
    local actual = modules.QuestieQuest.private.objectiveSpawnListCallTable.item(itemId, objective, fishingData)
    assert(actual[1].Spawns ~= fishingData.FallbackSpawnList[1].Spawns,
        "normal mapped sources take precedence over fishing fallback")
    modules.QuestieCorrections.questItemBlacklist[itemId] = true
    equal(next(modules.QuestieQuest.private.objectiveSpawnListCallTable.item(itemId, objective, fishingData)), nil,
        "fallback never bypasses an item blacklist")
    modules.QuestieCorrections.questItemBlacklist[itemId] = nil
    s.finish(); s.runJobs()
    equal(s.count("item"), 0, "completion removes fishing guidance")
    for _, icon in ipairs(sourceOnly and {} or {20, 3}) do
        db.private.questCache[questId] = nil
        row[keys.extraObjectives][1][2] = icon
        row[keys.extraObjectives][1][4] = icon == 20 and 0 or 1
        local ordinary = parseQuest(questId)
        assert(ordinary.SpecialObjectives[1] and not ordinary.ObjectiveData[1].FallbackSpawnList,
            "unlinked fishing guides and other linked helper types retain ordinary special objectives")
    end
    if questId == 6607 then
        local fish = {{16967, 357}, {16970, 8}, {16968, 405}, {16969, 33}}
        row[keys.objectives], row[keys.extraObjectives] = {nil, nil, {}}, {}
        for index, location in ipairs(fish) do
            row[keys.objectives][3][index] = {location[1]}
            row[keys.extraObjectives][index] = {{[location[2]] = {{50, 50}}}, 20, "Fish here", index}
        end
        db.private.questCache[questId] = nil
        local multiple = parseQuest(questId)
        for index, location in ipairs(fish) do
            equal(multiple.ObjectiveData[index].Id, location[1], "multiple-fish objective keeps its item ID")
            assert(multiple.ObjectiveData[index].FallbackSpawnList[1].Spawns[location[2]],
                "each fish gets only its own fishing zone")
        end
        equal(next(multiple.SpecialObjectives), nil, "multiple fish create no duplicate helpers")
    end
    tests = tests + 1
end

-- Real ThreadLib unloads on one tick and calls back on the next. Both requests
-- must share one finisher batch, including while its frames are still queued.
for _, status in ipairs({0, 1}) do
    local s, tickers = setup(false), {}
    s.setTravel(status)
    s.quest.SpecialObjectives = {}
    s.env.Questie.Error = error
    s.env.QuestieCompat.C_Timer.NewTicker = function(_, callback)
        local ticker = {callback = callback, Cancel = function(self) self.cancelled = true end}
        tickers[#tickers + 1] = ticker
        return ticker
    end
    assert(loadfile("Modules/Libs/ThreadLib.lua", "t", s.env))()
    s.modules.AvailableQuests.RemoveQuest = function(_, callback)
        s.modules.ThreadLib.ThreadCallbackInstant(function()
            s.modules.QuestieMap:UnloadQuestFrames(s.quest.Id)
        end, callback)
    end
    local function tick()
        local count = #tickers
        for i = 1, count do if not tickers[i].cancelled then tickers[i].callback() end end
    end
    local function request()
        if status == 1 then s.module:UpdateQuest(s.quest.Id)
        else s.module:PopulateQuestLogInfo(s.quest) end
    end
    request(); request()
    tick(); tick()
    equal(s.count("complete"), 2, "overlapping finisher requests share one map/minimap pair, status " .. status)
    request(); tick(); tick()
    equal(s.count("complete"), 2, "normal refresh can replace previous finisher pair, status " .. status)
    tests = tests + 1
end

for _, case in ipairs({
    {frame = {data = {Id = 12960, Type = "complete"}}, skip = true}, -- queued, not loaded yet
    {frame = {data = {Id = 12960, Type = "complete"}, hidden = true, _loaded = true}, skip = true},
    {frame = {data = {Id = 12960, Type = "complete"}, _needsUnload = true}},
    {frame = {data = {Id = 999, Type = "complete"}}}, -- stale registry entry reused by another quest
    {frame = {data = {Id = 12960, Type = "item"}}},
    {frame = {}}, -- unloaded
}) do
    local s = setup(false)
    s.setReady(1)
    s.modules.QuestieMap.ForQuestFrames = function(_, _, callback) return callback(case.frame) end
    s.module:AddFinisher(s.quest)
    equal(s.count("complete"), case.skip and 0 or 2, "finisher guard respects ownership, queue and unload state")
    tests = tests + 1
end

do
    local s = setup(false)
    local profile = s.env.Questie.db.profile
    profile.trackerEnabled = true
    profile.hideUntrackedQuestsMapIcons = true
    profile.showUntrackedTurnInIcons = true
    local registered = 0
    s.modules.QuestieTooltips.RegisterQuestStartTooltip = function() registered = registered + 1 end
    equal(s.module:KeepsUntrackedTurnIn(s.quest.Id), false, "incomplete quest has no turn-in exception")
    s.setReady(1)
    equal(s.module:KeepsUntrackedTurnIn(s.quest.Id), true, "logged completed quest keeps its turn-in")
    s.module:AddToQuestLog(s.quest)
    s.runJobs()
    equal(s.count("complete"), 2, "reload draws completed untracked quest on both surfaces")
    equal(registered, 1, "reload registers the turn-in tooltip")
    profile.showUntrackedTurnInIcons = false
    s.module:AddFinisher(s.quest)
    equal(registered, 1, "disabled exception leaves the tooltip hidden")
    profile.showUntrackedTurnInIcons = true
    s.module:AddFinisher(s.quest)
    equal(s.count("complete"), 2, "restoring the tooltip reuses the existing pin pair")
    equal(registered, 2, "enabling the exception restores the tooltip")
    s.setReady(-1)
    s.quest.isComplete = true
    equal(s.module:KeepsUntrackedTurnIn(s.quest.Id), false, "failed quest rejects stale completion")
    tests = tests + 1
end

-- Nameless NPC/object finishers retain tooltips, duplicate cleanup, and both map paths.
for _, kind in ipairs({"monster", "object"}) do
    local s = setup(false)
    local mods = s.modules
    setmetatable(mods.l10n, {__call = function(_, text) return text == "Unknown" and "Inconnu" or text end})
    mods.QuestieTooltips.private = {}
    assert(loadfile("Modules/Tooltips/Tooltip.lua", "t", s.env))()
    local tips = mods.QuestieTooltips
    local key = (kind == "monster" and "m_" or "o_") .. "123"
    tips.lookupByKey[key] = {}
    tips.GetTooltip = function() return {"Existing quest", "Existing objective"} end
    local finisher = {id = 123, spawns = {[394] = {{40, 35}}}, waypoints = {[40] = {{{50, 50}, {55, 55}}}}}
    mods.QuestieDB.GetNPC, mods.QuestieDB.GetObject = function() return finisher end, function() return finisher end
    mods.ZoneDB.IsDungeonZone = function() return false end
    mods.QuestieMap.DrawWaypoints = function() end
    local drawnNames = {}
    local draw = mods.QuestieMap.DrawWorldIcon
    mods.QuestieMap.DrawWorldIcon = function(self, data, ...)
        drawnNames[#drawnNames + 1] = data.Name
        return draw(self, data, ...)
    end
    s.quest.Finisher = {Id = 123, Type = kind}
    s.setReady(1)
    s.module:AddFinisher(s.quest)
    local expected = "Inconnu (" .. key .. ")"
    equal(#drawnNames, 2, "nameless finisher draws static and waypoint-only locations")
    for _, name in ipairs(drawnNames) do equal(name, expected, "finisher icons share localized fallback") end
    equal(tips.lookupByKey[key][s.quest.Id .. " " .. expected .. " 123"].name, expected,
        "finisher tooltip uses the same fallback name")
    tests = tests + 1
end

-- Tooltip refreshes can retain an objective while asynchronous removal clears its cache.
for _, change in ipairs({"removed", "cache-missing", "present"}) do
    local s = setup(false)
    local objective = s.quest.Objectives[1]
    objective.isUpdated = false
    s.setObjectives({{type = "item", text = "Wicked Sun Brooch", raw_text = "Wicked Sun Brooch: 1/1",
        numFulfilled = 1, numRequired = 1, finished = true}})
    local reads = 0
    local get = s.modules.QuestLogCache.GetQuestObjectives
    s.modules.QuestLogCache.GetQuestObjectives = function(...)
        reads = reads + 1
        return get(...)
    end
    if change == "removed" then s.remove() end
    if change == "cache-missing" then s.setObjectives(nil) end
    objective:Update()
    equal(reads, change == "present" and 1 or 0, "objective refresh only reads a live cache: " .. change)
    equal(objective.Collected, change == "present" and 1 or 0, "stale refresh preserves progress: " .. change)
    equal(objective.Completed, change == "present", "live objective still updates completion: " .. change)
    tests = tests + 1
end

-- A missing source item is only synthesized when a valid empty leaderboard exists.
for _, missing in ipairs({true, false}) do
    local s = setup(false)
    s.quest.sourceItemId = 12345
    s.quest.Objectives, s.quest.ObjectiveData = {}, {}
    s.env.GetItemCount = function() return 0 end
    s.setObjectives({})
    if missing then s.setObjectives(nil) end
    local reads, get = 0, s.modules.QuestLogCache.GetQuestObjectives
    s.modules.QuestLogCache.GetQuestObjectives = function(...)
        reads = reads + 1
        return get(...)
    end
    local ok, message = pcall(function() s.module:CheckQuestSourceItem(s.quest.Id, true) end)
    assert(ok, "source-item refresh tolerates missing leaderboard: " .. tostring(message))
    equal(reads, missing and 0 or 1, "source-item refresh only reads a live cache")
    if missing then
        equal(next(s.quest.Objectives), nil, "missing cache cannot invent a source-item objective")
    else
        equal(s.quest.Objectives[1].Id, 12345, "valid empty leaderboard retains source-item guidance")
    end
    tests = tests + 1
end

-- Missing-source-item placeholders must render without requiring a live updater.
do
    local s = setup(false)
    local mods = s.modules
    s.quest.sourceItemId = 12345
    s.quest.Objectives, s.quest.ObjectiveData, s.quest.SpecialObjectives = {}, {}, {}
    s.env.GetItemCount = function() return 0 end
    s.setObjectives({})
    equal(s.module:CheckQuestSourceItem(s.quest.Id, true), false, "missing source item creates guidance")
    local objective = s.quest.Objectives[1]
    equal(objective.Update, nil, "production placeholder has no updater")
    s.env.QuestieCompat.IsInGroup = function() return false end
    s.env.UnitName = function() return "Player" end
    mods.QuestiePlayer.numberOfGroupMembers = 1
    mods.QuestiePlayer.GetPartyMemberByName = function() end
    mods.QuestieComms = {remotePlayerEnabled = {}}
    mods.QuestieDB.GetItemDroprate = function() end
    mods.QuestieLib.AddonPath = "Interface\\AddOns\\Questie-335\\"
    mods.QuestieLib.GetColoredQuestName = function() return "Quest name" end
    mods.QuestieLib.GetRGBForObjective = function() return "gold" end
    mods.QuestieLib.GetObjectiveDescription = function(_, value) return value.Description end
    mods.QuestieLib.SortQuestIDsByLevel = function(_, values)
        local ids = {}; for id in pairs(values) do ids[#ids + 1] = id end
        table.sort(ids); return ids
    end
    mods.QuestieTooltips.private = {}
    assert(loadfile("Modules/Tooltips/Tooltip.lua", "t", s.env))()
    s.module.RegisterObjectiveTooltips(s.quest)
    local tips = mods.QuestieTooltips
    for refresh = 1, 3 do
        local lines = tips:GetTooltip("m_1")
        equal(lines[1], "Quest name", "placeholder keeps quest title")
        equal(lines[2], "   gold12345: 0/1", "placeholder keeps item progress on refresh " .. refresh)
    end
    local updates = 0
    objective.Update = function(self) updates = updates + 1; self.Collected = 1 end
    equal(tips:GetTooltip("m_1")[2], "   gold12345: 1/1", "real objectives still refresh progress")
    equal(updates, 1, "real updater runs once per refresh")
    for _, flag in ipairs({"IsSourceItem", "IsRequiredSourceItem"}) do
        objective[flag] = true
        tips:GetTooltip("m_1")
        equal(updates, 1, flag .. " still bypasses updater")
        objective[flag] = nil
    end
    tests = tests + 1
end

-- Creature and object entry IDs can overlap without identifying the same item source.
for _, objectFirst in ipairs({false, true}) do
    local s = setup(false)
    s.env.Questie.ICON_TYPE_LOOT, s.env.Questie.ICON_TYPE_OBJECT = "loot", "object"
    s.env.Questie.db.profile.lootScale, s.env.Questie.db.profile.objectScale = 0.7, 0.9
    s.modules.QuestieCorrections = {questNPCBlacklist = {}}
    local creature = {Type = "monster", Id = 5}
    local object = {Type = "object", Id = 5}
    local sources = objectFirst and {object, creature, object} or {creature, object, creature}
    sources[4] = {Type = "monster", Id = 6}
    s.env.pairs = function(value)
        if value == sources then return ipairs(value) end
        return pairs(value)
    end
    s.modules.QuestieDB.GetItem = function() return {Id = 12345, Sources = sources} end
    s.modules.QuestieDB.QueryNPCSingle = function(id, field)
        if field == "name" then return "Creature " .. id end
        if field == "spawns" then return {[394] = {{10, 20}}} end
        if field == "waypoints" then return {[394] = {{{11, 21}, {12, 22}}}} end
        if field == "rank" then return 0 end
    end
    s.modules.QuestieDB.QueryObjectSingle = function(_, field)
        if field == "name" then return "Crate" end
        if field == "spawns" then return {[394] = {{80, 90}}} end
    end
    assert(loadfile("Modules/Quest/QuestieQuestPrivates.lua", "t", s.env))()
    local spawnList = s.module.private.objectiveSpawnListCallTable.item(12345, {Description = "Collect item"})
    local byTooltip, count = {}, 0
    for _, source in pairs(spawnList) do byTooltip[source.TooltipKey] = source; count = count + 1 end
    equal(count, 3, "same-kind duplicates merge while different kinds remain separate")
    assert(byTooltip.m_5 and byTooltip.o_5, "numeric ID collision lost an item source")
    equal(byTooltip.m_5.Name, "Creature 5", "creature retains name")
    equal(byTooltip.o_5.Name, "Crate", "object retains name")
    equal(byTooltip.m_5.Icon, "loot", "creature retains loot icon")
    equal(byTooltip.o_5.Icon, "object", "object retains object icon")
    equal(byTooltip.m_5.GetIconScale(), 0.7, "creature retains loot scale")
    equal(byTooltip.o_5.GetIconScale(), 0.9, "object retains object scale")
    equal(byTooltip.m_5.Spawns[394][1][1], 10, "creature coordinates stay separate")
    equal(byTooltip.o_5.Spawns[394][1][1], 80, "object coordinates stay separate")
    equal(#byTooltip.m_5.Spawns[394], objectFirst and 1 or 2, "creature duplicates still merge")
    equal(#byTooltip.o_5.Spawns[394], objectFirst and 2 or 1, "object duplicates still merge")
    equal(next(byTooltip.o_5.Waypoints), nil, "object cannot inherit creature patrols")
    assert(next(byTooltip.m_5.Waypoints), "creature retains patrols")
    equal(spawnList[5], objectFirst and byTooltip.o_5 or byTooltip.m_5, "first source retains numeric key")
    equal(spawnList[6], byTooltip.m_6, "uncontested source retains numeric lookup")
    for _, vendorFirst in ipairs({false, true}) do
        local vendor = {Type = "monster", Id = 5, Vendor = true}
        sources = vendorFirst and {vendor, creature} or {creature, vendor}
        table.insert(sources, objectFirst and 1 or #sources + 1, object)
        local combined = s.module.private.objectiveSpawnListCallTable.item(12345, {Description = "Buy or loot item"})
        local vendorSources = {}
        for _, source in pairs(combined) do vendorSources[source.TooltipKey] = source end
        equal(vendorSources.m_5.Hostile, false, "vendor overrides drop hostility in either source order")
        equal(vendorSources.o_5.Hostile, true, "vendor override cannot change colliding object's metadata")
    end
    tests = tests + 1
end

print("Quest objective completion regression tests passed (" .. tests .. " groups)")
