---@class TrackerData
local TrackerData = QuestieLoader:CreateModule("TrackerData")

local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local QuestLogCache = QuestieLoader:ImportModule("QuestLogCache")
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
local QuestieLink = QuestieLoader:ImportModule("QuestieLink")
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
local l10n = QuestieLoader:ImportModule("l10n")

-- Only tracker display records live here. Never insert native-only quests into
-- currentQuestlog: map, routing, and communications consumers require database objects.
local nativeQuests = {}
local nativePreviewQuestId
local counterTypes = {monster = true, item = true, object = true, reputation = true, killcredit = true, spell = true}
local layoutSignatures = {}
local layoutRevision = 0
local layoutTimerCount, layoutPlayerLevel

local function AppendSignature(parts, ...)
    for index = 1, select("#", ...) do
        local value = tostring((select(index, ...)))
        -- Length-prefix fields so objective text cannot collide with separators.
        parts[#parts + 1] = #value .. ":" .. value
    end
end

local function AppendObjectives(parts, objectives, cached)
    local indices = {}
    for index in pairs(objectives or {}) do indices[#indices + 1] = index end
    table.sort(indices)
    AppendSignature(parts, #indices)
    for _, index in ipairs(indices) do
        local objective = objectives[index]
        AppendSignature(parts, index, objective.Type, objective.Description, objective.NativeText,
            objective.HasCounter, objective.Collected, objective.Needed, objective.Completed)
        local live = cached and cached[objective.NativeIndex or objective.Index or index]
        if live then
            AppendSignature(parts, live.text, live.raw_text, live.numFulfilled, live.numRequired, live.raw_finished)
        else
            AppendSignature(parts, nil)
        end
    end
end

---Compare display inputs for both database quests and native-only quests.
---Explicit UI/settings updates bypass this optimization; countdown seconds do not affect layout.
---@param quests table<QuestId, Quest> @The already refreshed display records, shared with quest ordering.
---@param zoneMatches table<QuestId, boolean>?
---@param logIndices table<QuestId, number>?
---@return number
function TrackerData.GetLayoutRevision(quests, zoneMatches, logIndices)
    for id, quest in pairs(quests) do
        local complete = quest:IsComplete()
        local items, usableWhenComplete = TrackerUtils:GetQuestItemButtonState(quest, complete)
        local parts = {}
        AppendSignature(parts, quest.NativeOnly, quest.name, quest.level, quest.zoneName, quest.zoneOrSort,
            complete, quest.isComplete, quest.isDaily, quest.objectivesLoaded,
            not quest.NativeOnly and QuestieLib:GetQuestTypeSuffix(id) or "",
            TrackerUtils:GetCompletionText(quest, logIndices and logIndices[id]), table.concat(items, ","), usableWhenComplete,
            zoneMatches and zoneMatches[id])
        local cached = QuestLogCache.questLog_DO_NOT_MODIFY[id]
        AppendObjectives(parts, quest.Objectives, cached and cached.objectives)
        local signature = table.concat(parts)
        if signature ~= layoutSignatures[id] then
            layoutSignatures[id] = signature
            layoutRevision = layoutRevision + 1
        end
    end
    for id in pairs(layoutSignatures) do
        if not quests[id] then
            layoutSignatures[id] = nil
            layoutRevision = layoutRevision + 1
        end
    end
    -- Wrath's quest timers have no quest ID. Count starts/stops, not their ticking values.
    local timerCount, playerLevel = #{GetQuestTimers()}, QuestiePlayer.GetPlayerLevel()
    if timerCount ~= layoutTimerCount or playerLevel ~= layoutPlayerLevel then
        layoutTimerCount, layoutPlayerLevel = timerCount, playerLevel
        layoutRevision = layoutRevision + 1
    end
    return layoutRevision
end

local function IsComplete(self)
    return self.completionState
end

local function RefreshNativeQuest(id, title, level, header, complete, frequency, index)
    local quest = nativeQuests[id]
    if not quest then
        quest = {Id = id, NativeOnly = true, Objectives = {}, SpecialObjectives = {},
            requiredSourceItems = {}, ObjectiveData = {}, IsComplete = IsComplete}
        nativeQuests[id] = quest
    end
    quest.name = title
    quest.level = level == -1 and QuestiePlayer.GetPlayerLevel() or level or 0
    quest.zoneName = header or quest.zoneName or l10n("Unknown Zone")
    quest.completionState = complete == -1 and -1 or complete == 1 and 1 or 0
    quest.isComplete = complete == 1
    quest.isDaily = frequency == 2

    local cached = QuestLogCache.questLog_DO_NOT_MODIFY[id]
    quest.objectivesLoaded = cached ~= nil
    if cached then
        local indices = {}
        for nativeIndex in pairs(cached.objectives) do indices[#indices + 1] = nativeIndex end
        table.sort(indices)
        local objectives = {}
        for displayIndex, nativeIndex in ipairs(indices) do
            local live = cached.objectives[nativeIndex]
            local previous = quest.Objectives[displayIndex]
            local objective = previous and previous.NativeIndex == nativeIndex and previous or {}
            objective.Index, objective.NativeIndex = displayIndex, nativeIndex
            objective.questId, objective.NativeOnly = id, true
            objective.Type = live.type
            objective.Description = live.text
            objective.NativeText = live.raw_text or live.text
            objective.HasCounter = counterTypes[live.type] and (objective.NativeText:find("%d+/%d+") ~= nil)
            objective.Collected, objective.Needed = live.numFulfilled or 0, live.numRequired or 1
            -- Use native completion, not counter equality or database completion inference.
            objective.Completed = quest.isComplete or live.raw_finished == true
            objectives[displayIndex] = objective
        end
        quest.Objectives = objectives
    end -- Keep the previous valid display if loading temporarily removes the snapshot.

    local link = GetQuestLogSpecialItemInfo(index)
    quest.sourceItemId = link and tonumber(link:match("item:(%d+)")) or nil
    return quest
end

---Merge database-backed map objects with native-only tracker records.
---Enumerate beyond the visible count to include quests under collapsed headers.
---@param logIndices table<QuestId, number>? Indices for this refresh only.
function TrackerData.Refresh(logIndices)
    local quests, present, headers, precedingHeader = {}, {}, {}, nil
    local mappedQuests = QuestiePlayer.currentQuestlog
    local visibleEntries = GetNumQuestLogEntries()
    for index = 1, 75 do
        local title, level, _, isHeader, _, complete, frequency, id = QuestieCompat.GetQuestLogTitle(index)
        if not title then break end
        if isHeader then
            precedingHeader = title
            -- Ask the same native API for headers and quests rather than assuming
            -- a sort key is a visible log index or a header ordinal.
            local sortKey = GetQuestSortIndex(index)
            if sortKey then headers[sortKey] = title end
        elseif id and id > 0 then
            present[id] = true
            if logIndices then logIndices[id] = index end
            if not QuestieDB.HasQuestData(id) or id == nativePreviewQuestId then
                local header = precedingHeader
                if index > visibleEntries then
                    header = headers[GetQuestSortIndex(index)]
                end
                quests[id] = RefreshNativeQuest(id, title, level, header, complete, frequency, index)
            else
                -- The native log owns membership. A GM reward can skip the
                -- reward-dialog hook and leave a mapped quest cached.
                quests[id] = mappedQuests[id]
            end
        end
    end
    for id in pairs(nativeQuests) do
        if not present[id] or (QuestieDB.HasQuestData(id) and id ~= nativePreviewQuestId) then nativeQuests[id] = nil end
    end
    return quests
end

function TrackerData.GetQuest(id)
    if id == nativePreviewQuestId or not QuestieDB.HasQuestData(id) then return TrackerData.Refresh()[id] end
    return QuestiePlayer.currentQuestlog[id] or TrackerData.Refresh()[id]
end

function TrackerData.ContainsQuest(id)
    local index = QuestieCompat.GetQuestLogIndexByID(id)
    return index ~= nil and index > 0
end

function TrackerData.IsQuestShown(questId, complete, timedQuest)
    local profile, char = Questie.db.profile, Questie.db.char
    return (complete ~= 1 or profile.trackerShowCompleteQuests or timedQuest)
        and ((profile.autoTrackQuests and not char.AutoUntrackedQuests[questId])
            or (not profile.autoTrackQuests and char.TrackedQuests[questId]))
end

local function HasSpawnsInZone(spawns, zoneId)
    for areaId in pairs(spawns or {}) do
        if QuestieCompat.GetZoneIdForArea(areaId) == zoneId then
            return true
        end
    end
    return false
end

-- Return nil when none of the unfinished objectives have a known location.
local function GetObjectiveZoneMatch(objectives, zoneId)
    local hasLocations = false
    for _, objective in pairs(objectives or {}) do
        if not objective.Completed then
            for _, spawn in pairs(objective.spawnList or {}) do
                if HasSpawnsInZone(spawn.Spawns, zoneId) then
                    return true
                end
                if spawn.Spawns and next(spawn.Spawns) then
                    hasLocations = true
                end
            end
        end
    end
    if hasLocations then return false end
end

local function IsQuestInZone(quest, zoneId)
    local questZone = quest.zoneOrSort
    if questZone and questZone > 0 and QuestieCompat.GetZoneIdForArea(questZone) == zoneId then
        return true
    end

    local hasLocations = false
    local complete = quest:IsComplete()
    if complete == 1 or (complete ~= -1 and quest.isComplete == true) then
        -- Match the finisher selected for this quest's turn-in marker.
        local finisher = quest.Finisher
        local target
        if finisher and finisher.Type == "monster" then
            target = QuestieDB:GetNPC(finisher.Id)
        elseif finisher and finisher.Type == "object" then
            target = QuestieDB:GetObject(finisher.Id)
        end
        if target and target.spawns and next(target.spawns) then
            return HasSpawnsInZone(target.spawns, zoneId)
        end
    else
        local objectiveMatch = GetObjectiveZoneMatch(quest.Objectives, zoneId)
        if objectiveMatch then return true end
        local specialMatch = GetObjectiveZoneMatch(quest.SpecialObjectives, zoneId)
        if specialMatch then return true end
        hasLocations = objectiveMatch ~= nil or specialMatch ~= nil
    end

    if hasLocations or (questZone and questZone > 0) then return false end

    -- Native-only quests can have a localized log header without database locations.
    local headerZone = quest.zoneName and QuestieCompat.GetZoneIdByName(quest.zoneName)
    return not headerZone or headerZone == zoneId
end

function TrackerData.GetCurrentZoneMatches(quests)
    local zoneId = QuestiePlayer:GetCurrentZoneId()
    if not zoneId or zoneId == 0 then return nil end

    local matches = {}
    for id, quest in pairs(quests) do
        matches[id] = IsQuestInZone(quest, zoneId)
    end
    return matches
end

function TrackerData.RemoveQuest(id)
    nativeQuests[id] = nil
end

---Temporary in-game smoke test: force one current quest through the native display fallback.
---Only tracker display changes. Database pointers, map objects, and cached objectives stay intact.
---Pass nil to stop; this local override is never saved and also clears on /reload.
function TrackerData.SetNativeQuestPreview(id)
    if id ~= nil and (type(id) ~= "number" or not TrackerData.ContainsQuest(id)) then
        return false, "Choose a quest ID currently in your quest log."
    end
    if nativePreviewQuestId then nativeQuests[nativePreviewQuestId] = nil end
    nativePreviewQuestId = id
    QuestieLoader:ImportModule("QuestieCombatQueue"):Queue(function()
        QuestieLoader:ImportModule("QuestieTracker"):Update(true)
    end)
    return true, id and "Native quest preview enabled: " .. id or "Native quest preview disabled."
end

function TrackerData.GetColoredQuestName(quest, showLevel, showState, blizzLike, showId)
    if showId == nil then showId = Questie.db.profile.showTrackerQuestID == true end
    if not quest.NativeOnly then
        return QuestieLib:GetColoredQuestName(quest.Id, showLevel, showState, blizzLike, showId)
    end
    local name = quest.name
    if showLevel then name = "[" .. quest.level .. "] " .. name end
    if showId then name = name .. " (" .. quest.Id .. ")" end
    if showState then
        if quest:IsComplete() == -1 then
            name = name .. " " .. Questie:Colorize("(" .. l10n("Failed") .. ")", "red")
        elseif quest:IsComplete() == 1 then
            name = name .. " " .. Questie:Colorize("(" .. l10n("Complete") .. ")", "green")
        end
    end
    return QuestieLib:PrintDifficultyColor(quest.level, name, quest.isDaily)
end

function TrackerData.GetQuestLink(quest)
    if not quest.NativeOnly then return QuestieLink:GetQuestInsertStringById(quest.Id) end
    return QuestieCompat.GetQuestLink(quest.Id) or "[" .. quest.name .. " (" .. quest.Id .. ")]"
end

---Native item identity comes from the client, so it need not exist in QuestieDB.
function TrackerData.IsNativeQuestItem(quest, itemId)
    return quest.NativeOnly and quest.sourceItemId == itemId
end
