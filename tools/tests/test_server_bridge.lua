-- Run from the addon directory with Lua 5.2+; no client or server is required.
-- Exercise the production receiver and integrations with a simulated addon channel.
local tests = 0
local PROTOCOL = "23"
local FUTURE_PROTOCOL = tostring(tonumber(PROTOCOL) + 1)
local function wire(kind)
    return (kind or "") .. "~" .. PROTOCOL .. "~"
end
local CATALOG = string.rep("A", 64)
local function sharedRow(row)
    local kind, property = row:match("^([^:]+):([^:]+)")
    return kind == "E" or kind == "Q" or kind == "D"
        or (kind == "P" and property == "QUEST_RESETS")
end
local wireCapabilities = {
    "EVENTS", "VALUES", "SCOURGE", "QUELDANAS", "KALUAK", "HEARTBEAT",
    "QUESTPOOLS", "WINTERGRASP", "ICC", "RESETS", "PHASES", "PATROLS",
    "QUESTXP", "QUESTREP", "QUESTMONEY", "QUESTDISABLES", "QUESTGIVERS", "QUESTGIVERTEMPLATES", "QUESTCONDITIONS", "QUESTMINLEVELS",
}
local function encodeCaps(names)
    local mask = 0
    for name in names:gmatch("[^,]+") do
        local found = false
        for index, capability in ipairs(wireCapabilities) do
            if capability == name then mask = mask + 2 ^ (index - 1); found = true; break end
        end
        assert(found, "unknown fixture capability: " .. name)
    end
    return string.format("%08X", mask)
end

