---@class AvailableQuests
local AvailableQuests = QuestieLoader:CreateModule("AvailableQuests")

---@type ThreadLib
local ThreadLib = QuestieLoader:ImportModule("ThreadLib")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type QuestieTooltips
local QuestieTooltips = QuestieLoader:ImportModule("QuestieTooltips")
---@type QuestieCorrections
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
---@type QuestieQuestBlacklist
local QuestieQuestBlacklist = QuestieLoader:ImportModule("QuestieQuestBlacklist")
---@type IsleOfQuelDanas
local IsleOfQuelDanas = QuestieLoader:ImportModule("IsleOfQuelDanas")
local ServerIntegrations = QuestieLoader:ImportModule("QuestieServerIntegrations")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestieEvent
local QuestieEvent = QuestieLoader:ImportModule("QuestieEvent")
---@type DailyQuestComms
local DailyQuestComms = QuestieLoader:ImportModule("DailyQuestComms")
---@type QuestieServer
local QuestieServer = QuestieLoader:ImportModule("QuestieServer")
---@type Phasing
local Phasing = QuestieLoader:ImportModule("Phasing")
---@type QuestieIconVisibility
local QuestieIconVisibility = QuestieLoader:ImportModule("QuestieIconVisibility")
local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")

local GetQuestGreenRange = GetQuestGreenRange
local GetQuestID = QuestieCompat.GetQuestID
local RawUnitGUID = UnitGUID
local UnitGUID = QuestieCompat.UnitGUID
local yield = coroutine.yield
local tinsert = table.insert
local next = next
local time = time
local date = date
local tonumber = tonumber
local coRunning = coroutine.running
local getProfilerTime = QuestieLoader.GetProfilerTime

---@param onComplete function?
---@param yieldRefresh (fun(forceYield: boolean?): boolean)?
local function _UnloadQuestFrames(questId, iconType, noteType, onComplete, yieldRefresh, localOnly)
    if coRunning() then
        QuestieMap:UnloadQuestFrames(questId, iconType, noteType, yieldRefresh, localOnly)
        if onComplete then
            onComplete()
        end
    else
        ThreadLib.ThreadCallbackInstant(function()
            QuestieMap:UnloadQuestFrames(questId, iconType, noteType, nil, localOnly)
        end, function(success)
            if success and onComplete then
                onComplete()
            end
        end)
    end
end

local QUESTS_PER_YIELD = 24
local QUESTS_PER_YIELD_FAST = 512
-- Drawing is substantially more expensive than checking availability, so use a smaller normal batch.
local AVAILABLE_QUEST_DRAWS_PER_YIELD = 4
local AVAILABLE_QUEST_SLICE_SECONDS = 0.003
local questsPerYield = QUESTS_PER_YIELD
local isFastRefreshActive = false

-- Share one deadline across the scan and display passes, including nested frame
-- removal. Reset after resuming so suspended scheduler time is never charged.
local function _CreateRefreshYield()
    local deadline = getProfilerTime and (getProfilerTime() + AVAILABLE_QUEST_SLICE_SECONDS)
    return function(forceYield)
        if forceYield or (deadline and getProfilerTime() >= deadline) then
            yield()
            deadline = getProfilerTime and (getProfilerTime() + AVAILABLE_QUEST_SLICE_SECONDS)
            return true
        end
        return false
    end
end

--- Used to keep track of the active timer for CalculateAndDrawAll
---@type Ticker|nil
local timer
local timerStarted = false
local currentCallbacks = {}
local pendingRefreshRequested = false
local pendingFastRefresh = false
local pendingCallbacks = {}
local availableQuestStartTooltipsDirty = true

-- Keep track of all available quests to unload undoable when abandoning a quest
local availableQuests = {}
local nextAvailableQuests = {}
local availableQuestsByNpc = {}
---@type table<string, table<QuestId, boolean>>
local levelRequirementCache = {}
local repeatableQuestCache = {}
local dirtySpawnVisibility = {}

---@type string|nil
local lastNpcGuid
local unavailableQuestsDeterminedByTalking -- quests that were hidden after talking to an NPC
local unavailableQuestSyncState -- reset-aware unavailable daily/weekly quest snapshot by NPC
local unavailableQuestLookupDirty = true

AvailableQuests.levelRequirementCache = levelRequirementCache

local function _ClearTable(tbl)
    for key in pairs(tbl) do
        tbl[key] = nil
    end
end

-- These offers change during the fire event; absence cannot prove daily unavailability.
local availabilityInferenceBlacklist = {
    [11131] = true, -- Stop the Fires! (Alliance)
    [11219] = true, -- Stop the Fires! (Horde)
    [12135] = true, -- "Let the Fires Come!" (Alliance)
    [12139] = true, -- "Let the Fires Come!" (Horde)
}

local function _ShouldTrackNpcAvailability(questId)
    return not availabilityInferenceBlacklist[questId]
        and (QuestieDB.IsDailyQuest(questId) or QuestieDB.IsWeeklyQuest(questId) or QuestieDB.IsMonthlyQuest(questId))
end

function AvailableQuests.CanInferQuestAvailability(npcId, unit)
    local guid = unit and RawUnitGUID and RawUnitGUID(unit)
    local state = QuestieServer.GetNPCQuestgiverUnitState and QuestieServer:GetNPCQuestgiverUnitState(npcId, guid)
    if state ~= nil then return state, state and guid or nil end
    return not (QuestieServer.HasNPCQuestgiverRestrictions and QuestieServer:HasNPCQuestgiverRestrictions(npcId))
end

local function _ShouldRegisterQuestStartTooltip(questId)
    return not QuestieDB:HasAzerothCoreLocationCondition(questId) or QuestieDB:IsAzerothCoreAvailabilityConditionFulfilled(questId)
end

local function _ApplyRefreshSpeed(useFastRefresh)
    if useFastRefresh then
        questsPerYield = QUESTS_PER_YIELD_FAST
        isFastRefreshActive = true
    else
        questsPerYield = QUESTS_PER_YIELD
        isFastRefreshActive = false
    end
end

---@param callbacks function[]
---@param success boolean
---@param errorMessage string|nil
local function _RunCallbacks(callbacks, success, errorMessage)
    for i = 1, #callbacks do
        local callbackSuccess, callbackError = pcall(callbacks[i], success, errorMessage)
        if not callbackSuccess then
            Questie.Error("Error in AvailableQuests.CalculateAndDrawAll callback", callbackError)
        end
        callbacks[i] = nil
    end
end

local function _QueueRefreshRequest(callback, fastRefresh)
    pendingRefreshRequested = true
    pendingFastRefresh = pendingFastRefresh or (fastRefresh == true)
    if callback then
        tinsert(pendingCallbacks, callback)
    end
end

local _StartQueuedRefresh

local function _HasVisibleSpawnInZone(spawns)
    if not spawns then
        return true
    end

    for _, spawn in pairs(spawns) do
        if Phasing.IsSpawnDataVisible(spawn) then
            return true
        end
    end

    return false
end

local dungeons = ZoneDB:GetDungeons()
local function _CreateUnavailableQuestSyncBucket()
    return {
        nextReset = 0,
        byNpc = {},
        byQuest = {},
    }
end

local function _EnsureUnavailableQuestSyncBucket(syncState, bucketName)
    if type(syncState[bucketName]) ~= "table" then
        syncState[bucketName] = _CreateUnavailableQuestSyncBucket()
    end

    local bucket = syncState[bucketName]
    if type(bucket.byNpc) ~= "table" then
        bucket.byNpc = {}
    end
    if type(bucket.byQuest) ~= "table" then
        bucket.byQuest = {}
    end
    bucket.nextReset = tonumber(bucket.nextReset) or 0
    return bucket
end

local function _GetCurrentServerTimestamp()
    return QuestieCompat.GetServerTime()
end

local function _CalculateNextDailyResetTimestamp()
    local currentTimestamp = _GetCurrentServerTimestamp()
    local timeUntilReset = tonumber(QuestieCompat.GetQuestResetTime()) or 0
    if timeUntilReset < 0 then
        timeUntilReset = 0
    end
    return currentTimestamp + timeUntilReset
end

local function _CalculateNextWeeklyResetTimestamp()
    local currentTimestamp, currentDate = QuestieCompat.GetServerTime()
    local nextDailyReset = _CalculateNextDailyResetTimestamp()
    local dailyResetHour = tonumber(date("%H", nextDailyReset + 300)) or 0
    local weeklyResetDay = (Questie.db and Questie.db.profile and Questie.db.profile.weeklyResetDay) or 4
    local dayOffset = (weeklyResetDay - currentDate.weekday + 7) % 7
    if dayOffset == 0 and currentDate.hour >= dailyResetHour then
        dayOffset = 7
    end

    local nextWeeklyReset = time({
        year = currentDate.year,
        month = currentDate.month,
        day = currentDate.day + dayOffset,
        hour = dailyResetHour,
    })

    return nextWeeklyReset or (currentTimestamp + 7 * 24 * 60 * 60)
end

local function _ResetUnavailableQuestBucketIfNeeded(bucket, nextResetCalculator, currentTimestamp)
    if bucket.nextReset == 0 then
        bucket.nextReset = nextResetCalculator()
        return false
    end

    if currentTimestamp >= bucket.nextReset then
        bucket.byNpc = {}
        bucket.byQuest = {}
        bucket.nextReset = nextResetCalculator()
        return true
    end

    return false
end

local function _RebuildUnavailableQuestLookup(syncState)
    unavailableQuestsDeterminedByTalking = {}

    local dailyBucket = _EnsureUnavailableQuestSyncBucket(syncState, "daily")
    local weeklyBucket = _EnsureUnavailableQuestSyncBucket(syncState, "weekly")

    for questId in pairs(dailyBucket.byQuest) do
        unavailableQuestsDeterminedByTalking[questId] = true
    end

    for questId in pairs(weeklyBucket.byQuest) do
        unavailableQuestsDeterminedByTalking[questId] = true
    end
end

local function _PruneRestrictedQuestgiverObservations(syncState)
    local changed = false
    for _, bucketName in ipairs({"daily", "weekly"}) do
        local bucket = _EnsureUnavailableQuestSyncBucket(syncState, bucketName)
        local bucketChanged = false
        for npcId, quests in pairs(bucket.byNpc) do
            local canInfer = AvailableQuests.CanInferQuestAvailability(npcId)
            for questId, evidence in pairs(quests) do
                -- A GUID records an explicit live positive at observation time.
                if availabilityInferenceBlacklist[questId] or (not canInfer and type(evidence) ~= "string") then
                    quests[questId], bucketChanged = nil, true
                end
            end
            if not next(quests) then bucket.byNpc[npcId] = nil end
        end
        if bucketChanged then
            bucket.byQuest = {}
            for _, quests in pairs(bucket.byNpc) do
                for questId in pairs(quests) do bucket.byQuest[questId] = true end
            end
            changed = true
        end
    end
    return changed
end

local function _GetUnavailableQuestSyncState()
    local previousState = unavailableQuestSyncState
    local syncState
    if (not Questie.db) or (not Questie.db.global) then
        unavailableQuestSyncState = unavailableQuestSyncState or {}
        syncState = unavailableQuestSyncState
    else
        Questie.db.global.unavailableQuestSyncState = Questie.db.global.unavailableQuestSyncState or {}

        local realmName = GetRealmName()
        if type(Questie.db.global.unavailableQuestSyncState[realmName]) ~= "table" then
            Questie.db.global.unavailableQuestSyncState[realmName] = {}
        end

        syncState = Questie.db.global.unavailableQuestSyncState[realmName]
        unavailableQuestSyncState = syncState
    end

    local currentTimestamp = _GetCurrentServerTimestamp()
    local dailyReset = _ResetUnavailableQuestBucketIfNeeded(_EnsureUnavailableQuestSyncBucket(syncState, "daily"), _CalculateNextDailyResetTimestamp, currentTimestamp)
    local weeklyReset = _ResetUnavailableQuestBucketIfNeeded(_EnsureUnavailableQuestSyncBucket(syncState, "weekly"), _CalculateNextWeeklyResetTimestamp, currentTimestamp)
    local pruned = syncState ~= previousState and _PruneRestrictedQuestgiverObservations(syncState)
    if unavailableQuestLookupDirty or dailyReset or weeklyReset or pruned then
        _RebuildUnavailableQuestLookup(syncState)
        unavailableQuestLookupDirty = false
    end

    return syncState, dailyReset or weeklyReset or pruned
end

function AvailableQuests.PruneRestrictedQuestgiverObservations()
    local syncState, changed = _GetUnavailableQuestSyncState()
    if not _PruneRestrictedQuestgiverObservations(syncState) and not changed then return false end
    _RebuildUnavailableQuestLookup(syncState)
    lastNpcGuid = nil
    return true
end

---@return table<number, boolean>
local function _GetUnavailableQuestsDeterminedByTalking()
    _GetUnavailableQuestSyncState()
    unavailableQuestsDeterminedByTalking = unavailableQuestsDeterminedByTalking or {}
    return unavailableQuestsDeterminedByTalking
end

---@param questId QuestId
---@return boolean
function AvailableQuests.IsUnavailableForCurrentReset(questId)
    local selected = QuestieServer:GetQuestAvailabilityState(questId)
    if selected ~= nil then return not selected end
    return _GetUnavailableQuestsDeterminedByTalking()[questId] == true
end

local function _GetEffectiveUnavailableQuests()
    local observed = _GetUnavailableQuestsDeterminedByTalking()
    local ids = QuestieServer:GetStateControlledQuests()
    if not ids then return observed end
    -- Keep observations intact for fallback. Fresh pool/faction state overrides
    -- NPC-choice inference, never character or visibility requirements.
    local effective = {}
    for id, unavailable in pairs(observed) do effective[id] = unavailable end
    for _, id in ipairs(ids) do
        effective[id] = (not QuestiePlayer.currentQuestlog[id]) and QuestieServer:GetQuestAvailabilityState(id) == false or nil
    end
    return effective
end

QuestieDB.SetUnavailableQuestChecker(AvailableQuests.IsUnavailableForCurrentReset)

local function _GetUnavailableQuestBucketForQuest(syncState, questId)
    if QuestieDB.IsDailyQuest(questId) then
        return _EnsureUnavailableQuestSyncBucket(syncState, "daily")
    end

    if QuestieDB.IsWeeklyQuest(questId) then
        return _EnsureUnavailableQuestSyncBucket(syncState, "weekly")
    end

    if QuestieDB.IsMonthlyQuest(questId) then
        return _EnsureUnavailableQuestSyncBucket(syncState, "monthly")
    end
end

local function _IsQuestStillTrackedAsUnavailable(bucket, questId)
    for _, questIdsByNpc in pairs(bucket.byNpc) do
        if questIdsByNpc[questId] then
            return true
        end
    end
    return false
end

local function _StoreUnavailableQuestForToday(npcId, questId, evidence)
    local syncState = _GetUnavailableQuestSyncState()
    local bucket = _GetUnavailableQuestBucketForQuest(syncState, questId)
    if not bucket then
        return false
    end

    bucket.byNpc[npcId] = bucket.byNpc[npcId] or {}
    local wasNew = not bucket.byNpc[npcId][questId]
    bucket.byNpc[npcId][questId] = evidence or bucket.byNpc[npcId][questId] or true
    bucket.byQuest[questId] = true
    unavailableQuestsDeterminedByTalking[questId] = true
    unavailableQuestLookupDirty = false

    return wasNew
end

local function _ClearUnavailableQuestForToday(npcId, questId)
    local syncState = _GetUnavailableQuestSyncState()
    local bucket = _GetUnavailableQuestBucketForQuest(syncState, questId)

    unavailableQuestsDeterminedByTalking[questId] = nil
    if not bucket then
        return false
    end

    local removed = false
    local questsByNpc = bucket.byNpc[npcId]
    if questsByNpc and questsByNpc[questId] then
        questsByNpc[questId] = nil
        removed = true
        if not next(questsByNpc) then
            bucket.byNpc[npcId] = nil
        end
    end

    if bucket.byQuest[questId] and (not _IsQuestStillTrackedAsUnavailable(bucket, questId)) then
        bucket.byQuest[questId] = nil
        removed = true
    end

    if removed then
        unavailableQuestLookupDirty = false
    end

    return removed
end