local function equal(actual, expected, context)
    assert(actual == expected, context .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function printed(s, prefix)
    for index = #s.prints, 1, -1 do
        if s.prints[index]:sub(1, #prefix) == prefix then return s.prints[index] end
    end
    return nil
end

local function setup()
    local env = setmetatable({}, {__index = _G})
    local modules, messages, states, prints, cleared = {}, {}, {}, {}, {}
    local now, frame, refreshes = 0, {}, 0
    env.bit = bit32
    local profile = {showEventQuests = true, showScourgeInvasionQuests = false, showSunsReachQuests = false}
    env.GetTime = function() return now end
    env.UnitName = function() return "Tester" end
    env.IsInInstance = function() return false, "none" end
    env.QuestieCompat = {addonName = "Questie-335"}
    env.GetAddOnMetadata = function(name, field)
        assert(name == "Questie-335" and field == "Version", "addon metadata lookup")
        return "9.9.4-335"
    end
    env.Questie = {db = {profile = profile}, Print = function(_, message) prints[#prints + 1] = message end}
    env.SlashCmdList = {}
    env.CreateFrame = function() return frame end
    frame.RegisterEvent = function() end
    frame.SetScript = function(_, name, callback) frame[name] = callback end
    env.SendAddonMessage = function(prefix, payload, distribution, target)
        messages[#messages + 1] = {prefix = prefix, payload = payload, distribution = distribution, target = target}
    end
    env.QuestieLoader = {
        CreateModule = function(_, name) modules[name] = modules[name] or {}; return modules[name] end,
        ImportModule = function(_, name) modules[name] = modules[name] or {}; return modules[name] end,
    }
    modules.QuestieEvent = {
        GetServerQuestRegistrations = function() return {} end,
        IsServerQuestActive = function(id) return states[id] end,
        SetServerQuestStates = function(value)
            local changed = false
            for id, state in pairs(value) do if states[id] ~= state then changed = true end end
            for id in pairs(states) do if value[id] == nil then changed = true end end
            states = value
            return changed
        end,
        SetServerDarkmoonLocations = function() return false end,
        RefreshSeasonalVendors = function() end,
        RefreshAvailableQuests = function() refreshes = refreshes + 1 end,
    }
    modules.QuestieQuestBlacklist = {ScourgeInvasionQuests = {}}
    modules.QuestieDB = {QueryQuestSingle = function(id) return "Quest " .. id end}
    modules.AvailableQuests = {
        ClearUnavailableQuestForLiveTransition = function(id) cleared[id] = true end,
        InvalidateWintergraspSpawnVisibility = function() end,
    }
    assert(loadfile("Modules/Phasing.lua", "t", env))()
    assert(loadfile("Modules/Network/QuestieServerIntegrations.lua", "t", env))()
    assert(loadfile("Modules/Network/QuestieServer.lua", "t", env))()
    local server = modules.QuestieServer
    server:Initialize()
    local sequence, snapshotSequence = 0, nil
    local function receive(payload, sender, distribution)
        frame.OnEvent(frame, "CHAT_MSG_ADDON", "QSTSVR", payload, distribution or "WHISPER", sender or "Tester")
    end
    local function header(version)
        local requestedVersion, token = messages[#messages].payload:match("^[^~]+~(%d+)~([^~]+)~")
        return "~" .. (version or requestedVersion) .. "~" .. token .. "~" .. sequence
    end
    local function reply(rows, caps, sender, version, dropped, options)
        options = options or {}
        -- Keep logical callers readable while emitting current protocol metadata and
        -- complete live selections. Raw fixtures exercise malformed wire input.
        if not options.raw then
            local converted, activeCount, selectedCount = {}, 0, 0
            for _, row in ipairs(rows) do
                local metadata, id, active = row:match("^(E:(%d+):%d+:[01]):([01])$")
                if metadata then
                    if not options.reuse then converted[#converted + 1] = metadata end
                    if active == "1" then converted[#converted + 1] = "A:" .. id; activeCount = activeCount + 1 end
                else
                    metadata, id, active = row:match("^(Q:(%d+):%d+):([01])$")
                    if metadata then
                        if not options.reuse then converted[#converted + 1] = metadata end
                        if active == "1" then converted[#converted + 1] = "S:" .. id; selectedCount = selectedCount + 1 end
                    else
                        converted[#converted + 1] = row
                    end
                end
            end
            local enabled = "," .. caps .. ","
            if enabled:find(",EVENTS,", 1, true) then converted[#converted + 1] = "P:EVENT_COUNT:" .. activeCount end
            if enabled:find(",QUESTPOOLS,", 1, true) then converted[#converted + 1] = "P:POOL_COUNT:" .. selectedCount end
            rows = converted
        end
        local shared, private = {}, {}
        if not options.reuse then
            for _, row in ipairs(rows) do
                local target = sharedRow(row) and shared or private
                target[#target + 1] = row
            end
            rows = {}
            for _, list in ipairs({shared, private}) do
                for _, row in ipairs(list) do rows[#rows + 1] = row end
            end
        end
        sequence = sequence + 1
        snapshotSequence = sequence
        local batchHeader = header(version)
        receive("BEGIN" .. batchHeader .. "~" .. encodeCaps(caps) .. "~" .. #rows .. "~" .. #rows
            .. "~" .. (options.id or CATALOG) .. "~" .. (options.reuse and "R" or #shared), sender)
        for index, row in ipairs(rows) do
            if dropped ~= index then receive("PART" .. batchHeader .. "~" .. index .. "~" .. row, sender) end
        end
        if dropped ~= "END" then receive("END" .. batchHeader, sender) end
        return sequence
    end
    local function snapshot(active, finished, heartbeat)
        return reply({"E:63:0:0:" .. (active and "1" or "0"), "E:64:424:1:0", "P:KA_FINISHED:" .. finished},
            "EVENTS,KALUAK" .. (heartbeat and ",HEARTBEAT" or ""))
    end
    local function heartbeat(confirmed, sender)
        sequence = sequence + 1
        local payload = "ALIVE" .. header() .. "~" .. tostring(confirmed or snapshotSequence)
        receive(payload, sender)
        return payload
    end
    local function info(protocol, status, version, revision)
        local token = messages[#messages].payload:match("^[^~]+~%d+~([^~]+)~")
        receive("INFO~1~" .. token .. "~" .. (protocol or PROTOCOL) .. "~" .. (version or "0.1.0")
            .. "~" .. (revision or "abc1234") .. "~" .. (status or "READY"))
    end
    return {
        env = env, modules = modules, frame = frame,
        server = server, messages = messages, profile = profile, prints = prints, cleared = cleared,
        reply = reply, snapshot = snapshot, heartbeat = heartbeat, receive = receive, info = info,
        refreshes = function() return refreshes end,
        gate = function(id) return states[id] end,
        elapse = function(seconds) now = now + seconds end,
        advance = function(seconds) now = now + seconds; frame.OnUpdate(frame) end,
        refresh = function() modules.QuestieServerIntegrations:Refresh() end,
        event = function(name) frame.OnEvent(frame, name) end,
    }
end

local function availabilitySetup(s, drawStarters)
    local env, modules = s.env, s.modules
    local drawn, scheduled, queries = {}, {}, {}
    env.time, env.date = os.time, os.date
    env.bit = bit32
    env.UnitFactionGroup = function() return "Alliance" end
    env.GetRealmName = function() return "Test realm" end
    env.GetQuestGreenRange = function() return 100 end
    env.QuestieCompat.C_QuestLog = {IsOnQuest = function(id) return modules.QuestiePlayer.currentQuestlog[id] ~= nil end}
    env.QuestieCompat.GetQuestLogQuestIds = function()
        local ids = {}
        for id in pairs(modules.QuestiePlayer.currentQuestlog) do ids[id] = true end
        return ids
    end
    env.QuestieCompat.GetQuestResetTime = function() return 3600 end
    env.QuestieCompat.GetServerTime = function()
        return 1791302400, {year = 2026, month = 10, day = 6, hour = 12, weekday = 3}
    end
    env.Questie.db.char = {complete = {}, hidden = {}}
    env.Questie.LOWLEVEL_RANGE, env.Questie.LOWLEVEL_OFFSET = "range", "offset"
    env.Questie.db.profile.lowLevelStyle = "default"
    env.Questie.Debug = function() end
    modules.ZoneDB = {zoneIDs = {ICECROWN = 210}, GetDungeons = function() return {} end}
    modules.QuestiePlayer = {currentQuestlog = {}, GetPlayerLevel = function() return 80 end,
        HasRequiredRace = function() return true end}
    modules.QuestieQuest = {private = {}}
    modules.l10n = setmetatable({}, {__call = function(_, text) return text end})
    assert(loadfile("Database/QuestieDB.lua", "t", env))()
    local db = modules.QuestieDB
    db.questData, db.autoBlacklist = {}, {}
    db.QueryQuestSingle = function(id, field)
        if field == "name" then return db.questData[id] and ("Quest " .. id) end
        return queries[id] and queries[id][field]
    end
    db.GetQuest = function(id) return {Id = id, Starts = {}, tagInfoWasCached = true} end
    db.GetQuestStartInfo = function(id) return db.GetQuest(id) end
    db.IsDailyQuest = function(id) return id < 24000 end
    db.IsWeeklyQuest = function(id) return id >= 24000 end
    db.IsMonthlyQuest = function() return false end
    db.IsRepeatable, db.IsPvPQuest, db.IsDungeonQuest, db.IsRaidQuest = function() return false end,
        function() return false end, function() return false end, function() return false end
    db.IsLevelRequirementsFulfilled = function(id) return not (queries[id] and queries[id].tooHigh) end
    db.IsComplete = function() return 0 end
    db.IsTrivial = function() return false end
    db.IsAzerothCoreAvailabilityConditionFulfilled = function(_, id)
        return not (queries[id] and queries[id].blockedCondition)
    end
    db.private.CheckAchievementRequirements = function() return true end
    modules.DailyQuests = modules.DailyQuests or {}
    modules.DailyQuests.ShouldBeHidden = function() return false end
    modules.DailyQuests.IsAtDailyQuestLimit = function() return false end
    local corrections = modules.QuestieCorrections
    corrections.hiddenQuests = {}
    -- Initialize only the character caches used by production IsDoable.
    for _, fn in ipairs({db.IsDoable, db.IsDoableVerbose}) do
        for i = 1, 100 do
            local name = debug.getupvalue(fn, i)
            if not name then break end
            if name == "QuestieCorrectionshiddenQuests" then debug.setupvalue(fn, i, corrections.hiddenQuests) end
            if name == "Questiedbcharhidden" then debug.setupvalue(fn, i, env.Questie.db.char.hidden) end
        end
    end
    modules.QuestieEvent.IsEventQuest = function() return false end
    modules.QuestieQuestBlacklist.AQWarEffortQuests = {}
    modules.QuestieQuestBlacklist.SunsReachQuests = {}
    modules.QuestieLib.GetEffectiveQuestLevel = function() return 80, 1, 0 end
    modules.IsleOfQuelDanas = {GetHiddenQuests = function() return {} end}
    modules.QuestieIconVisibility = {IsEnabledAnywhere = function() return true end}
    modules.QuestieTooltips = {lookupKeysByQuestId = {}, RemoveAvailableQuest = function() end}
    modules.QuestieMap = {questIdFrames = {}, ForQuestFrames = function(_, id) return drawn[id] end,
        UnloadQuestFrames = function(_, id) drawn[id] = nil end}
    modules.ThreadLib = {
        Thread = function(fn, _, _, callback)
            scheduled[#scheduled + 1] = {fn = fn, callback = callback}
            return {}
        end,
        ThreadCallbackInstant = function(fn, callback) fn(); if callback then callback(true) end end,
    }
    assert(loadfile("Modules/Quest/AvailableQuests.lua", "t", env))()
    local available = modules.AvailableQuests
    if not drawStarters then available.DrawAvailableQuest = function(quest) drawn[quest.Id] = true end end
    local function calculate()
        available.CalculateAndDrawAll()
        while #scheduled > 0 do
            local task = table.remove(scheduled, 1)
            local co = coroutine.create(task.fn)
            repeat
                local ok, err = coroutine.resume(co)
                assert(ok, err)
            until coroutine.status(co) == "dead"
            task.callback(true)
        end
    end
    return available, db, queries, drawn, calculate
end

local function gates(s, first, second)
    equal(s.gate(24803), first, "24803 gate")
    equal(s.gate(24806), second, "24806 gate")
end

local function starterRendererSetup(spawnTables, starters)
    local state = setup()
    local available, db, _, frames, calculate = availabilitySetup(state, true)
    local mods, env = state.modules, state.env
    local npcs, quests, unloads = {}, {}, {}
    env.Questie.db.profile.spawnFilterDistance = 28
    mods.QuestiePlayer.GetCurrentZoneId = function() return 12 end
    mods.QuestieLib.GetSpawnDistance = function() return 100 end
    db.IsActiveEventQuest = function() return false end
    db.HasAzerothCoreLocationCondition = function() return false end
    db.IsAzerothCoreAvailabilityConditionFulfilledForSpawnZone = function() return true end
    for npcId, spawns in pairs(spawnTables) do
        npcs[npcId] = {id = npcId, name = "NPC " .. npcId, npcFlags = 2, spawns = spawns}
    end
    for questId, ids in pairs(starters) do
        quests[questId] = {Id = questId, Starts = {NPC = ids}, requiredLevel = 80, level = 80, tagInfoWasCached = true}
        db.questData[questId] = true
    end
    db.GetNPC = function(_, id) return npcs[id] end
    db.QueryNPCSingle = function(id, field) return npcs[id] and npcs[id][field] end
    db.GetQuest = function(id) return quests[id] end
    db.GetQuestStartInfo = db.GetQuest
    mods.QuestieTooltips.lookupByKey = {}
    mods.QuestieTooltips.RegisterQuestStartTooltip = function() end
    mods.QuestieMap.DrawWorldIcon = function(_, data, area, x, y)
        local frame = {data = data, area = area, x = x, y = y}
        frames[data.Id] = frames[data.Id] or {}
        table.insert(frames[data.Id], frame)
        return frame
    end
    mods.QuestieMap.ForQuestFrames = function(_, id, callback)
        for _, frame in ipairs(frames[id] or {}) do
            if callback(frame) then return true end
        end
        return false
    end
    mods.QuestieMap.UnloadQuestFrames = function(_, id)
        unloads[id] = (unloads[id] or 0) + 1
        frames[id] = nil
    end
    mods.QuestieMap.DrawWaypoints = function() end
    mods.QuestieMap.RefreshDynamicStarterLocations = function() end
    mods.QuestieMap.RefreshDynamicManualNotes = function() end
    mods.QuestieQuest.RefreshSpawnVisibility = function() end
    env.Questie.started = true
    return state, available, frames, calculate, unloads
end

local s = setup()
equal(s.messages[1].payload:sub(1, #wire("WATCH")), wire("WATCH"), "heartbeat protocol discovery")
gates(s, nil, nil)
s.snapshot(true, "0")
equal(s.server:HasCapability("KALUAK"), true, "Kalu'ak capability")
equal(s.server:IsKaluakDerbyFinished(), false, "no winner")
gates(s, true, false)
equal(s.server:IsEventActive(64), false, "pool event is not required")
s.snapshot(true, "1")
gates(s, false, true)
equal(s.cleared[24806], true, "winner transition clears observed unavailable quest")
s.snapshot(false, "1")
gates(s, false, false)
s.snapshot(true, "0")
gates(s, true, false)
equal(s.cleared[24803], true, "NPC recreation restores winner quest")
tests = tests + 1

s.snapshot(true, "?")
equal(s.server:IsKaluakDerbyFinished(), nil, "unloaded AI is unknown")
gates(s, nil, nil)
s.snapshot(false, "?")
gates(s, false, false)
s.reply({"E:63:0:0:1"}, "EVENTS")
gates(s, nil, nil)
s.reply({"P:KA_FINISHED:1"}, "KALUAK")
gates(s, nil, nil)
tests = tests + 1

s.snapshot(true, "1")
s.profile.showEventQuests = false
s.refresh()
gates(s, nil, nil)
s.profile.showEventQuests = true
s.refresh()
gates(s, false, true)
s.advance(31)
equal(s.server:IsKaluakDerbyFinished(), nil, "expired AI state")
gates(s, nil, nil)
s.advance(5)
equal(s.messages[#s.messages].payload:sub(1, #wire("WATCH")), wire("WATCH"), "fixed protocol survives an outage")
tests = tests + 1

s = setup()
s.snapshot(true, "0")
s.reply({"E:63:0:0:1", "P:KA_FINISHED:1"}, "EVENTS,KALUAK", "Imposter")
gates(s, true, false)
for _, badRows in ipairs({
    {"E:63:0:0:1", "P:KA_FINISHED:2"},
    {"E:63:0:0:1", "P:KA_FINISHED:"},
    {"E:63:0:0:1", "P:KA_FINISHED:0", "P:KA_FINISHED:1"},
    {"E:63:0:0:1"},
}) do
    s.reply(badRows, "EVENTS,KALUAK")
    gates(s, true, false)
end
s.reply({"E:63:0:0:1", "P:KA_FINISHED:1"}, "EVENTS,KALUAK", nil, "2")
gates(s, true, false)
tests = tests + 1

s = setup()
for _, version in ipairs({"0", "1", tostring(tonumber(PROTOCOL) - 1), FUTURE_PROTOCOL, "65535"}) do
    if version ~= PROTOCOL then
        s.reply({"E:63:0:0:1", "P:KA_FINISHED:1"}, "EVENTS,KALUAK", nil, version)
        equal(s.server:HasCapability("EVENTS"), false, "unsupported protocol rejected: " .. version)
        gates(s, nil, nil)
    end
end
s.advance(5)
equal(#s.messages, 1, "timeout does not downgrade")
s.advance(55)
equal(s.messages[2].payload:sub(1, #wire("WATCH")), wire("WATCH"), "retry retains current protocol")
s.snapshot(true, "1", true)
gates(s, false, true)
tests = tests + 1

s = setup()
s.snapshot(true, "0")
s.server:PrintStatus()
equal(printed(s, "[Server bridge] Kalu'ak"), "[Server bridge] Kalu'ak turn-ins 63: true; derby finished: false", "diagnostic")
s.snapshot(true, "1")
s.server:PrintStatus()
equal(printed(s, "[Server bridge] Kalu'ak"), "[Server bridge] Kalu'ak turn-ins 63: true; derby finished: true", "winner diagnostic")
tests = tests + 1

-- Idle renewal preserves the snapshot/token and avoids availability refreshes.
s = setup()
local firstSnapshot = s.snapshot(true, "0", true)
local firstToken = s.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
local refreshes = s.refreshes()
for _ = 1, 9 do
    s.advance(10)
    s.heartbeat()
    equal(s.server:HasCapability("HEARTBEAT"), true, "idle state stays fresh")
    gates(s, true, false)
end
for index = 2, #s.messages do
    equal(s.messages[index].payload, wire("ACK") .. firstToken .. "~" .. firstSnapshot, "lightweight lease renewal")
end
equal(s.refreshes(), refreshes, "heartbeats do not refresh quest icons")
s.server:PrintStatus()
equal(printed(s, "[Server bridge] Updates"), "[Server bridge] Updates this session: 1 snapshots, 9 heartbeats", "idle counters")
tests = tests + 1

-- A changed snapshot becomes the next renewal's baseline.
local changedSnapshot = s.snapshot(true, "1", true)
gates(s, false, true)
s.advance(10)
equal(s.messages[#s.messages].payload, wire("ACK") .. firstToken .. "~" .. changedSnapshot, "acknowledge latest state")
s.heartbeat()
gates(s, false, true)
tests = tests + 1

-- A heartbeat naming a missed snapshot requests a complete replacement.
s = setup()
s.snapshot(true, "0", true)
local originalRequest = s.messages[1].payload
s.advance(10)
s.heartbeat(999)
s.advance(1)
equal(s.messages[#s.messages].payload:sub(1, #wire("WATCH")), wire("WATCH"), "missed snapshot resync")
assert(s.messages[#s.messages].payload ~= originalRequest, "resync must rotate the token")
s.snapshot(true, "1", true)
gates(s, false, true)
tests = tests + 1

-- Wrong senders, tokens, versions, malformed values and replay cannot refresh state.
s = setup()
s.snapshot(true, "0", true)
s.advance(10)
local token = s.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
s.receive(wire("ALIVE") .. token .. "~2~1", "Imposter")
s.receive("ALIVE~3~" .. token .. "~2~1")
s.receive(wire("ALIVE") .. "wrongtoken~2~1")
s.receive(wire("ALIVE") .. token .. "~2~bad")
s.receive(wire("ALIVE") .. token .. "~2~1~extra")
s.server:PrintStatus()
assert(printed(s, "[Server bridge] Live state"):find("Live state %(10s%)"), "invalid heartbeats must not refresh age")
local validHeartbeat = s.heartbeat()
s.advance(10)
s.receive(validHeartbeat)
s.server:PrintStatus()
local latestStatus = printed(s, "[Server bridge] Live state")
assert(latestStatus and latestStatus:find("Live state %(10s%)"), "replay must not reset snapshot age")
s.advance(21)
equal(s.server:HasCapability("HEARTBEAT"), false, "replay cannot prevent expiry")
gates(s, nil, nil)
tests = tests + 1

-- An expired or missing snapshot cannot be created/revived by ALIVE alone.
s = setup()
s.receive(wire("ALIVE") .. s.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~") .. "~1~1")
equal(s.server:HasCapability("HEARTBEAT"), false, "heartbeat before snapshot ignored")
s.snapshot(true, "0", true)
s.elapse(31)
s.heartbeat()
equal(s.server:HasCapability("HEARTBEAT"), false, "expired heartbeat rejected before frame update")
s.advance(0)
s.heartbeat()
equal(s.server:HasCapability("HEARTBEAT"), false, "expired snapshot stays expired")
gates(s, nil, nil)
s.snapshot(true, "1", true)
gates(s, false, true)
tests = tests + 1

-- Missing PART/END packets must recover rather than prolong stale availability.
for _, dropped in ipairs({1, "END"}) do
    s = setup()
    s.snapshot(true, "0", true)
    s.advance(10)
    s.reply({"E:63:0:0:1", "P:KA_FINISHED:1"}, "EVENTS,KALUAK,HEARTBEAT", nil, nil, dropped)
    s.heartbeat()
    gates(s, true, false)
    s.advance(6)
    s.heartbeat()
    s.advance(1)
    equal(s.messages[#s.messages].payload:sub(1, #wire("WATCH")), wire("WATCH"), "incomplete snapshot recovery")
    s.snapshot(true, "1", true)
    gates(s, false, true)
end
tests = tests + 1

-- A missing renewal reply (e.g. lost server subscription) recovers with WATCH.
s = setup()
s.snapshot(true, "0", true)
s.advance(20)
equal(s.messages[#s.messages].payload:sub(1, #wire("ACK")), wire("ACK"), "renewal request")
s.advance(5)
equal(s.messages[#s.messages].payload:sub(1, #wire("WATCH")), wire("WATCH"), "renewal timeout recovery")
s.snapshot(true, "1", true)
gates(s, false, true)
tests = tests + 1

-- New subscriptions require a full snapshot, not renewal of the old catalog.
s = setup()
s.snapshot(true, "0", true)
s.advance(10)
s.server:WatchWorldState(999)
s.advance(0)
assert(s.messages[#s.messages].payload:match(wire("^WATCH") .. "[^~]+~198,999~[0-9A-F]+$"), "changed subscriptions require WATCH")
s.reply({"W:198:0", "W:999:123"}, "VALUES,HEARTBEAT")
equal(s.server:GetWorldState(999), 123, "new subscription value")
tests = tests + 1

-- Unadvertised heartbeats are ignored; no module applies no overrides.
s = setup()
s.snapshot(true, "1")
equal(s.server:HasCapability("KALUAK"), true, "independent capability state")
s.heartbeat()
equal(s.server:HasCapability("HEARTBEAT"), false, "unadvertised keepalive ignored")
s.advance(20)
equal(s.messages[#s.messages].payload:sub(1, #wire("WATCH")), wire("WATCH"), "missing capability retains current protocol")
s = setup()
s.advance(5)
s.advance(55)
for _, message in ipairs(s.messages) do
    assert(message.payload:match(wire("^WATCH")), "no module must not renew or downgrade")
end
gates(s, nil, nil)
tests = tests + 1

-- Version metadata describes the handshake and cannot establish state freshness.
s = setup()
s.info()
equal(s.server:HasCapability("EVENTS"), false, "metadata does not create live state")
gates(s, nil, nil)
s.server:PrintStatus()
equal(s.prints[1], "[Server bridge] Client: Questie 9.9.4-335; protocol " .. PROTOCOL, "client version diagnostic")
equal(s.prints[2], "[Server bridge] Server: mod-questie-bridge 0.1.0; protocol " .. PROTOCOL .. "; AC revision abc1234 (last handshake 0s ago)", "server build diagnostic")
assert(printed(s, "[Server bridge] Waiting"), "metadata still awaits a complete snapshot")
s.snapshot(true, "0", true)
s.advance(10)
s.heartbeat()
s.server:PrintStatus()
assert(printed(s, "[Server bridge] Server:"):find("last handshake 10s ago", 1, true), "heartbeat does not refresh metadata age")
tests = tests + 1

do
    local function versions(revision, details)
        local state = setup()
        state.modules.QuestieDB.questSourceRevision = "d808764bbebe" .. string.rep("a", 28)
        local id = state.messages[1].payload:match("^WATCH~%d+~([^~]+)")
        state.receive("INFO~1~" .. id .. wire() .. "0.1.0~" .. revision .. "~READY" .. details)
        state.env.SlashCmdList.QUESTIESERVER("versions")
        equal(#state.messages, 1, "version report requires no new request")
        equal(state.server:HasCapability("HEARTBEAT"), false, "metadata alone cannot grant live state")
        return state
    end
    local details = "~2026-12-31~ACDB 335.16-dev"
    local state = versions("D808764BBEBE+", details)
    assert(printed(state, "[Server bridge] Quest DB source: d808764bbebe (same base revision)"))
    assert(printed(state, "[Server bridge] Server commit date: 2026-12-31 (local changes), World DB: ACDB 335.16-dev"))
    local other = versions("abcdef123456", details)
    assert(printed(other, "[Server bridge] Quest DB source: d808764bbebe (different revision"))
    other.snapshot(true, "0", true)
    equal(other.server:HasCapability("HEARTBEAT"), true, "different source commits do not block compatible snapshots")
    for _, revision in ipairs({"unknown", "d808", "custom-branch"}) do
        equal(printed(versions(revision, ""), "[Server bridge] Quest DB source:"),
            "[Server bridge] Quest DB source: d808764bbebe", "unknown server revision is not a mismatch")
    end
    for _, suffix in ipairs({"~bad~ACDB", "~unknown~bad|link", "~unknown~bad~field", "~unknown~" .. string.rep("x", 65)}) do
        assert(printed(versions("abc1234", suffix), "[Server bridge] Server version information unavailable"))
    end
    local offline = setup()
    offline.env.SlashCmdList.QUESTIESERVER("versions")
    assert(printed(offline, "[Server bridge] Quest DB source: unknown"))
    tests = tests + 1
end

-- A mismatch is explicit and blocks state until a compatible full connection.
s = setup()
s.info(FUTURE_PROTOCOL, "MISMATCH", "0.2.0", "def5678")
s.server:PrintStatus()
assert(printed(s, "[Server bridge] Last handshake:"):find("client requires " .. PROTOCOL .. ", server provides " .. FUTURE_PROTOCOL, 1, true), "mismatch diagnostic")
equal(s.server:HasCapability("EVENTS"), false, "mismatched connection has no state")
s.reply({"E:63:0:0:1", "P:KA_FINISHED:1"}, "EVENTS,KALUAK", nil, FUTURE_PROTOCOL)
gates(s, nil, nil)
s.advance(60)
equal(s.messages[#s.messages].payload:sub(1, #wire("WATCH")), wire("WATCH"), "mismatch does not downgrade")
s.info()
s.snapshot(true, "1", true)
gates(s, false, true)
tests = tests + 1

-- Disabled is distinguishable from a server that never answered.
s = setup()
s.info(PROTOCOL, "DISABLED")
s.server:PrintStatus()
assert(printed(s, "[Server bridge] Last handshake:"):find("disabled", 1, true), "disabled diagnostic")
gates(s, nil, nil)
s.advance(60)
s.info()
s.snapshot(true, "0", true)
gates(s, true, false)
tests = tests + 1

-- Sender/channel/token checks, bounds and status consistency protect diagnostics.
s = setup()
token = s.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
local metadata = "INFO~1~" .. token .. wire() .. "0.1.0~abc1234~READY"
s.receive(metadata, "Imposter")
s.receive(metadata, "Tester", "PARTY")
s.receive(wire("INFO~1~wrongtoken") .. "0.1.0~abc1234~READY")
s.receive("INFO~2~" .. token .. wire() .. "0.1.0~abc1234~READY")
s.info("0", "READY")
s.info("06", "READY")
s.info("65536", "MISMATCH")
s.info(PROTOCOL, "MISMATCH")
s.info(FUTURE_PROTOCOL, "READY")
s.info(FUTURE_PROTOCOL, "DISABLED")
s.info(PROTOCOL, "INVALID")
s.info(PROTOCOL, "READY", "bad|version")
s.info(PROTOCOL, "READY", "0.1.0", string.rep("a", 65))
s.server:PrintStatus()
equal(printed(s, "[Server bridge] Server version"), "[Server bridge] Server version information unavailable.", "invalid metadata rejected")
s.advance(5)
s.receive(metadata)
s.server:PrintStatus()
assert(printed(s, "[Server bridge] No bridge response"), "no response diagnostic")
equal(printed(s, "[Server bridge] Server version"), "[Server bridge] Server version information unavailable.", "timed-out metadata rejected")
tests = tests + 1

-- Duplicate/late metadata cannot replace the first handshake or stop live state.
s = setup()
s.info()
s.info(FUTURE_PROTOCOL, "MISMATCH", "9.0.0")
s.snapshot(true, "0", true)
s.info(PROTOCOL, "DISABLED")
s.server:PrintStatus()
assert(printed(s, "[Server bridge] Server:"):find("0.1.0; protocol " .. PROTOCOL, 1, true), "first metadata retained")
gates(s, true, false)
s.advance(20)
s.info(FUTURE_PROTOCOL, "MISMATCH")
gates(s, true, false)
s.heartbeat()
equal(s.server:HasCapability("HEARTBEAT"), true, "renewal metadata ignored")
tests = tests + 1

-- Metadata during recovery cannot revive an expired snapshot or count as an update.
s = setup()
s.info()
s.snapshot(true, "0", true)
s.advance(31)
s.info()
equal(s.server:HasCapability("HEARTBEAT"), false, "recovery metadata cannot revive state")
gates(s, nil, nil)
s.snapshot(true, "1", true)
s.server:PrintStatus()
equal(printed(s, "[Server bridge] Updates"), "[Server bridge] Updates this session: 2 snapshots, 0 heartbeats", "metadata not counted as state updates")
gates(s, false, true)
tests = tests + 1

-- READY permits bounded queueing; BEGIN starts a separate fixed assembly deadline.
do
    local state = setup()
    state.info()
    state.advance(29)
    equal(#state.messages, 1, "READY keeps the original WATCH pending beyond five seconds")
    equal(state.server:HasCapability("HEARTBEAT"), false, "READY does not establish authority while queued")
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    local header = wire() .. token .. "~1"
    state.receive("BEGIN" .. header .. "~00008020~2~2~" .. CATALOG .. "~2")
    state.receive("PART" .. header .. "~1~D:783")
    state.advance(3)
    equal(state.server:IsQuestDisabled(783), nil, "paced partial batch remains unpublished after the WATCH deadline")
    state.receive("PART" .. header .. "~2~D:784")
    state.receive("END" .. header)
    equal(state.server:IsQuestDisabled(783), true, "late BEGIN receives its full five-second assembly budget")
    equal(state.server:IsQuestDisabled(784), true, "paced batch publishes every row together")
    state.advance(0)
    equal(state.messages[#state.messages].payload, wire("ACK") .. token .. "~1",
        "delayed initial snapshot renews immediately before the original server lease expires")
    tests = tests + 1
end

do
    local state = setup()
    state.info()
    state.advance(29)
    state.info()
    state.elapse(2)
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    state.receive(wire("BEGIN") .. token .. "~1~00000020~0~0~" .. CATALOG .. "~0")
    state.receive(wire("END") .. token .. "~1")
    equal(state.server:HasCapability("HEARTBEAT"), false, "late BEGIN cannot revive expired WATCH before frame update")
    state.advance(0)
    state.reply({}, "HEARTBEAT")
    equal(state.server:HasCapability("HEARTBEAT"), false, "duplicate READY cannot extend the thirty-second WATCH bound")
    state.advance(29)
    equal(#state.messages, 2, "unanswered queued WATCH eventually retries without creating authority")
    tests = tests + 1
end

do
    local state = setup()
    state.reply({"D:783"}, "QUESTDISABLES,HEARTBEAT")
    local redraws = state.refreshes()
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    local header = wire() .. token .. "~100"
    state.receive("BEGIN" .. header .. "~00008020~2~2~" .. string.rep("B", 64) .. "~2")
    state.receive("PART" .. header .. "~1~D:784")
    state.advance(1)
    state.receive("PART" .. header .. "~2~D:785")
    state.advance(2)
    equal(state.server:IsQuestDisabled(783), true, "paced replacement retains previously accepted authority")
    equal(state.server:IsQuestDisabled(784), false, "paced parts do not publish new restrictions early")
    equal(state.refreshes(), redraws, "paced parts cause no redraws")
    state.receive("END" .. header)
    equal(state.server:IsQuestDisabled(783), false, "complete paced replacement removes old restriction")
    equal(state.server:IsQuestDisabled(785), true, "complete paced replacement publishes new restrictions")
    equal(state.refreshes(), redraws + 1, "complete paced replacement redraws once")
    state.advance(17)
    equal(state.messages[#state.messages].payload, wire("ACK") .. token .. "~100",
        "ACK names the latest completed paced snapshot")
    tests = tests + 1
end

do
    local state = setup()
    state.reply({"D:783"}, "QUESTDISABLES,HEARTBEAT")
    local redraws = state.refreshes()
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    local old, replacement = wire() .. token .. "~100", wire() .. token .. "~101"
    state.receive("BEGIN" .. old .. "~00008020~2~2~" .. string.rep("B", 64) .. "~2")
    state.receive("PART" .. old .. "~1~D:784")
    state.advance(1)
    state.receive("BEGIN" .. replacement .. "~00008020~2~2~" .. string.rep("C", 64) .. "~2")
    state.receive("PART" .. old .. "~2~D:785")
    state.receive("END" .. old)
    state.receive("PART" .. replacement .. "~1~D:786")
    state.advance(2)
    equal(state.server:IsQuestDisabled(783), true, "superseded partial batches leave accepted authority intact")
    equal(state.refreshes(), redraws, "delayed superseded packets cause no redraws")
    state.receive("PART" .. replacement .. "~2~D:787")
    state.receive("END" .. replacement)
    equal(state.server:IsQuestDisabled(784), false, "replacement cannot inherit superseded partial rows")
    equal(state.server:IsQuestDisabled(787), true, "newest completed batch becomes authoritative")
    equal(state.refreshes(), redraws + 1, "only newest completed batch redraws")
    state.advance(17)
    equal(state.messages[#state.messages].payload, wire("ACK") .. token .. "~101",
        "ACK cannot acknowledge a superseded partial snapshot")
    tests = tests + 1
end

do
    for _, lateInfo in ipairs({false, true}) do
        local state = setup()
        if not lateInfo then state.info() end
        local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
        local header = wire() .. token .. "~1"
        state.receive("BEGIN" .. header .. "~00008020~2~2~" .. CATALOG .. "~2")
        state.advance(4)
        state.receive("PART" .. header .. "~1~D:783")
        if lateInfo then state.info() end
        state.advance(1)
        state.receive("PART" .. header .. "~2~D:784")
        state.receive("END" .. header)
        equal(state.server:IsQuestDisabled(783), nil, "PART or late READY cannot extend a fixed assembly deadline")
    end
    tests = tests + 1
end

do
    local state = setup()
    state.reply({"D:783"}, "QUESTDISABLES,HEARTBEAT")
    state.advance(20)
    state.advance(4)
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    local header = wire() .. token .. "~100"
    state.receive("BEGIN" .. header .. "~00008020~2~2~" .. string.rep("B", 64) .. "~2")
    state.receive("PART" .. header .. "~1~D:784")
    state.advance(2)
    state.receive("PART" .. header .. "~2~D:785")
    state.receive("END" .. header)
    equal(state.server:IsQuestDisabled(783), false, "valid BEGIN replaces the pending ACK deadline with assembly deadline")
    equal(state.server:IsQuestDisabled(785), true, "paced renewal replacement survives the former ACK timeout")
    tests = tests + 1
end

do
    local state = setup()
    state.reply({"D:783"}, "QUESTDISABLES,HEARTBEAT")
    state.advance(20)
    local ack = state.messages[#state.messages].payload
    assert(ack:match(wire("^ACK")), "fresh connection renews normally")
    state.info()
    state.advance(5)
    assert(state.messages[#state.messages].payload:match(wire("^WATCH")), "INFO cannot extend an unanswered ACK")
    state.info()
    state.advance(5)
    equal(state.server:IsQuestDisabled(783), nil, "READY during recovery cannot extend existing thirty-second authority")
    tests = tests + 1
end

do
    local state = setup()
    state.reply({"E:23:374:0:1", "E:71:375:0:0", "E:4:374:1:0", "E:5:375:1:1", "E:3:376:1:0"}, "EVENTS,HEARTBEAT")
    equal(state.gate(7905), true, "Elwynn announcer available during setup")
    equal(state.gate(7926), false, "Mulgore announcer leaves when the Faire opens")
    tests = tests + 1
end

do
    local state = setup()
    local registrations, calls = {}, {}
    for id = 100001, 100100 do registrations[id] = {name = "Midsummer"} end
    for id = 100101, 100120 do registrations[id] = {name = "Winter Veil"} end
    for id = 100121, 100140 do registrations[id] = {name = "Lunar Festival"} end
    state.modules.QuestieEvent.GetServerQuestRegistrations = function() return registrations end
    local holidayActive = state.server.IsHolidayActive
    state.server.IsHolidayActive = function(self, id)
        calls[id] = (calls[id] or 0) + 1
        return holidayActive(self, id)
    end
    local rows = {"E:1:341:1:1", "E:2:141:1:0", "E:3:374:1:0", "E:4:375:1:1", "E:5:376:1:0"}
    for _ = 1, 2 do
        calls = {}
        state.reply(rows, "EVENTS,HEARTBEAT")
        for _, id in ipairs({341, 141, 327, 374, 375, 376}) do
            equal(calls[id], 1, "each holiday is looked up once per refresh, including false and nil")
        end
        equal(state.gate(100001), true, "many registrations share active holiday result")
        equal(state.gate(100101), false, "false holiday result remains an explicit restriction")
        equal(state.gate(100121), nil, "unreported holiday retains unknown state")
        equal(state.gate(7905), false, "Darkmoon helper reuses false holiday result")
        equal(state.gate(7926), true, "Darkmoon helper reuses true holiday result")
    end
    calls = {}
    state.reply({"E:1:341:1:0", "E:2:141:1:1", "E:3:374:1:1", "E:4:375:1:0", "E:5:376:1:0",
        "E:6:327:1:0"}, "EVENTS,HEARTBEAT")
    equal(state.gate(100001), false, "next snapshot replaces cached true holiday result")
    equal(state.gate(100101), true, "next snapshot replaces cached false holiday result")
    equal(state.gate(100121), false, "next snapshot replaces cached nil holiday result")
    equal(calls[374], 1, "Darkmoon 374 has no duplicate lookup during replacement")
    equal(calls[375], 1, "Darkmoon 375 has no duplicate lookup during replacement")
    calls = {}
    state.advance(31)
    equal(state.gate(100001), nil, "expiry removes holiday restrictions instead of retaining memoized false")
    equal(calls[341], 1, "expiry uses a new cache for unknown holiday result")
    state.reply(rows, "EVENTS,HEARTBEAT")
    equal(state.gate(100001), true, "reconnection restores current holiday result")
    calls = {}
    state.reply({}, "HEARTBEAT")
    equal(state.gate(100001), nil, "capability removal clears memoized active holiday result")
    equal(state.gate(100101), nil, "capability removal clears memoized inactive holiday result")
    equal(calls[141], 1, "capability removal caches unknown only within its refresh")
    tests = tests + 1
end

do
    local state = setup()
    local registrations = {
        [8827] = {name = "Winter Veil"},
        [8828] = {name = "Winter Veil"},
        [8744] = {name = "Winter Veil", eventId = 52},
        [8860] = {name = "Winter Veil", eventId = 6},
        [100001] = {name = "Winter Veil", startDate = "25/12", endDate = "2/1"},
    }

    state.modules.QuestieEvent.GetServerQuestRegistrations = function() return registrations end

    -- Winter Veil before Christmas.
    state.reply({"E:2:141:1:1", "E:52:0:0:0", "E:6:0:0:0"}, "EVENTS,HEARTBEAT")
    equal(state.gate(8827), true, "Winter's Presents is active")
    equal(state.gate(8828), true, "Winter's Presents is active")
    equal(state.gate(8744), false, "gifts remain inactive before Christmas")
    equal(state.gate(8860), false, "New Year remains inactive")
    equal(state.gate(100001), nil, "custom dates retain calendar fallback")

    -- Christmas gifts become available.
    state.reply({"E:2:141:1:1", "E:52:0:0:1", "E:6:0:0:0"}, "EVENTS,HEARTBEAT")
    equal(state.gate(8744), true, "Christmas event enables gifts")
    equal(state.gate(8860), false, "Christmas does not enable New Year")

    -- New Year begins.
    state.reply({"E:2:141:1:1", "E:52:0:0:1", "E:6:0:0:1"}, "EVENTS,HEARTBEAT")
    equal(state.gate(8860), true, "New Year event enables its quests")

    -- New Year ends while Winter Veil remains active.
    state.reply({"E:2:141:1:1", "E:52:0:0:1", "E:6:0:0:0"}, "EVENTS,HEARTBEAT")
    equal(state.gate(8860), false, "New Year ending removes its quests")

    -- All holiday events end.
    state.reply({"E:2:141:1:0", "E:52:0:0:0", "E:6:0:0:0"}, "EVENTS,HEARTBEAT")
    equal(state.gate(8827), false, "Winter Veil ending removes quests")
    equal(state.gate(8828), false, "Winter Veil ending removes quests")
    equal(state.gate(8744), false, "Christmas gifts are inactive")
    equal(state.gate(8860), false, "New Year is inactive")
    equal(state.gate(100001), false, "inactive holiday restricts custom dates")

    -- Specific event metadata is unavailable.
    state.reply({"E:2:141:1:1"}, "EVENTS,HEARTBEAT")
    equal(state.gate(8827), true, "parent holiday remains active")
    equal(state.gate(8744), nil, "unknown gift event retains fallback")
    equal(state.gate(8860), nil, "unknown New Year event retains fallback")

    -- Loss of server authority restores calendar fallback.
    state.reply({}, "HEARTBEAT")

    for id in pairs(registrations) do
        equal(state.gate(id), nil, "bridge loss restores calendar fallback")
    end

    tests = tests + 1
end

-- Pool membership is explicit; nonmembers stay unknown, not inactive.
s = setup()
s.reply({"Q:13830:5676:1", "Q:13832:5676:0", "Q:24579:5678:1"}, "QUESTPOOLS,HEARTBEAT")
equal(s.server:IsPooledQuestActive(13830), true, "selected daily")
equal(s.server:IsPooledQuestActive(13832), false, "inactive daily")
equal(s.server:IsPooledQuestActive(24579), true, "selected weekly")
equal(s.server:IsPooledQuestActive(99999), nil, "ordinary quest is not inferred inactive")
equal(s.server:GetQuestPoolId(13832), 5676, "membership")
equal(s.refreshes(), 1, "pool discovery refreshes availability without event changes")
s.reply({"Q:13830:5676:1", "Q:13832:5676:0", "Q:24579:5678:1"}, "QUESTPOOLS,HEARTBEAT")
equal(s.refreshes(), 1, "identical selection does not redraw icons")
equal(table.concat(s.server:GetPooledQuests(5676), ","), "13830,13832", "sorted pool members")
equal(#s.server:GetPooledQuests(999), 0, "unknown pool")
s.server:PrintStatus()
equal(printed(s, "[Server bridge] Quest pools:"),
    "[Server bridge] Quest pools: 2 pools, 3 quests, 2 selected, 0 unknown to Questie", "pool summary")
s.env.SlashCmdList.QUESTIESERVER("pool 5676")
assert(printed(s, "[Server bridge] Pool 5676: 13832 inactive"), "targeted pool diagnostic")
s.env.SlashCmdList.QUESTIESERVER("pool 0")
assert(printed(s, "[Server bridge] Usage:"), "invalid command rejected")
tests = tests + 1

-- Multiple selections and empty catalogs are valid; no one-per-pool assumption.
s.reply({"Q:13830:5676:1", "Q:13832:5676:1"}, "QUESTPOOLS,HEARTBEAT")
equal(s.refreshes(), 2, "pool rotation refreshes availability")
equal(s.server:IsPooledQuestActive(13832), true, "multi-selection pool")
s.reply({}, "QUESTPOOLS,HEARTBEAT")
equal(s.refreshes(), 3, "membership removal refreshes availability")
equal(#s.server:GetPooledQuests(), 0, "complete empty catalog")
equal(s.server:IsPooledQuestActive(13830), nil, "removed membership becomes unknown")
tests = tests + 1

-- Malformed/duplicate rows cannot partially replace a valid selection.
s = setup()
s.reply({"Q:13830:5676:1"}, "QUESTPOOLS,HEARTBEAT")
for _, rows in ipairs({
    {"Q:13830:5676:0", "Q:13830:5677:1"}, {"Q:0:5676:1"}, {"Q:13830:0:1"},
    {"Q:4294967296:5676:1"}, {"Q:13830:4294967296:1"}, {"Q:13830:5676:2"},
    {"Q:13830:5676:"}, {"Q:13830:5676:0:extra"},
}) do
    s.reply(rows, "QUESTPOOLS,HEARTBEAT")
    equal(s.server:IsPooledQuestActive(13830), true, "bad pool batch rejected atomically")
end
s.reply({"Q:13830:5676:0"}, "HEARTBEAT")
equal(s.server:IsPooledQuestActive(13830), true, "unadvertised pool data rejected")
s.reply({"Q:13830:5676:0"}, "QUESTPOOLS,HEARTBEAT", "Imposter")
equal(s.server:IsPooledQuestActive(13830), true, "wrong sender rejected")
tests = tests + 1

-- A larger catalog is discovered without a client-maintained membership list.
local rows = {}
for id = 1, 162 do rows[id] = "Q:" .. (100000 + id) .. ":10000:" .. (id == 162 and "1" or "0") end
s = setup()
s.reply(rows, "QUESTPOOLS,HEARTBEAT")
equal(#s.server:GetPooledQuests(), 162, "162 members accepted")
equal(s.server:IsPooledQuestActive(100162), true, "new member discovered")
s.modules.QuestieDB.QueryQuestSingle = function() return nil end
s.server:PrintStatus()
assert(printed(s, "[Server bridge] Quest pools:"):find("162 unknown to Questie", 1, true), "unknown data diagnosed")
s.env.SlashCmdList.QUESTIESERVER("pool 10000")
assert(printed(s, "[Server bridge] Pool 10000: 100162 selected - unknown to Questie"), "unknown quest safely displayed")
tests = tests + 1

-- Production availability, database checks and peer observations use live selection.
s = setup()
local available, db, queries, drawn, calculate = availabilitySetup(s)
for _, id in ipairs({13830, 13832, 24579, 24580, 999}) do db.questData[id] = true end
available.RemoveQuestsForToday(28742, {13830, 24579, 999})
equal(available.IsUnavailableForCurrentReset(13830), true, "preexisting daily observation")
equal(available.IsUnavailableForCurrentReset(24579), true, "preexisting weekly observation")
s.reply({"Q:13830:5676:1", "Q:13832:5676:0", "Q:24579:5678:1", "Q:24580:5678:0"}, "QUESTPOOLS,HEARTBEAT")
equal(available.IsUnavailableForCurrentReset(13830), false, "live daily overrides stale observation")
equal(available.IsUnavailableForCurrentReset(24579), false, "live weekly overrides stale observation")
equal(available.IsUnavailableForCurrentReset(999), true, "ordinary observation preserved")
equal(db.IsDoable(13832), false, "production IsDoable pool gate")
local explanation = db.IsDoableVerbose(24580, false, true, true)
assert(explanation:find("Not selected by server", 1, true), "verbose weekly gate")
calculate()
equal(drawn[13830], true, "selected daily drawn before NPC visit")
equal(drawn[24579], true, "selected weekly drawn")
equal(drawn[13832], nil, "inactive daily hidden")
equal(drawn[24580], nil, "inactive weekly hidden")
equal(drawn[999], nil, "unpooled observation still hides quest")
available.RemoveQuestsForToday(28742, {13830})
available.MergeUnavailableQuestSnapshot({daily = {{npcId = 28742, questIds = {13830}}}})
equal(drawn[13830], true, "peer inference cannot remove selected icon")
tests = tests + 1

-- Rotation removes old choices; selected state never bypasses personal requirements.
s.reply({"Q:13830:5676:0", "Q:13832:5676:1", "Q:24579:5678:0", "Q:24580:5678:1"}, "QUESTPOOLS,HEARTBEAT")
calculate()
equal(drawn[13830], nil, "old daily removed")
equal(drawn[13832], true, "new daily drawn")
equal(drawn[24579], nil, "old weekly removed")
equal(drawn[24580], true, "new weekly drawn")
s.env.Questie.db.char.complete[24580] = true
calculate()
equal(drawn[24580], nil, "completion preserved")
s.env.Questie.db.char.complete[24580] = nil
s.env.Questie.db.char.hidden[13832] = true
queries[24580] = {blockedCondition = true}
equal(db.IsDoable(13832), false, "selected pool cannot bypass manual hiding")
equal(db.IsDoable(24580), false, "selected pool cannot bypass character conditions")
calculate()
equal(drawn[13832], nil, "manual hiding preserved")
equal(drawn[24580], nil, "character conditions preserved")
s.env.Questie.db.char.hidden[13832] = nil
queries[13832] = {tooHigh = true}
available.ResetLevelRequirementCache()
calculate()
equal(drawn[13832], nil, "level requirements preserved")
tests = tests + 1

-- Expiry/capability removal restores observations without changing saved data.
queries[13832], queries[24580] = nil, nil
available.ResetLevelRequirementCache()
s.reply({"Q:13830:5676:1", "Q:24579:5678:1"}, "QUESTPOOLS,HEARTBEAT")
calculate()
equal(drawn[13830], true, "selected before expiry")
s.advance(31)
equal(s.server:IsPooledQuestActive(13830), nil, "expired selection unknown")
equal(available.IsUnavailableForCurrentReset(13830), true, "original daily fallback restored")
equal(available.IsUnavailableForCurrentReset(24579), true, "original weekly fallback restored")
calculate()
equal(drawn[13830], nil, "fallback map filter restored")
s.reply({"Q:13830:5676:1"}, "QUESTPOOLS,HEARTBEAT")
calculate()
equal(drawn[13830], true, "reconnection restores selection")
s.reply({}, "HEARTBEAT")
calculate()
equal(drawn[13830], nil, "disabled capability restores fallback")
tests = tests + 1

-- Accepted pooled quests remain doable and keep their child quests after rotation.
s = setup()
available, db, queries, drawn, calculate = availabilitySetup(s)
db.questData[12501], db.questData[12502] = true, true
queries[12501] = {childQuests = {12502}}
s.modules.QuestiePlayer.currentQuestlog[12501] = {}
s.reply({"Q:12501:386:0"}, "QUESTPOOLS,HEARTBEAT")
equal(db.IsDoable(12501), true, "accepted pooled quest remains doable")
local activeExplanation = db.IsDoableVerbose(12501, false, true, true)
assert(activeExplanation:find("Player is on quest", 1, true), "accepted quest remains active in Journey")
calculate()
equal(drawn[12502], true, "accepted parent still exposes child quest")
tests = tests + 1

-- Idle heartbeats preserve selection; dropped rotation requests a full replacement.
s = setup()
s.reply({"Q:13830:5676:1", "Q:13832:5676:0"}, "QUESTPOOLS,HEARTBEAT")
for _ = 1, 6 do s.advance(10); s.heartbeat() end
equal(s.server:IsPooledQuestActive(13830), true, "idle pool selection remains fresh")
s.reply({"Q:13830:5676:0", "Q:13832:5676:1"}, "QUESTPOOLS,HEARTBEAT", nil, nil, 2)
equal(s.server:IsPooledQuestActive(13830), true, "partial rotation never applied")
s.advance(6)
s.heartbeat()
s.advance(1)
assert(s.messages[#s.messages].payload:match(wire("^WATCH")), "missed rotation requests snapshot")
s.reply({"Q:13830:5676:0", "Q:13832:5676:1"}, "QUESTPOOLS,HEARTBEAT")
equal(s.server:IsPooledQuestActive(13832), true, "rotation recovered")
tests = tests + 1

-- Public battlefield state and explicit scripted gates are independent of direct pools.
s = setup()
s.reply({"P:WG_STATE:1:0:0", "R:13177:1", "R:13179:0", "R:13154:1", "R:13196:0"}, "WINTERGRASP,HEARTBEAT")
equal(s.server:GetWintergraspState().defender, 0, "Alliance controls Wintergrasp")
equal(s.server:GetWintergraspState().battle, false, "peace is not a blanket quest gate")
equal(s.server:IsWintergraspQuestActive(13177), true, "defending quest")
equal(s.server:GetQuestAvailabilityState(13179), false, "attacking quest hidden")
equal(s.server:GetQuestAvailabilityState(999), nil, "unreported quest remains unknown")
equal(table.concat(s.server:GetStateControlledQuests(), ","), "13154,13177,13179,13196", "sorted scripted catalog")
local state = s.server:GetWintergraspState()
state.defender = 1
equal(s.server:GetWintergraspState().defender, 0, "state API returns a copy")
s.env.SlashCmdList.QUESTIESERVER("wintergrasp")
assert(printed(s, "[Server bridge] Wintergrasp:"):find("defender Alliance; attacker Horde", 1, true), "faction diagnostic")
assert(printed(s, "[Server bridge] Wintergrasp quest 13179 inactive"), "scripted gate diagnostic")
tests = tests + 1

-- Battle start changes diagnostics, but identical quest gates do not redraw icons.
local refreshes = s.refreshes()
s.reply({"P:WG_STATE:1:1:0", "R:13177:1", "R:13179:0", "R:13154:1", "R:13196:0"}, "WINTERGRASP,HEARTBEAT")
equal(s.server:GetWintergraspState().battle, true, "battle started")
equal(s.refreshes(), refreshes, "battle flag alone does not redraw available quests")
s.reply({"P:WG_STATE:1:0:1", "R:13177:0", "R:13179:1", "R:13154:0", "R:13196:1"}, "WINTERGRASP,HEARTBEAT")
equal(s.refreshes(), refreshes + 1, "control change refreshes availability")
equal(s.server:GetQuestAvailabilityState(13196), true, "selected indirect attacking variant")
s.reply({"P:WG_STATE:0:0:1", "R:13177:0", "R:13179:1", "R:13154:0", "R:13196:1"}, "WINTERGRASP,HEARTBEAT")
equal(s.server:GetWintergraspState().enabled, false, "disabled battlefield is still initialized")
equal(s.server:GetQuestAvailabilityState(13196), true, "scripted gates do not invent an enabled requirement")
tests = tests + 1

-- Direct selections and faction gates combine; neither positive result overrides a negative.
s = setup()
s.reply({"P:WG_STATE:1:0:1", "R:13154:0", "R:13196:1", "Q:13154:385:1", "Q:13196:9000:0"},
    "WINTERGRASP,QUESTPOOLS,HEARTBEAT")
equal(s.server:IsPooledQuestActive(13154), true, "defending pool selection remains reported")
equal(s.server:GetQuestAvailabilityState(13154), false, "pool selection cannot bypass wrong role")
equal(s.server:GetQuestAvailabilityState(13196), false, "custom direct pool can also restrict attacking variant")
equal(#s.server:GetStateControlledQuests(), 2, "overlapping catalogs are deduplicated")
s.reply({"P:WG_STATE:1:0:1", "R:13154:0", "R:13196:1"}, "WINTERGRASP,HEARTBEAT")
equal(s.server:GetQuestAvailabilityState(13196), true, "Wintergrasp works with QuestPools disabled")
tests = tests + 1

-- Malformed state and gates cannot replace an earlier valid complete snapshot.
s = setup()
s.reply({"P:WG_STATE:1:0:0", "R:13177:1"}, "WINTERGRASP,HEARTBEAT")
for _, bad in ipairs({
    {"P:WG_STATE:1:0:2", "R:13177:0"}, {"P:WG_STATE:2:0:0"}, {"P:WG_STATE:1:2:0"},
    {"P:WG_STATE:?:0:?"}, {"P:WG_STATE:1:0:0:extra"}, {"P:WG_STATE:1:0:0", "P:WG_STATE:1:0:1"},
    {"P:WG_STATE:1:0:0", "R:13177:0", "R:13177:1"}, {"P:WG_STATE:1:0:0", "R:0:1"},
    {"P:WG_STATE:1:0:0", "R:4294967296:1"}, {"P:WG_STATE:1:0:0", "R:13177:2"},
    {"P:WG_STATE:1:0:0", "R:13177:1:extra"}, {"P:WG_STATE:?:?:?", "R:13177:0"}, {"R:13177:0"},
}) do
    s.reply(bad, "WINTERGRASP,HEARTBEAT")
    equal(s.server:GetQuestAvailabilityState(13177), true, "bad Wintergrasp batch rejected atomically")
end
s.reply({"P:WG_STATE:1:0:0", "R:13177:0"}, "HEARTBEAT")
equal(s.server:GetQuestAvailabilityState(13177), true, "Wintergrasp data without capability rejected")
s.reply({"P:WG_STATE:1:0:0", "R:13177:0"}, "WINTERGRASP,HEARTBEAT", "Imposter")
equal(s.server:GetQuestAvailabilityState(13177), true, "wrong sender rejected")
tests = tests + 1

-- Production map/Journey filtering overrides stale NPC observations and preserves personal restrictions.
s = setup()
available, db, queries, drawn, calculate = availabilitySetup(s)
for _, id in ipairs({13154, 13196, 13177, 13179}) do db.questData[id] = true end
available.RemoveQuestsForToday(31052, {13196})
s.reply({"P:WG_STATE:1:0:1", "R:13154:0", "R:13196:1", "R:13177:0", "R:13179:1"}, "WINTERGRASP,HEARTBEAT")
equal(available.IsUnavailableForCurrentReset(13196), false, "live attack variant overrides old NPC inference")
equal(db.IsDoable(13154), false, "wrong-role defending quest blocked")
assert(db.IsDoableVerbose(13154, false, true, true):find("Wintergrasp quest inactive", 1, true), "Journey reason")
calculate()
equal(drawn[13196], true, "indirect attack variant drawn before gossip")
equal(drawn[13154], nil, "wrong-role quest not drawn")
available.RemoveQuestsForToday(31052, {13196})
available.MergeUnavailableQuestSnapshot({daily = {{npcId = 31052, questIds = {13196}}}})
equal(drawn[13196], true, "comms cannot remove permitted attacking variant")
s.env.Questie.db.char.hidden[13196] = true
queries[13179] = {blockedCondition = true}
calculate()
equal(drawn[13196], nil, "manual visibility preserved")
equal(drawn[13179], nil, "personal conditions preserved")
s.env.Questie.db.char.hidden[13196], queries[13179] = nil, nil
s.env.Questie.db.char.complete[13196] = true
calculate()
equal(drawn[13196], nil, "completion preserved")
s.env.Questie.db.char.complete[13196] = nil
s.reply({"P:WG_STATE:1:0:0", "R:13154:1", "R:13196:0", "R:13177:1", "R:13179:0"}, "WINTERGRASP,HEARTBEAT")
calculate()
equal(drawn[13154], true, "control transition draws defending variant")
equal(drawn[13196], nil, "control transition removes attacking variant")
tests = tests + 1

-- Accepted quests survive control changes; disabled/unknown/expired reporting restores fallback.
s.modules.QuestiePlayer.currentQuestlog[13196] = {}
equal(db.IsDoable(13196), true, "accepted quest survives a control change")
assert(db.IsDoableVerbose(13196, false, true, true):find("Player is on quest", 1, true), "Journey retains accepted quest")
s.modules.QuestiePlayer.currentQuestlog[13196] = nil
s.reply({"P:WG_STATE:?:?:?"}, "WINTERGRASP,HEARTBEAT")
equal(s.server:GetWintergraspState().loaded, false, "uninitialized battlefield is explicit")
equal(s.server:GetQuestAvailabilityState(13196), nil, "uninitialized battlefield keeps fallback")
equal(available.IsUnavailableForCurrentReset(13196), true, "old inference restored")
s.reply({"P:WG_STATE:1:0:1", "R:13196:1"}, "WINTERGRASP,HEARTBEAT")
calculate()
equal(drawn[13196], true, "reconnection restores authoritative state")
for _ = 1, 4 do s.advance(10); s.heartbeat() end
equal(s.server:GetQuestAvailabilityState(13196), true, "idle heartbeats preserve Wintergrasp state")
s.advance(31)
equal(s.server:GetWintergraspState(), nil, "expired Wintergrasp state unavailable")
equal(available.IsUnavailableForCurrentReset(13196), true, "expiry restores old inference")
s.reply({"P:WG_STATE:1:0:1", "R:13196:1"}, "WINTERGRASP,HEARTBEAT")
s.reply({}, "HEARTBEAT")
equal(s.server:GetQuestAvailabilityState(13196), nil, "configuration removal restores fallback")
equal(available.IsUnavailableForCurrentReset(13196), true, "configuration removal retains observations")
tests = tests + 1

-- An incomplete control change cannot alter gates; heartbeat mismatch requests replacement.
s = setup()
s.reply({"P:WG_STATE:1:0:0", "R:13177:1", "R:13179:0"}, "WINTERGRASP,HEARTBEAT")
s.reply({"P:WG_STATE:1:0:1", "R:13177:0", "R:13179:1"}, "WINTERGRASP,HEARTBEAT", nil, nil, 3)
equal(s.server:GetWintergraspState().defender, 0, "partial control change not applied")
equal(s.server:GetQuestAvailabilityState(13177), true, "old complete gates retained")
s.advance(6)
s.heartbeat()
s.advance(1)
assert(s.messages[#s.messages].payload:match(wire("^WATCH")), "missed control change requests a complete snapshot")
s.reply({"P:WG_STATE:1:0:1", "R:13177:0", "R:13179:1"}, "WINTERGRASP,HEARTBEAT")
equal(s.server:GetWintergraspState().defender, 1, "control change recovered")
equal(s.server:GetQuestAvailabilityState(13179), true, "replacement gates applied")
tests = tests + 1

-- Scripted spawn phases use live control, independently of player quest progress.
s = setup()
local env, modules = s.env, s.modules
env.bit, env.unpack = bit32, table.unpack
env.Questie.db.char = {complete = {}}
env.IsInInstance = function() return false end
assert(loadfile("Modules/Phasing.lua", "t", env))()
local phasing, phases = modules.Phasing, modules.Phasing.phases
local keep, camp = phases.WINTERGRASP_ALLIANCE_KEEP, phases.WINTERGRASP_ALLIANCE_CAMP
local hordeKeep, hordeCamp = phases.WINTERGRASP_HORDE_KEEP, phases.WINTERGRASP_HORDE_CAMP
local function visibility(aKeep, aCamp, hKeep, hCamp)
    for phase, expected in pairs({[keep] = aKeep, [camp] = aCamp, [hordeKeep] = hKeep, [hordeCamp] = hCamp}) do
        equal(phasing.IsSpawnDataVisible({48.6, 24.29, phase}), expected, "spawn phase " .. phase)
    end
end
visibility(true, true, true, true)
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT")
visibility(true, false, false, true)
s.reply({"P:WG_STATE:0:1:1"}, "WINTERGRASP,HEARTBEAT")
visibility(false, true, true, false)
env.IsInInstance = function() return true, "party" end
env.GetInstanceInfo = function() return "Test", "party", 1 end
env.QuestieCompat.GetCurrentPlayerMinimapWorldPosition = function() return 0, 0, 571 end
equal(phasing.IsSpawnDataVisible({1, 2, keep, 1, 571}), false, "ownership still restricts matching difficulty")
equal(phasing.IsSpawnDataVisible({1, 2, camp, 1, 571}), true, "visible phase and matching difficulty")
equal(phasing.IsSpawnDataVisible({1, 2, camp, 2, 571}), false, "difficulty restriction retained")
env.GetInstanceInfo = function() return "Test", "party", 2 end
equal(phasing.IsSpawnDataVisible({1, 2, camp, 2, 571}), true, "matching heroic difficulty retained")
env.IsInInstance = function() return false end
s.reply({"P:WG_STATE:?:?:?"}, "WINTERGRASP,HEARTBEAT")
visibility(true, true, true, true)
equal(phasing.IsSpawnVisible(phases.HAR_KOA_AT_ALTAR), true, "Har'koa initial phase retained")
env.Questie.db.char.complete[12685] = true
equal(phasing.IsSpawnVisible(phases.HAR_KOA_AT_ALTAR), false, "Har'koa completion retained")
equal(phasing.IsSpawnVisible(phases.HAR_KOA_AT_ZIM_TORGA), true, "Har'koa destination retained")
tests = tests + 1

-- Ownership refreshes even an empty quest-gate catalog; idle heartbeats do not redraw.
local manualRefreshes, questRefreshes = 0, 0
modules.QuestieMap = {
    RefreshWintergraspManualNotes = function() manualRefreshes = manualRefreshes + 1 end,
    RefreshWintergraspStarterLocations = function() end,
}
modules.QuestieQuest = {RefreshWintergraspSpawnVisibility = function() questRefreshes = questRefreshes + 1 end}
env.Questie.started = true
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT")
equal(manualRefreshes, 1, "first ownership refreshes manual notes")
equal(questRefreshes, 1, "first ownership refreshes accepted quests")
local availableRefreshes = s.refreshes()
s.reply({"P:WG_STATE:1:1:0"}, "WINTERGRASP,HEARTBEAT")
s.advance(10); s.heartbeat()
equal(manualRefreshes, 1, "battle and heartbeat do not redraw spawns")
equal(s.refreshes(), availableRefreshes, "battle and heartbeat do not redraw available quests")
s.reply({"P:WG_STATE:1:0:1"}, "WINTERGRASP,HEARTBEAT")
equal(manualRefreshes, 2, "ownership change refreshes spawns without any quest gate")
s.advance(31)
visibility(true, true, true, true)
equal(manualRefreshes, 3, "expiry restores static manual notes")
s.reply({"P:WG_STATE:1:0:1"}, "WINTERGRASP,HEARTBEAT")
equal(manualRefreshes, 4, "reconnect restores spawn filtering")
s.reply({}, "HEARTBEAT")
equal(manualRefreshes, 5, "capability removal restores static notes")
tests = tests + 1

-- Exercise production manual NPC notes, including hidden requests and explicit removal.
env._G = env
env.QuestieCompat.HBD, env.QuestieCompat.HBDPins = {}, {}
env.QuestieCompat.C_Timer, env.QuestieCompat.C_Map = {}, {}
modules.ZoneDB = {GetDungeonLocation = function() return nil end, IsDungeonZone = function() return false end}
modules.l10n = setmetatable({}, {__call = function(_, text) return text end})
modules.WeaponMasterSkills = {AppendSkillsToTitle = function(title) return title end}
local npc = {id = 31109, name = "Legoso", friendly = true, minLevel = 80, maxLevel = 80,
    minLevelHealth = 1, maxLevelHealth = 1, spawns = {[4197] = {{48.6, 24.29, keep}, {71.6, 32.08, camp}}}}
modules.QuestieDB.GetNPC = function() return npc end
modules.QuestieFramePool = {UnloadFrame = function(_, frame) env[frame.name] = nil end}
assert(loadfile("Modules/Map/QuestieMap.lua", "t", env))()
local map, serial = modules.QuestieMap, 0
map.DrawManualIcon = function(_, data, zone, x, y, typ)
    typ = typ or "any"
    serial = serial + 1
    local name = "manual" .. serial
    env[name] = {name = name, data = data, zone = zone, x = x, y = y}
    map.manualFrames[typ] = map.manualFrames[typ] or {}
    map.manualFrames[typ][data.id] = map.manualFrames[typ][data.id] or {}
    table.insert(map.manualFrames[typ][data.id], name)
    return env[name]
end
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT")
map:ShowNPC(31109, "custom-icon", 0.9, "custom-title", {{"custom-body"}}, true, "search", true)
local frames = map:GetManualFrames(31109, "search")
equal(#frames, 1, "only fortress note drawn")
equal(frames[1].x, 48.6, "scripted fortress location")
s.reply({"P:WG_STATE:1:0:1"}, "WINTERGRASP,HEARTBEAT")
frames = map:GetManualFrames(31109, "search")
equal(#frames, 1, "only outside camp note drawn")
equal(frames[1].x, 71.6, "scripted camp location")
equal(frames[1].data.Icon, "custom-icon", "manual icon preserved")
equal(frames[1].data.IconScale, 0.9, "manual scale preserved")
equal(frames[1].data.ManualTooltipData.Title, "custom-title", "manual title preserved")
equal(frames[1].data.ManualTooltipData.Body[1][1], "custom-body", "manual body preserved")
s.reply({}, "HEARTBEAT")
equal(#map:GetManualFrames(31109, "search"), 2, "no bridge restores both static locations")
map:UnloadManualFrames(31109, "search")
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT")
equal(#map:GetManualFrames(31109, "search"), 0, "removed manual note does not return")
npc.spawns = {[4197] = {{48.6, 24.29, hordeKeep}}}
map:ShowNPC(31109, nil, nil, nil, nil, nil, "hidden")
equal(#map:GetManualFrames(31109, "hidden"), 0, "hidden manual request has no frames")
s.reply({"P:WG_STATE:1:0:1"}, "WINTERGRASP,HEARTBEAT")
equal(#map:GetManualFrames(31109, "hidden"), 1, "hidden request returns when visible")
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT")
map:ResetManualFrames("hidden")
s.reply({"P:WG_STATE:1:0:1"}, "WINTERGRASP,HEARTBEAT")
equal(#map:GetManualFrames(31109, "hidden"), 0, "reset removes hidden requests too")
tests = tests + 1

do
    local object = {id = 123, name = "Test object", spawns = npc.spawns}
    local getObject = modules.QuestieDB.GetObject
    modules.QuestieDB.GetObject = function() return object end
    local function IdOption(id)
        return assert(map:GetManualFrames(id, "any")[1]).data.ManualTooltipData.Body[1].option
    end
    map:ShowNPC(31109)
    map:ShowObject(123)
    equal(IdOption(31109), "enableTooltipsNPCID", "direct NPC lookup uses tooltip settings")
    equal(IdOption(-123), "enableTooltipsObjectID", "direct object lookup uses tooltip settings")
    map:UnloadManualFrames(31109)
    map:UnloadManualFrames(-123)
    map:ShowNPC(31109, nil, nil, nil, nil, nil, nil, nil, true)
    map:ShowObject(123, nil, nil, nil, nil, nil, nil, true)
    equal(IdOption(31109), "showJourneyNPCID", "Journey NPC pin uses Journey settings")
    equal(IdOption(-123), "showJourneyObjectID", "Journey object pin uses Journey settings")
    map:RefreshDynamicManualNotes()
    equal(IdOption(31109), "showJourneyNPCID", "NPC pin refresh retains its Journey setting")
    equal(IdOption(-123), "showJourneyObjectID", "object pin refresh retains its Journey setting")
    map:UnloadManualFrames(31109)
    map:UnloadManualFrames(-123)
    modules.QuestieDB.GetObject = getObject
    tests = tests + 1
end

do
    local db, event = modules.QuestieDB, modules.QuestieEvent
    local originalNpc = npc
    npc = {id = 13418, name = "Kaymard Copperpinch", spawns = {[1637] = {{53.33, 66.49}}}}
    db.seasonalVendorEvents = {[13418] = {2}}
    local eventActive = false
    event.GetVendorGeometry = function(_, spawns) if eventActive then return spawns end end
    map:ShowNPC(13418, nil, nil, nil, nil, nil, "Food & Drink")
    map:ShowNPC(13418)
    equal(#map:GetManualFrames(13418, "Food & Drink"), 0, "inactive seasonal vendor has no category pin")
    equal(#map:GetManualFrames(13418, "any"), 1, "direct lookup still displays historical vendor location")
    eventActive = true
    map:RefreshDynamicManualNotes(nil, true)
    equal(#map:GetManualFrames(13418, "Food & Drink"), 1, "activation redraws an enabled vendor category")
    eventActive = false
    map:RefreshDynamicManualNotes(nil, true)
    equal(#map:GetManualFrames(13418, "Food & Drink"), 0, "event end removes the category pin")
    equal(#map:GetManualFrames(13418, "any"), 1, "direct lookup pin survives seasonal refresh")
    map:ResetManualFrames("Food & Drink")
    map:ResetManualFrames("any")
    db.seasonalVendorEvents, event.GetVendorGeometry, npc = nil, nil, originalNpc
    tests = tests + 1
end

-- Ultham's nearby event-exclusive spawn positions need only one manual pin per zone.
do
    local originalNpc = npc
    npc = {id = 4772, name = "Ultham Ironhorn", minLevel = 10, maxLevel = 10,
        minLevelHealth = 198, maxLevelHealth = 198, spawns = {[1] = {
            {63.67, 50.14, 0, 0, 0, 0, 0, 76265},
            {63.94, 50.1, 0, 0, 0, 0, 0, 4150},
        }}}
    map:ShowNPC(4772, nil, nil, nil, nil, nil, "Riding Trainer")
    equal(#map:GetManualFrames(4772, "Riding Trainer"), 1, "Ultham draws one representative pin")
    equal(#npc.spawns[1], 2, "Ultham retains both source spawn positions")
    map:UnloadManualFrames(4772, "Riding Trainer")

    npc.spawns[1][1][3] = keep -- The current Horde ownership hides this first test position.
    map:ShowNPC(4772, nil, nil, nil, nil, nil, "Riding Trainer")
    local ultham = map:GetManualFrames(4772, "Riding Trainer")
    equal(#ultham, 1, "a hidden first position does not hide Ultham entirely")
    equal(ultham[1].x, 63.94, "Ultham uses the first visible position")
    map:UnloadManualFrames(4772, "Riding Trainer")

    npc.spawns[1][1][3] = 0
    npc.spawns[12] = {{40, 30}, {41, 31}}
    map:ShowNPC(4772, nil, nil, nil, nil, nil, "Riding Trainer")
    equal(#map:GetManualFrames(4772, "Riding Trainer"), 2, "Ultham keeps one pin for each visible zone")
    map:UnloadManualFrames(4772, "Riding Trainer")

    npc.id, npc.spawns[12] = 7954, nil
    map:ShowNPC(7954, nil, nil, nil, nil, nil, "Riding Trainer")
    equal(#map:GetManualFrames(7954, "Riding Trainer"), 2, "other trainers keep their distinct spawn positions")
    map:UnloadManualFrames(7954, "Riding Trainer")
    npc = originalNpc
    tests = tests + 1
end

-- Closest-starter clustering must not keep a previously visible camp location.
npc.spawns = {[4197] = {{48.6, 24.29, keep}, {71.6, 32.08, camp}}}
modules.QuestiePlayer.currentQuestlog = {[10] = true}
modules.QuestieDB.GetQuest = function() return {Starts = {NPC = {31109}}} end
env.QuestieCompat.HBD.GetPlayerWorldPosition = function() return 0, 0 end
env.QuestieCompat.HBD.GetPlayerZone = function() return 123 end
env.QuestieCompat.HBD.GetWorldCoordinatesFromZone = function(_, x, y) return x * 100, y * 100 end
modules.ZoneDB.GetUiMapIdByAreaId = function() return 123 end
modules.QuestieLib.Euclid = function(_, _, _, x, y) return math.sqrt(x * x + y * y) end
equal(map:FindClosestStarter()[10].x, 71.6, "attacker starter cached at camp")
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT")
equal(map:FindClosestStarter()[10].x, 48.6, "ownership invalidates nearest starter cache")
tests = tests + 1

-- Production accepted-quest refresh includes objective spawn data and finisher-only quests.
env.QuestieCompat.GetQuestLogIndexByID = function(id) return modules.QuestiePlayer.currentQuestlog[id] and 1 end
local queued, unloaded, targets, populated = {}, {}, {}, {}
env.coroutine = setmetatable({running = function() return nil end}, {__index = coroutine})
modules.ThreadLib = {ThreadCallbackInstant = function(fn, callback)
    queued[#queued + 1] = function() fn(); callback(true) end
end}
modules.TrackerUtils = {ClearTomTomTargetForQuest = function(_, id) targets[id] = true end}
modules.AutoRoute = {ScheduleUpdate = function() end}
modules.QuestiePlayer.currentQuestlog = {
    [1] = {Id = 1, Finisher = {Type = "monster", Id = 31109}},
    [2] = {Id = 2, Objectives = {{isUpdated = true, AlreadySpawned = {[31109] = {}},
        spawnList = {{Spawns = npc.spawns}}}}},
    [3] = {Id = 3, SpecialObjectives = {{isUpdated = true, spawnList = {{Spawns = npc.spawns}}}}},
    [4] = {Id = 4, Objectives = {{isUpdated = true, spawnList = {{Spawns = {[12] = {{1, 2}}}}}}}},
}
map.UnloadQuestFrames = function(_, id) unloaded[id] = true end
assert(loadfile("Modules/Quest/QuestieQuest.lua", "t", env))()
local questModule = modules.QuestieQuest
questModule.PopulateObjectiveNotes = function(_, quest) populated[quest.Id] = true end
questModule:RefreshWintergraspSpawnVisibility()
equal(#queued, 3, "only affected accepted quests queued")
equal(modules.QuestiePlayer.currentQuestlog[2].Objectives[1].isUpdated, false, "normal objective dirty")
equal(next(modules.QuestiePlayer.currentQuestlog[2].Objectives[1].AlreadySpawned), nil, "hidden objective spawn cache reset")
equal(modules.QuestiePlayer.currentQuestlog[3].SpecialObjectives[1].isUpdated, false, "special objective dirty")
modules.QuestiePlayer.currentQuestlog[3] = nil
for _, callback in ipairs(queued) do callback() end
equal(populated[1], true, "finisher-only quest redrawn")
equal(populated[2], true, "objective quest redrawn")
equal(populated[3], nil, "abandoned quest not revived by queued refresh")
equal(unloaded[4], nil, "unrelated quest frames retained")
equal(targets[1], true, "old navigation target cleared")
tests = tests + 1

-- Quests that stay available must replace their old starter notes when control changes.
s = setup()
available, db, queries, drawn, calculate = availabilitySetup(s)
env, modules = s.env, s.modules
env.IsInInstance = function() return false end
assert(loadfile("Modules/Phasing.lua", "t", env))()
phasing, phases = modules.Phasing, modules.Phasing.phases
local officers = {
    [31153] = {spawns = {[4197] = {{50, 18, phases.WINTERGRASP_ALLIANCE_KEEP},
        {72, 32, phases.WINTERGRASP_ALLIANCE_CAMP}}}},
    [31151] = {spawns = {[4197] = {{49, 18, phases.WINTERGRASP_HORDE_KEEP},
        {22, 34, phases.WINTERGRASP_HORDE_CAMP}}}},
}
db.GetNPC = function(_, id) return officers[id] end
db.GetQuest = function(id)
    return {Id = id, Starts = {NPC = id == 13181 and {31153} or id == 13183 and {31151} or {}},
        tagInfoWasCached = true}
end
for _, id in ipairs({13181, 13183, 999}) do db.questData[id] = true end
modules.QuestieMap.RefreshWintergraspStarterLocations = function() end
modules.QuestieMap.RefreshWintergraspManualNotes = function() end
modules.QuestieQuest.RefreshWintergraspSpawnVisibility = function() end
local drawCounts, availableUnloads = {}, 0
available.DrawAvailableQuest = function(quest)
    drawCounts[quest.Id] = (drawCounts[quest.Id] or 0) + 1
    local locations = {}
    for _, id in ipairs(quest.Starts.NPC) do
        for _, points in pairs(officers[id].spawns) do
            for _, point in ipairs(points) do
                if phasing.IsSpawnDataVisible(point) then locations[#locations + 1] = point[1] end
            end
        end
    end
    drawn[quest.Id] = table.concat(locations, ",")
end
modules.QuestieMap.UnloadQuestFrames = function(_, id, _, noteType)
    equal(noteType, "available", "redraw unloads available notes only")
    availableUnloads = availableUnloads + 1
    drawn[id] = nil
end
env.Questie.started = true
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT")
calculate()
equal(drawn[13181], "50", "Alliance victory initially at fortress")
equal(drawn[13183], "22", "Horde victory initially at camp")
s.reply({"P:WG_STATE:1:0:1"}, "WINTERGRASP,HEARTBEAT")
calculate()
equal(drawn[13181], "72", "still-available Alliance victory moves to camp")
equal(drawn[13183], "49", "still-available Horde victory moves to fortress")
equal(availableUnloads, 2, "old officer notes removed before replacement")
equal(drawCounts[999], 1, "unrelated available quest not redrawn")
calculate()
s.reply({"P:WG_STATE:1:1:1"}, "WINTERGRASP,HEARTBEAT")
s.advance(10); s.heartbeat(); calculate()
equal(drawCounts[13181], 2, "idle refresh and battle alone retain cached notes")
s.advance(31); calculate()
equal(drawn[13181], "50,72", "expiry replaces cached notes with both static locations")
equal(drawn[13183], "49,22", "expiry restores Horde static locations")
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT"); calculate()
equal(drawn[13181], "50", "reconnect replaces static notes with fortress")
env.Questie.db.char.hidden[13181] = true
s.reply({"P:WG_STATE:1:0:1"}, "WINTERGRASP,HEARTBEAT"); calculate()
equal(drawn[13181], nil, "ownership redraw preserves manual hide")
env.Questie.db.char.hidden[13181] = nil
calculate()
equal(drawn[13181], "72", "unhide uses current camp location")
s.reply({"P:WG_STATE:1:0:0"}, "WINTERGRASP,HEARTBEAT"); calculate()
equal(drawn[13181], "50", "reverse transition moves Alliance victory to fortress")
equal(drawn[13183], "22", "reverse transition moves Horde victory to camp")
tests = tests + 1

-- Progress presentation reads the existing production snapshot and quest families.
s = setup()
env, modules = s.env, s.modules
env.unpack = table.unpack
env.Questie.Colorize = function(_, text) return text end
assert(loadfile("Localization/l10n.lua", "t", env))()
assert(loadfile("Localization/Translations/ServerProgress.lua", "t", env))()
assert(loadfile("Database/Blacklists/QuestieQuestBlacklist.lua", "t", env))()
modules.QuestieJourneyUtils = {GetZoneName = function(_, id) return "Zone " .. id end}
assert(loadfile("Modules/Network/QuestieServerProgress.lua", "t", env))()
local progress = modules.QuestieServerProgress
local function progressText(id) return table.concat(progress:GetQuestLines(id), "\n") end
equal(progressText(11524), "", "no bridge means no progress UI")
equal(progressText(9085), "", "unknown Scourge state adds no text")
for _, phaseCase in ipairs({
    {0, "Staging Area", 3244, "Sanctum"}, {1, "Sanctum", 3233, "Armory"}, {2, "Armory", 3238, "Harbor"},
}) do
    s.reply({"U:3426:" .. phaseCase[1], "U:" .. phaseCase[3] .. ":25"}, "QUELDANAS,HEARTBEAT")
    equal(progressText(11524), "Sun's Reach: Phase " .. (phaseCase[1] + 1) .. " (" .. phaseCase[2]
        .. ")\n" .. phaseCase[4] .. " reclamation: 25%", "phase and next reclamation percentage")
end
s.reply({"U:3426:3", "U:3223:25", "U:3275:0", "U:3269:75", "U:3228:100"}, "QUELDANAS,HEARTBEAT")
local text = progressText(11520)
assert(text:find("Portal construction: 75%", 1, true), "portal percentage")
assert(text:find("Anvil construction: 100%", 1, true), "reported 100 percent preserved")
assert(text:find("Alchemy Lab construction: 25%", 1, true), "alchemy percentage")
assert(text:find("Monument construction: 0%", 1, true), "zero percentage preserved")
equal(progressText(999), "", "unrelated quest has no progress")
assert(progressText(11521):find("Phase 4 (Harbor)", 1, true), "unlocked replacement quest has progress context")
s.reply({"U:3426:3", "U:3223:-1", "U:3275:101"}, "QUELDANAS,HEARTBEAT")
equal(progressText(11520), "Sun's Reach: Phase 4 (Harbor)", "invalid percentages and omitted projects stay absent")
tests = tests + 1

-- Scourge status and remaining counts use the six exact AC indicator/count pairs.
local scourgeRows = {"P:SC_ACTIVE:1", "U:2219:7"}
for _, pair in ipairs({{2260, 2279}, {2261, 2280}, {2262, 2281}, {2264, 2282}, {2263, 2283}, {2259, 2284}}) do
    scourgeRows[#scourgeRows + 1] = "U:" .. pair[1] .. ":1"
    scourgeRows[#scourgeRows + 1] = "U:" .. pair[2] .. ":2"
end
s.reply(scourgeRows, "SCOURGE,HEARTBEAT")
text = progressText(9085)
assert(text:find("Scourge Invasion: Active\nBattles won: 7", 1, true), "active status and battles won")
for _, id in ipairs({16, 4, 46, 139, 440, 618}) do
    assert(text:find("Zone " .. id .. ": Necropolises remaining: 2", 1, true), "matching zone count " .. id)
end
s.reply({"P:SC_ACTIVE:1", "U:2260:1", "U:2279:-1"}, "SCOURGE,HEARTBEAT")
equal(progressText(9085), "Scourge Invasion: Active\nZone 16: Under attack", "partial progress does not invent counts")
s.reply({"P:SC_ACTIVE:1", "U:2219:0", "U:2260:0", "U:2261:0", "U:2262:0", "U:2264:0", "U:2263:0", "U:2259:0"},
    "SCOURGE,HEARTBEAT")
equal(progressText(9085), "Scourge Invasion: Active\nBattles won: 0\nNo active necropolis invasions reported.", "confirmed zero zones")
s.reply({"P:SC_ACTIVE:0", "U:2219:99"}, "SCOURGE,HEARTBEAT")
equal(progressText(9085), "Scourge Invasion: Inactive", "inactive state suppresses old progress values")
tests = tests + 1

-- Production Journey tooltip hook displays progress only for fresh related data.
local tooltipLines = {}
env.GameTooltip = {
    IsShown = function() return false end, SetOwner = function() end,
    SetFrameStrata = function() end, Show = function() end,
    AddLine = function(_, line) tooltipLines[#tooltipLines + 1] = line end,
}
env._G = {QuestieJourneyFrame = {frame = {GetParent = function() return {} end}}}
modules.QuestieDB.GetQuest = function(id) return {Id = id, level = 70, name = "Quest", Description = "Description"} end
modules.QuestieLib = {FormatQuestText = function(_, text) return text end}
modules.QuestieJourney = {private = {}}
assert(loadfile("Modules/Journey/QuestieJourneyPrivates.lua", "t", env))()
s.reply({"U:3426:3", "U:3223:25"}, "QUELDANAS,HEARTBEAT")
modules.QuestieJourney.private.ShowJourneyTooltip({GetUserData = function() return 11520 end})
equal(tooltipLines[4], "World Progress", "Journey tooltip hook adds heading")
equal(tooltipLines[6], "Alchemy Lab construction: 25%", "Journey tooltip hook adds progress")
s.advance(31)
tooltipLines = {}
modules.QuestieJourney.private.ShowJourneyTooltip({GetUserData = function() return 11520 end})
equal(#tooltipLines, 2, "stale state leaves original Journey tooltip")
tests = tests + 1

-- The visible details label updates locally, expires, recovers, and detaches on release.
local created, layouts, label = 0, 0
env.LibStub = function(name)
    equal(name, "AceGUI-3.0", "widget library")
    return {Create = function(_, kind)
        equal(kind, "Label", "progress widget type")
        created = created + 1
        label = {frame = {}, callbacks = {}}
        label.SetFullWidth = function(_, value) label.fullWidth = value end
        label.SetWidth = function(_, value) label.width = value end
        label.SetText = function(_, value) label.text = value; label.height = value == "" and 0 or 20 end
        label.SetHeight = function(_, value) label.height = value end
        label.SetCallback = function(_, name, callback) label.callbacks[name] = callback end
        label.frame.SetScript = function(_, name, callback) label.frame[name] = callback end
        return label
    end}
end
local container = {AddChild = function() end, DoLayout = function() layouts = layouts + 1 end}
progress:AddQuestDetails(container, 11520)
equal(label.text, "", "stale bridge adds no visible progress")
equal(label.height, 0, "initially missing progress consumes no height")
equal(label.width, 0, "initially missing progress consumes no width")
equal(label.fullWidth, false, "empty progress does not reserve a Flow layout row")
progress:AddQuestDetails(container, 999)
equal(created, 1, "unrelated quest adds no progress widget")
s.reply({"U:3426:3", "U:3223:25"}, "QUELDANAS,HEARTBEAT")
label.frame.OnUpdate(label.frame, 1)
equal(created, 1, "connection uses existing details widget")
assert(label.text:find("Alchemy Lab construction: 25%", 1, true), "initial details progress")
equal(label.fullWidth, true, "connected progress expands to a full-width row")
local refreshCount = s.refreshes()
s.reply({"U:3426:3", "U:3223:30"}, "QUELDANAS,HEARTBEAT")
label.frame.OnUpdate(label.frame, 1)
assert(label.text:find("Alchemy Lab construction: 30%", 1, true), "open details updates without reopening")
equal(s.refreshes(), refreshCount, "progress-only change does not redraw available quests")
local layoutCount = layouts
s.advance(10); s.heartbeat(); label.frame.OnUpdate(label.frame, 1)
equal(layouts, layoutCount, "unchanged heartbeat does not relayout details")
s.advance(31); label.frame.OnUpdate(label.frame, 1)
equal(label.text, "", "expiry removes progress text")
equal(label.height, 0, "expired progress consumes no label height")
s.reply({"U:3426:3", "U:3223:40"}, "QUELDANAS,HEARTBEAT")
label.frame.OnUpdate(label.frame, 1)
assert(label.text:find("Alchemy Lab construction: 40%", 1, true), "reconnect restores visible details")
s.reply({}, "HEARTBEAT"); label.frame.OnUpdate(label.frame, 1)
equal(label.text, "", "disabled progress capability clears displayed text")
label.callbacks.OnRelease(label)
equal(label.frame.OnUpdate, nil, "released pooled widget has no update callback")
tests = tests + 1

-- Draw the production quest details through its UI hook, not only the progress helper.
local detailWidgets = {}
env.LibStub = function()
    return {Create = function(_, kind)
        local widget = {frame = {}, text = {SetFontObject = function() end}, callbacks = {}, children = {}}
        widget.SetText = function(_, value) widget.value = value end
        widget.AddChild = function(_, child) widget.children[#widget.children + 1] = child end
        widget.SetCallback = function(_, name, callback) widget.callbacks[name] = callback end
        widget.frame.SetScript = function(_, name, callback) widget.frame[name] = callback end
        setmetatable(widget, {__index = function() return function() end end})
        detailWidgets[#detailWidgets + 1] = widget
        return widget
    end}
end
env.UnitLevel = function() return 70 end
env.Questie.db.char = {complete = {}, hidden = {}}
modules.QuestieJourneyUtils.Spacer = function() end
modules.QuestieCorrections = {hiddenQuests = {}}
modules.QuestieReputation = {GetReputationReward = function() return nil end}
modules.QuestieLib.GetEffectiveQuestLevel = function() return 70 end
modules.QuestieLib.GetRaceString = function() return "" end
modules.QuestieLib.GetClassString = function() return "" end
modules.QuestieDB.DoableStates = {LEVEL_TOO_LOW = 26}
modules.QuestieDB.GetQuestMinLevel = function() return 70 end
modules.QuestieDB.QueryQuestSingle = function(_, field)
    if field == "requiredLevel" or field == "questLevel" then return 70 end
end
modules.QuestieDB.IsRepeatable = function() return false end
modules.QuestieDB.GetQuestChainSuccessor = function() return 0 end
modules.QuestieDB.GetQuestUnlocks = function() return nil end
modules.QuestieDB.IsDoableVerbose = function() return "", false end
modules.QuestieDB.GetNPC = function() return {id = 1, name = "NPC"} end
env.QuestieLoader:ImportModule("JourneyMap").GetQuestMapAction = function() end
assert(loadfile("Modules/Journey/JourneyEntityData.lua", "t", env))()
assert(loadfile("Modules/Journey/QuestDetailsFrame.lua", "t", env))()
s.reply({"U:3426:3", "U:3223:25"}, "QUELDANAS,HEARTBEAT")
modules.QuestDetailsFrame:Draw(container, {Id = 11520, name = "Quest", Description = "Description", Starts = {NPC = {1}}})
local foundProgress = false
for _, widget in ipairs(detailWidgets) do
    if type(widget.value) == "string" and widget.value:find("World Progress\nSun's Reach: Phase 4", 1, true) then
        foundProgress = true
    end
end
equal(foundProgress, true, "production details hook adds world progress block")
tests = tests + 1

do
    local s = setup()
    local env, event = s.env, s.modules.QuestieEvent
    env.QuestieCompat.C_DateAndTime = {GetCurrentCalendarTime = function() return {month = 2, monthDay = 10} end}
    env.strsplit = function(_, value) return value:match("(%d+)/(%d+)") end
    env.Questie.db.profile.announceWorldEvents = false
    event.private = {}
    assert(loadfile("Database/Events/QuestieEventQuests.lua", "t", env))()
    assert(loadfile("Database/Events/QuestieEvent.lua", "t", env))()
    event.eventQuests = {}
    env.date = function() return "26" end
    event:Load(false)
    equal(event.private.announcedEvents["Lunar Festival"], nil, "year-specific dates override the default")
    env.date = function() return "29" end
    event:Load(true)
    equal(event.eventQuests, nil, "final calendar pass releases registration rows")
    equal(event.GetServerQuestRegistrations()[8788].eventId, 52, "server metadata survives calendar cleanup")
    equal(event.private.announcedEvents["Lunar Festival"], true, "unlisted year retains the calendar fallback")
    tests = tests + 1
end

do
    -- Issue #192: Winter Veil alone does not enable New Year Celebrations.
    local s = setup()
    local env, event = s.env, s.modules.QuestieEvent
    local now = {year = 2027, month = 1, monthDay = 1, hour = 14, minute = 0}
    local timers, redraws = {}, 0
    env.time = os.time
    env.strsplit = function(_, value) return value:match("(%d+)/(%d+)") end
    env.QuestieCompat.C_DateAndTime = {GetCurrentCalendarTime = function() return now end}
    env.QuestieCompat.C_Timer = {After = function(delay, callback)
        assert(not timers[delay], "duplicate boundary timer")
        timers[delay] = function()
            timers[delay] = nil
            callback()
        end
        return callback
    end}
    env.CalendarGetNumDayEvents = function() return 1 end
    env.CalendarGetHolidayInfo = function() return "Feast of Winter Veil", "", "" end
    env.Questie.db.profile.announceWorldEvents = false
    env.Questie.started = true
    s.modules.QuestieCorrections = {hiddenQuests = {}}
    s.modules.QuestieJourney = {RefreshQuestZoneData = function() end}
    s.modules.AvailableQuests = {CalculateAndDrawAll = function() redraws = redraws + 1 end}
    event.private = {}
    assert(loadfile("Database/Events/QuestieEventQuests.lua", "t", env))()
    assert(loadfile("Database/Events/QuestieEvent.lua", "t", env))()
    local function check(active, label)
        for _, id in ipairs({8860, 8861}) do
            equal(event:IsEventActiveForQuest(id), active, label)
            equal(s.modules.QuestieCorrections.hiddenQuests[id] == true, not active, label)
        end
        equal(event:IsEventActiveForQuest(8827), true, "Winter's Presents stays available")
    end
    local gifts = {8744, 8768, 8769, 8788, 8803, 13966}
    local function checkGifts(active, label)
        for _, id in ipairs(gifts) do
            equal(event:IsEventActiveForQuest(id), active, label .. " " .. id)
            equal(s.modules.QuestieCorrections.hiddenQuests[id] == true, not active, label .. " visibility " .. id)
        end
    end
    event:Load(false)
    check(false, "January 1 afternoon")
    checkGifts(false, "January 1 afternoon after gift despawn")
    local live = {}
    for _, id in ipairs(gifts) do live[id] = true end
    event.SetServerQuestStates(live)
    checkGifts(true, "live gifts override stock schedule")
    event.SetServerQuestStates({})
    checkGifts(false, "offline restores gift schedule")
    event.SetServerQuestStates({[8860] = true, [8861] = true})
    check(true, "live event overrides stock dates")
    event.SetServerQuestStates({})
    check(false, "disconnect restores stock window")
    now.year, now.month, now.monthDay, now.hour, now.minute = 2026, 12, 24, 5, 59
    event:Load(false)
    checkGifts(false, "before gift spawn")
    now.hour, now.minute = 6, 0
    timers[61]()
    checkGifts(true, "gifts spawn December 24 at 06:00")
    check(false, "gifts do not enable New Year")
    local inactive = {}
    for _, id in ipairs(gifts) do inactive[id] = false end
    event.SetServerQuestStates(inactive)
    checkGifts(false, "live gift closure")
    event.SetServerQuestStates({})
    checkGifts(true, "offline restores active gifts")
    now.year, now.month, now.monthDay, now.hour, now.minute = 2027, 1, 1, 8, 59
    event:Load(false)
    checkGifts(true, "gifts survive year rollover")
    now.hour, now.minute = 9, 0
    timers[61]()
    checkGifts(false, "gifts close January 1 at 09:00")
    now.month, now.monthDay, now.hour, now.minute = 12, 31, 6, 59
    event:Load(false)
    event:Load(true)
    check(false, "before event 6")
    redraws = 0
    now.hour, now.minute = 7, 0
    timers[61]()
    check(true, "December 31 at 07:00 after calendar cleanup")
    checkGifts(true, "both events can be active together")
    event.SetServerQuestStates({[8860] = false, [8861] = false})
    check(false, "live inactive wins")
    event.SetServerQuestStates({})
    check(true, "active fallback restored")
    now.hour = 9
    timers[7201]()
    check(false, "December 31 at 09:00")
    checkGifts(true, "New Year ending leaves gifts available")
    equal(redraws, 2, "one redraw at each change")

    -- A session crossing midnight must arm the next window even after the
    -- loader has released the quest rows. The 2028 leap day shifts it again.
    now.year, now.monthDay, now.hour = 2028, 30, 0
    timers[10 * 3600 + 1]()
    check(false, "midnight before the shifted window")
    now.hour = 7
    timers[7 * 3600 + 1]()
    check(true, "December 30, 2028 after leap day")
    now.hour = 9
    timers[7201]()
    now.hour = 7
    env.CalendarGetNumDayEvents = function() return 0 end
    event.eventQuests = s.modules.QuestieEventQuests:Load()
    event:Load(true)
    checkGifts(true, "event 52 spawns gifts independently of the holiday calendar")
    equal(event:IsEventActiveForQuest(8860), false, "the operator requires Winter Veil")
    now.year, now.monthDay, now.hour, now.minute = 2030, 31, 8, 59
    event.eventQuests = s.modules.QuestieEventQuests:Load()
    event:Load(true)
    checkGifts(true, "last minute of final stock gift window")
    now.hour, now.minute = 9, 0
    timers[61]()
    checkGifts(false, "last stock gift window ends at 09:00")
    now.year, now.monthDay = 2031, 25
    event.eventQuests = s.modules.QuestieEventQuests:Load()
    event:Load(true)
    checkGifts(false, "no recurrence beyond the stock event end date")
    tests = tests + 1
end

do
    local s = setup()
    local env, event, db = s.env, s.modules.QuestieEvent, s.modules.QuestieDB
    env.QuestieCompat.C_DateAndTime = {GetCurrentCalendarTime = function() return {month = 12, monthDay = 20} end}
    env.date = function() return "26" end
    env.CalendarGetNumDayEvents = function() return 1 end
    env.CalendarGetHolidayInfo = function() return "Feast of Winter Veil", "", "" end
    s.modules.l10n = setmetatable({}, {__call = function(_, value) return value end})
    event.private = {}
    assert(loadfile("Database/Events/QuestieEventQuests.lua", "t", env))()
    assert(loadfile("Database/Events/QuestieEvent.lua", "t", env))()
    event.eventQuests = {}
    db.seasonalVendorEvents = {[13418] = {2}, [14844] = {3, 4, 5}}
    db.npcKeys = {spawns = 7, waypoints = 8}
    local originalSpawns, fairSpawns = {}, {[215] = {{36, 37}}}
    db.darkmoonGeometry = {[1] = {[14844] = {[7] = fairSpawns}}}
    event:Load(true)
    equal(event.GetVendorGeometry(13418, originalSpawns), originalSpawns, "calendar opens holiday vendor with no bridge")
    env.Questie.db.profile.showEventQuests = false
    s.reply({"E:2:0:0:0", "E:5:0:0:1"}, "EVENTS,HEARTBEAT")
    equal(event.GetVendorGeometry(13418, originalSpawns), nil, "live inactive overrides active calendar")
    equal(event.GetVendorGeometry(14844, originalSpawns), fairSpawns, "live fair selects its source placements")
    equal(event.GetVendorGeometry(14961, originalSpawns), originalSpawns, "year-round vendors retain original spawns")
    s.reply({}, "HEARTBEAT")
    equal(event.GetVendorGeometry(13418, originalSpawns), originalSpawns, "bridge loss restores calendar state")
    equal(event.GetVendorGeometry(14844, originalSpawns), nil, "inactive fair has no vendor locations")
    tests = tests + 1
end

-- Non-holiday event gates exercise the real event override/fallback implementation,
-- production IsDoable and the available-icon calculation together.
do
    local s = setup()
    s.env.QuestieCompat.IsQuestCompletedOnServer = function() return false end
    local available, db, queries, drawn, calculate = availabilitySetup(s)
    local event = s.modules.QuestieEvent
    local corrections = s.modules.QuestieCorrections
    event.private = {}
    assert(loadfile("Database/Events/QuestieEventQuests.lua", "t", s.env))()
    assert(loadfile("Database/Events/QuestieEvent.lua", "t", s.env))()
    local ids = {25444, 25445, 25446, 25461, 25470, 25480, 25495}
    for _, id in ipairs(ids) do db.questData[id] = true end
    db.questData[999] = true
    db.IsDailyQuest, db.IsWeeklyQuest = function() return false end, function() return false end

    -- No bridge means no override and the pre-existing ordinary quest behavior.
    calculate()
    equal(drawn[25444], true, "ordinary fallback before bridge discovery")
    s.reply({"E:61:0:0:0"}, "EVENTS,HEARTBEAT")
    for _, id in ipairs(ids) do
        equal(event.IsServerQuestActive(id), false, "inactive non-holiday gate " .. id)
        equal(db.IsDoable(id), false, "inactive event hides ordinary quest " .. id)
        equal(event.activeQuests[id], nil, "ordinary classification retained " .. id)
    end
    equal(event.IsServerQuestActive(999), nil, "unrelated quest is not gated")
    local explanation, _, reason = db.IsDoableVerbose(25444, false, true, true)
    assert(explanation:find("Event inactive", 1, true), "Journey identifies inactive non-holiday event")
    equal(reason, db.DoableStates.EVENT_INACTIVE, "non-holiday event reason")
    calculate()
    equal(drawn[25444], nil, "inactive event removes starter icon")
    equal(drawn[999], true, "unrelated starter remains")
    tests = tests + 1

    s.reply({"E:61:0:0:1"}, "EVENTS,HEARTBEAT")
    for _, id in ipairs(ids) do
        equal(event.IsServerQuestActive(id), true, "active non-holiday gate " .. id)
        equal(event.activeQuests[id], nil, "activation does not bypass ordinary level filters " .. id)
        equal(event:IsEventQuest(id), false, "not classified as a seasonal quest " .. id)
    end
    calculate()
    equal(drawn[25444], true, "event start restores eligible starter")
    s.env.Questie.db.char.hidden[25444] = true
    queries[25445] = {blockedCondition = true}
    queries[25446] = {tooHigh = true}
    queries[25470] = {preQuestSingle = {25446}}
    s.env.Questie.db.char.complete[25461] = true
    available.ResetLevelRequirementCache()
    calculate()
    equal(drawn[25444], nil, "manual hide preserved")
    equal(drawn[25445], nil, "character condition preserved")
    equal(drawn[25446], nil, "level filter preserved")
    equal(drawn[25461], nil, "completed quest stays hidden")
    equal(drawn[25470], nil, "unfinished prerequisite keeps later quest hidden")
    s.env.Questie.db.char.complete[25446] = true
    calculate()
    equal(drawn[25470], true, "completing prerequisite unlocks later event quest")
    s.env.Questie.db.char.hidden[25444] = nil
    calculate()
    equal(drawn[25444], true, "manual unhide restores eligible starter")
    tests = tests + 1

    -- This quest chain uses ordinary visibility, independent of seasonal holiday settings.
    s.profile.showEventQuests = false
    s.refresh()
    equal(event.IsServerQuestActive(25444), true, "seasonal setting does not remove ordinary gate")
    s.reply({"E:61:0:0:0"}, "EVENTS,HEARTBEAT")
    calculate()
    equal(drawn[25444], nil, "seasonal setting cannot expose a stopped event")
    s.modules.QuestiePlayer.currentQuestlog[25444] = {Objectives = {}}
    assert(db.IsDoableVerbose(25444, false, true, true):find("Player is on quest", 1, true),
        "Journey retains accepted quest status when event stops")
    equal(s.env.Questie.db.char.complete[25461], true, "event changes preserve completion history")
    tests = tests + 1

    -- Missing event rows, disabled EVENTS, expiry and reconnection restore the original state.
    s.reply({"E:63:0:0:0"}, "EVENTS,HEARTBEAT")
    equal(event.IsServerQuestActive(25444), nil, "missing event is unknown")
    equal(corrections.hiddenQuests[25444], nil, "unknown event restores ordinary fallback")
    s.reply({"E:61:0:0:0"}, "EVENTS,HEARTBEAT")
    s.reply({}, "HEARTBEAT")
    equal(event.IsServerQuestActive(25444), nil, "disabled EVENTS removes override")
    equal(corrections.hiddenQuests[25444], nil, "disabled EVENTS restores fallback")
    s.reply({"E:61:0:0:0"}, "EVENTS,HEARTBEAT")
    s.advance(31)
    equal(event.IsServerQuestActive(25444), nil, "expired event gate is unknown")
    equal(corrections.hiddenQuests[25444], nil, "expiry restores ordinary fallback")
    s.reply({"E:61:0:0:1"}, "EVENTS,HEARTBEAT")
    equal(event.IsServerQuestActive(25444), true, "reconnection restores live event state")
    tests = tests + 1

    -- Pre-existing correction hides are restored rather than lost on capability removal.
    s.reply({}, "HEARTBEAT")
    corrections.hiddenQuests[25470] = true
    s.reply({"E:61:0:0:1"}, "EVENTS,HEARTBEAT")
    equal(corrections.hiddenQuests[25470], nil, "live active state overrides event fallback")
    s.reply({}, "HEARTBEAT")
    equal(corrections.hiddenQuests[25470], true, "original correction hide restored")
    tests = tests + 1
end

-- ICC state is personal raid context, not a global quest-pool selection.
do
    local ids = {24869, 24870, 24871, 24872, 24873, 24874, 24875, 24876, 24877, 24878, 24879, 24880}
    local families = {
        [24869] = {24869, 24875}, [24872] = {24872, 24880},
        [24873] = {24873, 24878}, [24874] = {24874, 24879},
    }
    local function iccRows(instance, difficulty, family, respiteReady, team)
        local rows = {"P:ICC_STATE:" .. instance .. ":" .. difficulty .. ":" .. family
            .. ":" .. (respiteReady and "1" or "0") .. ":" .. team}
        local active
        if family == 24870 then
            active = team == 0 and ({24871, 24876})[difficulty % 2 + 1]
                or ({24870, 24877})[difficulty % 2 + 1]
        elseif families[family] and (family ~= 24872 or respiteReady) then
            active = families[family][difficulty % 2 + 1]
        end
        for _, id in ipairs(ids) do rows[#rows + 1] = "I:" .. id .. ":" .. (id == active and "1" or "0") end
        return rows, active
    end

    -- Every difficulty and faction variant can be received without contaminating global pools.
    local s = setup()
    s.reply(iccRows(100, 0, 0, false, 0), "ICC,HEARTBEAT")
    equal(s.server:GetICCState().family, 0, "fresh raid has no weekly family yet")
    for _, id in ipairs(ids) do equal(s.server:IsICCQuestActive(id), false, "before Marrowgar gate " .. id) end
    equal(s.server:IsICCQuestActive(999), nil, "ordinary quest has no ICC gate")
    equal(#s.server:GetStateControlledQuests(), 12, "all twelve variants included in live availability")
    equal(s.server:IsPooledQuestActive(24869), nil, "ICC does not invent direct PoolMgr membership")
    s.env.SlashCmdList.QUESTIESERVER("icc")
    assert(printed(s, "[Server bridge] ICC:"):find("not selected", 1, true), "pre-Marrowgar diagnostic")
    for difficulty = 0, 3 do
        for team = 0, 1 do
            for _, family in ipairs({24869, 24870, 24872, 24873, 24874}) do
                local rows, active = iccRows(100, difficulty, family, true, team)
                s.reply(rows, "ICC,HEARTBEAT")
                equal(s.server:GetICCState().difficulty, difficulty, "reported raid difficulty")
                for _, id in ipairs(ids) do
                    equal(s.server:IsICCQuestActive(id), id == active, "ICC difficulty/family/faction gate " .. id)
                end
            end
        end
    end
    local state = s.server:GetICCState()
    state.family = 999
    equal(s.server:GetICCState().family, 24874, "public context is a copy")
    tests = tests + 1

    -- Independent addon connections follow different instances and retain saved choices on re-entry.
    local other = setup()
    s.reply(iccRows(100, 0, 24869, false, 0), "ICC,HEARTBEAT")
    other.reply(iccRows(200, 1, 24873, false, 1), "ICC,HEARTBEAT")
    equal(s.server:IsICCQuestActive(24869), true, "first raid's family")
    equal(other.server:IsICCQuestActive(24878), true, "second raid's family and size")
    equal(other.server:IsICCQuestActive(24869), false, "second raid cannot inherit first raid choice")
    s.reply({"P:ICC_STATE:0:0:0:0:0"}, "ICC,HEARTBEAT")
    equal(s.server:GetICCState().inside, false, "outside context reported explicitly")
    equal(s.server:IsICCQuestActive(24869), nil, "leaving raid restores unknown selection")
    equal(s.server:GetICCQuests(), nil, "no current-instance catalog outside raid")
    s.env.SlashCmdList.QUESTIESERVER("icc")
    assert(printed(s, "[Server bridge] ICC:"):find("outside the raid", 1, true), "outside diagnostic")
    equal(other.server:IsICCQuestActive(24878), true, "leaving first raid cannot affect another player")
    s.reply(iccRows(100, 0, 24869, false, 0), "ICC,HEARTBEAT")
    equal(s.server:IsICCQuestActive(24869), true, "re-entering a saved raid restores its choice")
    tests = tests + 1

    -- Respite remains selected but unavailable until Valithria is rescued.
    s.reply(iccRows(100, 2, 24872, false, 0), "ICC,HEARTBEAT")
    equal(s.server:GetICCState().family, 24872, "Respite selected while locked")
    equal(s.server:IsICCQuestActive(24872), false, "Respite waits for Valithria")
    s.env.SlashCmdList.QUESTIESERVER("icc")
    assert(printed(s, "[Server bridge] ICC: Respite unlock pending"), "unlock diagnostic")
    s.reply(iccRows(100, 2, 24872, true, 0), "ICC,HEARTBEAT")
    equal(s.server:IsICCQuestActive(24872), true, "Valithria rescue unlocks selected 10-player quest")
    equal(s.server:IsICCQuestActive(24880), false, "25-player variant remains inactive")
    tests = tests + 1

    -- Real availability and Journey checks preserve observations, personal filters and accepted quests.
    s = setup()
    local available, db, queries, drawn, calculate = availabilitySetup(s)
    for _, id in ipairs(ids) do db.questData[id] = true end
    available.RemoveQuestsForToday(38471, {24869})
    equal(available.IsUnavailableForCurrentReset(24869), true, "fallback NPC observation exists")
    s.reply(iccRows(100, 0, 0, false, 0), "ICC,HEARTBEAT")
    calculate()
    equal(drawn[24869], nil, "no weekly icon before selection")
    s.reply(iccRows(100, 0, 24869, false, 0), "ICC,HEARTBEAT")
    calculate()
    equal(drawn[24869], true, "selected weekly icon appears without talking to NPC")
    equal(drawn[24873], nil, "other family's icon hidden")
    equal(drawn[24875], nil, "other raid size hidden")
    assert(db.IsDoableVerbose(24873, false, true, true):find("ICC weekly quest inactive", 1, true),
        "Journey explains instance selection gate")
    available.MergeUnavailableQuestSnapshot({weekly = {{npcId = 38471, questIds = {24869}}}})
    equal(drawn[24869], true, "peer observations cannot override the current instance")
    s.env.Questie.db.char.hidden[24869] = true
    calculate()
    equal(drawn[24869], nil, "manual hiding preserved")
    s.env.Questie.db.char.hidden[24869] = nil
    queries[24869] = {blockedCondition = true}
    calculate()
    equal(drawn[24869], nil, "character conditions preserved")
    queries[24869] = {tooHigh = true}
    available.ResetLevelRequirementCache()
    calculate()
    equal(drawn[24869], nil, "level filters preserved")
    queries[24869] = nil
    available.ResetLevelRequirementCache()
    s.env.Questie.db.char.complete[24869] = true
    calculate()
    equal(drawn[24869], nil, "weekly completion preserved")
    s.env.Questie.db.char.complete[24869] = nil
    s.modules.QuestiePlayer.currentQuestlog[24873] = {Objectives = {}}
    equal(db.IsDoable(24873), true, "accepted quest survives a different instance choice")
    assert(db.IsDoableVerbose(24873, false, true, true):find("Player is on quest", 1, true),
        "Journey retains accepted status")
    tests = tests + 1

    -- Direct custom pool membership still cannot bypass or be bypassed by the instance rule.
    local rows = iccRows(100, 0, 24869, false, 0)
    rows[#rows + 1], rows[#rows + 2] = "Q:24869:10000:0", "Q:24873:10000:1"
    s.reply(rows, "ICC,QUESTPOOLS,HEARTBEAT")
    equal(s.server:GetQuestAvailabilityState(24869), false, "inactive custom pool overrides permitted instance")
    equal(s.server:GetQuestAvailabilityState(24873), false, "selected custom pool cannot bypass inactive family")
    equal(#s.server:GetStateControlledQuests(), 12, "combined catalog deduplicates quest IDs")
    tests = tests + 1

    -- Repeated combined lookups use one clock read, preserving false/true/unknown
    -- across overlapping gates and expiry even before the frame cleanup runs.
    do
        local combined = setup()
        equal(combined.server:GetQuestAvailabilityState(999), nil, "no snapshot keeps availability unknown")
        local rows = iccRows(100, 0, 24869, false, 0)
        for _, row in ipairs({"Q:24869:10000:0", "Q:24873:10000:1", "P:WG_STATE:1:0:1",
            "R:13154:0", "R:13196:1", "Q:13154:385:1", "Q:13196:9000:0", "Q:13830:5676:1"}) do
            rows[#rows + 1] = row
        end
        combined.reply(rows, "ICC,WINTERGRASP,QUESTPOOLS,HEARTBEAT")
        local clockReads, getTime = 0, combined.env.GetTime
        combined.env.GetTime = function() clockReads = clockReads + 1; return getTime() end
        for _ = 1, 100 do
            equal(combined.server:GetQuestAvailabilityState(24869), false, "inactive pool overrides active ICC gate")
            equal(combined.server:GetQuestAvailabilityState(24873), false, "inactive ICC overrides active pool gate")
            equal(combined.server:GetQuestAvailabilityState(13154), false, "inactive Wintergrasp overrides active pool gate")
            equal(combined.server:GetQuestAvailabilityState(13196), false, "inactive pool overrides active Wintergrasp gate")
            equal(combined.server:GetQuestAvailabilityState(13830), true, "active pool with no other gates")
            equal(combined.server:GetQuestAvailabilityState(999), nil, "unreported quest keeps fallback")
        end
        equal(clockReads, 600, "combined availability checks freshness once per lookup")
        combined.elapse(29)
        equal(combined.server:GetQuestAvailabilityState(13830), true, "snapshot remains fresh before deadline")
        combined.elapse(1)
        for _, id in ipairs({24869, 24873, 13154, 13196, 13830}) do
            equal(combined.server:GetQuestAvailabilityState(id), nil, "expired combined gate keeps fallback before frame cleanup")
        end
        tests = tests + 1
    end

    s.reply(iccRows(100, 0, 24869, false, 0), "ICC,HEARTBEAT")
    s.reply({"P:ICC_STATE:0:0:0:0:0"}, "ICC,HEARTBEAT")
    equal(available.IsUnavailableForCurrentReset(24869), true, "leaving restores original observation")
    s.reply(iccRows(100, 0, 24869, false, 0), "ICC,HEARTBEAT")
    s.reply({}, "HEARTBEAT")
    equal(s.server:IsICCQuestActive(24869), nil, "disabled ICC restores fallback")
    equal(available.IsUnavailableForCurrentReset(24869), true, "disabled feature retains observation history")
    s.reply(iccRows(100, 0, 24869, false, 0), "ICC,HEARTBEAT")
    s.advance(31)
    equal(s.server:GetICCState(), nil, "expired instance state unavailable")
    equal(available.IsUnavailableForCurrentReset(24869), true, "expiry restores fallback")
    s.reply({"P:ICC_STATE:?:?:?:?:?"}, "ICC,HEARTBEAT")
    equal(s.server:IsICCQuestActive(24869), nil, "unsupported/unobserved script stays unknown")
    tests = tests + 1

    -- Reject malformed state atomically rather than replacing a known selection with partial gates.
    s = setup()
    s.reply(iccRows(100, 0, 24869, false, 0), "ICC,HEARTBEAT")
    for _, rows in ipairs({
        {"I:24869:1"}, {"P:ICC_STATE:100:0:24869:0:0"},
        {"P:ICC_STATE:100:0:24869:0:0", "I:24875:1"},
        {"P:ICC_STATE:100:0:24869:0:0", "I:24869:1", "I:24869:0"},
        {"P:ICC_STATE:0:0:0:0:0", "I:24869:0"},
        {"P:ICC_STATE:?:?:?:?:?", "I:24869:0"},
        {"P:ICC_STATE:?:0:?:?:?"}, {"P:ICC_STATE:0:1:0:0:0"},
        {"P:ICC_STATE:100:4:24869:0:0", "I:24869:1"},
        {"P:ICC_STATE:100:0:24869:2:0", "I:24869:1"},
        {"P:ICC_STATE:100:0:24869:0:2", "I:24869:1"},
        {"P:ICC_STATE:4294967296:0:24869:0:0", "I:24869:1"},
        {"P:ICC_STATE:100:0:24869:0:0", "I:0:1"},
        {"P:ICC_STATE:100:0:24869:0:0", "I:24869:2"},
        {"P:ICC_STATE:100:0:24869:0:0", "I:24869:1", "P:ICC_STATE:100:0:24869:0:0"},
    }) do
        s.reply(rows, "ICC,HEARTBEAT")
        equal(s.server:IsICCQuestActive(24869), true, "bad ICC batch retains previous complete state")
    end
    s.reply(iccRows(200, 0, 24873, false, 0), "HEARTBEAT")
    equal(s.server:GetICCState().instance, 100, "unadvertised ICC rows rejected")
    s.reply(iccRows(200, 0, 24873, false, 0), "ICC,HEARTBEAT", "Imposter")
    equal(s.server:GetICCState().instance, 100, "wrong sender cannot change instance")
    tests = tests + 1

    -- Travel invalidates gates immediately and changes tokens to reject old replies/heartbeats.
    s = setup()
    s.env.IsInInstance = function() return true, "raid" end
    local rows = iccRows(100, 0, 24869, false, 0)
    rows[#rows + 1] = "E:61:0:0:0"
    s.reply(rows, "ICC,EVENTS,HEARTBEAT")
    local oldToken = s.messages[#s.messages].payload:match(wire("^WATCH") .. "([^~]+)~")
    local oldHeartbeat = s.heartbeat()
    s.event("PLAYER_ENTERING_WORLD")
    equal(s.server:IsICCQuestActive(24869), nil, "travel clears old instance gate immediately")
    equal(s.server:GetQuestAvailabilityState(24869), nil, "combined availability immediately discards old raid gate")
    equal(s.server:IsEventActive(61), false, "travel preserves fresh global event state")
    s.receive(oldHeartbeat)
    equal(s.server:GetICCState(), nil, "old heartbeat cannot restore raid context")
    s.advance(2)
    local newToken = s.messages[#s.messages].payload:match(wire("^WATCH") .. "([^~]+)~")
    assert(newToken and newToken ~= oldToken, "instance travel requests new token")
    s.receive(wire("BEGIN") .. oldToken .. "~999~00000120~1~1~" .. CATALOG .. "~0")
    s.receive(wire("PART") .. oldToken .. "~999~1~P:ICC_STATE:0:0:0:0:0")
    s.receive(wire("END") .. oldToken .. "~999")
    equal(s.server:GetICCState(), nil, "in-flight old snapshot rejected")
    s.reply(iccRows(200, 1, 24873, false, 0), "ICC,HEARTBEAT")
    equal(s.server:GetICCState().instance, 200, "new instance confirmed")
    equal(s.server:IsICCQuestActive(24878), true, "new raid choice replaces old choice")
    equal(s.server:IsICCQuestActive(24869), false, "old choice inactive in new raid")
    equal(s.server:GetQuestAvailabilityState(24878), true, "combined availability uses new raid choice")
    equal(s.server:GetQuestAvailabilityState(24869), false, "combined availability rejects old raid choice")
    s.env.IsInInstance = function() return false, "none" end
    s.event("ZONE_CHANGED_NEW_AREA")
    equal(s.server:IsICCQuestActive(24878), nil, "leaving clears old raid choice")
    equal(s.server:GetQuestAvailabilityState(24878), nil, "combined availability immediately discards departed raid gate")
    s.advance(2)
    s.reply({"P:ICC_STATE:0:0:0:0:0"}, "ICC,HEARTBEAT")
    equal(s.server:GetICCState().inside, false, "outside state confirmed after travel")
    tests = tests + 1
end

-- Load the actual completion/reset compatibility code with a deterministic clock
-- and cancellable timers. The server clock deliberately differs by six hours.
local RESET_EPOCH = 1791388800
local function resetRows(weekly, monthly, serverTime)
    return {"P:QUEST_RESETS:" .. weekly .. ":" .. monthly,
        "P:SERVER_TIME:" .. (serverTime or RESET_EPOCH)}
end

local function resetSetup(state, character)
    local env, compat = state.env, state.env.QuestieCompat
    env.time, env.date, env.bit = os.time, os.date, bit32
    env.ERR_QUEST_COMPLETE_S, env.DAILY_QUESTS_REMAINING = "%s completed.", "%d dailies remaining"
    env.Questie.db.char = character or {complete = {}, weekly = {}, monthly = {}, daily = {}}
    env.Questie.db.profile.resetDailyQuests = true
    env.Questie.db.profile.weeklyResetHour = 6
    env.Questie.started = true
    env.Questie.Debug = function() end
    env.GetQuestLogTitle = function() end
    env.QuestieLoader:ImportModule("QuestieJourney").RefreshCompletionView = function() end
    local draws, timers = 0, {}
    state.modules.AvailableQuests.CalculateAndDrawAll = function() draws = draws + 1 end
    local db = state.modules.QuestieDB
    db.IsWeeklyQuest = function(id) return id == 10 end
    db.IsMonthlyQuest = function(id) return id == 20 end
    db.IsDailyQuest = function(id) return id == 30 end
    db.IsRepeatable = function(id) return id == 10 or id == 20 or id == 30 end
    compat.GetServerTime = function()
        local timestamp = RESET_EPOCH + 21600 + env.GetTime()
        local currentDate = os.date("*t", timestamp)
        currentDate.weekday = currentDate.wday
        return timestamp, currentDate
    end
    compat.C_Timer = {After = function(delay, callback)
        assert(delay > 0 and delay <= 1800, "bounded positive timer")
        local timer = {due = env.GetTime() + delay, callback = callback}
        timer.Cancel = function() timer.cancelled = true end
        timers[#timers + 1] = timer
        return timer
    end}
    env.QuestieLoader.StampLoadBoundary = function() end
    assert(loadfile("Compat/QuestLog.lua", "t", env))()
    assert(loadfile("Compat/QuestResets.lua", "t", env))()
    assert(loadfile("Compat/QuestRewardCompletion.lua", "t", env))()
    return {
        char = env.Questie.db.char, compat = compat,
        draws = function() return draws end,
        runTimers = function()
            local due = {}
            for _, timer in ipairs(timers) do
                if not timer.cancelled and timer.due <= env.GetTime() then
                    timer.cancelled = true
                    due[#due + 1] = timer.callback
                end
            end
            for _, callback in ipairs(due) do callback() end
        end,
    }
end

-- Heartbeats renew freshness without moving the original server clock sample.
do
    local state = setup()
    state.reply(resetRows(RESET_EPOCH + 100, RESET_EPOCH + 1000), "RESETS,HEARTBEAT")
    state.advance(10)
    state.heartbeat()
    equal(state.server:GetQuestResetTimes().serverTime, RESET_EPOCH + 10, "clock advances across heartbeat")
    state.advance(10)
    state.heartbeat()
    equal(state.server:GetQuestResetTimes().serverTime, RESET_EPOCH + 20, "heartbeat does not rebase sample")
    state.env.SlashCmdList.QUESTIESERVER("resets")
    assert(printed(state, "[Server bridge] Weekly quest reset:"):find("in 80s", 1, true), "reset countdown")
    state.advance(31)
    equal(state.server:GetQuestResetTimes(), nil, "expired timing unavailable")
    state.env.SlashCmdList.QUESTIESERVER("resets")
    assert(printed(state, "[Server bridge] Server quest reset timing unavailable"), "fallback diagnostic")
    tests = tests + 1
end

-- Only complete, advertised, valid timing batches can replace live reset data.
do
    local state = setup()
    state.reply(resetRows(RESET_EPOCH + 100, RESET_EPOCH + 1000), "RESETS,HEARTBEAT")
    local invalid = {
        {"P:QUEST_RESETS:0:100", "P:SERVER_TIME:100"},
        {"P:QUEST_RESETS:100:0", "P:SERVER_TIME:100"},
        {"P:QUEST_RESETS:4294967296:100", "P:SERVER_TIME:100"},
        {"P:QUEST_RESETS:100:200", "P:SERVER_TIME:0"},
        {"P:QUEST_RESETS:100:200", "P:SERVER_TIME:-1"},
        {"P:QUEST_RESETS:100:200"}, {"P:SERVER_TIME:100"},
        {"P:QUEST_RESETS:100:200", "P:SERVER_TIME:100", "P:SERVER_TIME:101"},
        {"P:QUEST_RESETS:100:200", "P:QUEST_RESETS:100:200", "P:SERVER_TIME:100"},
    }
    for _, rows in ipairs(invalid) do
        state.reply(rows, "RESETS,HEARTBEAT")
        equal(state.server:GetQuestResetTimes().weekly, RESET_EPOCH + 100, "malformed timing preserves old batch")
    end
    state.reply(resetRows(100, 200, 50), "HEARTBEAT")
    equal(state.server:GetQuestResetTimes().weekly, RESET_EPOCH + 100, "unadvertised timing rejected")
    state.reply(resetRows(100, 200, 50), "RESETS,HEARTBEAT", "Imposter")
    equal(state.server:GetQuestResetTimes().weekly, RESET_EPOCH + 100, "wrong sender timing rejected")
    tests = tests + 1
end

-- First adoption corrects a guessed deadline without deleting completions.
do
    local state = setup()
    local reset = resetSetup(state)
    reset.char.weekly, reset.char.monthly = {[10] = true}, {[20] = true}
    reset.char.complete = {[10] = true, [20] = true, [30] = true, [40] = true}
    reset.char.weeklyResetTime, reset.char.monthlyResetTime = RESET_EPOCH - 1, RESET_EPOCH - 1
    state.reply(resetRows(RESET_EPOCH + 100, RESET_EPOCH + 1000), "RESETS,HEARTBEAT")
    equal(reset.char.complete[10], true, "adoption preserves weekly completion")
    equal(reset.char.complete[20], true, "adoption preserves monthly completion")
    equal(reset.char.weeklyResetTime, RESET_EPOCH + 21600 + 100, "deadline translated to fallback clock")
    equal(reset.char.serverQuestResetTimes.weekly, RESET_EPOCH + 100, "Unix marker retained")
    equal(state.profile.weeklyResetDay, nil, "user reset day not overwritten")
    tests = tests + 1
end

-- Crossing the deadline waits for the actual server rollover, then clears once.
do
    local state = setup()
    local reset = resetSetup(state)
    state.reply(resetRows(RESET_EPOCH + 10, RESET_EPOCH + 100), "RESETS,HEARTBEAT")
    reset.compat.SetQuestComplete(10)
    reset.compat.SetQuestComplete(20)
    reset.char.complete[30], reset.char.complete[40] = true, true
    state.elapse(11)
    reset.runTimers()
    equal(reset.char.complete[10], true, "deadline alone does not clear completion")
    state.reply(resetRows(RESET_EPOCH + 604810, RESET_EPOCH + 100, RESET_EPOCH + 11), "RESETS,HEARTBEAT")
    equal(reset.char.complete[10], nil, "weekly rollover clears completion")
    equal(reset.char.weekly[10], nil, "weekly history cleared")
    equal(reset.char.complete[20], true, "weekly rollover leaves monthly completion")
    equal(reset.char.complete[30], true, "daily completion unaffected")
    equal(reset.char.complete[40], true, "ordinary completion unaffected")
    reset.compat.SetQuestComplete(10)
    state.reply(resetRows(RESET_EPOCH + 604810, RESET_EPOCH + 100, RESET_EPOCH + 11), "RESETS,HEARTBEAT")
    equal(reset.char.complete[10], true, "duplicate snapshot does not clear current cycle")
    state.elapse(90)
    state.reply(resetRows(RESET_EPOCH + 604810, RESET_EPOCH + 2592100, RESET_EPOCH + 101), "RESETS,HEARTBEAT")
    equal(reset.char.complete[20], nil, "monthly rollover clears completion")
    equal(reset.char.monthly[20], nil, "monthly history cleared")
    equal(reset.char.complete[10], true, "monthly rollover leaves current weekly completion")
    assert(reset.draws() >= 2, "availability redrawn for each reset")
    tests = tests + 1
end

-- Changing a future schedule reschedules without treating it as a completed reset.
do
    local state = setup()
    local reset = resetSetup(state)
    state.reply(resetRows(RESET_EPOCH + 10, RESET_EPOCH + 100), "RESETS,HEARTBEAT")
    reset.compat.SetQuestComplete(10)
    state.elapse(5)
    state.reply(resetRows(RESET_EPOCH + 20, RESET_EPOCH + 100, RESET_EPOCH + 5), "RESETS,HEARTBEAT")
    state.elapse(6)
    reset.runTimers()
    equal(reset.char.complete[10], true, "cancelled old deadline cannot clear history")
    equal(reset.char.serverQuestResetTimes.weekly, RESET_EPOCH + 20, "replacement deadline recorded")
    tests = tests + 1
end

-- Each returning character catches up independently from its own saved deadline.
do
    local characters = {}
    for index = 1, 2 do
        local state = setup()
        local reset = resetSetup(state)
        state.reply(resetRows(RESET_EPOCH + 10, RESET_EPOCH + 100), "RESETS,HEARTBEAT")
        reset.compat.SetQuestComplete(10)
        reset.compat.SetQuestComplete(20)
        characters[index] = reset.char
    end
    for _, char in ipairs(characters) do
        local state = setup()
        local reset = resetSetup(state, char)
        state.reply(resetRows(RESET_EPOCH + 604810, RESET_EPOCH + 2592100, RESET_EPOCH + 101), "RESETS,HEARTBEAT")
        equal(reset.char.complete[10], nil, "offline weekly catch-up")
        equal(reset.char.complete[20], nil, "offline monthly catch-up")
    end
    tests = tests + 1
end

-- Disabling/losing the capability preserves entries and lets fallback timers continue.
do
    for _, expire in ipairs({false, true}) do
        local state = setup()
        local reset = resetSetup(state)
        state.reply(resetRows(RESET_EPOCH + 100, RESET_EPOCH + 1000), "RESETS,HEARTBEAT")
        reset.compat.SetQuestComplete(10)
        reset.compat.SetQuestComplete(20)
        if expire then state.advance(31) else state.reply({}, "HEARTBEAT") end
        equal(state.server:GetQuestResetTimes(), nil, "timing capability removed")
        equal(reset.char.complete[10], true, "removal preserves weekly history")
        equal(reset.char.complete[20], true, "removal preserves monthly history")
        state.elapse(101)
        reset.runTimers()
        equal(reset.char.complete[10], nil, "fallback timer clears due weekly history")
        equal(reset.char.complete[20], true, "fallback does not clear future monthly history")
    end
    tests = tests + 1
end

-- Fallback weekly migration is per-character; disabled automatic resets are respected.
do
    local state = setup()
    local reset = resetSetup(state)
    reset.char.weekly[10], reset.char.complete[10] = true, true
    state.profile.weeklyResetTime = RESET_EPOCH + 21500
    reset.compat.ResetWeeklyQuests()
    equal(reset.char.complete[10], true, "startup waits briefly for authoritative timing")
    state.elapse(5)
    reset.runTimers()
    equal(reset.char.complete[10], nil, "expired legacy weekly marker migrated and cleared")
    assert(reset.char.weeklyResetTime > reset.compat.GetServerTime(), "next weekly fallback calculated")
    reset.char.complete[10], reset.char.weekly[10] = true, true
    state.profile.resetDailyQuests = false
    state.reply(resetRows(RESET_EPOCH + 10, RESET_EPOCH + 100), "RESETS,HEARTBEAT")
    state.elapse(101)
    reset.runTimers()
    equal(reset.char.complete[10], true, "disabled auto reset preserves history")
    tests = tests + 1
end

-- A late first snapshot corrects an expired guess before it can delete history.
do
    local state = setup()
    local reset = resetSetup(state)
    reset.char.weeklyResetTime = RESET_EPOCH
    reset.char.monthlyResetTime = RESET_EPOCH
    reset.char.weekly[10], reset.char.monthly[20] = true, true
    reset.char.complete[10], reset.char.complete[20] = true, true
    reset.compat.RefreshServerQuestResets()
    state.elapse(4)
    reset.runTimers()
    equal(reset.char.complete[10], true, "expired weekly guess retained before handshake")
    equal(reset.char.complete[20], true, "expired monthly guess retained before handshake")
    state.reply(resetRows(RESET_EPOCH + 100, RESET_EPOCH + 1000, RESET_EPOCH + 4), "RESETS,HEARTBEAT")
    state.elapse(2)
    reset.runTimers()
    equal(reset.char.complete[10], true, "first snapshot corrects weekly deadline without deletion")
    equal(reset.char.complete[20], true, "first snapshot corrects monthly deadline without deletion")
    tests = tests + 1
end

-- Completion queries cannot re-merge old periodic entries after a server rollover.
do
    local state = setup()
    local reset = resetSetup(state)
    state.env.GetQuestResetTime = function() return 3600 end
    state.env.GetQuestsCompleted = function(completed)
        completed[10], completed[20], completed[40] = true, true, true
    end
    state.modules.QuestiePlayer.GetPlayerLevel = function() return 80 end
    reset.compat.Merge = function(destination, source)
        for key, value in pairs(source) do destination[key] = value end
    end
    state.reply(resetRows(RESET_EPOCH + 10, RESET_EPOCH + 100), "RESETS,HEARTBEAT")
    reset.compat.SetQuestComplete(10)
    reset.compat.SetQuestComplete(20)
    reset.compat:QUEST_QUERY_COMPLETE("QUEST_QUERY_COMPLETE")
    equal(reset.compat.IsQuestCompletedOnServer(10), true, "raw weekly completion cached")
    equal(reset.compat.IsQuestCompletedOnServer(20), true, "raw monthly completion cached")
    state.reply(resetRows(RESET_EPOCH + 604810, RESET_EPOCH + 2592100, RESET_EPOCH + 101), "RESETS,HEARTBEAT")
    equal(reset.compat.IsQuestCompletedOnServer(10), false, "rollover clears raw weekly cache")
    equal(reset.compat.IsQuestCompletedOnServer(20), false, "rollover clears raw monthly cache")
    equal(reset.char.complete[40], true, "rollover preserves queried ordinary quest")
    state.env.GetQuestsCompleted = function(completed) completed[40] = true end
    reset.compat:QUEST_QUERY_COMPLETE("QUEST_QUERY_COMPLETE")
    equal(reset.char.complete[10], nil, "query does not re-merge expired weekly completion")
    equal(reset.char.complete[20], nil, "query does not re-merge expired monthly completion")
    tests = tests + 1
end

-- Phase visibility is local, authoritative, and independent of quest eligibility.
local phaseMasks = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 16, 19, 32, 35, 51, 64, 65, 66, 71,
    128, 129, 131, 175, 192, 193, 194, 195, 196, 197, 198, 204, 231, 243, 255, 256, 257,
    384, 448, 449, 510, 511, 65535, 2147483647, 4294967295}
local function phaseRows(mask, normal, captured, shared, everywhere, map, area, zone)
    map, area, zone = map or 571, area or 4477, zone or 210
    local rows = {"P:PHASE_CONTEXT:" .. map .. ":" .. area .. ":" .. mask .. ":" .. zone}
    local overrides = {[1] = normal, [2] = captured, [3] = shared, [4294967295] = everywhere}
    for _, spawnMask in ipairs(phaseMasks) do
        rows[#rows + 1] = "F:" .. area .. ":" .. spawnMask .. ":" .. (overrides[spawnMask] or "1")
    end
    return rows
end
do
    local state = setup()
    local server = state.server
    local contextReads, visibilityReads, clockReads = 0, 0, 0
    local getContext, getVisibility, getTime = server.GetPhaseContext, server.GetSpawnPhaseVisibility, state.env.GetTime
    server.GetPhaseContext = function(...)
        contextReads = contextReads + 1
        return getContext(...)
    end
    server.GetSpawnPhaseVisibility = function(...)
        visibilityReads = visibilityReads + 1
        return getVisibility(...)
    end
    state.env.GetTime = function() clockReads = clockReads + 1; return getTime() end
    local function compare()
        local context = getContext(server)
        local expected = "unknown"
        if server:GetPhaseRegion(context) then
            local parts = {tostring(context.map), tostring(context.area), tostring(context.zone), tostring(context.mask)}
            for _, mask in ipairs(phaseMasks) do
                parts[#parts + 1] = tostring(getVisibility(server, context.map, context.area, mask))
            end
            expected = table.concat(parts, ":")
        end
        contextReads, visibilityReads, clockReads = 0, 0, 0
        equal(server:GetPhaseVisibilityKey(), expected, "phase key preserves all public visibility decisions")
        equal(contextReads, 1, "phase key reads one context")
        equal(visibilityReads, 0, "phase key avoids per-mask public getter calls")
        assert(clockReads <= 1, "phase key checks freshness at most once")
        if context then equal(clockReads, 1, "fresh context still requires a freshness check") end
    end
    compare()
    state.reply(phaseRows(1, "1", "0", "0", "0"), "PHASES,HEARTBEAT"); compare()
    local key = server:GetPhaseVisibilityKey()
    state.advance(10); state.heartbeat(); compare()
    equal(server:GetPhaseVisibilityKey(), key, "heartbeat retains the same phase key")
    state.reply(phaseRows(2, "0", "1"), "PHASES,HEARTBEAT", nil, nil, "END"); compare()
    equal(server:GetPhaseVisibilityKey(), key, "incomplete phase batch cannot change key")
    state.event("ZONE_CHANGED"); compare()
    equal(server:GetPhaseVisibilityKey(), "unknown", "pending context cannot expose old decisions")
    state.advance(2)
    state.reply(phaseRows(4294967295, "0", "1"), "PHASES,HEARTBEAT"); compare()
    assert(server:GetPhaseVisibilityKey() ~= key, "new raw mask and decisions replace the key")
    state.reply(phaseRows(1, "1", "0", nil, nil, 571, 4508, 210), "PHASES,HEARTBEAT"); compare()
    state.reply({"P:PHASE_CONTEXT:0:87:1:12"}, "PHASES,HEARTBEAT"); compare()
    equal(server:GetPhaseVisibilityKey(), "unknown", "unsupported region keeps static fallback")
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT")
    state.elapse(30); compare()
    equal(server:GetPhaseVisibilityKey(), "unknown", "phase key expires before frame cleanup")
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT"); compare()
    state.reply({}, "HEARTBEAT"); compare()
    equal(server:GetPhaseVisibilityKey(), "unknown", "capability removal clears the phase key")
    tests = tests + 1
end

do
    local filter = setup().modules.Phasing
    local localSpawn = {[210] = {{10, 20, 0, 1, 571, 2, 4477}}}
    local hidden = {map = 571, area = 4477, hidden = {[2] = true}}
    local visible = {map = 571, area = 4477, hidden = {}}
    equal(filter.HasSpawnVisibilityChanges(localSpawn, nil, hidden), true, "new hidden decision changes local location")
    equal(filter.HasSpawnVisibilityChanges(localSpawn, hidden, nil), true, "unknown state restores a hidden location")
    equal(filter.HasSpawnVisibilityChanges(localSpawn, nil, visible), false, "reported visible matches static fallback")
    equal(filter.HasSpawnVisibilityChanges(localSpawn, hidden, hidden), false, "identical visibility keeps locations")
    equal(filter.HasSpawnVisibilityChanges(localSpawn, nil, {map = 530, area = 4477, hidden = {[2] = true}}), false,
        "another map cannot change local location")
    equal(filter.HasSpawnVisibilityChanges(localSpawn, nil, {map = 571, area = 4501, hidden = {[2] = true}}), false,
        "another area cannot change local location")
    equal(filter.HasSpawnVisibilityChanges({[12] = {{10, 20}}}, hidden, nil), false,
        "ordinary townsfolk never participate in server phase redraws")
    tests = tests + 1
end
do
    local state = setup()
    state.env.bit = bit32
    assert(loadfile("Modules/Phasing.lua", "t", state.env))()
    local filter = state.modules.Phasing
    local normal = {10, 20, 0, 1, 571, 1, 4477}
    local phased = {11, 21, 0, 1, 571, 2, 4477}
    equal(filter.IsSpawnDataVisible(normal), true, "no capability keeps ordinary spawn")
    equal(filter.IsSpawnDataVisible(phased), true, "no capability keeps phased spawn")
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT")
    equal(filter.IsSpawnDataVisible(normal), true, "phase 1 location visible")
    equal(filter.IsSpawnDataVisible(phased), false, "phase 2 location hidden")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 571, 2, 4501}), true, "other story region unaffected")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 530, 2, 4477}), true, "other map unaffected")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 571, 1024, 4477}), true, "unknown mask keeps fallback")
    equal(filter.IsSpawnDataVisible({10, 20}), true, "unannotated coordinates unchanged")
    state.reply(phaseRows(2, "0", "1"), "PHASES,HEARTBEAT")
    equal(filter.IsSpawnDataVisible(normal), false, "phase transition hides old location")
    equal(filter.IsSpawnDataVisible(phased), true, "phase transition shows new location")
    -- The server can use custom exact-equality policy; don't reconstruct decisions from the raw mask.
    state.reply(phaseRows(2, "1", "0", "0", "0"), "PHASES,HEARTBEAT")
    equal(filter.IsSpawnDataVisible(normal), true, "server decision wins over bit-overlap guess")
    equal(filter.IsSpawnDataVisible(phased), false, "authoritative false retained")
    state.reply(phaseRows(2, "0", "1", nil, nil, 571, 4501, 210), "PHASES,HEARTBEAT")
    equal(filter.IsSpawnDataVisible(normal), true, "adjacent area keeps remote locations")
    equal(filter.IsSpawnDataVisible(phased), true, "adjacent area does not infer remote phase")
    state.reply(phaseRows(2, "0", "1"), "PHASES,HEARTBEAT")
    state.event("ZONE_CHANGED")
    equal(state.server:GetPhaseContext(), nil, "area transition invalidates previous context immediately")
    equal(filter.IsSpawnDataVisible(normal), true, "pending area context falls back")
    state.advance(2)
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT")
    equal(filter.IsSpawnDataVisible(phased), false, "new context replaces old area state")
    state.advance(31)
    equal(filter.IsSpawnDataVisible(phased), true, "expired bridge restores fallback")
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT")
    state.reply({}, "HEARTBEAT")
    equal(filter.IsSpawnDataVisible(phased), true, "disabled capability restores fallback")
    tests = tests + 1
end
do
    for _, rows in ipairs({
        {"P:PHASE_CONTEXT:571:4477:1:210"}, -- missing decisions
        {"F:4477:1:1"}, -- missing context
        {"P:PHASE_CONTEXT:571:4501:1:210", "F:4477:1:1"}, -- wrong area
        {"P:PHASE_CONTEXT:530:4477:1:210", "F:4477:1:1"}, -- wrong map
        {"P:PHASE_CONTEXT:571:4477:4294967296:210"}, -- invalid uint32
        {"P:PHASE_CONTEXT:571:4477:1:65536"}, -- invalid zone
    }) do
        local state = setup()
        state.reply(rows, "PHASES,HEARTBEAT")
        equal(state.server:GetPhaseContext(), nil, "incomplete or cross-region phase batch rejected")
    end
    local state = setup()
    local rows = phaseRows(1, "1", "0")
    rows[#rows + 1] = "F:4477:1:0"
    state.reply(rows, "PHASES,HEARTBEAT")
    equal(state.server:GetPhaseContext(), nil, "duplicate phase decisions rejected")
    tests = tests + 1
end
do
    local state = setup()
    local dirty, manual, quests = 0, 0, 0
    local comparisons, compare = 0, state.modules.Phasing.HasSpawnVisibilityChanges
    state.modules.Phasing.HasSpawnVisibilityChanges = function(...)
        comparisons = comparisons + 1
        return compare(...)
    end
    local spawns = {[210] = {{10, 20, 0, 1, 571, 1, 4477}, {11, 21, 0, 1, 571, 2, 4477}}}
    state.modules.AvailableQuests.InvalidateSpawnVisibility = function(affected)
        if affected(spawns) then dirty = dirty + 1 end
    end
    state.modules.QuestieMap = {
        RefreshDynamicStarterLocations = function(_, affected) affected(spawns) end,
        RefreshDynamicManualNotes = function(_, affected)
            if affected(spawns) then manual = manual + 1 end
        end,
    }
    state.modules.QuestieQuest = {RefreshSpawnVisibility = function(_, affected)
        if affected(spawns) then quests = quests + 1 end
    end}
    state.env.Questie.started = true
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT")
    equal(dirty, 1, "first context invalidates starter caches")
    equal(manual, 1, "first context refreshes manual locations")
    equal(quests, 1, "first context refreshes accepted quest locations")
    equal(comparisons, 1, "shared spawn table is compared once across available, manual and accepted consumers")
    state.advance(10); state.heartbeat()
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT")
    equal(dirty, 1, "unchanged snapshots and heartbeats do not redraw")
    state.reply(phaseRows(7, "1", "0"), "PHASES,HEARTBEAT")
    equal(comparisons, 2, "a false visibility result is shared across consumers during this refresh")
    equal(dirty, 1, "different raw mask with same visibility does not dirty starter caches")
    state.reply(phaseRows(2, "0", "1"), "PHASES,HEARTBEAT")
    equal(dirty, 2, "phase transition replaces locations even when quest gates stay unchanged")
    equal(comparisons, 3, "next refresh recomputes previously cached false result")
    state.advance(31)
    equal(manual, 3, "expiry refreshes manual fallback")
    equal(quests, 3, "expiry refreshes accepted quest fallback")
    equal(comparisons, 4, "expiry compares shared data once with unknown context")
    tests = tests + 1
end

do
    local state = setup()
    local available, db = availabilitySetup(state)
    local function upvalue(name)
        for index = 1, 100 do
            local key, value = debug.getupvalue(available.InvalidateSpawnVisibility, index)
            if key == name then return value end
            if not key then break end
        end
        error("missing visibility upvalue: " .. name)
    end
    local current, pending = upvalue("availableQuests"), upvalue("nextAvailableQuests")
    current[1000], current[1001], current[1003], current[1004], current[1005], current[1007] = true, true, true, true, true, true
    pending[1000], pending[1002], pending[1003], pending[1004], pending[1006] = true, true, true, true, true
    local shared, ordinary = {[210] = {{10, 20, 0, 1, 571, 2, 4477}}}, {[12] = {{30, 40}}}
    local quests = {[1000] = {Starts = {NPC = {101}}}, [1001] = {Starts = {NPC = {101}}},
        [1002] = {Starts = {GameObject = {101}}}, [1003] = {Starts = {NPC = {102}}},
        [1004] = {Starts = {GameObject = {101}}}, [1005] = {Starts = {NPC = {999}, GameObject = {999}}},
        [1006] = {Starts = {NPC = {999}, GameObject = {999}}}, [1007] = {Starts = {NPC = {101}, GameObject = {2}}}}
    local queries, npcCalls, objectCalls, dynamicCalls, affectedCalls = {}, {}, {}, 0, 0
    local entitySpawns, restored = shared, false
    db.GetQuestStartInfo = function(id) queries[id] = (queries[id] or 0) + 1; return quests[id] end
    db.GetNPC = function(_, id)
        npcCalls[id] = (npcCalls[id] or 0) + 1
        if id == 999 then return restored and {spawns = shared} or nil end
        return {spawns = id == 101 and entitySpawns or ordinary}
    end
    db.GetObject = function(_, id)
        objectCalls[id] = (objectCalls[id] or 0) + 1
        if id == 999 then return nil end
        if id == 2 then return {spawns = ordinary} end
        local copy = {}
        for zone, points in pairs(entitySpawns) do copy[zone] = points end
        return {spawns = copy}
    end
    local hasDynamic = state.modules.Phasing.HasDynamicSpawns
    state.modules.Phasing.HasDynamicSpawns = function(spawns)
        dynamicCalls = dynamicCalls + 1
        return hasDynamic(spawns)
    end
    local dirty = upvalue("dirtySpawnVisibility")
    local hidden = {map = 571, area = 4477, hidden = {[2] = true}}
    for pass = 1, 3 do
        queries, npcCalls, objectCalls, dynamicCalls, affectedCalls = {}, {}, {}, 0, 0
        for id in pairs(quests) do dirty[id] = nil end
        local changed = pass ~= 2
        local previous
        if not changed then previous = hidden end
        available.InvalidateSpawnVisibility(function(spawns)
            affectedCalls = affectedCalls + 1
            return state.modules.Phasing.HasSpawnVisibilityChanges(spawns, previous, hidden)
        end)
        for id in pairs(quests) do equal(queries[id], 1, "quest union visits each ID once across both buffers") end
        equal(dynamicCalls, 0, "phase predicate avoids preliminary dynamic classification")
        equal(affectedCalls, 3, "shared spawn tables cache false and true comparisons; decoded object spawns are read once")
        for _, id in ipairs({101, 102, 999}) do equal(npcCalls[id], 1, "each NPC, including missing NPCs, is looked up once per pass") end
        equal(objectCalls[101], 1, "gameobjects sharing a quest starter are decoded once per pass")
        equal(objectCalls[999], 1, "missing gameobjects are looked up once per pass")
        equal(objectCalls[2], not changed and 1 or nil, "affected NPC short-circuits further starter lookups")
        for _, id in ipairs({1000, 1001, 1002, 1004, 1007}) do
            equal(dirty[id], changed and true or nil, "both buffers retain every affected quest with no stale memo")
        end
        equal(dirty[1003], nil, "ordinary locations never become dirty")
        equal(dirty[1005], nil, "missing NPC and object impose no visibility change")
        equal(dirty[1006], nil, "missing lookups are shared across both buffers")
    end
    entitySpawns = ordinary
    for id in pairs(quests) do dirty[id] = nil end
    available.InvalidateSpawnVisibility(function(spawns)
        return state.modules.Phasing.HasSpawnVisibilityChanges(spawns, nil, hidden)
    end)
    equal(next(dirty), nil, "replacement spawn tables take effect on the next invocation")
    restored = true
    available.InvalidateSpawnVisibility(function(spawns)
        return state.modules.Phasing.HasSpawnVisibilityChanges(spawns, nil, hidden)
    end)
    equal(dirty[1005], true, "previously missing entity is retried and restored next invocation")
    equal(dirty[1006], true, "restored entity affects both availability buffers")
    for id in pairs(quests) do dirty[id] = nil end
    local wintergrasp = state.modules.Phasing.phases.WINTERGRASP_ALLIANCE_KEEP
    entitySpawns = {[4197] = {{10, 20, wintergrasp}}}
    available.InvalidateWintergraspSpawnVisibility()
    equal(dirty[1000], true, "no-predicate Wintergrasp path retains dynamic classification")
    equal(dirty[1002], true, "Wintergrasp still refreshes gameobject starters")
    equal(dirty[1003], nil, "Wintergrasp still preserves ordinary NPC locations")
    for id in pairs(quests) do dirty[id] = nil end
    local unknownCalls = 0
    available.InvalidateSpawnVisibility(function() unknownCalls = unknownCalls + 1 end)
    equal(next(dirty), nil, "unknown predicate result never falls through to unrelated dynamic changes")
    equal(unknownCalls, 4, "unknown predicate results are cached for each distinct spawn table")
    tests = tests + 1
end

-- Production manual notes switch locations and preserve explicit removal for NPCs and objects.
do
    local state = setup()
    local env, mods = state.env, state.modules
    env._G, env.bit, env.unpack = env, bit32, table.unpack
    env.QuestieCompat.HBD, env.QuestieCompat.HBDPins = {}, {}
    env.QuestieCompat.C_Timer, env.QuestieCompat.C_Map = {}, {}
    assert(loadfile("Database/Zones/zoneTables.lua", "t", env))()
    assert(loadfile("Database/Zones/zoneDB.lua", "t", env))()
    mods.ZoneDB:Initialize()
    mods.l10n = setmetatable({}, {__call = function(_, text) return text end})
    mods.WeaponMasterSkills = {AppendSkillsToTitle = function(title) return title end}
    local spawns = {[210] = {{10, 20, 0, 1, 571, 1, 4477}, {11, 21, 0, 1, 571, 2, 4477}}}
    mods.QuestieDB.GetNPC = function(_, id)
        return {id = id, name = "NPC " .. id, friendly = true, minLevel = 80, maxLevel = 80,
            minLevelHealth = 1, maxLevelHealth = 1,
            spawns = id == 29400 and {[67] = {{40, 50, 0, 1, 571, 2, 4438}}} or spawns}
    end
    mods.QuestieDB.GetObject = function() return {id = 192000, name = "Object", spawns = spawns} end
    mods.QuestieFramePool = {UnloadFrame = function(_, frame) env[frame.name] = nil end}
    assert(loadfile("Modules/Phasing.lua", "t", env))()
    assert(loadfile("Modules/Map/QuestieMap.lua", "t", env))()
    local map, serial = mods.QuestieMap, 0
    map.DrawManualIcon = function(_, data, zone, x, y, typ)
        if not mods.ZoneDB:GetUiMapIdByAreaId(zone) then return end
        typ, serial = typ or "any", serial + 1
        local name = "phaseManual" .. serial
        env[name] = {name = name, data = data, zone = zone, x = x, y = y}
        map.manualFrames[typ] = map.manualFrames[typ] or {}
        map.manualFrames[typ][data.id] = map.manualFrames[typ][data.id] or {}
        table.insert(map.manualFrames[typ][data.id], name)
        return env[name]
    end
    mods.AvailableQuests.InvalidateSpawnVisibility = function() end
    mods.QuestieQuest = {RefreshSpawnVisibility = function() end}
    env.Questie.started = true
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT")
    map:ShowNPC(29343)
    map:ShowObject(192000)
    map:ShowObject(192000, nil, nil, nil, nil, nil, "search")
    map:ShowNPC(29400)
    local remote = map:GetManualFrames(29400)[1]
    equal(map:GetManualFrames(29343)[1].x, 10, "manual NPC starts in mask-1 location")
    equal(map:GetManualFrames(-192000)[1].x, 10, "default object uses negative frame key")
    equal(map:GetManualFrames(192000, "search")[1].x, 10, "typed object retains existing frame key")
    state.reply(phaseRows(2, "0", "1"), "PHASES,HEARTBEAT")
    equal(#map:GetManualFrames(29343), 1, "old NPC marker removed")
    equal(map:GetManualFrames(29343)[1].x, 11, "NPC marker follows phase")
    equal(#map:GetManualFrames(-192000), 1, "old object marker removed")
    equal(map:GetManualFrames(-192000)[1].x, 11, "object marker follows phase")
    equal(map:GetManualFrames(192000, "search")[1].x, 11, "typed object marker follows phase")
    equal(map:GetManualFrames(29400)[1], remote, "unrelated manual NPC retains exact frame on phase change")
    local same, redraws = map:GetManualFrames(29343)[1], state.refreshes()
    state.reply(phaseRows(3, "0", "1"), "PHASES,HEARTBEAT")
    equal(map:GetManualFrames(29343)[1], same, "same visibility decisions preserve manual frames")
    equal(state.refreshes(), redraws, "same effective manual visibility requests no refresh")
    map:UnloadManualFrames(-192000)
    state.event("ZONE_CHANGED")
    equal(map:GetManualFrames(29400)[1], remote, "pending context preserves unrelated manual NPC")
    state.advance(2)
    state.reply(phaseRows(2, "0", "1", nil, nil, 571, 4501, 210), "PHASES,HEARTBEAT")
    equal(#map:GetManualFrames(29343), 2, "manual NPC restores both fallback locations")
    equal(#map:GetManualFrames(-192000), 0, "explicitly removed object is not resurrected")
    equal(#map:GetManualFrames(192000, "search"), 2, "typed object restores fallback locations")
    equal(map:GetManualFrames(29400)[1], remote, "fresh adjacent-area snapshot preserves unrelated manual NPC")
    state.reply(phaseRows(2, "0", "1"), "PHASES,HEARTBEAT")
    state.advance(31)
    equal(#map:GetManualFrames(29343), 2, "expiry restores only previously hidden manual locations")
    equal(map:GetManualFrames(29400)[1], remote, "expiry preserves unrelated manual NPC frame")
    equal(#map:GetManualFrames(-192000), 0, "expiry cannot restore explicitly removed manual object")

    local dungeonSpawns = {[209] = {{66.14, 71.15}, {-1, -1}}, [236] = {{-1, -1}}}
    mods.QuestieDB.GetObject = function() return {id = 192001, name = "Object", spawns = dungeonSpawns} end
    map:ShowObject(192001)
    local entrance, interior = table.unpack(map:GetManualFrames(-192001))
    equal(#map:GetManualFrames(-192001), 2, "one entrance and one interior pin across dungeon aliases")
    equal(entrance.zone, 130, "Shadowfang entrance appears in Silverpine")
    equal(interior.zone, 209, "real spawn appears inside Shadowfang")
    equal(interior.x, 66.14, "interior pin preserves its coordinates")

    mods.QuestieDB.GetNPC = function()
        return {id = 3914, name = "NPC", spawns = {[209] = {{-1, -1}}},
            waypoints = {[209] = {{{42, 52}, {43, 53}}}}}
    end
    local anchor
    map.DrawWaypoints = function(_, icon) anchor = icon end
    map:ShowNPC(3914, nil, nil, nil, nil, nil, "excluded", true)
    equal(#map:GetManualFrames(3914, "excluded"), 0, "dungeon exclusion also applies to waypoints")
    map:ShowNPC(3914)
    equal(#map:GetManualFrames(3914), 2, "placeholder draws an entrance and waypoints supply an interior anchor")
    equal(anchor.zone, 209, "waypoints attach to a pin inside the dungeon")
    equal(anchor.x, 42, "waypoint pin uses its first real coordinate")

    local diagnostics = 0
    env.Questie.ShouldPrintDebug = function() return true end
    env.Questie.Debug = function() diagnostics = diagnostics + 1 end
    env.debugstack = debug.traceback
    equal(mods.ZoneDB:GetUiMapIdByAreaId(236), nil, "Shadowfang alias has no direct UI map")
    equal(diagnostics, 0, "known entrance alias needs no missing-map warning")
    equal(mods.ZoneDB:GetUiMapIdByAreaId(999999), nil, "invalid area has no UI map")
    equal(diagnostics, 2, "invalid area still logs a diagnostic and stack")
    tests = tests + 1
end

-- Still-available quests must replace cached locations on a story-phase transition.
do
    local state = setup()
    local available, db, _, drawn, calculate = availabilitySetup(state)
    local mods, env = state.modules, state.env
    env.IsInInstance = function() return false end
    assert(loadfile("Modules/Phasing.lua", "t", env))()
    local spawns = {[210] = {{10, 20, 0, 1, 571, 1, 4477}, {11, 21, 0, 1, 571, 2, 4477}}}
    db.GetNPC = function() return {spawns = spawns} end
    db.GetQuest = function(id) return {Id = id, Starts = {NPC = {29343}}, tagInfoWasCached = true} end
    db.GetQuestStartInfo = function(id) return db.GetQuest(id) end
    db.questData[999] = true
    mods.QuestieMap.RefreshDynamicStarterLocations = function() end
    mods.QuestieMap.RefreshDynamicManualNotes = function() end
    mods.QuestieQuest.RefreshSpawnVisibility = function() end
    local draws = 0
    available.DrawAvailableQuest = function(quest)
        local points = {}
        for _, point in ipairs(spawns[210]) do
            if mods.Phasing.IsSpawnDataVisible(point) then points[#points + 1] = point[1] end
        end
        draws = draws + 1
        drawn[quest.Id] = table.concat(points, ",")
    end
    env.Questie.started = true
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT"); calculate()
    equal(drawn[999], "10", "available quest has initial phase location")
    state.reply(phaseRows(2, "0", "1"), "PHASES,HEARTBEAT"); calculate()
    equal(drawn[999], "11", "still-available quest replaces cached phase location")
    equal(draws, 2, "phase transition redrew cached quest")
    state.advance(10); state.heartbeat(); calculate()
    equal(draws, 2, "heartbeat preserves location cache")
    state.advance(31); calculate()
    equal(drawn[999], "10,11", "expiry restores static available quest locations")
    tests = tests + 1
end

do
    local state, _, frames, calculate, unloads = starterRendererSetup({
        [101] = {[210] = {{10, 20, 0, 1, 571, 1, 4477}, {11, 21, 0, 1, 571, 2, 4477}}},
        [102] = {[67] = {{40, 50, 0, 1, 571, 2, 4438}}},
        [103] = {[12] = {{60, 70}}},
        [104] = {[210] = {{30, 40, 0, 1, 571, 2, 4501}}},
        [105] = {[210] = {{31, 41, 0, 1, 571, 1, 4501}}},
    }, {[24579] = {101}, [24580] = {102}, [24581] = {103}, [24582] = {104}, [24583] = {105}})
    calculate()
    local remote, town, future = frames[24580][1], frames[24581][1], frames[24582][1]
    state.reply(phaseRows(1, "1", "0"), "PHASES,HEARTBEAT"); calculate()
    equal(#frames[24579], 1, "real starter renderer filters only hidden local phase")
    equal(frames[24580][1], remote, "different story region keeps existing frame")
    equal(frames[24581][1], town, "ordinary townsfolk keep existing frame")
    equal(frames[24582][1], future, "future area remains static until it becomes current")
    local same, redraws = frames[24579][1], state.refreshes()
    state.reply(phaseRows(2, "1", "0"), "PHASES,HEARTBEAT"); calculate()
    equal(frames[24579][1], same, "raw phase-mask change with identical decisions preserves frame")
    equal(state.refreshes(), redraws, "unchanged effective phase visibility requests no refresh")
    state.event("ZONE_CHANGED"); calculate()
    equal(#frames[24579], 2, "pending local context restores old hidden location")
    local fallback = frames[24579][1]
    equal(frames[24580][1], remote, "pending context does not redraw remote region")
    equal(frames[24581][1], town, "pending context does not redraw townsfolk")
    state.advance(2)
    state.reply(phaseRows(1, "1", "0", nil, nil, 571, 4501, 210), "PHASES,HEARTBEAT"); calculate()
    equal(frames[24579][1], fallback, "fresh adjacent-area context does not redraw old area fallback")
    equal(frames[24582], nil, "fresh context hides matching adjacent-area location")
    equal(frames[24580][1], remote, "fresh replacement preserves unrelated region frame")
    equal(frames[24581][1], town, "fresh replacement preserves townsfolk frame")
    state.reply(phaseRows(2, "0", "1", nil, nil, 571, 4501, 210), "PHASES,HEARTBEAT"); calculate()
    equal(frames[24582][1].x, 30, "changed decision restores affected location")
    equal(frames[24583], nil, "changed decision removes newly hidden location")
    local visible = frames[24582][1]
    state.advance(31); calculate()
    equal(frames[24583][1].x, 31, "expiry restores previously hidden location")
    equal(frames[24582][1], visible, "expiry preserves already visible local frame")
    equal(frames[24579][1], fallback, "expiry preserves old remote fallback frames")
    equal(frames[24580][1], remote, "expiry preserves unrelated story-region frame")
    equal(frames[24581][1], town, "expiry preserves townsfolk frame")
    equal(unloads[24580], nil, "unrelated story quest never unloads")
    equal(unloads[24581], nil, "ordinary quest never unloads")
    tests = tests + 1
end

local function regionalPhaseRows(map, area, zone, mask)
    local rows = phaseRows(mask, nil, nil, nil, nil, map, area, zone)
    for index, spawnMask in ipairs(phaseMasks) do
        rows[index + 1] = "F:" .. area .. ":" .. spawnMask .. ":"
            .. (bit32.band(mask, spawnMask) ~= 0 and "1" or "0")
    end
    return rows
end

-- Each region uses actual server decisions, with exact map/subarea isolation.
do
    for _, context in ipairs({
        {571, 4501, 210, 128}, {571, 4438, 67, 8}, {609, 4356, 4298, 192},
        {0, 4281, 139, 256}, {571, 4172, 65, 2}, {571, 4020, 3537, 2},
        {571, 4216, 394, 2}, {571, 4325, 66, 2}, {0, 153, 85, 64},
        {0, 1497, 1497, 128}, {1, 1637, 1637, 64},
    }) do
        local state = setup()
        state.env.bit = bit32
        assert(loadfile("Modules/Phasing.lua", "t", state.env))()
        local map, area, zone, mask = table.unpack(context)
        state.reply(regionalPhaseRows(map, area, zone, mask), "PHASES,HEARTBEAT")
        assert(state.server:GetPhaseRegion(state.server:GetPhaseContext()), "supported region accepted")
        local filter = state.modules.Phasing
        equal(filter.IsSpawnDataVisible({10, 20, 0, 1, map, 1, area}), false, "normal-phase location hidden")
        equal(filter.IsSpawnDataVisible({10, 20, 0, 1, map, mask, area}), true, "current-phase location visible")
        equal(filter.IsSpawnDataVisible({10, 20, 0, 1, map, 1, area + 1}), true, "remote subarea uses fallback")
        equal(filter.IsSpawnDataVisible({10, 20, 0, 1, map + 1, 1, area}), true, "remote map uses fallback")
        state.server:PrintPhaseStatus()
        assert(printed(state, "[Server bridge] Story-phase locations:"), "regional diagnostic")
    end
    tests = tests + 1
end

-- Storm Peaks object composites and DK stage masks are bitsets, not phase numbers.
do
    local state = setup()
    state.env.bit = bit32
    assert(loadfile("Modules/Phasing.lua", "t", state.env))()
    state.reply(regionalPhaseRows(571, 4495, 67, 4), "PHASES,HEARTBEAT")
    local filter = state.modules.Phasing
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 571, 5, 4495}), true, "early anvil mask 5 overlaps phase 4")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 571, 8, 4495}), false, "later anvil initially hidden")
    state.reply(regionalPhaseRows(571, 4495, 67, 8), "PHASES,HEARTBEAT")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 571, 5, 4495}), false, "early anvil removed")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 571, 8, 4495}), true, "later anvil shown")
    state.reply(regionalPhaseRows(609, 4356, 4298, 192), "PHASES,HEARTBEAT")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 609, 64, 4356}), true, "DK shared stage includes phase 64")
    equal(filter.IsSpawnDataVisible({10, 20, 0, 1, 609, 128, 4356}), true, "DK shared stage includes phase 128")
    tests = tests + 1
end

-- Identical masks in another area/map must invalidate locations even when decisions are unchanged.
do
    local state = setup()
    local redraws = 0
    state.modules.AvailableQuests.InvalidateSpawnVisibility = function() redraws = redraws + 1 end
    state.modules.QuestieMap = {RefreshDynamicStarterLocations = function() end, RefreshDynamicManualNotes = function() end}
    state.modules.QuestieQuest = {RefreshSpawnVisibility = function() end}
    state.env.Questie.started = true
    state.reply(regionalPhaseRows(571, 4501, 210, 2), "PHASES,HEARTBEAT")
    state.reply(regionalPhaseRows(571, 4504, 210, 2), "PHASES,HEARTBEAT")
    equal(redraws, 2, "same phase in another area refreshes cached locations")
    state.reply(regionalPhaseRows(609, 4342, 4298, 2), "PHASES,HEARTBEAT")
    equal(redraws, 3, "same phase on another map refreshes cached locations")
    state.advance(10); state.heartbeat()
    equal(redraws, 3, "steady regional state does not redraw")
    state.reply({"P:PHASE_CONTEXT:571:4613:1:4395"}, "PHASES,HEARTBEAT")
    equal(redraws, 4, "unsupported zone restores fallback")
    tests = tests + 1
end

-- A full catalog with an extra foreign area or missing/unknown mask is still invalid.
do
    for _, modification in ipairs({"foreign", "missing", "unknown", "zone"}) do
        local state = setup()
        local rows = regionalPhaseRows(571, 4438, 67, 4)
        if modification == "foreign" then rows[#rows + 1] = "F:4495:4:1"
        elseif modification == "missing" then table.remove(rows)
        elseif modification == "unknown" then rows[#rows + 1] = "F:4438:1024:1"
        else rows[1] = "P:PHASE_CONTEXT:571:4438:4:4395" end
        state.reply(rows, "PHASES,HEARTBEAT")
        equal(state.server:GetPhaseContext(), nil, "malformed regional catalog rejected: " .. modification)
    end
    local state = setup()
    state.reply({"P:PHASE_CONTEXT:571:0:4:67"}, "PHASES,HEARTBEAT")
    equal(state.server:GetPhaseRegion(state.server:GetPhaseContext()), nil, "unknown area never filtered")
    tests = tests + 1
end

-- Darkmoon location changes must refresh accepted quest markers,
-- even when quest availability itself has not changed.
do
    local state = setup()
    local server = state.server
    local event = state.modules.QuestieEvent

    local locationKey = "fallback"
    local displayedX = 15
    local redraws = 0

    -- This checks integration routing only. The cache-invalidation suite checks
    -- real compiled spawn data and production objective/finisher drawing.
    local markerCoordinates = {
        ["1"] = 50,
        ["2"] = 51,
        fallback = 15,
    }

    event.SetServerDarkmoonLocations = function(locations)
        local key = locations and table.concat(locations, ",") or "fallback"
        if key == locationKey then
            return false
        end
        locationKey = key
        return true, {[14823] = true}
    end

    state.modules.QuestieQuest = {
        RefreshNPCSpawns = function(_, changedNpcs)
            equal(changedNpcs[14823], true, "changed NPC IDs reach the targeted refresh")
            redraws = redraws + 1
            displayedX = markerCoordinates[locationKey]
        end,
    }

    -- Isolate Darkmoon changes from phase and Wintergrasp updates.
    server.GetPhaseVisibilityKey = function() return "unknown" end
    server.GetWintergraspState = function() return nil end

    local activeHoliday = 375
    server.IsHolidayActive = function(_, holidayId)
        return holidayId == activeHoliday
    end

    state.env.Questie.started = true

    -- First live location.
    state.refresh()
    equal(locationKey, "1", "first Darkmoon location selected")
    equal(displayedX, 50, "accepted quest marker follows first location")
    equal(redraws, 1, "initial location refreshes accepted quest")

    -- An identical update must not redraw.
    state.refresh()
    equal(redraws, 1, "unchanged location does not redraw")

    -- Availability changes alone must not refresh accepted NPC markers.
    state.profile.showScourgeInvasionQuests = true
    state.modules.QuestieQuestBlacklist.ScourgeInvasionQuests[999] = true
    server.IsScourgeInvasionActive = function() return true end
    state.refresh()
    equal(redraws, 1, "quest availability change does not redraw unchanged NPC locations")

    -- Move to another location.
    activeHoliday = 374
    state.refresh()
    equal(locationKey, "2", "second Darkmoon location selected")
    equal(displayedX, 51, "accepted quest marker follows second location")
    equal(redraws, 2, "location change triggers another redraw")

    -- Restore calendar fallback when live event visibility is disabled.
    state.profile.showEventQuests = false
    state.refresh()
    equal(locationKey, "fallback", "calendar fallback restored")
    equal(displayedX, 15, "accepted quest marker returns to fallback")
    equal(redraws, 3, "fallback refreshes accepted quest")

    tests = tests + 1
end

-- Server-disabled quests override availability, with fallback on stale state.
do
    local state = setup()
    local available, db, _, drawn, calculate = availabilitySetup(state)
    db.questData[24506], db.questData[24510] = true, true

    calculate()
    equal(drawn[24506], true, "unrestricted quest drawn")

    local before = state.refreshes()
    state.reply({"D:24506"}, "QUESTDISABLES,HEARTBEAT")

    equal(state.server:IsQuestDisabled(24506), true, "disabled quest reported")
    equal(state.server:IsQuestDisabled(24510), false, "unrestricted quest reported")
    equal(state.server:GetQuestAvailabilityState(24506), false, "disable blocks availability")
    equal(state.server:GetQuestAvailabilityState(24510), nil, "unrestricted quest remains unknown")
    equal(table.concat(state.server:GetStateControlledQuests(), ","), "24506", "disabled catalog")
    equal(db.IsDoable(24506), false, "IsDoable respects disable")

    assert(db.IsDoableVerbose(24506, false, true, true):find("Disabled by server", 1, true),
        "verbose eligibility identifies disable")
    assert(state.refreshes() > before, "disable triggers availability refresh")

    calculate()
    equal(drawn[24506], nil, "disabled marker removed")
    equal(drawn[24510], true, "unrelated marker preserved")

    state.env.SlashCmdList.QUESTIESERVER("quest 24506")
    assert(printed(state, "[Server bridge] Quest 24506:"):find("disabled", 1, true),
        "quest diagnostic")

    state.reply({"Q:24506:9000:1", "D:24506"}, "QUESTPOOLS,QUESTDISABLES,HEARTBEAT")
    equal(state.server:GetQuestAvailabilityState(24506), false, "pool cannot override disable")

    for _, rows in ipairs({{"D:24506", "D:24506"}, {"D:0"}, {"D:bad"}}) do
        state.reply(rows, "QUESTDISABLES,HEARTBEAT")
        equal(state.server:IsQuestDisabled(24506), true, "malformed catalog rejected")
    end

    state.reply({"D:24506"}, "HEARTBEAT")
    equal(state.server:IsQuestDisabled(24506), true, "unadvertised rows rejected")

    state.reply({}, "QUESTDISABLES,HEARTBEAT")
    equal(state.server:IsQuestDisabled(24506), false, "quest re-enabled")
    calculate()
    equal(drawn[24506], true, "re-enabled marker restored")

    state.reply({"D:24506"}, "QUESTDISABLES,HEARTBEAT")
    state.modules.QuestiePlayer.currentQuestlog[24506] = {}
    equal(db.IsDoable(24506), true, "accepted quest retained")
    assert(db.IsDoableVerbose(24506, false, true, true):find("Player is on quest", 1, true),
        "accepted quest explanation retained")

    state.modules.QuestiePlayer.currentQuestlog[24506] = nil
    state.advance(31)
    equal(state.server:IsQuestDisabled(24506), nil, "expired state becomes unknown")
    equal(db.IsDoable(24506), true, "expired state restores fallback")

    state.reply({}, "HEARTBEAT")
    equal(state.server:IsQuestDisabled(24506), nil, "capability removal restores fallback")
    tests = tests + 1
end

-- Questgiver restrictions apply to individual observed spawns.
do
    local s = setup()
    local zone, invalidations = 12, 0

    s.modules.QuestiePlayer = {GetCurrentZoneId = function() return zone end}
    s.modules.AvailableQuests.InvalidateQuestgiverAvailability = function()
        invalidations = invalidations + 1
    end
    s.env.Questie.started = true

    equal(s.server:GetNPCQuestgiverState(823, 12, 111), nil, "no bridge state")

    s.reply({"P:QG_CONTEXT:0:12", "G:823:111:0:F13000033700006F"}, "QUESTGIVERS,HEARTBEAT")

    equal(s.server:GetNPCQuestgiverState(823, 12, 111), false, "unavailable spawn")
    equal(s.server:GetNPCQuestgiverState(823, 12, 222), nil, "other spawn remains unknown")
    equal(s.server:GetNPCQuestgiverState(824, 12, 111), nil, "other NPC remains unknown")
    equal(s.server:GetNPCQuestgiverState(823, 85, 111), nil, "other zone unaffected")
    equal(s.server:GetNPCQuestgiverState(823, 12, 111, 1), nil, "other map unaffected")
    equal(s.server:GetNPCQuestgiverState(823, 12), nil, "missing spawn identity is unknown")

    equal(s.server:GetQuestgiverStateKey(), "823:111:0,G:0:12", "spawn-specific state key")
    equal(s.server:GetQuestAvailabilityState(783), nil, "quest remains globally eligible")
    equal(table.concat(s.server:GetUnavailableQuestgiverSpawns(823), ","), "111",
        "diagnostic reports exact spawn")
    assert(invalidations > 0, "changed state invalidates starter markers")
    tests = tests + 1

    local previous = invalidations

    s.reply({"P:QG_CONTEXT:0:12", "G:823:111:0:F13000033700006F"}, "QUESTGIVERS,HEARTBEAT")
    equal(invalidations, previous, "unchanged state avoids redrawing")
    s.reply({"P:QG_CONTEXT:0:12", "G:823:111:0:F130000337000999"}, "QUESTGIVERS,HEARTBEAT")
    equal(invalidations, previous, "new runtime GUID with unchanged spawn state avoids marker redraws")

    s.reply({"P:QG_CONTEXT:0:12", "G:823:222:0:F1300003370000DE"}, "QUESTGIVERS,HEARTBEAT")
    equal(s.server:GetNPCQuestgiverState(823, 12, 111), nil, "previous spawn restored")
    equal(s.server:GetNPCQuestgiverState(823, 12, 222), false, "second spawn unavailable")
    assert(invalidations > previous, "changed spawn identity triggers refresh")

    zone = 85
    equal(s.server:GetNPCQuestgiverState(823, 12, 222), nil, "old zone not reused")
    zone = 12
    tests = tests + 1

    for _, rows in ipairs({
        {"G:823:222:0:F1300003370000DE"},
        {"P:QG_CONTEXT:0:12", "G:823:222:0:F1300003370000DE", "G:823:222:0:F1300003370000DE"},
        {"P:QG_CONTEXT:0:0", "G:823:222:0:F1300003370000DE"},
        {"P:QG_CONTEXT:0:12", "G:0:222:0:F1300000000000DE"},
        {"P:QG_CONTEXT:0:12", "G:823:0:0:F130000337000000"},
        {"P:QG_CONTEXT:0:12", "G:823:bad"},
        {"P:QG_CONTEXT:0:12", "G:823"},
    }) do
        s.reply(rows, "QUESTGIVERS,HEARTBEAT")
        equal(s.server:GetNPCQuestgiverState(823, 12, 222), false,
            "malformed catalog rejected")
    end

    s.reply({"P:QG_CONTEXT:0:12", "G:823:222:0:F1300003370000DE"}, "HEARTBEAT")
    equal(s.server:GetNPCQuestgiverState(823, 12, 222), false,
        "unadvertised rows rejected")

    s.reply({"P:QG_CONTEXT:0:12"}, "QUESTGIVERS,HEARTBEAT")
    equal(s.server:GetNPCQuestgiverState(823, 12, 222), nil, "questgiver restored")

    s.reply({"P:QG_CONTEXT:0:12", "G:823:111:0:F13000033700006F"}, "QUESTGIVERS,HEARTBEAT")
    s.advance(31)
    equal(s.server:GetNPCQuestgiverState(823, 12, 111), nil, "expired observation ignored")
    equal(s.server:GetQuestgiverStateKey(), "unknown", "expired state fallback")
    tests = tests + 1
end


-- Global template authority feeds the production starter renderer on every map level.
do
    local state = setup()
    local available, db, _, drawn, calculate = availabilitySetup(state, true)
    local mods, env = state.modules, state.env
    local zone, notes, tooltips, draws = 12, {}, {}, 0
    env.Questie.db.profile.spawnFilterDistance = 28
    mods.QuestiePlayer.GetCurrentZoneId = function() return zone end
    mods.Phasing.IsSpawnDataVisible = function() return true end
    mods.QuestieLib.GetSpawnDistance = function() return 100 end
    db.IsActiveEventQuest = function() return false end
    db.HasAzerothCoreLocationCondition = function() return false end
    db.IsAzerothCoreAvailabilityConditionFulfilledForSpawnZone = function() return true end
    local npcs = {
        [823] = {id = 823, name = "Restricted", npcFlags = 2,
            spawns = {[4395] = {{10, 20, 0, 0, 571, 0, 0, 111}}}},
        [824] = {id = 824, name = "Alternative", npcFlags = 2,
            spawns = {[40] = {{30, 40, 0, 0, 0, 0, 0, 222}}}},
        [825] = {id = 825, name = "Scripted", npcFlags = 1,
            spawns = {[4395] = {{40, 50, 0, 0, 571, 0, 0, 333}}}},
    }
    db.GetNPC = function(_, id) return npcs[id] end
    db.QueryNPCSingle = function(id, field) return npcs[id] and npcs[id][field] end
    local quest = {Id = 24579, Starts = {NPC = {823}}, requiredLevel = 80, level = 80, tagInfoWasCached = true}
    db.GetQuest = function() return quest end
    db.GetQuestStartInfo = db.GetQuest
    db.questData[quest.Id] = true
    db.GetItem = function() return {npcDrops = {823}, Sources = {{Id = 823, Type = "monster"}}} end
    db.GetObject = function() return {id = 1, name = "Object", spawns = {[40] = {{50, 60}}}} end
    mods.QuestieMap.DrawWorldIcon = function(_, data, area, x, y, spawn)
        notes[#notes + 1] = {entry = data.StarterEntryId, area = area, spawn = spawn and spawn[8], type = data.StarterType}
        drawn[data.Id] = true
        draws = draws + 1
        return {}
    end
    mods.QuestieMap.DrawWaypoints = function() end
    mods.QuestieMap.UnloadQuestFrames = function(_, id) drawn[id], notes = nil, {} end
    mods.QuestieTooltips.RegisterQuestStartTooltip = function(_, _, _, entry, _, typ) tooltips[entry] = typ end
    mods.QuestieTooltips.RemoveAvailableQuest = function() tooltips = {} end
    env.Questie.started = true
    local caps = "QUESTGIVERS,QUESTGIVERTEMPLATES,HEARTBEAT"
    local receivedCatalog = false
    local function catalog(entries, live)
        local rows = {"P:QG_CONTEXT:571:4395", "P:QGT_COUNT:" .. #entries}
        for _, id in ipairs(entries) do rows[#rows + 1] = "N:" .. id end
        for _, row in ipairs(live or {}) do rows[#rows + 1] = row end
        state.reply(rows, caps, nil, nil, nil, {reuse = receivedCatalog and state.server:HasCapability("HEARTBEAT")})
        receivedCatalog = true
        calculate()
    end
    calculate()
    equal(#notes, 1, "static remote marker before bridge")
    catalog({823})
    equal(#notes, 0, "remote Dalaran starter hidden while physically in Elwynn")
    equal(db.IsDoable(quest.Id), true, "template restriction never changes quest eligibility")
    env.selectedWorldMap = "Eastern Kingdoms continent"
    calculate()
    equal(#notes, 0, "continent browsing consumes the same globally filtered starter list")
    local before = state.refreshes()
    catalog({823})
    equal(state.refreshes(), before, "unchanged global state does not request redraws")
    catalog({})
    equal(#notes, 1, "restored template redraws remote starter")
    local oldDraws = draws
    catalog({})
    equal(draws, oldDraws, "unchanged available state does not replace marker frames")
    quest.Starts.NPC = {823, 824}
    catalog({823})
    equal(#notes, 1, "valid alternative NPC starter retained")
    equal(notes[1].entry, 824, "only restricted NPC suppressed")
    local stableKey, stableRefreshes, stableDraws = state.server:GetQuestgiverStateKey(), state.refreshes(), draws
    local oldHeartbeat = state.heartbeat()
    local oldToken = state.messages[#state.messages].payload:match("^[^~]+~%d+~([^~]+)~")
    zone = 40
    state.event("ZONE_CHANGED_NEW_AREA"); calculate()
    equal(state.server:GetNPCQuestgiverTemplateState(823), false, "zone transition retains global authority")
    equal(#notes, 1, "restricted remote marker stays hidden during zone transition")
    equal(notes[1].entry, 824, "valid alternative marker survives transition")
    equal(state.server:GetQuestgiverStateKey(), stableKey, "pending empty local context keeps stable key")
    equal(state.refreshes(), stableRefreshes, "zone event does not request an unnecessary global redraw")
    equal(draws, stableDraws, "zone event does not replace the existing alternative marker")
    state.advance(2)
    local newToken = state.messages[#state.messages].payload:match("^[^~]+~%d+~([^~]+)~")
    assert(newToken ~= oldToken, "zone change still requests a new token")
    state.receive(oldHeartbeat)
    local oldHeader = wire() .. oldToken .. "~99999"
    state.receive("BEGIN" .. oldHeader .. "~" .. encodeCaps(caps) .. "~2~1~" .. CATALOG .. "~0")
    state.receive("PART" .. oldHeader .. "~1~P:QG_CONTEXT:571:4395;P:QGT_COUNT:0")
    state.receive("END" .. oldHeader)
    equal(state.server:GetNPCQuestgiverTemplateState(823), false, "old-token empty catalog cannot clear restrictions")
    local sequence = state.reply({"P:QG_CONTEXT:0:40", "P:QGT_COUNT:1", "N:823"}, caps, nil, nil, "END")
    calculate()
    equal(#notes, 1, "incomplete replacement does not expose restricted remote marker")
    equal(state.refreshes(), stableRefreshes, "incomplete replacement does not redraw")
    state.receive(wire("END") .. newToken .. "~" .. sequence); calculate()
    equal(state.server:GetQuestgiverStateKey(), stableKey, "new empty local context keeps global key")
    equal(draws, stableDraws, "same global catalog with a new zone does not redraw")
    equal(state.refreshes(), stableRefreshes, "complete unchanged replacement does not request refresh")
    state.event("PLAYER_ENTERING_WORLD"); calculate()
    equal(#notes, 1, "world transition also retains restricted remote filtering")
    equal(state.refreshes(), stableRefreshes, "world event with empty local context does not redraw")
    state.advance(2)

    quest.Starts = {NPC = {823}, Item = {1}, GameObject = {1}}
    catalog({})
    catalog({823})
    equal(#notes, 2, "item and gameobject sources preserved")
    equal(tooltips[823], "itemFromMonster", "item drop tooltip survives NPC template restriction")
    quest.Starts = {NPC = {825}}
    catalog({})
    catalog({825})
    equal(#notes, 1, "baseline non-questgiver templates keep scripted fallback")
    zone = 4395
    catalog({825}, {"G:825:333:0:F130000339000003"})
    equal(#notes, 0, "explicit live negative still overrides scripted static fallback")
    quest.Starts = {NPC = {823}}
    npcs[823].spawns[4395][2] = {11, 21, 0, 0, 571, 0, 0, 112}
    zone = 4395
    catalog({823}, {"G:823:111:1:F130000337000001", "G:823:112:0:F130000337000002"})
    equal(#notes, 1, "positive live exception overrides negative template")
    equal(notes[1].spawn, 111, "unavailable second spawn stays hidden")
    equal(state.server:GetNPCQuestgiverUnitState(823, "0xF130000337000002"), false,
        "runtime GUID resolves exact unavailable unit independently of spawn ID")
    equal(state.server:GetNPCQuestgiverUnitState(823, "0xF130000337000001"), true, "positive runtime unit")
    equal(state.server:GetNPCQuestgiverUnitState(823, "0xF130000337000003"), nil, "unobserved runtime unit unknown")
    catalog({}, {"G:823:112:0:F130000337000002"})
    equal(#notes, 1, "template-enabled NPC still respects negative individual spawn")
    catalog({823}, {"G:823:111:0:F130000337000001", "G:823:111:1:F130000337000002"})
    equal(state.server:GetNPCQuestgiverState(823, 4395, 111, 571), true,
        "multiple visible copies of one DB spawn permit marker when any copy is active")
    npcs[823].waypoints = {[4395] = {{{10, 20}, {11, 21}}}}
    catalog({823})
    equal(#notes, 0, "waypoints do not resurrect globally restricted markers")
    state.advance(31); calculate()
    equal(#notes, 2, "expiry restores static spawns")
    catalog({823})
    state.reply({}, "HEARTBEAT"); calculate()
    equal(#notes, 2, "capability removal restores static spawns")
    catalog({823})
    state.event("PLAYER_ENTERING_WORLD"); calculate()
    equal(#notes, 0, "pending local context does not clear fresh template authority")
    state.advance(31); calculate()
    equal(#notes, 2, "global authority still expires when no replacement arrives")
    -- The server visibility regression excludes distant loaded Willem; no local exception is sent.
    zone = 12
    npcs[823].spawns = {[12] = {{48.05, 43.55, 0, 0, 0, 0, 0, 79942}}}
    npcs[823].waypoints = nil
    local function willemSnapshot(observable)
        local rows = {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:823"}
        if observable then rows[#rows + 1] = "G:823:79942:1:F130000337000001" end
        state.reply(rows, caps)
        calculate()
    end
    willemSnapshot(false)
    equal(state.server:GetNPCQuestgiverTemplateState(823), false, "Willem template restricted")
    equal(state.server:GetNPCQuestgiverState(823, 12, 79942, 0), false,
        "distant loaded Willem cannot override global restriction at Forest's Edge")
    equal(#notes, 0, "Willem marker hidden at Forest's Edge within Elwynn")
    willemSnapshot(true)
    equal(state.server:GetNPCQuestgiverState(823, 12, 79942, 0), true, "visible live Willem overrides template")
    equal(#notes, 1, "approaching observable Willem shows his enabled live starter")
    equal(notes[1].spawn, 79942, "positive override targets Willem's actual database spawn")
    willemSnapshot(false)
    equal(state.server:GetNPCQuestgiverState(823, 12, 79942, 0), false,
        "leaving sight range restores template restriction without leaving Elwynn")
    equal(state.server:GetNPCQuestgiverUnitState(823, "0xF130000337000001"), nil,
        "out-of-range unit no longer supplies tooltip override")
    equal(#notes, 0, "Willem marker hidden again before crossing a zone boundary")
    local unchanged = state.refreshes()
    willemSnapshot(false)
    equal(state.refreshes(), unchanged, "unchanged distant observations do not request redraws")

    tests = tests + 1
end

do
    local state, available, frames, calculate, unloads = starterRendererSetup({
        [823] = {[12] = {{10, 20, 0, 0, 0, 0, 0, 111}}},
        [824] = {[12] = {{30, 40, 0, 0, 0, 0, 0, 222}}},
    }, {[24579] = {823}, [24580] = {824}, [24581] = {823, 824}})
    local caps = "QUESTGIVERS,HEARTBEAT"
    local function negative()
        state.reply({"P:QG_CONTEXT:0:12", "G:823:111:0:F130000337000001"}, caps)
        calculate()
    end
    calculate()
    local other = frames[24580][1]
    equal(#frames[24581], 2, "alternative-starter quest begins with both NPCs")
    negative()
    equal(frames[24579], nil, "live negative removes only its starter marker")
    equal(frames[24580][1], other, "other NPC's quest keeps its exact frame")
    equal(#frames[24581], 1, "restricted NPC preserves a valid alternative starter")
    equal(frames[24581][1].data.StarterEntryId, 824, "remaining alternative belongs to unrestricted NPC")
    state.reply({"P:QG_CONTEXT:0:12"}, caps); calculate()
    equal(#frames[24579], 1, "removed negative restores its starter")
    equal(#frames[24581], 2, "removed negative restores both alternatives")
    equal(frames[24580][1], other, "state restoration preserves unrelated frame")
    negative()
    state.reply({}, "HEARTBEAT"); calculate()
    equal(#frames[24579], 1, "capability removal restores restricted starter")
    equal(frames[24580][1], other, "capability removal preserves unrelated frame")
    negative()
    state.advance(31); calculate()
    equal(#frames[24579], 1, "expiry restores restricted starter")
    equal(frames[24580][1], other, "expiry preserves unrelated frame")
    equal(unloads[24580], nil, "unrelated NPC quest never unloads across live transitions")

    state.reply({"P:QG_CONTEXT:0:12", "G:823:111:1:F130000337000001",
        "G:823:111:0:F130000337000002"}, caps); calculate()
    equal(available.CanInferQuestAvailability(823), false, "mixed runtime units suppress ambiguous gossip inference")
    local mixed = state.server:GetQuestgiverStateKeys()[823]
    state.reply({"P:QG_CONTEXT:0:12", "G:823:111:1:F130000337000001"}, caps); calculate()
    equal(available.CanInferQuestAvailability(823), true, "removing negative sibling restores ordinary inference")
    assert(state.server:GetQuestgiverStateKeys()[823] ~= mixed,
        "negative-unit summary changes even while aggregate spawn state stays positive")
    local unchanged, redraws = frames[24579][1], state.refreshes()
    local prunes, prune = 0, available.PruneRestrictedQuestgiverObservations
    available.PruneRestrictedQuestgiverObservations = function()
        prunes = prunes + 1
        return prune()
    end
    state.reply({"P:QG_CONTEXT:0:12", "G:823:111:1:F130000337000003"}, caps)
    equal(prunes, 1, "unchanged visibility still prunes invalid gossip observations")
    calculate()
    equal(frames[24579][1], unchanged, "positive GUID-only churn preserves starter frame")
    equal(frames[24580][1], other, "mixed-unit transitions preserve unrelated starter frame")
    equal(state.refreshes(), redraws, "positive GUID-only churn requests no redraw")
    tests = tests + 1
end

-- Pending local observations cannot survive zone/world transitions or extend global freshness.
do
    for _, event in ipairs({"ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD"}) do
        local state = setup()
        local zone = 12
        state.modules.QuestiePlayer = {GetCurrentZoneId = function() return zone end}
        state.modules.QuestieDB.QueryNPCSingle = function() return 2 end
        local caps = "QUESTGIVERS,QUESTGIVERTEMPLATES,HEARTBEAT"
        local rows = {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:823",
            "G:823:111:1:F130000337000001", "G:824:222:0:F130000338000002"}
        state.reply(rows, caps)
        equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), true, "initial positive overrides template")
        equal(state.server:GetNPCQuestgiverState(824, 12, 222, 0), false, "initial explicit negative")
        local oldHeartbeat = state.heartbeat()
        state.event(event)
        equal(state.server:GetNPCQuestgiverTemplateState(823), false, "global restriction retained while pending")
        equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), false, "old positive no longer overrides template")
        equal(state.server:GetNPCQuestgiverState(824, 12, 222, 0), nil, "old negative no longer overrides static fallback")
        equal(state.server:GetNPCQuestgiverUnitState(823, "0xF130000337000001"), nil, "old positive unit discarded")
        equal(state.server:GetNPCQuestgiverUnitState(824, "0xF130000338000002"), nil, "old negative unit discarded")
        equal(state.server:GetUnavailableQuestgiverSpawns(824), nil, "pending local diagnostics unknown")
        equal(state.server:GetQuestgiverStateKey(), "N:823", "pending key contains only global restrictions")
        zone = 40
        equal(state.server:GetNPCQuestgiverState(823, 40, 111, 0), false, "new zone uses global restriction")
        zone = 12
        equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), false, "returning before reply cannot reuse old positive")
        state.advance(2)
        state.advance(27)
        state.receive(oldHeartbeat)
        equal(state.server:GetNPCQuestgiverTemplateState(823), false, "global catalog still fresh at 29 seconds")
        state.advance(1)
        equal(state.server:GetNPCQuestgiverTemplateState(823), nil, "old heartbeat does not extend 30-second lifetime")
        equal(state.server:GetQuestgiverStateKey(), "unknown", "real expiration clears global key")
        equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), nil, "expiration restores static fallback")
        state.reply(rows, caps)
        equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), true, "new complete snapshot restores live override")
        local token = state.messages[#state.messages].payload:match("^[^~]+~%d+~([^~]+)~")
        local sequence = state.reply({}, "HEARTBEAT", nil, nil, "END")
        equal(state.server:GetNPCQuestgiverTemplateState(823), false, "partial capability removal remains atomic")
        state.receive(wire("END") .. token .. "~" .. sequence)
        equal(state.server:GetNPCQuestgiverTemplateState(823), nil, "complete capability removal clears authority")
        equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), nil, "removed capability clears local positives")
    end
    tests = tests + 1
end

-- Incomplete, duplicate and malformed catalogs cannot replace complete authority.
do
    local state = setup()
    state.modules.QuestiePlayer = {GetCurrentZoneId = function() return 12 end}
    state.modules.QuestieDB.QueryNPCSingle = function() return 2 end
    local caps = "QUESTGIVERS,QUESTGIVERTEMPLATES,HEARTBEAT"
    local good = {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:823"}
    state.reply(good, caps)
    equal(state.server:GetNPCQuestgiverState(823, 4395), false, "global baseline")
    for _, rows in ipairs({
        {"P:QG_CONTEXT:0:12", "N:824"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:2", "N:824"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:824", "N:824"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:0", "P:QGT_COUNT:0"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:0"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:bad"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:4096"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:0", "G:823:111:2:F130000337000001"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:0", "G:823:111:1:F130000338000001"},
        {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:0", "G:823:111:1:F130000337000001", "G:823:112:0:F130000337000001"},
    }) do
        state.reply(rows, caps)
        equal(state.server:GetNPCQuestgiverState(823, 4395), false, "invalid catalog retains previous complete snapshot")
    end
    state.reply(good, "QUESTGIVERS,HEARTBEAT")
    equal(state.server:GetNPCQuestgiverState(823, 4395), false, "unadvertised catalog rejected")
    state.reply({"P:QGT_COUNT:0"}, "QUESTGIVERTEMPLATES,HEARTBEAT")
    equal(state.server:GetNPCQuestgiverState(823, 4395), false, "template authority requires local exception context")
    state.reply({"P:QG_CONTEXT:0:12", "P:QGT_COUNT:0"}, caps, nil, nil, "END")
    equal(state.server:GetNPCQuestgiverState(823, 4395), false, "unfinished batch cannot restore NPC")
    state.advance(6)
    state.reply(good, caps)
    local live = {"P:QG_CONTEXT:0:12"}
    for index = 1, 64 do
        live[#live + 1] = string.format("G:823:%d:0:F130000337%06X", index, index)
    end
    state.reply(live, "QUESTGIVERS,HEARTBEAT")
    equal(#state.server:GetUnavailableQuestgiverSpawns(823), 64, "64 complete live observations accepted")
    live[#live + 1] = "G:823:65:0:F130000337000041"
    state.reply(live, "QUESTGIVERS,HEARTBEAT")
    equal(#state.server:GetUnavailableQuestgiverSpawns(823), 64, "65th observation rejects entire replacement")
    -- Pack rows as the server does so a full snapshot can exceed 1024 rows without exceeding 1024 parts.
    local rows = {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:4094"}
    for id = 1, 4094 do rows[#rows + 1] = "N:" .. id end
    local token = state.messages[#state.messages].payload:match("^[^~]+~%d+~([^~]+)~")
    local parts = {}
    for _, row in ipairs(rows) do
        if #parts == 0 or #parts[#parts] + #row + 1 > 150 then parts[#parts + 1] = row
        else parts[#parts] = parts[#parts] .. ";" .. row end
    end
    local header = wire() .. token .. "~1000"
    state.receive("BEGIN" .. header .. "~" .. encodeCaps(caps) .. "~4096~" .. #parts .. "~" .. CATALOG .. "~0")
    for index, part in ipairs(parts) do state.receive("PART" .. header .. "~" .. index .. "~" .. part) end
    state.receive("END" .. header)
    equal(state.server:GetNPCQuestgiverTemplateState(4094), false, "4096-row complete snapshot accepted atomically")
    equal(state.server:GetNPCQuestgiverTemplateState(4095), nil, "no partial catalog claims")
    local allCaps = "EVENTS,VALUES,SCOURGE,QUELDANAS,KALUAK,QUESTPOOLS,WINTERGRASP,RESETS,PATROLS,QUESTDISABLES,QUESTGIVERS,PHASES,ICC,QUESTXP,QUESTREP,QUESTMONEY,HEARTBEAT,QUESTGIVERTEMPLATES"
    assert(#(wire("BEGIN") .. string.rep("x", 32) .. "~9007199254740991~" .. encodeCaps(allCaps)
        .. "~4096~1024~" .. CATALOG .. "~4096") <= 240,
        "all-capability header fits the receiver message bound")
    tests = tests + 1
end


-- Exact live-unit filtering changes only NPC starter lines, never the shared registry.
do
    local state = setup()
    local _, db = availabilitySetup(state)
    local mods, env = state.modules, state.env
    env.QuestieCompat.IsInGroup = function() return false end
    mods.QuestiePlayer.numberOfGroupMembers = 1
    mods.QuestiePlayer.GetPartyMemberByName = function() return nil end
    mods.QuestieComms = {remotePlayerEnabled = {}, remoteQuestLogs = {}}
    mods.QuestieTooltips.private = {}
    mods.QuestieEvent.IsEventQuest = function() return false end
    mods.QuestieLib.AddonPath = "Questie/"
    mods.QuestieLib.GetColoredQuestName = function(_, id) return "Quest " .. id end
    mods.QuestieLib.GetDifficultyColorPercent = function() return 1, 1, 0 end
    mods.QuestieLib.GetRGBForObjective = function() return "white" end
    mods.QuestieLib.GetObjectiveDescription = function() return "Objective retained" end
    mods.QuestieLib.SortQuestIDsByLevel = function(_, quests)
        local ids = {}
        for id in pairs(quests) do ids[#ids + 1] = id end
        table.sort(ids)
        return ids
    end
    db.GetItemDroprate = function() return nil end
    env.Questie.db.profile.showQuestsInNpcTooltip = true
    assert(loadfile("Modules/Tooltips/Tooltip.lua", "t", env))()
    local tips = mods.QuestieTooltips
    tips:RegisterQuestStartTooltip(1, "NPC", 823, "m_823", "NPC")
    tips:RegisterQuestStartTooltip(2, "Item drop", 823, "m_823", "itemFromMonster")
    tips:RegisterQuestStartTooltip(3, "Turn-in", 823, "m_823", "Finisher")
    mods.QuestiePlayer.currentQuestlog[4] = {}
    tips:RegisterObjectiveTooltip(4, "m_823", {Index = 1, Type = "monster", Id = 823,
        IsSourceItem = true, Needed = 1, Collected = 0})
    local lines = table.concat(tips:GetTooltip("m_823", nil, false), "\n")
    assert(not lines:find("Quest 1", 1, true), "unavailable unit hides only its NPC starter")
    assert(lines:find("Quest 2", 1, true) and lines:find("Quest 3", 1, true), "item drops and finishers retained")
    assert(lines:find("Objective retained", 1, true), "objectives retained")
    assert(table.concat(tips:GetTooltip("m_823", nil, true), "\n"):find("Quest 1", 1, true),
        "another live spawn of the same entry retains its starter tooltip")
    assert(table.concat(tips:GetTooltip("m_823"), "\n"):find("Quest 1", 1, true),
        "unknown unit or map tooltip preserves fallback and registry")
    local guid = "0xF130000337000001"
    env.UnitGUID = function() return guid end
    env.QuestieCompat.UnitGUID = function() return "Creature-0-1-0-0-823-000001" end
    env.strsplit = function(separator, value)
        local fields = {}
        for part in value:gmatch("[^" .. separator .. "]+") do fields[#fields + 1] = part end
        return table.unpack(fields)
    end
    env.Questie.db.profile.enabled, env.Questie.db.profile.enableTooltips = true, true
    local tip = {lines = {}}
    function tip:GetUnit() return "NPC", "mouseover" end
    function tip:NumLines() return #self.lines end
    function tip:AddLine(line) self.lines[#self.lines + 1] = line end
    function tip:Show() end
    env.GameTooltip = tip
    tips.private.CountTooltip = function() return #tip.lines end
    mods.QuestiePlayer.GetCurrentZoneId = function() return 12 end
    state.reply({"P:QG_CONTEXT:0:12", "G:823:111:0:F130000337000001"}, "QUESTGIVERS,HEARTBEAT")
    assert(loadfile("Modules/Tooltips/TooltipHandler.lua", "t", env))()
    tips.private.AddUnitDataToTooltip(tip)
    assert(not table.concat(tip.lines, "\n"):find("Quest 1", 1, true), "unit hook passes exact negative state")
    guid, tip.lines = "0xF130000337000002", {}
    tips.private.AddUnitDataToTooltip(tip)
    assert(table.concat(tip.lines, "\n"):find("Quest 1", 1, true), "another runtime GUID remains unknown")
    tests = tests + 1
end

-- Inspect the production decoder without exposing a test API to the addon.
do
    local function upvalue(fn, key)
        for index = 1, math.huge do
            local name, value = debug.getupvalue(fn, index)
            if not name then error("missing upvalue: " .. key) end
            if name == key then return value end
        end
    end
    local state = setup()
    local handler = upvalue(state.frame.OnEvent, "HandleMessage")
    local decode = upvalue(handler, "ParseCapabilities")
    for index, name in ipairs(wireCapabilities) do
        local caps = assert(decode(string.format("%08X", 2 ^ (index - 1))))
        equal(caps[name], true, "explicit wire bit for " .. name)
        caps[name] = nil
        equal(next(caps), nil, "one bit decodes to exactly one capability")
    end
    local all = assert(decode("000FFFFF"))
    for _, name in ipairs(wireCapabilities) do equal(all[name], true, "full mask includes " .. name) end
    equal(next(assert(decode("00000000"))), nil, "zero mask has no capabilities")
    for _, mask in ipairs({"", "0", "0000000", "000000000", "0x000020", "0000002a", "0000000G",
        " 00000020", "00000020 ", "-0000020", "EVENTS,HEARTBEAT", ".00000020", "00000020.",
        "00000020..00000001", "00000020.00000000", "00000000.00000000",
        "00000000.00000000.00000000.00000000.00000001", "00100000", "80000000",
        "00000000.00000001", "00000000.00000000.00000000.80000000"}) do
        equal(decode(mask), nil, "malformed or unknown mask rejected: " .. mask)
    end
    -- Future assignments exercise the same decoder across all four words.
    local assigned = upvalue(decode, "CAPABILITIES")
    assigned[31], assigned[32], assigned[64], assigned[127] = "FUTURE31", "FUTURE32", "FUTURE64", "FUTURE127"
    local extended = assert(decode("80000020.00000001.00000001.80000000"))
    equal(#(wire("BEGIN") .. string.rep("T", 32) .. "~9007199254740991~80000020.00000001.00000001.80000000~4096~1024~"
        .. CATALOG .. "~4096"), 172 + #PROTOCOL, "four-word header fits with maximum token, sequence and counts")
    for _, name in ipairs({"HEARTBEAT", "FUTURE31", "FUTURE32", "FUTURE64", "FUTURE127"}) do
        equal(extended[name], true, "unsigned word decoding for " .. name)
    end
    state.receive(wire("BEGIN") .. state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
        .. "~1~80000020.00000001.00000001.80000000~0~0~" .. CATALOG .. "~0")
    state.receive(wire("END") .. state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~") .. "~1")
    equal(state.server:HasCapability("FUTURE127"), true, "complete multiword snapshot preserves named caps")
    tests = tests + 1
end

do
    local state = setup()
    local rows = {"E:63:0:0:1", "W:198:0", "P:SC_ACTIVE:0", "U:3426:0", "P:KA_FINISHED:0",
        "P:WG_STATE:?:?:?", "P:ICC_STATE:?:?:?:?:?", "P:QUEST_RESETS:2000000000:2000000001",
        "P:SERVER_TIME:1900000000", "P:PHASE_CONTEXT:0:12:1:12", "P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:823",
        "P:QUEST_XP:1065353216:1065353216:1065353216:80",
        "P:QUEST_REP:1065353216:1065353216:0:1065353216:51:0",
        "P:QUEST_MONEY:1065353216:1065353216:80", "P:QC_COUNT:0", "P:MIN_COUNT:0"}
    state.reply(rows, table.concat(wireCapabilities, ","))
    for _, name in ipairs(wireCapabilities) do
        equal(state.server:HasCapability(name), true, "all-capability snapshot retains " .. name)
    end
    equal(state.server:GetNPCQuestgiverTemplateState(823), false, "global template authority survives protocol upgrade")
    local redraws = state.refreshes()
    state.advance(10); state.heartbeat()
    equal(state.refreshes(), redraws, "compact capabilities do not cause heartbeat redraws")
    state.advance(10)
    assert(state.messages[#state.messages].payload:match(wire("^ACK")), "ACK renewal retains current protocol")
    state.reply({}, "HEARTBEAT")
    equal(state.server:GetNPCQuestgiverTemplateState(823), nil, "capability removal restores fallback")
    state.advance(31)
    equal(state.server:HasCapability("HEARTBEAT"), false, "30-second expiration is unchanged")
    tests = tests + 1
end

do
    local state = setup()
    state.snapshot(true, "0", true)
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    for index, mask in ipairs({"", "0000002a", "80000000", "00000020.00000001", "00000020.00000000"}) do
        local sequence = 100 + index
        state.receive(wire("BEGIN") .. token .. "~" .. sequence .. "~" .. mask .. "~0~0~" .. CATALOG .. "~0")
        state.receive(wire("END") .. token .. "~" .. sequence)
        equal(state.server:HasCapability("EVENTS"), true, "bad masks cannot replace accepted authority")
    end
    local padding = string.rep("0", 240 - #(wire("BEGIN") .. token .. "~200~00000020~0~"))
    local boundary = wire("BEGIN") .. token .. "~200~00000020~0~" .. padding
    equal(#boundary, 240, "receiver boundary fixture")
    state.receive(boundary .. "0"); state.receive(wire("END") .. token .. "~200")
    equal(state.server:HasCapability("EVENTS"), true, "241-byte BEGIN cannot replace authority")
    state.receive("BEGIN~18~" .. token .. "~201~EVENTS,HEARTBEAT~0~0")
    state.receive("END~18~" .. token .. "~201")
    equal(state.server:HasCapability("EVENTS"), true, "protocol 18 snapshot cannot replace current protocol state")
    state.advance(31)
    equal(state.server:HasCapability("EVENTS"), false, "rejected packets cannot renew old authority")
    state = setup(); state.info("18", "MISMATCH")
    equal(state.server:HasCapability("HEARTBEAT"), false, "INFO version 1 still diagnoses protocol 18 mismatch")
    tests = tests + 1
end

local function giverInferenceSetup(weekly)
    local state = setup()
    local env, mods = state.env, state.modules
    env.Questie.db.global = {}
    env._G = env
    local guid = "0xF130000337000001"
    local offered = 1
    env.UnitGUID = function() return guid end
    env.QuestieCompat.UnitGUID = function() return "Creature-0-1-0-0-823-000001" end
    env.QuestieCompat.GetQuestID = function() return offered end
    env.QuestieCompat.GetAvailableQuests, env.QuestieCompat.GetActiveQuests = function() end, function() end
    env.strsplit = function(separator, value)
        local fields = {}
        for part in value:gmatch("[^" .. separator .. "]+") do fields[#fields + 1] = part end
        return table.unpack(fields)
    end
    env.MAX_NUM_QUESTS = 0
    local available, db, _, drawn, calculate = availabilitySetup(state, true)
    local questId = weekly and 24579 or 101
    local quest = {Id = questId, Starts = {NPC = {823, 824}}, requiredLevel = 80, level = 80, tagInfoWasCached = true}
    local npcs = {
        [823] = {id = 823, name = "Restricted", npcFlags = 2,
            spawns = {[12] = {{10, 20, 0, 0, 0, 0, 0, 111}, {20, 30, 0, 0, 0, 0, 0, 112}}}},
        [824] = {id = 824, name = "Alternative", npcFlags = 2, spawns = {[40] = {{50, 60}}}},
    }
    db.questData[questId] = true
    db.GetQuest = function() return quest end
    db.GetQuestStartInfo = db.GetQuest
    db.GetNPC = function(_, id) return npcs[id] end
    db.QueryNPCSingle = function(id, field) return npcs[id] and npcs[id][field] end
    db.IsActiveEventQuest, db.HasAzerothCoreLocationCondition = function() return false end, function() return false end
    db.IsAzerothCoreAvailabilityConditionFulfilledForSpawnZone = function() return true end
    mods.QuestiePlayer.GetCurrentZoneId = function() return 12 end
    mods.Phasing.IsSpawnDataVisible = function() return true end
    mods.QuestieLib.GetSpawnDistance = function() return 100 end
    env.Questie.db.profile.spawnFilterDistance = 28
    local notes, broadcasts = {}, {}
    mods.QuestieMap.DrawWorldIcon = function(_, data)
        notes[#notes + 1] = data.StarterEntryId; drawn[data.Id] = true; return {}
    end
    mods.QuestieMap.UnloadQuestFrames = function(_, id) drawn[id], notes = nil, {} end
    mods.QuestieTooltips.RegisterQuestStartTooltip = function() end
    local file = assert(io.open("Modules/Network/DailyQuestComms/DailyQuestComms.lua", "r"))
    local broadcast = assert(file:read("*a"):gsub("\r\n", "\n"):match(
        "function DailyQuestComms.BroadcastUnavailableDailyQuests.-\nend"))
    file:close()
    env.FixtureAvailable, env.FixtureDaily = available, mods.DailyQuestComms
    env.FixtureSerializer = {Serialize = function(_, event) return event end}
    env.FixtureSend = function(event) broadcasts[#broadcasts + 1] = event end
    assert(load("local AvailableQuests, DailyQuestComms = FixtureAvailable, FixtureDaily\n"
        .. "local AceSerializer, _SendSerializedEventToAvailableChannels = FixtureSerializer, FixtureSend\n"
        .. broadcast, "@daily-broadcast", "t", env))()
    env.Questie.started = true
    local function catalog(restricted, live)
        local rows = {"P:QG_CONTEXT:0:12", "P:QGT_COUNT:" .. (restricted and 1 or 0)}
        if restricted then rows[#rows + 1] = "N:823" end
        for _, row in ipairs(live or {}) do rows[#rows + 1] = row end
        state.reply(rows, "QUESTGIVERS,QUESTGIVERTEMPLATES,HEARTBEAT")
        calculate()
    end
    return {state = state, env = env, available = available, questId = questId, calculate = calculate,
        catalog = catalog, broadcasts = broadcasts, count = function() return #notes end,
        raw = function(value) guid = value end, npcs = npcs,
        offer = function()
            offered = questId
            env.QuestieCompat.GetAvailableQuests = function() return {questID = questId} end
            env.MAX_NUM_QUESTS = 1
            env.QuestTitleButton1 = {IsVisible = function() return true end, GetID = function() return 1 end}
            env.GetAvailableTitle = function() return "Offered" end
            db.GetQuestIDFromName = function() return questId end
        end,
        bucket = function() return env.Questie.db.global.unavailableQuestSyncState["Test realm"][weekly and "weekly" or "daily"] end,
        incoming = {[weekly and "weekly" or "daily"] = {{npcId = 823, questIds = {questId}}}}}
end

for _, weekly in ipairs({false, true}) do
    for _, method in ipairs({"ValidateAvailableQuestsFromGossipShow", "ValidateAvailableQuestsFromQuestDetail",
        "ValidateAvailableQuestsFromQuestGreeting"}) do
        local h = giverInferenceSetup(weekly)
        h.catalog(true, {"G:823:111:0:F130000337000001"})
        equal(h.count(), 1, "restricted entry preserves the alternative starter")
        h.available[method]()
        equal(h.available.IsUnavailableForCurrentReset(h.questId), false, method .. " cannot infer from a restricted giver")
        equal(#h.broadcasts, 0, "invalid dialog observations are not broadcast")
        equal(h.available.MergeUnavailableQuestSnapshot(h.incoming), false, "restricted peer snapshot rejected")
        h.available.RemoveQuestsForToday(823, {h.questId})
        h.state.modules.DailyQuestComms.BroadcastUnavailableDailyQuests(823, {h.questId})
        equal(h.available.GetUnavailableQuestSnapshot(), nil, "restricted observations cannot be stored or exported")
        equal(h.available.GetUnavailableQuestSnapshotDelta(), nil, "restricted observations cannot enter sync deltas")
        equal(#h.broadcasts, 0, "direct broadcast also rejects an unsafe source")
        h.catalog(false)
        equal(h.count(), 3, "restoring functionality restores both NPCs")
        h.catalog(true)
        h.state.reply({"P:QG_CONTEXT:0:12"}, "QUESTGIVERS,HEARTBEAT"); h.calculate()
        equal(h.count(), 3, "removing template capability restores static starters")
        h.state.reply({}, "HEARTBEAT"); h.calculate()
        equal(h.count(), 3, "capability removal does not resurrect a bad reset cache")

        h = giverInferenceSetup(weekly)
        h.calculate()
        h.available[method]()
        equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "ordinary no-bridge gossip inference is preserved")
        equal(#h.broadcasts, 1, "ordinary inference is still broadcast")
        tests = tests + 1
    end

    local h = giverInferenceSetup(weekly)
    h.calculate()
    h.available.RemoveQuestsForToday(823, {h.questId})
    equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "legacy observation precondition")
    h.catalog(true)
    equal(h.bucket().byNpc[823], nil, "fresh restriction clears legacy observations only at that NPC")
    equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "legacy quest lookup is repaired")
    equal(h.count(), 1, "legacy cache cleanup redraws the valid alternative")
    local redraws = h.state.refreshes()
    h.catalog(true)
    equal(h.state.refreshes(), redraws, "unchanged restriction and clean cache do not redraw")
    h.state.reply({}, "HEARTBEAT"); h.calculate()
    equal(h.count(), 3, "capability removal retains the repaired cache")
    equal(h.available.GetUnavailableQuestSnapshot(), nil, "repaired records are absent from saved sync data")

    h = giverInferenceSetup(weekly)
    h.calculate()
    h.available.RemoveQuestsForToday(823, {h.questId})
    h.available.RemoveQuestsForToday(824, {h.questId})
    h.catalog(true)
    equal(h.bucket().byNpc[823], nil, "restricted legacy source removed")
    equal(h.bucket().byNpc[824][h.questId], true, "independent unrestricted source retained")
    equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "independent legitimate restriction remains effective")
    equal(h.available.GetUnavailableQuestSnapshot()[weekly and "weekly" or "daily"][1].npcId, 824,
        "only the unrestricted source is synchronized")
    tests = tests + 1

    for _, method in ipairs({"ValidateAvailableQuestsFromGossipShow", "ValidateAvailableQuestsFromQuestDetail",
        "ValidateAvailableQuestsFromQuestGreeting"}) do
        h = giverInferenceSetup(weekly)
        h.catalog(true, {"G:823:111:1:F130000337000001", "G:823:111:0:F130000337000002"})
        equal(h.state.server:GetNPCQuestgiverState(823, 12, 111, 0), true, "spawn marker keeps an observed positive copy")
        equal(h.available.CanInferQuestAvailability(823), false, "entry-only peer data cannot resolve mixed runtime copies")
        h.raw("0xF130000337000002"); h.available[method]()
        equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "negative runtime copy cannot infer")
        h.raw("0xF130000337000001"); h.available[method]()
        equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "positive live override can infer normally")
        equal(type(h.bucket().byNpc[823][h.questId]), "string", "positive observation retains its evidence")
        equal(h.available.GetUnavailableQuestSnapshot(), nil, "ambiguous entry-only sync omits a local positive observation")
        equal(#h.broadcasts, 0, "mixed spawn evidence is never flattened into an entry-only broadcast")
        h.catalog(true, {"G:823:111:1:F130000337000001", "G:823:111:0:F130000337000002"})
        equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "cleanup preserves proven positive observations")
        h.state.reply({}, "HEARTBEAT")
        equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "bridge removal preserves legitimate inference")
        h.catalog(true, {"G:823:111:0:F130000337000002"})
        h.raw("0xF130000337000002"); h.offer(); h.available[method]()
        equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "explicit offers still repair cache at a restricted giver")
        equal(h.count(), 1, "explicit offer restores the alternative starter without trusting missing offers")
        tests = tests + 1
    end
end

do
    local h = giverInferenceSetup(false)
    h.state.env.Questie.started = false
    h.env.Questie.db.global.unavailableQuestSyncState = {["Test realm"] = {
        daily = {nextReset = 2000000000, byNpc = {[823] = {[h.questId] = true}}, byQuest = {[h.questId] = true}},
    }}
    h.catalog(true)
    equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "first saved-state load prunes restricted sources")
    h.state.env.Questie.started = true
    h.catalog(false, {"G:823:111:0:F130000337000001"})
    h.available.ValidateAvailableQuestsFromGossipShow()
    equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "enabled template does not override a live negative")
    h.state.advance(31); h.available.ValidateAvailableQuestsFromGossipShow()
    equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "expired authority restores ordinary inference")
    h = giverInferenceSetup(false)
    h.state.info("17", "MISMATCH"); h.calculate(); h.available.ValidateAvailableQuestsFromGossipShow()
    equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "protocol mismatch retains normal inference")
    h = giverInferenceSetup(false)
    h.npcs[823].npcFlags = 1
    h.catalog(true)
    h.available.ValidateAvailableQuestsFromGossipShow()
    equal(h.available.IsUnavailableForCurrentReset(h.questId), true, "unknown scripted template preserves fallback")
    h = giverInferenceSetup(false)
    h.calculate()
    h.available.RemoveQuestsForToday(823, {h.questId})
    h.catalog(false, {"G:823:111:1:F130000337000001", "G:823:111:0:F130000337000002"})
    equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "a negative runtime copy invalidates unverified legacy data")
    h.catalog(false, {"G:823:111:1:F130000337000001"})
    h.available.RemoveQuestsForToday(823, {h.questId})
    local redraws = h.state.refreshes()
    h.catalog(false, {"G:823:111:1:F130000337000001", "G:823:111:0:F130000337000002"})
    equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "same marker key still cleans newly unsafe source observations")
    assert(h.state.refreshes() > redraws, "cache cleanup refreshes markers even when merged spawn state is unchanged")
    tests = tests + 1
end

-- Player-specific condition restrictions are additional vetoes, never grants.
do
    local state = setup()
    local available, db, queries, drawn, calculate = availabilitySetup(state)
    for _, id in ipairs({8985, 11451, 8286}) do db.questData[id] = true end
    calculate()
    equal(drawn[11451], true, "static Alicia's Poem marker before bridge")
    local caps = "QUESTCONDITIONS,HEARTBEAT"
    local blocked = {"P:QC_COUNT:3", "C:8985", "C:11451", "C:8286"}
    state.reply(blocked, caps); calculate()
    for _, id in ipairs({8985, 11451, 8286}) do
        equal(db.IsDoable(id), false, "additional server predicate vetoes quest " .. id)
        equal(drawn[id], nil, "restricted starter removed " .. id)
    end
    local other = setup()
    equal(other.server:GetQuestAvailabilityState(11451), nil, "another character never inherits restrictions")
    equal(table.concat(state.server:GetConditionRestrictedQuests(), ","), "8286,8985,11451", "sorted negative catalog")
    local redraws = state.refreshes()
    state.reply(blocked, caps)
    equal(state.refreshes(), redraws, "unchanged conditions do not request redraws")
    state.advance(10); state.heartbeat()
    equal(state.refreshes(), redraws, "condition heartbeat does not request redraws")
    available.RemoveQuestsForToday(823, {11451})
    available.MergeUnavailableQuestSnapshot({daily = {{npcId = 823, questIds = {11451}}}})
    equal(available.IsUnavailableForCurrentReset(11451), true, "personal veto remains runtime availability")
    local saved = available.GetUnavailableQuestSnapshot()
    assert(not saved or not next(saved.daily or {}), "personal veto cannot be broadcast in daily synchronization")
    state.modules.QuestiePlayer.currentQuestlog[11451] = {}
    equal(db.IsDoable(11451), true, "accepted quests remain eligible for tracking")
    state.modules.QuestiePlayer.currentQuestlog[11451] = nil
    state.reply({"P:QC_COUNT:0"}, caps); calculate()
    equal(available.IsUnavailableForCurrentReset(11451), false, "personal veto was not stored as a daily observation")
    equal(drawn[11451], true, "restored quest condition redraws starter")
    queries[11451] = {blockedCondition = true}
    equal(db.IsDoable(11451), false, "empty negative catalog cannot bypass existing generated conditions")
    queries[11451] = {tooHigh = true}
    available.ResetLevelRequirementCache()
    calculate(); equal(drawn[11451], nil, "empty catalog cannot bypass normal level visibility")
    queries[11451] = nil
    available.ResetLevelRequirementCache()
    state.reply(blocked, caps)
    state.reply({}, "HEARTBEAT"); calculate()
    equal(drawn[11451], true, "capability disabled or omitted restores fallback")
    state.reply(blocked, caps)
    state.advance(31); calculate()
    equal(drawn[11451], true, "expired conditions restore fallback")
    state.reply(blocked, caps, nil, "19"); calculate()
    equal(drawn[11451], true, "older protocol cannot introduce authority")
    tests = tests + 1
end

do
    local state = setup()
    local caps = "QUESTCONDITIONS,HEARTBEAT"
    state.reply({"P:QC_COUNT:1", "C:11451"}, caps)
    for _, rows in ipairs({
        {}, {"C:8985"}, {"P:QC_COUNT:0", "C:8985"}, {"P:QC_COUNT:2", "C:8985"},
        {"P:QC_COUNT:2", "C:8985", "C:8985"}, {"P:QC_COUNT:0", "P:QC_COUNT:0"},
        {"P:QC_COUNT:513"}, {"P:QC_COUNT:1", "C:0"}, {"P:QC_COUNT:1", "C:1:0"},
        {"P:QC_COUNT:1", "C:4294967296"}, {"P:QC_COUNT:-1"},
    }) do
        state.reply(rows, caps)
        equal(state.server:GetQuestAvailabilityState(11451), false, "malformed catalog cannot replace authority")
    end
    state.reply({"P:QC_COUNT:1", "C:8985"}, caps, nil, nil, 2)
    equal(state.server:GetQuestAvailabilityState(11451), false, "incomplete snapshot cannot replace authority")
    state.reply({"P:QC_COUNT:1", "C:8985"}, "HEARTBEAT")
    equal(state.server:GetQuestAvailabilityState(11451), false, "unadvertised condition rows rejected")
    local maximum = {"P:QC_COUNT:512"}
    for id = 1, 512 do maximum[#maximum + 1] = "C:" .. id end
    state.reply(maximum, caps)
    equal(#state.server:GetConditionRestrictedQuests(), 512, "complete maximum catalog accepted")
    tests = tests + 1
end

-- Personal restrictions suppress synchronization without erasing legitimate history.
do
    local state = setup()
    local available, db, _, _, calculate = availabilitySetup(state)
    db.questData[11451] = true
    calculate(); available.RemoveQuestsForToday(823, {11451})
    assert(available.GetUnavailableQuestSnapshot(), "legitimate earlier daily observation exists")
    state.reply({"P:QC_COUNT:1", "C:11451"}, "QUESTCONDITIONS,HEARTBEAT")
    equal(available.GetUnavailableQuestSnapshot(), nil, "personal restriction suppresses old observations in full exports")
    equal(available.GetUnavailableQuestSnapshotDelta(), nil, "personal restriction suppresses old observations in delta exports")
    state.env.SlashCmdList.QUESTIESERVER("conditions")
    assert(printed(state, "[Server bridge] Quest conditions:"):find("11451", 1, true), "condition diagnostics list restricted IDs")
    state.reply({}, "HEARTBEAT")
    assert(available.GetUnavailableQuestSnapshot(), "capability removal preserves legitimate earlier daily observations")
    local older = setup()
    older.info("19", "MISMATCH")
    equal(older.server:GetConditionRestrictedQuests(), nil, "protocol 19 bridge retains static fallback")
    tests = tests + 1
end

-- Exercise production starter rendering while the player is in a different zone.
do
    local state = setup()
    local available, db, _, drawn, calculate = availabilitySetup(state, true)
    local mods, env = state.modules, state.env
    env.Questie.db.profile.spawnFilterDistance = 28
    mods.QuestiePlayer.GetCurrentZoneId = function() return 12 end
    mods.Phasing.IsSpawnDataVisible = function() return true end
    mods.QuestieLib.GetSpawnDistance = function() return 100 end
    db.IsActiveEventQuest = function() return false end
    db.HasAzerothCoreLocationCondition = function() return false end
    db.IsAzerothCoreAvailabilityConditionFulfilledForSpawnZone = function() return true end
    local npc = {id = 823, name = "Remote starter", npcFlags = 2,
        spawns = {[4395] = {{10, 20, 0, 0, 571, 0, 0, 79942}}}}
    db.GetNPC = function() return npc end
    db.QueryNPCSingle = function(_, field) return npc[field] end
    local quest = {Id = 11451, Starts = {NPC = {823}}, requiredLevel = 60, level = 60, tagInfoWasCached = true}
    db.questData[11451] = true
    db.GetQuest = function() return quest end
    db.GetQuestStartInfo = db.GetQuest
    local icons = 0
    mods.QuestieMap.DrawWorldIcon = function(_, data)
        drawn[data.Id] = true; icons = icons + 1; return {}
    end
    mods.QuestieMap.DrawWaypoints = function() end
    mods.QuestieTooltips.RegisterQuestStartTooltip = function() end
    env.Questie.started = true
    calculate(); equal(drawn[11451], true, "remote starter rendered before restriction")
    state.reply({"P:QC_COUNT:1", "C:11451"}, "QUESTCONDITIONS,HEARTBEAT"); calculate()
    equal(drawn[11451], nil, "remote Dalaran starter hidden from Elwynn")
    env.selectedWorldMap = "Northrend continent"
    state.event("ZONE_CHANGED_NEW_AREA"); calculate()
    equal(drawn[11451], nil, "continent maps and zone transitions retain condition authority")
    equal(icons, 1, "restricted map changes do not redraw starter")
    state.reply({"P:QC_COUNT:0"}, "QUESTCONDITIONS,HEARTBEAT"); calculate()
    equal(drawn[11451], true, "condition removal restores remote starter")
    tests = tests + 1
end

-- Advanced Search must explain personal server conditions rather than daily selection.
do
    local state = setup()
    local available, db = availabilitySetup(state)
    local questId = 783
    db.questData[questId] = true
    db.IsDailyQuest = function() return false end
    local function explanation(expected, reason)
        local text, show, actual = db.IsDoableVerbose(questId, false, true, true)
        equal(text, expected, "brief condition availability explanation")
        equal(actual, reason, "condition availability reason")
        equal(show, not db.IsDoable(questId), "verbose and boolean eligibility agree")
    end
    local function restrict()
        state.reply({"P:QC_COUNT:1", "C:" .. questId}, "QUESTCONDITIONS,HEARTBEAT")
    end
    explanation("Available", db.DoableStates.AVAILABLE)
    equal(state.server:IsQuestConditionRestricted(questId), nil, "absent bridge supplies no condition authority")
    restrict()
    explanation("Unavailable: Server quest conditions not met", db.DoableStates.ACORE_CONDITION)
    equal(state.server:IsQuestConditionRestricted(questId), true, "condition diagnostic identifies source")
    local text, show, reason = db.IsDoableVerbose(questId, false, true, false)
    assert(text:find("Quest 783", 1, true) and text:find("server quest conditions", 1, true))
    equal(show, true, "full explanation requests a reason label")
    equal(reason, db.DoableStates.ACORE_CONDITION, "full explanation uses the condition category")
    state.modules.QuestiePlayer.currentQuestlog[questId] = {}
    explanation("Available: Player is on quest", db.DoableStates.QUEST_LOG)
    state.modules.QuestiePlayer.currentQuestlog[questId] = nil
    state.reply({"D:783", "P:QC_COUNT:1", "C:783"}, "QUESTDISABLES,QUESTCONDITIONS,HEARTBEAT")
    explanation("Unavailable: Disabled by server", db.DoableStates.SERVER_DISABLED)
    state.reply({"P:QC_COUNT:0"}, "QUESTCONDITIONS,HEARTBEAT")
    equal(state.server:IsQuestConditionRestricted(questId), false, "restored condition is not a grant")
    explanation("Available", db.DoableStates.AVAILABLE)
    restrict(); state.reply({}, "HEARTBEAT")
    explanation("Available", db.DoableStates.AVAILABLE)
    equal(state.server:IsQuestConditionRestricted(questId), nil, "capability removal removes condition reason")
    restrict(); state.advance(31)
    explanation("Available", db.DoableStates.AVAILABLE)
    equal(state.server:IsQuestConditionRestricted(questId), nil, "expiration removes condition reason")
    state.reply({"Q:783:9000:0"}, "QUESTPOOLS,HEARTBEAT")
    explanation("Unavailable: Not selected by server", db.DoableStates.MISSING_DAILY)
    state.reply({}, "HEARTBEAT")
    db.IsDailyQuest = function() return true end
    available.RemoveQuestsForToday(823, {questId})
    text, show, reason = db.IsDoableVerbose(questId, false, true, true)
    equal(text, "Unavailable: Daily quest not active", "ordinary daily inference keeps its explanation")
    equal(reason, db.DoableStates.MISSING_DAILY, "ordinary daily inference keeps its category")
    tests = tests + 1
end

-- Shared catalogs are complete immutable inputs to later complete private snapshots.
do
    local state = setup()
    local caps = "EVENTS,QUESTPOOLS,SCOURGE,QUELDANAS,KALUAK,WINTERGRASP,RESETS,HEARTBEAT"
    local function upvalue(fn, key)
        for index = 1, 100 do
            local name, value = debug.getupvalue(fn, index)
            if name == key then return value end
            if not name then break end
        end
        error("missing bridge upvalue: " .. key)
    end
    local handler = upvalue(state.frame.OnEvent, "HandleMessage")
    state.reply({"E:63:0:0", "E:64:424:1", "Q:13830:5676", "Q:13832:5676",
        "P:QUEST_RESETS:2000000000:2000000001", "P:SERVER_TIME:1900000000",
        "P:EVENT_COUNT:1", "A:63", "P:POOL_COUNT:1", "S:13830",
        "P:SC_ACTIVE:1", "U:2219:7", "U:3426:1", "P:KA_FINISHED:0",
        "P:WG_STATE:1:0:0", "R:13177:1"}, caps, nil, nil, nil, {raw = true})
    equal(state.server:IsEventActive(63), true, "raw current protocol snapshot accepted")
    local acceptedCatalog = upvalue(handler, "catalog")
    local first = upvalue(handler, "snapshot")
    for key in pairs(acceptedCatalog.state) do
        assert(({eventDefinitions = true, poolMembers = true, disabledQuests = true, resets = true})[key],
            "catalog stores only stable metadata: " .. key)
    end
    equal(acceptedCatalog.state.eventDefinitions[63].active, nil, "catalog event definition has no live flag")
    equal(acceptedCatalog.state.poolMembers[13830], 5676, "catalog retains pool membership only")
    state.reply({"P:SERVER_TIME:1900000001", "P:EVENT_COUNT:1", "A:64",
        "P:POOL_COUNT:2", "S:13830", "S:13832", "P:SC_ACTIVE:0", "U:2219:0", "U:3426:2",
        "P:KA_FINISHED:1", "P:WG_STATE:1:1:1", "R:13179:0"}, caps,
        nil, nil, nil, {reuse = true, raw = true})
    equal(upvalue(handler, "catalog"), acceptedCatalog, "live update retains the exact stable catalog")
    equal(state.server:IsEventActive(63), false, "retained catalog applies event stop")
    equal(state.server:IsHolidayActive(424), true, "retained catalog applies holiday start")
    equal(state.server:IsPooledQuestActive(13832), true, "retained catalog applies multiple pool selections")
    equal(state.server:IsScourgeInvasionActive(), false, "scourge state changes with unchanged catalog")
    equal(state.server:GetProgressValue(2219, "SCOURGE"), 0, "progress changes with unchanged catalog")
    equal(state.server:GetProgressValue(3426, "QUELDANAS"), 2, "Quel'Danas phase changes with unchanged catalog")
    equal(state.server:IsKaluakDerbyFinished(), true, "Kaluak changes with unchanged catalog")
    equal(state.server:GetWintergraspState().battle, true, "Wintergrasp changes with unchanged catalog")
    equal(table.concat(state.server:GetWintergraspQuests(), ","), "13179", "Wintergrasp membership is a complete live replacement")
    equal(first.events[63].active, true, "later event stop does not mutate prior snapshot")
    equal(first.poolQuests[13832].active, false, "later pool selection does not mutate prior snapshot")
    equal(first.ui[2219], 7, "later progress does not mutate prior snapshot")
    equal(first.wintergrasp.battle, false, "later Wintergrasp state does not mutate prior snapshot")
    state.reply({"P:SERVER_TIME:1900000002", "P:EVENT_COUNT:0", "P:POOL_COUNT:0",
        "P:SC_ACTIVE:0", "U:3426:0", "P:KA_FINISHED:?", "P:WG_STATE:?:?:?"}, caps,
        nil, nil, nil, {reuse = true, raw = true})
    equal(#state.server:GetActiveEvents(), 0, "complete empty event selection clears prior activity")
    equal(state.server:IsPooledQuestActive(13830), false, "complete empty pool selection clears prior activity")
    equal(state.server:GetQuestPoolId(13830), 5676, "empty pool selection retains catalog membership")
    equal(state.server:GetProgressValue(2219, "SCOURGE"), nil, "omitted progress cannot leak from previous batch")
    equal(state.server:IsKaluakDerbyFinished(), nil, "unknown Kaluak state clears prior completion")
    equal(state.server:GetWintergraspState().loaded, false, "unloaded Wintergrasp clears prior battle")
    equal(state.server:GetQuestResetTimes().weekly, 2000000000, "live update retains static reset deadlines")
    equal(acceptedCatalog.state.eventDefinitions[64].active, nil, "live start never mutates cached event metadata")
    tests = tests + 1
end

do
    local state = setup()
    local caps = "EVENTS,QUESTPOOLS,HEARTBEAT"
    state.reply({"E:63:0:0:1", "Q:13830:5676:1"}, caps)
    local redraws = state.refreshes()
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    local header = wire() .. token .. "~1000"
    state.receive("BEGIN" .. header .. "~" .. encodeCaps(caps) .. "~2~2~" .. CATALOG .. "~2")
    state.receive("PART" .. header .. "~1~P:EVENT_COUNT:0")
    state.receive("PART" .. header .. "~2~P:POOL_COUNT:0")
    state.receive("END" .. header)
    equal(state.server:IsEventActive(63), true, "live count rows cannot enter the catalog prefix")
    for _, rows in ipairs({
        {}, {"P:EVENT_COUNT:0"}, {"P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:0", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:0", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:-1", "P:POOL_COUNT:0"}, {"P:EVENT_COUNT:bad", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:4097", "P:POOL_COUNT:0"}, {"P:EVENT_COUNT:0:extra", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:-1"}, {"P:EVENT_COUNT:0", "P:POOL_COUNT:4097"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:"}, {"P:EVENT_COUNT:0", "P:POOL_COUNT:0:extra"},
        {"P:EVENT_COUNT:1", "P:POOL_COUNT:0"}, {"P:EVENT_COUNT:0", "P:POOL_COUNT:1"},
        {"P:EVENT_COUNT:0", "A:63", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:0", "S:13830"},
        {"P:EVENT_COUNT:2", "A:63", "A:63", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:2", "S:13830", "S:13830"},
        {"P:EVENT_COUNT:1", "A:64", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:1", "S:13832"},
        {"P:EVENT_COUNT:1", "A:0", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:1", "A:65536", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:1", "A:bad", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:1", "A:63:1", "P:POOL_COUNT:0"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:1", "S:0"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:1", "S:4294967296"},
        {"P:EVENT_COUNT:0", "P:POOL_COUNT:1", "S:13830:1"},
        {"E:63:0:0", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
        {"Q:13830:5676", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
    }) do
        state.reply(rows, caps, nil, nil, nil, {reuse = true, raw = true})
        equal(state.server:IsEventActive(63), true, "invalid live selection cannot replace complete event authority")
        equal(state.server:IsPooledQuestActive(13830), true, "invalid live selection cannot replace complete pool authority")
        equal(state.refreshes(), redraws, "invalid live selection cannot redraw")
    end
    state.reply({"P:EVENT_COUNT:0", "P:POOL_COUNT:0"}, caps, nil, nil, "END", {reuse = true, raw = true})
    equal(state.server:IsEventActive(63), true, "incomplete live replacement cannot publish")
    state.reply({"P:EVENT_COUNT:0", "P:POOL_COUNT:0"}, caps, nil, nil, nil, {reuse = true, raw = true})
    equal(state.server:IsEventActive(63), false, "invalid updates cannot poison catalog reuse")
    equal(state.server:IsPooledQuestActive(13830), false, "valid empty replacement publishes after invalid attempts")
    tests = tests + 1
end

do
    local caps = "EVENTS,QUESTPOOLS,HEARTBEAT"
    local state = setup()
    state.reply({"P:EVENT_COUNT:0", "P:POOL_COUNT:0"}, caps,
        nil, nil, nil, {reuse = true, raw = true})
    equal(state.server:HasCapability("EVENTS"), false, "live rows cannot create a missing catalog")
    state.advance(2)
    assert(state.messages[#state.messages].payload:match("~%-$"), "missing selection metadata requests a full catalog")
    state.reply({"E:63:0:0:1", "Q:13830:5676:1"}, caps)
    for _, rows in ipairs({
        {"E:63:0:0:0", "Q:13830:5676", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
        {"E:63:0:0", "Q:13830:5676:0", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
        {"E:63:0:2", "Q:13830:5676", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
        {"E:63:0:0", "E:63:0:0", "Q:13830:5676", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
        {"E:63:0:0", "Q:13830:5676", "Q:13830:5676", "P:EVENT_COUNT:0", "P:POOL_COUNT:0"},
    }) do
        state.reply(rows, caps, nil, nil, nil, {raw = true})
        equal(state.server:IsEventActive(63), true, "invalid current protocol metadata cannot replace accepted catalog")
        equal(state.server:IsPooledQuestActive(13830), true, "legacy pool row cannot replace current protocol membership")
    end
    state.reply({"P:EVENT_COUNT:0", "P:POOL_COUNT:0"}, caps,
        nil, nil, nil, {reuse = true, raw = true, id = string.rep("B", 64)})
    equal(state.server:IsEventActive(63), true, "unknown catalog reference cannot clear current selections")
    state.advance(2)
    assert(state.messages[#state.messages].payload:match("~" .. CATALOG .. "$"), "unknown catalog reference requests accepted catalog replacement")
    state.reply({"E:63:0:0:1", "Q:13830:5676:1"}, caps, nil, nil, nil, {reuse = true})
    local oldToken = state.messages[#state.messages].payload:match(wire("^WATCH") .. "([^~]+)~")
    state.server:WatchWorldState(999); state.advance(2)
    local newToken = state.messages[#state.messages].payload:match(wire("^WATCH") .. "([^~]+)~")
    assert(oldToken ~= newToken, "subscription change establishes a new token")
    local staleHeader = wire() .. oldToken .. "~99999"
    state.receive("BEGIN" .. staleHeader .. "~" .. encodeCaps(caps) .. "~2~2~" .. CATALOG .. "~R")
    state.receive("PART" .. staleHeader .. "~1~P:EVENT_COUNT:0")
    state.receive("PART" .. staleHeader .. "~2~P:POOL_COUNT:0")
    state.receive("END" .. staleHeader)
    equal(state.server:IsEventActive(63), true, "old token cannot clear new-token retained event state")
    state.reply({"P:EVENT_COUNT:0", "P:POOL_COUNT:0"}, caps,
        nil, "21", nil, {reuse = true, raw = true})
    equal(state.server:IsPooledQuestActive(13830), true, "protocol 21 reply cannot clear current protocol selections")
    state.reply({}, "HEARTBEAT", nil, nil, nil, {reuse = true})
    equal(state.server:HasCapability("EVENTS"), true, "reference cannot remove catalog capabilities")
    state.reply({}, "HEARTBEAT", nil, nil, nil, {id = string.rep("B", 64)})
    equal(state.server:IsEventActive(63), nil, "new catalog capability removal restores event fallback")
    equal(state.server:IsPooledQuestActive(13830), nil, "new catalog capability removal restores pool fallback")
    state = setup()
    state.reply({"E:63:0:0:1", "Q:13830:5676:1"}, caps)
    state.elapse(30)
    state.reply({"P:EVENT_COUNT:1", "A:63", "P:POOL_COUNT:1", "S:13830"}, caps,
        nil, nil, nil, {reuse = true, raw = true})
    equal(state.server:IsEventActive(63), nil, "live rows cannot revive expired event metadata")
    equal(state.server:IsPooledQuestActive(13830), nil, "live rows cannot revive expired pool metadata")
    state.advance(0)
    assert(state.messages[#state.messages].payload:match("~%-$"), "expired catalog reference requests a full replacement")
    tests = tests + 1
end

do
    local state = setup()
    state.reply({}, "HEARTBEAT")
    state.reply({}, "HEARTBEAT,QUESTDISABLES", nil, nil, nil, {reuse = true})
    equal(state.server:HasCapability("QUESTDISABLES"), false, "reference cannot add authority absent from cached catalog")
    state = setup(); state.snapshot(true, "0", true)
    for id = 4000000000, 4000000014 do state.server:GetWorldState(id) end
    state.advance(2)
    local request = state.messages[#state.messages].payload
    assert(#request <= 240 and request:match("~%-$"), "maximum subscription request omits catalog hint to respect 240 bytes")
    tests = tests + 1
end

do
    local state = setup()
    local caps = "EVENTS,QUESTDISABLES,QUESTPOOLS,HEARTBEAT"
    state.reply({"E:63:0:0:1", "D:783", "Q:24579:5678:0"}, caps)
    local redraws = state.refreshes()
    for _ = 1, 10 do state.reply({"E:63:0:0:1"}, caps, nil, nil, nil, {reuse = true}) end
    equal(state.server:IsQuestDisabled(783), true, "reference retains complete disabled catalog")
    equal(state.server:IsEventActive(63), true, "reference applies current event selection")
    equal(state.server:IsPooledQuestActive(24579), false, "reference applies complete empty pool selection")
    equal(state.refreshes(), redraws, "unchanged references do not redraw")
    state.env.SlashCmdList.QUESTIESERVER("")
    assert(printed(state, "[Server bridge] Catalogs:"):find("1 full, 10 reused; last update: 3 rows, 3 parts", 1, true))
    state.advance(10); state.heartbeat()
    equal(state.refreshes(), redraws, "heartbeat retains cached authority without redraw")
    state.reply({}, "HEARTBEAT", nil, nil, nil, {id = string.rep("B", 64)})
    equal(state.server:IsQuestDisabled(783), nil, "new full catalog removes old capabilities")
    state.reply({}, "HEARTBEAT", nil, nil, nil, {reuse = true, id = string.rep("B", 64)})
    equal(state.server:IsQuestDisabled(783), nil, "removed catalog data cannot return through reference")
    tests = tests + 1
end

do
    local state = setup()
    local caps = "QUESTDISABLES,HEARTBEAT"
    state.reply({}, caps, nil, nil, nil, {reuse = true})
    equal(state.server:HasCapability("QUESTDISABLES"), false, "cold reference cannot establish authority")
    state.advance(2)
    assert(state.messages[#state.messages].payload:match("~%-$"), "missing catalog requests full replacement")
    state.reply({"D:783"}, caps)
    state.reply({}, caps, nil, nil, nil, {reuse = true, id = string.rep("B", 64)})
    equal(state.server:IsQuestDisabled(783), true, "unknown catalog cannot replace accepted authority")
    state.advance(2)
    assert(state.messages[#state.messages].payload:match("~" .. CATALOG .. "$"), "resync advertises only accepted catalog")
    for _, id in ipairs({"", "A", string.rep("a", 64), string.rep("A", 65), string.rep("G", 64)}) do
        state.reply({"D:784"}, caps, nil, nil, nil, {id = id})
        equal(state.server:IsQuestDisabled(783), true, "malformed catalog ID rejected")
    end
    state.reply({"D:784"}, caps, nil, nil, nil, {reuse = true})
    equal(state.server:IsQuestDisabled(784), false, "private rows cannot mutate cached catalog")
    state.reply({}, caps, nil, nil, nil, {reuse = true})
    equal(state.server:IsQuestDisabled(783), true, "failed update leaves cached catalog intact")
    state.reply({"D:784"}, caps, nil, nil, "END", {id = string.rep("B", 64)})
    equal(state.server:IsQuestDisabled(783), true, "incomplete replacement cannot publish catalog")
    state.elapse(6)
    state.reply({}, caps, nil, nil, nil, {reuse = true})
    equal(state.server:IsQuestDisabled(783), true, "incomplete replacement cannot poison accepted catalog")
    tests = tests + 1
end

do
    local state = setup()
    local caps = "QUESTDISABLES,HEARTBEAT"
    state.reply({"D:783"}, caps)
    state.elapse(29)
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    state.receive(wire("BEGIN") .. token .. "~1000~00008020~0~0~" .. CATALOG .. "~R")
    state.elapse(2)
    state.receive(wire("END") .. token .. "~1000")
    equal(state.server:IsQuestDisabled(783), nil, "reference cannot revive catalog that expired during assembly")
    state.advance(0)
    assert(state.messages[#state.messages].payload:match("~%-$"), "expired catalog is not advertised during recovery")
    state.reply({"D:784"}, caps, nil, nil, nil, {id = string.rep("B", 64)})
    equal(state.server:IsQuestDisabled(783), false, "restart replacement clears former restrictions")
    equal(state.server:IsQuestDisabled(784), true, "restart replacement applies current restrictions")
    tests = tests + 1
end

do
    local state = setup()
    local _, db = availabilitySetup(state)
    local zone = 12
    state.modules.QuestiePlayer.GetCurrentZoneId = function() return zone end
    db.QueryNPCSingle = function(_, field) if field == "npcFlags" then return 2 end end
    local caps = "QUESTDISABLES,QUESTGIVERS,QUESTGIVERTEMPLATES,HEARTBEAT"
    state.reply({"D:783", "P:QG_CONTEXT:0:12", "P:QGT_COUNT:1", "N:823",
        "G:823:111:1:F130000337000001", "G:824:222:0:F130000338000002"}, caps)
    equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), true, "fresh live positive overrides template locally")
    equal(state.server:GetNPCQuestgiverState(824, 12, 222, 0), false, "fresh live negative restricts normal template")
    local oldToken = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    zone = 40
    state.event("ZONE_CHANGED_NEW_AREA")
    equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), false, "old positive cannot override remote template after transition")
    equal(state.server:GetNPCQuestgiverState(824, 12, 222, 0), nil, "old negative cannot restrict previous zone")
    state.advance(2)
    assert(state.messages[#state.messages].payload:match("~" .. CATALOG .. "$"), "zone WATCH reuses fresh common catalog")
    local newToken = state.messages[#state.messages].payload:match(wire("^WATCH") .. "([^~]+)~")
    assert(newToken ~= oldToken)
    state.receive(wire("BEGIN") .. oldToken .. "~999~00000020~0~0~" .. CATALOG .. "~R")
    state.receive(wire("END") .. oldToken .. "~999")
    state.reply({"P:QG_CONTEXT:0:40", "P:QGT_COUNT:1", "N:823"}, caps, nil, nil, nil, {reuse = true})
    equal(state.server:IsQuestDisabled(783), true, "new token reference preserves global disabled catalog")
    equal(state.server:GetNPCQuestgiverState(823, 12, 111, 0), false, "complete local replacement drops previous positive")
    equal(state.server:GetNPCQuestgiverState(824, 12, 222, 0), nil, "complete local replacement drops previous negative")
    tests = tests + 1
end

-- Packed catalogs count toward the logical row limit even when absent from wire.
do
    local state = setup()
    local caps = "EVENTS,QUESTDISABLES,HEARTBEAT"
    local rows, parts, packed = {}, {}, ""
    for id = 1, 4093 do rows[#rows + 1] = "D:" .. id end
    rows[#rows + 1], rows[#rows + 2], rows[#rows + 3] = "E:63:0:0", "P:EVENT_COUNT:1", "A:63"
    for _, row in ipairs(rows) do
        if #packed + #row + 1 > 150 then parts[#parts + 1], packed = packed, "" end
        packed = packed == "" and row or packed .. ";" .. row
    end
    if packed ~= "" then parts[#parts + 1] = packed end
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    local header = wire() .. token .. "~1"
    state.receive("BEGIN" .. header .. "~" .. encodeCaps(caps) .. "~4096~" .. #parts .. "~" .. CATALOG .. "~4094")
    for index, part in ipairs(parts) do state.receive("PART" .. header .. "~" .. index .. "~" .. part) end
    state.receive("END" .. header)
    equal(state.server:IsEventActive(63), true, "4096 logical rows include catalog and live selections")
    header = wire() .. token .. "~2"
    state.receive("BEGIN" .. header .. "~" .. encodeCaps(caps) .. "~1~1~" .. CATALOG .. "~R")
    state.receive("PART" .. header .. "~1~P:EVENT_COUNT:0")
    state.receive("END" .. header)
    equal(state.server:IsEventActive(63), false, "boundary-sized catalog accepts a smaller complete live selection")
    header = wire() .. token .. "~3"
    state.receive("BEGIN" .. header .. "~" .. encodeCaps(caps .. ",QUESTCONDITIONS") .. "~3~1~" .. CATALOG .. "~R")
    state.receive("PART" .. header .. "~1~P:EVENT_COUNT:1;A:63;P:QC_COUNT:0")
    state.receive("END" .. header)
    equal(state.server:IsEventActive(63), false, "4097 combined rows reject the entire live update")
    equal(state.server:IsQuestDisabled(4093), true, "logical overflow preserves complete catalog authority")
    tests = tests + 1
end

do
    local state = setup()
    local parts = {}
    for id = 1, 4095 do
        local row = "D:" .. id
        if #parts == 0 or #parts[#parts] + #row + 1 > 150 then parts[#parts + 1] = row
        else parts[#parts] = parts[#parts] .. ";" .. row end
    end
    local token = state.messages[1].payload:match(wire("^WATCH") .. "([^~]+)~")
    state.receive(wire("BEGIN") .. token .. "~1~00008020~4095~" .. #parts .. "~" .. CATALOG .. "~4095")
    for index, part in ipairs(parts) do state.receive(wire("PART") .. token .. "~1~" .. index .. "~" .. part) end
    state.receive(wire("END") .. token .. "~1")
    equal(state.server:IsQuestDisabled(4095), true, "large complete catalog accepted")
    state.reply({"P:QG_CONTEXT:0:12", "P:QGT_COUNT:0"},
        "QUESTDISABLES,QUESTGIVERS,QUESTGIVERTEMPLATES,HEARTBEAT", nil, nil, nil, {reuse = true})
    equal(state.server:HasCapability("QUESTGIVERS"), false, "logical overflow rejects private replacement")
    equal(state.server:IsQuestDisabled(4095), true, "overflow does not partially replace catalog")
    state = setup(); state.info("20", "MISMATCH")
    equal(state.server:HasCapability("HEARTBEAT"), false, "protocol 20 bridge safely falls back")
    tests = tests + 1
end

-- Availability comparisons preserve the public gates without per-quest public lookups.
do
    local state = setup()
    local server = state.server
    local function compare()
        local ids, seen, known = {}, {}, false
        for _, getter in ipairs({"GetPooledQuests", "GetWintergraspQuests", "GetICCQuests",
            "GetDisabledQuests", "GetConditionRestrictedQuests"}) do
            local members = server[getter](server)
            if members then known = true end
            for _, id in ipairs(members or {}) do
                if not seen[id] then ids[#ids + 1], seen[id] = id, true end
            end
        end
        table.sort(ids)
        local parts = {}
        for _, id in ipairs(ids) do
            parts[#parts + 1] = id .. ":" .. tostring(server:GetQuestPoolId(id))
                .. ":" .. tostring(server:GetQuestAvailabilityState(id))
        end
        equal(server:GetQuestStateKey(), known and table.concat(parts, ";") or "unknown",
            "comparison key matches independent public gates")
        local controlled = server:GetStateControlledQuests()
        equal(controlled and table.concat(controlled, ","), known and table.concat(ids, ",") or nil,
            "controlled quest union preserves empty versus unavailable catalogs")
        if controlled then controlled[1] = -1 end
        equal(server:GetQuestStateKey(), known and table.concat(parts, ";") or "unknown",
            "caller cannot mutate cached IDs through the public catalog")
    end
    compare()
    local caps = "QUESTPOOLS,WINTERGRASP,ICC,QUESTDISABLES,QUESTCONDITIONS,HEARTBEAT"
    local function rows(active, pool)
        return {"Q:24869:" .. pool .. ":" .. active, "Q:13154:5678:1", "D:8985",
            "P:QC_COUNT:1", "C:11451", "P:WG_STATE:1:0:0", "R:13154:0",
            "P:ICC_STATE:100:0:24869:0:0", "I:24869:1", "I:24873:0"}
    end
    state.reply(rows("0", 5676), caps); compare()
    equal(table.concat(server:GetStateControlledQuests(), ","), "8985,11451,13154,24869,24873",
        "all five availability sources are included and deduplicated")
    equal(server:GetQuestAvailabilityState(24869), false, "negative pool overrides positive raid gate")
    local key = server:GetQuestStateKey()
    state.reply(rows("1", 5676), caps, nil, nil, "END")
    equal(server:GetQuestStateKey(), key, "incomplete snapshot cannot replace cached availability")
    state.reply({"D:8985", "D:8985"}, "QUESTDISABLES,HEARTBEAT")
    equal(server:GetQuestStateKey(), key, "malformed replacement cannot invalidate complete cached authority")
    state.reply(rows("1", 5676), caps); compare()
    assert(server:GetQuestStateKey() ~= key, "selection change invalidates comparison")
    key = server:GetQuestStateKey()
    state.reply(rows("1", 9000), caps); compare()
    assert(server:GetQuestStateKey() ~= key, "pool membership change matters even with identical availability")
    state.event("PLAYER_ENTERING_WORLD"); compare()
    equal(server:GetQuestAvailabilityState(24873), nil, "pending raid context discards old negative gate immediately")
    equal(server:GetQuestAvailabilityState(24869), true, "pending raid context retains independent pool authority")
    state.advance(2)
    state.reply(rows("1", 9000), caps); compare()
    state.reply({"P:WG_STATE:?:?:?", "P:ICC_STATE:?:?:?:?:?", "P:QC_COUNT:0"}, caps); compare()
    state.reply({"P:WG_STATE:1:0:0", "P:ICC_STATE:0:0:0:0:0"}, "WINTERGRASP,ICC,HEARTBEAT"); compare()
    state.reply({"P:QC_COUNT:0"}, "QUESTCONDITIONS,HEARTBEAT"); compare()
    equal(server:GetQuestStateKey(), "", "supported empty catalog differs from missing authority")
    state.reply({}, "HEARTBEAT"); compare()
    equal(server:GetQuestStateKey(), "unknown", "capability removal removes cached authority")
    state.reply(rows("0", 5676), caps)
    state.elapse(30); compare()
    equal(server:GetQuestStateKey(), "unknown", "exact 30-second expiry applies before frame cleanup")
    state.reply(rows("1", 5676), caps); compare()
    equal(server:GetQuestAvailabilityState(11451), false, "reconnection restores character-specific restriction")
    state.advance(31)
    state.info("18", "MISMATCH"); compare()
    equal(server:GetQuestStateKey(), "unknown", "protocol mismatch keeps static fallback")
    tests = tests + 1
end

do
    local state = setup()
    local sorts = 0
    state.env.table = setmetatable({sort = function(...)
        sorts = sorts + 1
        return table.sort(...)
    end}, {__index = table})
    local caps = "QUESTPOOLS,QUESTDISABLES,QUESTCONDITIONS,QUESTGIVERS,HEARTBEAT"
    local rows = {"P:QC_COUNT:0", "P:QG_CONTEXT:0:12"}
    for id = 1, 600 do rows[#rows + 1] = "D:" .. id end
    for id = 1001, 1160 do rows[#rows + 1] = "Q:" .. id .. ":5676:1" end
    local function liveRows(private)
        for id = 1001, 1160 do private[#private + 1] = "Q:" .. id .. ":5676:1" end
        return private
    end
    state.reply(rows, caps)
    equal(sorts, 1, "large combined catalog needs only one union sort")
    local key, redraws = state.server:GetQuestStateKey(), state.refreshes()
    for pass = 1, 10 do
        state.reply(liveRows({"P:QC_COUNT:0", "P:QG_CONTEXT:0:" .. (pass % 2 == 0 and 12 or 40)}),
            caps, nil, nil, nil, {reuse = true})
        state.refresh()
        equal(state.server:GetQuestStateKey(), key, "private zone updates retain availability comparison")
    end
    state.advance(10); state.heartbeat()
    equal(sorts, 1, "reused catalogs, empty private conditions, preferences and heartbeats do not rebuild union")
    equal(state.refreshes(), redraws, "unrelated updates request no availability redraw")
    local reads, getTime = 0, state.env.GetTime
    state.env.GetTime = function() reads = reads + 1; return getTime() end
    equal(state.server:GetQuestStateKey(), key, "cached comparison remains available")
    equal(reads, 1, "cached comparison still checks freshness once")
    local lookups = 0
    for _, name in ipairs({"GetQuestPoolId", "GetQuestAvailabilityState", "GetStateControlledQuests"}) do
        local original = state.server[name]
        state.server[name] = function(...)
            lookups = lookups + 1
            return original(...)
        end
    end
    state.refresh()
    equal(lookups, 0, "integration no longer calls public getters for each controlled quest")
    state.reply(liveRows({"P:QC_COUNT:1", "C:11451", "P:QG_CONTEXT:0:12"}), caps, nil, nil, nil, {reuse = true})
    equal(state.server:GetQuestAvailabilityState(11451), false, "changed private condition rebuilds authority")
    equal(sorts, 2, "changed private restriction rebuilds union once")
    state.reply(liveRows({"P:QG_CONTEXT:0:12"}), "QUESTPOOLS,QUESTDISABLES,QUESTGIVERS,HEARTBEAT",
        nil, nil, nil, {reuse = true})
    equal(state.server:GetQuestStateKey(), key, "private capability removal restores previous effective state")
    equal(state.server:GetQuestAvailabilityState(11451), nil, "removed condition authority cannot persist in cache")
    equal(sorts, 3, "capability removal invalidates comparison")
    redraws = state.refreshes()
    state.reply(rows, caps)
    equal(state.server:GetQuestStateKey(), key, "full replacement with same contents avoids redraw")
    equal(state.refreshes(), redraws, "equivalent full replacement requests no redraw")
    equal(sorts, 4, "new full catalog rebuilds once even when effective state is unchanged")
    tests = tests + 1
end

do
    local state = setup()
    local available, db = availabilitySetup(state)
    local function upvalue(name)
        for index = 1, 100 do
            local key, value = debug.getupvalue(available.InvalidateQuestgiverAvailability, index)
            if key == name then return value end
            if not key then break end
        end
        error("missing questgiver upvalue: " .. name)
    end
    local current, pending, dirty = upvalue("availableQuests"), upvalue("nextAvailableQuests"), upvalue("dirtySpawnVisibility")
    current[1000], current[1001], current[1003], current[1004] = true, true, true, true
    pending[1000], pending[1002], pending[1003], pending[1005] = true, true, true, true
    local quests = {[1000] = {Starts = {NPC = {823, 824}}}, [1001] = {Starts = {NPC = {823}}},
        [1002] = {Starts = {GameObject = {1}}}, [1003] = {Starts = {Item = {1}}}, [1005] = {Starts = {NPC = {823}}}}
    local queries = {}
    db.GetQuestStartInfo = function(id) queries[id] = (queries[id] or 0) + 1; return quests[id] end
    for pass, changedNpcs in ipairs({{[823] = true}, {[825] = true}, {}}) do
        queries = {}
        for id in pairs(current) do dirty[id] = nil end
        for id in pairs(pending) do dirty[id] = nil end
        equal(available.InvalidateQuestgiverAvailability(changedNpcs), pass == 1,
            "only an affected NPC starter requests a redraw")
        for id = 1000, 1005 do equal(queries[id], 1, "questgiver invalidation checks each quest once across both buffers") end
        equal(dirty[1000], pass == 1 and true or nil, "alternative NPC starter is invalidated when needed")
        equal(dirty[1001], pass == 1 and true or nil, "current-only quest remains included")
        equal(dirty[1005], pass == 1 and true or nil, "pending-only NPC quest remains included")
        equal(dirty[1002], nil, "pending-only gameobject starter remains untouched")
        equal(dirty[1003], nil, "item starter remains untouched")
    end
    equal(available.InvalidateQuestgiverAvailability(), true, "unfiltered legacy invalidation still marks NPC starters")
    tests = tests + 1
end

do
    local state, _, frames, calculate = starterRendererSetup({
        [823] = {[12] = {{10, 20, 0, 0, 0, 0, 0, 111}}},
        [824] = {[12] = {{30, 40, 0, 0, 0, 0, 0, 222}}},
    }, {[24579] = {823}, [24580] = {824}, [24581] = {823, 824}})
    calculate()
    local original, other, redraws = frames[24579][1], frames[24580][1], state.refreshes()
    local caps = "QUESTGIVERS,HEARTBEAT"
    state.reply({"P:QG_CONTEXT:0:12", "G:825:333:0:F130000339000001"}, caps)
    equal(state.refreshes(), redraws, "observations unrelated to available quests request no redraw")
    equal(frames[24579][1], original, "unrelated negative retains exact frame")
    state.reply({"P:QG_CONTEXT:0:12"}, caps)
    equal(state.refreshes(), redraws, "removing unrelated negative requests no redraw")
    state.reply({"P:QG_CONTEXT:0:12", "G:823:111:0:F130000337000001"}, caps)
    assert(state.refreshes() > redraws, "relevant negative requests a redraw")
    calculate()
    equal(frames[24579], nil, "affected marker is hidden")
    equal(#frames[24581], 1, "valid alternative remains visible")
    state.reply({}, "HEARTBEAT"); calculate()
    equal(#frames[24579], 1, "capability removal restores hidden NPC even without a live frame")
    equal(#frames[24581], 2, "capability removal restores all valid alternatives")
    equal(frames[24580][1], other, "unrelated quest keeps its original frame")
    tests = tests + 1
end

do
    for _, weekly in ipairs({false, true}) do
        local h = giverInferenceSetup(weekly)
        h.calculate()
        h.available.RemoveQuestsForToday(823, {h.questId})
        h.calculate()
        equal(h.count(), 0, "stored gossip observation removes quest from available buffers")
        local bucketName = weekly and "weekly" or "daily"
        h.env.Questie.db.global.unavailableQuestSyncState["Test realm"] = {
            [bucketName] = {nextReset = 2000000000, byNpc = {[823] = {[h.questId] = true}}, byQuest = {[h.questId] = true}},
        }
        local redraws = h.state.refreshes()
        h.catalog(true)
        assert(h.state.refreshes() > redraws, "first-load pruning requests refresh even without matching available quests")
        equal(h.available.IsUnavailableForCurrentReset(h.questId), false, "first-load pruning removes invalid unavailable inference")
        equal(h.count(), 1, "cleanup restores valid alternative starter")
        equal(h.available.GetUnavailableQuestSnapshot(), nil, "removed observations cannot be synchronized again")

        h = giverInferenceSetup(weekly)
        h.calculate()
        h.available.RemoveQuestsForToday(823, {h.questId})
        h.calculate()
        h.bucket().nextReset = 1
        redraws = h.state.refreshes()
        h.state.refresh()
        assert(h.state.refreshes() > redraws, "reset cleanup still requests refresh without a changed NPC key")
        h.calculate()
        equal(h.count(), 3, "normal reset restores all static starters without a bridge")
    end
    tests = tests + 1
end

-- Missing source names must not change location filtering or lose map/tooltip metadata.
for _, sourceType in ipairs({"NPC", "GameObject"}) do
    for _, register in ipairs({true, false}) do
        local state, available, frames = starterRendererSetup({[823] = {[12] = {{10, 20}}}}, {[844] = {823}})
        local mods, env = state.modules, state.env
        local db, tips = mods.QuestieDB, mods.QuestieTooltips
        local source = {id = 823, npcFlags = 2, spawns = {[12] = {{10, 20}}}}
        if sourceType == "NPC" then source.waypoints = {[40] = {{{30, 40}, {35, 45}}}} end
        db.GetNPC, db.GetObject = function() return source end, function() return source end
        db.QueryNPCSingle = function(_, field) return source[field] end
        db.HasAzerothCoreLocationCondition = function() return not register end
        db.IsAzerothCoreAvailabilityConditionFulfilled = function() return register end
        setmetatable(mods.l10n, {__call = function(_, text) return text == "Unknown" and "Inconnu" or text end})
        tips.private = {}
        assert(loadfile("Modules/Tooltips/Tooltip.lua", "t", env))()
        local key = (sourceType == "NPC" and "m_" or "o_") .. source.id
        local expected = "Inconnu (" .. key .. ")"
        local quest = {Id = 844, Starts = {[sourceType] = {823}}, requiredLevel = 80, level = 80}
        available.DrawAvailableQuest(quest)
        equal(#frames[844], sourceType == "NPC" and 2 or 1, "missing names preserve static and waypoint-only locations")
        for _, frame in ipairs(frames[844]) do
            equal(frame.data.Name, expected, "map icon gets localized fallback even without local tooltip registration")
        end
        local registered = tips.lookupByKey[key]
        equal(registered ~= nil, register, "location conditions still control tooltip registration")
        if register then
            equal(registered["844 " .. expected .. " 823"].name, expected, "tooltip uses the same source name")
            equal(tips.lookupKeysByQuestId[844][key], true, "preserve the fork's tooltip-key set")
        end
        tips:RegisterQuestStartTooltip(845, nil, source.id, key, sourceType)
        equal(tips.lookupByKey[key]["845 " .. expected .. " 823"].name, expected,
            "direct registrations also tolerate a nil source name")
        source.name, frames[844] = "Named source", nil
        available.DrawAvailableQuest(quest)
        equal(frames[844][1].data.Name, "Named source", "known names remain unchanged")
        tests = tests + 1
    end
end

do
    local state = setup()
    local command = state.env.SlashCmdList.QUESTIESERVER
    local complete = {[8551] = true}
    state.env.Questie.db.char = {complete = complete}
    state.env.QuestieCompat.HasRawServerQuestCompletion = function(id) return id == 8551 end
    state.env.QuestieCompat.GetQuestLogIndexByID = function(id) if id == 783 then return 2 end end
    command("quest 8551")
    equal(#state.messages, 1, "no request before a fresh subscription")
    assert(printed(state, "[Server bridge] Live quest status unavailable"))
    state.reply({"D:8551"}, "QUESTDISABLES,HEARTBEAT")
    local token = state.messages[1].payload:match("^WATCH~%d+~([^~]+)")
    local refreshes = state.refreshes()
    command("quest 8551")
    local query = wire("QUEST") .. token .. "~1~8551"
    equal(state.messages[2].payload, query, "quest query uses an independent request counter")
    assert(printed(state, "[Server bridge] Questie 8551: saved complete yes, client completion cache yes, in quest log no"))
    local count = #state.prints
    local response = query .. "~REWARDED~1~N"
    state.receive(response, "Other")
    state.receive(response, "Tester", "PARTY")
    state.receive(response:gsub("8551", "8552"), "Tester")
    state.receive(wire("QUEST") .. token .. "~9~8551~REWARDED~1~N")
    for _, tail in ipairs({"~BAD~1~N", "~ACTIVE~2~D0", "~NONE~0~W2", "~FAILED~0~R~extra", "~MISSING~1"}) do
        state.receive(query .. tail)
    end
    equal(#state.prints, count, "ignore foreign, stale and invalid quest replies")
    state.receive(response)
    state.receive(response)
    equal(#state.prints, count + 1, "print one matched response")
    assert(printed(state, "[Server bridge] Live quest 8551: rewarded, reward on record yes"))
    command("quest 783")
    equal(#state.messages, 2, "throttle rapid requests")
    local function check(id, body, expected)
        state.elapse(1)
        command("quest " .. id)
        local request = state.messages[#state.messages].payload
        state.receive(request .. "~" .. body)
        assert(state.prints[#state.prints]:find(expected, 1, true), expected)
    end
    check(783, "ACTIVE~0~N", "in progress")
    assert(printed(state, "[Server bridge] Questie 783:"):find("in quest log yes", 1, true))
    check(783, "COMPLETE~0~N", "awaiting turn-in")
    check(783, "FAILED~0~N", "failed")
    check(8551, "NONE~0~N", "differs from Questie's saved completion")
    equal(complete[8551], true, "diagnostics preserve Questie completion")
    check(13834, "NONE~1~D0", "completed today no")
    check(13834, "NONE~1~D1", "completed today yes")
    check(1, "NONE~1~W1", "completed this week yes")
    check(2, "NONE~1~M0", "completed this month no")
    check(3, "NONE~1~S1", "completed this season yes")
    check(4, "ACTIVE~1~R", "repeatable")
    check(4294967295, "MISSING", "quest ID not found")
    equal(state.refreshes(), refreshes, "no map refresh from diagnostics")
    state.elapse(1)
    command("quest 783")
    local last = state.messages[#state.messages].payload
    state.advance(5)
    assert(printed(state, "[Server bridge] No live reply for quest 783"))
    count = #state.prints
    state.receive(last .. "~ACTIVE~0~N")
    equal(#state.prints, count, "ignore late reply")
    state.elapse(13)
    equal(state.server:IsQuestDisabled(8551), nil, "quest replies cannot renew snapshots")
    tests = tests + 1
end

do
    local state = setup()
    availabilitySetup(state)
    local db, server = state.modules.QuestieDB, state.server
    local caps = "QUESTMINLEVELS,HEARTBEAT"
    local function level() return db.GetQuestMinLevel(783, function() return 12 end) end
    state.modules.QuestieLib.GetEffectiveQuestLevel = function() return 20, level(), 0 end
    local full, starter = {requiredLevel = 12}, {requiredLevel = 12}
    db.private.questCache[783], db.private.questStartCache[784] = full, starter
    state.modules.AvailableQuests.levelRequirementCache.stale = true
    equal(level(), 12, "static fallback before subscription")
    local rows = {"L:783-784=5,786-786=0", "L:800-800=80", "P:MIN_COUNT:4"}
    state.reply(rows, caps)
    equal(level(), 5, "lowered server level wins over static data")
    equal(full.requiredLevel, 5, "cached quest updates in place")
    equal(starter.requiredLevel, 5, "cached starter updates in place")
    equal(state.modules.AvailableQuests.levelRequirementCache.stale, nil, "live levels clear the map filter cache")
    equal(server:GetQuestMinLevel(784), 5, "inclusive range")
    equal(server:GetQuestMinLevel(785), nil, "range gap retains static data")
    equal(server:GetQuestMinLevel(786), 0, "zero override")
    equal(server:GetQuestMinLevel(800), 80, "higher requirement")
    state.env.SlashCmdList.QUESTIESERVER("levels")
    assert(printed(state, "[Server bridge] Minimum quest levels: 4 override(s)"))
    local refreshes = state.refreshes()
    state.reply(rows, caps, nil, nil, nil, {reuse = true})
    equal(state.refreshes(), refreshes, "unchanged minimums do not redraw")
    for _, invalid in ipairs({{}, {"L:783-783=1"}, {"L:783-783=256", "P:MIN_COUNT:1"},
        {"L:783-784=1,784-784=2", "P:MIN_COUNT:3"}, {"L:0-0=5", "P:MIN_COUNT:1"},
        {"L:1-4294967295=2", "P:MIN_COUNT:1"}, {"L:784-783=1", "P:MIN_COUNT:0"},
        {"L:783-783=3", "P:MIN_COUNT:2"}, {"P:MIN_COUNT:0", "P:MIN_COUNT:0"}}) do
        state.reply(invalid, caps)
        equal(level(), 5, "invalid minimum levels preserve previous complete state")
    end
    state.reply({"P:MIN_COUNT:0"}, caps)
    equal(level(), 12, "empty override set restores static level")
    assert(state.refreshes() > refreshes, "removing overrides refreshes availability")
    state.reply(rows, caps)
    state.reply({}, "HEARTBEAT")
    equal(level(), 12, "disabled feature restores static data")
    state.reply(rows, caps)
    state.advance(31)
    equal(level(), 12, "expired snapshot restores static data")
    equal(starter.requiredLevel, 12, "expiration restores cached starter level")
    tests = tests + 1
end

print("Server bridge: " .. tests .. " regression groups passed")