-- An event/phase reopening invalidates observations made while its gate was closed.
-- Completion history and player-selected hides are independent and stay intact.
function AvailableQuests.ClearUnavailableQuestForLiveTransition(questId)
    _GetUnavailableQuestsDeterminedByTalking()
    local bucket = _GetUnavailableQuestBucketForQuest(_GetUnavailableQuestSyncState(), questId)
    if not bucket then return false end
    local npcIds = {}
    for npcId, quests in pairs(bucket.byNpc) do
        if quests[questId] then npcIds[#npcIds + 1] = npcId end
    end
    local changed = false
    for _, npcId in ipairs(npcIds) do changed = _ClearUnavailableQuestForToday(npcId, questId) or changed end
    if changed then lastNpcGuid = nil end
    return changed
end

local _CalculateAvailableQuests, _MarkActiveChildQuests, _AddStarter, _DrawAvailableQuest, _GetQuestIcon, _GetIconScaleForAvailable, _HasProperDistanceToAlreadyAddedSpawns, _RegisterQuestStartTooltips, _GetStructuredAvailableQuestsInGossip, _GetStructuredActiveQuestsInGossip, _RemoveQuestFromNpcAvailability, _SyncAvailableQuestDisplay, _HasLiveAvailableQuestFrames

-- A scan selects its level range once, then uses numeric quest IDs on cache hits.
local function _GetLevelRequirementCache(minLevel, maxLevel, playerLevel)
    local cacheKey = minLevel .. ":" .. maxLevel .. ":" .. playerLevel .. ":" .. Questie.db.profile.lowLevelStyle
    local cache = levelRequirementCache[cacheKey]
    if not cache then
        cache = {}
        levelRequirementCache[cacheKey] = cache
    end
    return cache
end

---@param questId QuestId
---@param minLevel Level
---@param maxLevel Level
---@param playerLevel Level?
---@return boolean
function AvailableQuests.IsLevelRequirementsFulfilled(questId, minLevel, maxLevel, playerLevel)
    playerLevel = playerLevel or QuestiePlayer.GetPlayerLevel()
    local cache = _GetLevelRequirementCache(minLevel, maxLevel, playerLevel)
    local isActiveEvent = QuestieEvent.activeQuests and QuestieEvent.activeQuests[questId]
    if not isActiveEvent and cache[questId] ~= nil then
        return cache[questId]
    end

    local isFulfilled = QuestieDB.IsLevelRequirementsFulfilled(questId, minLevel, maxLevel, playerLevel)
    -- Parent-log and active-event overrides are live decisions, not static level
    -- results. Never retain them when a quest/event changes between resumes.
    if not isActiveEvent then
        local parentQuestId = QuestieDB.QueryQuestSingle(questId, "parentQuest")
        if not parentQuestId or parentQuestId == 0 then cache[questId] = isFulfilled end
    end
    return isFulfilled
end

function AvailableQuests.ResetLevelRequirementCache()
    levelRequirementCache = {}
    AvailableQuests.levelRequirementCache = levelRequirementCache
end

function AvailableQuests.MarkQuestStartTooltipsDirty()
    availableQuestStartTooltipsDirty = true
end

-- Availability can remain true while a world/story transition changes locations.
-- Mark existing notes for replacement in the normal drawing thread.
function AvailableQuests.InvalidateSpawnVisibility(affected)
    local quests, checkedSpawns, npcSpawns, objectSpawns = {}, {}, {}, {}
    for questId in pairs(availableQuests) do quests[questId] = true end
    for questId in pairs(nextAvailableQuests) do quests[questId] = true end
    local function needsRefresh(id, cache, getter)
        local spawns = cache[id]
        if spawns == nil then
            local entity = getter(QuestieDB, id)
            spawns = entity and entity.spawns or false
            cache[id] = spawns
        end
        if not spawns then return false end
        local result = checkedSpawns[spawns]
        if result == nil then
            if affected then
                result = affected(spawns) or false
            else
                result = Phasing.HasDynamicSpawns(spawns)
            end
            checkedSpawns[spawns] = result
        end
        return result
    end
    for questId in pairs(quests) do
        local quest = QuestieDB.GetQuestStartInfo(questId)
        for _, npcId in ipairs(quest and quest.Starts and quest.Starts.NPC or {}) do
            if needsRefresh(npcId, npcSpawns, QuestieDB.GetNPC) then
                dirtySpawnVisibility[questId] = true
                break
            end
        end
        if not dirtySpawnVisibility[questId] then
            for _, objectId in ipairs(quest and quest.Starts and quest.Starts.GameObject or {}) do
                if needsRefresh(objectId, objectSpawns, QuestieDB.GetObject) then
                    dirtySpawnVisibility[questId] = true
                    break
                end
            end
        end
    end
end

function AvailableQuests.InvalidateQuestgiverAvailability(changedNpcs)
    lastNpcGuid = nil
    local quests, changed = {}, false
    for questId in pairs(availableQuests) do quests[questId] = true end
    for questId in pairs(nextAvailableQuests) do quests[questId] = true end
    for questId in pairs(quests) do
        local quest = QuestieDB.GetQuestStartInfo(questId)
        for _, npcId in ipairs(quest and quest.Starts and quest.Starts.NPC or {}) do
            if not changedNpcs or changedNpcs[npcId] then
                dirtySpawnVisibility[questId] = true
                changed = true
                break
            end
        end
    end
    return changed
end

AvailableQuests.InvalidateWintergraspSpawnVisibility = AvailableQuests.InvalidateSpawnVisibility

-- Repeatable quests should be controlled by showRepeatableQuests
local function _IsLevelRequirementsFulfilledForAvailable(questId, minLevel, maxLevel, playerLevel, isRepeatableQuest, levelCache, repeatableLevelCache)
    local isActiveEvent = QuestieEvent.activeQuests and QuestieEvent.activeQuests[questId]
    local isFulfilled
    if levelCache and not isActiveEvent then isFulfilled = levelCache[questId] end
    if isFulfilled == nil then
        isFulfilled = AvailableQuests.IsLevelRequirementsFulfilled(questId, minLevel, maxLevel, playerLevel)
    end
    if isFulfilled then
        return true
    end

    if isRepeatableQuest and Questie.db.profile.lowLevelStyle ~= Questie.LOWLEVEL_RANGE then
        if repeatableLevelCache and not isActiveEvent and repeatableLevelCache[questId] ~= nil then
            return repeatableLevelCache[questId]
        end
        return AvailableQuests.IsLevelRequirementsFulfilled(questId, 1, maxLevel, playerLevel)
    end

    return false
end

local function _IsHiddenByTrivialRepeatableSetting(questId, isRepeatableQuest, showTrivialRepeatableQuests)
    if (not isRepeatableQuest) or showTrivialRepeatableQuests then
        return false
    end

    local questLevel = QuestieDB.QueryQuestSingle(questId, "questLevel")
    return questLevel and QuestieDB.IsTrivial(questLevel)
end

_GetStructuredAvailableQuestsInGossip = function(npcGuid)
    local rawAvailableQuests = { QuestieCompat.GetAvailableQuests() }
    local availableQuestsInGossip = {}

    if type(rawAvailableQuests[1]) == "table" then
        for _, gossipQuest in pairs(rawAvailableQuests) do
            local questId = gossipQuest.questID
            if (not questId) or questId == 0 then
                questId = QuestieDB.GetQuestIDFromName(gossipQuest.title, npcGuid, true)
            end
            tinsert(availableQuestsInGossip, {
                questID = questId,
                title = gossipQuest.title,
            })
        end
    else
        for i = 1, #rawAvailableQuests, 7 do
            local title = rawAvailableQuests[i]
            if title then
                tinsert(availableQuestsInGossip, {
                    questID = QuestieDB.GetQuestIDFromName(title, npcGuid, true),
                    title = title,
                })
            end
        end
    end

    return availableQuestsInGossip
end

_GetStructuredActiveQuestsInGossip = function(npcGuid)
    local rawActiveQuests = { QuestieCompat.GetActiveQuests() }
    local activeQuests = {}

    if type(rawActiveQuests[1]) == "table" then
        for _, gossipQuest in pairs(rawActiveQuests) do
            local questId = gossipQuest.questID
            if (not questId) or questId == 0 then
                questId = QuestieDB.GetQuestIDFromName(gossipQuest.title, npcGuid, false)
            end
            tinsert(activeQuests, {
                questID = questId,
                title = gossipQuest.title,
            })
        end
    else
        for i = 1, #rawActiveQuests, 6 do
            local title = rawActiveQuests[i]
            if title then
                tinsert(activeQuests, {
                    questID = QuestieDB.GetQuestIDFromName(title, npcGuid, false),
                    title = title,
                })
            end
        end
    end

    return activeQuests
end

_StartQueuedRefresh = function()
    if timer or (not pendingRefreshRequested) then
        return
    end

    local useFastRefresh = pendingFastRefresh
    currentCallbacks = pendingCallbacks
    pendingCallbacks = {}
    pendingRefreshRequested = false
    pendingFastRefresh = false
    timerStarted = false

    _ApplyRefreshSpeed(useFastRefresh)

    timer = ThreadLib.Thread(function()
        timerStarted = true
        _CalculateAvailableQuests()
    end, 0, "Error in AvailableQuests.CalculateAndDrawAll", function(success, errorMessage)
        local callbacks = currentCallbacks
        currentCallbacks = {}
        timer = nil
        timerStarted = false
        _ApplyRefreshSpeed(false)
        _RunCallbacks(callbacks, success, errorMessage)
        _StartQueuedRefresh()
        if success and not timer and QuestieJourney.RefreshCompletionView then
            QuestieJourney:RefreshCompletionView()
        end
    end, "AvailableQuests.CalculateAndDrawAll")
end

---@param callback function | nil
---@param fastRefresh boolean|nil
function AvailableQuests.CalculateAndDrawAll(callback, fastRefresh)
    Questie.Debug(Questie.DEBUG_INFO, "[AvailableQuests.CalculateAndDrawAll]")

    if timer then
        if not timerStarted then
            if fastRefresh and not isFastRefreshActive then
                _ApplyRefreshSpeed(true)
            end
            if callback then
                tinsert(currentCallbacks, callback)
            end
        else
            _QueueRefreshRequest(callback, fastRefresh)
        end
        return
    end

    _QueueRefreshRequest(callback, fastRefresh)
    _StartQueuedRefresh()
end

function AvailableQuests.RebuildAll(callback, fastRefresh)
    local questIds = {}

    for questId in pairs(availableQuests) do
        tinsert(questIds, questId)
    end

    for i = 1, #questIds do
        AvailableQuests.RemoveAvailableQuest(questIds[i])
    end

    AvailableQuests.CalculateAndDrawAll(callback, fastRefresh)
end

-- Recolor already drawn available-quest icons immediately on level changes
function AvailableQuests.RefreshVisibleAvailableIcons()
    for questId in pairs(QuestieMap.questIdFrames) do
        local oldIcon, newIcon

        QuestieMap:ForQuestFrames(questId, function(frame)
            if frame and frame.data and frame.data.Type == "available" and frame.data.QuestData then
                oldIcon = frame.data.Icon
                newIcon = _GetQuestIcon(frame.data.QuestData)
                return true
            end
        end)

        if newIcon and oldIcon and newIcon ~= oldIcon then
            QuestieMap:ForQuestFrames(questId, function(frame)
                if frame and frame.data and frame.data.Type == "available" and frame.data.QuestData then
                    frame:SetQuestIcon(Questie.usedIcons[newIcon])
                    frame.data.Icon = newIcon
                end
            end)
        end
    end
end

-- Remove currently shown available quests that no longer match the active level filter.
function AvailableQuests.PruneByCurrentLevelFilter()
    local playerLevel = QuestiePlayer.GetPlayerLevel()
    local minLevel = playerLevel - GetQuestGreenRange("player")
    local maxLevel = playerLevel
    local showTrivialRepeatableQuests = QuestieIconVisibility:IsEnabledAnywhere("trivialRepeatable")

    if Questie.db.profile.lowLevelStyle == Questie.LOWLEVEL_RANGE then
        minLevel = Questie.db.profile.minLevelFilter
        maxLevel = Questie.db.profile.maxLevelFilter
    elseif Questie.db.profile.lowLevelStyle == Questie.LOWLEVEL_OFFSET then
        minLevel = playerLevel - Questie.db.profile.manualLevelOffset
    end

    for questId in pairs(availableQuests) do
        local isRepeatableQuest = QuestieDB.IsRepeatable(questId)
        if _IsHiddenByTrivialRepeatableSetting(questId, isRepeatableQuest, showTrivialRepeatableQuests) or
            (not _IsLevelRequirementsFulfilledForAvailable(questId, minLevel, maxLevel, playerLevel, isRepeatableQuest)) then
            AvailableQuests.RemoveAvailableQuest(questId)
        end
    end
end

local function _NpcStarterLocationAvailable(npc, zone, spawn)
    if not QuestieServer.GetNPCQuestgiverState then
        return true
    end

    return QuestieServer:GetNPCQuestgiverState(npc.id, zone, spawn and spawn[8], spawn and spawn[5]) ~= false
end

local function _NpcStarterHasVisibleAllowedSpawnInZone(npc, zone)
    for _, spawn in ipairs(npc.spawns and npc.spawns[zone] or {}) do
        if Phasing.IsSpawnDataVisible(spawn)
            and _NpcStarterLocationAvailable(npc, zone, spawn) then
            return true
        end
    end
    return false
end

local function _NpcStarterHasAllowedLocation(npc)
    local hasLocation = false

    for zone, spawns in pairs(npc.spawns or {}) do
        for _, spawn in pairs(spawns) do
            hasLocation = true
            if _NpcStarterLocationAvailable(npc, zone, spawn) then return true end
        end
    end

    for zone, waypoints in pairs(npc.waypoints or {}) do
        if next(waypoints) and _NpcStarterLocationAvailable(npc, zone) then return true end
    end

    return not hasLocation and _NpcStarterLocationAvailable(npc)
end

local function _NpcStarterLocalTooltipAvailable(npc)
    local zone = QuestiePlayer:GetCurrentZoneId()
    local spawns = zone and npc.spawns and npc.spawns[zone]

    if not spawns or #spawns == 0 then return _NpcStarterLocationAvailable(npc, zone) end

    for _, spawn in ipairs(spawns) do
        if _NpcStarterLocationAvailable(npc, zone, spawn) then return true end
    end

    return false
end

--Draw a single available quest, it is used by the CalculateAndDrawAll function.
---@param quest Quest
function AvailableQuests.DrawAvailableQuest(quest) -- prevent recursion
    --? Some quests can be started by an item, NPC, and/or a GameObject

    local added = 0
    local limit = Questie.db.profile.availableIconLimit or 0
    local function _AddStarterWithLimit(starter, drawTooltipKey, fallbackTooltipKey, tooltipType)
        if (not starter) then
            return
        end

        if drawTooltipKey == "m_" .. starter.id then
            if not _NpcStarterHasAllowedLocation(starter) then return end
            if playerFaction == "Alliance" and starter.friendlyToFaction == "H" then
                return
            elseif playerFaction == "Horde" and starter.friendlyToFaction == "A" then
                return
            end
        end

        if limit == 0 or added < limit then
            added = added + _AddStarter(starter, quest, drawTooltipKey, (limit == 0 and 0) or (limit - added))
        elseif _ShouldRegisterQuestStartTooltip(quest.Id) and (drawTooltipKey ~= "m_" .. starter.id or _NpcStarterLocalTooltipAvailable(starter)) then
            QuestieTooltips:RegisterQuestStartTooltip(quest.Id, starter.name, starter.id, fallbackTooltipKey, tooltipType)
        end
    end

    if QuestieIconVisibility:IsEnabledAnywhere("itemStart") and quest.Starts["Item"] then
        local items = quest.Starts["Item"]
        for i = 1, #items do
            local item = QuestieDB:GetItem(items[i])
            if item then
                for _, source in ipairs(item.Sources) do
                    if source.Type == "monster" then
                        local npcId = source.Id
                        local npc = QuestieDB:GetNPC(npcId)
                        _AddStarterWithLimit(npc, "im_" .. npcId, "m_" .. npcId, "itemFromMonster")
                    end
                end

                if item.objectDrops then
                    for _, objectId in pairs(item.objectDrops) do
                        local object = QuestieDB:GetObject(objectId)
                        _AddStarterWithLimit(object, "io_" .. objectId, "o_" .. objectId, "itemFromObject")
                    end
                end
            end
        end
    end

    if quest.Starts["GameObject"] then
        local gameObjects = quest.Starts["GameObject"]
        for i = 1, #gameObjects do
            local obj = QuestieDB:GetObject(gameObjects[i])
            _AddStarterWithLimit(obj, "o_" .. gameObjects[i], "o_" .. gameObjects[i], "Object")
        end
    end
    if (quest.Starts["NPC"]) then
        local npcs = quest.Starts["NPC"]
        local trackNpcAvailability = _ShouldTrackNpcAvailability(quest.Id)
        for i = 1, #npcs do
            local npc = QuestieDB:GetNPC(npcs[i])

            if npc then
                if trackNpcAvailability then
                    -- Keep possible starters; the actual dialog's live state gates absence inference.
                    if (not availableQuestsByNpc[npc.id]) then
                        availableQuestsByNpc[npc.id] = {}
                    end
                    availableQuestsByNpc[npc.id][quest.Id] = true
                end

                _AddStarterWithLimit(npc, "m_" .. npc.id, "m_" .. npc.id, "NPC")
            end
        end
    end
end

_RemoveQuestFromNpcAvailability = function(questId, quest)
    if (not quest) or (not quest.Starts) or (not quest.Starts["NPC"]) or (not _ShouldTrackNpcAvailability(questId)) then
        return
    end

    local npcs = quest.Starts["NPC"]
    for i = 1, #npcs do
        local npcId = npcs[i]
        if availableQuestsByNpc[npcId] then
            availableQuestsByNpc[npcId][questId] = nil
            if not next(availableQuestsByNpc[npcId]) then
                availableQuestsByNpc[npcId] = nil
            end
        end
    end
end

---@param questId QuestId
---@param yieldRefresh (fun(forceYield: boolean?): boolean)? Optional shared refresh budget.
function AvailableQuests.RemoveAvailableQuest(questId, yieldRefresh)
    dirtySpawnVisibility[questId] = nil
    availableQuests[questId] = nil
    _RemoveQuestFromNpcAvailability(questId, QuestieDB.GetQuestStartInfo(questId))
    _UnloadQuestFrames(questId, nil, "available", nil, yieldRefresh)
    QuestieTooltips:RemoveAvailableQuest(questId)
end

---@param questId QuestId
---@param onComplete function? Optional callback invoked after the starter/finisher frames are unloaded.
function AvailableQuests.RemoveQuest(questId, onComplete)
    availableQuests[questId] = nil
    _RemoveQuestFromNpcAvailability(questId, QuestieDB.GetQuestStartInfo(questId))
    QuestieTooltips:RemoveQuest(questId)
    _UnloadQuestFrames(questId, nil, nil, onComplete, nil, true)
end

--- Clear the NPC validation cache so the next interaction with the same NPC revalidates its quests.
function AvailableQuests.ResetLastNpcGuid()
    lastNpcGuid = nil
end

---@param quest Quest
function AvailableQuests.RecreateFailedQuest(quest)
    local questId = quest.Id
    availableQuests[questId] = nil
    AvailableQuests.ResetLastNpcGuid()

    _UnloadQuestFrames(questId, nil, nil, function()
        QuestieTooltips:RemoveQuest(questId)
        AvailableQuests.DrawAvailableQuest(quest)
        Questie:SendMessage("QC_ID_BROADCAST_QUEST_REMOVE", questId, true)
    end)
end

---@param npcId NpcId
---@param questIds QuestId[]
function AvailableQuests.RemoveQuestsForToday(npcId, questIds, unit)
    local allowed, evidence = AvailableQuests.CanInferQuestAvailability(npcId, unit)
    if not allowed then return end
    _GetUnavailableQuestsDeterminedByTalking()

    local removedAnyQuest = false
    for _, questId in pairs(questIds) do
        -- NPC/comms inference cannot replace authoritative pool/faction state.
        if not availabilityInferenceBlacklist[questId] and QuestieServer:GetQuestAvailabilityState(questId) == nil then
            if availableQuests[questId] or QuestieMap.questIdFrames[questId] or QuestieTooltips.lookupKeysByQuestId[questId] then
                AvailableQuests.RemoveAvailableQuest(questId)
                removedAnyQuest = true
            end
            if availableQuestsByNpc[npcId] then
                availableQuestsByNpc[npcId][questId] = nil
            end
            _StoreUnavailableQuestForToday(npcId, questId, evidence)
        end
    end

    if removedAnyQuest then
        AvailableQuests.CalculateAndDrawAll(nil, true)
    end
end

local function _BuildUnavailableQuestSnapshotEntries(bucket)
    local snapshotEntries = {}
    for npcId, questIdsByNpc in pairs(bucket.byNpc) do
        local questIds = {}
        if AvailableQuests.CanInferQuestAvailability(npcId) then
            for questId in pairs(questIdsByNpc) do
                if QuestieServer:GetQuestAvailabilityState(questId) == nil then tinsert(questIds, questId) end
            end
        end

        if next(questIds) then
            tinsert(snapshotEntries, {
                npcId = npcId,
                questIds = questIds,
            })
        end
    end

    return snapshotEntries
end

function AvailableQuests.GetUnavailableQuestSnapshot()
    AvailableQuests.PruneRestrictedQuestgiverObservations()
    local syncState = _GetUnavailableQuestSyncState()
    local snapshot = {
        daily = _BuildUnavailableQuestSnapshotEntries(syncState.daily),
        weekly = _BuildUnavailableQuestSnapshotEntries(syncState.weekly),
    }

    if (not next(snapshot.daily)) and (not next(snapshot.weekly)) then
        return nil
    end

    return snapshot
end

local function _BuildUnavailableQuestSnapshotLookup(snapshot, bucketName)
    local lookup = {}
    for _, entry in pairs((snapshot and snapshot[bucketName]) or {}) do
        lookup[entry.npcId] = lookup[entry.npcId] or {}
        for _, questId in pairs(entry.questIds or {}) do
            lookup[entry.npcId][questId] = true
        end
    end
    return lookup
end

--- Returns unavailable daily/weekly quests that are missing from the supplied snapshot.
---@param knownSnapshot UnavailableQuestSnapshot|nil
---@return UnavailableQuestSnapshot|nil
function AvailableQuests.GetUnavailableQuestSnapshotDelta(knownSnapshot)
    AvailableQuests.PruneRestrictedQuestgiverObservations()
    local syncState = _GetUnavailableQuestSyncState()
    local delta = {daily = {}, weekly = {}}
    local hasDelta = false

    for _, bucketName in pairs({"daily", "weekly"}) do
        local knownByNpc = _BuildUnavailableQuestSnapshotLookup(knownSnapshot, bucketName)
        local bucket = _EnsureUnavailableQuestSyncBucket(syncState, bucketName)

        for npcId, questIdsByNpc in pairs(bucket.byNpc) do
            local missingQuestIds = {}
            local knownQuestIds = knownByNpc[npcId] or {}
            if AvailableQuests.CanInferQuestAvailability(npcId) then
                for questId in pairs(questIdsByNpc) do
                    if not knownQuestIds[questId] and QuestieServer:GetQuestAvailabilityState(questId) == nil then
                        tinsert(missingQuestIds, questId)
                    end
                end
            end

            if next(missingQuestIds) then
                tinsert(delta[bucketName], {
                    npcId = npcId,
                    questIds = missingQuestIds,
                })
                hasDelta = true
            end
        end
    end

    return hasDelta and delta or nil
end

function AvailableQuests.MergeUnavailableQuestSnapshot(snapshot)
    if type(snapshot) ~= "table" then
        return false
    end

    local mergedAnyQuest = false
    for _, bucketName in pairs({ "daily", "weekly" }) do
        local bucketEntries = snapshot[bucketName]
        if type(bucketEntries) == "table" then
            for _, entry in pairs(bucketEntries) do
                local npcId = entry.npcId
                local questIds = entry.questIds
                if npcId and type(questIds) == "table" and AvailableQuests.CanInferQuestAvailability(npcId) then
                    local newQuestIds = {}
                    for _, questId in pairs(questIds) do
                        local syncState = _GetUnavailableQuestSyncState()
                        local bucket = _GetUnavailableQuestBucketForQuest(syncState, questId)
                        local alreadyKnown = bucket and bucket.byNpc[npcId] and bucket.byNpc[npcId][questId]
                        if not availabilityInferenceBlacklist[questId] and not alreadyKnown
                            and QuestieServer:GetQuestAvailabilityState(questId) == nil then
                            tinsert(newQuestIds, questId)
                        end
                    end

                    if next(newQuestIds) then
                        AvailableQuests.RemoveQuestsForToday(npcId, newQuestIds)
                        mergedAnyQuest = true
                    end
                end
            end
        end
    end

    return mergedAnyQuest
end

---@param questId QuestId
---@return boolean
local function _CanNpcOfferQuestToPlayer(questId)
    local playerLevel = QuestiePlayer.GetPlayerLevel()
    local _, requiredLevel, requiredMaxLevel = QuestieLib.GetEffectiveQuestLevel(questId, playerLevel)

    if requiredLevel and requiredLevel > playerLevel then
        return false
    end
    if requiredMaxLevel and requiredMaxLevel ~= 0 and playerLevel > requiredMaxLevel then
        return false
    end

    return true
end

---@param questId QuestId
---@return boolean
local function _ShouldCacheUnavailableQuest(questId)
    return not availabilityInferenceBlacklist[questId]
        and QuestieServer:GetQuestAvailabilityState(questId) == nil
        and (QuestieDB.IsDailyQuest(questId) or QuestieDB.IsWeeklyQuest(questId))
        and QuestieDB:IsAzerothCoreAvailabilityConditionFulfilled(questId)
        and QuestieDB.IsDoable(questId)
        and _CanNpcOfferQuestToPlayer(questId)
end

-- Read the actual dialog giver. A selected target may be unrelated to the offer.
local function _GetDialogNPC(unit)
    local guid = UnitGUID(unit)
    if not guid then return end
    local kind, _, _, _, _, npcId = strsplit("-", guid)
    local identity = (RawUnitGUID and RawUnitGUID(unit)) or guid
    if kind == "Creature" or kind == "Vehicle" then return guid, tonumber(npcId), identity end
    -- Keep readable object GUIDs for Wrath's title-based quest lookup.
    return guid, nil, identity
end

local function _RestoreOfferedQuest(questId)
    if not questId or questId <= 0 or not unavailableQuestsDeterminedByTalking[questId] then return end

    -- An explicit offer disproves earlier talk-based observations at every giver.
    -- Clear the fork's persisted reset buckets as well as its in-memory lookup.
    local bucket = _GetUnavailableQuestBucketForQuest(_GetUnavailableQuestSyncState(), questId)
    if bucket then
        local npcIds = {}
        for npcId, quests in pairs(bucket.byNpc) do
            if quests[questId] then npcIds[#npcIds + 1] = npcId end
        end
        for _, npcId in ipairs(npcIds) do _ClearUnavailableQuestForToday(npcId, questId) end
        bucket.byQuest[questId] = nil
    end
    unavailableQuestsDeterminedByTalking[questId] = nil
    local quest = QuestieDB.GetQuestStartInfo(questId)
    if quest then
        availableQuests[questId] = true
        AvailableQuests.DrawAvailableQuest(quest)
    end
end

--- Called on GOSSIP_SHOW to hide all quests that are not available from the NPC.
function AvailableQuests.ValidateAvailableQuestsFromGossipShow()
    _GetUnavailableQuestsDeterminedByTalking()

    local npcGuid, npcId, identity = _GetDialogNPC("npc")
    if identity and lastNpcGuid == identity then
        return
    end

    local availableQuestsInGossip = _GetStructuredAvailableQuestsInGossip(npcGuid)

    -- validate no quest is incorrectly hidden
    for _, gossipQuest in pairs(availableQuestsInGossip) do
        _RestoreOfferedQuest(gossipQuest.questID)
    end

    -- Only an identified NPC's offer list can prove that its other quests are absent.
    if not npcId or not AvailableQuests.CanInferQuestAvailability(npcId, "npc") then return end
    lastNpcGuid = identity

    -- Active quests are relevant, because the API can fire GOSSIP_SHOW before QUEST_ACCEPTED.
    -- So we need to check active quests to not hide them incorrectly for the day.
    local activeQuests = _GetStructuredActiveQuestsInGossip(npcGuid)
    local unavailableQuestsToBroadcast = {}
    for questId in pairs(availableQuestsByNpc[npcId] or {}) do
        local isAvailableInGossip = false
        for _, gossipQuest in pairs(availableQuestsInGossip) do
            if gossipQuest.questID == questId then
                isAvailableInGossip = true
                break
            end
        end
        for _, gossipQuest in pairs(activeQuests) do
            if gossipQuest.questID == questId then
                isAvailableInGossip = true
                break
            end
        end

        if (not isAvailableInGossip) and _ShouldCacheUnavailableQuest(questId) then -- no monthly quests here, those are personal
            tinsert(unavailableQuestsToBroadcast, questId)
        end
    end

    if next(unavailableQuestsToBroadcast) then
        AvailableQuests.RemoveQuestsForToday(npcId, unavailableQuestsToBroadcast, "npc")
        DailyQuestComms.BroadcastUnavailableDailyQuests(npcId, unavailableQuestsToBroadcast)
    end
end

--- Called on QUEST_DETAIL to hide all quests that are not available from the NPC.
--- This is relevant on NPCs which offer random quests each day and especially a different number of quests.
function AvailableQuests.ValidateAvailableQuestsFromQuestDetail()
    _GetUnavailableQuestsDeterminedByTalking()

    local npcGuid, npcId, identity = _GetDialogNPC("questnpc")
    if identity and lastNpcGuid == identity then
        return
    end

    -- Hide all quests but the current one
    local availableQuestId = GetQuestID(true, nil, "questnpc")
    if availableQuestId == 0 then
        -- GetQuestID returns 0 when the dialog is closed. Nothing left to do for us
        return
    end

    -- validate quest is not incorrectly hidden
    _RestoreOfferedQuest(availableQuestId)
    if not npcId or not AvailableQuests.CanInferQuestAvailability(npcId, "questnpc") then return end
    lastNpcGuid = identity

    local unavailableQuestsToBroadcast = {}
    for questId in pairs(availableQuestsByNpc[npcId] or {}) do
        if questId ~= availableQuestId and _ShouldCacheUnavailableQuest(questId) then -- no monthly quests here, those are personal
            tinsert(unavailableQuestsToBroadcast, questId)
        end
    end

    if next(unavailableQuestsToBroadcast) then
        AvailableQuests.RemoveQuestsForToday(npcId, unavailableQuestsToBroadcast, "questnpc")
        DailyQuestComms.BroadcastUnavailableDailyQuests(npcId, unavailableQuestsToBroadcast)
    end
end

--- Called on QUEST_GREETING to hide all quests that are not available from the NPC.
--- This is relevant on NPCs which offer random quests each day and especially a different number of quests.
function AvailableQuests.ValidateAvailableQuestsFromQuestGreeting()
    _GetUnavailableQuestsDeterminedByTalking()

    local npcGuid, npcId, identity = _GetDialogNPC("npc")
    if identity and lastNpcGuid == identity then
        return
    end

    local availableQuestsInGreeting = {}
    local unresolvedQuestInGreeting = false
    for i = 1, MAX_NUM_QUESTS do
        local titleLine = _G["QuestTitleButton" .. i]
        if (not titleLine) then
            break
        elseif titleLine:IsVisible() then
            local title
            local isActive = titleLine.isActive == 1
            if isActive then
                -- Active quests are relevant, because the API can fire QUEST_GREETING before QUEST_ACCEPTED.
                -- So we need to check active quests to not hide them incorrectly for the day.
                title = GetActiveTitle(titleLine:GetID())
            else
                title = GetAvailableTitle(titleLine:GetID())
            end
            local questId = QuestieDB.GetQuestIDFromName(title, npcGuid, (not isActive))
            if questId and questId > 0 then
                availableQuestsInGreeting[questId] = true
            else
                -- If a visible title cannot be resolved, its absence from this lookup is not proof
                -- that the corresponding quest is unavailable today. This can also happen when the
                -- WoW client and Questie use different locales.
                unresolvedQuestInGreeting = true
            end
        end
    end

    -- validate no quest is incorrectly hidden
    for questId in pairs(availableQuestsInGreeting) do
        _RestoreOfferedQuest(questId)
    end

    if not npcId or unresolvedQuestInGreeting or not AvailableQuests.CanInferQuestAvailability(npcId, "npc") then
        return
    end
    lastNpcGuid = identity

    local unavailableQuestsToBroadcast = {}
    for questId in pairs(availableQuestsByNpc[npcId] or {}) do
        if (not availableQuestsInGreeting[questId]) and _ShouldCacheUnavailableQuest(questId) then -- no monthly quests here, those are personal
            tinsert(unavailableQuestsToBroadcast, questId)
        end
    end

    if next(unavailableQuestsToBroadcast) then
        AvailableQuests.RemoveQuestsForToday(npcId, unavailableQuestsToBroadcast, "npc")
        DailyQuestComms.BroadcastUnavailableDailyQuests(npcId, unavailableQuestsToBroadcast)
    end
end

_CalculateAvailableQuests = function()
    local maxQuestsPerYield = questsPerYield
    local yieldRefresh = _CreateRefreshYield()
    local unavailableQuests = _GetEffectiveUnavailableQuests()
    local previousAvailableQuests = availableQuests
    availableQuests = nextAvailableQuests
    nextAvailableQuests = previousAvailableQuests
    _ClearTable(availableQuests)
    local nextAvailableQuestSet = availableQuests

    -- Localize the variables for speeeeed
    local debugEnabled = Questie.db.profile.debugEnabled

    local questData = QuestieDB.QuestPointers or QuestieDB.questData

    local playerLevel = QuestiePlayer.GetPlayerLevel()
    local minLevel = playerLevel - GetQuestGreenRange("player")
    local maxLevel = playerLevel

    if Questie.db.profile.lowLevelStyle == Questie.LOWLEVEL_RANGE then
        minLevel = Questie.db.profile.minLevelFilter
        maxLevel = Questie.db.profile.maxLevelFilter
    elseif Questie.db.profile.lowLevelStyle == Questie.LOWLEVEL_OFFSET then
        minLevel = playerLevel - Questie.db.profile.manualLevelOffset
    end

    local completedQuests = Questie.db.char.complete
    local showRepeatableQuests = QuestieIconVisibility:IsEnabledAnywhere("repeatable")
    local showTrivialRepeatableQuests = QuestieIconVisibility:IsEnabledAnywhere("trivialRepeatable")
    local showDungeonQuests = QuestieIconVisibility:IsEnabledAnywhere("dungeon")
    local showRaidQuests = QuestieIconVisibility:IsEnabledAnywhere("raid")
    local showPvPQuests = QuestieIconVisibility:IsEnabledAnywhere("pvp")
    local showAQWarEffortQuests = Questie.db.profile.showAQWarEffortQuests
    local showScourgeInvasionQuests = Questie.db.profile.showScourgeInvasionQuests
    local showSunsReachQuests = Questie.db.profile.showSunsReachQuests

    local autoBlacklist = QuestieDB.autoBlacklist
    local hiddenQuests = QuestieCorrections.hiddenQuests
    local hidden = Questie.db.char.hidden

    local currentQuestlog = QuestiePlayer.currentQuestlog
    local currentIsleOfQuelDanasQuests = IsleOfQuelDanas.GetHiddenQuests()
    local aqWarEffortQuests = QuestieQuestBlacklist.AQWarEffortQuests
    local scourgeInvasionQuests = QuestieQuestBlacklist.ScourgeInvasionQuests
    local sunsReachQuests = ServerIntegrations.quelDanasQuestEvents

    QuestieDB.activeChildQuests = {} -- Reset here so we don't need to keep track in the quest event system
    local questLogQuestIds
    local levelCache, repeatableLevelCache

    local function _SelectLevelCaches()
        levelCache = _GetLevelRequirementCache(minLevel, maxLevel, playerLevel)
        repeatableLevelCache = _GetLevelRequirementCache(1, maxLevel, playerLevel)
    end

    -- We create a local function here to improve readability but use the localized variables above.
    -- The order of checks is important here to bring the speed to a max
    local function _CheckAvailability(questId)
        if (autoBlacklist[questId] or -- Don't show autoBlacklist quests marked as such by IsDoable
            completedQuests[questId] or -- Don't show completed quests
            hiddenQuests[questId] or -- Don't show blacklisted quests
            hidden[questId] or -- Don't show quests hidden by the player
            unavailableQuests[questId] -- Don't show quests hidden after talking to an NPC
        ) then
            nextAvailableQuestSet[questId] = nil
            return
        end

        if currentQuestlog[questId] then
            if QuestieDB.IsComplete(questId) ~= -1 then -- The quest in the quest log is not failed, so we don't show it as available
                nextAvailableQuestSet[questId] = nil
                return
            end
        end

        local isRepeatableQuest = repeatableQuestCache[questId]
        if isRepeatableQuest == nil then
            isRepeatableQuest = QuestieDB.IsRepeatable(questId)
            repeatableQuestCache[questId] = isRepeatableQuest
        end

        if (
            ((not showRepeatableQuests) and isRepeatableQuest) or                   -- Don't show repeatable quests if option is disabled
            ((not showPvPQuests) and QuestieDB.IsPvPQuest(questId)) or              -- Don't show PvP quests if option is disabled
            ((not showDungeonQuests) and QuestieDB.IsDungeonQuest(questId)) or      -- Don't show dungeon quests if option is disabled
            ((not showRaidQuests) and QuestieDB.IsRaidQuest(questId)) or            -- Don't show raid quests if option is disabled
            ((not showAQWarEffortQuests) and aqWarEffortQuests[questId]) or         -- Don't show AQ War Effort quests if the option disabled
            ((not showScourgeInvasionQuests) and scourgeInvasionQuests[questId]) or -- Don't show Scourge Invasion quests if the option is disabled
            ((not showSunsReachQuests) and sunsReachQuests[questId]) or             -- Hide Sun's Reach pins when the option is off
            (showSunsReachQuests and currentIsleOfQuelDanasQuests[questId])         -- Phase-based filtering when event is on
        ) then
            nextAvailableQuestSet[questId] = nil
            return
        end

        if _IsHiddenByTrivialRepeatableSetting(questId, isRepeatableQuest, showTrivialRepeatableQuests) then
            nextAvailableQuestSet[questId] = nil
            return
        end

        if not _IsLevelRequirementsFulfilledForAvailable(questId, minLevel, maxLevel, playerLevel, isRepeatableQuest, levelCache, repeatableLevelCache) then
            --If the quests are not within level range we want to unload them
            --(This is for when people level up or change settings etc)
            nextAvailableQuestSet[questId] = nil
            return
        end

        -- Build lazily: batches containing only filtered quests need no log scan.
        questLogQuestIds = questLogQuestIds or QuestieCompat.GetQuestLogQuestIds()
        if not QuestieDB.IsDoable(questId, debugEnabled, true, questLogQuestIds) then
            nextAvailableQuestSet[questId] = nil
            return
        end

        nextAvailableQuestSet[questId] = true
    end

    yieldRefresh() -- Include setup work in the first slice.
    -- Discover children before filtering so pointer order cannot undo a rejection
    -- or hide the parent-active eligibility shortcut from an earlier child.
    local parentCount = 0
    for questId in pairs(currentQuestlog) do
        if questData[questId] and not (autoBlacklist[questId] or completedQuests[questId] or
            hiddenQuests[questId] or hidden[questId] or unavailableQuests[questId]) then
            _MarkActiveChildQuests(questId, currentQuestlog, completedQuests, hiddenQuests, hidden, unavailableQuests)
        end
        parentCount = parentCount + 1
        if yieldRefresh(parentCount > maxQuestsPerYield) then parentCount = 0 end
    end
    _SelectLevelCaches()
    local questCount = 0
    for questId in pairs(questData) do
        _CheckAvailability(questId)

        -- Reset the questCount
        questCount = questCount + 1
        if yieldRefresh(questCount > maxQuestsPerYield) then
            questCount = 0
            questLogQuestIds = nil -- The next check must reread changes made while suspended.
            _SelectLevelCaches() -- A level/settings event may have reset the cache while suspended.
        end
    end

    -- Children can also be supplied by runtime corrections without a compiled pointer.
    for questId in pairs(QuestieDB.activeChildQuests) do
        if not questData[questId] then
            _CheckAvailability(questId)
            questCount = questCount + 1
            if yieldRefresh(questCount > maxQuestsPerYield) then
                questCount = 0
                questLogQuestIds = nil
                _SelectLevelCaches()
            end
        end
    end

    _SyncAvailableQuestDisplay(previousAvailableQuests, availableQuests, maxQuestsPerYield, yieldRefresh)
end

_SyncAvailableQuestDisplay = function(previousAvailableQuests, nextAvailableQuests, maxQuestsPerYield, yieldRefresh)
    local questCount = 0

    for questId in pairs(previousAvailableQuests) do
        if not nextAvailableQuests[questId] then
            AvailableQuests.RemoveAvailableQuest(questId, yieldRefresh)
        end

        questCount = questCount + 1
        if yieldRefresh(questCount > maxQuestsPerYield) then
            questCount = 0
        end
    end

    local shouldRestoreStartTooltips = availableQuestStartTooltipsDirty
    questCount = 0
    local drawCount = 0
    for questId in pairs(nextAvailableQuests) do
        -- A pointer/eligibility result does not guarantee usable quest data. Corrections
        -- can create nameless records, and data may have changed while this scan yielded.
        local quest = QuestieDB.GetQuestStartInfo(questId)
        if not quest then
            nextAvailableQuests[questId] = nil
            AvailableQuests.RemoveAvailableQuest(questId, yieldRefresh)
        else
            local replaceSpawns = dirtySpawnVisibility[questId]
            if replaceSpawns then
                -- Consume before yielding so another visibility change stays dirty.
                dirtySpawnVisibility[questId] = nil
                _UnloadQuestFrames(questId, nil, "available", nil, yieldRefresh)
                QuestieTooltips:RemoveAvailableQuest(questId)
            end
            local hasLiveFrames = _HasLiveAvailableQuestFrames(questId)
            if replaceSpawns or (not previousAvailableQuests[questId]) or (not hasLiveFrames) then
                _DrawAvailableQuest(quest)
                drawCount = drawCount + 1
            elseif shouldRestoreStartTooltips then
                _RegisterQuestStartTooltips(quest)
            end
        end

        questCount = questCount + 1
        if yieldRefresh(questCount > maxQuestsPerYield or ((not isFastRefreshActive) and drawCount >= AVAILABLE_QUEST_DRAWS_PER_YIELD)) then
            questCount = 0
            drawCount = 0
        end
    end

    if shouldRestoreStartTooltips then
        availableQuestStartTooltipsDirty = false
    end
end

---@param questId QuestId
---@return boolean
_HasLiveAvailableQuestFrames = function(questId)
    return QuestieMap:ForQuestFrames(questId, function(frame)
        if frame and frame.data and frame.data.Type == "available" then
            return true
        end
    end)
end

---@param quest Quest|nil
_RegisterQuestStartTooltips = function(quest)
    if (not quest) or (not quest.Starts) then
        return
    end

    if not _ShouldRegisterQuestStartTooltip(quest.Id) then
        return
    end

    local items = QuestieIconVisibility:IsEnabledAnywhere("itemStart") and quest.Starts["Item"]
    if items then
        for i = 1, #items do
            local item = QuestieDB:GetItem(items[i])
            if item then
                for _, source in ipairs(item.Sources) do
                    if source.Type == "monster" then
                        local npc = QuestieDB:GetNPC(source.Id)
                        if npc then
                            local tooltipKey = "m_" .. npc.id
                            local tooltipId = tostring(quest.Id) .. " " .. npc.name .. " " .. npc.id
                            if (not QuestieTooltips.lookupByKey[tooltipKey]) or (not QuestieTooltips.lookupByKey[tooltipKey][tooltipId]) then
                                QuestieTooltips:RegisterQuestStartTooltip(quest.Id, npc.name, npc.id, tooltipKey, "itemFromMonster")
                            end
                        end
                    end
                end

                if item.objectDrops then
                    for _, objectId in pairs(item.objectDrops) do
                        local object = QuestieDB:GetObject(objectId)
                        if object then
                            local tooltipKey = "o_" .. object.id
                            local tooltipId = tostring(quest.Id) .. " " .. object.name .. " " .. object.id
                            if (not QuestieTooltips.lookupByKey[tooltipKey]) or (not QuestieTooltips.lookupByKey[tooltipKey][tooltipId]) then
                                QuestieTooltips:RegisterQuestStartTooltip(quest.Id, object.name, object.id, tooltipKey, "itemFromObject")
                            end
                        end
                    end
                end
            end
        end
    end

    local gameObjects = quest.Starts["GameObject"]
    if gameObjects then
        for i = 1, #gameObjects do
            local obj = QuestieDB:GetObject(gameObjects[i])
            if obj then
                local tooltipKey = "o_" .. obj.id
                local tooltipId = tostring(quest.Id) .. " " .. obj.name .. " " .. obj.id
                if (not QuestieTooltips.lookupByKey[tooltipKey]) or (not QuestieTooltips.lookupByKey[tooltipKey][tooltipId]) then
                    QuestieTooltips:RegisterQuestStartTooltip(quest.Id, obj.name, obj.id, tooltipKey, "Object")
                end
            end
        end
    end

    local npcs = quest.Starts["NPC"]
    if npcs then
        for i = 1, #npcs do
            local npc = QuestieDB:GetNPC(npcs[i])
            if npc and _NpcStarterHasAllowedLocation(npc) and _NpcStarterLocalTooltipAvailable(npc) then
                local tooltipKey = "m_" .. npc.id
                local tooltipId = tostring(quest.Id) .. " " .. npc.name .. " " .. npc.id
                if (not QuestieTooltips.lookupByKey[tooltipKey]) or (not QuestieTooltips.lookupByKey[tooltipKey][tooltipId]) then
                    QuestieTooltips:RegisterQuestStartTooltip(quest.Id, npc.name, npc.id, tooltipKey, "NPC")
                end
            end
        end
    end
end

--- Mark eligible children of quests in the log, leaving display decisions to the availability scan.
---@param questId number
---@param currentQuestlog table<QuestId, Quest>
---@param completedQuests table<number, boolean>
---@param hiddenQuests table<number, boolean>
---@param hidden table<number, boolean>
---@param unavailableQuests table<number, boolean>
_MarkActiveChildQuests = function(questId, currentQuestlog, completedQuests, hiddenQuests, hidden, unavailableQuests)
    local childQuests = QuestieDB.QueryQuestSingle(questId, "childQuests")
    if (not childQuests) then
        return
    end

    for _, childQuestId in pairs(childQuests) do
        local requiredRaces = QuestieDB.QueryQuestSingle(childQuestId, "requiredRaces")
        if (not completedQuests[childQuestId]) and
            (not currentQuestlog[childQuestId]) and
            (not hiddenQuests[childQuestId]) and
            (not hidden[childQuestId]) and
            (not unavailableQuests[childQuestId]) and
            (QuestiePlayer.HasRequiredRace(requiredRaces))
        then
            local childQuestExclusiveTo = QuestieDB.QueryQuestSingle(childQuestId, "exclusiveTo")
            local blockedByExclusiveTo = false
            for _, exclusiveToQuestId in pairs(childQuestExclusiveTo or {}) do
                if QuestiePlayer.currentQuestlog[exclusiveToQuestId] or completedQuests[exclusiveToQuestId] then
                    blockedByExclusiveTo = true
                    break
                end
            end
            if (not blockedByExclusiveTo) then
                local isPreQuestSingleFulfilled = true
                local isPreQuestGroupFulfilled = true

                local preQuestSingle = QuestieDB.QueryQuestSingle(childQuestId, "preQuestSingle")
                if preQuestSingle then
                    isPreQuestSingleFulfilled = QuestieDB:IsPreQuestSingleFulfilled(preQuestSingle)
                else
                    local preQuestGroup = QuestieDB.QueryQuestSingle(childQuestId, "preQuestGroup")
                    if preQuestGroup then
                        isPreQuestGroupFulfilled = QuestieDB:IsPreQuestGroupFulfilled(preQuestGroup)
                    end
                end

                if isPreQuestSingleFulfilled and isPreQuestGroupFulfilled then
                    QuestieDB.activeChildQuests[childQuestId] = true
                end
            end
        end
    end
end

---@param quest Quest @A validated database quest from the display reconciliation pass.
_DrawAvailableQuest = function(quest)
    if (not quest.tagInfoWasCached) then
        QuestieDB.GetQuestTagInfo(quest.Id) -- cache to load in the tooltip

        quest.tagInfoWasCached = true
    end

    AvailableQuests.DrawAvailableQuest(quest)
end

---@param quest Quest
_GetQuestIcon = function(quest)
    if QuestieDB.IsActiveEventQuest(quest.Id) then
        return Questie.ICON_TYPE_EVENTQUEST
    end
    if QuestieDB.IsPvPQuest(quest.Id) then
        return Questie.ICON_TYPE_PVPQUEST
    end
    if quest.requiredLevel > QuestiePlayer.GetPlayerLevel() then
        return Questie.ICON_TYPE_AVAILABLE_GRAY
    end
    if quest.IsRepeatable then
        return Questie.ICON_TYPE_REPEATABLE
    end
    if (QuestieDB.IsTrivial(quest.level)) then
        return Questie.ICON_TYPE_AVAILABLE_GRAY
    end
    return Questie.ICON_TYPE_AVAILABLE
end

local DUNGEON_MAP_TYPE = 4 -- QuestieCompat's map data uses this value on 3.3.5.

local function _GetOutdoorDropperRank(rank, zone)
    if not rank or rank == 0 or ZoneDB.IsDungeonZone(zone) then return nil end

    -- WDM floors can have their own area IDs outside the dungeon lookup table.
    local mapId = ZoneDB:GetUiMapIdByAreaId(zone)
    local mapInfo = mapId and QuestieCompat.C_Map.GetMapInfo(mapId)
    if mapInfo and mapInfo.mapType == DUNGEON_MAP_TYPE then return nil end

    return rank
end

---@param starter table Either an object or an NPC
---@param quest Quest
---@param tooltipKey string the tooltip key. For objects it's "o_<ID>", for NPCs it's "m_<ID>"
---@param limit number 0 means unlimited
---@return number added
_AddStarter = function(starter, quest, tooltipKey, limit)
    if (not starter) then
        return 0
    end

    local directNpcStarter = tooltipKey == "m_" .. starter.id
    if directNpcStarter and not _NpcStarterHasAllowedLocation(starter) then return 0 end

    -- Need to know when this quest starts from an item or object, so we save it later
    ---@type string|nil
    local starterType
    local added = 0

    if tooltipKey == "m_" .. starter.id then
        -- filter hostile starters
        if playerFaction == "Alliance" and starter.friendlyToFaction == "H" then
            return 0
        elseif playerFaction == "Horde" and starter.friendlyToFaction == "A" then
            return 0
        end
    elseif tooltipKey == "im_" .. starter.id then
        -- We don't filter items by faction, because Questie can not differentiate neutral NPCs from friendly ones.
        -- overwrite tooltipKey, so stuff shows in monster tooltips
        tooltipKey = "m_" .. starter.id
        starterType = "itemFromMonster"
    elseif tooltipKey == "o_" .. starter.id then
        starterType = "Object"
    elseif tooltipKey == "io_" .. starter.id then
        -- overwrite tooltipKey, so stuff shows in object tooltips
        tooltipKey = "o_" .. starter.id
        starterType = "itemFromObject"
    end

    local starterName = starter.name or (l10n("Unknown") .. " (" .. tooltipKey .. ")")
    local isDungeonQuest = QuestieDB.IsDungeonQuest(quest.Id)
    local isRaidQuest = QuestieDB.IsRaidQuest(quest.Id)
    local killedForItem = starterType == "itemFromMonster" and not (starter.friendly and starter.npcFlags
        and bit.band(starter.npcFlags, QuestieDB.npcFlags.VENDOR) ~= 0)
    local dropperRank = killedForItem and starter.rank or nil

    if _ShouldRegisterQuestStartTooltip(quest.Id)
        and (not directNpcStarter or _NpcStarterLocalTooltipAvailable(starter)) then
        QuestieTooltips:RegisterQuestStartTooltip(quest.Id, starterName, starter.id, tooltipKey, (starterType or "NPC"))
    end

    local starterIcons = {}
    local starterLocs = {}
    local visibleStarterZones = {}
    for zone, spawns in pairs(starter.spawns or {}) do
        local alreadyAddedSpawns = {}
        if zone and spawns and QuestieDB:IsAzerothCoreAvailabilityConditionFulfilledForSpawnZone(quest.Id, zone) then
            local outdoorDropperRank = _GetOutdoorDropperRank(dropperRank, zone)
            local coords
            for spawnIndex = 1, #spawns do
                coords = spawns[spawnIndex]
                if Phasing.IsSpawnDataVisible(coords) and (not directNpcStarter or _NpcStarterLocationAvailable(starter, zone, coords)) and (limit == 0 or added < limit) and (#spawns == 1 or _HasProperDistanceToAlreadyAddedSpawns(coords, alreadyAddedSpawns)) then
                    visibleStarterZones[zone] = true
                    local atDungeonEntrance = coords[1] == -1 or coords[2] == -1

                    local data = {
                        Id = quest.Id,
                        Icon = _GetQuestIcon(quest),
                        GetIconScale = _GetIconScaleForAvailable,
                        IconScale = _GetIconScaleForAvailable(),
                        Type = "available",
                        QuestData = quest,
                        Name = starterName,
                        IsObjectiveNote = false,
                        StarterType = starterType,
                        StarterEntryId = starter.id,
                        DropperRank = not atDungeonEntrance and outdoorDropperRank or nil,
                        isDungeonQuest = isDungeonQuest,
                        isRaidQuest = isRaidQuest,
                        IsItemStartQuestSource = starterType == "itemFromMonster" or starterType == "itemFromObject",
                    }

                    if atDungeonEntrance then
                        local dungeonLocation = ZoneDB:GetDungeonLocation(zone)
                        if dungeonLocation then
                            for _, value in ipairs(dungeonLocation) do
                                if limit == 0 or added < limit then
                                    QuestieMap:DrawWorldIcon(data, value[1], value[2], value[3])
                                    added = added + 1
                                end
                            end
                        end
                    else
                        local icon = QuestieMap:DrawWorldIcon(data, zone, coords[1], coords[2], coords)
                        if starter.waypoints and icon then
                            -- This is only relevant for waypoint drawing
                            starterIcons[zone] = icon
                            if not starterLocs[zone] then
                                starterLocs[zone] = { coords[1], coords[2] }
                            end
                        end
                        if icon then
                            tinsert(alreadyAddedSpawns, coords)
                            added = added + 1
                        end
                    end
                end
            end
        end
    end

    -- Only for NPCs since objects do not move
    if starter.waypoints then
        for zone, waypoints in pairs(starter.waypoints or {}) do
            if QuestieDB:IsAzerothCoreAvailabilityConditionFulfilledForSpawnZone(quest.Id, zone) and
                (visibleStarterZones[zone]
                    or (((not starter.spawns) or (not starter.spawns[zone]))
                        and (not directNpcStarter or _NpcStarterLocationAvailable(starter, zone)))
                    or (directNpcStarter and _NpcStarterHasVisibleAllowedSpawnInZone(starter, zone))
                    or (not directNpcStarter and _HasVisibleSpawnInZone(starter.spawns[zone]))) and
                (not dungeons[zone]) and waypoints[1] and waypoints[1][1] and waypoints[1][1][1] then
                if not starterIcons[zone] then
                    if limit == 0 or added < limit then
                        local data = {
                            Id = quest.Id,
                            Icon = _GetQuestIcon(quest),
                            GetIconScale = _GetIconScaleForAvailable,
                            IconScale = _GetIconScaleForAvailable(),
                            Type = "available",
                            QuestData = quest,
                            Name = starterName,
                            IsObjectiveNote = false,
                            StarterType = starterType,
                            StarterEntryId = starter.id,
                            DropperRank = _GetOutdoorDropperRank(dropperRank, zone),
                            isDungeonQuest = isDungeonQuest,
                            isRaidQuest = isRaidQuest,
                            IsItemStartQuestSource = starterType == "itemFromMonster" or starterType == "itemFromObject",
                        }
                        starterIcons[zone] = QuestieMap:DrawWorldIcon(data, zone, waypoints[1][1][1], waypoints[1][1][2])
                        if starterIcons[zone] then
                            starterLocs[zone] = { waypoints[1][1][1], waypoints[1][1][2] }
                            added = added + 1
                        end
                    end
                end
                if starterIcons[zone] then
                    QuestieMap:DrawWaypoints(starterIcons[zone], waypoints, zone, killedForItem and true or nil, tooltipKey)
                end
            end
        end
    end

    return added
end

_HasProperDistanceToAlreadyAddedSpawns = function(coords, alreadyAddedSpawns)
    for _, alreadyAdded in pairs(alreadyAddedSpawns) do
        local distance = QuestieLib.GetSpawnDistance(alreadyAdded, coords)
        -- 28 seems like a good distance. The NPC Denalan in Teldrassil shows both spawns for the quests.
        if distance < Questie.db.profile.spawnFilterDistance then
            return false
        end
    end
    return true
end

_GetIconScaleForAvailable = function()
    return Questie.db.profile.availableScale or 1.3
end
